;;; fresh.ss: a server that is new: its app.ini, its secrets, its tables, and the page that asks for all of it (routers/install, and what
;;; Forgejo's image does before it starts). A SECURITY BOUNDARY: while app.ini doesn't say INSTALL_LOCK = true, who comes first decides, as
;;; with Forgejo; afterwards nothing here can be reached. Tables are only made in a database without any.
(import (only-in "places" own-uid) :std/net/http/server :std/net/uri :std/string/misc :std/log :std/interface (only-in :std/crypto/random random-bytes) "../text/patterns" "../template/value" "settings" "locale" "helpers" "db" "model" "web" (only-in "password" known-algorithm) (only-in "webauthn" url-base64) (only-in "jwt" sign-token make-key)
        (only-in "upgrade" known-changes) (only-in "vulnerabilities" own-tables-there? look-for-own-tables!) (only-in "choices" choose!) (only-in "accounts" random-text) (only-in "people-changes" make-account!) (only-in "signing" wrong! typed!) (only-in "issue-write" id-of))
(export new-settings! lasting-secrets! open-the-database! new-database! own-tables! no-tables? install! sqlite? new-secret-key new-jwt-secret new-internal-token)

;;; Secrets, in the forms of Forgejo's `generate secret`

(def (new-secret-key) (random-text 43))
(def (new-jwt-secret) (url-base64 (random-bytes 32)))
(def (new-internal-token) (sign-token (make-key "HS256" (string->utf8 (new-jwt-secret))) (go-map 'nbf (current-seconds))))

;;; app.ini

(def (new-text path)                           ; the one Forgejo's rootless image begins with
  (let ((work (or (getenv "GITEA_WORK_DIR" #f) (getenv "FORGEJO_WORK_DIR" #f) (cond ((rx-find "^(/.+)/custom/conf/app\\.ini$" path) => cadr) (else (work-path))))) (user (user-name)))
    (string-append "APP_NAME = Forgerbil: A forge in Gerbil Scheme\nRUN_USER = " user "\nRUN_MODE = prod\nWORK_PATH = " work "\n\n[repository]\nROOT = " work "/git/repositories\n\n"
      "[server]\nAPP_DATA_PATH = " work "\nSSH_DOMAIN = localhost\nHTTP_PORT = 3000\nROOT_URL = \nDISABLE_SSH = false\nSTART_SSH_SERVER = true\nSSH_PORT = 2222\nSSH_LISTEN_PORT = 2222\nBUILTIN_SSH_SERVER_USER = " user "\nLFS_START_SERVER = \n\n"
      "[database]\nPATH = " work "/data/gitea.db\nDB_TYPE = sqlite3\nHOST = \nNAME = gitea\nUSER = root\nPASSWD = \n\n[session]\nPROVIDER_CONFIG = " work "/data/sessions\n\n[picture]\nAVATAR_UPLOAD_PATH = " work "/data/avatars\nREPOSITORY_AVATAR_UPLOAD_PATH = " work "/data/repo-avatars\n\n"
      "[attachment]\nPATH = " work "/data/attachments\n\n[log]\nROOT_PATH = " work "/data/log\n\n[security]\nINSTALL_LOCK = false\nSECRET_KEY = \nREVERSE_PROXY_LIMIT = 1\n\n[service]\nDISABLE_REGISTRATION = false\nREQUIRE_SIGNIN_VIEW = false\n\n[lfs]\nPATH = " work "/git/lfs\n")))
;; what the environment says is written down too, as Forgejo's image does: the file alone then says how this server is, to Forgejo as well
(def (said-by-environment) (let (t (make-hash-table-string)) (put-environment! t) (map (lambda (p) (let (dot (last-place (car p) #\.)) (cons* (if dot (substring (car p) 0 dot) "") (if dot (substring (car p) (+ dot 1) (string-length (car p))) (car p)) (cdr p)))) (list-sort (lambda (a b) (string<? (car a) (car b))) (hash->list t)))))
(def (new-settings! path)                   ; when there is no app.ini
  (unless (file-exists? path)
    (log-line "forgerbil: there is no " path ": making one")
    (with-catch (lambda (e) (error (string-append "There is no " path ", and it can't be made. Is the folder writable for this user? " (words-of e))))
      (lambda () (create-directory* (path-directory path)) (write-settings! path (ini-with (new-text path) (said-by-environment)))))))
(def (words-of e) (let (s (call-with-output-string (cut display-exception e <>))) (string-trim (text-subst s "\n" " "))))

;; what has to be the same after the next start is written into app.ini, if it isn't there. new?: there is nothing yet that SECRET_KEY could have sealed
(def (lasting-secrets! path new?)
  (let* ((none? (lambda (section key) (string=? (setting (string-append section "." key) (setting (string-append section "." key "_URI") "")) "")))
         (l (append (if (and new? (none? "security" "SECRET_KEY")) [(cons* "security" "SECRET_KEY" (new-secret-key))] [])
                    (if (none? "security" "INTERNAL_TOKEN") [(cons* "security" "INTERNAL_TOKEN" (new-internal-token))] [])
                    (if (none? "oauth2" "JWT_SECRET") [(cons* "oauth2" "JWT_SECRET" (new-jwt-secret))] [])
                    (if (and (setting-on? "server.LFS_START_SERVER" #f) (none? "server" "LFS_JWT_SECRET")) [(cons* "server" "LFS_JWT_SECRET" (new-jwt-secret))] []))))
    (when (pair? l)
      (let (text (ini-with (read-text path) l))
        (with-catch (lambda (e) (if (assoc "security" (filter (lambda (p) (string=? (cadr p) "SECRET_KEY")) l)) (error (string-append "SECRET_KEY can't be written into " path ": " (words-of e)))
                                  (log-line "warning: " (string-join (map cadr l) ", ") " can't be written into " path ": other ones after each start, " (words-of e))))
          (lambda () (write-settings! path text) (log-line "forgerbil: wrote into " path ": " (string-join (map cadr l) ", "))))
        (use-settings! text)))))

;;; The database

(def (kind-of-database) (string-downcase (setting "database.DB_TYPE" "sqlite3")))
(def (sqlite? (kind (kind-of-database))) (and (member kind '("sqlite3" "sqlite")) #t))
(def (sqlite-file) (setting "database.PATH" (string-append (data-path) "/forgejo.db")))
(def (open-the-database! make?: (make? #f) tries: (tries 10)) ; as app.ini says
  (let (of (lambda (name default) (setting (string-append "database." name) default)))
    (cond ((sqlite?) (when make? (create-directory* (path-directory (sqlite-file)))) (open-database! (sqlite-file) make?: make?))
          ((member (kind-of-database) '("postgres" "postgresql")) (open-postgres! (of "HOST_PRIMARY" (of "HOST" "")) (of "NAME" "gitea") (of "USER" "root") (secret-setting "database.PASSWD") (of "SCHEMA" "") (of "SSL_MODE" "disable") tries))
          (else (error "Forgerbil reads SQLite and PostgreSQL; app.ini says DB_TYPE is" (kind-of-database))))))
(def (no-tables?) (eqv? (tables) 0))
(def (tables) (value (if (sqlite?) "SELECT count(*) FROM sqlite_master WHERE type = 'table'" "SELECT count(*) FROM information_schema.tables WHERE table_schema = current_schema()")))
;; the tables of Forgejo 17.0.4, in an empty database: all of them or none. => were they made?
(def (new-database!)
  (and (no-tables?)
       (begin
         (when (sqlite?) (let (mode (string-upcase (setting "database.SQLITE_JOURNAL_MODE" "WAL"))) (when (member mode '("WAL" "DELETE" "TRUNCATE" "PERSIST" "MEMORY" "OFF")) (rows (string-append "PRAGMA journal_mode = " mode)))))
         (in-transaction
          (lambda ()
            (for-each (lambda (l) (unless (string=? l "") (run-as-it-is! l))) (string-split (read-text (string-append (assets) (if (sqlite?) "/data/schema-sqlite.sql" "/data/schema-postgres.sql"))) #\newline))))
         (look-at-tables-again!)
         (in-transaction
          (lambda ()
            (let (at (current-seconds))
              (run! "INSERT INTO forgejo_version (version) VALUES (44)") (run! "INSERT INTO forgejo_sem_ver (version) VALUES (?)" version)
              (for-each (lambda (n) (run! "INSERT INTO forgejo_migration (id, created_unix) VALUES (?, ?)" n at)) (known-changes))
              (run! "INSERT INTO version (version) VALUES (305)")))) ; last: without it nobody takes these tables for whole
         (log-line "forgerbil: made the tables of a new Forgejo 17.0.4")
         #t)))

;; Tables of this program's own, for private reports of holes, in whatever database there is: made when they aren't there. Forgejo passes them over.
;; Without them everything else goes on: AUTO_MIGRATION = false, or somebody who may not make any
(def (own-tables! may?)
  (look-for-own-tables!)
  (unless (own-tables-there?)
    (if (not may?) (log-line "warning: there can't be private reports of holes: app.ini says AUTO_MIGRATION = false, and their tables aren't there")
      (with-catch
       (lambda (e) (log-line "warning: there can't be private reports of holes, their tables can't be made: " (words-of e)))
       (lambda ()
         (in-transaction
          (lambda () (for-each (lambda (l) (unless (string=? l "") (run-as-it-is! l))) (string-split (read-text (string-append (assets) (if (sqlite?) "/data/own-sqlite.sql" "/data/own-postgres.sql"))) #\newline))))
         (look-at-tables-again!) (look-for-own-tables!)
         (log-line "forgerbil: made the tables for private reports of holes"))))))

;;; The page

(def names ; as in the form; those that are ticked or not
  '(db_type db_host db_user db_passwd db_name ssl_mode db_path db_schema app_name app_slogan repo_root_path lfs_root_path run_user domain ssh_port http_port app_url log_root_path smtp_addr smtp_port smtp_from smtp_user smtp_passwd no_reply_address password_algorithm admin_name admin_passwd admin_confirm_passwd admin_email))
(def ticks '(register_confirm mail_notify offline_mode disable_gravatar enable_federated_avatar disable_registration allow_only_external_registration enable_captcha require_sign_in_view default_keep_email_private default_allow_create_organization default_enable_timetracking enable_update_checker))
(def algorithms* '("pbkdf2" "argon2" "bcrypt" "scrypt" "pbkdf2_hi"))
(def (common! rq path)
  (put! rq 'Title (tr-text "install.install") 'PageIsInstall #t 'DbTypeNames (list (go-map 'type "postgres" 'name "PostgreSQL") (go-map 'type "sqlite3" 'name "SQLite3"))
    'EnvConfigKeys (map car (filter (lambda (p) (or (string-prefix? "FORGEJO__" (car p)) (string-prefix? "GITEA__" (car p)))) (get-environment-variables))) 'CustomConfFile path 'PasswordHashAlgorithms algorithms*))
(def (first-page rq path)
  (common! rq path)
  (let ((of (lambda (name default) (setting name default))) (on (lambda (name default) (setting-on? name default))))
    (put! rq 'CurDbType (if (sqlite?) "sqlite3" "postgres") 'db_host (of "database.HOST" "127.0.0.1:5432") 'db_user (of "database.USER" "") 'db_passwd (of "database.PASSWD" "") 'db_name (of "database.NAME" "") 'db_path (sqlite-file) 'db_schema (of "database.SCHEMA" "") 'ssl_mode (of "database.SSL_MODE" "disable")
      'app_name "Forgerbil" 'app_slogan "A forge in Gerbil Scheme" 'repo_root_path (repositories) 'lfs_root_path (of "lfs.PATH" (string-append (data-path) "/lfs")) 'run_user (of "RUN_USER" (user-name)) 'domain (of "server.DOMAIN" "localhost") 'ssh_port (or (string->number (of "server.SSH_PORT" "22")) 22) 'http_port (of "server.HTTP_PORT" "3000") 'app_url (app-url)
      'log_root_path (of "log.ROOT_PATH" (string-append (work-path) "/log")) 'smtp_addr (of "mailer.SMTP_ADDR" "") 'smtp_port (of "mailer.SMTP_PORT" "") 'smtp_from (of "mailer.FROM" "") 'smtp_user (of "mailer.USER" "") 'smtp_passwd (of "mailer.PASSWD" "")
      'register_confirm (on "service.REGISTER_EMAIL_CONFIRM" #f) 'mail_notify (on "service.ENABLE_NOTIFY_MAIL" #f) 'offline_mode (on "server.OFFLINE_MODE" #t) 'disable_gravatar (on "picture.DISABLE_GRAVATAR" (on "server.OFFLINE_MODE" #t)) 'enable_federated_avatar (on "picture.ENABLE_FEDERATED_AVATAR" #f)
      'disable_registration #t 'allow_only_external_registration (on "service.ALLOW_ONLY_EXTERNAL_REGISTRATION" #f) 'enable_captcha (on "service.ENABLE_CAPTCHA" #f) 'require_sign_in_view (on "service.REQUIRE_SIGNIN_VIEW" #f) 'default_keep_email_private (on "service.DEFAULT_KEEP_EMAIL_PRIVATE" #f)
      'default_allow_create_organization (on "service.DEFAULT_ALLOW_CREATE_ORGANIZATION" #t) 'default_enable_timetracking (on "service.DEFAULT_ENABLE_TIMETRACKING" #t) 'no_reply_address (of "service.NO_REPLY_ADDRESS" (string-append "noreply." (of "server.DOMAIN" "localhost"))) 'enable_update_checker #t
      'password_algorithm (let (a (of "security.PASSWORD_HASH_ALGO" "pbkdf2_hi")) (or (find (lambda (n) (equal? (known-algorithm n) (known-algorithm a))) algorithms*) a)))
    (page rq 200 "install")))

(defstruct stop (words marks))              ; what is wrong with the form
(def (stop! marks key . args) (raise (make-stop (apply tr-text key args) marks)))
(def (checked thunk marks key) (with-catch (lambda (e) (if (stop? e) (raise e) (stop! marks key (words-of e)))) thunk))
(def (submit rq path done!)                 ; done!: afterwards
  (common! rq path)
  (let* ((f (form rq)) (of (lambda (n) (string-trim (form-value f (symbol->string n))))) (raw (lambda (n) (form-value f (symbol->string n)))) (on (lambda (n) (and (member (string-downcase (raw n)) '("on" "true" "1")) #t))) (before (read-text path)))
    (for-each (lambda (n) (put! rq n (raw n))) names) (for-each (lambda (n) (put! rq n (on n))) ticks) (put! rq 'CurDbType (raw 'db_type))
    (with-catch
     (lambda (e)
       (with-catch void close-database!) (use-settings! before)
       (if (stop? e) (begin (apply wrong! rq (stop-words e) (stop-marks e)) (page rq 200 "install")) (raise e)))
     (lambda ()
       (let* ((needed (lambda (n mark label) (when (string=? (of n) "") (raise (make-stop (string-append (tr-text label) (tr-text "form.require_error")) [mark]))))) (label (lambda (s) (string-append "install." s)))
              (short (lambda (n most mark name) (when (> (string-length (raw n)) most) (raise (make-stop (string-append (tr-text (label name)) (tr-text "form.max_size_error" (number->string most))) (list mark (if (string-prefix? "Err_Admin" (symbol->string mark)) 'Err_Admin 'Err_SMTP))))))))
         (needed 'db_type 'Err_DbType "install.db_type") (needed 'app_name 'Err_AppName "install.app_name") (needed 'repo_root_path 'Err_RepoRootPath "install.repo_path") (needed 'run_user 'Err_RunUser "install.run_user") (needed 'domain 'Err_Domain "install.domain") (needed 'http_port 'Err_HTTPPort "install.http_port") (needed 'app_url 'Err_AppURL "install.app_url") (needed 'log_root_path 'Err_LogRootPath "install.log_root_path")
         (short 'smtp_user 254 'Err_SMTPUser "mailer_user") (short 'admin_name 30 'Err_AdminName "admin_name") (short 'admin_passwd 255 'Err_AdminPasswd "admin_password") (short 'admin_email 254 'Err_AdminEmail "admin_email")
         (for-each (lambda (n) (when (string-index (raw n) (lambda (c) (char<? c #\space))) (stop! [] "install.save_config_failed" (string-append (symbol->string n) " has to be one line")))) names))
       (unless (string-suffix? "/" (of 'app_url)) (put! rq 'app_url (string-append (of 'app_url) "/")))
       (unless (member (of 'db_type) '("sqlite3" "postgres")) (stop! '(Err_DbType) "install.invalid_db_setting" (string-append "unknown type " (of 'db_type))))
       (when (and (string=? (of 'db_type) "sqlite3") (string=? (of 'db_path) "")) (stop! '(Err_DbPath) "install.err_empty_db_path"))
       (let* ((url (let (s (of 'app_url)) (if (string-suffix? "/" s) s (string-append s "/")))) (ssh (or (string->number (of 'ssh_port)) 0)) (lfs (of 'lfs_root_path)) (smtp (of 'smtp_addr)) (admin (of 'admin_name)) (yes (lambda (n) (if (on n) "true" "false"))) (set (lambda (section . l) (let loop ((l l)) (if (null? l) [] (cons (cons* section (car l) (cadr l)) (loop (cddr l)))))))
              (_ (unless (rx-find "^https?://[^/\\s]+(/[^\\s]*)?$" url) (stop! '(Err_AppURL) "install.save_config_failed" "the base URL has to begin with http:// or https://")))
              (_ (unless (own-user? (of 'run_user)) (stop! '(Err_RunUser) "install.run_user_not_match" (of 'run_user) (user-name))))
              (_ (when (and (on 'disable_registration) (string=? admin "")) (stop! '(Err_DisabledRegistration Err_Admin) "install.no_admin_and_disable_registration")))
              (_ (when (and (not (string=? smtp "")) (not (rx-find "^([^<>]*<)?[^@<>\\s]+@[^@<>\\s]+>?$" (of 'smtp_from)))) (stop! [] "install.smtp_from_invalid")))
              (_ (unless (member (of 'password_algorithm) (cons "" algorithms*)) (unless (known-algorithm (of 'password_algorithm)) (stop! [] "install.invalid_password_algorithm"))))
              (l (append (set "" "APP_NAME" (of 'app_name) "APP_SLOGAN" (of 'app_slogan) "RUN_USER" (of 'run_user) "WORK_PATH" (work-path) "RUN_MODE" "prod")
                         (set "database" "DB_TYPE" (of 'db_type) "HOST" (of 'db_host) "NAME" (of 'db_name) "USER" (of 'db_user) "PASSWD" (raw 'db_passwd) "SCHEMA" (of 'db_schema) "SSL_MODE" (of 'ssl_mode) "PATH" (of 'db_path) "LOG_SQL" "false")
                         (set "repository" "ROOT" (of 'repo_root_path)) (set "server" "SSH_DOMAIN" (of 'domain) "DOMAIN" (of 'domain) "HTTP_PORT" (of 'http_port) "ROOT_URL" url "APP_DATA_PATH" (data-path))
                         (if (> ssh 0) (set "server" "DISABLE_SSH" "false" "SSH_PORT" (number->string ssh)) (set "server" "DISABLE_SSH" "true"))
                         (if (string=? lfs "") (set "server" "LFS_START_SERVER" "false") (append (set "server" "LFS_START_SERVER" "true" "LFS_JWT_SECRET" (new-jwt-secret)) (set "lfs" "PATH" lfs)))
                         (if (string=? smtp "") (set "mailer" "ENABLED" "false") (set "mailer" "ENABLED" "true" "SMTP_ADDR" smtp "SMTP_PORT" (of 'smtp_port) "FROM" (of 'smtp_from) "USER" (raw 'smtp_user) "PASSWD" (raw 'smtp_passwd)))
                         (set "server" "OFFLINE_MODE" (yes 'offline_mode)) (set "openid" "ENABLE_OPENID_SIGNIN" "false" "ENABLE_OPENID_SIGNUP" "false")
                         (set "service" "REGISTER_EMAIL_CONFIRM" (yes 'register_confirm) "ENABLE_NOTIFY_MAIL" (yes 'mail_notify) "DISABLE_REGISTRATION" (yes 'disable_registration) "ALLOW_ONLY_EXTERNAL_REGISTRATION" (yes 'allow_only_external_registration) "ENABLE_CAPTCHA" (yes 'enable_captcha) "REQUIRE_SIGNIN_VIEW" (yes 'require_sign_in_view)
                              "DEFAULT_KEEP_EMAIL_PRIVATE" (yes 'default_keep_email_private) "DEFAULT_ALLOW_CREATE_ORGANIZATION" (yes 'default_allow_create_organization) "DEFAULT_ENABLE_TIMETRACKING" (yes 'default_enable_timetracking) "NO_REPLY_ADDRESS" (of 'no_reply_address))
                         (set "cron.update_checker" "ENABLED" (yes 'enable_update_checker)) (set "session" "PROVIDER" "file") (set "log" "MODE" (setting "log.MODE" "console") "LEVEL" (setting "log.LEVEL" "info") "ROOT_PATH" (of 'log_root_path)) (set "repository.pull-request" "DEFAULT_MERGE_STYLE" "merge") (set "repository.signing" "DEFAULT_TRUST_MODEL" "committer")
                         (if (string=? (of 'password_algorithm) "") [] (set "security" "PASSWORD_HASH_ALGO" (of 'password_algorithm))) (set "security" "INSTALL_LOCK" "true")))
              (text (ini-with before l)))
         (when (pair? (filter (lambda (p) (string-prefix? "%(" (cddr p))) l)) (stop! [] "install.save_config_failed" "a value begins with %("))
         ;; from here on as if app.ini said so already; if something is wrong, all of that is taken back
         (use-settings! text)
         (checked (lambda () (close-database!) (open-the-database! make?: #t tries: 1)) '(Err_DbSetting) "install.invalid_db_setting")
         (let (there? (not (no-tables?)))
           (when there?
             (let ((users (with-catch (lambda (e) (stop! '(Err_DbSetting) "install.invalid_db_table" "user" (words-of e))) (lambda () (value "SELECT count(*) FROM user")))) (at (with-catch (lambda (e) (stop! '(Err_DbSetting) "install.invalid_db_table" "version" (words-of e))) (lambda () (value "SELECT version FROM version")))))
               (when (and (> users 0) at (not (andmap on '(reinstall_confirm_first reinstall_confirm_second reinstall_confirm_third)))) (stop! '(Err_DbInstalledBefore) "install.reinstall_error"))))
           (checked (lambda () (create-directory* (string-append (data-path) "/tmp"))) [] "install.invalid_app_data_path")
           (checked (lambda () (create-directory* (repositories))) '(Err_RepoRootPath) "install.invalid_repo_path")
           (unless (string=? lfs "") (checked (lambda () (create-directory* lfs)) '(Err_LFSRootPath) "install.invalid_lfs_path"))
           (checked (lambda () (create-directory* (of 'log_root_path))) '(Err_LogRootPath) "install.invalid_log_root_path")
           (unless (string=? admin "")
             (when (string=? (of 'admin_email) "") (stop! '(Err_Admin Err_AdminEmail) "install.err_empty_admin_email"))
             (when (string=? (raw 'admin_passwd) "") (stop! '(Err_Admin Err_AdminPasswd) "install.err_empty_admin_password"))
             (unless (string=? (raw 'admin_passwd) (raw 'admin_confirm_passwd)) (stop! '(Err_Admin Err_AdminPasswd) "form.password_not_match"))
             (let (least (or (string->number (setting "security.MIN_PASSWORD_LENGTH" "8")) 8)) (when (< (u8vector-length (string->utf8 (raw 'admin_passwd))) least) (stop! '(Err_Admin Err_AdminPasswd) "auth.password_too_short" least))))
           (checked new-database! '(Err_DbSetting) "install.invalid_db_setting")
           (let* ((u (and (not (string=? admin "")) (make-account! admin (of 'admin_email) (raw 'admin_passwd) must-change?: #f restricted?: #f))))
             (when (pair? u) (raise (make-stop (about-name (car u) (string-downcase admin)) (cons 'Err_Admin (map (lambda (m) (if (eq? m 'Err_UserName) 'Err_AdminName 'Err_AdminEmail)) (cdr u)))))) ; what is wrong with the name or the address
             (checked (lambda ()
                        (in-transaction (lambda () (when u (run! "UPDATE user SET is_admin = 1 WHERE id = ?" (id-of u))) (choose! "picture.disable_gravatar" (yes 'disable_gravatar)) (choose! "picture.enable_federated_avatar" (yes 'enable_federated_avatar))))
                        (write-settings! path text) (lasting-secrets! path (not there?)))
                      [] "install.save_config_failed")
             (when u (set-cookie! rq (session-cookie) (new-session! (id-of u)) #f))
             (log-line "forgerbil: installed")
             (done!)
             (page rq 200 "post-install"))))))))
;; what is wrong with an administrator's name, in this page's words
(def (about-name said lower)
  (cond ((string=? said (tr-text "user.form.name_reserved" lower)) (tr-text "install.err_admin_name_is_reserved"))
        ((ormap (lambda (end) (string=? said (tr-text "user.form.name_pattern_not_allowed" (string-append "*" end)))) '(".keys" ".gpg" ".rss" ".atom" ".png")) (tr-text "install.err_admin_name_pattern_not_allowed"))
        (else said)))
(def (user-name) (with-catch (lambda (_) (getenv "USER" "git")) (lambda () (user-info-name (user-info (own-uid))))))
(def (own-user? name) (with-catch (lambda (_) #f) (lambda () (= (user-info-uid (user-info name)) (own-uid)))))

(defstruct handler-for-all ((it :- RequestHandler)) final: #t)
(implement ServerMux handler-for-all (request-handler (lambda (self req) self.it)))
;; Waits until somebody has filled in the page. Then the database is open and app.ini written; load it again. file: (rq names) => what is under /assets
(def (install! path address file)
  (let* ((lock (make-mutex)) (done? #f) (over (make-condition-variable)) (log (console-log-sink))
         (answer (lambda (rq)
           (cond ((from-elsewhere? rq) (plain 403 "This request came from another site.\n"))
                 ((and (pair? (rq-path rq)) (string=? (car (rq-path rq)) "assets") (equal? (rq-method rq) "GET")) (file rq (cdr (rq-path rq))))
                 ((equal? (rq-path rq) '("api" "healthz")) (plain 200 "ok\n"))
                 ((and (null? (rq-path rq)) (equal? (rq-method rq) "POST")) (if done? (page rq 200 "post-install") (with-lock lock (lambda () (if done? (page rq 200 "post-install") (submit rq path (lambda () (set! done? #t) (spawn (lambda () (thread-sleep! 3) (condition-variable-broadcast! over))))))))))
                 ((and (null? (rq-path rq)) (equal? (rq-method rq) "GET")) (if done? (page rq 200 "post-install") (first-page rq path)))
                 (else (make-answer 404 '(("Content-Type" . "text/html; charset=utf-8") ("Refresh" . "1; url=/")) (string->utf8 "Not Found. <a href=\"/\">Go to default page</a>."))))))
         (handle (lambda ((req : Request) (res : ResponseHandler))
           (let (rq (make-rq req req.method (map (lambda (n) (with-catch (lambda (_) n) (lambda () (uri-decode n)))) (filter (lambda (n) (not (string=? n ""))) (string-split req.url.path #\/))) (decoded-query req.url.query) req.headers #f #f (make-hash-table) #f []))
             (spoken-in (language-for #f (cookie rq "lang") (header rq "Accept-Language"))
               (lambda ()
                 (let (a (with-catch (lambda (e) (if (answer? e) e (begin (log-line "error: " req.method " " req.url.path ": " (words-of e)) (plain 500 "Internal server error\n")))) (lambda () (prepare! rq) (answer rq))))
                   (res.write! (status-code->status (answer-status a)) (append (rq-cookies rq) (answer-headers a)) (if (equal? req.method "HEAD") (u8vector) (answer-body a))))))))))
    (using (log : LogSink) (log.set-level! WARN))
    (using (server (new-http-server (ServerConfig listen: [address] log: log mux: (ServerMux (make-handler-for-all (new-closure-handler handle))))) : Server)
      (server.start!)
      (log-line "forgerbil: nothing is set up here yet: open the page at " address " and fill in the form. Whoever comes first decides")
      (mutex-lock! lock)
      (let wait () (unless done? (mutex-unlock! lock over) (mutex-lock! lock) (wait)))
      (mutex-unlock! lock)
      (with-catch (lambda (e) (log-line "warning: " (words-of e))) (lambda () (server.stop!))))))
