;;; pulls.ss: a pull request's conversation, commits and files (routers/web/repo/pull.go, services/pull).
(import :std/string/misc "../text/patterns" :std/encoding/json :std/io :std/net/http/server
        "../template/value" "settings" "locale" "helpers" "db" "model" (only-in "signatures" verification-of-row) (only-in "own-key" own-key own-id) "will-sign" "protection" "web" "page" "markup" "repo" "diff" "commits" "issues" "issue-view"
        (only-in "git" ref-name? branch-commit run-git whole-git git-text commit-id read-commit commit-message commit-author-name commit-author-email load-commits! remembered drain object-id? entry-at blob text-of entry-type entry-size))
(export #t)

(def (review-icon n) (case n ((1) "check") ((3) "diff") ((4) "dot-fill") (else "comment")))
(define-number-method! 'Icon review-icon)

;;; Who may do what with it

(def (may-write-code? doer repo-id) (let (r (and doer (repo-by-id repo-id))) (and r (not (on? (hash-ref r 'is_archived))) (can? (mode-of doer repo-id) r 1 2))))
(def (rule-of pr) (rule-for (hash-ref pr 'base_repo_id) (text (hash-ref pr 'base_branch)))) ; of the branch it is for, or #f
(def (may-merge? doer pr) (let (r (and doer (repo-by-id (hash-ref pr 'base_repo_id)))) (and r (not (on? (hash-ref r 'is_archived))) (may-merge-into? doer r (rule-of pr)))))
;; made by pushing to refs/for/…: there is no branch, only refs/pull/N/head
(def (agit? pr) (eqv? (hash-ref pr 'flow) 1))
;; where what it comes from is now, or #f
(def (head-now pr)
  (if (agit? pr) (let (base (repo-by-id (hash-ref pr 'base_repo_id))) (and base (commit-id (repo-path base) (head-ref pr))))
    (let (head (repo-by-id (hash-ref pr 'head_repo_id))) (and head (branch-commit (repo-path head) (text (hash-ref pr 'head_branch)))))))
(def (may-write-head? doer pr)              ; its branch, by oneself or as a maintainer who is let in
  (let (head (and doer (not (agit? pr)) (repo-by-id (hash-ref pr 'head_repo_id)))) (and head (not (on? (hash-ref head 'is_archived))) (writes-branch? doer head (text (hash-ref pr 'head_branch))))))
;; may doer bring its branch up to date: => (values by merging, by rebasing)
(def (may-update-pull? doer pr)
  ;; updating copies the target's code into the head: only for who may read that code
  (let ((head (repo-by-id (hash-ref pr 'head_repo_id))) (base (repo-by-id (hash-ref pr 'base_repo_id))))
    (if (not (and doer head base (can? (mode-of doer (hash-ref base 'id)) base 1 1) (not (agit? pr)) (not (on? (hash-ref head 'is_archived))))) (values #f #f)
      (let-values (((merging? rebasing?) (may-update? doer head (text (hash-ref pr 'head_branch))))) (values merging? (and rebasing? (config-on? (unit-config head 3) 'AllowRebaseUpdate #t)))))))

(def (head-ref pr) (string-append "refs/pull/" (number->string (hash-ref pr 'index)) "/head"))
;; what git allows in a name, so that none is read as more than a name (main^, main:file, main@{1})
(def (merge-base directory a b) (remembered [directory 'base a b] (lambda () (let (s (git-text directory "merge-base" "--" a b)) (and s (let (l (string-split s #\newline)) (and (pair? l) (object-id? (car l)) (car l))))))))
;; Does a pull request into `base` bring something else now than it did: are its commits `new` another change than `old`, which somebody has seen.
;; Each is held against the place where it left the base itself, never one against the other: a push that takes back what others did there would show
;; as nothing. The same, too, is what only brings `old` up to date, by a merge or a rebase without conflicts. What git can't say has changed.
(def (brings-other? directory base old new)
  (with-catch (lambda (_) #t)
    (lambda ()
      (def end (+ (time->seconds (current-time)) (if (in-one?) 5 120)))
      (def (ask ok? . args) (let-values (((code out errors) (whole-git directory args seconds: (max 0.1 (- end (time->seconds (current-time))))))) (if (ok? code errors) (text-of out) (error "git can't say" args errors))))
      (def (said . args) (apply ask (lambda (code _) (eqv? code 0)) args))
      (def (starts a b) (list-sort string<? (filter object-id? (string-split (ask (lambda (code errors) (or (eqv? code 0) (and (eqv? code 1) (string=? errors "")))) "merge-base" "--all" a b) #\newline)))) ; none: 1
      (def (tree id) (string-trim (said "rev-parse" "--verify" (string-append id "^{tree}"))))
      (def (changes from to) (said "diff-tree" "-r" "-z" from to))
      (let ((before (starts base old)) (after (starts base new)))
        (cond
         ((equal? before after) (not (string=? (tree old) (tree new))))
         ((or (null? before) (not (= (length after) 1))) #t) ; of several places one doesn't show all
         ((and (= (length before) 1) (string=? (changes (car before) old) (changes (car after) new))) #f)
         ((not (equal? (starts (car after) old) before)) #t) ; the base hasn't gone on from there
         (else (not (string=? (string-trim (said "merge-tree" "--write-tree" "--no-messages" (car after) old)) (tree new))))))))) ; a conflict is an error: 1
(def (commits-between directory from to)
  (or (remembered [directory 'between from to] (lambda () (let (s (git-text directory "log" "--format=%H" (string-append from ".." to) "--")) (and s (filter object-id? (string-split s #\newline)))))) []))
(def (files-between directory from to)
  (or (remembered [directory 'files from to] (lambda () (let (s (git-text directory "diff" "--name-only" "-z" from to "--")) (and s (length (filter (lambda (s) (not (string=? s ""))) (string-split s #\nul))))))) 0))

(defstruct found (base head commits) final: #t) ; ids; the newest commit first

;; the repository it comes from, for u: one they can't read is as one that is gone
(def (head-shown pr u)
  (let* ((r (repo-by-id (hash-ref pr 'head_repo_id))) (owner (and r (user-by-id (hash-ref r 'owner_id))))) (and owner (or (eqv? (hash-ref pr 'head_repo_id) (hash-ref pr 'base_repo_id)) (can? (access-mode u owner r) r 1 1)) r)))
;; what every page of a pull request says at its top. => found, or #f when its branches are gone
(def (assign-pull! rq repo o mode directory refs i issue)
  (let* ((pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (hash-ref i 'id))) (pull (field issue 'PullRequest [])) (u (rq-user rq)) (merged? (on? (hash-ref pr 'has_merged))) (closed? (on? (hash-ref i 'is_closed))) (base-branch (text (hash-ref pr 'base_branch))) (head-branch (text (hash-ref pr 'head_branch)))
         (head-repo (head-shown pr u)) (same? (eqv? (hash-ref pr 'head_repo_id) (hash-ref pr 'base_repo_id))) (head-owner (if head-repo (hash-ref head-repo 'owner_name) "")) (head (commit-id directory (head-ref pr))) (base (branch-commit directory base-branch))
         (branch-at (head-now pr)) (target (cond (same? head-branch) ((not head-repo) (string-append ":" head-branch)) (else (string-append head-owner "/" (hash-ref head-repo 'name) ":" head-branch))))
         (link-of (lambda (r branch) (string-append (repo-link r) "/src/branch/" (path-escape-segments branch)))) (start (text (hash-ref pr 'merge_base))) (from (and head (if (or merged? (not base)) (and (commit-id directory start) start) (merge-base directory base head)))) (commits (if from (commits-between directory from head) [])) (prefix (work-in-progress (text (hash-ref i 'name)))))
    (unless head-repo (set-field! pull 'HeadRepo (void)))
    (put! rq 'PageIsPullList #t 'Issue issue 'Title (string-append "#" (number->string (hash-ref i 'index)) " - " (with-aliases (text (hash-ref i 'name)))) 'EnableFeed #t 'FeedURL (field issue 'HTMLURL []) 'HeadTarget target 'BaseTarget base-branch 'HeadBranchLink (if (and head-repo (not (eqv? (hash-ref pr 'flow) 1))) (link-of head-repo head-branch) "") 'BaseBranchLink (link-of repo base-branch)
      'BaseBranch base-branch 'HeadBranch head-branch 'HeadUserName head-owner 'BaseName (hash-ref repo 'owner_name) 'NumCommits (length commits) 'NumFiles (if from (files-between directory from head) 0)
      'CommitIDs (let (t (make-hash-table)) (for-each (lambda (id) (hash-put! t (string->symbol id) #t)) commits) t) 'Branches (branch-names refs (text (hash-ref repo 'default_branch))) 'IsIssuePoster (and u (eqv? (hash-ref u 'id) (hash-ref i 'poster_id))) 'HasIssuesOrPullsWritePermission (can? mode repo 3 2)
      'PullRequestWorkInProgressPrefixes (map string-trim (string-split (setting "repository.pull-request.WORK_IN_PROGRESS_PREFIXES" "WIP:,[WIP]") #\,)) 'CanReadUnitActions (can? mode repo 10 1) 'CanMarkConversation (and u (or (eqv? (hash-ref u 'id) (hash-ref i 'poster_id)) (can? mode repo 3 2) (counts-in-review? u repo base-branch))))
    (when (agit? pr) (put! rq 'MadeUsingAGit #t))
    (statuses! rq repo pr head) (for-each (cut <> rq repo mode pr) pull-extras)
    (if merged? (put! rq 'HasMerged #t)
      (let-values (((merging? rebasing?) (if branch-at (may-update-pull? u pr) (values #f #f))))
        (put! rq 'HeadBranchMovedOn (not (equal? branch-at head)) 'HeadBranchCommitID (or branch-at "") 'PullHeadCommitID (or head "") 'GetCommitMessages (if (and branch-at from) (squash-messages directory i pr commits) "")
          'UpdateAllowed merging? 'UpdateByRebaseAllowed rebasing?)
        (when (or (not head) (not base) (not branch-at) (and (not closed?) (not (eqv? (hash-ref pr 'status) 1)) (not (equal? branch-at head)))) (put! rq 'IsPullRequestBroken #t))
        (when (and head (equal? head from)) (put! rq 'IsNothingToCompare #t))
        (when prefix (put! rq 'IsPullWorkInProgress #t 'WorkInProgressPrefix prefix))
        (when (pair? (field pull 'ConflictedFiles [])) (put! rq 'IsPullFilesConflicted #t 'ConflictedFiles (field pull 'ConflictedFiles [])))))
    (when from (let (n (totals directory [(if (string=? start "") from start) head])) (put! rq 'Diff (new-object 'Diff 'Files [] 'TotalAddition (car n) 'TotalDeletion (cdr n)))))
    (and from (make-found from head commits))))

;; not for everybody. What is merged into an open repository says nothing of one that isn't
(def (shut? repo) (or (on? (hash-ref repo 'is_private)) (not (eqv? 0 (count-of (value "SELECT visibility FROM user WHERE id = ?" (hash-ref repo 'owner_id)))))))
;; what other programs said of its last commit, and what the branch's rule wants to hear
(def (statuses! rq repo pr head)
  (let* ((rule (rule-of pr)) (asks? (and rule (on? (hash-ref rule 'enable_status_check)) #t)) (l (if head (statuses-of (hash-ref repo 'id) head) [])) (said (map (lambda (s) (text (hash-ref s 'context))) l))
         (fits? (lambda (wanted context) (or (string=? wanted context) (let (m (matcher wanted "")) (and m (m context)))))))
    (put! rq 'EnableStatusCheck asks?)
    (when (pair? l) (put! rq 'LatestCommitStatuses (map status-object l) 'LatestCommitStatus (status-object (worst l))))
    (when asks?
      (let* ((state (required-state rule l)) (is (lambda (s) (string=? state s))) (wanted (contexts-of rule)))
        (put! rq 'MissingRequiredChecks (filter (lambda (w) (not (ormap (cut fits? w <>) said))) wanted) 'is_context_required (make-func (lambda (context) (ormap (cut fits? <> context) wanted)))
          'RequiredStatusCheckState (new-object 'CommitStatusState 'String state 'IsPending (is "pending") 'IsSuccess (is "success") 'IsError (is "error") 'IsFailure (is "failure") 'IsWarning (is "warning") 'IsSkipped (is "skipped")))))))
;; what else that rule says about merging it
(def (rule! rq repo pr)
  (let ((rule (rule-of pr)) (u (rq-user rq)) (issue (hash-ref pr 'issue_id)))
    (when rule
      (let (files (json-items (hash-ref pr 'changed_protected_files) string?))
        (put! rq 'ProtectedBranch (new-object 'ProtectedBranch 'RuleName (rule-name rule) 'RequiredApprovals (count-of (hash-ref rule 'required_approvals)) 'ApplyToAdmins (on? (hash-ref rule 'apply_to_admins))) 'IsBlockedByApprovals (not (enough-approvals? rule issue)) 'IsBlockedByRejection (rejected? rule issue)
          'IsBlockedByOfficialReviewRequests (still-asked? rule issue) 'IsBlockedByOutdatedBranch (and (on? (hash-ref rule 'block_on_outdated_branch)) (> (count-of (hash-ref pr 'commits_behind)) 0)) 'GrantedApprovals (granted-approvals rule issue) 'RequireSigned (on? (hash-ref rule 'require_signed_commits))
          'ChangedProtectedFiles files 'IsBlockedByChangedProtectedFiles (pair? files) 'ChangedProtectedFilesNum (length files) 'ShowMergeInstructions (and u (may-push? u repo rule) #t))))))

;;; The words of a merge (services/pull/merge.go)

(def (signature u) (string-append (let (full (string-trim (text (hash-ref u 'full_name)))) (rx-replace* "[<>\n]" (if (string=? full "") (hash-ref u 'name) full) "")) " <" (user-email u) ">"))
(def (user-email u) (if (on? (hash-ref u 'keep_email_private)) (string-append (hash-ref u 'lower_name) "@" (setting "service.NO_REPLY_ADDRESS" (string-append "noreply." (setting "server.DOMAIN" "localhost")))) (hash-ref u 'email)))
(def (merge-message repo i pr directory home style (extra []) for: (u 'server)) ; for: whoever it is shown to, a row or #f
  (let* ((title (text (hash-ref i 'name))) (number (string-append "(#" (number->string (hash-ref i 'index)) ")")) (head-repo (let (r (if (eq? u 'server) (repo-by-id (hash-ref pr 'head_repo_id)) (head-shown pr u))) (and r (or (shut? repo) (not (shut? r))) r))) (branch (text (hash-ref pr 'head_branch))) (base (text (hash-ref pr 'base_branch)))
         (approvers ((let (most (whole-setting "repository.pull-request.DEFAULT_MERGE_MESSAGE_MAX_APPROVERS" 10)) (lambda (l) (if (< most 0) l (first-of l most)))) (rows (string-append "SELECT user.* FROM review JOIN user ON user.id = review.reviewer_id WHERE review.id IN (SELECT max(id) FROM review WHERE issue_id = ? AND type IN (1, 3) " (if (setting-on? "repository.pull-request.DEFAULT_MERGE_MESSAGE_OFFICIAL_APPROVERS_ONLY" #t) "AND official = 1 " "") "AND dismissed = 0 GROUP BY reviewer_id) AND review.type = 1 ORDER BY review.updated_unix") (hash-ref i 'id))))
         (message (if (equal? style "squash") (string-append title " " number)
                    (string-append "Merge pull request '" title "' " number " from " (cond ((eqv? (hash-ref pr 'head_repo_id) (hash-ref pr 'base_repo_id)) "") (head-repo (string-append (hash-ref head-repo 'owner_name) "/" (hash-ref head-repo 'name) ":")) (else "<deleted>:")) branch " into " base)))
         (body (string-append "Reviewed-on: " (app-url) (let (l (issue-link repo (hash-ref i 'index) #t)) (substring l 1 (string-length l))) "\n" (string-concatenate (map (lambda (u) (string-append "Reviewed-by: " (signature u) "\n")) approvers))))
         (e (and home (ormap (lambda (folder) (entry-at directory home [folder "default_merge_message" (string-append (string-upcase style) "_TEMPLATE.md")])) '(".forgejo" ".gitea")))))
    (if (and e (equal? (entry-type e) "blob"))
      (let* ((poster (user-by-id (hash-ref i 'poster_id))) (names (append extra (list (cons "BaseRepoOwnerName" (hash-ref repo 'owner_name)) (cons "BaseRepoName" (hash-ref repo 'name)) (cons "BaseBranch" base) (cons "HeadRepoOwnerName" (if head-repo (hash-ref head-repo 'owner_name) "")) (cons "HeadRepoName" (if head-repo (hash-ref head-repo 'name) "")) (cons "HeadBranch" branch)
               (cons "PullRequestTitle" title) (cons "PullRequestDescription" (text (hash-ref i 'content))) (cons "PullRequestPosterName" (if poster (hash-ref poster 'name) "Ghost")) (cons "PullRequestIndex" (number->string (hash-ref i 'index))) (cons "PullRequestReference" (string-append "#" (number->string (hash-ref i 'index)))) (cons "ReviewedOn" (first-line body)) (cons "ReviewedBy" (let (n (string-index body #\newline)) (substring body (+ n 1) (string-length body)))) (cons "ClosingIssues" (closing-words repo i)))))
             (s (text-of (blob directory e))) (n (string-index s #\newline)))
        (cond ((string=? s "") (values message body)) ((not n) (values (filled (string-trim s) names) body))
              (else (values (if (= n 0) message (filled (string-trim (substring s 0 n)) names)) (let (rest (substring s (+ n 1) (string-length s))) (if (string=? rest "") body (filled (rx-replace "\\s+$" rest "") names)))))))
      (values message body))))
(def (closing-words repo i)                 ; "close #1, close #2": what it and its commits said they close
  (let (word (let (l (string-split (setting "repository.pull-request.CLOSE_KEYWORDS" "close") #\,)) (if (null? l) "close" (string-trim (car l)))))
    (joined (filter-map (lambda (r) (and (eqv? (hash-ref r 'ref_action) 1) (string-append word " #" (number->string (hash-ref r 'index)))))
                        (rows "SELECT i.\"index\", c.ref_action FROM comment c JOIN issue i ON i.id = c.issue_id WHERE c.id IN (SELECT max(id) FROM comment WHERE ref_repo_id = ? AND ref_issue_id = ? AND ref_action > 0 GROUP BY issue_id) ORDER BY c.id" (hash-ref repo 'id) (hash-ref i 'id)))
            ", ")))
(def (filled s names)                       ; ${Name} or $Name
  (let loop ((s s) (out []))
    (let (m (rx-positions "\\$(\\{[^}]*\\}|[A-Za-z_][A-Za-z0-9_]*)" s))
      (if (not m) (string-concatenate (reverse (cons s out)))
        (loop (substring s (cdar m) (string-length s)) (cons (let* ((n (substring s (caadr m) (cdadr m))) (p (assoc (if (char=? (string-ref n 0) #\{) (substring n 1 (- (string-length n) 1)) n) names))) (if p (cdr p) "")) (cons (substring s 0 (caar m)) out)))))))
(def trailers "(?:^|\n\n)(?:[A-Za-z0-9-]+: [^\n]+\n?)+$")
(def (whole-setting name default) (let (n (string->number (setting name ""))) (if (exact-integer? n) n default)))
;; what the commits say, oldest first, up to a size (-1: all of it); the first often begins with the title
(def (said-in directory commits title)
  (let (most (whole-setting "repository.pull-request.DEFAULT_MERGE_MESSAGE_SIZE" 5120))
    (let loop ((l commits) (first? #t) (left most) (out []))
      (if (or (null? l) (and (>= most 0) (<= left 0))) (string-concatenate (reverse out))
        (let* ((s (commit-message (read-commit directory (car l)))) (s (if (and first? (string-prefix? title s)) (substring s (string-length title) (string-length s)) s)) (s (if (and (>= most 0) (> (string-length s) left)) (string-append (substring s 0 left) "...") s)))
          (loop (cdr l) #f (- left (string-length s) 1) (cons (string-append s "\n") out)))))))
(def (squash-messages directory i pr commits)
  (let* ((poster (user-by-id (hash-ref i 'poster_id))) (mine (if poster (signature poster) "")) (limit (let (n (whole-setting "repository.pull-request.DEFAULT_MERGE_MESSAGE_COMMITS_LIMIT" 50)) (if (< n 0) 1000 (min n 1000)))) (all commits) (commits (first-of all limit))
         (others (if (and (> (length all) limit) (setting-on? "repository.pull-request.DEFAULT_MERGE_MESSAGE_ALL_AUTHORS" #f)) (list-tail (first-of all 1000) limit) [])) ; whose names are wanted, but not their words
         (messages? (setting-on? "repository.pull-request.POPULATE_SQUASH_COMMENT_WITH_COMMIT_MESSAGES" #f)) (s (if messages? "" (string-trim (text (hash-ref i 'content))))) (head (if (string=? s "") "" (string-append s (if (rx-find trailers s) "\n" "\n\n")))))
    (load-commits! directory (append commits others))
    (let loop ((l (append (reverse commits) others)) (seen []) (out []))
      (if (null? l) (string-concatenate (cons* (if messages? (said-in directory (reverse commits) (text (hash-ref i 'name))) head) (map (lambda (a) (string-append "Co-authored-by: " a "\n")) (reverse out))))
        (let* ((c (read-commit directory (car l))) (a (string-append (commit-author-name c) " <" (commit-author-email c) ">")) (u (and (not (member a seen)) (not (string=? a mine)) (author c))))
          (loop (cdr l) (cons a seen) (if (or (member a seen) (string=? a mine) (and u poster (eqv? (field u 'ID []) (hash-ref poster 'id)))) out (cons a out))))))))

;;; Reviews and what they say about lines

(def (review-object r)
  (let (original (text (hash-ref r 'original_author)))
    (new-object 'Review 'ID (hash-ref r 'id) 'Type (hash-ref r 'type) 'Reviewer (user-or-ghost (hash-ref r 'reviewer_id)) 'ReviewerID (hash-ref r 'reviewer_id) 'ReviewerTeamID (count-of (hash-ref r 'reviewer_team_id)) 'OriginalAuthor original 'Dismissed (on? (hash-ref r 'dismissed)) 'Stale (on? (hash-ref r 'stale)) 'HTMLTypeColorName (review-colour (hash-ref r 'type) (on? (hash-ref r 'stale))) 'Official (on? (hash-ref r 'official))
      'CommitID (text (hash-ref r 'commit_id)) 'Content (text (hash-ref r 'content)) 'CodeComments (void) 'CreatedUnix (hash-ref r 'created_unix) 'UpdatedUnix (hash-ref r 'updated_unix))))
(def (review-colour type stale?) (case type ((1) (if stale? "yellow" "green")) ((3) "red") ((4) "yellow") (else "grey")))
(def (review-by-id id) (and id (> id 0) (let (r (row "SELECT * FROM review WHERE id = ?" id)) (and r (review-object r)))))

;; comments on lines: those of one review, or (review #f) all someone may see. Pending ones are their writer's alone.
(def (line-comments issue rq repo owner names review outdated?)
  (let* ((me (if (rq-user rq) (hash-ref (rq-user rq) 'id) 0)) (knows? (knows-members? (rq-user rq) owner)) (id (field issue 'ID [])) (config (make-hash-table)))
    (map (lambda (c)
           (let* ((k (comment-object c issue rq repo owner names)) (extra (count-of (hash-ref c 'extra_lines_count))) (line (count-of (hash-ref c 'line))))
             (for-each (lambda (n v) (set-field! k n v)) '(ExtraLinesCount UnsignedLine UnsignedDisplayLine DisplayLine DiffSide CodeCommentLink Review ShowRole)
                       [extra (abs line) (+ (abs line) extra) (if (< line 0) (- line extra) (+ line extra)) (if (< line 0) "previous" "proposed") (lambda _ (string-append (field issue 'Link []) "/files#" (field k 'HashTag []))) (or (hash-get config (hash-ref c 'review_id)) (let (r (or (review-by-id (hash-ref c 'review_id)) (void))) (hash-put! config (hash-ref c 'review_id) r) r))
                        (role-of repo owner (hash-ref c 'poster_id) issue (field k 'HasOriginalAuthor []) knows?)])
             k))
         (apply rows (string-append "SELECT comment.* FROM comment LEFT JOIN review ON review.id = comment.review_id WHERE comment.issue_id = ? AND comment.type = 21 AND (coalesce(review.type, 2) <> 0 OR review.reviewer_id = ?)" (if review " AND comment.review_id = ?" "") (if (or review outdated?) "" " AND comment.invalidated = 0") " ORDER BY comment.created_unix, comment.id")
                id me (if review [review] [])))))
(def (by key l)                             ; => ((key . items) …), in the order they came
  (let loop ((l l) (out [])) (if (null? l) (map (lambda (p) (cons (car p) (reverse (cdr p)))) (reverse out)) (let* ((k (key (car l))) (p (assoc k out))) (loop (cdr l) (if p (map (lambda (q) (if (eq? q p) (cons k (cons (car l) (cdr q))) q)) out) (cons (cons k [(car l)]) out)))))))
(def (table-of pairs) (let (t (make-hash-table)) (for-each (lambda (p) (hash-put! t (if (string? (car p)) (string->symbol (car p)) (car p)) (cdr p))) pairs) t))
(define-helper! "CommentMustAsDiff"
  (lambda (ctx c)
    (let (files (with-catch (lambda (_) []) (lambda () (read-patch (field c 'Patch [])))))
      (if (or (null? files) (null? (dfile-sections (car files)))) (void) (new-object 'Diff 'Files [(file-object (car files) #f #f (delay 0) (delay 0) (make-budget 1))])))))

;;; The conversation

(def (pushed-commits! c directory repo-id)
  (let* ((t (with-catch (lambda (_) #f) (lambda () (string->json (field c 'Content []) (JSONReadOptions object-as-hash: #t))))) (get (lambda (k) (and (hash-table? t) (or (hash-get t k) (hash-get t (symbol->string k)))))) (ids (let (l (get 'commit_ids)) (if (list? l) (filter object-id? l) []))) (force? (eq? #t (get 'is_force_push))))
    (set-field! c 'IsForcePush force?)
    (if (and force? (= (length ids) 2)) (begin (set-field! c 'OldCommit (car ids)) (set-field! c 'NewCommit (cadr ids)) (set-field! c 'Commits (map (lambda (_) (new-object 'SignCommitWithStatuses 'Status (void) 'Statuses [])) ids)))
      (let (l (listed directory repo-id ids)) (set-field! c 'Commits l) (set-field! c 'CommitsNum (length l))))))

;; who may ask for reviews (CanDoerChangeReviewRequests): who opened it, the repository's owner, collaborators, teams that see its pull requests
(def (asks-reviewers? me repo poster)
  (let (id (hash-ref repo 'id))
    (or (eqv? me poster) (eqv? me (hash-ref repo 'owner_id)) (value "SELECT id FROM collaboration WHERE repo_id = ? AND user_id = ?" id me)
        (value "SELECT team.id FROM team JOIN team_repo ON team_repo.team_id = team.id JOIN team_user ON team_user.team_id = team.id JOIN team_unit ON team_unit.team_id = team.id WHERE team.org_id = ? AND team_repo.repo_id = ? AND team_user.uid = ? AND team.authorize >= 1 AND team_unit.type = 3 AND team_unit.access_mode > 0 LIMIT 1" (hash-ref repo 'owner_id) id me))))
;; which teams have a repository is for its organisation's members and the repository's administrators
(def (knows-teams? u repo) (and u (or (member-of? (hash-ref u 'id) (hash-ref repo 'owner_id)) (at-least? (mode-of u (hash-ref repo 'id)) 3)) #t))
;; of a list of people (`user`), for who isn't one of those: without who hides that they are a member, or hides altogether. => text and values
(def (people-told u repo knows?)
  (if knows? (values "" [])
    (values (string-append " AND user.id NOT IN (SELECT uid FROM org_user WHERE org_id = ? AND is_public = 0) AND (user.visibility <> 2 OR user.id = ?"
                           " OR EXISTS (SELECT 1 FROM collaboration WHERE collaboration.repo_id = ? AND collaboration.user_id = ?))") ; who works there with them sees them
            (let (me (if u (hash-ref u 'id) 0)) [(hash-ref repo 'owner_id) me (hash-ref repo 'id) me]))))
(def (reviewers! rq repo i pr issue)
  (let*-values (((u) (rq-user rq)) ((knows?) (knows-teams? u repo)) ((told whom) (people-told u repo knows?)))
  (let* ((id (hash-ref i 'id)) (me (and u (hash-ref u 'id))) (poster (hash-ref i 'poster_id)) (choose? (and u (asks-reviewers? me repo poster) #t))
         (reviews (append (rows "SELECT * FROM review WHERE id IN (SELECT max(id) FROM review WHERE issue_id = ? AND reviewer_team_id = 0 AND type IN (1, 3, 4) AND dismissed = 0 AND original_author_id = 0 GROUP BY issue_id, reviewer_id) ORDER BY updated_unix" id)
                          (rows "SELECT * FROM review WHERE id IN (SELECT max(id) FROM review WHERE issue_id = ? AND reviewer_team_id <> 0 AND original_author_id = 0 GROUP BY issue_id, reviewer_team_id) ORDER BY updated_unix" id)))
         (chosen (map (lambda (r) (let* ((team (count-of (hash-ref r 'reviewer_team_id))) (request? (eqv? (hash-ref r 'type) 4)) (t (and (> team 0) (row "SELECT * FROM team WHERE id = ?" team))))
                                    (new-object 'Reviewer 'IsTeam (> team 0) 'Checked request? 'CanChange (or choose? (and request? (eqv? me (hash-ref r 'reviewer_id)))) 'ItemID (if (> team 0) (- team) (hash-ref r 'reviewer_id)) 'Review (review-object r)
                                      'User (if (> team 0) (void) (user-or-ghost (hash-ref r 'reviewer_id))) 'Team (if t (new-object 'Team 'ID team 'Name (hash-ref t 'name)) (void)))))
                      reviews))
         (owner (user-by-id (hash-ref repo 'owner_id))) (single? (not (organization? owner))) (private? (or (on? (hash-ref repo 'is_private)) (eqv? (hash-ref owner 'visibility) 2)))
         (others (if choose? (apply rows (string-append "SELECT * FROM user WHERE is_active = 1 AND id <> ? AND (id IN (SELECT user_id FROM access WHERE repo_id = ? AND mode >= 1)" (cond ((not private?) " OR id IN (SELECT user_id FROM watch WHERE repo_id = ? AND watch_selection_pull_requests = 1) OR id IN (SELECT uid FROM org_user WHERE org_id = ?)") (single? " OR id = ? OR id = ?") (else " AND ? = ?")) ")" told " ORDER BY name")
                                   poster (hash-ref repo 'id) (if private? (hash-ref repo 'owner_id) (hash-ref repo 'id)) (hash-ref repo 'owner_id) whom) [])))
    (put! rq 'CanChooseReviewer choose? 'OriginalReviews (map review-object (rows "SELECT * FROM review WHERE id IN (SELECT max(id) FROM review WHERE issue_id = ? AND reviewer_team_id = 0 AND type IN (1, 3, 4) AND original_author_id <> 0 GROUP BY issue_id, original_author_id) ORDER BY updated_unix" id)) 'PullReviewers chosen
      'TeamReviewers (if choose? (append (filter (lambda (r) (field r 'IsTeam [])) chosen)
                                         (filter-map (lambda (t) (and (not (ormap (lambda (r) (eqv? (field r 'ItemID []) (- (hash-ref t 'id)))) chosen)) (new-object 'Reviewer 'IsTeam #t 'Checked #f 'CanChange #t 'ItemID (- (hash-ref t 'id)) 'User (void) 'Team (new-object 'Team 'ID (hash-ref t 'id) 'Name (hash-ref t 'name)) 'Review (void))))
                                                     (if (not knows?) [] (rows "SELECT DISTINCT team.* FROM team JOIN team_repo ON team_repo.team_id = team.id JOIN user o ON o.id = team.org_id WHERE team.org_id = ? AND o.type = 1 AND team_repo.repo_id = ? AND team.authorize >= 1 ORDER BY team.name" (hash-ref repo 'owner_id) (hash-ref repo 'id))))) [])
      'Reviewers (if choose? (append (filter (lambda (r) (not (field r 'IsTeam []))) chosen)
                                     (filter-map (lambda (o) (and (not (ormap (lambda (r) (eqv? (field r 'ItemID []) (hash-ref o 'id))) chosen)) (new-object 'Reviewer 'IsTeam #f 'Checked #f 'CanChange #t 'ItemID (hash-ref o 'id) 'User (user-object o) 'Team (void) 'Review (void)))) others)) [])))))

(def styles '((AllowMerge . "merge") (AllowRebase . "rebase") (AllowRebaseMerge . "rebase-merge") (AllowSquash . "squash") (AllowFastForwardOnly . "fast-forward-only") (AllowManualMerge . "manually-merged")))
(def (style-allowed? config key) (config-on? config key (not (memq key '(AllowFastForwardOnly AllowManualMerge)))))
(def (text-of-config t k default) (let (v (or (hash-get t k) (hash-get t (symbol->string k)))) (if (and (string? v) (not (string=? v ""))) v default)))
(def (default-style config) (let* ((d (text-of-config config 'DefaultMergeStyle "merge")) (p (find (lambda (p) (string=? (cdr p) d)) styles))) (if (and p (style-allowed? config (car p))) d (let (p (find (lambda (p) (style-allowed? config (car p))) styles)) (if p (cdr p) "")))))

(def (conversation! rq repo o mode directory refs i issue comments)
  (let* ((found (assign-pull! rq repo o mode directory refs i issue)) (pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (hash-ref i 'id))) (u (rq-user rq)) (owner (user-by-id (hash-ref repo 'owner_id))) (names (reference-names repo u directory)) (config (unit-config repo 3)) (style (default-style config)) (merged? (on? (hash-ref pr 'has_merged)))
         (home (branch-commit directory (text (hash-ref repo 'default_branch)))) (head-repo (repo-by-id (hash-ref pr 'head_repo_id))) (head-branch (text (hash-ref pr 'head_branch))) (branch-at (and head-repo (not (agit? pr)) (head-now pr)))
         (deletable? (and u branch-at (not (equal? head-branch (hash-ref head-repo 'default_branch))) (may-write-code? u (hash-ref head-repo 'id)) (not (rule-for (hash-ref head-repo 'id) head-branch))
                          (or (not merged?) (not (value "SELECT p.id FROM pull_request p JOIN issue i ON i.id = p.issue_id WHERE p.head_repo_id = ? AND p.head_branch = ? AND p.has_merged = 0 AND i.is_closed = 0 LIMIT 1" (hash-ref head-repo 'id) head-branch))))))
    (for-each (lambda (c)
                (case (field c 'Type [])
                  ((29) (pushed-commits! c directory (hash-ref repo 'id)))
                  ((22 32)
                   (let (r (or (review-by-id (field c 'ReviewID [])) (new-object 'Review 'ID 0 'Type 2 'Dismissed #f 'CodeComments (void) 'OriginalAuthor "" 'Reviewer (field c 'Poster []))))
                     (when (> (field r 'ID []) 0) (set-field! r 'CodeComments (table-of (map (lambda (p) (cons (car p) (table-of (by (cut field <> 'DisplayLine []) (cdr p))))) (by (cut field <> 'TreePath []) (line-comments issue rq repo owner names (field r 'ID []) #t))))))
                     (set-field! c 'Review r)))))
              comments)
    (reviewers! rq repo i pr issue)
    (let-values (((message body) (merge-message repo i pr directory home style for: u)) ((squash squash-body) (merge-message repo i pr directory home "squash" for: u)))
      (put! rq 'PageIsPullConversation #t 'DefaultMergeMessage message 'DefaultMergeBody body 'DefaultSquashMergeMessage squash 'DefaultSquashMergeBody squash-body))
    (set-field! o 'MustGetUnit
      (lambda _ (new-object 'RepoUnit 'PullRequestsConfig
                  (apply new-object 'PullRequestsConfig (append (append-map* (lambda (p) [(car p) (style-allowed? config (car p))]) styles) ['DefaultDeleteBranchAfterMerge (config-on? config 'DefaultDeleteBranchAfterMerge #f) 'AllowRebaseUpdate (config-on? config 'AllowRebaseUpdate #t)])))))
    (def will? (and u (signs-merge? u directory (rule-of pr) (hash-ref i (quote id)) (branch-commit directory (text (hash-ref pr 'base_branch))) (commit-id directory (head-ref pr)))))
    (put! rq 'AllowMerge (may-merge? u pr) 'MergeStyle style 'UpdateStyle (text-of-config config 'DefaultUpdateStyle "merge") 'AutodetectManualMerge (config-on? config 'AutodetectManualMerge #f) 'ShowMergeInstructions #t 'WillSign (eq? will? #t) 'SigningKey (if (eq? will? #t) (own-id (own-key)) "") 'WontSignReason (cond ((not u) "not_signed_in") ((eq? will? #t) "") (else (symbol->string will?))) 'IsPullBranchDeletable deletable? 'StillCanManualMerge (and u (not merged?) (not (on? (hash-ref i 'is_closed))) (not (memv (hash-ref pr 'status) '(1 2))) (not (work-in-progress (text (hash-ref i 'name)))) (may-merge? u pr) (style-allowed? config 'AllowManualMerge))
      'CanWriteToHeadRepo (and u head-repo (may-write-code? u (hash-ref head-repo 'id))) 'DisableStatusChange (or merged? (and (eq? #t (hash-get (rq-data rq) 'IsPullRequestBroken)) (on? (hash-ref i 'is_closed)))))
    (let (plan (row "SELECT * FROM pull_auto_merge WHERE pull_id = ? AND doer_id IN (SELECT id FROM user)" (hash-ref pr 'id)))
      (put! rq 'HasPendingPullRequestMerge (and plan #t)
        'PendingPullRequestMerge (if plan (new-object 'AutoMerge 'ID (hash-ref plan 'id) 'DoerID (hash-ref plan 'doer_id) 'Doer (user-object (user-by-id (hash-ref plan 'doer_id))) 'MergeStyle (text (hash-ref plan 'merge_style)) 'Message (text (hash-ref plan 'message)) 'CreatedUnix (hash-ref plan 'created_unix)) (void))))
    (rule! rq repo pr)
    (when (hash-get (rq-data rq) 'CanWriteToHeadRepo) (put! rq 'DeleteBranchLink (string-append (field issue 'Link []) "/cleanup")))
    (put! rq 'PullRequestPosterIsNotTrustedWithActions #f 'SomePullRequestRunsNeedApproval #f)))
(pull-details! conversation!)

;;; Its commits and files

(pull-download
 (lambda (rq directory i kind)
   (let* ((pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (hash-ref i 'id))) (base (commit-id directory (text (hash-ref pr 'merge_base)))) (head (commit-id directory (head-ref pr))) (safe '("--no-ext-diff" "--no-textconv")))
     (if (not (and base head)) (not-found rq)
       (git-answer rq directory (cond ((equal? kind "patch") ["format-patch" "--no-ext-diff" "--binary" "--stdout" (string-append base "..." head)])
                                      ((flag-of rq "binary") (append ["diff" "-p" "--binary" "--histogram"] safe [base head])) (else (append ["diff" "-p"] safe [base head]))))))))

(def (pull-page handler)
  (lambda (rq repo o mode directory refs i rest)
    (if (not (on? (hash-ref i 'is_pull))) (redirect (issue-link repo (hash-ref i 'index) #f))
      (let (issue (issue-object i repo o))
        (when (and (rq-user rq) (not (member "reviews" rest))) (read-by! (hash-ref (rq-user rq) 'id) i))
        (assign-ref! rq repo o mode directory refs 'branch (field o 'DefaultBranch []) (branch-commit directory (field o 'DefaultBranch [])) [])
        (handler rq repo o mode directory refs i issue rest)))))
(define-one-issue-page! "commits"
  (pull-page
   (lambda (rq repo o mode directory refs i issue rest)
     (set-view! rq)
     (let (f (assign-pull! rq repo o mode directory refs i issue))
       (cond
        ((not f) (not-found rq))
        ((equal? rest '("list")) ((hash-get one-issue-pages "commits-list") rq repo o mode directory refs i []))
        ((null? rest) (put! rq 'PageIsPullCommits #t 'Commits (listed directory (hash-ref repo 'id) (found-commits f)) 'CommitCount (length (found-commits f)) 'Username (hash-ref repo 'owner_name) 'Reponame (hash-ref repo 'name)) (page rq 200 "repo/pulls/commits"))
        ((and (null? (cdr rest)) (member (car rest) (found-commits f))) (files-page rq repo o mode directory i issue f (car rest) (car rest) #t))
        (else (not-found rq)))))))
(define-one-issue-page! "files"
  (pull-page
   (lambda (rq repo o mode directory refs i issue rest)
     (set-view! rq)
     (let* ((f (assign-pull! rq repo o mode directory refs i issue)) (known (lambda (id) (and (member id (found-commits f)) id))) (range (and f (pair? rest) (null? (cdr rest)) (rx-find "^([0-9a-f]{4,64})(?:\\.\\.([0-9a-f]{4,64}))?$" (car rest)))))
       (cond
        ((not f) (not-found rq))
        ((null? rest) (files-page rq repo o mode directory i issue f (found-base f) (found-head f) #f))
        ((equal? rest '("reviews" "new_comment")) (if (rq-user rq) (new-remark rq repo i issue f) (not-found rq)))
        ((and range (caddr range) (known (cadr range)) (known (caddr range))) (files-page rq repo o mode directory i issue f (cadr range) (caddr range) 'range))
        ((and range (not (caddr range)) (known (cadr range))) (files-page rq repo o mode directory i issue f (found-base f) (cadr range) 'range))
        (else (not-found rq)))))))

;; a file's changes, line by line
(def (lines-of-diff directory before after path)
  (let (s (or (git-text directory "--literal-pathspecs" "diff" "--no-ext-diff" "--no-textconv" "-M" before after "--" path) "")) (string-split (if (string-suffix? "\n" s) (substring s 0 (- (string-length s) 1)) s) #\newline)))

;; where the last line of a remark is at a commit: (path . line, below 0 on the old side), 'gone when what it is about has
;; changed since, #f when git can't say (ResolveCurrentLine, CheckLineRangeValid)
(def (place-now directory from path line extra patch to)
  (and (object-id? from) (object-id? to) (not (zero? line))
       (let (n (abs line))
         (cond
          ((and (< line 0) (string=? patch "")) 'gone) ; an old remark without its lines (made before Forgejo kept them): Forgejo shows none either
          ((< line 0) (let (at (still-there (lines-of-diff directory from to path) (+ n extra) (last-of (string-split patch #\newline)))) (if at (cons path (- at)) 'gone)))
          ((string=? from to) (cons path (+ n extra)))
          (else
           (remembered [directory 'place from path line extra patch to]
             (lambda ()
               (let* ((s (git-text directory "blame" "--reverse" (string-append from ".." to) "-L" (string-append (number->string n) "," (number->string (+ n extra))) "-p" "--" path)) (l (if s (string-split s #\newline) []))
                      (found (filter-map (lambda (x) (let (m (rx-find "^([0-9a-f]{40,64}) ([0-9]+) ([0-9]+)" x)) (and m [(string->number (cadddr m)) (cadr m) (string->number (caddr m))]))) l)) (first (assv n found)) (name (find (lambda (x) (string-prefix? "filename " x)) l)) (path (if name (substring name 9 (string-length name)) path)))
                 (cond ((not first) #f) ((not (string=? (cadr first) to)) 'gone) ((or (zero? extra) (range-kept? directory path n extra (caddr first) patch to found)) (cons path (+ (caddr first) extra))) (else 'gone))))))))))
(def (last-of l) (if (null? (cdr l)) (car l) (last-of (cdr l))))
(def (hunk-start s at) (let (m (rx-find "^@@ -([0-9]+)(?:,[0-9]+)? \\+([0-9]+)(?:,[0-9]+)? @@" s)) (and m (string->number (list-ref m at)))))
;; the old line n in a diff, if it still reads as it did
(def (still-there lines n was)
  (let loop ((l lines) (left #f))
    (and (pair? l)
         (let (s (car l))
           (cond ((and (string-prefix? "@@" s) (hunk-start s 1)) => (lambda (at) (loop (cdr l) at))) ((or (not left) (string-prefix? "+" s) (string-prefix? "\\" s)) (loop (cdr l) left)) ((= left n) (and (string=? s was) left)) (else (loop (cdr l) (+ left 1))))))))
(def (new-side patch)                       ; ((line . text) …) of a hunk's new side
  (let loop ((l (string-split patch #\newline)) (at #f) (out []))
    (if (null? l) out
      (let (s (car l))
        (cond ((and (string-prefix? "@@" s) (hunk-start s 2)) => (lambda (at) (loop (cdr l) at out))) ((or (not at) (string=? s "") (memv (string-ref s 0) '(#\- #\\))) (loop (cdr l) at out)) (else (loop (cdr l) (+ at 1) (cons (cons at (substring s 1 (string-length s))) out))))))))
;; do the other lines of a range still follow its first, which is now line `at`
(def (range-kept? directory path n extra at patch to found)
  (let* ((was (new-side patch)) (e (entry-at directory to (string-split path #\/))) (now (if (and e (equal? (entry-type e) "blob") (< (or (entry-size e) 0) 8388608)) (list->vector (string-split (text-of (blob directory e)) #\newline)) (vector))) (is (lambda (k) (and (<= 1 k (vector-length now)) (vector-ref now (- k 1))))) (said (lambda (k) (let (p (assv k was)) (and p (cdr p))))) (all (iota extra 1)))
    (if (and (said n) (equal? (said n) (is at)) (andmap (lambda (i) (and (said (+ n i)) (is (+ at i)))) all)) (andmap (lambda (i) (string=? (said (+ n i)) (is (+ at i)))) all)
      (andmap (lambda (i) (let (f (assv (+ n i) found)) (or (not f) (not (string=? (cadr f) to)) (= (caddr f) (+ at i))))) all))))

;; the form for a remark on a line
(def (new-remark rq repo i issue f)
  (let* ((u (rq-user rq)) (pending (row "SELECT * FROM review WHERE issue_id = ? AND reviewer_id = ? AND type = 0 ORDER BY id LIMIT 1" (hash-ref i 'id) (hash-ref u 'id))) (asked (lambda (name otherwise) (let (s (query rq name)) (if (object-id? s) s otherwise)))))
    (put! rq 'PageIsPullFiles #t 'Issue issue 'CurrentReview (if pending (review-object pending) (void)) 'AfterCommitID (asked "after_commit_id" (found-head f)) 'BeforeCommitID (asked "before_commit_id" (found-base f)))
    (upload-context! rq (repo-link repo) (hash-ref i 'index))
    (page rq 200 "repo/diff/new_comment")))

;;; Which files someone has seen (models/pull/review_state.go): for each commit looked at, name => 0 not, 1 changed since, 2 seen

(def (seen-states r)                        ; ((name . state) …)
  (let (t (and r (with-catch (lambda (_) #f) (lambda () (string->json (text (hash-ref r 'updated_files)) (JSONReadOptions object-as-hash: #t))))))
    (if (hash-table? t) (map (lambda (p) (cons (if (symbol? (car p)) (symbol->string (car p)) (car p)) (cdr p))) (hash->list t)) [])))
(def (now-seen! user pull commit states)
  (let* ((of "SELECT * FROM review_state WHERE user_id = ? AND pull_id = ?") (here (row (string-append of " AND commit_sha = ?") user pull commit)) (before (or here (row (string-append of " ORDER BY updated_unix DESC, id DESC LIMIT 1") user pull))) (t (make-hash-table)))
    (for-each (lambda (p) (hash-put! t (string->symbol (car p)) (cdr p))) (append (seen-states before) states))
    (if here (run! "UPDATE review_state SET updated_files = ?, updated_unix = ? WHERE id = ?" (go-json t) (current-seconds) (hash-ref here 'id))
      (run! "INSERT INTO review_state (user_id, pull_id, commit_sha, updated_files, updated_unix) VALUES (?, ?, ?, ?, ?)" user pull commit (go-json t) (current-seconds)))))
;; => how many are seen
(def (mark-seen! rq u pr directory to files all?)
  (let* ((r (and u (row "SELECT * FROM review_state WHERE user_id = ? AND pull_id = ? ORDER BY updated_unix DESC, id DESC LIMIT 1" (hash-ref u 'id) (hash-ref pr 'id)))) (states (seen-states r)) (state (lambda (name) (let (p (assoc name states)) (if p (cdr p) 0)))) (metadata (data rq 'DiffFileMetadata)))
    (when (and r all? (pair? states))
      (let* ((from (text (hash-ref r 'commit_sha))) (since (if (or (not (object-id? from)) (string=? from to)) [] (or (remembered [directory 'changed from to] (lambda () (let (s (git-text directory "diff" "--name-only" "-z" from to "--")) (and s (string-split s #\nul))))) [])))
             (changed (filter-map (lambda (f) (let* ((name (field f 'Name [])) (s (state name))) (cond ((eqv? s 1) (set-field! f 'HasChangedSinceLastReview #t) #f) ((member name since) (set-field! f 'HasChangedSinceLastReview #t) (cons name 1)) (else (when (eqv? s 2) (set-field! f 'IsViewed #t) (set-field! f 'ShouldBeHidden #t)) #f)))) files)))
        (when (pair? changed) (now-seen! (hash-ref u 'id) (hash-ref pr 'id) from changed) (set! states (append changed states)))))
    (for-each (lambda (m) (set-field! m 'IsViewed (eqv? 2 (state (field m 'Name []))))) metadata)
    (length (filter (lambda (m) (field m 'IsViewed [])) metadata))))

;; one?: #t one commit, 'range some of them, #f all
(def (files-page rq repo o mode directory i issue f from to one?)
  (let* ((u (rq-user rq)) (owner (user-by-id (hash-ref repo 'owner_id))) (names (reference-names repo u directory)) (sums (hash-ref (rq-data rq) 'Diff (void))) (outdated? (show-outdated! rq)) (pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (hash-ref i 'id))) (link (field issue 'Link []))
         (after (member to (found-commits f))) (previous (if (and after (pair? (cdr after))) (cadr after) #f)) (from (if (eq? one? #t) (or previous (found-base f)) from)) (next (let loop ((l (found-commits f)) (last #f)) (cond ((null? l) #f) ((string=? (car l) to) last) (else (loop (cdr l) (car l))))))
         (files (assign-diff! rq repo directory from to)) (said (by caar (filter-map (lambda (k) (let (at (or (place-now directory (field k 'CommitSHA []) (field k 'TreePath []) (field k 'Line []) (field k 'ExtraLinesCount []) (field k 'Patch []) to) (cons (field k 'TreePath []) (field k 'DisplayLine [])))) (and (pair? at) (cons at k)))) (line-comments issue rq repo owner names #f outdated?)))) (pending (and u (row "SELECT * FROM review WHERE issue_id = ? AND reviewer_id = ? AND type = 0 ORDER BY id DESC LIMIT 1" (hash-ref i 'id) (hash-ref u 'id)))))
    (for-each
     (lambda (file)
       (let (here (assoc (field file 'Name []) said))
         (when here
           (let (lines (map (lambda (p) (cons (car p) (map cdr (cdr p)))) (by cdar (cdr here))))
             (for-each (lambda (section)
                         (for-each (lambda (line)
                                     (let (at (lambda (n) (let (p (and (not (zero? n)) (assoc n lines))) (if p (map cdr (by (cut field <> 'ReviewID []) (cdr p))) []))))
                                       (let (l (append (at (- (field line 'LeftIdx []))) (at (field line 'RightIdx [])))) (when (pair? l) (set-field! line 'Conversations l) (set-field! line 'GetCommentSide (field (caar l) 'DiffSide [])) (set-field! line 'CanComment #f)))))
                                   (field section 'Lines [])))
                       (field file 'Sections []))))))
     files)
    (let* ((rule (rule-of pr)) (kept (if rule (file-patterns rule 'protected_file_patterns) [])))
      (when (pair? kept) (for-each (lambda (file) (when (fits-one? kept (field file 'Name [])) (set-field! file 'IsProtected #t))) files)))
    (put! rq 'PageIsPullFiles #t 'IsShowingOnlySingleCommit (eq? one? #t) 'IsShowingAllCommits (not one?) 'BeforeCommitID from 'ShowOutdatedComments outdated? 'CurrentReview (if pending (review-object pending) (void)) 'Assignees (repo-assignees repo u) 'SourceRepoLink "" 'HeadBranchIsEditable #f
      'PendingCodeCommentNumber (if pending (value "SELECT count(*) FROM comment WHERE type = 21 AND review_id = ?" (hash-ref pending 'id)) 0) 'Participants (participants-of issue (map (lambda (c) (new-object 'Comment 'Type 0 'Poster (user-or-ghost (hash-ref c 'poster_id)))) (rows "SELECT poster_id FROM comment WHERE issue_id = ? AND type IN (0, 21, 22, 29, 32) GROUP BY poster_id ORDER BY min(id)" (hash-ref i 'id)))))
    (put! rq 'NumParticipants (length (data rq 'Participants))) (team-mentions! rq repo)
    (let (head-repo (repo-by-id (hash-ref pr 'head_repo_id)))
      (when (and u head-repo (not (on? (hash-ref pr 'has_merged)))) (put! rq 'HeadBranchIsEditable (may-write-head? u pr) 'SourceRepoLink (repo-link head-repo))))
    (upload-context! rq (repo-link repo) (hash-ref i 'index))
    (let (seen (mark-seen! rq u pr directory to files (not one?)))
      (set-field! (data rq 'DiffMetadata) 'NumberOfViewedFiles seen)
      (hash-put! (rq-page-data rq) 'prReview (go-map 'numberOfFiles (field (data rq 'DiffMetadata) 'TotalNumberOfFiles []) 'numberOfViewedFiles seen)))
    (when (eq? one? #t)
      (let (c (read-commit directory to))
        (put! rq 'CommitID to 'Commit (known-commit to c repo) 'Author (or (author c) (void)) 'Verification (verification-of-row repo c)) (put-statuses! rq to 'CommitStatus 'CommitStatuses)
        (when previous (put! rq 'PrevCommitLink (string-append link "/commits/" previous))) (when next (put! rq 'NextCommitLink (string-append link "/commits/" next))) (note! rq directory to)))
    (page rq 200 "repo/pulls/files")))

;; what modules above this one put on the page of a pull request: (rq repo mode pr)
(def pull-extras []) (def (on-pull-page! f) (set! pull-extras (cons f pull-extras)))
