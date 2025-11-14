;; title: reward-distribution-contract
;; version: 1.0.0
;; summary: Smart contract to automatically allocate rewards for approved or implemented ideas
;; description: This contract manages reward allocation, distribution, and tracking for
;;              employee ideas based on their status and impact.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-insufficient-funds (err u202))
(define-constant err-already-claimed (err u203))
(define-constant err-invalid-amount (err u204))
(define-constant err-not-approved (err u205))
(define-constant err-unauthorized (err u206))

;; Reward tier constants (in microSTX)
(define-constant reward-tier-basic u1000000)      ;; 1 STX
(define-constant reward-tier-intermediate u5000000) ;; 5 STX
(define-constant reward-tier-advanced u10000000)   ;; 10 STX
(define-constant reward-tier-exceptional u25000000) ;; 25 STX

;; Minimum votes for reward eligibility
(define-constant min-votes-for-reward u3)

;; Data Variables
(define-data-var admin principal contract-owner)
(define-data-var total-rewards-distributed uint u0)
(define-data-var reward-pool-balance uint u0)
(define-data-var reward-counter uint u0)

;; Data Maps

;; Reward allocations for ideas
(define-map idea-rewards
  { idea-id: uint }
  {
    amount: uint,
    allocated-at: uint,
    claimed: bool,
    claimed-at: uint,
    beneficiary: principal,
    tier: uint
  }
)

;; User reward balances
(define-map user-balances
  { user: principal }
  {
    total-earned: uint,
    total-claimed: uint,
    pending-rewards: uint,
    reward-count: uint
  }
)

;; Reward history tracking
(define-map reward-history
  { reward-id: uint }
  {
    idea-id: uint,
    recipient: principal,
    amount: uint,
    timestamp: uint,
    transaction-type: (string-ascii 20)
  }
)

;; Category-based reward multipliers
(define-map category-multipliers
  { category: (string-ascii 50) }
  { multiplier: uint }
)

;; Pool funding history
(define-map funding-history
  { funding-id: uint }
  {
    funder: principal,
    amount: uint,
    timestamp: uint
  }
)

(define-data-var funding-counter uint u0)

;; Public Functions

;; Fund the reward pool (admin or anyone can contribute)
(define-public (fund-reward-pool (amount uint))
  (let
    (
      (funder tx-sender)
      (current-balance (var-get reward-pool-balance))
      (funding-id (+ (var-get funding-counter) u1))
    )
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Transfer STX to contract
    (try! (stx-transfer? amount funder (as-contract tx-sender)))
    
    ;; Update pool balance
    (var-set reward-pool-balance (+ current-balance amount))
    
    ;; Record funding
    (map-set funding-history
      { funding-id: funding-id }
      {
        funder: funder,
        amount: amount,
        timestamp: stacks-block-height
      }
    )
    
    (var-set funding-counter funding-id)
    
    (ok true)
  )
)

;; Allocate reward for an approved idea
(define-public (allocate-reward (idea-id uint) (beneficiary principal) (vote-count uint) (tier uint))
  (let
    (
      (reward-amount (get-reward-amount tier))
      (current-pool (var-get reward-pool-balance))
      (existing-reward (map-get? idea-rewards { idea-id: idea-id }))
      (reward-id (+ (var-get reward-counter) u1))
      (user-balance (default-to 
        { total-earned: u0, total-claimed: u0, pending-rewards: u0, reward-count: u0 }
        (map-get? user-balances { user: beneficiary })
      ))
    )
    ;; Only admin can allocate
    (asserts! (is-eq tx-sender (var-get admin)) err-owner-only)
    
    ;; Check if already allocated
    (asserts! (is-none existing-reward) err-already-claimed)
    
    ;; Validate reward amount
    (asserts! (> reward-amount u0) err-invalid-amount)
    
    ;; Check pool has sufficient funds
    (asserts! (>= current-pool reward-amount) err-insufficient-funds)
    
    ;; Check minimum votes
    (asserts! (>= vote-count min-votes-for-reward) err-not-approved)
    
    ;; Allocate reward
    (map-set idea-rewards
      { idea-id: idea-id }
      {
        amount: reward-amount,
        allocated-at: stacks-block-height,
        claimed: false,
        claimed-at: u0,
        beneficiary: beneficiary,
        tier: tier
      }
    )
    
    ;; Update user balance
    (map-set user-balances
      { user: beneficiary }
      {
        total-earned: (+ (get total-earned user-balance) reward-amount),
        total-claimed: (get total-claimed user-balance),
        pending-rewards: (+ (get pending-rewards user-balance) reward-amount),
        reward-count: (+ (get reward-count user-balance) u1)
      }
    )
    
    ;; Record in history
    (map-set reward-history
      { reward-id: reward-id }
      {
        idea-id: idea-id,
        recipient: beneficiary,
        amount: reward-amount,
        timestamp: stacks-block-height,
        transaction-type: "allocation"
      }
    )
    
    (var-set reward-counter reward-id)
    
    (ok reward-amount)
  )
)

;; Claim allocated reward
(define-public (claim-reward (idea-id uint))
  (let
    (
      (claimer tx-sender)
      (reward (unwrap! (map-get? idea-rewards { idea-id: idea-id }) err-not-found))
      (reward-amount (get amount reward))
      (current-pool (var-get reward-pool-balance))
      (reward-id (+ (var-get reward-counter) u1))
      (user-balance (unwrap! (map-get? user-balances { user: claimer }) err-not-found))
    )
    ;; Verify beneficiary
    (asserts! (is-eq claimer (get beneficiary reward)) err-unauthorized)
    
    ;; Check if already claimed
    (asserts! (not (get claimed reward)) err-already-claimed)
    
    ;; Check pool balance
    (asserts! (>= current-pool reward-amount) err-insufficient-funds)
    
    ;; Transfer reward
    (try! (as-contract (stx-transfer? reward-amount tx-sender claimer)))
    
    ;; Update reward status
    (map-set idea-rewards
      { idea-id: idea-id }
      (merge reward { claimed: true, claimed-at: stacks-block-height })
    )
    
    ;; Update pool balance
    (var-set reward-pool-balance (- current-pool reward-amount))
    
    ;; Update total distributed
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) reward-amount))
    
    ;; Update user balance
    (map-set user-balances
      { user: claimer }
      {
        total-earned: (get total-earned user-balance),
        total-claimed: (+ (get total-claimed user-balance) reward-amount),
        pending-rewards: (- (get pending-rewards user-balance) reward-amount),
        reward-count: (get reward-count user-balance)
      }
    )
    
    ;; Record in history
    (map-set reward-history
      { reward-id: reward-id }
      {
        idea-id: idea-id,
        recipient: claimer,
        amount: reward-amount,
        timestamp: stacks-block-height,
        transaction-type: "claim"
      }
    )
    
    (var-set reward-counter reward-id)
    
    (ok reward-amount)
  )
)

;; Transfer admin role
(define-public (transfer-admin (new-admin principal))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) err-owner-only)
    (var-set admin new-admin)
    (ok true)
  )
)

;; Set category multiplier (admin only)
(define-public (set-category-multiplier (category (string-ascii 50)) (multiplier uint))
  (begin
    (asserts! (is-eq tx-sender (var-get admin)) err-owner-only)
    (map-set category-multipliers { category: category } { multiplier: multiplier })
    (ok true)
  )
)

;; Read-only Functions

;; Get reward amount for tier
(define-read-only (get-reward-amount (tier uint))
  (if (is-eq tier u1)
    reward-tier-basic
    (if (is-eq tier u2)
      reward-tier-intermediate
      (if (is-eq tier u3)
        reward-tier-advanced
        reward-tier-exceptional
      )
    )
  )
)

;; Get reward details for idea
(define-read-only (get-idea-reward (idea-id uint))
  (ok (map-get? idea-rewards { idea-id: idea-id }))
)

;; Get user balance
(define-read-only (get-user-balance (user principal))
  (ok (map-get? user-balances { user: user }))
)

;; Get pool balance
(define-read-only (get-pool-balance)
  (ok (var-get reward-pool-balance))
)

;; Get total rewards distributed
(define-read-only (get-total-distributed)
  (ok (var-get total-rewards-distributed))
)

;; Get reward history entry
(define-read-only (get-reward-history-entry (reward-id uint))
  (ok (map-get? reward-history { reward-id: reward-id }))
)

;; Get current admin
(define-read-only (get-admin)
  (ok (var-get admin))
)

;; Get category multiplier
(define-read-only (get-category-multiplier (category (string-ascii 50)))
  (ok (default-to u100 (get multiplier (map-get? category-multipliers { category: category }))))
)

;; Get funding history entry
(define-read-only (get-funding-entry (funding-id uint))
  (ok (map-get? funding-history { funding-id: funding-id }))
)

;; Get total reward counter
(define-read-only (get-reward-counter)
  (ok (var-get reward-counter))
)

