;;; api.ss: what every address below /api/v1 shares: who is asking (a token or a password, never the pages' cookie), what
;;; the token may do, rights in a repository, errors, pages of a list. A SECURITY BOUNDARY: routers/api/v1/permissions,
;;; services/auth and services/authz of Forgejo.
(import :std/error :std/io :std/net/http/server :std/string/misc :std/encoding/base64 :std/text/pregexp
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" "password")
(export #t)

;; user: a row or #f; scope: a list of names, or #f when no token was used; only: 'all, 'public (public repositories only) or
;; the ids of the repositories the token is for; how: 'token, 'password or #f; owner, repo, mode: of the address
(defstruct call (rq user scope only how owner repo mode headers) final: #t)

(def api-headers '(("Content-Type" . "application/json;charset=utf-8") ("Cache-Control" . "max-age=0, private, must-revalidate") ("X-Content-Type-Options" . "nosniff") ("X-Frame-Options" . "SAMEORIGIN")))
(def (json status v (more [])) (make-answer status (append more api-headers) (string->utf8 (string-append (go-json v) "\n"))))
(def (swagger) (string-append (app-url) "api/swagger"))
(def (api-error status message) (json status (vector "message" message "url" (swagger))))
(def (stop status message) (raise (api-error status message)))   ; main.ss answers with what is raised
(def (missing . errors) (apply missing-as (tr-text "error.not_found") errors))
(def (missing-as message . errors) (raise (json 404 (vector "message" message "url" (swagger) "errors" errors))))

;;; Who is asking

(def (token-row token)
  (and (= (string-length token) 40) (andmap (lambda (c) (or (char<=? #\0 c #\9) (char<=? #\a c #\f))) (string->list token))
       (find (lambda (t) (password-matches? token "pbkdf2$10000$50" (text (hash-ref t 'token_hash)) (salt-hex (text (hash-ref t 'token_salt)))))
             (rows "SELECT * FROM access_token WHERE token_last_eight = ?" (substring token 32 40)))))
;; password-matches? reads a salt as hex unless it has ten letters; a token's is always the letters themselves
(def (salt-hex s) (if (= (string-length s) 10) s (apply string-append (map (lambda (b) (string-append (if (< b 16) "0" "") (number->string b 16))) (u8vector->list (string->utf8 s))))))
(def (basic-pair h)                         ; (name . password), or #f
  (let* ((s (with-catch (lambda (_) "") (lambda () (utf8->string (base64-decode (string-trim (substring h 6 (string-length h)))))))) (i (string-index s #\:)))
    (and i (cons (substring s 0 i) (substring s (+ i 1) (string-length s))))))

(def (who-asks rq)                          ; => a call
  (let* ((h (string-trim (or (header rq "Authorization") ""))) (words (filter (lambda (w) (not (string=? w ""))) (string-split h #\space)))
         (asked (if (setting-on? "security.DISABLE_QUERY_AUTH_TOKEN" #f) "" (let (t (query rq "token")) (if (string=? t "") (query rq "access_token") t))))
         (bearer (cond ((not (string=? asked "")) asked) ((and (= (length words) 2) (member (string-downcase (car words)) '("token" "bearer"))) (cadr words)) (else #f))))
    (def (nobody) (make-call rq #f #f 'all #f #f #f 0 []))
    (def (refused) (stop 401 "The token or the password is not right.\n"))
    (def (by-token t) (let (u (user-by-id (hash-ref t 'uid)))
                        (unless u (refused))
                        (when (> (- (current-seconds) (or (hash-ref t 'updated_unix) 0)) 60) (run! "UPDATE access_token SET updated_unix = ? WHERE id = ?" (current-seconds) (hash-ref t 'id)))
                        (let (scope (scopes-of (text (hash-ref t 'scope))))
                          (make-call rq u scope (cond ((not (on? (hash-ref t 'resource_all_repos))) (map (cut hash-ref <> 'repo_id) (rows "SELECT repo_id FROM access_token_resource_repo WHERE token_id = ?" (hash-ref t 'id)))) ((member "public-only" scope) 'public) (else 'all)) 'token #f #f 0 []))))
    (cond
     (bearer (let (t (token-row bearer)) (if t (by-token t) (refused))))
     ((and (pair? words) (string=? (string-downcase (car words)) "basic") (>= (string-length h) 6))
      (let* ((pair (or (basic-pair h) (refused))) (name (car pair)) (password (cdr pair)) (t (token-row (if (member password '("" "x-oauth-basic")) name password))))
        (cond
         (t (by-token t))
         ((not (setting-on? "service.ENABLE_BASIC_AUTHENTICATION" #t)) (refused))
         ((too-many-tries? name) (stop 429 "Too many wrong passwords. Try again in ten minutes."))
         (else
          (let (u (checked-user name password))
            (cond ((not u) (wrong-try! name) (refused)) ((second-factor? u) (stop 401 "This account has a second factor: a token is needed.")) (else (make-call rq u #f 'all 'password #f #f 0 []))))))))
     (else (nobody)))))

;; a scope we don't know counts for nothing at all, as in Forgejo
(def categories '("activitypub" "admin" "misc" "notification" "organization" "package" "issue" "repository" "user"))
(def (scopes-of s)
  (let (l (filter (lambda (x) (not (member x '("" "sudo")))) (string-split s #\,)))
    (if (andmap (lambda (x) (or (member x '("all" "public-only")) (let (p (string-split x #\:)) (and (= (length p) 2) (member (car p) '("read" "write")) (member (cadr p) categories))))) l) l
      (stop 403 "This token has a scope that isn't known."))))
(def (has-scope? scope write? category)
  (or (member "all" scope) (member (string-append "write:" category) scope) (and (not write?) (member (string-append "read:" category) scope))))
(def (check-scopes! c wanted)
  (let ((scope (call-scope c)) (write? (not (member (rq-method (call-rq c)) '("GET" "HEAD" "OPTIONS")))))
    (when scope
      (for-each (lambda (w) (unless (has-scope? scope write? w) (stop 403 (string-append "token does not have at least one of required scope(s): [" (if write? "write:" "read:") w "]")))) wanted))))

(def (check-account! c)
  (let (u (call-user c))
    (cond
     ((not u) (when (setting-on? "service.REQUIRE_SIGNIN_VIEW" #f) (stop 403 "Only signed in user is allowed to call APIs.")))
     ((not (on? (hash-ref u 'is_active))) (stop 403 (if (setting-on? "service.REGISTER_EMAIL_CONFIRM" #f) "This account is not activated." "This account is prohibited from signing in, please contact your site administrator.")))
     ((on? (hash-ref u 'prohibit_login)) (stop 403 "This account is prohibited from signing in, please contact your site administrator."))
     ((on? (hash-ref u 'must_change_password)) (stop 403 (string-append "You must change your password. Change it at: " (app-url) "/user/change_password")))
     ((and (let (needed (setting "security.GLOBAL_TWO_FACTOR_REQUIREMENT" "none")) (or (string=? needed "all") (and (string=? needed "admin") (on? (hash-ref u 'is_admin))))) (not (second-factor? u)))
      (stop 403 "This server asks every account like this one for a second factor.")))))
(def (site-admin? c) (and (eq? (call-only c) 'all) (call-user c) (on? (hash-ref (call-user c) 'is_admin))))
(def (sudo! c)
  (let* ((rq (call-rq c)) (asked (query rq "sudo")) (name (if (string=? asked "") (or (header rq "Sudo") "") asked)))
    (unless (string=? name "")
      (unless (site-admin? c) (raise (json 403 (vector "message" "Only administrators allowed to sudo."))))
      (set! (call-user c) (or (user-by-name name) (missing))))))

;;; Rights

(def (public-owner? owner) (eqv? (or (hash-ref owner 'visibility) 0) 0))
;; what someone may do in a repository, and no more than the token allows
(def (mode-by c owner repo)
  (let ((mode (access-mode (call-user c) owner repo)) (open? (and (not (on? (hash-ref repo 'is_private))) (public-owner? owner))) (only (call-only c)))
    (cond ((eq? only 'all) mode) ((eq? only 'public) (if open? mode 0)) ((memv (hash-ref repo 'id) only) mode) (open? (min mode 1)) (else 0))))
;; the same as a condition on `repository`, and its values
(def (seen-condition c)
  (let ((only (call-only c)) (open "(repository.is_private = 0 AND repository.owner_id NOT IN (SELECT id FROM user WHERE visibility IN (1, 2)))"))
    (let-values (((condition values*) (readable-condition (call-user c))))
      (values (cond ((eq? only 'all) condition) ((or (eq? only 'public) (null? only)) (string-append condition " AND " open))
                    (else (string-append condition " AND (" open " OR repository.id IN (" (joined (map number->string only) ", ") "))")))
              values*))))
(def (admin? c) (or (site-admin? c) (and (eq? (call-only c) 'all) (>= (call-mode c) 3))))
(def (signed! c) (unless (call-user c) (stop 401 "token is required")))
(def (has-unit? c unit) (and (memv unit (repo-units (call-repo c))) #t))
(def (reads? c unit) (and (>= (call-mode c) 1) (has-unit? c unit)))
(def (reader! c unit)
  (unless (has-unit? c unit) (missing))
  (unless (or (reads? c unit) (admin? c)) (stop 403 "user should have specific read permission or be a repo admin or a site admin")))
(def (enter-repo! c owner-name name)
  (let* ((owner (or (user-by-name owner-name) (missing-as "GetUserByName" (string-append "user redirect does not exist [name: " owner-name "]")))) (repo (or (repo-by-name owner name) (missing))) (mode (mode-by c owner repo)))
    (when (< mode 1) (missing))             ; it says the same whether it isn't there or isn't theirs
    (set! (call-owner c) owner) (set! (call-repo c) repo) (set! (call-mode c) mode)))
;; someone's account may be hidden: from visitors, or from all but administrators
(def (sees-user? c u)
  (let ((me (call-user c)) (seen (or (hash-ref u 'visibility) 0)))
    (and (or (eqv? seen 0) (eq? (call-only c) 'all) (not (call-scope c)) (not (member "public-only" (call-scope c))))
         (or (site-admin? c) (and me (eqv? (hash-ref me 'id) (hash-ref u 'id))) (eqv? seen 0) (and (eqv? seen 1) me (not (on? (hash-ref me 'is_restricted))))))))

;;; Addresses. A pattern: "repos/:/:/branches/*", each ":" one name, "*" all the rest (one or more, as one text).

(def routes [])                             ; (method names scopes handler), the first that fits
(def (define-api! method pattern scopes handler) (set! routes (append routes [[method (string-split pattern #\/) scopes handler]])))
;; an address below repos/:/: : the handler is given the call and the names after the repository's
(def (define-repo-api! pattern scopes unit handler)
  (define-api! "GET" (if (string=? pattern "") "repos/:/:" (string-append "repos/:/:/" pattern)) scopes
    (lambda (c owner name . rest) (enter-repo! c owner name) (when unit (reader! c unit)) (apply handler c rest))))

(def (fits pattern names)                   ; => what the marks stand for, or #f
  (let loop ((p pattern) (n names) (out []))
    (cond ((null? p) (and (null? n) (reverse out))) ((null? n) #f)
          ((string=? (car p) "*") (reverse (cons (joined n "/") out)))
          ((string=? (car p) ":") (and (not (string=? (car n) "")) (loop (cdr p) (cdr n) (cons (car n) out))))
          (else (and (string=? (car p) (car n)) (loop (cdr p) (cdr n) out))))))
(def (api rq names)
  (let* ((names (if (and (pair? names) (string=? (last names) "")) (reverse (cdr (reverse names))) names)) (method (if (equal? (rq-method rq) "HEAD") "GET" (rq-method rq)))
         (found (ormap (lambda (r) (let (m (fits (cadr r) names)) (and m (cons r m)))) (filter (lambda (r) (string=? (car r) method)) routes))) (c (who-asks rq)))
    (check-account! c) (sudo! c)
    (cond
     (found (check-scopes! c (caddr (car found)))
            (let (a (apply (cadddr (car found)) c (cdr found))) (make-answer (answer-status a) (append (call-headers c) (answer-headers a)) (answer-body a))))
     (else (api-error 404 "There is nothing at this address of the API, or it is not ported yet.")))))

;;; What a list is asked for

(def (asked c name) (query (call-rq c) name))
(def (asked-number c name) (let (s (asked c name)) (if (pregexp-match "^[0-9]{1,15}$" s) (string->number s) 0)))
(def (said-yes? s) (and (member (string-downcase s) '("1" "t" "true" "on" "yes")) #t))
(def (asked? c name default) (let (s (asked c name)) (if (string=? s "") default (said-yes? s))))
(def (page-size c)
  (let (n (asked-number c "limit")) (if (zero? n) (string->number (setting "api.DEFAULT_PAGING_NUM" "30")) (min n (string->number (setting "api.MAX_RESPONSE_ITEMS" "50"))))))
(def (page-at c) (max 1 (asked-number c "page")))
(def (whole-number s) (if (pregexp-match "^[0-9]{1,15}$" s) (string->number s) 0))
(def (header! c name value) (set! (call-headers c) (append (call-headers c) [(cons name value)])))
;; more: headers of its own, beside the count and the links to the other pages
(def (paged! c total links? (more []))
  (let* ((size (page-size c)) (pages (max 1 (quotient (+ total size -1) size))) (at (min (page-at c) pages)) (rq (call-rq c)) (path (using (req (rq-raw rq) : Request) req.url.path))
         (link (lambda (n rel)
                 (let (fields (list-sort (lambda (a b) (string<? (car a) (car b))) (cons (cons "page" (number->string n)) (filter (lambda (p) (not (string=? (car p) "page"))) (rq-query rq)))))
                   (string-append "<" (app-url) (substring path 1 (string-length path)) "?" (joined (map (lambda (p) (string-append (query-escape (car p)) "=" (query-escape (or (cdr p) "")))) fields) "&") ">; rel=\"" rel "\""))))
         (found (if links? (append (if (< at pages) [(link (+ at 1) "next") (link pages "last")] []) (if (> at 1) [(link 1 "first") (link (- at 1) "prev")] [])) [])))
    (when (pair? found) (header! c "Link" (joined found ",")))
    (header! c "X-Total-Count" (number->string total))
    (for-each (lambda (p) (header! c (car p) (cdr p))) more)
    (header! c "Access-Control-Expose-Headers" (joined (append (if (pair? found) ["Link"] []) ["X-Total-Count"] (map car more)) ", "))))
(def (part-of l c) (let* ((size (page-size c)) (skip (* size (- (page-at c) 1)))) (let loop ((l l) (i 0) (out [])) (cond ((or (null? l) (= i (+ skip size))) (reverse out)) ((< i skip) (loop (cdr l) (+ i 1) out)) (else (loop (cdr l) (+ i 1) (cons (car l) out)))))))
;; an SQL condition with its values: a page of what it finds, and how many there are
(def (found-page c table condition values* order)
  (let ((total (apply value (string-append "SELECT count(*) FROM " table " WHERE " condition) values*)) (size (page-size c)))
    (values (apply rows (string-append "SELECT " (car (string-split table #\space)) ".* FROM " table " WHERE " condition " ORDER BY " order " LIMIT ? OFFSET ?") (append values* [size (* size (- (page-at c) 1))])) total)))
;; "2026-01-02T03:04:05Z" or with "+01:00" => seconds, 0 when it isn't there
(def (asked-time c name)
  (let (s (string-trim (asked c name)))
    (if (string=? s "") 0
      (or (let (m (pregexp-match "^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$" s))
            (and m (let* ((n (lambda (i) (string->number (list-ref m i)))) (y (n 1)) (mo (n 2)) (zone (list-ref m 7)))
                     (and (<= 1 mo 12) (<= 1 (n 3) 31) (<= (n 4) 23) (<= (n 5) 59) (<= (n 6) 59)
                          (- (+ (* 86400 (days-to y mo (n 3))) (* 3600 (n 4)) (* 60 (n 5)) (n 6))
                             (if (string=? zone "Z") 0 (* (if (char=? (string-ref zone 0) #\-) -1 1) (+ (* 3600 (string->number (substring zone 1 3))) (* 60 (string->number (substring zone 4 6)))))))))))
          (stop 422 (string-append "This is not a time like 2026-01-02T03:04:05Z: " name))))))
(def (days-to y m d)                        ; since 1970-01-01
  (let* ((y (if (<= m 2) (- y 1) y)) (era (quotient y 400)) (of-era (- y (* era 400))) (of-year (+ (quotient (+ (* 153 (+ m (if (> m 2) -3 9))) 2) 5) (- d 1))) (day (+ (* of-era 365) (quotient of-era 4) (- (quotient of-era 100)) of-year)))
    (+ (* era 146097) day -719468)))
