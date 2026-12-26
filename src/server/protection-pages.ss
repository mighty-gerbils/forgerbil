;;; protection-pages.ss: the rules for branches and tags as rows, and the pages of a repository's settings where its
;;; administrators change them (models/git/protected_branch.go, routers/web/repo/setting/protected_branch.go, protected_tag.go,
;;; default_branch.go). What the rules do is in protection.ss.
(import (only-in "events" tell!) :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "git" "model" "protection" "web" "page" "repo" "issues" "issue-view" "issue-write" "issue-forms" "pulls" "pushes" "holding" "merges")
(export begin-at! rules-page rules-form settings-link rule-readers rule-teams save-rule! drop-rule! look-again-for! save-tag-rule! drop-tag-rule! tag-rule readable? longest-name)

(def longest-name 255)                      ; of a rule: what PostgreSQL's column holds

;;; Who can be named in one: everybody with access of their own, and teams

(def (rule-readers repo)
  (let ((owner (user-by-id (hash-ref repo 'owner_id))) (l (rows "SELECT * FROM user WHERE id IN (SELECT user_id FROM access WHERE repo_id = ? AND mode >= 1) ORDER BY id" (id-of repo))))
    (if (or (not owner) (organization? owner)) l (append l [owner]))))
(def (rule-teams repo)
  (rows "SELECT team.* FROM team JOIN team_repo ON team_repo.team_id = team.id WHERE team.authorize >= 1 AND team_repo.org_id = ? AND team_repo.repo_id = ? ORDER BY team.name" (hash-ref repo 'owner_id) (id-of repo)))

;;; Rows

(def (bit b) (if b 1 0))
(def (listed l) (if l (go-json l) "null"))
(def (same? a b) (equal? (list-sort < a) (list-sort < b)))
;; a list as it is kept: untouched when it says what it said, else without who couldn't use it. kind: who (needs to write), approver (needs access), team
(def (kept-list repo old column new kind)
  (let ((was (if old (hash-ref old column) "null")) (new (or new [])))
    (if (same? new (if old (ids-in old column) [])) was
      (listed
       (case kind
         ((who) (filter (lambda (id) (writes-to? (user-by-id id) repo)) new))
         ((approver) (filter (lambda (id) (or (eqv? id (hash-ref repo 'owner_id)) (value "SELECT id FROM access WHERE repo_id = ? AND user_id = ? AND mode >= 1" (id-of repo) id))) new))
         (else (filter (lambda (id) (memv id new)) (map id-of (rule-teams repo)))))))))
(def lists '((whitelist_user_i_ds . who) (whitelist_team_i_ds . team) (merge_whitelist_user_i_ds . who) (merge_whitelist_team_i_ds . team) (approvals_whitelist_user_i_ds . approver) (approvals_whitelist_team_i_ds . team)))
(def switches '(can_push enable_whitelist enable_merge_whitelist whitelist_deploy_keys enable_status_check enable_approvals_whitelist block_on_rejected_reviews block_on_official_review_requests block_on_outdated_branch dismiss_stale_approvals ignore_stale_approvals require_signed_commits apply_to_admins))
;; old: a rule, or #f for a new one; new: (column value) for each that is to change: a truth, a text, a number, a list of ids or texts. => its id
(def (save-rule! repo old new)
  (let* ((of (lambda (column none) (cond ((assq column new) => cadr) (old (hash-ref old column)) (else none))))
         (columns (append (map (lambda (c) (cons c (let (p (assq c new)) (cond (p (bit (cadr p))) (old (bit (on? (hash-ref old c)))) (else 0))))) switches)
                          (map (lambda (c) (cons (car c) (let (p (assq (car c) new)) (if p (kept-list repo old (car c) (cadr p) (cdr c)) (if old (hash-ref old (car c)) "null"))))) lists)
                          [(cons 'branch_name (of 'branch_name "")) (cons 'status_check_contexts (let (p (assq 'status_check_contexts new)) (cond (p (listed (cadr p))) (old (hash-ref old 'status_check_contexts)) (else "null")))) (cons 'required_approvals (of 'required_approvals 0))
                           (cons 'protected_file_patterns (of 'protected_file_patterns "")) (cons 'unprotected_file_patterns (of 'unprotected_file_patterns "")) (cons 'updated_unix (now))])))
    (if old
      (begin (apply run! (string-append "UPDATE protected_branch SET " (joined (map (lambda (p) (string-append (symbol->string (car p)) " = ?")) columns) ", ") " WHERE id = ?") (append (map cdr columns) [(id-of old)])) (id-of old))
      (apply insert! "protected_branch" 'repo_id (id-of repo) 'created_unix (now) (append-map* (lambda (p) [(car p) (cdr p)]) columns)))))
(def (drop-rule! rule) (run! "DELETE FROM protected_branch WHERE id = ?" (id-of rule)))
;; which protected files a pull request changes is kept with it: look again at those for branches the rule is about
(def (look-again-for! repo name)
  (let (branches (filter (cut name-fits? name <>) (branch-names (all-refs (repo-path repo)) "")))
    (for-each (lambda (b) (for-each being-looked-at! (open-pulls "base" (id-of repo) b))) branches)
    (when (pair? branches) (later (lambda () (for-each (cut look-at-pulls-for! repo <>) branches))))))

(def (tag-rule repo id) (row "SELECT * FROM protected_tag WHERE id = ? AND repo_id = ?" id (id-of repo)))
(def (readable? pattern) (and (tag-matcher pattern) #t))
;; users, teams: lists of ids or #f
(def (save-tag-rule! repo old pattern users teams)
  (if old (begin (run! "UPDATE protected_tag SET name_pattern = ?, allowlist_user_i_ds = ?, allowlist_team_i_ds = ?, updated_unix = ? WHERE id = ?" pattern (listed users) (listed teams) (now) (id-of old)) (id-of old))
    (insert! "protected_tag" 'repo_id (id-of repo) 'name_pattern pattern 'allowlist_user_i_ds (listed users) 'allowlist_team_i_ds (listed teams) 'created_unix (now) 'updated_unix (now))))
(def (drop-tag-rule! rule) (run! "DELETE FROM protected_tag WHERE id = ?" (id-of rule)))

;;; Pages: for the repository's administrators only

(def (settings-link repo . more) (string-concatenate (cons* (repo-link repo) "/settings" more)))
(def (people! rq repo o)                    ; who the lists offer
  (put! rq 'Users (map user-object (rule-readers repo)))
  (when (organization? (user-by-id (hash-ref repo 'owner_id)))
    (put! rq 'Teams (map (lambda (t) (new-object 'Team 'ID (id-of t) 'Name (hash-ref t 'name) 'LowerName (hash-ref t 'lower_name))) (rule-teams repo)))))
(def (comma ids) (joined (map number->string ids) ","))

(def (rule-object r)
  (let* ((of (lambda (column none) (if r (hash-ref r column) none))) (said (lambda (column) (on? (of column 0)))))
    (new-object 'ProtectedBranch 'ID (of 'id 0) 'RuleName (text (of 'branch_name "")) 'CanPush (said 'can_push) 'EnableWhitelist (said 'enable_whitelist) 'WhitelistDeployKeys (said 'whitelist_deploy_keys) 'EnableMergeWhitelist (said 'enable_merge_whitelist) 'EnableStatusCheck (said 'enable_status_check)
      'EnableApprovalsWhitelist (said 'enable_approvals_whitelist) 'RequiredApprovals (or (of 'required_approvals 0) 0) 'BlockOnRejectedReviews (said 'block_on_rejected_reviews) 'BlockOnOfficialReviewRequests (said 'block_on_official_review_requests) 'BlockOnOutdatedBranch (said 'block_on_outdated_branch)
      'DismissStaleApprovals (said 'dismiss_stale_approvals) 'IgnoreStaleApprovals (said 'ignore_stale_approvals) 'RequireSignedCommits (said 'require_signed_commits) 'ProtectedFilePatterns (text (of 'protected_file_patterns "")) 'UnprotectedFilePatterns (text (of 'unprotected_file_patterns "")) 'ApplyToAdmins (said 'apply_to_admins))))

(def (branches-page rq repo)
  (put! rq 'Title (tr-text "repo.settings.branches") 'PageIsSettingsBranches #t 'ProtectedBranches (map rule-object (rules-of (id-of repo))) 'Branches (let ((home (text (hash-ref repo 'default_branch))) (l (map (lambda (r) (hash-ref r 'name)) (rows "SELECT name FROM branch WHERE repo_id = ? AND is_deleted = 0 ORDER BY commit_time DESC, name" (id-of repo))))) (append (filter (cut string=? home <>) l) (filter (lambda (b) (not (string=? home b))) l))))
  (page rq 200 "repo/settings/branches"))
(def (rule-page rq repo o)
  (let* ((r (rule-called (id-of repo) (query rq "rule_name"))) (ids (lambda (column) (if r (comma (ids-in r column)) ""))))
    (people! rq repo o)
    (put! rq 'Title (string-append (tr-text "repo.settings.protected_branch") " - " (if r (rule-name r) "")) 'PageIsSettingsBranches #t 'Rule (rule-object r) 'whitelist_users (ids 'whitelist_user_i_ds) 'merge_whitelist_users (ids 'merge_whitelist_user_i_ds) 'approvals_whitelist_users (ids 'approvals_whitelist_user_i_ds)
      'whitelist_teams (ids 'whitelist_team_i_ds) 'merge_whitelist_teams (ids 'merge_whitelist_team_i_ds) 'approvals_whitelist_teams (ids 'approvals_whitelist_team_i_ds) 'status_check_contexts (if r (joined (contexts-of r) "\n") "")
      'recent_status_checks (map (lambda (r) (text (hash-ref r 'context))) (rows "SELECT context FROM commit_status WHERE repo_id = ? AND updated_unix >= ? GROUP BY context ORDER BY context" (id-of repo) (- (now) 604800))))
    (page rq 200 "repo/settings/protected_branch")))
(def (tags-page rq repo o . more)
  (people! rq repo o)
  (put! rq 'Title (tr-text "repo.settings.tags") 'PageIsSettingsTags #t
    'ProtectedTags (map (lambda (r) (new-object 'ProtectedTag 'ID (id-of r) 'NamePattern (text (hash-ref r 'name_pattern)) 'AllowlistUserIDs (ids-in r 'allowlist_user_i_ds) 'AllowlistTeamIDs (ids-in r 'allowlist_team_i_ds))) (tag-rules (id-of repo))))
  (put! rq 'PageIsRepoSettings #t) (apply put! rq more)
  (page rq 200 "repo/settings/tags"))

;; below /settings; repo-settings.ss has asked who it is
(def (rules-page rq repo o mode home rest)
  (cond
   ((not (can? mode repo 1 1)) (not-found rq))
   ((and home (equal? rest '("branches"))) (branches-page rq repo)) ((and home (equal? rest '("branches" "edit"))) (rule-page rq repo o))
   ((equal? rest '("tags")) (tags-page rq repo o))
   ((and (= (length rest) 2) (string=? (car rest) "tags") (tag-rule repo (whole (cadr rest))))
    => (lambda (r) (tags-page rq repo o 'PageIsEditProtectedTag #t 'name_pattern (text (hash-ref r 'name_pattern)) 'allowlist_users (comma (ids-in r 'allowlist_user_i_ds)) 'allowlist_teams (comma (ids-in r 'allowlist_team_i_ds)))))
   (else (not-found rq))))

;;; Forms

(def (ids-from s)                           ; "1,2" => (1 2); #f when one isn't a number
  (let (l (string-split s #\,)) (and (pair? l) (andmap (lambda (x) (rx-find "^[0-9]{1,15}$" x)) l) (map string->number l))))
(def (rule-form rq u repo form)
  (let* ((of (cut form-value form <>)) (on (lambda (name) (yes? (of name)))) (name (of "rule_name")) (id (whole (of "rule_id"))) (by-id (and (> id 0) (row "SELECT * FROM protected_branch WHERE id = ? AND repo_id = ?" id (id-of repo)))) (same (rule-called (id-of repo) name))
         (push (of "enable_push")) (some? (string=? push "whitelist")) (approvals (whole (of "required_approvals"))) (checks? (on "enable_status_check"))
         (patterns (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split (rx-replace* "\r" (of "status_check_contexts") "\n") #\newline)))) (ids (lambda (if? name) (and if? (ids-from (of name))))))
    (def (failed name . words) (flash! rq "error" (safe-text (apply tr words))) (redirect (settings-link repo "/branches/edit" (if name (string-append "?rule_name=" (query-escape name)) ""))))
    (cond
     ((string=? name "") (failed #f "repo.settings.protected_branch_required_rule_name"))
     ((longer? name longest-name) (failed #f "form.max_size_error" (number->string longest-name)))
     ((and same (not (and by-id (eqv? (id-of same) (id-of by-id))))) (failed (rule-name (or by-id same)) "repo.settings.protected_branch_duplicate_rule_name"))
     ((< approvals 0) (failed name "repo.settings.protected_branch_required_approvals_min"))
     ((and checks? (find (lambda (p) (not (matcher p ""))) patterns)) => (cut failed name "repo.settings.protect_invalid_status_check_pattern" <>))
     ((and checks? (null? patterns)) (failed name "repo.settings.protect_no_valid_status_check_patterns"))
     (else
      (let ((merges? (on "enable_merge_whitelist")) (approvers? (on "enable_approvals_whitelist")))
        (in-transaction
         (lambda ()
           (save-rule! repo by-id
             [['branch_name name] ['can_push (or some? (string=? push "all"))] ['enable_whitelist some?] ['whitelist_deploy_keys (and some? (on "whitelist_deploy_keys"))]
              ['whitelist_user_i_ds (ids some? "whitelist_users")] ['whitelist_team_i_ds (ids some? "whitelist_teams")]
              ['enable_merge_whitelist merges?] ['merge_whitelist_user_i_ds (ids merges? "merge_whitelist_users")] ['merge_whitelist_team_i_ds (ids merges? "merge_whitelist_teams")]
              ['enable_status_check checks?] ['status_check_contexts (and checks? patterns)] ['required_approvals approvals]
              ['enable_approvals_whitelist approvers?] ['approvals_whitelist_user_i_ds (ids approvers? "approvals_whitelist_users")] ['approvals_whitelist_team_i_ds (ids approvers? "approvals_whitelist_teams")]
              ['block_on_rejected_reviews (on "block_on_rejected_reviews")] ['block_on_official_review_requests (on "block_on_official_review_requests")] ['block_on_outdated_branch (on "block_on_outdated_branch")]
              ['dismiss_stale_approvals (on "dismiss_stale_approvals")] ['ignore_stale_approvals (on "ignore_stale_approvals")] ['require_signed_commits (on "require_signed_commits")]
              ['protected_file_patterns (of "protected_file_patterns")] ['unprotected_file_patterns (of "unprotected_file_patterns")] ['apply_to_admins (on "apply_to_admins")]])))
        (look-again-for! repo name)
        (flash! rq "success" (safe-text (tr "repo.settings.update_protect_branch_success" name))) (redirect (settings-link repo "/branches?rule_name=" (query-escape name))))))))
(def (drop-rule-form rq repo id)
  (let (r (row "SELECT * FROM protected_branch WHERE id = ? AND repo_id = ?" (whole id) (id-of repo)))
    (if r (begin (drop-rule! r) (flash! rq "success" (safe-text (tr "repo.settings.remove_protected_branch_success" (rule-name r))))) (flash! rq "error" (safe-text (tr "repo.settings.remove_protected_branch_failed" (number->string (whole id))))))
    (go-to (settings-link repo "/branches"))))

;; pages, archives and pull requests begin at another branch => #f: there is no such one. An empty repository's first may have any name
(def (begin-at! repo branch u)
  (holding [(repo-path repo)]
    (lambda ()
      (let ((directory (repo-path repo)) (none? (on? (hash-ref repo 'is_empty))))
        (and (ref-name? branch) (or none? (branch-commit directory branch))
             (begin
               (in-transaction (lambda () (run! "UPDATE repository SET default_branch = ?, updated_unix = ? WHERE id = ?" branch (now) (id-of repo)) (or (git-text directory "symbolic-ref" "HEAD" (string-append "refs/heads/" branch)) (error "git can't change the default branch")) (tell! u (repo-by-id (id-of repo)) 'default-branch)))
               (unless none? (after-push (repo-by-id (id-of repo)) u)) #t))))))
(def (default-branch-form rq u repo directory form)
  (let (branch (form-value form "branch"))
    (cond
     ((not (string=? (form-value form "action") "default_branch")) (not-found rq))
     ((or (string=? branch (text (hash-ref repo 'default_branch))) (and (not (on? (hash-ref repo 'is_empty))) (begin-at! repo branch u))) (flash! rq "success" (tr-text "repo.settings.update_settings_success")) (redirect (settings-link repo "/branches")))
     (else (not-found rq)))))

(def (tag-form rq repo o old form)
  (let* ((pattern (string-trim (form-value form "name_pattern"))) (users (form-value form "allowlist_users")) (teams (form-value form "allowlist_teams"))
         (again (lambda words (apply tags-page rq repo o 'Flash (flash 'ErrorMsg (string-concatenate (cons* (tr-text "form.NamePattern") words))) 'Err_NamePattern #t 'PageIsEditProtectedTag (and old #t) 'name_pattern pattern 'allowlist_users users 'allowlist_teams teams []))))
    (cond
     ((string=? pattern "") (again (tr-text "form.require_error"))) ((longer? pattern longest-name) (again (tr-text "form.max_size_error" (number->string longest-name))))
     ((not (readable? pattern)) (again (tr-text (if (tag-expression pattern) "form.regex_pattern_error" "form.glob_pattern_error") pattern)))
     (else (save-tag-rule! repo old pattern (ids-from users) (ids-from teams)) (flash! rq "success" (tr-text "repo.settings.update_settings_success")) (redirect (settings-link repo "/tags"))))))

(def (rules-form rq u repo o mode directory rest form)
    (let ((there? (branch-commit directory (text (hash-ref repo 'default_branch)))) (tag (lambda (id) (tag-rule repo (whole id)))))
      (cond
       ((or (on? (hash-ref repo 'is_archived)) (not (can? mode repo 1 1))) (not-found rq))
       ((string=? (car rest) "branches")
        (cond ((not there?) (not-found rq)) ((null? (cdr rest)) (default-branch-form rq u repo directory form)) ((equal? (cdr rest) '("edit")) (rule-form rq u repo form))
              ((and (= (length rest) 3) (string=? (caddr rest) "delete")) (drop-rule-form rq repo (cadr rest))) (else (not-found rq))))
       ((null? (cdr rest)) (tag-form rq repo o #f form))
       ((equal? (cdr rest) '("delete")) (let (r (tag (form-value form "id"))) (if r (begin (drop-tag-rule! r) (flash! rq "success" (tr-text "repo.settings.update_settings_success")) (redirect (settings-link repo "/tags"))) (not-found rq))))
       ((and (= (length rest) 2) (tag (cadr rest))) => (cut tag-form rq repo o <> form))
       (else (not-found rq)))))
