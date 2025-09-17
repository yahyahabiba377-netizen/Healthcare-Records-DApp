;; Insurance Claim Automation Contract
;; Automated health insurance claims based on verified medical events

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u201))
(define-constant ERR-NOT-FOUND (err u202))
(define-constant ERR-INVALID-CLAIM (err u203))
(define-constant ERR-CLAIM-EXISTS (err u204))
(define-constant ERR-INVALID-POLICY (err u205))
(define-constant ERR-CLAIM-DENIED (err u206))
(define-constant ERR-INSUFFICIENT-COVERAGE (err u207))
(define-constant ERR-EXPIRED-POLICY (err u208))
(define-constant ERR-INVALID-AMOUNT (err u209))
(define-constant ERR-PROCESSING-FAILED (err u210))

;; Claim Status Constants
(define-constant CLAIM-STATUS-PENDING u1)
(define-constant CLAIM-STATUS-APPROVED u2)
(define-constant CLAIM-STATUS-DENIED u3)
(define-constant CLAIM-STATUS-PAID u4)
(define-constant CLAIM-STATUS-CANCELLED u5)

;; Policy Types
(define-constant POLICY-TYPE-BASIC u1)
(define-constant POLICY-TYPE-STANDARD u2)
(define-constant POLICY-TYPE-PREMIUM u3)

;; Data Variables
(define-data-var next-claim-id uint u1)
(define-data-var next-policy-id uint u1)
(define-data-var contract-paused bool false)
(define-data-var processing-fee uint u100) ;; Fee for automated processing

;; Insurance Policies
(define-map insurance-policies
  { policy-id: uint }
  {
    policy-holder: principal,
    insurer: principal,
    policy-type: uint,
    coverage-amount: uint,
    premium-amount: uint,
    start-date: uint,
    end-date: uint,
    is-active: bool,
    coverage-details: (string-ascii 256)
  }
)

;; Insurance Claims
(define-map insurance-claims
  { claim-id: uint }
  {
    policy-id: uint,
    claimant: principal,
    claim-amount: uint,
    claim-type: (string-ascii 64),
    medical-event-hash: (buff 32),
    submitted-at: uint,
    status: uint,
    approved-amount: uint,
    processing-date: uint,
    notes: (string-ascii 512)
  }
)

;; Medical Event Verifications
(define-map medical-event-verifications
  { event-hash: (buff 32) }
  {
    patient-id: principal,
    provider-id: principal,
    event-type: (string-ascii 64),
    event-date: uint,
    verification-proof: (buff 128),
    cost-amount: uint,
    is-verified: bool,
    verification-timestamp: uint
  }
)

;; Automated Processing Rules
(define-map processing-rules
  { rule-id: uint }
  {
    policy-type: uint,
    event-type: (string-ascii 64),
    max-auto-approve: uint,
    coverage-percentage: uint,
    requires-manual-review: bool,
    created-by: principal,
    is-active: bool
  }
)

;; Claim Processing History
(define-map processing-history
  { history-id: uint }
  {
    claim-id: uint,
    action: (string-ascii 32),
    actor: principal,
    timestamp: uint,
    previous-status: uint,
    new-status: uint,
    notes: (string-ascii 256)
  }
)

;; Policy Premium Payments
(define-map premium-payments
  { payment-id: uint }
  {
    policy-id: uint,
    payer: principal,
    amount: uint,
    payment-date: uint,
    payment-method: (string-ascii 32),
    is-confirmed: bool
  }
)

;; Read-only functions

;; Get insurance policy
(define-read-only (get-insurance-policy (policy-id uint))
  (map-get? insurance-policies { policy-id: policy-id })
)

;; Get insurance claim
(define-read-only (get-insurance-claim (claim-id uint))
  (map-get? insurance-claims { claim-id: claim-id })
)

;; Get medical event verification
(define-read-only (get-medical-event-verification (event-hash (buff 32)))
  (map-get? medical-event-verifications { event-hash: event-hash })
)

;; Get processing rule
(define-read-only (get-processing-rule (rule-id uint))
  (map-get? processing-rules { rule-id: rule-id })
)

;; Check if policy is active
(define-read-only (is-policy-active (policy-id uint))
  (match (get-insurance-policy policy-id)
    policy
      (and
        (get is-active policy)
        (>= stacks-block-height (get start-date policy))
        (<= stacks-block-height (get end-date policy))
      )
    false
  )
)

;; Calculate coverage amount
(define-read-only (calculate-coverage-amount (policy-id uint) (claim-amount uint))
  (match (get-insurance-policy policy-id)
    policy
      (let
        (
          (coverage-amount (get coverage-amount policy))
        )
        (if (<= claim-amount coverage-amount)
          claim-amount
          coverage-amount
        )
      )
    u0
  )
)

;; Get next claim ID
(define-read-only (get-next-claim-id)
  (var-get next-claim-id)
)

;; Get next policy ID
(define-read-only (get-next-policy-id)
  (var-get next-policy-id)
)

;; Check if contract is paused
(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

;; Private functions

;; Check if caller is contract owner
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

;; Validate claim amount
(define-private (is-valid-claim-amount (amount uint))
  (> amount u0)
)

;; Validate medical event hash
(define-private (is-valid-event-hash (event-hash (buff 32)))
  (is-eq (len event-hash) u32)
)

;; Check if medical event is verified
(define-private (is-medical-event-verified (event-hash (buff 32)))
  (match (get-medical-event-verification event-hash)
    event (get is-verified event)
    false
  )
)

;; Generate processing history ID
(define-private (generate-history-id)
  (+ (* stacks-block-height u100) (mod stacks-block-height u99))
)

;; Check auto-approval eligibility
(define-private (can-auto-approve (policy-id uint) (claim-amount uint) (event-type (string-ascii 64)))
  (match (get-insurance-policy policy-id)
    policy
      (let
        (
          (policy-type (get policy-type policy))
          ;; Simplified rule checking - in practice would check processing-rules map
          (max-auto-amount (if (is-eq policy-type POLICY-TYPE-PREMIUM) u10000 u5000))
        )
        (and
          (<= claim-amount max-auto-amount)
          (> (len event-type) u0)
        )
      )
    false
  )
)

;; Public functions

;; Create insurance policy
(define-public (create-insurance-policy
    (policy-holder principal)
    (policy-type uint)
    (coverage-amount uint)
    (premium-amount uint)
    (duration-blocks uint)
    (coverage-details (string-ascii 256))
  )
  (let
    (
      (policy-id (var-get next-policy-id))
      (start-date stacks-block-height)
      (end-date (+ stacks-block-height duration-blocks))
    )
    ;; Check if contract is paused
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    ;; Validate inputs
    (asserts! (> coverage-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (> premium-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (and (>= policy-type u1) (<= policy-type u3)) ERR-INVALID-POLICY)
    (asserts! (> duration-blocks u0) ERR-INVALID-POLICY)
    ;; Only insurers can create policies (simplified - in practice would have insurer registry)
    
    ;; Create insurance policy
    (map-set insurance-policies
      { policy-id: policy-id }
      {
        policy-holder: policy-holder,
        insurer: tx-sender,
        policy-type: policy-type,
        coverage-amount: coverage-amount,
        premium-amount: premium-amount,
        start-date: start-date,
        end-date: end-date,
        is-active: true,
        coverage-details: coverage-details
      }
    )
    
    ;; Increment next policy ID
    (var-set next-policy-id (+ policy-id u1))
    
    ;; Emit policy creation event
    (print {
      event: "insurance-policy-created",
      policy-id: policy-id,
      policy-holder: policy-holder,
      insurer: tx-sender,
      coverage-amount: coverage-amount,
      timestamp: stacks-block-height
    })
    
    (ok policy-id)
  )
)

;; Verify medical event
(define-public (verify-medical-event
    (event-hash (buff 32))
    (patient-id principal)
    (event-type (string-ascii 64))
    (cost-amount uint)
    (verification-proof (buff 128))
  )
  (begin
    ;; Check if contract is paused
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    ;; Validate inputs
    (asserts! (is-valid-event-hash event-hash) ERR-INVALID-CLAIM)
    (asserts! (> (len event-type) u0) ERR-INVALID-CLAIM)
    (asserts! (> cost-amount u0) ERR-INVALID-AMOUNT)
    ;; Check if event not already verified
    (asserts! (is-none (get-medical-event-verification event-hash)) ERR-CLAIM-EXISTS)
    ;; In practice, would verify that tx-sender is authorized medical provider
    
    ;; Store medical event verification
    (map-set medical-event-verifications
      { event-hash: event-hash }
      {
        patient-id: patient-id,
        provider-id: tx-sender,
        event-type: event-type,
        event-date: stacks-block-height,
        verification-proof: verification-proof,
        cost-amount: cost-amount,
        is-verified: true,
        verification-timestamp: stacks-block-height
      }
    )
    
    ;; Emit verification event
    (print {
      event: "medical-event-verified",
      event-hash: event-hash,
      patient-id: patient-id,
      provider-id: tx-sender,
      event-type: event-type,
      cost-amount: cost-amount,
      timestamp: stacks-block-height
    })
    
    (ok true)
  )
)

;; Submit insurance claim
(define-public (submit-insurance-claim
    (policy-id uint)
    (claim-amount uint)
    (claim-type (string-ascii 64))
    (medical-event-hash (buff 32))
  )
  (let
    (
      (claim-id (var-get next-claim-id))
      (policy (unwrap! (get-insurance-policy policy-id) ERR-NOT-FOUND))
    )
    ;; Check if contract is paused
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    ;; Validate inputs
    (asserts! (is-valid-claim-amount claim-amount) ERR-INVALID-AMOUNT)
    (asserts! (is-valid-event-hash medical-event-hash) ERR-INVALID-CLAIM)
    (asserts! (> (len claim-type) u0) ERR-INVALID-CLAIM)
    ;; Check if policy is active
    (asserts! (is-policy-active policy-id) ERR-EXPIRED-POLICY)
    ;; Check if claimant is policy holder
    (asserts! (is-eq tx-sender (get policy-holder policy)) ERR-UNAUTHORIZED)
    ;; Check if medical event is verified
    (asserts! (is-medical-event-verified medical-event-hash) ERR-INVALID-CLAIM)
    
    ;; Create insurance claim
    (map-set insurance-claims
      { claim-id: claim-id }
      {
        policy-id: policy-id,
        claimant: tx-sender,
        claim-amount: claim-amount,
        claim-type: claim-type,
        medical-event-hash: medical-event-hash,
        submitted-at: stacks-block-height,
        status: CLAIM-STATUS-PENDING,
        approved-amount: u0,
        processing-date: u0,
        notes: ""
      }
    )
    
    ;; Increment next claim ID
    (var-set next-claim-id (+ claim-id u1))
    
    ;; Record in processing history
    (map-set processing-history
      { history-id: (generate-history-id) }
      {
        claim-id: claim-id,
        action: "claim-submitted",
        actor: tx-sender,
        timestamp: stacks-block-height,
        previous-status: u0,
        new-status: CLAIM-STATUS-PENDING,
        notes: "Claim submitted for review"
      }
    )
    
    ;; Emit claim submission event
    (print {
      event: "insurance-claim-submitted",
      claim-id: claim-id,
      policy-id: policy-id,
      claimant: tx-sender,
      claim-amount: claim-amount,
      claim-type: claim-type,
      timestamp: stacks-block-height
    })
    
    (ok claim-id)
  )
)

;; Process insurance claim (automated)
(define-public (process-claim (claim-id uint))
  (let
    (
      (claim (unwrap! (get-insurance-claim claim-id) ERR-NOT-FOUND))
      (policy-id (get policy-id claim))
      (claim-amount (get claim-amount claim))
      (event-type (get claim-type claim))
      (coverage-amount (calculate-coverage-amount policy-id claim-amount))
      (auto-approve-eligible (can-auto-approve policy-id claim-amount event-type))
    )
    ;; Check if contract is paused
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    ;; Check if claim is pending
    (asserts! (is-eq (get status claim) CLAIM-STATUS-PENDING) ERR-INVALID-CLAIM)
    ;; In practice, would check if processor is authorized
    
    ;; Process claim based on rules
    (if auto-approve-eligible
      (begin
        ;; Auto-approve claim
        (map-set insurance-claims
          { claim-id: claim-id }
          {
            policy-id: (get policy-id claim),
            claimant: (get claimant claim),
            claim-amount: (get claim-amount claim),
            claim-type: (get claim-type claim),
            medical-event-hash: (get medical-event-hash claim),
            submitted-at: (get submitted-at claim),
            status: CLAIM-STATUS-APPROVED,
            approved-amount: coverage-amount,
            processing-date: stacks-block-height,
            notes: "Auto-approved by system"
          }
        )
        
        ;; Record processing history
        (map-set processing-history
          { history-id: (generate-history-id) }
          {
            claim-id: claim-id,
            action: "auto-approved",
            actor: tx-sender,
            timestamp: stacks-block-height,
            previous-status: CLAIM-STATUS-PENDING,
            new-status: CLAIM-STATUS-APPROVED,
            notes: "Automatically approved"
          }
        )
        
        ;; Emit approval event
        (print {
          event: "insurance-claim-approved",
          claim-id: claim-id,
          approved-amount: coverage-amount,
          processing-type: "automated",
          timestamp: stacks-block-height
        })
        
        (ok coverage-amount)
      )
      ;; Requires manual review
      (begin
        (map-set insurance-claims
          { claim-id: claim-id }
          {
            policy-id: (get policy-id claim),
            claimant: (get claimant claim),
            claim-amount: (get claim-amount claim),
            claim-type: (get claim-type claim),
            medical-event-hash: (get medical-event-hash claim),
            submitted-at: (get submitted-at claim),
            status: CLAIM-STATUS-PENDING,
            approved-amount: u0,
            processing-date: stacks-block-height,
            notes: "Requires manual review"
          }
        )
        
        ;; Record processing history
        (map-set processing-history
          { history-id: (generate-history-id) }
          {
            claim-id: claim-id,
            action: "manual-review-required",
            actor: tx-sender,
            timestamp: stacks-block-height,
            previous-status: CLAIM-STATUS-PENDING,
            new-status: CLAIM-STATUS-PENDING,
            notes: "Claim requires manual review"
          }
        )
        
        ;; Emit manual review event
        (print {
          event: "claim-requires-manual-review",
          claim-id: claim-id,
          reason: "exceeds-auto-approval-limit",
          timestamp: stacks-block-height
        })
        
        (ok u0)
      )
    )
  )
)

;; Pay approved claim
(define-public (pay-claim (claim-id uint))
  (let
    (
      (claim (unwrap! (get-insurance-claim claim-id) ERR-NOT-FOUND))
      (policy-id (get policy-id claim))
      (policy (unwrap! (get-insurance-policy policy-id) ERR-NOT-FOUND))
    )
    ;; Check if contract is paused
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    ;; Check if claim is approved
    (asserts! (is-eq (get status claim) CLAIM-STATUS-APPROVED) ERR-INVALID-CLAIM)
    ;; Check if caller is insurer
    (asserts! (is-eq tx-sender (get insurer policy)) ERR-UNAUTHORIZED)
    
    ;; Mark claim as paid
    (map-set insurance-claims
      { claim-id: claim-id }
      {
        policy-id: (get policy-id claim),
        claimant: (get claimant claim),
        claim-amount: (get claim-amount claim),
        claim-type: (get claim-type claim),
        medical-event-hash: (get medical-event-hash claim),
        submitted-at: (get submitted-at claim),
        status: CLAIM-STATUS-PAID,
        approved-amount: (get approved-amount claim),
        processing-date: (get processing-date claim),
        notes: "Claim paid successfully"
      }
    )
    
    ;; Record payment in history
    (map-set processing-history
      { history-id: (generate-history-id) }
      {
        claim-id: claim-id,
        action: "claim-paid",
        actor: tx-sender,
        timestamp: stacks-block-height,
        previous-status: CLAIM-STATUS-APPROVED,
        new-status: CLAIM-STATUS-PAID,
        notes: "Payment processed successfully"
      }
    )
    
    ;; Emit payment event
    (print {
      event: "insurance-claim-paid",
      claim-id: claim-id,
      amount-paid: (get approved-amount claim),
      recipient: (get claimant claim),
      timestamp: stacks-block-height
    })
    
    (ok (get approved-amount claim))
  )
)

;; Administrative functions

;; Pause/unpause contract
(define-public (set-contract-paused (paused bool))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (var-set contract-paused paused)
    (print { event: "contract-pause-state-changed", paused: paused })
    (ok true)
  )
)

;; Update processing fee
(define-public (set-processing-fee (new-fee uint))
  (begin
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (var-set processing-fee new-fee)
    (print { event: "processing-fee-updated", new-fee: new-fee })
    (ok true)
  )
)

;; title: insurance-claim-automation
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

