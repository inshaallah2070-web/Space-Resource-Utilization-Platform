;; Asteroid Claim Registry Contract
;; Manages decentralized registry for asteroid mining claims with international law compliance

;; Define constants for error handling
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_CLAIM_EXISTS (err u101))
(define-constant ERR_CLAIM_NOT_FOUND (err u102))
(define-constant ERR_INVALID_CLAIM_ID (err u103))
(define-constant ERR_CLAIM_EXPIRED (err u104))
(define-constant ERR_INSUFFICIENT_FUNDS (err u105))
(define-constant ERR_INVALID_COORDINATES (err u106))
(define-constant ERR_CLAIM_DISPUTED (err u107))
(define-constant ERR_VERIFICATION_FAILED (err u108))

;; Define constants for claim parameters
(define-constant CLAIM_REGISTRATION_FEE u1000000) ;; 1 STX in micro-STX
(define-constant MAX_CLAIM_DURATION u31536000) ;; 1 year in seconds
(define-constant MIN_CLAIM_DURATION u86400) ;; 1 day in seconds
(define-constant VERIFICATION_PERIOD u604800) ;; 1 week in seconds

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Total claims counter
(define-data-var total-claims uint u0)

;; Claim status enumeration
(define-constant CLAIM_STATUS_PENDING u0)
(define-constant CLAIM_STATUS_ACTIVE u1)
(define-constant CLAIM_STATUS_EXPIRED u2)
(define-constant CLAIM_STATUS_DISPUTED u3)
(define-constant CLAIM_STATUS_TRANSFERRED u4)

;; Define the main claim data structure
(define-map asteroid-claims
  { claim-id: (string-ascii 50) }
  {
    owner: principal,
    asteroid-name: (string-ascii 100),
    coordinates: { x: int, y: int, z: int },
    estimated-resources: uint,
    claim-duration: uint,
    registration-timestamp: uint,
    expiry-timestamp: uint,
    status: uint,
    mining-rights-fee: uint,
    verification-authority: (optional principal),
    compliance-hash: (string-ascii 64)
  }
)

;; Map to track claim ownership history
(define-map claim-ownership-history
  { claim-id: (string-ascii 50), sequence: uint }
  { previous-owner: principal, new-owner: principal, transfer-timestamp: uint }
)

;; Map to track disputes
(define-map claim-disputes
  { claim-id: (string-ascii 50) }
  { 
    disputer: principal, 
    dispute-reason: (string-ascii 200),
    dispute-timestamp: uint,
    resolution-deadline: uint,
    resolved: bool
  }
)

;; Map to track verification authorities
(define-map verification-authorities
  { authority: principal }
  { authorized: bool, authority-name: (string-ascii 100) }
)

;; Map to track claim coordinates to prevent overlapping claims
(define-map coordinate-claims
  { x: int, y: int, z: int }
  { claim-id: (string-ascii 50), radius: uint }
)

;; Read-only function to get claim details
(define-read-only (get-claim-details (claim-id (string-ascii 50)))
  (map-get? asteroid-claims { claim-id: claim-id })
)

;; Read-only function to check if coordinates are available
(define-read-only (check-coordinate-availability (x int) (y int) (z int))
  (is-none (map-get? coordinate-claims { x: x, y: y, z: z }))
)

;; Read-only function to get total claims
(define-read-only (get-total-claims)
  (var-get total-claims)
)

;; Read-only function to check claim ownership
(define-read-only (is-claim-owner (claim-id (string-ascii 50)) (user principal))
  (match (map-get? asteroid-claims { claim-id: claim-id })
    claim-data (is-eq (get owner claim-data) user)
    false
  )
)

;; Read-only function to get claim status
(define-read-only (get-claim-status (claim-id (string-ascii 50)))
  (match (map-get? asteroid-claims { claim-id: claim-id })
    claim-data (get status claim-data)
    u99 ;; Status not found
  )
)

;; Function to register a new asteroid claim
(define-public (register-claim 
  (claim-id (string-ascii 50))
  (asteroid-name (string-ascii 100))
  (coordinates { x: int, y: int, z: int })
  (estimated-resources uint)
  (claim-duration uint)
  (compliance-hash (string-ascii 64))
)
  (let (
    (current-timestamp (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (expiry-timestamp (+ current-timestamp claim-duration))
  )
    ;; Validate inputs
    (asserts! (> (len claim-id) u0) ERR_INVALID_CLAIM_ID)
    (asserts! (and (>= claim-duration MIN_CLAIM_DURATION) (<= claim-duration MAX_CLAIM_DURATION)) ERR_INVALID_CLAIM_ID)
    (asserts! (is-none (map-get? asteroid-claims { claim-id: claim-id })) ERR_CLAIM_EXISTS)
    (asserts! (check-coordinate-availability (get x coordinates) (get y coordinates) (get z coordinates)) ERR_INVALID_COORDINATES)
    
    ;; Check payment
    (try! (stx-transfer? CLAIM_REGISTRATION_FEE tx-sender (as-contract tx-sender)))
    
    ;; Register the claim
    (map-set asteroid-claims
      { claim-id: claim-id }
      {
        owner: tx-sender,
        asteroid-name: asteroid-name,
        coordinates: coordinates,
        estimated-resources: estimated-resources,
        claim-duration: claim-duration,
        registration-timestamp: current-timestamp,
        expiry-timestamp: expiry-timestamp,
        status: CLAIM_STATUS_PENDING,
        mining-rights-fee: CLAIM_REGISTRATION_FEE,
        verification-authority: none,
        compliance-hash: compliance-hash
      }
    )
    
    ;; Reserve coordinates
    (map-set coordinate-claims
      { x: (get x coordinates), y: (get y coordinates), z: (get z coordinates) }
      { claim-id: claim-id, radius: u1000 } ;; Default radius of 1000 units
    )
    
    ;; Increment total claims
    (var-set total-claims (+ (var-get total-claims) u1))
    
    (ok claim-id)
  )
)

;; Function to verify a claim by authorized authority
(define-public (verify-claim (claim-id (string-ascii 50)))
  (let (
    (claim-data (unwrap! (map-get? asteroid-claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
    (authority-data (unwrap! (map-get? verification-authorities { authority: tx-sender }) ERR_NOT_AUTHORIZED))
  )
    ;; Check if caller is authorized
    (asserts! (get authorized authority-data) ERR_NOT_AUTHORIZED)
    
    ;; Update claim with verification
    (map-set asteroid-claims
      { claim-id: claim-id }
      (merge claim-data {
        status: CLAIM_STATUS_ACTIVE,
        verification-authority: (some tx-sender)
      })
    )
    
    (ok true)
  )
)

;; Function to transfer claim ownership
(define-public (transfer-claim (claim-id (string-ascii 50)) (new-owner principal))
  (let (
    (claim-data (unwrap! (map-get? asteroid-claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
    (current-timestamp (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (transfer-sequence (+ (var-get total-claims) u1))
  )
    ;; Check ownership
    (asserts! (is-eq (get owner claim-data) tx-sender) ERR_NOT_AUTHORIZED)
    
    ;; Check claim is active and not disputed
    (asserts! (is-eq (get status claim-data) CLAIM_STATUS_ACTIVE) ERR_CLAIM_DISPUTED)
    
    ;; Check claim hasn't expired
    (asserts! (< current-timestamp (get expiry-timestamp claim-data)) ERR_CLAIM_EXPIRED)
    
    ;; Update claim ownership
    (map-set asteroid-claims
      { claim-id: claim-id }
      (merge claim-data { owner: new-owner })
    )
    
    ;; Record ownership history
    (map-set claim-ownership-history
      { claim-id: claim-id, sequence: transfer-sequence }
      {
        previous-owner: tx-sender,
        new-owner: new-owner,
        transfer-timestamp: current-timestamp
      }
    )
    
    (ok true)
  )
)

;; Function to file a dispute against a claim
(define-public (file-dispute (claim-id (string-ascii 50)) (dispute-reason (string-ascii 200)))
  (let (
    (claim-data (unwrap! (map-get? asteroid-claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
    (current-timestamp (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (resolution-deadline (+ current-timestamp VERIFICATION_PERIOD))
  )
    ;; Check claim exists and is not owned by disputer
    (asserts! (not (is-eq (get owner claim-data) tx-sender)) ERR_NOT_AUTHORIZED)
    
    ;; Check no existing dispute
    (asserts! (is-none (map-get? claim-disputes { claim-id: claim-id })) ERR_CLAIM_DISPUTED)
    
    ;; File the dispute
    (map-set claim-disputes
      { claim-id: claim-id }
      {
        disputer: tx-sender,
        dispute-reason: dispute-reason,
        dispute-timestamp: current-timestamp,
        resolution-deadline: resolution-deadline,
        resolved: false
      }
    )
    
    ;; Update claim status to disputed
    (map-set asteroid-claims
      { claim-id: claim-id }
      (merge claim-data { status: CLAIM_STATUS_DISPUTED })
    )
    
    (ok true)
  )
)

;; Function to add verification authority (only contract owner)
(define-public (add-verification-authority (authority principal) (authority-name (string-ascii 100)))
  (begin
    ;; Check if caller is contract owner
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR_NOT_AUTHORIZED)
    
    ;; Add authority
    (map-set verification-authorities
      { authority: authority }
      { authorized: true, authority-name: authority-name }
    )
    
    (ok true)
  )
)

;; Function to check claim expiration and update status
(define-public (update-claim-expiration (claim-id (string-ascii 50)))
  (let (
    (claim-data (unwrap! (map-get? asteroid-claims { claim-id: claim-id }) ERR_CLAIM_NOT_FOUND))
    (current-timestamp (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    ;; Check if claim has expired
    (if (>= current-timestamp (get expiry-timestamp claim-data))
      (begin
        ;; Update status to expired
        (map-set asteroid-claims
          { claim-id: claim-id }
          (merge claim-data { status: CLAIM_STATUS_EXPIRED })
        )
        
        ;; Free up coordinates
        (map-delete coordinate-claims
          { 
            x: (get x (get coordinates claim-data)), 
            y: (get y (get coordinates claim-data)), 
            z: (get z (get coordinates claim-data))
          }
        )
        
        (ok "Claim expired and coordinates freed")
      )
      (ok "Claim still active")
    )
  )
)

;; title: asteroid-claim-registry
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

