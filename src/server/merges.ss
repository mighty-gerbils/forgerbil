;;; merges.ss: opening pull requests from a comparison of branches, merging them, and what else changes them
;;; (routers/web/repo/compare.go, pull.go, services/pull/merge*.go, update*.go). A merge is made of git's objects in the
;;; repository itself, without a checkout, and only then the branch moves: when it moved in between, nothing happened.
(import "../text/lists" (only-in "projects" project-by-id why-not-into) :std/io :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "events" "git" "model" "protection" "web" "own-key" "will-sign" (only-in "signatures" trust-model) "repo" "markup" "commits" "issues" "issue-view" "issue-write" "issue-forms" (only-in "templates" pull-places) "pulls" "pushes" "holding")
(export remark-on! note-form who-owns let-in! make-compared merged-tree with-details compare-names compared-base compared-head with-both branches-of git-fed identity commit! new-commit! move-branch! delete-branch! merge! unplan! look-at-plans! delete-merged-branch! update! set-target! compared-between pull-between open-pull! compared-same? compared-base-kind compared-head-kind compared-head-repo)

;;; git's objects

;; what a git command says that reads input; #f when it refuses
(def (git-fed directory arguments input env)
  (let-values (((code out _) (whole-git directory arguments give: (lambda ((stdin : Writer)) (let (b (if (string? input) (string->utf8 input) input)) (stdin.write b 0 (u8vector-length b)))) env: env)))
    (and (eqv? code 0) (text-of out))))
;; (name . address) as a commit has them
;; what somebody writes beside a commit, in refs/notes/commits; message #f: away with it. => did git do it?
(def (remark-on! u directory commit message)
  (let (me (cons (hash-ref u 'name) (cdr (identity u))))
    (holding [directory]
      (lambda () (and (git-fed directory (cons "notes" (if message ["add" "-f" "-F" "-" commit] ["remove" commit])) (if message (string-append message "\n") "")
                        [(string-append "GIT_AUTHOR_NAME=" (car me)) (string-append "GIT_AUTHOR_EMAIL=" (cdr me)) (string-append "GIT_COMMITTER_NAME=" (car me)) (string-append "GIT_COMMITTER_EMAIL=" (cdr me))]) #t)))))
;; the forms of a commit's page: `rest` is what follows the commit's address; back: that address
(def (note-form rq u repo mode directory sha rest form back)
  (let (commit (and (can? mode repo 1 2) (rx-find "^[a-f0-9]{4,64}$" sha) (member rest '(("notes") ("notes" "remove"))) (commit-id directory sha)))
    (cond ((not (and commit (read-commit directory commit))) (not-found rq))
          ((remark-on! u directory commit (and (null? (cdr rest)) (form-value form "notes"))) (redirect (string-append back sha)))
          (else (plain 500 "git could not change this note.\n")))))
(def (identity u) (let (m (rx-find "^(.*) <([^<>]*)>$" (signature u))) (cons (cadr m) (caddr m))))
(def (commit! directory tree parents message author committer) ; => the new commit's id
  (let (at (string-append (number->string (now)) " +0000")) (new-commit! directory tree parents (or (git-fed directory ["stripspace"] message []) message) author committer at at)))
(def (new-commit! directory tree parents message author committer author-at committer-at) ; the message as it is; times: "seconds +0100"
  (let*-values (((k) (signing-with)) ((before after) (if k (sign-arguments k) (values [] [])))
         ((id) (git-fed directory (append before ["commit-tree" tree] after (append-map* (lambda (p) ["-p" p]) parents) ["-F" "-"]) message
                      [(if k (force sign-environment) []) ... (string-append "GIT_AUTHOR_NAME=" (car author)) (string-append "GIT_AUTHOR_EMAIL=" (cdr author)) (string-append "GIT_AUTHOR_DATE=" author-at) (string-append "GIT_COMMITTER_NAME=" (car committer)) (string-append "GIT_COMMITTER_EMAIL=" (cdr committer)) (string-append "GIT_COMMITTER_DATE=" committer-at)])))
    (let (id (and id (string-trim id))) (if (object-id? id) id (error "git could not make a commit")))))
(def (tree-of directory id) (commit-tree (read-commit directory id)))
(def (append-map* f l) (append-all (map f l)))

;; the commits of head that base hasn't, put on top of base one after another. A commit keeps all it says (also what this
;; server doesn't know, as jj's change-id) but its signature. What base has already under another id is left out. => (values id #f), or (values #f [the commit in conflict, git's words]).
;; Each takes git a moment, and nobody else changes the repository meanwhile: so for two minutes at most
(def (replayed directory base head committer)
  (def until (+ (now-in-seconds) 120))
  (let loop ((l (filter object-id? (string-split (or (git-text directory "rev-list" "--reverse" "--topo-order" "--no-merges" "--cherry-pick" "--right-only" (string-append base "..." head) "--") "") #\newline))) (onto base))
    (cond
     ((null? l) (values onto #f))
     ((> (now-in-seconds) until) (values #f [(car l) "These are too many commits to be rebased here. Rebase the branch yourself and push it."]))
     (else
      (let* ((c (read-commit directory (car l))) (parent (if (pair? (commit-parents c)) (car (commit-parents c)) #f)))
        (let-values (((tree files words) (if parent (merged-tree directory onto (car l) parent) (merged-tree directory onto (car l)))))
          (cond
           ((not tree) (values #f [(car l) words]))
           ((string=? tree (tree-of directory onto)) (loop (cdr l) onto))  ; it's there already
           (else (loop (cdr l) (rewritten! directory (car l) tree onto committer))))))))))
(def (rewritten! directory id tree parent committer)
  (let* ((b (git-bytes directory "cat-file" "commit" id)) (end (let loop ((i 0)) (if (and (= 10 (u8vector-ref b i)) (= 10 (u8vector-ref b (+ i 1)))) i (loop (+ i 1)))))
         (lines (let loop ((i 0) (start 0) (out [])) (cond ((= i end) (reverse (cons (subu8vector b start i) out))) ((= 10 (u8vector-ref b i)) (loop (+ i 1) (+ i 1) (cons (subu8vector b start i) out))) (else (loop (+ i 1) start out)))))
         (starts? (lambda (l word) (let (w (string->utf8 word)) (and (>= (u8vector-length l) (u8vector-length w)) (equal? (subu8vector l 0 (u8vector-length w)) w)))))
         (kept (let loop ((l lines) (dropping? #f) (out []))
                 (cond ((null? l) (reverse out)) ((starts? (car l) " ") (loop (cdr l) dropping? (if dropping? out (cons (car l) out))))
                       ((ormap (lambda (w) (starts? (car l) w)) '("tree " "parent " "gpgsig" "mergetag ")) (loop (cdr l) #t out))
                       ((starts? (car l) "committer ") (loop (cdr l) #f (cons (string->utf8 (string-append "committer " (car committer) " <" (cdr committer) "> " (number->string (now)) " +0000")) out)))
                       (else (loop (cdr l) #f (cons (car l) out))))))
         (line (lambda (l) (u8vector-append l (u8vector 10)))) (new (u8vector-concatenate (append (map line (append [(string->utf8 (string-append "tree " tree)) (string->utf8 (string-append "parent " parent))] kept)) [(subu8vector b (+ end 1) (u8vector-length b))])))
         (made (git-fed directory ["hash-object" "-t" "commit" "-w" "--stdin"] new [])) (made (and made (string-trim made))))
    (if (object-id? made) made (error "git could not rewrite a commit" id))))

;; => (values the commit the branch moves to, #f), or (values #f, why not)
(def (merged directory style base head message u poster (committer (identity u))) ; committer: this server, where it signs for whoever merges
  (let* ((me (identity u)) (joined (lambda (parents author head) (let-values (((tree files words) (merged-tree directory base head))) (if tree (values (commit! directory tree parents message author committer) #f) (values #f [#f words]))))))
    (cond
     ((string=? style "merge") (joined [base head] me head))
     ((string=? style "squash") (joined [base] (squash-author directory base head poster u) head))
     ((string=? style "fast-forward-only") (if (equal? (merge-base directory base head) base) (values head #f) (values #f 'diverged)))
     (else
      (let-values (((id why) (if (equal? (merge-base directory base head) base) (values head #f) (replayed directory base head me))))
        (cond ((not id) (values #f why)) ((string=? style "rebase") (values id #f)) (else (values (commit! directory (tree-of directory id) [base id] message me committer) #f))))))))
;; whoever opened the pull request, under the name of their own commits in it if there are any
(def (squash-author directory base head poster u)
  (let (ids (commits-between directory base head))
    (let (c (and poster (let (known (make-hash-table-string)) ; each address is looked up once
                          (ormap (lambda (c) (let* ((email (commit-author-email c)) (there? (hash-ref known email (void))) (his? (if (void? there?) (let* ((a (user-of-email email)) (his? (and a (eqv? (id-of a) (id-of poster))))) (hash-put! known email his?) his?) there?))) (and his? c)))
                                 (read-commits directory ids)))))
      (cond (c (cons (commit-author-name c) (commit-author-email c))) (else (identity (or poster u)))))))

(def (move-branch! u repo branch old new)   ; old #f: it must not be there; new #f: gone. => did it
  (let* ((directory (repo-path repo)) (ref (string-append "refs/heads/" branch)))
    (and (if new (git-text directory "update-ref" ref new (or old "")) (git-text directory "update-ref" "-d" ref old))
         (begin (after-push repo u) (later (lambda () (pushed! u repo [[ref old new]]))) #t))))

;;; Merging

(def (with-details rq key summary words)
  (fragment rq "base/alert_details" (go-map 'Message key 'Summary summary 'Details (string-append* (map (lambda (l) (string-append (html-text l) "<br>")) (string-split words #\newline))))))
(def (string-append* l) (string-concatenate l))
(def (conflict! rq why)
  (flash! rq "error"
          (if (car why) (with-details rq (tr "repo.pulls.rebase_conflict" (car why)) (tr "repo.pulls.rebase_conflict_summary") (cadr why))
            (with-details rq (tr "repo.pulls.merge_conflict") (tr "repo.pulls.merge_conflict_summary") (cadr why)))))
(def (planned pr) (row "SELECT * FROM pull_auto_merge WHERE pull_id = ?" (id-of pr)))
(def (amended directory id me repo i pr home) ; rebased: the last commit gets the words of REBASE_TEMPLATE.md, if there is one
  (let* ((c (read-commit directory id)) (said (commit-message c)) (n (string-index said #\newline)) (cut (or n (string-length said))))
    (let-values (((title body) (merge-message repo i pr directory home "rebase" (list (cons "CommitTitle" (string-trim (substring said 0 cut))) (cons "CommitBody" (string-trim (substring said cut (string-length said))))))))
      (let (words (git-fed directory ["stripspace"] (string-append title (if (string=? body "") "" (string-append "\n\n" body))) []))
        (if (or (string=? title "") (not words)) id
          (new-commit! directory (commit-tree c) (commit-parents c) words (cons (commit-author-name c) (commit-author-email c)) me (string-append (number->string (commit-author-time c)) " " (commit-author-zone c)) (string-append (number->string (now)) " +0000")))))))
;; it is in the branch already: somebody says so, and which commit it was. => #t, 'style or 'wrong-commit
(def (merged-by-hand! u repo i pr directory config id)
  (let* ((s (string-downcase (string-trim id))) (id (and (rx-find "^[0-9a-f]{4,64}$" s) (commit-id directory s))) (branch (branch-commit directory (text (hash-ref pr 'base_branch)))))
    (cond ((not (style-allowed? config 'AllowManualMerge)) 'style) ((not (and id branch (equal? (merge-base directory id branch) id))) 'wrong-commit)
          (else (let (at (commit-author-time (read-commit directory id))) (in-transaction (lambda () (now-merged! u repo i pr id branch id directory at: at how: 'by-hand)))) #t))))
;; a merge that a form or the API asks for; the repository is held meanwhile. may?: of the pull request's row, may u merge it. force?: an administrator wants it although a
;; rule of the branch isn't met. => #t, or why not: a text with what the rule misses, unsigned (it wants signed commits),
;; later?: only planned, for when the rule is met ('anew: also if it is planned already). id: which commit it was, for manually-merged. by-itself?: it was planned
;; The head is read first, then what was said about it: `move-head!` (pushes.ss) changes both at once, so approvals counted here are for this head or older ones, and then stale.
;; What the branch has beyond it nobody here has seen yet: 'head-moved, and it is brought.
;; merged closed not-allowed wip not-ready dependencies blocked style head-moved base-moved wrong-commit planned already, or [conflict commit words], the commit #f unless one was being rebased
(def (merge! u repo i directory style given more expected may? force? later: (later? #f) by-itself?: (by-itself? #f) delete-branch?: (delete-branch? #f) id: (id ""))
  (holding [directory] (lambda ()
  (let* ((head (let (pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (and pr (commit-id directory (head-ref pr))))) (i (issue-by-id (id-of i))) (pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (config (unit-config repo 3)) (known (find (lambda (s) (string=? (cdr s) style)) styles))
         (branch (text (hash-ref pr 'base_branch))) (base (branch-commit directory branch)) (home (branch-commit directory (text (hash-ref repo 'default_branch)))) (status (hash-ref pr 'status)) (rule (rule-of pr)))
    (cond
     ((on? (hash-ref pr 'has_merged)) 'merged) ((closed? i) 'closed) ((not (may? pr)) 'not-allowed) ((string=? style "manually-merged") (merged-by-hand! u repo i pr directory config id))
     ((work-in-progress (text (hash-ref i 'name))) 'wip) ((and by-itself? (not (planned pr))) 'not-ready)
     ((let (there (head-there pr)) (and there (not (equal? there head)))) (later (lambda () (catch-up! (id-of pr)))) 'head-moved)
     ((or (not (memv status '(2 5))) (not base) (not head)) 'not-ready)
     ((and rule (not later?) (not (and force? (may-skip-checks? u repo rule))) (merge-refusal directory repo rule pr base head (or (merge-base directory base head) base))) => values)
     ((and rule (on? (hash-ref rule 'require_signed_commits)) (not (string=? style "fast-forward-only")) (not (eq? #t (signs-merge? u directory rule (id-of i) base head)))) 'unsigned)
     ((open-dependencies? repo i) 'dependencies) ((blocked-here? u repo i) 'blocked) ((or (not known) (not (style-allowed? config (car known)))) 'style)
     ((and (eq? later? #t) (planned pr)) 'already)
     ((and (not (string=? expected "")) (not (string=? expected head))) 'head-moved)
     (else
      (let-values (((title _) (merge-message repo i pr directory home style)))
        (let* ((given (string-trim given)) (more (string-trim more)) (message (string-append (if (string=? given "") title given) (if (string=? more "") "" (string-append "\n\n" more)))))
          (if later? (if (plan! u repo i pr head style message delete-branch?) 'planned 'head-moved)
          (let*-values (((new why) (signed-as (signs-merge? u directory rule (id-of i) base head) (trust-model repo) (identity u) (lambda (committer) (merged directory style base head message u (user-by-id (hash-ref i 'poster_id)) committer))))
                        ((new) (if (and new (string=? style "rebase") (not (string=? new base)) (rebase-template? directory home)) (amended directory new (identity u) repo i pr home) new)))
            (cond
             ((eq? why 'diverged) 'not-ready) ((not new) (cons 'conflict why))
             ((and rule (on? (hash-ref rule 'require_signed_commits)) (unverified directory [new (string-append "^" base) "--"])) 'unsigned) ; also what comes in with it
             ((not (git-text directory "update-ref" (string-append "refs/heads/" branch) new base)) 'base-moved)
             (else
              (with-catch
               (lambda (e)                 ; the rows don't know of it: so the branch goes back, unless they may
                 (if (unsettled? e) (log-line "error: look whether the database has pull request " (hash-ref i 'index) " of " (repo-link repo) " as merged. If not, its branch " branch " has to be moved back by hand, from " new " to " base)
                   (unless (with-catch false (lambda () (git-text directory "update-ref" (string-append "refs/heads/" branch) base new)))
                     (log-line "error: the branch " branch " of " (repo-link repo) " has the merge of pull request " (hash-ref i 'index) ", which the database doesn't know; it was at " base)))
                 (raise e))
               (lambda ()
                 (in-transaction (lambda ()
                                   (now-merged! u repo i pr new base head directory how: (if by-itself? 'by-itself 'usual))
                                   ;; what came since isn't merged: the pull request stays with what was, and so does its branch (delete-merged-branch!)
                                   (unless (equal? (commit-id directory (head-ref pr)) head) (git-text directory "update-ref" (head-ref pr) head))))))
              (after-push repo u) (later (lambda () (pushed! u repo [[(string-append "refs/heads/" branch) base new]]))) #t))))))))))))
(def (rebase-template? directory home) (and home (ormap (lambda (folder) (entry-at directory home [folder "default_merge_message" "REBASE_TEMPLATE.md"])) '(".forgejo" ".gitea"))))

;;; Planned: merged as soon as what the branch's rule asks for is there

;; => #f when the pull request has other commits by now than whoever plans it knows of
(def (plan! u repo i pr head style message delete-branch?)
  (in-transaction
   (lambda () (and (equal? head (commit-id (repo-path repo) (head-ref pr))) (begin
     (run! "DELETE FROM pull_auto_merge WHERE pull_id = ?" (id-of pr))
     (insert! "pull_auto_merge" 'pull_id (id-of pr) 'doer_id (id-of u) 'merge_style style 'message message 'delete_branch_after_merge (if delete-branch? 1 0) 'created_unix (now))
     (add-comment! u repo i 34) #t)))))
(def (unplan! u repo i pr allowed?)         ; => #t, or why not: none not-allowed
  (let (plan (planned pr))
    (cond ((not plan) 'none) ((not (or (eqv? (hash-ref plan 'doer_id) (id-of u)) allowed?)) 'not-allowed)
          (else (in-transaction (lambda () (run! "DELETE FROM pull_auto_merge WHERE pull_id = ?" (id-of pr)) (add-comment! u repo i 35))) #t))))
;; by the rights whoever planned it has now. What can't be merged as it is, not only not yet, isn't planned any more
(def (merge-planned! id)
  (let* ((pr (pull-row id)) (plan (and pr (planned pr))) (u (and plan (user-by-id (hash-ref plan 'doer_id)))) (repo (and u (repo-by-id (hash-ref pr 'base_repo_id)))) (i (and repo (issue-by-id (hash-ref pr 'issue_id)))))
    (when (and i (on? (hash-ref u 'is_active)) (not (on? (hash-ref u 'prohibit_login))) (not (on? (hash-ref repo 'is_archived))))
      (let (done (merge! u repo i (repo-path repo) (text (hash-ref plan 'merge_style)) (text (hash-ref plan 'message)) "" "" (cut may-merge? u <>) #f by-itself?: #t))
        (cond
         ((eq? done #t) (when (on? (hash-ref plan 'delete_branch_after_merge)) (delete-merged-branch! u repo i (pull-row id) void (cut may-write-code? u <>))))
         ((or (pair? done) (memq done '(style wrong-commit))) (log-line "a planned merge failed: " (hash-ref repo 'owner_name) "/" (hash-ref repo 'name) "#" (number->string (hash-ref i 'index))) (run! "DELETE FROM pull_auto_merge WHERE pull_id = ?" id)))))))
(def (look-at-plans! repo id)               ; something was said about a commit: whose head it is
  (for-each (lambda (r) (let (pr (pull-row (hash-ref r 'pull_id))) (when (and pr (equal? (commit-id (repo-path repo) (head-ref pr)) id)) (later (lambda () (merge-planned! (id-of pr)))))))
            (rows "SELECT a.pull_id FROM pull_auto_merge a JOIN pull_request p ON p.id = a.pull_id WHERE p.base_repo_id = ? AND p.has_merged = 0" (id-of repo))))
(now-ready (lambda (pr) (when (planned pr) (merge-planned! (id-of pr)))))
(def (plan-again! i) (when (pull? i) (let (pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (when (and pr (planned pr)) (after-commit! (lambda () (later (lambda () (merge-planned! (id-of pr))))))))))
(listen! (lambda (u repo kind more) (when (and (eq? kind 'issue) (pair? (cdr more)) (equal? (cadr more) "reviewed")) (plan-again! (car more)))))
(on-post! (lambda (u repo what kind . _) (when (eq? kind 'dismissed) (plan-again! what))))

;;; Merged without us: pushed. The commit is the first merge that has it, or its own last; whoever wrote that merged it, or else the owner

(went-in
 (lambda (pr)
   (let* ((pr (pull-row (id-of pr))) (repo (and pr (repo-by-id (hash-ref pr 'base_repo_id)))) (i (and repo (issue-by-id (hash-ref pr 'issue_id)))))
     (when (and i (not (on? (hash-ref pr 'has_merged))) (not (closed? i)) (config-on? (unit-config repo 3) 'AutodetectManualMerge #f))
       (let* ((directory (repo-path repo)) (head (commit-id directory (head-ref pr))) (base (branch-commit directory (text (hash-ref pr 'base_branch)))))
         (when (and head base (equal? (merge-base directory head base) head))
           (let* ((l (filter object-id? (string-split (or (git-text directory "rev-list" "--ancestry-path" "--merges" "--reverse" (string-append head ".." base) "--") "") #\newline))) (id (if (null? l) head (car l))) (c (read-commit directory id))
                  (by (user-of-email (commit-author-email c))) (u (or (and by (user-by-id (id-of by))) (user-by-id (hash-ref repo 'owner_id)))))
             (in-transaction (lambda () (now-merged! u repo i pr id base head directory at: (commit-author-time c) how: 'seen))))))))))

(def (merge-form rq u repo o mode directory i form rest)
  (cond
   ((pair? rest) (not-found rq)) 
   (else
        (let* ((link (link-to-issue repo i)) (noted (lambda (key) (flash! rq "error" (tr-text key)) (go-to link)))
               (done (merge! u repo i directory (form-value form "do") (form-value form "merge_title_field") (form-value form "merge_message_field") (form-value form "head_commit_id") (cut may-merge? u <>) (yes? (form-value form "force_merge")) later: (and (yes? (form-value form "merge_when_checks_succeed")) 'anew) delete-branch?: (yes? (form-value form "delete_branch_after_merge")) id: (form-value form "merge_commit_id"))) (by-hand? (string=? (form-value form "do") "manually-merged")))
          (if (string? done) (json-error "repo.pulls.no_merge_not_ready")
          (if (pair? done) (begin (conflict! rq (cdr done)) (go-to link))
            (case done
              ((#t)
               (when (and (not by-hand?) (yes? (form-value form "delete_branch_after_merge")))
                 (delete-merged-branch! u repo i (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i)) (lambda (why) (flash! rq "error" (if (string=? why "moved") (safe-text (tr "repo.branch.delete_branch_has_new_commits" (text (hash-ref (row "SELECT head_branch FROM pull_request WHERE issue_id = ?" (id-of i)) 'head_branch)))) (tr-text (string-append "repo.pulls.delete_after_merge.head_branch." why))))) (cut may-write-code? u <>)))
               (go-to link))
              ((merged) (json-error "repo.pulls.has_merged")) ((closed) (json-error "repo.pulls.is_closed")) ((not-allowed) (json-error "repo.pulls.update_not_allowed")) ((planned) (flash! rq "success" (tr-text "repo.pulls.auto_merge_newly_scheduled")) (go-to link)) ((wrong-commit) (json-error "repo.pulls.wrong_commit_id"))
              ((wip) (json-error "repo.pulls.no_merge_wip")) ((not-ready) (json-error "repo.pulls.no_merge_not_ready")) ((dependencies) (json-error "repo.issues.dependency.pr_close_blocked")) ((blocked) (json-error "repo.pulls.blocked_by_user"))
              ((unsigned) (json-error (let* ((pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (why (signs-merge? u directory (rule-of pr) (id-of i) (branch-commit directory (text (hash-ref pr 'base_branch))) (commit-id directory (head-ref pr))))) (string-append "repo.signing.wont_sign." (if (eq? why #t) "commitssigned" (symbol->string why)))))) ((style) (json-error "repo.pulls.invalid_merge_option")) ((head-moved) (noted "repo.pulls.head_out_of_date")) (else (noted "repo.pulls.merge_out_of_date")))))))))
(def (unplan-form rq u repo o mode directory i form rest)
  (if (pair? rest) (not-found rq)
    (let (pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i)))
      (case (unplan! u repo i pr (may-merge? u pr))
        ((#t) (flash! rq "success" (tr-text "repo.pulls.auto_merge_canceled_schedule"))) ((none) (flash! rq "error" (tr-text "repo.pulls.auto_merge_not_scheduled"))) (else (flash! rq "error" (tr-text "repo.pulls.auto_merge.no_permission"))))
      (redirect (link-to-issue repo i)))))
;; how: usual, by-itself (planned), by-hand (somebody said so) or seen (we noticed): what its commits close is then done by the push; at: when
(def (now-merged! u repo i pr new base head directory at: (at (now)) how: (how 'usual))
  (run! "UPDATE issue SET is_closed = 1, closed_unix = ? WHERE id = ?" (now) (id-of i)) (count-labels! (id-of i)) (count-milestone! (hash-ref i 'milestone_id))
  (add-comment! u repo i 28)
  (run! "UPDATE pull_request SET has_merged = 1, merged_commit_id = ?, merger_id = ?, merged_unix = ?, status = ?, conflicted_files = '[]' WHERE id = ?" new (id-of u) at (if (memq how '(by-hand seen)) 3 (hash-ref pr 'status)) (id-of pr))
  (run! "DELETE FROM pull_auto_merge WHERE pull_id = ?" (id-of pr))
  (when (eq? how 'usual) (stop-watch! u repo i))
  (feed! u repo #t (if (eq? how 'by-itself) 27 11) (feed-text i (text (hash-ref i 'name))) 0) (notify! u repo i 0) (tell! u repo 'issue i "closed") (post! u repo i 'merge)
  ;; what it said it closes or opens
  (unless (eq? how 'seen)
  (let (l (foldl (lambda (c out) (cons (cons (hash-ref c 'issue_id) (hash-ref c 'ref_action)) (filter (lambda (p) (not (eqv? (car p) (hash-ref c 'issue_id)))) out))) []
                 (rows "SELECT issue_id, ref_action FROM comment WHERE ref_repo_id = ? AND ref_issue_id = ? AND ref_action IN (1, 2) ORDER BY id" (id-of repo) (id-of i))))
    (for-each (lambda (p) (let (other (issue-by-id (car p))) (when other (set-closed! u (repo-by-id (hash-ref other 'repo_id)) other (eqv? (cdr p) 1) new repo)))) (reverse l)))))

;;; The branch it came from

(def (other-pulls? pr) (pair? (filter (lambda (p) (not (eqv? (id-of p) (id-of pr)))) (open-pulls "head" (hash-ref pr 'head_repo_id) (text (hash-ref pr 'head_branch))))))
;; => #t, or why not: 'default, 'protected, 'gone. at: only when it is at this commit
(def (delete-branch! u repo branch at: (at #f))
  (holding [(repo-path repo)]               ; first, then it is looked at as it is now: this may have become its default branch
    (lambda ()
      (let ((now-is (repo-by-id (id-of repo))) (old (or at (branch-commit (repo-path repo) branch))))
        (cond ((not (and now-is (string=? (repo-path now-is) (repo-path repo)))) 'gone)
              ((string=? branch (text (hash-ref now-is 'default_branch))) 'default) ((rule-for (id-of repo) branch) 'protected) ((not old) 'gone) ((move-branch! u now-is branch old #f) #t) (else 'gone))))))
(def (retarget-others! u pr)                ; pull requests for that branch are now for the one it went into
  (when (and (setting-on? "repository.pull-request.RETARGET_CHILDREN_ON_MERGE" #t) (eqv? (hash-ref pr 'head_repo_id) (hash-ref pr 'base_repo_id)))
    (for-each (lambda (other) (set-target! u other (text (hash-ref pr 'base_branch)) #f)) (open-pulls "base" (hash-ref pr 'head_repo_id) (text (hash-ref pr 'head_branch))))))
(def (branch-deleted! u repo i pr) (in-transaction (lambda () (add-comment! u repo i 11 'old_ref (text (hash-ref pr 'head_branch))))))
;; may?: of a repository's id, may u write its code. failed is told why it stays: insufficient_branch, is_default, is_protected
;; or moved: it has commits that weren't merged
(def (delete-merged-branch! u repo i pr failed may?)
  (let (head (repo-by-id (hash-ref pr 'head_repo_id)))
    (when (and head (not (agit? pr)) (not (other-pulls? pr)))
      (let* ((branch (text (hash-ref pr 'head_branch))) (at (branch-commit (repo-path head) branch)))
       (cond
        ((not (may? (id-of head))) (failed "insufficient_branch")) ((not at) (void))
        ((not (equal? at (commit-id (repo-path repo) (head-ref pr)))) (failed "moved"))
        (else
          (retarget-others! u pr)
          (case (delete-branch! u head branch at: at) ((#t) (branch-deleted! u repo i pr)) ((default) (failed "is_default")) ((protected) (failed "is_protected")) (else (failed "moved")))))))))
(def (cleanup-form rq u repo o mode directory i form rest)
  (let* ((pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (head (repo-by-id (hash-ref pr 'head_repo_id))) (branch (text (hash-ref pr 'head_branch))))
    (if (or (pair? rest) (not (or (on? (hash-ref pr 'has_merged)) (closed? i))) (not head) (agit? pr) (pair? (open-pulls "head" (id-of head) branch)) (not (may-write-code? u (id-of head)))) (not-found rq)
      (let* ((at (branch-commit (repo-path head) branch)) (name (string-append (hash-ref head 'owner_name) "/" branch)) (full (string-append (hash-ref head 'owner_name) "/" (hash-ref head 'name) ":" branch)))
        (cond
         ((not at) (flash! rq "error" (safe-text (tr "repo.branch.deletion_failed" name))))
         ((not (equal? at (commit-id directory (head-ref pr)))) (flash! rq "error" (safe-text (tr "repo.branch.delete_branch_has_new_commits" name))))
         (else
          (retarget-others! u pr)
          (if (eq? #t (delete-branch! u head branch at: at)) (begin (branch-deleted! u repo i pr) (flash! rq "success" (safe-text (tr "repo.branch.deletion_success" full))))
            (flash! rq "error" (safe-text (tr "repo.branch.deletion_failed" full))))))
        (go-to (link-to-issue repo i))))))

;;; Another branch to merge into. => #t, or why not: 'closed 'merged 'equal 'gone, or the pull request that is there already

(def (set-target! u pr branch (told? #t))
  (let* ((i (issue-by-id (hash-ref pr 'issue_id))) (repo (repo-by-id (hash-ref pr 'base_repo_id))) (directory (repo-path repo)) (old (text (hash-ref pr 'base_branch))) (new (branch-commit directory branch))
         (there (rival pr branch)))
    (cond
     ((string=? old branch) #t) ((on? (hash-ref pr 'has_merged)) 'merged) ((closed? i) 'closed) ((not new) 'gone) ((equal? new (commit-id directory (head-ref pr))) 'equal) (there there)
     (else
      (in-transaction (lambda () (run! "UPDATE pull_request SET base_branch = ? WHERE id = ? AND has_merged = 0" branch (id-of pr)) (run! "UPDATE review SET stale = 1 WHERE issue_id = ? AND type IN (1, 3)" (id-of i)) (drop-plan! u repo i (id-of pr)) (count-reviews-anew! repo i branch) (add-comment! u repo i 25 'old_ref old 'new_ref branch)))
      (look-at-pull! (pull-row (id-of pr))) (when told? (tell! u repo 'issue i "edited" from: (cons "ref" old))) #t))))
;; whose word counts depends on the branch: what somebody said while the pull request was for another is weighed by this one's rule
(def (count-reviews-anew! repo i branch)
  (let (l (rows "SELECT id, reviewer_id, type FROM review WHERE issue_id = ? AND type IN (1, 3, 4) AND reviewer_id > 0 AND original_author_id = 0 AND dismissed = 0 ORDER BY id DESC" (id-of i)))
    (run! "UPDATE review SET official = 0 WHERE issue_id = ? AND type IN (1, 3, 4) AND reviewer_id <> 0" (id-of i))
    (let loop ((l l) (seen []))             ; the newest of each
      (when (pair? l)
        (let (who (hash-ref (car l) 'reviewer_id))
          (unless (memv who seen)
            (let (u (user-by-id who)) (when (and u (counts-in-review? u repo branch)) (run! "UPDATE review SET official = 1 WHERE id = ?" (id-of (car l))))))
          (loop (cdr l) (cons who seen)))))))
(def (target-form rq u repo o mode directory rest form)
  (let* ((i (and (= (length rest) 2) (string=? (cadr rest) "target_branch") (rx-find "^[1-9][0-9]{0,14}$" (car rest)) (issue-row repo (string->number (car rest))))) (branch (string-trim (form-value form "target_branch"))))
    (cond
     ((not (and i (pull? i) (can? mode repo 3 1))) (not-found rq)) ((or (not (or (mine? u i) (write? mode repo i))) (shut-out? mode repo i)) (forbidden)) ((string=? branch "") (plain 204 ""))
     (else
      (let* ((r (set-target! u (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i)) branch)) (failed (lambda (status words (why words)) (flash! rq "error" words) (json-answer status (go-map 'error why 'user_error words)))))
        (case r
          ((#t) (json-answer 200 (go-map 'base_branch branch))) ((closed) (failed 409 (tr-text "repo.pulls.is_closed"))) ((merged) (failed 409 (tr-text "repo.pulls.has_merged"))) ((equal) (failed 400 (tr-text "repo.pulls.nothing_to_compare"))) ((gone) (not-found rq))
          (else (failed 409 (safe-text (tr "repo.pulls.has_pull_request" (string-append (repo-link repo) "/pulls/" (number->string (hash-ref r 'index))) (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name)) (hash-ref r 'index)))
                        (let (n (lambda (k) (number->string (hash-ref r k)))) (string-append "pull request already exists for these targets [id: " (n 'id) ", issue_id: " (n 'index) ", head_repo_id: " (n 'head_repo_id) ", base_repo_id: " (n 'base_repo_id) ", head_branch: " (text (hash-ref r 'head_branch)) ", base_branch: " (text (hash-ref r 'base_branch)) "]"))))))))))

;;; The branch brought up to date with the one it is for

;; the branch's repository is held meanwhile. may?: of a repository's id, may u write its code. => #t, or why not: gone not-allowed up-to-date moved, a text (what a rule says), or [conflict commit words]
(def (update! u repo i directory rebase? may?)
  (let (from (repo-by-id (or (value "SELECT head_repo_id FROM pull_request WHERE issue_id = ?" (id-of i)) 0))) (holding [(if from (repo-path from) directory)] (lambda ()
  (let* ((pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (head-repo (repo-by-id (hash-ref pr 'head_repo_id))) (branch (text (hash-ref pr 'head_branch))) (base-branch (text (hash-ref pr 'base_branch))) (there (and head-repo (repo-path head-repo))) (old (and there (branch-commit there branch))))
    (cond
     ((or (on? (value "SELECT is_closed FROM issue WHERE id = ?" (id-of i))) (on? (hash-ref pr 'has_merged)) (not head-repo) (not (or old (agit? pr)))) 'gone)
     ((not (and (not (agit? pr)) (may? (id-of head-repo)) (let-values (((merging? rebasing?) (may-update-pull? u pr))) (if rebase? rebasing? merging?)))) 'not-allowed)
     (else
      (let (base (branch-commit directory base-branch))
        (cond
         ((or (not base) (not (or (eqv? (id-of repo) (id-of head-repo)) (git-text there "fetch" "--no-tags" "--no-write-fetch-head" "--quiet" "--end-of-options" directory (string-append "refs/heads/" base-branch))))) 'gone)
         ((equal? (merge-base there base old) base) 'up-to-date)
         (else
          (let-values (((new why) (if rebase? (replayed there base old (identity u)) (signed-as (signs-merge? u there (rule-for (id-of head-repo) branch) (id-of i) old base) (trust-model head-repo) (identity u) (lambda (committer) (merged there "merge" old base (string-append "Merge branch '" base-branch "' into " branch) u #f committer))))))
            (cond ((not new) (cons 'conflict why)) ((change-refusal u head-repo branch old new) => values) ((move-branch! u head-repo branch old new) #t) (else 'moved)))))))))))))
(def (update-form rq u repo o mode directory i form rest)
  (if (pair? rest) (not-found rq)
        (let* ((style (let (s (query rq "style")) (if (string=? s "") (form-value form "style") s))) (back (lambda () (redirect (link-to-issue repo i)))) (failed (lambda (words) (flash! rq "error" words) (back))) (done (update! u repo i directory (string=? style "rebase") true)))
          (cond
           ((string? done) (failed done)) ((pair? done) (conflict! rq (cdr done)) (back))
           (else
            (case done
              ((#t) (flash! rq "success" (tr-text "repo.pulls.update_branch_success")) (back)) ((gone) (not-found rq)) ((not-allowed) (failed (tr-text "repo.pulls.update_not_allowed")))
              ((up-to-date) (failed (string-append "HeadBranch of PR " (number->string (hash-ref i 'index)) " is up to date: pull request is up to date"))) (else (failed (tr-text "repo.pulls.merge_out_of_date")))))))))

;;; Opened again: while it was closed nobody followed its branch, so what was pushed since is made up for first: reviews are of the old
;;; commits, and a line says that there are new ones. => #t, or why not: [key of the words, what is in them …]

(reopen-pull
 (lambda (u repo i directory)
   (let* ((pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (head (repo-by-id (hash-ref pr 'head_repo_id))) (branch (text (hash-ref pr 'head_branch))) (base-branch (text (hash-ref pr 'base_branch))) (there (rival pr base-branch)))
     (cond
      ((not (branch-commit directory base-branch)) (list "repo.pulls.reopen_failed.base_branch")) ((not (and head (head-now pr))) (list "repo.pulls.reopen_failed.head_branch"))
      (there (list "repo.pulls.open_unmerged_pull_exists" (hash-ref there 'index)))
      (else
       (let (new (head-brought pr)) (when new (move-head! (or (pusher-of pr new) (user-by-id (hash-ref i 'poster_id)) u) pr new closed?: #t)))
       (being-looked-at! pr) (later (lambda () (catch-up! (id-of pr)) (look-at-pull! (pull-row (id-of pr)) #f))) #t)))))
(bring-head (lambda (i) (let (pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (when (and pr (not (on? (hash-ref pr 'has_merged)))) (head-brought pr)))))
(after-delete (lambda (directory i) (when (pull? i) (git-text directory "update-ref" "-d" (string-append "refs/pull/" (number->string (hash-ref i 'index)) "/head")))))

;;; A comparison: /compare/base...head, base..head, base...owner:head, base...owner/repository:head, or only the head

(defstruct compared (base-name head-name direct? same? head-repo base head base-kind head-kind kind) final: #t) ; base, head: commits; kinds: branch, tag or commit; kind: #f, "diff" or "patch"
(def (compare-names repo s)                 ; => (values base head direct?)
  (let* ((home (text (hash-ref repo 'default_branch))) (at (lambda (mark) (text-at s mark))) (dots (at "...")))
    (cond ((string=? s "") (values home home #f)) (dots (values (substring s 0 dots) (substring s (+ dots 3) (string-length s)) #f))
          ((at "..") => (lambda (i) (values (substring s 0 i) (substring s (+ i 2) (string-length s)) #t))) (else (values home s #f)))))
(def (named-commit directory name)          ; => (values id kind) or #f twice. Also HEAD, and name~3 or name^ of anything named
  (let (m (rx-find "^([^~^]+)((?:[~^][0-9]{0,6}){1,10})$" name))
    (if (not m) (plainly-named directory name)
      (let*-values (((from _) (plainly-named directory (cadr m))) ((id) (and from (commit-id directory (string-append from (caddr m)))))) (values id (and id 'commit))))))
(def (plainly-named directory name)
  (let ((branch (branch-commit directory name)) (tag (and (ref-name? name) (commit-id directory (string-append "refs/tags/" name)))))
    (cond (branch (values branch 'branch)) (tag (values tag 'tag)) ((rx-find "^(HEAD|[0-9a-f]{4,64})$" name) (let (id (commit-id directory name)) (values id (and id 'commit)))) (else (values #f #f)))))
(def (fork-of owner-id repo) (row "SELECT * FROM repository WHERE owner_id = ? AND ((fork_id = ? AND is_fork = 1) OR id = ? OR (fork_id > 0 AND is_fork = 1 AND fork_id = ?)) AND id <> ? LIMIT 1" owner-id (id-of repo) (or (hash-ref repo 'fork_id) 0) (or (hash-ref repo 'fork_id) 0) (id-of repo)))
(def (compared-in repo s u)                 ; #f: nothing there, or not for u
  (let*-values (((base-name head-name direct?) (compare-names repo s)) ((kind) (cond ((string-suffix? ".diff" head-name) "diff") ((string-suffix? ".patch" head-name) "patch") (else #f))) ((head-name) (if kind (substring head-name 0 (- (string-length head-name) (string-length kind) 1)) head-name)))
    (compared-between repo base-name head-name direct? kind u)))
(def (compared-between repo base-name head-name direct? kind u)
  (let* ((colon (string-index head-name #\:)) (whose (and colon (string-split (substring head-name 0 colon) #\/))) (branch (if colon (substring head-name (+ colon 1) (string-length head-name)) head-name)) (owner (and whose (pair? whose) (user-by-name (car whose))))
           (head-repo (cond ((not colon) repo) ((not owner) #f) ((= (length whose) 2) (repo-by-name owner (cadr whose))) ((not (= (length whose) 1)) #f) ((eqv? (id-of owner) (hash-ref repo 'owner_id)) repo) (else (fork-of (id-of owner) repo)))))
      (and head-repo (not (string-index branch #\:)) (or (eqv? (id-of head-repo) (id-of repo)) (can? (if u (mode-of u (id-of head-repo)) (access-mode #f (user-by-id (hash-ref head-repo 'owner_id)) head-repo)) head-repo 1 1))
           (let-values (((base base-kind) (named-commit (repo-path repo) base-name)) ((head head-kind) (named-commit (repo-path head-repo) branch)))
             (and base head (make-compared base-name branch direct? (eqv? (id-of head-repo) (id-of repo)) head-repo base head base-kind head-kind kind))))))
;; both repositories' objects, for a comparison across two
(def (with-both c repo thunk) (if (compared-same? c) (thunk) (parameterize ((more-environment [(string-append "GIT_ALTERNATE_OBJECT_DIRECTORIES=" (repo-path repo) "/objects")])) (thunk))))
(def (pull-between c repo) (find (lambda (p) (and (eqv? (hash-ref p 'base_repo_id) (id-of repo)) (string=? (compared-base-name c) (text (hash-ref p 'base_branch))))) (open-pulls "head" (id-of (compared-head-repo c)) (compared-head-name c))))
(def (branches-of repo) (branch-names (all-refs (repo-path repo)) (text (hash-ref repo 'default_branch))))
(def (newest-first repo)                    ; its branches, by the time of their last commit
  (let ((there (branches-of repo)) (known (map (cut hash-ref <> 'name) (rows "SELECT name FROM branch WHERE repo_id = ? AND is_deleted = 0 ORDER BY commit_time DESC, name" (id-of repo)))))
    (append (filter (cut member <> there) known) (filter (lambda (b) (not (member b known))) there))))
(def (tags-of repo) (map (cut hash-ref <> 'tag_name) (rows "SELECT tag_name FROM release WHERE repo_id = ? AND sha1 <> '' ORDER BY created_unix DESC, id DESC" (id-of repo))))

(define-repo-page! "compare"
  (lambda (rq repo o mode directory refs home rest)
    (let* ((u (rq-user rq)) (c (and (can? mode repo 1 1) (compared-in repo (joined rest "/") u))))
      (if (not c) (not-found rq)
        (let* ((there (repo-path (compared-head-repo c))) (base (compared-base c)) (head (compared-head c)))
          (with-both c repo
            (lambda ()
              (let* ((from (if (compared-direct? c) base (or (merge-base there base head) base))) (pull? (and (not (compared-direct? c)) (eq? (compared-base-kind c) 'branch) (eq? (compared-head-kind c) 'branch))))
                (if (compared-kind c)
                  (let (a (git-answer rq there (if (string=? (compared-kind c) "diff") ["diff" "--no-ext-diff" "--no-textconv" "-M" base head] ["format-patch" "--no-ext-diff" "--no-signature" "--stdout" (string-append head "..." base)])))
                    (let (body (answer-body a)) (make-answer (answer-status a) (answer-headers a) (if (procedure? body) (lambda (req res) (with-both c repo (lambda () (body req res)))) body))))
                  (comparison rq u repo o mode directory refs c there from head pull?)))))))))) 
(def (comparison rq u repo o mode directory refs c there from head pull?)
  (let* ((head-repo (compared-head-repo c)) (head-owner (user-by-id (hash-ref head-repo 'owner_id))) (head-object (if (compared-same? c) o (repo-object head-repo head-owner (repo-units head-repo)))) (direct? (compared-direct? c)) (separator (if direct? ".." "...")) (kind (lambda (k of) (eq? (of c) k)))
         (tag (and (kind 'tag compared-head-kind) (git-text there "rev-parse" "--verify" "--quiet" "--end-of-options" (string-append "refs/tags/" (compared-head-name c))))) (head* (if tag (string-trim tag) head)) (nothing? (or (string=? head* (compared-base c)) (and (not direct?) (string=? head* from)))) (empty? (and nothing? pull? (not (and (string=? (compared-base-name c) (compared-head-name c)) (compared-same? c))) (not (config-on? (unit-config repo 3) 'AutodetectManualMerge #f))))
         (commits (if (or nothing? (not (merge-base there (compared-base c) head))) [] (commits-between there from head))) (one (and (= (length commits) 1) (read-commit there (car commits)))) (words (and one (string-trim (commit-message one)))) (n (and words (string-index words #\newline)))
         (title (cond ((not one) (compared-head-name c)) (else (string-trim (first-line words))))) (body (if n (substring words (+ n 1) (string-length words)) "")) (there-is (and pull? (can? mode repo 3 1) (pull-between c repo))))
    (set-view! rq)
    (put! rq 'IsPull #t 'PageIsComparePull pull? 'DirectComparison direct? 'CompareSeparator separator 'OtherCompareSeparator (if direct? "..." "..") 'BaseName (hash-ref repo 'owner_name) 'BaseBranch (compared-base-name c) 'HeadBranch (compared-head-name c) 'HeadUser (user-object head-owner) 'HeadRepo head-object 'BaseCompareRepo o
      'BaseIsCommit (kind 'commit compared-base-kind) 'BaseIsBranch (kind 'branch compared-base-kind) 'BaseIsTag (kind 'tag compared-base-kind) 'HeadIsCommit (kind 'commit compared-head-kind) 'HeadIsBranch (kind 'branch compared-head-kind) 'HeadIsTag (kind 'tag compared-head-kind)
      'PullRequestWorkInProgressPrefixes (map string-trim (string-split (setting "repository.pull-request.WORK_IN_PROGRESS_PREFIXES" "WIP:,[WIP]") #\,)) 'CommitRepoLink (repo-link head-repo) 'AfterCommitID head 'BeforeCommitID from
      'PullRequestCtx (new-object 'PullRequestContext 'BaseRepo o 'SameRepo (compared-same? c) 'Allowed (and u #t) 'HeadInfoSubURL ""))
    (if nothing? (put! rq 'IsNothingToCompare #t 'AllowEmptyPr empty?)
      (begin
        (assign-diff! rq repo there from head)
        (let (link (lambda (kind id) (string-append (repo-link head-repo) "/" kind "/commit/" id)))
          (put! rq 'SourcePath (link "src" head) 'RawPath (link "raw" head) 'BeforeSourcePath (link "src" from) 'BeforeRawPath (link "raw" from) 'Commits (listed there (id-of repo) commits) 'CommitCount (length commits) 'title title 'content body 'Username (hash-ref head-repo 'owner_name) 'Reponame (hash-ref head-repo 'name)))))
    (cond
     ((flag-of rq "file-only") (page rq 200 "repo/diff/box"))
     (else
      (put! rq 'Tags (tags-of repo) 'HeadBranches (newest-first head-repo) 'Branches (branches-of repo) 'HeadTags (tags-of head-repo))
      (cond
       (there-is (put! rq 'HasPullRequest #t 'PullRequest (let* ((i (issue-by-id (hash-ref there-is 'issue_id))) (issue (issue-object i repo o)) (p (field issue 'PullRequest []))) (set-field! p 'Issue issue) p)) (page rq 200 "repo/diff/compare"))
       (else
        (when (and pull? u (or (not nothing?) empty?))
          (choices! rq u repo o mode directory refs #t [])
          (when (and (with-template! rq repo pull-places 'PullRequestTemplate) (not nothing?) (not (string=? body "")))   ; a single commit's message goes before it
            (let* ((given (go-text (hash-get (rq-data rq) 'PullRequestTemplate))) (fields (hash-get (rq-data rq) 'Fields)) (before (lambda (s) (if (string=? s "") body (string-append body "\n\n" s)))))
              (unless (string=? given "") (put! rq 'PullRequestTemplate (before given)))
              (when (pair? fields)
                (put! rq 'Fields (map (lambda (f) (if (string=? (field f 'ID []) "body") (let* ((a (hash-copy (field f 'Attributes []))) (v (hash-get a 'value)) (all (hash-copy (object-fields f)))) (hash-put! a 'value (before (if (string? v) v ""))) (hash-put! all 'Attributes a) (make-object (object-type f) all)) f)) fields))))))
        (let* ((short (lambda (id) (substring id 0 10))) (words (string-append (short from) separator (short (or tag head)))))
          (put! rq 'Comparing words 'Title (string-append "Comparing " words)))
        (upload-context! rq (repo-link repo))
        (put! rq 'IsDiffCompare #t 'IsProjectsEnabled (can? mode repo 8 2) 'CanWriteToHeadRepo (and u (not (compared-same? c)) (can? (mode-of u (id-of head-repo)) head-repo 1 2)) 'HasIssuesOrPullsWritePermission (can? mode repo 3 2) 'AllowMaintainerEdit (config-on? (unit-config repo 3) 'DefaultAllowMaintainerEdit #f) 'TitleQuery (query rq "title") 'BodyQuery (query rq "body"))
        (page rq 200 "repo/diff/compare")))))))

;;; Opening one: the comparison's form

(define-form! "compare"
  (lambda (rq u repo o mode directory rest form)
    (let* ((c (and (can? mode repo 1 1) (can? mode repo 3 1) (compared-in repo (joined rest "/") u))) (title (form-value form "title")) (write? (can? mode repo 3 2)) (project-id (let (id (whole (form-value form "project_id"))) (and write? (> id 0) id))) (chosen (lambda (name) (if write? (filter (lambda (n) (> n 0)) (map whole (string-split (form-value form name) #\,))) []))) (assignees (append (chosen "assignee_ids") (chosen "assignee_id"))))
      (cond
       ((not c) (not-found rq))
       ((blank-text? title) (json-error "repo.issues.new.title_empty")) ((longer? title 255) (json-answer 400 (go-map 'errorMessage (string-append "form.Title" (tr-text "form.max_size_error" "255")) 'renderFormat "text")))
       ((not (and (eq? (compared-base-kind c) 'branch) (eq? (compared-head-kind c) 'branch) (not (compared-direct? c)))) (plain 400 "A pull request is from a branch into a branch.\n"))
       ((and (compared-same? c) (string=? (compared-base-name c) (compared-head-name c))) (json-error "repo.pulls.nothing_to_compare"))
       ((pull-between c repo) (json-error "repo.pulls.open_unmerged_pull_exists" (hash-ref (pull-between c repo) 'index)))
       ((not (andmap (cut assignable? repo <>) assignees)) (plain 400 "This user can't be assigned.\n")) ((blocked? u (hash-ref repo 'owner_id)) (json-error "repo.pulls.blocked_by_user"))
       ((too-long? (written-text repo form)) (too-long-error))
       ((and project-id (why-not-into u repo mode (project-by-id project-id))) => (cut not-into <> rq))
       (else (go-to (link-to-issue repo (let (i (open-pull! u repo c title (written-text repo form) (chosen "label_ids") assignees (if write? (whole (form-value form "milestone_id")) 0) (yes? (form-value form "allow_maintainer_edit")) files: (sent-files form))) (when project-id (in-transaction (lambda () (set-project! u repo i (project-by-id project-id))))) i))))))))
(def (open-pull! u repo c title content labels assignees milestone edit? (deadline 0) files: (files []) agit?: (agit? #f))
  ;; git is asked before the transaction, during which nobody else gets an answer; whether something moved meanwhile, after it
  (let* ((directory (repo-path repo)) (head-repo (compared-head-repo c)) (at-head (lambda () (if agit? (compared-head c) (branch-commit (repo-path head-repo) (compared-head-name c))))) (at-base (lambda () (branch-commit directory (compared-base-name c))))
         (head (or (if agit? (compared-head c) (brought directory (repo-path head-repo) (compared-head-name c) (at-head))) (error "the commits of a new pull request could not be brought here"))) (base (or (at-base) (compared-base c)))
         (facts (pull-facts directory (rule-for (id-of repo) (compared-base-name c)) base head)) (commits (reverse (commits-between directory (or (merge-base directory base head) base) head)))
         (i (reading [content] (lambda () (in-transaction
             (lambda ()
               (let (i (new-issue! u repo title content milestone labels assignees "" #t deadline files: files))
                 (insert! "pull_request" 'type 0 'status (facts-status facts) 'conflicted_files (names-as-json (facts-files facts)) 'commits_ahead (facts-ahead facts) 'commits_behind (facts-behind facts) 'changed_protected_files (names-as-json (facts-protected facts)) 'issue_id (id-of i) 'index (hash-ref i 'index) 'head_repo_id (id-of head-repo) 'base_repo_id (id-of repo)
                          'head_branch (compared-head-name c) 'base_branch (compared-base-name c) 'merge_base (facts-from facts) 'allow_maintainer_edit (if edit? 1 0) 'has_merged 0 'merged_commit_id "" 'merger_id 0 'merged_unix (now) 'flow (if agit? 1 0))
                 (when (pair? commits) (push-comment! u repo i #f commits))
                 (or (git-text directory "update-ref" (head-ref i) head) (error "git could not keep a new pull request"))
                 i))))))
         (pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))))
    (looked-at! pr facts) (foretell! repo [(cons (facts-from facts) head)])
    (unless (and (equal? (at-base) base) (equal? (at-head) head)) (later (lambda () (catch-up! (id-of pr)) (look-at-pull! (pull-row (id-of pr))))))
    (let (owners ((who-owns) repo i)) (reading [content] (lambda () (in-transaction (lambda () (announce-issue! u repo i) (owners))))))
    i))
;; (repo i) => a procedure that asks those for a review whom CODEOWNERS names (code-owners.ss); git is asked before the transaction begins
(def who-owns (make-parameter (lambda _ void)))

;; may the maintainers of where it goes write its branch: only its poster says so, and only who may write there. => #t, or #f: not for u
(def (let-in! u pr allow?)
  (let ((i (issue-by-id (hash-ref pr 'issue_id))) (head (repo-by-id (hash-ref pr 'head_repo_id))))
    (and u i head (mine? u i) (writes-to? u head) (begin (run! "UPDATE pull_request SET allow_maintainer_edit = ? WHERE id = ?" (if allow? 1 0) (id-of pr)) #t))))
(define-action! "set_allow_maintainer_edit"
  (lambda (rq u repo o mode directory i form rest)
    (let ((pr (and (pull? i) (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i)))) (allow? (yes? (form-value form "allow_maintainer_edit"))))
      (cond ((or (not pr) (pair? rest)) (not-found rq)) ((let-in! u pr allow?) (json-answer 200 (go-map 'allow_maintainer_edit allow?))) (else (forbidden))))))

(define-long-action! "merge" merge-form)
(define-long-action! "cleanup" cleanup-form)
(define-long-action! "cancel_auto_merge" unplan-form)
(define-long-action! "update" update-form)
(define-form! "pull" target-form)
