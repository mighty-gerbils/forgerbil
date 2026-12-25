;;; protection.ss: rules for protected branches and tags: which one is about a branch, and what it lets whom do (models/git/
;;; protected_branch*.go, protected_tag.go, services/pull/check.go, commit_status.go, routers/private/hook_pre_receive.go).
;;; A SECURITY BOUNDARY: every change of a branch or tag asks here before it happens: pushes by git's pre-receive hook (tools/hooks),
;;; merges, files, branches and tags of the pages and the API by themselves. What can't be told is refused.
;;; Stricter than Forgejo: who has lost the right to write is no longer let through by a list; a renamed file counts under both names;
;;; a rule that asks for signed commits takes those only whose signatures are right (signatures.ss); this server signs nothing itself, so no merge and no change by a page.
(import :std/string/misc "../text/patterns" :std/text/rx :std/encoding/hex :std/encoding/json (only-in :std/crypto/random random-bytes)
        "../template/value" "glob" "settings" "helpers" "db" (only-in "quota" room-for?) "git" "model" (only-in "signatures" check-commits verdict-verified) (only-in "diff" empty-tree))
(export #t)

(def (json-items s right?) (let (v (and s (not (string=? s "")) (with-catch false (lambda () (string->json s))))) (if (list? v) (filter right? v) [])))
(def (ids-in r column) (json-items (hash-ref r column) (lambda (v) (and (integer? v) (exact? v)))))
(def (contexts-of rule) (json-items (hash-ref rule 'status_check_contexts) string?))

;; patterns stay compiled, the newest five hundred or so
(def compiled (make-hash-table))
(def compiled-lock (make-mutex 'patterns))
(def (matcher pattern separators)           ; => (lambda (text) …), or #f when it isn't a pattern
  (let* ((key (cons separators pattern)) (known (with-lock compiled-lock (lambda () (hash-ref compiled key 'none)))))
    (if (not (eq? known 'none)) known
      (let (m (glob pattern separators))
        (with-lock compiled-lock (lambda () (when (> (hash-length compiled) 500) (set! compiled (make-hash-table))) (hash-put! compiled key m)))
        m))))

;;; Which rule: those that name a branch first, then patterns; the older first

(def (rule-name rule) (text (hash-ref rule 'branch_name)))
(def (plain-rule? name) (not (ormap special? (string->list name))))
(def (rules-of repo-id)
  (let (l (rows "SELECT * FROM protected_branch WHERE repo_id = ? ORDER BY created_unix, id" repo-id))
    (append (filter (lambda (r) (plain-rule? (rule-name r))) l) (filter (lambda (r) (not (plain-rule? (rule-name r)))) l))))
(def (name-fits? name branch)
  (if (plain-rule? name) (string=? (string-downcase name) (string-downcase branch))
    (let (m (matcher name "/")) (if m (m branch) (string=? name branch)))))
(def (rule-for repo-id branch) (find (lambda (r) (name-fits? (rule-name r) branch)) (rules-of repo-id)))
(def (rule-called repo-id name) (row "SELECT * FROM protected_branch WHERE repo_id = ? AND branch_name = ?" repo-id name))

;;; Who

(def (writes-to? u repo) (and u (can? (mode-of u (hash-ref repo 'id)) repo (if (wiki? repo) 5 1) 2)))
(def (listed? u r users teams)              ; users, teams: columns with lists of ids
  (let ((id (hash-ref u 'id)) (teams (ids-in r teams)))
    (or (and (memv id (ids-in r users)) #t)
        (and (pair? teams) (value (string-append "SELECT id FROM team_user WHERE uid = ? AND team_id IN (" (joined (map number->string teams) ", ") ") LIMIT 1") id) #t))))
;; rule: #f where none is
(def (may-push? u repo rule)
  (and (writes-to? u repo) (or (not rule) (and (on? (hash-ref rule 'can_push)) (or (not (on? (hash-ref rule 'enable_whitelist))) (listed? u rule 'whitelist_user_i_ds 'whitelist_team_i_ds))))))
(def (key-may-push? rule) (or (not rule) (and (on? (hash-ref rule 'can_push)) (or (not (on? (hash-ref rule 'enable_whitelist))) (on? (hash-ref rule 'whitelist_deploy_keys))))))
(def (may-merge-into? u repo rule)
  (and (writes-to? u repo) (or (not rule) (not (on? (hash-ref rule 'enable_merge_whitelist))) (listed? u rule 'merge_whitelist_user_i_ds 'merge_whitelist_team_i_ds))))
;; does what they say about a pull request to this branch count
(def (counts-in-review? u repo branch)
  (let (rule (rule-for (hash-ref repo 'id) branch))
    (if (and rule (on? (hash-ref rule 'enable_approvals_whitelist))) (listed? u rule 'approvals_whitelist_user_i_ds 'approvals_whitelist_team_i_ds) (and (writes-to? u repo) #t))))
;; may u bring a branch up to date with another: => (values by merging, by rebasing); rebasing needs a forced push
(def (may-update? u repo branch)
  (let* ((rule (rule-for (hash-ref repo 'id) branch)) (merging? (and (may-push? u repo rule) (may-merge-into? u repo rule) #t))) (values merging? (and merging? (not rule)))))

;;; Files

(def (file-patterns rule column)            ; one that isn't a pattern is passed over, as there
  (filter-map (lambda (s) (let (s (string-trim (string-downcase s))) (and (not (string=? s "")) (matcher s "./")))) (string-split (text (hash-ref rule column)) #\;)))
(def (fits-one? patterns path) (let (path (string-downcase path)) (ormap (lambda (m) (m path)) patterns)))
(def (surely-git directory . arguments) (or (apply git-text directory arguments) (error "git could not say what a push changes" arguments)))
(def (files-changed directory old new)      ; old #f: a new branch, so all there is
  (filter (lambda (s) (not (string=? s ""))) (split-nul (surely-git directory "diff-tree" "-r" "-z" "--name-only" "--no-renames" "--no-ext-diff" "--ignore-submodules=none" (or old (empty-tree new)) new "--"))))
;; the protected ones, so many at most, or #f when the rule knows none
(def (protected-files directory rule old new most)
  (let (patterns (file-patterns rule 'protected_file_patterns))
    (and (pair? patterns)
         (let loop ((l (files-changed directory old new)) (n 0) (out []))
           (cond ((or (null? l) (= n most)) (reverse out)) ((fits-one? patterns (car l)) (loop (cdr l) (+ n 1) (cons (string-downcase (car l)) out))) (else (loop (cdr l) n out)))))))
(def (only-free-files? directory rule old new)
  (let (patterns (file-patterns rule 'unprotected_file_patterns)) (and (pair? patterns) (andmap (lambda (f) (fits-one? patterns f)) (files-changed directory old new)))))

;;; A branch that is to move from old to new: => why it can't, in words, or #f. allowed?: may who moves it push there

(def (unverified directory arguments)       ; => the first new commit without a right signature, or #f
  (let (ids (string-split (string-trim (apply surely-git directory "rev-list" arguments)) #\newline))
    (let loop ((l (filter object-id? ids)))
      (and (pair? l)
           (let*-values (((some rest) (let cut-off ((l l) (n 0) (out [])) (if (or (null? l) (= n 200)) (values (reverse out) l) (cut-off (cdr l) (+ n 1) (cons (car l) out))))))
             (or (ormap (lambda (id v) (and (not (verdict-verified v)) id)) some (check-commits directory (map (cut read-commit directory <>) some))) (loop rest)))))))
(def (branch-refusal directory rule branch old new allowed?)
  (def (not-there? . arguments) (not (string=? (string-trim (apply surely-git directory "rev-list" "--max-count=1" arguments)) "")))
  (cond
   ((not rule) (and (not allowed?) (string-append "Not allowed to push to branch " branch)))
   ((not new) (string-append "branch " branch " is protected from deletion"))
   ((and old (not-there? old (string-append "^" new) "--")) (string-append "branch " branch " is protected from force push"))
   ((and (on? (hash-ref rule 'require_signed_commits)) (unverified directory (if old [new (string-append "^" old) "--"] [new "--not" "--all"]))) => (lambda (id) (string-append "branch " branch " is protected from unverified commit " id)))
   (else
    (let (files (or (protected-files directory rule old new 1) []))
      (cond ((pair? files) (string-append "branch " branch " is protected from changing file " (car files))) (allowed? #f) ((only-free-files? directory rule old new) #f)
            (else (string-append "Not allowed to push to protected branch " branch)))))))
;; the same for a change that u makes with a page or the API
(def (change-refusal u repo branch old new)
  (let (rule (rule-for (hash-ref repo 'id) branch)) (branch-refusal (repo-path repo) rule branch old new (may-push? u repo rule))))

;;; Tags. A pattern, or /a regular expression/. One of several rules that fit is enough to let someone; one that can't be read lets nobody.

(def (tag-rules repo-id) (rows "SELECT * FROM protected_tag WHERE repo_id = ? ORDER BY id" repo-id))
(def (tag-expression pattern) (let (n (string-length pattern)) (and (>= n 2) (char=? #\/ (string-ref pattern 0)) (char=? #\/ (string-ref pattern (- n 1))) (substring pattern 1 (- n 1)))))
(def (tag-matcher pattern)                  ; => (lambda (name) …), or #f: it can't be read
  (let (expression (tag-expression pattern))
    (if expression (let (r (with-catch false (lambda () (compile-rx expression)))) (and r (lambda (name) (rx-match? r name)))) (matcher pattern ""))))
(def (may-tag? uid repo name)
  (let* ((rules (map (lambda (r) (cons (tag-matcher (text (hash-ref r 'name_pattern))) r)) (tag-rules (hash-ref repo 'id)))) (about (filter (lambda (p) (and (car p) ((car p) name))) rules)))
    (and (andmap car rules) (or (null? about) (ormap (lambda (p) (listed? (hash (id uid)) (cdr p) 'allowlist_user_i_ds 'allowlist_team_i_ds)) about)))))

;;; What a rule asks of a pull request before it is merged

(def (granted-approvals rule issue-id)
  (value (string-append "SELECT count(*) FROM review WHERE issue_id = ? AND type = 1 AND official = 1 AND dismissed = 0" (if (on? (hash-ref rule 'ignore_stale_approvals)) " AND stale = 0" "")) issue-id))
(def (enough-approvals? rule issue-id) (>= (granted-approvals rule issue-id) (or (hash-ref rule 'required_approvals) 0)))
(def (rejected? rule issue-id) (and (on? (hash-ref rule 'block_on_rejected_reviews)) (value "SELECT id FROM review WHERE issue_id = ? AND type = 3 AND official = 1 AND dismissed = 0 LIMIT 1" issue-id) #t))
(def (still-asked? rule issue-id) (and (on? (hash-ref rule 'block_on_official_review_requests)) (value "SELECT id FROM review WHERE issue_id = ? AND type = 4 AND official = 1 LIMIT 1" issue-id) #t))

;; what other programs said of a commit: the last word of each
(def (statuses-of repo-id id)
  (rows "SELECT * FROM commit_status WHERE repo_id = ? AND sha = ? AND \"index\" IN (SELECT max(\"index\") FROM commit_status WHERE repo_id = ? AND sha = ? GROUP BY context_hash) ORDER BY id" repo-id id repo-id id))
(def (rank state) (let loop ((l '("error" "failure" "warning" "pending" "success" "skipped")) (i 0)) (cond ((null? l) #f) ((string=? (car l) state) i) (else (loop (cdr l) (+ i 1))))))
(def (worse a b) (let ((m (rank a)) (n (rank b))) (if (and m n (<= m n)) a b))) ; a if it is no better than b
(def (state-of status) (text (hash-ref status 'state)))
(def (worst statuses) (and (pair? statuses) (foldl (lambda (s so-far) (if (string=? (worse (state-of s) (state-of so-far)) (state-of s)) s so-far)) (car statuses) (cdr statuses))))
;; of all that a rule wants to hear of: "success", "pending" …, or "" when nobody said anything
(def (required-state rule statuses)
  (let loop ((l (filter-map (cut matcher <> "") (contexts-of rule))) (state "success") (heard? #f))
    (if (null? l) (if (or heard? (not (string=? state "success"))) state (let (s (worst statuses)) (if s (state-of s) "")))
      (let (about (filter (lambda (s) ((car l) (text (hash-ref s 'context)))) statuses))
        (if (null? about) (worse "pending" state)
          (loop (cdr l) (worse (foldl (lambda (s so-far) (worse (state-of s) so-far)) (state-of (car about)) (cdr about)) state) #t))))))

;; => why the pull request can't be merged yet, or #f. base, head: commits in the repository it is for; from: where they part
(def (merge-refusal directory repo rule pr base head from)
  (let (issue (hash-ref pr 'issue_id))
    (cond
     ((and (on? (hash-ref rule 'enable_status_check)) (not (string=? (required-state rule (statuses-of (hash-ref repo 'id) head)) "success"))) "Not all required status checks successful")
     ((not (enough-approvals? rule issue)) "Does not have enough approvals") ((rejected? rule issue) "There are requested changes") ((still-asked? rule issue) "There are official review requests")
     ((and (on? (hash-ref rule 'block_on_outdated_branch)) (not (equal? from base))) "The head branch is behind the base branch")
     ((pair? (or (protected-files directory rule from head 1) [])) "Changed protected files") (else #f))))
(def (may-skip-checks? u repo rule)         ; when they say so; that a rule wants signed commits is not among them
  (or (on? (hash-ref u 'is_admin)) (and (not (on? (hash-ref rule 'apply_to_admins))) (at-least? (mode-of u (hash-ref repo 'id)) 3))))

;;; Pushes on their way: git, about to move branches, runs tools/hooks/pre-receive, which asks here with the push's own name.
;;; Nobody can guess one, and it is good for this push only.

(defstruct push (user repo key? before since asked?) final: #t) ; key?: a deploy key pushes, in the name of the owner
(def under-way (make-hash-table-string))
(def push-lock (make-mutex 'pushes))
(def (push-begins! u repo key?)             ; => its name
  (let ((name (hex-encode (random-bytes 16))) (p (make-push u repo key? (all-refs (repo-path repo)) (current-seconds) #f)))
    (with-lock push-lock (lambda () (hash-put! under-way name p))) name))
(def (push-ended! name) (with-lock push-lock (lambda () (let (p (hash-ref under-way name #f)) (when p (hash-remove! under-way name)) p))))
;; did it move anything: a refused one leaves the repository as it was
(def (push-moved? p) (not (equal? (push-before p) (all-refs (repo-path (push-repo p))))))
(def (forgotten-pushes age)                 ; names of those that began so many seconds ago
  (let (now (current-seconds)) (with-lock push-lock (lambda () (filter (lambda (name) (> (- now (push-since (hash-ref under-way name))) age)) (hash-keys under-way))))))

;; lines: the push's name, the folder git keeps the new objects in until they are let in, then "old new ref" for each. => "ok", or why not
(def (push-answer lines)
  (let* ((l (string-split lines #\newline)) (p (and (pair? l) (with-lock push-lock (lambda () (hash-ref under-way (car l) #f))))))
    (if (or (not p) (null? (cdr l))) "This push can't be checked."
      (let* ((folder (path-strip-directory (cadr l))) (repo (let (r (repo-by-id (hash-ref (push-repo p) 'id))) (if (and r (wiki? (push-repo p))) (as-wiki r) r))) (user (user-by-id (hash-ref (push-user p) 'id))) (directory (and repo (repo-path repo)))
             (changes (map (lambda (s) (let (m (rx-find "^([0-9a-f]{40,64}) ([0-9a-f]{40,64}) (refs/.+)$" s)) (and m (cdr m)))) (filter (lambda (s) (not (string=? s ""))) (cddr l)))))
        (set! (push-asked? p) #t)
        (cond
         ((or (not repo) (not user) (null? changes) (not (andmap values changes)) (not (or (string=? folder "") (rx-find "^tmp_objdir-incoming-[A-Za-z0-9]+$" folder)))) "This push can't be read.")
         ((or (on? (hash-ref repo 'is_archived)) (not (or (push-key? p) (writes-to? user repo)))) "You may no longer push to this repository.")
         ((and (not (wiki? (push-repo p))) (ormap (lambda (c) (none-as-false (cadr c))) changes) (not (room-for? (hash-ref repo 'owner_id) "size:repos:all"))) "Quota exceeded")
         (else
          (parameterize ((more-environment (if (string=? folder "") [] [(string-append "GIT_OBJECT_DIRECTORY=" directory "/objects/" folder) (string-append "GIT_ALTERNATE_OBJECT_DIRECTORIES=" directory "/objects")])))
            (or (ormap (lambda (c) (ref-refusal user repo directory (push-key? p) (caddr c) (none-as-false (car c)) (none-as-false (cadr c)))) changes) "ok"))))))))
(def (none-as-false id) (and (not (rx-find "^0+$" id)) id))
(def (ref-refusal u repo directory key? ref old new)
  (let (below (lambda (prefix) (and (string-prefix? prefix ref) (substring ref (string-length prefix) (string-length ref)))))
    (cond
     ((and (wiki? repo) (or (below "refs/heads/") (below "refs/tags/"))) #f) ; rules are for the code
     ((below "refs/heads/")
      => (lambda (branch)
           (if (and (not new) (string=? branch (text (hash-ref repo 'default_branch)))) (string-append "branch " branch " is the default branch and cannot be deleted")
             (let (rule (rule-for (hash-ref repo 'id) branch)) (branch-refusal directory rule branch old new (if key? (key-may-push? rule) (may-push? u repo rule)))))))
     ((below "refs/tags/") => (lambda (name) (and (not (may-tag? (hash-ref u 'id) repo name)) (string-append "Tag " name " is protected"))))
     ((below "refs/pull/") (string-append "Pull requests can't be changed by pushing to " ref ": push to their branch instead."))
     ((or (below "refs/for/") (below "refs/drafts/") (below "refs/for-review/")) "Making pull requests by pushing (AGit) isn't possible on this server yet: push a branch and open one there.")
     (else #f))))

;; how git is started for a push: with these arguments before "receive-pack", and these variables
(def hooks (getenv "FORGERBIL_HOOKS" "/usr/local/lib/forgerbil/hooks"))
(def push-arguments ["-c" (string-append "core.hooksPath=" hooks) "-c" "receive.hideRefs=refs/pull"])
(def address "")                            ; of this server, for the hook
(def (server-address) address)
(def (push-environment name) [(string-append "FORGERBIL_PUSH=" name) (string-append "FORGERBIL_ADDRESS=" address)])
;; git passes over a hook it can't run without a word: then nobody may push. listen: "inet4:0.0.0.0:3000"
(def hooks-work? #f)
(def (pushes-checked?) hooks-work?)
(def (start-hooks! listen)
  (set! address (string-append "http://" (rx-replace "^0\\.0\\.0\\.0:" (rx-replace "^inet[46]:" listen "") "127.0.0.1:")))
  (set! hooks-work? (with-catch false (lambda () (string=? (string-trim (hook-says)) "here")))))
(def (hook-says) (let (port (open-process [path: (string-append hooks "/pre-receive") arguments: ["here?"] stderr-redirection: #t])) (let (s (read-line port #f)) (close-port port) (if (string? s) s ""))))
