;; Rental Income Distributor Contract
;; Automatically distribute rental income to token holders, manage property expenses,
;; handle maintenance reserves, calculate yield distributions, and provide transparent accounting

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_NOT_FOUND (err u201))
(define-constant ERR_INVALID_AMOUNT (err u202))
(define-constant ERR_INSUFFICIENT_FUNDS (err u203))
(define-constant ERR_ALREADY_DISTRIBUTED (err u204))
(define-constant ERR_NO_SHARES (err u205))

;; Reserve percentages (in basis points, 10000 = 100%)
(define-constant MAINTENANCE_RESERVE_BPS u1000) ;; 10%
(define-constant MANAGEMENT_FEE_BPS u500)       ;; 5%
(define-constant PLATFORM_FEE_BPS u100)        ;; 1%

;; Data Variables
(define-data-var next-distribution-id uint u1)
(define-data-var total-income-collected uint u0)
(define-data-var total-income-distributed uint u0)
(define-data-var total-expenses uint u0)

;; Property Income Records
(define-map property-income
  { property-id: uint, period: uint }
  {
    gross-income: uint,
    expenses: uint,
    net-income: uint,
    maintenance-reserve: uint,
    management-fee: uint,
    platform-fee: uint,
    distributable-income: uint,
    collected-at: uint,
    distributed: bool
  }
)

;; Distribution Records
(define-map distributions
  { distribution-id: uint }
  {
    property-id: uint,
    period: uint,
    total-distributed: uint,
    shareholders-count: uint,
    distribution-date: uint,
    distribution-per-share: uint
  }
)

;; Individual Shareholder Distributions
(define-map shareholder-distributions
  { property-id: uint, shareholder: principal, period: uint }
  {
    shares-owned: uint,
    distribution-amount: uint,
    claimed: bool,
    claim-date: (optional uint)
  }
)

;; Property Expense Tracking
(define-map property-expenses
  { expense-id: uint }
  {
    property-id: uint,
    expense-type: (string-ascii 64),
    amount: uint,
    description: (string-ascii 256),
    paid-to: principal,
    expense-date: uint,
    approved-by: principal
  }
)

;; Reserve Funds by Property
(define-map property-reserves
  { property-id: uint }
  {
    maintenance-reserve: uint,
    improvement-reserve: uint,
    total-reserves: uint
  }
)

;; Yield Analytics
(define-map property-yields
  { property-id: uint, year: uint }
  {
    total-income: uint,
    total-expenses: uint,
    net-yield: uint,
    yield-percentage: uint,
    distributions-made: uint
  }
)

(define-data-var next-expense-id uint u1)

;; Collect Rental Income
(define-public (collect-rental-income
  (property-id uint)
  (period uint)
  (gross-income uint)
  (expenses uint)
)
  (let
    (
      (net-income (- gross-income expenses))
      (maintenance-reserve (/ (* net-income MAINTENANCE_RESERVE_BPS) u10000))
      (management-fee (/ (* net-income MANAGEMENT_FEE_BPS) u10000))
      (platform-fee (/ (* net-income PLATFORM_FEE_BPS) u10000))
      (distributable-income (- net-income (+ maintenance-reserve (+ management-fee platform-fee))))
      (current-block burn-block-height)
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> gross-income u0) ERR_INVALID_AMOUNT)
    (asserts! (<= expenses gross-income) ERR_INVALID_AMOUNT)
    
    ;; Ensure income hasn't been collected for this period
    (asserts! (is-none (map-get? property-income { property-id: property-id, period: period })) ERR_ALREADY_DISTRIBUTED)
    
    ;; Record income collection
    (map-set property-income
      { property-id: property-id, period: period }
      {
        gross-income: gross-income,
        expenses: expenses,
        net-income: net-income,
        maintenance-reserve: maintenance-reserve,
        management-fee: management-fee,
        platform-fee: platform-fee,
        distributable-income: distributable-income,
        collected-at: current-block,
        distributed: false
      }
    )
    
    ;; Update property reserves
    (let
      (
        (current-reserves (default-to 
          { maintenance-reserve: u0, improvement-reserve: u0, total-reserves: u0 }
          (map-get? property-reserves { property-id: property-id })))
      )
      (map-set property-reserves
        { property-id: property-id }
        {
          maintenance-reserve: (+ (get maintenance-reserve current-reserves) maintenance-reserve),
          improvement-reserve: (get improvement-reserve current-reserves),
          total-reserves: (+ (get total-reserves current-reserves) maintenance-reserve)
        }
      )
    )
    
    ;; Update global stats
    (var-set total-income-collected (+ (var-get total-income-collected) gross-income))
    (var-set total-expenses (+ (var-get total-expenses) expenses))
    
    (ok distributable-income)
  )
)

;; Distribute Income to Shareholders
(define-public (distribute-income
  (property-id uint)
  (period uint)
  (shareholders (list 50 { holder: principal, shares: uint }))
)
  (let
    (
      (income-data (unwrap! (map-get? property-income { property-id: property-id, period: period }) ERR_NOT_FOUND))
      (distribution-id (var-get next-distribution-id))
      (total-shares (fold + (map get-shares-from-tuple shareholders) u0))
      (distributable-income (get distributable-income income-data))
      (distribution-per-share (if (> total-shares u0) (/ distributable-income total-shares) u0))
      (shareholders-count (len shareholders))
      (current-block burn-block-height)
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (not (get distributed income-data)) ERR_ALREADY_DISTRIBUTED)
    (asserts! (> distributable-income u0) ERR_INVALID_AMOUNT)
    (asserts! (> total-shares u0) ERR_NO_SHARES)
    
    ;; Create distribution record
    (map-set distributions
      { distribution-id: distribution-id }
      {
        property-id: property-id,
        period: period,
        total-distributed: distributable-income,
        shareholders-count: shareholders-count,
        distribution-date: current-block,
        distribution-per-share: distribution-per-share
      }
    )
    
    ;; Create individual shareholder distributions
    (fold create-shareholder-distribution shareholders { property-id: property-id, period: period, distribution-per-share: distribution-per-share })
    
    ;; Mark income as distributed
    (map-set property-income
      { property-id: property-id, period: period }
      (merge income-data { distributed: true })
    )
    
    ;; Update counters
    (var-set next-distribution-id (+ distribution-id u1))
    (var-set total-income-distributed (+ (var-get total-income-distributed) distributable-income))
    
    (ok distribution-id)
  )
)

;; Helper function to extract shares from tuple
(define-private (get-shares-from-tuple (shareholder-tuple { holder: principal, shares: uint }))
  (get shares shareholder-tuple)
)

;; Create individual shareholder distribution
(define-private (create-shareholder-distribution 
  (shareholder-tuple { holder: principal, shares: uint })
  (context { property-id: uint, period: uint, distribution-per-share: uint })
)
  (let
    (
      (holder (get holder shareholder-tuple))
      (shares (get shares shareholder-tuple))
      (distribution-amount (* shares (get distribution-per-share context)))
    )
    (map-set shareholder-distributions
      { property-id: (get property-id context), shareholder: holder, period: (get period context) }
      {
        shares-owned: shares,
        distribution-amount: distribution-amount,
        claimed: false,
        claim-date: none
      }
    )
    context
  )
)

;; Claim Distribution
(define-public (claim-distribution
  (property-id uint)
  (period uint)
)
  (let
    (
      (distribution-data (unwrap! (map-get? shareholder-distributions { property-id: property-id, shareholder: tx-sender, period: period }) ERR_NOT_FOUND))
      (distribution-amount (get distribution-amount distribution-data))
      (current-block burn-block-height)
    )
    (asserts! (not (get claimed distribution-data)) ERR_ALREADY_DISTRIBUTED)
    (asserts! (> distribution-amount u0) ERR_INVALID_AMOUNT)
    
    ;; Transfer distribution to shareholder
    (try! (as-contract (stx-transfer? distribution-amount tx-sender tx-sender)))
    
    ;; Mark as claimed
    (map-set shareholder-distributions
      { property-id: property-id, shareholder: tx-sender, period: period }
      (merge distribution-data {
        claimed: true,
        claim-date: (some current-block)
      })
    )
    
    (ok distribution-amount)
  )
)

;; Record Property Expense
(define-public (record-expense
  (property-id uint)
  (expense-type (string-ascii 64))
  (amount uint)
  (description (string-ascii 256))
  (paid-to principal)
)
  (let
    (
      (expense-id (var-get next-expense-id))
      (current-block burn-block-height)
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    
    ;; Record expense
    (map-set property-expenses
      { expense-id: expense-id }
      {
        property-id: property-id,
        expense-type: expense-type,
        amount: amount,
        description: description,
        paid-to: paid-to,
        expense-date: current-block,
        approved-by: tx-sender
      }
    )
    
    (var-set next-expense-id (+ expense-id u1))
    (var-set total-expenses (+ (var-get total-expenses) amount))
    
    (ok expense-id)
  )
)

;; Use Reserve Funds
(define-public (use-reserve-funds
  (property-id uint)
  (amount uint)
  (purpose (string-ascii 128))
)
  (let
    (
      (current-reserves (unwrap! (map-get? property-reserves { property-id: property-id }) ERR_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= (get maintenance-reserve current-reserves) amount) ERR_INSUFFICIENT_FUNDS)
    
    ;; Update reserves
    (map-set property-reserves
      { property-id: property-id }
      {
        maintenance-reserve: (- (get maintenance-reserve current-reserves) amount),
        improvement-reserve: (get improvement-reserve current-reserves),
        total-reserves: (- (get total-reserves current-reserves) amount)
      }
    )
    
    ;; Transfer funds for the specified purpose
    (try! (as-contract (stx-transfer? amount tx-sender CONTRACT_OWNER)))
    
    (ok true)
  )
)

;; Calculate Annual Yield
(define-public (calculate-annual-yield
  (property-id uint)
  (year uint)
  (property-valuation uint)
)
  (let
    (
      (yield-data (default-to 
        { total-income: u0, total-expenses: u0, net-yield: u0, yield-percentage: u0, distributions-made: u0 }
        (map-get? property-yields { property-id: property-id, year: year })))
      (net-yield (- (get total-income yield-data) (get total-expenses yield-data)))
      (yield-percentage (if (> property-valuation u0) (/ (* net-yield u10000) property-valuation) u0))
    )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> property-valuation u0) ERR_INVALID_AMOUNT)
    
    ;; Update yield record
    (map-set property-yields
      { property-id: property-id, year: year }
      (merge yield-data {
        net-yield: net-yield,
        yield-percentage: yield-percentage
      })
    )
    
    (ok yield-percentage)
  )
)

;; Read-only Functions

(define-read-only (get-property-income (property-id uint) (period uint))
  (map-get? property-income { property-id: property-id, period: period })
)

(define-read-only (get-distribution (distribution-id uint))
  (map-get? distributions { distribution-id: distribution-id })
)

(define-read-only (get-shareholder-distribution (property-id uint) (shareholder principal) (period uint))
  (map-get? shareholder-distributions { property-id: property-id, shareholder: shareholder, period: period })
)

(define-read-only (get-property-expense (expense-id uint))
  (map-get? property-expenses { expense-id: expense-id })
)

(define-read-only (get-property-reserves (property-id uint))
  (map-get? property-reserves { property-id: property-id })
)

(define-read-only (get-property-yield (property-id uint) (year uint))
  (map-get? property-yields { property-id: property-id, year: year })
)

(define-read-only (get-contract-stats)
  {
    total-income-collected: (var-get total-income-collected),
    total-income-distributed: (var-get total-income-distributed),
    total-expenses: (var-get total-expenses),
    next-distribution-id: (var-get next-distribution-id)
  }
)

(define-read-only (calculate-distribution-amount (shares uint) (distribution-per-share uint))
  (* shares distribution-per-share)
)

