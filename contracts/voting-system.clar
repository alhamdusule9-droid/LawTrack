;; title: voting-system
;; version: 1.0.0
;; summary: Legislative Voting System
;; description: A smart contract for recording and managing legislative votes on bills

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-voted (err u202))
(define-constant err-voting-closed (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-invalid-input (err u205))
(define-constant err-session-not-active (err u206))
(define-constant err-quorum-not-met (err u207))
(define-constant err-deadline-passed (err u208))

;; Vote type constants
(define-constant vote-yes u1)
(define-constant vote-no u2)
(define-constant vote-abstain u3)

;; Voting session status constants
(define-constant session-active u1)
(define-constant session-closed u2)
(define-constant session-finalized u3)

;; data vars
(define-data-var next-session-id uint u1)
(define-data-var total-sessions uint u0)
(define-data-var contract-admin principal tx-sender)
(define-data-var required-quorum uint u50) ;; Percentage (50%)
(define-data-var total-legislators uint u100) ;; Default total legislators

;; data maps
(define-map voting-sessions
  uint
  {
    session-id: uint,
    bill-id: uint,
    session-name: (string-ascii 256),
    created-by: principal,
    created-at: uint,
    voting-deadline: uint,
    status: uint,
    requires-quorum: bool,
    min-participation: uint,
    yes-votes: uint,
    no-votes: uint,
    abstain-votes: uint,
    total-votes: uint,
    result: (optional uint),
    finalized-at: (optional uint)
  }
)

(define-map individual-votes
  { session-id: uint, voter: principal }
  {
    vote-type: uint,
    voted-at: uint,
    vote-weight: uint,
    comments: (optional (string-ascii 512))
  }
)

(define-map legislator-registry
  principal
  {
    is-active: bool,
    role: (string-ascii 64),
    vote-weight: uint,
    registered-at: uint,
    district: (optional (string-ascii 128))
  }
)

(define-map session-participants
  uint
  { participants: (list 200 principal) }
)

(define-map vote-history
  principal
  {
    total-votes: uint,
    yes-count: uint,
    no-count: uint,
    abstain-count: uint,
    last-vote-date: (optional uint)
  }
)

(define-map bill-vote-summary
  uint
  {
    bill-id: uint,
    total-sessions: uint,
    final-result: (optional uint),
    latest-session: (optional uint)
  }
)

;; public functions

;; Register a legislator
(define-public (register-legislator (legislator principal) (role (string-ascii 64)) (vote-weight uint) (district (optional (string-ascii 128))))
  (let
    (
      (current-time stacks-block-height)
    )
    (begin
      ;; Only admin can register legislators
      (asserts! (is-eq tx-sender (var-get contract-admin)) err-owner-only)
      
      ;; Validate inputs
      (asserts! (> vote-weight u0) err-invalid-input)
      (asserts! (> (len role) u0) err-invalid-input)
      
      ;; Register the legislator
      (map-set legislator-registry legislator {
        is-active: true,
        role: role,
        vote-weight: vote-weight,
        registered-at: current-time,
        district: district
      })
      
      ;; Initialize vote history
      (map-set vote-history legislator {
        total-votes: u0,
        yes-count: u0,
        no-count: u0,
        abstain-count: u0,
        last-vote-date: none
      })
      
      (ok true)
    )
  )
)

;; Create a new voting session
(define-public (create-voting-session (bill-id uint) (session-name (string-ascii 256)) (voting-deadline uint) (requires-quorum bool) (min-participation uint))
  (let
    (
      (session-id (var-get next-session-id))
      (current-time stacks-block-height)
    )
    (begin
      ;; Validate inputs
      (asserts! (> (len session-name) u0) err-invalid-input)
      (asserts! (> voting-deadline current-time) err-invalid-input)
      (asserts! (<= min-participation u100) err-invalid-input)
      
      ;; Check if caller is authorized
      (asserts! (or 
        (is-eq tx-sender (var-get contract-admin))
        (is-some (map-get? legislator-registry tx-sender))
      ) err-unauthorized)
      
      ;; Create the voting session
      (map-set voting-sessions session-id {
        session-id: session-id,
        bill-id: bill-id,
        session-name: session-name,
        created-by: tx-sender,
        created-at: current-time,
        voting-deadline: voting-deadline,
        status: session-active,
        requires-quorum: requires-quorum,
        min-participation: min-participation,
        yes-votes: u0,
        no-votes: u0,
        abstain-votes: u0,
        total-votes: u0,
        result: none,
        finalized-at: none
      })
      
      ;; Initialize participants list
      (map-set session-participants session-id { participants: (list) })
      
      ;; Update bill vote summary
      (match (map-get? bill-vote-summary bill-id)
        existing-summary 
          (map-set bill-vote-summary bill-id (merge existing-summary {
            total-sessions: (+ (get total-sessions existing-summary) u1),
            latest-session: (some session-id)
          }))
        (map-set bill-vote-summary bill-id {
          bill-id: bill-id,
          total-sessions: u1,
          final-result: none,
          latest-session: (some session-id)
        })
      )
      
      ;; Update counters
      (var-set next-session-id (+ session-id u1))
      (var-set total-sessions (+ (var-get total-sessions) u1))
      
      (ok session-id)
    )
  )
)

;; Cast a vote
(define-public (cast-vote (session-id uint) (vote-type uint) (comments (optional (string-ascii 512))))
  (let
    (
      (session (unwrap! (map-get? voting-sessions session-id) err-not-found))
      (legislator (unwrap! (map-get? legislator-registry tx-sender) err-unauthorized))
      (current-time stacks-block-height)
      (vote-weight (get vote-weight legislator))
      (current-participants (default-to (list) (get participants (map-get? session-participants session-id))))
    )
    (begin
      ;; Validate vote type
      (asserts! (and (>= vote-type vote-yes) (<= vote-type vote-abstain)) err-invalid-input)
      
      ;; Check if session is active
      (asserts! (is-eq (get status session) session-active) err-session-not-active)
      
      ;; Check if voting deadline has passed
      (asserts! (<= current-time (get voting-deadline session)) err-deadline-passed)
      
      ;; Check if legislator is active
      (asserts! (get is-active legislator) err-unauthorized)
      
      ;; Check if already voted
      (asserts! (is-none (map-get? individual-votes { session-id: session-id, voter: tx-sender })) err-already-voted)
      
      ;; Record the vote
      (map-set individual-votes { session-id: session-id, voter: tx-sender } {
        vote-type: vote-type,
        voted-at: current-time,
        vote-weight: vote-weight,
        comments: comments
      })
      
      ;; Update session vote counts
      (map-set voting-sessions session-id (merge session {
        yes-votes: (if (is-eq vote-type vote-yes) (+ (get yes-votes session) vote-weight) (get yes-votes session)),
        no-votes: (if (is-eq vote-type vote-no) (+ (get no-votes session) vote-weight) (get no-votes session)),
        abstain-votes: (if (is-eq vote-type vote-abstain) (+ (get abstain-votes session) vote-weight) (get abstain-votes session)),
        total-votes: (+ (get total-votes session) vote-weight)
      }))
      
      ;; Add to participants if not already there
      (if (is-none (index-of current-participants tx-sender))
        (map-set session-participants session-id {
          participants: (unwrap! (as-max-len? (append current-participants tx-sender) u200) err-invalid-input)
        })
        true
      )
      
      ;; Update legislator vote history
      (match (map-get? vote-history tx-sender)
        existing-history 
          (begin
            (map-set vote-history tx-sender {
              total-votes: (+ (get total-votes existing-history) u1),
              yes-count: (if (is-eq vote-type vote-yes) (+ (get yes-count existing-history) u1) (get yes-count existing-history)),
              no-count: (if (is-eq vote-type vote-no) (+ (get no-count existing-history) u1) (get no-count existing-history)),
              abstain-count: (if (is-eq vote-type vote-abstain) (+ (get abstain-count existing-history) u1) (get abstain-count existing-history)),
              last-vote-date: (some current-time)
            })
            true
          )
        ;; This shouldn't happen if legislator is registered properly
        false
      )
      
      (ok true)
    )
  )
)

;; Close voting session
(define-public (close-voting-session (session-id uint))
  (let
    (
      (session (unwrap! (map-get? voting-sessions session-id) err-not-found))
      (current-time stacks-block-height)
    )
    (begin
      ;; Check if caller is authorized
      (asserts! (or 
        (is-eq tx-sender (var-get contract-admin))
        (is-eq tx-sender (get created-by session))
      ) err-unauthorized)
      
      ;; Check if session is active
      (asserts! (is-eq (get status session) session-active) err-voting-closed)
      
      ;; Update session status
      (map-set voting-sessions session-id (merge session {
        status: session-closed
      }))
      
      (ok true)
    )
  )
)

;; Finalize voting session with results
(define-public (finalize-voting-session (session-id uint))
  (let
    (
      (session (unwrap! (map-get? voting-sessions session-id) err-not-found))
      (current-time stacks-block-height)
      (yes-votes (get yes-votes session))
      (no-votes (get no-votes session))
      (total-votes (get total-votes session))
      (required-votes (if (get requires-quorum session) 
                       (/ (* (var-get total-legislators) (var-get required-quorum)) u100)
                       u0))
    )
    (begin
      ;; Check if caller is authorized
      (asserts! (or 
        (is-eq tx-sender (var-get contract-admin))
        (is-eq tx-sender (get created-by session))
      ) err-unauthorized)
      
      ;; Check if session is closed
      (asserts! (is-eq (get status session) session-closed) err-session-not-active)
      
      ;; Check quorum if required
      (asserts! (or 
        (not (get requires-quorum session))
        (>= total-votes required-votes)
      ) err-quorum-not-met)
      
      ;; Calculate result: 1 = passed, 2 = rejected, 3 = tied
      (let
        (
          (result (if (> yes-votes no-votes) u1 (if (> no-votes yes-votes) u2 u3)))
        )
        (begin
          ;; Update session with final results
          (map-set voting-sessions session-id (merge session {
            status: session-finalized,
            result: (some result),
            finalized-at: (some current-time)
          }))
          
          ;; Update bill vote summary
          (match (map-get? bill-vote-summary (get bill-id session))
            existing-summary 
              (map-set bill-vote-summary (get bill-id session) (merge existing-summary {
                final-result: (some result)
              }))
            false ;; Should exist from session creation
          )
          
          (ok result)
        )
      )
    )
  )
)

;; Update required quorum percentage
(define-public (set-required-quorum (new-quorum uint))
  (begin
    ;; Only admin can update quorum
    (asserts! (is-eq tx-sender (var-get contract-admin)) err-owner-only)
    (asserts! (<= new-quorum u100) err-invalid-input)
    
    (var-set required-quorum new-quorum)
    (ok true)
  )
)

;; Update total legislators count
(define-public (set-total-legislators (count uint))
  (begin
    ;; Only admin can update count
    (asserts! (is-eq tx-sender (var-get contract-admin)) err-owner-only)
    (asserts! (> count u0) err-invalid-input)
    
    (var-set total-legislators count)
    (ok true)
  )
)

;; read only functions

;; Get voting session details
(define-read-only (get-voting-session (session-id uint))
  (map-get? voting-sessions session-id)
)

;; Get individual vote
(define-read-only (get-vote (session-id uint) (voter principal))
  (map-get? individual-votes { session-id: session-id, voter: voter })
)

;; Get session results
(define-read-only (get-session-results (session-id uint))
  (match (map-get? voting-sessions session-id)
    session (ok {
      yes-votes: (get yes-votes session),
      no-votes: (get no-votes session),
      abstain-votes: (get abstain-votes session),
      total-votes: (get total-votes session),
      result: (get result session),
      status: (get status session)
    })
    err-not-found
  )
)

;; Get legislator info
(define-read-only (get-legislator (legislator principal))
  (map-get? legislator-registry legislator)
)

;; Get vote history for a legislator
(define-read-only (get-vote-history (legislator principal))
  (map-get? vote-history legislator)
)

;; Get bill vote summary
(define-read-only (get-bill-vote-summary (bill-id uint))
  (map-get? bill-vote-summary bill-id)
)

;; Get session participants
(define-read-only (get-session-participants (session-id uint))
  (map-get? session-participants session-id)
)

;; Check if user has voted in session
(define-read-only (has-voted (session-id uint) (voter principal))
  (is-some (map-get? individual-votes { session-id: session-id, voter: voter }))
)

;; Get total sessions count
(define-read-only (get-total-sessions)
  (var-get total-sessions)
)

;; Get required quorum percentage
(define-read-only (get-required-quorum)
  (var-get required-quorum)
)

;; Get total legislators count
(define-read-only (get-total-legislators)
  (var-get total-legislators)
)

;; Check if session is active
(define-read-only (is-session-active (session-id uint))
  (match (map-get? voting-sessions session-id)
    session (is-eq (get status session) session-active)
    false
  )
)

;; Get contract admin
(define-read-only (get-contract-admin)
  (var-get contract-admin)
)

;; private functions

;; Calculate participation percentage
(define-private (calculate-participation (total-votes uint) (total-eligible uint))
  (if (> total-eligible u0)
    (/ (* total-votes u100) total-eligible)
    u0
  )
)

;; Validate vote weight
(define-private (is-valid-vote-weight (weight uint))
  (and (> weight u0) (<= weight u10)) ;; Max vote weight of 10
)
