;;; model.ss: users and repositories as the templates see them, and who may do what.
(import "../text/lists" :std/string/misc "../text/patterns" "../template/value" "settings" "locale" "helpers" "db" "choices" (only-in "places" own-name))
(export #t outside-link email-picture hash-picture default-picture)

(def (text v) (or v ""))
(def (on? v) (and v (not (eqv? v 0))))
(def (user-by-name name) (row "SELECT * FROM user WHERE lower_name = ?" (string-downcase name)))
;; who workflows act as (id -2): no row of the database. What one may do is its task's: that has 'task_repo_id and 'task_reads_only besides (action-tasks.ss)
(def actions-user
  (let (u (hash (id -2) (lower_name "forgejo-actions") (name "forgejo-actions") (full_name "Forgerbil Actions") (email "noreply@forgejo.org") (type 4) (is_active 1) (email_notifications_preference "disabled")))
    (for-each (lambda (k) (hash-put! u k "")) '(passwd passwd_hash_algo login_name location website pronouns rands salt language description avatar avatar_email diff_view_style theme))
    (for-each (lambda (k) (hash-put! u k 0)) '(keep_email_private must_change_password login_type login_source created_unix updated_unix last_login_unix last_repo_visibility is_admin is_restricted allow_git_hook allow_import_local allow_create_organization prohibit_login use_custom_avatar num_followers num_following num_stars num_repos num_teams num_members visibility repo_admin_change_team_access keep_activity_private keep_pronouns_private enable_repo_unit_hints max_repo_creation))
    u))
;; where a repository's picture is, "" when it has none and app.ini names no other for it
(def (repo-picture repo)
  (let ((a (text (hash-get repo 'avatar))) (instead (setting "picture.REPOSITORY_AVATAR_FALLBACK" "none")))
    (cond ((not (string=? a "")) (string-append "/repo-avatars/" (path-escape a))) ((string=? instead "random") (string-append "/repo-avatars/" (number->string (hash-ref repo 'id))))
          ((string=? instead "image") (setting "picture.REPOSITORY_AVATAR_FALLBACK_IMAGE" "/assets/img/repo_default.png")) (else ""))))
(def (user-by-id id) (if (eqv? id -2) actions-user (row "SELECT * FROM user WHERE id = ?" id)))
(def (actions-user? u) (and u (eqv? (hash-ref u 'id) -2)))
(def (no-reply) (setting "service.NO_REPLY_ADDRESS" (string-append "noreply." (setting "server.DOMAIN" "localhost"))))
;; an account's row: the address that stands for a hidden one is of who has that name, whoever else may have got hold of it (by a new name, or before this was looked at)
(def (owner-of-address email)
  (let ((e (string-downcase email)) (hidden (string-append "@" (string-downcase (no-reply)))))
    (and (not (string=? e ""))
         (or (and (string-suffix? hidden e) (user-by-name (substring e 0 (- (string-length e) (string-length hidden)))))
             (row "SELECT u.* FROM user u JOIN email_address e ON e.uid = u.id WHERE e.lower_email = ? AND e.is_activated = 1" e)))))
(def (repo-by-id id) (and id (> id 0) (row "SELECT * FROM repository WHERE id = ?" id)))
(def (repo-by-name owner name) (row "SELECT * FROM repository WHERE owner_id = ? AND lower_name = ?" (hash-ref owner 'id) (string-downcase name)))

(def (display-name u) (let (full (text (hash-ref u 'full_name))) (if (or (string=? (string-trim full) "") (not (setting-on? "ui.DEFAULT_SHOW_FULL_NAME" #f))) (hash-ref u 'name) full)))
;; who has no picture gets one drawn when it is first asked for; `pictures` says how
(def drawer (lambda (u) ""))
(def (set-drawer! f) (set! drawer f))
(def (avatar-link u size)
  (if (or (on? (hash-get u 'use_custom_avatar)) (<= (hash-ref u 'id) 0) (setting-on? "server.OFFLINE_MODE" #t) (gravatar-off?)) (kept-picture u size)
    (email-picture (text (hash-get u 'avatar_email)) size)))
(def (kept-picture u size)
  (let* ((a (text (hash-ref u 'avatar))) (a (if (and (string=? a "") (> (hash-ref u 'id) 0) (not (on? (hash-get u 'use_custom_avatar)))) (drawer u) a)))
    (cond ((string=? a "") "/assets/img/avatar_default.png")
          ((<= 1 size 128) (string-append "/avatars/" a "?size=" (if (<= size 64) "64" "128")))  ; the sizes kept: 64 and 128
          (else (string-append "/avatars/" a)))))
(def (visibility n) (new-object 'Visibility 'Number (or n 0) 'IsPublic (eqv? n 0) 'IsLimited (eqv? n 1) 'IsPrivate (eqv? n 2) 'String (case n ((1) "limited") ((2) "private") (else "public"))))

;; may they write programs git runs at a push (git-hooks.ss)?
(def (may-edit-hooks? u) (and u (not (setting-on? "security.DISABLE_GIT_HOOKS" #t)) (or (on? (hash-ref u 'is_admin)) (on? (hash-ref u 'allow_git_hook)))))
(def (user-object u)
  (let* ((of (cut hash-ref u <>)) (name (of 'name)) (link (string-append "/" (path-escape name))) (organization? (eqv? (of 'type) 1)))
    (new-object 'User 'OrganisationLink (string-append "/org" link) 'ID (of 'id) 'Name name 'LowerName (of 'lower_name) 'FullName (text (of 'full_name)) 'Email (of 'email) 'Theme (text (of 'theme)) 'IsAdmin (on? (of 'is_admin)) 'IsActive (on? (of 'is_active))
      'HomeLink link 'HTMLURL (string-append (app-url) (path-escape name)) 'IsOrganization organization? 'IsIndividual (eqv? (of 'type) 0) 'DisplayName (if (string=? (string-trim (text (of 'full_name))) "") name (of 'full_name)) 'GetDisplayName (display-name u)
      'Visibility (visibility (of 'visibility)) 'AvatarLink (lambda _ (outside-link (avatar-link u 0)))
      'AvatarLinkWithSize (lambda (ctx size) (avatar-link u size)) 'CanEditGitHook (may-edit-hooks? u) 'CanCreateOrganization (or (on? (of 'is_admin)) (on? (of 'allow_create_organization)))
      'EnableRepoUnitHints (on? (of 'enable_repo_unit_hints)) 'NumRepos (or (of 'num_repos) 0) 'ShortName (cut ellipsis name <>) 'KeepEmailPrivate (on? (of 'keep_email_private)) 'GetShortDisplayNameLinkHTML (html (string-append "<a class=\"author text black tw-font-semibold muted\" href=\"" link "\">" (html-text (display-name u)) "</a>")))))

(def avatar-utils
  (let (draw (lambda (user size class) (let (link (field user 'AvatarLinkWithSize [(void) (* 2 size)])) ; nobody here: the writer of what was brought here from elsewhere, say
                                    (if (and (string? link) (not (string=? link ""))) (avatar-html link size (class-names class) (text (field user 'DisplayName []))) (avatar-html "/assets/img/avatar_default.png" size (class-names class) "")))))
   (new-object 'AvatarUtils
    'Avatar (lambda (user (size 28) (class "")) (draw user size class))
    'AvatarByAction (lambda (action (size 28) (class "")) (draw (field action 'ActUser []) size class))
    'AvatarByEmail (lambda (email name (size 28) (class "")) (avatar-html (email-picture (text email) (* 2 size)) size (class-names class) (text name))))))
(def (class-names class) (if (string=? class "") "ui avatar tw-align-middle" (string-append "ui avatar tw-align-middle " class)))

;;; Which repositories someone may read, as a condition on `repository` (AccessibleRepositoryCondition), and its values.
(def (readable-condition doer)
  (cond
   ((not doer) (values "(repository.is_private = 0 AND repository.owner_id NOT IN (SELECT id FROM user WHERE visibility IN (1, 2)))" []))
   ((on? (hash-ref doer 'is_admin)) (values "1 = 1" []))
   ((actions-user? doer) (values "(repository.id = ? OR (repository.is_private = 0 AND repository.owner_id NOT IN (SELECT id FROM user WHERE visibility IN (1, 2))))" [(or (hash-get doer 'task_repo_id) 0)]))
   (else
    (let (id (hash-ref doer 'id))
      (values (string-append "(repository.owner_id = ? OR repository.id IN (SELECT repo_id FROM access WHERE user_id = ? AND mode > 0)"
                             " OR repository.id IN (SELECT team_repo.repo_id FROM team_repo JOIN team_user ON team_user.team_id = team_repo.team_id JOIN team ON team.id = team_repo.team_id WHERE team_user.uid = ? AND (team.authorize > 0 OR team.id IN (SELECT team_id FROM team_unit WHERE access_mode > 0)))"
                             (if (on? (hash-ref doer 'is_restricted)) "" " OR (repository.is_private = 0 AND repository.owner_id NOT IN (SELECT id FROM user WHERE visibility = 2)) OR (repository.is_private = 0 AND repository.owner_id IN (SELECT org_id FROM org_user WHERE uid = ?))") ")")
              (if (on? (hash-ref doer 'is_restricted)) [id id id] [id id id id]))))))

;;; Access: 0 none, 1 read, 2 write, 3 admin, 4 owner (models/perm/access). A mode is one of these numbers, the same for the whole
;;; repository, or (someone's in an organisation's repository, by teams) `rights`: a level and a number for each unit. So it is never
;;; compared as it is: at-least?, unit-mode and can? know both.

(defstruct rights (level units) final: #t)  ; units: ((type . number) …), none of them 0, never empty
(def (at-least? mode least)                 ; of the repository as a whole; 1: may see something of it
  (if (rights? mode) (or (<= least 1) (>= (rights-level mode) least)) (>= mode least)))
(def (unit-mode mode unit) (if (rights? mode) (let (p (assv unit (rights-units mode))) (if p (cdr p) 0)) mode))
(def (can? mode repo unit least) (and (>= (unit-mode mode unit) least) (memv unit (repo-units repo)) #t))
(def (some-unit? mode least) (if (rights? mode) (ormap (lambda (p) (>= (cdr p) least)) (rights-units mode)) (>= mode least)))
(def (limited mode most)                    ; no more than that, wherever
  (cond ((not (rights? mode)) (min mode most)) ((<= most 0) 0) (else (make-rights (min (rights-level mode) most) (map (lambda (p) (cons (car p) (min (cdr p) most))) (rights-units mode))))))

;;; Organisations: who belongs to them, and what its teams give in a repository

(def (member-of? id org-id) (and (value "SELECT id FROM org_user WHERE uid = ? AND org_id = ?" id org-id) #t))
(def (org-owner? id org-id)                 ; in its team of owners (IsOwnedBy); no word about site admins
  (and (value "SELECT team_user.id FROM team_user JOIN team ON team.id = team_user.team_id WHERE team.org_id = ? AND team.authorize = 4 AND team_user.uid = ?" org-id id) #t))
(def (makes-repos-in? u org)                ; as an owner, or by a team that may; no word about site admins
  (and (value "SELECT team.id FROM team JOIN team_user ON team_user.team_id = team.id WHERE team.can_create_org_repo = 1 AND team_user.uid = ? AND team_user.org_id = ? LIMIT 1" (hash-ref u 'id) (hash-ref org 'id)) #t))
(def (transfer-of repo) (row "SELECT * FROM repo_transfer WHERE repo_id = ?" (hash-ref repo 'id)))
(def (may-accept? u transfer)               ; whom it is offered to, or who may make repositories there
  (let (to (user-by-id (hash-ref transfer 'recipient_id))) (and u to (if (organization? to) (makes-repos-in? u to) (eqv? (hash-ref u 'id) (hash-ref to 'id))) #t)))
(def (organization? owner) (eqv? (hash-ref owner 'type) 1))
(def (sees-owner? doer owner)               ; HasOrgOrUserVisible
  (let (seen (or (hash-ref owner 'visibility) 0))
    (cond ((not doer) (eqv? seen 0)) ((or (on? (hash-ref doer 'is_admin)) (eqv? (hash-ref doer 'id) (hash-ref owner 'id))) #t)
          ((or (eqv? seen 2) (on? (hash-ref doer 'is_restricted))) (member-of? (hash-ref doer 'id) (hash-ref owner 'id))) (else #t))))
(def (organization-mode doer owner repo)
  (let* ((me (hash-ref doer 'id)) (id (hash-ref repo 'id)) (collaborator? (value "SELECT id FROM collaboration WHERE user_id = ? AND repo_id = ?" me id)) (open? (not (or (on? (hash-ref repo 'is_private)) (on? (hash-ref doer 'is_restricted))))))
    (if (not (or collaborator? (sees-owner? doer owner))) 0
      (let* ((level (or (value "SELECT mode FROM access WHERE user_id = ? AND repo_id = ?" me id) (if open? 1 0)))
             (teams (rows "SELECT team.id, team.authorize FROM team JOIN team_user ON team_user.team_id = team.id JOIN team_repo ON team_repo.team_id = team.id WHERE team.org_id = ? AND team_user.uid = ? AND team_repo.repo_id = ?" (hash-ref owner 'id) me id))
             (highest (foldl max 0 (map (cut hash-ref <> 'authorize) teams))))
        (if (>= highest 3) highest
          (let* ((given (append-all (map (lambda (t) (rows "SELECT type, access_mode FROM team_unit WHERE team_id = ? AND access_mode > 0" (hash-ref t 'id))) teams)))
                 (units (filter-map (lambda (unit)
                                      (let (by-teams (foldl max 0 (map (cut hash-ref <> 'access_mode) (filter (lambda (g) (eqv? (hash-ref g 'type) unit)) given))))
                                        (let (n (max by-teams (if collaborator? level 0) (if open? 1 0))) (and (> n 0) (cons unit n)))))
                                    (repo-units repo))))
            (if (null? units) 0 (make-rights level units))))))))

(def (access-mode doer owner repo)
  (let (mode (access-mode* doer owner repo))
    (if (and doer (at-least? mode 1) (< (unit-mode mode 5) 2) (not (on? (hash-ref repo 'is_private))) (not (on? (hash-ref doer 'is_restricted))) (on? (hash-ref doer 'is_active)) (not (on? (hash-ref doer 'prohibit_login)))
             (value "SELECT id FROM repo_unit WHERE repo_id = ? AND type = 5 AND default_permissions = 3" (hash-ref repo 'id))) ; a wiki everybody who is signed in may write
      (make-rights (if (rights? mode) (rights-level mode) mode) (cons (cons 5 2) (if (rights? mode) (filter (lambda (p) (not (eqv? (car p) 5))) (rights-units mode)) (map (lambda (unit) (cons unit mode)) (filter (lambda (unit) (not (eqv? unit 5))) (repo-units repo))))))
      mode)))
(def (access-mode* doer owner repo)
  (let* ((private? (on? (hash-ref repo 'is_private))) (seen (hash-ref owner 'visibility)) (organization? (eqv? (hash-ref owner 'type) 1))
         (public (cond (private? 0) ((eqv? seen 0) 1) ((and (eqv? seen 1) doer (not (on? (hash-ref doer 'is_restricted)))) 1) (else 0))))
    (cond
     ((not doer) public)
     ((actions-user? doer) (let (seen (if (or private? (not (eqv? seen 0))) 0 1)) (if (eqv? (hash-get doer 'task_repo_id) (hash-ref repo 'id)) (if (hash-get doer 'task_reads_only) 1 2) seen))) ; a job: its own repository, and what everybody sees
     ((or (not (on? (hash-ref doer 'is_active))) (on? (hash-ref doer 'prohibit_login))) public)
     ((or (on? (hash-ref doer 'is_admin)) (eqv? (hash-ref doer 'id) (hash-ref owner 'id))) 4)
     (organization? (organization-mode doer owner repo))
     (else (max (if (on? (hash-ref doer 'is_restricted)) 0 public)
                (or (value "SELECT mode FROM access WHERE user_id = ? AND repo_id = ?" (hash-ref doer 'id) (hash-ref repo 'id)) 0))))))

(def unit-types '((Code . 1) (Issues . 2) (PullRequests . 3) (Releases . 4) (Wiki . 5) (ExternalWiki . 6) (ExternalTracker . 7) (Projects . 8) (Packages . 9) (Actions . 10)))
(def (unit-number u) (if (number? u) u (field u 'Value []))) ; templates have numbers, on the page of units objects
(def (kept! table key make) (or (hash-get table key) (let (v (make)) (hash-put! table key v) v)))   ; what is asked for more than once
;; who had this name once, by its present row; callers ask who may see them
(def (user-moved name) (row "SELECT user.* FROM user JOIN user_redirect r ON r.redirect_user_id = user.id WHERE r.lower_name = ?" (string-downcase name)))
;; the address a repository or its owner had once => where it is now. Whoever sends somebody on asks first whether they may see it
(def (repo-moved owner-name repo-name)
  (let* ((owner (or (user-by-name owner-name) (let (r (row "SELECT redirect_user_id FROM user_redirect WHERE lower_name = ?" (string-downcase owner-name))) (and r (user-by-id (hash-ref r 'redirect_user_id)))))))
    (and owner
         (or (repo-by-name owner repo-name) (let (r (row "SELECT redirect_repo_id FROM repo_redirect WHERE owner_id = ? AND lower_name = ?" (hash-ref owner 'id) (string-downcase repo-name))) (and r (repo-by-id (hash-ref r 'redirect_repo_id))))))))
(def (mode-of doer repo-id) (let* ((r (repo-by-id repo-id)) (owner (and r (user-by-id (hash-ref r 'owner_id))))) (if owner (access-mode doer owner r) 0)))
(def (repo-units repo) (let (off ((vector-ref switched-off 0))) (filter (lambda (t) (not (memv t off))) (map (cut hash-ref <> 'type) (rows "SELECT type FROM repo_unit WHERE repo_id = ?" (hash-ref repo 'id))))))
(def (permission-object mode units)
  (let (can (lambda (least) (lambda (u) (let (unit (unit-number u)) (and (>= (unit-mode mode unit) least) (memv unit units) #t)))))
    (new-object 'Permission 'AccessMode mode 'IsAdmin (at-least? mode 3) 'IsOwner (at-least? mode 4) 'HasAccess (at-least? mode 1) 'CanRead (can 1) 'CanWrite (can 2)
      'CanReadAny (lambda us (ormap (can 1) us)) 'CanReadIssuesOrPulls (lambda (pull?) ((can 1) (if pull? 3 2))) 'CanWriteIssuesOrPulls (lambda (pull?) ((can 2) (if pull? 3 2))))))

;; the same repository, but its wiki is meant: a git repository of its own beside it, without branches in the database or rules
(def (as-wiki repo) (let (r (hash-copy repo)) (hash-put! r 'wiki? #t) r))
(def (wiki? repo) (hash-get repo 'wiki?))
(def (wiki-branch repo) (let (b (text (hash-ref repo 'wiki_branch))) (if (string=? b "") (setting "repository.DEFAULT_BRANCH" "main") b)))
(def (repo-path repo) (string-append (repositories) "/" (string-downcase (hash-ref repo 'owner_name)) "/" (hash-ref repo 'lower_name) (if (wiki? repo) ".wiki.git" ".git")))
(def (repo-link repo) (string-append "/" (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name))))
(def (count-issues repo pull? closed?)
  (value "SELECT count(*) FROM issue WHERE repo_id = ? AND is_pull = ? AND is_closed = ?" (hash-ref repo 'id) (if pull? 1 0) (if closed? 1 0)))

(def (ssh-link repo)
  (let ((user (setting "server.SSH_USER" (setting "server.BUILTIN_SSH_SERVER_USER" (setting "RUN_USER" (own-name))))) (domain (setting "server.SSH_DOMAIN" (setting "server.DOMAIN" "localhost"))) (port (setting "server.SSH_PORT" "22"))
        (path (string-append (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)) ".git")))
    (let (domain (if (and (string-index domain #\:) (not (string-prefix? "[" domain))) (string-append "[" domain "]") domain))
      (cond ((not (string=? port "22")) (string-append "ssh://" user "@" domain ":" port "/" path)) ((setting-on? "repository.USE_COMPAT_SSH_URI" #t) (string-append "ssh://" user "@" domain "/" path)) (else (string-append user "@" domain ":" path))))))
(def (url-host url) (let (m (rx-find "^[a-zA-Z][a-zA-Z0-9+.-]*://([^/?#]*)" url)) (if m (last (string-split (cadr m) #\@)) "")))
(def switched-off (vector (lambda () [])))         ; the units switched off for the whole server: `repositories` says which
;; is all on that Forgejo proposes to switch on? One of a group is enough; releases aren't among them
(def (all-units? has)
  (let (off ((vector-ref switched-off 0)))
    (andmap (lambda (group) (let (there (filter (lambda (u) (not (memv u off))) group)) (or (null? there) (ormap has there)))) '((1) (3) (8) (9) (10) (2 7) (5 6)))))
(def (flags-of repo) (map (cut hash-ref <> 'name) (rows "SELECT name FROM forgejo_repo_flag WHERE repo_id = ? ORDER BY id" (hash-ref repo 'id)))) ; flags.ss
(def (repo-object repo owner units)
  (let* ((of (cut hash-ref repo <>)) (link (repo-link repo)) (full (string-append (of 'owner_name) "/" (of 'name))) (url (string-append (app-url) (substring link 1 (string-length link))))
         (has (lambda (u) (and (memv u units) #t))) (int (lambda (n) (or (of n) 0))))
    (new-object 'Repository 'ID (of 'id) 'Name (of 'name) 'FullName full 'OwnerName (of 'owner_name) 'Owner (user-object owner) 'Description (text (of 'description)) 'Website (text (of 'website))
      'Link link 'HTMLURL url 'APIURL (string-append (app-url) "api/v1/repos/" full) 'DefaultBranch (text (of 'default_branch)) 'IsPrivate (on? (of 'is_private)) 'IsEmpty (on? (of 'is_empty)) 'IsArchived (on? (of 'is_archived))
      'OriginalURL (text (hash-get repo 'original_url)) 'GetOriginalURLHostname (lambda _ (url-host (text (hash-get repo 'original_url)))) 'IsMirror (on? (of 'is_mirror)) 'IsFork (on? (of 'is_fork)) 'IsTemplate (on? (of 'is_template)) 'IsGenerated (on? (int 'template_id)) 'IsBeingCreated (eqv? (of 'status) 1) 'IsBeingMigrated (eqv? (of 'status) 1) 'IsBroken (eqv? (of 'status) 3)
      'NumStars (int 'num_stars) 'NumWatches (int 'num_watches) 'NumForks (int 'num_forks) 'NumOpenIssues (lambda _ (count-issues repo #f #f)) 'NumOpenPulls (lambda _ (count-issues repo #t #f))
      'NumOpenProjects (- (int 'num_projects) (int 'num_closed_projects)) 'NumOpenMilestones (- (int 'num_milestones) (int 'num_closed_milestones)) 'ObjectFormatName (of 'object_format_name)
      'Size (int 'size) 'SizeDetailsString (lambda _ (if (and (zero? (int 'lfs_size)) (not (setting-on? "server.LFS_START_SERVER" #f))) (tr-text "repo.size_format.no_lfs" "git" (size-text (int 'git_size))) (tr-text "repo.size_format" "git" (size-text (int 'git_size)) "lfs" (size-text (int 'lfs_size))))) 'ArchivedUnix (int 'archived_unix) 'UpdatedUnix (int 'updated_unix)
      'IsFlagged (lambda _ (pair? (flags-of repo))) 'ListFlags (lambda _ (map (lambda (name) (new-object 'RepoFlag 'Name name)) (flags-of repo)))
      'CanCreateBranch (not (on? (of 'is_mirror))) 'CanEnableEditor (not (or (on? (of 'is_mirror)) (on? (of 'is_archived)))) 'CanEnablePulls (not (or (on? (of 'is_mirror)) (on? (of 'is_empty)))) 'AllowsPulls (lambda _ (has 3))
      'UnitEnabled (lambda (ctx u) (has (unit-number u))) 'AllUnitsEnabled (lambda _ (all-units? has)) 'DescriptionHTML (lambda _ ((vector-ref describe 0) (text (of 'description))))
      'RelAvatarLink (lambda _ (repo-picture repo)) 'CommitLink (lambda (id) (string-append link "/commit/" id)) 'CloneLink (clone-object repo url) 'GetWikiBranchName (let (b (text (of 'wiki_branch))) (if (string=? b "") (setting "repository.DEFAULT_BRANCH" "main") b)))))
(def (clone-object repo url) (new-object 'CloneLink 'HTTPS (string-append url ".git") 'SSH (ssh-link repo)))

