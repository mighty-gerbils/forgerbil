;;; mirrors.ss: bringing repositories here from other servers, keeping mirrors up to date, and pushing ours to other servers
;;; (services/repository/migrate.go, services/task, services/mirror, services/migrations/allowlist). A SECURITY BOUNDARY: who has an account can
;;; have this server ask any address. So a name is looked up first, all it leads to is held against [migrations] ALLOWED_DOMAINS,
;;; BLOCKED_DOMAINS and ALLOW_LOCALNETWORKS (only the public internet unless app.ini says otherwise), git is told to go to exactly those
;;; addresses, and it follows no redirects. All that again each time. Passwords are given to git by its environment, never as an argument.
;;; Nothing here asks another server inside a transaction. Callers ask who may.
(import :std/string/misc "../text/patterns" :std/encoding/hex :std/encoding/base64 (only-in :std/crypto/random random-bytes)
        "../template/value" "settings" "locale" "helpers" "db" (only-in "quota" enough-room!) "events" "git" "model" "glob" "sealed" (only-in "factors" secret-key) (only-in "web" log-line) (only-in "repo" after-push ref-commit) (only-in "issue-write" id-of now insert! feed!)
        "pushes" (only-in "language" count-languages!) (only-in "commits" first-of) "repositories" (only-in "repo-changes" wiki-path delete-repo!) (only-in "hook-sender" allowed-address? address-bytes addresses-of) "tasks" "mirror-rows")
(export #t)

;;; Settings

(def (mirrors-on?) (setting-on? "mirror.ENABLED" #t))
(def (new-pulls-off?) (or (not (mirrors-on?)) (setting-on? "mirror.DISABLE_NEW_PULL" #f) (setting-on? "repository.DISABLE_MIRRORS" #f)))
(def (new-pushes-off?) (or (not (mirrors-on?)) (setting-on? "mirror.DISABLE_NEW_PUSH" #f)))
(def (time-setting name default) (or (parse-duration (setting name "")) default))
(def (least-interval) (max (* 60 second) (time-setting "mirror.MIN_INTERVAL" (* 600 second))))
(def (usual-interval) (let ((n (time-setting "mirror.DEFAULT_INTERVAL" (* 8 3600 second))) (least (least-interval))) (if (< n least) (max least (* 8 3600 second)) n)))
(def (interval-of s) (let (n (parse-duration (string-trim s))) (and n (or (zero? n) (>= n (least-interval))) n))) ; => or #f: none, or too short
(def (seconds-for name default) (let (n (string->number (setting (string-append "git.timeout." name) ""))) (if (and (fixnum? n) (> n 0)) n default)))
(def (next-after interval) (if (zero? interval) 0 (+ (now) (quotient interval second))))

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
;; => the addresses to go to, or #f for a folder here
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
             (by-name? (lambda (l) (ormap (lambda (p) (let (m (glob p)) (and m (m (string-downcase host)) #t))) l))))
        (when (null? found) (no-address! 'unknown host))
        (when (or (by-name? blocked) (ormap (lambda (a) (allowed-address? host a blocked)) found)) (no-address! 'blocked host))
        (unless (or (by-name? named) (andmap (lambda (a) (allowed-address? host a allowed)) found)) (no-address! 'blocked host))
        found)))))
(def (bare host) (if (string-prefix? "[" host) (substring host 1 (- (string-length host) 1)) host))
(def (in-brackets a) (if (string-index a #\:) (string-append "[" a "]") a))

;;; Git, talking to another server

(def helper "!f() { test \"$1\" = get && printf 'username=%s\\npassword=%s\\n' \"$FORGERBIL_NAME\" \"$FORGERBIL_PASSWORD\"; }; f")
;; found: what allowed-remote! gave. => git's exit code and what it said. until: (lambda () …), asked now and then: stop?
(def (git-away directory r found args seconds until: (until #f) key: (key #f))
  (using (r :- remote)
    (let* ((port (or r.port (cdr (assoc r.scheme '(("http" . 80) ("https" . 443) ("git" . 9418) ("ssh" . 22) ("file" . 0)))))) (n (number->string port)) (person? (and r.user (member r.scheme '("http" "https"))))
           (options (append ["-c" "http.followRedirects=false" "-c" "protocol.allow=never" "-c" (string-append "protocol." r.scheme ".allow=always")]
                            (if (setting-on? "migrations.SKIP_TLS_VERIFY" #f) ["-c" "http.sslVerify=false"] [])
                            (if (member r.scheme '("http" "https")) ["-c" (string-append "http.curloptResolve=" (bare r.host) ":" n ":" (joined (map in-brackets found) ","))] [])
                            (if (string=? r.scheme "git") ["-c" (string-append "url.git://" (in-brackets (car found)) ":" n "/.insteadOf=git://" r.host (if r.port (string-append ":" n) "") "/")] [])
                            (if person? ["-c" "credential.helper=" "-c" (string-append "credential.helper=" helper)] [])))
           (env (append (if person? [(string-append "FORGERBIL_NAME=" r.user) (string-append "FORGERBIL_PASSWORD=" (or r.password ""))] [])
                        (if (string=? r.scheme "git") [(string-append "GIT_OVERRIDE_VIRTUAL_HOST=" r.host (if r.port (string-append ":" n) ""))] [])
                        (if (string=? r.scheme "ssh") ["GIT_SSH_VARIANT=ssh" (string-append "GIT_SSH_COMMAND=ssh -F /dev/null -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=20 -o HostKeyAlias=" (bare r.host) " -o HostName=" (car found) " -o UserKnownHostsFile=" (quoted (known-hosts)) (if key (string-append " -o IdentitiesOnly=yes -i " (quoted key)) ""))] []))))
      (run-git directory (append options args) #f all-of env: env seconds: seconds until: until))))
(def (quoted s) (string-append "'" (rx-replace* "'" s "'\\\\''") "'"))
(def (known-hosts) (let (folder (setting "server.SSH_ROOT_PATH" (string-append (getenv "HOME" "/tmp") "/.ssh"))) (with-catch void (lambda () (create-directory* folder))) (string-append folder "/known_hosts")))
(def (said code words) (without-persons (string-append "exit status " (number->string code) " - " (string-trim words))))

;; the wiki that lies beside a repository elsewhere, when there is one that can be read
(def (wiki-beside directory r found)
  (using (r :- remote)
    (let (start (if (string-suffix? ".git" r.path) (substring r.path 0 (- (string-length r.path) 4)) r.path))
      (ormap (lambda (end)
               (let (there (make-remote r.scheme r.user r.password r.host r.port (string-append start end)))
                 (let-values (((code _) (git-away directory there found ["ls-remote" "-q" "--heads" "--" (remote->url there 'name)] 20))) (and (eqv? code 0) there))))
             '(".wiki.git" ".git/wiki")))))
;; path: a folder that isn't there yet. => #f, or why it couldn't be copied
(def (copy-from! r found path seconds until)
  (let-values (((code words) (git-away (absolute (repositories)) r found ["clone" "-c" "http.followRedirects=false" "--mirror" "--quiet" "--template=" "--" (remote->url r 'name) (absolute path)] seconds until: until)))
    (if (eqv? code 0) #f (string-append "Clone: " (said code words)))))
;; the branch it begins with; one that is there. => a name, or #f: it is empty
(def (choose-home! path)
  (let* ((names (ref-names (all-refs path) "refs/heads/")) (head (string-trim (or (git-text path "symbolic-ref" "--short" "HEAD") ""))) (home (cond ((null? names) #f) ((find (cut member <> names) [head (usual-branch) "master" "main"])) (else (car names)))))
    (when (and home (not (string=? home head))) (git-text path "symbolic-ref" "HEAD" (string-append "refs/heads/" home)))
    home))
;; a mirror fetches tags too, a copy forgets where it came from
(def (settle-config! path mirror?)
  (if mirror? (git-text path "config" "--add" "remote.origin.fetch" "+refs/tags/*:refs/tags/*") (git-text path "config" "--remove-section" "remote.origin")))

;;; Taking one over. given: a procedure, (given "mirror") => a text, #t or #f: description private mirror wiki interval

;; the rows and an empty folder, so that there is something to look at meanwhile (status 1). also: (lambda (repo) …), in the same transaction
(def (place-for! doer owner name r service given also)
  (check-repo-name! name)
  (unless (or (on? (hash-ref doer 'is_admin)) (room-for-repo? owner)) (fault! 'limit (most-repos owner)))
  (check-free! owner name)
  (let ((mirror? (and (given "mirror") #t)) (private? (or (and (given "private") #t) (always-private?))) (place (folder-of owner name)))
    (with-folder-aside
     (lambda (aside)
       (new-folder! aside "sha1" (usual-branch)) (finish-folder! aside #f)
       (let (moved? #f)
         (with-catch
          (lambda (e) (when moved? (with-catch void (lambda () (remove-folder! place)))) (raise e))
          (lambda ()
            (in-transaction
             (lambda ()
               (let (repo (repo-rows! doer owner name (if mirror? (first-units "DEFAULT_MIRROR_REPO_UNITS" '(1 2 4 5 8 9)) (first-units "DEFAULT_REPO_UNITS" '(1 2 3 4 5 8 9 10))) 'description (or (given "description") "") 'is_private (if private? 1 0) 'is_mirror (if mirror? 1 0)
                                      'is_empty 1 'status 1 'original_url (remote->url r #f) 'original_service_type service 'default_branch (usual-branch) 'wiki_branch (usual-branch) 'is_fsck_enabled (if mirror? 0 1) 'object_format_name "sha1"
                                      'close_issues_via_commit_in_any_branch (if (setting-on? "repository.DEFAULT_CLOSE_ISSUES_VIA_COMMITS_IN_ANY_BRANCH" #f) 1 0)))
                 (also repo)
                 (let (folder (path-directory place)) (unless (file-exists? folder) (create-directory folder)))
                 (rename-file aside place) (set! moved? #t)
                 repo))))))))))
;; the work itself: takes minutes. => #f, or why not. until: stop?
(def (bring! doer repo r given until)
  (let* ((owner (user-by-id (hash-ref repo 'owner_id))) (found (allowed-remote! r doer #f)) (mirror? (on? (hash-ref repo 'is_mirror))) (interval (or (interval-of (or (given "interval") "")) (usual-interval))) (seconds (seconds-for "MIGRATE" 600)))
    (with-folder-aside
     (lambda (aside)
       (with-folder-aside
        (lambda (aside-wiki)
          (or (copy-from! r found aside seconds until)
              (let* ((home (choose-home! aside)) (there (and (given "wiki") (wiki-beside (absolute (repositories)) r found))) (wiki? (and there (not (copy-from! there found aside-wiki seconds until)))) (wiki-home (and wiki? (choose-home! aside-wiki)))
                     (format (string-trim (or (git-text aside "rev-parse" "--show-object-format") "sha1"))) (shown (shown? (on? (hash-ref repo 'is_private)) owner)))
                (settle-config! aside mirror?) (finish-folder! aside shown) (when wiki? (settle-config! aside-wiki mirror?) (finish-folder! aside-wiki shown))
                (and (until) "canceled")
                (let ((done (swap-in! repo aside (and wiki? aside-wiki) home wiki-home format (and mirror? (cons r interval)))))
                  (cond
                   ((not done) "The repository has gone meanwhile.")
                   (else
                    (after-push done owner) (tags-known! done) ; with rows for branches and tags, but nobody is told of them; nor, as in Forgejo, does the feed tell of what was brought along
                    (in-transaction (lambda () (announced! doer (repo-by-id (id-of repo)))))
                    (languages! done) #f)))))))))))
(def (languages! repo) (with-catch (lambda (e) (log-line "error: languages: " (call-with-output-string (cut display-exception e <>)))) (lambda () (count-languages! repo (repo-path repo)))))
(def (swap-in! repo aside aside-wiki home wiki-home format mirror)
  (let* ((path (repo-path repo)) (wiki (wiki-path repo)) (old (string-append (repositories) "/.forgerbil-gone-" (hex-encode (random-bytes 12)))) (size (folder-size aside)) (moves []) (move! (lambda (from to) (rename-file from to) (set! moves (cons (cons from to) moves)))))
    (let (new (with-catch
               (lambda (e) (for-each (lambda (m) (with-catch void (lambda () (rename-file (cdr m) (car m))))) moves) (raise e))
               (lambda ()
                 (in-transaction
                  (lambda ()
                    (let (now-is (repo-by-id (id-of repo)))
                      (and now-is (being-made? now-is) (string=? (repo-path now-is) path)
                           (begin
                             (run! "UPDATE repository SET status = 0, is_empty = ?, default_branch = ?, wiki_branch = ?, object_format_name = ?, size = ?, git_size = ? WHERE id = ?" (if home 0 1) (or home (usual-branch)) (or wiki-home (usual-branch)) format size size (id-of repo))
                             (when mirror
                               (run! "DELETE FROM mirror WHERE repo_id = ?" (id-of repo))
                               (let (id (insert! "mirror" 'repo_id (id-of repo) 'interval (cdr mirror) 'enable_prune 1 'updated_unix (now) 'next_update_unix (next-after (cdr mirror)) 'lfs_enabled 0 'lfs_endpoint "" 'encrypted_remote_address #f))
                                 (run! "UPDATE mirror SET encrypted_remote_address = ? WHERE id = ?" (seal-remote id (car mirror)) id)))
                             (move! path old) (move! aside path)
                             (when aside-wiki (unless (in-the-way? wiki) (move! aside-wiki wiki)))
                             #t))))))))
      (when new (forget-folder! path) (with-catch void (lambda () (remove-folder! old))) (repo-by-id (id-of repo))))))

;;; In the background: rows of Forgejo's table task

(def (json-sealed name id s) (let (b (base64-encode (seal (secret-key) "migrate_repo_task" (string-append "payload_content:" name) id s))) (rx-replace "=+$" b "")))
(def (json-unsealed name id s)
  (and (string? s) (not (string=? s "")) (unseal (secret-key) "migrate_repo_task" (string-append "payload_content:" name) id (base64-decode (string-append s (make-string (modulo (- (string-length s)) 4) #\=))))))
(def (payload r name service given id)      ; id: the task's, or #f when all is done: then nothing secret stays
  (let (yes (lambda (k) (and (given k) #t)))
    (go-json
     (list->vector
      (append ["clone_addr" (remote->url r #f)] (if id ["clone_addr_encrypted" (json-sealed "clone_addr_encrypted" id (remote->url r 'all))] []) ["auth_username" (or (remote-user r) "")]
              (if id ["auth_password_encrypted" (json-sealed "auth_password_encrypted" id (or (remote-password r) "")) "auth_token_encrypted" (json-sealed "auth_token_encrypted" id "")] [])
              ["uid" 0 "repo_name" name "mirror" (yes "mirror") "lfs" #f "lfs_endpoint" "" "private" (or (yes "private") (always-private?)) "description" (or (given "description") "") "OriginalURL" (remote->url r #f) "GitServiceType" service "Wiki" (yes "wiki") "Issues" #f "Milestones" #f "Labels" #f
                     "Releases" #f "Comments" #f "PullRequests" #f "ReleaseAssets" #f "MigrateToRepoID" 0 "mirror_interval" (or (given "interval") "")])))))
;; => the repository's row, with status 1; the work begins
(def (take-over! doer owner name r service given)
  (allowed-remote! r doer #f) (enough-room! owner "size:repos:all")
  (let* ((task #f)
         (repo (place-for! doer owner name r service given
                 (lambda (repo)
                   (set! task (insert! "task" 'doer_id (id-of doer) 'owner_id (id-of owner) 'repo_id (id-of repo) 'type 0 'status 0 'start_time 0 'end_time 0 'payload_content "" 'message "" 'created (now)))
                   (run! "UPDATE task SET payload_content = ? WHERE id = ?" (payload r name service given task) task)))))
    (put-in-line! takings task) repo))
(def (task-row id) (row "SELECT * FROM task WHERE id = ?" id))
(def (run-taking! id)
  (let* ((t (task-row id)) (repo (and t (repo-by-id (hash-ref t 'repo_id)))) (doer (and t (user-by-id (hash-ref t 'doer_id)))))
    (when (and t repo doer (being-made? repo) (memv (hash-ref t 'status) '(0 1)))
      (run! "UPDATE task SET status = 1, start_time = ?, message = '' WHERE id = ?" (now) id)
      (let* ((o (task-options t)) (secret (json-unsealed "clone_addr_encrypted" id (hash-ref o "clone_addr_encrypted" #f))) (r (and secret (parse-remote secret)))
             (given (lambda (k) (hash-ref o (cond ((assoc k '(("wiki" . "Wiki") ("interval" . "mirror_interval"))) => cdr) (else k)) #f)))
             (until (lambda () (not (eqv? 1 (value "SELECT status FROM task WHERE id = ?" id)))))
             (why (cond ((not r) "The address can't be read: SECRET_KEY has changed.")
                        (else (with-catch (lambda (e) (if (fault-of-address? e) (address-words (fault-of-address-kind e)) (begin (log-line "error: taking over " (repo-link repo) ": " (call-with-output-string (cut display-exception e <>))) "Something went wrong on this server; its log says what.")))
                                (lambda () (bring! doer repo r given until)))))))
        (cond
         ((not why) (run! "UPDATE task SET status = 4, end_time = ?, payload_content = ? WHERE id = ?" (now) (payload r (hash-ref repo 'name) (hash-ref o "GitServiceType" 1) given #f) id))
         (else (run! "UPDATE task SET status = 3, end_time = ?, message = ? WHERE id = ? AND status = 1" (now) (why-words why) id)))))))
(def (wrong-password? why) (ormap (cut text-at why <>) '("Authentication failed" "Bad credentials" "could not read Username" "could not read Password")))
(def (why-words why) (cond ((wrong-password? why) (string-append "authentication failed: " why)) ((text-at why "fatal:") (string-append "migration failed: " why)) (else why)))
(def (address-words kind) (tr-text (case kind ((protocol) "repo.mirror_address_protocol_invalid") ((local) "repo.migrate.permission_denied") ((path) "repo.migrate.invalid_local_path") ((blocked) "repo.migrate.permission_denied_blocked") ((credentials) "migrate.form.error.url_credentials") (else "repo.mirror_address_url_invalid"))))
(def (try-again! repo) (let (t (task-of repo)) (when (and t (being-made? repo) (eqv? 3 (hash-ref t 'status))) (run! "UPDATE task SET status = 0, message = '' WHERE id = ? AND status = 3" (id-of t)) (put-in-line! takings (id-of t)))))
(def (give-up! repo) (let (t (task-of repo)) (when t (run! "UPDATE task SET status = 3, message = 'canceled' WHERE id = ? AND status IN (0, 1)" (id-of t)))))
;; for who waits for the answer: => the new row; raises (cons 'why words) when it can't be brought
(def (take-over-now! doer owner name r service given)
  (allowed-remote! r doer #f) (enough-room! owner "size:repos:all")
  (let* ((repo (place-for! doer owner name r service given void)) (gone! (lambda () (with-catch (lambda (e) (log-line "error: what was begun of " (repo-link repo) " can't be removed")) (lambda () (run! "UPDATE repository SET status = 0 WHERE id = ?" (id-of repo)) (delete-repo! doer (repo-by-id (id-of repo)))))))
         (why (with-catch (lambda (e) (gone!) (raise e)) (lambda () (bring! doer repo r given false)))))
    (when why (gone!) (raise (cons 'why why)))
    (repo-by-id (id-of repo))))

;;; Lines of work

(defstruct line (items lock bell) final: #t)
(def (new-line) (make-line [] (make-mutex 'line) (make-condition-variable 'line)))
(def (put-in-line! l x) (mutex-lock! (line-lock l)) (unless (member x (line-items l)) (set! (line-items l) (append (line-items l) [x]))) (condition-variable-signal! (line-bell l)) (mutex-unlock! (line-lock l)))
(def (next-in-line! l)
  (mutex-lock! (line-lock l))
  (if (null? (line-items l)) (begin (mutex-unlock! (line-lock l) (line-bell l)) (next-in-line! l)) (let (x (car (line-items l))) (set! (line-items l) (cdr (line-items l))) (mutex-unlock! (line-lock l)) x)))
(def (work-on! l work) (spawn (lambda () (let loop () (let (x (next-in-line! l)) (with-catch (lambda (e) (log-line "error: a mirror: " (call-with-output-string (cut display-exception e <>)))) (lambda () (work x))) (loop))))))
(def takings (new-line)) (def pulls (new-line)) (def pushings (new-line))
(def at-once (make-hash-table))             ; a repository isn't worked on twice at once
(def at-once-lock (make-mutex 'at-once))
(def (alone key work)                       ; => what work gives, or #f when it is being done already
  (if (with-lock at-once-lock (lambda () (and (not (hash-ref at-once key #f)) (begin (hash-put! at-once key #t) #t))))
    (unwind-protect (work) (with-lock at-once-lock (lambda () (hash-remove! at-once key)))) #f))
(def (start-mirrors!)
  (for-each (lambda (r) (put-in-line! takings (id-of r))) (rows "SELECT id FROM task WHERE type = 0 AND status IN (0, 1) ORDER BY id")) ; what a stop has interrupted
  (for-each (lambda (_) (work-on! takings run-taking!) (work-on! pulls pull-mirror!) (work-on! pushings push-mirror!)) (iota 2)))
(define-task! "update_mirrors" #t "@every 10m"
  (lambda ()
    (when (mirrors-on?)
      (let ((most (lambda (key) (or (string->number (setting (string-append "cron.update_mirrors." key) "50")) 50))))
        (for-each (lambda (r) (put-in-line! pulls (hash-ref r 'repo_id)))
                  (first-of (rows "SELECT m.repo_id FROM mirror m JOIN repository r ON r.id = m.repo_id WHERE m.next_update_unix <= ? AND m.next_update_unix <> 0 AND r.is_archived = 0 AND r.status = 0 ORDER BY m.updated_unix LIMIT 1000" (now)) (most "PULL_LIMIT")))
        (for-each (lambda (r) (put-in-line! pushings (id-of r)))
                  (first-of (rows (string-append "SELECT p.id FROM push_mirror p JOIN repository r ON r.id = p.repo_id WHERE p.last_update + (p.\"interval\" / 1000000000) <= ? AND p.\"interval\" <> 0 AND r.is_archived = 0 ORDER BY p.last_update LIMIT 1000") (now)) (most "PUSH_LIMIT")))))))

;;; Pulling. => #t when it is up to date now

(def (pull-later! repo) (put-in-line! pulls (id-of repo)))
(def (pull-mirror! id) (alone (cons 'pull id) (lambda () (let* ((repo (repo-by-id id)) (m (and repo (mirror-of repo)))) (and m (not (being-made? repo)) (not (on? (hash-ref repo 'is_archived))) (pull! repo m))))))
(def (pull! repo m)
  (let* ((directory (repo-path repo)) (owner (user-by-id (hash-ref repo 'owner_id))) (r (mirror-remote m directory)) (full (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name)))
         (failed (lambda (words) (log-line "error: the mirror " full ": " words) (notice! (string-append "Failed to update mirror repository '" full "': " words) 1) (run! "UPDATE mirror SET updated_unix = ? WHERE id = ?" (now) (id-of m)) #f)))
    (with-catch
     (lambda (e) (failed (if (fault-of-address? e) (address-words (fault-of-address-kind e)) (call-with-output-string (cut display-exception e <>)))))
     (lambda ()
       (if (not r) (failed "its address can't be read")
         (let ((found (allowed-remote! r owner #f)) (before (all-refs directory)) (seconds (seconds-for "MIRROR" 300)))
           (keep-remote! m repo r)
           (let-values (((code words) (fetch! directory r found (on? (hash-ref m 'enable_prune)) seconds)))
             (if (not (eqv? code 0)) (failed (said code words))
               (let* ((changes (ref-changes before (all-refs directory))) (wiki (wiki-path repo)))
                 (when (in-the-way? wiki)
                   (let (w (remote-of-config wiki "origin"))
                     (when (and w (equal? (remote-host w) (remote-host r)) (equal? (remote-scheme w) (remote-scheme r)))
                       (let-values (((code words) (fetch! wiki (make-remote (remote-scheme w) (remote-user r) (remote-password r) (remote-host w) (remote-port w) (remote-path w)) found #t seconds)))
                         (unless (eqv? code 0) (log-line "error: the wiki of the mirror " full ": " (said code words)))))))
                 (pulled! owner repo directory changes)
                 (run! "UPDATE mirror SET updated_unix = ?, next_update_unix = ? WHERE id = ?" (now) (next-after (or (value "SELECT \"interval\" FROM mirror WHERE id = ?" (id-of m)) 0)) (id-of m))
                 #t)))))))))
(def (fetch! directory r found prune? seconds)
  (let* ((ask (lambda () (git-away directory r found (append ["fetch"] (if prune? ["--prune"] []) ["--tags" "origin"]) seconds))))
    (let-values (((code words) (ask)))
      (if (or (eqv? code 0) (not (ormap (cut text-at words <>) '("reference broken" "unable to resolve reference" "not our ref" "but expected" ".lock")))) (values code words)
        (begin (git-away directory r found ["remote" "prune" "origin"] seconds) (ask))))))   ; once more without what is in the way
;; the address sealed in the row, git's config without the password
(def (keep-remote! m repo r)
  (let ((url (remote->url r 'name)) (directory (repo-path repo)))
    (unless (u8vector? (hash-ref m 'encrypted_remote_address)) (run! "UPDATE mirror SET encrypted_remote_address = ? WHERE id = ?" (seal-remote (id-of m) r) (id-of m)))
    (unless (equal? url (string-trim (or (git-text directory "config" "--get" "remote.origin.url") ""))) (surely! (git-text directory "config" "--replace-all" "remote.origin.url" url) "keep the address"))
    (unless (equal? "false" (string-trim (or (git-text directory "config" "--get" "http.followRedirects") ""))) (git-text directory "config" "--replace-all" "http.followRedirects" "false"))))
;; what follows: branches and tags as rows, the feed, webhooks. Commits of others close no issues here
(def (pulled! owner repo directory changes)
  (forget-folder! directory)
  (let ((changes (filter (lambda (c) (or (string-prefix? "refs/heads/" (car c)) (string-prefix? "refs/tags/" (car c)))) changes)) (size (folder-size directory)))
    (after-push repo owner) (languages! repo)
    (run! "UPDATE repository SET size = ? + coalesce(lfs_size, 0), git_size = ? WHERE id = ?" size size (id-of repo))
    (let (repo (repo-by-id (id-of repo)))
      (for-each
       (lambda (c)
         (with ([ref old new] c)
           (let* ((tag? (string-prefix? "refs/tags/" ref)) (head (and new (read-commit directory new))) (own (if tag? (string-trim (or (git-text directory "rev-parse" "--verify" "--quiet" "--end-of-options" ref) (or new ""))) new))
                  (ids (if (and old new) (filter object-id? (string-split (or (git-text directory "rev-list" "--max-count=1000" (string-append old ".." new) "--") "") #\newline)) [])))
             (load-commits! directory (first-of ids 50))
             (let (shown (map (cut read-commit directory <>) (first-of ids (or (string->number (setting "ui.FEED_MAX_COMMIT_NUM" "5")) 5))))
               (in-transaction
                (lambda ()
                  (when tag? (tag-kept! repo directory ref new))
                  (cond
                   ((and new (not old)) (feed! owner repo 'code 18 (pulled-data directory repo [] #f #f 0) 0 ref) (tell! owner repo 'push ref #f own [] new "") (feed! owner repo 'code 19 "" 0 ref) (tell! owner repo 'create ref own))
                   ((not new) (feed! owner repo 'code 20 "" 0 ref) (tell! owner repo 'delete ref))
                   (head (feed! owner repo 'code 18 (pulled-data directory repo shown head old (length ids)) 0 ref) (tell! owner repo 'push ref old new ids new (compare-path repo old new)))))))
           (when (and old new (string-prefix? "refs/heads/" (car c))) (look-again! repo (substring ref 11 (string-length ref)))))))
       changes)
      (let (newest (string->number (string-trim (or (git-text directory "for-each-ref" "--count=1" "--sort=-committerdate" "--format=%(committerdate:unix)" "refs/heads/") ""))))
        (when newest (run! "UPDATE repository SET updated_unix = ? WHERE id = ?" newest (id-of repo)))))))
(def (look-again! repo branch) (for-each (lambda (pr) (later (lambda () (look-at-pull! pr)))) (open-pulls "base" (id-of repo) branch)))
(def (pulled-data directory repo commits head old n)
  (go-json (vector "Commits" (if head (map (cut commit-data directory <>) commits) []) "HeadCommit" (if head (commit-data directory head) (void)) "CompareURL" (if head (compare-path repo old (commit-hash head)) "") "Len" n)))
(def (tag-kept! repo directory ref new)     ; its row among the releases, as after a push
  (let* ((name (substring ref 10 (string-length ref))) (release (row "SELECT * FROM release WHERE repo_id = ? AND lower_tag_name = ?" (id-of repo) (string-downcase name))))
    (cond
     ((and new (read-commit directory new))
      (let-values (((words author at count own?) (tag-facts directory ref new)))
        (if release (run! "UPDATE release SET sha1 = ?, created_unix = ?, num_commits = ?, is_draft = 0 WHERE id = ?" new at count (id-of release)) (tag-row! repo name author "" new count words at))))
     (release (if (on? (hash-ref release 'is_tag)) (run! "DELETE FROM release WHERE id = ?" (id-of release)) (run! "UPDATE release SET is_draft = 1, num_commits = 0, sha1 = '' WHERE id = ?" (id-of release)))))))

;; what an administrator of the repository sets
(def (set-mirror! repo r u interval prune?) ; r: a new address, or #f
  (when r (allowed-remote! r u #f))
  (let (m (mirror-of repo))
    (when r
      (keep-remote! m repo r)
      (let (wiki (wiki-path repo))
        (when (and (in-the-way? wiki) (string-suffix? ".git" (remote-path r))) (git-text wiki "config" "--replace-all" "remote.origin.url" (let (url (remote->url r 'name)) (string-append (substring url 0 (- (string-length url) 4)) ".wiki.git"))))))
    (run! "UPDATE mirror SET \"interval\" = ?, enable_prune = ?, next_update_unix = ? WHERE id = ?" interval (if prune? 1 0) (next-after interval) (id-of m))
    (when r (run! "UPDATE mirror SET encrypted_remote_address = ? WHERE id = ?" (seal-remote (id-of m) r) (id-of m)))))
(def (convert-mirror! repo)                 ; a repository like any other from now on
  (for-each (lambda (path) (when (in-the-way? path) (git-text path "config" "--remove-section" "remote.origin"))) [(repo-path repo) (wiki-path repo)])
  (in-transaction (lambda () (run! "UPDATE repository SET is_mirror = 0, updated_unix = ? WHERE id = ?" (now) (id-of repo)) (run! "DELETE FROM mirror WHERE repo_id = ?" (id-of repo)))))

;;; Pushing. The remote with its password is in git's config, as Forgejo has it

(def (push-mirror-by repo column x) (row (string-append "SELECT * FROM push_mirror WHERE repo_id = ? AND " column " = ?") (id-of repo) x))
(def (branches-in filter*) (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split filter* #\,))))
(def (good-filter? s) (and (<= (string-length s) 2048) (andmap (lambda (b) (rx-find "^[^\\s[:cntrl:]~^:?\\[\\\\]+$" b)) (branches-in s))))
(def (push-specs filter*) (append (let (l (branches-in filter*)) (if (null? l) ["+refs/heads/*:refs/heads/*"] (map (lambda (b) (string-append "+refs/heads/" b ":refs/heads/" b)) l))) ["+refs/tags/*:refs/tags/*"]))
(def (set-specs! path name filter*)
  (git-text path "config" "--unset-all" (string-append "remote." name ".push"))
  (for-each (lambda (s) (surely! (git-text path "config" "--add" (string-append "remote." name ".push") s) "keep what to push")) (push-specs filter*)))
(def (add-remote! path name r filter*)
  (surely! (git-text path "config" "--replace-all" (string-append "remote." name ".url") (remote->url r 'all)) "keep the address")
  (when (null? (branches-in filter*)) (git-text path "config" "--replace-all" (string-append "remote." name ".mirror") "true"))
  (set-specs! path name filter*))
(def (new-key-pair)                         ; => the public one, the private one; as OpenSSH writes them
  (let (folder (string-append "/tmp/forgerbil-key-" (hex-encode (random-bytes 12))))
    (create-directory [path: folder permissions: #o700])
    (unwind-protect
     (let (port (open-process [path: "ssh-keygen" arguments: ["-q" "-t" "ed25519" "-N" "" "-C" "" "-f" (string-append folder "/key")] stdout-redirection: #f stdin-redirection: #f]))
       (unless (zero? (process-status port)) (error "ssh-keygen made no key")) (close-port port)
       (values (string-append (string-trim (read-text (string-append folder "/key.pub"))) "\n") (read-text (string-append folder "/key"))))
     (remove-folder! folder))))
;; => its row
(def (add-push-mirror! u repo r interval on-commit? filter* ssh?)
  (let* ((found (allowed-remote! r u #t)) (name (string-append "remote_mirror_" (hex-encode (random-bytes 8)))) (wiki (wiki-path repo)) (there (and (in-the-way? wiki) (not (string=? (remote-scheme r) "ssh")) (wiki-beside (repo-path repo) r found))))
    (let-values (((public private) (if ssh? (new-key-pair) (values "" #f))))
      (add-remote! (repo-path repo) name r filter*) (when there (add-remote! wiki name there ""))
      (in-transaction
       (lambda ()
         (let (id (insert! "push_mirror" 'repo_id (id-of repo) 'remote_name name 'remote_address (remote->url r #f) 'branch_filter filter* 'public_key public 'private_key #f 'sync_on_commit (if on-commit? 1 0) 'interval interval 'created_unix (now) 'last_update 0 'last_error ""))
           (when private (run! "UPDATE push_mirror SET private_key = ? WHERE id = ?" (seal (secret-key) "pushmirror" "private_key" id private) id))
           (row "SELECT * FROM push_mirror WHERE id = ?" id)))))))
(def (set-push-mirror! repo m interval filter*)
  (unless (string=? filter* (text (hash-ref m 'branch_filter))) (set-specs! (repo-path repo) (hash-ref m 'remote_name) filter*))
  (run! "UPDATE push_mirror SET \"interval\" = ?, branch_filter = ? WHERE id = ?" interval filter* (id-of m)) (put-in-line! pushings (id-of m)))
(def (remove-push-mirror! repo m)
  (run! "DELETE FROM push_mirror WHERE id = ? AND repo_id = ?" (id-of m) (id-of repo))
  (for-each (lambda (path) (when (in-the-way? path) (git-text path "config" "--remove-section" (string-append "remote." (hash-ref m 'remote_name))))) [(repo-path repo) (wiki-path repo)]))

(def (push-mirror! id)
  (alone (cons 'push id)
    (lambda ()
      (let* ((m (row "SELECT * FROM push_mirror WHERE id = ?" id)) (repo (and m (repo-by-id (hash-ref m 'repo_id)))))
        (and repo (not (being-made? repo))
             (let (why (with-catch (lambda (e) (if (fault-of-address? e) (address-words (fault-of-address-kind e)) (begin (log-line "error: a push mirror: " (call-with-output-string (cut display-exception e <>))) "Unexpected error")))
                         (lambda () (or (push-to! repo m (repo-path repo) #t) (let (wiki (wiki-path repo)) (and (in-the-way? wiki) (remote-of-config wiki (hash-ref m 'remote_name)) (push-to! repo m wiki #f)))))))
               (run! "UPDATE push_mirror SET last_error = ?, last_update = ? WHERE id = ?" (or why "") (now) id) (not why)))))))
(def (push-to! repo m path code?)           ; => #f, or why it failed
  (let* ((name (hash-ref m 'remote_name)) (r (remote-of-config path name)) (owner (user-by-id (hash-ref repo 'owner_id))) (ssh? (not (string=? (text (hash-ref m 'public_key)) ""))))
    (if (not r) "Unexpected error"
      (let (found (allowed-remote! r owner #t))
        (git-text path "config" "--unset-all" (string-append "remote." name ".fetch")) ; older Forgejos wrote one: it would bring back what was pushed
        (with-key (and ssh? (or (unseal (secret-key) "pushmirror" "private_key" (id-of m) (or (hash-ref m 'private_key) (u8vector))) (error "the key can't be read")))
          (lambda (key)
            (let-values (((code words) (git-away path r found ["push" "-f" "--mirror" "--" name] (seconds-for "MIRROR" 300) key: key)))
              (if (eqv? code 0) #f (string-append "push failed: " (without-persons (string-trim words)))))))))))
(def (with-key private use)
  (if (not private) (use #f)
    (let (path (string-append "/tmp/forgerbil-key-" (hex-encode (random-bytes 12))))
      (unwind-protect
       (begin (call-with-output-file [path: path permissions: #o600 create: #t] (lambda (out) (display private out))) (use path))
       (with-catch void (lambda () (delete-file path)))))))
;; what is pushed here goes on at once, where that is wanted
(listen!
 (lambda (u repo kind more)
   (when (and (memq kind '(push create delete)) (mirrors-on?))
     (let (l (rows "SELECT id FROM push_mirror WHERE repo_id = ? AND sync_on_commit = 1" (id-of repo)))
       (unless (null? l) (after-commit! (lambda () (for-each (lambda (r) (put-in-line! pushings (id-of r))) l))))))))
