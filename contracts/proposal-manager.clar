;; Proposal Manager Smart Contract
;; Manages DAO governance proposals, voting, delegation, and execution

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u101))
(define-constant ERR-INVALID-STATUS (err u102))
(define-constant ERR-ALREADY-VOTED (err u103))
(define-constant ERR-VOTING-CLOSED (err u104))
(define-constant ERR-QUORUM-NOT-REACHED (err u105))
(define-constant ERR-THRESHOLD-NOT-MET (err u106))
(define-constant ERR-NOT-MEMBER (err u107))
(define-constant ERR-ALREADY-DELEGATED (err u108))
(define-constant ERR-INVALID-AMOUNT (err u109))

;; Proposal status codes
(define-constant STATUS-PENDING u1)
(define-constant STATUS-ACTIVE u2)
(define-constant STATUS-PASSED u3)
(define-constant STATUS-REJECTED u4)
(define-constant STATUS-EXECUTED u5)
(define-constant STATUS-CANCELLED u6)

;; Vote types
(define-constant VOTE-YES u1)
(define-constant VOTE-NO u2)
(define-constant VOTE-ABSTAIN u3)

;; Data Variables
(define-data-var proposal-nonce uint u0)
(define-data-var member-nonce uint u0)
(define-data-var total-voting-power uint u0)
(define-data-var approval-threshold uint u60) ;; 60% approval needed
(define-data-var quorum-threshold uint u30) ;; 30% participation needed

;; Data Maps
(define-map proposals
  { proposal-id: uint }
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    start-block: uint,
    end-block: uint,
    status: uint,
    yes-votes: uint,
    no-votes: uint,
    abstain-votes: uint,
    total-votes: uint,
    amount: uint,
    recipient: (optional principal),
    executed: bool,
    created-at: uint
  }
)

(define-map votes
  { proposal-id: uint, voter: principal }
  {
    vote-type: uint,
    voting-power: uint,
    voted-at: uint
  }
)

(define-map members
  { member-id: uint }
  {
    address: principal,
    voting-power: uint,
    delegated-to: (optional principal),
    delegated-power: uint,
    joined-at: uint,
    active: bool
  }
)

(define-map member-by-address
  { address: principal }
  { member-id: uint }
)

(define-map delegations
  { delegator: principal }
  {
    delegate: principal,
    power: uint,
    delegated-at: uint
  }
)

(define-map received-delegations
  { delegate: principal, delegator: principal }
  { power: uint }
)

;; Private Functions
(define-private (is-member (address principal))
  (is-some (map-get? member-by-address { address: address }))
)

(define-private (is-proposal-active (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal (and
      (is-eq (get status proposal) STATUS-ACTIVE)
      (>= stacks-block-height (get start-block proposal))
      (< stacks-block-height (get end-block proposal))
    )
    false
  )
)

(define-private (has-voted (proposal-id uint) (voter principal))
  (is-some (map-get? votes { proposal-id: proposal-id, voter: voter }))
)

(define-private (get-effective-voting-power (member-address principal))
  (match (map-get? member-by-address { address: member-address })
    member-ref
      (match (map-get? members { member-id: (get member-id member-ref) })
        member (+ (get voting-power member) (get delegated-power member))
        u0
      )
    u0
  )
)

;; Public Functions

;; Register as DAO member
(define-public (register-member (voting-power uint))
  (let
    (
      (new-member-id (+ (var-get member-nonce) u1))
    )
    (asserts! (not (is-member tx-sender)) ERR-ALREADY-DELEGATED)
    (asserts! (> voting-power u0) ERR-INVALID-AMOUNT)
    
    (map-set members
      { member-id: new-member-id }
      {
        address: tx-sender,
        voting-power: voting-power,
        delegated-to: none,
        delegated-power: u0,
        joined-at: stacks-block-height,
        active: true
      }
    )
    
    (map-set member-by-address
      { address: tx-sender }
      { member-id: new-member-id }
    )
    
    (var-set member-nonce new-member-id)
    (var-set total-voting-power (+ (var-get total-voting-power) voting-power))
    (ok new-member-id)
  )
)

;; Create a new proposal
(define-public (create-proposal
    (title (string-ascii 100))
    (description (string-ascii 500))
    (voting-period uint)
    (amount uint)
    (recipient (optional principal))
  )
  (let
    (
      (new-proposal-id (+ (var-get proposal-nonce) u1))
      (start-block (+ stacks-block-height u10)) ;; 10 block delay
      (end-block (+ start-block voting-period))
    )
    (asserts! (is-member tx-sender) ERR-NOT-MEMBER)
    (asserts! (> voting-period u0) ERR-INVALID-AMOUNT)
    
    (map-set proposals
      { proposal-id: new-proposal-id }
      {
        proposer: tx-sender,
        title: title,
        description: description,
        start-block: start-block,
        end-block: end-block,
        status: STATUS-ACTIVE,
        yes-votes: u0,
        no-votes: u0,
        abstain-votes: u0,
        total-votes: u0,
        amount: amount,
        recipient: recipient,
        executed: false,
        created-at: stacks-block-height
      }
    )
    
    (var-set proposal-nonce new-proposal-id)
    (ok new-proposal-id)
  )
)

;; Cast a vote on a proposal
(define-public (cast-vote (proposal-id uint) (vote-type uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id })
                        ERR-PROPOSAL-NOT-FOUND))
      (voter-power (get-effective-voting-power tx-sender))
    )
    (asserts! (is-member tx-sender) ERR-NOT-MEMBER)
    (asserts! (is-proposal-active proposal-id) ERR-VOTING-CLOSED)
    (asserts! (not (has-voted proposal-id tx-sender)) ERR-ALREADY-VOTED)
    (asserts! (<= vote-type VOTE-ABSTAIN) ERR-INVALID-STATUS)
    (asserts! (> voter-power u0) ERR-INVALID-AMOUNT)
    
    ;; Record vote
    (map-set votes
      { proposal-id: proposal-id, voter: tx-sender }
      {
        vote-type: vote-type,
        voting-power: voter-power,
        voted-at: stacks-block-height
      }
    )
    
    ;; Update proposal vote counts
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal {
        yes-votes: (if (is-eq vote-type VOTE-YES)
                     (+ (get yes-votes proposal) voter-power)
                     (get yes-votes proposal)),
        no-votes: (if (is-eq vote-type VOTE-NO)
                    (+ (get no-votes proposal) voter-power)
                    (get no-votes proposal)),
        abstain-votes: (if (is-eq vote-type VOTE-ABSTAIN)
                         (+ (get abstain-votes proposal) voter-power)
                         (get abstain-votes proposal)),
        total-votes: (+ (get total-votes proposal) voter-power)
      })
    )
    
    (ok true)
  )
)

;; Delegate voting power
(define-public (delegate-votes (delegate principal))
  (let
    (
      (delegator-ref (unwrap! (map-get? member-by-address { address: tx-sender })
                             ERR-NOT-MEMBER))
      (delegator (unwrap! (map-get? members { member-id: (get member-id delegator-ref) })
                         ERR-NOT-MEMBER))
      (delegate-ref (unwrap! (map-get? member-by-address { address: delegate })
                            ERR-NOT-MEMBER))
      (delegate-member (unwrap! (map-get? members { member-id: (get member-id delegate-ref) })
                               ERR-NOT-MEMBER))
      (power (get voting-power delegator))
    )
    (asserts! (is-none (get delegated-to delegator)) ERR-ALREADY-DELEGATED)
    (asserts! (not (is-eq tx-sender delegate)) ERR-INVALID-STATUS)
    
    ;; Update delegator
    (map-set members
      { member-id: (get member-id delegator-ref) }
      (merge delegator { delegated-to: (some delegate) })
    )
    
    ;; Update delegate
    (map-set members
      { member-id: (get member-id delegate-ref) }
      (merge delegate-member {
        delegated-power: (+ (get delegated-power delegate-member) power)
      })
    )
    
    ;; Record delegation
    (map-set delegations
      { delegator: tx-sender }
      {
        delegate: delegate,
        power: power,
        delegated-at: stacks-block-height
      }
    )
    
    (map-set received-delegations
      { delegate: delegate, delegator: tx-sender }
      { power: power }
    )
    
    (ok true)
  )
)

;; Revoke delegation
(define-public (revoke-delegation)
  (let
    (
      (delegation (unwrap! (map-get? delegations { delegator: tx-sender })
                          ERR-NOT-AUTHORIZED))
      (delegate (get delegate delegation))
      (power (get power delegation))
      (delegator-ref (unwrap! (map-get? member-by-address { address: tx-sender })
                             ERR-NOT-MEMBER))
      (delegator (unwrap! (map-get? members { member-id: (get member-id delegator-ref) })
                         ERR-NOT-MEMBER))
      (delegate-ref (unwrap! (map-get? member-by-address { address: delegate })
                            ERR-NOT-MEMBER))
      (delegate-member (unwrap! (map-get? members { member-id: (get member-id delegate-ref) })
                               ERR-NOT-MEMBER))
    )
    ;; Update delegator
    (map-set members
      { member-id: (get member-id delegator-ref) }
      (merge delegator { delegated-to: none })
    )
    
    ;; Update delegate
    (map-set members
      { member-id: (get member-id delegate-ref) }
      (merge delegate-member {
        delegated-power: (- (get delegated-power delegate-member) power)
      })
    )
    
    ;; Remove delegation records
    (map-delete delegations { delegator: tx-sender })
    (map-delete received-delegations { delegate: delegate, delegator: tx-sender })
    
    (ok true)
  )
)

;; Finalize proposal after voting ends
(define-public (finalize-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id })
                        ERR-PROPOSAL-NOT-FOUND))
      (total-power (var-get total-voting-power))
      (participation-rate (if (> total-power u0)
                            (/ (* (get total-votes proposal) u100) total-power)
                            u0))
      (approval-rate (if (> (get total-votes proposal) u0)
                       (/ (* (get yes-votes proposal) u100) (get total-votes proposal))
                       u0))
    )
    (asserts! (>= stacks-block-height (get end-block proposal)) ERR-VOTING-CLOSED)
    (asserts! (is-eq (get status proposal) STATUS-ACTIVE) ERR-INVALID-STATUS)
    
    ;; Check quorum and threshold
    (let
      (
        (status (if (and
                     (>= participation-rate (var-get quorum-threshold))
                     (>= approval-rate (var-get approval-threshold)))
                  STATUS-PASSED
                  STATUS-REJECTED))
      )
      (map-set proposals
        { proposal-id: proposal-id }
        (merge proposal { status: status })
      )
      (ok status)
    )
  )
)

;; Execute approved proposal
(define-public (execute-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id })
                        ERR-PROPOSAL-NOT-FOUND))
    )
    (asserts! (is-eq (get status proposal) STATUS-PASSED) ERR-INVALID-STATUS)
    (asserts! (not (get executed proposal)) ERR-INVALID-STATUS)
    
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal { status: STATUS-EXECUTED, executed: true })
    )
    (ok true)
  )
)

;; Cancel proposal (only proposer)
(define-public (cancel-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id })
                        ERR-PROPOSAL-NOT-FOUND))
    )
    (asserts! (is-eq (get proposer proposal) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status proposal) STATUS-ACTIVE) ERR-INVALID-STATUS)
    
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal { status: STATUS-CANCELLED })
    )
    (ok true)
  )
)

;; Read-Only Functions

(define-read-only (get-proposal-details (proposal-id uint))
  (ok (map-get? proposals { proposal-id: proposal-id }))
)

(define-read-only (get-vote-record (proposal-id uint) (voter principal))
  (ok (map-get? votes { proposal-id: proposal-id, voter: voter }))
)

(define-read-only (get-member-info (member-id uint))
  (ok (map-get? members { member-id: member-id }))
)

(define-read-only (get-member-by-address (address principal))
  (ok (map-get? member-by-address { address: address }))
)

(define-read-only (get-delegation-info (delegator principal))
  (ok (map-get? delegations { delegator: delegator }))
)

(define-read-only (get-voting-power (member-address principal))
  (ok (get-effective-voting-power member-address))
)

(define-read-only (is-proposal-approved (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal (ok (is-eq (get status proposal) STATUS-PASSED))
    ERR-PROPOSAL-NOT-FOUND
  )
)

(define-read-only (get-proposal-count)
  (ok (var-get proposal-nonce))
)

(define-read-only (get-member-count)
  (ok (var-get member-nonce))
)

(define-read-only (get-total-voting-power)
  (ok (var-get total-voting-power))
)

(define-read-only (get-thresholds)
  (ok {
    approval: (var-get approval-threshold),
    quorum: (var-get quorum-threshold)
  })
)

;; title: proposal-manager
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

