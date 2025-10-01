;; Micro-Payment Content Monetization System
;; A decentralized platform for content creators to monetize their content through micro-payments

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-payment (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-already-purchased (err u105))
(define-constant err-invalid-price (err u106))
(define-constant err-withdraw-failed (err u107))
(define-constant err-content-inactive (err u108))

;; Platform fee percentage (2.5% = 250 basis points)
(define-constant platform-fee-bps u250)
(define-constant bps-divisor u10000)

;; Data Variables
(define-data-var next-content-id uint u1)
(define-data-var platform-balance uint u0)

;; Data Maps
(define-map contents
    { content-id: uint }
    {
        creator: principal,
        title: (string-ascii 100),
        description: (string-ascii 500),
        price: uint,
        total-earnings: uint,
        purchase-count: uint,
        is-active: bool,
        created-at: uint
    }
)

(define-map content-access
    { content-id: uint, user: principal }
    {
        purchased-at: uint,
        amount-paid: uint
    }
)

(define-map creator-stats
    { creator: principal }
    {
        total-contents: uint,
        total-earnings: uint,
        withdrawable-balance: uint
    }
)

(define-map content-ratings
    { content-id: uint, user: principal }
    {
        rating: uint,
        comment: (string-ascii 200),
        rated-at: uint
    }
)

(define-map content-rating-summary
    { content-id: uint }
    {
        total-ratings: uint,
        sum-ratings: uint,
        average-rating: uint
    }
)

;; Private Functions
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount platform-fee-bps) bps-divisor)
)

(define-private (calculate-creator-payment (amount uint))
    (- amount (calculate-platform-fee amount))
)

;; Read-Only Functions
(define-read-only (get-content (content-id uint))
    (map-get? contents { content-id: content-id })
)

(define-read-only (get-content-access (content-id uint) (user principal))
    (map-get? content-access { content-id: content-id, user: user })
)

(define-read-only (has-access (content-id uint) (user principal))
    (is-some (map-get? content-access { content-id: content-id, user: user }))
)

(define-read-only (get-creator-stats (creator principal))
    (default-to 
        { total-contents: u0, total-earnings: u0, withdrawable-balance: u0 }
        (map-get? creator-stats { creator: creator })
    )
)

(define-read-only (get-platform-balance)
    (var-get platform-balance)
)

(define-read-only (get-next-content-id)
    (var-get next-content-id)
)

(define-read-only (get-content-rating (content-id uint) (user principal))
    (map-get? content-ratings { content-id: content-id, user: user })
)

(define-read-only (get-content-rating-summary (content-id uint))
    (map-get? content-rating-summary { content-id: content-id })
)

;; Public Functions

;; Create new content
(define-public (create-content (title (string-ascii 100)) (description (string-ascii 500)) (price uint))
    (let
        (
            (content-id (var-get next-content-id))
            (creator tx-sender)
            (current-time (unwrap-panic (get-stacks-block-info? time u0)))
        )
        (asserts! (> price u0) err-invalid-price)
        
        ;; Create content entry
        (map-set contents
            { content-id: content-id }
            {
                creator: creator,
                title: title,
                description: description,
                price: price,
                total-earnings: u0,
                purchase-count: u0,
                is-active: true,
                created-at: current-time
            }
        )
        
        ;; Update creator stats
        (match (map-get? creator-stats { creator: creator })
            stats (map-set creator-stats
                { creator: creator }
                (merge stats { total-contents: (+ (get total-contents stats) u1) })
            )
            (map-set creator-stats
                { creator: creator }
                { total-contents: u1, total-earnings: u0, withdrawable-balance: u0 }
            )
        )
        
        ;; Increment content ID
        (var-set next-content-id (+ content-id u1))
        
        (ok content-id)
    )
)

;; Purchase content access
(define-public (purchase-content (content-id uint))
    (let
        (
            (content (unwrap! (map-get? contents { content-id: content-id }) err-not-found))
            (buyer tx-sender)
            (price (get price content))
            (creator (get creator content))
            (platform-fee (calculate-platform-fee price))
            (creator-payment (calculate-creator-payment price))
            (current-time (unwrap-panic (get-stacks-block-info? time u0)))
        )
        ;; Validate content is active
        (asserts! (get is-active content) err-content-inactive)
        
        ;; Check if already purchased
        (asserts! (is-none (map-get? content-access { content-id: content-id, user: buyer })) 
                  err-already-purchased)
        
        ;; Transfer payment from buyer to contract
        (try! (stx-transfer? price buyer (as-contract tx-sender)))
        
        ;; Record access
        (map-set content-access
            { content-id: content-id, user: buyer }
            {
                purchased-at: current-time,
                amount-paid: price
            }
        )
        
        ;; Update content stats
        (map-set contents
            { content-id: content-id }
            (merge content {
                total-earnings: (+ (get total-earnings content) price),
                purchase-count: (+ (get purchase-count content) u1)
            })
        )
        
        ;; Update creator stats
        (match (map-get? creator-stats { creator: creator })
            stats (map-set creator-stats
                { creator: creator }
                {
                    total-contents: (get total-contents stats),
                    total-earnings: (+ (get total-earnings stats) creator-payment),
                    withdrawable-balance: (+ (get withdrawable-balance stats) creator-payment)
                }
            )
            (map-set creator-stats
                { creator: creator }
                {
                    total-contents: u1,
                    total-earnings: creator-payment,
                    withdrawable-balance: creator-payment
                }
            )
        )
        
        ;; Update platform balance
        (var-set platform-balance (+ (var-get platform-balance) platform-fee))
        
        (ok true)
    )
)

;; Update content details
(define-public (update-content (content-id uint) (title (string-ascii 100)) 
                               (description (string-ascii 500)) (price uint))
    (let
        (
            (content (unwrap! (map-get? contents { content-id: content-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get creator content)) err-unauthorized)
        (asserts! (> price u0) err-invalid-price)
        
        (map-set contents
            { content-id: content-id }
            (merge content {
                title: title,
                description: description,
                price: price
            })
        )
        
        (ok true)
    )
)

;; Toggle content active status
(define-public (toggle-content-status (content-id uint))
    (let
        (
            (content (unwrap! (map-get? contents { content-id: content-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get creator content)) err-unauthorized)
        
        (map-set contents
            { content-id: content-id }
            (merge content { is-active: (not (get is-active content)) })
        )
        
        (ok true)
    )
)

;; Creator withdraws earnings
(define-public (withdraw-earnings)
    (let
        (
            (creator tx-sender)
            (stats (unwrap! (map-get? creator-stats { creator: creator }) err-not-found))
            (amount (get withdrawable-balance stats))
        )
        (asserts! (> amount u0) err-insufficient-payment)
        
        ;; Transfer from contract to creator
        (try! (as-contract (stx-transfer? amount tx-sender creator)))
        
        ;; Update creator stats
        (map-set creator-stats
            { creator: creator }
            (merge stats { withdrawable-balance: u0 })
        )
        
        (ok amount)
    )
)

;; Rate content (1-5 stars)
(define-public (rate-content (content-id uint) (rating uint) (comment (string-ascii 200)))
    (let
        (
            (content (unwrap! (map-get? contents { content-id: content-id }) err-not-found))
            (user tx-sender)
            (current-time (unwrap-panic (get-stacks-block-info? time u0)))
        )
        ;; Validate rating range
        (asserts! (and (>= rating u1) (<= rating u5)) err-invalid-price)
        
        ;; Check if user has access
        (asserts! (is-some (map-get? content-access { content-id: content-id, user: user })) 
                  err-unauthorized)
        
        ;; Check if already rated
        (let
            (
                (existing-rating (map-get? content-ratings { content-id: content-id, user: user }))
                (summary (default-to 
                    { total-ratings: u0, sum-ratings: u0, average-rating: u0 }
                    (map-get? content-rating-summary { content-id: content-id })
                ))
            )
            ;; Save rating
            (map-set content-ratings
                { content-id: content-id, user: user }
                {
                    rating: rating,
                    comment: comment,
                    rated-at: current-time
                }
            )
            
            ;; Update summary
            (match existing-rating
                old-rating 
                    ;; Update existing rating
                    (let
                        (
                            (new-sum (+ (- (get sum-ratings summary) (get rating old-rating)) rating))
                            (total (get total-ratings summary))
                        )
                        (map-set content-rating-summary
                            { content-id: content-id }
                            {
                                total-ratings: total,
                                sum-ratings: new-sum,
                                average-rating: (/ new-sum total)
                            }
                        )
                    )
                ;; New rating
                (let
                    (
                        (new-total (+ (get total-ratings summary) u1))
                        (new-sum (+ (get sum-ratings summary) rating))
                    )
                    (map-set content-rating-summary
                        { content-id: content-id }
                        {
                            total-ratings: new-total,
                            sum-ratings: new-sum,
                            average-rating: (/ new-sum new-total)
                        }
                    )
                )
            )
        )
        
        (ok true)
    )
)

;; Platform owner withdraws fees
(define-public (withdraw-platform-fees)
    (let
        (
            (amount (var-get platform-balance))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (> amount u0) err-insufficient-payment)
        
        ;; Transfer from contract to owner
        (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
        
        ;; Reset platform balance
        (var-set platform-balance u0)
        
        (ok amount)
    )
)

;; Gift content access to another user
(define-public (gift-content (content-id uint) (recipient principal))
    (let
        (
            (content (unwrap! (map-get? contents { content-id: content-id }) err-not-found))
            (gifter tx-sender)
            (price (get price content))
            (creator (get creator content))
            (platform-fee (calculate-platform-fee price))
            (creator-payment (calculate-creator-payment price))
            (current-time (unwrap-panic (get-stacks-block-info? time u0)))
        )
        ;; Validate content is active
        (asserts! (get is-active content) err-content-inactive)
        
        ;; Check if recipient already has access
        (asserts! (is-none (map-get? content-access { content-id: content-id, user: recipient })) 
                  err-already-purchased)
        
        ;; Transfer payment from gifter to contract
        (try! (stx-transfer? price gifter (as-contract tx-sender)))
        
        ;; Grant access to recipient
        (map-set content-access
            { content-id: content-id, user: recipient }
            {
                purchased-at: current-time,
                amount-paid: price
            }
        )
        
        ;; Update content stats
        (map-set contents
            { content-id: content-id }
            (merge content {
                total-earnings: (+ (get total-earnings content) price),
                purchase-count: (+ (get purchase-count content) u1)
            })
        )
        
        ;; Update creator stats
        (match (map-get? creator-stats { creator: creator })
            stats (map-set creator-stats
                { creator: creator }
                {
                    total-contents: (get total-contents stats),
                    total-earnings: (+ (get total-earnings stats) creator-payment),
                    withdrawable-balance: (+ (get withdrawable-balance stats) creator-payment)
                }
            )
            (map-set creator-stats
                { creator: creator }
                {
                    total-contents: u1,
                    total-earnings: creator-payment,
                    withdrawable-balance: creator-payment
                }
            )
        )
        
        ;; Update platform balance
        (var-set platform-balance (+ (var-get platform-balance) platform-fee))
        
        (ok true)
    )
)