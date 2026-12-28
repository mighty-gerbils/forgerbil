;;; migrate-pages.ss: bringing a repository here from elsewhere (/repo/migrate, /user/task/<number>, settings/migrate/…), and what a
;;; repository's settings say and do about mirrors (routers/web/repo/migrate.go, routers/web/user/task.go, routers/web/repo/setting/setting.go).
;;; Who may is decided here and in repo-settings.ss.
(import :std/string/misc "../text/patterns" :std/encoding/json
        "../template/value" "settings" "locale" "helpers" "db" "git" "model" "web" "page" (only-in "issue-write" id-of) (only-in "issue-forms" whole yes? longer? json-answer sign-in-first) (only-in "settings-pages" told wrong!) (only-in "accounts" words)
        "repositories" (only-in "create-pages" owner-asked open-orgs private-at-first? say-why! form-fault) "mirror-rows" "mirrors" (only-in "lfs" lfs-on?) (only-in "lfs-away" check-endpoint!) (only-in "forges" kinds* takes-token?))
(export migrate-page task-status migrate-form mirror-form put-mirrors!)

(def (refused words (status 403)) (plain status (string-append words "\n")))
(def services (cons '(1 . "Git") kinds*))
(def items '("wiki" "issues" "pull_requests" "labels" "milestones" "releases"))
(def (service-object s) (new-object 'GitServiceType 'Name (string-downcase (cdr s)) 'Title (cdr s) 'String (number->string (car s)) 'TokenAuth (lambda _ (takes-token? (car s)))))
(def (say-address! rq kind host . marks)
  (apply wrong! rq
    (case kind ((credentials protocol local path blocked) (address-words kind)) ((url) (tr-text "form.url_error" host)) ((unencrypted) "This server only goes to encrypted addresses (https://).") (else (string-append "There is no host by this name: " host)))
    marks))

(def (say-endpoint! rq fault) (if (memq (car fault) '(url path protocol)) (wrong! rq (tr-text "repo.migrate.invalid_lfs_endpoint") 'Err_LFSEndpoint) (say-address! rq (car fault) (cadr fault) 'Err_LFSEndpoint)))
(def (migrate-page rq)
  (let ((u (rq-user rq)) (get? (member (rq-method rq) '("GET" "HEAD"))))
    (cond
     ((not u) (sign-in-first rq))
     ((setting-on? "repository.DISABLE_MIGRATIONS" #f) (refused "Migrate: the site administrator has disabled migrations"))
     (else
      (let* ((f (if get? [] (form rq))) (of (lambda (k) (let (s (form-value f k)) (if (string=? k "auth_password") s (string-trim s))))) (n (whole (if get? (query rq "service_type") (of "service")))) (service (assv n services)))
        (put! rq 'Title (tr-text "new_migrate.title") 'LFSActive (lfs-on?) 'IsForcedPrivate (always-private?) 'DisableNewPullMirrors (new-pulls-off?) 'Services (map service-object services))
        (cond
         ((not service) (if get? (begin (put! rq 'service 0 'Org (query rq "org") 'Mirror (query rq "mirror")) (page rq 200 "repo/migrate/migrate")) (refused "This server can't bring anything from there yet." 400)))
         (else
          (let (owner (owner-asked u (whole (if get? (query rq "org") (of "uid")))))
            (if (not owner) (refused "Forbidden")
              (let (show (lambda () (page rq 200 (string-append "repo/migrate/" (string-downcase (cdr service))))))
                (put! rq 'service (service-object service) 'ContextUser (user-shown owner) 'Orgs (map user-object (open-orgs u)))
                (if get? (begin (put! rq 'private (private-at-first? u) 'mirror (string=? (query rq "mirror") "1")) (for-each (lambda (k) (put! rq (string->symbol k) (string=? (query rq k) "1"))) (cons "lfs" items)) (show))
                  (let (fault (or (form-fault of #f) (and (string=? (of "clone_addr") "") [(string-append (tr-text "form.CloneAddr") (tr-text "form.require_error")) 'Err_CloneAddr])))
                    (for-each (lambda (k) (put! rq (string->symbol k) (of k))) '("clone_addr" "auth_username" "repo_name" "description")) (for-each (lambda (k) (put! rq (string->symbol k) (yes? (of k)))) (cons* "private" "mirror" "lfs" items)) (put! rq 'lfs_endpoint (of "lfs_endpoint"))
                    (cond
                     (fault (apply wrong! rq fault) (show))
                     ((and (yes? (of "mirror")) (new-pulls-off?)) (refused "MigratePost: the site administrator has disabled creation of new mirrors" 400))
                     ((and (yes? (of "lfs")) (lfs-on?) (try-address (lambda () (check-endpoint! (of "lfs_endpoint") u) #f) list))
                      => (lambda (fault) (say-endpoint! rq fault) (show)))
                     (else
                      (try-address
                       (lambda ()
                         (try-making
                          (lambda ()
                            (let (repo (take-over! u owner (of "repo_name") (typed-remote (of "clone_addr") (of "auth_username") (of "auth_password")) (car service)
                                         (lambda (k) (cond ((member k (cons* "mirror" "private" "lfs" items)) (yes? (of k))) ((member k '("description" "lfs_endpoint")) (of k)) ((string=? k "token") (of "auth_token")) (else #f)))))
                              (redirect (repo-link repo))))
                          (lambda (kind what) (say-why! rq u owner kind what) (show))))
                       (lambda (kind host) (say-address! rq kind host 'Err_CloneAddr) (show)))))))))))))))))
(def (user-shown owner) (let (o (user-object owner)) (hash-put! (object-fields o) 'CanImportLocal (lambda _ (local-allowed? owner))) o))

;; asked by the page every two seconds: only who began it is told
(def (task-status rq id)
  (let* ((u (rq-user rq)) (t (and u (row "SELECT * FROM task WHERE id = ? AND doer_id = ? AND type = 0" (whole id) (id-of u)))))
    (cond
     ((not u) (sign-in-first rq))
     ((not t) (json-answer 404 (go-map 'error (string-append "task `" (number->string (whole id)) "` does not exist"))))
     (else (json-answer 200 (go-map 'end (hash-ref t 'end_time) 'message (message-words (text (hash-ref t 'message))) 'repo-id (hash-ref t 'repo_id) 'repo-name (hash-ref (task-options t) "repo_name" "") 'start (hash-ref t 'start_time) 'status (hash-ref t 'status)))))))
(def (message-words s)                      ; Forgejo may have left a key and what belongs in it
  (let (m (and (string-prefix? "{" s) (with-catch (lambda (_) #f) (lambda () (string->json s (JSONReadOptions object-as-hash: #t))))))
    (if (and (hash-table? m) (string? (hash-ref m "Format" #f))) (apply tr-text (hash-ref m "Format") (let (l (hash-ref m "Args" [])) (if (list? l) l []))) s)))

;; settings/migrate/retry and cancel; who asks administers the repository
(def (migrate-form rq repo rest)
  (match rest
    (["retry"] (try-again! repo) (json-answer 200 (go-map 'ok #t)))
    (["cancel"] (give-up! repo) (redirect (repo-link repo)))
    (else (not-found rq))))

;;; In a repository's settings

(def (put-mirrors! rq repo)
  (let (m (mirror-of repo))
    (when m (put! rq 'PullMirror (mirror-object m (repo-path repo))))
    (put! rq 'MirrorsEnabled (mirrors-on?) 'DisableNewPullMirrors (new-pulls-off?) 'DisableNewPushMirrors (new-pushes-off?) 'MinimumMirrorInterval (go-duration (least-interval)) 'DefaultMirrorInterval (go-duration (usual-interval))
      'PushMirrors (map push-mirror-object (push-mirrors-of repo)) 'CanUseSSHMirroring #t)))
;; here: the settings' address; again: shows the page with what was wrong. => the answer
(def (mirror-form rq u repo action of here again)
  (def archived? (on? (hash-ref repo 'is_archived))) (def mirror? (and (mirror-of repo) #t))
  (def (saved) (told rq here "success" (words "repo.settings.update_settings_success")))
  (def (push) (push-mirror-by repo "id" (whole (of "push_mirror_id"))))
  (def (wrong-address mark) (lambda (kind host) (say-address! rq kind host mark) (again)))
  (def (kept . names) (for-each (lambda (k) (put! rq (string->symbol k) (of k))) names))
  (cond
   ((not (mirrors-on?)) (not-found rq))
   (else
    (match action
      ("mirror"
       (let (interval (interval-of (of "interval")))
         (cond
          ((or (not mirror?) archived?) (not-found rq))
          ((not interval) (wrong! rq (tr-text "repo.mirror_interval_invalid") 'Err_Interval) (again))
          (else
           (try-address
            (lambda ()
              (let* ((old (mirror-remote (mirror-of repo) (repo-path repo))) (name (string-trim (of "mirror_username"))) (password (of "mirror_password")) ; an empty password: the one there is, for the same name
                     (password (if (and old (string=? password "") (equal? name (or (remote-user old) ""))) (or (remote-password old) "") password)) (new (typed-remote (of "mirror_address") name password)))
                ;; the password there is goes only to the address it was given for: who sets this may not know it, and it may open more there
                (if (and old (string=? (of "mirror_password") "") (not (string=? password "")) (not (andmap (lambda (of) (equal? (of old) (of new))) [remote-scheme remote-host remote-port remote-path])))
                  (begin (wrong! rq "The password was given for another address. Type it again." 'Err_MirrorAddress 'Err_Auth) (again))
                  (let* ((kept (text (hash-ref (mirror-of repo) 'lfs_endpoint))) (endpoint (and (yes? (of "mirror_lfs")) (lfs-on?) (let (s (string-trim (of "mirror_lfs_endpoint"))) (if (string=? s (shown-endpoint kept)) kept s)))) ; the page shows it without its password
                         (fault (and endpoint (try-address (lambda () (check-endpoint! endpoint u) #f) list))))
                    (if fault (begin (say-endpoint! rq fault) (again)) (begin (set-mirror! repo new u interval (yes? (of "enable_prune")) endpoint) (saved)))))))
            (wrong-address 'Err_MirrorAddress))))))
      ("mirror-sync"
       (if (or (not mirror?) archived?) (not-found rq) (begin (pull-later! repo) (told rq here "info" (words "repo.settings.pull_mirror_sync_in_progress" (let (r (mirror-remote (mirror-of repo) (repo-path repo))) (if r (remote->url r #f) "")))))))
      ("push-mirror-sync" (let (m (push)) (if (or (not m) archived?) (not-found rq) (begin (put-in-line! pushings (id-of m)) (told rq here "info" (words "repo.settings.push_mirror_sync_in_progress" (text (hash-ref m 'remote_address))))))))
      ("push-mirror-remove" (let (m (push)) (if (or (not m) archived?) (not-found rq) (begin (remove-push-mirror! repo m) (saved)))))
      ("push-mirror-update"
       (let ((m (push)) (interval (interval-of (of "push_mirror_interval"))) (branches (of "push_mirror_branch_filter")))
         (cond ((or (not m) archived?) (not-found rq)) ((not interval) (wrong! rq (tr-text "repo.mirror_interval_invalid")) (again)) ((not (good-filter? branches)) (wrong! rq "These can't be names of branches.") (again))
               (else (set-push-mirror! repo m interval branches) (saved)))))
      ("push-mirror-add"
       (let ((interval (interval-of (of "push_mirror_interval"))) (branches (of "push_mirror_branch_filter")) (ssh? (yes? (of "push_mirror_use_ssh"))) (name (string-trim (of "push_mirror_username"))) (password (of "push_mirror_password")))
         (kept "push_mirror_address" "push_mirror_username" "push_mirror_branch_filter" "push_mirror_interval") (put! rq 'push_mirror_use_ssh ssh?)
         (cond
          ((or (new-pushes-off?) archived?) (not-found rq))
          ((not interval) (wrong! rq (tr-text "repo.mirror_interval_invalid") 'Err_PushMirrorInterval) (again))
          ((not (good-filter? branches)) (wrong! rq "These can't be names of branches." 'Err_PushMirrorBranchFilter) (again))
          ((and ssh? (not (string=? (string-append name password) ""))) (wrong! rq (tr-text "repo.mirror_denied_combination") 'Err_PushMirrorUseSSH) (again))
          (else
           (try-address
            (lambda ()
              (let (r (typed-remote (of "push_mirror_address") name password))
                (cond ((not (eq? ssh? (string=? (remote-scheme r) "ssh"))) (wrong! rq (if ssh? "A key is only used for an address of SSH: ssh://git@host/path." "An address of SSH needs the key: choose it below.") 'Err_PushMirrorAddress) (again))
                      (else (add-push-mirror! u repo r interval (yes? (of "push_mirror_sync_on_commit")) branches ssh?) (saved)))))
            (wrong-address 'Err_PushMirrorAddress))))))
      (else (not-found rq))))))
