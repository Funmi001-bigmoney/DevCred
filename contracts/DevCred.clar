;; DevCred - Developer Reputation System
;; A comprehensive system for tracking developer contributions and building verifiable profiles

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-unauthorized (err u104))

;; Data Variables
(define-data-var next-project-id uint u1)
(define-data-var next-review-id uint u1)

;; Data Maps
(define-map developers principal {
    username: (string-ascii 50),
    total-contributions: uint,
    completed-projects: uint,
    reputation-score: uint,
    joined-at: uint,
    is-verified: bool
})

(define-map projects uint {
    creator: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    difficulty: uint, ;; 1-5 scale
    reward-points: uint,
    status: (string-ascii 20), ;; "open", "in-progress", "completed", "cancelled"
    assigned-to: (optional principal),
    created-at: uint,
    completed-at: (optional uint)
})

(define-map contributions principal {
    commits: uint,
    pull-requests: uint,
    issues-resolved: uint,
    code-reviews: uint,
    last-activity: uint
})

(define-map peer-reviews uint {
    reviewer: principal,
    reviewee: principal,
    project-id: uint,
    rating: uint, ;; 1-5 scale
    feedback: (string-ascii 300),
    created-at: uint
})

(define-map project-contributors uint (list 10 principal))

;; Read-only functions
(define-read-only (get-developer (dev principal))
    (map-get? developers dev)
)

(define-read-only (get-project (project-id uint))
    (map-get? projects project-id)
)

(define-read-only (get-contributions (dev principal))
    (map-get? contributions dev)
)

(define-read-only (get-review (review-id uint))
    (map-get? peer-reviews review-id)
)

(define-read-only (get-developer-reputation (dev principal))
    (match (map-get? developers dev)
        developer (get reputation-score developer)
        u0
    )
)

(define-read-only (get-project-contributors (project-id uint))
    (default-to (list) (map-get? project-contributors project-id))
)

(define-read-only (calculate-reputation-score (dev principal))
    (let (
        (dev-data (unwrap! (map-get? developers dev) u0))
        (contrib-data (default-to {commits: u0, pull-requests: u0, issues-resolved: u0, code-reviews: u0, last-activity: u0} 
                                 (map-get? contributions dev)))
        (base-score (+ (* (get completed-projects dev-data) u10)
                      (* (get commits contrib-data) u2)
                      (* (get pull-requests contrib-data) u5)
                      (* (get issues-resolved contrib-data) u3)
                      (* (get code-reviews contrib-data) u2)))
    )
    base-score)
)

;; Public functions
(define-public (register-developer (username (string-ascii 50)))
    (let (
        (caller tx-sender)
    )
    (asserts! (is-none (map-get? developers caller)) err-already-exists)
    (asserts! (> (len username) u0) err-invalid-input)
    (ok (map-set developers caller {
        username: username,
        total-contributions: u0,
        completed-projects: u0,
        reputation-score: u0,
        joined-at: block-height,
        is-verified: false
    })))
)

(define-public (create-project (title (string-ascii 100)) (description (string-ascii 500)) (difficulty uint) (reward-points uint))
    (let (
        (project-id (var-get next-project-id))
        (caller tx-sender)
    )
    (asserts! (is-some (map-get? developers caller)) err-not-found)
    (asserts! (and (> difficulty u0) (<= difficulty u5)) err-invalid-input)
    (asserts! (> (len title) u0) err-invalid-input)
    ;; Add validation for description and reward-points to fix clarinet warnings
    (asserts! (> (len description) u0) err-invalid-input)
    (asserts! (<= reward-points u1000000) err-invalid-input)

    (map-set projects project-id {
        creator: caller,
        title: title,
        description: description,
        difficulty: difficulty,
        reward-points: reward-points,
        status: "open",
        assigned-to: none,
        created-at: block-height,
        completed-at: none
    })

    (var-set next-project-id (+ project-id u1))
    (ok project-id))
)

(define-public (assign-project (project-id uint) (developer principal))
    (let (
        (project (unwrap! (map-get? projects project-id) err-not-found))
        (caller tx-sender)
    )
    (asserts! (is-eq caller (get creator project)) err-unauthorized)
    (asserts! (is-some (map-get? developers developer)) err-not-found)
    (asserts! (is-eq (get status project) "open") err-invalid-input)

    (ok (map-set projects project-id (merge project {
        status: "in-progress",
        assigned-to: (some developer)
    }))))
)

(define-public (complete-project (project-id uint))
    (let (
        (project (unwrap! (map-get? projects project-id) err-not-found))
        (caller tx-sender)
        (assigned-dev (unwrap! (get assigned-to project) err-unauthorized))
    )
    (asserts! (is-eq caller assigned-dev) err-unauthorized)
    (asserts! (is-eq (get status project) "in-progress") err-invalid-input)

    ;; Update project status
    (map-set projects project-id (merge project {
        status: "completed",
        completed-at: (some block-height)
    }))

    ;; Update developer stats
    (match (map-get? developers assigned-dev)
        dev-data (map-set developers assigned-dev (merge dev-data {
            completed-projects: (+ (get completed-projects dev-data) u1),
            reputation-score: (calculate-reputation-score assigned-dev)
        }))
        false
    )

    (ok true))
)

(define-public (add-contribution (dev principal) (commits uint) (prs uint) (issues uint) (reviews uint))
    (let (
        (caller tx-sender)
        (existing-contrib (default-to {commits: u0, pull-requests: u0, issues-resolved: u0, code-reviews: u0, last-activity: u0}
                                     (map-get? contributions dev)))
    )
    (asserts! (is-eq caller contract-owner) err-owner-only)
    (asserts! (is-some (map-get? developers dev)) err-not-found)
    ;; Add bounds checking for contribution parameters to prevent overflow
    (asserts! (<= commits u100000) err-invalid-input)
    (asserts! (<= prs u100000) err-invalid-input)
    (asserts! (<= issues u100000) err-invalid-input)
    (asserts! (<= reviews u100000) err-invalid-input)

    (map-set contributions dev {
        commits: (+ (get commits existing-contrib) commits),
        pull-requests: (+ (get pull-requests existing-contrib) prs),
        issues-resolved: (+ (get issues-resolved existing-contrib) issues),
        code-reviews: (+ (get code-reviews existing-contrib) reviews),
        last-activity: block-height
    })

    ;; Update developer reputation
    (match (map-get? developers dev)
        dev-data (map-set developers dev (merge dev-data {
            total-contributions: (+ (get total-contributions dev-data) (+ commits (+ prs (+ issues reviews)))),
            reputation-score: (calculate-reputation-score dev)
        }))
        false
    )

    (ok true))
)

(define-public (submit-peer-review (reviewee principal) (project-id uint) (rating uint) (feedback (string-ascii 300)))
    (let (
        (review-id (var-get next-review-id))
        (caller tx-sender)
    )
    (asserts! (is-some (map-get? developers caller)) err-not-found)
    (asserts! (is-some (map-get? developers reviewee)) err-not-found)
    (asserts! (is-some (map-get? projects project-id)) err-not-found)
    (asserts! (and (> rating u0) (<= rating u5)) err-invalid-input)
    (asserts! (not (is-eq caller reviewee)) err-invalid-input)
    ;; Add validation for feedback parameter
    (asserts! (> (len feedback) u0) err-invalid-input)

    (map-set peer-reviews review-id {
        reviewer: caller,
        reviewee: reviewee,
        project-id: project-id,
        rating: rating,
        feedback: feedback,
        created-at: block-height
    })

    (var-set next-review-id (+ review-id u1))
    (ok review-id))
)

(define-public (verify-developer (dev principal))
    (let (
        (caller tx-sender)
        (dev-data (unwrap! (map-get? developers dev) err-not-found))
    )
    (asserts! (is-eq caller contract-owner) err-owner-only)
    ;; Add explicit validation for dev principal parameter
    (asserts! (not (is-eq dev 'SP000000000000000000002Q6VF78)) err-invalid-input)

    (ok (map-set developers dev (merge dev-data {
        is-verified: true
    }))))
)

(define-public (add-project-contributor (project-id uint) (contributor principal))
    (let (
        (project (unwrap! (map-get? projects project-id) err-not-found))
        (caller tx-sender)
        (current-contributors (get-project-contributors project-id))
    )
    (asserts! (is-eq caller (get creator project)) err-unauthorized)
    (asserts! (is-some (map-get? developers contributor)) err-not-found)

    (ok (map-set project-contributors project-id 
        (unwrap! (as-max-len? (append current-contributors contributor) u10) err-invalid-input))))
)
