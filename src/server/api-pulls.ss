;;; api-pulls.ss: pull requests through the API: opening, changing, merging and updating them, reviews, who is asked for one
;;; (routers/api/v1/repo/pull.go, pull_review.go). The work is that of the pages: merges, reviews.
;;; Rights are those of call-mode, which the token has narrowed; the branch a pull request comes from may be in another
;;; repository, where writes-code? asks again.
(import :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "helpers" "db" "git" "model" "protection" "web" "issues" "issue-view" "issue-write" "pulls" "merges" "reviews" "api" "api-objects" "api-write" (only-in "markup" reading)
        (only-in "issue-forms" mine? blank-text?)
        (only-in "api-read" ok the-pull row-id open! directory-of page-or-all))
(export #t)

(def code ["repository"])
(def (define-pull-change! method pattern handler) ; handler: (c pr i . the other names)
  (define-repo-change! method (string-append "pulls/:" pattern) code 3
    (lambda (c index . rest) (reader! c 1) (open! c) (let (pr (the-pull c index)) (apply handler c pr (issue-by-id (hash-ref pr 'issue_id)) rest)))))
(def (writes-code? c repo-id)               ; as may-write-code?, but by the token
  (let (r (repo-by-id repo-id)) (and r (may-write-code? (call-user c) repo-id) (can? (mode-by c (user-by-id (hash-ref r 'owner_id)) r) r 1 2))))
(def (pull-answer c status id) (let (pr (row "SELECT * FROM pull_request WHERE id = ?" id)) (json status (pull-json c pr (issue-by-id (hash-ref pr 'issue_id)) (call-repo c)))))
(def (labels-here c ids) (filter-map (lambda (id) (and (label-here (call-repo c) id) id)) (unique ids)))
(def (there-already pr)
  (let (n (lambda (k) (number->string (hash-ref pr k))))
    (stop 409 (string-append "pull request already exists for these targets [id: " (n 'id) ", issue_id: " (n 'index) ", head_repo_id: " (n 'head_repo_id) ", base_repo_id: " (n 'base_repo_id) ", head_branch: " (text (hash-ref pr 'head_branch)) ", base_branch: " (text (hash-ref pr 'base_branch)) "]"))))

(define-repo-change! "POST" "pulls" code 3
  (lambda (c)
    (reader! c 1) (open! c)
    (let* ((given (body c '(("head" text #t) ("base" text #t) ("title" text #t) ("body" text) ("assignee" text) ("assignees" texts) ("milestone" number) ("labels" numbers) ("due_date" time)))) (repo (call-repo c)) (u (call-user c)) (title (title-asked given)) (head (given "head"))
           (writer? (or (can? (call-mode c) repo 3 2) (admin? c))) (names (string-split head #\:)))
      (when (string=? head (given "base")) (stop 422 "Invalid PullRequest: There are no changes between the head and the base"))
      (when (or (> (length names) 2) (string-index (car names) #\/)) (unless (= (length names) 1) (missing "the head has to be a branch or owner:branch")))
      (let* ((x (or (compared-between repo (given "base") head #f #f u) (missing "one of the branches isn't there"))) (from (compared-head-repo x)))
        ;; what the user may read, but not with this token, isn't there either
        (unless (or (compared-same? x) (can? (mode-by c (user-by-id (hash-ref from 'owner_id)) from) from 1 1)) (missing "one of the branches isn't there"))
        (unless (and (eq? (compared-base-kind x) 'branch) (eq? (compared-head-kind x) 'branch)) (stop 422 "A pull request is from a branch into a branch."))
        (when (and (compared-same? x) (string=? (cdr-of names) (given "base"))) (stop 422 "Invalid PullRequest: There are no changes between the head and the base"))
        (cond ((pull-between x repo) => there-already))
        (when (blocked? u (hash-ref repo 'owner_id)) (refuse "You are blocked by who owns this repository."))
        ;; who only reads here can't choose the rest: it is left out (Forgejo lets them)
        (let* ((assignees (if writer? (assignees-named c given) [])) (milestone (if writer? (milestone-asked c (max 0 (or (given "milestone") 0))) 0))
               (i (open-pull! u repo x title (short-enough (or (given "body") "")) (if writer? (labels-here c (or (given "labels") [])) []) assignees milestone #f (if writer? (max 0 (car (or (given "due_date") '(0)))) 0))))
          (pull-answer c 201 (value "SELECT id FROM pull_request WHERE issue_id = ?" (row-id i))))))))
(def (cdr-of names) (if (null? (cdr names)) (car names) (cadr names)))

(define-pull-change! "PATCH" ""
  (lambda (c pr i)
    (let* ((given (body c '(("title" text) ("body" text) ("base" text) ("assignee" text) ("assignees" texts) ("milestone" number) ("labels" numbers) ("state" text) ("due_date" time) ("unset_due_date" yes) ("allow_maintainer_edit" yes)))) (writer? (writes? c i)) (title (title-asked given)) (u (call-user c)) (repo (call-repo c)))
      (unless (or writer? (mine? u i)) (refuse "This is someone else's pull request.")) (unlocked! c i)
      (let* ((due (due-asked c given writer?)) (close (and (given "state") [(closing-asked (given "state"))])) (base (or (given "base") "")) (milestone (and writer? (not (eqv? 0 (or (given "milestone") 0))) (milestone-asked c (given "milestone"))))
             (assignees (and writer? (or (given "assignees") (not (string=? "" (or (given "assignee") "")))) [(assignees-named c given)])) (labels (and writer? (given "labels"))) (target? (not (member base ["" (text (hash-ref pr 'base_branch))]))))
        (when (and close (merged? i)) (stop 412 "cannot change state of this pull request, it was already merged"))
        (before-opening c i close)
        (in-transaction
         (lambda ()
           (change-issue! c i title (given "body") due (and assignees (car assignees)) milestone)
           (when labels (label! c i labels))
           (when close (close! c i (car close)))))
        (when (and target? (not (merged? i)))
          (let (r (set-target! u pr base))
            (case r ((#t) (void)) ((closed) (stop 422 "issue is closed")) ((merged) (stop 409 "pull request has merged")) ((equal) (stop 422 "There are no changes between the head and the base")) ((gone) (stop 404 (string-append "new base '" base "' not exist"))) (else (there-already r))))))
      (unless (eq? 'none (given "allow_maintainer_edit" 'none))
        (unless (and (writes-code? c (hash-ref pr 'head_repo_id)) (let-in! u pr (given "allow_maintainer_edit"))) (refuse "SetAllowEdits: user not allowed to do this action")))
      (pull-answer c 201 (row-id pr)))))

;;; Merging, updating

(define-repo-api! "pulls/:/merge" code 3
  (lambda (c index) (reader! c 1) (open! c) (if (on? (hash-ref (the-pull c index) 'has_merged)) (nothing 204) (missing))))
(def (conflict style why)
  (json 409 (apply vector (append ["Style" style] (if (car why) ["CommitSHA" (car why)] []) ["StdOut" (cadr why) "StdErr" "" "Err" (go-map)]))))
(define-pull-change! "POST" "/merge"
  (lambda (c pr i)
    (let* ((given (body c '(("do" text #t) ("mergetitlefield" text) ("mergemessagefield" text) ("mergecommitid" text) ("head_commit_id" text) ("force_merge" yes) ("merge_when_checks_succeed" yes) ("delete_branch_after_merge" yes)))) (style (given "do")) (u (call-user c)) (repo (call-repo c)))
      (unless (member style '("merge" "rebase" "rebase-merge" "squash" "fast-forward-only" "manually-merged")) (stop 422 "[do]: this is not a way to merge"))
      (read-by! (row-id u) i)
          (let (done (merge! u repo i (repo-path repo) style (or (given "mergetitlefield") "") (or (given "mergemessagefield") "") (or (given "head_commit_id") "") (lambda (pr) (and (can? (call-mode c) repo 1 2) (may-merge? u pr))) (and (given "force_merge") (admin? c)) later: (given "merge_when_checks_succeed") delete-branch?: (and (given "delete_branch_after_merge") (writes-code? c (hash-ref pr 'head_repo_id))) id: (or (given "mergecommitid") "")))
            (cond
             ((pair? done) (conflict style (cdr done))) ((string? done) (stop 405 (string-append "not allowed to merge [reason: " done "]")))
             (else
              (case done
                ((#t)
                 (when (and (given "delete_branch_after_merge") (not (string=? style "manually-merged")))
                   (delete-merged-branch! u repo i (row "SELECT * FROM pull_request WHERE id = ?" (row-id pr))
                                          (lambda (why) (refuse (cond ((string=? why "is_default") "the head branch is the default branch") ((string=? why "is_protected") "the head branch is protected") ((string=? why "moved") "the head branch has new commits that weren't merged, so it stays") (else "insufficient permission to delete head branch")))) (cut writes-code? c <>)))
                 (nothing 200))
                ((closed) (missing)) ((not-allowed) (stop 405 "User not allowed to merge PR")) ((merged) (stop 405 "")) ((wip) (stop 405 "Work in progress PRs cannot be merged")) ((not-ready) (stop 405 "Please try again later"))
                ((dependencies) (stop 405 "There are open dependencies.")) ((blocked) (refuse "You are blocked here.")) ((style) (stop 405 (string-append style " is not an allowed merge style for this repository")))
                ((planned) (nothing 201)) ((already) (stop 409 (string-append "pull request is already scheduled to auto merge when checks succeed [pull_id: " (number->string (row-id pr)) "]"))) ((wrong-commit) (stop 409 "Wrong commit ID"))
                ((head-moved) (stop 409 "head out of date")) ((unsigned) (stop 405 (string-append "Protected branch " (text (hash-ref pr 'base_branch)) " requires signed commits but this merge would not be signed"))) (else (stop 409 "merge push out of date")))))))))
(define-pull-change! "DELETE" "/merge"
  (lambda (c pr i)
    (case (unplan! (call-user c) (call-repo c) i pr (and (can? (call-mode c) (call-repo c) 1 2) (may-merge? (call-user c) pr)))
      ((#t) (nothing 204)) ((none) (missing)) (else (refuse "user has no permission to cancel the scheduled auto merge")))))
(define-pull-change! "POST" "/update"
  (lambda (c pr i)
    (when (or (closed? i) (on? (hash-ref pr 'has_merged))) (stop 422 "This pull request is closed or merged."))
    (let* ((rebase? (string=? (asked c "style") "rebase")) (done (update! (call-user c) (call-repo c) i (repo-path (call-repo c)) rebase? (lambda (id) (let (r (repo-by-id id)) (>= (reach (call-only c) (user-by-id (hash-ref r 'owner_id)) r) 2))))))
      (cond ((string? done) (refuse done)) ((pair? done) (stop 409 (if rebase? "rebase failed because of conflict" "merge failed because of conflict"))) (else
        (case done ((#t up-to-date) (nothing 200)) ((not-allowed) (refuse "This branch can't be updated by you.")) ((gone) (missing "one of the branches isn't there")) (else (stop 409 "the branch moved in the meantime"))))))))

;;; Reviews

(def states '((0 . "PENDING") (1 . "APPROVED") (2 . "COMMENT") (3 . "REQUEST_CHANGES") (4 . "REQUEST_REVIEW")))
(def (review-json c r i)
  (let* ((of (cut hash-ref r <>)) (url (issue-url (call-repo c) i)) (said (value "SELECT id FROM comment WHERE type = 22 AND issue_id = ? AND review_id = ? LIMIT 1" (row-id i) (of 'id))))
    (vector "id" (of 'id) "user" (if (on? (of 'reviewer_team_id)) null (user-for c (writer (of 'reviewer_id)))) "team" (let (t (and (on? (of 'reviewer_team_id)) (row "SELECT * FROM team WHERE id = ?" (of 'reviewer_team_id)))) (if t (shown-team c t) null)) "state" (cond ((assv (of 'type) states) => cdr) (else "")) "body" (text (of 'content)) "commit_id" (text (of 'commit_id)) "stale" (on? (of 'stale)) "official" (on? (of 'official))
      "dismissed" (on? (of 'dismissed)) "comments_count" (value "SELECT count(*) FROM comment WHERE type = 21 AND issue_id = ? AND review_id = ?" (row-id i) (of 'id)) "submitted_at" (time-of (of 'created_unix)) "updated_at" (time-of (of 'updated_unix)) "html_url" (if said (comment-link url said) "") "pull_request_url" url)))
(def (remark-json c m r i)
  (let* ((of (cut hash-ref m <>)) (url (issue-url (call-repo c) i)) (line (number (of 'line))) (patch (text (of 'patch))) (at (text-at patch "\n@@")) (hunk (if at (substring patch (+ at 1) (string-length patch)) "")) (done (of 'resolve_doer_id)))
    (vector "id" (of 'id) "body" (text (of 'content)) "user" (user-for c (writer (of 'poster_id))) "resolver" (if (on? done) (user-for c (writer done)) null) "pull_request_review_id" (row-id r) "created_at" (time-of (of 'created_unix)) "updated_at" (time-of (of 'updated_unix)) "path" (text (of 'tree_path))
      "commit_id" (text (of 'commit_sha)) "original_commit_id" (text (of 'old_ref)) "diff_hunk" (if (text-at hunk "\n@@") "" hunk) "position" (max line 0) "original_position" (max (- line) 0) "extra_lines_count" (number (of 'extra_lines_count)) "html_url" (comment-link url (of 'id)) "pull_request_url" url)))
;; one still being written is there for who writes it only (Forgejo shows it to administrators too)
(def (seen-review? c r) (or (not (eqv? 0 (hash-ref r 'type))) (own-review? c r)))
(def (own-review? c r) (let (me (call-user c)) (and me (eqv? (row-id me) (hash-ref r 'reviewer_id)))))
(def (the-review c i id) (let (r (row "SELECT * FROM review WHERE id = ? AND issue_id = ?" (whole-number id) (row-id i))) (if (and r (seen-review? c r)) r (missing))))
(def (review-now id) (row "SELECT * FROM review WHERE id = ?" id))
(def (define-reviews! pattern handler) (define-repo-api! (string-append "pulls/:/reviews" pattern) code 3 (lambda (c index . rest) (reader! c 1) (open! c) (let (i (issue-by-id (hash-ref (the-pull c index) 'issue_id))) (apply handler c i rest)))))
(define-reviews! ""
  (lambda (c i)
    (let-values (((l total) (page-or-all c "review" "issue_id = ? AND (type <> 0 OR reviewer_id = ?)" [(row-id i) (if (call-user c) (row-id (call-user c)) -1)] "created_unix, id"))) (paged! c total #f) (ok (map (cut review-json c <> i) l)))))
(define-reviews! "/:" (lambda (c i id) (ok (review-json c (the-review c i id) i))))
(def (remarks c i r) (rows "SELECT * FROM comment WHERE type = 21 AND issue_id = ? AND review_id = ? ORDER BY tree_path, line, created_unix, id" (row-id i) (row-id r)))
(define-reviews! "/:/comments" (lambda (c i id) (let (r (the-review c i id)) (ok (map (cut remark-json c <> r i) (remarks c i r))))))
(def (the-remark c i r id) (or (row "SELECT * FROM comment WHERE type = 21 AND id = ? AND review_id = ? AND issue_id = ?" (whole-number id) (row-id r) (row-id i)) (missing)))
(define-reviews! "/:/comments/:" (lambda (c i id remark) (let (r (the-review c i id)) (ok (remark-json c (the-remark c i r remark) r i)))))

(def (may-speak! c i) (unlocked! c i) (unblocked! c i)) ; Forgejo doesn't ask this of reviews
(def (kind-asked c i event content remarks?) ; => the type of a review
  (let ((said? (not (blank-text? content))) (needs (lambda (what) (stop 422 (string-append "review event " event " requires " what)))))
    (cond
     ((string=? event "APPROVED") (when (mine? (call-user c) i) (stop 422 "approve your own pull is not allowed")) 1)
     ((string=? event "REQUEST_CHANGES") (when (mine? (call-user c) i) (stop 422 "reject your own pull is not allowed")) (unless said? (needs "a body")) 3)
     ((string=? event "COMMENT") (unless (or said? remarks?) (needs "a body or a comment")) 2)
     ((member event '("" "PENDING")) (unless said? (needs "a body")) 0) (else (stop 422 "There is no such review event.")))))
(def remark-fields '(("path" text) ("body" text) ("old_position" number) ("new_position" number) ("extra_lines_count" number)))
;; where a remark points: [path line extra text commit line-there patch invalidated?], or it is refused (Forgejo keeps one on any line)
(def (placed c i pr review given commit)
  (let* ((directory (repo-path (call-repo c))) (old (or (given "old_position") 0)) (line (if (> old 0) (- old) (or (given "new_position") 0))) (extra (or (given "extra_lines_count") 0)) (path (or (given "path") "")) (content (or (given "body") "")))
    (unless (<= 0 extra (- (code-lines) 1)) (stop 422 (if (< extra 0) "extra_lines_count must be >= 0" (string-append "a code comment may span at most " (number->string (code-lines)) " lines"))))
    (when (blank-text? content) (stop 422 "[body]: Required")) (when (or (zero? line) (> (abs line) 100000000) (string=? path "")) (stop 422 "A comment needs a path and a line."))
    (let-values (((sha at patch invalidated?) (pointed-at directory i pr review path line extra (known-id directory (text (hash-ref pr 'merge_base))) commit)))
      (unless sha (stop 422 (string-append "There is no such line in " path)))
      [path line extra content sha at patch invalidated?])))
(def (put-remark! c i review p) (apply (lambda (path line extra content sha at patch invalidated?) (add-remark! (call-user c) (call-repo c) i review content path extra sha at patch invalidated?)) p))
(def (send-review! c i type content commit stale?)     ; in a transaction. => the review's id
  (if (zero? type) (keep-pending! (call-user c) i content commit)
    (value "SELECT review_id FROM comment WHERE id = ?" (or (submit! (call-user c) (call-repo c) i type content commit stale?) (stop 422 "This says nothing.")))))
(define-pull-change! "POST" "/reviews"
  (lambda (c pr i)
    (let* ((given (body c (cons ["comments" remark-fields] '(("event" text) ("body" text) ("commit_id" text))))) (l (or (given "comments") [])) (content (or (given "body") "")) (type (kind-asked c i (or (given "event") "") content (pair? l))) (directory (repo-path (call-repo c))) (asked-id (or (given "commit_id") "")))
      (may-speak! c i)
      (when (> (length l) 1000) (stop 422 "[comments]: these are too many"))
      (let* ((commit (or (if (string=? asked-id "") (commit-id directory (head-ref pr)) (known-id directory asked-id)) (stop 422 "There is no such commit."))) (pending (pending-review (call-user c) i)) (l (map (cut placed c i pr pending <> commit) l)) (stale? (and (memv type '(1 3)) (stale-for? directory pr commit)))
             (id (reading (append [(short-enough content)] (map (lambda (p) (short-enough (cadddr p))) l) (waiting-texts (call-user c) i)) (lambda () (in-transaction
                  (lambda ()
                    (when (pair? l) (let (in (if pending (row-id pending) (keep-pending! (call-user c) i "" commit))) (for-each (cut put-remark! c i in <>) l)))
                    (send-review! c i type content commit stale?)))))))
        (ok (review-json c (review-now id) i))))))
(define-pull-change! "POST" "/reviews/:"
  (lambda (c pr i id)
    (let* ((given (body c '(("event" text) ("body" text)))) (r (the-review c i id)) (content (or (given "body") "")) (directory (repo-path (call-repo c))))
      (unless (eqv? 0 (hash-ref r 'type)) (stop 422 "only a pending review can be submitted"))
      (let ((type (kind-asked c i (or (given "event") "") content (pair? (remarks c i r)))) (commit (commit-id directory (head-ref pr))))
        (when (zero? type) (stop 422 "review stay pending"))
        (may-speak! c i)
        (ok (review-json c (review-now (reading (cons (short-enough content) (waiting-texts (call-user c) i)) (lambda () (in-transaction (lambda () (send-review! c i type content (or commit "") #f)))))) i))))))
(define-pull-change! "DELETE" "/reviews/:"
  (lambda (c pr i id)
    (let (r (the-review c i id))
      (unless (or (own-review? c r) (site-admin? c)) (refuse "only admin and user itself can delete a review")) (unlocked! c i)
      (when (eqv? 4 (hash-ref r 'type)) (stop 422 "review request can not be deleted using this method"))
      (in-transaction
       (lambda ()
         (for-each (lambda (m)
                     (delete-comment! (call-user c) (call-repo c) m #f)) ; Forgejo tells nobody of a review's end
                   (rows "SELECT * FROM comment WHERE issue_id = ? AND review_id = ? AND type IN (21, 22, 32)" (row-id i) (row-id r)))
         (run! "DELETE FROM review WHERE id = ?" (row-id r))
         (when (on? (hash-ref r 'official)) (let (before (last-review i (hash-ref r 'reviewer_id) "1, 3, 4")) (when before (run! "UPDATE review SET official = 1 WHERE id = ?" (row-id before)))))))
      (nothing 204))))
;; into one's own review, or an answer in a conversation of a review that was sent
(define-pull-change! "POST" "/reviews/:/comments"
  (lambda (c pr i id)
    (let* ((given (body c remark-fields)) (r (the-review c i id)) (directory (repo-path (call-repo c))) (pending? (eqv? 0 (hash-ref r 'type))) (commit (or (known-id directory (text (hash-ref r 'commit_id))) (commit-id directory (head-ref pr)))))
      (may-speak! c i)
      (let (p (placed c i pr r given commit))
        (unless (or (own-review? c r) (value "SELECT id FROM comment WHERE issue_id = ? AND review_id = ? AND tree_path = ? AND line = ? AND type = 21 LIMIT 1" (row-id i) (row-id r) (car p) (list-ref p 5))) (refuse "This is someone else's review: only what it says can be answered."))
        (let (m (reading [(short-enough (cadddr p))] (lambda () (in-transaction (lambda () (let (m (put-remark! c i (row-id r) p)) (unless pending? (tell-of-remark! (call-user c) (call-repo c) i m (cadddr p) #f)) m)))))) (ok (remark-json c (row "SELECT * FROM comment WHERE id = ?" m) r i)))))))
(define-pull-change! "DELETE" "/reviews/:/comments/:" (lambda (c pr i id remark) (let (r (the-review c i id)) (the-remark c i r remark) (remove-comment c remark 21))))
(def (dismissing c pr i id dismiss)
  (unless (admin? c) (refuse "Must be repo admin"))
  (let (r (the-review c i id))
    (unless (memv (hash-ref r 'type) '(1 3)) (refuse "not need to dismiss this review because it's type is not Approve or change request"))
    (when (or (closed? i) (on? (hash-ref pr 'has_merged))) (refuse "can't dismiss a review for a closed or merged PR"))
    (in-transaction (lambda () (dismiss r))) (ok (review-json c (review-now (row-id r)) i))))
(define-pull-change! "POST" "/reviews/:/dismissals"
  (lambda (c pr i id) (let (given (body c '(("message" text) ("priors" yes)))) (dismissing c pr i id (lambda (r) (dismiss! (call-user c) (call-repo c) i r (or (given "message") "") (given "priors")))))))
(define-pull-change! "POST" "/reviews/:/undismissals" (lambda (c pr i id) (dismissing c pr i id (lambda (r) (run! "UPDATE review SET dismissed = 0, updated_unix = ? WHERE id = ? AND dismissed = 1" (now) (row-id r))))))

;; whose address it is, if they show it or it is one's own
(def (shown-owner u email)
  (let (who (email-owner email)) (and who (or (eqv? (row-id who) (row-id u)) (string-suffix? (string-append "@" (no-reply)) (string-downcase email)) (and (string=? (string-downcase email) (string-downcase (text (hash-ref who 'email)))) (not (on? (hash-ref who 'keep_email_private))))) who)))
(def (requested c pr i add?)
  (let* ((given (body c '(("reviewers" texts) ("team_reviewers" texts)))) (u (call-user c)) (repo (call-repo c))
         (l (unique (map (lambda (name) (let (who (if (string-index name #\@) (shown-owner u name) (user-by-name name))) (if who (row-id who) (missing-as (string-append "User '" name "' not exist"))))) (or (given "reviewers") []))))
         (teams (if (eqv? 1 (hash-ref (call-owner c) 'type)) (unique (map (lambda (name) (or (and (or (not add?) (knows-teams? u repo)) (value "SELECT id FROM team WHERE org_id = ? AND lower_name = ?" (hash-ref repo 'owner_id) (string-downcase name))) (missing-as (string-append "Team '" name "' not exist")))) (or (given "team_reviewers") []))) []))
         (teams (map (lambda (id) (row "SELECT * FROM team WHERE id = ?" id)) teams)))
    (for-each (lambda (t) (unless (may-ask-team? u repo i t add?) (stop 422 (string-append (hash-ref t 'name) (if add? " can't be asked for a review by you" " can't be left out by you"))))) teams)
    (for-each (lambda (id) (let (who (user-by-id id)) (unless (and (eqv? 0 (hash-ref who 'type)) (may-be-asked? u repo i who add?)) (stop 422 (string-append (hash-ref who 'name) (if add? " can't be asked for a review by you" " can't be left out by you")))))) l)
    (unblocked! c i)
    (let (made (in-transaction
                (lambda ()
                  (append
                  (filter-map
                   (lambda (id)
                     (let* ((who (user-by-id id)) (last (last-review i id "1, 3, 4")) (asked? (and last (eqv? 4 (hash-ref last 'type)))))
                       (unless (if add? (ask! u repo i who) (ask-no-more! u repo i who)) (refuse "can't request a review for a closed or merged PR"))
                       (and add? (not asked?) (row-id (last-review i id "4")))))
                   l)
                  (filter-map
                   (lambda (t)
                     (let (asked? (asked-team? i t))
                       (unless (if add? (ask-team! u repo i t) (ask-team-no-more! u repo i t)) (refuse "can't request a review for a closed or merged PR"))
                       (and add? (not asked?) (row-id (asked-team? i t)))))
                   teams)))))
      (if add? (json 201 (map (lambda (id) (review-json c (review-now id) i)) made)) (nothing 204)))))
(define-pull-change! "POST" "/requested_reviewers" (lambda (c pr i) (requested c pr i #t)))
(define-pull-change! "DELETE" "/requested_reviewers" (lambda (c pr i) (requested c pr i #f)))
