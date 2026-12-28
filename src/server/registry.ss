;;; registry.ss: what package managers ask at /api/packages/<owner>/<type>/… (routers/api/packages/api.go, generic). A SECURITY BOUNDARY: who asks
;;; is found as in the API (a token or a name with a password, never the pages' cookie), and nothing is given or taken before `package-mode`
;;; and the token's scope allowed it. Each kind of package registers itself with `define-registry!`.
(import (only-in "git" drain) :std/io :std/net/http/server :std/string/misc "../text/patterns" :std/encoding/base64 :std/encoding/json
        "../template/value" "settings" "helpers" "db" (only-in "quota" room-for?) "model" "web" "api" (only-in "storage" sent-on kept-answer) "packages" (only-in "issue-write" id-of))
(export #t)

;; user: a row or #f, a visitor; call: who asks; mode: what they may there
(defstruct place (rq call user owner mode type) final: #t)
(def (http-date t)                          ; Mon, 02 Jan 2006 15:04:05 GMT
  (let* ((day (quotient t 86400)) (z (+ day 719468)) (era (quotient z 146097)) (doe (- z (* era 146097))) (yoe (quotient (- doe (quotient doe 1460) (- (quotient doe 36524)) (quotient doe 146096)) 365)) (doy (- doe (- (+ (* 365 yoe) (quotient yoe 4)) (quotient yoe 100))))
         (mp (quotient (+ (* 5 doy) 2) 153)) (month (if (< mp 10) (+ mp 3) (- mp 9))) (two (lambda (n) (string-append (if (< n 10) "0" "") (number->string n)))) (rest (modulo t 86400)))
    (string-append (list-ref '("Sun" "Mon" "Tue" "Wed" "Thu" "Fri" "Sat") (modulo (+ day 4) 7)) ", " (two (+ 1 (- doy (quotient (+ (* 153 mp) 2) 5)))) " " (list-ref '("Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec") (- month 1)) " "
                   (number->string (+ yoe (* 400 era) (if (<= month 2) 1 0))) " " (two (quotient rest 3600)) ":" (two (quotient (modulo rest 3600) 60)) ":" (two (modulo rest 60)) " GMT")))

(def registries (make-hash-table))          ; type => (proc . how errors are written)
(def (define-registry! type error-answer proc) (hash-put! registries type (cons proc error-answer)))
(def open-ways (make-hash-table))           ; type => (lambda (method rest) …): is this answered whoever asks? What does it gives nothing away
(def (define-open-ways! type proc) (hash-put! open-ways type proc))
(def callers (make-hash-table))             ; type => (lambda (rq) …): a call, for who shows in this kind's own way who they are, or #f: not in that way
(def (define-caller! type proc) (hash-put! callers type proc))

(def (plain-text status words* . headers) (make-answer status (append headers '(("Content-Type" . "text/plain;charset=utf-8") ("X-Content-Type-Options" . "nosniff"))) (string->utf8 words*)))
(def (bare status . headers) (make-answer status headers (u8vector)))
(def (as-json status v . headers) (make-answer status (append headers '(("Content-Type" . "application/json;charset=utf-8") ("X-Content-Type-Options" . "nosniff"))) (string->utf8 (string-append (go-json v) "\n"))))
(def (json-fault status words*) (as-json status (vector "error" words*)))
(def ask-again '("WWW-Authenticate" . "Basic realm=\"Gitea Package API\""))
(def (refuse-access) (raise (plain-text 401 "reqPackageAccess\n" ask-again)))

;; who asks; a key in another program's own header is a token too
(def (caller rq type)
  (with-catch (lambda (e) (if (answer? e) (raise (if (eqv? (answer-status e) 429) e (plain-text 401 "authGroup.Verify" ask-again))) (raise e)))
    (lambda ()
      (let* ((key (header rq "X-NuGet-ApiKey")) (row (and key (not (header rq "Authorization")) (token-row key))) (own (hash-get callers type)) (c (or (and own (own rq)) (if row (by-token rq row) (who-asks rq)))))
        (when (and (call-user c) (barred? (call-user c))) (raise (plain-text 401 "authGroup.Verify" ask-again))) c))))
(def (mode-for c owner)                     ; the most its token allows too
  (let* ((scope (call-scope c)) (only (call-only c)) (open? (public-owner? owner)) (mode (package-mode (if (eq? only 'public) (as-anybody (call-user c)) (call-user c)) owner)))
    (cond
     ((and scope (not (has-scope? scope #f "package"))) 0)
     ((and (not (eq? only 'all)) (not open?)) 0)
     ((not (symbol? only)) (min mode 1))    ; a token for some repositories, or for none that is left: packages are none
     ((and scope (not (has-scope? scope #t "package"))) (min mode 1))
     (else mode))))
;; a token for public things only gives an administrator no more than their teams do
(def (as-anybody u) (and u (if (on? (hash-get u 'is_admin)) (let (r (hash-copy u)) (hash-put! r 'is_admin 0) r) u)))
(def (registry-call rq owner-name type rest)
  ;; <owner>/rpm.repo is a file of the kind rpm
  (if (and (null? rest) (member type '("rpm.repo" "alt.repo"))) (registry-call rq owner-name (substring type 0 3) '(".repo"))
   (let ((owner (user-by-name owner-name)) (it (hash-get registries type)))
    (cond
     ((not (and (packages-on?) it)) (plain-text 404 "404 page not found\n"))
     (else
      (let (c (caller rq type))
        (cond
         ((not owner) (plain-text 404 "Not found.\n"))
         (else
          (let (at (make-place rq c (call-user c) owner (mode-for c owner) type))
            (when (< (place-mode at) 1) (let (open? (hash-get open-ways type)) (unless (and open? (open? (rq-method rq) rest)) (refuse-access))))
            (with-catch (lambda (e) (if (fault? e) ((cdr it) (fault-status e) (fault-words e)) (raise e)))
              (lambda () (or ((car it) at (rq-method rq) rest) (plain-text 404 "404 page not found\n")))))))))))))
(def (may-write! at) (unless (and (place-user at) (>= (place-mode at) 2)) (refuse-access)) (room-for-more! at))
(def (room-for-more! at) (unless (equal? (rq-method (place-rq at)) "DELETE") (unless (room-for? (hash-ref (place-owner at) 'id) "size:assets:packages:all") (raise (plain-text 413 "quota exceeded")))))
(def (loses! status words*) (raise (make-fault status words*)))
(def (gone! (what "package")) (loses! 404 (string-append what " does not exist")))

;;; Bodies: whole, or as a file aside

(def (body-fill rq) (using (req (rq-raw rq) : Request) (lambda (take) (drain req.body take))))
(def (most-of at) (let (l (limit (string-append "LIMIT_SIZE_" (string-upcase (place-type at))))) (and (> l -1) (not (and (place-user at) (on? (hash-ref (place-user at) 'is_admin)))) l)))
;; use: (lambda (taken) …); too much is refused before the rest is read
(def (with-upload at use) (with-taken (body-fill (place-rq at)) (most-of at) (lambda (t) (if (eq? t 'big) (loses! 403 "maximum allowed package type size exceeded") (use t)))))
(def (whole-body at most) (read-body (place-rq at) most))
(def (json-body at most) (let (b (whole-body at most)) (with-catch (lambda (_) #f) (lambda () (let (v (string->json (utf8->string b) (JSONReadOptions object-as-hash: #t))) (and (no-nul-in? v) v))))))

;;; Giving a file out

(def (escaped-name s) (text-subst (text-subst s "\\" "\\\\") "\"" "\\\""))
(def (named-as name) (list (cons "Content-Disposition" (string-append "attachment; filename=\"" (escaped-name (list->string (filter (lambda (c) (char<=? #\space c)) (string->list name)))) "\"; filename*=UTF-8''" (path-escape name))) '("Access-Control-Expose-Headers" . "Content-Disposition")))
(def (give at f (kind "application/octet-stream") (name (hash-ref f 'name)) . headers)
  (let* ((b (blob-by-id (hash-ref f 'blob_id))) (rq (place-rq at)))
    (if (not (and b (blob-there? b))) (gone! "package file")
      (let* ((size (hash-ref b 'size)) (asked (rx-find "^bytes=([0-9]{1,18})-([0-9]{0,18})$" (or (header rq "Range") ""))) (from (if asked (string->number (cadr asked)) 0))
             (to (let (n (and asked (string->number (caddr asked)))) (if (and n (>= n from)) (min n (- size 1)) (- size 1)))) (base (append headers (if name (named-as name) []) (list (cons "Content-Type" kind) '("X-Content-Type-Options" . "nosniff") '("Accept-Ranges" . "bytes") '("Cache-Control" . "private, max-age=300") (cons "Last-Modified" (http-date (hash-ref f 'created_unix)))))))
        (if (and asked (>= from size)) (plain-text 416 "invalid range: failed to overlap\n" (cons "Content-Range" (string-append "bytes */" (number->string size))))
          (begin
            (unless (equal? (rq-method rq) "HEAD") (loaded! f))
            (or (sent-on rq "packages" (blob-place (hash-ref b 'hash_sha256)) (hash-ref f 'name) (and (not name) kind) (if name 303 307)) ; images: with their type
            (kept-answer rq (if asked 206 200) "packages" (blob-place (hash-ref b 'hash_sha256)) from (+ 1 (- to from)) (if asked (cons (cons "Content-Range" (string-append "bytes " (number->string from) "-" (number->string to) "/" (number->string size))) base) base)))))))))
(def (give-named at name version file (key "") . more)
  (let* ((v (or (version-named (place-owner at) (place-type at) name version) (gone!))) (f (or (file-named v file key) (gone! "package file")))) (apply give at f more)))

(def (registry-address at) (string-append (app-url) "api/packages/" (hash-ref (place-owner at) 'name) "/" (place-type at)))
;; the usual end of an upload
(def (keep-package! at name version t file-name . more) (apply publish! (place-user at) (place-owner at) (place-type at) name version t file-name more))
(def (drop-version! at v) (remove-version! (place-user at) (place-owner at) v))
(def (searched at)                          ; q= or text=, from and size => (values versions total): the latest of each package
  (let* ((rq (place-rq at)) (n (lambda (k) (let (n (string->number (query rq k))) (if (and (fixnum? n) (>= n 0)) n 0)))) (skip (if (string=? (query rq "skip") "") (n "from") (n "skip"))) (take (let (t (max (n "take") (n "size") (n "per_page"))) (if (zero? t) 50 (min t 100)))))
    (latest-versions at (string-trim (let (t (query rq "text")) (if (string=? t "") (query rq "q") t))) skip take)))
(def (latest-versions at q skip take (order "package_version.created_unix DESC, package_version.id DESC"))
  (let (condition (string-append " FROM package_version JOIN package ON package.id = package_version.package_id WHERE package_version.id IN (SELECT max(package_version.id)" version-from "AND package.owner_id = ? AND package.type = ? AND package.lower_name LIKE ? ESCAPE '\\' GROUP BY package_version.package_id)"))
    (let (args [(id-of (place-owner at)) (place-type at) (string-append "%" (like-text (string-downcase q)) "%")])
      (values (apply rows (string-append "SELECT package_version.*" condition " ORDER BY " order " LIMIT ? OFFSET ?") (append args [take skip])) (apply value (string-append "SELECT count(*)" condition) args)))))
(def (like-text s) (text-subst (text-subst (text-subst s "\\" "\\\\") "%" "\\%") "_" "\\_"))

;;; Fields of JSON somebody sent, of the kind they should be

(def (get-text h k) (let (v (and (hash-table? h) (hash-get h k))) (if (string? v) v "")))
(def (get-texts h k) (let (v (and (hash-table? h) (hash-get h k))) (filter string? (cond ((vector? v) (vector->list v)) ((list? v) v) (else [])))))
(def (get-map h k) (let (v (and (hash-table? h) (hash-get h k))) (if (and (hash-table? v) (andmap string? (hash-values v))) (let (out (make-hash-table)) (hash-for-each (lambda (k v) (hash-put! out (string->symbol k) v)) v) out) #f)))
;; a struct as Go writes it: fields that are empty are left out; `always` in front of one keeps it
(def (without-empty . l)
  (let loop ((l l) (out []))
    (cond ((null? l) (list->vector (reverse out)))
          ((eq? (car l) 'always) (loop (cdddr l) (cons (caddr l) (cons (cadr l) out))))
          ((let (v (cadr l)) (or (not v) (null? v) (equal? v "") (eqv? v 0) (and (hash-table? v) (zero? (hash-length v))))) (loop (cddr l) out))
          (else (loop (cddr l) (cons (cadr l) (cons (car l) out)))))))
(def (web-link s) (if (rx-find "^(?i:https?)://[^\\s/?#\"<>\\\\]+(?:[/?#][^\\s\"<>\\\\]*)?$" s) s ""))

;;; Versions as hashicorp/go-version reads them: 1, 1.2, v1.2.3-rc.1+x => (numbers before-release metadata), or #f

(def (read-version s strict?)
  (let (m (rx-find (if strict? "^v?([0-9]+(?:\\.[0-9]+)*?)(?:-([0-9]+[0-9A-Za-z~-]*(?:\\.[0-9A-Za-z~-]+)*)|(?:-?([A-Za-z~-]+[0-9A-Za-z~-]*(?:\\.[0-9A-Za-z~-]+)*)))?(?:\\+([0-9A-Za-z~-]+(?:\\.[0-9A-Za-z~-]+)*))?$" "^v?([0-9]+(?:\\.[0-9]+)*?)(?:-([0-9]+[0-9A-Za-z~-]*(?:\\.[0-9A-Za-z~-]+)*)|(?:[-.]?([A-Za-z~-]+[0-9A-Za-z~-]*(?:\\.[0-9A-Za-z~-]+)*)))?(?:\\+([0-9A-Za-z~-]+(?:\\.[0-9A-Za-z~-]+)*))?$") s))
    (and m (<= (string-length s) 256)
         (let* ((l (map string->number (string-split (cadr m) #\.))) (n (length l)))
           (and (andmap (lambda (x) (< x 9223372036854775808)) l) [(append l (if (< n 3) (make-list (- 3 n) 0) [])) (or (caddr m) (cadddr m) "") (or (list-ref m 4) "")])))))
(def (version-text v) (string-append (joined (map number->string (car v)) ".") (if (string=? (cadr v) "") "" (string-append "-" (cadr v))) (if (string=? (caddr v) "") "" (string-append "+" (caddr v)))))
(def (version-before? a b)                  ; read ones
  (let loop ((x (car a)) (y (car b)))
    (cond
     ((and (null? x) (null? y))
      (let ((p (cadr a)) (q (cadr b)))
        (cond ((string=? p q) #f) ((string=? p "") #f) ((string=? q "") #t)
              (else
               (let parts ((x (string-split p #\.)) (y (string-split q #\.)))
                 (cond ((null? x) (pair? y)) ((null? y) #f) ((string=? (car x) (car y)) (parts (cdr x) (cdr y)))
                       (else (let ((m (version-number (car x))) (n (version-number (car y)))) (cond ((and m n) (< m n)) (m #t) (n #f) (else (string<? (car x) (car y))))))))))))
     (else (let ((m (if (null? x) 0 (car x))) (n (if (null? y) 0 (car y)))) (if (= m n) (loop (if (null? x) x (cdr x)) (if (null? y) y (cdr y))) (< m n)))))))
(def (version-number s) (and (rx-find "^[0-9]{1,18}$" s) (string->number s)))
(def (in-order vs)                          ; rows of versions, the oldest number first
  (map cdr (list-sort (lambda (a b) (version-before? (car a) (car b))) (map (lambda (v) (cons (or (read-version (hash-ref v 'version) #f) [[0 0 0] "" ""]) v)) (reverse vs)))))

;;; Any file at all: PUT /<name>/<version>/<file>

(define-registry! "generic" plain-text
  (lambda (at method rest)
    (def (it name version) (or (version-named (place-owner at) "generic" name version) (gone!)))
    (match rest
      ([name version file]
       (cond
        ((equal? method "GET") (give-named at name version file))
        ((equal? method "HEAD") (let (f (or (file-named (it name version) file) (gone! "package file"))) (make-answer 200 (append (named-as (hash-ref f 'name)) '(("Content-Type" . "application/octet-stream") ("X-Content-Type-Options" . "nosniff"))) (u8vector))))
        ((equal? method "PUT")
         (may-write! at)
         (unless (and (rx-find "^[A-Za-z0-9._+-]+$" name) (not (string=? name "..")) (or (> (string-length name) 1) (rx-find "^[A-Za-z0-9]$" name))) (loses! 400 "invalid package name"))
         (unless (and (rx-find "^[-_+=:;.()\\[\\]{}~!@#$%^& \\w]+$" file) (string=? (string-trim file) file) (not (member file '("." "..")))) (loses! 400 "invalid filename"))
         (unless (and (string=? (string-trim version) version) (not (string=? version ""))) (loses! 400 "invalid package version"))
         (with-upload at (lambda (t) (keep-package! at name version t file again?: #t))) (bare 201))
        ((equal? method "DELETE") (may-write! at) (let* ((v (it name version)) (f (or (file-named v file) (gone! "package file")))) (remove-file! (place-user at) (place-owner at) v f) (bare 204)))
        (else #f)))
      ([name version] (cond ((equal? method "DELETE") (may-write! at) (drop-version! at (it name version)) (bare 204)) (else #f)))
      (else #f))))
