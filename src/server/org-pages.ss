;;; org-pages.ss: organisations' own pages (routers/web/org, services/context/org.go): /<name>, /org/create, /org/<name>/members, teams,
;;; dashboard and settings. What happens is in orgs.ss. Who may is decided here, in `with-org`: a **security boundary**.
;;; Not here yet, so left out of the menu of settings: packages, Actions, storage.
(import "../text/lists" (only-in "action-settings" settings-of-actions make-actions-place) (only-in "packages" packages-on?) (only-in "package-rules" rules-page) (only-in "repositories" try-making) "invitations" (only-in "accounts" address?) (only-in "mail" mail-on?) :std/net/http/server :std/string/misc "../text/patterns" :std/crypto/digest
        (only-in "pulls" ref-name?) "pictures" (only-in "funding" put-funding!) (only-in "people-changes" rename-account!) (only-in "repo-changes" mark-shown-of!) (only-in "oauth" oauth-on? apps-of app-object) (only-in "oauth-pages" apps-page! apps-post!) "../template/value" "settings" "locale" "helpers" "db" (only-in "quota" quota-on?) (only-in "storage-page" storage-overview!) "git" "model" "web" "page" "markup" (only-in "renderers" shown-as) "language" (only-in "code-index" index-on?) "activity" "orgs" (only-in "repo" text? lines-of) (only-in "accounts" words site? site-schemes)
        (only-in "issues" set-field! label-object like unique append-map*) (only-in "issue-write" insert! id-of) (only-in "issue-forms" go-to json-answer whole yes? longer? sign-in-first) (only-in "issue-sets" fault colour-of change-label! delete-label! label-sets label-set)
        (only-in "settings-pages" try-to told sent-on wrong!) "hook-pages" (only-in "api" make-call found-page) (only-in "api-orgs" team-json) (only-in "api-objects" null))
(export filters! list-params repos-found! usual-order orders order-asked show-profile! marked-text page-number size-of following?
        repo-topic-names ctx-row ctx-teams with-org with-team org-object team-object units-shown org-home org-follow org-page create-org-page may-create-orgs? assign-org! the-org ids->map)

;;; Which organisation, and who asks

(defstruct ctx (row me owner? member? link teams) final: #t)
(def (admin? u) (and u (on? (hash-ref u 'is_admin))))
(def (the-org rq name)                      ; #f: there is none, or it isn't theirs to see
  (let ((o (user-by-name name)) (me (rq-user rq)))
    (and o (organization? o) (sees-owner? me o)
         (let* ((id (id-of o)) (owner? (and me (or (admin? me) (org-owner? (id-of me) id)))) (member? (and me (or owner? (member-of? (id-of me) id)))))
           (make-ctx o me owner? member? (string-append "/org/" (path-escape (hash-ref o 'name))) (if member? (teams-of id) []))))))
;; need: 'anyone, 'member or 'owner; all but the first have to be signed in
(def (with-org rq name need body)
  (cond ((and (not (eq? need 'anyone)) (not (rq-user rq))) (sign-in-first rq))
        ((the-org rq name) => (lambda (o) (if (case need ((anyone) #t) ((member) (ctx-member? o)) ((owner) (ctx-owner? o)) (else #f)) (body o) (not-found rq))))
        (else (not-found rq))))
(def (teams-of id) (rows "SELECT * FROM team WHERE org_id = ? ORDER BY CASE WHEN lower_name = 'owners' THEN '' ELSE name END, id" id))
(def (all-teams? o)                         ; may look into each team: owners, and who administers every repository
  (or (ctx-owner? o) (and (value "SELECT team.id FROM team JOIN team_user ON team_user.team_id = team.id WHERE team.org_id = ? AND team_user.uid = ? AND team.includes_all_repositories = 1 AND team.authorize >= 3 LIMIT 1" (id-of (ctx-row o)) (id-of (ctx-me o))) #t)))
(def (their-team o name) (find (lambda (t) (string=? (hash-ref t 'lower_name) (string-downcase name))) (ctx-teams o)))
(def (with-team rq name team need body)     ; a member of it, or who may look into all
  (with-org rq name need
    (lambda (o) (let (t (their-team o team)) (if (and t (or (in-team? (id-of (ctx-me o)) t) (all-teams? o))) (body o t) (not-found rq))))))

;;; As the templates want them

(def (org-object o)
  (let ((x (user-object o)) (of (cut hash-ref o <>)))
    (for-each (lambda (p) (set-field! x (car p) (cdr p)))
              (list (cons 'Description (text (of 'description))) (cons 'Website (text (of 'website))) (cons 'Location (text (of 'location))) (cons 'NumTeams (or (of 'num_teams) 0)) (cons 'NumMembers (or (of 'num_members) 0)) (cons 'MaxRepoCreation (or (of 'max_repo_creation) -1))
                    (cons 'DashboardLink (string-append (field x 'OrganisationLink []) "/dashboard")))) x))
(def (team-object t)
  (let ((of (cut hash-ref t <>)) (units (delay (team-units t))))
    (new-object 'Team 'ID (of 'id) 'Name (of 'name) 'LowerName (of 'lower_name) 'Description (text (of 'description)) 'NumMembers (or (of 'num_members) 0) 'NumRepos (or (of 'num_repos) 0) 'AccessMode (or (of 'authorize) 0) 'IncludesAllRepositories (on? (of 'includes_all_repositories))
      'CanCreateOrgRepo (on? (of 'can_create_org_repo)) 'IsOwnerTeam (string=? (hash-ref t 'name) "Owners") 'IsMember (lambda (ctx id) (in-team? id t)) 'UnitAccessMode (lambda (ctx type) (let (p (assv (field type 'Value []) (force units))) (if p (cdr p) 0))) 'Members [] 'Repos [])))
(def no-team (new-object 'Team 'ID 0 'Name "" 'LowerName "" 'Description "" 'AccessMode 0 'IncludesAllRepositories #f 'CanCreateOrgRepo #f 'IsOwnerTeam #f 'UnitAccessMode (lambda _ 0)))
(def reading-only '(6 7))                   ; an external tracker or wiki
(def (units-shown)
  (let (off (map string-trim (string-split (setting "repository.DISABLED_REPO_UNITS" "") #\,)))
    (map (lambda (p) (new-object 'Unit 'Type (new-object 'UnitType 'Value (car p) 'UnitGlobalDisabled (and (member (cdr p) off) #t)) 'NameKey (cdr p) 'Name (substring (cdr p) 5 (string-length (cdr p))) 'MaxPerm (if (memv (car p) reading-only) 1 4))) unit-names)))
(def (ids->map l) (let (t (make-hash-table)) (for-each (lambda (p) (hash-put! t (car p) (cdr p))) l) t))
(def (marked-text s) (let (s (text s)) (if (string=? s "") "" (or (markdown->html s (make-links "" "" "" #f)) (html-text s)))))

;; what every page of one has: its head and the tabs
(def (assign-org! rq o)
  (let* ((r (ctx-row o)) (id (id-of r)) (me (ctx-me o)) (x (org-object r)) (all? (ctx-member? o)) (seen (or (hash-ref r 'visibility) 0)))
    (def (reads? unit)                      ; UnitPermission: by their teams, else whether everybody may
      (let (l (if me (rows "SELECT team.id AS id, team.authorize AS authorize FROM team JOIN team_user ON team_user.team_id = team.id WHERE team.org_id = ? AND team_user.uid = ?" id (id-of me)) []))
        (if (pair? l) (and (or (ormap (lambda (t) (>= (hash-ref t 'authorize) 3)) l) (value "SELECT team_unit.id FROM team_unit JOIN team_user ON team_user.team_id = team_unit.team_id WHERE team_unit.org_id = ? AND team_user.uid = ? AND team_unit.type = ? AND team_unit.access_mode > 0 LIMIT 1" id (id-of me) unit)) #t)
          (or (eqv? seen 0) (and me (eqv? seen 1))))))
    (put! rq 'Org x 'ContextUser x 'OrgLink (ctx-link o) 'IsOrganizationOwner (and (ctx-owner? o) #t) 'IsOrganizationMember (and all? #t) 'IsPackageEnabled (setting-on? "packages.ENABLED" #t) 'IsRepoIndexerEnabled (index-on?) 'IsModerationEnabled (setting-on? "moderation.ENABLED" #f)
      'IsPublicMember (make-func (lambda (uid) (and (value "SELECT id FROM org_user WHERE org_id = ? AND uid = ? AND is_public = 1" id uid) #t)))
      'CanCreateOrgRepo (and me (or (ctx-owner? o) (value "SELECT team.id FROM team JOIN team_user ON team_user.team_id = team.id WHERE team.org_id = ? AND team_user.uid = ? AND team.can_create_org_repo = 1 LIMIT 1" id (id-of me))) #t)
      'NumMembers (count-members o) 'CanReadProjects (reads? 8) 'CanReadPackages (reads? 9) 'CanReadCode (reads? 1) 'IsFollowing (following? me r) 'EnableFeed #t 'FeedURL (field x 'HomeLink []) 'RepoCount (count-repos o)
      'ProjectCount (value "SELECT count(*) FROM project WHERE owner_id = ? AND type = 3 AND is_closed = 0" id) 'PackageCount (value "SELECT count(*) FROM package WHERE owner_id = ? AND is_internal = 0 AND id IN (SELECT package_id FROM package_version WHERE is_internal = 0)" id))
    (when all? (put! rq 'NumTeams (length (ctx-teams o))))
    (unless me (put! rq 'SignedUser (new-object 'User 'ID 0 'IsAdmin #f)))
    (unless (string=? (text (hash-ref r 'description)) "") (put! rq 'RenderedDescription (marked-text (hash-ref r 'description))))
    x))
(def (following? me o) (and me (value "SELECT id FROM follow WHERE user_id = ? AND follow_id = ?" (id-of me) (id-of o)) #t))
(def (only-public o) (if (ctx-member? o) "" " AND org_user.is_public = 1"))
(def (count-members o) (value (string-append "SELECT count(*) FROM org_user WHERE org_id = ?" (only-public o)) (id-of (ctx-row o))))
(def (members-of o size at)                 ; those who say so in public, to who isn't one; => rows, by name
  (let (l (rows (string-append "SELECT user.*, org_user.is_public AS shown FROM org_user JOIN user ON user.id = org_user.uid WHERE org_user.org_id = ?" (only-public o) " ORDER BY org_user.id LIMIT ? OFFSET ?") (id-of (ctx-row o)) size (* size (- at 1))))
    (list-sort (lambda (a b) (string<? (hash-ref a 'name) (hash-ref b 'name))) l)))
(def (count-repos o) (let-values (((seen values*) (readable-condition (ctx-me o)))) (apply value (string-append "SELECT count(*) FROM repository WHERE owner_id = ? AND (" seen ")") (id-of (ctx-row o)) values*)))
(def (page-number rq) (min 100000 (max 1 (whole (query rq "page")))))
(def (size-of name default) (max 1 (or (string->number (setting name default)) (string->number default))))

;;; Its home: /<name>

(def orders
  '(("newest" . "created_unix DESC") ("oldest" . "created_unix") ("recentupdate" . "updated_unix DESC") ("leastupdate" . "updated_unix") ("reversealphabetically" . "owner_name DESC, name DESC") ("alphabetically" . "owner_name, name") ("reversesize" . "size DESC") ("size" . "size")
    ("reversegitsize" . "git_size DESC") ("gitsize" . "git_size") ("reverselfssize" . "lfs_size DESC") ("lfssize" . "lfs_size") ("moststars" . "num_stars DESC") ("feweststars" . "num_stars") ("mostforks" . "num_forks DESC") ("fewestforks" . "num_forks")))
(def (order-asked rq default) (let (s (query rq "sort")) (if (assoc s orders) s default)))
(def (order-by sort) (let (order (cdr (or (assoc sort orders) (car orders)))) (string-append order (if (string-suffix? "_unix DESC" order) ", id DESC" ", id"))))
(def (asked-flag rq name)                   ; => #t, #f or none, as an object of Go's kind
  (let (s (query rq name)) (if (string=? s "") (values 'none (new-object 'OptionalBool 'ValueOrZeroValue #f 'ValueOrDefault (lambda (d) d))) (let (v (or (yes? s) (string=? (string-downcase s) "on"))) (values v (new-object 'OptionalBool 'ValueOrZeroValue v 'ValueOrDefault (lambda (d) v)))))))
(def flags '(("archived" IsArchived "is_archived") ("fork" IsFork "is_fork") ("mirror" IsMirror "is_mirror") ("template" IsTemplate "is_template") ("private" IsPrivate "is_private")))
(def (word-condition word whole)            ; a word in a topic, the name or the description => (sql value …)
  (let* ((l (like (string-downcase word))) (parts (string-split (string-downcase whole) #\/)))
    (append-conditions
     (append [["id IN (SELECT rt.repo_id FROM repo_topic rt JOIN topic t ON t.id = rt.topic_id WHERE t.name LIKE ? ESCAPE '\\')" l] ["lower_name LIKE ? ESCAPE '\\'" l]]
             (if (= (length parts) 2) [["(owner_name LIKE ? ESCAPE '\\' AND lower_name LIKE ? ESCAPE '\\')" (like (car parts)) (like (cadr parts))]] [])
             (if (setting-on? "ui.SEARCH_REPO_DESCRIPTION" #t) [["lower(description) LIKE ? ESCAPE '\\'" l]] [])))))
(def (append-conditions l) (cons (string-append "(" (joined (map car l) " OR ") ")") (append-map* cdr l)))
(def (listed-repo r owner)
  (let ((x (repo-object r owner [])) (language (value "SELECT language FROM language_stat WHERE repo_id = ? AND is_primary = 1" (id-of r))) (size (lambda (k) (or (hash-ref r k) 0))))
    (set-field! x 'Topics (repo-topic-names r)) (set-field! x 'PrimaryLanguage (if language (new-object 'LanguageStat 'Language language 'Color (color language)) (void))) (set-field! x 'GitSize (size 'git_size)) (set-field! x 'LFSSize (size 'lfs_size)) (set-field! x 'UpdatedUnix (hash-ref r 'updated_unix)) x))
(def (repo-topic-names r) (map (cut hash-ref <> 'name) (rows "SELECT topic.name AS name FROM topic JOIN repo_topic ON repo_topic.topic_id = topic.id WHERE repo_topic.repo_id = ? ORDER BY topic.name" (id-of r))))
;; what a list of repositories is asked for: put where its page looks for it, => (values words language flags), flags: ((name column on?) …)
(def (filters! rq sort)
  (let ((q (string-trim (query rq "q"))) (language (string-trim (query rq "language"))))
    (put! rq 'SortType sort 'Keyword q 'Language language)
    (values q language (filter-map (lambda (f) (let-values (((v object) (asked-flag rq (car f)))) (put! rq (cadr f) object) (and (not (eq? v 'none)) [(car f) (caddr f) v]))) flags))))
(def (list-params sort q more set) (joined (append [(string-append "sort=" (query-escape sort)) (string-append "q=" (query-escape q))] more (map (lambda (f) (string-append (car f) "=" (if (caddr f) "true" "false"))) set)) "&"))
;; those that me may read, with what is wanted: ((condition value …) …). => how many
(def (repos-found! rq me wanted sort q language set size at (topic? #f))
  (let-values (((seen values*) (readable-condition me)))
    (let* ((wanted (append wanted [(cons (string-append "(" seen ")") values*)] (map (lambda (f) [(string-append (cadr f) (if (caddr f) " = 1" " = 0"))]) set)
                           (if (string=? language "") [] [["id IN (SELECT repo_id FROM language_stat WHERE language = ? AND is_primary = 1)" language]])
                           (if (string=? q "") []
                             [(append-conditions (map (lambda (word) (if topic? ["id IN (SELECT rt.repo_id FROM repo_topic rt JOIN topic t ON t.id = rt.topic_id WHERE t.name = ?)" (string-downcase word)] (word-condition word q))) (string-split q #\,)))])))
           (condition (string-append " FROM repository WHERE " (joined (map car wanted) " AND "))) (given (append-map* cdr wanted)) (total (apply value (string-append "SELECT count(*)" condition) given)) (owners (make-hash-table)))
      (put! rq 'Total total 'Repos (map (lambda (r) (listed-repo r (kept! owners (hash-ref r 'owner_id) (lambda () (user-by-id (hash-ref r 'owner_id))))))
                                        (apply rows (string-append "SELECT *" condition " ORDER BY " (order-by sort) " LIMIT ? OFFSET ?") (append given [size (* size (- at 1))]))))
      total)))
(def (usual-order) (setting "ui.EXPLORE_PAGING_DEFAULT_SORT" "recentupdate"))
(def (org-home rq name)
  (with-org rq name 'anyone
    (lambda (o)
      (let* ((r (ctx-row o)) (x (assign-org! rq o)) (sort (order-asked rq (usual-order))) (size (size-of "ui.user.REPO_PAGING_NUM" "15")) (at (page-number rq)))
        (let*-values (((q language set) (filters! rq sort)) ((total) (repos-found! rq (ctx-me o) [["owner_id = ?" (id-of r)]] sort q language set size at)) ((people) (members-of o 25 1)))
          (put! rq 'PageIsUserProfile #t 'Title (field x 'DisplayName []) 'OpenGraphTitle (field x 'DisplayName []) 'OpenGraphType "profile" 'OpenGraphImageURL (field x 'AvatarLink [(void)]) 'OpenGraphURL (field x 'HTMLURL []) 'OpenGraphDescription (text (hash-ref r 'description))
            'Members (map user-object people) 'Teams (map team-object (ctx-teams o)) 'DisableNewPullMirrors (setting-on? "mirror.DISABLE_NEW_PULL" #f) 'PageIsViewRepositories #t 'ShowMemberAndTeamTab (or (ctx-member? o) (pair? people))
            'Page (pagination total size at 5 (list-params sort q [(string-append "language=" (query-escape language))] set)))
          (when (ctx-member? o) (put! rq 'DoerIsMember (in-which o)))
          (let (i (and (ctx-me o) (open-invitation (id-of r) (ctx-me o)))) (when i (put! rq 'Invite (new-object 'TeamInvite 'Token (hash-ref i 'token)) 'TeamsInvitedTo (map team-object (invited-teams (id-of r) (ctx-me o))))))
          (show-profile! rq (ctx-row o) (ctx-me o)) (page rq 200 "org/home"))))))
(def (in-which o) (ids->map (map (lambda (t) (cons (id-of t) (in-team? (id-of (ctx-me o)) t))) (ctx-teams o))))
;; the README of its public repository `.profile`
(def (show-profile! rq owner me)            ; => is there one
  (let* ((repo (repo-by-name owner ".profile")))
    (when (and repo (not (on? (hash-ref repo 'is_fork))) (not (on? (hash-ref repo 'is_private))) (not (on? (hash-ref repo 'is_empty))) (can? (access-mode me owner repo) repo 1 1))
      (let* ((directory (repo-path repo)) (branch (text (hash-ref repo 'default_branch))) (id (and (ref-name? branch) (commit-id directory (string-append "refs/heads/" branch)))) (found (and id (profile-readme directory id))))
        (put-funding! (lambda l (apply put! rq l)) repo (field (user-object owner) 'DisplayName []))
        (when found
          (let (bytes (blob directory (cdr found)))
            (when (and (text? bytes) (< (u8vector-length bytes) 1048576))
              (let (h (and (string=? (shown-as (entry-name (cdr found))) "markdown") (remembered ['profile (language) (sha256 bytes) (repo-link repo) branch (car found)] (lambda () (markdown->html (utf8->string bytes) (make-links (repo-link repo) (string-append "branch/" (path-escape-segments branch)) (car found) #t))))))
                (if h (put! rq 'ProfileReadme h) (put! rq 'ProfileReadme (html-text (utf8->string bytes)) 'IsProfileReadmePlain #t))))))))))
(def (profile-readme directory id)          ; => (folder . entry), or #f: at the top, then in the folders where one may be
  (def (in folder)
    (let (l (with-catch (lambda (_) []) (lambda () (list-tree directory (if (string=? folder "") (string-append id "^{tree}") (string-append id ":" folder))))))
      (ormap (lambda (pattern) (let (e (find (lambda (e) (and (equal? (entry-type e) "blob") (not (equal? (entry-mode e) "120000")) (rx-find pattern (entry-name e)))) l)) (and e (cons folder e))))
             '("^(?i:readme\\.en-us\\.md)$" "^(?i:readme\\.en\\.md)$" "^(?i:readme\\.md)$" "^(?i:readme\\.txt)$" "^(?i:readme)$"))))
  (ormap in '("" "docs" ".forgejo" ".gitea" ".github")))

;; POST /<name>?action=follow: the button in the head, whose answer takes its place
(def (org-follow rq name)
  (with-org rq name 'anyone
    (lambda (o)
      (let ((me (ctx-me o)) (r (ctx-row o)) (action (query rq "action")))
        (cond
         ((not me) (sign-in-first rq)) ((not (member action '("follow" "unfollow"))) (plain 400 (string-append "Action \"" action "\" failed\n")))
         (else
          (in-transaction (lambda () (if (string=? action "follow") (follow! (id-of me) (id-of r)) (unfollow! (id-of me) (id-of r)))))
          (put! rq 'Org (org-object r) 'IsFollowing (following? me r)) (page rq 200 "org/follow_unfollow")))))))

;;; Making one

(def (may-create-orgs? u) (or (admin? u) (and (on? (hash-ref u 'allow_create_organization)) (not (setting-on? "admin.DISABLE_REGULAR_ORG_CREATION" #f)))))
(def (name-fault f field)                   ; => words, or #f
  (let (s (form-value f field))
    (or (fault f [[field (tr-text "org.org_name_holder") 40]])
        (and (not (rx-find (if (setting-on? "service.ALLOW_DOTS_IN_USERNAMES" #t) "^[0-9a-zA-Z][0-9a-zA-Z_.-]*$" "^[0-9a-zA-Z][0-9a-zA-Z_-]*$") s)) (string-append (tr-text "org.org_name_holder") (dots-words)))
        (and (rx-find "[._-][._-]|[._-]$" s) (string-append (tr-text "org.org_name_holder") (dots-words))))))
(def (dots-words) (tr-text (if (setting-on? "service.ALLOW_DOTS_IN_USERNAMES" #t) "form.username_error" "form.username_error_no_dots")))
(def (create-org-page rq)
  (let ((u (rq-user rq)) (show (lambda () (page rq 200 "org/create"))))
    (put! rq 'Title (tr-text "new_org.title"))
    (cond
     ((not u) (sign-in-first rq))
     ((not (may-create-orgs? u)) (plain 403 (string-append (tr-text "org.form.create_org_not_allowed") "\n")))
     ((not (equal? (rq-method rq) "POST")) (put! rq 'visibility (visibility (let (p (assoc (setting "service.DEFAULT_ORG_VISIBILITY" "public") '(("limited" . 1) ("private" . 2)))) (if p (cdr p) 0))) 'repo_admin_change_team_access #t) (show))
     (else
      (let* ((f (form rq)) (name (form-value f "org_name")) (seen (whole (form-value f "visibility") 0)) (admins? (yes? (form-value f "repo_admin_change_team_access"))))
        (def (again words) (put! rq 'org_name name 'visibility (visibility seen) 'repo_admin_change_team_access admins?) (wrong! rq words 'Err_OrgName) (show))
        (cond
         ((name-fault f "org_name") => again)
         ((user-by-name name) (again (tr-text "form.org_name_been_taken")))
         ((name-kept name) => again)
         ((not (memv seen '(0 1 2))) (again "This visibility isn't one there is."))
         (else (try-to (lambda () (new-org! u name "" "" "" "" "" seen admins?) (redirect (string-append "/org/" (path-escape name) "/dashboard"))) again))))))))
(def (name-kept name)                       ; not for anybody => words, or #f
  (let (low (string-downcase name))
    (cond ((member low reserved) (tr-text "org.form.name_reserved" low)) ((find (cut string-suffix? <> low) '(".keys" ".gpg" ".rss" ".atom" ".png")) => (lambda (end) (tr-text "org.form.name_pattern_not_allowed" (string-append "*" end)))) (else #f))))

;;; /org/<name>/…

(def (org-page rq name rest)
  (let ((get? (member (rq-method rq) '("GET" "HEAD"))) (post? (equal? (rq-method rq) "POST")))
    (def (get then) (if get? (then) (not-found rq)))
    (def (post then) (if post? (then) (not-found rq)))
    (match (if (and get? (pair? rest) (string=? (last rest) "")) (reverse (cdr (reverse rest))) rest)
      (["members"] (get (lambda () (with-org rq name 'anyone (cut members-page rq <>)))))
      (["members" "action" action] (post (lambda () (with-org rq name 'member (cut member-action rq <> action)))))
      (["dashboard"] (get (lambda () (with-org rq name 'member (cut org-dashboard rq <> #f)))))
      (["dashboard" team] (get (lambda () (with-team rq name team 'member (cut org-dashboard rq <> <>)))))
      (["teams"] (get (lambda () (with-org rq name 'member (cut teams-page rq <>)))))
      (["teams" "new"] (with-org rq name 'owner (cut team-form rq <> #f get?)))
      (["teams" "-" "search"] (get (lambda () (with-org rq name 'member (cut team-search rq <>)))))
      (["teams" team] (get (lambda () (with-team rq name team 'member (cut team-members-page rq <> <>)))))
      (["teams" team "repositories"] (get (lambda () (with-team rq name team 'member (cut team-repos-page rq <> <>)))))
      (["teams" team "edit"] (with-team rq name team 'owner (cut team-form rq <> <> get?)))
      (["teams" team "delete"] (post (lambda () (with-team rq name team 'owner (cut team-gone rq <> <>)))))
      (["teams" team "action" action] (post (lambda () (with-team rq name team 'member (cut team-action rq <> <> action)))))
      (["teams" team "action" "repo" action] (post (lambda () (with-team rq name team 'owner (cut team-repo-action rq <> <> action)))))
      (["settings" . rest] (with-org rq name 'owner (cut org-settings rq <> rest get?)))
      (else (not-found rq)))))

(def (org-dashboard rq o t)
  (put! rq 'Org (org-object (ctx-row o)) 'Teams (map team-object (ctx-teams o)))
  (dashboard rq (ctx-row o) t (and t (team-object t))))

;;; Members

(def (members-page rq o)
  (assign-org! rq o)
  (let* ((size (size-of "ui.MEMBERS_PAGING_NUM" "20")) (at (page-number rq)) (l (members-of o size at)) (id (id-of (ctx-row o))))
    (put! rq 'Title (text (hash-ref (ctx-row o) 'full_name)) 'PageIsOrgMembers #t 'PublicOnly (not (ctx-member? o)) 'Page (pagination (count-members o) size at 5) 'Members (map user-object l) 'Teams (if (ctx-owner? o) (map team-object (ctx-teams o)) []) ; to the others the teams aren't named, not in a hidden window either
      'MembersIsPublicMember (ids->map (map (lambda (u) (cons (id-of u) (and (on? (hash-ref u 'shown)) #t))) l)) 'MembersIsUserOrgOwner (ids->map (map (lambda (u) (cons (id-of u) (org-owner? (id-of u) id))) l))
      'MembersTwoFaStatus (ids->map (if (ctx-owner? o) (map (lambda (u) (cons (id-of u) (second-factor? u))) l) [])) 'AddMembersByInvitations (by-invitation?))
    (page rq 200 "org/member/members")))
;; is this one asked first? Who is in the organisation already has agreed to that
(def (invited-only? o u) (and (by-invitation?) (not (eqv? (id-of u) (id-of (ctx-me o)))) (not (member-of? (id-of u) (id-of (ctx-row o))))))
(def (somebody f)                           ; the account a form names => a row, or words
  (let (u (user-by-name (string-trim (form-value f "uname")))) (cond ((not u) (tr-text "form.user_not_exist")) ((organization? u) (tr-text "form.cannot_add_org_to_team")) ((not (memv (hash-ref u 'type) '(0 4 5))) (tr-text "form.user_not_exist")) (else u))))
(def (asked rq f name) (let (s (query rq name)) (if (string=? s "") (form-value f name) s)))   ; in the address or the form
(def (member-action rq o action)
  (let* ((f (form rq)) (uid (whole (asked rq f "uid"))) (r (ctx-row o)) (id (id-of r)) (me (id-of (ctx-me o))) (list-link (string-append (ctx-link o) "/members")) (last-owner (lambda _ (sent-on rq list-link "error" (words "form.last_org_owner")))))
    (def (show! on?) (if (or (eqv? uid me) (ctx-owner? o)) (begin (run! "UPDATE org_user SET is_public = ? WHERE org_id = ? AND uid = ?" (if on? 1 0) id uid) (go-to list-link)) (not-found rq)))
    (cond
     ((string=? action "leave")
      (try-to (lambda () (leave! id me) (flash! rq "success" (words "form.organization_leave_success" (field (user-object r) 'DisplayName []))) (json-answer 200 (go-map 'redirect ""))) last-owner))
     ((not (member action '("private" "public" "remove" "add"))) (not-found rq))
     ((zero? uid) (redirect list-link))
     ((string=? action "private") (show! #f)) ((string=? action "public") (show! #t))
     ((not (ctx-owner? o)) (not-found rq))
     ((string=? action "remove") (try-to (lambda () (leave! id uid) (go-to list-link)) last-owner))
     (else
      (let ((u (somebody f)) (teams (filter (lambda (t) (yes? (form-value f (string-append "team_" (number->string (id-of t)))))) (ctx-teams o))))
        (cond ((string? u) (told rq list-link "error" u)) ((member-of? (id-of u) id) (told rq list-link "error" (words "members.user_already_member")))
              ((and (invited-only? o u) (open-invitation id u)) (told rq list-link "error" (words "members.user_already_invited_to_org")))
              ((null? teams) (told rq list-link "error" (words "members.no_team_selected")))
              (else (try-to (lambda ()
                              (if (invited-only? o u) (begin (for-each (lambda (t) (invite! (ctx-me o) t u)) teams) (flash! rq "info" (words "members.successfully_invited"))) (for-each (cut add-member! <> u) teams))
                              (redirect list-link)) (cut told rq list-link "error" <>)))))))))

;;; Teams

(def (team-link o t . rest) (string-append (ctx-link o) "/teams/" (path-escape (hash-ref t 'lower_name)) (joined rest "")))
(def (people-of t size at) (rows "SELECT * FROM user WHERE id IN (SELECT uid FROM team_user WHERE team_id = ?) ORDER BY full_name, name LIMIT ? OFFSET ?" (id-of t) size (* size (- at 1))))
(def (teams-page rq o)
  (assign-org! rq o)
  (let (in (in-which o))
    (put! rq 'Title (text (hash-ref (ctx-row o) 'full_name)) 'PageIsOrgTeams #t 'DoerIsMember in
      'Teams (map (lambda (t) (let (x (team-object t)) (when (or (ctx-owner? o) (hash-get in (id-of t))) (set-field! x 'Members (map user-object (people-of t 100000 1)))) x)) (ctx-teams o))))
  (page rq 200 "org/team/teams"))
(def (assign-team! rq o t)
  (assign-org! rq o)
  (let (x (team-object t)) (put! rq 'Title (hash-ref t 'name) 'PageIsOrgTeams #t 'Team x 'IsTeamMember (in-team? (id-of (ctx-me o)) t) 'IsTeamAdmin (>= (or (hash-ref t 'authorize) 0) 3) 'Units (units-shown)) x))
(def (team-members-page rq o t)
  (let* ((x (assign-team! rq o t)) (size (size-of "ui.MEMBERS_PAGING_NUM" "20")) (at (page-number rq)))
    (def (expired? i) (not (live? i)))
    (set-field! x 'Members (map user-object (people-of t size at)))
    (let (l (if (ctx-owner? o) (rows "SELECT * FROM team_invite WHERE team_id = ? ORDER BY id" (id-of t)) []))
      (put! rq 'PageIsOrgTeamMembers #t 'AddMembersByInvitations (by-invitation?) 'Page (pagination (or (hash-ref t 'num_members) 0) size at 5) 'IsEmailInviteEnabled (mail-on?)
        'PendingInvites (map invite-object (filter (lambda (i) (not (expired? i))) l)) 'ExpiredInvites (map (lambda (i) (let (x (invite-object i)) (set-field! x 'IsExpired #t) x)) (filter expired? l))))
    (page rq 200 "org/team/members")))
(def (invite-object i)
  (let ((u (user-by-id (or (hash-ref i 'invited_id #f) 0))) (until (or (hash-ref i 'expiry_unix #f) 0)))
    (new-object 'TeamInvite 'ID (id-of i) 'Email (text (hash-ref i 'email)) 'InvitedUser (if u (user-object u) (void)) 'IsExpired #f 'CreatedUnix (hash-ref i 'created_unix) 'ExpiryUnix (if (> until 0) (new-object 'OptionalTime 'Value until) (void)))))
(def (team-repos-page rq o t)
  (let* ((x (assign-team! rq o t)) (size (size-of "ui.user.REPO_PAGING_NUM" "15")) (at (page-number rq)))
    (set-field! x 'Repos (map (cut repo-object <> (ctx-row o) []) (rows "SELECT * FROM repository WHERE id IN (SELECT repo_id FROM team_repo WHERE team_id = ?) ORDER BY name LIMIT ? OFFSET ?" (id-of t) size (* size (- at 1)))))
    (put! rq 'PageIsOrgTeamRepos #t 'Page (pagination (or (hash-ref t 'num_repos) 0) size at 5))
    (page rq 200 "org/team/repositories")))

(def (team-action rq o t action)
  (let* ((f (form rq)) (r (ctx-row o)) (me (ctx-me o)) (uid (whole (asked rq f "uid"))) (here (team-link o t)) (list-link (string-append (ctx-link o) "/teams")))
    (def (onward default)                   ; who isn't a member any more can't see what they came from
      (go-to (cond ((member-of? (id-of me) (id-of r)) default) ((eqv? (hash-ref r 'visibility) 2) "/") (else (string-append "/" (path-escape (hash-ref r 'name)))))))
    (def (out! id default) (try-to (lambda () (remove-member! t id) (onward default)) (lambda (_) (flash! rq "error" (words "form.last_org_owner")) (onward default))))
    (cond
     ((string=? action "leave") (out! (id-of me) (string-append list-link "/")))
     ((not (ctx-owner? o)) (not-found rq))
     ((string=? action "join") (try-to (lambda () (add-member! t me) (redirect (let (p (asked rq f "page")) (cond ((string=? p "team") here) ((string=? p "home") (string-append "/" (path-escape (hash-ref r 'name)))) (else list-link))))) (cut told rq here "error" <>)))
     ((string=? action "remove") (if (zero? uid) (redirect list-link) (out! uid here)))
     ((string=? action "add")
      (let ((u (somebody f)) (address (string-trim (form-value f "uname"))))
        (cond ((and (string? u) (mail-on?) (not (user-by-name address)) (address? address)) (try-to (lambda () (invite-address! me t address) (redirect here)) (cut told rq here "error" <>)))
              ((string? u) (told rq here "error" u)) ((in-team? (id-of u) t) (told rq here "error" (words "org.teams.add_duplicate_users")))
              (else (try-to (lambda () (if (invited-only? o u) (invite! me t u) (add-member! t u)) (redirect here)) (cut told rq here "error" <>))))))
     ((string=? action "remove_invite") (run! "DELETE FROM team_invite WHERE id = ? AND team_id = ?" (whole (asked rq f "iid")) (id-of t)) (redirect here))
     (else (not-found rq)))))
(def (team-repo-action rq o t action)
  (let* ((f (form rq)) (here (team-link o t "/repositories")) (done (lambda (thunk) (try-to (lambda () (thunk) (redirect here)) (cut told rq here "error" <>)))))
    (cond
     ((string=? action "add")
      (let (repo (repo-by-name (ctx-row o) (last (string-split (string-append "/" (string-trim (form-value f "repo_name"))) #\/)))) (if repo (done (lambda () (add-team-repo! t repo))) (told rq here "error" (words "org.teams.add_nonexistent_repo")))))
     ((string=? action "remove") (let (repo (repo-by-id (whole (asked rq f "repoid")))) (if (and repo (has-repo? t repo)) (done (lambda () (remove-team-repo! t repo))) (redirect here))))
     ((string=? action "addall") (done (lambda () (give-all-repos! t))))
     ((string=? action "removeall") (if (on? (hash-ref t 'includes_all_repositories)) (redirect here) (done (lambda () (for-each (lambda (id) (remove-team-repo! t (repo-by-id id))) (team-repo-ids t))))))
     (else (not-found rq)))))

;; a team's units out of a form: every kind there is, 0 for what isn't given. Administrators have what they have by being that.
(def (units-given f mode)
  (map (lambda (p) (let* ((type (car p)) (sent (assoc (string-append "unit_" (number->string type)) f)) (most (cond ((memv type '(6 7)) 1) ((>= mode 3) mode) (else 2))))
                     (cons type (cond ((not sent) 0) ((>= mode 3) most) (else (max 0 (min most (whole (or (cdr sent) "")))))))))
       unit-names))
(def (least units)                          ; the least of what is given, without external trackers and wikis: MinUnitAccessMode
  (let (l (filter-map (lambda (p) (and (> (cdr p) 0) (not (memv (car p) '(6 7))) (cdr p))) units)) (if (null? l) 0 (least-of l))))
(def (team-form rq o t get?)
  (assign-org! rq o)
  (put! rq 'Title (text (hash-ref (ctx-row o) 'full_name)) 'PageIsOrgTeams #t 'Units (units-shown) 'Team (if t (team-object t) no-team))
  (unless t (put! rq 'PageIsOrgTeamsNew #t))
  (let (show (lambda () (page rq 200 "org/team/new")))
    (cond
     (get? (show)) ((not (equal? (rq-method rq) "POST")) (not-found rq))
     (else
      (let* ((f (form rq)) (of (cut form-value f <>)) (owners? (and t (owners-team? t))) (name (if owners? (hash-ref t 'name) (of "team_name"))) (description (of "description")) (admins? (member (of "permission") '("admin" "owner"))) ; "owner" is for the owners' own team only
             (units (units-given f (if admins? 3 1))) (mode (cond (owners? 4) (admins? 3) (else (least units)))) (all? (or (and owners? (on? (hash-ref t 'includes_all_repositories))) (string=? (of "repo_access") "all"))) (creates? (or owners? (yes? (of "can_create_org_repo")))))
        (def (again words mark)
          (let (x (if t (team-object t) (team-object (hash (id 0) (name "") (lower_name "") (description "") (num_members 0) (num_repos 0) (authorize 0) (includes_all_repositories 0) (can_create_org_repo 0)))))
            (for-each (lambda (p) (set-field! x (car p) (cdr p))) (list (cons 'Name name) (cons 'Description description) (cons 'AccessMode mode) (cons 'IncludesAllRepositories all?) (cons 'CanCreateOrgRepo creates?)))
            (unless owners? (set-field! x 'UnitAccessMode (lambda (ctx type) (let (p (assv (field type 'Value []) units)) (if p (cdr p) 0)))))
            (put! rq 'Team x) (wrong! rq words mark) (show)))
        (cond
         ((and (not owners?) (fault f [["team_name" (tr-text "form.TeamName") 255]])) => (cut again <> 'Err_TeamName))
         ((and (not owners?) (not (rx-find "^[0-9A-Za-z_.-]+$" name))) (again (string-append (tr-text "form.TeamName") (tr-text "form.alpha_dash_dot_error")) 'Err_TeamName))
         ((longer? description 255) (again (string-append (tr-text "form.Description") (tr-text "form.max_size_error" "255")) 'Err_Description))
         ((value "SELECT id FROM team WHERE org_id = ? AND lower_name = ? AND id <> ?" (id-of (ctx-row o)) (string-downcase name) (if t (id-of t) 0)) (again (tr-text "form.team_name_been_taken") 'Err_TeamName))
         (else
          (try-to (lambda () (redirect (team-link o (if t (change-team! t name description mode all? creates? (and (not owners?) units)) (new-team! (ctx-row o) name description mode all? creates? units))))) (cut again <> 'Err_TeamName)))))))))
(def (team-gone rq o t)
  (let (list-link (string-append (ctx-link o) "/teams"))
    (try-to (lambda () (delete-team! t) (sent-on rq list-link "success" (words "org.teams.delete_team_success"))) (cut sent-on rq list-link "error" <>))))
(def (team-search rq o)                     ; for the pages' scripts
  (let* ((c (make-call rq (ctx-me o) #f 'all #f #f #f 0 [])) (q (string-trim (query rq "q"))) (l (like (string-downcase q))) (about? (or (string=? (query rq "include_desc") "") (yes? (query rq "include_desc")))))
    (let-values (((l total) (found-page c "team" (string-append "org_id = ? AND (lower_name LIKE ? ESCAPE '\\'" (if about? " OR lower(description) LIKE ? ESCAPE '\\')" ")")) (append [(id-of (ctx-row o)) l] (if about? [l] [])) "lower_name")))
      (let (a (json-answer 200 (vector "data" (map (cut team-json c <> #f) l) "ok" #t)))
        (make-answer 200 (append (answer-headers a) (list (cons "X-Total-Count" (number->string total)) '("Access-Control-Expose-Headers" . "X-Total-Count"))) (answer-body a))))))

;;; Settings

(def (org-settings rq o rest get?)
  (let ((r (ctx-row o)) (f (if get? [] (form rq))) (link (string-append (ctx-link o) "/settings")))
    (def (start! title . marks) (assign-org! rq o) (put! rq 'Title (tr-text title) 'PageIsOrgSettings #t 'EnableOAuth2 (oauth-on?) 'EnablePackages (packages-on?) 'EnableQuota (quota-on?) 'EnableActions (setting-on? "actions.ENABLED" #t)) (for-each (cut put! rq <> #t) marks))
    (def labels (string-append link "/labels")) (def blocked (string-append link "/blocked_users"))
    (match (cons (if get? 'get 'post) rest)
      (['get] (start! "org.settings") (options-page rq o r))
      (['get "storage_overview"] (if (quota-on?) (begin (start! "org.settings") (put! rq 'EnableFeed #f 'RepoCount "" 'ProjectCount "" 'PackageCount "") (storage-overview! rq (id-of r)) (page rq 200 "org/settings/storage_overview")) (not-found rq)))
      (['post] (start! "org.settings") (options! rq o f link))
      (['post "avatar"] (let (why (picture-form! 'user r (cut form-value f <>))) (if why (told rq link "error" why) (told rq link "success" (tr "org.settings.update_avatar_success"))))) (['post "avatar" "delete"] (drop-picture! 'user r) (go-to link))
      (['get "labels"]
       (start! "repo.labels" 'PageIsOrgSettingsLabels)
       (let* ((sort (query rq "sort")) (order (assoc sort '(("reversealphabetically" . "name DESC") ("leastissues" . "num_issues") ("mostissues" . "num_issues DESC")))) (l (map label-object (rows (string-append "SELECT * FROM label WHERE org_id = ? ORDER BY " (if order (cdr order) "name")) (id-of r)))))
         (put! rq 'Labels l 'NumLabels (length l) 'SortType sort 'LabelTemplateFiles (map (lambda (name) (new-object 'OptionFile 'DisplayName name 'Description (joined (map car (label-set name)) ", "))) label-sets)))
       (page rq 200 "org/settings/labels"))
      (['post "labels" action] (label-action rq (id-of r) f action labels))
      ([_ "hooks" . rest]
       (hooks-page rq (make-hooked (cons 'owner (id-of r)) (string-append link "/hooks") "org/settings/hooks" "org/settings/hook_new" (tr-text "org.settings") (tr "org.settings.hooks_desc") #f (lambda () (start! "org.settings"))) rest (and (not get?) f)))
      (['get "repos"] (start! "settings.repos" 'PageIsOrgSettingsRepos) (repos-page rq o))
      ([_ "actions" . more] (settings-of-actions rq (make-actions-place (cons (id-of r) 0) 'org (string-append link "/actions") (lambda () (start! "org.settings"))) more (and (not get?) f)))
      ([_ "packages" . more] (start! "packages.title" 'PageIsSettingsPackages) (rules-page rq r link "org/settings/packages" more (and (not get?) f)))
      ([_ "applications" . more]
       (let ((base (string-append link "/applications")) (one "org/settings/applications_oauth2_edit"))
         (start! "settings.applications" 'PageIsSettingsApplications)
         (match more
           ((? (lambda (_) (not (oauth-on?)))) (not-found rq))
           ([] (if get? (begin (put! rq 'Applications (map app-object (apps-of (id-of r)))) (page rq 200 "org/settings/applications")) (not-found rq)))
           (["oauth2" . rest] (if get? (apps-page! rq (id-of r) base one rest) (apps-post! rq (id-of r) base one rest f)))
           (else (not-found rq)))))
      (['get "blocked_users"]
       (start! "settings.blocked_users" 'PageIsSettingsBlockedUsers)
       (put! rq 'BlockedUsers (map (lambda (b) (let (x (user-object b)) (set-field! x 'CreatedUnix (hash-ref b 'since)) x)) (rows "SELECT user.*, b.created_unix AS since FROM user JOIN forgejo_blocked_user b ON user.id = b.block_id WHERE b.user_id = ? ORDER BY b.id" (id-of r))))
       (page rq 200 "org/settings/blocked_users"))
      (['post "blocked_users" "block"]
       (let (u (somebody f))
         (cond ((string? u) (told rq blocked "error" u)) ((eqv? (id-of u) (id-of (ctx-me o))) (told rq blocked "error" (words "settings.user_block_yourself")))
               (else (in-transaction (lambda () (block! r (id-of u)))) (told rq blocked "success" (words "settings.user_block_success"))))))
      (['post "blocked_users" "unblock"] (in-transaction (lambda () (unblock! r (whole (form-value f "user_id"))))) (told rq blocked "success" (words "settings.user_unblock_success")))
      ([_ "delete"]
       (cond
        (get? (start! "org.settings" 'PageIsSettingsDelete) (page rq 200 "org/settings/delete"))
        ((not (string=? (form-value f "org_name") (hash-ref r 'name))) (start! "org.settings" 'PageIsSettingsDelete) (wrong! rq (tr-text "form.enterred_invalid_org_name") 'Err_OrgName) (page rq 200 "org/settings/delete"))
        (else
         (let (why (cond ((value "SELECT id FROM repository WHERE owner_id = ? LIMIT 1" (id-of r)) "form.org_still_own_repo") ((value "SELECT id FROM package WHERE owner_id = ? LIMIT 1" (id-of r)) "form.org_still_own_packages") (else #f)))
           (if why (told rq (string-append link "/delete") "error" (words why))
             (let (a (try-to (lambda () (delete-org! r) (redirect "/")) (cut told rq (string-append link "/delete") "error" <>))) (unless (user-by-id (id-of r)) (forget-files! r)) a))))))
      (else (not-found rq)))))
(def (options-page rq o r)
  (put! rq 'PageIsSettingsOptions #t 'CurrentVisibility (or (hash-ref r 'visibility) 0) 'RepoAdminChangeTeamAccess (on? (hash-ref r 'repo_admin_change_team_access)) 'CooldownPeriod (or (string->number (setting "service.USERNAME_COOLDOWN_PERIOD" "0")) 0) 'MaxAvatarFileSize (string->number (setting "picture.AVATAR_MAX_FILE_SIZE" "1048576"))
    'MaxAvatarWidth (string->number (setting "picture.AVATAR_MAX_WIDTH" "4096")) 'MaxAvatarHeight (string->number (setting "picture.AVATAR_MAX_HEIGHT" "4096")) 'ValidSiteURLSchemes (site-schemes) 'ValidSiteURLPattern (string-append "(" (joined (site-schemes) "|") ")://.+"))
  (page rq 200 "org/settings/options"))
(def address "^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~][a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]*@[a-zA-Z0-9](?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?$")
(def (options! rq o f link)
  (let* ((r (ctx-row o)) (of (cut form-value f <>)) (seen (whole (of "visibility") -1)) (site (of "website")) (email (of "email")) (most (whole (of "max_repo_creation") -1))
         (long (lambda (field key size mark) (and (longer? (of field) size) [(string-append (tr-text key) (tr-text "form.max_size_error" (number->string size))) mark])))
         (bad (or (let (w (name-fault f "name")) (and w [w 'Err_Name])) (long "full_name" "form.FullName" 100 'Err_FullName) (long "email" "form.Email" 255 'Err_Email) (long "description" "form.Description" 255 'Err_Description)
                  (and (not (string=? site "")) (not (site? site)) [(string-append (tr-text "form.Website") (tr-text "form.url_error" "Url")) 'Err_Website]) (long "website" "form.Website" 255 'Err_Website) (long "location" "form.Location" 50 'Err_Location)
                  (and (not (string=? email "")) (not (rx-find address email)) [(tr-text "form.email_invalid") 'Err_Email]) (and (not (memv seen '(0 1 2))) ["This visibility isn't one there is." 'Err_Visibility]))))
    (cond
     (bad
      (let (x (hash-ref (rq-data rq) 'Org)) (for-each (lambda (p) (set-field! x (car p) (of (cdr p)))) '((FullName . "full_name") (Email . "email") (Description . "description") (Website . "website") (Location . "location"))))
      (apply wrong! rq bad) (options-page rq o r))
     ((and (not (string=? (of "name") (hash-ref r 'name))) (renamed! r (of "name"))) => (lambda (why) (wrong! rq why 'Err_Name) (options-page rq o r)))
     (else
      (in-transaction
       (lambda ()
         (change-org! r (of "full_name") email (of "description") site (of "location") seen (yes? (of "repo_admin_change_team_access")))
         (when (admin? (ctx-me o)) (run! "UPDATE user SET max_repo_creation = ? WHERE id = ?" (max -1 most) (id-of r)))
         (unless (eqv? seen (or (hash-ref r 'visibility) 0)) (hide-with-owner! (id-of r) seen) (mark-shown-of! (id-of r)))))
      (told rq (string-append "/org/" (path-escape (of "name")) "/settings") "success" (words "org.settings.update_setting_success"))))))
(def (renamed! r name)                      ; => why not, or #f
  (with-catch (lambda (e) (if (refusal? e) (refusal-words e) (raise e))) (lambda () (try-making (lambda () (rename-account! r name #f) #f) (lambda (kind what) (string-append "Its folder couldn't be moved: " (go-text what)))))))
(def (repos-page rq o)
  (let ((size (size-of "ui.admin.REPO_PAGING_NUM" "50")) (at (page-number rq)) (sort (order-asked rq "recentupdate")) (total (count-repos o)))
    (let-values (((seen values*) (readable-condition (ctx-me o))))
      (put! rq 'SortType sort 'Total total 'Page (pagination total size at 5 (string-append "sort=" (query-escape sort)))
        'Repos (map (cut listed-repo <> (ctx-row o)) (apply rows (string-append "SELECT * FROM repository WHERE owner_id = ? AND (" seen ") ORDER BY " (order-by sort) " LIMIT ? OFFSET ?") (id-of (ctx-row o)) (append values* [size (* size (- at 1))]))))
      (page rq 200 "org/settings/repos"))))

;;; Labels for all its repositories

(def (new-org-label! org-id name description colour exclusive?)
  (let (at (current-seconds)) (insert! "label" 'repo_id 0 'org_id org-id 'name name 'exclusive (if exclusive? 1 0) 'description description 'color colour 'num_issues 0 'num_closed_issues 0 'created_unix at 'updated_unix at 'archived_unix 0)))
(def (label-action rq org-id f action back)
  (let* ((of (cut form-value f <>)) (colour (colour-of (of "color"))) (exclusive? (yes? (of "exclusive"))) (l (row "SELECT * FROM label WHERE id = ? AND org_id = ?" (whole (of "id")) org-id))
         (bad (and (member action '("new" "edit")) (or (fault f (list (list "title" (tr-text "repo.issues.label_title") 50) (list "description" (tr-text "repo.issues.label_description") 200 #t) (list "color" (tr-text "repo.issues.label_color") 7))) (and (not colour) (tr-text "form.unknown_error"))))))
    (cond
     ((and (string=? action "edit") (not l)) (not-found rq)) (bad (told rq back "error" bad))
     ((string=? action "new") (new-org-label! org-id (of "title") (of "description") colour exclusive?) (redirect back))
     ((string=? action "edit") (in-transaction (lambda () (change-label! l (of "title") (of "description") colour exclusive? (yes? (of "is_archived"))))) (redirect back))
     ((and (string=? action "delete") (not l)) (sent-on rq back "error" "This organization has no such label."))
     ((string=? action "delete") (in-transaction (lambda () (delete-label! (id-of l)))) (sent-on rq back "success" (words "repo.issues.label_deletion_success")))
     ((string=? action "initialize")
      (let (set (of "template_name"))
        (if (member set label-sets) (begin (in-transaction (lambda () (for-each (lambda (l) (new-org-label! org-id (car l) (caddr l) (cadr l) (cadddr l))) (label-set set)))) (redirect back))
          (told rq back "error" (words "repo.issues.label_templates.fail_to_load_file" set (string-append "label template \"" set "\" not found"))))))
     (else (not-found rq)))))
