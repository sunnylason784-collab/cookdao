;; CookDAO Funding Manager Contract
;; Manages community funding campaigns for clean cooking stoves

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-CAMPAIGN-NOT-FOUND (err u101))
(define-constant ERR-CAMPAIGN-INACTIVE (err u102))
(define-constant ERR-INVALID-AMOUNT (err u103))
(define-constant ERR-GOAL-REACHED (err u104))
(define-constant ERR-INSUFFICIENT-FUNDS (err u105))
(define-constant ERR-CAMPAIGN-EXPIRED (err u106))
(define-constant ERR-WITHDRAWAL-FAILED (err u107))
(define-constant ERR-ALREADY-EXISTS (err u108))

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Global campaign counter
(define-data-var campaign-counter uint u0)

;; Platform fee percentage (in basis points, e.g., 200 = 2%)
(define-data-var platform-fee uint u200)

;; Total platform fees collected
(define-data-var total-platform-fees uint u0)

;; Campaign data structure
(define-map campaigns
  uint
  {
    beneficiary: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    funding-goal: uint,
    current-funding: uint,
    deadline: uint,
    is-active: bool,
    is-completed: bool,
    created-at: uint,
    stove-type: (string-ascii 50),
    location: (string-ascii 100)
  }
)

;; Contributors to campaigns
(define-map campaign-contributors
  { campaign-id: uint, contributor: principal }
  {
    amount: uint,
    contributed-at: uint
  }
)

;; Total contributions by contributor across all campaigns
(define-map contributor-totals
  principal
  {
    total-contributed: uint,
    campaigns-supported: uint,
    first-contribution: uint
  }
)

;; Campaign funding history
(define-map funding-history
  uint
  {
    campaign-id: uint,
    contributor: principal,
    amount: uint,
    timestamp: uint,
    transaction-id: uint
  }
)

;; Funding transaction counter
(define-data-var funding-tx-counter uint u0)

;; Public function: Create new funding campaign
(define-public (create-campaign
  (beneficiary principal)
  (title (string-ascii 100))
  (description (string-ascii 500))
  (funding-goal uint)
  (duration-days uint)
  (stove-type (string-ascii 50))
  (location (string-ascii 100))
)
  (let 
    (
      (campaign-id (+ (var-get campaign-counter) u1))
      (deadline (+ stacks-block-height (* duration-days u144))) ;; Approx blocks per day
    )
    
    ;; Validation
    (asserts! (> funding-goal u0) ERR-INVALID-AMOUNT)
    (asserts! (> duration-days u0) ERR-INVALID-AMOUNT)
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    
    ;; Create the campaign
    (map-set campaigns
      campaign-id
      {
        beneficiary: beneficiary,
        title: title,
        description: description,
        funding-goal: funding-goal,
        current-funding: u0,
        deadline: deadline,
        is-active: true,
        is-completed: false,
        created-at: stacks-block-height,
        stove-type: stove-type,
        location: location
      }
    )
    
    ;; Update campaign counter
    (var-set campaign-counter campaign-id)
    
    (ok campaign-id)
  )
)

;; Public function: Contribute to campaign
(define-public (contribute-to-campaign (campaign-id uint) (amount uint))
  (let 
    (
      (campaign (unwrap! (map-get? campaigns campaign-id) ERR-CAMPAIGN-NOT-FOUND))
      (contributor tx-sender)
      (current-funding (get current-funding campaign))
      (new-funding (+ current-funding amount))
      (funding-goal (get funding-goal campaign))
      (platform-fee-amount (/ (* amount (var-get platform-fee)) u10000))
      (net-contribution (- amount platform-fee-amount))
      (tx-id (+ (var-get funding-tx-counter) u1))
    )
    
    ;; Validation
    (asserts! (get is-active campaign) ERR-CAMPAIGN-INACTIVE)
    (asserts! (< stacks-block-height (get deadline campaign)) ERR-CAMPAIGN-EXPIRED)
    (asserts! (< current-funding funding-goal) ERR-GOAL-REACHED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (>= (stx-get-balance contributor) amount) ERR-INSUFFICIENT-FUNDS)
    
    ;; Process payment
    (try! (stx-transfer? net-contribution contributor (var-get contract-owner)))
    (try! (stx-transfer? platform-fee-amount contributor (var-get contract-owner)))
    
    ;; Update campaign funding
    (map-set campaigns
      campaign-id
      (merge campaign {
        current-funding: new-funding
      })
    )
    
    ;; Record contribution
    (map-set campaign-contributors
      { campaign-id: campaign-id, contributor: contributor }
      {
        amount: (+ (default-to u0 (get amount (map-get? campaign-contributors { campaign-id: campaign-id, contributor: contributor }))) amount),
        contributed-at: stacks-block-height
      }
    )
    
    ;; Update contributor totals
    (let ((contributor-data (default-to 
                              { total-contributed: u0, campaigns-supported: u0, first-contribution: stacks-block-height }
                              (map-get? contributor-totals contributor))))
      (map-set contributor-totals
        contributor
        {
          total-contributed: (+ (get total-contributed contributor-data) amount),
          campaigns-supported: (+ (get campaigns-supported contributor-data) u1),
          first-contribution: (get first-contribution contributor-data)
        }
      )
    )
    
    ;; Record funding history
    (map-set funding-history
      tx-id
      {
        campaign-id: campaign-id,
        contributor: contributor,
        amount: amount,
        timestamp: stacks-block-height,
        transaction-id: tx-id
      }
    )
    
    ;; Update counters
    (var-set funding-tx-counter tx-id)
    (var-set total-platform-fees (+ (var-get total-platform-fees) platform-fee-amount))
    
    ;; Check if goal is reached
    (if (>= new-funding funding-goal)
      (map-set campaigns
        campaign-id
        (merge campaign {
          current-funding: new-funding,
          is-completed: true
        })
      )
      true
    )
    
    (ok tx-id)
  )
)

;; Public function: Withdraw funds (admin only)
(define-public (withdraw-campaign-funds (campaign-id uint) (recipient principal))
  (let 
    (
      (campaign (unwrap! (map-get? campaigns campaign-id) ERR-CAMPAIGN-NOT-FOUND))
      (funding-amount (get current-funding campaign))
    )
    
    ;; Only contract owner can withdraw
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (get is-completed campaign) ERR-CAMPAIGN-INACTIVE)
    (asserts! (> funding-amount u0) ERR-INVALID-AMOUNT)
    
    ;; Transfer funds to recipient
    (try! (as-contract (stx-transfer? funding-amount tx-sender recipient)))
    
    ;; Mark campaign as withdrawn
    (map-set campaigns
      campaign-id
      (merge campaign {
        current-funding: u0,
        is-active: false
      })
    )
    
    (ok true)
  )
)

;; Public function: Update campaign status (admin only)
(define-public (toggle-campaign-status (campaign-id uint))
  (let ((campaign (unwrap! (map-get? campaigns campaign-id) ERR-CAMPAIGN-NOT-FOUND)))
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    
    (map-set campaigns
      campaign-id
      (merge campaign {
        is-active: (not (get is-active campaign))
      })
    )
    
    (ok true)
  )
)

;; Read-only function: Get campaign details
(define-read-only (get-campaign-details (campaign-id uint))
  (map-get? campaigns campaign-id)
)

;; Read-only function: Get campaign funding progress
(define-read-only (get-campaign-progress (campaign-id uint))
  (match (map-get? campaigns campaign-id)
    campaign
      (let 
        (
          (current (get current-funding campaign))
          (goal (get funding-goal campaign))
          (percentage (if (> goal u0) (/ (* current u10000) goal) u0))
        )
        (some {
          current-funding: current,
          funding-goal: goal,
          percentage-funded: percentage,
          is-completed: (get is-completed campaign),
          days-remaining: (if (> (get deadline campaign) stacks-block-height)
                           (/ (- (get deadline campaign) stacks-block-height) u144)
                           u0)
        })
      )
    none
  )
)

;; Read-only function: Get contributor information
(define-read-only (get-contributor-info (contributor principal))
  (map-get? contributor-totals contributor)
)

;; Read-only function: Get contribution to specific campaign
(define-read-only (get-campaign-contribution (campaign-id uint) (contributor principal))
  (map-get? campaign-contributors { campaign-id: campaign-id, contributor: contributor })
)

;; Read-only function: Get platform statistics
(define-read-only (get-platform-stats)
  {
    total-campaigns: (var-get campaign-counter),
    total-platform-fees: (var-get total-platform-fees),
    platform-fee-rate: (var-get platform-fee)
  }
)

;; Read-only function: Get funding transaction details
(define-read-only (get-funding-transaction (tx-id uint))
  (map-get? funding-history tx-id)
)

;; Read-only function: Check if campaign is active and accepting funds
(define-read-only (is-campaign-fundable (campaign-id uint))
  (match (map-get? campaigns campaign-id)
    campaign
      (and 
        (get is-active campaign)
        (< stacks-block-height (get deadline campaign))
        (< (get current-funding campaign) (get funding-goal campaign))
        (not (get is-completed campaign))
      )
    false
  )
)

;; Public function: Set platform fee (admin only)
(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-fee u1000) ERR-INVALID-AMOUNT) ;; Max 10%
    (var-set platform-fee new-fee)
    (ok true)
  )
)
