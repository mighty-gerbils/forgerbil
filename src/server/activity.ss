;;; activity.ss: what happened, as the dashboard shows it, one's own or an organisation's (models/activities): the feed and the heatmap.
(import "../text/lists" :std/string/misc :std/encoding/json "../text/patterns" "../template/value" "settings" "locale" "helpers" "db" "model" (only-in "signatures" check verification-object) "page" "web" "repo")
(export dashboard feed-by show-heatmap! show-feed! day-start infos pushed kind op-unit read-units)

(def kinds
  '#("" "create_repo" "rename_repo" "star_repo" "watch_repo" "commit_repo" "create_issue" "create_pull_request" "transfer_repo" "push_tag" "comment_issue" "merge_pull_request" "close_issue" "reopen_issue" "close_pull_request"
     "reopen_pull_request" "delete_tag" "delete_branch" "mirror_sync_push" "mirror_sync_create" "mirror_sync_delete" "approve_pull_request" "reject_pull_request" "comment_pull" "publish_release" "pull_review_dismissed"
     "pull_request_ready_for_review" "auto_merge_pull_request"))
(def (kind n) (if (< 0 n (vector-length kinds)) (vector-ref kinds n) (string-append "action-" (number->string n))))
(def (icon-of kind)
  (cond
   ((member kind '("create_repo" "transfer_repo" "rename_repo")) "repo") ((equal? kind "commit_repo") "git-commit") ((equal? kind "delete_branch") "git-branch")
   ((member kind '("merge_pull_request" "auto_merge_pull_request")) "git-merge") ((equal? kind "create_pull_request") "git-pull-request") ((equal? kind "close_pull_request") "git-pull-request-closed")
   ((equal? kind "create_issue") "issue-opened") ((equal? kind "close_issue") "issue-closed") ((member kind '("reopen_issue" "reopen_pull_request")) "issue-reopened")
   ((member kind '("comment_issue" "comment_pull")) "comment-discussion") ((member kind '("mirror_sync_push" "mirror_sync_create" "mirror_sync_delete")) "mirror") ((equal? kind "approve_pull_request") "check")
   ((equal? kind "reject_pull_request") "file-diff") ((member kind '("publish_release" "push_tag" "delete_tag")) "tag") ((equal? kind "pull_review_dismissed") "x") (else "question")))
(define-helper! "ActionIcon" (lambda (o) (icon-of (field o 'String []))))
(define-helper! "ActionContent2Commits" (lambda (ctx a) (pushed (field a 'Content []) (field a 'RepoRow []))))

(def (starts? s p) (string-prefix? p s))
(def (after s p) (if (starts? s p) (substring s (string-length p) (string-length s)) s))
(def (ref-link link ref)
  (cond ((starts? ref "refs/heads/") (string-append link "/src/branch/" (path-escape-segments (after ref "refs/heads/")))) ((starts? ref "refs/tags/") (string-append link "/src/tag/" (path-escape-segments (after ref "refs/tags/")))) (else link)))

(def (parsed content) (with-catch (lambda (_) #f) (lambda () (string->json content (JSONReadOptions object-as-hash: #t)))))
(def (infos content)
  (or (and (starts? content "[") (string-suffix? "]" content) (let (l (parsed content)) (and (list? l) (andmap string? l) l)))
      (let (m (rx-find "^([^|]*)(?:\\|([^|]*)(?:\\|(.*))?)?$" content)) (if m (map (lambda (s) (or s "")) (cdr m)) [content "" ""]))))

(def (get t k default) (let (v (and (hash-table? t) (or (hash-get t k) (hash-get t (symbol->string k))))) (if (or (not v) (void? v)) default v)))
(def (pushed content (repo #f))
  (let* ((p (or (parsed content) (make-hash-table))) (commits (get p 'Commits [])) (head (get p 'HeadCommit #f)))
    (new-object 'PushCommits 'Commits (map (cut push-commit <> repo) commits) 'Len (get p 'Len 0) 'CompareURL (get p 'CompareURL "")
      'AvatarLink (lambda (ctx email) (let (u (owner-of-address email)) (if u (avatar-link u 56) (email-picture email 56)))))))
(def (push-commit c repo)                   ; repo: its row, or #f
  (let* ((s (get c 'Signature #f)) (parts (if (hash-table? s) (cons (get s 'Signature "") (string->utf8 (get s 'Payload ""))) 'none)))
  (new-object 'PushCommit 'Sha1 (get c 'Sha1 "") 'Message (get c 'Message "") 'AuthorEmail (get c 'AuthorEmail "") 'AuthorName (get c 'AuthorName "") 'Signature (if (eq? parts 'none) (void) #t) 'Verification (if repo (verification-object (check parts (get c 'CommitterName "") (get c 'CommitterEmail "") #f) repo) (void)))))

(def (action-object a doer)
  (let* ((of (cut hash-ref a <>)) (u (or (user-by-id (of 'act_user_id)) (hash (id -1) (name "Ghost") (lower_name "ghost") (full_name "") (avatar "") (type 0) (visibility 0) (is_admin 0) (is_active 1) (theme "") (email "") (num_repos 0) (allow_create_organization 0) (enable_repo_unit_hints 0) (keep_email_private 1))))
         (repo (row "SELECT * FROM repository WHERE id = ?" (of 'repo_id))) (link (repo-link repo)) (ref (text (of 'ref_name))) (content (text (of 'content))) (issue-title (lambda _ (or (value "SELECT name FROM issue WHERE repo_id = ? AND \"index\" = ?" (of 'repo_id) (or (string->number (car (infos content))) 0)) "<Issue not found>"))))
    (new-object 'Action 'RepoRow repo 'ID (of 'id) 'ActUser (user-object u) 'Content content 'GetContent content 'GetActUserName (lambda _ (hash-ref u 'name)) 'ShortActUserName (lambda _ (ellipsis (hash-ref u 'name) 20))
      'GetActDisplayName (lambda _ (ellipsis (display-name u) 20)) 'GetActDisplayNameTitle (lambda _ (text (hash-ref u 'full_name)))
      'GetOpType (let (k (kind (of 'op_type))) (new-object 'ActionType 'String k 'InActions (lambda names (and (member k names) #t))))
      'GetRepoLink (lambda _ link) 'ShortRepoPath (lambda _ (string-append (ellipsis (hash-ref repo 'owner_name) 20) "/" (ellipsis (hash-ref repo 'name) 33))) 'GetRefLink (lambda _ (ref-link link ref))
      'GetBranch (after ref "refs/heads/") 'GetTag (after ref "refs/tags/") 'GetIssueInfos (infos content) 'GetIssueTitle issue-title 'GetCommentLink (lambda _ (string-append link (if (value "SELECT id FROM issue WHERE repo_id = ? AND \"index\" = ? AND is_pull = 1" (of 'repo_id) (or (string->number (car (infos content))) 0)) "/pulls/" "/issues/") (car (infos content)) (if (> (or (of 'comment_id) 0) 0) (string-append "#issuecomment-" (number->string (of 'comment_id))) "")))
      'GetCreate (of 'created_unix) 'Repo (new-object 'Repository 'ComposeMetas (lambda _ (go-map 'names (reference-names repo doer (repo-path repo))))))))

;; which part of a repository an action is about; the others (made, renamed, given away) are for who may see anything of it
(def op-units '((1 5 9 16 17 18 19 20) (2 6 10 12 13) (3 7 11 14 15 21 22 25 26 27) (3 23) (4 24))) ; 23: a comment on a pull request, by itself since a token needs another scope for it
(def (op-unit k) (let (p (find (lambda (p) (memv k (cdr p))) op-units)) (and p (car p))))
;; as a condition on `action` and `repository`, after one that says which repositories me (a row or #f) may see at all: only what is
;; about a part they may read (a team may give the wiki alone). also: (unit and actions) => a condition besides, or #f. => text and values
(def (read-units me (also (lambda (p) #f)))
  (let* ((off ((vector-ref switched-off 0))) (numbers (lambda (l) (string-append "(" (joined (map number->string l) ", ") ")"))) (all? (or (not me) (on? (hash-ref me 'is_admin)) (actions-user? me))) (id (and me (hash-ref me 'id)))
         (parts (filter (lambda (p) (not (memv (car p) off))) op-units)))
    (def (part p)
      (let ((unit (number->string (car p))) (more (also p)))
        (string-append " OR (action.op_type IN " (numbers (cdr p)) " AND repository.id IN (SELECT repo_id FROM repo_unit WHERE type = " unit ")"
          (if all? "" (string-append " AND (" (if (on? (hash-ref me 'is_restricted)) "" "repository.is_private = 0 OR ") "repository.owner_id = ? OR repository.id IN (SELECT repo_id FROM collaboration WHERE user_id = ? AND mode > 0)"
                                     " OR repository.id IN (SELECT team_repo.repo_id FROM team_repo JOIN team_user ON team_user.team_id = team_repo.team_id JOIN team ON team.id = team_repo.team_id WHERE team_user.uid = ? AND (team.authorize >= 3 OR team.id IN (SELECT team_id FROM team_unit WHERE type = " unit " AND access_mode > 0))))"))
          (if more (string-append " AND (" more ")") "") ")")))
    (values (string-append " AND (action.op_type NOT IN " (numbers (append-all (map cdr op-units))) (string-concatenate (map part parts)) ")")
            (if all? [] (append-all (map (lambda (_) [id id id]) parts))))))
;; the feed of the signed-in user: what they did or watch, in repositories they may still read; or org's, as they may see it
(def (feed-of u org condition . values*)
  (let-values (((readable who) (readable-condition u)) ((units mine) (read-units u)))
    (values (string-append " FROM action JOIN repository ON repository.id = action.repo_id WHERE action.user_id = ? AND " readable units
                           (if (on? (hash-ref u 'is_admin)) "" (string-append " AND (action.act_user_id = ? OR action.act_user_id IN (SELECT id FROM user WHERE keep_activity_private = 0 AND visibility IN (0, 1)) OR action.act_user_id IN (SELECT id FROM user WHERE type = 1 AND id IN " (if org "(?)" "(SELECT org_id FROM team_user WHERE uid = ?)") "))")) condition)
            (let (whose (hash-ref (or org u) 'id)) (append [whose] who mine (if (on? (hash-ref u 'is_admin)) [] [(hash-ref u 'id) whose]) values*)))))

(def (day-start s) (day-seconds s))
;; what somebody did, or what happened in an organisation, as viewer (a row or #f) may see it
(def (feed-by who viewer condition . values*)
  (let-values (((readable given) (readable-condition viewer)) ((units mine) (read-units viewer)))
    (let ((id (hash-ref who 'id)) (all? (and viewer (on? (hash-ref viewer 'is_admin)))))
      (values (string-append " FROM action JOIN repository ON repository.id = action.repo_id WHERE action.user_id = ? AND " readable units (if (eqv? (hash-ref who 'type) 1) "" " AND action.act_user_id = action.user_id")
                             (cond (all? "") (viewer " AND (action.act_user_id IN (?, ?) OR action.act_user_id IN (SELECT id FROM user WHERE keep_activity_private = 0 AND visibility IN (0, 1)))") (else " AND action.act_user_id IN (SELECT id FROM user WHERE keep_activity_private = 0 AND visibility = 0)")) condition)
              (append [id] given mine (cond (all? []) (viewer [(hash-ref viewer 'id) (if (eqv? (hash-ref who 'type) 1) id (hash-ref viewer 'id))]) (else [])) values*)))))
(def (show-heatmap! rq from given)
  (let (l (apply rows (string-append "SELECT action.created_unix / 900 * 900 AS at, count(action.user_id) AS n" from " GROUP BY at ORDER BY at") given))
    (put! rq 'HeatmapData (map (lambda (r) (vector "timestamp" (hash-ref r 'at) "contributions" (hash-ref r 'n))) l) 'HeatmapTotalContributions (sum-of (map (cut hash-ref <> 'n) l)))))
(def (show-feed! rq viewer from given size number) ; => how many there are
  (put! rq 'Feeds (map (cut action-object <> viewer) (apply rows (string-append "SELECT action.*" from " ORDER BY action.created_unix DESC, action.id DESC LIMIT ? OFFSET ?") (append given [size (* size (- number 1))]))))
  (apply value (string-append "SELECT count(*)" from) given))
;; org, team: rows; the page's data about them is there already
(def (dashboard rq (org #f) (team #f) (team-object #f))
  (let* ((in-team (if team (string-append " AND action.repo_id IN (SELECT repo_id FROM team_repo WHERE team_id = " (number->string (hash-ref team 'id)) ")") "")) (u (rq-user rq)) (id (hash-ref u 'id)) (me (hash-ref (rq-data rq) 'SignedUser)) (number (max 1 (or (string->number (query rq "page")) 1))) (number (if (exact-integer? number) number 1)) (date (query rq "date")) (day (day-start date)) (size (string->number (setting "ui.FEED_PAGING_NUM" "20")))
         (orgs (map user-object (rows "SELECT * FROM user WHERE type = 1 AND id IN (SELECT org_id FROM org_user WHERE uid = ?) ORDER BY lower_name" id))))
    (put! rq 'ContextUser (if org (hash-ref (rq-data rq) 'Org) me) 'Orgs (map (lambda (o) (hash-put! (object-fields o) 'OrganisationLink (string-append "/org/" (path-escape (field o 'Name [])))) (hash-put! (object-fields o) 'UploadedAvatarLink (lambda (size) (let (a (field o 'AvatarLinkWithSize [(void) size])) (if (rx-find "^/avatars/[0-9a-f]{64}" a) a "")))) o) orgs)
      'UserOrgsCount (if org 0 (length orgs)) 'Title (string-append (field (if org (hash-ref (rq-data rq) 'Org) me) 'DisplayName []) " - " (tr-text "dashboard")) 'PageIsDashboard #t 'PageIsNews #t 'MirrorsEnabled (setting-on? "mirror.ENABLED" #t) 'UsersPageIsDisabled (setting-on? "service.explore.DISABLE_USERS_PAGE" #f)
      'OrganizationsPageIsDisabled (setting-on? "service.explore.DISABLE_ORGANIZATIONS_PAGE" #f) 'Date date)
    (hash-put! (rq-page-data rq) 'dashboardRepoList (go-map 'searchLimit (string->number (setting "ui.user.REPO_PAGING_NUM" "15")) 'uid (if org (hash-ref org 'id) id)))
    (when team (put! rq 'Team team-object))
    (when (setting-on? "service.ENABLE_USER_HEATMAP" #t)
      (let-values (((from given) (let (since (- (current-seconds) 32054400)) (if org (feed-of u org (string-append in-team " AND action.created_unix >= ?") since) (feed-of u #f " AND action.act_user_id = ? AND action.created_unix >= ?" id since)))))
        (let (l (apply rows (string-append "SELECT action.created_unix / 900 * 900 AS at, count(action.user_id) AS n" from " GROUP BY at ORDER BY at") given))
          (put! rq 'HeatmapData (map (lambda (r) (vector "timestamp" (hash-ref r 'at) "contributions" (hash-ref r 'n))) l) 'HeatmapTotalContributions (sum-of (map (cut hash-ref <> 'n) l))))))
    (let-values (((from given) (if day (feed-of u org (string-append in-team " AND action.created_unix >= ? AND action.created_unix <= ?") day (+ day 86399)) (feed-of u org in-team))))
      (let (count (apply value (string-append "SELECT count(*)" from) given))
        (put! rq 'Feeds (map (cut action-object <> u) (apply rows (string-append "SELECT action.*" from " ORDER BY action.created_unix DESC, action.id DESC LIMIT ? OFFSET ?") (append given [size (* size (- number 1))])))
          'Page (pagination count size number 5 (string-append "date=" (query-escape date))))))
    (page rq 200 "user/dashboard/dashboard")))
