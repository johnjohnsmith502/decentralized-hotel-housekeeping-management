;; title: housekeeping-schedule-optimizer
;; version: 1.0.0
;; summary: Optimize hotel housekeeping schedules and room assignments
;; description: Manage cleaning workflows, coordinate staff allocation, track room status, and ensure timely room availability

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-ROOM-NOT-FOUND (err u101))
(define-constant ERR-STAFF-NOT-FOUND (err u102))
(define-constant ERR-INVALID-STATUS (err u103))
(define-constant ERR-ALREADY-ASSIGNED (err u104))
(define-constant ERR-INVALID-PRIORITY (err u105))

;; Room status constants
(define-constant STATUS-DIRTY u1)
(define-constant STATUS-CLEANING u2)
(define-constant STATUS-CLEAN u3)
(define-constant STATUS-MAINTENANCE u4)
(define-constant STATUS-OUT-OF-ORDER u5)

;; Priority levels
(define-constant PRIORITY-LOW u1)
(define-constant PRIORITY-NORMAL u2)
(define-constant PRIORITY-HIGH u3)
(define-constant PRIORITY-URGENT u4)

;; data vars
(define-data-var room-counter uint u0)
(define-data-var staff-counter uint u0)
(define-data-var assignment-counter uint u0)

;; data maps
(define-map rooms
  { room-id: uint }
  {
    room-number: (string-ascii 10),
    status: uint,
    priority: uint,
    assigned-staff: (optional uint),
    last-cleaned: (optional uint),
    cleaning-time: uint,
    guest-checkout: (optional uint),
    guest-checkin: (optional uint)
  }
)

(define-map staff-members
  { staff-id: uint }
  {
    name: (string-ascii 50),
    active: bool,
    current-rooms: (list 10 uint),
    total-assignments: uint,
    performance-score: uint,
    shift-start: uint,
    shift-end: uint
  }
)

(define-map room-assignments
  { assignment-id: uint }
  {
    room-id: uint,
    staff-id: uint,
    assigned-at: uint,
    estimated-completion: uint,
    actual-completion: (optional uint),
    quality-score: (optional uint)
  }
)

(define-map room-performance
  { room-id: uint }
  {
    total-cleanings: uint,
    average-time: uint,
    quality-average: uint,
    last-maintenance: (optional uint)
  }
)

;; public functions

;; Register a new room
(define-public (register-room (room-number (string-ascii 10)) (cleaning-time uint))
  (let
    ((new-room-id (+ (var-get room-counter) u1)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-set rooms
      { room-id: new-room-id }
      {
        room-number: room-number,
        status: STATUS-CLEAN,
        priority: PRIORITY-NORMAL,
        assigned-staff: none,
        last-cleaned: (some block-height),
        cleaning-time: cleaning-time,
        guest-checkout: none,
        guest-checkin: none
      }
    )
    (var-set room-counter new-room-id)
    (ok new-room-id)
  )
)

;; Register a new staff member
(define-public (register-staff (name (string-ascii 50)) (shift-start uint) (shift-end uint))
  (let
    ((new-staff-id (+ (var-get staff-counter) u1)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-set staff-members
      { staff-id: new-staff-id }
      {
        name: name,
        active: true,
        current-rooms: (list ),
        total-assignments: u0,
        performance-score: u100,
        shift-start: shift-start,
        shift-end: shift-end
      }
    )
    (var-set staff-counter new-staff-id)
    (ok new-staff-id)
  )
)

;; Assign room to staff member
(define-public (assign-room (room-id uint) (staff-id uint) (priority uint))
  (let
    (
      (room-data (unwrap! (map-get? rooms { room-id: room-id }) ERR-ROOM-NOT-FOUND))
      (staff-data (unwrap! (map-get? staff-members { staff-id: staff-id }) ERR-STAFF-NOT-FOUND))
      (new-assignment-id (+ (var-get assignment-counter) u1))
      (estimated-completion (+ block-height (get cleaning-time room-data)))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (is-none (get assigned-staff room-data)) ERR-ALREADY-ASSIGNED)
    (asserts! (<= priority PRIORITY-URGENT) ERR-INVALID-PRIORITY)
    (asserts! (get active staff-data) ERR-STAFF-NOT-FOUND)
    
    ;; Update room assignment
    (map-set rooms
      { room-id: room-id }
      (merge room-data {
        assigned-staff: (some staff-id),
        status: STATUS-CLEANING,
        priority: priority
      })
    )
    
    ;; Create assignment record
    (map-set room-assignments
      { assignment-id: new-assignment-id }
      {
        room-id: room-id,
        staff-id: staff-id,
        assigned-at: block-height,
        estimated-completion: estimated-completion,
        actual-completion: none,
        quality-score: none
      }
    )
    
    ;; Update staff assignments
    (map-set staff-members
      { staff-id: staff-id }
      (merge staff-data {
        current-rooms: (unwrap-panic (as-max-len? (append (get current-rooms staff-data) room-id) u10)),
        total-assignments: (+ (get total-assignments staff-data) u1)
      })
    )
    
    (var-set assignment-counter new-assignment-id)
    (ok new-assignment-id)
  )
)

;; Update room status
(define-public (update-room-status (room-id uint) (new-status uint) (quality-score (optional uint)))
  (let
    (
      (room-data (unwrap! (map-get? rooms { room-id: room-id }) ERR-ROOM-NOT-FOUND))
      (assigned-staff-id (get assigned-staff room-data))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (<= new-status STATUS-OUT-OF-ORDER) ERR-INVALID-STATUS)
    
    ;; Update room status
    (map-set rooms
      { room-id: room-id }
      (merge room-data {
        status: new-status,
        assigned-staff: (if (is-eq new-status STATUS-CLEAN) none assigned-staff-id),
        last-cleaned: (if (is-eq new-status STATUS-CLEAN) (some block-height) (get last-cleaned room-data))
      })
    )
    
    (ok true)
  )
)

;; Set room priority based on guest requirements
(define-public (set-room-priority (room-id uint) (priority uint) (checkout-time (optional uint)) (checkin-time (optional uint)))
  (let
    ((room-data (unwrap! (map-get? rooms { room-id: room-id }) ERR-ROOM-NOT-FOUND)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (<= priority PRIORITY-URGENT) ERR-INVALID-PRIORITY)
    
    (map-set rooms
      { room-id: room-id }
      (merge room-data {
        priority: priority,
        guest-checkout: checkout-time,
        guest-checkin: checkin-time
      })
    )
    (ok true)
  )
)

;; read only functions

;; Get room information
(define-read-only (get-room-info (room-id uint))
  (map-get? rooms { room-id: room-id })
)

;; Get staff information
(define-read-only (get-staff-info (staff-id uint))
  (map-get? staff-members { staff-id: staff-id })
)

;; Get assignment information
(define-read-only (get-assignment-info (assignment-id uint))
  (map-get? room-assignments { assignment-id: assignment-id })
)

;; Get rooms by status
(define-read-only (get-rooms-by-status (status uint))
  (ok status)
)

;; Get staff workload
(define-read-only (get-staff-workload (staff-id uint))
  (match (map-get? staff-members { staff-id: staff-id })
    staff-data (ok (len (get current-rooms staff-data)))
    ERR-STAFF-NOT-FOUND
  )
)

;; Get room performance metrics
(define-read-only (get-room-performance (room-id uint))
  (map-get? room-performance { room-id: room-id })
)

;; Check if room needs cleaning
(define-read-only (room-needs-cleaning (room-id uint))
  (match (map-get? rooms { room-id: room-id })
    room-data (ok (or (is-eq (get status room-data) STATUS-DIRTY) 
                     (and (is-eq (get status room-data) STATUS-CLEAN)
                          (is-some (get guest-checkout room-data)))))
    ERR-ROOM-NOT-FOUND
  )
)

;; private functions

;; Update performance metrics
(define-private (update-performance-metrics (room-id uint) (quality-score (optional uint)))
  (let
    (
      (current-performance (default-to 
        { total-cleanings: u0, average-time: u0, quality-average: u0, last-maintenance: none }
        (map-get? room-performance { room-id: room-id })
      ))
      (new-total (+ (get total-cleanings current-performance) u1))
      (new-quality (match quality-score
        score (/ (+ (* (get quality-average current-performance) (get total-cleanings current-performance)) score) new-total)
        (get quality-average current-performance)
      ))
    )
    (map-set room-performance
      { room-id: room-id }
      (merge current-performance {
        total-cleanings: new-total,
        quality-average: new-quality,
        last-maintenance: (some block-height)
      })
    )
    (ok true)
  )
)
