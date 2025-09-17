;; Medical Data Encryption Contract
;; Zero-knowledge proof system for private medical data sharing

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-INVALID-DATA (err u103))
(define-constant ERR-ALREADY-EXISTS (err u104))
(define-constant ERR-INVALID-PROOF (err u105))
(define-constant ERR-ACCESS-DENIED (err u106))
(define-constant ERR-EXPIRED-ACCESS (err u107))
(define-constant ERR-INVALID-PERMISSION (err u108))

;; Data Variables
(define-data-var next-record-id uint u1)
(define-data-var contract-paused bool false)
(define-data-var encryption-key-version uint u1)

;; Patient Medical Records
(define-map patient-records
  { patient-id: principal, record-id: uint }
  {
    data-hash: (buff 32),
    encryption-key-id: uint,
    timestamp: uint,
    record-type: (string-ascii 64),
    provider-id: principal,
    is-active: bool,
    zero-knowledge-proof: (buff 64)
  }
)

;; Patient Data Access Permissions
(define-map access-permissions
  { patient-id: principal, accessor-id: principal }
  {
    granted: bool,
    access-level: uint, ;; 1=basic, 2=detailed, 3=full
    expiry-block: uint,
    granted-at: uint,
    permission-hash: (buff 32)
  }
)

;; Zero-Knowledge Proof Verifications
(define-map zk-verifications
  { verification-id: (buff 32) }
  {
    patient-id: principal,
    verifier-id: principal,
    proof-type: (string-ascii 32),
    verified-at: uint,
    is-valid: bool,
    verification-data: (buff 128)
  }
)

;; Medical Data Encryption Keys
(define-map encryption-keys
  { key-id: uint }
  {
    key-hash: (buff 32),
    created-by: principal,
    created-at: uint,
    is-active: bool,
    key-version: uint
  }
)

;; Patient Identity Verification
(define-map patient-identities
  { patient-id: principal }
  {
    identity-hash: (buff 32),
    verified: bool,
    verification-date: uint,
    verification-provider: principal,
    biometric-hash: (buff 32)
  }
)

;; Data Access Audit Trail
(define-map access-audit
  { audit-id: uint }
  {
    patient-id: principal,
    accessor-id: principal,
    access-type: (string-ascii 32),
    timestamp: uint,
    data-accessed: (string-ascii 128),
    permission-verified: bool
  }
)

;; Read-only functions

;; Get patient record
(define-read-only (get-patient-record (patient-id principal) (record-id uint))
  (map-get? patient-records { patient-id: patient-id, record-id: record-id })
)

;; Get access permissions
(define-read-only (get-access-permission (patient-id principal) (accessor-id principal))
  (map-get? access-permissions { patient-id: patient-id, accessor-id: accessor-id })
)

;; Verify zero-knowledge proof
(define-read-only (get-zk-verification (verification-id (buff 32)))
  (map-get? zk-verifications { verification-id: verification-id })
)

;; Get encryption key info
(define-read-only (get-encryption-key (key-id uint))
  (map-get? encryption-keys { key-id: key-id })
)

;; Get patient identity
(define-read-only (get-patient-identity (patient-id principal))
  (map-get? patient-identities { patient-id: patient-id })
)

;; Check if access is valid
(define-read-only (is-access-valid (patient-id principal) (accessor-id principal))
  (match (get-access-permission patient-id accessor-id)
    permission
      (and
        (get granted permission)
        (< stacks-block-height (get expiry-block permission))
      )
    false
  )
)

;; Get next record ID
(define-read-only (get-next-record-id)
  (var-get next-record-id)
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

;; Check if caller is patient
(define-private (is-patient (patient-id principal))
  (is-eq tx-sender patient-id)
)

;; Validate proof format
(define-private (is-valid-proof-format (proof (buff 64)))
  (> (len proof) u0)
)

;; Validate data hash
(define-private (is-valid-hash (hash (buff 32)))
  (is-eq (len hash) u32)
)

;; Generate audit ID
(define-private (generate-audit-id)
  (+ (* stacks-block-height u1000) (mod stacks-block-height u999))
)

;; Public functions

;; Register patient identity
(define-public (register-patient-identity
    (identity-hash (buff 32))
    (biometric-hash (buff 32))
  )
  (begin
    ;; Check if contract is paused
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    ;; Validate input hashes
    (asserts! (is-valid-hash identity-hash) ERR-INVALID-DATA)
    (asserts! (is-valid-hash biometric-hash) ERR-INVALID-DATA)
    ;; Check if identity doesn't already exist
    (asserts! (is-none (get-patient-identity tx-sender)) ERR-ALREADY-EXISTS)
    
    ;; Register patient identity
    (map-set patient-identities
      { patient-id: tx-sender }
      {
        identity-hash: identity-hash,
        verified: false,
        verification-date: stacks-block-height,
        verification-provider: tx-sender,
        biometric-hash: biometric-hash
      }
    )
    
    ;; Emit registration event
    (print {
      event: "patient-identity-registered",
      patient-id: tx-sender,
      timestamp: stacks-block-height
    })
    
    (ok true)
  )
)

;; Create medical record with encryption
(define-public (create-medical-record
    (data-hash (buff 32))
    (encryption-key-id uint)
    (record-type (string-ascii 64))
    (provider-id principal)
    (zero-knowledge-proof (buff 64))
  )
  (let
    (
      (record-id (var-get next-record-id))
    )
    ;; Check if contract is paused
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    ;; Validate inputs
    (asserts! (is-valid-hash data-hash) ERR-INVALID-DATA)
    (asserts! (is-valid-proof-format zero-knowledge-proof) ERR-INVALID-PROOF)
    (asserts! (> (len record-type) u0) ERR-INVALID-DATA)
    ;; Check if patient identity exists
    (asserts! (is-some (get-patient-identity tx-sender)) ERR-NOT-FOUND)
    
    ;; Create medical record
    (map-set patient-records
      { patient-id: tx-sender, record-id: record-id }
      {
        data-hash: data-hash,
        encryption-key-id: encryption-key-id,
        timestamp: stacks-block-height,
        record-type: record-type,
        provider-id: provider-id,
        is-active: true,
        zero-knowledge-proof: zero-knowledge-proof
      }
    )
    
    ;; Increment record ID
    (var-set next-record-id (+ record-id u1))
    
    ;; Emit record creation event
    (print {
      event: "medical-record-created",
      patient-id: tx-sender,
      record-id: record-id,
      provider-id: provider-id,
      timestamp: stacks-block-height
    })
    
    (ok record-id)
  )
)

;; Grant data access permission
(define-public (grant-access-permission
    (accessor-id principal)
    (access-level uint)
    (expiry-blocks uint)
  )
  (let
    (
      (expiry-block (+ stacks-block-height expiry-blocks))
      (permission-hash (sha256 (concat (unwrap-panic (to-consensus-buff? tx-sender)) (unwrap-panic (to-consensus-buff? accessor-id)))))
    )
    ;; Check if contract is paused
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    ;; Validate access level
    (asserts! (and (>= access-level u1) (<= access-level u3)) ERR-INVALID-PERMISSION)
    ;; Validate expiry
    (asserts! (> expiry-blocks u0) ERR-INVALID-DATA)
    ;; Cannot grant access to self
    (asserts! (not (is-eq tx-sender accessor-id)) ERR-INVALID-PERMISSION)
    
    ;; Grant access permission
    (map-set access-permissions
      { patient-id: tx-sender, accessor-id: accessor-id }
      {
        granted: true,
        access-level: access-level,
        expiry-block: expiry-block,
        granted-at: stacks-block-height,
        permission-hash: permission-hash
      }
    )
    
    ;; Emit permission granted event
    (print {
      event: "access-permission-granted",
      patient-id: tx-sender,
      accessor-id: accessor-id,
      access-level: access-level,
      expiry-block: expiry-block,
      timestamp: stacks-block-height
    })
    
    (ok true)
  )
)

;; Verify zero-knowledge proof
(define-public (verify-zk-proof
    (verification-id (buff 32))
    (patient-id principal)
    (proof-type (string-ascii 32))
    (verification-data (buff 128))
  )
  (begin
    ;; Check if contract is paused
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    ;; Check if accessor has permission
    (asserts! (is-access-valid patient-id tx-sender) ERR-ACCESS-DENIED)
    ;; Validate inputs
    (asserts! (> (len verification-data) u0) ERR-INVALID-DATA)
    (asserts! (> (len proof-type) u0) ERR-INVALID-DATA)
    
    ;; Store verification result
    (map-set zk-verifications
      { verification-id: verification-id }
      {
        patient-id: patient-id,
        verifier-id: tx-sender,
        proof-type: proof-type,
        verified-at: stacks-block-height,
        is-valid: true, ;; Simplified verification for demo
        verification-data: verification-data
      }
    )
    
    ;; Record access in audit trail
    (map-set access-audit
      { audit-id: (generate-audit-id) }
      {
        patient-id: patient-id,
        accessor-id: tx-sender,
        access-type: "zk-proof-verification",
        timestamp: stacks-block-height,
        data-accessed: proof-type,
        permission-verified: true
      }
    )
    
    ;; Emit verification event
    (print {
      event: "zk-proof-verified",
      verification-id: verification-id,
      patient-id: patient-id,
      verifier-id: tx-sender,
      proof-type: proof-type,
      timestamp: stacks-block-height
    })
    
    (ok true)
  )
)

;; Revoke access permission
(define-public (revoke-access-permission (accessor-id principal))
  (begin
    ;; Check if contract is paused
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    ;; Check if permission exists
    (asserts! (is-some (get-access-permission tx-sender accessor-id)) ERR-NOT-FOUND)
    
    ;; Revoke permission by setting granted to false
    (match (get-access-permission tx-sender accessor-id)
      permission
        (begin
          (map-set access-permissions
            { patient-id: tx-sender, accessor-id: accessor-id }
            {
              granted: false,
              access-level: (get access-level permission),
              expiry-block: (get expiry-block permission),
              granted-at: (get granted-at permission),
              permission-hash: (get permission-hash permission)
            }
          )
          true
        )
      false
    )
    
    ;; Emit permission revoked event
    (print {
      event: "access-permission-revoked",
      patient-id: tx-sender,
      accessor-id: accessor-id,
      timestamp: stacks-block-height
    })
    
    (ok true)
  )
)

;; Update medical record (patient only)
(define-public (update-medical-record
    (record-id uint)
    (new-data-hash (buff 32))
    (new-zero-knowledge-proof (buff 64))
  )
  (let
    (
      (record (unwrap! (get-patient-record tx-sender record-id) ERR-NOT-FOUND))
    )
    ;; Check if contract is paused
    (asserts! (not (var-get contract-paused)) ERR-UNAUTHORIZED)
    ;; Validate inputs
    (asserts! (is-valid-hash new-data-hash) ERR-INVALID-DATA)
    (asserts! (is-valid-proof-format new-zero-knowledge-proof) ERR-INVALID-PROOF)
    ;; Check if record is active
    (asserts! (get is-active record) ERR-INVALID-DATA)
    
    ;; Update record
    (map-set patient-records
      { patient-id: tx-sender, record-id: record-id }
      {
        data-hash: new-data-hash,
        encryption-key-id: (get encryption-key-id record),
        timestamp: stacks-block-height,
        record-type: (get record-type record),
        provider-id: (get provider-id record),
        is-active: true,
        zero-knowledge-proof: new-zero-knowledge-proof
      }
    )
    
    ;; Emit update event
    (print {
      event: "medical-record-updated",
      patient-id: tx-sender,
      record-id: record-id,
      timestamp: stacks-block-height
    })
    
    (ok true)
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

;; Create encryption key
(define-public (create-encryption-key (key-hash (buff 32)))
  (let
    (
      (key-id (var-get encryption-key-version))
    )
    (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
    (asserts! (is-valid-hash key-hash) ERR-INVALID-DATA)
    
    ;; Create encryption key
    (map-set encryption-keys
      { key-id: key-id }
      {
        key-hash: key-hash,
        created-by: tx-sender,
        created-at: stacks-block-height,
        is-active: true,
        key-version: key-id
      }
    )
    
    ;; Increment key version
    (var-set encryption-key-version (+ key-id u1))
    
    (print {
      event: "encryption-key-created",
      key-id: key-id,
      created-by: tx-sender
    })
    
    (ok key-id)
  )
)

;; title: medical-data-encryption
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

