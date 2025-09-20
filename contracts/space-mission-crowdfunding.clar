;; Space Mission Crowdfunding Contract
;; Tokenized space mission funding with resource extraction profit sharing

;; Define constants for error handling
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_MISSION_EXISTS (err u201))
(define-constant ERR_MISSION_NOT_FOUND (err u202))
(define-constant ERR_INVALID_MISSION_ID (err u203))
(define-constant ERR_MISSION_ENDED (err u204))
(define-constant ERR_INSUFFICIENT_FUNDS (err u205))
(define-constant ERR_GOAL_REACHED (err u206))
(define-constant ERR_MISSION_ACTIVE (err u207))
(define-constant ERR_NO_TOKENS (err u208))
(define-constant ERR_MILESTONE_NOT_FOUND (err u209))
(define-constant ERR_MILESTONE_ALREADY_RELEASED (err u210))

;; Define constants for mission parameters
(define-constant MIN_FUNDING_GOAL u10000000) ;; 10 STX minimum goal
(define-constant MAX_FUNDING_DURATION u7776000) ;; 90 days in seconds
(define-constant PLATFORM_FEE_PERCENTAGE u5) ;; 5% platform fee
(define-constant TOKEN_DECIMALS u6) ;; 6 decimal places for tokens
(define-constant TOKENS_PER_STX u1000000) ;; 1 STX = 1,000,000 mission tokens

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Total missions counter
(define-data-var total-missions uint u0)

;; Mission status enumeration
(define-constant MISSION_STATUS_ACTIVE u0)
(define-constant MISSION_STATUS_FUNDED u1)
(define-constant MISSION_STATUS_IN_PROGRESS u2)
(define-constant MISSION_STATUS_COMPLETED u3)
(define-constant MISSION_STATUS_FAILED u4)
(define-constant MISSION_STATUS_CANCELLED u5)

;; Define main mission data structure
(define-map missions
  { mission-id: (string-ascii 50) }
  {
    creator: principal,
    mission-name: (string-ascii 100),
    description: (string-ascii 500),
    funding-goal: uint,
    current-funding: uint,
    token-supply: uint,
    funding-deadline: uint,
    mission-duration: uint,
    expected-returns: uint,
    status: uint,
    creation-timestamp: uint,
    completion-timestamp: (optional uint),
    total-profits: uint,
    profit-distributed: uint
  }
)

;; Map to track mission milestones
(define-map mission-milestones
  { mission-id: (string-ascii 50), milestone-id: uint }
  {
    description: (string-ascii 200),
    funding-percentage: uint,
    target-date: uint,
    completed: bool,
    funds-released: uint,
    completion-timestamp: (optional uint)
  }
)

;; Map to track investor holdings
(define-map investor-holdings
  { mission-id: (string-ascii 50), investor: principal }
  { token-balance: uint, investment-amount: uint, profits-claimed: uint }
)

;; Map to track mission investments
(define-map mission-investments
  { mission-id: (string-ascii 50), investment-sequence: uint }
  { investor: principal, amount: uint, tokens-received: uint, timestamp: uint }
)

;; Map to track profit distributions
(define-map profit-distributions
  { mission-id: (string-ascii 50), distribution-round: uint }
  { total-profit: uint, profit-per-token: uint, distribution-timestamp: uint }
)

;; Map to track voting on mission decisions
(define-map mission-votes
  { mission-id: (string-ascii 50), proposal-id: uint, voter: principal }
  { vote: bool, voting-power: uint, timestamp: uint }
)

;; Read-only function to get mission details
(define-read-only (get-mission-details (mission-id (string-ascii 50)))
  (map-get? missions { mission-id: mission-id })
)

;; Read-only function to get investor holdings
(define-read-only (get-investor-holdings (mission-id (string-ascii 50)) (investor principal))
  (map-get? investor-holdings { mission-id: mission-id, investor: investor })
)

;; Read-only function to get mission milestone
(define-read-only (get-milestone (mission-id (string-ascii 50)) (milestone-id uint))
  (map-get? mission-milestones { mission-id: mission-id, milestone-id: milestone-id })
)

;; Read-only function to calculate token allocation for investment
(define-read-only (calculate-tokens (investment-amount uint))
  (* investment-amount TOKENS_PER_STX)
)

;; Read-only function to get total missions
(define-read-only (get-total-missions)
  (var-get total-missions)
)

;; Read-only function to check if mission is active for funding
(define-read-only (is-mission-active (mission-id (string-ascii 50)))
  (match (map-get? missions { mission-id: mission-id })
    mission-data (and 
      (is-eq (get status mission-data) MISSION_STATUS_ACTIVE)
      (< (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))) (get funding-deadline mission-data))
    )
    false
  )
)

;; Function to create a new space mission funding campaign
(define-public (create-mission
  (mission-id (string-ascii 50))
  (mission-name (string-ascii 100))
  (description (string-ascii 500))
  (funding-goal uint)
  (funding-duration uint)
  (mission-duration uint)
  (expected-returns uint)
)
  (let (
    (current-timestamp (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (funding-deadline (+ current-timestamp funding-duration))
    (token-supply (* funding-goal TOKENS_PER_STX))
  )
    ;; Validate inputs
    (asserts! (> (len mission-id) u0) ERR_INVALID_MISSION_ID)
    (asserts! (>= funding-goal MIN_FUNDING_GOAL) ERR_INSUFFICIENT_FUNDS)
    (asserts! (<= funding-duration MAX_FUNDING_DURATION) ERR_INVALID_MISSION_ID)
    (asserts! (is-none (map-get? missions { mission-id: mission-id })) ERR_MISSION_EXISTS)
    
    ;; Create the mission
    (map-set missions
      { mission-id: mission-id }
      {
        creator: tx-sender,
        mission-name: mission-name,
        description: description,
        funding-goal: funding-goal,
        current-funding: u0,
        token-supply: token-supply,
        funding-deadline: funding-deadline,
        mission-duration: mission-duration,
        expected-returns: expected-returns,
        status: MISSION_STATUS_ACTIVE,
        creation-timestamp: current-timestamp,
        completion-timestamp: none,
        total-profits: u0,
        profit-distributed: u0
      }
    )
    
    ;; Increment total missions
    (var-set total-missions (+ (var-get total-missions) u1))
    
    (ok mission-id)
  )
)

;; Function to invest in a mission
(define-public (invest-in-mission (mission-id (string-ascii 50)) (investment-amount uint))
  (let (
    (mission-data (unwrap! (map-get? missions { mission-id: mission-id }) ERR_MISSION_NOT_FOUND))
    (current-timestamp (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (tokens-to-receive (calculate-tokens investment-amount))
    (new-funding (+ (get current-funding mission-data) investment-amount))
    (investment-sequence (+ (var-get total-missions) u1))
    (existing-holdings (default-to 
      { token-balance: u0, investment-amount: u0, profits-claimed: u0 }
      (map-get? investor-holdings { mission-id: mission-id, investor: tx-sender })
    ))
  )
    ;; Validate investment
    (asserts! (is-mission-active mission-id) ERR_MISSION_ENDED)
    (asserts! (> investment-amount u0) ERR_INSUFFICIENT_FUNDS)
    (asserts! (<= new-funding (get funding-goal mission-data)) ERR_GOAL_REACHED)
    
    ;; Transfer investment amount
    (try! (stx-transfer? investment-amount tx-sender (as-contract tx-sender)))
    
    ;; Update mission funding
    (map-set missions
      { mission-id: mission-id }
      (merge mission-data { current-funding: new-funding })
    )
    
    ;; Update investor holdings
    (map-set investor-holdings
      { mission-id: mission-id, investor: tx-sender }
      {
        token-balance: (+ (get token-balance existing-holdings) tokens-to-receive),
        investment-amount: (+ (get investment-amount existing-holdings) investment-amount),
        profits-claimed: (get profits-claimed existing-holdings)
      }
    )
    
    ;; Record investment
    (map-set mission-investments
      { mission-id: mission-id, investment-sequence: investment-sequence }
      {
        investor: tx-sender,
        amount: investment-amount,
        tokens-received: tokens-to-receive,
        timestamp: current-timestamp
      }
    )
    
    ;; Check if funding goal is reached
    (if (>= new-funding (get funding-goal mission-data))
      (map-set missions
        { mission-id: mission-id }
        (merge mission-data { 
          current-funding: new-funding,
          status: MISSION_STATUS_FUNDED 
        })
      )
      true
    )
    
    (ok tokens-to-receive)
  )
)

;; Function to create mission milestone
(define-public (create-milestone
  (mission-id (string-ascii 50))
  (milestone-id uint)
  (description (string-ascii 200))
  (funding-percentage uint)
  (target-date uint)
)
  (let (
    (mission-data (unwrap! (map-get? missions { mission-id: mission-id }) ERR_MISSION_NOT_FOUND))
  )
    ;; Check authorization - only mission creator
    (asserts! (is-eq (get creator mission-data) tx-sender) ERR_NOT_AUTHORIZED)
    
    ;; Validate milestone
    (asserts! (<= funding-percentage u100) ERR_INVALID_MISSION_ID)
    (asserts! (is-none (map-get? mission-milestones { mission-id: mission-id, milestone-id: milestone-id })) ERR_MISSION_EXISTS)
    
    ;; Create milestone
    (map-set mission-milestones
      { mission-id: mission-id, milestone-id: milestone-id }
      {
        description: description,
        funding-percentage: funding-percentage,
        target-date: target-date,
        completed: false,
        funds-released: u0,
        completion-timestamp: none
      }
    )
    
    (ok true)
  )
)

;; Function to release milestone funding
(define-public (release-milestone-funds (mission-id (string-ascii 50)) (milestone-id uint))
  (let (
    (mission-data (unwrap! (map-get? missions { mission-id: mission-id }) ERR_MISSION_NOT_FOUND))
    (milestone-data (unwrap! (map-get? mission-milestones { mission-id: mission-id, milestone-id: milestone-id }) ERR_MILESTONE_NOT_FOUND))
    (release-amount (/ (* (get current-funding mission-data) (get funding-percentage milestone-data)) u100))
    (current-timestamp (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    ;; Check authorization - only mission creator
    (asserts! (is-eq (get creator mission-data) tx-sender) ERR_NOT_AUTHORIZED)
    
    ;; Check milestone not already completed
    (asserts! (not (get completed milestone-data)) ERR_MILESTONE_ALREADY_RELEASED)
    
    ;; Check mission is funded
    (asserts! (is-eq (get status mission-data) MISSION_STATUS_FUNDED) ERR_MISSION_ACTIVE)
    
    ;; Update milestone as completed
    (map-set mission-milestones
      { mission-id: mission-id, milestone-id: milestone-id }
      (merge milestone-data {
        completed: true,
        funds-released: release-amount,
        completion-timestamp: (some current-timestamp)
      })
    )
    
    ;; Transfer funds to mission creator
    (try! (as-contract (stx-transfer? release-amount tx-sender (get creator mission-data))))
    
    (ok release-amount)
  )
)

;; Function to distribute profits to token holders
(define-public (distribute-profits (mission-id (string-ascii 50)) (profit-amount uint))
  (let (
    (mission-data (unwrap! (map-get? missions { mission-id: mission-id }) ERR_MISSION_NOT_FOUND))
    (current-timestamp (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    (profit-per-token (/ profit-amount (get token-supply mission-data)))
    (distribution-round (+ (get total-profits mission-data) u1))
  )
    ;; Check authorization - only mission creator
    (asserts! (is-eq (get creator mission-data) tx-sender) ERR_NOT_AUTHORIZED)
    
    ;; Check mission is completed
    (asserts! (is-eq (get status mission-data) MISSION_STATUS_COMPLETED) ERR_MISSION_ACTIVE)
    
    ;; Update mission profits
    (map-set missions
      { mission-id: mission-id }
      (merge mission-data {
        total-profits: (+ (get total-profits mission-data) profit-amount)
      })
    )
    
    ;; Record profit distribution
    (map-set profit-distributions
      { mission-id: mission-id, distribution-round: distribution-round }
      {
        total-profit: profit-amount,
        profit-per-token: profit-per-token,
        distribution-timestamp: current-timestamp
      }
    )
    
    (ok profit-per-token)
  )
)

;; Function to claim profits for token holders
(define-public (claim-profits (mission-id (string-ascii 50)) (distribution-round uint))
  (let (
    (mission-data (unwrap! (map-get? missions { mission-id: mission-id }) ERR_MISSION_NOT_FOUND))
    (holdings (unwrap! (map-get? investor-holdings { mission-id: mission-id, investor: tx-sender }) ERR_NO_TOKENS))
    (distribution (unwrap! (map-get? profit-distributions { mission-id: mission-id, distribution-round: distribution-round }) ERR_MISSION_NOT_FOUND))
    (profit-share (* (get token-balance holdings) (get profit-per-token distribution)))
  )
    ;; Check token holder has tokens
    (asserts! (> (get token-balance holdings) u0) ERR_NO_TOKENS)
    
    ;; Transfer profit share
    (try! (as-contract (stx-transfer? profit-share tx-sender tx-sender)))
    
    ;; Update claimed profits
    (map-set investor-holdings
      { mission-id: mission-id, investor: tx-sender }
      (merge holdings {
        profits-claimed: (+ (get profits-claimed holdings) profit-share)
      })
    )
    
    (ok profit-share)
  )
)

;; Function to update mission status
(define-public (update-mission-status (mission-id (string-ascii 50)) (new-status uint))
  (let (
    (mission-data (unwrap! (map-get? missions { mission-id: mission-id }) ERR_MISSION_NOT_FOUND))
    (current-timestamp (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
  )
    ;; Check authorization - only mission creator
    (asserts! (is-eq (get creator mission-data) tx-sender) ERR_NOT_AUTHORIZED)
    
    ;; Update mission status
    (map-set missions
      { mission-id: mission-id }
      (merge mission-data {
        status: new-status,
        completion-timestamp: (if (is-eq new-status MISSION_STATUS_COMPLETED) 
          (some current-timestamp) 
          (get completion-timestamp mission-data)
        )
      })
    )
    
    (ok true)
  )
)

;; title: space-mission-crowdfunding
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

