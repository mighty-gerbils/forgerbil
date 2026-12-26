;;; pushes.ss: what follows a push, however it was made: the feed, tags, issues its commits name, and the pull requests of
;;; its branches (services/repository/push.go, services/pull/pull.go, check.go, patch.go). It happens after the answer, in
;;; one thread, in order; pull requests still being looked at when the server stops are looked at when it starts again.
(import (only-in "lfs" lfs-size) :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "events" "git" "model" (only-in "signatures" signed-of) "protection" "web" (only-in "language" count-languages!) "repo" "markup" "commits" "issues" "issue-view" "issue-write" "pulls")
(export #t)

;;; Later

(def later-thread
  (spawn (lambda () (let loop () (let (work (thread-receive)) (with-catch (lambda (e) (log-line "error: after a push: " (call-with-output-string (cut display-exception e <>)))) work) (loop))))))
(def (later work) (thread-send later-thread work))

;;; What changed: ((ref old new) …), ids or #f

;; by their names, as git sends them: so tags stand in the same order in lists that have no other
(def (ref-changes before after)
  (list-sort (lambda (a b) (string<? (car a) (car b))) (append (filter-map (lambda (r) (let (old (assoc (car r) before)) (and (not (and old (equal? (cdr old) (cdr r)))) [(car r) (and old (cdr old)) (cdr r)]))) after)
          (filter-map (lambda (r) (and (not (assoc (car r) after)) [(car r) (cdr r) #f])) before))))

(def (folder-size path)
  (let ((info (with-catch false (lambda () (file-info path #f)))))
    (case (and info (file-info-type info))
      ((regular) (file-info-size info))
      ((directory) (foldl (lambda (name sum) (+ sum (folder-size (string-append path "/" name)))) 0 (with-catch (lambda (_) []) (lambda () (directory-files [path: path ignore-hidden: 'dot-and-dot-dot])))))
      (else 0))))

;; set by orgs.ss, which comes later: (user's id, repository's id)
(def watch-pushed! void) (def (on-watch-pushed! to) (set! watch-pushed! to))
;; repo's row may be old by now: its default branch and so on are read again
(def (pushed! u repo changes)
  (let* ((repo (repo-by-id (id-of repo))) (directory (repo-path repo)) (size (folder-size directory)))
    (let (large (lfs-size (id-of repo))) (run! "UPDATE repository SET size = ?, git_size = ?, lfs_size = ? WHERE id = ?" (+ size large) size large (id-of repo)))
    (for-each
     (lambda (c)
       (with ([ref old new] c)
         (cond
          ((string-prefix? "refs/tags/" ref) (tag-pushed! u repo directory ref old new))
          ((string-prefix? "refs/heads/" ref) (branch-pushed! u repo directory ref (substring ref 11 (string-length ref)) old new)))))
     changes)
    (when (and u (setting-on? "service.AUTO_WATCH_ON_CHANGES" #f) (ormap (lambda (c) (string-prefix? "refs/heads/" (car c))) changes)) (in-transaction (lambda () (watch-pushed! (id-of u) (id-of repo)))))
    (run! "UPDATE repository SET updated_unix = ? WHERE id = ?" (now) (id-of repo))
    (count-languages! repo directory)))

;;; The feed's words for commits: a struct of Forgejo's as JSON

(def (zoned-time seconds zone)              ; 2026-12-22T17:10:18-07:00
  (let* ((sign (if (char=? (string-ref zone 0) #\-) -1 1)) (n (lambda (i) (string->number (substring zone i (+ i 2))))) (off (* sign (+ (* 3600 (n 1)) (* 60 (n 3))))) (m (rx-find "^(\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}:\\d{2})" (rfc3339 (+ seconds off)))))
    (string-append (cadr m) (if (zero? off) "Z" (string-append (substring zone 0 3) ":" (substring zone 3 5))))))
(def (commit-data directory c)
  (vector "Sha1" (commit-hash c) "Message" (abridged (commit-message c)) "AuthorEmail" (commit-author-email c) "AuthorName" (commit-author-name c) "CommitterEmail" (commit-committer-email c) "CommitterName" (commit-committer-name c)
          "Signature" (let (p (signed-of directory (commit-hash c))) (if (pair? p) (vector "Signature" (car p) "Payload" (text-of (cdr p))) (void))) "Verification" (void) "Timestamp" (zoned-time (commit-author-time c) (commit-author-zone c))))
(def (push-data repo commits head old (new (and head (commit-hash head)))) ; commits: newest first; old, new: what to compare, or #f
  (def directory (repo-path repo))
  (go-json (vector "Commits" (map (cut commit-data directory <>) (first-of commits (or (string->number (setting "ui.FEED_MAX_COMMIT_NUM" "5")) 5))) "HeadCommit" (if head (commit-data directory head) (void))
                   "CompareURL" (if (and old head) (compare-path repo old new) "") "Len" (length commits))))
(def (compare-path repo old new) (string-append (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)) "/compare/" (path-escape-segments old) "..." new))
(def no-commit (make-string 40 #\0))

;;; A tag

(def (unsigned s) (let (m (rx-find "^((?:.|\n)*?\n)-----BEGIN (?:PGP|SSH) SIGNATURE-----\n" s)) (if m (cadr m) s)))
;; what a tag says: => (values its words, or its commit's, who made it (a user or #f), when, how many commits it has, whether it has words of its own)
(def (tag-facts directory ref new)
  (let* ((c (read-commit directory new)) (s (or (git-text directory "for-each-ref" "--format=%(objecttype)%00%(taggeremail:trim)%00%(taggerdate:unix)%00%(contents)" ref) "")) (parts (pieces s)) (tag? (and (= (length parts) 4) (string=? (car parts) "tag") (not (string=? (caddr parts) "")))))
    (values (if (= (length parts) 4) (let* ((s (cadddr parts)) (s (substring s 0 (max 0 (- (string-length s) 1))))) (if tag? (unsigned s) s)) (commit-message c)) (user-of-email (if tag? (cadr parts) (commit-author-email c))) (if tag? (string->number (caddr parts)) (commit-author-time c)) (commit-count directory new) tag?)))
(def (tag-row! repo name author title sha count note at)
  (insert! "release" 'repo_id (id-of repo) 'publisher_id (if author (id-of author) 0) 'tag_name name 'original_author "" 'original_author_id 0 'lower_tag_name (string-downcase name) 'target "" 'title title 'sha1 sha 'num_commits count 'note note 'is_draft 0 'is_prerelease 0 'is_tag 1 'created_unix at))
(def (tag-pushed! u repo directory ref old new)
  (let* ((name (substring ref 10 (string-length ref))) (release (row "SELECT * FROM release WHERE repo_id = ? AND lower_tag_name = ?" (id-of repo) (string-downcase name))) (c (and new (read-commit directory new))))
    (cond
     (c
      (let*-values (((raw author at count own?) (tag-facts directory ref new)) ((words) raw) ((n) (string-index words #\newline)) ((title) (if n (substring words 0 n) words)) ((note) (if n (substring words (+ n 1) (string-length words)) "")))
        (in-transaction
         (lambda ()
           (let (id (string-trim (or (git-text directory "rev-parse" "--verify" "--quiet" "--end-of-options" ref) new)))
             (feed! u repo 'code 9 (push-data repo [] c no-commit id) 0 ref) (tell-tag! u repo ref id new))
           (cond
            ((not release) (tag-row! repo name author title new count note at))
            ((on? (hash-ref release 'is_tag)) (run! "UPDATE release SET sha1 = ?, created_unix = ?, num_commits = ?, title = ?, note = ? WHERE id = ?" new at count title note (id-of release)))
            (else (run! "UPDATE release SET sha1 = ?, created_unix = ?, num_commits = ?, is_draft = 0 WHERE id = ?" new at count (id-of release))))))))
     ((not new)
      (in-transaction
       (lambda ()
         (feed! u repo 'code 16 (push-data repo [] #f #f) 0 ref) (tell-no-tag! u repo ref old)
         (when release (if (on? (hash-ref release 'is_tag)) (run! "DELETE FROM release WHERE id = ?" (id-of release)) (run! "UPDATE release SET is_draft = 1, num_commits = 0, sha1 = '' WHERE id = ?" (id-of release))))))))))
;; a tag is told of as a push without commits, then as itself. id: the tag's own, commit: where it is
(def (tell-tag! u repo ref id commit) (tell! u repo 'push ref #f id [] commit (compare-path repo no-commit id)) (tell! u repo 'create ref id))
(def (tell-no-tag! u repo ref old) (tell! u repo 'push ref old #f [] #f "") (tell! u repo 'delete ref))
(def (user-of-email email)
  (and (not (string=? email ""))
       (or (owner-of-address email) (row "SELECT * FROM user WHERE email = ? AND type = 0" (string-downcase email)))))

;;; A branch

(def (branch-pushed! u repo directory ref branch old new)
  (cond
   ((not new) (in-transaction (lambda () (feed! u repo 'code 17 "" 0 ref) (tell! u repo 'delete ref))) (close-pulls! u (id-of repo) branch))
   (else
    (let* ((c (read-commit directory new)) (l (string-split (or (if old (git-text directory "rev-list" (string-append old ".." new) "--") (git-text directory "rev-list" "--max-count=10" new "--")) "") #\newline)) (ids (let (l (filter object-id? l)) (if old l (only-here directory l)))))
      (load-commits! directory ids)
      (let* ((commits (map (cut read-commit directory <>) ids)) ; before: read anew, since a repository's first branch has just become its home
             (before (or old (let (p (and (pair? commits) (commit-parents (last-of commits)))) (cond ((and (pair? p) (object-id? (car p))) (car p)) (else (let (home (text (value "SELECT default_branch FROM repository WHERE id = ?" (id-of repo)))) (and (not (string=? branch home)) home))))))))
        (in-transaction
         (lambda ()
           (unless old (feed! u repo 'code 5 "" 0 ref) (tell! u repo 'create ref new))
           (for-each (lambda (c) (follow-references! u repo branch c)) (reverse commits))
           (feed! u repo 'code 5 (push-data repo commits c before) 0 ref)
           (tell! u repo 'push ref old new ids new (if before (compare-path repo before new) ""))))
        (follow-pulls! u repo branch old new))))))
;; those before the first that another branch has too
(def (only-here directory l)
  (let loop ((l l) (out []))
    (if (or (null? l) (> (length (string-split (or (git-text directory "for-each-ref" "--count=2" "--format=%(refname)" "--contains" (car l) "refs/heads/") "") #\newline)) 1)) (reverse out) (loop (cdr l) (cons (car l) out)))))

;; "#12" in a commit's message puts a line into issue 12; "closes #12" closes it (services/issue/commit.go)
(def (follow-references! u repo branch c)
  (let loop ((l (references-in (commit-message c))) (seen []))
    (when (pair? l)
      (let* ((r (car l)) (names (and (car r) (string-split (car r) #\/))) (owner (and names (user-by-name (car names)))) (there (if names (and owner (repo-by-name owner (cadr names))) repo)) (i (and there (<= (cadr r) 1000000000000) (issue-row there (cadr r)))) (key (and i [(id-of i) (caddr r)])))
        (when (and i (not (member key seen)))
          (let* ((mode (mode-of u (id-of there))) (may-close? (or (at-least? mode 3) (may-write? u there (pull? i)) (eqv? (hash-ref i 'poster_id) (id-of u)))) (action (caddr r)))
            (when (or may-close? (may-read? u there (pull? i)))
              (unless (value "SELECT id FROM comment WHERE type = 4 AND issue_id = ? AND commit_sha = ? LIMIT 1" (id-of i) (commit-hash c))
                (add-comment! u there i 4 'commit_sha (commit-hash c) 'content (string-append "<a href=\"" (html-text (repo-link repo)) "/commit/" (commit-hash c) "\">" (html-text (first-line (commit-message c))) "</a>")))
              (when (and may-close? (not (pull? i)) (memv action '(1 2)) (not (and (on? (hash-ref repo 'is_fork)) (not (eqv? (id-of repo) (id-of there)))))
                         (or (on? (hash-ref repo 'close_issues_via_commit_in_any_branch))
                             (let (wanted (text (hash-ref i 'ref))) (string=? branch (cond ((string=? wanted "") (text (hash-ref repo 'default_branch))) ((string-prefix? "refs/heads/" wanted) (substring wanted 11 (string-length wanted))) (else wanted))))))
                (set-closed! u there i (eqv? action 1) (commit-hash c))))))
        (loop (cdr l) (if key (cons key seen) seen))))))

;;; Pull requests

(def (pull-row id) (row "SELECT * FROM pull_request WHERE id = ?" id))
(def (open-pulls column repo-id branch)     ; column: "head" or "base"
  (rows (string-append "SELECT p.* FROM pull_request p JOIN issue i ON i.id = p.issue_id WHERE p." column "_repo_id = ? AND p." column "_branch = ? AND p.has_merged = 0 AND i.is_closed = 0" (if (string=? column "head") " AND p.flow = 0" "") " ORDER BY p.id") repo-id branch))
;; another open one from the same place into this branch, or #f
(def (rival pr branch)
  (row "SELECT p.* FROM pull_request p JOIN issue i ON i.id = p.issue_id WHERE p.head_repo_id = ? AND p.head_branch = ? AND p.base_repo_id = ? AND p.base_branch = ? AND p.flow = ? AND p.id <> ? AND p.has_merged = 0 AND i.is_closed = 0 ORDER BY p.id LIMIT 1"
       (hash-ref pr 'head_repo_id) (text (hash-ref pr 'head_branch)) (hash-ref pr 'base_repo_id) branch (hash-ref pr 'flow) (id-of pr)))
;; the commits of the pull request's branch, brought into the repository it is for; #f when they can't be, or may not
(def (bring-head! pr) (if (agit? pr) (head-now pr) (bring-branch! pr)))
(def (bring-branch! pr)
  (let* ((base (repo-by-id (hash-ref pr 'base_repo_id))) (head (repo-by-id (hash-ref pr 'head_repo_id))) (i (issue-by-id (hash-ref pr 'issue_id))) (poster (and i (user-by-id (hash-ref i 'poster_id)))) (branch (text (hash-ref pr 'head_branch))) (id (and head (branch-commit (repo-path head) branch))))
    (and base id poster (can? (mode-of poster (id-of head)) head 1 1)
         (let (to (repo-path base))
           (and (or (eqv? (id-of base) (id-of head)) (git-text to "fetch" "--no-tags" "--no-write-fetch-head" "--quiet" "--end-of-options" (repo-path head) (string-append "refs/heads/" branch)))
                (git-text to "update-ref" (head-ref pr) id) id)))))

(def (diverging directory base head)        ; how many commits only the head has, and only the base
  (let* ((s (or (git-text directory "rev-list" "--count" "--left-right" (string-append base "..." head) "--") "")) (m (rx-find "^(\\d+)\\s+(\\d+)" s))) (if m (values (string->number (caddr m)) (string->number (cadr m))) (values 0 0))))

;; both sides put together: => the tree, or #f; and the files in conflict; and git's words
(def (merged-tree directory base head (from #f))
  (let* ((out (u8vector)) (arguments (append ["merge-tree" "--write-tree" "-z" "--name-only" "--messages"] (if from [(string-append "--merge-base=" from)] []) [base head])))
    (let-values (((code errors) (run-git directory arguments #f (lambda (r) (set! out (all-of r))))))
      (let (parts (pieces (text-of out)))
        (cond
         ((and (eqv? code 0) (object-id? (car parts))) (values (car parts) [] ""))
         ((and (eqv? code 1) (object-id? (car parts)))
          (let loop ((l (cdr parts)) (files []))
            (if (or (null? l) (string=? (car l) "")) (values #f (reverse files) (messages-of (if (null? l) [] (cdr l)))) (loop (cdr l) (cons (car l) files)))))
         (else (values #f [] errors)))))))
(def (messages-of l)                        ; n, n paths, a kind, words; and again
  (let loop ((l l) (out []))
    (let (n (and (pair? l) (string->number (car l))))
      (if (or (not n) (< (length* l (+ n 3)) (+ n 3))) (string-concatenate (reverse out))
        (let (l (let skip ((l (cdr l)) (n n)) (if (zero? n) l (skip (cdr l) (- n 1))))) (loop (cddr l) (cons (cadr l) out)))))))

;; can it be merged? 0 conflict, 1 being looked at, 2 yes, 4 error, 5 nothing changes, 6 all of it is there already
;; what merges.ss does with it: is it in the branch already, without us; may what was planned happen now
(def went-in (make-parameter void))
(def now-ready (make-parameter void))
(def (look-at-pull! pr (count? #t))         ; count?: also how many commits lie between
  (let* ((directory (repo-path (repo-by-id (hash-ref pr 'base_repo_id)))) (base (branch-commit directory (text (hash-ref pr 'base_branch)))) (head (commit-id directory (head-ref pr))))
    (if (not (and base head)) (run! "UPDATE pull_request SET status = 4, merged_unix = ? WHERE id = ? AND has_merged = 0" (now) (id-of pr))
      (let*-values (((from) (or (merge-base directory base head) base)) ((ahead behind) (diverging directory base head))
                    ((tree files words) (if (string=? from head) (values #f [] "") (merged-tree directory base head)))
                    ((status) (cond ((string=? from head) 6) ((and tree (string=? tree (commit-tree (read-commit directory base)))) 5) (tree 2) ((pair? files) 0) (else 4))))
        (run! "UPDATE pull_request SET status = ?, merge_base = ?, conflicted_files = ?, changed_protected_files = ?, merged_unix = ? WHERE id = ? AND has_merged = 0"
              status from (if (pair? files) (go-json files) "null") (if (eqv? status 2) (let* ((rule (rule-of pr)) (l (and rule (protected-files directory rule from head 10)))) (if l (go-json l) "null")) (or (hash-ref pr 'changed_protected_files) "null")) (now) (id-of pr))
        (case status ((6) (later (lambda () ((went-in) pr)))) ((2) (later (lambda () ((now-ready) pr)))))
        (when count? (run! "UPDATE pull_request SET commits_ahead = ?, commits_behind = ? WHERE id = ? AND has_merged = 0" ahead behind (id-of pr)))))))
;; merged_unix is when the row last changed, whatever its name says, until it is merged
(def (being-looked-at! pr) (run! "UPDATE pull_request SET status = 1, merged_unix = ? WHERE id = ? AND has_merged = 0" (now) (id-of pr)))

(def (follow-pulls! u repo branch old new)
  (let ((from-here (open-pulls "head" (id-of repo) branch)))
    (for-each
     (lambda (pr)
       (when (equal? (bring-head! pr) new) (head-moved! u pr old new)))
     from-here)
    (look-at-pulls-for! repo branch)))
;; its commits are here, and what it comes from has moved
(def (head-moved! u pr old new)
         (being-looked-at! pr)
         (let* ((base (repo-by-id (hash-ref pr 'base_repo_id))) (directory (repo-path base)) (i (issue-by-id (hash-ref pr 'issue_id))) (base-id (branch-commit directory (text (hash-ref pr 'base_branch)))) (known? (and old (commit-id directory old))))
           (when known?
             (let* ((forced? (not (equal? (merge-base directory old new) old))) (ids (if forced? [old new] (reverse (filter object-id? (string-split (or (git-text directory "rev-list" (string-append old ".." new) (string-append "^" (or base-id old)) "--") "") #\newline)))))
                    (differs? (or (not base-id) (not (equal? (git-text directory "diff" "--name-only" "-z" new old base-id "--") "")))) (outdated (outdated-comments directory i new)))
               (in-transaction
                (lambda ()
                  (let (comment (push-comment! u base i forced? ids)) (notify! u base i comment) (post! u base i 'push comment))
                  (when differs?
                    (run! "UPDATE review SET stale = 1 WHERE issue_id = ?" (id-of i))
                    (let (rule (rule-of pr))
                      (when (and rule (on? (hash-ref rule 'dismiss_stale_approvals)))
                        (for-each (lambda (r) (dismiss! u base i r "New commits pushed, approval review dismissed automatically according to repository settings" #f)) (rows "SELECT * FROM review WHERE issue_id = ? AND type = 1 AND dismissed = 0 ORDER BY id" (id-of i))))))
                  (run! "UPDATE review SET stale = 0 WHERE issue_id = ? AND commit_id = ?" (id-of i) new)
                  (for-each (lambda (id) (run! "UPDATE comment SET invalidated = 1, updated_unix = ? WHERE id = ?" (now) id)) outdated)))))
           (look-at-pull! pr) (tell! u base 'issue i "synchronized")))
(def (look-at-pulls-for! repo branch) (let (l (open-pulls "base" (id-of repo) branch)) (for-each being-looked-at! l) (for-each look-at-pull! l)))
(def (push-comment! u base i forced? ids) (add-comment! u base i 29 'content (go-json (vector "is_force_push" forced? "commit_ids" ids))))

;; remarks on lines that are no longer there
(def (outdated-comments directory i new)
  (filter-map (lambda (c) (and (eq? 'gone (place-now directory (text (hash-ref c 'commit_sha)) (text (hash-ref c 'tree_path)) (count-of (hash-ref c 'line)) (count-of (hash-ref c 'extra_lines_count)) (text (hash-ref c 'patch)) new)) (id-of c)))
              (rows "SELECT id, line, extra_lines_count, commit_sha, tree_path, patch FROM comment WHERE issue_id = ? AND type = 21 AND invalidated = 0" (id-of i))))

;; a branch is gone: so are the pull requests from it and for it
(def (close-pulls! u repo-id branch)
  (for-each (lambda (pr) (let (i (issue-by-id (hash-ref pr 'issue_id))) (when i (in-transaction (lambda () (set-closed! u (repo-by-id (hash-ref i 'repo_id)) i #t))))))
            (append (open-pulls "head" repo-id branch) (open-pulls "base" repo-id branch))))

(def (look-again!) (later (lambda () (for-each look-at-pull! (rows "SELECT * FROM pull_request WHERE status = 1 AND has_merged = 0")))))
(follower (lambda (u repo before) (let (changes (ref-changes before (all-refs (repo-path repo)))) (when (pair? changes) (later (lambda () (pushed! u repo changes)))))))

;;; Branches deleted a day ago or longer are forgotten: at the start, then once a day, as Forgejo's cron does

(def (seconds-of duration default)           ; Go's text for a time, whole numbers only: 24h, 1h30m
  (let loop ((rest duration) (sum 0))
    (let (m (rx-find "^([0-9]+)([hms])(.*)$" rest))
      (cond (m (loop (cadddr m) (+ sum (* (string->number (cadr m)) (cdr (assoc (caddr m) '(("h" . 3600) ("m" . 60) ("s" . 1))))))))
            ((and (string=? rest "") (not (string=? duration ""))) sum)
            (else default)))))
(def (forget-old-branches!)
  (run! "DELETE FROM branch WHERE is_deleted = 1 AND deleted_unix < ?" (- (now) (seconds-of (setting "cron.deleted_branches_cleanup.OLDER_THAN" "24h") 86400))))
