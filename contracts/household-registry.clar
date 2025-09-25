;; CookDAO Household Registry Contract
;; Manages household applications and clean stove allocations

;; Error constants
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-HOUSEHOLD-NOT-FOUND (err u201))
(define-constant ERR-ALREADY-REGISTERED (err u202))
(define-constant ERR-INVALID-STATUS (err u203))
(define-constant ERR-STOVE-NOT-AVAILABLE (err u204))
(define-constant ERR-ALLOCATION-EXISTS (err u205))
(define-constant ERR-INVALID-DATA (err u206))
(define-constant ERR-STOVE-NOT-FOUND (err u207))

;; Application status constants
(define-constant STATUS-PENDING u1)
(define-constant STATUS-APPROVED u2)
(define-constant STATUS-REJECTED u3)
(define-constant STATUS-FUNDED u4)
(define-constant STATUS-COMPLETED u5)

;; Contract owner
(define-data-var contract-owner principal tx-sender)

;; Global counters
(define-data-var household-counter uint u0)
(define-data-var stove-model-counter uint u0)
(define-data-var allocation-counter uint u0)

;; Total statistics
(define-data-var total-funded-households uint u0)
(define-data-var total-stoves-allocated uint u0)

;; Household applications
(define-map household-applications
  uint
  {
    applicant: principal,
    household-head: (string-ascii 100),
    location: (string-ascii 100),
    family-size: uint,
    current-cooking-method: (string-ascii 100),
    monthly-fuel-cost: uint,
    application-status: uint,
    verified-by: (optional principal),
    applied-at: uint,
    verified-at: (optional uint),
    priority-score: uint,
    contact-info: (string-ascii 200)
  }
)

;; Clean stove models catalog
(define-map stove-models
  uint
  {
    model-name: (string-ascii 100),
    manufacturer: (string-ascii 100),
    cost: uint,
    efficiency-rating: uint,
    fuel-type: (string-ascii 50),
    installation-required: bool,
    warranty-months: uint,
    is-available: bool,
    total-units: uint,
    allocated-units: uint
  }
)

;; Stove allocations to households
(define-map stove-allocations
  uint
  {
    household-id: uint,
    stove-model-id: uint,
    allocated-by: principal,
    allocated-at: uint,
    installation-date: (optional uint),
    installation-status: (string-ascii 20),
    funding-campaign-id: (optional uint),
    delivery-address: (string-ascii 200)
  }
)

;; Impact tracking for allocated stoves
(define-map impact-metrics
  uint ;; allocation-id
  {
    co2-reduction-kg-per-year: uint,
    fuel-savings-percent: uint,
    estimated-health-benefit-score: uint,
    usage-frequency: (string-ascii 20),
    maintenance-status: (string-ascii 20),
    last-updated: uint
  }
)

;; Public function: Register household application
(define-public (register-household
  (household-head (string-ascii 100))
  (location (string-ascii 100))
  (family-size uint)
  (current-cooking-method (string-ascii 100))
  (monthly-fuel-cost uint)
  (contact-info (string-ascii 200))
)
  (let 
    (
      (household-id (+ (var-get household-counter) u1))
      (priority-score (calculate-priority-score family-size monthly-fuel-cost))
    )
    
    ;; Validation
    (asserts! (> family-size u0) ERR-INVALID-DATA)
    (asserts! (> monthly-fuel-cost u0) ERR-INVALID-DATA)
    
    ;; Note: In a production system, we would check for duplicate registrations
    ;; For simplicity, we skip this check in this implementation
    
    ;; Create household application
    (map-set household-applications
      household-id
      {
        applicant: tx-sender,
        household-head: household-head,
        location: location,
        family-size: family-size,
        current-cooking-method: current-cooking-method,
        monthly-fuel-cost: monthly-fuel-cost,
        application-status: STATUS-PENDING,
        verified-by: none,
        applied-at: stacks-block-height,
        verified-at: none,
        priority-score: priority-score,
        contact-info: contact-info
      }
    )
    
    ;; Update counter
    (var-set household-counter household-id)
    
    (ok household-id)
  )
)

;; Public function: Verify household application (admin only)
(define-public (verify-household (household-id uint) (approve bool))
  (let ((household (unwrap! (map-get? household-applications household-id) ERR-HOUSEHOLD-NOT-FOUND)))
    ;; Only contract owner can verify
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get application-status household) STATUS-PENDING) ERR-INVALID-STATUS)
    
    (map-set household-applications
      household-id
      (merge household {
        application-status: (if approve STATUS-APPROVED STATUS-REJECTED),
        verified-by: (some tx-sender),
        verified-at: (some stacks-block-height)
      })
    )
    
    (ok approve)
  )
)

;; Public function: Add stove model (admin only)
(define-public (add-stove-model
  (model-name (string-ascii 100))
  (manufacturer (string-ascii 100))
  (cost uint)
  (efficiency-rating uint)
  (fuel-type (string-ascii 50))
  (installation-required bool)
  (warranty-months uint)
  (total-units uint)
)
  (let ((model-id (+ (var-get stove-model-counter) u1)))
    ;; Only admin can add stove models
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (> cost u0) ERR-INVALID-DATA)
    (asserts! (> total-units u0) ERR-INVALID-DATA)
    (asserts! (<= efficiency-rating u100) ERR-INVALID-DATA)
    
    (map-set stove-models
      model-id
      {
        model-name: model-name,
        manufacturer: manufacturer,
        cost: cost,
        efficiency-rating: efficiency-rating,
        fuel-type: fuel-type,
        installation-required: installation-required,
        warranty-months: warranty-months,
        is-available: true,
        total-units: total-units,
        allocated-units: u0
      }
    )
    
    (var-set stove-model-counter model-id)
    (ok model-id)
  )
)

;; Public function: Allocate stove to household (admin only)
(define-public (allocate-stove
  (household-id uint)
  (stove-model-id uint)
  (delivery-address (string-ascii 200))
  (funding-campaign-id (optional uint))
)
  (let 
    (
      (household (unwrap! (map-get? household-applications household-id) ERR-HOUSEHOLD-NOT-FOUND))
      (stove-model (unwrap! (map-get? stove-models stove-model-id) ERR-STOVE-NOT-FOUND))
      (allocation-id (+ (var-get allocation-counter) u1))
    )
    
    ;; Authorization and validation
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get application-status household) STATUS-APPROVED) ERR-INVALID-STATUS)
    (asserts! (get is-available stove-model) ERR-STOVE-NOT-AVAILABLE)
    (asserts! (< (get allocated-units stove-model) (get total-units stove-model)) ERR-STOVE-NOT-AVAILABLE)
    
    ;; Create allocation
    (map-set stove-allocations
      allocation-id
      {
        household-id: household-id,
        stove-model-id: stove-model-id,
        allocated-by: tx-sender,
        allocated-at: stacks-block-height,
        installation-date: none,
        installation-status: "pending",
        funding-campaign-id: funding-campaign-id,
        delivery-address: delivery-address
      }
    )
    
    ;; Update household status
    (map-set household-applications
      household-id
      (merge household { application-status: STATUS-FUNDED })
    )
    
    ;; Update stove model allocated units
    (map-set stove-models
      stove-model-id
      (merge stove-model { 
        allocated-units: (+ (get allocated-units stove-model) u1)
      })
    )
    
    ;; Initialize impact metrics
    (map-set impact-metrics
      allocation-id
      {
        co2-reduction-kg-per-year: (* (get efficiency-rating stove-model) u10), ;; Simplified calculation
        fuel-savings-percent: (get efficiency-rating stove-model),
        estimated-health-benefit-score: u75, ;; Default score
        usage-frequency: "not-tracked",
        maintenance-status: "new",
        last-updated: stacks-block-height
      }
    )
    
    ;; Update counters
    (var-set allocation-counter allocation-id)
    (var-set total-stoves-allocated (+ (var-get total-stoves-allocated) u1))
    (var-set total-funded-households (+ (var-get total-funded-households) u1))
    
    (ok allocation-id)
  )
)

;; Public function: Update installation status (admin only)
(define-public (update-installation-status 
  (allocation-id uint) 
  (status (string-ascii 20))
  (installation-date (optional uint))
)
  (let ((allocation (unwrap! (map-get? stove-allocations allocation-id) ERR-ALLOCATION-EXISTS)))
    (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-NOT-AUTHORIZED)
    
    (map-set stove-allocations
      allocation-id
      (merge allocation {
        installation-status: status,
        installation-date: installation-date
      })
    )
    
    ;; Update household status if installed
    (if (is-eq status "completed")
      (let ((household-id (get household-id allocation)))
        (match (map-get? household-applications household-id)
          household-data
            (map-set household-applications
              household-id
              (merge household-data { application-status: STATUS-COMPLETED })
            )
          false
        )
      )
      true
    )
    
    (ok true)
  )
)

;; Read-only function: Get household application details
(define-read-only (get-household-details (household-id uint))
  (map-get? household-applications household-id)
)

;; Read-only function: Get stove model details
(define-read-only (get-stove-model-details (model-id uint))
  (map-get? stove-models model-id)
)

;; Read-only function: Get allocation details
(define-read-only (get-allocation-details (allocation-id uint))
  (map-get? stove-allocations allocation-id)
)

;; Read-only function: Get impact metrics
(define-read-only (get-impact-metrics (allocation-id uint))
  (map-get? impact-metrics allocation-id)
)

;; Read-only function: Get registry statistics
(define-read-only (get-registry-stats)
  {
    total-applications: (var-get household-counter),
    total-stove-models: (var-get stove-model-counter),
    total-allocations: (var-get allocation-counter),
    total-funded-households: (var-get total-funded-households),
    total-stoves-allocated: (var-get total-stoves-allocated)
  }
)

;; Private function: Calculate priority score based on family size and fuel cost
(define-private (calculate-priority-score (family-size uint) (monthly-fuel-cost uint))
  (let 
    (
      (size-score (if (> family-size u5) u50 (* family-size u10)))
      (cost-score (if (> monthly-fuel-cost u100) u50 (/ monthly-fuel-cost u2)))
    )
    (+ size-score cost-score)
  )
)

;; Read-only function: Find household by applicant (simplified)
(define-read-only (find-household-by-applicant-simple (applicant principal))
  ;; Simplified implementation - in production this would iterate through all households
  ;; For now, returns none to avoid circular dependencies
  none
)

;; Read-only function: Check if stove model is available
(define-read-only (is-stove-available (model-id uint))
  (match (map-get? stove-models model-id)
    stove-data
      (and 
        (get is-available stove-data)
        (< (get allocated-units stove-data) (get total-units stove-data))
      )
    false
  )
)

;; Read-only function: Get household priority score
(define-read-only (get-household-priority (household-id uint))
  (match (map-get? household-applications household-id)
    household-data (some (get priority-score household-data))
    none
  )
)
