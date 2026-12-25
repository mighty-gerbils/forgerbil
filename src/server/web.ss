;;; web.ss: a request, its session, and a page as an answer.
(import :std/error :std/io :std/net/http/server :std/net/uri :std/net/address :std/string/misc :std/encoding/hex :std/encoding/base64 :std/encoding/json (only-in :std/crypto/random random-bytes) (only-in :std/crypto/digest sha256)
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
    (let loop ((chunks []) (size 0))
      (let* ((chunk (make-u8vector 65536)) (n (req.body.read chunk 0 65536 0)))
        (cond ((zero? n) (apply u8vector-append (reverse chunks)))
              ((> (+ size n) limit) (raise (plain 413 "The request is too large.\n")))
              (else (loop (cons (subu8vector chunk 0 n) chunks) (+ size n))))))))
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
;;; write fails the connection is cut without the last chunk: nobody may take a piece for the whole.
(def (stream! rq (res : ResponseHandler) headers write (status 200))
  (using (writer (res.begin! (status-code->status status) headers) : BufferedWriter)
    (with-catch
     (lambda (e)
       (log-line "broken off: " (rq-method rq) " /" (string-join (rq-path rq) "/") ": " (call-with-output-string (cut display-exception e <>)))
       (using (connection (res.proxy!) : RequestContext) (connection.sock.close)))
     (lambda () (write (lambda (b n) (writer.write b 0 n))) (writer.close)))))

;;; Sessions: in memory, as Forgejo's default. token => (user id . when it was last used)

(def sessions (make-hash-table-string))
(def session-lock (make-mutex 'sessions))
(def (session-life) (string->number (setting "session.SESSION_LIFE_TIME" "86400")))
;; => (values user why): why they may not go on as themselves yet, or #f: closed (to be activated, or shut out by an administrator), password (a new one has to be chosen),
;; factor (app.ini asks them for a second one, and they have none)
(def (session-holder token)
  (let (id (and token (with-lock session-lock
                        (lambda ()
                          (let (s (hash-get sessions token))
                            (cond ((not s) #f) ((> (- (current-seconds) (cdr s)) (session-life)) (hash-remove! sessions token) #f)
                                  (else (hash-put! sessions token (cons (car s) (current-seconds))) (car s))))))))
    (let (u (and id (user-by-id id)))
      (values u (cond ((not u) #f) ((or (not (on? (hash-ref u 'is_active))) (on? (hash-ref u 'prohibit_login))) 'closed) ((on? (hash-ref u 'must_change_password)) 'password) ((lacks-second-factor? u) 'factor) (else #f))))))
(def (new-token) (hex-encode (random-bytes 16)))
(def (new-session! id)
  (let (token (new-token))
    (with-lock session-lock
      (lambda ()
        (hash-for-each (lambda (t s) (when (> (- (current-seconds) (cdr s)) (session-life)) (hash-remove! sessions t))) (hash-copy sessions))
        (hash-put! sessions token (cons id (current-seconds)))))
    token))
(def (end-session! token) (when token (with-lock session-lock (lambda () (hash-remove! sessions token) (hash-remove! notes token)))))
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
;; every session of someone's, but not this one
(def (end-other-sessions! id token)
  (with-lock session-lock (lambda () (for-each (lambda (p) (when (and (eqv? (cadr p) id) (not (equal? (car p) token))) (hash-remove! sessions (car p)))) (hash->list sessions)))))
(def (session-cookie) (setting "session.COOKIE_NAME" "session"))
(def (set-cookie! rq name value age)
  (set! (rq-cookies rq)
    (cons (cons "Set-Cookie" (string-append name "=" value "; Path=/" (if age (string-append "; Max-Age=" (number->string age)) "") "; HttpOnly" (if (https?) "; Secure" "") "; SameSite=Lax")) (rq-cookies rq))))

;; Checking a password takes 0.2 s, on purpose, and stops the whole server meanwhile. git and the API send it with every request:
;; a right one is known again for five minutes, by a hash with a key of this process and the user's stored hash (so a new password ends it).
(def good-key (random-bytes 32))
(def good-ones (make-hash-table-string))    ; hash => when it was checked
(def good-lock (make-mutex 'passwords))
(def (right-password? password u)
  (let ((key (hex-encode (sha256 (u8vector-append good-key (string->utf8 (string-append (hash-ref u 'passwd_hash_algo) "\n" (hash-ref u 'passwd) "\n" (hash-ref u 'salt) "\n" password)))))) (now (current-seconds)))
    (or (with-lock good-lock (lambda () (let (at (hash-get good-ones key)) (and at (< (- now at) 300)))))
        (and (password-matches? password (hash-ref u 'passwd_hash_algo) (hash-ref u 'passwd) (hash-ref u 'salt))
             (with-lock good-lock
               (lambda ()
                 (for-each (lambda (p) (when (>= (- now (cdr p)) 300) (hash-remove! good-ones (car p)))) (hash->list good-ones))
                 (when (< (hash-length good-ones) 1000) (hash-put! good-ones key now)) #t))))))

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
     (else u))))
(def (may-come? u) (and (on? (hash-ref u 'is_active)) (not (on? (hash-ref u 'prohibit_login)))))
(def (needs-second-factor? u)              ; app.ini says so
  (let (needed (setting "security.GLOBAL_TWO_FACTOR_REQUIREMENT" "none")) (or (string=? needed "all") (and (string=? needed "admin") (on? (hash-ref u 'is_admin))))))
(def (lacks-second-factor? u) (and (not (actions-user? u)) (needs-second-factor? u) (not (second-factor? u))))
(def (has-codes? u) (and (value "SELECT id FROM two_factor WHERE uid = ?" (hash-ref u 'id)) #t))
(def (has-security-key? u) (and (value "SELECT id FROM webauthn_credential WHERE user_id = ? LIMIT 1" (hash-ref u 'id)) #t))
(def (second-factor? u) (or (has-codes? u) (has-security-key? u)))

;; so many wrong passwords from one name in ten minutes, and it has to wait
(def tries (make-hash-table-string))
(def (too-many-tries? name)
  (let (t (filter (lambda (at) (< (- (current-seconds) at) 600)) (hash-ref tries (string-downcase name) []))) (hash-put! tries (string-downcase name) t) (>= (length t) 10)))
(def (code-tries u) (string-append "\ncode " (hash-ref u 'name))) ; wrong codes are counted by themselves: no name has a newline
(def (wrong-try! name) (hash-update! tries (string-downcase name) (cut cons (current-seconds) <>) []))

(def (registration-open?) (not (or (setting-on? "service.DISABLE_REGISTRATION" #f) (setting-on? "service.ALLOW_ONLY_EXTERNAL_REGISTRATION" #f))))

;;; Pages

(def (put! rq . pairs) (let loop ((p pairs)) (unless (null? p) (hash-put! (rq-data rq) (car p) (cadr p)) (loop (cddr p)))))

(def (current-url rq) (using (req (rq-raw rq) : Request) (string-append (if (string=? (link rq) "") "/" (link rq)) (if req.url.query (string-append "?" req.url.query) ""))))
;; the words the pages' scripts say times with: the same on every page
(def time-words
  (delay
   (let ((dates (go-map 'FUTURE (tr-text "relativetime.future") 'NOW (tr-text "relativetime.now"))) (plurals (go-map)))
    (for-each (lambda (k) (hash-put! plurals (string->symbol k) (field locale 'TrPluralStringAllForms [k])))
              '("relativetime.mins" "relativetime.hours" "relativetime.days" "relativetime.weeks" "relativetime.months" "relativetime.years" "relativetime.duration.secs" "relativetime.duration.mins"
                "relativetime.duration.hours" "relativetime.duration.days" "relativetime.duration.weeks" "relativetime.duration.months" "relativetime.duration.years"))
    (for-each (lambda (k) (when (field locale 'HasKey [k]) (hash-put! dates (string->symbol k) (tr-text k)))) '("relativetime.1day" "relativetime.1week" "relativetime.1month" "relativetime.1year"))
    (cons plurals dates))))
(def (prepare! rq)
  (let* ((u (rq-user rq)) (words (force time-words)) (page (go-map 'PLURAL_RULE_LANG 0 'PLURAL_RULE_FALLBACK 0 'PLURALSTRINGS_FALLBACK (go-map) 'PLURALSTRINGS_LANG (car words) 'DATETIMESTRINGS (cdr words))))
    (set! (rq-page-data rq) page)
    (put! rq 'IsLandingPageOrganizations #f 'ShowRegistrationButton (setting-on? "service.SHOW_REGISTRATION_BUTTON" (registration-open?)) 'ShowMilestonesDashboardPage #t
      'ShowFooterVersion (setting-on? "other.SHOW_FOOTER_VERSION" #t) 'DisableDownloadSourceArchives #f 'EnableSwagger (setting-on? "api.ENABLE_SWAGGER" #t) 'EnableOpenIDSignIn #f 'RunModeIsProd #t
      'PageStartTime (milliseconds) 'Context (new-object 'Context) 'CurrentURL (current-url rq) 'Link (link rq) 'PageData page 'DisableMigrations #f 'DisableStars #f 'DisableForks (setting-on? "repository.DISABLE_FORKS" #f) 'EnableActions #t 'EnableFederation #f
      'UnitWikiGlobalDisabled #f 'UnitIssuesGlobalDisabled #f 'UnitPullsGlobalDisabled #f 'UnitProjectsGlobalDisabled #f 'UnitActionsGlobalDisabled #f 'AllLangs all-languages
      'IsSigned (and u #t) 'SignedUserID (if u (hash-ref u 'id) 0) 'IsAdmin (and u (on? (hash-ref u 'is_admin)))
      'NotificationUnreadCount (make-func (lambda () (if u (value "SELECT count(*) FROM notification WHERE user_id = ? AND status = 1" (hash-ref u 'id)) 0))))
    (when u (put! rq 'SignedUser (user-object u)))))
(def (link rq) (let (p (using (req (rq-raw rq) : Request) req.url.path)) (if (string-suffix? "/" p) (substring p 0 (- (string-length p) 1)) p)))

(def show-missing? (getenv "FORGERBIL_MISSING" #f))
(def log-lock (make-mutex 'log))
(def (log-line . parts) (let (line (call-with-output-string (lambda (out) (for-each (cut display <> out) parts) (newline out)))) (with-lock log-lock (lambda () (display line) (force-output)))))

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
        (let (l (filter-map (lambda (p) (let (kind (assoc (car p) flash-kinds)) (and kind [(cdr kind) (or (cdr p) "")]))) (decoded-query s))) (when (pair? l) (put! rq 'Flash (apply flash (apply append l)))))))))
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
                 (render-bytes templates name (rq-data rq) (new-object 'TemplateContext 'Locale locale 'AvatarUtils avatar-utils 'Data (rq-data rq)))))
      (when show-missing? (hash-for-each (lambda (k _) (log-line "missing: " name " " (or (car k) "") "." (cdr k))) missing))
      (make-answer status '(("Content-Type" . "text/html; charset=utf-8") ("Cache-Control" . "max-age=0, private, must-revalidate") ("X-Frame-Options" . "SAMEORIGIN")) bytes))))
(def (plain status text) (make-answer status '(("Content-Type" . "text/plain;charset=utf-8") ("X-Content-Type-Options" . "nosniff")) (string->utf8 text)))
(def (redirect to) (make-answer 303 (list (cons "Location" to) '("Cache-Control" . "max-age=0, private, must-revalidate") '("X-Frame-Options" . "SAMEORIGIN")) (u8vector)))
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
