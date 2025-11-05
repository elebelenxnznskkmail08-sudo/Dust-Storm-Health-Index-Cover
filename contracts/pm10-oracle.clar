;; PM10 Oracle Contract
;; Manages PM10 concentration data from environmental monitoring networks
;; Integrates ground stations, satellite AOD, and lidar measurements

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-invalid-data (err u101))
(define-constant err-reading-not-found (err u102))
(define-constant err-station-exists (err u103))
(define-constant err-station-not-found (err u104))
(define-constant err-unauthorized (err u105))

;; Data Variables
(define-data-var reading-counter uint u0)
(define-data-var station-counter uint u0)
(define-data-var pm10-threshold uint u150) ;; WHO 24-hour guideline in ug/m3
(define-data-var data-quality-threshold uint u75) ;; minimum quality score (0-100)

;; Data Maps
(define-map monitoring-stations
  { station-id: uint }
  {
    name: (string-ascii 50),
    latitude: int,
    longitude: int,
    elevation: uint,
    station-type: (string-ascii 20),
    is-active: bool,
    created-at: uint
  }
)

(define-map pm10-readings
  { reading-id: uint }
  {
    station-id: uint,
    pm10-value: uint,
    aod-value: uint, ;; Aerosol Optical Depth * 1000
    lidar-profile: uint, ;; Vertical concentration index
    quality-score: uint,
    timestamp: uint,
    recorded-by: principal
  }
)

(define-map station-latest-reading
  { station-id: uint }
  { reading-id: uint }
)

(define-map authorized-data-providers
  { provider: principal }
  { authorized: bool, added-at: uint }
)

(define-map daily-max-pm10
  { station-id: uint, date: uint }
  { max-pm10: uint, reading-id: uint }
)

;; Authorization Functions
(define-public (add-data-provider (provider principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-data-providers
      { provider: provider }
      { authorized: true, added-at: burn-block-height }
    ))
  )
)

(define-public (remove-data-provider (provider principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-data-providers
      { provider: provider }
      { authorized: false, added-at: burn-block-height }
    ))
  )
)

(define-read-only (is-authorized-provider (provider principal))
  (default-to false
    (get authorized (map-get? authorized-data-providers { provider: provider }))
  )
)

;; Station Management Functions
(define-public (register-station
    (name (string-ascii 50))
    (latitude int)
    (longitude int)
    (elevation uint)
    (station-type (string-ascii 20))
  )
  (let
    (
      (new-station-id (+ (var-get station-counter) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set station-counter new-station-id)
    (ok (map-set monitoring-stations
      { station-id: new-station-id }
      {
        name: name,
        latitude: latitude,
        longitude: longitude,
        elevation: elevation,
        station-type: station-type,
        is-active: true,
        created-at: burn-block-height
      }
    ))
  )
)

(define-public (update-station-status (station-id uint) (is-active bool))
  (let
    (
      (station (unwrap! (map-get? monitoring-stations { station-id: station-id }) err-station-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set monitoring-stations
      { station-id: station-id }
      (merge station { is-active: is-active })
    ))
  )
)

;; Data Recording Functions
(define-public (submit-pm10-reading
    (station-id uint)
    (pm10-value uint)
    (aod-value uint)
    (lidar-profile uint)
    (quality-score uint)
  )
  (let
    (
      (new-reading-id (+ (var-get reading-counter) u1))
      (station (unwrap! (map-get? monitoring-stations { station-id: station-id }) err-station-not-found))
      (date-key (/ burn-block-height u144)) ;; Approximate daily blocks
    )
    (asserts! (is-authorized-provider tx-sender) err-unauthorized)
    (asserts! (get is-active station) err-invalid-data)
    (asserts! (>= quality-score (var-get data-quality-threshold)) err-invalid-data)
    (asserts! (<= pm10-value u5000) err-invalid-data) ;; Max reasonable PM10 value
    
    (var-set reading-counter new-reading-id)
    
    (map-set pm10-readings
      { reading-id: new-reading-id }
      {
        station-id: station-id,
        pm10-value: pm10-value,
        aod-value: aod-value,
        lidar-profile: lidar-profile,
        quality-score: quality-score,
        timestamp: burn-block-height,
        recorded-by: tx-sender
      }
    )
    
    (map-set station-latest-reading
      { station-id: station-id }
      { reading-id: new-reading-id }
    )
    
    ;; Update daily maximum if applicable
    (match (map-get? daily-max-pm10 { station-id: station-id, date: date-key })
      existing-max
        (if (> pm10-value (get max-pm10 existing-max))
          (map-set daily-max-pm10
            { station-id: station-id, date: date-key }
            { max-pm10: pm10-value, reading-id: new-reading-id }
          )
          true
        )
      (map-set daily-max-pm10
        { station-id: station-id, date: date-key }
        { max-pm10: pm10-value, reading-id: new-reading-id }
      )
    )
    
    (ok new-reading-id)
  )
)

;; Query Functions
(define-read-only (get-station-info (station-id uint))
  (map-get? monitoring-stations { station-id: station-id })
)

(define-read-only (get-reading (reading-id uint))
  (map-get? pm10-readings { reading-id: reading-id })
)

(define-read-only (get-latest-reading (station-id uint))
  (match (map-get? station-latest-reading { station-id: station-id })
    latest
      (map-get? pm10-readings { reading-id: (get reading-id latest) })
    none
  )
)

(define-read-only (get-daily-max (station-id uint) (date uint))
  (map-get? daily-max-pm10 { station-id: station-id, date: date })
)

(define-read-only (check-pm10-exceedance (station-id uint))
  (match (get-latest-reading station-id)
    reading
      (>= (get pm10-value reading) (var-get pm10-threshold))
    false
  )
)

(define-read-only (get-pm10-threshold)
  (var-get pm10-threshold)
)

(define-read-only (get-station-count)
  (var-get station-counter)
)

(define-read-only (get-reading-count)
  (var-get reading-counter)
)

;; Administrative Functions
(define-public (update-pm10-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-threshold u0) err-invalid-data)
    (ok (var-set pm10-threshold new-threshold))
  )
)

(define-public (update-quality-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-threshold u100) err-invalid-data)
    (ok (var-set data-quality-threshold new-threshold))
  )
)
