;;; api.ss: what every address below /api/v1 shares: who is asking (a token or a password, never the pages' cookie), what
;;; the token may do, rights in a repository, errors, pages of a list. A SECURITY BOUNDARY: routers/api/v1/permissions,
;;; services/auth and services/authz of Forgejo.
(import :std/error :std/io :std/net/http/server :std/string/misc :std/encoding/base64 :std/encoding/json "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" (only-in "quota" quota-on? enough-room-at! change-takes over-quota? over-quota-id over-quota-name) "model" "web" "password" (only-in "factors" use-code!) (only-in "oauth" token-grant api-scopes))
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
(def (salt-hex s) (if (= (string-length s) 10) s (string-concatenate (map (lambda (b) (string-append (if (< b 16) "0" "") (number->string b 16))) (u8vector->list (string->utf8 s))))))
(def (basic-pair h)                         ; (name . password), or #f
  (let* ((s (with-catch (lambda (_) "") (lambda () (utf8->string (base64-decode (string-trim (substring h 6 (string-length h)))))))) (i (string-index s #\:)))
    (and i (no-nul? s) (cons (substring s 0 i) (substring s (+ i 1) (string-length s))))))

(def (who-asks rq)                          ; => a call
  (let* ((h (string-trim (or (header rq "Authorization") ""))) (words (filter (lambda (w) (not (string=? w ""))) (string-split h #\space)))
         (asked (if (setting-on? "security.DISABLE_QUERY_AUTH_TOKEN" #f) "" (let (t (query rq "token")) (if (string=? t "") (query rq "access_token") t))))
         (bearer (cond ((not (string=? asked "")) asked) ((and (= (length words) 2) (member (string-downcase (car words)) '("token" "bearer"))) (cadr words)) (else #f))))
    (cond
     (bearer (or (by-bearer rq bearer) (refused)))
     ((and (pair? words) (string=? (string-downcase (car words)) "basic") (>= (string-length h) 6))
      (let (c (by-basic rq h)) (if (call? c) c (case c ((tries) (stop 429 "Too many wrong passwords. Try again in ten minutes.")) ((factor) (stop 401 "This account has a second factor: a token is needed, or the right one-time code in X-Forgejo-OTP.")) (else (refused))))))
     ((and (null? words) (proxied-caller rq #t)) => identity)
     (else (make-call rq #f #f 'all #f #f #f 0 [])))))
;; a job of a workflow, by its own token while it runs (action-tasks.ss). It is nobody: no account of its own, no organisations, no administration
(def task-callers (lambda (token) #f)) (def (set-task-callers! f) (set! task-callers f))
(def task-scopes '("write:repository" "write:issue" "write:package" "read:organization" "read:user" "read:misc"))
;; somebody the proxy names (proxied.ss): (rq api?) => a call, or #f
(def proxied-caller (lambda _ #f)) (def (set-proxied-caller! f) (set! proxied-caller f))
;; a token another server signed (integrations.ss) => a call, or #f
(def integration-callers (lambda (rq token) #f)) (def (set-integration-callers! f) (set! integration-callers f))
(def (by-task-number rq id) (let (u (task-callers id)) (and u (make-call rq u task-scopes 'all 'token #f #f 0 []))))
(def (by-task rq token) (let (u (task-callers token)) (and u (make-call rq u task-scopes 'all 'token #f #f 0 []))))
;; as whom a token for public things only acts: never as an administrator, whatever its owner is. All that asks for rights further down sees this row
(def (within u only)
  (if (and (eq? only 'public) (on? (hash-ref u 'is_admin))) (let (u (hash-copy u)) (hash-put! u 'is_admin 0) (hash-put! u 'administrator #t) u) u)) ; 'administrator: whose account it is, for lacks-second-factor?
;; a token by itself, whatever kind it is => a call, or #f
(def (by-bearer rq token) (let (t (token-row token)) (if t (by-token rq t) (or (by-task rq token) (by-grant rq token) (integration-callers rq token)))))
(def (refused) (stop 401 "The token or the password is not right.\n"))
;; a token an application was given for somebody (oauth.ss); it reaches as far as its grant's scopes
(def (by-grant rq token)                    ; => a call, or #f
  (let* ((p (token-grant token 0)) (u (and p (user-by-id (hash-ref (car p) 'user_id)))))
    (and u (let* ((scope (api-scopes (car p) known-scope?)) (only (if (member "public-only" scope) 'public 'all))) (make-call rq (within u only) scope only 'token #f #f 0 [])))))
(def (known-scope? s) (or (and (member s '("all" "public-only")) #t) (let (p (string-split s #\:)) (and (= (length p) 2) (member (car p) '("read" "write")) (member (cadr p) categories) #t))))
(def (by-token rq t)                        ; => a call, or #f: its owner is gone
  (let (u (user-by-id (hash-ref t 'uid)))
    (and u
         (let* ((scope (scopes-of (text (hash-ref t 'scope))))
                (only (cond ((not (on? (hash-ref t 'resource_all_repos))) (map (cut hash-ref <> 'repo_id) (rows "SELECT repo_id FROM access_token_resource_repo WHERE token_id = ?" (hash-ref t 'id)))) ((member "public-only" scope) 'public) (else 'all))))
           (when (> (- (current-seconds) (or (hash-ref t 'updated_unix) 0)) 60) (run! "UPDATE access_token SET updated_unix = ? WHERE id = ?" (current-seconds) (hash-ref t 'id)))
           (make-call rq (within u only) scope only 'token #f #f 0 [])))))
;; "Basic …": a name and a password, or a token in the place of either. => a call, or why not: wrong, tries, factor
(def (by-basic rq h)
  (let (pair (basic-pair h))
    (if (not pair) 'wrong
      (let* ((name (car pair)) (password (cdr pair)) (secret (if (member password '("" "x-oauth-basic")) name password)) (t (token-row secret)))
        (cond
         ((and (not t) (or (by-task rq secret) (by-grant rq secret) (integration-callers rq secret))) => identity)
         (t (or (by-token rq t) 'wrong)) ((not (setting-on? "service.ENABLE_BASIC_AUTHENTICATION" #t)) 'wrong) 
         (else (let (u (tried name (lambda () (checked-user name password)))) (cond ((not u) 'wrong) ((eq? u 'many) 'tries) ((second-factor-fault rq u) => identity) (else (make-call rq u #f 'all 'password #f #f 0 []))))))))))
;; a password isn't enough for who has a second factor: a one-time code has to come with it (X-Forgejo-OTP; each counts once), and who has security keys needs a token
(def (second-factor-fault rq u)             ; => #f, or why not
  (cond ((not-asked-here? u) #f) ((has-security-key? u) 'factor) ((not (has-codes? u)) #f)         (else (let (said (or (header rq "X-Forgejo-OTP") (header rq "X-Gitea-OTP") "")) (cond ((string=? said "") 'factor) (else (case (tried (code-tries u) (lambda () (use-code! u said))) ((many) 'tries) ((#f) 'factor) (else #f))))))))
;; who git over HTTP is for: the same names, passwords and tokens, as "Basic", and tokens as "token …" and "Bearer …". => a call, or #f: nobody, or not right
(def (git-caller rq)
  (let* ((h (string-trim (or (header rq "Authorization") ""))) (words (filter (lambda (w) (not (string=? w ""))) (string-split h #\space))))
    (cond
     ((null? words) (let (c (proxied-caller rq #f)) (and c (not (barred? (call-user c))) c)))
     ((and (= (length words) 2) (member (string-downcase (car words)) '("token" "bearer"))) (let (c (by-bearer rq (cadr words))) (and c (not (barred? (call-user c))) c)))
     (else (and (>= (string-length h) 6) (string=? (string-downcase (substring h 0 6)) "basic ") (let (c (by-basic rq h)) (and (call? c) (not (barred? (call-user c))) (not (and (eq? (call-how c) 'password) (second-factor? (call-user c)))) c)))))))
;; a token's owner may have been shut out since
(def (barred? u) (or (not (on? (hash-ref u 'is_active))) (on? (hash-ref u 'prohibit_login)) (on? (hash-ref u 'must_change_password)) (lacks-second-factor? u)))
(def (git-allowed? c push?) (or (not (call-scope c)) (has-scope? (call-scope c) push? "repository")))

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
      (unless (andmap (cut has-scope? scope write? <>) wanted) (stop 403 (string-append "token does not have at least one of required scope(s): [" (joined (map (cut string-append (if write? "write:" "read:") <>) wanted) " ") "]"))))))

(def (check-account! c)
  (let (u (call-user c))
    (cond
     ((not u) (when (setting-on? "service.REQUIRE_SIGNIN_VIEW" #f) (stop 403 "Only signed in user is allowed to call APIs.")))
     ((not (on? (hash-ref u 'is_active))) (stop 403 (if (setting-on? "service.REGISTER_EMAIL_CONFIRM" #f) "This account is not activated." "This account is prohibited from signing in, please contact your site administrator.")))
     ((on? (hash-ref u 'prohibit_login)) (stop 403 "This account is prohibited from signing in, please contact your site administrator."))
     ((on? (hash-ref u 'must_change_password)) (stop 403 (string-append "You must change your password. Change it at: " (app-url) "/user/change_password")))
     ((lacks-second-factor? u)
      (stop 403 (tr-text "error.must_enable_2fa" (string-append (app-url) "user/settings/security")))))))
(def (site-admin? c) (and (eq? (call-only c) 'all) (call-user c) (on? (hash-ref (call-user c) 'is_admin))))
;; for a page that programs load files from: whoever sends a name or a token is that one, and it has to reach this repository
(def (as-caller! rq owner-name repo-name)
  (when (header rq "Authorization")
    (let (c (who-asks rq))
      (when (call-user c)
        (check-account! c)
        (when (and (call-scope c) (not (has-scope? (call-scope c) #f "repository"))) (stop 403 "This token needs another scope for this."))
        (let* ((owner (user-by-name owner-name)) (repo (and owner (repo-by-name owner repo-name)))) (unless repo (sent-on! c owner-name repo-name (string-append "/" (joined (map path-escape (cddr (rq-path rq))) "/")) #f)) (when (or (not repo) (not (at-least? (mode-by c owner repo) 1))) (raise (not-found rq))))
        (set! (rq-user rq) (call-user c)) (put! rq 'SignedUser (user-object (call-user c)))))))
(def (sudo! c)                              ; a token needs the administrators' scope too: in another's name it does what only they may
  (let* ((rq (call-rq c)) (asked (query rq "sudo")) (name (if (string=? asked "") (or (header rq "Sudo") "") asked)))
    (unless (string=? name "")
      (unless (site-admin? c) (raise (json 403 (vector "message" "Only administrators allowed to sudo."))))
      (check-scopes! c '("admin"))
      (set! (call-user c) (or (user-by-name name) (missing))))))

;;; Rights

(def (public-owner? owner) (eqv? (or (hash-ref owner 'visibility) 0) 0))
;; what someone may do in a repository, and no more than the token allows
(def (mode-by c owner repo) (limited (access-mode (call-user c) owner repo) (reach (call-only c) owner repo)))
;; the most a token allows there: one for some repositories can only read in others, and only in public ones
(def (reach only owner repo)
  (let (open? (and (not (on? (hash-ref repo 'is_private))) (public-owner? owner)))
    (cond ((eq? only 'all) 4) ((eq? only 'public) (if open? 4 0)) ((memv (hash-ref repo 'id) only) 4) (open? 1) (else 0))))
;; the same as a condition on `repository`, and its values
(def (seen-condition c)
  (let ((only (call-only c)) (open "(repository.is_private = 0 AND repository.owner_id NOT IN (SELECT id FROM user WHERE visibility IN (1, 2)))"))
    (let-values (((condition values*) (readable-condition (call-user c))))
      (values (cond ((eq? only 'all) condition) ((or (eq? only 'public) (null? only)) (string-append condition " AND " open))
                    (else (string-append condition " AND (" open " OR repository.id IN (" (joined (map number->string only) ", ") "))")))
              values*))))
;; what reaches private repositories too, whichever it is asked for: their webhooks, runners, secrets, teams
(def (private-too! c) (unless (eq? (call-only c) 'all) (stop 403 "token scope is limited, and this reaches private repositories too")))
;; one's own account: addresses, settings, keys, applications, whom one doesn't want to hear from. A token for public things has none of it
(def (own-too! c) (when (eq? (call-only c) 'public) (stop 403 "token scope is limited to public things, and this is private")))
(def (admin? c) (or (site-admin? c) (and (eq? (call-only c) 'all) (at-least? (call-mode c) 3))))
(def (signed! c) (unless (call-user c) (stop 401 "token is required")))
(def (has-unit? c unit) (and (memv unit (repo-units (call-repo c))) #t))
(def (reads? c unit) (can? (call-mode c) (call-repo c) unit 1))
(def (reader! c unit)
  (unless (has-unit? c unit) (missing))
  (when (eqv? unit 3) (unless (reads? c 3) (missing)) (reader! c 1)) (when (and (eqv? unit 5) (not (reads? c 5))) (missing)) ; a team may give the pull requests without the code: they are about code
  (unless (or (reads? c unit) (admin? c)) (stop 403 "user should have specific read permission or be a repo admin or a site admin")))
;; by an address it had once: whoever may see it where it is now is sent on
(def (sent-on! c owner-name name rest api?)
  (when (member (rq-method (call-rq c)) '("GET" "HEAD"))
    (let* ((to (repo-moved owner-name name)) (owner (and to (user-by-id (hash-ref to 'owner_id)))))
      (when (and owner (at-least? (mode-by c owner to) 1))
        (using (req (rq-raw (call-rq c)) : Request)
          (raise (make-answer 301 (list (cons "Location" (string-append (if api? "/api/v1/repos" "") (repo-link to) rest (if req.url.query (string-append "?" req.url.query) "")))) (u8vector))))))))
(def (enter-repo! c owner-name name)
  (unless (let (owner (user-by-name owner-name)) (and owner (repo-by-name owner name))) ; the path as it came, below "/api/v1/repos/owner/name"
    (let (names (rq-path (call-rq c))) (when (and (> (length names) 4) (string=? (list-ref names 2) "repos")) (sent-on! c owner-name name (string-concatenate (map (lambda (n) (string-append "/" (path-escape n))) (list-tail names 5))) #t))))
  (let* ((owner (or (user-by-name owner-name) (missing-as "GetUserByName" (string-append "user redirect does not exist [name: " owner-name "]")))) (repo (or (repo-by-name owner name) (missing))) (mode (mode-by c owner repo)))
    (when (not (at-least? mode 1)) (missing))             ; it says the same whether it isn't there or isn't theirs
    (set! (call-owner c) owner) (set! (call-repo c) repo) (set! (call-mode c) mode)))
;; someone's account may be hidden: from visitors, or from all but administrators
(def (sees-user? c u)
  (let ((me (call-user c)) (seen (or (hash-ref u 'visibility) 0)))
    (and (or (eqv? seen 0) (eq? (call-only c) 'all) (not (call-scope c)) (not (member "public-only" (call-scope c))))
         (or (site-admin? c) (and me (organization? u) (sees-owner? me u)) (and me (eqv? (hash-ref me 'id) (hash-ref u 'id))) (eqv? seen 0) (and (eqv? seen 1) me (not (on? (hash-ref me 'is_restricted))))))))

;;; Addresses. A pattern: "repos/:/:/branches/*", each ":" one name, "*" all the rest (one or more, as one text).

(def routes [])                             ; (method names scopes handler), the first that fits
(def (define-api! method pattern scopes handler) (set! routes (append routes [[method (string-split pattern #\/) scopes handler]])))
;; one that others would fit too
(def (define-api-before! method pattern scopes handler) (set! routes (cons [method (string-split pattern #\/) scopes handler] routes)))
;; one that would take what others are for: tried after all of them
(def last-routes [])
(def (define-api-last! method pattern scopes handler) (set! last-routes (append last-routes [[method (string-split pattern #\/) scopes handler]])))
;; an address below repos/:/: : the handler is given the call and the names after the repository's
(def (define-repo-api! pattern scopes unit handler last?: (last? #f))
  ((if last? define-api-last! define-api!) "GET" (if (string=? pattern "") "repos/:/:" (string-append "repos/:/:/" pattern)) scopes
    (lambda (c owner name . rest) (enter-repo! c owner name) (when unit (reader! c unit)) (apply handler c rest))))

;; the same for an address that changes something: somebody signed in, a token that reaches that far, a repository that isn't
;; archived (Forgejo doesn't ask that everywhere). The handler checks the rest, by call-mode and not by who the user is.
(def (define-repo-change! method pattern scopes unit handler)
  (define-api! method (string-append "repos/:/:/" pattern) scopes
    (lambda (c owner name . rest)
      (enter-repo! c owner name) (signed! c)
      (when (< (reach (call-only c) (call-owner c) (call-repo c)) 2) (stop 403 "This token may only read in this repository."))
      (let (u (call-user c)) (when (and (actions-user? u) (or (hash-get u 'task_reads_only) (not (eqv? (hash-get u 'task_repo_id) (hash-ref (call-repo c) 'id))))) (stop 403 "A job's token changes only its own repository, and nothing when it is a fork's."))) ; Forgejo lets a fork's open issues
      (when (eqv? 1 (hash-ref (call-repo c) 'status)) (stop 409 "This repository is still being made."))
      (when (on? (hash-ref (call-repo c) 'is_archived)) (stop 423 (string-append (hash-ref (call-repo c) 'owner_name) "/" (hash-ref (call-repo c) 'name) " is archived")))
      (when unit (reader! c unit))
      (when (quota-on?) (let (what (change-takes method pattern)) (when (and what (or (string-prefix? "issues/" pattern) (writes-somewhere? (call-mode c)))) (enough-room-at! (call-repo c) what))))
      (apply handler c rest))))
(def (writes-somewhere? mode) (ormap (lambda (unit) (>= (unit-mode mode unit) 2)) '(1 4 5)))
(def (or-full thunk)                        ; what is raised when there is no room
  (with-catch (lambda (e) (if (over-quota? e) (json 413 (vector "message" "quota exceeded" "user_id" (over-quota-id e) "username" (over-quota-name e))) (raise e))) thunk))

(def (fits pattern names)                   ; => what the marks stand for, or #f
  (let loop ((p pattern) (n names) (out []))
    (cond ((null? p) (and (null? n) (reverse out))) ((null? n) #f)
          ((string=? (car p) "*") (reverse (cons (joined n "/") out)))
          ((string=? (car p) ":") (and (not (string=? (car n) "")) (loop (cdr p) (cdr n) (cons (car n) out))))
          (else (and (string=? (car p) (car n)) (loop (cdr p) (cdr n) out))))))
(def (api rq names)
  (let* ((names (if (and (pair? names) (string=? (last names) "")) (reverse (cdr (reverse names))) names)) (method (if (equal? (rq-method rq) "HEAD") "GET" (rq-method rq)))
         (found (ormap (lambda (r) (let (m (fits (cadr r) names)) (and m (cons r m)))) (filter (lambda (r) (string=? (car r) method)) (append routes last-routes)))) (c (who-asks rq)))
    (check-account! c) (sudo! c)
    (cond
     ((not (andmap no-nul? (append names (map (lambda (p) (or (cdr p) "")) (rq-query rq))))) (api-error 404 "There is nothing by such a name."))
     (found (check-scopes! c (caddr (car found)))
            (let (a (or-full (lambda () (apply (cadddr (car found)) c (cdr found))))) (make-answer (answer-status a) (append (call-headers c) (answer-headers a)) (answer-body a))))
     (else (api-error 404 "There is nothing at this address of the API, or it is not ported yet.")))))

;; the same answers for the pages' own scripts, which ask at another address: names are those of the API, who asks is who has the session.
;; Only for what is read: a page of another site could send the cookie along
(def (api-for-page rq names)
  (let* ((c (make-call rq (rq-user rq) #f 'all #f #f #f 0 [])) (found (ormap (lambda (r) (let (m (fits (cadr r) names)) (and m (cons r m)))) (filter (lambda (r) (string=? (car r) "GET")) (append routes last-routes))))
         (a (with-catch (lambda (e) (if (answer? e) e (raise e))) (lambda () (apply (cadddr (car found)) c (cdr found))))))
    (make-answer (answer-status a) (append (call-headers c) (answer-headers a)) (answer-body a))))

;;; What a change is asked with: JSON. Names in any case, as Go reads them; null is the same as nothing.

;; fields: (name type [#t: needed]). type: text, number, yes, time, texts, numbers, map (names with texts, as pairs), any (a list of either), or a list of fields for
;; a list of such objects, or 'one and such a list for a single object. => a procedure: (given "name" [otherwise]), the value or, when it wasn't sent, #f or what is given
(def (body c fields limit: (limit 4194304))
  (let* ((rq (call-rq c)) (bytes (read-body rq limit)) (type (string-downcase (or (header rq "Content-Type") "")))
         (t (cond ((zero? (u8vector-length bytes)) (unless (or (string-prefix? "application/json" type) (string=? (rq-method rq) "DELETE")) (stop 422 "The request's Content-Type has to be application/json.")) (hash))
                  ((not (string-prefix? "application/json" type)) (stop 422 "The request's Content-Type has to be application/json."))
                  (else (with-catch (lambda (_) (stop 422 "This is not JSON.")) (lambda () (string->json (utf8->string bytes) (JSONReadOptions object-as-hash: #t))))))))
    (unless (hash-table? t) (stop 422 "This has to be a JSON object."))
    (body-fields t fields)))
(def (body-fields t fields)
  (let ((sent (make-hash-table-string)) (out (make-hash-table-string)))
    (hash-for-each (lambda (k v) (unless (void? v) (hash-put! sent (string-downcase (if (symbol? k) (symbol->string k) k)) v))) t)
    (for-each
     (lambda (f)
       (let* ((name (car f)) (needed? (pair? (cddr f))) (v (hash-get sent name)))
         (when (hash-key? sent name) (hash-put! out name (body-value name (cadr f) v)))
         (when (and needed? (member (hash-ref out name "") '("" 0))) (stop 422 (string-append "[" name "]: Required")))))
     fields)
    (lambda (name (otherwise #f)) (hash-ref out name otherwise))))
(def (body-value name type v)
  (def (whole? v) (and (integer? v) (exact? v) (< (abs v) 9223372036854775808)))
  (def (all? right?) (and (list? v) (andmap right? v)))
  (def (wrong words) (stop 422 (string-append "[" name "]: this has to be " words)))
  (case type
    ((text) (if (and (string? v) (no-nul? v)) v (wrong "a text"))) ((number) (if (whole? v) v (wrong "a whole number"))) ((yes) (if (boolean? v) v (wrong "true or false")))
    ((time) (or (and (string? v) (time-from v)) (wrong "a time like 2026-01-02T03:04:05Z")))
    ((map) (if (and (hash-table? v) (andmap (lambda (p) (and (string? (cdr p)) (no-nul? (cdr p)))) (hash->list v))) (map (lambda (p) (cons (if (symbol? (car p)) (symbol->string (car p)) (car p)) (cdr p))) (hash->list v)) (wrong "an object with texts")))
    ((texts) (if (all? (lambda (s) (and (string? s) (no-nul? s)))) v (wrong "a list of texts"))) ((numbers) (if (all? whole?) v (wrong "a list of whole numbers"))) ((any) (if (list? v) v (wrong "a list")))
    (else (if (eq? (car type) 'one) (if (hash-table? v) (body-fields v (cdr type)) (wrong "an object")) (if (all? hash-table?) (map (cut body-fields <> type) v) (wrong "a list of objects"))))))
(def never-at -62135596800)                 ; Go's empty time, 0001-01-01T00:00:00Z
(def (end-of-that-day at)                   ; at: a time as sent. => its day's last second there; the empty time: 0
  (if (= (car at) never-at) 0 (let (there (+ (car at) (cdr at))) (- (+ there 86399) (modulo there 86400) (cdr at)))))

;;; What a list is asked for

(def (asked c name) (query (call-rq c) name))
(def (asked-number c name) (let (s (asked c name)) (if (rx-find "^[0-9]{1,15}$" s) (string->number s) 0)))
(def (said-yes? s) (and (member (string-downcase s) '("1" "t" "true" "on" "yes")) #t))
(def (asked? c name default) (let (s (asked c name)) (if (string=? s "") default (said-yes? s))))
(def (page-size c)                        ; the search over all repositories has the pages' size
  (let (n (asked-number c "limit")) (if (zero? n) (string->number (if (using (req (rq-raw (call-rq c)) : Request) (string-suffix? "/repos/issues/search" req.url.path)) (setting "ui.ISSUE_PAGING_NUM" "20") (setting "api.DEFAULT_PAGING_NUM" "30"))) (min n (string->number (setting "api.MAX_RESPONSE_ITEMS" "50"))))))
(def (page-at c) (max 1 (asked-number c "page")))
(def (whole-number s) (if (rx-find "^[0-9]{1,15}$" s) (string->number s) 0))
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
      (let (at (time-from s))
        (if at (car at) (stop 422 (string-append "This is not a time like 2026-01-02T03:04:05Z: " name)))))))
;; => (seconds . seconds of its zone east of UTC), or #f
(def (time-from s)
  (let (m (rx-find "^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})(?:\\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$" s))
    (and m (let* ((n (lambda (i) (string->number (list-ref m i)))) (y (n 1)) (mo (n 2)) (zone (list-ref m 7)) (part (lambda (from) (string->number (substring zone from (+ from 2)))))
                  (east (if (string=? zone "Z") 0 (* (if (char=? (string-ref zone 0) #\-) -1 1) (+ (* 3600 (part 1)) (* 60 (part 4)))))))
             (and (<= 1 mo 12) (<= 1 (n 3) (month-days y mo)) (<= (n 4) 23) (<= (n 5) 59) (<= (n 6) 59) (< (abs east) 86400)
                  (cons (- (+ (* 86400 (days-to y mo (n 3))) (* 3600 (n 4)) (* 60 (n 5)) (n 6)) east) east))))))
(def (month-days y m) (if (= m 12) 31 (- (days-to y (+ m 1) 1) (days-to y m 1))))
(def (days-to y m d)                        ; since 1970-01-01
  (let* ((y (if (<= m 2) (- y 1) y)) (era (quotient y 400)) (of-era (- y (* era 400))) (of-year (+ (quotient (+ (* 153 (+ m (if (> m 2) -3 9))) 2) 5) (- d 1))) (day (+ (* of-era 365) (quotient of-era 4) (- (quotient of-era 100)) of-year)))
    (+ (* era 146097) day -719468)))
