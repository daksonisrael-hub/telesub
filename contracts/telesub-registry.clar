;; TeleSub Registry Contract
;; Manages patient registry, provider directory, device authentication, and data access control

;; Constants
(define-constant ERR-NOT-AUTHORIZED u200)
(define-constant ERR-PATIENT-NOT-FOUND u201)
(define-constant ERR-PROVIDER-NOT-FOUND u202)
(define-constant ERR-DEVICE-NOT-FOUND u203)
(define-constant ERR-ALREADY-EXISTS u204)
(define-constant ERR-INVALID-PERMISSION u205)
(define-constant ERR-ACCESS-DENIED u206)
(define-constant ERR-INVALID-DEVICE-TYPE u207)
(define-constant ERR-DEVICE-NOT-VERIFIED u208)
(define-constant ERR-INVALID-DATA-HASH u209)

(define-constant CONTRACT-OWNER tx-sender)

;; Permission levels for data access
(define-constant PERMISSION-READ u1)
(define-constant PERMISSION-WRITE u2)
(define-constant PERMISSION-ADMIN u3)

;; Device types for IoT medical devices
(define-constant DEVICE-HEART-MONITOR "heart-monitor")
(define-constant DEVICE-BLOOD-PRESSURE "blood-pressure")
(define-constant DEVICE-GLUCOSE-METER "glucose-meter")
(define-constant DEVICE-PULSE-OXIMETER "pulse-oximeter")
(define-constant DEVICE-WEIGHT-SCALE "weight-scale")
(define-constant DEVICE-TEMPERATURE "temperature")

;; Data structures for patient registry
(define-map patients
  { patient-id: principal }
  {
    encrypted-profile: (buff 256),
    emergency-contact: (string-ascii 100),
    medical-conditions: (string-ascii 300),
    registration-timestamp: uint,
    is-active: bool,
    privacy-level: uint,
    data-sharing-consent: bool,
    last-update: uint
  }
)

;; Provider directory with certification details
(define-map provider-directory
  { provider-id: principal }
  {
    organization-name: (string-ascii 200),
    specialties: (string-ascii 200),
    certifications: (string-ascii 300),
    contact-info: (string-ascii 150),
    is-certified: bool,
    certification-expiry: uint,
    patients-served: uint,
    registration-date: uint
  }
)

;; Medical device registry
(define-map medical-devices
  { device-id: (string-ascii 64) }
  {
    device-type: (string-ascii 50),
    manufacturer: (string-ascii 100),
    model: (string-ascii 100),
    serial-number: (string-ascii 100),
    owner-patient: principal,
    is-verified: bool,
    last-calibration: uint,
    registration-block: uint,
    firmware-version: (string-ascii 20)
  }
)

;; Access control permissions
(define-map data-permissions
  { patient: principal, accessor: principal }
  {
    permission-level: uint,
    granted-by: principal,
    granted-at: uint,
    expires-at: uint,
    is-active: bool,
    purpose: (string-ascii 200)
  }
)

;; Patient health data audit trail
(define-map health-data-audit
  { audit-id: uint }
  {
    patient: principal,
    accessor: principal,
    data-hash: (buff 32),
    access-type: (string-ascii 20),
    timestamp: uint,
    device-id: (string-ascii 64),
    session-reference: uint
  }
)

;; Emergency contacts and alerts
(define-map emergency-contacts
  { patient: principal, contact-id: uint }
  {
    contact-name: (string-ascii 100),
    contact-phone: (string-ascii 20),
    contact-email: (string-ascii 100),
    relationship: (string-ascii 50),
    priority-level: uint,
    is-active: bool
  }
)

;; Medical history records
(define-map medical-history
  { patient: principal, record-id: uint }
  {
    record-type: (string-ascii 50),
    encrypted-data: (buff 512),
    recorded-by: principal,
    timestamp: uint,
    is-verified: bool,
    access-level: uint
  }
)

;; Global counters
(define-data-var audit-counter uint u0)
(define-data-var contact-counter uint u0)
(define-data-var record-counter uint u0)
(define-data-var total-patients uint u0)
(define-data-var total-devices uint u0)

;; System configuration
(define-data-var data-retention-blocks uint u1051200) ;; Approximately 2 years
(define-data-var require-device-verification bool true)

;; Private helper functions
(define-private (increment-audit-counter)
  (begin
    (var-set audit-counter (+ (var-get audit-counter) u1))
    (var-get audit-counter)
  )
)

(define-private (increment-contact-counter)
  (begin
    (var-set contact-counter (+ (var-get contact-counter) u1))
    (var-get contact-counter)
  )
)

(define-private (increment-record-counter)
  (begin
    (var-set record-counter (+ (var-get record-counter) u1))
    (var-get record-counter)
  )
)

(define-private (is-valid-device-type (device-type (string-ascii 50)))
  (or 
    (is-eq device-type DEVICE-HEART-MONITOR)
    (or (is-eq device-type DEVICE-BLOOD-PRESSURE)
    (or (is-eq device-type DEVICE-GLUCOSE-METER)
    (or (is-eq device-type DEVICE-PULSE-OXIMETER)
    (or (is-eq device-type DEVICE-WEIGHT-SCALE)
        (is-eq device-type DEVICE-TEMPERATURE)))))
  )
)

(define-private (has-permission (patient principal) (accessor principal) (required-level uint))
  (match (map-get? data-permissions { patient: patient, accessor: accessor })
    permission
      (and 
        (get is-active permission)
        (>= (get permission-level permission) required-level)
        (< stacks-block-height (get expires-at permission))
      )
    false
  )
)

(define-private (log-data-access (patient principal) (accessor principal) (data-hash (buff 32)) (access-type (string-ascii 20)) (device-id (string-ascii 64)) (session-ref uint))
  (let
    (
      (audit-id (increment-audit-counter))
    )
    (map-set health-data-audit
      { audit-id: audit-id }
      {
        patient: patient,
        accessor: accessor,
        data-hash: data-hash,
        access-type: access-type,
        timestamp: stacks-block-height,
        device-id: device-id,
        session-reference: session-ref
      }
    )
    audit-id
  )
)

;; Public functions

;; Patient registration
(define-public (register-patient (encrypted-profile (buff 256)) (emergency-contact (string-ascii 100)) (medical-conditions (string-ascii 300)))
  (let
    (
      (patient tx-sender)
    )
    (asserts! (is-none (map-get? patients { patient-id: patient })) (err ERR-ALREADY-EXISTS))
    
    (map-set patients
      { patient-id: patient }
      {
        encrypted-profile: encrypted-profile,
        emergency-contact: emergency-contact,
        medical-conditions: medical-conditions,
        registration-timestamp: stacks-block-height,
        is-active: true,
        privacy-level: u2, ;; Default medium privacy
        data-sharing-consent: false,
        last-update: stacks-block-height
      }
    )
    
    (var-set total-patients (+ (var-get total-patients) u1))
    (ok patient)
  )
)

;; Provider directory registration
(define-public (register-provider-directory (org-name (string-ascii 200)) (specialties (string-ascii 200)) (certifications (string-ascii 300)) (contact-info (string-ascii 150)))
  (let
    (
      (provider tx-sender)
    )
    (asserts! (is-none (map-get? provider-directory { provider-id: provider })) (err ERR-ALREADY-EXISTS))
    
    (map-set provider-directory
      { provider-id: provider }
      {
        organization-name: org-name,
        specialties: specialties,
        certifications: certifications,
        contact-info: contact-info,
        is-certified: false,
        certification-expiry: (+ stacks-block-height (var-get data-retention-blocks)),
        patients-served: u0,
        registration-date: stacks-block-height
      }
    )
    
    (ok provider)
  )
)

;; Device registration
(define-public (register-device (device-id (string-ascii 64)) (device-type (string-ascii 50)) (manufacturer (string-ascii 100)) (model (string-ascii 100)) (serial-number (string-ascii 100)) (firmware-version (string-ascii 20)))
  (let
    (
      (patient tx-sender)
    )
    (asserts! (is-some (map-get? patients { patient-id: patient })) (err ERR-PATIENT-NOT-FOUND))
    (asserts! (is-none (map-get? medical-devices { device-id: device-id })) (err ERR-ALREADY-EXISTS))
    (asserts! (is-valid-device-type device-type) (err ERR-INVALID-DEVICE-TYPE))
    
    (map-set medical-devices
      { device-id: device-id }
      {
        device-type: device-type,
        manufacturer: manufacturer,
        model: model,
        serial-number: serial-number,
        owner-patient: patient,
        is-verified: false,
        last-calibration: stacks-block-height,
        registration-block: stacks-block-height,
        firmware-version: firmware-version
      }
    )
    
    (var-set total-devices (+ (var-get total-devices) u1))
    (ok device-id)
  )
)

;; Grant data access permission
(define-public (grant-data-permission (accessor principal) (permission-level uint) (duration-blocks uint) (purpose (string-ascii 200)))
  (let
    (
      (patient tx-sender)
    )
    (asserts! (is-some (map-get? patients { patient-id: patient })) (err ERR-PATIENT-NOT-FOUND))
    (asserts! (<= permission-level PERMISSION-ADMIN) (err ERR-INVALID-PERMISSION))
    (asserts! (>= permission-level PERMISSION-READ) (err ERR-INVALID-PERMISSION))
    
    (map-set data-permissions
      { patient: patient, accessor: accessor }
      {
        permission-level: permission-level,
        granted-by: patient,
        granted-at: stacks-block-height,
        expires-at: (+ stacks-block-height duration-blocks),
        is-active: true,
        purpose: purpose
      }
    )
    
    (ok true)
  )
)

;; Revoke data access permission
(define-public (revoke-data-permission (accessor principal))
  (let
    (
      (patient tx-sender)
    )
    (asserts! (is-some (map-get? patients { patient-id: patient })) (err ERR-PATIENT-NOT-FOUND))
    (asserts! (is-some (map-get? data-permissions { patient: patient, accessor: accessor })) (err ERR-ACCESS-DENIED))
    
    (map-set data-permissions
      { patient: patient, accessor: accessor }
      (merge (unwrap-panic (map-get? data-permissions { patient: patient, accessor: accessor }))
             { is-active: false })
    )
    
    (ok true)
  )
)

;; Submit health data with access control
(define-public (submit-health-data (patient principal) (data-hash (buff 32)) (device-id (string-ascii 64)) (session-ref uint))
  (let
    (
      (accessor tx-sender)
    )
    (asserts! (is-some (map-get? patients { patient-id: patient })) (err ERR-PATIENT-NOT-FOUND))
    (asserts! (has-permission patient accessor PERMISSION-WRITE) (err ERR-ACCESS-DENIED))
    (asserts! (is-some (map-get? medical-devices { device-id: device-id })) (err ERR-DEVICE-NOT-FOUND))
    
    ;; Check if device verification is required and device is verified
    (if (var-get require-device-verification)
      (asserts! (get is-verified (unwrap-panic (map-get? medical-devices { device-id: device-id }))) (err ERR-DEVICE-NOT-VERIFIED))
      true
    )
    
    ;; Log the data submission
    (log-data-access patient accessor data-hash "write" device-id session-ref)
    
    (ok true)
  )
)

;; Access patient health data
(define-public (access-health-data (patient principal) (data-hash (buff 32)) (device-id (string-ascii 64)) (session-ref uint))
  (let
    (
      (accessor tx-sender)
    )
    (asserts! (is-some (map-get? patients { patient-id: patient })) (err ERR-PATIENT-NOT-FOUND))
    (asserts! (has-permission patient accessor PERMISSION-READ) (err ERR-ACCESS-DENIED))
    
    ;; Log the data access
    (log-data-access patient accessor data-hash "read" device-id session-ref)
    
    (ok true)
  )
)

;; Add emergency contact
(define-public (add-emergency-contact (contact-name (string-ascii 100)) (contact-phone (string-ascii 20)) (contact-email (string-ascii 100)) (relationship (string-ascii 50)) (priority-level uint))
  (let
    (
      (patient tx-sender)
      (contact-id (increment-contact-counter))
    )
    (asserts! (is-some (map-get? patients { patient-id: patient })) (err ERR-PATIENT-NOT-FOUND))
    (asserts! (<= priority-level u5) (err ERR-INVALID-PERMISSION))
    
    (map-set emergency-contacts
      { patient: patient, contact-id: contact-id }
      {
        contact-name: contact-name,
        contact-phone: contact-phone,
        contact-email: contact-email,
        relationship: relationship,
        priority-level: priority-level,
        is-active: true
      }
    )
    
    (ok contact-id)
  )
)

;; Add medical history record
(define-public (add-medical-record (patient principal) (record-type (string-ascii 50)) (encrypted-data (buff 512)))
  (let
    (
      (provider tx-sender)
      (record-id (increment-record-counter))
    )
    (asserts! (is-some (map-get? patients { patient-id: patient })) (err ERR-PATIENT-NOT-FOUND))
    (asserts! (has-permission patient provider PERMISSION-WRITE) (err ERR-ACCESS-DENIED))
    
    (map-set medical-history
      { patient: patient, record-id: record-id }
      {
        record-type: record-type,
        encrypted-data: encrypted-data,
        recorded-by: provider,
        timestamp: stacks-block-height,
        is-verified: false,
        access-level: PERMISSION-READ
      }
    )
    
    (ok record-id)
  )
)

;; Verify medical device (admin function)
(define-public (verify-device (device-id (string-ascii 64)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) (err ERR-NOT-AUTHORIZED))
    (asserts! (is-some (map-get? medical-devices { device-id: device-id })) (err ERR-DEVICE-NOT-FOUND))
    
    (map-set medical-devices
      { device-id: device-id }
      (merge (unwrap-panic (map-get? medical-devices { device-id: device-id }))
             { is-verified: true, last-calibration: stacks-block-height })
    )
    
    (ok true)
  )
)

;; Certify provider (admin function)
(define-public (certify-provider (provider principal) (expiry-blocks uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) (err ERR-NOT-AUTHORIZED))
    (asserts! (is-some (map-get? provider-directory { provider-id: provider })) (err ERR-PROVIDER-NOT-FOUND))
    
    (map-set provider-directory
      { provider-id: provider }
      (merge (unwrap-panic (map-get? provider-directory { provider-id: provider }))
             { is-certified: true, certification-expiry: (+ stacks-block-height expiry-blocks) })
    )
    
    (ok true)
  )
)

;; Read-only functions

(define-read-only (get-patient-info (patient-id principal))
  (map-get? patients { patient-id: patient-id })
)

(define-read-only (get-provider-info (provider-id principal))
  (map-get? provider-directory { provider-id: provider-id })
)

(define-read-only (get-device-info (device-id (string-ascii 64)))
  (map-get? medical-devices { device-id: device-id })
)

(define-read-only (get-data-permission (patient principal) (accessor principal))
  (map-get? data-permissions { patient: patient, accessor: accessor })
)

(define-read-only (get-audit-record (audit-id uint))
  (map-get? health-data-audit { audit-id: audit-id })
)

(define-read-only (get-emergency-contact (patient principal) (contact-id uint))
  (map-get? emergency-contacts { patient: patient, contact-id: contact-id })
)

(define-read-only (get-medical-record (patient principal) (record-id uint))
  (map-get? medical-history { patient: patient, record-id: record-id })
)

(define-read-only (check-access-permission (patient principal) (accessor principal) (required-level uint))
  (has-permission patient accessor required-level)
)

(define-read-only (get-registry-stats)
  {
    total-patients: (var-get total-patients),
    total-devices: (var-get total-devices),
    total-audit-records: (var-get audit-counter),
    total-emergency-contacts: (var-get contact-counter),
    total-medical-records: (var-get record-counter),
    data-retention-blocks: (var-get data-retention-blocks),
    device-verification-required: (var-get require-device-verification)
  }
)

