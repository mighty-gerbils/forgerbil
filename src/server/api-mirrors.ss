;;; api-mirrors.ss: the API's addresses for mirrors and for bringing repositories here (routers/api/v1/repo/mirror.go, migrate.go)
(import (only-in "lfs" lfs-on?) (only-in "lfs-away" check-endpoint!) (only-in "locale" tr-text) (only-in "api-pulls" code) (only-in "api-write" nothing) (only-in "api-read" ok) :std/string/misc "../template/value" "settings" "helpers" "db" "model" "web" "orgs" "api" "api-objects" "repositories" (only-in "issue-write" id-of) (only-in "repo-changes" set-units!) (only-in "api-repos" name! size! made) (only-in "api-orgs" whole-token!) (only-in "api-repo-settings" define-admin! owner-only! mirror-times units-sent) "mirror-rows" "mirrors" (only-in "forges" kind-by-name))
(export set-mirror-times!)

(def (on!) (unless (mirrors-on?) (stop 400 "Mirror feature is disabled")))
(def (push-mirror-json m repo)
  (vector "repo_name" (hash-ref repo 'name) "remote_name" (hash-ref m 'remote_name) "remote_address" (text (hash-ref m 'remote_address)) "created" (time-of (hash-ref m 'created_unix)) "last_update" (let (at (or (hash-ref m 'last_update) 0)) (if (zero? at) "1970-01-01T00:00:00Z" (time-of at)))
    "last_error" (text (hash-ref m 'last_error)) "interval" (go-duration (or (hash-ref m 'interval) 0)) "sync_on_commit" (on? (hash-ref m 'sync_on_commit)) "public_key" (string-trim (text (hash-ref m 'public_key))) "branch_filter" (text (hash-ref m 'branch_filter))))

(define-repo-change! "POST" "mirror-sync" code 1
  (lambda (c)
    (let (repo (call-repo c)) (unless (can? (call-mode c) repo 1 2) (stop 403 "Must have write access")) (on!) (unless (mirror-of repo) (stop 400 "Repository is not a mirror")) (pull-later! repo) (nothing 200))))
(define-admin! "POST" "push_mirrors-sync"
  (lambda (c repo)
    (on!) (for-each (lambda (m) (unless (push-mirror! (id-of m)) (stop 422 (string-append "error occurred when syncing push mirror " (hash-ref m 'remote_name))))) (push-mirrors-of repo)) (nothing 200)))
(define-admin! "GET" "push_mirrors"
  (lambda (c repo)
    (on!)
    (let-values (((l total) (found-page c "push_mirror" "repo_id = ?" [(id-of repo)] "id"))) (paged! c total #f) (ok (map (cut push-mirror-json <> repo) l)))))
(define-admin! "GET" "push_mirrors/:" (lambda (c repo name) (on!) (ok (push-mirror-json (or (push-mirror-by repo "remote_name" name) (missing)) repo))))
(define-admin! "DELETE" "push_mirrors/:" (lambda (c repo name) (on!) (remove-push-mirror! repo (or (push-mirror-by repo "remote_name" name) (missing))) (nothing 204)))
(define-admin! "POST" "push_mirrors"
  (lambda (c repo)
    (on!) (when (new-pushes-off?) (stop 403 "the site administrator has disabled the creation of new push mirrors"))
    (let* ((given (body c '(("remote_address" text) ("remote_username" text) ("remote_password" text) ("interval" text) ("sync_on_commit" yes) ("use_ssh" yes) ("branch_filter" text)))) (of (cut given <> "")) (ssh? (given "use_ssh" #f))
           (interval (or (interval-of (of "interval")) (stop 400 (string-append "the interval is no time, or shorter than " (go-duration (least-interval)))))))
      (when (and ssh? (not (string=? (string-append (of "remote_username") (of "remote_password")) ""))) (stop 400 "'use_ssh' is mutually exclusive with 'remote_username' and 'remote_password'"))
      (unless (good-filter? (of "branch_filter")) (stop 422 "[branch_filter]: GitRefName"))
      (try-address
       (lambda ()
         (let (r (typed-remote (of "remote_address") (of "remote_username") (of "remote_password")))
           (unless (eq? (and ssh? #t) (string=? (remote-scheme r) "ssh")) (stop 400 "'use_ssh' belongs to an address of SSH, and only to one"))
           (ok (push-mirror-json (add-push-mirror! (call-user c) repo r interval (given "sync_on_commit" #f) (of "branch_filter") ssh?) repo))))
       (lambda (kind host)
         (case kind ((protocol) (stop 400 "Invalid mirror protocol")) ((url) (stop 400 "Invalid Url ")) ((credentials) (stop 400 "The URL contains credentials")) ((unencrypted) (stop 400 "unencrypted transfer protocol")) ((unknown) (stop 400 (string-append "no such host: " host))) (else (stop 401 "Permission denied"))))))))
(define-admin! "POST" "convert"
  (lambda (c repo) (owner-only! c) (unless (on? (hash-ref repo 'is_mirror)) (stop 422 "Repository is not a mirror")) (convert-mirror! repo) (ok (repo-json c (repo-by-id (id-of repo))))))

;; of PATCH repos/…: what is sent of these; passed over when it is no mirror. Looked at before anything changes
(def (set-mirror-times! c repo given sent?)
  (let (m (mirror-of repo))
    (if (not (and m (or (sent? "mirror_interval") (sent? "enable_prune")))) void
      (let* ((interval (if (sent? "mirror_interval") (or (interval-of (given "mirror_interval")) (stop 422 (string-append "invalid mirror interval: no time, or below minimum interval: " (go-duration (least-interval))))) (hash-ref m 'interval))) (prune? (if (sent? "enable_prune") (given "enable_prune") (on? (hash-ref m 'enable_prune)))))
        (lambda () (set-mirror! repo #f (call-user c) interval prune? 'same))))))

;;; Bringing one here: the answer comes when it is done

(def kinds '("" "git" "github" "gitea" "gitlab" "gogs" "onedev" "gitbucket" "codebase" "forgejo" "pagure" "bitbucketdc"))
;; once one of the two is asked for, the new one has just these of the two
(def (settle-units! repo wiki? releases?)
  (when (or wiki? releases?)
    (let-values (((on off) (units-sent repo (lambda (k (default #f)) (cond ((string=? k "has_wiki") wiki?) ((string=? k "has_releases") releases?) (else default))) (cut member <> '("has_wiki" "has_releases")))))
      (set-units! repo on off (and (on? (hash-ref repo 'close_issues_via_commit_in_any_branch)) #t)))))
(define-api! "POST" "repos/migrate" ["repository"]
  (lambda (c)
    (signed! c) (whole-token! c)
    (let* ((given (body c (append '(("clone_addr" text #t) ("uid" number) ("repo_owner" text) ("repo_name" text #t) ("service" text) ("auth_username" text) ("auth_password" text) ("auth_token" text) ("lfs_endpoint" text) ("description" text) ("mirror_interval" text))
                                  (map (lambda (k) [k 'yes]) '("mirror" "lfs" "private" "wiki" "milestones" "labels" "issues" "pull_requests" "releases")))))
           (of (cut given <> "")) (me (call-user c)) (name (of "repo_name")) (service (string-downcase (of "service"))) (mirror? (given "mirror" #f))
           (owner (cond ((not (string=? (of "repo_owner") "")) (or (user-by-name (of "repo_owner")) (stop 422 (string-append "user does not exist [uid: 0, name: " (of "repo_owner") "]")))) ((not (eqv? 0 (given "uid" 0))) (or (user-by-id (given "uid")) (stop 422 "user does not exist"))) (else me))))
      (name! name) (size! "Description" (of "description") 2048)
      (when (string=? (of "clone_addr") "") (stop 422 "[CloneAddr]: Required")) (unless (member service kinds) (stop 422 "[Service]: In"))
      (unless (site-admin? c)
        (cond ((organization? owner) (unless (org-owner? (id-of me) (id-of owner)) (stop 403 "Given user is not owner of organization."))) ((not (eqv? (id-of me) (id-of owner))) (stop 403 "Given user is not an organization."))))
      (when (setting-on? "repository.DISABLE_MIGRATIONS" #f) (stop 403 "the site administrator has disabled migrations"))
      (when (and mirror? (new-pulls-off?)) (stop 403 "the site administrator has disabled the creation of new pull mirrors"))
      (when (and (given "lfs" #f) (lfs-on?)) (try-address (lambda () (check-endpoint! (of "lfs_endpoint") me)) (lambda (kind host) (stop 422 (tr-text "repo.migrate.invalid_lfs_endpoint")))))
      (when (and (member service '("onedev" "codebase" "pagure" "bitbucketdc")) (or (ormap (cut given <> #f) '("milestones" "labels" "issues" "pull_requests" "releases")))) (stop 501 "Issues, pull requests and releases of this service can't be brought along on this server: only the code and the wiki, as \"git\"."))
      (when (and mirror? (not (string=? (of "mirror_interval") "")) (not (interval-of (of "mirror_interval")))) (stop 422 (string-append "interval " (of "mirror_interval") " is set below Minimum Interval of " (go-duration (least-interval)))))
      (try-address
       (lambda ()
         (let (r (typed-remote (of "clone_addr") (of "auth_username") (of "auth_password")))
           (made c 201
             (lambda ()
               (let (new (with-catch (lambda (e) (if (and (pair? e) (eq? (car e) 'why)) e (raise e)))
                           (lambda () (take-over-now! me owner name r (or (kind-by-name service) 1) (lambda (k) (cond ((string=? k "token") (of "auth_token")) ((string=? k "interval") (of "mirror_interval")) ((string=? k "private") (or (given k #f) (always-private?))) (else (given k #f))))))))
                 (if (pair? new) (stop 422 (string-append (if (wrong-password? (cdr new)) "Authentication failed: " "Migration failed: ") (cdr new) ".")) (begin (settle-units! new (given "wiki" #f) (given "releases" #f)) new)))))))
       (lambda (kind host)
         (stop 422 (case kind ((local) "You are not allowed to import local repositories.") ((blocked) "You can not import from disallowed hosts.") ((path) "Invalid local path, it does not exist or not a directory.") ((credentials) "The URL contains credentials.")
                         ((unencrypted) "unencrypted transfer protocol") ((unknown) (string-append "no such host: " host)) (else (string-append "Invalid clone address: " host)))))))))
(vector-set! mirror-times 0 set-mirror-times!)
