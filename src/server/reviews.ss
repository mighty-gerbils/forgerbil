;;; reviews.ss: what people say about a pull request: reviews, remarks on its lines, who is asked for one, which files
;;; someone has seen (routers/web/repo/pull_review.go, services/pull/review.go, models/issues/review.go).
;;; git is asked before a transaction begins.
(import :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "files" "events" "git" "model" "protection" "web" "repo" "markup" "commits" "issues" "issue-view" "issue-write" "issue-forms" "pulls" (only-in "merges" note-form))
(export code-lines cut-around pending-review waiting-texts last-review submit! keep-pending! known-id stale-for? pointed-at add-remark! tell-of-remark! may-ask? may-be-asked? ask! ask-no-more! may-ask-team? ask-team! ask-team-no-more! asked-team? official?)

(def (pending-review u i) (row "SELECT * FROM review WHERE issue_id = ? AND reviewer_id = ? AND type = 0 ORDER BY id LIMIT 1" (id-of i) (id-of u)))
(def (last-review i id types) (row (string-append "SELECT * FROM review WHERE issue_id = ? AND reviewer_id = ? AND original_author_id = 0 AND type IN (" types ") ORDER BY id DESC LIMIT 1") (id-of i) id))
;; does it count towards an approval
(def (official? u repo i) (counts-in-review? u repo (text (value "SELECT base_branch FROM pull_request WHERE issue_id = ?" (id-of i)))))
(def (unofficial! i id) (run! "UPDATE review SET official = 0 WHERE issue_id = ? AND reviewer_id = ?" (id-of i) id))
(def (code-lines) (let (n (whole-setting "ui.MAX_CODE_COMMENT_LINES" 50)) (if (<= 1 n 1000) n 1000))) ; a remark may be about
(def (files-of repo i) (string-append (link-to-issue repo i) "/files"))
(def (at-comment repo i id) (string-append (link-to-issue repo i) "#issuecomment-" (number->string id)))
;; may u say something here at all? Forgejo doesn't ask this of reviews, only of comments
(def (kept-out u repo mode i)
  (cond ((and (on? (hash-ref i 'is_locked)) (not (write? mode repo i)) (not (on? (hash-ref u 'is_admin)))) (json-error "repo.issues.comment_on_locked")) ((blocked-here? u repo i) (json-error "repo.comment.blocked_by_user")) (else #f)))

;; type: 0 being written, 1 yes, 2 only words, 3 no, 4 asked for
(def (new-review! u i type content commit official? stale?)
  (let ((me (id-of u)) (id (id-of i)) (at (now)))
    (unless (zero? type) (run! "DELETE FROM review WHERE reviewer_id = ? AND issue_id = ? AND type = 4" me id))
    (when (memv type '(1 3)) (run! "UPDATE review SET dismissed = 1, updated_unix = ? WHERE reviewer_id = ? AND issue_id = ? AND type IN (1, 3)" at me id))
    (insert! "review" 'type type 'reviewer_id me 'reviewer_team_id 0 'original_author "" 'original_author_id 0 'issue_id id 'content content 'official (if official? 1 0) 'commit_id commit 'stale (if stale? 1 0) 'dismissed 0 'created_unix at 'updated_unix at)))

;; => the comment that shows it, or #f: nothing is said
(def (submit! u repo i type content commit stale? files: (files []))
  (let* ((pending (pending-review u i))
         (stale? (or stale? (and (memv type '(1 3)) (or (moved-since? i commit) (and pending (aimed-since? i (hash-ref pending 'created_unix))))))) (lines (if pending (rows "SELECT id, content FROM comment WHERE type = 21 AND review_id = ? ORDER BY id" (id-of pending)) [])) (counts? (memv type '(1 3))))
    (if (and (not (eqv? type 1)) (null? lines) (blank-text? content)) #f
      (let (official (and counts? (official? u repo i)))
        (when counts? (unofficial! i (id-of u)))
        (let (id (if (not pending) (new-review! u i type content commit official stale?)
                   (begin
                     (when counts? (run! "DELETE FROM review WHERE reviewer_id = ? AND issue_id = ? AND type = 4" (id-of u) (id-of i)))
                     (run! "UPDATE review SET content = ?, type = ?, official = ?, commit_id = ?, stale = ?, updated_unix = ? WHERE id = ?" content type (if official 1 0) commit (if stale? 1 0) (now) (id-of pending))
                     (id-of pending))))
          (let* ((comment (let (comment (add-comment! u repo i 22 'content content 'review_id id)) (take-files! (id-of u) (id-of repo) (id-of i) comment files) comment)) (named (note-mentions! u repo i content)))
            (when counts? (run! "DELETE FROM review WHERE issue_id = ? AND type = 4 AND reviewer_team_id > 0 AND reviewer_team_id IN (SELECT team_id FROM team_user WHERE uid = ?)" (id-of i) (id-of u))) ; one of a team has answered for it
            (for-each (lambda (l) (feed! u repo #t 23 (feed-text i (abridged (text (hash-ref l 'content)))) (id-of l))) lines)
            (unless (and (eqv? type 2) (blank-text? content)) (feed! u repo #t (case type ((1) 21) ((3) 22) (else 23)) (feed-text i (abridged content)) comment))
            (notify! u repo i comment) (for-each (lambda (to) (notify! u repo i comment to)) named) (post! u repo i 'review comment named)
            (for-each (lambda (l) (let (named (note-mentions! u repo i (text (hash-ref l 'content)))) (for-each (lambda (to) (notify! u repo i (id-of l) to)) named) (post! u repo i 'mentioned (id-of l) named))) lines)
            (tell! u repo 'issue i "reviewed" review: (cons type content) reviewer: u)
            comment))))))

(def (known-id directory s) (and (object-id? s) (commit-id directory s)))
;; is what someone saw at that commit no longer what the pull request is
(def (stale-for? directory pr commit)
  (let ((head (commit-id directory (head-ref pr))) (base (branch-commit directory (text (hash-ref pr 'base_branch)))))
    (and (not (equal? head commit)) (or (not head) (not base) (eq? 'yes (differs? directory head commit base))))))
(def (differs? directory head commit base)  ; yes or no; a yes isn't kept: it may be git that couldn't say
  (or (remembered [directory 'differs head commit base] (lambda () (and (not (brings-other? directory base commit head)) 'no))) 'yes))
;; the same once more, in the transaction that keeps the review: commits may have come since its caller asked, and those nobody approved
(def (moved-since? i commit) (let* ((pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (base (and pr (repo-by-id (hash-ref pr 'base_repo_id))))) (and base (stale-for? (repo-path base) pr commit))))
;; a review begun before the pull request was led to another branch is of what that brought then
(def (aimed-since? i since) (and (value "SELECT id FROM comment WHERE issue_id = ? AND type = 25 AND created_unix >= ? LIMIT 1" (id-of i) since) #t))
;; words for a review that is still being written, which nobody else sees. => its id
(def (keep-pending! u i content commit)
  (let (pending (pending-review u i))
    (if (not pending) (new-review! u i 0 content commit #f #f)
      (begin (run! "UPDATE review SET content = ?, commit_id = ?, updated_unix = ? WHERE id = ?" content commit (now) (id-of pending)) (id-of pending)))))
;; what somebody has written in a review that isn't sent yet: read before the transaction that sends it
(def (waiting-texts u i) (let (p (pending-review u i)) (if p (map (lambda (r) (text (hash-ref r 'content))) (rows "SELECT content FROM comment WHERE type = 21 AND review_id = ?" (id-of p))) [])))
(def (submit-form rq u repo mode directory i form)
  (let* ((said (form-value form "type")) (type (cond ((assoc said '(("approve" . 1) ("comment" . 2) ("reject" . 3) ("" . 2))) => cdr) (else #f))) (given (form-value form "commit_id")) (commit (known-id directory given)) (files (files-of repo i)) (told (lambda (words) (flash! rq "error" words) (go-to files))))
    (cond
     ((not type) (plain 400 "No such kind of review.\n")) ((not (or commit (and (eqv? type 2) (string=? given "")))) (plain 400 "No such commit.\n"))
     ((and (memv type '(1 3)) (mine? u i)) (told (tr-text (if (eqv? type 1) "repo.issues.review.self.approval" "repo.issues.review.self.rejection"))))
     ((kept-out u repo mode i) => values) ((too-long? (form-value form "content")) (told (string-append (tr-text "form.Content") (tr-text "form.max_size_error" (number->string most-written)))))
     (else
      (let* ((stale? (and (memv type '(1 3)) (stale-for? directory (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i)) commit)))
             (id (reading (cons (form-value form "content") (waiting-texts u i)) (lambda () (in-transaction (lambda () (submit! u repo i type (form-value form "content") (or commit "") stale? files: (sent-files form))))))))
        (if id (go-to (at-comment repo i id)) (told (tr-text "repo.issues.review.content.empty"))))))))

;;; A remark on lines

;; who last changed line n of a file at commit: (id . the line's number there), or #f: no such line
(def (blamed directory commit path n)
  (blame-line (git-text directory "blame" "-L" (string-append (number->string n) "," (number->string n)) "-p" commit "--" path)))
;; the last commit from one to another that still had line n, and its number there
(def (last-seen directory from path n to)
  (if (string=? from to) (cons to n) (blame-line (git-text directory "blame" "--reverse" (string-append from ".." to) "-L" (string-append (number->string n) "," (number->string n)) "-p" "--" path))))
(def (blame-line s) (let (m (and s (rx-find "^([0-9a-f]{40,64}) ([0-9]+) " s))) (and m (cons (cadr m) (string->number (caddr m))))))

;; of a file's diff, the hunk with the line, and of that no more than so many lines before it (CutDiffAroundLine)
(def (cut-around lines line old? most)
  (let loop ((l lines) (head []) (hunk []) (this 0) (other 0) (in? #f)) ; head and hunk: the last first
    (let* ((s (and (pair? l) (car l))) (m (and s (string-prefix? "@@" s) (rx-find "^@@ -([0-9]+)(?:,([0-9]+))? \\+([0-9]+)(?:,([0-9]+))? @@" s))))
      (cond
       ((or (not s) (and in? (pair? hunk) (> this line)) (and m (pair? hunk))) (cut-hunk (reverse head) (reverse hunk) this other old? most))
       (m (let* ((n (lambda (at otherwise) (let (x (list-ref m at)) (if x (string->number x) otherwise)))) (begin (if old? (n 1 0) (n 3 0))) (end (+ begin (if old? (n 2 0) (n 4 0)))))
            (if (<= begin line end) (loop (cdr l) head [s] begin (if old? (n 3 0) (n 1 0)) #t) (loop (cdr l) head hunk this other #t))))
       ((not in?) (loop (cdr l) (if (ormap (cut string-prefix? <> s) '("diff --git " "---" "+++")) (cons s head) head) hunk this other in?))
       ((null? hunk) (loop (cdr l) head hunk this other in?))
       (else
        (let (c (if (string=? s "") #\space (string-ref s 0)))
          (loop (cdr l) head (cons s hunk) (if (or (char=? c #\\) (char=? c (if old? #\+ #\-))) this (+ this 1)) (if (or (char=? c #\\) (char=? c (if old? #\- #\+))) other (+ other 1)) in?)))))))
(def (cut-hunk head hunk this other old? most)
  (cond
   ((null? hunk) "") ((<= (- (length hunk) 1) most) (joined (append head hunk) "\n"))
   (else
    (let* ((kept (list-tail hunk (- (length hunk) most))) (count (lambda (mark) (length (filter (lambda (s) (not (and (not (string=? s "")) (char=? (string-ref s 0) mark)))) kept)))) (olds (count #\+)) (news (count #\-)) (old-end (if old? this other)) (new-end (if old? other this)) (n number->string))
      (joined (append head [(string-append "@@ -" (n (- old-end olds)) "," (n olds) " +" (n (- new-end news)) "," (n news) " @@")] kept) "\n")))))

;; what a remark points at: (values commit line patch invalidated), or #f: there is no such line. review: its row or #f
(def (pointed-at directory i pr review path line extra before after)
  (let (first (and review (row "SELECT * FROM comment WHERE type = 21 AND review_id = ? AND tree_path = ? AND line = ? ORDER BY created_unix, id LIMIT 1" (id-of review) path line)))
    (cond
     (first (values (text (hash-ref first 'commit_sha)) line (text (hash-ref first 'patch)) (on? (hash-ref first 'invalidated))))
     ((not (and before after)) (values #f #f #f #f))
     (else
      (let* ((n (abs line)) (seen (and (< line 0) (last-seen directory before path n after))) (still? (and seen (string=? (car seen) after) (let loop ((k 1)) (or (> k extra) (let (s (last-seen directory before path (+ n k) after)) (and s (string=? (car s) after) (loop (+ k 1)))))))) (who (cond ((> line 0) (blamed directory after path line)) (still? (blamed directory after path (cdr seen))) (else #f))))
        (if (not (if (< line 0) seen who)) (values #f #f #f #f) ; Forgejo keeps a remark on any path and line, even where there is no such file
          (let ((patch (cut-around (lines-of-diff directory before after path) (+ n extra) (< line 0) (+ 4 extra))) (otherwise (or (and review (known-id directory (text (hash-ref review 'commit_id)))) (and (not review) after) (commit-id directory (head-ref pr)))))
            (cond (who (values (car who) (cdr who) patch #f)) ((or (> line 0) still?) (values otherwise line patch #f)) ((string=? (car seen) after) (values before line patch #f)) (else (values (car seen) (- (cdr seen)) patch #f))))))))))
(def (add-remark! u repo i review content path extra commit at patch invalidated?) ; => its id
  (add-comment! u repo i 21 'content content 'line at 'extra_lines_count extra 'tree_path path 'commit_sha commit 'review_id review 'patch patch 'invalidated (if invalidated? 1 0)))
(def (tell-of-remark! u repo i id content (hooks? #t)) ; by the API Forgejo's webhooks don't hear of one
  (let (named (note-mentions! u repo i content)) (feed! u repo #t 23 (feed-text i (abridged content)) id) (notify! u repo i id) (for-each (lambda (to) (notify! u repo i id to)) named) (when hooks? (tell! u repo 'comment i (comment-row id) "created")) (post! u repo i (if hooks? 'comment 'mentioned) id named)))
(def (line-form rq u repo o mode directory i form)
  (let* ((of (lambda (name) (form-value form name))) (side (of "side")) (line (* (whole (of "line")) (if (string=? side "previous") -1 1))) (extra (whole (of "extra_lines_count"))) (path (of "path")) (content (of "content")) (origin (of "origin")) (pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i)))
         (reply (whole (of "reply"))) (answered (and (> reply 0) (row "SELECT * FROM review WHERE id = ? AND issue_id = ? AND (type <> 0 OR reviewer_id = ?)" reply (id-of i) (id-of u)))) (pending? (if (> reply 0) (and answered (eqv? 0 (hash-ref answered 'type))) (not (yes? (of "single_review"))))))
    (cond
     ((or (not (member origin '("timeline" "diff"))) (not (member side '("previous" "proposed"))) (string=? path "")) (plain 400 "This form is not complete.\n"))
     ((string=? content "") (flash! rq "error" (string-append (tr-text "form.Content") (tr-text "form.require_error"))) (redirect (files-of repo i)))
     ((too-long? content) (flash! rq "error" (string-append (tr-text "form.Content") (tr-text "form.max_size_error" (number->string most-written)))) (redirect (files-of repo i)))
     ((zero? line) (plain 400 "No such line.\n")) ((not (<= 0 extra (- (code-lines) 1))) (plain 400 (if (< extra 0) "extra_lines_count must be >= 0\n" (string-append "a code comment may span at most " (number->string (code-lines)) " lines\n"))))
     ((and (> reply 0) (not answered)) (not-found rq)) ((kept-out u repo mode i) => values)
     (else
      (let* ((known? (and (> reply 0) (not pending?) (value "SELECT id FROM comment WHERE issue_id = ? AND tree_path = ? AND line = ? AND type = 21 LIMIT 1" (id-of i) path line))) (review (if known? answered (pending-review u i))) (latest (known-id directory (of "latest_commit_id"))))
        (let-values (((commit at patch invalidated?) (pointed-at directory i pr review path line extra (known-id directory (let (before (of "before_commit_id")) (if (string=? before "") (text (hash-ref pr 'merge_base)) before))) latest)))
          (if (not commit) (plain 400 "No such line.\n")
            (let (id (reading (cons content (if (or known? pending?) [] (waiting-texts u i))) (lambda () (in-transaction
                      (lambda ()
                        (let* ((review (if known? answered (pending-review u i))) (in (if review (id-of review) (new-review! u i 0 "" (or latest commit) #f #f)))
                               (id (add-remark! u repo i in content path extra commit at patch invalidated?)))
                          (take-files! (id-of u) (id-of repo) (id-of i) id (sent-files form))
                          (cond
                           (known? (tell-of-remark! u repo i id content))
                           ((not pending?) (submit! u repo i 2 "" (or latest commit) #f)))
                          id))))))
              (conversation-answer rq u repo o mode directory i (row "SELECT * FROM comment WHERE id = ?" id) origin (hash-ref i 'index))))))))))

(def (may-mark? u repo mode i) (or (mine? u i) (can? mode repo 3 2) (official? u repo i)))
(def (conversation-answer rq u repo o mode directory i c origin (index #f))
  (let* ((issue (issue-object i repo o)) (owner (user-by-id (hash-ref repo 'owner_id))) (pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i)))
         (l (filter (lambda (k) (and (string=? (field k 'TreePath []) (text (hash-ref c 'tree_path))) (eqv? (field k 'Line []) (hash-ref c 'line)))) (line-comments issue rq repo owner (reference-names repo u directory) (hash-ref c 'review_id) #t))))
    (for-each (lambda (k) (set-field! k 'ShowRole (void))) l) ; a part of a page goes without
    (upload-context! rq (repo-link repo) index)
    (put! rq 'PageIsPullFiles (string=? origin "diff") 'comments l 'CanMarkConversation (may-mark? u repo mode i) 'Issue issue 'AfterCommitID (or (commit-id directory (head-ref pr)) ""))
    (cond ((null? l) (not-found rq)) ((string=? origin "diff") (html-answer (fragment rq "repo/diff/conversation" (rq-data rq)))) ((string=? origin "timeline") (html-answer (fragment rq "repo/issue/view_content/conversation" (rq-data rq)))) (else (make-answer 200 [] (u8vector))))))

(define-single! "resolve_conversation"
  (lambda (rq u repo o mode directory form)
    (let* ((c (row "SELECT * FROM comment WHERE id = ? AND type = 21" (whole (form-value form "comment_id")))) (i (and c (issue-by-id (hash-ref c 'issue_id)))) (review (and c (row "SELECT * FROM review WHERE id = ?" (hash-ref c 'review_id)))) (action (form-value form "action")))
      (cond
       ((not (and i (pull? i) (eqv? (hash-ref i 'repo_id) (id-of repo)) (can? mode repo 3 1) (not (and review (eqv? 0 (hash-ref review 'type)) (not (eqv? (hash-ref review 'reviewer_id) (id-of u))))))) (not-found rq))
       ((not (may-mark? u repo mode i)) (forbidden)) ((not (member action '("Resolve" "UnResolve"))) (plain 400 "No such action.\n"))
       (else
        (if (string=? action "Resolve") (run! "UPDATE comment SET resolve_doer_id = ? WHERE id = ? AND coalesce(resolve_doer_id, 0) = 0" (id-of u) (id-of c)) (run! "UPDATE comment SET resolve_doer_id = 0 WHERE id = ?" (id-of c)))
        (conversation-answer rq u repo o mode directory i c (form-value form "origin")))))))

;;; Asking someone for a review

(def (may-ask? u repo i) (asks-reviewers? (id-of u) repo (hash-ref i 'poster_id)))
;; add?: or no longer
(def (may-be-asked? u repo i who add?)
  (let (id (id-of who))
    (if add? (and (can? (mode-of who (id-of repo)) repo 3 1) (not (eqv? id (hash-ref i 'poster_id))) (may-ask? u repo i))
      (or (may-ask? u repo i) (and (eqv? id (id-of u)) (last-review i id "4"))))))
(def (ask! u repo i who)                    ; => did it, or was it asked already
  (let (last (last-review i (id-of who) "1, 3, 4"))
    (cond
     ((and last (eqv? 4 (hash-ref last 'type))) #t)
     ((and last (or (closed? i) (on? (value "SELECT has_merged FROM pull_request WHERE issue_id = ?" (id-of i))))) #f)
     (else
      (let (official (official? who repo i))
        (when official (unofficial! i (id-of who)))
        (let* ((review (new-review! who i 4 "" "" official #f)) (comment (add-comment! u repo i 27 'assignee_id (id-of who) 'review_id review)))
          (unless (eqv? (id-of u) (id-of who)) (notify! u repo i comment (id-of who)) (post! u repo i 'asked comment [(id-of who)]) (tell! u repo 'issue i "review_requested" reviewer: who)) #t))))))
(def (ask-no-more! u repo i who)
  (let (last (last-review i (id-of who) "4"))
    (when last
      (run! "DELETE FROM review WHERE id = ?" (id-of last))
      (when (official? who repo i) (let (before (last-review i (id-of who) "1, 3, 4")) (when before (run! "UPDATE review SET official = 1 WHERE id = ?" (id-of before)))))
      (add-comment! u repo i 27 'removed_assignee 1 'assignee_id (id-of who))
      (unless (eqv? (id-of u) (id-of who)) (tell! u repo 'issue i "review_request_removed" reviewer: who)))
    #t))
;; A team: of the organisation that owns the repository, and one that sees it (Forgejo asks that of private repositories only)
(def (may-ask-team? u repo i team add?)
  (and team (eqv? (hash-ref team 'org_id) (hash-ref repo 'owner_id)) (may-ask? u repo i)
       (or (not add?) (and (knows-teams? u repo) (value "SELECT id FROM team_repo WHERE team_id = ? AND repo_id = ?" (id-of team) (id-of repo)))) #t))
(def (asked-team? i team) (row "SELECT * FROM review WHERE issue_id = ? AND reviewer_team_id = ? ORDER BY id DESC LIMIT 1" (id-of i) (id-of team)))
(def (official-team? team repo i)
  (let (rule (rule-for (id-of repo) (text (value "SELECT base_branch FROM pull_request WHERE issue_id = ?" (id-of i)))))
    (and rule (if (on? (hash-ref rule 'enable_approvals_whitelist)) (memv (id-of team) (ids-in rule 'approvals_whitelist_team_i_ds)) (value "SELECT id FROM team_unit WHERE team_id = ? AND type = 1 AND access_mode >= 2" (id-of team))) #t)))
(def (ask-team! u repo i team)              ; => did it, or was it asked already
  (cond
   ((asked-team? i team) #t) ((or (closed? i) (on? (value "SELECT has_merged FROM pull_request WHERE issue_id = ?" (id-of i)))) #f)
   (else
    (let* ((at (now)) (review (insert! "review" 'type 4 'reviewer_id 0 'reviewer_team_id (id-of team) 'original_author "" 'original_author_id 0 'issue_id (id-of i) 'content "" 'official (if (official-team? team repo i) 1 0) 'commit_id "" 'stale 0 'dismissed 0 'created_unix at 'updated_unix at))
           (comment (add-comment! u repo i 27 'assignee_team_id (id-of team) 'review_id review)))
      (for-each (lambda (r) (let (who (user-by-id (hash-ref r 'uid)))
                              (when (and who (can? (mode-of who (id-of repo)) repo 3 1))
                                (unless (eqv? (id-of who) (id-of u)) (notify! u repo i comment (id-of who)) (post! u repo i 'asked comment [(id-of who)])) (tell! u repo 'issue i "review_requested" reviewer: who))))
                (rows "SELECT uid FROM team_user WHERE team_id = ? AND uid <> ? ORDER BY id" (id-of team) (hash-ref i 'poster_id)))
      #t))))
(def (ask-team-no-more! u repo i team)
  (let (asked (asked-team? i team))
    (when asked
      (run! "DELETE FROM review WHERE id = ?" (id-of asked))
      (add-comment! u repo i 27 'removed_assignee 1 'assignee_team_id (id-of team)))
    #t))
(define-single! "request_review"
  (lambda (rq u repo o mode directory form)
    (let* ((issues (named-issues repo mode form)) (id (whole (form-value form "id"))) (action (form-value form "action")) (who (and (> id 0) (user-by-id id))) (add? (string=? action "attach"))
           (may? (lambda (i) (may-be-asked? u repo i who add?))))
      (cond
       ((or (not issues) (null? issues)) (not-found rq)) ((not (member action '("attach" "detach"))) (forbidden))
       ((< id 0)
        (let (team (row "SELECT * FROM team WHERE id = ?" (- id)))
          (cond ((not (andmap (lambda (i) (and (pull? i) (may-ask-team? u repo i team add?) (not (blocked-here? u repo i)))) issues)) (forbidden))
                ((in-transaction (lambda () (andmap (lambda (i) (if add? (ask-team! u repo i team) (ask-team-no-more! u repo i team))) issues))) (fine)) (else (forbidden)))))
       ((not (and who (eqv? 0 (hash-ref who 'type)) (andmap pull? issues) (andmap may? issues))) (forbidden)) ((ormap (cut blocked-here? u repo <>) issues) (forbidden))
       ((in-transaction (lambda () (andmap (lambda (i) (if add? (ask! u repo i who) (ask-no-more! u repo i who))) issues))) (fine))
       (else (forbidden))))))

(define-single! "dismiss_review"
  (lambda (rq u repo o mode directory form)
    (let* ((r (row "SELECT * FROM review WHERE id = ?" (whole (form-value form "review_id")))) (i (and r (issue-by-id (hash-ref r 'issue_id)))) (words (form-value form "message")))
      (cond
       ((not (and i (at-least? mode 3) (eqv? (hash-ref i 'repo_id) (id-of repo)) (memv (hash-ref r 'type) '(1 3)))) (not-found rq))
       ((or (closed? i) (on? (value "SELECT has_merged FROM pull_request WHERE issue_id = ?" (id-of i)))) (forbidden))
       (else
        (redirect
         (at-comment repo i
          (in-transaction (lambda () (dismiss! u repo i r words #t))))))))))

;;; Addresses

(define-long-action! "files"
  (lambda (rq u repo o mode directory i form rest)
    (cond ((equal? rest '("reviews" "submit")) (submit-form rq u repo mode directory i form)) ((equal? rest '("reviews" "comments")) (line-form rq u repo o mode directory i form)) (else (not-found rq))))
  #f)
(define-long-action! "commits"
  (lambda (rq u repo o mode directory i form rest)
    (if (and (= (length rest) 3) (rx-find "^[a-f0-9]{4,64}$" (car rest)) (equal? (cdr rest) '("reviews" "submit"))) (submit-form rq u repo mode directory i form)
      (if (pair? rest) (note-form rq u repo mode directory (car rest) (cdr rest) form (string-append (link-to-issue repo i) "/commits/")) (not-found rq))))
  #f)

;; {"files": {name: seen?, …}, "headCommitSHA": id}
(define-long-action! "viewed-files"
  (lambda (rq u repo o mode directory i form rest)
    (let* ((files (let (p (assoc "files" form)) (and p (cdr p)))) (given (form-value form "headCommitSHA")) (pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (commit (if (string=? given "") (commit-id directory (head-ref pr)) (known-id directory given))))
      (if (or (pair? rest) (not (hash-table? files)) (not commit) (> (hash-length files) 1000)) (plain 400 "")
        (begin
          (in-transaction (lambda () (now-seen! (id-of u) (id-of pr) commit (hash-map (lambda (name seen?) (cons (if (symbol? name) (symbol->string name) name) (if (eq? seen? #t) 2 0))) files))))
          (make-answer 200 [] (u8vector)))))))
