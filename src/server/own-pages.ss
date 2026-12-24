;;; own-pages.ss: what is somebody's own over all repositories: /issues, /pulls, /milestones, the same for an organisation and its teams
;;; (/org/<name>/issues[/<team>] …), and /notifications (routers/web/user/home.go, notification.go). Whose repositories count is said by
;;; `own-repos`, which of them somebody may read issues or pull requests in by `may-read-in`: a **security boundary**, every list here asks it.
(import :std/string/misc :std/text/pregexp
        (only-in "repo" pull-statuses!) "../template/value" "settings" "locale" "helpers" "db" "model" "web" "page" "issues" "activity" "org-pages"
        (only-in "issue-write" id-of) (only-in "issue-forms" sign-in-first json-answer yes?) (only-in "issue-view" comment-link) (only-in "repo" reference-names) "markup")
(export overview-page org-overview notifications-page notifications-form may-read-in)

(def (admin? u) (on? (hash-ref u 'is_admin)))
(def readable-owner "repository.is_private = 0 AND repository.owner_id NOT IN (SELECT id FROM user WHERE visibility = 2 AND id <> ? AND id NOT IN (SELECT org_id FROM org_user WHERE uid = ?))")
;; repositories that u has a part in: as their owner, a collaborator, or by a team that may read this unit
(def (part-in u unit)
  (let (id (id-of u))
    [(string-append "repository.owner_id = ? OR repository.id IN (SELECT repo_id FROM collaboration WHERE user_id = ? AND mode > 0)"
                    " OR repository.id IN (SELECT team_repo.repo_id FROM team_repo JOIN team_user ON team_user.team_id = team_repo.team_id JOIN team ON team.id = team_repo.team_id WHERE team_user.uid = ? AND (team.authorize >= 3 OR team.id IN (SELECT team_id FROM team_unit WHERE type = ? AND access_mode > 0)))")
     id id id unit]))
(def (unit-on unit) ["repository.id IN (SELECT repo_id FROM repo_unit WHERE type = ?)" unit])
;; repositories in which u may read this unit (2: issues, 3: pull requests)
(def (may-read-in u unit)
  (every-of [(unit-on unit) (cond ((admin? u) ["1 = 1"]) ((on? (hash-ref u 'is_restricted)) (part-in u unit)) (else (either (part-in u unit) [readable-owner (id-of u) (id-of u)])))]))
(def (either a b) (cons (string-append "(" (car a) ") OR (" (car b) ")") (append (cdr a) (cdr b))))
;; those that count as one's own: not archived; an organisation's, or a team's of it
(def (own-repos u org team unit)
  (every-of [["repository.is_archived = 0"] (may-read-in u unit) (if org ["repository.owner_id = ?" (id-of org)] (part-in u unit)) (and team ["repository.id IN (SELECT repo_id FROM team_repo WHERE team_id = ?)" (id-of team)])]))
(def (in-repos column c) (cons (string-append column " IN (SELECT repository.id FROM repository WHERE " (car c) ")") (cdr c)))

;;; Their issues, with their repositories

(def (issue-objects l)
  (let (repos (make-hash-table))
    (map (lambda (i)
           (let (p (kept! repos (hash-ref i 'repo_id) (lambda () (let (r (repo-by-id (hash-ref i 'repo_id))) (cons r (repo-object r (user-by-id (hash-ref r 'owner_id)) (repo-units r)))))))
             (issue-object i (car p) (cdr p)))) l)))
(def (put-issues! rq issues)
  (let (counts (if (null? issues) [] (apply rows (string-append "SELECT issue_id, type, count(id) AS n FROM review WHERE official = 1 AND dismissed = 0 AND issue_id IN " (places issues) " GROUP BY issue_id, type") (map (cut field <> 'ID []) issues))))
    (pull-statuses! rq issues)
    (put! rq 'Issues issues 'IssueRefEndNames (by-ref issues short-ref) 'IssueRefURLs (by-ref issues (cut ref-url "" <>))
      'ApprovalCounts (make-func (lambda (id kind) (let (r (find (lambda (r) (and (eqv? (hash-ref r 'issue_id) id) (eqv? (hash-ref r 'type) (cond ((equal? kind "reject") 3) ((equal? kind "waiting") 4) (else 1))))) counts)) (if r (hash-ref r 'n) 0)))))))
(def (label-numbers s) (let (parts (string-split s #\,)) (let (l (if (and (not (string=? s "")) (andmap (lambda (p) (pregexp-match "^-?[0-9]{1,15}$" p)) parts)) (map string->number parts) [])) (if (memv 0 l) [0] l))))
(def (parameters . l) (let loop ((l l) (out [])) (if (null? l) (joined (reverse out) "&") (loop (cddr l) (cons (string-append (car l) "=" (query-escape (go-text (cadr l)))) out)))))

;;; /issues, /pulls, /milestones: kind is one of these words; org, team: rows or #f; the page's data about them is there already

(def (overview-page rq kind (org #f) (team #f) (org-shown #f) (team-shown #f) (teams []))
  (let (u (rq-user rq))
    (if (not u) (sign-in-first rq)
      (let* ((me (data rq 'SignedUser)) (orgs (map org-object (rows "SELECT * FROM user WHERE type = 1 AND id IN (SELECT org_id FROM org_user WHERE uid = ?) ORDER BY lower_name" (id-of u)))))
        (put! rq 'ContextUser (or org-shown me) 'Orgs orgs)
        (when org (put! rq 'Org org-shown 'Teams teams)) (when team (put! rq 'Team team-shown))
        (cond ((string=? kind "milestones") (all-milestones rq u org team)) (else (all-issues rq u org team (string=? kind "pulls"))))))))
(def (org-overview rq name kind rest)
  (let (show (lambda (o t) (overview-page rq kind (ctx-row o) t (org-object (ctx-row o)) (and t (team-object t)) (map team-object (ctx-teams o)))))
    (match rest ([] (with-org rq name 'member (cut show <> #f))) ([team] (with-team rq name team 'member show)) (else (not-found rq)))))
(def views '("assigned" "mentioned" "review_requested" "reviewed_by" "your_repositories" "created_by"))
(def (all-issues rq u org team pull?)
  (let* ((unit (if pull? 3 2)) (id (id-of u)) (usual (if org "your_repositories" "created_by")) (view (query rq "type")) (view (if (and (member view views) (not (and org (string=? view "created_by")))) view usual)) (keyword (string-trim (query rq "q"))) (select (query rq "labels")) (chosen (label-numbers select)) (project (int-of rq "project"))
         (sort (query rq "sort")) (asked-state (if (string=? (query rq "state") "closed") "closed" "open")) (own (in-repos "issue.repo_id" (own-repos u org team unit)))
         (public (in-repos "issue.repo_id" (every-of [(may-read-in u unit) (either ["repository.is_private = 0"] (own-repos u #f #f unit))]))) (reach (if org own public))
         (which (lambda (view)
                  (cond ((string=? view "your_repositories") own) ((string=? view "assigned") (every-of [reach (assignee-condition id)])) ((string=? view "mentioned") (every-of [reach (mention-condition id)]))
                        ((string=? view "review_requested") (every-of [reach (requested-condition id)])) ((string=? view "reviewed_by") (every-of [reach (reviewed-condition id)])) (else (every-of [reach (poster-condition id)]))))))
    (let-values (((state sort poster assignee known plain forced) (words-asked (tokens keyword) asked-state (if (string=? sort "") "recentupdate" sort) 0 0)))
      (let* ((usual (every-of (append [["issue.is_pull = ?" (if pull? 1 0)] (labels-condition chosen) (poster-condition poster) (assignee-condition assignee) (words-condition plain)
                                       (cond ((> project 0) ["issue.id IN (SELECT issue_id FROM project_issue WHERE project_id = ?)" project]) ((eqv? project -1) ["issue.id NOT IN (SELECT issue_id FROM project_issue WHERE project_id <> 0)"]) (else #f))] known)))
             (every (every-of [usual (which view)])) (open (count-by (every-of [every ["issue.is_closed = 0"]]))) (closed (count-by (every-of [every ["issue.is_closed = 1"]]))) (closed? (if (string=? state "all") (string=? asked-state "closed") (string=? state "closed")))
             (total (cond ((string=? state "all") (+ open closed)) (closed? closed) (else open))) (size (size-of "ui.ISSUE_PAGING_NUM" "20")) (at (page-number rq)) (shown (every-of [every (state-condition state)])) (sort (shown-sort sort))
             (issues (issue-objects (apply rows (string-append "SELECT issue.* FROM issue WHERE " (car shown) " ORDER BY " (order sort) " LIMIT ? OFFSET ?") (append (cdr shown) [size (* size (- at 1))]))))
             (of-kind (lambda (view) (count-by (every-of [usual (state-condition state) (which view)])))) (state-shown (if closed? "closed" "open")))
        (put-issues! rq issues)
        (put! rq 'Title (tr-text (if pull? "pull_requests" "issues")) (if pull? 'PageIsPulls 'PageIsIssues) #t 'Keyword keyword 'ViewType view 'SortType sort 'IsShowClosed closed? 'SelectLabels select 'PageIsOrgIssues (and org #t) 'State state-shown
          'Projects (map (lambda (p) (new-object 'Project 'ID (hash-ref p 'id) 'Title (hash-ref p 'title) 'IconName "octicon-project-symlink")) (rows "SELECT id, title FROM project WHERE owner_id = ? AND type = ? ORDER BY id" (id-of (or org u)) (if org 3 1)))
          'IssueStats (new-object 'IssueStats 'OpenCount open 'ClosedCount closed 'YourRepositoriesCount (of-kind "your_repositories") 'AssignCount (of-kind "assigned") 'CreateCount (count-by (every-of [usual (state-condition state) reach (poster-condition id)])) 'MentionCount (of-kind "mentioned") 'ReviewRequestedCount (of-kind "review_requested") 'ReviewedCount (of-kind "reviewed_by"))
          'Page (pagination total size at 5 (apply parameters (append ["q" keyword "type" view "sort" sort "state" state-shown "labels" select] (if (zero? project) [] ["project" project])))))
        (unless (zero? project) (put! rq 'ProjectID project))
        (when (equal? chosen [0]) (put! rq 'NoLabel #t)) (when (null? chosen) (put! rq 'AllLabels #t))
        (when (and (null? chosen) (not (string=? select ""))) (put! rq 'Flash (flash 'ErrorMsg (tr "invalid_data" select))))
        (when org (let (labels (org-labels (hash (owner_id (id-of org))))) (label-choices labels chosen) (put! rq 'Labels labels)))
        (page rq 200 "user/dashboard/issues")))))

(def milestone-orders '(("furthestduedate" . "deadline_unix DESC") ("leastcomplete" . "completeness") ("mostcomplete" . "completeness DESC") ("leastissues" . "num_issues") ("mostissues" . "num_issues DESC") ("id" . "id") ("name" . "name DESC")))
(def (all-milestones rq u org team)
  (if (not (setting-on? "service.SHOW_MILESTONES_DASHBOARD_PAGE" #t)) (make-answer 403 '(("Content-Type" . "text/plain; charset=utf-8")) (string->utf8 "Forbidden\n"))
    (let* ((all (every-of [["repository.num_milestones > 0"] (either (own-repos u org team 2) (own-repos u org team 3))])) (repos (apply rows (string-append "SELECT * FROM repository WHERE " (car all)) (cdr all)))
           (full (lambda (r) (string-append (text (hash-ref r 'owner_name)) "/" (hash-ref r 'name)))) (repos (list-sort (lambda (a b) (string<? (full a) (full b))) repos)) (ids (map id-of repos)) (asked (query rq "repos"))
           (wanted (if (pregexp-match "^\\[[0-9]+(,[0-9]+)*,?\\]$" asked) (filter (lambda (n) (and n (> n 0))) (map string->number (string-split (substring asked 1 (- (string-length asked) 1)) #\,))) [])) (chosen (if (null? wanted) ids (filter (cut memv <> ids) wanted)))
           (closed? (string=? (query rq "state") "closed")) (sort (query rq "sort")) (keyword (string-trim (query rq "q"))) (named (if (string=? keyword "") ["1 = 1"] ["name LIKE ? ESCAPE '\\'" (like keyword)]))
           (among (lambda (l) (if (null? l) ["1 = 0"] (cons (string-append "repo_id IN " (places l)) l)))) (number (lambda (l closed?) (let (c (every-of [(among l) named ["is_closed = ?" (if closed? 1 0)]])) (apply value (string-append "SELECT count(*) FROM milestone WHERE " (car c)) (cdr c)))))
           (open (number chosen #f)) (closed (number chosen #t)) (size (size-of "ui.ISSUE_PAGING_NUM" "20")) (at (page-number rq)) (c (every-of [(among chosen) named ["is_closed = ?" (if closed? 1 0)]])) (order (assoc sort milestone-orders)) (state (if closed? "closed" "open")) (objects (make-hash-table))
           (found (apply rows (string-append "SELECT * FROM milestone WHERE " (car c) " ORDER BY " (if order (cdr order) "deadline_unix, name") ", id LIMIT ? OFFSET ?") (append (cdr c) [size (* size (- at 1))]))) (counts (go-map)) (listed (string-append "[" (joined (map number->string chosen) " ") "]")))
      (for-each (lambda (r) (hash-put! objects (id-of r) (cons r (repo-object r (user-by-id (hash-ref r 'owner_id)) (repo-units r))))) repos)
      (let (c (every-of [(among ids) named ["is_closed = ?" (if closed? 1 0)]])) (for-each (lambda (r) (hash-put! counts (hash-ref r 'repo_id) (hash-ref r 'n))) (apply rows (string-append "SELECT repo_id, count(*) AS n FROM milestone WHERE " (car c) " GROUP BY repo_id") (cdr c))))
      (for-each (lambda (id) (unless (hash-get counts id) (hash-put! counts id 0))) ids)
      (put! rq 'Title (tr-text "milestones") 'PageIsMilestonesDashboard #t 'State state 'Total (if (eq? chosen ids) (if closed? closed open) (number ids closed?)) 'Repos (map (lambda (r) (cdr (hash-ref objects (id-of r)))) repos) 'Counts counts 'MilestoneStats (new-object 'MilestonesStats 'OpenCount open 'ClosedCount closed)
        'SortType sort 'Keyword keyword 'RepoIDs chosen 'IsShowClosed closed? 'Page (pagination (if closed? closed open) size at 5 (parameters "q" keyword "repos" listed "sort" sort "state" state))
        'Milestones (map (lambda (m)
                           (let* ((p (hash-ref objects (hash-ref m 'repo_id))) (o (milestone-object m (repo-link (car p)))))
                             (set-field! o 'Repo (cdr p)) (set-field! o 'RenderedContent (let (s (text (hash-ref m 'content))) (if (string=? (string-trim s) "") (html "") (or (markdown->html s (make-links (repo-link (car p)) "" "" #f) (reference-names (car p) u (repo-path (car p)))) (html-text s)))))
                             (set-field! o 'TotalTrackedTime (count-of (value "SELECT sum(time) FROM tracked_time WHERE deleted = FALSE AND issue_id IN (SELECT id FROM issue WHERE milestone_id = ?)" (id-of m)))) o)) found))
      (page rq 200 "user/dashboard/milestones"))))

;;; /notifications

(def (told-of u)                            ; those in repositories one may still read what they are about in
  (let ((issues (in-repos "notification.repo_id" (may-read-in u 2))) (pulls (in-repos "notification.repo_id" (may-read-in u 3))))
    (let-values (((seen given) (readable-condition u)))
      (every-of [["notification.user_id = ?" (id-of u)]
                 (let (l [(every-of [["notification.source = 1"] issues]) (every-of [["notification.source = 2"] pulls]) (cons (string-append "notification.source = 4 AND notification.repo_id IN (SELECT repository.id FROM repository WHERE " seen ")") given)])
                   (cons (joined (map (lambda (c) (string-append "(" (car c) ")")) l) " OR ") (append-map* cdr l)))]))))
(def (count-told c) (apply value (string-append "SELECT count(*) FROM notification WHERE " (car c)) (cdr c)))
(def (notification-object n)
  (let* ((of (cut hash-ref n <>)) (r (repo-by-id (of 'repo_id))) (i (and (memv (of 'source) '(1 2)) (row "SELECT * FROM issue WHERE id = ?" (of 'issue_id)))) (o (repo-object r (user-by-id (hash-ref r 'owner_id)) [])) (issue (and i (issue-object i r o)))
         (comment (and i (value "SELECT id FROM comment WHERE id = ? AND issue_id = ?" (count-of (of 'comment_id)) (id-of i)))) (link (cond ((not issue) (repo-link r)) (comment (comment-link (field issue 'Link []) comment)) (else (field issue 'Link [])))))
    (new-object 'Notification 'ID (of 'id) 'Status (of 'status) 'Issue (or issue (void)) 'Repository o 'UpdatedUnix (of 'updated_unix) 'Link (lambda _ link))))
(def (notifications rq asked)               ; asked: what is sent, by name => an answer where it leads elsewhere, else #f
  (let* ((u (rq-user rq)) (q (string-trim (asked "q"))) (status (if (string=? q "read") 2 1)) (whole (lambda (s) (if (pregexp-match "^[0-9]{1,6}$" s) (string->number s) 0))) (size (let (n (whole (asked "perPage"))) (if (< n 1) 20 (min n 100)))) (at (max 1 (whole (asked "page")))) (mine (told-of u))
         (total (count-told (every-of [mine ["notification.status = ?" status]]))) (pages (max 1 (quotient (+ total size -1) size))) (c (every-of [mine ["notification.status IN (?, 3)" status]])))
    (if (> at pages) (redirect (string-append "/notifications?q=" (query-escape (asked "q")) "&page=" (number->string pages)))
      (begin
        (put! rq 'Title (tr-text "notifications") 'Keyword q 'Status status 'Page (pagination total size at 5 (parameters "q" q))
          'Notifications (map notification-object (apply rows (string-append "SELECT notification.* FROM notification WHERE " (car c) " ORDER BY notification.updated_unix DESC, notification.id LIMIT ? OFFSET ?") (append (cdr c) [size (* size (- at 1))]))))
        #f))))
(def (notifications-page rq rest)
  (cond
   ((not (rq-user rq)) (sign-in-first rq))
   (else
    (match rest
      ([] (or (notifications rq (cut query rq <>))
              (if (yes? (query rq "div-only")) (begin (put! rq 'SequenceNumber (query rq "sequence-number")) (page rq 200 "user/notification/notification_div")) (page rq 200 "user/notification/notification"))))
      (["new"] (json-answer 200 (vector "new" (count-told (every-of [(told-of (rq-user rq)) ["notification.status = 1"]])))))
      (["subscriptions"] (subscriptions rq))
      (["watching"] (watching rq))
      (else (not-found rq))))))
(def (notifications-form rq rest)
  (let (u (rq-user rq))
    (cond
     ((not u) (sign-in-first rq))
     ((equal? rest '("purge")) (run! "UPDATE notification SET status = 2, updated_unix = ? WHERE user_id = ? AND status = 1" (current-seconds) (id-of u)) (redirect "/notifications"))
     ((equal? rest '("status"))
      (let* ((f (form rq)) (of (cut form-value f <>)) (status (assoc (of "status") '(("unread" . 1) ("read" . 2) ("pinned" . 3)))) (id (of "notification_id")) (id (and (pregexp-match "^[0-9]{1,15}$" id) (string->number id))))
        (cond
         ((not status) (make-answer 400 '(("Content-Type" . "text/plain; charset=utf-8")) (string->utf8 "Invalid notification status\n")))
         ((not (and id (value "SELECT id FROM notification WHERE id = ? AND user_id = ?" id (id-of u)))) (not-found rq))
         (else
          (run! "UPDATE notification SET status = ?, updated_unix = ? WHERE id = ? AND user_id = ?" (cdr status) (current-seconds) id (id-of u))
          (if (not (yes? (of "noredirect"))) (redirect (string-append "/notifications?page=" (query-escape (of "page"))))
            (or (notifications rq of) (begin (put! rq 'Link "/notifications" 'SequenceNumber (of "sequence-number")) (page rq 200 "user/notification/notification_div"))))))))
     (else (not-found rq)))))

;; issues one hears of: one's own, commented on, followed, or by watching the repository
(def (subscriptions rq)
  (let* ((u (rq-user rq)) (id (id-of u)) (state (query rq "state")) (state (if (member (string-downcase state) '("all" "open" "closed")) state "all")) (kind (query rq "issueType")) (select (query rq "labels")) (chosen (label-numbers select)) (sort (query rq "sort")) (size (size-of "ui.ISSUE_PAGING_NUM" "20")) (at (page-number rq))
         (c (every-of [["issue.id NOT IN (SELECT issue_id FROM issue_watch WHERE is_watching = 0 AND user_id = ?)" id]
                       ["issue.id IN (SELECT issue_id FROM issue_watch WHERE is_watching = 1 AND user_id = ?) OR issue.id IN (SELECT issue_id FROM comment WHERE poster_id = ?) OR issue.poster_id = ? OR (issue.is_pull = 0 AND issue.repo_id IN (SELECT repo_id FROM watch WHERE user_id = ? AND watch_selection_issues = 1)) OR (issue.is_pull = 1 AND issue.repo_id IN (SELECT repo_id FROM watch WHERE user_id = ? AND watch_selection_pull_requests = 1))" id id id id id]
                       (let ((a (every-of [["issue.is_pull = 0"] (in-repos "issue.repo_id" (may-read-in u 2))])) (b (every-of [["issue.is_pull = 1"] (in-repos "issue.repo_id" (may-read-in u 3))]))) (either a b))
                       (cond ((string=? kind "issues") ["issue.is_pull = 0"]) ((string=? kind "pulls") ["issue.is_pull = 1"]) (else #f)) (labels-condition chosen) (state-condition state)]))
         (total (count-by c)) (pages (max 1 (quotient (+ total size -1) size))))
    (if (> at pages) (redirect (string-append "/notifications/subscriptions?page=" (number->string pages)))
      (begin
        (put-issues! rq (issue-objects (apply rows (string-append "SELECT issue.* FROM issue WHERE " (car c) " ORDER BY " (order (if (member sort '("oldest" "recentupdate" "leastupdate" "mostcomment" "leastcomment" "nearduedate" "farduedate")) sort "latest")) " LIMIT ? OFFSET ?") (append (cdr c) [size (* size (- at 1))]))))
        (when (and (null? chosen) (not (string=? select ""))) (put! rq 'Flash (flash 'ErrorMsg (tr "invalid_data" select))))
        (put! rq 'SortType sort 'State state 'IssueType kind 'Labels select 'Status 1 'Title (tr-text "notification.subscriptions") 'Page (pagination total size at 5 (parameters "sort" sort "state" state "issueType" kind)))
        (page rq 200 "user/notification/notification_subscriptions")))))
(def (watching rq)
  (let* ((u (rq-user rq)) (sort (order-asked rq "recentupdate")) (size (size-of "ui.user.REPO_PAGING_NUM" "15")) (at (page-number rq)))
    (let*-values (((q _language set) (filters! rq sort))
                  ((total) (repos-found! rq u [["id IN (SELECT repo_id FROM watch WHERE user_id = ? AND (watch_selection_issues OR watch_selection_pull_requests OR watch_selection_releases))" (id-of u)]] sort q "" set size at (yes? (query rq "topic")))))
      (put! rq 'Status 2 'Title (tr-text "notification.watching") 'Page (pagination total size at 5 (list-params sort q [] set)))
      (page rq 200 "user/notification/notification_subscriptions"))))
