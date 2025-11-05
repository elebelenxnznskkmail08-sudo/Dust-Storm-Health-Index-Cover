;; Source Region Tagging Contract
;; Performs back-trajectory analysis to attribute dust events to upwind source regions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-invalid-data (err u301))
(define-constant err-region-not-found (err u302))
(define-constant err-trajectory-not-found (err u303))
(define-constant err-unauthorized (err u304))
(define-constant err-event-not-found (err u305))

;; Data Variables
(define-data-var region-counter uint u0)
(define-data-var trajectory-counter uint u0)
(define-data-var dust-event-counter uint u0)
(define-data-var max-trajectory-age uint u1440)

;; Data Maps
(define-map source-regions
  { region-id: uint }
  {
    name: (string-ascii 50),
    center-latitude: int,
    center-longitude: int,
    radius: uint,
    surface-type: (string-ascii 30),
    aridity-index: uint,
    is-active: bool,
    created-at: uint
  }
)

(define-map trajectory-data
  { trajectory-id: uint }
  {
    receptor-latitude: int,
    receptor-longitude: int,
    trajectory-time: uint,
    source-region-id: uint,
    confidence-score: uint,
    wind-speed-avg: uint,
    transport-height: uint,
    timestamp: uint,
    recorded-by: principal
  }
)

(define-map dust-events
  { event-id: uint }
  {
    receptor-location: (string-ascii 50),
    receptor-latitude: int,
    receptor-longitude: int,
    primary-source-region: uint,
    secondary-source-region: uint,
    event-start: uint,
    event-end: uint,
    pm10-peak: uint,
    attribution-confidence: uint,
    is-verified: bool
  }
)

(define-map region-event-count
  { region-id: uint }
  { total-events: uint, last-event-block: uint }
)

(define-map event-trajectories
  { event-id: uint, trajectory-id: uint }
  { linked: bool }
)

(define-map authorized-analysts
  { analyst: principal }
  { authorized: bool, added-at: uint }
)

;; Authorization Functions
(define-public (add-analyst (analyst principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-analysts
      { analyst: analyst }
      { authorized: true, added-at: burn-block-height }
    ))
  )
)

(define-public (remove-analyst (analyst principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-analysts
      { analyst: analyst }
      { authorized: false, added-at: burn-block-height }
    ))
  )
)

(define-read-only (is-authorized-analyst (analyst principal))
  (default-to false
    (get authorized (map-get? authorized-analysts { analyst: analyst }))
  )
)

;; Source Region Management
(define-public (register-source-region
    (name (string-ascii 50))
    (center-latitude int)
    (center-longitude int)
    (radius uint)
    (surface-type (string-ascii 30))
    (aridity-index uint)
  )
  (let
    ((new-region-id (+ (var-get region-counter) u1)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= aridity-index u100) err-invalid-data)
    (asserts! (> radius u0) err-invalid-data)
    (var-set region-counter new-region-id)
    (ok (map-set source-regions
      { region-id: new-region-id }
      {
        name: name,
        center-latitude: center-latitude,
        center-longitude: center-longitude,
        radius: radius,
        surface-type: surface-type,
        aridity-index: aridity-index,
        is-active: true,
        created-at: burn-block-height
      }
    ))
  )
)

(define-public (update-region-status (region-id uint) (is-active bool))
  (let
    ((region (unwrap! (map-get? source-regions { region-id: region-id }) err-region-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set source-regions
      { region-id: region-id }
      (merge region { is-active: is-active })
    ))
  )
)

;; Trajectory Data Submission
(define-public (submit-trajectory
    (receptor-latitude int)
    (receptor-longitude int)
    (trajectory-time uint)
    (source-region-id uint)
    (confidence-score uint)
    (wind-speed-avg uint)
    (transport-height uint)
  )
  (let
    (
      (new-trajectory-id (+ (var-get trajectory-counter) u1))
      (region (unwrap! (map-get? source-regions { region-id: source-region-id }) err-region-not-found))
    )
    (asserts! (is-authorized-analyst tx-sender) err-unauthorized)
    (asserts! (get is-active region) err-invalid-data)
    (asserts! (<= confidence-score u100) err-invalid-data)
    (asserts! (> trajectory-time u0) err-invalid-data)
    (asserts! (<= trajectory-time u240) err-invalid-data)
    
    (var-set trajectory-counter new-trajectory-id)
    
    (ok (map-set trajectory-data
      { trajectory-id: new-trajectory-id }
      {
        receptor-latitude: receptor-latitude,
        receptor-longitude: receptor-longitude,
        trajectory-time: trajectory-time,
        source-region-id: source-region-id,
        confidence-score: confidence-score,
        wind-speed-avg: wind-speed-avg,
        transport-height: transport-height,
        timestamp: burn-block-height,
        recorded-by: tx-sender
      }
    ))
  )
)

;; Dust Event Attribution
(define-public (register-dust-event
    (receptor-location (string-ascii 50))
    (receptor-latitude int)
    (receptor-longitude int)
    (primary-source-region uint)
    (secondary-source-region uint)
    (event-start uint)
    (event-end uint)
    (pm10-peak uint)
    (attribution-confidence uint)
  )
  (let
    (
      (new-event-id (+ (var-get dust-event-counter) u1))
      (primary-region (unwrap! (map-get? source-regions { region-id: primary-source-region }) err-region-not-found))
    )
    (asserts! (is-authorized-analyst tx-sender) err-unauthorized)
    (asserts! (<= attribution-confidence u100) err-invalid-data)
    (asserts! (< event-start event-end) err-invalid-data)
    
    (var-set dust-event-counter new-event-id)
    
    (map-set dust-events
      { event-id: new-event-id }
      {
        receptor-location: receptor-location,
        receptor-latitude: receptor-latitude,
        receptor-longitude: receptor-longitude,
        primary-source-region: primary-source-region,
        secondary-source-region: secondary-source-region,
        event-start: event-start,
        event-end: event-end,
        pm10-peak: pm10-peak,
        attribution-confidence: attribution-confidence,
        is-verified: false
      }
    )
    
    (match (map-get? region-event-count { region-id: primary-source-region })
      existing
        (map-set region-event-count
          { region-id: primary-source-region }
          {
            total-events: (+ (get total-events existing) u1),
            last-event-block: burn-block-height
          }
        )
      (map-set region-event-count
        { region-id: primary-source-region }
        { total-events: u1, last-event-block: burn-block-height }
      )
    )
    
    (ok new-event-id)
  )
)

(define-public (verify-event (event-id uint))
  (let
    ((event (unwrap! (map-get? dust-events { event-id: event-id }) err-event-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set dust-events
      { event-id: event-id }
      (merge event { is-verified: true })
    ))
  )
)

;; Query Functions
(define-read-only (get-source-region (region-id uint))
  (map-get? source-regions { region-id: region-id })
)

(define-read-only (get-trajectory (trajectory-id uint))
  (map-get? trajectory-data { trajectory-id: trajectory-id })
)

(define-read-only (get-dust-event (event-id uint))
  (map-get? dust-events { event-id: event-id })
)

(define-read-only (get-region-event-count (region-id uint))
  (map-get? region-event-count { region-id: region-id })
)

(define-read-only (get-region-count)
  (var-get region-counter)
)

(define-read-only (get-trajectory-count)
  (var-get trajectory-counter)
)

(define-read-only (get-event-count)
  (var-get dust-event-counter)
)

;; Administrative Functions
(define-public (update-max-trajectory-age (new-age uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set max-trajectory-age new-age))
  )
)
