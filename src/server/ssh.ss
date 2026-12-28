;;; ssh.ss: git over SSH. OpenSSH's sshd speaks the protocol (a security boundary: none of that is ours); it is started with settings
;;; made here from app.ini, with Forgejo's own host keys. It knows no accounts, passwords or key files: tools/forgerbil-ssh asks this
;;; server whose a key is, and what a session may do, at /api/internal/ssh/…, with a secret made at each start (cmd/serv.go,
;;; routers/private/serv.go). The script then runs the one git command it is told, and says when a push is over.
(import (only-in "lfs" lfs-on? lfs-token) :std/error :std/io :std/os/process :std/string/misc "../text/patterns" :std/encoding/hex :std/encoding/base64 (only-in :std/crypto/random random-bytes) (only-in :std/crypto/digest sha256)
        "../template/value" "settings" "helpers" "db" "git" (only-in "places" beside own-name program-at scratch) (only-in "git-hooks" own-hooks?) "model" "web" "repo" "protection" "pushes" (only-in "password" same?) (only-in "repositories" push-maker))
(export start-ssh! stop-ssh! ssh-call)

(def (folder) (string-append (scratch) "/forgerbil-ssh"))
(def script (beside "FORGERBIL_SSH" "libexec/forgerbil/forgerbil-ssh" "/usr/local/bin/forgerbil-ssh"))
(def daemon (getenv "FORGERBIL_SSHD" (program-at "/usr/sbin/sshd")))
(def keygen (getenv "FORGERBIL_SSH_KEYGEN" (program-at "/usr/bin/ssh-keygen")))
(def secret #f)                            ; #f: no SSH here, and nothing is answered

;;; What the script asks

(def (ssh-call rq what)
  (let* ((s (if (and secret (equal? (rq-method rq) "POST")) (with-catch (lambda (_) "") (lambda () (utf8->string (read-body rq 1048576)))) "")) (end (or (string-index s #\newline) 0)))
    (if (not (and secret (same? (substring s 0 end) secret))) (not-found rq)
      (let (rest (substring s (+ end 1) (string-length s)))
        (plain 200 (cond ((string=? what "key") (key-line rest)) ((string=? what "serve") (serve-line rest)) ((string=? what "done") (done-line rest)) (else "")))))))
(def (first-lines text most)                  ; the last takes the rest
  (let loop ((s text) (n most) (out []))
    (let (i (and (> n 1) (string-index s #\newline))) (if i (loop (substring s (+ i 1) (string-length s)) (- n 1) (cons (substring s 0 i) out)) (reverse (cons (if (string-suffix? "\n" s) (substring s 0 (- (string-length s) 1)) s) out))))))

;; "type\nbase64" => a line of authorized_keys, or nothing. The fingerprint finds it, the whole key has to be the same.
(def (fingerprint data) (string-append "SHA256:" (rx-replace "=+$" (base64-encode (sha256 (with-catch (lambda (_) (u8vector)) (lambda () (base64-decode data))))) "")))
(def (key-line rest)
  (let* ((l (first-lines rest 2)) (type (car l)) (data (if (pair? (cdr l)) (cadr l) "")))
    (if (not (and (rx-find "^[a-z0-9@.-]{1,80}$" type) (<= (string-length data) 20000) (rx-find "^[A-Za-z0-9+/]+=*$" data))) ""
      (let (found (find (lambda (r) (let (w (string-split (string-trim (text (hash-ref r 'content))) #\space)) (and (>= (length w) 2) (string=? (car w) type) (string=? (cadr w) data))))
                        (rows "SELECT id, content FROM public_key WHERE type IN (1, 2) AND fingerprint = ?" (fingerprint data))))
        (if found (string-append "restrict,environment=\"FORGERBIL_KEY=" (number->string (hash-ref found 'id)) "\" " type " " data "\n") "")))))

(defstruct refusal (words))
(def (no! . words) (raise (make-refusal (string-concatenate words))))
(def (say code words) (string-append "say\n" (number->string code) "\n" words "\n"))
(def (serve-line rest)
  (let* ((l (first-lines rest 2)) (id (string->number (car l))) (command (if (pair? (cdr l)) (cadr l) "")))
    (with-catch (lambda (e) (if (refusal? e) (begin (log-line "ssh: key " (or id "?") ": " (refusal-words e)) (say 1 (refusal-words e))) (raise e)))
                (lambda () (serve-command (or (and (exact-integer? id) (row "SELECT * FROM public_key WHERE id = ?" id)) (no! "Cannot find key: " (car l))) command)))))

(def verbs '(("git-lfs-authenticate" . 0) ("git-upload-pack" . 1) ("git-upload-archive" . 1) ("git-receive-pack" . 2)))
(def (serve-command key command)
  (let ((deploy? (eqv? (hash-ref key 'type) 2)) (words (shell-words command)))
    (cond
     ((string=? command "") (let (u (and (not deploy?) (key-user key))) (say 0 (greeting key u))))
     ((not words) (no! "Error parsing arguments"))
     ((< (length words) 2) (no! "Too few arguments"))
     ((not (assoc (car words) verbs)) (no! "Unknown git command"))
     ((and (string=? (car words) "git-lfs-authenticate") (not (lfs-on?))) (no! "LFS authentication request over SSH denied, LFS support is disabled"))
     ((and (string=? (car words) "git-lfs-authenticate") (not (and (= (length words) 3) (member (caddr words) '("upload" "download"))))) (no! "Unknown LFS verb"))
     (else
      (let* ((large? (string=? (car words) "git-lfs-authenticate")) (need (if large? (if (string=? (caddr words) "upload") 2 1) (cdr (assoc (car words) verbs)))) (path (let (p (cadr words)) (if (string-prefix? "/" p) (substring p 1 (string-length p)) p))) (i (or (string-index path #\/) (no! "Invalid repository path")))
             (owner-name (substring path 0 i)) (asked (without-git (substring path (+ i 1) (string-length path)))) (wiki (wiki-name asked)) (name (or wiki asked)) (unit (if wiki 5 1)) (u (and (not deploy?) (key-user key))))
        (when (or (not (rx-find "^[0-9A-Za-z_.-]+$" name)) (not (rx-find "^[0-9A-Za-z_.-]+$" owner-name))) (no! "Invalid repo name"))
        (let* ((full (string-append owner-name "/" asked)) (gone (lambda () (no! "Cannot find repository: " full))) (owner (or (user-by-name owner-name) (gone))) (repo (let (r (or (repo-by-name owner name) (let (make! (and u (= need 2) (not large?) (not wiki) (pushes-checked?) (push-maker u owner name #t))) (and make! (make!) (repo-by-name owner name))) (gone))) (if wiki (as-wiki r) r)))
               (deploy (and deploy? (or (row "SELECT * FROM deploy_key WHERE key_id = ? AND repo_id = ?" (hash-ref key 'id) (hash-ref repo 'id)) (gone))))
               (allowed (if deploy? (if (memv unit (repo-units repo)) (min 2 (or (hash-ref deploy 'mode) 0)) 0) (let (mode (access-mode u owner repo)) (cond ((can? mode repo unit 2) 2) ((can? mode repo unit 1) 1) (else 0))))))
          (when (or (= allowed 0) (and (eqv? (hash-ref owner 'type) 0) (not (on? (hash-ref owner 'is_active))))) (gone)) ; the same as for one that isn't there: Forgejo tells the difference
          (when (positive? (or (hash-ref repo 'status) 0)) (no! "Repository is being created or is in a broken state."))
          (when (> need 1)
            (when (< allowed (if (or deploy? large? wiki) 2 1)) (no! (if deploy? "Deploy Key: " "Key: ") (number->string (hash-ref key 'id)) ":" (if deploy? (text (hash-ref deploy 'name)) (text (hash-ref key 'name))) " is not authorized to write to " full "."))
            (when (on? (hash-ref repo 'is_mirror)) (no! "Mirror Repository " full " is read-only"))
            (when (on? (hash-ref repo 'is_archived)) (no! "Repo: " full " is archived."))
            (unless (or large? (pushes-checked?)) (no! "This server can't check pushes: its hook can't be run.")))
          (when (and large? wiki) (no! "Wikis have no LFS"))
          (when wiki (init-wiki! repo))
          (run! "UPDATE public_key SET updated_unix = ? WHERE id = ?" (current-seconds) (hash-ref key 'id))
          (when deploy (run! "UPDATE deploy_key SET updated_unix = ? WHERE id = ?" (current-seconds) (hash-ref deploy 'id)))
          (if large?                     ; who asks gets a token for this repository only (a deploy key's: its owner's name), good for a day
            (say 0 (go-json (go-map 'header (go-map 'Authorization (string-append "Bearer " (lfs-token (hash-ref repo 'id) (hash-ref (or u owner) 'id) (caddr words) (seconds-of (setting "server.LFS_HTTP_AUTH_EXPIRY" "24h") 86400))))
                                    'href (string-append (app-url) (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)) ".git/info/lfs"))))
          (string-append "run\n" (if (> need 1) (push-begins! (or u owner) repo deploy?) "-") "\n" (substring (car words) 4 (string-length (car words))) "\n" (repo-path repo) "\n" (if (and (> need 1) (own-hooks? (repo-path repo))) "own\n" "")))))))))

(def (key-user key)
  (let (u (or (user-by-id (hash-ref key 'owner_id)) (no! "Cannot find the owner of key: " (number->string (hash-ref key 'id)))))
    (when (or (not (on? (hash-ref u 'is_active))) (on? (hash-ref u 'prohibit_login))) (no! "Your account is disabled."))
    (when (lacks-second-factor? u) (no! "This server asks every account like this one for a second factor."))
    u))
(def (greeting key u)
  (let* ((names (string-split (string-trim (setting "APP_NAME" "Forgerbil")) #\space)) (here (if (<= (length names) 2) (joined names " ") "this Forgerbil instance")) (name (text (hash-ref key 'name))))
    (string-append "Hi there" (if u (string-append ", " (hash-ref u 'name)) "") "! You've successfully authenticated with the " (if u "key named " "deploy key named ") name ", but " here
                   " does not provide shell access.\nIf this is unexpected, please log in with password and setup " here " under another user.")))
;; as a shell would part them, nothing else of a shell: quotes and backslashes. #f: a quote isn't closed
(def (shell-words s)
  (let (n (string-length s))
    (let loop ((i 0) (word #f) (open #f) (out []))
      (let ((c (and (< i n) (string-ref s i))) (add (lambda (c) (cons c (or word [])))))
        (cond
         ((not c) (and (not open) (reverse (if word (cons (list->string (reverse word)) out) out))))
         ((eqv? open #\') (if (char=? c #\') (loop (+ i 1) word #f out) (loop (+ i 1) (add c) open out)))
         ((char=? c #\\) (and (< (+ i 1) n) (loop (+ i 2) (add (string-ref s (+ i 1))) open out)))
         ((eqv? open #\") (if (char=? c #\") (loop (+ i 1) word #f out) (loop (+ i 1) (add c) open out)))
         ((memv c '(#\' #\")) (loop (+ i 1) (or word []) c out))
         ((char-whitespace? c) (loop (+ i 1) #f #f (if word (cons (list->string (reverse word)) out) out)))
         (else (loop (+ i 1) (add c) #f out)))))))

;;; A push is over

(def (done-line rest)
  (let (p (push-ended! (car (first-lines rest 2)))) (if p (finish! p) "")))
(def (finish! p)
  (let ((u (push-user p)) (repo (and (not (wiki? (push-repo p))) (repo-by-id (hash-ref (push-repo p) 'id)))) (before (push-before p))) ; as it is now: it may have another name or owner, or be gone
    (if (not (and repo (push-moved? p repo))) ""
      (begin
        (after-push repo u) ((follower) u repo before)
        (invitations repo before)))))
;; a script that was killed never says that its push is over
(def (sweep!)
  (for-each (lambda (name) (let (p (push-ended! name)) (when p (with-catch (lambda (e) (log-line "error: after a push by ssh: " (call-with-output-string (cut display-exception e <>)))) (lambda () (finish! p))))))
            (forgotten-pushes 86400)))

;; what git shows after a push: where to open a pull request, or the ones there are (hook_post_receive.go)
(def (invitations repo before) (if (setting-on? "git.PULL_REQUEST_PUSH_MESSAGE" #t) (invited repo (ref-changes before (all-refs (repo-path repo))) (null? (ref-names before "refs/heads/"))) ""))
(inviter invitations)                      ; for pushes by HTTP
(def (takes-pulls? r) (and (memv 3 (repo-units r)) (not (on? (hash-ref r 'is_mirror)))))
(def (invited repo changes was-empty?)     ; what was empty until now takes no pull requests yet
  (let* ((repo (repo-by-id (hash-ref repo 'id))) (fork? (on? (hash-ref repo 'is_fork))) (parent (and fork? (repo-by-id (hash-ref repo 'fork_id)))) (base (if (and parent (takes-pulls? parent) (not (on? (hash-ref parent 'is_empty)))) parent repo))
         (page (string-append (app-url) (path-escape (hash-ref base 'owner_name)) "/" (path-escape (hash-ref base 'name)))) (home (text (hash-ref base 'default_branch))))
    (if (or (not (takes-pulls? base)) (and was-empty? (eq? base repo))) ""
      (joined
       (filter-map
        (lambda (c)
          (with ([ref _ new] c)
            (let (branch (and new (string-prefix? "refs/heads/" ref) (substring ref 11 (string-length ref))))
              (and branch (or fork? (not (string=? branch home)))
                   (let* ((l (filter (lambda (p) (eqv? (hash-ref p 'base_repo_id) (hash-ref base 'id))) (open-pulls "head" (hash-ref repo 'id) branch))) (head (if fork? (string-append (hash-ref repo 'owner_name) ":" branch) branch))
                          (urls (map (lambda (p) (string-append "  " page "/pulls/" (number->string (hash-ref p 'index)) " merges into " (if (eqv? (hash-ref p 'head_repo_id) (hash-ref p 'base_repo_id)) "" (string-append (hash-ref base 'owner_name) "/" (hash-ref base 'name) ":")) (text (hash-ref p 'base_branch)) "\n")) l)))
                     (string-append "\n"
                                    (if (ormap (lambda (p) (equal? (text (hash-ref p 'base_branch)) home)) l) ""
                                      (string-append "Create a new pull request for '" head "':\n  " page "/compare/" (path-escape-segments home) "..." (path-escape-segments head) "\n"))
                                    (if (null? urls) "" (string-append "Visit the existing pull request" (if (pair? (cdr urls)) "s" "") ":\n" (joined urls ""))) "\n"))))))
        changes) ""))))

;;; Starting sshd

(def (host-keys)
  (map (lambda (p) (if (string-prefix? "/" p) p (string-append (data-path) "/" p)))
       (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split (setting "server.SSH_SERVER_HOST_KEYS" "ssh/gitea.rsa,ssh/gogs.rsa") #\,)))))
(def (write-private! path words) (call-with-output-file [path: path permissions: #o600 create: 'maybe truncate: #t] (cut display words <>)))
(def (run-program path . args)
  (using (p (start-process! path (cons path args)) : Process) (unwind-protect (begin (all-of (p.stdout)) (using (end (p.wait) : ProcessExit) (eqv? end.code 0))) (p.close))))

(def (settings-text user port keys)
  (let ((line (lambda (name . v) (string-append name " " (string-concatenate v) "\n"))) (listed (lambda (name key) (let (v (string-trim (setting key ""))) (if (string=? v "") "" (string-append name " " (joined (map string-trim (string-split v #\,)) ",") "\n"))))))
    (string-append
     (line "Port " port) (let (h (setting "server.SSH_LISTEN_HOST" "")) (if (string=? h "") "" (line "ListenAddress" h))) (string-concatenate (map (cut line "HostKey" "\"" <> "\"") keys))
     (listed "Ciphers" "server.SSH_SERVER_CIPHERS") (listed "KexAlgorithms" "server.SSH_SERVER_KEY_EXCHANGES") (listed "MACs" "server.SSH_SERVER_MACS")
     ;; one way in: a key this server knows; and one thing to do there
     (line "AllowUsers" user) (line "AuthenticationMethods" "publickey") (line "PubkeyAuthentication" "yes") (line "PasswordAuthentication" "no") (line "KbdInteractiveAuthentication" "no") (line "HostbasedAuthentication" "no")
     (line "AuthorizedKeysFile" "none") (line "AuthorizedKeysCommand" script " key " (folder) " %t %k") (line "AuthorizedKeysCommandUser" user) (line "ForceCommand" script " serve " (folder))
     (line "PermitUserEnvironment" "FORGERBIL_KEY") (line "AcceptEnv" "GIT_PROTOCOL") (line "PermitUserRC" "no") (line "PermitTTY" "no") (line "DisableForwarding" "yes")
     ;; behind a proxy or podman's own network everybody has one address: nobody is shut out for what another one did
     (line "PerSourcePenalties" "no") (line "MaxStartups" "100:30:200") (line "LoginGraceTime" "60") (line "ClientAliveInterval" "60") (line "ClientAliveCountMax" "5")
     (line "PidFile" "none") (line "PrintMotd" "no") (line "UseDNS" "no"))))

(def (start-ssh!)
  (let* ((user (setting "server.BUILTIN_SSH_SERVER_USER" (setting "RUN_USER" (own-name)))) (port (setting "server.SSH_LISTEN_PORT" (setting "server.SSH_PORT" "22"))) (no (lambda words (apply log-line "forgerbil: no git over SSH: " words))))
    (cond
     ((or (setting-on? "server.DISABLE_SSH" #f) (not (setting-on? "server.START_SSH_SERVER" #f))) (no "app.ini doesn't ask for it (START_SSH_SERVER)"))
     ((not (and (file-exists? daemon) (file-exists? script))) (no "there is no " (if (file-exists? daemon) script daemon) " here"))
     ((not (and (rx-find "^[A-Za-z_][A-Za-z0-9_.-]*$" user) (rx-find "^[0-9]{1,5}$" port))) (no "BUILTIN_SSH_SERVER_USER or SSH_LISTEN_PORT isn't one"))
     ((setting-on? "server.SSH_SERVER_USE_PROXY_PROTOCOL" #f) (no "SSH_SERVER_USE_PROXY_PROTOCOL can't be done"))
     (else
      (unless (file-exists? (folder)) (create-directory [path: (folder) permissions: #o700]))
      (let ((mine (file-info-owner (file-info (folder)))) (account (with-catch false (lambda () (user-info user)))))
        (if (not (and account (eqv? mine (user-info-uid account)))) (no "the user " user " (BUILTIN_SSH_SERVER_USER, RUN_USER) isn't one of this container with the number " mine ", which it runs as")
          (let* ((found (filter file-exists? (host-keys))) (keys (if (pair? found) found (let (k (car (host-keys))) (create-directory* (path-directory k)) (if (run-program keygen "-q" "-t" "rsa" "-b" "4096" "-m" "PEM" "-N" "" "-C" "" "-f" k) [k] [])))))
            (if (null? keys) (no "no host key could be made")
              (begin
                (set! secret (hex-encode (random-bytes 32)))
                (write-private! (string-append (folder) "/secret") (string-append secret "\n"))
                (write-private! (string-append (folder) "/address") (string-append (server-address) "\n"))
                (write-private! (string-append (folder) "/environment") (joined (cons (string-append "FORGERBIL_ADDRESS=" (server-address)) (environment [])) "\n"))
                (write-private! (string-append (folder) "/receive") (joined push-arguments " ")) (write-private! (string-append (folder) "/receive-own") (joined (with-own push-arguments) " "))
                (write-private! (string-append (folder) "/config") (settings-text user port keys))
                (spawn keep-running!) (spawn (lambda () (let loop () (thread-sleep! 3600) (sweep!) (loop))))
                (log-line "forgerbil: git over SSH at port " port " as " user)))))))))) 
(def sshd #f) (def ended? #f)
;; sessions that are open go on; nobody listens any more, so that another server can. For who starts itself again
(def (stop-ssh!) (set! ended? #t) (when sshd (using (p sshd : Process) (p.close))))
(def (keep-running!)
  (let loop ()
    (with-catch (lambda (e) (unless ended? (log-line "error: sshd: " (call-with-output-string (cut display-exception e <>))))) ; it was closed by stop-ssh!, while it was read
      (lambda ()
        (using (p (start-process! daemon [daemon "-D" "-e" "-f" (string-append (folder) "/config")] gxexec: starter? helper: starter) : Process)
          (set! sshd p)
          (unwind-protect
           (let (keep "")
             (drain (p.stderr) (lambda (b n)
                                 (let each ((s (string-append keep (text-of (subu8vector b 0 n)))))
                                   (let (i (string-index s #\newline))
                                     (cond (i (log-line "ssh: " (string-trim (substring s 0 i))) (each (substring s (+ i 1) (string-length s))))
                                           (else (set! keep (if (> (string-length s) 10000) "" s))))))))
             (p.wait))
           (p.close)))))
    (unless ended? (log-line "ssh: sshd ended; it is started again in ten seconds") (thread-sleep! 10) (loop))))
