;; title: idea-submission-contract
;; version: 1.0.0
;; summary: Smart contract to record employee-submitted ideas immutably
;; description: This contract manages the complete lifecycle of employee idea submissions,
;;              including submission, voting, status updates, and querying functionality.

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-already-voted (err u104))
(define-constant err-invalid-input (err u105))
(define-constant err-idea-locked (err u106))

;; Status constants
(define-constant status-pending u0)
(define-constant status-under-review u1)
(define-constant status-approved u2)
(define-constant status-rejected u3)
(define-constant status-implemented u4)

;; Data Variables
(define-data-var idea-counter uint u0)
(define-data-var admin principal contract-owner)

;; Data Maps

;; Main idea storage
(define-map ideas
  { idea-id: uint }
  {
    title: (string-ascii 100),
    description: (string-utf8 500),
    category: (string-ascii 50),
    author: principal,
    submission-time: uint,
    status: uint,
    vote-count: uint,
    is-locked: bool
  }
)

;; Vote tracking - prevents double voting
(define-map votes
  { idea-id: uint, voter: principal }
  { voted: bool, vote-time: uint }
)

;; Author's idea tracking
(define-map author-ideas
  { author: principal, index: uint }
  { idea-id: uint }
)

(define-map author-idea-count
  { author: principal }
  { count: uint }
)

;; Category tracking
(define-map category-ideas
  { category: (string-ascii 50), index: uint }
  { idea-id: uint }
)

(define-map category-count
  { category: (string-ascii 50) }
  { count: uint }
)

;; Public Functions

;; Submit a new idea
(define-public (submit-idea (title (string-ascii 100)) (description (string-utf8 500)) (category (string-ascii 50)))
  (let
    (
      (new-id (+ (var-get idea-counter) u1))
      (author tx-sender)
      (current-time stacks-block-height)
      (author-count (default-to u0 (get count (map-get? author-idea-count { author: author }))))
      (cat-count (default-to u0 (get count (map-get? category-count { category: category }))))
    )
    ;; Validate inputs
    (asserts! (> (len title) u0) err-invalid-input)
    (asserts! (> (len description) u0) err-invalid-input)
    (asserts! (> (len category) u0) err-invalid-input)
    
    ;; Store the idea
    (map-set ideas
      { idea-id: new-id }
      {
        title: title,
        description: description,
        category: category,
        author: author,
        submission-time: current-time,
        status: status-pending,
        vote-count: u0,
        is-locked: false
      }
    )
    
    ;; Track author's ideas
    (map-set author-ideas
      { author: author, index: author-count }
      { idea-id: new-id }
    )
    (map-set author-idea-count
      { author: author }
      { count: (+ author-count u1) }
    )
    
    ;; Track category ideas
    (map-set category-ideas
      { category: category, index: cat-count }
      { idea-id: new-id }
    )
    (map-set category-count
      { category: category }
      { count: (+ cat-count u1) }
    )
    
    ;; Increment counter
    (var-set idea-counter new-id)
    
    (ok new-id)
  )
)

;; Vote on an idea
(define-public (vote-on-idea (idea-id uint))
  (let
    (
      (voter tx-sender)
      (idea (unwrap! (map-get? ideas { idea-id: idea-id }) err-not-found))
      (already-voted (map-get? votes { idea-id: idea-id, voter: voter }))
    )
    ;; Check if already voted
    (asserts! (is-none already-voted) err-already-voted)
    
    ;; Check if idea is locked
    (asserts! (not (get is-locked idea)) err-idea-locked)
    
    ;; Record vote
    (map-set votes
      { idea-id: idea-id, voter: voter }
      { voted: true, vote-time: stacks-block-height }
    )
    
    ;; Increment vote count
    (map-set ideas
      { idea-id: idea-id }
      (merge idea { vote-count: (+ (get vote-count idea) u1) })
    )
    
    (ok true)
  )
)

;; Update idea status (admin only)
(define-public (update-idea-status (idea-id uint) (new-status uint))
  (let
    (
      (idea (unwrap! (map-get? ideas { idea-id: idea-id }) err-not-found))
    )
    ;; Only admin can update
    (asserts! (is-eq tx-sender (var-get admin)) err-owner-only)
    
    ;; Validate status
    (asserts! (<= new-status status-implemented) err-invalid-status)
    
    ;; Update status
    (map-set ideas
      { idea-id: idea-id }
      (merge idea { status: new-status })
    )
    
    (ok true)
  )
)

;; Lock/unlock an idea (admin only)
(define-public (set-idea-lock (idea-id uint) (lock-status bool))
  (let
    (
      (idea (unwrap! (map-get? ideas { idea-id: idea-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (var-get admin)) err-owner-only)
    
    (map-set ideas
      { idea-id: idea-id }
      (merge idea { is-locked: lock-status })
    )
    
    (ok true)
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

;; Read-only Functions

;; Get idea details
(define-read-only (get-idea (idea-id uint))
  (ok (unwrap! (map-get? ideas { idea-id: idea-id }) err-not-found))
)

;; Get total idea count
(define-read-only (get-total-ideas)
  (ok (var-get idea-counter))
)

;; Get author's idea count
(define-read-only (get-author-idea-count (author principal))
  (ok (default-to u0 (get count (map-get? author-idea-count { author: author }))))
)

;; Get author's idea by index
(define-read-only (get-author-idea-by-index (author principal) (index uint))
  (ok (map-get? author-ideas { author: author, index: index }))
)

;; Get category idea count
(define-read-only (get-category-count (category (string-ascii 50)))
  (ok (default-to u0 (get count (map-get? category-count { category: category }))))
)

;; Check if user voted
(define-read-only (has-voted (idea-id uint) (voter principal))
  (ok (is-some (map-get? votes { idea-id: idea-id, voter: voter })))
)

;; Get current admin
(define-read-only (get-admin)
  (ok (var-get admin))
)

;; Get idea status as string (helper)
(define-read-only (get-status-name (status-code uint))
  (ok
    (if (is-eq status-code status-pending)
      "pending"
      (if (is-eq status-code status-under-review)
        "under-review"
        (if (is-eq status-code status-approved)
          "approved"
          (if (is-eq status-code status-rejected)
            "rejected"
            "implemented"
          )
        )
      )
    )
  )
)

