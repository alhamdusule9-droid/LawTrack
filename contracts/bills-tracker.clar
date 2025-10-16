;; title: bills-tracker
;; version: 1.0.0
;; summary: Legislative Bill Tracking System
;; description: A smart contract for tracking legislative bills throughout their lifecycle

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-status (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-input (err u105))

;; Bill status constants
(define-constant status-draft u0)
(define-constant status-under-review u1)
(define-constant status-in-committee u2)
(define-constant status-voting u3)
(define-constant status-passed u4)
(define-constant status-rejected u5)
(define-constant status-withdrawn u6)

;; Bill category constants
(define-constant category-budget u0)
(define-constant category-healthcare u1)
(define-constant category-education u2)
(define-constant category-infrastructure u3)
(define-constant category-security u4)
(define-constant category-environment u5)
(define-constant category-reform u6)
(define-constant category-emergency u7)

;; data vars
(define-data-var next-bill-id uint u1)
(define-data-var total-bills uint u0)
(define-data-var contract-admin principal tx-sender)

;; data maps
(define-map bills
  uint
  {
    id: uint,
    title: (string-ascii 256),
    description: (string-ascii 2048),
    sponsor: principal,
    co-sponsors: (list 20 principal),
    category: uint,
    status: uint,
    created-at: uint,
    updated-at: uint,
    committee: (optional (string-ascii 128)),
    voting-deadline: (optional uint),
    amendment-count: uint,
    is-emergency: bool
  }
)

(define-map bill-amendments
  { bill-id: uint, amendment-id: uint }
  {
    amendment-text: (string-ascii 1024),
    proposed-by: principal,
    proposed-at: uint,
    status: uint
  }
)

(define-map bill-categories
  uint
  (string-ascii 64)
)

(define-map legislator-permissions
  principal
  {
    can-create-bills: bool,
    can-amend-bills: bool,
    can-update-status: bool,
    role: (string-ascii 64)
  }
)

(define-map bill-sponsors
  { bill-id: uint, sponsor: principal }
  { sponsored-at: uint }
)

;; Initialize bill categories
(map-set bill-categories category-budget "Budget")
(map-set bill-categories category-healthcare "Healthcare")
(map-set bill-categories category-education "Education")
(map-set bill-categories category-infrastructure "Infrastructure")
(map-set bill-categories category-security "Security")
(map-set bill-categories category-environment "Environment")
(map-set bill-categories category-reform "Reform")
(map-set bill-categories category-emergency "Emergency")

;; public functions

;; Create a new bill
(define-public (create-bill (title (string-ascii 256)) (description (string-ascii 2048)) (category uint) (is-emergency bool))
  (let
    (
      (bill-id (var-get next-bill-id))
      (current-time stacks-block-height)
    )
    (begin
      ;; Validate inputs
      (asserts! (> (len title) u0) err-invalid-input)
      (asserts! (> (len description) u0) err-invalid-input)
      (asserts! (<= category category-emergency) err-invalid-input)
      
      ;; Check if caller has permission to create bills
      (asserts! (default-to true (get can-create-bills (map-get? legislator-permissions tx-sender))) err-unauthorized)
      
      ;; Create the bill
      (map-set bills bill-id {
        id: bill-id,
        title: title,
        description: description,
        sponsor: tx-sender,
        co-sponsors: (list),
        category: category,
        status: status-draft,
        created-at: current-time,
        updated-at: current-time,
        committee: none,
        voting-deadline: none,
        amendment-count: u0,
        is-emergency: is-emergency
      })
      
      ;; Add sponsor record
      (map-set bill-sponsors { bill-id: bill-id, sponsor: tx-sender } { sponsored-at: current-time })
      
      ;; Update counters
      (var-set next-bill-id (+ bill-id u1))
      (var-set total-bills (+ (var-get total-bills) u1))
      
      (ok bill-id)
    )
  )
)

;; Update bill status
(define-public (update-bill-status (bill-id uint) (new-status uint))
  (let
    (
      (bill (unwrap! (map-get? bills bill-id) err-not-found))
      (current-time stacks-block-height)
    )
    (begin
      ;; Validate new status
      (asserts! (<= new-status status-withdrawn) err-invalid-status)
      
      ;; Check permissions
      (asserts! (or 
        (is-eq tx-sender (get sponsor bill))
        (default-to false (get can-update-status (map-get? legislator-permissions tx-sender)))
        (is-eq tx-sender (var-get contract-admin))
      ) err-unauthorized)
      
      ;; Update bill
      (map-set bills bill-id (merge bill {
        status: new-status,
        updated-at: current-time
      }))
      
      (ok true)
    )
  )
)

;; Add co-sponsor to bill
(define-public (add-co-sponsor (bill-id uint))
  (let
    (
      (bill (unwrap! (map-get? bills bill-id) err-not-found))
      (current-sponsors (get co-sponsors bill))
      (current-time stacks-block-height)
    )
    (begin
      ;; Check if already co-sponsored
      (asserts! (is-none (index-of current-sponsors tx-sender)) err-already-exists)
      
      ;; Check if bill is still in sponsorable state
      (asserts! (<= (get status bill) status-in-committee) err-invalid-status)
      
      ;; Add co-sponsor
      (map-set bills bill-id (merge bill {
        co-sponsors: (unwrap! (as-max-len? (append current-sponsors tx-sender) u20) err-invalid-input),
        updated-at: current-time
      }))
      
      ;; Add sponsor record
      (map-set bill-sponsors { bill-id: bill-id, sponsor: tx-sender } { sponsored-at: current-time })
      
      (ok true)
    )
  )
)

;; Assign bill to committee
(define-public (assign-to-committee (bill-id uint) (committee (string-ascii 128)))
  (let
    (
      (bill (unwrap! (map-get? bills bill-id) err-not-found))
      (current-time stacks-block-height)
    )
    (begin
      ;; Check permissions
      (asserts! (or 
        (is-eq tx-sender (var-get contract-admin))
        (default-to false (get can-update-status (map-get? legislator-permissions tx-sender)))
      ) err-unauthorized)
      
      ;; Validate input
      (asserts! (> (len committee) u0) err-invalid-input)
      
      ;; Update bill
      (map-set bills bill-id (merge bill {
        committee: (some committee),
        status: status-in-committee,
        updated-at: current-time
      }))
      
      (ok true)
    )
  )
)

;; Set voting deadline
(define-public (set-voting-deadline (bill-id uint) (deadline uint))
  (let
    (
      (bill (unwrap! (map-get? bills bill-id) err-not-found))
      (current-time stacks-block-height)
    )
    (begin
      ;; Check permissions
      (asserts! (or 
        (is-eq tx-sender (var-get contract-admin))
        (default-to false (get can-update-status (map-get? legislator-permissions tx-sender)))
      ) err-unauthorized)
      
      ;; Validate deadline is in future
      (asserts! (> deadline current-time) err-invalid-input)
      
      ;; Update bill
      (map-set bills bill-id (merge bill {
        voting-deadline: (some deadline),
        status: status-voting,
        updated-at: current-time
      }))
      
      (ok true)
    )
  )
)

;; Grant legislator permissions
(define-public (grant-permissions (legislator principal) (can-create bool) (can-amend bool) (can-update bool) (role (string-ascii 64)))
  (begin
    ;; Only contract admin can grant permissions
    (asserts! (is-eq tx-sender (var-get contract-admin)) err-owner-only)
    
    (map-set legislator-permissions legislator {
      can-create-bills: can-create,
      can-amend-bills: can-amend,
      can-update-status: can-update,
      role: role
    })
    
    (ok true)
  )
)

;; read only functions

;; Get bill details
(define-read-only (get-bill (bill-id uint))
  (map-get? bills bill-id)
)

;; Get bill status
(define-read-only (get-bill-status (bill-id uint))
  (match (map-get? bills bill-id)
    bill (ok (get status bill))
    err-not-found
  )
)

;; Get bills by sponsor
(define-read-only (get-bills-by-sponsor (sponsor principal))
  (ok sponsor)
)

;; Get bills by category
(define-read-only (get-category-name (category-id uint))
  (map-get? bill-categories category-id)
)

;; Get total bills count
(define-read-only (get-total-bills)
  (var-get total-bills)
)

;; Get next bill ID
(define-read-only (get-next-bill-id)
  (var-get next-bill-id)
)

;; Check if user can create bills
(define-read-only (can-create-bills (user principal))
  (default-to true (get can-create-bills (map-get? legislator-permissions user)))
)

;; Get legislator permissions
(define-read-only (get-legislator-permissions (legislator principal))
  (map-get? legislator-permissions legislator)
)

;; Check if bill exists
(define-read-only (bill-exists (bill-id uint))
  (is-some (map-get? bills bill-id))
)

;; Get contract admin
(define-read-only (get-contract-admin)
  (var-get contract-admin)
)

;; private functions

;; Validate status transition (private helper)
(define-private (is-valid-status-transition (current-status uint) (new-status uint))
  (or
    ;; Draft can go to under-review or withdrawn
    (and (is-eq current-status status-draft) (or (is-eq new-status status-under-review) (is-eq new-status status-withdrawn)))
    ;; Under review can go to committee, withdrawn, or back to draft
    (and (is-eq current-status status-under-review) (or (is-eq new-status status-in-committee) (is-eq new-status status-withdrawn) (is-eq new-status status-draft)))
    ;; In committee can go to voting, withdrawn, or back for review
    (and (is-eq current-status status-in-committee) (or (is-eq new-status status-voting) (is-eq new-status status-withdrawn) (is-eq new-status status-under-review)))
    ;; Voting can go to passed, rejected, or back to committee
    (and (is-eq current-status status-voting) (or (is-eq new-status status-passed) (is-eq new-status status-rejected) (is-eq new-status status-in-committee)))
    ;; Final states cannot be changed
    false
  )
)
