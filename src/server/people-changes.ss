;;; people-changes.ss: what changes an account as a whole: its name, what an administrator sets, and deleting it (services/user/user.go,
;;; delete.go, models/user/redirect.go). Callers have checked who may; what can't be done is raised as a `refusal` (orgs.ss) or a
;;; `fault-of-repo`. Rows and folders change together or not at all.
(import (only-in "../text/lists" append-all) (only-in "packages" rename-images! remove-packages-of!) (only-in "projects" delete-projects-of!) :std/string/misc "../text/patterns" (only-in :std/encoding/json string->json)
        (only-in "git" forget-folder!) "../template/value" "settings" "helpers" "db" "model" "web" "orgs" "accounts" "factors" "mail" "locale" "repositories" "repo-changes" (only-in "issue-view" issue-by-id) (only-in "issue-write" insert! id-of delete-comment! delete-issue!) (only-in "issue-forms" after-delete) (only-in "vulnerabilities" forget-reports-by! forget-comments-by!))
(export #t)

;;; A new name. The old one leads on; also an organisation's

(def (rename-account! u name admin?)        ; => its row afterwards
  (let* ((old (hash-ref u 'name)) (low (string-downcase name)) (was (hash-ref u 'lower_name)) (id (id-of u)))
    (cond
     ((string=? name old) u)
     ((string=? low was) (in-transaction (lambda () (run! "UPDATE user SET name = ?, updated_unix = ? WHERE id = ?" name (current-seconds) id) (run! "UPDATE repository SET owner_name = ? WHERE owner_id = ?" name id))) (user-by-id id))
     (else
      (when (value "SELECT id FROM user WHERE lower_name = ?" low) (refuse! (words "form.username_been_taken")))
      (usable-name! name)
      (unless admin? (claimable! name id))
      (with-moves (lambda () (append-all (map folders-of (rows "SELECT * FROM repository WHERE owner_id = ? ORDER BY id" id))))
       (lambda (move!)
         (when (value "SELECT id FROM user WHERE lower_name = ?" low) (refuse! (words "form.username_been_taken")))
         (let ((folders (map repo-path (rows "SELECT * FROM repository WHERE owner_id = ?" id))) (from (string-append (repositories) "/" was)) (to (string-append (repositories) "/" low)))
           (run! "UPDATE user SET name = ?, lower_name = ?, updated_unix = ? WHERE id = ?" name low (current-seconds) id)
           (run! "UPDATE repository SET owner_name = ? WHERE owner_id = ?" name id)
           (rename-images! id low)
           (for-each (lambda (p) (let (b (text (hash-ref p 'head_branch))) (when (string-prefix? (string-append was "/") b) (run! "UPDATE pull_request SET head_branch = ? WHERE id = ?" (string-append low (substring b (string-length was) (string-length b))) (id-of p)))))
                     (rows "SELECT p.id, p.head_branch FROM pull_request p JOIN issue i ON i.id = p.issue_id WHERE i.poster_id = ? AND p.flow = 1 AND p.has_merged = 0" id)) ; AGit's topics begin with the name
           (run! "DELETE FROM user_redirect WHERE lower_name IN (?, ?)" was low)
           (insert! "user_redirect" 'lower_name was 'redirect_user_id id 'created_unix (current-seconds))
           (let (most (most-redirects)) (when (> most 0) (run! "DELETE FROM user_redirect WHERE redirect_user_id = ? AND id NOT IN (SELECT id FROM user_redirect WHERE redirect_user_id = ? ORDER BY created_unix DESC, id DESC LIMIT ?)" id id most)))
           (when (file-exists? from) (when (file-exists? to) (refuse! (string-append "There is a folder in the way of this name: " low))) (move! from to))
           (for-each forget-folder! folders))))
      (user-by-id id)))))
(def (cooldown-days) (or (string->number (setting "service.USERNAME_COOLDOWN_PERIOD" "0")) 0))
(def (most-redirects) (or (string->number (setting "service.MAX_USER_REDIRECTS" (if (> (cooldown-days) 0) "5" "0"))) 0))
(def (claimable! name id)                   ; a name somebody gave up isn't free at once
  (let (r (and (> (cooldown-days) 0) (row "SELECT * FROM user_redirect WHERE lower_name = ? AND redirect_user_id <> ?" (string-downcase name) id)))
    (when r (let (until (+ (hash-ref r 'created_unix) (* 86400 (cooldown-days)))) (when (> until (current-seconds)) (refuse! (words "form.username_claiming_cooldown" (mail-date* until))))))))
(def (mail-date* at) (rfc3339 at))

;;; What an administrator sets

(def (last-admin? u) (and (on? (hash-ref u 'is_admin)) (not (value "SELECT id FROM user WHERE type = 0 AND is_admin = 1 AND id <> ? LIMIT 1" (id-of u)))))
;; columns and values as for `change-user!`. Who stops being active, or may not sign in any more, is cut off by every request looking at the row
(def (set-account! u . columns+values)
  (let (p (let loop ((l columns+values)) (cond ((null? l) #f) ((string=? (car l) "is_admin") l) (else (loop (cddr l))))))
    (when (and p (not (on? (cadr p))) (last-admin? u)) (refuse! (words "auth.last_admin"))))
  (let ((active (let loop ((l columns+values)) (cond ((null? l) #f) ((string=? (car l) "is_active") (cadr l)) (else (loop (cddr l))))))
        (was (user-by-id (id-of u))))
    (apply change-user! u columns+values)
    (cond ((not (and active was)))
          ((on? active) (closed! u #f))
          ((on? (hash-ref was 'is_active)) (closed! u "admin"))))
  (when (let loop ((l columns+values)) (and (pair? l) (or (and (string=? (car l) "visibility") (not (eqv? (cadr l) (hash-ref u 'visibility)))) (loop (cddr l))))) (mark-shown-of! (id-of u))))
(def (set-main-email! u s)                  ; an administrator's word is enough for an address, unless the account still waits for its mail
  (let ((domain (address? s)) (low (string-downcase s)))
    (unless domain (refuse! (words "form.email_invalid")))
    (unless (string-ci=? s (text (hash-ref u 'email)))
      (let (e (row "SELECT * FROM email_address WHERE lower_email = ?" low))
        (when (or (and e (not (eqv? (hash-ref e 'uid) (id-of u)))) (value "SELECT id FROM user WHERE lower(email) = ? AND id <> ? LIMIT 1" low (id-of u))) (refuse! (words "form.email_been_used")))
        (let* ((sure (if (awaits-mail? u) 0 1)) (id (if e (id-of e) (insert! "email_address" 'uid (id-of u) 'email s 'lower_email low 'is_activated sure 'is_primary 0))))
          (run! "UPDATE email_address SET is_activated = ? WHERE id = ?" sure id)
          (make-primary! u (row "SELECT * FROM email_address WHERE id = ?" id)))))))
(def (drop-factors! u) (disable-codes! u) (run! "DELETE FROM webauthn_credential WHERE user_id = ?" (id-of u)))

;;; Deleting. purge: with their repositories, packages, comments and issues, and the organisations only they own

(def (delete-account! doer u purge?) (patiently 300 (lambda () (delete-account-now! doer u purge?))))
(def (delete-account-now! doer u purge?)
  (when (organization? u) (refuse! (string-append (hash-ref u 'name) " is an organization, not a user")))
  (when (last-admin? u) (refuse! (words "auth.last_admin")))
  (when purge? (purge! doer u))
  (let (id (id-of u))
    (in-transaction
     (lambda ()
       (when (value "SELECT id FROM repository WHERE owner_id = ? LIMIT 1" id) (refuse! (words "admin.users.still_own_repo")))
       (when (value "SELECT org_id FROM org_user WHERE uid = ? LIMIT 1" id) (refuse! (words "admin.users.still_has_org")))
       (when (value "SELECT id FROM package WHERE owner_id = ? LIMIT 1" id) (refuse! (words "admin.users.still_own_packages")))
       (keep-for-reports! u) (delete-projects-of! id)
       (run! "UPDATE repository SET num_watches = num_watches - 1 WHERE id IN (SELECT repo_id FROM watch WHERE user_id = ? AND (watch_selection_issues = 1 OR watch_selection_pull_requests = 1 OR watch_selection_releases = 1))" id)
       (run! "UPDATE repository SET num_stars = num_stars - 1 WHERE id IN (SELECT repo_id FROM star WHERE uid = ?)" id)
       (run! "UPDATE user SET num_followers = num_followers - 1 WHERE id IN (SELECT follow_id FROM follow WHERE user_id = ?)" id)
       (run! "UPDATE user SET num_following = num_following - 1 WHERE id IN (SELECT user_id FROM follow WHERE follow_id = ?)" id)
       (if purge? (their-texts! doer u) (when (young-enough? u) (their-comments! doer u)))
       (for-each
        (lambda (t) (run! (string-append "DELETE FROM " t " = ?" (if (string-index t #\() ")" "")) id))
        '("access_token_resource_repo WHERE token_id IN (SELECT id FROM access_token WHERE uid" "authorized_integ_resource_repo WHERE integ_id IN (SELECT id FROM authorized_integration WHERE user_id" "oauth2_authorization_code WHERE grant_id IN (SELECT id FROM oauth2_grant WHERE user_id"
          "gpg_key_import WHERE key_id IN (SELECT key_id FROM gpg_key WHERE owner_id"
          "access_token WHERE uid" "authorized_integration WHERE user_id" "collaboration WHERE user_id" "access WHERE user_id" "watch WHERE user_id" "star WHERE uid" "follow WHERE user_id" "follow WHERE follow_id" "action WHERE user_id" "issue_user WHERE uid" "email_address WHERE uid" "user_open_id WHERE uid"
          "reaction WHERE user_id" "team_user WHERE uid" "team_invite WHERE inviter_id" "team_invite WHERE invited_id" "stopwatch WHERE user_id" "user_setting WHERE user_id" "user_badge WHERE user_id" "pull_auto_merge WHERE doer_id" "review_state WHERE user_id" "user_redirect WHERE redirect_user_id" "action_runner WHERE owner_id"
          "action_user WHERE user_id" "forgejo_blocked_user WHERE block_id" "forgejo_blocked_user WHERE user_id" "action_runner_token WHERE owner_id" "forgejo_auth_token WHERE uid" "oauth2_application WHERE uid" "oauth2_grant WHERE user_id" "public_key WHERE owner_id" "gpg_key WHERE owner_id"
          "issue_assignees WHERE assignee_id" "external_login_user WHERE user_id" "two_factor WHERE uid" "webauthn_credential WHERE user_id" "notification WHERE user_id" "secret WHERE owner_id" "action_variable WHERE owner_id"))
       (run! "UPDATE tracked_time SET user_id = NULL WHERE user_id = ?" id)
       (run! "DELETE FROM hook_task WHERE hook_id IN (SELECT id FROM webhook WHERE owner_id = ? AND repo_id = 0)" id) (run! "DELETE FROM webhook WHERE owner_id = ? AND repo_id = 0" id)
       (off-the-lists! id)
       (run! "DELETE FROM user WHERE id = ?" id)))
    (forget-files! u)))
;; the lists of branch rules are JSON
(def (off-the-lists! id)
  (let (columns '(whitelist_user_i_ds merge_whitelist_user_i_ds approvals_whitelist_user_i_ds))
    (for-each
     (lambda (p)
       (for-each
        (lambda (c)
          (let* ((s (text (hash-ref p c))) (l (with-catch (lambda (_) #f) (lambda () (string->json s)))))
            (when (and (list? l) (memv id l)) (run! (string-append "UPDATE protected_branch SET " (symbol->string c) " = ? WHERE id = ?") (let (rest (filter (lambda (n) (not (eqv? n id))) l)) (if (null? rest) "null" (go-json rest))) (id-of p)))))
        columns))
     (rows "SELECT * FROM protected_branch"))))
;; first they are shut out, so that nothing new comes while it goes on
(def (purge! doer u)
  (let (id (id-of u))
    (in-transaction (lambda () (run! "UPDATE user SET is_active = 0, is_restricted = 1, is_admin = 0, prohibit_login = 1, max_repo_creation = 0, passwd = '', salt = '', passwd_hash_algo = '' WHERE id = ?" id)))
    (for-each (cut delete-repo! doer <>) (rows "SELECT * FROM repository WHERE owner_id = ? ORDER BY id" id))
    (for-each
     (lambda (r)
       (let* ((org (user-by-id (hash-ref r 'org_id))) (alone? (and org (not (value "SELECT tu.id FROM team_user tu JOIN team ON team.id = tu.team_id WHERE team.org_id = ? AND team.authorize = 4 AND tu.uid <> ? LIMIT 1" (id-of org) id)) (value "SELECT tu.id FROM team_user tu JOIN team ON team.id = tu.team_id WHERE team.org_id = ? AND team.authorize = 4 AND tu.uid = ? LIMIT 1" (id-of org) id))))
         (cond ((not org) (in-transaction (lambda () (run! "DELETE FROM org_user WHERE org_id = ? AND uid = ?" (hash-ref r 'org_id) id))))
               (alone? (remove-packages-of! org) (for-each (cut delete-repo! doer <>) (rows "SELECT * FROM repository WHERE owner_id = ? ORDER BY id" (id-of org))) (in-transaction (lambda () (delete-org! org))) (forget-files! org))
               (else (in-transaction (lambda () (leave! (id-of org) id)))))))
     (rows "SELECT org_id FROM org_user WHERE uid = ? ORDER BY org_id" id))
    (remove-packages-of! u)))
(def (young-enough? u) (let (most (or (parse-duration (setting "service.USER_DELETE_WITH_COMMENTS_MAX_TIME" "0")) 0)) (and (> most 0) (> (+ (hash-ref u 'created_unix) (quotient most 1000000000)) (current-seconds)))))
(def (their-texts! doer u)
  (forget-reports-by! (id-of u))
  (their-comments! doer u)
  (for-each (lambda (i) (let (repo (repo-by-id (hash-ref i 'repo_id))) (delete-issue! i) (when repo ((after-delete) (repo-path repo) i)))) (rows "SELECT * FROM issue WHERE poster_id = ? ORDER BY id" (id-of u))))
(def (their-comments! doer u)
  (forget-comments-by! (id-of u))
  (for-each (lambda (c) (let* ((i (issue-by-id (hash-ref c 'issue_id))) (repo (and i (repo-by-id (hash-ref i 'repo_id))))) (when repo (delete-comment! doer repo c #f)))) (rows "SELECT * FROM comment WHERE type = 0 AND poster_id = ? ORDER BY id" (id-of u))))

;;; One made by an administrator: no mail to confirm, and rules for registering don't count, only those for names

(def (make-account! name email password must-change?: (must-change? #t) visibility: (seen #f) full-name: (full-name "") restricted?: (restricted? 'usual) created: (created #f))
  (in-transaction
   (lambda ()
     (or (sign-up-fault name email any-domain?: #t)
         (let* ((u (new-user! name email password)) (id (id-of u)))
           (run! "UPDATE user SET is_active = 1, must_change_password = ?, full_name = ? WHERE id = ?" (if must-change? 1 0) full-name id)
           (run! "UPDATE email_address SET is_activated = 1 WHERE uid = ?" id)
           (when (and seen (<= 0 seen 2)) (run! "UPDATE user SET visibility = ? WHERE id = ?" seen id))
           (when (boolean? restricted?) (run! "UPDATE user SET is_restricted = ? WHERE id = ?" (if restricted? 1 0) id))
           (when created (run! "UPDATE user SET created_unix = ?, updated_unix = ? WHERE id = ?" created created id))
           (user-by-id id))))))
(def (mail-account-made! u) (when (mail-on?) (spoken-for u (lambda () (mail-user! u "auth/register_notify" (tr-text "mail.register_notify" (setting "APP_NAME" "Forgerbil: A forge in Gerbil Scheme")))))))
