;;; issue-write.ss: what changes an issue or pull request in the database, with what follows from it: a comment that
;;; tells of it, references, counts, notifications and the feed (models/issues, services/issue, services/feed,
;;; services/uinotification). Whoever calls these has checked that the user may, and is in a transaction.
(import (only-in "projects" project-of-issue into-project!) :std/string/misc "../text/patterns"
        "../template/value" "settings" "helpers" "db" "files" "events" "model" "markup" "issues" "issue-view" "reports")
(export #t)

;; when a change is made: now, or the time somebody gave with it by the API (updated_at), for the issue and what is written into its history
(def acting-at (make-parameter #f))
(def (now) (or (acting-at) (current-seconds)))
(def (id-of r) (hash-ref r 'id))
(def (pull? i) (on? (hash-ref i 'is_pull)))
(def (closed? i) (on? (hash-ref i 'is_closed)))
;; characters in the text of an issue or a comment, four times what GitHub takes; Forgejo has no limit
(def most-written 262144)
(def (too-long? s) (and (string? s) (> (string-length s) most-written)))
;; the first so many different ones of a list
(def (different l most)
  (let (seen (make-hash-table))
    (let loop ((l l) (out []))
      (cond ((or (null? l) (>= (hash-length seen) most)) (reverse out)) ((hash-get seen (car l)) (loop (cdr l) out)) (else (hash-put! seen (car l) #t) (loop (cdr l) (cons (car l) out)))))))

;; (insert! "table" 'column value …) => the new row's id
(def (insert! table . fields)
  (let loop ((l fields) (names []) (values []))
    (if (pair? l) (loop (cddr l) (cons (symbol->string (car l)) names) (cons (cadr l) values))
      (begin
        (apply run! (string-append "INSERT INTO " table " (\"" (joined (reverse names) "\", \"") "\") VALUES (" (joined (map (lambda (_) "?") names) ", ") ")") (reverse values))
        (last-id)))))
(def (blocked? u . by)                      ; has one of these users blocked u
  (and (apply value (string-append "SELECT id FROM forgejo_blocked_user WHERE block_id = ? AND user_id IN (" (joined (map (lambda (_) "?") by) ", ") ") LIMIT 1") (id-of u) by) #t))
(def (blocked-here? u repo i) (blocked? u (hash-ref i 'poster_id) (hash-ref repo 'owner_id)))
(def (may-write? u repo pull?) (can? (mode-of u (id-of repo)) repo (if pull? 3 2) 2))

;;; Comments

(def comment-columns
  '((original_author . "") (original_author_id . 0) (label_id . 0) (old_project_id . 0) (project_id . 0) (old_milestone_id . 0) (milestone_id . 0) (time_id . 0) (assignee_id . 0) (removed_assignee . 0) (assignee_team_id . 0)
    (resolve_doer_id . 0) (old_title . "") (new_title . "") (old_ref . "") (new_ref . "") (dependent_issue_id . 0) (commit_id . 0) (line . 0) (extra_lines_count . 0) (tree_path . "") (content . "") (content_version . 0) (patch . "")
    (commit_sha . "") (review_id . 0) (invalidated . 0) (ref_repo_id . 0) (ref_issue_id . 0) (ref_comment_id . 0) (ref_action . 0) (ref_is_pull . 0)))
(def (add-comment! u repo i type . fields)  ; => its id
  (let* ((given (let loop ((l fields)) (if (null? l) [] (cons (cons (car l) (cadr l)) (loop (cddr l)))))) (of (lambda (k) (cdr (or (assq k given) (assq k comment-columns))))) (at (now)) (issue (id-of i))
         (id (apply insert! "comment" 'type type 'poster_id (id-of u) 'issue_id issue 'created_unix at 'updated_unix at (append-map* (lambda (c) [(car c) (of (car c))]) comment-columns)))
         (pending? (and (> (of 'review_id) 0) (eqv? 0 (value "SELECT type FROM review WHERE id = ?" (of 'review_id))))))
    (when (memv type '(0 21)) (unless pending? (count-comments! issue))) ; a review (22) is counted with the next comment, like Forgejo does
    (unless (and pending? (eqv? type 21)) (touch! issue))
    (when (memv type '(0 21)) (add-references! u repo i id [(of 'content)] #f))
    id))
(def (touch! issue) (run! "UPDATE issue SET updated_unix = ? WHERE id = ?" (now) issue))
(def (count-comments! issue) (run! "UPDATE issue SET num_comments = (SELECT count(*) FROM comment WHERE issue_id = ? AND type IN (0, 22)) WHERE id = ?" issue issue))
(def (count-label! id)
  (run! "UPDATE label SET num_issues = (SELECT count(*) FROM issue_label WHERE label_id = label.id), num_closed_issues = (SELECT count(*) FROM issue_label JOIN issue ON issue_label.issue_id = issue.id WHERE issue_label.label_id = label.id AND issue.is_closed = 1), updated_unix = ? WHERE id = ?" (current-seconds) id))
(def (count-milestone! id)
  (when (and id (> id 0))
    (run! "UPDATE milestone SET num_issues = (SELECT count(*) FROM issue WHERE milestone_id = milestone.id), num_closed_issues = (SELECT count(*) FROM issue WHERE milestone_id = milestone.id AND is_closed = 1), updated_unix = CASE WHEN ? = 1 AND updated_unix > ? THEN updated_unix ELSE ? END WHERE id = ?" (if (acting-at) 1 0) (now) (now) id)
    (run! "UPDATE milestone SET completeness = 100 * num_closed_issues / (CASE WHEN num_issues > 0 THEN num_issues ELSE 1 END) WHERE id = ?" id)))

;;; References: #12 in a text puts a line into issue 12 (models/issues/issue_xref.go). Actions: 0 none, 1 closes, 2 reopens, 3 no longer there.

;; texts: the title is plain, the rest Markdown; comment: 0 for the issue itself. In a transaction everybody waits for this, so the texts are read before
;; it (`reading` in markup), and two thousand issues in one text are enough
(def (add-references! u repo i comment texts again?)
  (let* ((found (different (append-map* references-in texts) 2000)) (from (id-of i))
         (wanted (foldl (lambda (r out)
                          (let* ((there (if (car r) (let (names (string-split (car r) #\/)) (let (owner (user-by-name (car names))) (and owner (repo-by-name owner (cadr names))))) repo)) (target (and there (issue-row there (cadr r)))))
                            (if (or (not target) (eqv? (id-of target) from)) out
                              (let* ((same? (eqv? (id-of there) (id-of repo))) (asked (caddr r)) (action (if (or (pull? target) (not (pull? i))) 0 asked)))
                                (if (and (or (not same?) (> asked 0)) (not (may-read? u there (pull? target)))) out
                                  (let (action (if (and (> asked 0) (not (eqv? (id-of u) (hash-ref target 'poster_id))) (not (may-write? u there (pull? target))) (or (not same?) (> comment 0))) 0 action))
                                    (cond ((assoc (id-of target) out) => (lambda (p) (when (> action 0) (set-car! (cddr p) action)) out)) (else (append out [[(id-of target) there action target]])))))))))
                        [] (filter (lambda (r) (<= (cadr r) 1000000000000)) found)))
         (old (if again? (rows "SELECT id, issue_id, ref_action FROM comment WHERE ref_action IN (0, 1, 2) AND type IN (3, 5, 6) AND ref_issue_id = ? AND ref_comment_id = ?" from comment) []))
         (kept (filter (lambda (c) (ormap (lambda (w) (and (eqv? (car w) (hash-ref c 'issue_id)) (eqv? (caddr w) (hash-ref c 'ref_action)))) wanted)) old)))
    (for-each (lambda (c) (unless (memq c kept) (run! "UPDATE comment SET ref_action = 3, updated_unix = ? WHERE id = ?" (now) (id-of c)))) old)
    (for-each (lambda (w)
                (unless (ormap (lambda (c) (and (eqv? (car w) (hash-ref c 'issue_id)) (eqv? (caddr w) (hash-ref c 'ref_action)))) kept)
                  (add-comment! u (cadr w) (cadddr w) (cond ((> comment 0) 5) ((pull? i) 6) (else 3)) 'ref_repo_id (id-of repo) 'ref_issue_id from 'ref_comment_id comment 'ref_action (caddr w) 'ref_is_pull (if (pull? i) 1 0))))
              wanted)))
(def (issue-texts i) [(cons 'plain (text (hash-ref i 'name))) (text (hash-ref i 'content))])

;; the users a text names who may read it, but not who wrote it; an organisation's teams aren't ported
(def (note-mentions! u repo i s)
  (let (found (filter-map (lambda (name) (let (m (user-by-name name)) (and m (eqv? (hash-ref m 'type) 0) (not (eqv? (id-of m) (id-of u))) (may-read? m repo (pull? i)) m))) (different (map string-downcase (mentions-in s)) 1000)))
    (for-each (lambda (m)
                (if (value "SELECT id FROM issue_user WHERE uid = ? AND issue_id = ?" (id-of m) (id-of i)) (run! "UPDATE issue_user SET is_mentioned = 1 WHERE uid = ? AND issue_id = ?" (id-of m) (id-of i))
                  (insert! "issue_user" 'uid (id-of m) 'issue_id (id-of i) 'is_read 0 'is_mentioned 1)))
              found)
    (map id-of found)))

;;; Who hears of it

(def (watchers repo pull?) (map (cut hash-ref <> 'user_id) (rows (string-append "SELECT user_id FROM watch WHERE repo_id = ? AND " (if pull? "watch_selection_pull_requests" "watch_selection_issues") " = 1") (id-of repo))))
(def (who-blocked u) (map (cut hash-ref <> 'user_id) (rows "SELECT user_id FROM forgejo_blocked_user WHERE block_id = ?" (id-of u))))

;; a notification for one user, or (receiver #f) for all who follow the issue
(def (notify! u repo i comment (receiver #f))
  (let* ((issue (id-of i)) (ids (lambda (sql) (map (cut hash-ref <> 'id) (rows sql issue))))
         (to (if receiver [receiver]
               (let ((no (append [(id-of u)] (ids "SELECT user_id AS id FROM issue_watch WHERE issue_id = ? AND is_watching = 0") (who-blocked u))))
                 (filter (lambda (id) (not (memv id no)))
                         (unique (append (ids "SELECT user_id AS id FROM issue_watch WHERE issue_id = ? AND is_watching = 1") (if (and (pull? i) (work-in-progress (text (hash-ref i 'name)))) [] (watchers repo (pull? i)))
                                         (ids "SELECT DISTINCT c.poster_id AS id FROM comment c JOIN user ON user.id = c.poster_id JOIN review ON review.reviewer_id = user.id WHERE c.issue_id = ? AND c.type IN (0, 21, 22) AND review.type <> 0 AND user.is_active = 1 AND user.prohibit_login = 0")
                                         [(hash-ref i 'poster_id)])))))))
    (for-each
     (lambda (id)
       (let (to (user-by-id id))
         (when (and to (may-read? to repo (pull? i)))
           (let (old (row "SELECT id, status FROM notification WHERE user_id = ? AND issue_id = ?" id issue))
             (cond
              ((not old) (insert! "notification" 'user_id id 'repo_id (id-of repo) 'status 1 'source (if (pull? i) 2 1) 'issue_id issue 'comment_id comment 'created_unix (current-seconds) 'updated_unix (current-seconds)))
              ((eqv? (hash-ref old 'status) 2) (run! "UPDATE notification SET status = 1, comment_id = ?, updated_unix = ? WHERE id = ?" comment (current-seconds) (id-of old)))
              (else (run! "UPDATE notification SET updated_unix = ? WHERE id = ?" (current-seconds) (id-of old))))))))
     to)))

(def (everyone-watching repo) (map (cut hash-ref <> 'user_id) (rows "SELECT user_id FROM watch WHERE repo_id = ? AND (watch_selection_issues OR watch_selection_pull_requests OR watch_selection_releases)" (id-of repo)))) ; who once said no is still in the table
;; an entry of the dashboard, for who did it and who watches. kind: a number of Forgejo's ActionType; pull?: 'code for a push, 'release for a release
(def (feed! u repo pull? kind content comment (ref ""))
  (let* ((me (id-of u)) (owner (user-by-id (hash-ref repo 'owner_id))) (away (who-blocked u)) (at (current-seconds))
         (add (lambda (id) (insert! "action" 'user_id id 'op_type kind 'act_user_id me 'repo_id (id-of repo) 'comment_id comment 'ref_name ref 'is_private (if (on? (hash-ref repo 'is_private)) 1 0) 'content content 'created_unix at))))
    (add me)
    (when (and owner (eqv? (hash-ref owner 'type) 1) (not (eqv? me (id-of owner)))) (add (id-of owner)))
    (for-each (lambda (id) (let (w (and (not (eqv? id me)) (not (memv id away)) (user-by-id id))) (when (and w (if (memv pull? '(code release)) (can? (mode-of w (id-of repo)) repo 1 1) (may-read? w repo pull?))) (add id)))) (case pull? ((code) (everyone-watching repo)) ((release) (map (cut hash-ref <> 'user_id) (rows "SELECT user_id FROM watch WHERE repo_id = ? AND watch_selection_releases = 1" (id-of repo)))) (else (watchers repo pull?))))))
(def (feed-text i s) (go-json [(number->string (hash-ref i 'index)) s]))
(def (abridged s)
  (let (line (let (n (string-index s #\newline)) (if n (substring s 0 n) s)))
    (if (string-prefix? "```" line) ""
      (let (cut (cut-at line 200))
        (if (string=? cut line) line
          (let (last (string-rindex cut #\space)) (if (and last (< (- (bytes-in cut) (bytes-in (substring cut 0 last))) 15)) (string-append (substring cut 0 last) "…") cut)))))))
(def (bytes-in s) (u8vector-length (string->utf8 s)))
(def (cut-at s most)                        ; no more than so many bytes, the last character being … when it was longer
  (if (<= (bytes-in s) most) s
    (let loop ((i 0) (size 0)) (let (size (+ size (bytes-in (string (string-ref s i))))) (if (> size (- most 3)) (string-append (substring s 0 i) "…") (loop (+ i 1) size))))))

;;; What can be done to an issue. u is who does it.

(def (new-issue! u repo title content milestone labels assignees ref (pull? #f) (deadline 0) files: (files [])) ; => its row. files: names of uploads
  (let* ((id (id-of repo)) (index (begin (run! "INSERT INTO issue_index (group_id, max_index) VALUES (?, (SELECT coalesce(max(\"index\"), 0) FROM issue WHERE repo_id = ?) + 1) ON CONFLICT (group_id) DO UPDATE SET max_index = max(issue_index.max_index + 1, excluded.max_index)" id id)
                                         (value "SELECT max_index FROM issue_index WHERE group_id = ?" id)))
         (milestone (if (and (> milestone 0) (value "SELECT id FROM milestone WHERE id = ? AND repo_id = ?" milestone id)) milestone 0)) (at (now))
         (issue (insert! "issue" 'repo_id id 'index index 'poster_id (id-of u) 'original_author "" 'original_author_id 0 'name (cut-at (string-trim title) 255) 'content content 'content_version 0 'milestone_id milestone 'priority 0 'is_closed 0
                         'is_pull (if pull? 1 0) 'num_comments 0 'ref ref 'pin_order 0 'deadline_unix deadline 'created (inexact->exact (floor (* 1e9 (time->seconds (current-time))))) 'created_unix at 'updated_unix at 'closed_unix 0 'is_locked 0))
         (i (issue-by-id issue)))
    (take-files! (id-of u) id issue 0 files)
    (when (> milestone 0) (count-milestone! milestone) (add-comment! u repo i 8 'milestone_id milestone))
    (for-each (lambda (l) (attach-label! u repo i l)) (filter-map (lambda (l) (label-here repo l)) (unique labels)))
    (for-each (lambda (uid) (insert! "issue_user" 'uid uid 'issue_id issue 'is_read 0 'is_mentioned 0)) (unique (append (map (cut field <> 'ID []) (repo-assignees repo #f)) [(id-of u)])))
    (add-references! u repo i 0 (issue-texts i) #f)
    (for-each (lambda (a) (switch-assignee! u repo i a) (unless pull? (tell! u repo 'issue i "assigned"))) (unique assignees))
    i))
;; Forgejo tells of who is assigned one by one, before the rest, for an issue, and last for a pull request
(def (announce-issue! u repo i)
  (let ((named (note-mentions! u repo i (text (hash-ref i 'content)))) (assigned (lambda () (for-each (lambda (_) (tell! u repo 'issue i "assigned")) (rows "SELECT id FROM issue_assignees WHERE issue_id = ?" (id-of i))))))
    (tell! u repo 'issue i "opened")
    (when (value "SELECT id FROM issue_label WHERE issue_id = ? LIMIT 1" (id-of i)) (tell! u repo 'issue i "label_updated"))
    (when (> (or (hash-ref i 'milestone_id) 0) 0) (tell! u repo 'issue i "milestoned"))
    (when (pull? i) (assigned))
    (feed! u repo (pull? i) (if (pull? i) 7 6) (feed-text i (text (hash-ref i 'name))) 0)
    (notify! u repo i 0) (for-each (lambda (id) (notify! u repo i 0 id)) named) (post! u repo i 'new 0 named)))

(def (comment! u repo i content files: (files [])) ; => its id
  (let* ((id (let (id (add-comment! u repo i 0 'content content)) (take-files! (id-of u) (id-of repo) (id-of i) id files) id)) (named (note-mentions! u repo i content)))
    (feed! u repo (pull? i) (if (pull? i) 23 10) (feed-text i (abridged content)) id)
    (notify! u repo i id) (for-each (lambda (to) (notify! u repo i id to)) named)
    (tell! u repo 'comment i (comment-row id) "created") (post! u repo i 'comment id named)
    id))
(def (comment-row id) (row "SELECT * FROM comment WHERE id = ?" id))

(def (open-dependencies? repo i)
  (and (setting-on? "service.ENABLE_ISSUE_DEPENDENCIES" #t) (config-on? (unit-config repo 2) 'EnableDependencies #t)
       (value "SELECT issue.id FROM issue_dependency d JOIN issue ON issue.id = d.dependency_id WHERE d.issue_id = ? AND issue.is_closed = 0 LIMIT 1" (id-of i)) #t))
;; => #t, or why not: 'same, 'blocked or 'dependencies
;; commit: what closed it, if a commit did
(def (set-closed! u repo i close? (commit "") (from #f)) ; from: the repository of that commit
  (let ((id (id-of i)) (closed? (on? (value "SELECT is_closed FROM issue WHERE id = ?" (id-of i)))))
    (cond
     ((eq? closed? close?) 'same) ((blocked-here? u repo i) 'blocked)
     ((and close? (open-dependencies? repo i)) (stop-watch! u repo i) 'dependencies)
     (else
      (run! "UPDATE issue SET is_closed = ?, closed_unix = ? WHERE id = ?" (if close? 1 0) (if close? (now) 0) id)
      (count-labels! id) (count-milestone! (hash-ref i 'milestone_id))
      (let (comment (add-comment! u repo i (if close? 2 1)))
        (when close? (stop-watch! u repo i) (when (pull? i) (drop-plan! u repo i (value "SELECT id FROM pull_request WHERE issue_id = ?" id)))) ; or it would be merged as soon as it is open again
        (feed! u repo (pull? i) (if (pull? i) (if close? 14 15) (if close? 12 13)) (feed-text i "") comment)
        (notify! u repo i comment))
      (tell! u repo 'issue i (if close? "closed" "reopened") commit: commit) (post! u repo i (if close? 'close 'reopen) commit: commit in: from)
      #t))))
;; a merge that was planned isn't any more
(def (drop-plan! u repo i pull-id)
  (when (value "SELECT id FROM pull_auto_merge WHERE pull_id = ?" pull-id) (run! "DELETE FROM pull_auto_merge WHERE pull_id = ?" pull-id) (add-comment! u repo i 35)))
(def (count-labels! issue) (for-each (lambda (r) (count-label! (hash-ref r 'label_id))) (rows "SELECT label_id FROM issue_label WHERE issue_id = ?" issue)))
(def (stop-watch! u repo i)
  (let (w (row "SELECT * FROM stopwatch WHERE user_id = ? AND issue_id = ?" (id-of u) (id-of i)))
    (when w
      (let* ((seconds (- (current-seconds) (hash-ref w 'created_unix))) (time (insert! "tracked_time" 'issue_id (id-of i) 'user_id (id-of u) 'created_unix (current-seconds) 'time seconds 'deleted 0)))
        (add-comment! u repo i 13 'content (seconds->text seconds) 'time_id time)
        (run! "DELETE FROM stopwatch WHERE id = ?" (id-of w))))))

(def draft-no-more (make-parameter void))   ; (repo i): code-owners.ss
(def (rename! u repo i title)
  (let ((title (cut-at title 255)) (old (text (hash-ref i 'name))))
    (keep-copy! of-issue (id-of i))
    (run! "UPDATE issue SET name = ? WHERE id = ?" title (id-of i))
    (add-comment! u repo i 10 'old_title old 'new_title title)
    (let (i (issue-by-id (id-of i)))
      (add-references! u repo i 0 (issue-texts i) #t)
      (when (and (pull? i) (work-in-progress old) (not (work-in-progress title))) (notify! u repo i 0) (post! u repo i 'ready))
      (tell! u repo 'issue i "edited" from: (cons "title" old))
      (when (and (pull? i) (work-in-progress old) (not (work-in-progress title))) ((draft-no-more) repo i))
      i)))

;; the versions of a text that people can look at: the first, the last, and at most 18 others
(def (keep-version! poster issue comment at content first?) (insert! "issue_content_history" 'poster_id poster 'issue_id issue 'comment_id comment 'edited_unix at 'content_text content 'is_first_created (if first? 1 0) 'is_deleted 0)
  (let loop ((l (rows "SELECT id, edited_unix FROM issue_content_history WHERE issue_id = ? AND comment_id = ? ORDER BY edited_unix, id" issue comment)))
    (when (> (length l) 20)
      (let find ((before (car l)) (rest (cdr l)) (best #f) (gap #f))
        (if (pair? (cdr rest)) (let (g (- (hash-ref (car rest) 'edited_unix) (hash-ref before 'edited_unix))) (if (or (not gap) (< g gap)) (find (car rest) (cdr rest) (car rest) g) (find (car rest) (cdr rest) best gap)))
          (begin (run! "DELETE FROM issue_content_history WHERE id = ?" (id-of best)) (loop (filter (lambda (r) (not (eq? r best))) l))))))))
(def (versions? issue comment) (value "SELECT id FROM issue_content_history WHERE issue_id = ? AND comment_id = ? LIMIT 1" issue comment))

(def (rewrite! u repo i content version)    ; => the issue as it is now, or #f: someone else changed it in the meantime
  (and (eqv? version (value "SELECT content_version FROM issue WHERE id = ?" (id-of i)))
       (let (id (id-of i))
         (keep-copy! of-issue id)
         (unless (versions? id 0) (keep-version! (hash-ref i 'poster_id) id 0 (hash-ref i 'created_unix) (text (hash-ref i 'content)) #t))
         (run! "UPDATE issue SET content = ?, content_version = ?, updated_unix = ? WHERE id = ?" content (+ version 1) (now) id)
         (keep-version! (id-of u) id 0 (now) content #f)
         (let ((old (text (hash-ref i 'content))) (i (issue-by-id id))) (add-references! u repo i 0 (issue-texts i) #t) (tell! u repo 'issue i "edited" from: (cons "body" old)) i))))
(def (pending-comment? c) (and (> (or (hash-ref c 'review_id) 0) 0) (eqv? 0 (value "SELECT type FROM review WHERE id = ?" (hash-ref c 'review_id)))))
(def (rewrite-comment! u repo i c content version)
  (and (eqv? version (hash-ref c 'content_version))
       (let* ((id (id-of c)) (issue (id-of i)) (kept? (and (not (string=? content (text (hash-ref c 'content)))) (not (pending-comment? c)))))
         (keep-copy! of-comment id)
         (when (and kept? (not (versions? issue id))) (keep-version! (hash-ref c 'poster_id) issue id (hash-ref c 'created_unix) (text (hash-ref c 'content)) #t))
         (run! "UPDATE comment SET content = ?, content_version = ?, updated_unix = ? WHERE id = ?" content (+ version 1) (now) id)
         (when (memv (hash-ref c 'type) '(0 21)) (add-references! u repo i id [content] #t))
         (when kept? (keep-version! (id-of u) issue id (now) content #f))
         (let (new (comment-row id)) (unless (pending-comment? c) (tell! u repo 'comment i new "edited" (text (hash-ref c 'content)))) new))))
(def (delete-comment! u repo c (told? #t))
  (let ((id (id-of c)) (review (or (hash-ref c 'review_id) 0)) (pending? (pending-comment? c)))
    (when (and told? (not pending?)) (tell! u repo 'comment (issue-by-id (hash-ref c 'issue_id)) c "deleted"))
    (keep-copy! of-comment id)
    (run! "DELETE FROM comment WHERE id = ?" id) (drop-files! (rows "SELECT * FROM attachment WHERE comment_id = ?" id)) (run! "DELETE FROM issue_content_history WHERE comment_id = ?" id)
    (when (memv (hash-ref c 'type) '(0 22)) (count-comments! (hash-ref c 'issue_id)))
    (run! "DELETE FROM action WHERE comment_id = ?" id)
    (run! "UPDATE comment SET ref_action = 3 WHERE ref_action IN (0, 1, 2) AND type IN (3, 5, 6) AND ref_issue_id = ? AND ref_comment_id = ?" (hash-ref c 'issue_id) id)
    (run! "DELETE FROM reaction WHERE comment_id = ?" id)
    (when (and pending? (not (value "SELECT id FROM comment WHERE review_id = ? LIMIT 1" review))) (run! "DELETE FROM review WHERE id = ?" review))))

;; attach-label! and detach-label! don't tell of it: whoever is done with an issue's labels does, once; which came and went is noted in the issue's row (action-events.ss)
(def (tell-labels! u repo i) (tell! u repo 'issue i "label_updated"))
;; labels: one of this repository or of the organisation that owns it
(def (label-here repo id) (row "SELECT * FROM label WHERE id = ? AND (repo_id = ? OR (org_id <> 0 AND org_id = ?))" id (id-of repo) (hash-ref repo 'owner_id)))
(def (scope-of-label l) (and (on? (hash-ref l 'exclusive)) (let (m (rx-find "^(.+)/[^/]+$" (text (hash-ref l 'name)))) (and m (cadr m)))))
(def (labelled? i l) (and (value "SELECT id FROM issue_label WHERE issue_id = ? AND label_id = ?" (id-of i) (id-of l)) #t))
(def (attach-label! u repo i l)
  (unless (labelled? i l)
    (let (scope (scope-of-label l))
      (when scope (for-each (lambda (o) (when (equal? (scope-of-label o) scope) (detach-label! u repo i o))) (rows "SELECT label.* FROM label JOIN issue_label il ON il.label_id = label.id WHERE il.issue_id = ?" (id-of i)))))
    (insert! "issue_label" 'issue_id (id-of i) 'label_id (id-of l)) (add-comment! u repo i 7 'label_id (id-of l) 'content "1") (count-label! (id-of l)) (hash-update! i 'labels-came (cut cons l <>) [])))
(def (detach-label! u repo i l)
  (when (labelled? i l) (run! "DELETE FROM issue_label WHERE issue_id = ? AND label_id = ?" (id-of i) (id-of l)) (add-comment! u repo i 7 'label_id (id-of l)) (count-label! (id-of l)) (hash-update! i 'labels-went (cut cons l <>) [])))

(def (set-milestone! u repo i id)
  (let (old (or (hash-ref i 'milestone_id) 0))
    (unless (eqv? old id)
      (run! "UPDATE issue SET milestone_id = ? WHERE id = ?" id (id-of i)) (count-milestone! old) (count-milestone! id)
      (add-comment! u repo i 8 'old_milestone_id old 'milestone_id id) (tell! u repo 'issue i (if (> id 0) "milestoned" "demilestoned")))))
(def (set-project! u repo i p)               ; p: a project's row, or #f: into none. Whoever asks has asked why-not-into
  (let* ((was (project-of-issue (id-of i))) (old (if was (id-of was) 0)) (new (if p (id-of p) 0)))
    (unless (eqv? old new) (into-project! (id-of i) p) (add-comment! u repo i 30 'old_project_id old 'project_id new))))
(def (assignable? repo id) (let (u (user-by-id id)) (and u (eqv? (hash-ref u 'type) 0) (let (mode (mode-of u (id-of repo))) (or (some-unit? mode 2) (can? mode repo 3 1))) #t)))
(def (toggle-assignee! u repo i id) (tell! u repo 'issue i (if (switch-assignee! u repo i id) "assigned" "unassigned")))
(def (switch-assignee! u repo i id)         ; => are they now
  (let* ((had? (value "SELECT id FROM issue_assignees WHERE issue_id = ? AND assignee_id = ?" (id-of i) id)))
    (if had? (run! "DELETE FROM issue_assignees WHERE issue_id = ? AND assignee_id = ?" (id-of i) id) (insert! "issue_assignees" 'assignee_id id 'issue_id (id-of i)))
    (let (comment (add-comment! u repo i 9 'assignee_id id 'removed_assignee (if had? 1 0)))
      (unless (or had? (eqv? id (id-of u))) (notify! u repo i comment id) (post! u repo i 'assigned comment [id])))
    (not had?)))
(def (set-deadline! u repo i at)            ; 0: none
  (let (old (or (hash-ref i 'deadline_unix) 0))
    (unless (eqv? old at)
      (run! "UPDATE issue SET deadline_unix = ? WHERE id = ?" at (id-of i))
      (let-values (((kind content) (cond ((zero? at) (values 18 (date-text old))) ((zero? old) (values 16 (date-text at))) (else (values 17 (string-append (date-text at) "|" (date-text old)))))))
        (add-comment! u repo i kind 'content content)))))
;; the branch or tag an issue is about
(def (set-ref! u repo i ref)
  (let ((old (text (hash-ref i 'ref))) (short (lambda (s) (if (string-prefix? "refs/heads/" s) (substring s 11 (string-length s)) s))))
    (run! "UPDATE issue SET ref = ? WHERE id = ?" ref (id-of i)) (add-comment! u repo i 33 'old_ref (short old) 'new_ref (short ref))))
(def (set-locked! u repo i lock? reason) (run! "UPDATE issue SET is_locked = ? WHERE id = ?" (if lock? 1 0) (id-of i)) (add-comment! u repo i (if lock? 23 24) 'content reason))
(def (watch! u i on?*)
  (if (value "SELECT id FROM issue_watch WHERE user_id = ? AND issue_id = ?" (id-of u) (id-of i)) (run! "UPDATE issue_watch SET is_watching = ?, updated_unix = ? WHERE user_id = ? AND issue_id = ?" (if on?* 1 0) (current-seconds) (id-of u) (id-of i))
    (insert! "issue_watch" 'user_id (id-of u) 'issue_id (id-of i) 'is_watching (if on?* 1 0) 'created_unix (current-seconds) 'updated_unix (current-seconds))))

(def (pins i) (or (value "SELECT max(pin_order) FROM issue WHERE repo_id = ? AND is_pull = ?" (hash-ref i 'repo_id) (hash-ref i 'is_pull)) 0))
(def (pinned i) (or (hash-ref i 'pin_order) 0))
(def (after-pin! i how at) (run! (string-append "UPDATE issue SET pin_order = pin_order " how " WHERE repo_id = ? AND is_pull = ? AND pin_order " (if (string=? how "- 1") ">" ">=") " ?") (hash-ref i 'repo_id) (hash-ref i 'is_pull) at))
(def (pin! u repo i)                        ; => #f when there are as many as there may be
  (let (last (pins i)) (and (< last (or (string->number (setting "repository.issue.MAX_PINNED" "3")) 3)) (begin (run! "UPDATE issue SET pin_order = ? WHERE id = ?" (+ last 1) (id-of i)) (add-comment! u repo i 36) #t))))
(def (unpin! u repo i) (when (> (pinned i) 0) (after-pin! i "- 1" (pinned i)) (run! "UPDATE issue SET pin_order = 0 WHERE id = ?" (id-of i)) (add-comment! u repo i 37)))
(def (move-pin! i at)
  (when (and (> (pinned i) 0) (>= at 1))
    (let (at (min at (pins i))) (after-pin! i "- 1" (pinned i)) (run! "UPDATE issue SET pin_order = 0 WHERE id = ?" (id-of i)) (after-pin! i "+ 1" at) (run! "UPDATE issue SET pin_order = ? WHERE id = ?" at (id-of i)))))

(def (react! u i comment kind add?)
  (if add?
    (unless (value "SELECT id FROM reaction WHERE issue_id = ? AND comment_id = ? AND user_id = ? AND type = ? AND original_author_id = 0" (id-of i) comment (id-of u) kind)
      (insert! "reaction" 'type kind 'issue_id (id-of i) 'comment_id comment 'user_id (id-of u) 'original_author_id 0 'original_author "" 'created_unix (now)))
    (run! "DELETE FROM reaction WHERE issue_id = ? AND comment_id = ? AND user_id = ? AND type = ? AND original_author_id = 0" (id-of i) comment (id-of u) kind)))

;; an issue and all that belongs to it
(def (delete-issue! i)
  (let (id (id-of i))
         (keep-issue! id) (drop-files! (rows "SELECT * FROM attachment WHERE issue_id = ?" id))
         (let (labels (rows "SELECT label_id FROM issue_label WHERE issue_id = ?" id))
           (run! "DELETE FROM action WHERE comment_id IN (SELECT id FROM comment WHERE issue_id = ?)" id)
           (run! "DELETE FROM action WHERE repo_id = ? AND op_type IN (6, 7) AND (content LIKE ? OR content LIKE ?)" (hash-ref i 'repo_id) (string-append (number->string (hash-ref i 'index)) "|%") (string-append "[\"" (number->string (hash-ref i 'index)) "\",%"))
           (for-each (lambda (t) (run! (string-append "DELETE FROM " t) id))
                     '("issue_content_history WHERE issue_id = ?" "reaction WHERE issue_id = ?" "comment WHERE issue_id = ?" "issue_label WHERE issue_id = ?" "issue_dependency WHERE issue_id = ?" "issue_assignees WHERE issue_id = ?" "issue_user WHERE issue_id = ?"
                       "notification WHERE issue_id = ?" "issue_watch WHERE issue_id = ?" "stopwatch WHERE issue_id = ?" "tracked_time WHERE issue_id = ?" "project_issue WHERE issue_id = ?" "pull_request WHERE issue_id = ?" "comment WHERE ref_issue_id = ?"
                       "issue_dependency WHERE dependency_id = ?" "comment WHERE dependent_issue_id = ?" "issue WHERE id = ?"))
           (count-milestone! (hash-ref i 'milestone_id)) (for-each (lambda (r) (count-label! (hash-ref r 'label_id))) labels))))

;;; A review that no longer counts

(def (dismiss! u repo i r words all?)       ; all?: with the others of who wrote it. => the comment that tells of it
  (run! "UPDATE review SET dismissed = 1, updated_unix = ? WHERE issue_id = ? AND reviewer_id = ? AND type IN (1, 3) AND dismissed = 0 AND (? OR id = ?)" (now) (id-of i) (hash-ref r 'reviewer_id) (if all? 1 0) (id-of r))
  (let* ((comment (add-comment! u repo i 32 'content words 'review_id (id-of r))) (original (text (hash-ref r 'original_author))) (who (user-by-id (hash-ref r 'reviewer_id))))
    (feed! u repo #t 25 (go-json [(number->string (hash-ref i 'index)) (cond ((not (string=? original "")) original) (who (hash-ref who 'name)) (else "Ghost")) (abridged words)]) comment)
    (notify! u repo i comment) (post! u repo i 'dismissed comment)
    comment))
