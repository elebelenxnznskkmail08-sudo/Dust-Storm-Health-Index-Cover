;; Dust Event Payouts Contract
;; Manages parametric insurance policies and automated payouts for dust storm events

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u400))
(define-constant err-invalid-data (err u401))
(define-constant err-policy-not-found (err u402))
(define-constant err-insufficient-funds (err u403))
(define-constant err-policy-expired (err u404))
(define-constant err-policy-not-active (err u405))
(define-constant err-claim-exists (err u406))
(define-constant err-unauthorized (err u407))

;; Data Variables
(define-data-var policy-counter uint u0)
(define-data-var claim-counter uint u0)
(define-data-var total-premiums-collected uint u0)
(define-data-var total-payouts-made uint u0)
(define-data-var minimum-premium uint u1000000)
(define-data-var pm10-trigger-threshold uint u150)
(define-data-var wind-trigger-threshold uint u150)
(define-data-var minimum-event-duration uint u6)

;; Data Maps
(define-map policies
  { policy-id: uint }
  {
    policyholder: principal,
    coverage-amount: uint,
    premium-paid: uint,
    coverage-location: (string-ascii 50),
    location-latitude: int,
    location-longitude: int,
    start-block: uint,
    end-block: uint,
    pm10-threshold: uint,
    wind-threshold: uint,
    is-active: bool,
    created-at: uint
  }
)

(define-map claims
  { claim-id: uint }
  {
    policy-id: uint,
    event-start-block: uint,
    event-end-block: uint,
    max-pm10-reading: uint,
    max-wind-speed: uint,
    event-duration: uint,
    payout-amount: uint,
    is-approved: bool,
    is-paid: bool,
    claimed-at: uint,
    paid-at: uint
  }
)

(define-map policy-claims
  { policy-id: uint, claim-id: uint }
  { exists: bool }
)

(define-map policyholder-policies
  { holder: principal }
  { policy-count: uint, last-policy-id: uint }
)

;; Policy Management Functions
(define-public (create-policy
    (coverage-amount uint)
    (premium uint)
    (coverage-location (string-ascii 50))
    (location-latitude int)
    (location-longitude int)
    (duration-blocks uint)
    (pm10-threshold uint)
    (wind-threshold uint)
  )
  (let
    (
      (new-policy-id (+ (var-get policy-counter) u1))
      (end-block (+ burn-block-height duration-blocks))
    )
    (asserts! (>= premium (var-get minimum-premium)) err-invalid-data)
    (asserts! (> coverage-amount u0) err-invalid-data)
    (asserts! (> duration-blocks u0) err-invalid-data)
    (asserts! (> pm10-threshold u0) err-invalid-data)
    (asserts! (> wind-threshold u0) err-invalid-data)
    
    (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
    
    (var-set policy-counter new-policy-id)
    (var-set total-premiums-collected (+ (var-get total-premiums-collected) premium))
    
    (map-set policies
      { policy-id: new-policy-id }
      {
        policyholder: tx-sender,
        coverage-amount: coverage-amount,
        premium-paid: premium,
        coverage-location: coverage-location,
        location-latitude: location-latitude,
        location-longitude: location-longitude,
        start-block: burn-block-height,
        end-block: end-block,
        pm10-threshold: pm10-threshold,
        wind-threshold: wind-threshold,
        is-active: true,
        created-at: burn-block-height
      }
    )
    
    (match (map-get? policyholder-policies { holder: tx-sender })
      existing
        (map-set policyholder-policies
          { holder: tx-sender }
          {
            policy-count: (+ (get policy-count existing) u1),
            last-policy-id: new-policy-id
          }
        )
      (map-set policyholder-policies
        { holder: tx-sender }
        { policy-count: u1, last-policy-id: new-policy-id }
      )
    )
    
    (ok new-policy-id)
  )
)

(define-public (cancel-policy (policy-id uint))
  (let
    ((policy (unwrap! (map-get? policies { policy-id: policy-id }) err-policy-not-found)))
    (asserts! (is-eq tx-sender (get policyholder policy)) err-unauthorized)
    (asserts! (get is-active policy) err-policy-not-active)
    (asserts! (< burn-block-height (get end-block policy)) err-policy-expired)
    
    (ok (map-set policies
      { policy-id: policy-id }
      (merge policy { is-active: false })
    ))
  )
)

;; Claim Processing Functions
(define-public (submit-claim
    (policy-id uint)
    (event-start-block uint)
    (event-end-block uint)
    (max-pm10-reading uint)
    (max-wind-speed uint)
  )
  (let
    (
      (new-claim-id (+ (var-get claim-counter) u1))
      (policy (unwrap! (map-get? policies { policy-id: policy-id }) err-policy-not-found))
      (event-duration (- event-end-block event-start-block))
    )
    (asserts! (is-eq tx-sender (get policyholder policy)) err-unauthorized)
    (asserts! (get is-active policy) err-policy-not-active)
    (asserts! (>= burn-block-height (get start-block policy)) err-invalid-data)
    (asserts! (<= burn-block-height (get end-block policy)) err-policy-expired)
    (asserts! (< event-start-block event-end-block) err-invalid-data)
    (asserts! (>= event-start-block (get start-block policy)) err-invalid-data)
    (asserts! (<= event-end-block (get end-block policy)) err-invalid-data)
    (asserts! (>= max-pm10-reading (get pm10-threshold policy)) err-invalid-data)
    (asserts! (>= max-wind-speed (get wind-threshold policy)) err-invalid-data)
    (asserts! (>= event-duration (var-get minimum-event-duration)) err-invalid-data)
    
    (var-set claim-counter new-claim-id)
    
    (map-set claims
      { claim-id: new-claim-id }
      {
        policy-id: policy-id,
        event-start-block: event-start-block,
        event-end-block: event-end-block,
        max-pm10-reading: max-pm10-reading,
        max-wind-speed: max-wind-speed,
        event-duration: event-duration,
        payout-amount: (get coverage-amount policy),
        is-approved: true,
        is-paid: false,
        claimed-at: burn-block-height,
        paid-at: u0
      }
    )
    
    (map-set policy-claims
      { policy-id: policy-id, claim-id: new-claim-id }
      { exists: true }
    )
    
    (try! (process-payout new-claim-id))
    
    (ok new-claim-id)
  )
)

(define-private (process-payout (claim-id uint))
  (let
    (
      (claim (unwrap! (map-get? claims { claim-id: claim-id }) err-policy-not-found))
      (policy (unwrap! (map-get? policies { policy-id: (get policy-id claim) }) err-policy-not-found))
      (payout-amount (get payout-amount claim))
    )
    (asserts! (get is-approved claim) err-unauthorized)
    (asserts! (not (get is-paid claim)) err-claim-exists)
    
    (try! (as-contract (stx-transfer? payout-amount tx-sender (get policyholder policy))))
    
    (var-set total-payouts-made (+ (var-get total-payouts-made) payout-amount))
    
    (map-set claims
      { claim-id: claim-id }
      (merge claim { is-paid: true, paid-at: burn-block-height })
    )
    
    (map-set policies
      { policy-id: (get policy-id claim) }
      (merge policy { is-active: false })
    )
    
    (ok true)
  )
)

;; Query Functions
(define-read-only (get-policy (policy-id uint))
  (map-get? policies { policy-id: policy-id })
)

(define-read-only (get-claim (claim-id uint))
  (map-get? claims { claim-id: claim-id })
)

(define-read-only (get-policyholder-info (holder principal))
  (map-get? policyholder-policies { holder: holder })
)

(define-read-only (is-policy-active (policy-id uint))
  (match (map-get? policies { policy-id: policy-id })
    policy
      (and
        (get is-active policy)
        (>= burn-block-height (get start-block policy))
        (<= burn-block-height (get end-block policy))
      )
    false
  )
)

(define-read-only (get-policy-count)
  (var-get policy-counter)
)

(define-read-only (get-claim-count)
  (var-get claim-counter)
)

(define-read-only (get-total-premiums)
  (var-get total-premiums-collected)
)

(define-read-only (get-total-payouts)
  (var-get total-payouts-made)
)

(define-read-only (get-contract-stats)
  {
    total-policies: (var-get policy-counter),
    total-claims: (var-get claim-counter),
    premiums-collected: (var-get total-premiums-collected),
    payouts-made: (var-get total-payouts-made),
    net-balance: (- (var-get total-premiums-collected) (var-get total-payouts-made))
  }
)

;; Administrative Functions
(define-public (update-minimum-premium (new-minimum uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set minimum-premium new-minimum))
  )
)

(define-public (update-pm10-trigger (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set pm10-trigger-threshold new-threshold))
  )
)

(define-public (update-wind-trigger (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set wind-trigger-threshold new-threshold))
  )
)

(define-public (update-minimum-duration (new-duration uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set minimum-event-duration new-duration))
  )
)

(define-public (withdraw-excess-funds (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
    (ok true)
  )
)
