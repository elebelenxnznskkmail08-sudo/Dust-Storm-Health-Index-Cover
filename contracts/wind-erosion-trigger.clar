;; Wind Erosion Trigger Contract
;; Monitors wind conditions and soil states to detect dust mobilization events

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-invalid-data (err u201))
(define-constant err-location-not-found (err u202))
(define-constant err-unauthorized (err u203))

;; Data Variables
(define-data-var location-counter uint u0)
(define-data-var wind-reading-counter uint u0)
(define-data-var erosion-event-counter uint u0)
(define-data-var wind-speed-threshold uint u25)
(define-data-var gust-threshold uint u150)
(define-data-var soil-moisture-threshold uint u15)

;; Data Maps
(define-map monitoring-locations
  { location-id: uint }
  {
    name: (string-ascii 50),
    latitude: int,
    longitude: int,
    soil-type: (string-ascii 30),
    vegetation-cover: uint,
    is-active: bool,
    created-at: uint
  }
)

(define-map wind-readings
  { reading-id: uint }
  {
    location-id: uint,
    wind-speed: uint,
    gust-speed: uint,
    wind-direction: uint,
    soil-moisture: uint,
    temperature: int,
    timestamp: uint,
    recorded-by: principal
  }
)

(define-map location-latest-reading
  { location-id: uint }
  { reading-id: uint }
)

(define-map erosion-events
  { event-id: uint }
  {
    location-id: uint,
    start-block: uint,
    end-block: uint,
    max-wind-speed: uint,
    max-gust: uint,
    avg-soil-moisture: uint,
    duration-blocks: uint,
    is-active: bool,
    severity-score: uint
  }
)

(define-map active-erosion-events
  { location-id: uint }
  { event-id: uint, started-at: uint }
)

(define-map authorized-weather-stations
  { station: principal }
  { authorized: bool, added-at: uint }
)

;; Authorization Functions
(define-public (add-weather-station (station principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-weather-stations
      { station: station }
      { authorized: true, added-at: burn-block-height }
    ))
  )
)

(define-public (remove-weather-station (station principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-weather-stations
      { station: station }
      { authorized: false, added-at: burn-block-height }
    ))
  )
)

(define-read-only (is-authorized-station (station principal))
  (default-to false
    (get authorized (map-get? authorized-weather-stations { station: station }))
  )
)

;; Location Management
(define-public (register-location
    (name (string-ascii 50))
    (latitude int)
    (longitude int)
    (soil-type (string-ascii 30))
    (vegetation-cover uint)
  )
  (let
    ((new-location-id (+ (var-get location-counter) u1)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= vegetation-cover u100) err-invalid-data)
    (var-set location-counter new-location-id)
    (ok (map-set monitoring-locations
      { location-id: new-location-id }
      {
        name: name,
        latitude: latitude,
        longitude: longitude,
        soil-type: soil-type,
        vegetation-cover: vegetation-cover,
        is-active: true,
        created-at: burn-block-height
      }
    ))
  )
)

(define-public (update-location-status (location-id uint) (is-active bool))
  (let
    ((location (unwrap! (map-get? monitoring-locations { location-id: location-id }) err-location-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set monitoring-locations
      { location-id: location-id }
      (merge location { is-active: is-active })
    ))
  )
)

;; Wind Data Recording
(define-public (submit-wind-reading
    (location-id uint)
    (wind-speed uint)
    (gust-speed uint)
    (wind-direction uint)
    (soil-moisture uint)
    (temperature int)
  )
  (let
    (
      (new-reading-id (+ (var-get wind-reading-counter) u1))
      (location (unwrap! (map-get? monitoring-locations { location-id: location-id }) err-location-not-found))
    )
    (asserts! (is-authorized-station tx-sender) err-unauthorized)
    (asserts! (get is-active location) err-invalid-data)
    (asserts! (<= wind-direction u360) err-invalid-data)
    (asserts! (<= soil-moisture u100) err-invalid-data)
    (asserts! (<= wind-speed u1000) err-invalid-data)
    
    (var-set wind-reading-counter new-reading-id)
    
    (map-set wind-readings
      { reading-id: new-reading-id }
      {
        location-id: location-id,
        wind-speed: wind-speed,
        gust-speed: gust-speed,
        wind-direction: wind-direction,
        soil-moisture: soil-moisture,
        temperature: temperature,
        timestamp: burn-block-height,
        recorded-by: tx-sender
      }
    )
    
    (map-set location-latest-reading
      { location-id: location-id }
      { reading-id: new-reading-id }
    )
    
    (ok new-reading-id)
  )
)

;; Query Functions
(define-read-only (get-location-info (location-id uint))
  (map-get? monitoring-locations { location-id: location-id })
)

(define-read-only (get-wind-reading (reading-id uint))
  (map-get? wind-readings { reading-id: reading-id })
)

(define-read-only (get-latest-reading (location-id uint))
  (match (map-get? location-latest-reading { location-id: location-id })
    latest
      (map-get? wind-readings { reading-id: (get reading-id latest) })
    none
  )
)

(define-read-only (get-erosion-event (event-id uint))
  (map-get? erosion-events { event-id: event-id })
)

(define-read-only (get-active-event (location-id uint))
  (match (map-get? active-erosion-events { location-id: location-id })
    active
      (map-get? erosion-events { event-id: (get event-id active) })
    none
  )
)

(define-read-only (check-erosion-trigger (location-id uint))
  (is-some (map-get? active-erosion-events { location-id: location-id }))
)

(define-read-only (get-location-count)
  (var-get location-counter)
)

(define-read-only (get-event-count)
  (var-get erosion-event-counter)
)

(define-read-only (get-reading-count)
  (var-get wind-reading-counter)
)

;; Administrative Functions
(define-public (update-wind-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set wind-speed-threshold new-threshold))
  )
)

(define-public (update-gust-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set gust-threshold new-threshold))
  )
)

(define-public (update-soil-moisture-threshold (new-threshold uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-threshold u100) err-invalid-data)
    (ok (var-set soil-moisture-threshold new-threshold))
  )
)
