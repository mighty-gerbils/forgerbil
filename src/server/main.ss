;;; main.ss: Forgerbil's server. FORGERBIL_LISTEN (inet4:127.0.0.1:3018), FORGERBIL_CONFIG (Forgejo's app.ini), FORGERBIL_ASSETS.
(import :std/error :std/interface :std/io :std/log :std/net/http/server :std/net/uri :std/string/misc :std/text/pregexp :std/time/timeout
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" "repo" "commits" "issues" "issue-view" "pulls" "issue-forms" "issue-sets" "pushes" "merges" "reviews" "activity" (only-in "api" api as-caller!) (only-in "ssh" start-ssh! ssh-call) (only-in "protection" start-hooks! push-answer hooks) (only-in "release-pages" archive-page) (prefix-in "api-read" read/) (prefix-in "api-write" write/) (prefix-in "api-pulls" pulls/) (prefix-in "api-code" code/) (prefix-in "api-releases" releases/) (prefix-in "api-notify" notify/) (prefix-in "api-orgs" orgs/) (prefix-in "api-keys" keys/) (prefix-in "api-protection" rules/) (only-in "protection-pages" save-rule!) (only-in "settings-pages" settings-page leave-page) (only-in "releases" attachment-page))
(export main)

(def (home rq)
  (cond
   ((rq-user rq) (dashboard rq))
   (else (put! rq 'PageIsHome #t 'IsRepoIndexerEnabled #f 'OpenGraphDescription (meta-text)) (page rq 200 "home"))))
(def (meta-text) (setting "ui.meta.DESCRIPTION" "Forgejo is a self-hosted lightweight software forge. Easy to install and low maintenance, it just does the job."))
(def (login-data! rq)
  (put! rq 'Title (tr "sign_in") 'OAuth2Providers [] 'SignInLink "/user/login" 'PageIsSignIn #t 'PageIsLogin #t 'EnableInternalSignIn #t 'DisablePassword #f))
(def (login rq)
  (if (rq-user rq) (redirect "/") (begin (login-data! rq) (page rq 200 "user/auth/signin"))))
(def (login! rq)
  (let* ((f (form rq)) (name (string-trim (form-value f "user_name"))) (password (form-value f "password")) (to (cookie rq "redirect_to")))
    (def (again key) (login-data! rq)
      (put! rq 'user_name name 'Flash (new-object 'Flash 'ErrorMsg (tr key) 'SuccessMsg "" 'InfoMsg "" 'WarningMsg "")) (page rq 200 "user/auth/signin"))
    (if (too-many-tries? name) (make-answer 429 '(("Content-Type" . "text/plain;charset=utf-8")) (string->utf8 "Too many wrong passwords. Try again in ten minutes.\n"))
      (let (u (checked-user name password))
        (cond
         ((not u) (wrong-try! name) (again "form.username_password_incorrect"))
         ((or (second-factor? u) (on? (hash-ref u 'must_change_password))) (plain 403 "This account needs a second factor or a new password, which this server can't ask for yet.\n"))
         (else
          (end-session! (rq-session rq))
          (set-cookie! rq (session-cookie) (new-session! (hash-ref u 'id)) #f)
          (when to (set-cookie! rq "redirect_to" "" 0))
          (run! "UPDATE user SET last_login_unix = ? WHERE id = ?" (current-seconds) (hash-ref u 'id))
          (redirect (let (to (and to (with-catch (lambda (_) #f) (lambda () (uri-decode to))))) (if (and to (own-path? to)) to "/")))))))))
(def (logout! rq) (end-session! (rq-session rq)) (set-cookie! rq (session-cookie) "" 0) (redirect "/"))

;;; Files

(def types '(("js" . "text/javascript; charset=utf-8") ("css" . "text/css; charset=utf-8") ("svg" . "image/svg+xml") ("png" . "image/png") ("woff2" . "font/woff2") ("woff" . "font/woff") ("txt" . "text/plain; charset=utf-8") ("json" . "application/json") ("map" . "application/json") ("ttf" . "font/ttf") ("wasm" . "application/wasm") ("ico" . "image/x-icon") ("gif" . "image/gif") ("webp" . "image/webp")))
(def (regular? path) (and (file-exists? path) (eq? (file-type path) 'regular)))
(def (safe-names? names) (andmap (lambda (n) (and (not (member n '("" "." ".."))) (not (string-index n #\nul)) (not (string-index n #\/)))) names))
(def (asset rq names)
  (let (path (string-append (assets) "/public/assets/" (joined names "/")))
    (if (and (safe-names? names) (regular? path))
      (let* ((dot (pregexp-match "\\.([a-z0-9]+)$" path)) (type (and dot (assoc (cadr dot) types))))
        (make-answer 200 (list (cons "Content-Type" (if type (cdr type) "application/octet-stream")) '("Cache-Control" . "private, max-age=21600") '("X-Content-Type-Options" . "nosniff")) (read-file-bytes path)))
      (not-found rq))))
(def (avatar rq name)
  (let (path (string-append (data-path) "/avatars/" name))
    (if (and (pregexp-match "^[0-9a-f-]+$" name) (regular? path))
      (let* ((b (read-file-bytes path)) (n (u8vector-length b)) (type (cond ((and (> n 3) (= (u8vector-ref b 0) 137)) "image/png") ((and (> n 3) (= (u8vector-ref b 0) 255)) "image/jpeg") ((and (> n 3) (= (u8vector-ref b 0) 71)) "image/gif") ((and (> n 3) (= (u8vector-ref b 0) 82)) "image/webp") (else "application/octet-stream"))))
        (make-answer 200 (list (cons "Content-Type" type) '("Cache-Control" . "private, max-age=21600") '("X-Content-Type-Options" . "nosniff")) b))
      (not-found rq))))

;;; Where a request goes

(def (loads-files? rest) (and (pair? rest) (or (member (car rest) '("raw" "media")) (and (string=? (car rest) "releases") (pair? (cdr rest)) (string=? (cadr rest) "download")))))

(def (route rq)
  (let ((names (rq-path rq)) (get? (member (rq-method rq) '("GET" "HEAD"))) (post? (equal? (rq-method rq) "POST")))
    (match names
      ([] (if get? (home rq) (not-found rq)))
      (["user" "login"] (cond (get? (login rq)) (post? (login! rq)) (else (not-found rq))))
      (["user" "logout"] (if post? (logout! rq) (not-found rq)))
      (["user" "settings" . rest] (if (or get? post?) (settings-page rq rest) (not-found rq)))
      (["org" name "members" "action" "leave"] (if post? (leave-page rq name) (not-found rq)))
      (["api" "healthz"] (plain 200 "ok\n"))
      (["assets" . rest] (asset rq rest))
      (["avatars" name] (avatar rq name))
      (["attachments" id] (if get? (attachment-page rq id) (not-found rq)))
      ([owner repo "info" "refs"] (git-request rq owner repo "info/refs"))
      ([owner repo (? (cut member <> '("git-upload-pack" "git-receive-pack")) action)] (git-request rq owner repo action))
      ([owner repo "archive" . rest] (as-caller! rq owner repo) (if (or get? post?) (archive-page rq owner repo rest) (not-found rq)))
      ([owner repo . rest] (when (and get? (loads-files? rest)) (as-caller! rq owner repo)) (if get? (repo-page rq owner repo (if (and (pair? rest) (equal? (last rest) "")) (take-off-last rest) rest)) (if (or post? (equal? (rq-method rq) "DELETE")) (repo-form rq owner repo rest) (not-found rq))))
      (else (not-found rq)))))
(def (take-off-last l) (if (null? (cdr l)) [] (cons (car l) (take-off-last (cdr l)))))

(def (path-names path)
  (let loop ((i 1) (start 1) (out []))
    (cond ((>= i (string-length path)) (let (names (reverse (if (< start (string-length path)) (cons (substring path start (string-length path)) out) out))) (map (lambda (n) (with-catch (lambda (_) n) (lambda () (uri-decode n)))) names)))
          ((char=? (string-ref path i) #\/) (loop (+ i 1) (+ i 1) (cons (substring path start i) out)))
          (else (loop (+ i 1) start out)))))

;; Closing on who still sends loses the answer: what nobody read of a request is read and dropped first, up to 32 MB or for half a minute.
(def (drop-rest (req : Request))
  (let ((chunk (make-u8vector 65536)) (end (+ (milliseconds) 30000)))
    (with-catch void
      (lambda () (let loop ((left 33554432)) (let (n (req.body.read chunk 0 65536 0)) (when (and (< 0 n left) (< (milliseconds) end)) (loop (- left n)))))))))

(def (handle (req : Request) (res : ResponseHandler))
  (let* ((start (milliseconds)) (token #f) (rq (make-rq req req.method (path-names req.url.path) (decoded-query req.url.query) req.headers #f #f (make-hash-table) #f []))
         (a (with-catch
             (lambda (e) (if (answer? e) e (begin (log-line "error: " req.method " " req.url.path ": " (call-with-output-string (cut display-exception e <>))) (plain 500 "Internal server error\n"))))
             (lambda ()
               (match (rq-path rq)
                 (["api" "internal" "ssh" what] (ssh-call rq what)) ; tools/forgerbil-ssh, with its secret
                 (["api" "internal" "push"] (if (equal? (rq-method rq) "POST") (plain 200 (string-append (push-answer (let (b (read-body rq 16777216)) (with-catch (lambda (_) "") (lambda () (utf8->string b))))) "\n")) (not-found rq))) ; tools/hooks/pre-receive
                 (["api" "v1" . names] (api rq names))   ; no session: a page of another site can't use someone's
                 ((? (lambda (names) (not (and (no-nul-in? names) (no-nul-in? (rq-query rq)))))) (plain 404 "Not found.\n"))
                 (else
                  (let (token (cookie rq (session-cookie)))
                    (set! (rq-session rq) token) (set! (rq-user rq) (session-user token)) (prepare! rq)
                    (if (from-elsewhere? rq) (plain 403 "This request came from another site.\n") (route rq)))))))))
    (unless (string-prefix? "/api/internal/" req.url.path) (log-line req.method " " req.url.path " " (answer-status a) " " (- (milliseconds) start) "ms"))
    (if (procedure? (answer-body a)) ((answer-body a) req res)
      (begin
        (drop-rest req)
        (res.write! (status-code->status (answer-status a)) (append (rq-cookies rq) (answer-headers a)) (if (equal? req.method "HEAD") (u8vector) (answer-body a)))))))

(defstruct one-handler ((it :- RequestHandler)) final: #t)
(implement ServerMux one-handler (request-handler (lambda (self req) self.it)))

(def hour (IOTimeout 3600))
(def (check-version!)                       ; another Forgejo's tables aren't touched: these are 17.0's numbers
  (let ((gitea (value "SELECT version FROM version")) (forgejo (value "SELECT version FROM forgejo_version")))
    (unless (and (eqv? gitea 305) (eqv? forgejo 44))
      (error "This database isn't Forgejo 17.0's (its versions have to be 305 and 44): start Forgejo 17.0.4 on it once, then Forgerbil" gitea forgejo))))
;; PASSWD_URI: a file that holds it, as Forgejo's
(def (database-password)
  (let (uri (setting "database.PASSWD_URI" ""))
    (cond ((string=? uri "") (setting "database.PASSWD" "")) ((string-prefix? "file:" uri) (string-trim (call-with-input-file (pregexp-replace "^file:(?://)?" uri "") (lambda (in) (or (read-line in #f) "")))))
          (else (error "PASSWD_URI has to be a file" uri)))))
(def (main . args)
  (load-settings! (getenv "FORGERBIL_CONFIG" "/etc/gitea/app.ini"))
  (load-locale!)
  (let ((kind (string-downcase (setting "database.DB_TYPE" "sqlite3"))) (of (lambda (name default) (setting (string-append "database." name) default))))
    (cond ((member kind '("sqlite3" "sqlite")) (open-database! (of "PATH" (string-append (data-path) "/forgejo.db"))))
          ((member kind '("postgres" "postgresql")) (open-postgres! (of "HOST_PRIMARY" (of "HOST" "")) (of "NAME" "gitea") (of "USER" "root") (database-password) (of "SCHEMA" "") (of "SSL_MODE" "disable")))
          (else (error "Forgerbil reads SQLite and PostgreSQL; app.ini says DB_TYPE is" kind))))
  (check-version!)
  (let ((address (getenv "FORGERBIL_LISTEN" "inet4:127.0.0.1:3018")) (log (console-log-sink)))
    (using (log : LogSink) (log.set-level! WARN))
    (using (server (new-http-server (ServerConfig listen: [address] log: log max-request-line: 16384 max-headers: 65536
                                                      request-timeout: hour response-timeout: hour idle-timeout: (IOTimeout 60)  ; for a whole request and a whole answer: a big push or clone over a slow line takes long. Who sends slowly on purpose is the proxy's to stop
                                                      mux: (ServerMux (make-one-handler (new-closure-handler handle))))) : Server)
      (look-again!)
      (server.start!)
      (log-line "forgerbil: listening on " address)
      (unless (start-hooks! address) (log-line "error: nobody can push: there is no hook that can be run at " hooks))
      (start-ssh!)
      (thread-sleep! +inf.0))))
