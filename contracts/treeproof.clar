;; TreeProof - Satellite-Verified Reforestation Registry
;; Single-contract implementation with no cross-contract calls or traits
;; Focused on simple, auditable state transitions for plots, claims, and verification

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Constants and error codes
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-constant CONTRACT-NAME "treeproof")
(define-constant CONTRACT-VERSION "1.0.0")

;; Claim status codes
(define-constant STATUS-PENDING u0)
(define-constant STATUS-VERIFIED u1)
(define-constant STATUS-REJECTED u2)

;; Error codes (as uint for clarity)
(define-constant ERR-NOT-ADMIN (err u100))
(define-constant ERR-NOT-VERIFIER (err u101))
(define-constant ERR-NOT-PLOT-OWNER (err u102))
(define-constant ERR-PLOT-NOT-FOUND (err u103))
(define-constant ERR-CLAIM-NOT-FOUND (err u104))
(define-constant ERR-SPECIES-NOT-FOUND (err u105))
(define-constant ERR-SPECIES-INACTIVE (err u106))
(define-constant ERR-STATUS-NOT-PENDING (err u107))
(define-constant ERR-OWNER-ALREADY-SET (err u108))
(define-constant ERR-BAD-PARAMS (err u109))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Data variables (globals)
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; Optional owner to allow bootstrap after deployment
(define-data-var contract-owner (optional principal) none)

;; Auto-incrementing identifiers
(define-data-var next-species-id uint u1)
(define-data-var next-plot-id uint u1)
(define-data-var next-claim-id uint u1)

;; Global statistics
(define-data-var total-species uint u0)
(define-data-var total-plots uint u0)
(define-data-var total-claims uint u0)
(define-data-var total-trees-verified uint u0)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Data maps (tables)
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; Verifier registry: principal => bool
(define-map verifiers principal bool)

;; Species catalog: id => { common, latin, active }
(define-map species
  uint
  { common: (string-ascii 50)
    , latin: (string-ascii 100)
    , active: bool
  }
)

;; Plots: id => plot tuple
(define-map plots
  uint
  { owner: principal
    , geo: (string-ascii 64)          ;; e.g., geohash or grid reference
    , area: uint                      ;; area in square meters
    , species-id: uint
    , meta: (string-utf8 256)         ;; optional off-chain metadata URI
    , created-at: uint                ;; block height at creation
  }
)

;; Plot statistics: id => stats for transparency
(define-map plot-stats
  uint
  { claims: uint
    , trees-claimed: uint
    , trees-verified: uint
  }
)

;; Claims: id => claim tuple
(define-map claims
  uint
  { plot-id: uint
    , claimant: principal
    , trees: uint
    , image-hash: (buff 32)               ;; hash of supporting media/proof
    , satellite-hash: (optional (buff 32))
    , status: uint                        ;; 0=pending,1=verified,2=rejected
    , verifier: (optional principal)
    , created-at: uint
    , verified-at: (optional uint)
    , reason-code: (optional uint)        ;; rejection or other code
  }
)

;; User stats: principal => counters
(define-map user-stats
  principal
  { plots: uint
    , claims-submitted: uint
    , trees-verified: uint
  }
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Helpers
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-read-only (get-owner)
  (var-get contract-owner)
)

(define-read-only (is-admin (who principal))
  (match (var-get contract-owner)
    owner (is-eq who owner)
    false
  )
)

(define-read-only (is-verifier (who principal))
  (default-to false (map-get? verifiers who))
)

(define-read-only (get-global-stats)
  { total-species: (var-get total-species)
    , total-plots: (var-get total-plots)
    , total-claims: (var-get total-claims)
    , total-trees-verified: (var-get total-trees-verified)
  }
)

(define-read-only (get-user-stats (who principal))
  (default-to { plots: u0, claims-submitted: u0, trees-verified: u0 } (map-get? user-stats who))
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Admin functions
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; One-time bootstrap to set the contract owner
(define-public (bootstrap-owner)
  (begin
    (asserts! (is-none (var-get contract-owner)) ERR-OWNER-ALREADY-SET)
    (var-set contract-owner (some tx-sender))
    (ok true)
  )
)

(define-public (set-owner (new-owner principal))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-ADMIN)
    (var-set contract-owner (some new-owner))
    (ok true)
  )
)

(define-public (set-verifier (who principal) (flag bool))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-ADMIN)
    (map-set verifiers who flag)
    (ok flag)
  )
)

(define-public (add-species (common (string-ascii 50)) (latin (string-ascii 100)))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-ADMIN)
    (asserts! (> (len common) u0) ERR-BAD-PARAMS)
    (asserts! (> (len latin) u0) ERR-BAD-PARAMS)
    (let
      (
        (id (var-get next-species-id))
      )
      (map-set species id { common: common, latin: latin, active: true })
      (var-set next-species-id (+ id u1))
      (var-set total-species (+ (var-get total-species) u1))
      (ok id)
    )
  )
)

(define-public (set-species-active (id uint) (active bool))
  (begin
    (asserts! (is-admin tx-sender) ERR-NOT-ADMIN)
    (match (map-get? species id)
      spec
        (begin
          (map-set species id { common: (get common spec), latin: (get latin spec), active: active })
          (ok active)
        )
      (err u105)
    )
  )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Plot functions
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-private (touch-user-for-plot (owner principal))
  (let
    (
      (cur (default-to { plots: u0, claims-submitted: u0, trees-verified: u0 } (map-get? user-stats owner)))
    )
    (map-set user-stats owner { plots: (+ (get plots cur) u1), claims-submitted: (get claims-submitted cur), trees-verified: (get trees-verified cur) })
    true
  )
)

(define-public (register-plot (geo (string-ascii 64)) (area uint) (species-id uint) (meta (string-utf8 256)))
  (begin
    (asserts! (> (len geo) u0) ERR-BAD-PARAMS)
    (asserts! (> area u0) ERR-BAD-PARAMS)
    (match (map-get? species species-id)
      spec
        (begin
          (asserts! (get active spec) ERR-SPECIES-INACTIVE)
          (let
            (
              (id (var-get next-plot-id))
              (bh u0)
            )
            (map-set plots id { owner: tx-sender, geo: geo, area: area, species-id: species-id, meta: meta, created-at: bh })
            (map-set plot-stats id { claims: u0, trees-claimed: u0, trees-verified: u0 })
            (var-set next-plot-id (+ id u1))
            (var-set total-plots (+ (var-get total-plots) u1))
            (touch-user-for-plot tx-sender)
            (ok id)
          )
        )
      ERR-SPECIES-NOT-FOUND
    )
  )
)

(define-public (update-plot-meta (plot-id uint) (meta (string-utf8 256)))
  (match (map-get? plots plot-id)
    p
      (begin
        (asserts! (is-eq (get owner p) tx-sender) ERR-NOT-PLOT-OWNER)
        (map-set plots plot-id { owner: (get owner p), geo: (get geo p), area: (get area p), species-id: (get species-id p), meta: meta, created-at: (get created-at p) })
        (ok true)
      )
    ERR-PLOT-NOT-FOUND
  )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Claim functions
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-private (touch-user-for-claim (who principal))
  (let
    (
      (cur (default-to { plots: u0, claims-submitted: u0, trees-verified: u0 } (map-get? user-stats who)))
    )
    (map-set user-stats who { plots: (get plots cur), claims-submitted: (+ (get claims-submitted cur) u1), trees-verified: (get trees-verified cur) })
    true
  )
)

(define-public (submit-claim (plot-id uint) (trees uint) (image-hash (buff 32)))
  (match (map-get? plots plot-id)
    p
      (begin
        (asserts! (is-eq (get owner p) tx-sender) ERR-NOT-PLOT-OWNER)
        (asserts! (> trees u0) ERR-BAD-PARAMS)
        (let
          (
            (id (var-get next-claim-id))
            (bh u0)
          )
          (map-set claims id
            { plot-id: plot-id
              , claimant: tx-sender
              , trees: trees
              , image-hash: image-hash
              , satellite-hash: none
              , status: STATUS-PENDING
              , verifier: none
              , created-at: bh
              , verified-at: none
              , reason-code: none
            }
          )
          (let
            (
              (ps (default-to { claims: u0, trees-claimed: u0, trees-verified: u0 } (map-get? plot-stats plot-id)))
            )
            (map-set plot-stats plot-id { claims: (+ (get claims ps) u1), trees-claimed: (+ (get trees-claimed ps) trees), trees-verified: (get trees-verified ps) })
          )
          (var-set next-claim-id (+ id u1))
          (var-set total-claims (+ (var-get total-claims) u1))
          (touch-user-for-claim tx-sender)
          (ok id)
        )
      )
    ERR-PLOT-NOT-FOUND
  )
)

(define-public (verify-claim (claim-id uint) (satellite-hash (buff 32)))
  (begin
    (asserts! (is-verifier tx-sender) ERR-NOT-VERIFIER)
    (match (map-get? claims claim-id)
      c
        (begin
          (asserts! (is-eq (get status c) STATUS-PENDING) ERR-STATUS-NOT-PENDING)
          (let
            (
              (bh u0)
            )
            (map-set claims claim-id
              { plot-id: (get plot-id c)
                , claimant: (get claimant c)
                , trees: (get trees c)
                , image-hash: (get image-hash c)
                , satellite-hash: (some satellite-hash)
                , status: STATUS-VERIFIED
                , verifier: (some tx-sender)
                , created-at: (get created-at c)
                , verified-at: (some bh)
                , reason-code: none
              }
            )
            (let
              (
                (ps (default-to { claims: u0, trees-claimed: u0, trees-verified: u0 } (map-get? plot-stats (get plot-id c))))
              )
              (map-set plot-stats (get plot-id c) { claims: (get claims ps), trees-claimed: (get trees-claimed ps), trees-verified: (+ (get trees-verified ps) (get trees c)) })
            )
            (let
              (
                (us (default-to { plots: u0, claims-submitted: u0, trees-verified: u0 } (map-get? user-stats (get claimant c))))
              )
              (map-set user-stats (get claimant c) { plots: (get plots us), claims-submitted: (get claims-submitted us), trees-verified: (+ (get trees-verified us) (get trees c)) })
            )
            (var-set total-trees-verified (+ (var-get total-trees-verified) (get trees c)))
            (ok true)
          )
        )
      ERR-CLAIM-NOT-FOUND
    )
  )
)

(define-public (reject-claim (claim-id uint) (reason-code uint))
  (begin
    (asserts! (is-verifier tx-sender) ERR-NOT-VERIFIER)
    (match (map-get? claims claim-id)
      c
        (begin
          (asserts! (is-eq (get status c) STATUS-PENDING) ERR-STATUS-NOT-PENDING)
          (let
            (
              (bh u0)
            )
            (map-set claims claim-id
              { plot-id: (get plot-id c)
                , claimant: (get claimant c)
                , trees: (get trees c)
                , image-hash: (get image-hash c)
                , satellite-hash: none
                , status: STATUS-REJECTED
                , verifier: (some tx-sender)
                , created-at: (get created-at c)
                , verified-at: (some bh)
                , reason-code: (some reason-code)
              }
            )
            (ok true)
          )
        )
      ERR-CLAIM-NOT-FOUND
    )
  )
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Read-only getters for external consumers
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-read-only (get-species (id uint))
  (map-get? species id)
)

(define-read-only (get-plot (id uint))
  (map-get? plots id)
)

(define-read-only (get-plot-stats (id uint))
  (map-get? plot-stats id)
)

(define-read-only (get-claim (id uint))
  (map-get? claims id)
)

(define-read-only (is-claim-pending (id uint))
  (match (map-get? claims id)
    c (is-eq (get status c) STATUS-PENDING)
    false
  )
)

(define-read-only (is-claim-verified (id uint))
  (match (map-get? claims id)
    c (is-eq (get status c) STATUS-VERIFIED)
    false
  )
)

(define-read-only (is-claim-rejected (id uint))
  (match (map-get? claims id)
    c (is-eq (get status c) STATUS-REJECTED)
    false
  )
)

(define-read-only (contract-info)
  { name: CONTRACT-NAME
    , version: CONTRACT-VERSION
    , owner: (var-get contract-owner)
  }
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Simple invariants and sanity helpers (read-only)
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(define-read-only (species-exists (id uint))
  (is-some (map-get? species id))
)

(define-read-only (plot-exists (id uint))
  (is-some (map-get? plots id))
)

(define-read-only (claim-exists (id uint))
  (is-some (map-get? claims id))
)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; End of contract
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
