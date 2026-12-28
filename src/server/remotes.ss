;;; remotes.ss: addresses of other servers that somebody here names, and git talking to them (services/migrations/allowlist). A SECURITY
;;; BOUNDARY: who has an account can have this server ask any address. So a name is looked up first, all it leads to is held against [migrations]
;;; ALLOWED_DOMAINS, BLOCKED_DOMAINS and ALLOW_LOCALNETWORKS (only the public internet unless app.ini says otherwise), git is told to go to
;;; exactly those addresses, and it follows no redirects. Passwords are given to git by its environment, never as an argument. Behind a proxy: way-out.ss.
(import (only-in "places" scratch) (only-in :std/error Error-message) :std/string/misc "../text/patterns" "../template/value" "settings" "helpers" "git" "model" "glob" "way-out" (only-in "hook-sender" allowed-address?) "mirror-rows")
(export #t)

(def (seconds-for name default) (let (n (string->number (setting (string-append "git.timeout." name) ""))) (if (and (fixnum? n) (> n 0)) n default)))

;;; Which addresses. kind: protocol url local path credentials blocked unencrypted unknown

(defstruct fault-of-address (kind host) final: #t)
(def (no-address! kind host) (raise (make-fault-of-address kind host)))
(def (try-address thunk otherwise) (let (r (with-catch (lambda (e) (if (fault-of-address? e) e (raise e))) thunk)) (if (fault-of-address? r) (otherwise (fault-of-address-kind r) (fault-of-address-host r)) r)))
;; what somebody typed, with the name and password beside it => a remote
(def (typed-remote s user password)
  (let ((s (string-trim s)))
    (cond
     ((rx-find "^(https?|git)://" s)
      (let (r (or (parse-remote s) (no-address! 'url s)))
        (when (remote-user r) (no-address! 'credentials s))
        (if (string=? (string-append user password) "") r (begin (when (rx-find "[[:cntrl:]]" (string-append user password)) (no-address! 'url s)) (make-remote (remote-scheme r) user password (remote-host r) (remote-port r) (remote-path r))))))
     ((rx-find "^([a-zA-Z0-9_]+)@([a-zA-Z0-9._-]+):(.*)$" s) => (lambda (m) (or (parse-remote (string-append "ssh://" (cadr m) "@" (caddr m) "/" (cadddr m))) (no-address! 'url s))))
     ((not (rx-find "^[A-Za-z][A-Za-z0-9+.-]*:" s)) (or (parse-remote (if (string-prefix? "/" s) s (string-append "/" s))) (no-address! 'path s))) ; a folder
     (else (or (parse-remote s) (no-address! 'protocol s))))))
(def (names-in key) (filter (lambda (s) (not (string=? s ""))) (map (lambda (s) (string-downcase (string-trim s))) (string-split (setting key "") #\,))))
(def (local-allowed? u) (and u (setting-on? "security.IMPORT_LOCAL_PATHS" #f) (or (on? (hash-ref u 'is_admin)) (on? (hash-ref u 'allow_import_local)))))
;; => the addresses to go to, or #f for a folder here. When a proxy goes there and ALLOWED_DOMAINS has the host by its name, that name comes last:
;; the proxy may look it up; not when BLOCKED_DOMAINS has addresses, which only we can look at
(def (allowed-remote! r u push?)
  (using (r :- remote)
    (cond
     ((string=? r.scheme "file")
      (unless (local-allowed? u) (no-address! 'local r.path))
      (unless (let (i (with-catch false (lambda () (file-info r.path)))) (and i (eq? (file-info-type i) 'directory))) (no-address! 'path r.path)) #f)
     ((not (or (member r.scheme '("http" "https" "git")) (and push? (string=? r.scheme "ssh")))) (no-address! 'protocol r.host))
     ((and (member r.scheme '("http" "git")) (not (setting-on? "migrations.ALLOW_UNENCRYPTED" #f))) (no-address! 'unencrypted r.host))
     (else
      (let* ((host (bare r.host)) (found (addresses-of host)) (named (names-in "migrations.ALLOWED_DOMAINS")) (allowed (append (if (null? named) ["external"] named) (if (setting-on? "migrations.ALLOW_LOCALNETWORKS" #f) ["private" "loopback"] []))) (blocked (names-in "migrations.BLOCKED_DOMAINS"))
             (left? (and (with-catch (lambda (_) #t) (lambda () (way-past 'git (remote->url r #f) found))) (named-in? host named) (not (ormap about-addresses? blocked)))) ; `usual' ways are git's too
             (by-name? (lambda (l) (ormap (lambda (p) (let (m (glob p)) (and m (m (string-downcase host)) #t))) l))))
        (when (and (null? found) (not left?)) (no-address! 'unknown host))
        (when (or (by-name? blocked) (ormap (lambda (a) (allowed-address? host a blocked)) found)) (no-address! 'blocked host))
        ;; a host whose whole name is there may be anywhere, as app.ini's description says; one that only fits a pattern ("*", "*.example.org") is whoever
        ;; has a name below it, so it leads inside only when ALLOW_LOCALNETWORKS or an entry for addresses says so (Forgejo lets it)
        (unless (or (member (string-downcase host) named)
                    (and (or (by-name? named) (andmap (lambda (a) (allowed-address? host a allowed)) found))
                         (let (inside (cons "external" (filter (lambda (p) (and (about-addresses? p) (not (rx-find "^[*?.:]+$" p)))) allowed))) (andmap (lambda (a) (allowed-address? "" a inside)) found))))
          (no-address! 'blocked host))
        (if left? (append found [host]) found))))))
(def (bare host) (if (string-prefix? "[" host) (substring host 1 (- (string-length host) 1)) host))
(def (in-brackets a) (if (string-index a #\:) (string-append "[" a "]") a))

;;; Git, talking to another server

(def helper "!f() { test \"$1\" = get && printf 'username=%s\\npassword=%s\\n' \"$FORGERBIL_NAME\" \"$FORGERBIL_PASSWORD\"; }; f")
;; found: what allowed-remote! gave. => git's exit code and what it said. until: (lambda () …), asked now and then: stop?
(def (git-away directory r found args seconds until: (until #f) key: (key #f))
  (using (r :- remote)
    (let* ((way (with-catch Error-message (lambda () (way-past 'git (remote->url r #f) (or found []))))) ; words: it can't be used
           (found (if (or way (not found)) found (let (l (filter address-bytes found)) (when (null? l) (no-address! 'unknown r.host)) l))) (port (or r.port (cdr (assoc r.scheme '(("http" . 80) ("https" . 443) ("git" . 9418) ("ssh" . 22) ("file" . 0)))))) (n (number->string port)) (person? (and r.user (member r.scheme '("http" "https"))))
           (options (append ["-c" "http.followRedirects=false" "-c" "protocol.allow=never" "-c" (string-append "protocol." r.scheme ".allow=always")]
                            (if (setting-on? "migrations.SKIP_TLS_VERIFY" #f) ["-c" "http.sslVerify=false"] [])
                            (if (and (not way) (member r.scheme '("http" "https"))) ["-c" (string-append "http.curloptResolve=" (bare r.host) ":" n ":" (joined (map in-brackets found) ","))] [])
                            (if (string=? r.scheme "git") ["-c" (string-append "url.git://" (in-brackets (car found)) ":" n "/.insteadOf=git://" r.host (if r.port (string-append ":" n) "") "/")] [])
                            (if person? ["-c" "credential.helper=" "-c" (string-append "credential.helper=" helper)] [])))
           (env (append (if person? [(string-append "FORGERBIL_NAME=" r.user) (string-append "FORGERBIL_PASSWORD=" (or r.password ""))] [])
                        (if (string=? r.scheme "git") [(string-append "GIT_OVERRIDE_VIRTUAL_HOST=" r.host (if r.port (string-append ":" n) ""))] [])
                        (if (string=? r.scheme "ssh") ["GIT_SSH_VARIANT=ssh" (string-append "GIT_SSH_COMMAND=ssh -F /dev/null -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=20 -o HostKeyAlias=" (quoted (if (= port 22) (bare r.host) (string-append "[" (bare r.host) "]:" n))) " -o HostName=" (car found) " -o UserKnownHostsFile=" (quoted (known-hosts)) (if key (string-append " -o IdentitiesOnly=yes -i " (quoted key)) ""))] []))))
      (cond
       ((string? way) (values 128 way))
       (way
        (with-relay way (bare r.host) port found
          (lambda (address why)
            (let-values (((code words) (run-git directory (append options ["-c" (string-append "http.proxy=" address)] args) #f all-of env: env seconds: seconds until: until)))
              (values code (if (and (not (eqv? code 0)) (why)) (string-append words "\n" (why)) words))))))
       (else (run-git directory (append options args) #f all-of env: env seconds: seconds until: until))))))
(def (quoted s) (string-append "'" (rx-replace* "'" s "'\\\\''") "'"))
(def (known-hosts) (let (folder (setting "server.SSH_ROOT_PATH" (string-append (getenv "HOME" (scratch)) "/.ssh"))) (with-catch void (lambda () (create-directory* folder))) (string-append folder "/known_hosts")))
(def (said code words) (without-persons (string-append "exit status " (number->string code) " - " (string-trim words))))
