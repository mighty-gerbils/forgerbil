;;; protection.ss: rules for protected branches and tags: which one is about a branch, and what it lets whom do (models/git/
;;; protected_branch*.go, protected_tag.go, services/pull/check.go, commit_status.go, routers/private/hook_pre_receive.go).
;;; A SECURITY BOUNDARY: every change of a branch or tag asks here before it happens: pushes by git's pre-receive hook (tools/hooks),
;;; merges, files, branches and tags of the pages and the API by themselves. What can't be told is refused.
;;; Stricter than Forgejo: who has lost the right to write is no longer let through by a list; a renamed file counts under both names;
;;; a rule that asks for signed commits takes those only whose signatures are right (signatures.ss); a merge or a change by a page passes when this server signs it (will-sign.ss).
(import (only-in "places" beside) :std/string/misc "../text/patterns" :std/text/rx :std/encoding/hex :std/encoding/json (only-in :std/crypto/random random-bytes)
        "../template/value" "glob" (only-in "git-hooks" own-hooks?) "settings" "helpers" "db" (only-in "quota" room-for?) "git" "model" (only-in "signatures" check-commits verdict-verified) (only-in "diff" empty-tree))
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
;; an open pull request from this branch (#f: from any), whose poster lets maintainers edit it and may write it themselves: then who may write
;; where it goes may write the branch too (CanMaintainerWriteToBranch), but nothing else here
(def (delegated? u repo branch)
  (and u (not (actions-user? u)) (not (wiki? repo)) (can? (mode-of u (hash-ref repo 'id)) repo 1 1)
       (ormap (lambda (r)
                (let ((base (repo-by-id (hash-ref r 'base_repo_id))) (poster (user-by-id (hash-ref r 'poster_id))))
                  (and base poster (not (on? (hash-ref base 'is_archived))) (writes-to? poster repo) (writes-to? u base))))
              (apply rows (string-append "SELECT p.base_repo_id, i.poster_id FROM pull_request p JOIN issue i ON i.id = p.issue_id WHERE p.head_repo_id = ? AND p.base_repo_id <> p.head_repo_id AND p.flow = 0 AND p.allow_maintainer_edit = 1 AND p.has_merged = 0 AND i.is_closed = 0" (if branch " AND p.head_branch = ?" ""))
                     (hash-ref repo 'id) (if branch [branch] [])))))
(def (writes-branch? u repo branch) (or (writes-to? u repo) (delegated? u repo branch)))
;; rule: #f where none is; branch: which one is meant, for who writes only that
(def (may-push? u repo rule (branch #f))
  (and (or (writes-to? u repo) (and (not rule) branch (delegated? u repo branch))) (or (not rule) (and (on? (hash-ref rule 'can_push)) (or (not (on? (hash-ref rule 'enable_whitelist))) (listed? u rule 'whitelist_user_i_ds 'whitelist_team_i_ds))))))
(def (key-may-push? rule) (or (not rule) (and (on? (hash-ref rule 'can_push)) (or (not (on? (hash-ref rule 'enable_whitelist))) (on? (hash-ref rule 'whitelist_deploy_keys))))))
(def (may-merge-into? u repo rule)
  (and (writes-to? u repo) (or (not rule) (not (on? (hash-ref rule 'enable_merge_whitelist))) (listed? u rule 'merge_whitelist_user_i_ds 'merge_whitelist_team_i_ds))))
;; does what they say about a pull request to this branch count
(def (counts-in-review? u repo branch)
  (let (rule (rule-for (hash-ref repo 'id) branch))
    (if (and rule (on? (hash-ref rule 'enable_approvals_whitelist))) (listed? u rule 'approvals_whitelist_user_i_ds 'approvals_whitelist_team_i_ds) (and (writes-to? u repo) #t))))
;; may u bring a branch up to date with another: => (values by merging, by rebasing); rebasing needs a forced push
(def (may-update? u repo branch)
  (let* ((rule (rule-for (hash-ref repo 'id) branch)) (merging? (and (may-push? u repo rule branch) (or (may-merge-into? u repo rule) (and (not rule) (delegated? u repo branch))) #t))) (values merging? (and merging? (not rule)))))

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
             (or (ormap (lambda (id v) (and (not (verdict-verified v)) id)) some (check-commits directory (read-commits directory some))) (loop rest)))))))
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
  (let (rule (rule-for (hash-ref repo 'id) branch)) (branch-refusal (repo-path repo) rule branch old new (may-push? u repo rule branch))))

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
  (value (string-append "SELECT count(*) FROM review WHERE issue_id = ? AND type = 1 AND official = 1 AND dismissed = 0" (if (or (on? (hash-ref rule 'ignore_stale_approvals)) (on? (hash-ref rule 'dismiss_stale_approvals))) " AND stale = 0" "")) issue-id))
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
(def (push-named name) (with-lock push-lock (lambda () (hash-ref under-way name #f))))
(def (push-ended! name) (with-lock push-lock (lambda () (let (p (hash-ref under-way name #f)) (when p (hash-remove! under-way name)) p))))
;; whoever pushes, as they are now; a job is known by its token only
(def (pusher p) (if (actions-user? (push-user p)) (push-user p) (user-by-id (hash-ref (push-user p) 'id))))
;; did it move anything: a refused one leaves the repository as it was
(def (push-moved? p repo) (not (equal? (push-before p) (all-refs (repo-path repo))))) ; repo: as it is now, it may have been renamed meanwhile
(def (forgotten-pushes age)                 ; names of those that began so many seconds ago
  (let (now (current-seconds)) (with-lock push-lock (lambda () (filter (lambda (name) (> (- now (push-since (hash-ref under-way name))) age)) (hash-keys under-way))))))

;; what a repository's own hooks are told of a push (modules/repository/env.go), a line each; asked with its name
(def (pushing-told name)
  (let* ((p (push-named (string-trim name))) (user (and p (pusher p))))
    (if (not user) ""
      (let (repo (push-repo p))
        (string-concatenate
         (map (lambda (n) (string-append "GITEA_" (car n) "=" (rx-replace* "[[:cntrl:]]" (cadr n) " ") "\n"))
              [["REPO_NAME" (hash-ref repo 'name)] ["REPO_USER_NAME" (hash-ref repo 'owner_name)] ["REPO_ID" (number->string (hash-ref repo 'id))] ["REPO_IS_WIKI" (if (wiki? repo) "true" "false")]
               ["PUSHER_NAME" (hash-ref user 'name)] ["PUSHER_ID" (number->string (hash-ref user 'id))] ["PUSHER_EMAIL" (if (on? (hash-ref user 'keep_email_private)) "" (text (hash-ref user 'email)))] ["ROOT_URL" (app-url)]]))))))

;; lines: the push's name, the folder git keeps the new objects in until they are let in, "option …" for each of the push's options, then "old new ref" for each. => "ok", or why not
(def (push-answer lines)
  (let* ((l (string-split lines #\newline)) (p (and (pair? l) (with-lock push-lock (lambda () (hash-ref under-way (car l) #f))))))
    (if (or (not p) (null? (cdr l))) "This push can't be checked."
      (let* ((folder (path-strip-directory (cadr l))) (repo (let (r (repo-by-id (hash-ref (push-repo p) 'id))) (if (and r (wiki? (push-repo p))) (as-wiki r) r))) (user (pusher p)) (directory (and repo (repo-path repo)))
             (changes (map (lambda (s) (let (m (rx-find "^([0-9a-f]{40,64}) ([0-9a-f]{40,64}) (refs/.+)$" s)) (and m (cdr m)))) (filter (lambda (s) (not (or (string=? s "") (string-prefix? "option " s)))) (cddr l)))))
        (set! (push-asked? p) #t)
        (cond
         ((or (not repo) (not user) (null? changes) (not (andmap values changes)) (not (or (string=? folder "") (rx-find "^tmp_objdir-incoming-[A-Za-z0-9]+$" folder)))) "This push can't be read.")
         ((on? (hash-ref repo 'is_archived)) "You may no longer push to this repository.")
         ((ormap (lambda (s) (rx-find "^option (repo\\.private|repo\\.template)(=|$)" s)) (cddr l)) "Whether a repository is private or a template can't be set by pushing here: use its settings.")
         ((and (ormap (lambda (c) (none-as-false (cadr c))) changes) (not (room-for? (hash-ref repo 'owner_id) (if (wiki? (push-repo p)) "size:assets:wiki" "size:repos:all")))) "Quota exceeded")
         (else
          (parameterize ((more-environment (if (string=? folder "") [] [(string-append "GIT_OBJECT_DIRECTORY=" directory "/objects/" folder) (string-append "GIT_ALTERNATE_OBJECT_DIRECTORIES=" directory "/objects")])))
            (or (ormap (lambda (c) (ref-refusal user repo directory (push-key? p) (caddr c) (none-as-false (car c)) (none-as-false (cadr c)))) changes) "ok"))))))))
(def (none-as-false id) (and (not (rx-find "^0+$" id)) id))
(def (ref-refusal u repo directory key? ref old new)
  (let ((below (lambda (prefix) (and (string-prefix? prefix ref) (substring ref (string-length prefix) (string-length ref))))) (writes? (or key? (writes-to? u repo))) (here (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name))))
    (cond
     ;; git would show one commit in the place of another wherever it is asked: our own git never looks at these, a clone's may
     ((and new (below "refs/replace/")) "Refs below refs/replace/ aren't taken here: they would show one commit in the place of another.")
     ((wiki? repo) (cond ((below "refs/for/") "Pull requests are not supported on the wiki.") ((below "refs/pull/") (string-append "Invalid ref: " ref)) ((not writes?) (not-to here u)) ((or key? (writes-by-right? u repo)) #f) (else (guest-refusal repo directory ref old new)))) ; rules are for the code
     ((below "refs/heads/")
      => (lambda (branch)
           (let (rule (rule-for (hash-ref repo 'id) branch))
             (cond
              ((not (or writes? (and new (delegated? u repo branch))))
               (string-append "User '" (hash-ref u 'name) "' is not allowed to push to branch '" branch "' in '" here "'."
                              (if (can? (mode-of u (hash-ref repo 'id)) repo 3 1) (string-append "\nIf you instead wanted to create a pull request to the branch '" branch "', please use:\ngit push origin HEAD:refs/for/" branch "/choose-a-descriptor\nYou might want to replace 'origin' with the name of your Git remote if it is different from origin. You can freely choose the descriptor to set it to a topic.\nYou can learn about creating pull requests with AGit in the documentation: " (rx-replace "/+$" (app-url) "") (docs-link "user/git-cli/agit-support/")) "")))
              ((and (not new) (string=? branch (text (hash-ref repo 'default_branch)))) (string-append "branch " branch " is the default branch and cannot be deleted"))
              (else (branch-refusal directory rule branch old new (if key? (key-may-push? rule) (may-push? u repo rule branch))))))))
     ((below "refs/for/") => (lambda (rest) (agit-refusal u repo directory key? ref rest new)))
     ((below "refs/pull/") (pull-refusal u repo directory key? ref new writes?))
     ((not writes?) (not-to here u))
     ;; a deploy key is nobody: u is only whose repository it is, so no list has it
     ((below "refs/tags/") => (lambda (name) (and (not (may-tag? (if key? 0 (hash-ref u 'id)) repo name)) (string-append "Tag " name " is protected"))))
     (else #f))))
;; who writes a wiki only because everybody may does by git what the pages let them do: add to its branch
(def (writes-by-right? u repo) (let (owner (user-by-id (hash-ref repo 'owner_id))) (and owner (can? (access-mode* u owner repo) repo 5 2))))
(def (guest-refusal repo directory ref old new)
  (let (home (string-append "refs/heads/" (wiki-branch repo)))
    (cond ((not (string=? ref home)) (string-append "Of this wiki you can only push to " home "."))
          ((not new) "The branch of a wiki can't be deleted.")
          ((and old (not (string=? "" (string-trim (surely-git directory "rev-list" "--max-count=1" old (string-append "^" new) "--"))))) "What this wiki was before can't be rewritten: pull first, then push without force.")
          (else #f))))
(def (not-to here u) (string-append "User '" (hash-ref u 'name) "' is not allowed to push to repository '" here "'."))

;;; AGit: pull requests made by pushing to refs/for/<branch>/<topic>, without a fork; agit.ss does it, after this was asked. Who may read
;;; the code and the pull requests may open one, as with a fork; who posted one, or may write, may push to it.

(def (agit-refusal u repo directory key? ref rest new)
  (cond
   ((or key? (actions-user? u)) "Only people can make pull requests by pushing.")
   ((let (mode (mode-of u (hash-ref repo 'id))) (not (and (can? mode repo 1 1) (can? mode repo 3 1)))) "User permission denied for creating pull-request.")
   ((value "SELECT id FROM forgejo_blocked_user WHERE user_id = ? AND block_id = ?" (hash-ref repo 'owner_id) (hash-ref u 'id)) "You are blocked by who owns this repository.")
   ((on? (hash-ref repo 'is_empty)) "Can't create pull request for an empty repository.")
   ((not new) "Cannot delete a non-existent branch.")
   ((not (agit-target directory rest)) (string-append "Unexpected ref: " ref)) (else #f)))
;; "<branch>" or "<branch>/<topic>", both may have slashes in them: the whole if there is such a branch, else the shortest. => (branch . topic or #f), or #f
(def (agit-target directory rest)
  (if (branch-commit directory rest) (cons rest #f)
    (let (n (string-length rest))
      (let loop ((i 0)) (cond ((>= i (- n 1)) #f) ((and (char=? #\/ (string-ref rest i)) (> i 0) (branch-commit directory (substring rest 0 i))) (cons (substring rest 0 i) (substring rest (+ i 1) n))) (else (loop (+ i 1))))))))
(def (pull-of-ref repo ref)                 ; refs/pull/N/head => its rows (pull request . issue), #f: there is none; or 'invalid
  (let (m (rx-find "^refs/pull/([1-9][0-9]{0,14})/head$" ref))
    (if (not m) 'invalid
      (let (pr (row "SELECT * FROM pull_request WHERE base_repo_id = ? AND \"index\" = ?" (hash-ref repo 'id) (string->number (cadr m))))
        (and pr (let (i (row "SELECT * FROM issue WHERE id = ?" (hash-ref pr 'issue_id))) (and i (cons pr i))))))))
(def (pull-refusal u repo directory key? ref new writes?)
  (let (found (pull-of-ref repo ref))
    (cond
     ((eq? found 'invalid) (string-append "Invalid ref: " ref))
     ((not new) (and (not writes?) "Pull-requests cannot be deleted via git push.")) ; passed over, or git push --mirror would never work
     ((not (and found (or writes? (let (mode (mode-of u (hash-ref repo 'id))) (and (can? mode repo 1 1) (can? mode repo 3 1)))))) (string-append "Unable to get pull request " (cadr (string-split (substring ref 5 (string-length ref)) #\/))))
     ((or key? (actions-user? u)) "Only people can change pull requests by pushing.")
     ((not (eqv? (hash-ref (car found) 'flow) 1))
      (string-append "Only AGit pull-requests can be pushed via " ref (if (eqv? (hash-ref (car found) 'head_repo_id) (hash-ref repo 'id)) (string-append "\nPush to branch \"" (text (hash-ref (car found) 'head_branch)) "\" instead") "\nPush to the fork it comes from instead")))
     ((or (on? (hash-ref (car found) 'has_merged)) (on? (hash-ref (cdr found) 'is_closed))) "This pull request is closed.")
     ((not (or writes? (eqv? (hash-ref u 'id) (hash-ref (cdr found) 'poster_id)))) (string-append "User '" (hash-ref u 'name) "' is not allowed to push to pull request " (number->string (hash-ref (cdr found) 'index)) " of repository '" (hash-ref repo 'owner_name) "/" (hash-ref repo 'name) "'."))
     (else #f))))

;; how git is started for a push: with these arguments before "receive-pack", and these variables
(def hooks (beside "FORGERBIL_HOOKS" "libexec/forgerbil/hooks" "/usr/local/lib/forgerbil/hooks"))
(def push-arguments ["-c" (string-append "core.hooksPath=" hooks) "-c" "receive.advertisePushOptions=true" "-c" "receive.procReceiveRefs=refs/for" "-c" "receive.procReceiveRefs=refs/pull"])
;; a repository with hooks of its own (git-hooks.ss) gets them run by the scripts in own/, which begin with those above
(def (with-own arguments) (cons* (car arguments) (string-append "core.hooksPath=" hooks "/own") (cddr arguments)))
(def (push-arguments-for directory) (if (own-hooks? directory) (with-own push-arguments) push-arguments))
(def address "")                            ; of this server, for the hook
(def (server-address) address)
(def (push-environment name) [(string-append "FORGERBIL_PUSH=" name) (string-append "FORGERBIL_ADDRESS=" address)])
;; git passes over a hook it can't run without a word: then nobody may push.
(def hooks-work? #f)
(def (pushes-checked?) hooks-work?)
(def (start-hooks!)
  (set! address (string-append "http://" (reached-at)))
  (set! hooks-work? (andmap (lambda (name) (with-catch false (lambda () (string=? (string-trim (hook-says name)) "here")))) '("pre-receive" "proc-receive" "own/pre-receive" "own/update" "own/post-receive" "own/proc-receive"))))
(def (hook-says name) (let (port (open-process [path: (string-append hooks "/" name) arguments: ["here?"] stderr-redirection: #t])) (let (s (read-line port #f)) (close-port port) (if (string? s) s ""))))
