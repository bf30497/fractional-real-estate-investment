;; Property Tokenization Contract
;; Tokenize real estate assets into fractional shares, manage property valuations,
;; handle ownership transfers, verify property authenticity, and maintain legal compliance

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_INVALID_AMOUNT (err u102))
(define-constant ERR_PROPERTY_EXISTS (err u103))
(define-constant ERR_INSUFFICIENT_SHARES (err u104))
(define-constant ERR_INVALID_PROPERTY (err u105))
(define-constant ERR_NOT_VERIFIED (err u106))

;; Data Variables
(define-data-var next-property-id uint u1)
(define-data-var total-properties uint u0)
(define-data-var total-token-supply uint u0)

;; Property Status
(define-constant STATUS_PENDING u1)
(define-constant STATUS_VERIFIED u2)
(define-constant STATUS_ACTIVE u3)
(define-constant STATUS_INACTIVE u4)

;; Property Information
(define-map properties
  { property-id: uint }
  {
    owner: principal,
    address: (string-ascii 256),
    property-type: (string-ascii 64),
    total-shares: uint,
    share-price: uint,
    current-valuation: uint,
    rental-income: uint,
    status: uint,
    verification-date: (optional uint),
    created-at: uint,
    metadata-uri: (string-ascii 256)
  }
)

;; Token Holdings (fractional ownership)
(define-map token-holdings
  { property-id: uint, holder: principal }
  { shares: uint }
)

;; Total shares per property
(define-map property-shares
  { property-id: uint }
  { issued-shares: uint, available-shares: uint }
)

;; Property Valuations (historical)
(define-map property-valuations
  { property-id: uint, valuation-id: uint }
  {
    valuation: uint,
    valuator: principal,
    valuation-date: uint,
    methodology: (string-ascii 128)
  }
)

;; Shareholder Registry
(define-map shareholder-info
  { property-id: uint, shareholder: principal }
  {
    shares-owned: uint,
    purchase-date: uint,
    total-invested: uint,
    dividends-received: uint
  }
)

;; Property Transfer Records
(define-map transfer-records
  { transfer-id: uint }
  {
    property-id: uint,
    from: principal,
    to: principal,
    shares: uint,
    price-per-share: uint,
    transfer-date: uint
  }
)

(define-data-var next-transfer-id uint u1)
(define-data-var next-valuation-id uint u1)

;; Register Property
(define-public (register-property
  (address (string-ascii 256))
  (property-type (string-ascii 64))
  (total-shares uint)
  (share-price uint)
  (initial-valuation uint)
  (metadata-uri (string-ascii 256))
)
  (let
    (
      (property-id (var-get next-property-id))
      (current-block burn-block-height)
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> total-shares u0) ERR_INVALID_AMOUNT)
    (asserts! (> share-price u0) ERR_INVALID_AMOUNT)
    (asserts! (> initial-valuation u0) ERR_INVALID_AMOUNT)
    
    ;; Create property record
    (map-set properties
      { property-id: property-id }
      {
        owner: tx-sender,
        address: address,
        property-type: property-type,
        total-shares: total-shares,
        share-price: share-price,
        current-valuation: initial-valuation,
        rental-income: u0,
        status: STATUS_PENDING,
        verification-date: none,
        created-at: current-block,
        metadata-uri: metadata-uri
      }
    )
    
    ;; Initialize share tracking
    (map-set property-shares
      { property-id: property-id }
      { issued-shares: u0, available-shares: total-shares }
    )
    
    ;; Record initial valuation
    (map-set property-valuations
      { property-id: property-id, valuation-id: u1 }
      {
        valuation: initial-valuation,
        valuator: tx-sender,
        valuation-date: current-block,
        methodology: "initial-assessment"
      }
    )
    
    ;; Update counters
    (var-set next-property-id (+ property-id u1))
    (var-set total-properties (+ (var-get total-properties) u1))
    
    (ok property-id)
  )
)

;; Verify Property
(define-public (verify-property (property-id uint))
  (let
    (
      (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR_NOT_FOUND))
      (current-block burn-block-height)
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status property-data) STATUS_PENDING) ERR_INVALID_PROPERTY)
    
    ;; Update property status
    (map-set properties
      { property-id: property-id }
      (merge property-data {
        status: STATUS_VERIFIED,
        verification-date: (some current-block)
      })
    )
    
    (ok true)
  )
)

;; Activate Property for Trading
(define-public (activate-property (property-id uint))
  (let
    (
      (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get owner property-data)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status property-data) STATUS_VERIFIED) ERR_NOT_VERIFIED)
    
    ;; Activate property
    (map-set properties
      { property-id: property-id }
      (merge property-data { status: STATUS_ACTIVE })
    )
    
    (ok true)
  )
)

;; Purchase Property Shares
(define-public (purchase-shares
  (property-id uint)
  (shares uint)
)
  (let
    (
      (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR_NOT_FOUND))
      (shares-data (unwrap! (map-get? property-shares { property-id: property-id }) ERR_NOT_FOUND))
      (current-holdings (default-to { shares: u0 } (map-get? token-holdings { property-id: property-id, holder: tx-sender })))
      (current-info (default-to 
        { shares-owned: u0, purchase-date: u0, total-invested: u0, dividends-received: u0 }
        (map-get? shareholder-info { property-id: property-id, shareholder: tx-sender })))
      (total-cost (* shares (get share-price property-data)))
      (current-block burn-block-height)
    )
    (asserts! (is-eq (get status property-data) STATUS_ACTIVE) ERR_INVALID_PROPERTY)
    (asserts! (> shares u0) ERR_INVALID_AMOUNT)
    (asserts! (>= (get available-shares shares-data) shares) ERR_INSUFFICIENT_SHARES)
    
    ;; Transfer payment
    (try! (stx-transfer? total-cost tx-sender (as-contract tx-sender)))
    
    ;; Update token holdings
    (map-set token-holdings
      { property-id: property-id, holder: tx-sender }
      { shares: (+ (get shares current-holdings) shares) }
    )
    
    ;; Update shareholder info
    (map-set shareholder-info
      { property-id: property-id, shareholder: tx-sender }
      {
        shares-owned: (+ (get shares-owned current-info) shares),
        purchase-date: (if (is-eq (get shares-owned current-info) u0) current-block (get purchase-date current-info)),
        total-invested: (+ (get total-invested current-info) total-cost),
        dividends-received: (get dividends-received current-info)
      }
    )
    
    ;; Update share availability
    (map-set property-shares
      { property-id: property-id }
      {
        issued-shares: (+ (get issued-shares shares-data) shares),
        available-shares: (- (get available-shares shares-data) shares)
      }
    )
    
    ;; Update global counter
    (var-set total-token-supply (+ (var-get total-token-supply) shares))
    
    (ok true)
  )
)

;; Transfer Shares
(define-public (transfer-shares
  (property-id uint)
  (recipient principal)
  (shares uint)
  (price-per-share uint)
)
  (let
    (
      (sender-holdings (unwrap! (map-get? token-holdings { property-id: property-id, holder: tx-sender }) ERR_NOT_FOUND))
      (recipient-holdings (default-to { shares: u0 } (map-get? token-holdings { property-id: property-id, holder: recipient })))
      (sender-info (unwrap! (map-get? shareholder-info { property-id: property-id, shareholder: tx-sender }) ERR_NOT_FOUND))
      (recipient-info (default-to 
        { shares-owned: u0, purchase-date: u0, total-invested: u0, dividends-received: u0 }
        (map-get? shareholder-info { property-id: property-id, shareholder: recipient })))
      (transfer-id (var-get next-transfer-id))
      (total-cost (* shares price-per-share))
      (current-block burn-block-height)
    )
    (asserts! (> shares u0) ERR_INVALID_AMOUNT)
    (asserts! (>= (get shares sender-holdings) shares) ERR_INSUFFICIENT_SHARES)
    (asserts! (not (is-eq tx-sender recipient)) ERR_INVALID_AMOUNT)
    
    ;; Transfer payment from recipient to sender
    (try! (stx-transfer? total-cost recipient tx-sender))
    
    ;; Update sender holdings
    (map-set token-holdings
      { property-id: property-id, holder: tx-sender }
      { shares: (- (get shares sender-holdings) shares) }
    )
    
    ;; Update recipient holdings
    (map-set token-holdings
      { property-id: property-id, holder: recipient }
      { shares: (+ (get shares recipient-holdings) shares) }
    )
    
    ;; Update sender info
    (map-set shareholder-info
      { property-id: property-id, shareholder: tx-sender }
      (merge sender-info {
        shares-owned: (- (get shares-owned sender-info) shares)
      })
    )
    
    ;; Update recipient info
    (map-set shareholder-info
      { property-id: property-id, shareholder: recipient }
      {
        shares-owned: (+ (get shares-owned recipient-info) shares),
        purchase-date: (if (is-eq (get shares-owned recipient-info) u0) current-block (get purchase-date recipient-info)),
        total-invested: (+ (get total-invested recipient-info) total-cost),
        dividends-received: (get dividends-received recipient-info)
      }
    )
    
    ;; Record transfer
    (map-set transfer-records
      { transfer-id: transfer-id }
      {
        property-id: property-id,
        from: tx-sender,
        to: recipient,
        shares: shares,
        price-per-share: price-per-share,
        transfer-date: current-block
      }
    )
    
    (var-set next-transfer-id (+ transfer-id u1))
    
    (ok transfer-id)
  )
)

;; Update Property Valuation
(define-public (update-valuation
  (property-id uint)
  (new-valuation uint)
  (methodology (string-ascii 128))
)
  (let
    (
      (property-data (unwrap! (map-get? properties { property-id: property-id }) ERR_NOT_FOUND))
      (valuation-id (var-get next-valuation-id))
      (current-block burn-block-height)
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> new-valuation u0) ERR_INVALID_AMOUNT)
    
    ;; Update property valuation
    (map-set properties
      { property-id: property-id }
      (merge property-data { current-valuation: new-valuation })
    )
    
    ;; Record valuation history
    (map-set property-valuations
      { property-id: property-id, valuation-id: valuation-id }
      {
        valuation: new-valuation,
        valuator: tx-sender,
        valuation-date: current-block,
        methodology: methodology
      }
    )
    
    (var-set next-valuation-id (+ valuation-id u1))
    
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-property (property-id uint))
  (map-get? properties { property-id: property-id })
)

(define-read-only (get-token-holdings (property-id uint) (holder principal))
  (map-get? token-holdings { property-id: property-id, holder: holder })
)

(define-read-only (get-property-shares (property-id uint))
  (map-get? property-shares { property-id: property-id })
)

(define-read-only (get-shareholder-info (property-id uint) (shareholder principal))
  (map-get? shareholder-info { property-id: property-id, shareholder: shareholder })
)

(define-read-only (get-property-valuation (property-id uint) (valuation-id uint))
  (map-get? property-valuations { property-id: property-id, valuation-id: valuation-id })
)

(define-read-only (get-transfer-record (transfer-id uint))
  (map-get? transfer-records { transfer-id: transfer-id })
)

(define-read-only (calculate-ownership-percentage (property-id uint) (holder principal))
  (match (get-token-holdings property-id holder)
    holdings (match (get-property property-id)
      property (ok (/ (* (get shares holdings) u10000) (get total-shares property)))
      ERR_NOT_FOUND
    )
    ERR_NOT_FOUND
  )
)

(define-read-only (get-contract-stats)
  {
    total-properties: (var-get total-properties),
    total-token-supply: (var-get total-token-supply),
    next-property-id: (var-get next-property-id)
  }
)

