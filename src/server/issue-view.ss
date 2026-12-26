;;; issue-view.ss: the page of one issue or pull request: its comments and what is beside them (ViewIssue in routers/web/repo/issue.go).
(import (only-in "projects" project-by-id project-object deleted-project) :std/string/misc "../text/patterns" :std/encoding/json
        (only-in "templates" template-choices?) "../template/value" "settings" "locale" "helpers" "db" "files" "model" "reports" "git" "web" "repo" "markup" "issues")
(export #t)

(def (marked s rq names (comment? #t))                    ; Markdown of an issue; names: what @name, #number and commit ids point at
  (let (s (text s)) (if (string=? (string-trim s) "") (html "") (or (markdown->html s (make-links (data rq 'RepoLink) "" "" #f) names comment?: comment?) (html-text s)))))

;;; Reactions

(def (reactions-of issue-id comment-id)
  (let* ((l (rows "SELECT reaction.*, user.name FROM reaction LEFT JOIN user ON user.id = reaction.user_id WHERE reaction.issue_id = ? AND reaction.comment_id = ? AND reaction.type IN ('+1', '-1', 'laugh', 'hooray', 'confused', 'heart', 'rocket', 'eyes') ORDER BY reaction.created_unix, reaction.id" issue-id comment-id))
         (groups (make-hash-table)) (most (or (string->number (setting "ui.REACTION_MAX_USER_NUM" "10")) 10))
         (from (delay (string-append "(" (cond ((assv (value "SELECT repository.original_service_type FROM issue JOIN repository ON repository.id = issue.repo_id WHERE issue.id = ?" issue-id) '((1 . "git") (2 . "github") (3 . "gitea") (4 . "gitlab") (5 . "gogs") (6 . "onedev") (7 . "gitbucket") (8 . "codebase") (9 . "forgejo") (10 . "pagure") (11 . "bitbucketdc"))) => cdr) (else "")) ")")))) ; of who has no account here
    (for-each (lambda (r) (hash-update! groups (string->symbol (hash-ref r 'type)) (cut cons r <>) [])) (reverse l))
    (let (out (make-hash-table))
      (hash-for-each
       (lambda (k l)
         (let (names (map (lambda (r) (if (string=? (text (hash-ref r 'original_author)) "") (or (hash-ref r 'name) "Ghost") (string-append (hash-ref r 'original_author) (force from)))) l))
           (hash-put! out k (new-object 'ReactionList 'Len (length l) 'HasUser (lambda (id) (and (not (eqv? id 0)) (ormap (lambda (r) (and (string=? (text (hash-ref r 'original_author)) "") (eqv? (hash-ref r 'user_id) id))) l)))
                              'GetFirstUsers (joined (if (> (length names) most) (first-ones names most) names) ", ") 'GetMoreUserCount (max 0 (- (length names) most))))))
       groups)
      (new-object 'Reactions 'GroupByType out))))
(def (first-ones l n) (if (or (zero? n) (null? l)) [] (cons (car l) (first-ones (cdr l) (- n 1)))))

;;; Who someone is to this repository

;; who hides that they belong to an organisation is known to its members and to administrators only
(def (knows-members? u owner) (and u (or (on? (hash-ref u 'is_admin)) (member-of? (hash-ref u 'id) (hash-ref owner 'id))) #t))
(def (role-of repo owner poster-id issue original? knows?) ; knows?: what knows-members? says of who looks
  (def (role poster? name)
    (new-object 'RoleDescriptor 'IsPoster poster?
      'RoleInRepo (if name (new-object 'RoleInRepo 'LocaleString (lambda _ (tr-text (string-append "repo.issues.role." name))) 'LocaleHelper (lambda _ (tr-text (string-append "repo.issues.role." name "_helper")))) "")))
  (let (u (and (not original?) (> poster-id 0) (user-by-id poster-id)))
    (if (not u) (role #f #f)
      (let* ((organization? (and (eqv? (hash-ref owner 'type) 1) (or knows? (not (value "SELECT id FROM org_user WHERE org_id = ? AND uid = ? AND is_public = 0" (hash-ref owner 'id) poster-id))))) (person? (not (eqv? (hash-ref owner 'type) 1))) (id (hash-ref repo 'id)) (given (count-of (value "SELECT mode FROM access WHERE user_id = ? AND repo_id = ?" poster-id id))))
        (role (field issue 'IsPoster [poster-id])
              (cond
               ((eqv? poster-id (hash-ref owner 'id)) "owner")
               ((and person? (>= given 3)) (if (>= given 4) "owner" "collaborator"))
               ((and organization? (at-least? (access-mode u owner repo) 4) (or (not (on? (hash-ref u 'is_admin))) (>= given 3))) "owner")
               ((and organization? (value "SELECT id FROM org_user WHERE org_id = ? AND uid = ?" (hash-ref owner 'id) poster-id)) "member")
               ((value "SELECT id FROM collaboration WHERE repo_id = ? AND user_id = ?" id poster-id) "collaborator")
               ((value "SELECT issue.id FROM pull_request JOIN issue ON issue.id = pull_request.issue_id WHERE issue.repo_id = ? AND issue.poster_id = ? AND pull_request.has_merged = 1 LIMIT 1" id poster-id) "contributor")
               ((field issue 'IsPull []) "first_time_contributor")
               (else #f)))))))

;;; Attachments

(def (attachments-of issue-id comment-id)
  (map (lambda (a)
         (let* ((uuid (hash-ref a 'uuid)) (external (text (hash-ref a 'external_url))))
           (new-object 'Attachment 'ID (hash-ref a 'id) 'UUID uuid 'Name (hash-ref a 'name) 'Size (count-of (hash-ref a 'size)) 'DownloadURL (if (string=? external "") (string-append (app-url) "attachments/" (path-escape uuid)) external) 'ExternalURL external)))
       (rows "SELECT * FROM attachment WHERE issue_id = ? AND coalesce(comment_id, 0) = ? ORDER BY id" issue-id comment-id)))
(define-helper! "FilenameIsImage" (lambda (name) (and (rx-find "\\.(?i:png|jpe?g|gif|webp|bmp|svg|avif)$" name) #t)))

;;; Comments

(def (comment-link link id) (string-append link "#issuecomment-" (number->string id)))
(def (issue-by-id id) (and id (> id 0) (row "SELECT * FROM issue WHERE id = ?" id)))
(def (may-read? doer repo pull?)
  (let (owner (user-by-id (hash-ref repo 'owner_id))) (and owner (can? (access-mode doer owner repo) repo (if pull? 3 2) 1))))

;; an issue somewhere else that this one points at: only the few things a line about it says
(def (brief-issue i)
  (let* ((r (repo-by-id (hash-ref i 'repo_id))) (full (string-append (hash-ref r 'owner_name) "/" (hash-ref r 'name))))
    (new-object 'Issue 'ID (hash-ref i 'id) 'Index (hash-ref i 'index) 'RepoID (hash-ref i 'repo_id) 'Title (text (hash-ref i 'name)) 'IsClosed (on? (hash-ref i 'is_closed)) 'IsPull (on? (hash-ref i 'is_pull))
      'Link (issue-link r (hash-ref i 'index) (on? (hash-ref i 'is_pull))) 'Repo (new-object 'Repository 'FullName full 'OwnerName (hash-ref r 'owner_name) 'Name (hash-ref r 'name)))))

(def (comment-object c issue rq repo owner names)
  (let* ((of (cut hash-ref c <>)) (id (of 'id)) (type (of 'type)) (poster-id (of 'poster_id)) (original (text (of 'original_author))) (n (lambda (k) (count-of (of k)))) (ref-issue (delay (issue-by-id (of 'ref_issue_id))))
         (ref (lambda (f) (lambda _ (let (i (force ref-issue)) (if i (f (brief-issue i)) ""))))) (assignee (n 'assignee_id)) (content (text (of 'content)))
         (milestone (lambda (k) (let (id (n k)) (if (zero? id) (void) (let (m (row "SELECT * FROM milestone WHERE id = ?" id)) (if m (let (o (milestone-object m (repo-link repo))) (set-field! o 'IsGhost #f) o) (new-object 'Milestone 'ID -1 'Name (tr-text "repo.issues.deleted_milestone") 'IsGhost #t))))))) 
         (project (lambda (k) (let (id (n k)) (if (zero? id) (void) (let (p (project-by-id id)) (if p (project-object p) (deleted-project id)))))))
         (target (and (memv type '(9 27)) (if (> assignee 0) (let (u (user-or-ghost assignee)) (set-field! u 'Type "user") u) (and (> (n 'assignee_team_id) 0) (let (t (row "SELECT * FROM team WHERE id = ?" (n 'assignee_team_id))) (new-object 'Team 'ID (n 'assignee_team_id) 'Name (if t (hash-ref t 'name) "Ghost team") 'Type "team" 'Link ""))))))
         (request (and (eqv? type 27) target (new-object 'RequestReviewTarget 'ID (field target 'ID []) 'Name (if (> assignee 0) (field target 'GetDisplayName []) (field target 'Name [])) 'Type (field target 'Type []) 'Link (lambda _ (if (> assignee 0) (field target 'HomeLink []) "")))))
         (removed? (on? (of 'removed_assignee))) (label (and (eqv? type 7) (let (l (row "SELECT * FROM label WHERE id = ?" (n 'label_id))) (and l (label-object l))))) (dependent (and (memv type '(19 20)) (issue-by-id (of 'dependent_issue_id))))
         (time? (memv type '(13 14 26))) (link (field issue 'Link [])))
    (new-object 'Comment 'ID id 'Type type 'PosterID poster-id 'Poster (user-or-ghost poster-id) 'Issue issue 'IssueID (of 'issue_id) 'OriginalAuthor original 'HasOriginalAuthor (not (string=? original "")) 'HashTag (string-append "issuecomment-" (number->string id)) 'EventTag (string-append "event-" (number->string id))
      'CreatedUnix (of 'created_unix) 'UpdatedUnix (of 'updated_unix) 'Content (if (and time? (string-prefix? "|" content)) (substring content 1 (string-length content)) (if time? "" content)) 'ContentVersion (n 'content_version) 'Link (lambda _ (comment-link link id)) 'HTMLURL (lambda _ (string-append (app-url) (comment-link (substring link 1 (string-length link)) id)))
      'RenderedContent (cond ((memv type '(0 21 22 32)) (marked content rq names)) ((and time? (not (string-prefix? "|" content))) (html-text content)) (else (html "")))
      'Attachments (if (memv type '(0 21 22)) (attachments-of (of 'issue_id) id) []) 'Reactions (if (memv type '(0 21 22)) (reactions-of (of 'issue_id) id) (void)) 'ShowRole (void)
      'AssigneeID assignee 'Assignee (if (and target (eqv? type 9)) target (void)) 'RemovedAssignee removed? 'OldTitle (text (of 'old_title)) 'NewTitle (text (of 'new_title)) 'OldRef (text (of 'old_ref)) 'NewRef (text (of 'new_ref))
      'MilestoneID (n 'milestone_id) 'OldMilestoneID (n 'old_milestone_id) 'Milestone (if (eqv? type 8) (milestone 'milestone_id) (void)) 'OldMilestone (if (eqv? type 8) (milestone 'old_milestone_id) (void)) 'Project (if (eqv? type 30) (project 'project_id) (void)) 'OldProject (if (eqv? type 30) (project 'old_project_id) (void))
      'AddedLabels (if (and label (string=? content "1")) [label] []) 'RemovedLabels (if (and label (not (string=? content "1"))) [label] []) 'AddedRequestReview (if (and request (not removed?)) [request] []) 'RemovedRequestReview (if (and request removed?) [request] [])
      'RefRepoID (n 'ref_repo_id) 'RefAction (n 'ref_action) 'RefIsPull (on? (of 'ref_is_pull)) 'RefRepo (if (memv type '(3 5 6)) (let (r (repo-by-id (of 'ref_repo_id))) (if r (new-object 'Repository 'FullName (string-append (hash-ref r 'owner_name) "/" (hash-ref r 'name))) (void))) (void))
      'RefIssueLink (ref (lambda (i) (field i 'Link []))) 'RefIssueTitle (ref (lambda (i) (field i 'Title []))) 'RefIssueIdent (ref (lambda (i) (string-append "#" (number->string (field i 'Index [])))))
      'RefCommentLink (ref (lambda (i) (cond ((zero? (n 'ref_comment_id)) (field i 'Link [])) ((value "SELECT id FROM comment WHERE id = ?" (n 'ref_comment_id)) (comment-link (field i 'Link []) (n 'ref_comment_id))) (else ""))))
      'DependentIssue (if dependent (brief-issue dependent) (void)) 'CommitSHA (text (of 'commit_sha)) 'Line (count-of (of 'line)) 'TreePath (text (of 'tree_path)) 'Patch (text (of 'patch)) 'Invalidated (on? (of 'invalidated)) 'ReviewID (n 'review_id) 'Review (void) 'TimeID (n 'time_id) 'Time (let (t (and time? (> (n 'time_id) 0) (row "SELECT id, deleted FROM tracked_time WHERE id = ?" (n 'time_id)))) (if t (new-object 'TrackedTime 'ID (hash-ref t 'id) 'Deleted (on? (hash-ref t 'deleted))) (void)))
      'CommitsNum 0 'Commits [] 'IsForcePush #f 'OldCommit "" 'NewCommit "" 'ResolveDoerID (n 'resolve_doer_id) 'ResolveDoer (if (> (n 'resolve_doer_id) 0) (user-or-ghost (n 'resolve_doer_id)) (void)) 'IsResolved (not (zero? (n 'resolve_doer_id))))))

;; where a commit is that names an issue. Forgejo's rows, and ours from before, don't say it but in the link they show: then that has
;; to be a repository that was there already. => its row or #f
(def (commit-home c repo)
  (let ((id (count-of (hash-ref c 'ref_repo_id))) (m (rx-find "^<a href=\"/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/commit/[0-9a-f]+\">" (text (hash-ref c 'content)))))
    (cond ((> id 0) (if (eqv? id (hash-ref repo 'id)) repo (repo-by-id id))) ((not m) #f)
          ((string=? (string-append "/" (cadr m) "/" (caddr m)) (repo-link repo)) repo)
          (else (let (r (repo-moved (cadr m) (caddr m))) (and r (<= (count-of (hash-ref r 'created_unix)) (count-of (hash-ref c 'created_unix))) r))))))
;; which lines of an issue's history that come from another repository may be told: reads?: (row unit) => may who looks read that
;; part of it. Each repository is asked for once. => (lambda (comment's row) …)
(def (telling repo reads?)
  (let* ((known (make-hash-table)) (here (hash-ref repo 'id)) (may? (lambda (r unit) (and r (or (eqv? (hash-ref r 'id) here) (reads? r unit)))))
         (once (lambda (key r unit) (eq? 'yes (kept! known key (lambda () (if (may? (r) unit) 'yes 'no)))))))
    (lambda (c)
      (let ((from (count-of (hash-ref c 'ref_repo_id))) (unit (if (on? (hash-ref c 'ref_is_pull)) 3 2)))
        (case (hash-ref c 'type)
          ((3 5 6) (or (memv from [0 here]) (once [from unit] (lambda () (repo-by-id from)) unit)))
          ((4) (or (eqv? from here) (once (if (> from 0) [from 1] (text (hash-ref c 'content))) (lambda () (commit-home c repo)) 1)))
          (else #t))))))
;; the rows someone may see: a pending review is its writer's alone, a reference from a repository they can't read is left out
(def (visible-comments issue-id repo doer)
  (def told? (telling repo (lambda (r unit) (let (owner (user-by-id (hash-ref r 'owner_id))) (and owner (can? (access-mode doer owner r) r unit 1))))))
  (filter
   (lambda (c)
     (and (told? c)
          (or (not (memv (hash-ref c 'type) '(19 20))) (let* ((i (issue-by-id (hash-ref c 'dependent_issue_id))) (r (and i (repo-by-id (hash-ref i 'repo_id))))) (or (not i) (and r (may-read? doer r (on? (hash-ref i 'is_pull)))))))))
   (rows "SELECT * FROM comment WHERE issue_id = ? AND type <> 21 AND (coalesce(review_id, 0) = 0 OR review_id NOT IN (SELECT id FROM review WHERE type = 0)) ORDER BY created_unix, id" issue-id)))

;;; Labels, closings and requests of one person soon after each other are one line (models/issues/action_aggregator.go)

(def (combined comments now)
  (def (same? a b) (and (equal? (field a 'ID []) (field b 'ID [])) (or (not (equal? (object-type a) 'RequestReviewTarget)) (equal? (field a 'Type []) (field b 'Type [])))))
  (def (without x l) (filter (lambda (y) (not (same? x y))) l))
  (def (has? x l) (ormap (cut same? x <>) l))
  (def (change x to from) (cond ((has? x from) (values to (without x from))) ((has? x to) (values to from)) (else (values (append to [x]) from))))
  (def (changes added removed c+ c-)
    (let* ((step (lambda (l a b) (let loop ((l l) (a a) (b b)) (if (null? l) (values a b) (let-values (((a b) (change (car l) a b))) (loop (cdr l) a b))))))) 
      (let-values (((r a) (step c- removed added))) (let-values (((a r) (step c+ a r))) (values a r)))))
  (def (merge group was-closed?)            ; => the comment that is left of them, or #f; and whether the issue is closed after it
    (let loop ((l group) (closed? was-closed?) (la []) (lr []) (ra []) (rr []))
      (if (null? l)
        (let* ((c (car group)) (labels? (or (pair? la) (pair? lr))) (requests? (or (pair? ra) (pair? rr))) (state? (not (eq? closed? was-closed?))) (kinds (length (filter identity [labels? requests? state?]))))
          (values
            (and (> kinds 0)
                 (begin
                   (set-field! c 'Type (cond ((> kinds 1) 38) (labels? 7) (requests? 27) (closed? 2) (else 1)))
                   (for-each (lambda (k v) (set-field! c k v)) '(AddedLabels RemovedLabels AddedRequestReview RemovedRequestReview Content Aggregator)
                             [la lr ra rr "" (if (> kinds 1) (new-object 'ActionAggregator 'IsClosed closed? 'PrevClosed was-closed? 'AddedLabels la 'RemovedLabels lr 'AddedRequestReview ra 'RemovedRequestReview rr) (void))])
                   c))
            closed?))
        (let* ((c (car l)) (type (field c 'Type [])) (f (cut field c <> [])))
          (let*-values (((la lr) (changes la lr (f 'AddedLabels) (f 'RemovedLabels))) ((ra rr) (changes ra rr (f 'AddedRequestReview) (f 'RemovedRequestReview))))
            (loop (cdr l) (case type ((2) #t) ((1) #f) (else closed?)) la lr ra rr))))))
  (def (limit start) (let (age (- now start)) (cond ((> age 2592000) 86400) ((> age 86400) 3600) ((> age 3600) 600) (else 60))))
  (let loop ((l comments) (group []) (closed? #f) (out []))
    (def (flush) (if (null? group) (values out closed?) (let-values (((c after) (merge (reverse group) closed?))) (values (if c (cons c out) out) after))))
    (cond
     ((null? l) (let-values (((out _) (flush))) (reverse out)))
     ((not (memv (field (car l) 'Type []) '(1 2 7 27))) (let-values (((out closed?) (flush))) (loop (cdr l) [] closed? (cons (car l) out))))
     ((and (pair? group) (let ((first (last group)) (c (car l))) (and (eqv? (field first 'PosterID []) (field c 'PosterID [])) (<= (- (field c 'CreatedUnix []) (field first 'CreatedUnix [])) (limit (field first 'CreatedUnix []))))))
      (loop (cdr l) (cons (car l) group) closed? out))
     (else (let-values (((out closed?) (flush))) (loop (cdr l) [(car l)] closed? out))))))

;;; Beside the comments

;; one they may not read: that it is there and can be taken away, not what or where (Forgejo tells who may write here its title)
(def (nameless-issue i) (new-object 'Issue 'ID (hash-ref i 'id) 'Index 0 'RepoID 0 'Title "" 'IsClosed (on? (hash-ref i 'is_closed)) 'IsPull (on? (hash-ref i 'is_pull)) 'Link "" 'Repo (new-object 'Repository 'FullName "" 'OwnerName "" 'Name "")))
(def (dependencies sql id repo doer)        ; those they may read, and the others
  (let* ((l (map (lambda (i) (let* ((r (repo-by-id (hash-ref i 'repo_id))) (reads? (may-read? doer r (on? (hash-ref i 'is_pull))))) (cons reads? (let (b (if reads? (brief-issue i) (nameless-issue i))) (new-object 'DependencyInfo 'Issue b 'DependentIssue b 'RepoID (hash-ref i 'repo_id) 'Repository (field b 'Repo []))))))
                 (rows sql id))))
    (values (map cdr (filter car l)) (map cdr (filter (lambda (p) (not (car p))) l)))))
(def (unit-config repo type) (let* ((s (value "SELECT config FROM repo_unit WHERE repo_id = ? AND type = ?" (hash-ref repo 'id) type)) (t (and s (with-catch (lambda (_) #f) (lambda () (string->json s (JSONReadOptions object-as-hash: #t))))))) (if (hash-table? t) t (make-hash-table))))
(def (config-on? t k default) (let (v (or (hash-get t k) (hash-get t (symbol->string k)))) (cond ((or (hash-key? t k) (hash-key? t (symbol->string k))) (eq? v #t)) (else default))))
(def (upload-context! rq link (index #f)) ; index: of the issue the files are for
  (let (types (types-for-issues))
    (put! rq 'IsAttachmentEnabled (attachments-on?) 'UploadUrl (string-append link "/issues/attachments") 'UploadRemoveUrl (string-append link "/issues/attachments/remove") 'UploadLinkUrl (string-append link "/issues/" (if index (string-append (number->string index) "/") "") "attachments") 'UploadAccepts (rx-replace* "\\|" types ",")
      'UploadMaxFiles (or (string->number (setting "attachment.MAX_FILES" "5")) 5) 'UploadMaxSize (or (string->number (setting "attachment.MAX_SIZE" "2048")) 2048))))
(def (hidden-types u)
  (let* ((s (and u (value "SELECT setting_value FROM user_setting WHERE user_id = ? AND setting_key = 'issue.hidden_comment_types'" (hash-ref u 'id)))) (n (or (and s (rx-find "^[0-9]{1,30}$" s) (string->number s)) 0)))
    (make-func (lambda (type) (not (bit-set? type n))))))

(def pull-details! (make-parameter void))   ; what a pull request's page has besides: pulls.ss

(define-issue-page! ""
  (lambda (rq repo o mode directory refs i rest)
    (if (pair? rest) (let (h (hash-get one-issue-pages (car rest))) (if h (h rq repo o mode directory refs i (cdr rest)) (no-such-page rq)))
      (view-page rq repo o mode directory refs i))))
(def one-issue-pages (make-hash-table-string))
(def (define-one-issue-page! name handler) (hash-put! one-issue-pages name handler))
(def (participants-of issue comments)
  (let loop ((l (cons (field issue 'Poster []) (map (cut field <> 'Poster []) (filter (lambda (c) (memv (field c 'Type []) '(0 21 22 29 32))) comments)))) (out []))
    (cond ((null? l) (reverse out)) ((find (lambda (u) (eqv? (field u 'ID []) (field (car l) 'ID []))) out) (loop (cdr l) out)) (else (loop (cdr l) (cons (car l) out))))))

(def (view-page rq repo o mode directory refs i)
  (let* ((u (rq-user rq)) (me (and u (hash-ref u 'id))) (issue (issue-object i repo o)) (id (hash-ref i 'id)) (pull? (on? (hash-ref i 'is_pull))) (owner (user-by-id (hash-ref repo 'owner_id))) (link (repo-link repo)) (names (reference-names repo u directory)) (title (text (hash-ref i 'name)))
         (write? (can? mode repo (if pull? 3 2) 2)) (config (unit-config repo 2)) (tracking? (and (setting-on? "service.ENABLE_TIMETRACKING" #t) (memv 2 (repo-units repo)) (config-on? config 'EnableTimetracker #t))) (dependencies? (and (setting-on? "service.ENABLE_ISSUE_DEPENDENCIES" #t) (config-on? config 'EnableDependencies #t)))
         (roles (make-hash-table)) (knows? (knows-members? u owner)) (role (lambda (poster original?) (if original? (role-of repo owner 0 issue #t knows?) (or (hash-get roles poster) (let (r (role-of repo owner poster issue #f knows?)) (hash-put! roles poster r) r))))))
    (put! rq (if pull? 'PageIsPullList 'PageIsIssueList) #t 'IsIssuePoster (and u (eqv? me (hash-ref i 'poster_id))) 'HasIssuesOrPullsWritePermission write? 'Issue issue)
    (let* ((all (map (cut comment-object <> issue rq repo owner names) (visible-comments id repo u))) (mine (map (cut field <> 'ID []) (field issue 'Labels []))) (closing (find (lambda (c) (memv (field c 'Type []) '(2 28))) (reverse all))))
      (for-each (lambda (c) (when (memv (field c 'Type []) '(0)) (set-field! c 'ShowRole (role (field c 'PosterID []) (field c 'HasOriginalAuthor []))))) all)
      (label-pickers! rq repo mine)
      (set-field! issue 'ShowRole (role (hash-ref i 'poster_id) (field issue 'HasOriginalAuthor []))) (set-field! issue 'HashTag (string-append "issue-" (number->string id)))
      (set-field! issue 'RenderedContent (marked (hash-ref i 'content) rq names)) (set-field! issue 'Attachments (attachments-of id 0)) (set-field! issue 'Reactions (reactions-of id 0))
      (set-field! o 'IsTimetrackerEnabled (lambda _ (and tracking? #t))) (set-field! o 'IsDependenciesEnabled (lambda _ dependencies?)) (set-field! o 'OriginalURL (text (hash-ref repo 'original_url)))
      (upload-context! rq link (hash-ref i 'index))
      (put! rq 'IssueType (cond ((and pull? (not (can? mode repo 2 1))) "pulls") ((and (not pull?) (not (can? mode repo 3 1))) "issues") (else "all")) 'IsModerationEnabled (moderation?) 'IsProjectsEnabled (can? mode repo 8 1)
        'Title (string-append "#" (number->string (hash-ref i 'index)) " - " (with-aliases title)) 'Participants (participants-of issue all) 'Reference (field issue 'Ref []) 'RefEndName (short-ref (field issue 'Ref []))
        'SignInLink (string-append "/user/login?redirect_to=" (query-escape (data rq 'Link))) 'HasProjectsWritePermission (can? mode repo 8 2) 'IsRepoAdmin (and u (at-least? mode 3)) 'LockReasons (map string-trim (string-split (setting "repository.issue.LOCK_REASONS" "Too heated,Off-topic,Spam,Resolved") #\,))
        'NewIssueChooseTemplate (and (not (on? (hash-ref i 'is_pull))) (template-choices? repo)) 'PinEnabled (not (string=? (setting "repository.issue.MAX_PINNED" "3") "0")) 'NewPinAllowed (or (field issue 'IsPinned []) (< (value "SELECT count(*) FROM issue WHERE repo_id = ? AND is_pull = ? AND pin_order > 0" (hash-ref repo 'id) (if pull? 1 0)) (or (string->number (setting "repository.issue.MAX_PINNED" "3")) 3)))
        'EnableFeed #t 'FeedURL (field issue 'HTMLURL []) 'OpenGraphTitle title 'OpenGraphURL (field issue 'HTMLURL []) 'OpenGraphDescription (text (hash-ref i 'content)) 'OpenGraphImageURL (string-append (field issue 'HTMLURL []) "/summary-card")
        'OpenGraphImageAltText (tr "repo.issues.summary_card_alt" title (field o 'FullName [])) 'LatestCloseCommentID (if closing (field closing 'ID []) 0) 'ShouldShowCommentType (hidden-types u) 'AllowCrossRepositoryDependencies (setting-on? "service.ALLOW_CROSS_REPOSITORY_DEPENDENCIES" #t)
        'IsBlocked (and u (value "SELECT id FROM forgejo_blocked_user WHERE block_id = ? AND user_id IN (?, ?) LIMIT 1" me (hash-ref i 'poster_id) (hash-ref repo 'owner_id)) #t) 'BaseName (hash-ref repo 'owner_name) 'CanCreateIssueDependencies (and u write? dependencies?)
        'IssueWatch (if u (new-object 'IssueWatch 'UserID me 'IssueID id 'IsWatching (watching-issue? u i repo)) (new-object 'IssueWatch 'UserID 0 'IssueID 0 'IsWatching #f))
        'Branches (branch-names refs (text (hash-ref repo 'default_branch))) 'Tags (map (cut hash-ref <> 'tag_name) (rows "SELECT tag_name FROM release WHERE repo_id = ? AND is_draft = 0 ORDER BY created_unix DESC, id DESC" (hash-ref repo 'id))))
      (put! rq 'NumParticipants (length (data rq 'Participants)))
      (when write? (team-mentions! rq repo) (put! rq 'OpenMilestones (milestones repo #f) 'ClosedMilestones (milestones repo #t) 'Assignees (repo-assignees repo u) 'OpenProjects (projects-shown u repo mode #f) 'ClosedProjects (projects-shown u repo mode #t) 'OwnerHasProjects (owner-has-projects? u repo) 'IsOwnerProjectsEnabled #t))
      (when u (read-by! me i))
      (when tracking? (times! rq u i (may-track? u repo i mode)))
      (let-values (((by hidden) (dependencies "SELECT issue.* FROM issue JOIN issue_dependency d ON d.dependency_id = issue.id WHERE d.issue_id = ? ORDER BY issue.created_unix DESC, issue.id DESC" id repo u)) ((blocks blocks-hidden) (dependencies "SELECT issue.* FROM issue JOIN issue_dependency d ON d.issue_id = issue.id WHERE d.dependency_id = ? ORDER BY issue.created_unix DESC, issue.id DESC" id repo u)))
        (put! rq 'BlockedByDependencies by 'BlockedByDependenciesNotPermitted hidden 'BlockingDependencies blocks 'BlockingDependenciesNotPermitted blocks-hidden))
      (when pull? ((pull-details!) rq repo o mode directory refs i issue all))
      (set-field! issue 'Comments (combined all (current-seconds)))
      (page rq 200 "repo/issue/view"))))

(def (branch-names refs default) (let (l (filter-map (lambda (r) (and (string-prefix? "refs/heads/" (car r)) (substring (car r) 11 (string-length (car r))))) refs)) (append (filter (cut string=? default <>) l) (filter (lambda (b) (not (string=? default b))) l))))
(def (watching-issue? u i repo)
  (let ((w (row "SELECT is_watching FROM issue_watch WHERE user_id = ? AND issue_id = ?" (hash-ref u 'id) (hash-ref i 'id))) (me (hash-ref u 'id)))
    (if w (on? (hash-ref w 'is_watching))
      (and (or (let (r (row "SELECT * FROM watch WHERE user_id = ? AND repo_id = ?" me (hash-ref repo 'id))) (and r (on? (hash-ref r (if (on? (hash-ref i 'is_pull)) 'watch_selection_pull_requests 'watch_selection_issues)))))
               (eqv? (hash-ref i 'poster_id) me) (value "SELECT id FROM issue_assignees WHERE issue_id = ? AND assignee_id = ? LIMIT 1" (hash-ref i 'id) me)
               (value "SELECT id FROM comment WHERE issue_id = ? AND poster_id = ? AND type IN (0, 21, 22) LIMIT 1" (hash-ref i 'id) me) (value "SELECT id FROM review WHERE issue_id = ? AND reviewer_id = ? LIMIT 1" (hash-ref i 'id) me)) #t))))
(def (read-by! me i)
  (let (id (hash-ref i 'id))
    (when (value "SELECT id FROM issue_user WHERE uid = ? AND issue_id = ? AND is_read = 0" me id) (run! "UPDATE issue_user SET is_read = 1 WHERE uid = ? AND issue_id = ?" me id))
    (when (value "SELECT id FROM notification WHERE user_id = ? AND issue_id = ? AND status = 1 LIMIT 1" me id) (run! "UPDATE notification SET status = 2, updated_unix = ? WHERE user_id = ? AND issue_id = ? AND status = 1" (current-seconds) me id))))
;; may u write down the time they spent on this: mode is theirs here
(def (tracking-on? repo) (and (setting-on? "service.ENABLE_TIMETRACKING" #t) (memv 2 (repo-units repo)) (config-on? (unit-config repo 2) 'EnableTimetracker #t)))
(def (may-track? u repo i mode)
  (and u (tracking-on? repo)
       (or (not (config-on? (unit-config repo 2) 'AllowOnlyContributorsToTrackTime (setting-on? "service.DEFAULT_ALLOW_ONLY_CONTRIBUTORS_TO_TRACK_TIME" #t)))
           (can? mode repo (if (on? (hash-ref i 'is_pull)) 3 2) 2) (eqv? (hash-ref u 'id) (hash-ref i 'poster_id))
           (value "SELECT id FROM issue_assignees WHERE issue_id = ? AND assignee_id = ? LIMIT 1" (hash-ref i 'id) (hash-ref u 'id)))
       #t))
(def (times! rq u i may?)
  (let* ((id (hash-ref i 'id)) (running (and u (value "SELECT id FROM stopwatch WHERE user_id = ? AND issue_id = ?" (hash-ref u 'id) id))) (other (and u (not running) (row "SELECT issue.* FROM issue JOIN stopwatch s ON s.issue_id = issue.id WHERE s.user_id = ? LIMIT 1" (hash-ref u 'id)))))
    (put! rq 'IsStopwatchRunning (and running #t) 'HasUserStopwatch (and other #t) 'OtherStopwatchURL (if other (field (brief-issue other) 'Link []) "") 'CanUseTimetracker may?
      'WorkingUsers (let (l (rows "SELECT user_id, sum(time) AS n FROM tracked_time WHERE issue_id = ? AND deleted = FALSE GROUP BY user_id ORDER BY user_id" id)) ; a map from people to seconds
                      (if (null? l) [] (make-func (lambda (each) (for-each (lambda (r) (each (user-or-ghost (hash-ref r 'user_id)) (count-of (hash-ref r 'n)))) l))))))))
