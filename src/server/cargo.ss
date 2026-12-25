;;; cargo.ss: Rust's registry (routers/api/packages/cargo, services/packages/cargo): PUT api/v1/crates/new, its index by HTTP and, for old programs,
;;; as a repository named _cargo-index, which is made and made anew from the settings and follows every change once it is there.
(import :std/io :std/net/http/server :std/interface :std/string/misc "../text/patterns" :std/encoding/json
        "../template/value" "settings" "helpers" "db" "model" "git" "web" "packages" "registry" "package-rules" (only-in "registries" as-go append-lists*) (only-in "issue-write" id-of)
        (only-in "code-write" write-files! make-file-change named-identity) (only-in "repositories" make-repo!) (only-in "merges" identity))
(export #t)

(def (cargo-fault status words*) (as-json status (vector "ok" #f "errors" [(vector "detail" words*)])))
(def fine-too (vector "ok" #t))
(def (text-or-void h k) (let (v (hash-get h k)) (if (string? v) v (void))))
(def (truth h k) (and (eq? #t (hash-get h k)) #t))
(def (sorted-map h) (if (hash-table? h) (let (t (make-hash-table)) (hash-for-each (lambda (k v) (hash-put! t (if (symbol? k) k (string->symbol k)) (let (l (if (vector? v) (vector->list v) v)) (if (list? l) (filter string? l) [])))) h) t) (make-hash-table)))
;; => (values name version metadata)
(def (read-crate h)
  (unless (hash-table? h) (loses! 400 "the crate's description isn't JSON"))
  (let ((name (get-text h "name")) (version (get-text h "vers")))
    (unless (rx-find "^[a-zA-Z][a-zA-Z0-9_-]{0,63}$" name) (loses! 400 "package name is invalid"))
    (unless (read-version version #t) (loses! 400 "package version is invalid"))
    (values name version
      (without-empty
       "dependencies" (map (lambda (d)
                             (let* ((renamed (text-or-void d "explicit_name_in_toml")) (name (get-text d "name")))
                               (without-empty 'always "name" (if (void? renamed) name renamed) 'always "req" (get-text d "version_req") 'always "features" (get-texts d "features") 'always "optional" (truth d "optional") 'always "default_features" (truth d "default_features")
                                 'always "target" (text-or-void d "target") 'always "kind" (get-text d "kind") 'always "registry" (text-or-void d "registry") 'always "package" (if (void? renamed) renamed name))))
                           (let (l (hash-get h "deps")) (filter hash-table? (cond ((vector? l) (vector->list l)) ((list? l) l) (else [])))))
       "features" (sorted-map (hash-get h "features")) "authors" (get-texts h "authors") "description" (get-text h "description") "documentation_url" (web-link (get-text h "documentation")) "project_url" (web-link (get-text h "homepage")) "readme" (get-text h "readme") "keywords" (get-texts h "keywords")
       "categories" (get-texts h "categories") "license" (get-text h "license") "repository_url" (web-link (get-text h "repository")) "links" (get-text h "links")))))
(def (upload-crate at)
  (using ((req (rq-raw (place-rq at)) : Request) (body req.body : Reader))
    (def (exactly n most) (when (> n most) (loses! 400 "the crate's description is too big")) (let (b (make-u8vector n)) (let loop ((at 0)) (if (= at n) b (let (k (body.read b at n 0)) (when (zero? k) (loses! 400 "unexpected EOF")) (loop (+ at k)))))))
    (def (size) (let (b (exactly 4 4)) (+ (u8vector-ref b 0) (* 256 (u8vector-ref b 1)) (* 65536 (u8vector-ref b 2)) (* 16777216 (u8vector-ref b 3)))))
    (let*-values (((about) (exactly (size) 16777216)) ((name version m) (read-crate (with-catch (lambda (_) #f) (lambda () (let (h (string->json (utf8->string about) (JSONReadOptions object-as-hash: #t))) (and (no-nul-in? h) h)))))) ((length*) (size)))
      (with-taken (lambda (take) (let ((b (make-u8vector 65536)) (left length*)) (let loop () (when (> left 0) (let (k (body.read b 0 (min left 65536) 0)) (when (> k 0) (set! left (- left k)) (take b k) (loop))))))) (most-of at)
        (lambda (t)
          (cond ((eq? t 'big) (loses! 403 "maximum allowed package type size exceeded")) ((not (= (taken-size t) length*)) (loses! 400 "invalid content size")))
          (let-values (((v _) (keep-package! at name version t (string-downcase (string-append name "-" version ".crate")) semver?: #t metadata: (go-json m) version-properties: [(cons "cargo.yanked" "false")])))
            (index-too! at (package-by-id (hash-ref v 'package_id)))) (as-json 200 fine-too))))))
;; the lines of a package's index, a version each
(def (crate-lines p)
  (apply string-append
    (map (lambda (v)
           (let* ((m (metadata v)) (f (let (l (files-of v)) (and (pair? l) (car l)))) (b (and f (blob-by-id (hash-ref f 'blob_id)))) (deps (hash-get m "dependencies")))
             (string-append
               (go-json (without-empty 'always "name" (hash-ref p 'name) 'always "vers" (hash-ref v 'version)
                          'always "deps" (map (lambda (d) (list->vector (append-lists* (map (lambda (k) (list k (let (x (hash-get d k)) (as-go (cond ((and (not x) (member k '("target" "registry" "package"))) (void)) ((and (not x) (string=? k "features")) []) (else x)))))) '("name" "req" "features" "optional" "default_features" "target" "kind" "registry" "package"))))) (filter hash-table? (cond ((vector? deps) (vector->list deps)) ((list? deps) deps) (else []))))
                          'always "cksum" (if b (hash-ref b 'hash_sha256) "") 'always "features" (sorted-map (hash-get m "features")) 'always "yanked" (equal? (property of-version (id-of v) "cargo.yanked") "true") "links" (get-text m "links"))) "\n")))
         (rows "SELECT * FROM package_version WHERE package_id = ? AND is_internal = 0 ORDER BY version, id DESC" (id-of p)))))
(def (cargo-config owner private?) (let (a (string-append (app-url) "api/packages/" (hash-ref owner 'name) "/cargo")) (vector "dl" (string-append a "/api/v1/crates") "api" a "auth-required" (or private? (setting-on? "service.REQUIRE_SIGNIN_VIEW" #f) (not (eqv? 0 (or (hash-ref owner 'visibility) 0)))))))
(define-registry! "cargo" cargo-fault
  (lambda (at method rest)
    (def owner (place-owner at)) (def get? (equal? method "GET"))
    (def (yank! name version to) (may-write! at) (let (v (or (version-named owner "cargo" name version) (gone!))) (run! "UPDATE package_property SET value = ? WHERE ref_type = 0 AND ref_id = ? AND name = 'cargo.yanked'" to (id-of v)) (index-too! at (package-by-id (hash-ref v 'package_id))) (as-json 200 fine-too)))
    (match rest
      (["config.json"] (and get? (as-json 200 (cargo-config owner #f))))
      (["api" "v1" "crates"]
       (and get?
            (let*-values (((l total) (let* ((rq (place-rq at)) (n (lambda (k) (let (n (string->number (query rq k))) (if (and (fixnum? n) (> n 0)) n 0)))) (size (let (n (n "per_page")) (if (zero? n) 30 (min n 50))))) (latest-versions at (string-trim (query rq "q")) (* size (- (max 1 (n "page")) 1)) size))))
              (as-json 200 (vector "crates" (map (lambda (v) (vector "name" (hash-ref (package-by-id (hash-ref v 'package_id)) 'name) "max_version" (hash-ref v 'version) "description" (get-text (metadata v) "description"))) l) "meta" (vector "total" total))))))
      (["api" "v1" "crates" "new"] (and (equal? method "PUT") (begin (may-write! at) (upload-crate at))))
      (["api" "v1" "crates" _ "owners"] (and get? (as-json 200 (vector "users" [(vector "id" (id-of owner) "login" (hash-ref owner 'name) "name" (let (n (text (hash-ref owner 'full_name))) (if (string=? (string-trim n) "") (hash-ref owner 'name) n)))]))))
      (["api" "v1" "crates" name version "download"] (and get? (give-named at name version (string-downcase (string-append name "-" version ".crate")))))
      (["api" "v1" "crates" name version "yank"] (and (equal? method "DELETE") (yank! name version "true")))
      (["api" "v1" "crates" name version "unyank"] (and (equal? method "PUT") (yank! name version "false")))
      ((or [(or "1" "2") name] [_ _ name]) (and get? (let* ((p (or (package-named owner "cargo" name) (gone!))) (s (crate-lines p))) (if (string=? s "") (gone!) (plain-text 200 s)))))
      (else #f))))

;;; The index as a repository

(def (crate-place name)
  (case (string-length name) ((1) (string-append "1/" name)) ((2) (string-append "2/" name)) ((3) (string-append "3/" (substring name 0 1) "/" name)) (else (string-append (substring name 0 2) "/" (substring name 2 4) "/" name))))
(def (index-of owner) (repo-by-name owner "_cargo-index"))
(def (put-files! u r message files gone)     ; files: (path . text)
  (let* ((directory (repo-path r)) (home (text (hash-ref r 'default_branch))) (me (identity u)) (at (string-append (number->string (current-seconds)) " +0000")) (there (lambda (path) (let (id (git-text directory "rev-parse" "--verify" "-q" (string-append "refs/heads/" home ":" path))) (and id (let (id (string-trim id)) (and (not (string=? id "")) id))))))
         (changes (append (map (lambda (path) (make-file-change "delete" path #f (there path) #f)) gone) (map (lambda (f) (let (id (there (car f))) (make-file-change (if id "update" "create") (car f) #f id (string->utf8 (cdr f))))) files))))
    (when (pair? changes)
      (let-values (((id why) (write-files! u r changes "" "" message me me at at #f #f))) (unless id (loses! 500 (cadr why)))))))
(def (index-too! at p) (let (r (index-of (place-owner at))) (when r (put-files! (place-user at) r (string-append "Update " (hash-ref p 'name)) [(cons (crate-place (hash-ref p 'lower_name)) (crate-lines p))] []))))
(def (config-file owner r) (cons "config.json" (string-append (go-json (cargo-config owner (on? (hash-ref r 'is_private)))) "\n")))
(def (index-repo! u owner new?)
  (if new?
    (let (r (or (index-of owner) (make-repo! u owner "_cargo-index" (lambda _ #f)))) (put-files! u r "Initialize Cargo Config" [(config-file owner r)] []))
    (let (r (or (index-of owner) (loses! 404 "")))
      (let* ((known (map (lambda (p) (cons (crate-place (hash-ref p 'lower_name)) (crate-lines p))) (rows "SELECT * FROM package WHERE owner_id = ? AND type = 'cargo' AND is_internal = 0 ORDER BY id" (id-of owner)))) (known (filter (lambda (f) (not (string=? (cdr f) ""))) known))
             (old (filter (lambda (s) (not (or (string=? s "") (string=? s "config.json") (assoc s known)))) (string-split (or (git-text (repo-path r) "ls-tree" "-r" "-z" "--name-only" (string-append "refs/heads/" (text (hash-ref r 'default_branch)))) "") #\nul))))
        (put-files! u r "Rebuild Cargo Index" known old)))))
(set-cargo-index! index-repo!)
