;;; web.ss: a request, its session, and a page as an answer.
(import "../text/lists" :std/error :std/io :std/net/http/server :std/net/uri :std/net/address :std/string/misc :std/encoding/hex :std/encoding/base64 :std/encoding/json (only-in :std/crypto/random random-bytes) (only-in :std/crypto/digest sha256)
        "../template/value" "../template/render" "settings" "locale" "helpers" "db" "model" "password" "multipart")
(export #t)

(defstruct rq (raw method path query headers session user data page-data cookies) final: #t)
(defstruct answer (status headers body) final: #t)   ; body: bytes, or a procedure given the raw request and response

(defstatus-code (429 "Too Many Requests"))
(defstatus-code (422 "Unprocessable Entity"))
(defstatus-code (423 "Locked"))
(def (header rq name) (let (h (find (lambda (h) (string-ci=? (car h) name)) (rq-headers rq))) (and h (cdr h))))
(def (string-ci=? a b) (and (= (string-length a) (string-length b)) (string=? (string-downcase a) (string-downcase b))))
(def (cookie rq name)
  (let (h (header rq "Cookie"))
    (and h (ormap (lambda (part) (let* ((part (string-trim part)) (i (string-index part #\=))) (and i (string=? (substring part 0 i) name) (substring part (+ i 1) (string-length part))))) (string-split h #\;)))))
(def (no-nul? s) (not (string-index s #\nul)))   ; neither the database nor git takes one in a text
(def (no-nul-in? v)                         ; nor anywhere in a list, a pair or a table
  (cond ((string? v) (no-nul? v)) ((pair? v) (and (no-nul-in? (car v)) (no-nul-in? (cdr v)))) ((hash-table? v) (no-nul-in? (hash->list v))) (else #t)))
(def (query rq name) (let (p (assoc name (rq-query rq))) (if p (or (cdr p) "") "")))
(def (decoded-query q) (if q (with-catch (lambda (_) []) (lambda () (form-url-decode q))) []))

(def (read-body rq limit)
  (using (req (rq-raw rq) : Request)
    (let loop ((chunks []) (size 0) (chunk (make-u8vector 65536)))
      (let (n (req.body.read chunk 0 65536 0))
        (cond ((zero? n) (u8vector-concatenate (reverse chunks)))
              ((> (+ size n) limit) (raise (plain 413 "The request is too large.\n")))
              (else (loop (cons (subu8vector chunk 0 n) chunks) (+ size n) chunk)))))))
;; the fields of a form, however it was sent: name=value&…, in parts, or a JSON object. Files are left out, but for a picture
;; (a file called `avatar`): that is bytes.
;; What can't be read is answered with 400 (raised: main.ss gives a raised answer as it is).
(def (form rq)
  (let (body (read-body rq 4194304)) (with-catch (lambda (e) (raise (if (answer? e) e (plain 400 "This form can't be read.\n")))) (lambda () (let (f (form-of (or (header rq "Content-Type") "") body)) (if (no-nul-in? f) f (error "a form with a NUL")))))))
(def (form-of type body)
  (let (boundary (multipart-boundary type))
    (when (and (not boundary) (string-prefix? "multipart/" (string-downcase type))) (error "a form in parts without its boundary"))
    (cond (boundary (map (lambda (p) (cons (part-name p) (if (part-file-name p) (part-body p) (utf8->string (part-body p))))) (filter (lambda (p) (or (not (part-file-name p)) (equal? (part-name p) "avatar"))) (multipart-parts body boundary))))
          ((string-prefix? "application/json" (string-downcase type))
           (let (t (string->json (utf8->string body) (JSONReadOptions object-as-hash: #t))) (if (hash-table? t) (map (lambda (p) (cons (if (symbol? (car p)) (symbol->string (car p)) (car p)) (cond ((void? (cdr p)) "") ((or (hash-table? (cdr p)) (and (list? (cdr p)) (andmap hash-table? (cdr p))) (and (vector? (cdr p)) (andmap hash-table? (vector->list (cdr p))))) (cdr p)) (else (go-text (cdr p)))))) (hash->list t)) [])))
          (else (decoded-query (utf8->string body))))))
(def (form-value form name) (let (p (assoc name form)) (if p (or (cdr p) "") "")))

;;; An answer written as it is made. write is given what takes its bytes: (take buffer how-many). The status is sent by then, so when
;;; write fails the connection is cut without the last chunk: nobody may take a piece for the whole. It goes out in chunks, so it can't say how
;;; long it is as well; and whoever asks with HEAD gets nothing behind the headers, or it would be taken for the next answer.
(def (stream! rq (res : ResponseHandler) headers write (status 200))
  (let (headers (filter (lambda (h) (not (string-ci=? (car h) "Content-Length"))) headers))
    (if (equal? (using (req (rq-raw rq) : Request) req.method) "HEAD") (res.write! (status-code->status status) headers (u8vector))
      (using (writer (res.begin! (status-code->status status) headers) : BufferedWriter)
        (with-catch
         (lambda (e)
           (log-line "broken off: " (rq-method rq) " /" (string-join (rq-path rq) "/") ": " (call-with-output-string (cut display-exception e <>)))
           (using (connection (res.proxy!) : RequestContext) (connection.sock.close)))
         (lambda () (write (lambda (b n) (writer.write b 0 n))) (writer.close)))))))

;;; Sessions: in memory, and in a file when app.ini names any [session] PROVIDER but memory, so that a new start signs nobody out. Kept by the
;;; token's hash => (user id, when it was last used . a mark of their password): who reads the file can't sign in with it, and a new password,
;;; however it was set, ends the sessions that knew the old one

(def sessions (make-hash-table-string))
(def session-lock (make-mutex 'sessions))
(def (kept-as token) (hex-encode (sha256 (string->utf8 token))))
;; also when a new one is asked for: the sessions of before end then
(def (password-mark u) (substring (kept-as (string-append (text (hash-ref u 'passwd)) "|" (text (hash-ref u 'salt)) (if (on? (hash-ref u 'must_change_password)) "|must" ""))) 0 16))
(def session-file #f)                       ; where they are kept, or #f
(def sessions-changed? #f)
(def (write-sessions!) (when session-file (with-catch (lambda (e) (log-line "error: sessions can't be kept: " (call-with-output-string (cut display-exception e <>)))) (lambda () (set! sessions-changed? #f) (write-settings! session-file (string-concatenate (map (lambda (p) (string-append (car p) " " (number->string (cadr p)) " " (number->string (caddr p)) " " (cdddr p) "\n")) (hash->list sessions))))))))
(def (keep-sessions!)                       ; at the start: those of before, and from then on every quarter of a minute what is new
  (unless (string=? (string-downcase (setting "session.PROVIDER" "memory")) "memory")
    (let (folder (setting "session.PROVIDER_CONFIG" (string-append (data-path) "/sessions")))
      (set! session-file (string-append (if (string-prefix? "/" folder) folder (string-append (work-path) "/data/sessions")) "/forgerbil"))
      (with-catch (lambda (e) (log-line "warning: sessions end with this server: " (call-with-output-string (cut display-exception e <>))) (set! session-file #f))
        (lambda ()
          (create-directory* (path-directory session-file))
          (when (file-exists? session-file)
            (for-each (lambda (l) (let (p (string-split l #\space)) (when (and (= (length p) 4) (string->number (cadr p)) (string->number (caddr p))) (hash-put! sessions (car p) (cons* (string->number (cadr p)) (string->number (caddr p)) (cadddr p)))))) (string-split (read-text session-file) #\newline)))
          (spawn (lambda () (let loop ((n 1)) (thread-sleep! 15) (when (or sessions-changed? (zero? (modulo n 20))) (with-lock session-lock write-sessions!)) (loop (+ n 1))))))))))
(def (session-life) (string->number (setting "session.SESSION_LIFE_TIME" "86400")))
;; => (values user why): why they may not go on as themselves yet, or #f: closed (to be activated, or shut out by an administrator), password (a new one has to be chosen),
;; factor (app.ini asks them for a second one, and they have none)
(def (session-holder token)
  (let* ((name (and token (kept-as token)))
         (s (and name (with-lock session-lock
                        (lambda ()
                          (let (s (hash-get sessions name))
                            (cond ((not s) #f) ((> (- (current-seconds) (cadr s)) (session-life)) (hash-remove! sessions name) #f)
                                  (else (hash-put! sessions name (cons* (car s) (current-seconds) (cddr s))) s))))))))
    (let* ((u (and s (user-by-id (car s)))) (u (and u (if (string=? (cddr s) (password-mark u)) u (begin (end-session! token) #f)))))
      (values u (cond ((not u) #f) ((or (not (on? (hash-ref u 'is_active))) (on? (hash-ref u 'prohibit_login))) 'closed) ((on? (hash-ref u 'must_change_password)) 'password) ((lacks-second-factor? u) 'factor) (else #f))))))
(def (session-there? token id) (and token (with-lock session-lock (lambda () (let (s (hash-get sessions (kept-as token))) (and s (eqv? (car s) id)))))))
(def (new-token) (hex-encode (random-bytes 16)))
(def (new-session! id)
  (let ((token (new-token)) (mark (let (u (user-by-id id)) (if u (password-mark u) ""))))
    (with-lock session-lock
      (lambda ()
        (hash-for-each (lambda (t s) (when (> (- (current-seconds) (cadr s)) (session-life)) (hash-remove! sessions t))) (hash-copy sessions))
        (hash-put! sessions (kept-as token) (cons* id (current-seconds) mark)) (set! sessions-changed? #t)))
    token))
(def (end-session! token) (when token (with-lock session-lock (lambda () (let (name (kept-as token)) (when (hash-key? sessions name) (hash-remove! sessions name) (write-sessions!))) (hash-remove! notes token)))))
;; what is remembered for a quarter of an hour with a session's name, on the server only: a question a security key has to answer, a secret
;; that isn't confirmed yet, or, for a name that isn't a session, who gave the right password and still owes the second factor
(def notes (make-hash-table-string))        ; token => ((what since . value) …)
(def (fresh l) (filter (lambda (n) (< (- (current-seconds) (cadr n)) 900)) l))
(def (keep-for! token what value)
  (with-lock session-lock
    (lambda ()
      (hash-for-each (lambda (t l) (when (null? (fresh l)) (hash-remove! notes t))) (hash-copy notes))
      (hash-put! notes token (cons (cons* what (current-seconds) value) (filter (lambda (n) (not (eq? (car n) what))) (fresh (hash-ref notes token []))))))))
(def (kept-for token what) (and token (with-lock session-lock (lambda () (let (n (assq what (fresh (hash-ref notes token [])))) (and n (cddr n)))))))
(def (take-kept! token what)                ; it counts once
  (and token (with-lock session-lock (lambda () (let* ((l (fresh (hash-ref notes token []))) (n (assq what l))) (when n (hash-put! notes token (filter (lambda (x) (not (eq? x n))) l))) (and n (cddr n)))))))
;; every session of someone's, but not this one, which goes on under a new password too
(def (end-other-sessions! id token)
  (let* ((mine (and token (kept-as token))) (u (user-by-id id)) (mark (and u (password-mark u))))
   (with-lock session-lock (lambda () (let (s (and mine (hash-get sessions mine))) (when (and s mark (eqv? (car s) id)) (hash-put! sessions mine (cons* id (cadr s) mark)))) (begin (for-each (lambda (p) (when (and (eqv? (cadr p) id) (not (equal? (car p) mine))) (hash-remove! sessions (car p)))) (hash->list sessions)) (write-sessions!))))))
(def (session-cookie) (setting "session.COOKIE_NAME" "session"))
(def (set-cookie! rq name value age)
  (set! (rq-cookies rq)
    (cons (cons "Set-Cookie" (string-append name "=" value "; Path=/" (if age (string-append "; Max-Age=" (number->string age)) "") "; HttpOnly" (if (https?) "; Secure" "") "; SameSite=" (let (s (string-downcase (setting "session.SAME_SITE" "lax"))) (cond ((string=? s "strict") "Strict") ((string=? s "none") "None") (else "Lax"))))) (rq-cookies rq))))

;; Checking a password takes 0.2 s, on purpose, and stops the whole server meanwhile. git and the API send it with every request:
;; a right one is known again for five minutes, by a hash with a key of this process and the user's stored hash (so a new password ends it).
(def good-key (random-bytes 32))
(def good-ones (make-hash-table-string))    ; hash => when it was checked
(def good-lock (make-mutex 'passwords))
;; hashing stops all other threads anyway, so one after the other: of many with the same password at once only the first has it hashed
(def hash-lock (make-mutex 'hashing))
(def (right-password? password u)
  (let* ((key (hex-encode (sha256 (u8vector-append good-key (string->utf8 (string-append (hash-ref u 'passwd_hash_algo) "\n" (hash-ref u 'passwd) "\n" (hash-ref u 'salt) "\n" password))))))
         (known? (lambda () (with-lock good-lock (lambda () (let (at (hash-get good-ones key)) (and at (< (- (current-seconds) at) 300))))))))
    (or (known?)
        (with-lock hash-lock
          (lambda ()
            (or (known?)
                (and (password-matches? password (hash-ref u 'passwd_hash_algo) (hash-ref u 'passwd) (hash-ref u 'salt))
                     (with-lock good-lock
                       (lambda ()
                         (let (now (current-seconds))
                           (for-each (lambda (p) (when (>= (- now (cdr p)) 300) (hash-remove! good-ones (car p)))) (hash->list good-ones))
                           (when (< (hash-length good-ones) 1000) (hash-put! good-ones key now)) #t))))))))))

;; app.ini's algorithm: it is kept with each password, so Forgejo reads it either way. bcrypt takes no more than 72 bytes: then the usual one
(def (new-algorithm (s "")) (let (a (known-algorithm (setting "security.PASSWORD_HASH_ALGO" "pbkdf2_hi"))) (if (and (string-prefix? "bcrypt" a) (> (u8vector-length (string->utf8 s)) 72)) (known-algorithm "pbkdf2_hi") a)))
;; a password kept in an older way than app.ini's is kept anew once it is known to be right (services/auth/source/db)
(def (renew-password! u password)
  (let (algorithm (new-algorithm password))
    (unless (and (equal? (hash-ref u 'passwd_hash_algo) algorithm) (fresh-salt? (hash-ref u 'salt)))
      (let* ((salt (hex-encode (random-bytes 16))) (hash (password-hash password algorithm salt)))
        (when hash
          (run! "UPDATE user SET passwd = ?, passwd_hash_algo = ?, salt = ? WHERE id = ? AND passwd = ?" hash algorithm salt (hash-ref u 'id) (hash-ref u 'passwd))
          (hash-put! u 'passwd hash) (hash-put! u 'passwd_hash_algo algorithm) (hash-put! u 'salt salt))))))

;; a name and a password, or #f. Whether there is a second factor to ask for is the caller's to see to. any?: also who isn't active or may not sign in, for the page that tells them so
(def elsewhere (lambda (u name password) #f)) ; sources.ss: LDAP and mail servers that know passwords this database doesn't
(def (keep-elsewhere! f) (set! elsewhere f))
(def not-asked-here? (lambda (u) #f))       ; does their source say that a second factor here isn't asked for?
(def (keep-not-asked! f) (set! not-asked-here? f))
(def (local-password? u) (or (memv (hash-ref u 'login_type) '(0 1 #f)) (and (eqv? (hash-ref u 'login_type) 6) (not (equal? (hash-ref u 'passwd) "")) (value "SELECT id FROM login_source WHERE id = ? AND is_active = 1" (hash-ref u 'login_source)))))
(def (checked-user name password (any? #f))
  (let* ((u (if (string-index name #\@) (row "SELECT u.* FROM user u JOIN email_address e ON e.uid = u.id WHERE e.lower_email = ? AND e.is_activated = 1" (string-downcase name)) (user-by-name name))))
    (cond
     ((string=? password "") #f)
     ((and u (not (eqv? (hash-ref u 'type) 0))) (password-matches? password "pbkdf2$320000$50" "" "00000000") #f)
     ((or (not u) (not (local-password? u)))
      (let (found (or (elsewhere u name password) (begin (password-matches? password "pbkdf2$320000$50" "" "00000000") #f))) (and found (or any? (may-come? found)) found)))
     ((not (right-password? password u)) #f)
     ((and (not any?) (not (may-come? u))) #f)
     (else (renew-password! u password) u))))
(def (may-come? u) (and (on? (hash-ref u 'is_active)) (not (on? (hash-ref u 'prohibit_login)))))
(def (needs-second-factor? u)              ; app.ini says so
  (let (needed (setting "security.GLOBAL_TWO_FACTOR_REQUIREMENT" "none")) (or (string=? needed "all") (and (string=? needed "admin") (or (on? (hash-ref u 'is_admin)) (hash-get u 'administrator))))))
(def (lacks-second-factor? u) (and (not (actions-user? u)) (needs-second-factor? u) (not (second-factor? u))))
(def (has-codes? u) (and (value "SELECT id FROM two_factor WHERE uid = ?" (hash-ref u 'id)) #t))
(def (has-security-key? u) (and (value "SELECT id FROM webauthn_credential WHERE user_id = ? LIMIT 1" (hash-ref u 'id)) #t))
(def (second-factor? u) (or (has-codes? u) (has-security-key? u)))

;; so many wrong passwords from one name in ten minutes, and it has to wait
(def tries (make-hash-table-string)) (def tries-lock (make-mutex 'tries)) (def tries-swept 0) ; a name's hash => (how many are being looked at . when the wrong ones were)
(def (still-counts l) (filter (lambda (at) (< (- (current-seconds) at) 600)) l))
(def (sweep-tries!)
  (when (> (- (current-seconds) tries-swept) 60)
    (set! tries-swept (current-seconds))
    (for-each (lambda (p) (when (and (= (cadr p) 0) (null? (still-counts (cddr p)))) (hash-remove! tries (car p)))) (hash->list tries))))
;; what check says of somebody's password or code: #f is a wrong one. => that, or `many`: it wasn't asked, there were too many wrong ones.
;; No more are looked at together than may still be wrong, so many at once get no further than one after the other
(def (tried name check)
  (let* ((key (hex-encode (sha256 (string->utf8 (string-downcase name))))) (until (+ (current-seconds) 30))
         (change! (lambda (f) (with-lock tries-lock (lambda () (sweep-tries!) (let* ((e (hash-ref tries key '(0))) (e (cons (car e) (still-counts (cdr e))))) (f e (lambda (e) (if (equal? e '(0)) (hash-remove! tries key) (hash-put! tries key e))))))))))
    (let loop ()
      (case (change! (lambda (e keep!) (cond ((>= (length (cdr e)) 10) 'many) ((>= (+ (car e) (length (cdr e))) 10) 'wait) (else (keep! (cons (+ (car e) 1) (cdr e))) 'go))))
        ((many) 'many) ((wait) (if (> (current-seconds) until) 'many (begin (thread-sleep! .05) (loop))))
        (else (let (right #f)
                (unwind-protect (begin (set! right (check)) right)
                  (change! (lambda (e keep!) (keep! (cons (- (car e) 1) (if right (cdr e) (cons (current-seconds) (cdr e))))))))))))))
(def (code-tries u) (string-append "\ncode " (hash-ref u 'name))) ; wrong codes are counted by themselves: no name has a newline

(def (registration-open?) (not (or (setting-on? "service.DISABLE_REGISTRATION" #f) (setting-on? "service.ALLOW_ONLY_EXTERNAL_REGISTRATION" #f))))

;;; Pages

(def (put! rq . pairs) (let loop ((p pairs)) (unless (null? p) (hash-put! (rq-data rq) (car p) (cadr p)) (loop (cddr p)))))

(def (current-url rq) (using (req (rq-raw rq) : Request) (string-append (if (string=? (link rq) "") "/" (link rq)) (if req.url.query (string-append "?" req.url.query) ""))))
(def (unit-off? unit) (and (memv unit ((vector-ref switched-off 0))) #t))
(def (prepare! rq)
  (let*-values (((u) (rq-user rq)) ((forms lacking dates) (times-said)) ((page) (go-map 'PLURAL_RULE_LANG (plural-rule) 'PLURAL_RULE_FALLBACK (usual-rule) 'PLURALSTRINGS_FALLBACK lacking 'PLURALSTRINGS_LANG forms 'DATETIMESTRINGS dates)))
    (set! (rq-page-data rq) page)
    (put! rq 'IsLandingPageOrganizations (equal? (setting "server.LANDING_PAGE" "") "organizations") 'ShowRegistrationButton (setting-on? "service.SHOW_REGISTRATION_BUTTON" (registration-open?)) 'ShowMilestonesDashboardPage (setting-on? "service.SHOW_MILESTONES_DASHBOARD_PAGE" #t)
      'ShowFooterVersion (setting-on? "other.SHOW_FOOTER_VERSION" #t) 'DisableDownloadSourceArchives (setting-on? "repository.DISABLE_DOWNLOAD_SOURCE_ARCHIVES" #f) 'EnableSwagger (setting-on? "api.ENABLE_SWAGGER" #t) 'EnableOpenIDSignIn #f 'RunModeIsProd #t
      'PageStartTime (milliseconds) 'Context (new-object 'Context) 'CurrentURL (current-url rq) 'Link (link rq) 'PageData page 'DisableMigrations (setting-on? "repository.DISABLE_MIGRATIONS" #f) 'DisableStars (setting-on? "repository.DISABLE_STARS" #f) 'DisableForks (setting-on? "repository.DISABLE_FORKS" #f) 'EnableActions (setting-on? "actions.ENABLED" #t) 'EnableFederation #f
      'UnitWikiGlobalDisabled (unit-off? 5) 'UnitIssuesGlobalDisabled (unit-off? 2) 'UnitPullsGlobalDisabled (unit-off? 3) 'UnitProjectsGlobalDisabled (unit-off? 8) 'UnitActionsGlobalDisabled (unit-off? 10) 'AllLangs (all-languages)
      'IsSigned (and u #t) 'SignedUserID (if u (hash-ref u 'id) 0) 'IsAdmin (and u (on? (hash-ref u 'is_admin)))
      'NotificationUnreadCount (make-func (lambda () (if u (value "SELECT count(*) FROM notification WHERE user_id = ? AND status = 1" (hash-ref u 'id)) 0))))
    (when u (put! rq 'SignedUser (user-object u)))))
(def (link rq) (let (p (using (req (rq-raw rq) : Request) req.url.path)) (if (string-suffix? "/" p) (substring p 0 (- (string-length p) 1)) p)))

(def show-missing? (getenv "FORGERBIL_MISSING" #f))
(def log-lock (make-mutex 'log))
;; what is told may come from anybody: nothing in it moves a terminal's cursor, and a line of theirs is set in, so that it passes for none of ours
(def (log-line . parts)
  (let* ((s (call-with-output-string (lambda (out) (for-each (cut display <> out) parts))))
         (line (call-with-output-string (lambda (out) (string-for-each (lambda (c) (let (n (char->integer c)) (cond ((eqv? c #\newline) (display "\n  " out)) ((or (fx< n 32) (fx<= 127 n 159)) (display (if (eqv? c #\tab) " " "?") out)) (else (write-char c out))))) s) (newline out)))))
    (with-lock log-lock (lambda () (display line) (force-output)))))

(def flash-kinds '(("error" . ErrorMsg) ("success" . SuccessMsg) ("info" . InfoMsg) ("warning" . WarningMsg)))
(def (flash . kinds+messages)               ; 'ErrorMsg "…" …
  (let (o (new-object 'Flash 'ErrorMsg "" 'SuccessMsg "" 'InfoMsg "" 'WarningMsg "")) (let loop ((l kinds+messages)) (when (pair? l) (hash-put! (object-fields o) (car l) (cadr l)) (loop (cddr l)))) o))
;; notes for the next page someone sees, in a cookie; the page cleans them (SanitizeHTML). kind: "error", "success", "info" or "warning"
(def (flash! rq . kinds+messages)
  (set-cookie! rq "flash" (let loop ((l kinds+messages) (out [])) (if (pair? l) (loop (cddr l) (cons (string-append (car l) "=" (query-escape (cadr l))) out)) (joined (reverse out) "&"))) #f))
(def (take-flash! rq)
  (let (s (cookie rq "flash"))
    (when (and s (not (string=? s "")))
      (set-cookie! rq "flash" "" 0)
      (unless (hash-get (rq-data rq) 'Flash)
        (let (l (filter-map (lambda (p) (let (kind (assoc (car p) flash-kinds)) (and kind [(cdr kind) (or (cdr p) "")]))) (decoded-query s))) (when (pair? l) (put! rq 'Flash (apply flash (append-all l)))))))))
;; the clock that somebody has running on an issue, for the top of every page
(def (running-clock u)
  (let (w (row "SELECT s.created_unix, issue.\"index\" AS n, issue.is_pull, r.owner_name, r.name FROM stopwatch s JOIN issue ON issue.id = s.issue_id JOIN repository r ON r.id = issue.repo_id WHERE s.user_id = ? LIMIT 1" (hash-ref u 'id)))
    (and w (let ((path (string-append "/" (path-escape (hash-ref w 'owner_name)) "/" (path-escape (hash-ref w 'name)))) (n (hash-ref w 'n)))
             (new-object 'StopwatchTmplInfo 'IssueLink (string-append path (if (on? (hash-ref w 'is_pull)) "/pulls/" "/issues/") (number->string n)) 'RepoSlug (string-append (hash-ref w 'owner_name) "/" (hash-ref w 'name)) 'IssueIndex n
               'Seconds (+ 1 (max 0 (- (current-seconds) (hash-ref w 'created_unix)))))))))
(def (page rq status name)
  (take-flash! rq)
  (when (rq-user rq) (let (clock (running-clock (rq-user rq))) (when clock (put! rq 'ActiveStopwatch clock))))
  (let ((missing (make-hash-table)) (start (milliseconds)))
    (put! rq 'TemplateLoadTimes (make-func (lambda () (since start))))
    (let (bytes (parameterize ((current-missing (if show-missing? (lambda (type name) (hash-put! missing (cons type name) #t)) void)))
                 (render-bytes templates name (rq-data rq) (new-object 'TemplateContext 'Locale (locale) 'AvatarUtils avatar-utils 'Data (rq-data rq)))))
      (when show-missing? (hash-for-each (lambda (k _) (log-line "missing: " name " " (or (car k) "") "." (cdr k))) missing))
      (make-answer status '(("Content-Type" . "text/html; charset=utf-8") ("Cache-Control" . "max-age=0, private, must-revalidate") ("X-Frame-Options" . "SAMEORIGIN")) bytes))))
(def (plain status text) (make-answer status '(("Content-Type" . "text/plain;charset=utf-8") ("X-Content-Type-Options" . "nosniff")) (string->utf8 text)))
(def (redirect to) (if (or (string-prefix? "//" to) (string-prefix? "/\\" to)) (plain 404 "Not found.\n") (redirect-to to))) ; a browser takes those for another site
(def (redirect-to to) (make-answer 303 (list (cons "Location" to) '("Cache-Control" . "max-age=0, private, must-revalidate") '("X-Frame-Options" . "SAMEORIGIN")) (u8vector)))
(def (not-found rq)
  (if (text-at (or (header rq "Accept") "") "text/html")
    (begin (put! rq 'IsRepo (and (hash-get (rq-data rq) 'Repository) #t) 'Title (tr-text "error.not_found.title")) (page rq 404 "status/404"))
    (plain 404 "Not found.\n")))

;; only to a path of this site: "/x", never "//x" or "/\x"
(def (own-path? s) (and (> (string-length s) 0) (char=? (string-ref s 0) #\/) (not (and (> (string-length s) 1) (memv (string-ref s 1) '(#\/ #\\)))) (andmap (lambda (c) (char>? c #\space)) (string->list s)))) ; browsers leave out tabs: "/<tab>/evil" is another site

;; a form sent from another site (Forgejo looks at the same headers)
(def (from-elsewhere? rq)
  (and (not (member (rq-method rq) '("GET" "HEAD" "OPTIONS")))
       (let ((site (header rq "Sec-Fetch-Site")) (origin (header rq "Origin")))
         (cond (site (not (member site '("same-origin" "none"))))
               (origin (not (let (host (header rq "Host")) (or (equal? origin (string-append "http://" (or host ""))) (equal? origin (string-append "https://" (or host "")))))))
               (else #f)))))
