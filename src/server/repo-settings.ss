;;; repo-settings.ss: a repository's settings (/<owner>/<name>/settings: options, units, collaboration, keys; branches and tags are in
;;; protection-pages.ss), the buttons in its head (/action/watch, star, accept_transfer …), topics, who stars and who watches it
;;; (routers/web/repo/setting, routers/web/repo/repo.go, topic.go, view.go). Who may is decided here, what happens is in repo-changes.ss.
;;; Not here yet, so left out of the pages or said so: Actions, pictures, federation.
(import "../text/lists" (only-in "action-settings" settings-of-actions make-actions-place) (only-in "lfs" lfs-on?) (only-in "lfs-pages" lfs-page lfs-form) (only-in "mirrors" convert-mirror!) :std/net/http/server :std/string/misc "../text/patterns"
        "git-hooks" (only-in "code-index" index-on? indexed-commit index-anew!) "pictures" (only-in "own-key" own-key) "../template/value" "settings" "locale" "helpers" "db" "events" "model" "web" "page" "repo" (only-in "issues" set-field!) (only-in "issue-write" id-of blocked?) (only-in "issue-view" unit-config config-on?)
        (only-in "pulls" text-of-config styles) "issue-forms" (only-in "settings-pages" told sent-on wrong! try-to) (only-in "accounts" words site? site-schemes key-line-of) "orgs" "repositories" "repo-changes" (only-in "code-write" rename-branch!)
        "protection-pages" "hook-pages" "migrate-pages" (only-in "create-pages" say-why! limit-words) (only-in "org-pages" org-object team-object units-shown) (only-in "api" make-call) (only-in "api-objects" user-for))
(export candidates outside-url? tracker-format? unit-changes)

(def (whole-name repo) (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name)))
(def (admin? u) (on? (hash-ref u 'is_admin)))
(def (number name default) (or (string->number (setting name default)) (string->number default)))

;;; Pages

(def (settings-page rq repo o mode directory refs home rest)
  (when (at-least? mode 3) (put! rq 'PageIsRepoSettings #t 'LFSStartServer (lfs-on?)))
  (cond
   ((not (at-least? mode 3)) (if (or (null? rest) (member (car rest) '("units" "collaboration" "keys" "branches" "tags" "hooks" "lfs" "actions"))) (not-found rq) (no-such-page rq)))
   ((null? rest) (options-page rq repo o mode))
   ((equal? rest '("units")) (units-page rq repo o))
   ((equal? rest '("collaboration")) (collaboration-page rq repo))
   ((equal? rest '("keys")) (put! rq 'Title (string-append (tr-text "repo.settings.deploy_keys") " / " (tr-text "secrets.secrets"))) (keys-page rq repo))
   ((member (car rest) '("branches" "tags")) (rules-page rq repo o mode home rest))
   ((string=? (car rest) "lfs") (lfs-page rq repo o (cdr rest)))
   ((and (string=? (car rest) "hooks") (pair? (cdr rest)) (string=? (cadr rest) "git")) (git-hooks-page rq repo (cddr rest) #f))
   ((string=? (car rest) "hooks") (hooks-page rq (hooks-here rq repo) (cdr rest) #f))
   ((and (string=? (car rest) "actions") (memv 10 (repo-units repo))) (settings-of-actions rq (actions-here repo) (cdr rest) #f))
   (else (hash-remove! (rq-data rq) 'PageIsRepoSettings) (no-such-page rq))))
(define-repo-page! "settings" settings-page)
;; the hooks git runs at a push (git-hooks.ss); form: #f for the page
(def (git-hooks-page rq repo rest form)
  (let* ((u (rq-user rq)) (h (and (= (length rest) 1) (hook-of (repo-path repo) (car rest)))) (shown (lambda (h) (go-map 'Name (git-hook-name h) 'IsActive (git-hook-active? h) 'Content (git-hook-content h) 'Sample (git-hook-sample h)))))
    (cond ((or (not (may-edit-hooks? u)) (not (or h (and (null? rest) (not form))))) (not-found rq))
          (form (set-hook! (repo-path repo) (git-hook-name h) (form-value form "content")) (redirect (settings-link repo "/hooks/git")))
          (else (put! rq 'Title (tr-text "repo.settings.githooks") 'PageIsSettingsGitHooks #t)
                (if h (put! rq 'Hook (shown h)) (put! rq 'Hooks (map shown (git-hooks-of (repo-path repo)))))
                (page rq 200 (if h "repo/settings/githook_edit" "repo/settings/githooks"))))))
(def (actions-here repo) (make-actions-place (cons 0 (id-of repo)) 'repo (settings-link repo "/actions") void))
(def (hooks-here rq repo)
  (make-hooked (cons 'repo (id-of repo)) (settings-link repo "/hooks") "repo/settings/webhook/base" "repo/settings/webhook/new" (tr-text "repo.settings.hooks") (tr "repo.settings.hooks_desc" "https://forgejo.org/docs/v17.0/user/repository/webhooks/") repo void))

(def (options-page rq repo o mode)
  (let* ((u (rq-user rq)) (owner (user-by-id (hash-ref repo 'owner_id))) (indexed (row "SELECT commit_sha FROM repo_indexer_status WHERE repo_id = ? AND indexer_type = 1" (id-of repo))))
    (for-each (lambda (p) (set-field! o (car p) (cdr p)))
              (list (cons 'TrustModel (new-object 'TrustModel 'String (vector-ref '#("default" "committer" "collaborator" "collaboratorcommitter") (max 0 (min 3 (or (hash-ref repo 'trust_model) 0)))))) (cons 'IsFsckEnabled (on? (hash-ref repo 'is_fsck_enabled)))))
    (put-mirrors! rq repo)
    (set-field! (field o 'Owner []) 'CanCreateRepo (room-for-repo? owner))
    (put! rq 'Title (tr-text "repo.settings.options") 'PageIsSettingsOptions #t 'ForcePrivate (always-private?) 'IsAdmin (admin? u)
      'MaxAvatarFileSize (number "picture.AVATAR_MAX_FILE_SIZE" "1048576") 'MaxAvatarWidth (number "picture.AVATAR_MAX_WIDTH" "4096") 'MaxAvatarHeight (number "picture.AVATAR_MAX_HEIGHT" "4096")
      'SigningKeyAvailable (and (own-key) #t) 'SigningSettings (new-object 'Signing 'SigningKey (setting "repository.signing.SIGNING_KEY" "default") 'SigningName (setting "repository.signing.SIGNING_NAME" "") 'SigningEmail (setting "repository.signing.SIGNING_EMAIL" "")) 'CodeIndexerEnabled (index-on?) 'DefaultWikiBranchName (usual-branch) 'ValidSiteURLSchemes (site-schemes) 'ValidSiteURLPattern (string-append "(" (joined (site-schemes) "|") ")://.+"))
    (when (and (admin? u) (index-on?)) (let (commit (indexed-commit (id-of repo))) (when commit (put! rq 'CodeIndexerStatus (new-object 'RepoIndexerStatus 'CommitSha commit)))))
    (when (admin? u) (put! rq 'StatsIndexerStatus (new-object 'RepoIndexerStatus 'CommitSha (if indexed (text (hash-ref indexed 'commit_sha)) ""))))
    (page rq 200 "repo/settings/options")))

(def (units-page rq repo o)
  (let* ((has (repo-units repo)) (off (units-off)) (issues (unit-config repo 2)) (timing? (memv 2 has)) (of (lambda (k name) (if timing? (config-on? issues k #f) (setting-on? name #t)))) (wiki (value "SELECT default_permissions FROM repo_unit WHERE repo_id = ? AND type = 5" (id-of repo))))
    (for-each (lambda (t) (put! rq (string->symbol (string-append "UnitType" (symbol->string (car t)))) (new-object 'UnitType 'Value (cdr t) 'UnitGlobalDisabled (and (memv (cdr t) off) #t)))) unit-types)
    (for-each (lambda (p) (set-field! o (car p) (cdr p)))
              (list (cons 'CloseIssuesViaCommitInAnyBranch (on? (hash-ref repo 'close_issues_via_commit_in_any_branch))) (cons 'CanEnableTimetracker (setting-on? "service.ENABLE_TIMETRACKING" #t))
                    (cons 'IsTimetrackerEnabled (lambda _ (and (setting-on? "service.ENABLE_TIMETRACKING" #t) (of 'EnableTimetracker "service.DEFAULT_ENABLE_TIMETRACKING")))) (cons 'AllowOnlyContributorsToTrackTime (lambda _ (of 'AllowOnlyContributorsToTrackTime "service.DEFAULT_ALLOW_ONLY_CONTRIBUTORS_TO_TRACK_TIME")))
                    (cons 'IsDependenciesEnabled (lambda _ (of 'EnableDependencies "service.DEFAULT_ENABLE_DEPENDENCIES")))
                    (cons 'MustGetUnit (lambda (ctx t) (config-object repo (unit-number t) (memv (unit-number t) has))))))
    (set-field! (hash-ref (rq-data rq) 'Permission) 'IsGloballyWriteable (lambda (t) (and (eqv? (unit-number t) 5) (eqv? wiki 3))))
    (put! rq 'Title (tr-text "repo.settings.units.units") 'PageIsRepoSettingsUnits #t 'EnableActions (setting-on? "actions.ENABLED" #t))
    (page rq 200 "repo/settings/units")))
(def tracker-fields '((ExternalTrackerURL . "external_tracker_url") (ExternalTrackerFormat . "tracker_url_format") (ExternalTrackerStyle . "tracker_issue_style") (ExternalTrackerRegexpPattern . "external_tracker_regexp_pattern")))
(def (config-object repo type there?)
  (let* ((c (if there? (unit-config repo type) (hash))) (words (lambda (k) (text-of-config c k ""))) (on (lambda (k default) (and there? (config-on? c k default)))))
    (new-object 'RepoUnit 'Type type
      'ExternalWikiConfig (new-object 'ExternalWikiConfig 'ExternalWikiURL (words 'ExternalWikiURL)) 'ExternalTrackerConfig (apply new-object 'ExternalTrackerConfig (append-map* (lambda (p) [(car p) (words (car p))]) tracker-fields))
      'PullRequestsConfig (apply new-object 'PullRequestsConfig 'DefaultMergeStyle (if there? (text-of-config c 'DefaultMergeStyle "merge") "") 'DefaultUpdateStyle (if there? (text-of-config c 'DefaultUpdateStyle "merge") "") 'AllowRebaseUpdate (on 'AllowRebaseUpdate #t)
                            (append-map* (lambda (k) [k (on k #f)]) (append '(IgnoreWhitespaceConflicts AutodetectManualMerge DefaultDeleteBranchAfterMerge DefaultAllowMaintainerEdit) (map car styles)))))))
(def (append-map* f l) (append-all (map f l)))

(def (collaboration-page rq repo)
  (let (owner (user-by-id (hash-ref repo 'owner_id)))
    (put! rq 'Title (tr-text "repo.settings.collaboration") 'PageIsSettingsCollaboration #t 'Repo (hash-ref (rq-data rq) 'Repository) 'OrgID (id-of owner) 'OrgName (hash-ref owner 'name)
      'Collaborators (map (lambda (r) (let (x (user-object r)) (set-field! x 'Collaboration (new-object 'Collaboration 'Mode (hash-ref r 'given))) x))
                          (rows "SELECT user.*, c.mode AS given FROM collaboration c JOIN user ON user.id = c.user_id WHERE c.repo_id = ? ORDER BY c.id" (id-of repo))))
    (when (organization? owner)
      (let (org (org-object owner))
        (set-field! org 'RepoAdminChangeTeamAccess (on? (hash-ref owner 'repo_admin_change_team_access)))
        (put! rq 'Org org 'Units (units-shown)
          'Teams (map (lambda (t) (let ((x (team-object t)) (units (team-units t))) (set-field! x 'UnitEnabled (lambda (ctx u) (let (p (assv (unit-number u) units)) (and p (> (cdr p) 0))))) x))
                      (rows "SELECT team.* FROM team JOIN team_repo ON team_repo.team_id = team.id WHERE team_repo.repo_id = ? ORDER BY CASE WHEN team.authorize = 4 THEN 0 ELSE 1 END, team.name" (id-of repo))))))
    (page rq 200 "repo/settings/collaboration")))

(def (keys-page rq repo)
  (put! rq 'PageIsSettingsKeys #t 'DisableSSH (setting-on? "server.DISABLE_SSH" #f)
    'Deploykeys (map (lambda (k) (let ((made (hash-ref k 'created_unix)) (used (hash-ref k 'updated_unix)))
                                   (new-object 'DeployKey 'ID (id-of k) 'Name (hash-ref k 'name) 'Fingerprint (hash-ref k 'fingerprint) 'CreatedUnix made 'UpdatedUnix used 'HasUsed (> used made) 'HasRecentActivity (> (+ used 604800) (current-seconds)) 'IsReadOnly (eqv? (hash-ref k 'mode) 1))))
                     (deploy-keys repo)))
  (page rq 200 "repo/settings/deploy_keys"))

;;; Forms

(def (rename-form rq u repo mode from to)
  (let ((back (lambda (kind key . names) (told rq (string-append (repo-link repo) "/branches") kind (if (string-prefix? "form." key) (string-append (car names) (apply tr-text key (cdr names))) (apply tr-text key names))))) (bad (find (lambda (p) (or (string=? (cadr p) "") (longer? (cadr p) 100))) [["From" from] [(tr-text "form.To") to]])))
    (cond
     ((or (on? (hash-ref repo 'is_archived)) (on? (hash-ref repo 'is_empty)) (not (can? mode repo 1 2))) (not-found rq))
     (bad (back "error" (if (string=? (cadr bad) "") "form.require_error" "form.max_size_error") (car bad) "100"))
     (else
      (case (let (done (rename-branch! u repo from to (at-least? mode 3))) (if (string? done) 'rule done))
        ((#t) (back "success" "repo.settings.rename_branch_success" from to)) ((there) (back "error" "repo.settings.rename_branch_failed_exist" to)) ((gone) (back "error" "repo.settings.rename_branch_failed_not_exist" from))
        ((rule) (back "error" "repo.settings.rename_branch_failed_protected" to)) ((name) (back "error" "form.git_ref_name_error" (tr-text "form.To"))) (else (back "error" "repo.branch.branch_name_conflict" to from)))))))
(define-form! "settings"
  (lambda (rq u repo o mode directory rest form)
    (def of (cut form-value form <>)) (def here (settings-link repo)) (def people (settings-link repo "/collaboration"))
    (def (may-change-teams?) (or (at-least? mode 4) (on? (hash-ref (user-by-id (hash-ref repo 'owner_id)) 'repo_admin_change_team_access))))
    (put! rq 'PageIsRepoSettings #t 'LFSStartServer (lfs-on?))
    (match (if (at-least? mode 3) rest '("nothing" "for" "you"))
      ([] (change! rq u repo o mode form (of "action") here))
      (["units"]
       (let-values (((on off why) (unit-changes of)))
         (if why (told rq (settings-link repo "/units") "error" why)
           (begin (set-units! repo on off (yes? (of "enable_close_issues_via_commit_in_any_branch"))) (told rq (settings-link repo "/units") "success" (words "repo.settings.update_settings_success"))))))
      (["avatar"] (let (why (picture-form! 'repository repo of)) (if why (told rq here "error" why) (told rq here "success" (words "repo.settings.update_avatar_success"))))) (["avatar" "delete"] (drop-picture! 'repository repo) (go-to here))
      (["rename_branch"] (rename-form rq u repo mode (of "from") (of "to")))
      (["collaboration"] (new-collaborator! rq repo (string-trim (of "collaborator")) people))
      (["collaboration" "access_mode"]
       (let ((uid (whole (of "uid"))) (mode (whole (of "mode")))) (when (and (<= 1 mode 3) (collaborator repo uid)) (in-transaction (lambda () (set-collaborator! repo uid mode)))) (make-answer 200 [] (u8vector))))
      (["collaboration" "delete"]
       (if (in-transaction (lambda () (remove-collaborator! repo (whole (of "id"))))) (sent-on rq people "success" (words "repo.settings.remove_collaborator_success")) (sent-on rq people "error" "They were no collaborator of this repository.")))
      (["collaboration" "team" . rest]
       (let* ((org-id (hash-ref repo 'owner_id)) (drop? (equal? rest '("delete"))) (name (string-downcase (string-trim (of "team"))))
              (team (if drop? (row "SELECT * FROM team WHERE id = ? AND org_id = ?" (whole (of "id")) org-id) (row "SELECT * FROM team WHERE org_id = ? AND lower_name = ?" org-id name))))
         (cond
          ((not (or drop? (null? rest))) (not-found rq))
          ((not (may-change-teams?)) ((if drop? sent-on told) rq people "error" (words "repo.settings.change_team_access_not_allowed")))
          ((and (not drop?) (string=? name "")) (redirect people)) ((not team) ((if drop? sent-on told) rq people "error" (words "form.team_not_exist")))
          (drop? (try-to (lambda () (remove-team-repo! team repo) (sent-on rq people "success" (words "repo.settings.remove_team_success"))) (cut sent-on rq people "error" <>)))
          ((has-repo? team repo) (told rq people "error" (words "repo.settings.add_team_duplicate")))
          (else (try-to (lambda () (add-team-repo! team repo) (told rq people "success" (words "repo.settings.add_team_success"))) (cut told rq people "error" <>))))))
      (["keys"] (new-key! rq repo of))
      (["keys" "delete"]
       (let ((key (deploy-key repo (whole (of "id")))) (back (settings-link repo "/keys")))
         (cond (key (in-transaction (lambda () (drop-deploy-key! key))) (sent-on rq back "success" (words "repo.settings.deploy_key_deletion_success"))) (else (sent-on rq back "error" "This repository has no such key.")))))
      (["migrate" . rest] (migrate-form rq repo rest))
      (["lfs" . rest] (lfs-form rq u repo rest form))
      (["hooks" "git" . rest] (git-hooks-page rq repo rest form))
      (["hooks" . rest] (hooks-page rq (hooks-here rq repo) rest form))
      (["actions" . rest] (if (memv 10 (repo-units repo)) (begin (put! rq 'PageIsRepoSettings #t) (settings-of-actions rq (actions-here repo) rest form)) (not-found rq)))
      ([(or "branches" "tags") . _] (rules-form rq u repo o mode directory rest form))
      (else (not-found rq)))))

;; the general settings: many forms at one address, told apart by `action`
(def (change! rq u repo o mode form action here)
  (def of (cut form-value form <>)) (def owner? (at-least? mode 4)) (def named? (string=? (of "repo_name") (whole-name repo)))
  (def (again . wrong) (apply wrong! rq wrong) (options-page rq repo o mode)) (def saved "repo.settings.update_settings_success")
  (def (done to key . args) (told rq to "success" (apply words key args)))
  (def (sure thunk) (cond ((not owner?) (not-found rq)) ((not named?) (again (tr-text "form.enterred_invalid_repo_name"))) (else (thunk)))) ; its owners only, and the name typed out
  (def (or-why thunk)                       ; what can't be done is said on the page
    (try-making thunk
      (lambda (kind what)
        (case kind
          ((public) (again (tr-text "form.repository_force_private"))) ((blocked) (again (tr-text "repo.settings.new_owner_blocked_doer"))) ((waiting) (again (tr-text "repo.settings.transfer_in_progress"))) ((busy) (again "This repository is still being made."))
          ((gone) (not-found rq))
          (else (say-why! rq u (user-by-id (hash-ref repo 'owner_id)) kind what) (options-page rq repo o mode))))))
  (match action
    ("update"
     (let* ((name (of "repo_name")) (site (of "website")) (most (lambda (key size mark) (again (string-append (tr-text key) (tr-text "form.max_size_error" (number->string size))) mark))))
       (cond
        ((string=? name "") (again (string-append (tr-text "form.RepoName") (tr-text "form.require_error")) 'Err_RepoName)) ((not (repo-name? name)) (again (string-append (tr-text "form.RepoName") (tr-text "form.alpha_dash_dot_error")) 'Err_RepoName))
        ((longer? name 100) (most "form.RepoName" 100 'Err_RepoName)) ((longer? (of "description") 2048) (most "form.Description" 2048 'Err_Description))
        ((not (or (string=? site "") (site? site))) (again (string-append (tr-text "form.Website") (tr-text "form.url_error" "Url")) 'Err_Website)) ((longer? site 1024) (most "form.Website" 1024 'Err_Website))
        (else (or-why (lambda () (let (new (change-repo! u repo [(cons 'name name) (cons 'description (of "description")) (cons 'website site) (cons 'template (yes? (of "template"))) (cons 'private (yes? (of "private")))])) (done (settings-link new) saved))))))))
    ("signing" (set-trust! repo (trust-number (of "trust_model"))) (done here saved))
    ("admin" (if (admin? u) (begin (set-health-check! repo (yes? (of "enable_health_check"))) (done here saved)) (forbidden)))
    ("admin_index"                          ; languages are counted when a page wants them, and issues are searched as they are: nothing to be done; the index of code is made anew
     (cond ((or (not (admin? u)) (and (string=? (of "request_reindex_type") "code") (not (index-on?)))) (forbidden)) ((string=? (of "request_reindex_type") "code") (index-anew! (id-of repo)) (done here "repo.settings.reindex_requested")) ((member (of "request_reindex_type") '("stats" "issues")) (done here "repo.settings.reindex_requested")) (else (not-found rq))))
    ("convert_fork"
     (sure (lambda ()
             (let (owner (user-by-id (hash-ref repo 'owner_id)))
               (cond ((not (on? (hash-ref repo 'is_fork))) (not-found rq)) ((not (room-for-repo? owner)) (told rq here "error" (limit-words owner))) (else (or-why (lambda () (convert-fork! repo) (done (repo-link repo) "repo.settings.convert_fork_succeed")))))))))
    ("transfer"
     (sure (lambda ()
             (let (to (user-by-name (of "new_owner_name")))
               (if (not (and to (memv (hash-ref to 'type) '(0 1)) (or (not (organization? to)) (sees-owner? u to)))) (again (tr-text "form.enterred_invalid_owner_name"))
                 (try-making (lambda () (let-values (((new there?) (transfer! u repo to []))) (if there? (done (settings-link new) "repo.settings.transfer_succeed") (done here "repo.settings.transfer_started" (display-name to)))))
                   (lambda (kind what) (if (eq? kind 'exists) (again (tr-text "repo.settings.new_owner_has_same_repo")) (or-why (lambda () (fault! kind what)))))))))))
    ("cancel_transfer"
     (let* ((t (transfer-of repo)) (to (and t (user-by-id (hash-ref t 'recipient_id)))))
       (cond ((not owner?) (not-found rq)) ((not t) (told rq here "error" (words "repo.settings.transfer_abort_invalid"))) (else (in-transaction (lambda () (drop-transfer! repo))) (done here "repo.settings.transfer_abort_success" (if to (hash-ref to 'name) ""))))))
    ("delete"
     (sure (lambda ()
             (let (owner (user-by-id (hash-ref repo 'owner_id)))
               (or-why (lambda () (delete-repo! u repo) (done (if (organization? owner) (string-append "/org/" (path-escape (hash-ref owner 'name)) "/dashboard") "/") "repo.settings.deletion_success")))))))
    ("delete-wiki" (sure (lambda () (delete-wiki! repo) (done here "repo.settings.wiki_deletion_success"))))
    ("rename-wiki-branch" (sure (lambda () (if (on? (hash-ref repo 'is_archived)) (told rq here "error" (words "repo.settings.wiki_branch_rename_failure")) (begin (rename-wiki-branch! repo) (done here "repo.settings.wiki_branch_rename_success"))))))
    ((or "archive" "unarchive")
     (let (away? (string=? action "archive"))
       (cond ((not owner?) (forbidden)) ((and away? (on? (hash-ref repo 'is_mirror))) (told rq here "error" (words "repo.settings.archive.error_ismirror"))) (else (set-archived! repo away?) (done here (string-append "repo.settings." action ".success"))))))
    ((or "mirror" "mirror-sync" "push-mirror-add" "push-mirror-remove" "push-mirror-sync" "push-mirror-update") (mirror-form rq u repo action of here (lambda () (options-page rq repo o mode))))
    ("convert" (sure (lambda () (if (on? (hash-ref repo 'is_mirror)) (begin (convert-mirror! repo) (done (repo-link repo) "repo.settings.convert_succeed")) (not-found rq)))))
    (else (not-found rq))))

;; the form of the units => what is on, what is off, and why it can't be, or #f. What is off for the whole server stays as it is
(def (unit-changes of)
  (let* ((never (units-off)) (may? (lambda (t) (not (memv t never)))) (on (lambda (name) (yes? (of name)))) (truth (lambda (name) (yes? (of name)))) (wiki? (on "enable_wiki")) (issues? (on "enable_issues")) (out-wiki? (and wiki? (on "enable_external_wiki") (may? 6))) (out-issues? (and issues? (on "enable_external_tracker") (may? 7)))
         (plain (lambda (type name) (if (and (may? type) (on name)) [[type #f 0]] []))) (merge-style (of "pulls_default_merge_style")) (update-style (of "pulls_default_update_style")) (pulls? (and (may? 3) (on "enable_pulls")))
         (l (append (plain 1 "enable_code")
                    (cond (out-wiki? [[6 (config-json "ExternalWikiURL" (of "external_wiki_url")) 0]]) ((and wiki? (not (on "enable_external_wiki")) (may? 5)) [[5 "{}" (if (on "globally_writeable_wiki") 3 0)]]) (else []))
                    (cond (out-issues? [[7 (apply config-json (append-map* (lambda (p) [(symbol->string (car p)) (of (cdr p))]) tracker-fields)) 0]])
                          ((and issues? (not (on "enable_external_tracker")) (may? 2)) [[2 (config-json "EnableTimetracker" (truth "enable_timetracker") "AllowOnlyContributorsToTrackTime" (truth "allow_only_contributors_to_track_time") "EnableDependencies" (truth "enable_issue_dependencies")) 0]]) (else []))
                    (plain 8 "enable_projects") (plain 4 "enable_releases") (plain 9 "enable_packages") (plain 10 "enable_actions")
                    (if (not pulls?) []
                      [[3 (config-json "IgnoreWhitespaceConflicts" (truth "pulls_ignore_whitespace") "AllowMerge" (truth "pulls_allow_merge") "AllowRebase" (truth "pulls_allow_rebase") "AllowRebaseMerge" (truth "pulls_allow_rebase_merge") "AllowSquash" (truth "pulls_allow_squash")
                            "AllowFastForwardOnly" (truth "pulls_allow_fast_forward_only") "AllowManualMerge" (truth "pulls_allow_manual_merge") "AutodetectManualMerge" (truth "enable_autodetect_manual_merge") "AllowRebaseUpdate" (truth "pulls_allow_rebase_update") "DefaultDeleteBranchAfterMerge" (truth "default_delete_branch_after_merge")
                            "DefaultMergeStyle" merge-style "DefaultUpdateStyle" update-style "DefaultAllowMaintainerEdit" (truth "default_allow_maintainer_edit")) 0]])))
         (types (map car l)) (format (of "tracker_url_format")))
    (values l (filter (lambda (t) (and (may? t) (not (memv t types)))) (map car unit-names))
            (cond
             ((not (and (member merge-style '("merge" "rebase" "rebase-merge" "squash" "fast-forward-only" "manually-merged" "rebase-update-only")) (member update-style '("merge" "rebase")))) "There is no such way to merge or to update.")
             ((and out-wiki? (not (outside-url? (of "external_wiki_url")))) (words "repo.settings.external_wiki_url_error")) ((and out-issues? (not (outside-url? (of "external_tracker_url")))) (words "repo.settings.external_tracker_url_error"))
             ((and out-issues? (not (string=? format "")) (not (tracker-format? format))) (words "repo.settings.tracker_url_format_error"))
             ((and out-issues? (not (member (of "tracker_issue_style") '("" "numeric" "alphanumeric" "regexp")))) "There is no such form of an issue's number.")
             ((null? l) (words "repo.settings.update_settings_no_unit")) (else #f)))))
;; where a wiki or tracker elsewhere may be: an address of the web, but neither this machine nor this server's API (validation.IsValidExternalURL)
(def (outside-url? s)
  (let* ((m (rx-find "^(?i:https?)://([^/?#[:space:][:cntrl:]\"<>\\\\]+)([^[:space:][:cntrl:]]*)$" s)) (place (and m (string-downcase (rx-replace "^.*@" (cadr m) "")))) (host (and place (rx-find "^(\\[[0-9a-f:.]+\\]|[^:]*)(?::([0-9]*))?$" place))))
    (and host (not (string=? (cadr host) "")) (not (member (cadr host) '("localhost" "[::1]" "[0:0:0:0:0:0:0:1]"))) (not (rx-find "^(?:\\[::ffff:)?127\\.[0-9.]+\\]?$" (cadr host)))
         (not (string-prefix? (string-append (string-downcase (app-url)) "api") (string-downcase s))) #t)))
(def (tracker-format? s)                    ; {user}, {repo} and {index} with both braces or none
  (and (outside-url? s)
       (let loop ((s s))
         (let (m (rx-find "^(.*?)(\\{?)(?:user|repo|index)+?(\\}?)(.*)$" s)) (or (not m) (and (eq? (string=? (list-ref m 2) "") (string=? (list-ref m 3) "")) (loop (list-ref m 4))))))))

(def (new-collaborator! rq repo name back)
  (let* ((owner (user-by-id (hash-ref repo 'owner_id))) (u (user-by-name name)) (no (lambda (key) (told rq back "error" (words key)))))
    (cond
     ((or (string=? name "") (string=? (string-downcase name) (hash-ref owner 'lower_name))) (redirect back))
     ((not u) (no "form.user_not_exist")) ((organization? u) (no "repo.settings.org_not_allowed_to_be_collaborator")) ((not (on? (hash-ref u 'is_active))) (no "repo.settings.add_collaborator_inactive_user"))
     ((not (memv (hash-ref u 'type) '(0 4 5))) (no "form.user_not_exist")) ((collaborator repo (id-of u)) (no "repo.settings.add_collaborator_duplicate"))
     ((and (organization? owner) (org-owner? (id-of u) (id-of owner))) (no "repo.settings.add_collaborator_owner"))
     ((blocked? u (id-of owner)) (no "repo.settings.add_collaborator_blocked_our")) ((blocked? owner (id-of u)) (no "repo.settings.add_collaborator_blocked_them"))
     (else (in-transaction (lambda () (set-collaborator! repo (id-of u) 2) (post! (rq-user rq) repo u 'collaborator))) (told rq back "success" (words "repo.settings.add_collaborator_success"))))))

(def (new-key! rq repo of)
  (let* ((title (of "title")) (content (of "content")) (back (settings-link repo "/keys"))
         (again (lambda wrong (apply wrong! rq wrong) (put! rq 'title title 'content content 'Title (tr-text "repo.settings.deploy_keys")) (keys-page rq repo))) (fault (lambda (field words mark) (again (string-append (tr-text field) words) mark))))
    (cond
     ((setting-on? "server.DISABLE_SSH" #f) (told rq back "info" (words "settings.ssh_disabled")))
     ((string=? title "") (fault "form.Title" (tr-text "form.require_error") 'Err_Title)) ((longer? title 50) (fault "form.Title" (tr-text "form.max_size_error" "50") 'Err_Title)) ((string=? content "") (fault "form.Content" (tr-text "form.require_error") 'Err_Content))
     (else
      (try-making
       (lambda () (try-to (lambda () (let (key (add-deploy-key! repo title (key-line-of content) (yes? (of "is_writable")))) (told rq back "success" (words "repo.settings.add_key_success" (hash-ref key 'name))))) (cut told rq back "error" <>)))
       (lambda (kind _)
         (case kind ((key-here) (again (tr-text "repo.settings.key_been_used") 'Err_Content)) ((key-taken) (again (tr-text "settings.ssh_key_been_used") 'Err_Content)) (else (again (tr-text "repo.settings.key_name_used") 'Err_Title)))))))))

;;; The head's buttons: whoever sees a repository may watch and star it, also an archived one

(def (stars-off?) (setting-on? "repository.DISABLE_STARS" #f))
(define-form! "action"
  (lambda (rq u repo o mode directory rest form)
    (def (shown template)
      (let (now (repo-by-id (id-of repo)))
        (set-field! o 'NumWatches (or (hash-ref now 'num_watches) 0)) (set-field! o 'NumStars (or (hash-ref now 'num_stars) 0))
        (put! rq 'IsStaringRepo (starred? u repo) 'RepoWatchSelection (watching (row "SELECT * FROM watch WHERE user_id = ? AND repo_id = ?" (id-of u) (id-of repo))))
        (html-answer (fragment rq template (rq-data rq)))))
    (def (watch! . parts) (in-transaction (lambda () (watch-parts! (id-of u) (id-of repo) parts #t))) (shown "repo/watch_unwatch"))
    (def (answered! yes?)
      (let (t (transfer-of repo))
        (cond
         ((not (and t (may-accept? u t))) (told rq (repo-link repo) "error" "There is nothing here for you to accept or to reject."))
         (yes? (try-making (lambda () (let (new (accept-transfer! u repo)) (told rq (repo-link new) "success" (words "repo.settings.transfer.success"))))
                 (lambda (kind _) (told rq (repo-link repo) "error" (if (memq kind '(exists files)) (words "repo.settings.new_owner_has_same_repo") "This repository is no longer offered.")))))
         (else (in-transaction (lambda () (drop-transfer! repo))) (told rq (if (at-least? (mode-of u (id-of repo)) 1) (repo-link repo) "/") "success" (words "repo.settings.transfer.rejected"))))))
    (match rest
      (["watch" "select"] (let (of (lambda (k) (yes? (form-value form k)))) (watch! (of "watch_issues") (of "watch_pull_requests") (of "watch_releases"))))
      (["watch"] (watch! #t #t #t)) (["unwatch"] (watch! #f #f #f))
      ([(or "star" "unstar")] (if (stars-off?) (not-found rq) (begin (in-transaction (lambda () (star! u repo (string=? (car rest) "star")))) (shown "repo/star_unstar"))))
      (["accept_transfer"] (answered! #t)) (["reject_transfer"] (answered! #f))
      (else (not-found rq)))))

(define-form! "topics"
  (lambda (rq u repo o mode directory rest form)
    (let-values (((good bad) (sorted-topics (string-split (string-trim (form-value form "topics")) #\,))))
      (def (no names key) (json-answer 422 (go-map 'invalidTopics names 'message (tr key))))
      (cond ((or (pair? rest) (not (at-least? mode 3))) (not-found rq)) ((> (length good) most-topics) (no (void) "repo.topic.count_prompt")) ((pair? bad) (no bad "repo.topic.format_prompt"))
            (else (in-transaction (lambda () (set-topics! repo good))) (json-answer 200 (go-map 'status "ok")))))))

;;; Who stars it, who watches it: those one may see

(def cards 36)
(def (people-page rq title none mark from id total)
  (let ((at (max 1 (min (whole (query rq "page") 1) (quotient (+ total cards -1) cards)))) (u (rq-user rq)))
    (put! rq 'Title (tr-text title) 'CardsTitle (tr-text title) 'CardsNoneMsg (tr-text none) mark #t 'Page (pagination total cards at 5)
      'Cards (map (lambda (r) (let (x (user-object r)) (for-each (lambda (k name) (set-field! x k (text (hash-ref r name)))) '(Website Location) '(website location)) (set-field! x 'CreatedUnix (hash-ref r 'created_unix)) x))
                  (filter (lambda (r) (sees-owner? u r)) (rows (string-append "SELECT user.* FROM " from  " ORDER BY " (if (eq? mark 'PageIsStargazers) "star.id" "watch.id") " LIMIT ? OFFSET ?") id cards (* cards (- at 1))))))
    (page rq 200 "repo/watchers")))
(define-repo-page! "stars"
  (lambda (rq repo o mode directory refs home rest)
    (if (or (pair? rest) (stars-off?)) (no-such-page rq) (people-page rq "repo.stargazers" "stars.list.none" 'PageIsStargazers "user JOIN star ON star.uid = user.id WHERE star.repo_id = ?" (id-of repo) (or (hash-ref repo 'num_stars) 0)))))
(define-repo-page! "watchers"
  (lambda (rq repo o mode directory refs home rest)
    (if (pair? rest) (no-such-page rq)
      (people-page rq "repo.watchers" "watch.list.none" 'PageIsWatchers "user JOIN watch ON watch.user_id = user.id WHERE watch.repo_id = ? AND (watch.watch_selection_issues OR watch.watch_selection_pull_requests OR watch.watch_selection_releases)" (id-of repo) (or (hash-ref repo 'num_watches) 0)))))

;; /user/search_candidates: whom the box for a collaborator or a member of a team offers
(def (candidates rq)
  (let* ((u (rq-user rq)) (q (string-downcase (string-trim (query rq "q")))) (like (string-append "%" (rx-replace* "[%_\\\\]" q "\\\\\\0") "%")))
    (if (not u) (sign-in-first rq)
      (json-answer 200 (go-map 'data (map (cut user-for (make-call rq u #f 'all #f #f #f 0 []) <>)
                                          (filter (lambda (r) (sees-owner? u r)) (rows "SELECT * FROM user WHERE type = 0 AND is_active = 1 AND (lower_name LIKE ? ESCAPE '\\' OR lower(full_name) LIKE ? ESCAPE '\\') ORDER BY lower_name LIMIT ?" like like (number "ui.MEMBERS_PAGING_NUM" "20")))))))))
