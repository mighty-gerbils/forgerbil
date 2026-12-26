;;; api-repo-settings.ss: the API's addresses for a repository's settings: changing, deleting, giving away, collaborators, teams, deploy
;;; keys, topics, who watches and stars it (routers/api/v1/repo, routers/api/v1/user/{star,watch}.go). What happens is in repo-changes.ss,
;;; as for the pages. As in Forgejo an archived repository's settings can be changed, or it could never be brought back.
(import "../text/lists" :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "helpers" "db" "model" "web" "api" "api-objects" (except-in "api-read" words) "api-orgs" (only-in "api-write" admin! nothing) (only-in "api-repos" size! name! may-be!)
        (only-in "issue-view" unit-config config-on?) (only-in "pulls" text-of-config styles people-told) (only-in "issue-write" blocked?) (only-in "accounts" key-line-of site?) "orgs" "repositories" "repo-changes"
        (only-in "repo-settings" outside-url? tracker-format?) (only-in "protection-pages" begin-at!))
(export #t)

;; an address below repos/:/: for whoever may change the settings; a token for some repositories may not
;; visitors: 401, or 403 where Forgejo asks for the rights first
(def (define-admin! method pattern handler visitors: (visitors 401))
  (define-api! method (if (string=? pattern "") "repos/:/:" (string-append "repos/:/:/" pattern)) code
    (lambda (c owner name . rest) (enter-repo! c owner name) (when (= visitors 401) (signed! c)) (admin! c) (signed! c) (apply handler c (call-repo c) rest))))
(def (reaches! c) (when (< (reach (call-only c) (call-owner c) (call-repo c)) 2) (stop 403 "This token may only read in this repository.")))
(def (define-signed! method pattern handler) ; for whoever is somebody and sees the repository
  (define-api! method (string-append "repos/:/:/" pattern) code
    (lambda (c owner name . rest)
      (enter-repo! c owner name) (signed! c) (unless (string=? method "GET") (reaches! c)) (apply handler c (call-repo c) rest))))
(def (owner-only! c) (unless (at-least? (call-mode c) 4) (stop 403 "user should be the owner of the repo")))
(def (or-say thunk)                         ; what can't be done, in the API's words
  (try-making thunk
    (lambda (kind what)
      (case kind
        ((exists) (stop 422 (string-append "repo name is already taken [name: " what "]"))) ((reserved) (stop 422 (string-append "repo name is reserved [name: " what "]"))) ((pattern) (stop 422 (string-append "repo name's pattern is not allowed [name: " what "]")))
        ((files) (stop 409 "There are files of a repository by this name already. An administrator has to look at them.")) ((public) (stop 422 "cannot change private repository to public")) ((blocked) (stop 403 "user is blocked by the new owner"))
        ((waiting) (stop 409 "repository is already being transferred")) ((busy) (stop 409 "This repository is still being made.")) ((team) (stop 403 (string-append "team " what " belongs not to this organization"))) ((gone) (missing))
        ((key-here) (stop 422 "This key has already been added to this repository")) ((key-taken) (stop 422 "Key content has been used as non-deploy key")) ((key-named) (stop 422 "A key with the same name already exists"))
        ((limit) (stop 409 "The new owner may not have more repositories.")) (else (stop 422 "[Name]: AlphaDashDot"))))))

;;; Changing. All is looked at before anything changes; what isn't sent stays

(def ways-to-merge '("merge" "rebase" "rebase-merge" "squash" "fast-forward-only" "manually-merged" "rebase-update-only"))
(def pull-switches                          ; the name in the settings, the API's, what it is when pull requests are switched on anew
  '((IgnoreWhitespaceConflicts "ignore_whitespace_conflicts" #f) (AllowMerge "allow_merge_commits" #t) (AllowRebase "allow_rebase" #t) (AllowRebaseMerge "allow_rebase_explicit" #t) (AllowSquash "allow_squash_merge" #t)
    (AllowFastForwardOnly "allow_fast_forward_only_merge" #t) (AllowManualMerge "allow_manual_merge" #t) (AutodetectManualMerge "autodetect_manual_merge" #f) (AllowRebaseUpdate "allow_rebase_update" #t) (DefaultDeleteBranchAfterMerge "default_delete_branch_after_merge" #f)))
(def settings-fields
  (append '(("name" text) ("description" text) ("website" text) ("private" yes) ("template" yes) ("has_issues" yes) ("internal_tracker" (one ("enable_time_tracker" yes) ("allow_only_contributors_to_track_time" yes) ("enable_issue_dependencies" yes)))
            ("external_tracker" (one ("external_tracker_url" text) ("external_tracker_format" text) ("external_tracker_style" text) ("external_tracker_regexp_pattern" text))) ("has_wiki" yes) ("external_wiki" (one ("external_wiki_url" text))) ("globally_editable_wiki" yes)
            ("default_branch" text) ("wiki_branch" text) ("has_pull_requests" yes) ("has_projects" yes) ("has_releases" yes) ("has_packages" yes) ("has_actions" yes) ("default_merge_style" text) ("default_update_style" text) ("default_allow_maintainer_edit" yes)
            ("archived" yes) ("mirror_interval" text) ("enable_prune" yes))
          (map (lambda (s) [(cadr s) 'yes]) pull-switches)))
(def nowhere '(nowhere))
(def (sent? given name) (not (eq? (given name nowhere) nowhere)))

;; api-mirrors.ss puts here what looks at the times of a mirror: => a procedure that sets them
(def mirror-times (vector (lambda _ void)))
(define-admin! "PATCH" ""
  (lambda (c repo)
    (let* ((given (body c settings-fields)) (sent (cut sent? given <>)) (u (call-user c)) (branch (given "default_branch" "")) (wiki-branch (given "wiki_branch" "")) (mirror? (on? (hash-ref repo 'is_mirror))) (directory (repo-path repo))
           (none? (on? (hash-ref repo 'is_empty))) (one-of (lambda (name l) (when (and (sent name) (not (member (given name) l))) (stop 422 (string-append "[" name "]: In"))))))
      (when (sent "name") (name! (given "name"))) (size! "Description" (given "description" "") 2048) (size! "Website" (given "website" "") 1024)
      (unless (let (s (given "website" "")) (or (string=? s "") (string=? s (text (hash-ref repo 'website))) (site? s))) (stop 422 "[Website]: Url"))
      (one-of "default_merge_style" ways-to-merge) (one-of "default_update_style" '("merge" "rebase"))
      (when (and none? (not (string=? branch ""))) (size! "DefaultBranch" branch 100) (unless (branch-name? branch) (stop 422 "[DefaultBranch]: GitRefName")))
      (when (sent "wiki_branch") (size! "WikiBranch" wiki-branch 100) (unless (branch-name? wiki-branch) (stop 422 "[WikiBranch]: GitRefName")))
      (when (and mirror? (sent "archived")) (stop 422 "repo is a mirror, cannot archive/un-archive"))
      (let-values (((on off) (units-sent repo given sent)) ((set-times!) (if mirror? ((vector-ref mirror-times 0) c repo given sent) void)))
        (set-times!)
        (or-say (lambda () (change-repo! u repo (filter-map (lambda (p) (and (sent (cdr p)) (cons (car p) (given (cdr p))))) '((name . "name") (description . "description") (website . "website") (template . "template") (private . "private"))))))
        (let (now-is (lambda () (or (repo-by-id (row-id repo)) (missing))))
          (when (and (not (string=? branch "")) (not (string=? branch (text (hash-ref repo 'default_branch))))) (begin-at! (now-is) branch u)) ; one that isn't there is passed over, as in Forgejo
          (when (and (sent "wiki_branch") (not (string=? wiki-branch (text (hash-ref repo 'wiki_branch))))) (rename-wiki-branch! (now-is) wiki-branch))
          (when (or (pair? on) (pair? off)) (set-units! (now-is) on off (and (on? (hash-ref repo 'close_issues_via_commit_in_any_branch)) #t)))
          (when (sent "archived") (set-archived! (now-is) (given "archived")))
          (ok (repo-json c (now-is))))))))

;; => the units to be on, as set-units! wants them, and those to be off
(def (units-sent repo given sent)
  (let* ((has (repo-units repo)) (never (units-off)) (has? (lambda (t) (and (memv t has) #t))) (may? (lambda (t) (not (memv t never)))) (off (lambda (l) (filter may? l))) (on []) (gone [])
         (on! (lambda (type config default) (set! on (append on [[type config default]])))) (off! (lambda l (set! gone (append gone (off l))))))
    ;; issues, here or elsewhere. What is sent for the one elsewhere counts too when that is on already (Forgejo passes it over)
    (let* ((there? (or (has? 2) (and (has? 7) (sent "external_tracker")))) (wanted? (given "has_issues" there?)))
      (cond
       ((not wanted?) (when (or there? (and (sent "has_issues") (has? 7))) (off! 7 2)))
       ((and (sent "external_tracker") (may? 7))
        (let* ((t (given "external_tracker")) (of (lambda (k) (t k ""))) (url (of "external_tracker_url")) (format (of "external_tracker_format")) (style (of "external_tracker_style")))
          (unless (outside-url? url) (stop 422 "External tracker URL not valid")) (unless (or (string=? format "") (tracker-format? format)) (stop 422 "External tracker URL format not valid"))
          (unless (member style '("" "numeric" "alphanumeric" "regexp")) (stop 422 "[external_tracker_style]: In"))
          (on! 7 (config-json "ExternalTrackerURL" url "ExternalTrackerFormat" format "ExternalTrackerStyle" style "ExternalTrackerRegexpPattern" (of "external_tracker_regexp_pattern")) 0) (off! 2)))
       ((and (not (sent "external_tracker")) (may? 2))
        (let* ((t (given "internal_tracker" #f)) (now-set (and (has? 2) (unit-config repo 2))) (of (lambda (k name) (cond (t (and (t name #f) #t)) (now-set (config-on? now-set k #f)) (else #t)))))
          (on! 2 (config-json "EnableTimetracker" (of 'EnableTimetracker "enable_time_tracker") "AllowOnlyContributorsToTrackTime" (of 'AllowOnlyContributorsToTrackTime "allow_only_contributors_to_track_time") "EnableDependencies" (of 'EnableDependencies "enable_issue_dependencies")) 0)
          (off! 7)))))
    (let* ((there? (or (has? 5) (and (has? 6) (sent "external_wiki")))) (wanted? (given "has_wiki" there?)))
      (cond
       ((not wanted?) (when (or there? (and (sent "has_wiki") (has? 6))) (off! 6 5)))
       ((and (sent "external_wiki") (may? 6))
        (let (url ((given "external_wiki") "external_wiki_url" "")) (unless (outside-url? url) (stop 422 "Invalid external wiki URL")) (on! 6 (config-json "ExternalWikiURL" url) 0) (off! 5)))
       ((and (not (sent "external_wiki")) (may? 5))
        (on! 5 "{}" (if (sent "globally_editable_wiki") (if (given "globally_editable_wiki") 3 0) (or (value "SELECT default_permissions FROM repo_unit WHERE repo_id = ? AND type = 5" (row-id repo)) 0))) (off! 6))))
    (cond
     ((not (given "has_pull_requests" (has? 3))) (when (has? 3) (off! 3)))
     ((may? 3)
      (let* ((there? (has? 3)) (config (if there? (unit-config repo 3) (hash))) (style (lambda (k name) (given name (text-of-config config k (if there? "" "merge"))))))
        (on! 3 (apply config-json (append (append-all (map (lambda (s) (with ([k name first] s) [(symbol->string k) (given name (if there? (config-on? config k (eq? k 'AllowRebaseUpdate)) first))])) pull-switches))
                                          ["DefaultMergeStyle" (style 'DefaultMergeStyle "default_merge_style") "DefaultUpdateStyle" (style 'DefaultUpdateStyle "default_update_style") "DefaultAllowMaintainerEdit" (given "default_allow_maintainer_edit" (config-on? config 'DefaultAllowMaintainerEdit #f))]))
             0))))
    (for-each (lambda (p) (when (and (sent (car p)) (may? (cdr p))) (if (given (car p)) (on! (cdr p) #f 0) (off! (cdr p))))) '(("has_projects" . 8) ("has_releases" . 4) ("has_packages" . 9) ("has_actions" . 10)))
    (values on gone)))

;;; Deleting and giving away. Forgejo asks of a token the right to write its owner's things, not repositories'

(define-api! "DELETE" "repos/:/:" []
  (lambda (c owner name)
    (when (and (call-scope c) (not (ormap (cut has-scope? (call-scope c) #t <>) '("user" "organization")))) (stop 403 "token does not have at least one of required scope(s): [write:user write:organization]"))
    (enter-repo! c owner name) (signed! c)
    (let (wanted (if (organization? (call-owner c)) "organization" "user"))
      (when (and (call-scope c) (not (has-scope? (call-scope c) #t wanted))) (stop 403 (string-append "token does not have at least one of required scope(s): [write:" wanted "]"))))
    (reaches! c) (unless (at-least? (call-mode c) 4) (stop 403 "Given user is not owner of organization."))
    (or-say (lambda () (delete-repo! (call-user c) (call-repo c)))) (nothing 204)))

(define-admin! "POST" "transfer"
  (lambda (c repo)
    (owner-only! c)
    (let* ((given (body c '(("new_owner" text #t) ("team_ids" numbers)))) (ids (given "team_ids" #f)) (to (user-by-name (given "new_owner"))))
      (unless (and to (memv (hash-ref to 'type) '(0 1)) (or (not (organization? to)) (site-admin? c) (sees-owner? (call-user c) to))) (stop 404 "The new owner does not exist or cannot be found"))
      (when (and ids (not (organization? to))) (stop 422 "Teams can only be added to organization-owned repositories"))
      (let (teams (map (lambda (id) (or (team-by-id id) (stop 422 (string-append "team " (number->string id) " not found")))) (or ids [])))
        (or-say (lambda () (let-values (((new there?) (transfer! (call-user c) repo to teams))) (json (if there? 202 201) (repo-json c new 3)))))))))
(def (define-answer! name answer)
  (define-signed! "POST" (string-append "transfer/" name)
    (lambda (c repo)
      (whole-token! c)
      (let (t (or (transfer-of repo) (missing)))
        (unless (may-accept? (call-user c) t) (stop 403 "user does not have permissions to do this"))
        (answer c repo)))))
(define-answer! "accept" (lambda (c repo) (or-say (lambda () (let (new (accept-transfer! (call-user c) repo)) (json 202 (repo-json c new (mode-by c (user-by-id (hash-ref new 'owner_id)) new))))))))
(define-answer! "reject" (lambda (c repo) (in-transaction (lambda () (drop-transfer! repo))) (ok (repo-json c (repo-by-id (row-id repo))))))

;;; Who works on it

(def (users c l) (map (cut user-for c <>) l))
(def (listed-users c table order condition . values*) (let-values (((l total) (found-page c table condition values* order))) (paged! c total #f) (ok (users c l))))
(def (account name) (or (user-by-name name) (stop 422 (string-append "user does not exist [uid: 0, name: " name "]"))))
;; members who hide it and hidden accounts aren't told to who doesn't belong there. => text and values
(def (told-here c repo) (people-told (call-user c) repo (or (admin? c) (member-of? (me c) (row-id (call-owner c))))))
(define-signed! "GET" "collaborators" (lambda (c repo) (let-values (((told whom) (told-here c repo))) (apply listed-users c "user JOIN collaboration ON collaboration.user_id = user.id" "collaboration.id" (string-append "collaboration.repo_id = ?" told) (row-id repo) whom))))
(define-signed! "GET" "collaborators/:" (lambda (c repo name) (if (collaborator repo (row-id (account name))) (nothing 204) (missing))))
(define-admin! "PUT" "collaborators/:"
  (lambda (c repo name)
    (let* ((given (body c '(("permission" text)))) (mode (given "permission" #f)) (n (and mode (cond ((assoc mode '(("read" . 1) ("write" . 2) ("admin" . 3))) => cdr) (else (stop 422 "[permission]: In"))))) (u (account name)) (owner (call-owner c)) (id (row-id u)))
      (unless (memv (hash-ref u 'type) '(0 4 5)) (stop 422 "An organization can't be a collaborator.")) (unless (on? (hash-ref u 'is_active)) (stop 422 "collaborator's account is inactive")) (when (eqv? id (row-id owner)) (stop 422 "This is the owner of the repository."))
      (when (or (blocked? u (row-id owner)) (blocked? owner id)) (stop 403 "user is blocked by the user"))
      (in-transaction (lambda () (let (had (collaborator repo id)) (when (or n (not had)) (set-collaborator! repo id (or n 2)))))) (nothing 204))))
(define-admin! "DELETE" "collaborators/:" (lambda (c repo name) (let (u (account name)) (in-transaction (lambda () (remove-collaborator! repo (row-id u)))) (nothing 204))))
(define-signed! "GET" "collaborators/:/permission"
  (lambda (c repo name)
    (let* ((u (user-by-name name)) (own? (and u (eqv? (row-id u) (row-id (call-user c))))))
      (unless (and u (or own? (admin? c) (sees-user? c u))) (stop 404 (string-append "user does not exist [uid: 0, name: " name "]")))
      (unless (or own? (admin? c)) (stop 403 "Only admins can query all permissions, repo admins can query all repo permissions, collaborators can query only their own"))
      (let* ((mode (access-mode u (call-owner c) repo)) (name (vector-ref modes (if (rights? mode) (rights-level mode) mode)))) (ok (vector "permission" name "role_name" name "user" (user-for c u)))))))
(define-signed! "GET" "assignees"
  (lambda (c repo)
    (let*-values (((told whom) (told-here c repo)))
    (let* ((id (row-id repo)) (owner (call-owner c))
           (l (apply rows (string-append "SELECT * FROM user WHERE is_active = 1 AND (id IN (SELECT user_id FROM access WHERE repo_id = ? AND mode >= 2) OR id IN (SELECT team_user.uid FROM team_user JOIN team_repo ON team_repo.team_id = team_user.team_id JOIN team_unit ON team_unit.team_id = team_user.team_id WHERE team_repo.repo_id = ? AND (team_unit.access_mode >= 2 OR (team_unit.access_mode = 1 AND team_unit.type = 3))))" told " ORDER BY name") id id whom)))
      (ok (users c (if (or (organization? owner) (ormap (lambda (u) (eqv? (row-id u) (row-id owner))) l)) l (append l [owner]))))))))
(define-signed! "GET" "reviewers"
  (lambda (c repo)
    (let*-values (((told whom) (told-here c repo)))
    (let* ((id (row-id repo)) (owner (call-owner c)) (hidden? (or (on? (hash-ref repo 'is_private)) (eqv? (hash-ref owner 'visibility) 2))) (readers "id IN (SELECT user_id FROM access WHERE repo_id = ? AND mode >= 1)"))
      (ok (users c (if hidden? (apply rows (string-append "SELECT * FROM user WHERE ((is_active = 1 AND " readers ") OR (id = ? AND type = 0))" told " ORDER BY name") id (row-id owner) whom)
                     (apply rows (string-append "SELECT * FROM user WHERE is_active = 1 AND (" readers " OR id IN (SELECT user_id FROM watch WHERE repo_id = ? AND watch_selection_pull_requests = 1) OR id IN (SELECT uid FROM org_user WHERE org_id = ?))" told " ORDER BY name") id id (row-id owner) whom))))))))

;; teams of its organisation: shown to those who belong to it, or who administer the repository
(def (org! c) (unless (organization? (call-owner c)) (stop 405 "repo is not owned by an organization")))
(def (sees-teams! c) (org! c) (unless (or (admin? c) (member-of? (me c) (row-id (call-owner c)))) (stop 403 "Must be an organization member")))
(def (team-called c name) (or (row "SELECT * FROM team WHERE org_id = ? AND lower_name = ?" (row-id (call-owner c)) (string-downcase name)) (stop 404 (string-append "team does not exist [org_id " (number->string (row-id (call-owner c))) ", team_id 0, name: " name "]"))))
(define-signed! "GET" "teams"
  (lambda (c repo) (sees-teams! c) (ok (map (cut team-json c <> #f) (rows "SELECT team.* FROM team JOIN team_repo ON team_repo.team_id = team.id WHERE team_repo.repo_id = ? ORDER BY CASE WHEN team.authorize = 4 THEN 0 ELSE 1 END, team.name" (row-id repo))))))
(define-signed! "GET" "teams/:" (lambda (c repo name) (sees-teams! c) (let (t (team-called c name)) (if (has-repo? t repo) (ok (team-json c t #f)) (missing)))))
(def (define-team-change! method there? wrong change!)
  (define-admin! method "teams/:"
    (lambda (c repo name)
      (org! c) (unless (or (at-least? (call-mode c) 4) (on? (hash-ref (call-owner c) 'repo_admin_change_team_access))) (stop 403 "user is nor repo admin nor owner"))
      (let (t (team-called c name))
        (unless (eq? there? (and (has-repo? t repo) #t)) (stop 422 (string-append "team '" (hash-ref t 'name) "' " wrong)))
        (change (lambda () (change! t repo))) (nothing 204)))))
(define-team-change! "PUT" #f "is already added to repo" add-team-repo!)
(define-team-change! "DELETE" #t "was not added to repo" remove-team-repo!)

;;; Deploy keys

(def (deploy-key-json c repo k new?: (new? #f))
  (let (whole? (and (not new?) (or (site-admin? c) (eqv? (row-id (call-user c)) (hash-ref repo 'owner_id)))))
    (list->vector
     (append ["id" (row-id k) "key_id" (hash-ref k 'key_id) "key" (hash-ref k 'content) "url" (string-append (repo-api-url repo) "/keys/" (number->string (row-id k))) "title" (hash-ref k 'name) "fingerprint" (hash-ref k 'fingerprint) "created_at" (time-of (hash-ref k 'created_unix)) "read_only" (eqv? (hash-ref k 'mode) 1)]
             (if whole? ["repository" (repo-json c repo (hash-ref k 'mode))] [])))))
(define-admin! "GET" "keys"
  (lambda (c repo)
    (let* ((id (asked-number c "key_id")) (mark (asked c "fingerprint")) (l (filter (lambda (k) (and (or (zero? id) (eqv? id (hash-ref k 'key_id))) (or (string=? mark "") (string=? mark (hash-ref k 'fingerprint))))) (deploy-keys repo))))
      (paged! c (length l) #f) (ok (map (cut deploy-key-json c repo <>) (part-of l c))))))
(define-admin! "GET" "keys/:" (lambda (c repo id) (ok (deploy-key-json c repo (or (deploy-key repo (id-of id)) (missing))))))
(define-admin! "POST" "keys"
  (lambda (c repo)
    (let* ((given (body c '(("title" text #t) ("key" text #t) ("read_only" yes)))) (title (given "title")))
      (when (setting-on? "server.DISABLE_SSH" #f) (stop 422 "SSH is disabled")) (when (> (string-length title) 50) (stop 422 "[title]: MaxSize"))
      (let (line (with-catch (lambda (e) (if (refusal? e) (stop 422 (string-append "Invalid key content: " (let (w (refusal-words e)) (if (string? w) (rx-replace* "<[^>]*>" w "") "not a key")))) (raise e))) (lambda () (key-line-of (given "key")))))
        (or-say (lambda () (let (k (in-transaction (lambda () (add-deploy-key! repo title line (not (given "read_only" #f)))))) (json 201 (deploy-key-json c repo k new?: #t)))))))))
(define-admin! "DELETE" "keys/:" (lambda (c repo id) (let (k (or (deploy-key repo (id-of id)) (missing))) (in-transaction (lambda () (drop-deploy-key! k))) (nothing 204))))

;;; Topics

(def (wrong-topics names message) (raise (json 422 (if (eq? names nowhere) (vector "message" message) (vector "invalidTopics" names "message" message)))))
(define-repo-api! "topics" code #f (lambda (c) (let (l (topics-of (call-repo c))) (paged! c (length l) #f) (ok (vector "topics" (part-of l c))))))
(define-admin! "PUT" "topics"
  (lambda (c repo)
    (let-values (((good bad) (sorted-topics ((body c '(("topics" texts))) "topics" []))))
      (when (> (length good) most-topics) (wrong-topics null "Exceeding maximum number of topics per repo")) (when (pair? bad) (wrong-topics bad "Topic names are invalid"))
      (in-transaction (lambda () (set-topics! repo good))) (nothing 204))))
(def (topic-asked name) (let (n (string-downcase (string-trim name))) (if (topic-name? n) n (wrong-topics n "Topic name is invalid"))))
(define-admin! "PUT" "topics/:"
  (lambda (c repo name)
    (let (n (topic-asked name))
      (in-transaction
       (lambda ()
         (let (had (topics-of repo))
           (unless (member n had) (when (>= (length had) most-topics) (wrong-topics nowhere "Exceeding maximum allowed topics per repo.")) (set-topics! repo (append had [n]))))))
      (nothing 204))))
(define-admin! "DELETE" "topics/:"
  (lambda (c repo name)
    (let (n (topic-asked name))
      (in-transaction (lambda () (let (had (topics-of repo)) (unless (member n had) (missing)) (set-topics! repo (filter (lambda (t) (not (string=? t n))) had))))) (nothing 204))))
(define-api! "GET" "topics/search" code
  (lambda (c)
    (let (like (string-append "%" (rx-replace* "[%_\\\\]" (string-downcase (asked c "q")) "\\\\\\0") "%"))
      (let-values (((l total) (found-page c "topic" "topic.name LIKE ? ESCAPE '\\'" [like] "topic.repo_count DESC, topic.id")))
        (paged! c total #f)
        (ok (vector "topics" (map (lambda (t) (vector "id" (row-id t) "topic_name" (hash-ref t 'name) "repo_count" (hash-ref t 'repo_count) "created" (time-of (hash-ref t 'created_unix)) "updated" (time-of (hash-ref t 'updated_unix)))) l)))))))

;;; Watching and starring

(def watched "(watch.watch_selection_issues OR watch.watch_selection_pull_requests OR watch.watch_selection_releases)")
(def (stars! c) (when (setting-on? "repository.DISABLE_STARS" #f) (missing)))
(def (seen-listed c table order condition id) (let (seen (seen-users c)) (apply listed-users c table order (string-append condition " AND (" (car seen) ")") id (cdr seen)))) ; who hides isn't named
(define-repo-api! "subscribers" code #f (lambda (c) (seen-listed c "user JOIN watch ON watch.user_id = user.id" "watch.id" (string-append "watch.repo_id = ? AND " watched) (row-id (call-repo c)))))
(define-repo-api! "stargazers" code #f (lambda (c) (stars! c) (seen-listed c "user JOIN star ON star.uid = user.id" "star.id" "star.repo_id = ?" (row-id (call-repo c)))))
(def (watch-json repo) (vector "subscribed" #t "ignored" #f "reason" null "created_at" (time-of (hash-ref repo 'created_unix)) "url" (string-append (repo-api-url repo) "/subscription") "repository_url" (repo-api-url repo)))
(def (watch-as! c repo parts) (in-transaction (lambda () (watch-parts! (row-id (call-user c)) (row-id repo) parts #t))))
(define-signed! "GET" "subscription" (lambda (c repo) (if (value (string-append "SELECT id FROM watch WHERE user_id = ? AND repo_id = ? AND " watched) (row-id (call-user c)) (row-id repo)) (ok (watch-json repo)) (missing))))
(define-signed! "PUT" "subscription" (lambda (c repo) (watch-as! c repo [#t #t #t]) (ok (watch-json repo))))
(define-signed! "DELETE" "subscription" (lambda (c repo) (watch-as! c repo [#f #f #f]) (nothing 204)))

(def (chosen-by c u table)                 ; those of them that who asks may see, too
  (let-values (((seen values*) (seen-condition c)))
    (let-values (((l total) (found-page c "repository" (string-append "repository.id IN (SELECT repo_id FROM " table ") AND " seen) (cons (row-id u) values*) "repository.name, repository.id"))) (paged! c total #f) (ok (repo-rows c l)))))
(def (starred-by c u) (stars! c) (chosen-by c u "star WHERE uid = ?"))
(def (watched-by c u) (chosen-by c u (string-append "watch WHERE user_id = ? AND " watched)))
(define-api! "GET" "user/starred" ["user" "repository"] (lambda (c) (signed! c) (starred-by c (call-user c))))
(define-api! "GET" "users/:/starred" ["user"] (lambda (c name) (signed! c) (starred-by c (user-named c name))))
(define-api! "GET" "user/subscriptions" ["user"] (lambda (c) (signed! c) (watched-by c (call-user c))))
(define-api! "GET" "users/:/subscriptions" ["user"] (lambda (c name) (signed! c) (watched-by c (user-named c name))))
(def (define-star! method change)
  (define-api! method "user/starred/:/:" ["user" "repository"]
    (lambda (c owner name) (signed! c) (stars! c) (enter-repo! c owner name) (unless (string=? method "GET") (reaches! c)) (change (call-user c) (call-repo c)))))
(define-star! "GET" (lambda (u repo) (if (starred? u repo) (nothing 204) (missing))))
(define-star! "PUT" (lambda (u repo) (in-transaction (lambda () (star! u repo #t))) (nothing 204)))
(define-star! "DELETE" (lambda (u repo) (in-transaction (lambda () (star! u repo #f))) (nothing 204)))
