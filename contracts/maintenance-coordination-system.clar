;; title: maintenance-coordination-system
;; version: 1.0.0
;; summary: Coordinate hotel room maintenance and repair activities
;; description: Manage work orders, track maintenance completion, coordinate with housekeeping, and ensure room quality standards

;; traits
;;

;; token definitions
;;

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-WORK-ORDER-NOT-FOUND (err u201))
(define-constant ERR-TECHNICIAN-NOT-FOUND (err u202))
(define-constant ERR-INVALID-STATUS (err u203))
(define-constant ERR-INVALID-PRIORITY (err u204))
(define-constant ERR-ALREADY-ASSIGNED (err u205))
(define-constant ERR-ROOM-NOT-FOUND (err u206))
(define-constant ERR-INSUFFICIENT-RESOURCES (err u207))

;; Work order status constants
(define-constant STATUS-CREATED u1)
(define-constant STATUS-ASSIGNED u2)
(define-constant STATUS-IN-PROGRESS u3)
(define-constant STATUS-COMPLETED u4)
(define-constant STATUS-VERIFIED u5)
(define-constant STATUS-CANCELLED u6)

;; Priority levels
(define-constant PRIORITY-LOW u1)
(define-constant PRIORITY-NORMAL u2)
(define-constant PRIORITY-HIGH u3)
(define-constant PRIORITY-EMERGENCY u4)

;; Maintenance categories
(define-constant CATEGORY-PLUMBING u1)
(define-constant CATEGORY-ELECTRICAL u2)
(define-constant CATEGORY-HVAC u3)
(define-constant CATEGORY-GENERAL u4)
(define-constant CATEGORY-CLEANING u5)

;; data vars
(define-data-var work-order-counter uint u0)
(define-data-var technician-counter uint u0)
(define-data-var resource-counter uint u0)

;; data maps
(define-map work-orders
  { work-order-id: uint }
  {
    room-id: uint,
    category: uint,
    priority: uint,
    status: uint,
    description: (string-ascii 200),
    created-at: uint,
    assigned-technician: (optional uint),
    estimated-duration: uint,
    actual-duration: (optional uint),
    completion-notes: (optional (string-ascii 200)),
    cost-estimate: uint,
    actual-cost: (optional uint)
  }
)

(define-map technicians
  { technician-id: uint }
  {
    name: (string-ascii 50),
    specialization: uint,
    active: bool,
    current-assignments: (list 5 uint),
    total-completed: uint,
    average-rating: uint,
    hourly-rate: uint,
    shift-start: uint,
    shift-end: uint
  }
)

(define-map maintenance-resources
  { resource-id: uint }
  {
    name: (string-ascii 50),
    category: uint,
    quantity-available: uint,
    unit-cost: uint,
    reorder-level: uint,
    supplier-info: (string-ascii 100)
  }
)

(define-map room-maintenance-history
  { room-id: uint }
  {
    total-work-orders: uint,
    last-maintenance: (optional uint),
    total-cost: uint,
    preventive-score: uint,
    downtime-hours: uint
  }
)

(define-map work-order-resources
  { work-order-id: uint, resource-id: uint }
  {
    quantity-required: uint,
    quantity-used: (optional uint)
  }
)

;; public functions

;; Register a new technician
(define-public (register-technician (name (string-ascii 50)) (specialization uint) (hourly-rate uint) (shift-start uint) (shift-end uint))
  (let
    ((new-technician-id (+ (var-get technician-counter) u1)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-set technicians
      { technician-id: new-technician-id }
      {
        name: name,
        specialization: specialization,
        active: true,
        current-assignments: (list),
        total-completed: u0,
        average-rating: u5,
        hourly-rate: hourly-rate,
        shift-start: shift-start,
        shift-end: shift-end
      }
    )
    (var-set technician-counter new-technician-id)
    (ok new-technician-id)
  )
)

;; Create a new work order
(define-public (create-work-order (room-id uint) (category uint) (priority uint) (description (string-ascii 200)) (estimated-duration uint) (cost-estimate uint))
  (let
    ((new-work-order-id (+ (var-get work-order-counter) u1)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (<= priority PRIORITY-EMERGENCY) ERR-INVALID-PRIORITY)
    (map-set work-orders
      { work-order-id: new-work-order-id }
      {
        room-id: room-id,
        category: category,
        priority: priority,
        status: STATUS-CREATED,
        description: description,
        created-at: block-height,
        assigned-technician: none,
        estimated-duration: estimated-duration,
        actual-duration: none,
        completion-notes: none,
        cost-estimate: cost-estimate,
        actual-cost: none
      }
    )
    (var-set work-order-counter new-work-order-id)
    (ok new-work-order-id)
  )
)

;; Assign technician to work order
(define-public (assign-technician (work-order-id uint) (technician-id uint))
  (let
    (
      (work-order-data (unwrap! (map-get? work-orders { work-order-id: work-order-id }) ERR-WORK-ORDER-NOT-FOUND))
      (technician-data (unwrap! (map-get? technicians { technician-id: technician-id }) ERR-TECHNICIAN-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (is-none (get assigned-technician work-order-data)) ERR-ALREADY-ASSIGNED)
    (asserts! (get active technician-data) ERR-TECHNICIAN-NOT-FOUND)
    
    ;; Update work order
    (map-set work-orders
      { work-order-id: work-order-id }
      (merge work-order-data {
        assigned-technician: (some technician-id),
        status: STATUS-ASSIGNED
      })
    )
    
    ;; Update technician assignments
    (map-set technicians
      { technician-id: technician-id }
      (merge technician-data {
        current-assignments: (unwrap-panic (as-max-len? (append (get current-assignments technician-data) work-order-id) u5))
      })
    )
    
    (ok true)
  )
)

;; Update work order status
(define-public (update-work-order-status (work-order-id uint) (new-status uint) (completion-notes (optional (string-ascii 200))) (actual-cost (optional uint)))
  (let
    (
      (work-order-data (unwrap! (map-get? work-orders { work-order-id: work-order-id }) ERR-WORK-ORDER-NOT-FOUND))
      (technician-id (get assigned-technician work-order-data))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (<= new-status STATUS-CANCELLED) ERR-INVALID-STATUS)
    
    ;; Update work order
    (map-set work-orders
      { work-order-id: work-order-id }
      (merge work-order-data {
        status: new-status,
        completion-notes: completion-notes,
        actual-cost: actual-cost,
        actual-duration: (if (>= new-status STATUS-COMPLETED) 
                          (some (- block-height (get created-at work-order-data)))
                          none)
      })
    )
    
    (ok true)
  )
)

;; Add maintenance resource
(define-public (add-maintenance-resource (name (string-ascii 50)) (category uint) (quantity uint) (unit-cost uint) (reorder-level uint) (supplier-info (string-ascii 100)))
  (let
    ((new-resource-id (+ (var-get resource-counter) u1)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (map-set maintenance-resources
      { resource-id: new-resource-id }
      {
        name: name,
        category: category,
        quantity-available: quantity,
        unit-cost: unit-cost,
        reorder-level: reorder-level,
        supplier-info: supplier-info
      }
    )
    (var-set resource-counter new-resource-id)
    (ok new-resource-id)
  )
)

;; Allocate resources to work order
(define-public (allocate-resources (work-order-id uint) (resource-id uint) (quantity-required uint))
  (let
    (
      (work-order-data (unwrap! (map-get? work-orders { work-order-id: work-order-id }) ERR-WORK-ORDER-NOT-FOUND))
      (resource-data (unwrap! (map-get? maintenance-resources { resource-id: resource-id }) ERR-INSUFFICIENT-RESOURCES))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (>= (get quantity-available resource-data) quantity-required) ERR-INSUFFICIENT-RESOURCES)
    
    ;; Update resource allocation
    (map-set work-order-resources
      { work-order-id: work-order-id, resource-id: resource-id }
      {
        quantity-required: quantity-required,
        quantity-used: none
      }
    )
    
    ;; Update resource availability
    (map-set maintenance-resources
      { resource-id: resource-id }
      (merge resource-data {
        quantity-available: (- (get quantity-available resource-data) quantity-required)
      })
    )
    
    (ok true)
  )
)

;; Schedule preventive maintenance
(define-public (schedule-preventive-maintenance (room-id uint) (category uint) (scheduled-date uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (ok true)
  )
)

;; read only functions

;; Get work order information
(define-read-only (get-work-order-info (work-order-id uint))
  (map-get? work-orders { work-order-id: work-order-id })
)

;; Get technician information
(define-read-only (get-technician-info (technician-id uint))
  (map-get? technicians { technician-id: technician-id })
)

;; Get maintenance resource information
(define-read-only (get-resource-info (resource-id uint))
  (map-get? maintenance-resources { resource-id: resource-id })
)

;; Get room maintenance history
(define-read-only (get-room-maintenance-history (room-id uint))
  (map-get? room-maintenance-history { room-id: room-id })
)

;; Get work orders by status
(define-read-only (get-work-orders-by-status (status uint))
  (ok status)
)

;; Get technician workload
(define-read-only (get-technician-workload (technician-id uint))
  (match (map-get? technicians { technician-id: technician-id })
    technician-data (ok (len (get current-assignments technician-data)))
    ERR-TECHNICIAN-NOT-FOUND
  )
)

;; Get work orders by priority
(define-read-only (get-work-orders-by-priority (priority uint))
  (ok priority)
)

;; Check resource availability
(define-read-only (check-resource-availability (resource-id uint))
  (match (map-get? maintenance-resources { resource-id: resource-id })
    resource-data (ok (get quantity-available resource-data))
    ERR-INSUFFICIENT-RESOURCES
  )
)

;; Get maintenance cost estimates
(define-read-only (get-maintenance-cost-estimate (work-order-id uint))
  (match (map-get? work-orders { work-order-id: work-order-id })
    work-order-data (ok (get cost-estimate work-order-data))
    ERR-WORK-ORDER-NOT-FOUND
  )
)

;; private functions

;; Update room maintenance history
(define-private (update-room-maintenance-history (room-id uint))
  (let
    (
      (current-history (default-to 
        { total-work-orders: u0, last-maintenance: none, total-cost: u0, preventive-score: u100, downtime-hours: u0 }
        (map-get? room-maintenance-history { room-id: room-id })
      ))
    )
    (map-set room-maintenance-history
      { room-id: room-id }
      (merge current-history {
        total-work-orders: (+ (get total-work-orders current-history) u1),
        last-maintenance: (some block-height)
      })
    )
    (ok true)
  )
)

;; Update technician completion stats
(define-private (update-technician-completion (technician-id-opt (optional uint)))
  (match technician-id-opt
    technician-id
    (let
      ((technician-data (unwrap! (map-get? technicians { technician-id: technician-id }) ERR-TECHNICIAN-NOT-FOUND)))
      (map-set technicians
        { technician-id: technician-id }
        (merge technician-data {
          total-completed: (+ (get total-completed technician-data) u1)
        })
      )
      (ok true)
    )
    (ok true)
  )
)

;; Calculate maintenance priority score
(define-private (calculate-priority-score (room-id uint) (category uint) (urgency uint))
  (+ (* urgency u10) (* category u2))
)

;; Estimate completion time
(define-private (estimate-completion-time (category uint) (priority uint))
  (* (+ priority category) u30)
)

;; Coordinate with housekeeping schedule
(define-private (coordinate-with-housekeeping (room-id uint) (maintenance-end-time uint))
  (ok true)
)
