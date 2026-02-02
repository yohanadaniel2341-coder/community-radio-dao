;; Community Radio DAO Smart Contract
;; Enables listeners and funders to co-govern community radio stations

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-member (err u101))
(define-constant err-already-member (err u102))
(define-constant err-insufficient-tokens (err u103))
(define-constant err-invalid-proposal (err u104))
(define-constant err-proposal-not-active (err u105))
(define-constant err-already-voted (err u106))
(define-constant err-voting-ended (err u107))
(define-constant err-quorum-not-met (err u108))
(define-constant err-insufficient-funds (err u109))
(define-constant err-invalid-amount (err u110))
(define-constant err-show-exists (err u111))
(define-constant err-show-not-found (err u112))
(define-constant err-timeslot-occupied (err u113))
(define-constant err-invalid-delegation (err u114))
(define-constant err-withdrawal-failed (err u115))

;; Token and voting configuration
(define-constant tokens-per-stx u100)
(define-constant min-proposal-tokens u1000)
(define-constant voting-period u1440) ;; blocks (~10 days)
(define-constant quorum-percentage u30)
(define-constant emergency-fund-percentage u10)

;; Data Variables
(define-data-var total-members uint u0)
(define-data-var total-tokens uint u0)
(define-data-var treasury-balance uint u0)
(define-data-var proposal-count uint u0)
(define-data-var show-count uint u0)
(define-data-var emergency-fund uint u0)

;; Member data structure
(define-map members
  principal
  {
    tokens: uint,
    contribution-total: uint,
    join-block: uint,
    delegated-to: (optional principal),
    active: bool
  }
)

;; Voting delegation tracking
(define-map delegation-received
  principal
  { delegated-tokens: uint }
)

;; Proposal structure
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposal-type: (string-ascii 20),
    amount: uint,
    recipient: (optional principal),
    start-block: uint,
    end-block: uint,
    yes-votes: uint,
    no-votes: uint,
    executed: bool,
    cancelled: bool
  }
)

;; Vote tracking
(define-map votes
  { proposal-id: uint, voter: principal }
  { vote: bool, weight: uint }
)

;; Radio show registry
(define-map shows
  uint
  {
    host: principal,
    show-name: (string-ascii 50),
    category: (string-ascii 30),
    timeslot: uint,
    duration: uint,
    active: bool,
    listener-rating: uint
  }
)

;; Timeslot occupancy tracking (timeslot => show-id)
(define-map timeslot-schedule
  uint
  uint
)

;; Listener feedback tracking
(define-map feedback
  { show-id: uint, listener: principal }
  {
    rating: uint,
    comment: (string-ascii 200),
    block-height: uint
  }
)

;; Spending tracker for transparency
(define-map expenditures
  uint
  {
    purpose: (string-ascii 100),
    amount: uint,
    recipient: principal,
    approved-proposal: uint,
    block-height: uint
  }
)

(define-data-var expenditure-count uint u0)

;; Read-only functions

(define-read-only (get-member-info (member principal))
  (map-get? members member)
)

(define-read-only (get-member-voting-power (member principal))
  (let
    (
      (member-data (unwrap! (map-get? members member) u0))
      (delegated-data (default-to { delegated-tokens: u0 } (map-get? delegation-received member)))
    )
    (+ (get tokens member-data) (get delegated-tokens delegated-data))
  )
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-show-info (show-id uint))
  (map-get? shows show-id)
)

(define-read-only (get-timeslot-show (timeslot uint))
  (map-get? timeslot-schedule timeslot)
)

(define-read-only (get-treasury-balance)
  (var-get treasury-balance)
)

(define-read-only (get-total-members)
  (var-get total-members)
)

(define-read-only (get-total-tokens)
  (var-get total-tokens)
)

(define-read-only (get-emergency-fund)
  (var-get emergency-fund)
)

(define-read-only (calculate-quorum)
  (/ (* (var-get total-tokens) quorum-percentage) u100)
)

;; Public functions - Membership

(define-public (join-dao (amount uint))
  (let
    (
      (sender tx-sender)
      (tokens-to-mint (* amount tokens-per-stx))
    )
    (asserts! (is-none (map-get? members sender)) err-already-member)
    (asserts! (> amount u0) err-invalid-amount)
    
    (try! (stx-transfer? amount sender (as-contract tx-sender)))
    
    (map-set members sender
      {
        tokens: tokens-to-mint,
        contribution-total: amount,
        join-block: stacks-block-height,
        delegated-to: none,
        active: true
      }
    )
    
    (var-set total-members (+ (var-get total-members) u1))
    (var-set total-tokens (+ (var-get total-tokens) tokens-to-mint))
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    
    ;; Allocate to emergency fund
    (var-set emergency-fund 
      (+ (var-get emergency-fund) 
         (/ (* amount emergency-fund-percentage) u100)))
    
    (ok tokens-to-mint)
  )
)

(define-public (contribute-funds (amount uint))
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (additional-tokens (* amount tokens-per-stx))
    )
    (asserts! (> amount u0) err-invalid-amount)
    
    (try! (stx-transfer? amount sender (as-contract tx-sender)))
    
    (map-set members sender
      (merge member-data
        {
          tokens: (+ (get tokens member-data) additional-tokens),
          contribution-total: (+ (get contribution-total member-data) amount)
        }
      )
    )
    
    (var-set total-tokens (+ (var-get total-tokens) additional-tokens))
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    (var-set emergency-fund 
      (+ (var-get emergency-fund) 
         (/ (* amount emergency-fund-percentage) u100)))
    
    (ok additional-tokens)
  )
)

(define-public (delegate-vote (delegate-to principal))
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (delegate-data (unwrap! (map-get? members delegate-to) err-invalid-delegation))
      (member-tokens (get tokens member-data))
      (old-delegate (get delegated-to member-data))
    )
    (asserts! (not (is-eq sender delegate-to)) err-invalid-delegation)
    (asserts! (get active delegate-data) err-invalid-delegation)
    
    ;; Remove delegation from old delegate if exists
    (match old-delegate
      old-principal
      (let
        (
          (old-delegation (default-to { delegated-tokens: u0 } 
                          (map-get? delegation-received old-principal)))
        )
        (map-set delegation-received old-principal
          { delegated-tokens: (- (get delegated-tokens old-delegation) member-tokens) }
        )
      )
      true
    )
    
    ;; Add delegation to new delegate
    (let
      (
        (current-delegation (default-to { delegated-tokens: u0 } 
                            (map-get? delegation-received delegate-to)))
      )
      (map-set delegation-received delegate-to
        { delegated-tokens: (+ (get delegated-tokens current-delegation) member-tokens) }
      )
    )
    
    (map-set members sender
      (merge member-data { delegated-to: (some delegate-to) })
    )
    
    (ok true)
  )
)

;; Governance functions

(define-public (submit-proposal 
  (title (string-ascii 100))
  (description (string-ascii 500))
  (proposal-type (string-ascii 20))
  (amount uint)
  (recipient (optional principal)))
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (proposal-id (+ (var-get proposal-count) u1))
    )
    (asserts! (>= (get tokens member-data) min-proposal-tokens) err-insufficient-tokens)
    (asserts! (get active member-data) err-not-member)
    
    (map-set proposals proposal-id
      {
        proposer: sender,
        title: title,
        description: description,
        proposal-type: proposal-type,
        amount: amount,
        recipient: recipient,
        start-block: stacks-block-height,
        end-block: (+ stacks-block-height voting-period),
        yes-votes: u0,
        no-votes: u0,
        executed: false,
        cancelled: false
      }
    )
    
    (var-set proposal-count proposal-id)
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-yes bool))
  (let
    (
      (sender tx-sender)
      (proposal (unwrap! (map-get? proposals proposal-id) err-invalid-proposal))
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (voting-power (get-member-voting-power sender))
    )
    (asserts! (get active member-data) err-not-member)
    (asserts! (not (get cancelled proposal)) err-proposal-not-active)
    (asserts! (not (get executed proposal)) err-proposal-not-active)
    (asserts! (<= stacks-block-height (get end-block proposal)) err-voting-ended)
    (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: sender })) 
              err-already-voted)
    
    (map-set votes { proposal-id: proposal-id, voter: sender }
      { vote: vote-yes, weight: voting-power }
    )
    
    (if vote-yes
      (map-set proposals proposal-id
        (merge proposal
          { yes-votes: (+ (get yes-votes proposal) voting-power) }
        )
      )
      (map-set proposals proposal-id
        (merge proposal
          { no-votes: (+ (get no-votes proposal) voting-power) }
        )
      )
    )
    
    (ok true)
  )
)

(define-public (execute-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? proposals proposal-id) err-invalid-proposal))
      (total-votes (+ (get yes-votes proposal) (get no-votes proposal)))
      (required-quorum (calculate-quorum))
    )
    (asserts! (> stacks-block-height (get end-block proposal)) err-proposal-not-active)
    (asserts! (not (get executed proposal)) err-proposal-not-active)
    (asserts! (not (get cancelled proposal)) err-proposal-not-active)
    (asserts! (>= total-votes required-quorum) err-quorum-not-met)
    (asserts! (> (get yes-votes proposal) (get no-votes proposal)) err-quorum-not-met)
    
    ;; Execute based on proposal type
    (if (> (get amount proposal) u0)
      (begin
        (asserts! (<= (get amount proposal) (var-get treasury-balance)) 
                  err-insufficient-funds)
        (match (get recipient proposal)
          recipient-principal
          (begin
            (try! (as-contract (stx-transfer? (get amount proposal) 
                                              tx-sender 
                                              recipient-principal)))
            (var-set treasury-balance (- (var-get treasury-balance) (get amount proposal)))
            
            ;; Record expenditure
            (let ((exp-id (+ (var-get expenditure-count) u1)))
              (map-set expenditures exp-id
                {
                  purpose: (get title proposal),
                  amount: (get amount proposal),
                  recipient: recipient-principal,
                  approved-proposal: proposal-id,
                  block-height: stacks-block-height
                }
              )
              (var-set expenditure-count exp-id)
            )
            true
          )
          false
        )
      )
      true
    )
    
    (map-set proposals proposal-id
      (merge proposal { executed: true })
    )
    
    (ok true)
  )
)

;; Station operations

(define-public (register-show 
  (show-name (string-ascii 50))
  (category (string-ascii 30))
  (duration uint))
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (show-id (+ (var-get show-count) u1))
    )
    (asserts! (get active member-data) err-not-member)
    
    (map-set shows show-id
      {
        host: sender,
        show-name: show-name,
        category: category,
        timeslot: u0,
        duration: duration,
        active: true,
        listener-rating: u0
      }
    )
    
    (var-set show-count show-id)
    (ok show-id)
  )
)

(define-public (allocate-timeslot (show-id uint) (timeslot uint))
  (let
    (
      (sender tx-sender)
      (show (unwrap! (map-get? shows show-id) err-show-not-found))
    )
    (asserts! (is-eq sender (get host show)) err-owner-only)
    (asserts! (is-none (map-get? timeslot-schedule timeslot)) err-timeslot-occupied)
    
    (map-set timeslot-schedule timeslot show-id)
    (map-set shows show-id
      (merge show { timeslot: timeslot })
    )
    
    (ok true)
  )
)

(define-public (submit-feedback 
  (show-id uint)
  (rating uint)
  (comment (string-ascii 200)))
  (let
    (
      (sender tx-sender)
      (member-data (unwrap! (map-get? members sender) err-not-member))
      (show (unwrap! (map-get? shows show-id) err-show-not-found))
    )
    (asserts! (get active member-data) err-not-member)
    (asserts! (get active show) err-show-not-found)
    (asserts! (<= rating u10) err-invalid-amount)
    
    (map-set feedback { show-id: show-id, listener: sender }
      {
        rating: rating,
        comment: comment,
        block-height: stacks-block-height
      }
    )
    
    (ok true)
  )
)

(define-public (request-emergency-funds (amount uint) (reason (string-ascii 100)))
  (let
    (
      (sender tx-sender)
      (available-emergency (var-get emergency-fund))
    )
    (asserts! (is-eq sender contract-owner) err-owner-only)
    (asserts! (<= amount available-emergency) err-insufficient-funds)
    
    (try! (as-contract (stx-transfer? amount tx-sender sender)))
    (var-set emergency-fund (- available-emergency amount))
    (var-set treasury-balance (- (var-get treasury-balance) amount))
    
    (ok true)
  )
)

;; title: community-radio-dao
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

