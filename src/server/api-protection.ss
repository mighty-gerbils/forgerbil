;;; api-protection.ss: the API's addresses for a repository's rules for branches and tags (routers/api/v1/repo/branch.go, tag.go):
;;; for its administrators only, with a token for all of their repositories.
(import :std/string/misc
        "../template/value" "settings" "helpers" "db" "model" "protection" "web" "protection-pages" "api" "api-objects"
        (only-in "api-read" ok) (only-in "api-write" nothing refuse))
(export #t)

(def of-repo ["repository"])
(def (id-of r) (hash-ref r 'id))
(def (ruler! c) (signed! c) (unless (admin? c) (stop 403 "user should be an owner or a collaborator with admin write of a repository")))
(def (names-in repo r users-column teams-column) ; => (values names of users, names of teams) that may still be listed
  (let ((named (lambda (column l) (let (ids (ids-in r column)) (filter-map (lambda (x) (and (memv (id-of x) ids) (hash-ref x 'name))) l)))))
    (values (named users-column (rule-readers repo)) (named teams-column (rule-teams repo)))))
(def (user-ids names) (map (lambda (name) (id-of (or (user-by-name name) (stop 422 (string-append "user does not exist [uid: 0, name: " name "]"))))) names))
(def (team-ids c names)                     ; #f where there are no teams
  (let (owner (call-owner c))
    (and (organization? owner)
         (map (lambda (name) (or (value "SELECT id FROM team WHERE org_id = ? AND lower_name = ?" (id-of owner) (string-downcase name)) (stop 422 (string-append "team does not exist [org_id " (number->string (id-of owner)) ", team_id 0, name: " name "]")))) names))))

;;; Branches

(def (rule-json repo r)
  (let ((said (lambda (column) (on? (hash-ref r column)))) (name (rule-name r)))
    (let-values (((users teams) (names-in repo r 'whitelist_user_i_ds 'whitelist_team_i_ds)) ((mergers merging-teams) (names-in repo r 'merge_whitelist_user_i_ds 'merge_whitelist_team_i_ds)) ((approvers approving-teams) (names-in repo r 'approvals_whitelist_user_i_ds 'approvals_whitelist_team_i_ds)))
      (vector "branch_name" (if (plain-rule? name) name "") "rule_name" name "enable_push" (said 'can_push) "enable_push_whitelist" (said 'enable_whitelist) "push_whitelist_usernames" users "push_whitelist_teams" teams "push_whitelist_deploy_keys" (said 'whitelist_deploy_keys)
        "enable_merge_whitelist" (said 'enable_merge_whitelist) "merge_whitelist_usernames" mergers "merge_whitelist_teams" merging-teams "enable_status_check" (said 'enable_status_check) "status_check_contexts" (if (member (hash-ref r 'status_check_contexts) '(#f "" "null")) null (contexts-of r))
        "required_approvals" (or (hash-ref r 'required_approvals) 0) "enable_approvals_whitelist" (said 'enable_approvals_whitelist) "approvals_whitelist_username" approvers "approvals_whitelist_teams" approving-teams
        "block_on_rejected_reviews" (said 'block_on_rejected_reviews) "block_on_official_review_requests" (said 'block_on_official_review_requests) "block_on_outdated_branch" (said 'block_on_outdated_branch) "dismiss_stale_approvals" (said 'dismiss_stale_approvals)
        "ignore_stale_approvals" (said 'ignore_stale_approvals) "require_signed_commits" (said 'require_signed_commits) "protected_file_patterns" (text (hash-ref r 'protected_file_patterns)) "unprotected_file_patterns" (text (hash-ref r 'unprotected_file_patterns))
        "apply_to_admins" (said 'apply_to_admins) "created_at" (time-of (hash-ref r 'created_unix)) "updated_at" (time-of (hash-ref r 'updated_unix))))))

(def plain-fields '((enable_merge_whitelist . yes) (enable_status_check . yes) (status_check_contexts . texts) (enable_approvals_whitelist . yes) (block_on_rejected_reviews . yes) (block_on_official_review_requests . yes) (block_on_outdated_branch . yes)
                    (dismiss_stale_approvals . yes) (ignore_stale_approvals . yes) (require_signed_commits . yes) (protected_file_patterns . text) (unprotected_file_patterns . text) (apply_to_admins . yes)))
(def user-lists '(("push_whitelist_usernames" . whitelist_user_i_ds) ("merge_whitelist_usernames" . merge_whitelist_user_i_ds) ("approvals_whitelist_username" . approvals_whitelist_user_i_ds)))
(def team-lists '(("push_whitelist_teams" . whitelist_team_i_ds) ("merge_whitelist_teams" . merge_whitelist_team_i_ds) ("approvals_whitelist_teams" . approvals_whitelist_team_i_ds)))
(def rule-fields
  (append '(("enable_push" yes) ("enable_push_whitelist" yes) ("push_whitelist_deploy_keys" yes) ("required_approvals" number)) (map (lambda (p) [(symbol->string (car p)) (cdr p)]) plain-fields) (map (lambda (p) [(car p) 'texts]) (append user-lists team-lists))))
(def unsent (gensym 'unsent))
;; what was sent of them, as columns; how pushes are asked for is different for a new rule and an old one
(def (columns-sent c given)
  (let ((sent (lambda (name) (let (v (given name unsent)) (and (not (eq? v unsent)) [v])))) (contexts (given "status_check_contexts" [])))
    (unless (andmap (cut matcher <> "") contexts) (stop 422 "[status_check_contexts]: one of these is not a pattern"))
    (append (filter-map (lambda (p) (let (v (sent (symbol->string (car p)))) (and v (cons (car p) v)))) plain-fields)
            (let (n (given "required_approvals")) (if (and n (>= n 0)) [['required_approvals (min n 1000000)]] []))
            (filter-map (lambda (p) (let (v (sent (car p))) (and v [(cdr p) (user-ids (car v))]))) user-lists)
            (filter-map (lambda (p) (let (v (sent (car p))) (and v (organization? (call-owner c)) [(cdr p) (team-ids c (car v))]))) team-lists))))
(def (saved! c old columns)
  (let* ((repo (call-repo c)) (id (in-transaction (lambda () (save-rule! repo old columns)))) (r (row "SELECT * FROM protected_branch WHERE id = ?" id)))
    (look-again-for! repo (rule-name r)) (rule-json repo r)))
(def (the-rule c name) (or (rule-called (id-of (call-repo c)) name) (missing)))

(define-repo-api! "branch_protections" of-repo #f (lambda (c) (ruler! c) (ok (map (cut rule-json (call-repo c) <>) (rules-of (id-of (call-repo c)))))))
(define-repo-api! "branch_protections/*" of-repo #f (lambda (c name) (ruler! c) (ok (rule-json (call-repo c) (the-rule c name)))))
(define-repo-change! "POST" "branch_protections" of-repo #f
  (lambda (c)
    (ruler! c)
    (let* ((given (body c (append '(("rule_name" text) ("branch_name" text)) rule-fields))) (name (let (s (given "rule_name" "")) (if (string=? s "") (given "branch_name" "") s))) (push? (given "enable_push")) (some? (and push? (given "enable_push_whitelist"))))
      (when (string=? name "") (stop 400 "both rule_name and branch_name are empty")) (when (> (string-length name) longest-name) (stop 422 "[rule_name]: MaxSize"))
      (when (rule-called (id-of (call-repo c)) name) (refuse "Branch protection already exist"))
      (json 201 (saved! c #f (append [['branch_name name] ['can_push push?] ['enable_whitelist some?] ['whitelist_deploy_keys (and some? (given "push_whitelist_deploy_keys"))]] (columns-sent c given)))))))
(define-repo-change! "PATCH" "branch_protections/*" of-repo #f
  (lambda (c name)
    (ruler! c)
    (let* ((r (the-rule c name)) (given (body c rule-fields)) (sent? (lambda (name) (not (eq? (given name unsent) unsent)))) (none [['enable_whitelist #f] ['whitelist_deploy_keys #f]]))
      (ok (saved! c r (append (cond ((not (sent? "enable_push")) []) ((not (given "enable_push")) (cons ['can_push #f] none))
                                    (else (cons ['can_push #t] (cond ((not (sent? "enable_push_whitelist")) []) ((not (given "enable_push_whitelist")) none)
                                                                     (else (cons ['enable_whitelist #t] (if (sent? "push_whitelist_deploy_keys") [['whitelist_deploy_keys (given "push_whitelist_deploy_keys")]] [])))))))
                              (columns-sent c given)))))))
(define-repo-change! "DELETE" "branch_protections/*" of-repo #f (lambda (c name) (ruler! c) (drop-rule! (the-rule c name)) (nothing 204)))

;;; Tags

(def (tag-rule-json repo r)
  (let-values (((users teams) (names-in repo r 'allowlist_user_i_ds 'allowlist_team_i_ds)))
    (vector "id" (id-of r) "name_pattern" (text (hash-ref r 'name_pattern)) "whitelist_usernames" users "whitelist_teams" teams "created_at" (time-of (hash-ref r 'created_unix)) "updated_at" (time-of (hash-ref r 'updated_unix)))))
(def (the-tag-rule c id) (or (tag-rule (call-repo c) (whole-number id)) (missing)))
(def tag-fields '(("name_pattern" text) ("whitelist_usernames" texts) ("whitelist_teams" texts)))
(def (pattern! s)
  (when (string=? s "") (stop 400 "name_pattern are empty")) (when (> (string-length s) longest-name) (stop 422 "[name_pattern]: MaxSize"))
  (unless (readable? s) (stop 422 "[name_pattern]: this is not a pattern")) s)
(def (tag-saved! c old pattern users teams) (tag-rule-json (call-repo c) (tag-rule (call-repo c) (save-tag-rule! (call-repo c) old pattern users teams))))

(define-repo-api! "tag_protections" of-repo #f (lambda (c) (ruler! c) (ok (map (cut tag-rule-json (call-repo c) <>) (tag-rules (id-of (call-repo c)))))))
(define-repo-api! "tag_protections/:" of-repo #f (lambda (c id) (ruler! c) (ok (tag-rule-json (call-repo c) (the-tag-rule c id)))))
(define-repo-change! "POST" "tag_protections" of-repo #f
  (lambda (c)
    (ruler! c)
    (let* ((given (body c tag-fields)) (pattern (pattern! (string-trim (given "name_pattern" "")))) (users (given "whitelist_usernames" [])) (teams (given "whitelist_teams" [])))
      (when (and (null? users) (null? teams)) (stop 400 "both whitelist_usernames and whitelist_teams are empty"))
      (when (value "SELECT id FROM protected_tag WHERE repo_id = ? AND name_pattern = ? LIMIT 1" (id-of (call-repo c)) pattern) (refuse "Tag protection already exist"))
      (json 201 (tag-saved! c #f pattern (user-ids users) (team-ids c teams))))))
(define-repo-change! "PATCH" "tag_protections/:" of-repo #f
  (lambda (c id)
    (ruler! c)
    (let* ((r (the-tag-rule c id)) (given (body c tag-fields)) (users (given "whitelist_usernames")) (teams (given "whitelist_teams")))
      (ok (tag-saved! c r (pattern! (given "name_pattern" (text (hash-ref r 'name_pattern)))) (if users (user-ids users) (ids-in r 'allowlist_user_i_ds)) (if teams (team-ids c teams) (ids-in r 'allowlist_team_i_ds)))))))
(define-repo-change! "DELETE" "tag_protections/:" of-repo #f (lambda (c id) (ruler! c) (drop-tag-rule! (the-tag-rule c id)) (nothing 204)))
