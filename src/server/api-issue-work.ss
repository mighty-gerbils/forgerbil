;;; api-issue-work.ss: the API's addresses for what an issue waits for, the time spent on it, its whole history, and a search over all
;;; repositories (routers/api/v1/repo/{issue_dependency,issue_tracked_time,issue_stopwatch,issue_comment,issue}.go).
(import :std/string/misc :std/text/pregexp
        "../template/value" "settings" "helpers" "db" "model" "web" "issues" (only-in "issue-view" issue-by-id may-track? tracking-on?) (only-in "issue-write" add-comment! stop-watch! now) "issue-work"
        "api" "api-objects" (only-in "api-read" ok listed! row-id id-of the-issue talk in-time known-order words directory-of) (only-in "api-write" nothing refuse writes? writer! issue-answer) (only-in "api-orgs" team-json whole-token!))
(export #t)

(def (is-pull? i) (on? (hash-ref i 'is_pull)))
(def (unit-of i) (if (is-pull? i) 3 2))
(def (home c i) (if (eqv? (hash-ref i 'repo_id) (row-id (call-repo c))) (call-repo c) (repo-by-id (hash-ref i 'repo_id))))
;; what who asks may do where an issue is, never more than the token allows
(def (mode-there c repo) (if (eqv? (row-id repo) (row-id (call-repo c))) (call-mode c) (mode-by c (user-by-id (hash-ref repo 'owner_id)) repo)))
;; the person could, only the token can't: then it is told nothing
(def (reads-without-token? c i) (let* ((r (home c i)) (owner (and r (user-by-id (hash-ref r 'owner_id))))) (and owner (can? (access-mode (call-user c) owner r) r (unit-of i) 1))))
(def (reads-it? c i) (let (r (home c i)) (and r (can? (mode-there c r) r (unit-of i) 1))))
(def (writes-it? c i) (let (r (home c i)) (and r (can? (mode-there c r) r (unit-of i) 2))))

;;; Dependencies

(def (linked sql i) (rows (string-append "SELECT issue.* FROM issue JOIN issue_dependency d ON " sql " = ? ORDER BY issue.created_unix DESC, issue.id DESC") (row-id i)))
;; one that who asks may not read is only said to be there; who may close this issue has to know which it is
(def (hidden-json i repo)
  (let (t "0001-01-01T00:00:00Z")
    (vector "id" 0 "url" (if repo (string-append (repo-api-url repo) (if (is-pull? i) "/pulls/" "/issues/") (number->string (hash-ref i 'index))) "") "html_url" (if repo (issue-url repo i) "") "number" (if repo (hash-ref i 'index) 0) "user" null "original_author" "" "original_author_id" 0 "title" (if repo (text (hash-ref i 'name)) "HIDDEN") "body" ""
      "ref" "" "assets" [] "labels" [] "milestone" null "assignee" null "assignees" null "state" (if (and repo (on? (hash-ref i 'is_closed))) "closed" "open") "is_locked" #f "comments" 0 "created_at" t "updated_at" t "closed_at" null "due_date" null "pull_request" null
      "repository" (if repo (vector "id" (row-id repo) "name" (hash-ref repo 'name) "owner" (hash-ref repo 'owner_name) "full_name" (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name))) null) "pin_order" 0)))
(define-repo-api! "issues/:/dependencies" talk #f
  (lambda (c index)
    (unless (dependencies-on? (call-repo c)) (missing))
    (let* ((i (the-issue c index)) (all (linked "d.dependency_id = issue.id WHERE d.issue_id" i)))
      (ok (map (lambda (b) (cond ((reads-it? c b) (issue-json c b (home c b))) ((and (writes? c i) (not (reads-without-token? c b))) (hidden-json b (home c b))) (else (hidden-json b #f)))) (part-of all c))))))
(define-repo-api! "issues/:/blocks" talk #f
  (lambda (c index)
    (let* ((i (the-issue c index)) (all (filter (cut reads-it? c <>) (part-of (linked "d.issue_id = issue.id WHERE d.dependency_id" i) c)))) ; hidden ones leave a gap, as in Forgejo
      (ok (map (lambda (b) (issue-json c b (home c b))) all)))))
;; the other issue: {"owner", "repo", "index"}
(def (issue-meant c)
  (let* ((given (body c '(("index" number) ("owner" text) ("repo" text)))) (owner (or (given "owner") "")) (name (or (given "repo") "")) (repo (call-repo c)) (here? (and (string=? owner (hash-ref repo 'owner_name)) (string=? name (hash-ref repo 'name)))))
    (unless (or here? (setting-on? "service.ALLOW_CROSS_REPOSITORY_DEPENDENCIES" #t)) (raise (json 400 "CrossRepositoryDependencies not enabled")))
    (let* ((there (if here? repo (let (u (user-by-name owner)) (and u (repo-by-name u name))))) (i (and there (issue-row there (or (given "index") 0)))))
      (unless (and i (reads-it? c i)) (missing)) ; the same whether it isn't there or isn't theirs to see
      i)))
;; target waits for the other: only who writes there may say so, where that can be used and nothing is put away
(def (may-link! c target other)
  (let (r (home c target))
    (unless (and (not (on? (hash-ref r 'is_archived))) (dependencies-on? r) (writes-it? c target) (reads-it? c other)) (missing))))
(def (link! c target other)
  (may-link! c target other)
  (case (in-transaction (lambda () (depend! (call-user c) target other)))
    ((exists) (stop 409 "issue dependency does already exist")) ((circular) (stop 409 "circular dependencies exists (two issues blocking each other)")) ((same) (stop 422 "An issue can't wait for itself.")) (else (void))))
(def (unlink! c target other) (may-link! c target other) (unless (in-transaction (lambda () (undepend! (call-user c) target other))) (missing "issue dependency does not exist")))
(for-each
 (lambda (t)
   (with ([method change] t)
     (define-repo-change! method "issues/:/dependencies" ["issue"] #f (lambda (c index) (let* ((i (the-issue c index)) (other (issue-meant c))) (change c i other) (issue-answer c 201 i))))
     (define-repo-change! method "issues/:/blocks" ["issue"] #f (lambda (c index) (let* ((i (the-issue c index)) (other (issue-meant c))) (change c other i) (issue-answer c 201 i))))))
 [["POST" link!] ["DELETE" unlink!]])

;;; Time

(def (time-json c t with-issue?)
  (let* ((i (issue-by-id (hash-ref t 'issue_id))) (u (user-by-id (hash-ref t 'user_id))))
    (vector "id" (row-id t) "created" (time-of (hash-ref t 'created_unix)) "time" (hash-ref t 'time) "user_id" (hash-ref t 'user_id) "user_name" (if u (hash-ref u 'name) "") "issue_id" (hash-ref t 'issue_id)
      "issue" (if (and i with-issue?) (issue-json c i (repo-by-id (hash-ref i 'repo_id))) null))))
(def (times-found c conditions)
  (let (found (every-of (append [["tracked_time.deleted = FALSE"]] conditions (in-time c "tracked_time.created_unix"))))
    (let-values (((l total) (found-page c "tracked_time JOIN issue ON issue.id = tracked_time.issue_id" (car found) (cdr found) "tracked_time.id"))) (paged! c total #f) (ok (map (cut time-json c <> #t) l)))))
;; whose times: everybody's only for who writes the issues there, others see their own
(def (whose c)
  (let* ((name (string-trim (asked c "user"))) (u (and (not (string=? name "")) (or (user-by-name name) (missing (string-append "user does not exist [uid: 0, name: " name "]"))))) (me (call-user c)))
    (cond ((or (site-admin? c) (can? (call-mode c) (call-repo c) 2 2)) (and u ["tracked_time.user_id = ?" (row-id u)]))
          ((and u (not (eqv? (row-id u) (row-id me)))) (refuse "query by user not allowed; not enough rights")) (else ["tracked_time.user_id = ?" (row-id me)]))))
(def (tracked! c) (unless (tracking-on? (call-repo c)) (stop 400 "time tracking disabled")))
(define-repo-api! "issues/:/times" talk #f
  (lambda (c index)
    (signed! c) (unless (tracking-on? (call-repo c)) (missing "time tracking disabled"))
    (let (i (the-issue c index)) (times-found c [["tracked_time.issue_id = ?" (row-id i)] (whose c)]))))
(define-repo-api! "times" ["repository"] #f
  (lambda (c) (signed! c) (tracked! c) (times-found c [["issue.repo_id = ?" (row-id (call-repo c))] (whose c) (and (not (reads? c 3)) ["issue.is_pull = 0"]) (and (not (reads? c 2)) ["issue.is_pull = 1"])])))
(define-repo-api! "times/:" ["repository"] #f
  (lambda (c name)
    (signed! c) (tracked! c)
    (let (u (or (user-by-name name) (missing)))
      (unless (or (admin? c) (eqv? (row-id u) (row-id (call-user c)))) (refuse "query by user not allowed; not enough rights"))
      (ok (map (cut time-json c <> #t) (rows "SELECT tracked_time.* FROM tracked_time JOIN issue ON issue.id = tracked_time.issue_id WHERE issue.repo_id = ? AND tracked_time.user_id = ? AND tracked_time.deleted = FALSE ORDER BY tracked_time.id" (row-id (call-repo c)) (row-id u)))))))
;; one's own times are told also where one may no longer read: the issue itself then isn't
(def (sees-issue? c id)
  (let* ((i (issue-by-id id)) (r (and i (repo-by-id (hash-ref i 'repo_id))))) (and r (can? (mode-by c (user-by-id (hash-ref r 'owner_id)) r) r (unit-of i) 1))))
(define-api! "GET" "user/times" ["user"]
  (lambda (c)
    (signed! c)
    (let (found (every-of (append [["deleted = FALSE"] ["user_id = ?" (row-id (call-user c))]] (in-time c "created_unix"))))
      (let-values (((l total) (found-page c "tracked_time" (car found) (cdr found) "id"))) (paged! c total #f) (ok (map (lambda (t) (time-json c t (sees-issue? c (hash-ref t 'issue_id)))) l))))))

(def (tracker! c i)
  (tracked! c) (unless (may-track? (call-user c) (call-repo c) i (call-mode c)) (refuse "You may not write down times here.")))
(define-repo-change! "POST" "issues/:/times" ["issue"] #f
  (lambda (c index)
    (let* ((given (body c '(("time" number #t) ("created" time) ("user_name" text)))) (i (the-issue c index)) (name (or (given "user_name") "")) (me (call-user c)) (at (given "created")))
      (tracker! c i)
      (unless (< 0 (given "time") 315360001) (stop 422 "[time]: these are seconds, one at least and ten years at most"))
      (let (u (if (or (string=? name "") (not (admin? c))) me (or (user-by-name name) (stop 422 (string-append "user does not exist [uid: 0, name: " name "]")))))
        (unless (person? u) (stop 422 "Only people have times."))
        (let (id (in-transaction (lambda () (add-time! u (call-repo c) i (given "time") (if (and at (> (car at) 0)) (car at) (now)))))) (ok (time-json c (time-by-id id) #t)))))))
(def (person? u) (eqv? (or (hash-ref u 'type) 0) 0))
(define-repo-change! "DELETE" "issues/:/times" ["issue"] #f
  (lambda (c index) (let (i (the-issue c index)) (tracker! c i) (if (in-transaction (lambda () (forget-times! (call-user c) (call-repo c) i))) (nothing 204) (missing)))))
(define-repo-change! "DELETE" "issues/:/times/:" ["issue"] #f
  (lambda (c index id)
    (let (i (the-issue c index))
      (tracker! c i)
      (let (t (time-by-id (id-of id)))
        (unless (and t (not (on? (hash-ref t 'deleted))) (eqv? (hash-ref t 'issue_id) (row-id i))) (missing))
        (unless (or (site-admin? c) (eqv? (hash-ref t 'user_id) (row-id (call-user c)))) (refuse "This is somebody else's time."))
        (in-transaction (lambda () (delete-time! (call-repo c) i t))) (nothing 204)))))

;;; Stopwatches

(define-api! "GET" "user/stopwatches" ["user"]
  (lambda (c)
    (signed! c)
    (let-values (((l total) (found-page c "stopwatch" "user_id = ?" [(row-id (call-user c))] "created_unix")))
      (paged! c total #f)
      (ok (filter-map (lambda (w)
                        (let* ((i (issue-by-id (hash-ref w 'issue_id))) (r (and i (repo-by-id (hash-ref i 'repo_id)))) (seconds (max 0 (- (now) (hash-ref w 'created_unix)))))
                          (and r (let (seen? (sees-issue? c (row-id i))) ; its title and place aren't theirs any more when they can't read there
                                   (vector "created" (time-of (hash-ref w 'created_unix)) "seconds" seconds "duration" (seconds->text seconds) "issue_index" (hash-ref i 'index) "issue_title" (if seen? (text (hash-ref i 'name)) "") "repo_owner_name" (if seen? (hash-ref r 'owner_name) "") "repo_name" (if seen? (hash-ref r 'name) ""))))))
                      l)))))
(def (define-watch! method name there? change)
  (define-repo-change! method (string-append "issues/:/stopwatch/" name) ["issue"] #f
    (lambda (c index)
      (let (i (the-issue c index))
        (writer! c i) (tracker! c i)
        (in-transaction
         (lambda ()
           (unless (eq? there? (and (stopwatch-of (call-user c) i) #t)) (stop 409 (if there? "cannot stop/cancel a non existent stopwatch" "cannot start a stopwatch again if it already exists")))
           (change (call-user c) (call-repo c) i)))
        (nothing (if (string=? name "delete") 204 201))))))
(define-watch! "POST" "start" #f start-watch!)
(define-watch! "POST" "stop" #t stop-watch!)
(define-watch! "DELETE" "delete" #t cancel-watch!)

;;; Everything that happened to an issue

(def comment-types
  '#("comment" "reopen" "close" "issue_ref" "commit_ref" "comment_ref" "pull_ref" "label" "milestone" "assignees" "change_title" "delete_branch" "start_tracking" "stop_tracking" "add_time_manual" "cancel_tracking" "added_deadline" "modified_deadline" "removed_deadline"
     "add_dependency" "remove_dependency" "code" "review" "lock" "unlock" "change_target_branch" "delete_time_manual" "review_request" "merge_pull" "pull_push" "project" "project_board" "dismiss_review" "change_issue_ref" "pull_scheduled_merge" "pull_cancel_scheduled_merge" "pin" "unpin" "action_aggregator"))
(def (timeline-json c m i)
  (let* ((repo (call-repo c)) (of (cut hash-ref m <>)) (n (lambda (k) (or (of k) 0))) (url (issue-url repo i)) (pull? (is-pull? i)) (type (of 'type)) (content (text (of 'content)))
         (one (lambda (id use) (if (> (n id) 0) (use (n id)) null))) (row-of (lambda (table id) (row (string-append "SELECT * FROM " table " WHERE id = ?") id))) (or-null (lambda (r use) (if r (use r) null)))
         (person (lambda (id) (one id (lambda (id) (or-null (user-by-id id) plain-user))))) (milestone (lambda (id) (one id (lambda (id) (or-null (row-of "milestone" id) milestone-json)))))
         (issue (lambda (id) (or-null (issue-by-id id) (lambda (x) (if (reads-it? c x) (issue-json c x (home c x)) (hidden-json x #f)))))) ; Forgejo shows it to everybody
         (time (one 'time_id (lambda (id) (or-null (row-of "tracked_time" id) (cut time-json c <> #t))))))
    (vector "id" (of 'id) "type" (if (< -1 type (vector-length comment-types)) (vector-ref comment-types type) "unknown") "html_url" (string-append url "#issuecomment-" (number->string (of 'id))) "pull_request_url" (if pull? url "") "issue_url" (if pull? "" url)
      "user" (plain-user (writer (of 'poster_id))) "body" (if (and (memv type '(13 14 26)) (pregexp-match "^\\|[0-9]{1,15}$" content)) (seconds->text (string->number (substring content 1 (string-length content)))) content)
      "created_at" (time-of (of 'created_unix)) "updated_at" (time-of (of 'updated_unix)) "old_project_id" (n 'old_project_id) "project_id" (n 'project_id) "old_milestone" (milestone 'old_milestone_id) "milestone" (milestone 'milestone_id) "tracked_time" time
      "old_title" (text (of 'old_title)) "new_title" (text (of 'new_title)) "old_ref" (text (of 'old_ref)) "new_ref" (text (of 'new_ref)) "ref_issue" (one 'ref_issue_id issue)
      "ref_comment" (one 'ref_comment_id (lambda (id) (or-null (row-of "comment" id) (lambda (x) (let (there (issue-by-id (hash-ref x 'issue_id))) (if (and there (reads-it? c there)) (comment-json x there (home c there)) null))))))
      "ref_action" (let (a (n 'ref_action)) (if (<= 0 a 3) (list-ref '("none" "closes" "reopens" "neutered") a) "none")) "ref_commit_sha" (text (of 'commit_sha)) "review_id" (n 'review_id)
      "label" (one 'label_id (lambda (id) (or-null (row-of "label" id) (cut label-json <> repo)))) "assignee" (person 'assignee_id) "assignee_team" (one 'assignee_team_id (lambda (id) (or-null (row-of "team" id) (cut team-json c <> #f)))) "removed_assignee" (and (on? (of 'removed_assignee)) #t)
      "resolve_doer" (person 'resolve_doer_id) "dependent_issue" (one 'dependent_issue_id issue))))
(define-repo-api! "issues/:/timeline" talk #f
  (lambda (c index)
    (let* ((i (the-issue c index)) (found (every-of (append [["issue_id = ?" (row-id i)]] (in-time c "updated_unix"))))
           (l (part-of (apply rows (string-append "SELECT * FROM comment WHERE " (car found) " ORDER BY created_unix, id") (cdr found)) c))
           ;; remarks on code belong to their review, a pending one to its writer; a line from a repository they can't read isn't told
           (shown (filter (lambda (m)
                            (let (from (or (hash-ref m 'ref_repo_id) 0))
                              (and (not (eqv? (hash-ref m 'type) 21))
                                   (or (not (memv (hash-ref m 'type) '(3 5 6))) (zero? from) (eqv? from (row-id (call-repo c))) (let (r (repo-by-id from)) (and r (can? (mode-there c r) r (if (on? (hash-ref m 'ref_is_pull)) 3 2) 1)))))))
                          l)))
      (paged! c (length shown) #f) (ok (if (null? shown) null (map (cut timeline-json c <> i) shown))))))

;;; Searching everywhere

;; issues and pull requests in what who asks may read, and what their token reaches: unit by unit
(def (readable-issues c)
  (let ((me (call-user c)))
    (let-values (((seen seen-values) (seen-condition c)))
      (def (part pull? unit)
        (let (theirs (cond ((or (not me) (site-admin? c)) ["1 = 1"])
                           ;; what a team gives by units has to give this one, unless something else opens the repository
                           (else (let (id (row-id me))
                                   [(string-append "(repository.is_private = 0 AND repository.owner_id NOT IN (SELECT id FROM user WHERE visibility = 2)) OR repository.owner_id = ? OR repository.id IN (SELECT repo_id FROM collaboration WHERE user_id = ? AND mode > 0)"
                                                   " OR repository.id IN (SELECT team_repo.repo_id FROM team_repo JOIN team_user ON team_user.team_id = team_repo.team_id JOIN team ON team.id = team_repo.team_id WHERE team_user.uid = ? AND (team.authorize >= 3 OR team.id IN (SELECT team_id FROM team_unit WHERE type = ? AND access_mode > 0)))")
                                    id id id unit]))))
          (cons (string-append "issue.is_pull = " (if pull? "1" "0") " AND issue.repo_id IN (SELECT repository.id FROM repository WHERE (" seen ") AND repository.id IN (SELECT repo_id FROM repo_unit WHERE type = ?) AND (" (car theirs) "))") (append seen-values [unit] (cdr theirs)))))
      (let ((a (part #f 2)) (b (part #t 3))) (cons (string-append "(" (car a) ") OR (" (car b) ")") (append (cdr a) (cdr b)))))))
(define-api-before! "GET" "repos/issues/search" ["issue"]
  (lambda (c)
    (let* ((state (asked c "state")) (type (asked c "type")) (q (string-trim (asked c "q"))) (names (lambda (k) (let (s (string-trim (asked c k))) (if (string=? s "") [] (string-split s #\,))))) (me (call-user c)) (owner-name (asked c "owner")) (team-name (asked c "team"))
           (owner (and (not (string=? owner-name "")) (let (u (user-by-name owner-name)) (if (and u (sees-user? c u)) u (stop 400 (string-append "user does not exist [uid: 0, name: " owner-name "]"))))))
           (team (and (not (string=? team-name "")) (begin (unless owner (stop 400 "Owner organisation is required for filtering on team")) (or (and me (row "SELECT * FROM team WHERE org_id = ? AND lower_name = ? AND (? = 1 OR org_id IN (SELECT org_id FROM org_user WHERE uid = ?))" (row-id owner) (string-downcase team-name) (if (site-admin? c) 1 0) (row-id me))) (stop 400 "team does not exist")))))
           (mine (lambda (k column) (and me (asked? c k #f) [column (row-id me)]))) (labels (names "labels")) (miles (names "milestones")) (first (asked-number c "priority_repo_id"))
           (review (lambda (types) (string-append "issue.id IN (SELECT issue_id FROM review WHERE reviewer_id = ? AND type IN (" types ") AND id IN (SELECT max(id) FROM review GROUP BY issue_id, reviewer_id))")))
           (found (every-of (append [(readable-issues c) (cond ((string=? state "closed") ["issue.is_closed = 1"]) ((string=? state "all") #f) (else ["issue.is_closed = 0"])) (cond ((string=? type "pulls") ["issue.is_pull = 1"]) ((string=? type "issues") ["issue.is_pull = 0"]) (else #f))
                                     (and owner ["issue.repo_id IN (SELECT id FROM repository WHERE owner_id = ?)" (row-id owner)]) (and team ["issue.repo_id IN (SELECT repo_id FROM team_repo WHERE team_id = ?)" (row-id team)]) (and (not (string=? q "")) (words-condition (tokens q)))
                                     (and (pair? labels) (cons (string-append "issue.id IN (SELECT issue_id FROM issue_label JOIN label ON label.id = issue_label.label_id WHERE label.name IN " (places labels) ")") labels))
                                     (and (pair? miles) (cons (string-append "issue.milestone_id IN (SELECT id FROM milestone WHERE name IN " (places miles) ")") miles))
                                     (mine "created" "issue.poster_id = ?") (mine "assigned" "issue.id IN (SELECT issue_id FROM issue_assignees WHERE assignee_id = ?)") (mine "mentioned" "issue.id IN (SELECT issue_id FROM issue_user WHERE is_mentioned = 1 AND uid = ?)")
                                     (mine "review_requested" (review "4")) (mine "reviewed" (review "1, 2, 3"))]
                                    (in-time c "issue.updated_unix"))))
           (by (known-order (string-downcase (asked c "sort")))) (by (if (> first 0) (string-append "CASE WHEN issue.repo_id = " (number->string first) " THEN 0 ELSE 1 END, " by) by)))
      (let-values (((l total) (found-page c "issue" (car found) (cdr found) by))) (listed! c (map (lambda (i) (issue-json c i (repo-by-id (hash-ref i 'repo_id)))) l) total)))))
