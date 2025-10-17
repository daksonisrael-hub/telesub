;; TeleSub Core Contract
;; Manages telecare subscriptions, monitoring sessions, and provider services

;; Constants
(define-constant ERR-NOT-AUTHORIZED u100)
(define-constant ERR-INVALID-SUBSCRIPTION u101)
(define-constant ERR-INSUFFICIENT-BALANCE u102)
(define-constant ERR-SUBSCRIPTION-EXPIRED u103)
(define-constant ERR-PROVIDER-NOT-FOUND u104)
(define-constant ERR-INVALID-TIER u105)
(define-constant ERR-SESSION-NOT-FOUND u106)
(define-constant ERR-INVALID-ALERT-TYPE u107)
(define-constant ERR-ALREADY-EXISTS u108)

(define-constant CONTRACT-OWNER tx-sender)

;; Subscription tiers with different pricing and features
(define-constant TIER-BASIC "basic")
(define-constant TIER-PREMIUM "premium")
(define-constant TIER-ADVANCED "advanced")

;; Alert severity levels
(define-constant ALERT-INFO u1)
(define-constant ALERT-WARNING u2)
(define-constant ALERT-CRITICAL u3)
(define-constant ALERT-EMERGENCY u4)

;; Data structures
(define-map subscriptions
  { subscriber: principal }
  {
    tier: (string-ascii 20),
    provider: principal,
    start-block: uint,
    duration-blocks: uint,
    price-paid: uint,
    is-active: bool,
    monitoring-sessions: uint,
    last-activity: uint
  }
)

(define-map providers
  { provider: principal }
  {
    name: (string-ascii 100),
    specialty: (string-ascii 50),
    license: (string-ascii 50),
    is-verified: bool,
    total-patients: uint,
    rating: uint,
    registration-block: uint
  }
)

(define-map monitoring-sessions
  { session-id: uint }
  {
    patient: principal,
    provider: principal,
    subscription-tier: (string-ascii 20),
    start-block: uint,
    end-block: uint,
    health-data-hash: (buff 32),
    status: (string-ascii 20),
    alerts-generated: uint
  }
)

(define-map health-alerts
  { alert-id: uint }
  {
    patient: principal,
    provider: principal,
    session-id: uint,
    alert-type: uint,
    severity: uint,
    message: (string-ascii 200),
    timestamp: uint,
    is-resolved: bool
  }
)

(define-map tier-pricing
  { tier: (string-ascii 20) }
  {
    daily-cost: uint,
    max-sessions-per-day: uint,
    features: (string-ascii 200)
  }
)

;; Global counters
(define-data-var session-counter uint u0)
(define-data-var alert-counter uint u0)
(define-data-var total-subscriptions uint u0)
(define-data-var total-providers uint u0)

;; Revenue tracking
(define-data-var total-revenue uint u0)
(define-data-var provider-revenue-share uint u70)

;; Initialize tier pricing
(map-set tier-pricing 
  { tier: TIER-BASIC }
  {
    daily-cost: u10000,
    max-sessions-per-day: u1,
    features: "Daily check-in, basic vitals"
  }
)

(map-set tier-pricing 
  { tier: TIER-PREMIUM }
  {
    daily-cost: u25000,
    max-sessions-per-day: u3,
    features: "3x daily monitoring, medication reminders"
  }
)

(map-set tier-pricing 
  { tier: TIER-ADVANCED }
  {
    daily-cost: u50000,
    max-sessions-per-day: u999,
    features: "Continuous monitoring, real-time alerts, emergency response"
  }
)

;; Private functions
(define-private (calculate-subscription-cost (tier (string-ascii 20)) (duration-days uint))
  (match (map-get? tier-pricing { tier: tier })
    pricing (* (get daily-cost pricing) duration-days)
    u0
  )
)

(define-private (is-valid-tier (tier (string-ascii 20)))
  (or 
    (is-eq tier TIER-BASIC)
    (or (is-eq tier TIER-PREMIUM) (is-eq tier TIER-ADVANCED))
  )
)

(define-private (is-subscription-active (subscriber principal))
  (match (map-get? subscriptions { subscriber: subscriber })
    subscription
      (and 
        (get is-active subscription)
        (< stacks-block-height (+ (get start-block subscription) (get duration-blocks subscription)))
      )
    false
  )
)

(define-private (increment-session-counter)
  (begin
    (var-set session-counter (+ (var-get session-counter) u1))
    (var-get session-counter)
  )
)

(define-private (increment-alert-counter)
  (begin
    (var-set alert-counter (+ (var-get alert-counter) u1))
    (var-get alert-counter)
  )
)

;; Public functions

;; Provider registration
(define-public (register-provider (name (string-ascii 100)) (specialty (string-ascii 50)) (license (string-ascii 50)))
  (let 
    (
      (provider tx-sender)
    )
    (asserts! (is-none (map-get? providers { provider: provider })) (err ERR-ALREADY-EXISTS))
    (map-set providers
      { provider: provider }
      {
        name: name,
        specialty: specialty,
        license: license,
        is-verified: false,
        total-patients: u0,
        rating: u5,
        registration-block: stacks-block-height
      }
    )
    (var-set total-providers (+ (var-get total-providers) u1))
    (ok provider)
  )
)

;; Admin function to verify providers
(define-public (verify-provider (provider principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) (err ERR-NOT-AUTHORIZED))
    (asserts! (is-some (map-get? providers { provider: provider })) (err ERR-PROVIDER-NOT-FOUND))
    (map-set providers
      { provider: provider }
      (merge (unwrap-panic (map-get? providers { provider: provider }))
             { is-verified: true })
    )
    (ok true)
  )
)

;; Create new subscription
(define-public (create-subscription (tier (string-ascii 20)) (provider principal) (duration-days uint))
  (let
    (
      (subscriber tx-sender)
      (cost (calculate-subscription-cost tier duration-days))
      (duration-blocks (* duration-days u144))
    )
    (asserts! (is-valid-tier tier) (err ERR-INVALID-TIER))
    (asserts! (is-some (map-get? providers { provider: provider })) (err ERR-PROVIDER-NOT-FOUND))
    (asserts! (> cost u0) (err ERR-INVALID-SUBSCRIPTION))
    
    (try! (stx-transfer? cost subscriber CONTRACT-OWNER))
    
    (map-set subscriptions
      { subscriber: subscriber }
      {
        tier: tier,
        provider: provider,
        start-block: stacks-block-height,
        duration-blocks: duration-blocks,
        price-paid: cost,
        is-active: true,
        monitoring-sessions: u0,
        last-activity: stacks-block-height
      }
    )
    
    (var-set total-subscriptions (+ (var-get total-subscriptions) u1))
    (var-set total-revenue (+ (var-get total-revenue) cost))
    
    (map-set providers
      { provider: provider }
      (merge (unwrap-panic (map-get? providers { provider: provider }))
             { total-patients: (+ (get total-patients (unwrap-panic (map-get? providers { provider: provider }))) u1) })
    )
    
    (ok subscriber)
  )
)

;; Start monitoring session
(define-public (start-monitoring-session (patient principal))
  (let
    (
      (provider tx-sender)
      (session-id (increment-session-counter))
    )
    (asserts! (is-some (map-get? providers { provider: provider })) (err ERR-PROVIDER-NOT-FOUND))
    (asserts! (is-subscription-active patient) (err ERR-SUBSCRIPTION-EXPIRED))
    
    (let
      (
        (subscription (unwrap-panic (map-get? subscriptions { subscriber: patient })))
      )
      (asserts! (is-eq (get provider subscription) provider) (err ERR-NOT-AUTHORIZED))
      
      (map-set monitoring-sessions
        { session-id: session-id }
        {
          patient: patient,
          provider: provider,
          subscription-tier: (get tier subscription),
          start-block: stacks-block-height,
          end-block: u0,
          health-data-hash: 0x0000000000000000000000000000000000000000000000000000000000000000,
          status: "active",
          alerts-generated: u0
        }
      )
      
      (map-set subscriptions
        { subscriber: patient }
        (merge subscription
               { 
                 monitoring-sessions: (+ (get monitoring-sessions subscription) u1),
                 last-activity: stacks-block-height
               })
      )
      
      (ok session-id)
    )
  )
)

;; Submit health data for a session
(define-public (submit-health-data (session-id uint) (data-hash (buff 32)))
  (let
    (
      (provider tx-sender)
    )
    (asserts! (is-some (map-get? monitoring-sessions { session-id: session-id })) (err ERR-SESSION-NOT-FOUND))
    
    (let
      (
        (session (unwrap-panic (map-get? monitoring-sessions { session-id: session-id })))
      )
      (asserts! (is-eq (get provider session) provider) (err ERR-NOT-AUTHORIZED))
      (asserts! (is-eq (get status session) "active") (err ERR-INVALID-SUBSCRIPTION))
      
      (map-set monitoring-sessions
        { session-id: session-id }
        (merge session { health-data-hash: data-hash })
      )
      
      (ok true)
    )
  )
)

;; Generate health alert
(define-public (generate-alert (session-id uint) (alert-type uint) (severity uint) (message (string-ascii 200)))
  (let
    (
      (provider tx-sender)
      (alert-id (increment-alert-counter))
    )
    (asserts! (is-some (map-get? monitoring-sessions { session-id: session-id })) (err ERR-SESSION-NOT-FOUND))
    (asserts! (<= severity ALERT-EMERGENCY) (err ERR-INVALID-ALERT-TYPE))
    (asserts! (>= severity ALERT-INFO) (err ERR-INVALID-ALERT-TYPE))
    
    (let
      (
        (session (unwrap-panic (map-get? monitoring-sessions { session-id: session-id })))
      )
      (asserts! (is-eq (get provider session) provider) (err ERR-NOT-AUTHORIZED))
      
      (map-set health-alerts
        { alert-id: alert-id }
        {
          patient: (get patient session),
          provider: provider,
          session-id: session-id,
          alert-type: alert-type,
          severity: severity,
          message: message,
          timestamp: stacks-block-height,
          is-resolved: false
        }
      )
      
      (map-set monitoring-sessions
        { session-id: session-id }
        (merge session
               { alerts-generated: (+ (get alerts-generated session) u1) })
      )
      
      (ok alert-id)
    )
  )
)

;; End monitoring session
(define-public (end-monitoring-session (session-id uint))
  (let
    (
      (provider tx-sender)
    )
    (asserts! (is-some (map-get? monitoring-sessions { session-id: session-id })) (err ERR-SESSION-NOT-FOUND))
    
    (let
      (
        (session (unwrap-panic (map-get? monitoring-sessions { session-id: session-id })))
      )
      (asserts! (is-eq (get provider session) provider) (err ERR-NOT-AUTHORIZED))
      (asserts! (is-eq (get status session) "active") (err ERR-INVALID-SUBSCRIPTION))
      
      (map-set monitoring-sessions
        { session-id: session-id }
        (merge session
               { 
                 end-block: stacks-block-height,
                 status: "completed"
               })
      )
      
      (ok true)
    )
  )
)

;; Resolve alert
(define-public (resolve-alert (alert-id uint))
  (let
    (
      (provider tx-sender)
    )
    (asserts! (is-some (map-get? health-alerts { alert-id: alert-id })) (err ERR-SESSION-NOT-FOUND))
    
    (let
      (
        (alert (unwrap-panic (map-get? health-alerts { alert-id: alert-id })))
      )
      (asserts! (is-eq (get provider alert) provider) (err ERR-NOT-AUTHORIZED))
      
      (map-set health-alerts
        { alert-id: alert-id }
        (merge alert { is-resolved: true })
      )
      
      (ok true)
    )
  )
)

;; Read-only functions for data access

(define-read-only (get-subscription (subscriber principal))
  (map-get? subscriptions { subscriber: subscriber })
)

(define-read-only (get-provider (provider principal))
  (map-get? providers { provider: provider })
)

(define-read-only (get-monitoring-session (session-id uint))
  (map-get? monitoring-sessions { session-id: session-id })
)

(define-read-only (get-health-alert (alert-id uint))
  (map-get? health-alerts { alert-id: alert-id })
)

(define-read-only (get-tier-pricing (tier (string-ascii 20)))
  (map-get? tier-pricing { tier: tier })
)

(define-read-only (get-system-stats)
  {
    total-subscriptions: (var-get total-subscriptions),
    total-providers: (var-get total-providers),
    total-sessions: (var-get session-counter),
    total-alerts: (var-get alert-counter),
    total-revenue: (var-get total-revenue)
  }
)

(define-read-only (check-subscription-status (subscriber principal))
  {
    is-active: (is-subscription-active subscriber),
    current-block: stacks-block-height
  }
)

