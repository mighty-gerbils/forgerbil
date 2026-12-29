;;; orgs.ss: organisations, their members and teams, as rows (models/organization, models/org.go, models/org_team.go, services/org).
;;; Who may ask for a change is looked at by the callers, who also hold the transaction. What can't be done is raised as `refusal`.
;;; Rights follow at once: `access` is counted anew for each repository, and who can't read one any more stops watching it.
(import (only-in "projects" delete-projects-of!) (only-in :std/crypto/random random-bytes) :std/encoding/hex :std/encoding/json :std/string/misc "../text/patterns"
        (only-in :std/crypto/digest md5) "identicon" "../template/value" "settings" "helpers" "db" "storage" (only-in "web" log-line) "model" "reports" (only-in "issues" unique append-map*) (only-in "issue-write" insert! id-of assignable?) (only-in "pushes" on-watch-pushed!))
(export #t)

(defstruct refusal (words) final: #t)
(def (refuse! . words) (raise (make-refusal (string-concatenate words))))
(def (at-now) (current-seconds))

;;; Names

(def reserved '("." ".." "-" ".well-known" "api" "metrics" "v2" "assets" "attachments" "avatar" "avatars" "repo-avatars" "captcha" "login" "org" "repo" "user" "admin" "explore" "issues" "pulls" "milestones" "notifications" "report_abuse"
                "favicon.ico" "manifest.json" "robots.txt" "sitemap.xml" "ssh_info" "swagger.v1.json" "ghost" "gitea-actions" "forgejo-actions" "actor"))
(def (usable-name! name)                    ; for an account: IsUsableUsername
  (let (low (string-downcase name))
    (unless (and (rx-find (if (setting-on? "service.ALLOW_DOTS_IN_USERNAMES" #t) "^[0-9a-zA-Z][0-9a-zA-Z_.-]*$" "^[0-9a-zA-Z][0-9a-zA-Z_-]*$") name) (not (rx-find "[._-][._-]|[._-]$" name)))
      (refuse! "This name has characters or an order of them that isn't allowed: " name))
    (when (or (member low reserved) (ormap (cut string-suffix? <> low) '(".keys" ".gpg" ".rss" ".atom" ".png"))) (refuse! "This name is reserved: " name))
    (when (user-by-name name) (refuse! "There is already an account by this name: " name))))

;;; Units of a team

(def unit-names '((1 . "repo.code") (2 . "repo.issues") (3 . "repo.pulls") (4 . "repo.releases") (5 . "repo.wiki") (6 . "repo.ext_wiki") (7 . "repo.ext_issues") (8 . "repo.projects") (9 . "repo.packages") (10 . "repo.actions")))
(def (all-units mode) (map (lambda (p) (cons (car p) (if (memv (car p) '(6 7)) 1 mode))) unit-names)) ; an external tracker or wiki can only be read
(def (team-units team) (map (lambda (r) (cons (hash-ref r 'type) (hash-ref r 'access_mode))) (rows "SELECT type, access_mode FROM team_unit WHERE team_id = ? ORDER BY id" (id-of team))))
(def (insert-units! team units) (for-each (lambda (p) (insert! "team_unit" 'org_id (hash-ref team 'org_id) 'team_id (id-of team) 'type (car p) 'access_mode (cdr p))) units))

;;; Rows

(def (team-by-id id) (row "SELECT * FROM team WHERE id = ?" id))
(def (owners-team? team) (eqv? (hash-ref team 'authorize) 4))
(def (in-team? id team) (and (value "SELECT id FROM team_user WHERE team_id = ? AND uid = ?" (id-of team) id) #t))
(def (has-repo? team repo) (and (value "SELECT id FROM team_repo WHERE team_id = ? AND repo_id = ?" (id-of team) (id-of repo)) #t))
(def (team-repo-ids team) (map (cut hash-ref <> 'repo_id) (rows "SELECT repo_id FROM team_repo WHERE team_id = ? ORDER BY repo_id" (id-of team))))
(def (team-member-ids team) (map (cut hash-ref <> 'uid) (rows "SELECT uid FROM team_user WHERE team_id = ? ORDER BY id" (id-of team))))
(def (count-team! id) (run! "UPDATE team SET num_repos = (SELECT count(*) FROM team_repo WHERE team_id = team.id), num_members = (SELECT count(*) FROM team_user WHERE team_id = team.id) WHERE id = ?" id))
(def (count-org! id) (run! "UPDATE user SET num_teams = (SELECT count(*) FROM team WHERE org_id = user.id), num_members = (SELECT count(*) FROM org_user WHERE org_id = user.id) WHERE id = ?" id))

;;; What follows for the rights in a repository

;; `access`: the most of what someone has as a collaborator and by the teams of the repository. uid: only theirs
(def (recalculate! repo-id (uid #f))
  (let ((only (if uid " AND user_id = ?" "")) (more (if uid [uid] [])))
    (let (l (apply rows (string-append "SELECT user_id, max(mode) AS most FROM (SELECT user_id, mode, repo_id FROM collaboration UNION ALL SELECT team_user.uid, team.authorize, team_repo.repo_id FROM team_repo JOIN team ON team.id = team_repo.team_id JOIN team_user ON team_user.team_id = team.id) AS given" ; PostgreSQL before 16 wants a name
                                       " WHERE repo_id = ?" only " GROUP BY user_id HAVING max(mode) > 0") repo-id more))
      (apply run! (string-append "DELETE FROM access WHERE repo_id = ?" only) repo-id more)
      (for-each (lambda (r) (insert! "access" 'user_id (hash-ref r 'user_id) 'repo_id repo-id 'mode (hash-ref r 'most))) l))))
;; everything of a repository, or nothing of it. by-hand?: they said so themselves, or have lost it: then nothing brings it back by itself
(def (set-watch! uid repo-id on?* by-hand?) (watch-parts! uid repo-id [on?* on?* on?*] by-hand?))
(def watch-keys '(watch_selection_issues watch_selection_pull_requests watch_selection_releases))
(def (watch-parts! uid repo-id parts by-hand?) ; parts: issues, pull requests, releases: #t or #f each
  (let* ((w (row "SELECT * FROM watch WHERE user_id = ? AND repo_id = ?" uid repo-id)) (source (if by-hand? 0 1)) (bits (map (lambda (p) (if p 1 0)) parts))
         (had? (and w (ormap (lambda (k) (on? (hash-ref w k))) watch-keys) #t)) (has? (and (ormap identity parts) #t)))
    (if w
      (unless (and (eqv? (on? (hash-ref w 'source)) (not by-hand?)) (andmap (lambda (k p) (eqv? (and (on? (hash-ref w k)) #t) p)) watch-keys parts))
        (apply run! "UPDATE watch SET source = ?, watch_selection_issues = ?, watch_selection_pull_requests = ?, watch_selection_releases = ?, updated_unix = ? WHERE id = ?" source (append bits [(at-now) (id-of w)])))
      (with ([issues pulls releases] bits)
        (insert! "watch" 'user_id uid 'repo_id repo-id 'source source 'watch_selection_issues issues 'watch_selection_pull_requests pulls 'watch_selection_releases releases 'created_unix (at-now) 'updated_unix (at-now))))
    (unless (eq? had? has?) (run! "UPDATE repository SET num_watches = num_watches + ? WHERE id = ?" (if has? 1 -1) repo-id))))
(def (watch-as-usual! uid repo-id) (when (setting-on? "service.AUTO_WATCH_NEW_REPOS" #t) (watch-unless-chosen! uid repo-id)))
(def (watch-unless-chosen! uid repo-id)
  (begin
    (let (w (row "SELECT source FROM watch WHERE user_id = ? AND repo_id = ?" uid repo-id)) (unless (and w (not (on? (hash-ref w 'source)))) (set-watch! uid repo-id #t #f)))))
(def (unwatch-issues! uid repo-id) (run! "DELETE FROM issue_watch WHERE user_id = ? AND issue_id IN (SELECT id FROM issue WHERE repo_id = ?)" uid repo-id))
(def (forget-if-lost! uid repo-id)          ; who can't read it any more doesn't hear of it
  (unless (at-least? (mode-of (user-by-id uid) repo-id) 1) (set-watch! uid repo-id #f #t) (unwatch-issues! uid repo-id)))
(def (unassign-if-lost! uid repo-id)
  (unless (assignable? (repo-by-id repo-id) uid) (run! "DELETE FROM issue_assignees WHERE assignee_id = ? AND issue_id IN (SELECT id FROM issue WHERE repo_id = ?)" uid repo-id)))

(on-watch-pushed! watch-unless-chosen!)

;;; Repositories of a team

(def (give-repo! team repo-id)
  (insert! "team_repo" 'org_id (hash-ref team 'org_id) 'team_id (id-of team) 'repo_id repo-id) (count-team! (id-of team)) (recalculate! repo-id)
  (for-each (cut watch-as-usual! <> repo-id) (team-member-ids team)))
(def (give-all-repos! team)
  (for-each (lambda (r) (give-repo! team (hash-ref r 'id))) (rows "SELECT id FROM repository WHERE owner_id = ? AND id NOT IN (SELECT repo_id FROM team_repo WHERE team_id = ?) ORDER BY id" (hash-ref team 'org_id) (id-of team))))
(def (add-team-repo! team repo)
  (unless (eqv? (hash-ref repo 'owner_id) (hash-ref team 'org_id)) (refuse! "This repository does not belong to the team's organization."))
  (unless (has-repo? team repo) (give-repo! team (id-of repo))))
(def (remove-team-repo! team repo)
  (when (has-repo? team repo)
    (when (on? (hash-ref team 'includes_all_repositories)) (refuse! "This team has all repositories of its organization."))
    (run! "DELETE FROM team_repo WHERE team_id = ? AND repo_id = ?" (id-of team) (id-of repo)) (count-team! (id-of team)) (recalculate! (id-of repo))
    (for-each (cut forget-if-lost! <> (id-of repo)) (team-member-ids team))))

;;; Teams

(def (check-team-name! org-id name but)     ; but: the id of the team that may have it
  (when (member (string-downcase name) '("new" "." "..")) (refuse! "This name is reserved: " name))
  (when (value "SELECT id FROM team WHERE org_id = ? AND lower_name = ? AND id <> ?" org-id (string-downcase name) but) (refuse! "This organization has a team by this name: " name)))
(def (insert-team! org-id name description mode all? creates? units)
  (let* ((id (insert! "team" 'org_id org-id 'lower_name (string-downcase name) 'name name 'description description 'authorize mode 'num_repos 0 'num_members 0 'includes_all_repositories (if all? 1 0) 'can_create_org_repo (if creates? 1 0))) (team (team-by-id id)))
    (insert-units! team units) team))
(def (new-team! org name description mode all? creates? units)
  (check-team-name! (id-of org) name 0)
  (let (team (insert-team! (id-of org) name description mode all? creates? units))
    (when all? (give-all-repos! team)) (count-org! (id-of org)) (team-by-id (id-of team))))
;; units: #f as they were
(def (change-team! team name description mode all? creates? units)
  (check-team-name! (hash-ref team 'org_id) name (id-of team))
  (when (and (owners-team? team) (not (string=? name (hash-ref team 'name)))) (refuse! "The team of the owners keeps its name."))
  (run! "UPDATE team SET name = ?, lower_name = ?, description = ?, authorize = ?, includes_all_repositories = ?, can_create_org_repo = ? WHERE id = ?" name (string-downcase name) description mode (if all? 1 0) (if creates? 1 0) (id-of team))
  (when units (run! "DELETE FROM team_unit WHERE team_id = ?" (id-of team)) (insert-units! team units))
  (unless (eqv? mode (hash-ref team 'authorize)) (for-each recalculate! (team-repo-ids team)))
  (when all? (give-all-repos! team))
  (team-by-id (id-of team)))
(def (delete-team! team)
  (when (owners-team? team) (refuse! "An organization can't be without its team of owners."))
  (let ((id (id-of team)) (repos (team-repo-ids team)) (members (team-member-ids team)))
    (for-each (lambda (b)
                (for-each (lambda (k) (let* ((l (whitelist (hash-ref b k))) (left (filter (lambda (n) (not (eqv? n id))) l)))
                                        (unless (= (length l) (length left)) (run! (string-append "UPDATE protected_branch SET " (symbol->string k) " = ? WHERE id = ?") (go-json left) (id-of b)))))
                          '(whitelist_team_i_ds merge_whitelist_team_i_ds approvals_whitelist_team_i_ds)))
              (rows "SELECT * FROM protected_branch WHERE repo_id IN (SELECT id FROM repository WHERE owner_id = ?)" (hash-ref team 'org_id)))
    (for-each (lambda (t) (run! (string-append "DELETE FROM " t " WHERE team_id = ?") id)) '("team_repo" "team_user" "team_unit" "team_invite"))
    (run! "DELETE FROM review WHERE type = 4 AND reviewer_team_id = ?" id) (run! "DELETE FROM team WHERE id = ?" id)
    (for-each recalculate! repos)
    (for-each (lambda (uid) (for-each (cut forget-if-lost! uid <>) repos) (leave-if-teamless! (hash-ref team 'org_id) uid)) members)
    (count-org! (hash-ref team 'org_id))))
(def (whitelist s) (if (member (text s) '("" "null")) [] (with-catch (lambda (_) []) (lambda () (string->json (text s))))))

;;; Members

(def (add-org-user! org-id uid)
  (unless (member-of? uid org-id)
    (insert! "org_user" 'uid uid 'org_id org-id 'is_public (if (setting-on? "service.DEFAULT_ORG_MEMBER_VISIBLE" #f) 1 0)) (count-org! org-id)))
(def (add-member! team u)
  (unless (memv (hash-ref u 'type) '(0 4 5)) (refuse! (hash-ref u 'name) " isn't somebody who can be in a team."))
  (unless (in-team? (id-of u) team)
    (add-org-user! (hash-ref team 'org_id) (id-of u))
    (insert! "team_user" 'org_id (hash-ref team 'org_id) 'team_id (id-of team) 'uid (id-of u)) (count-team! (id-of team))
    (for-each (lambda (id) (recalculate! id (id-of u)) (watch-as-usual! (id-of u) id)) (team-repo-ids team))))
(def (last-owner! org-id uid)               ; an organisation is never without an owner
  (when (and (org-owner? uid org-id) (eqv? 1 (value "SELECT count(*) FROM team_user JOIN team ON team.id = team_user.team_id WHERE team.org_id = ? AND team.authorize = 4" org-id))) (refuse! "This is the last member of the team of owners.")))
(def (remove-member! team uid)
  (when (in-team? uid team)
    (when (owners-team? team) (last-owner! (hash-ref team 'org_id) uid))
    (run! "DELETE FROM team_user WHERE team_id = ? AND uid = ?" (id-of team) uid) (count-team! (id-of team))
    (for-each (lambda (id) (recalculate! id uid) (forget-if-lost! uid id) (unassign-if-lost! uid id)) (team-repo-ids team))
    (leave-if-teamless! (hash-ref team 'org_id) uid)))
(def (leave-if-teamless! org-id uid) (unless (value "SELECT id FROM team_user WHERE org_id = ? AND uid = ?" org-id uid) (leave! org-id uid)))
(def (leave! org-id uid)                    ; out of the organisation and all its teams
  (when (member-of? uid org-id)
    (last-owner! org-id uid)
    (let ((teams (rows "SELECT * FROM team WHERE org_id = ? AND id IN (SELECT team_id FROM team_user WHERE uid = ?) ORDER BY id" org-id uid)) (open (map (cut hash-ref <> 'id) (rows "SELECT id FROM repository WHERE owner_id = ? AND is_private = 0 ORDER BY id" org-id))))
      (run! "DELETE FROM org_user WHERE org_id = ? AND uid = ?" org-id uid) (run! "DELETE FROM team_user WHERE org_id = ? AND uid = ?" org-id uid) (count-org! org-id)
      (for-each (lambda (t) (count-team! (id-of t))) teams)
      ;; the public ones aren't watched any more either, unless they are a collaborator there
      (for-each (lambda (id) (unless (value "SELECT id FROM collaboration WHERE repo_id = ? AND user_id = ?" id uid) (set-watch! uid id #f #t))) open)
      (for-each (lambda (id) (recalculate! id uid) (forget-if-lost! uid id) (unassign-if-lost! uid id)) (unique (append open (append-map* team-repo-ids teams)))))))

;;; The organisation itself

(def (salt) (hex-encode (random-bytes 16)))
;; the picture of a new account, drawn from its address or name, where Forgejo looks for it => its name
(def (draw-picture! text)
  (let* ((name (hex-encode (md5 (string->utf8 (string-downcase (string-trim text))))))
         (keep! (lambda () (unless (kept-size "avatars" name) (keep-whole! "avatars" name (identicon text (* 256 (max 1 (min 4 (or (string->number (setting "picture.AVATAR_RENDERED_SIZE_FACTOR" "2")) 2))))))))))
    ;; S3 can wait until the transaction is over; when it fails then, one is drawn when it is next asked for
    (if (and (in-one?) (away? "avatars")) (after-commit! (lambda () (with-catch (lambda (e) (log-line "error: a picture couldn't be kept: " (trouble-words e)) (run! "UPDATE user SET avatar = '' WHERE avatar = ?" name)) keep!))) (keep!))
    name))
(def (new-org! u name full-name email description website location visibility admins?)
  (usable-name! name)
  (when (and (> (or (string->number (setting "service.USERNAME_COOLDOWN_PERIOD" "0")) 0) 0) (value "SELECT id FROM user_redirect WHERE lower_name = ? AND redirect_user_id <> ?" (string-downcase name) (id-of u))) (refuse! "This name was somebody's until lately: " name))
  (run! "DELETE FROM user_redirect WHERE lower_name = ?" (string-downcase name))
  (let* ((id (insert! "user" 'lower_name (string-downcase name) 'name name 'full_name full-name 'email email 'keep_email_private 0 'email_notifications_preference "" 'passwd "" 'passwd_hash_algo "" 'must_change_password 0 'login_type 0 'login_source 0 'login_name "" 'type 1 'location location 'website website 'pronouns ""
                      'rands (salt) 'salt (salt) 'language "" 'description description 'created_unix (at-now) 'updated_unix (at-now) 'last_login_unix 0 'last_repo_visibility 0 'max_repo_creation -1 'is_active 1 'is_admin 0 'is_restricted 0 'allow_git_hook 0 'allow_import_local 0 'allow_create_organization 0 'prohibit_login 0
                      'avatar (draw-picture! name) 'avatar_email "" 'use_custom_avatar 1 'num_followers 0 'num_following 0 'num_stars 0 'num_repos 0 'num_teams 1 'num_members 1 'visibility visibility 'repo_admin_change_team_access (if admins? 1 0) 'diff_view_style "" 'theme "" 'keep_activity_private 0 'keep_pronouns_private 0 'enable_repo_unit_hints 0))
         (team (insert-team! id "Owners" "" 4 #t #t (all-units 4))))
    (add-member! team u) (user-by-id id)))
(def (change-org! org full-name email description website location visibility admins?)
  (when (string=? email "") (run! "DELETE FROM email_address WHERE uid = ? AND is_primary = 1" (id-of org)))
  (run! "UPDATE user SET full_name = ?, email = ?, description = ?, website = ?, location = ?, visibility = ?, repo_admin_change_team_access = ?, updated_unix = ? WHERE id = ?" full-name email description website location visibility (if admins? 1 0) (at-now) (id-of org)))
;; when it hides, so do the forks of its repositories, and their forks; a private one's feed and stars go. When it shows itself again they stay
;; as they are: Forgejo opens them all then, also those somebody had made private.
(def (hide-with-owner! org-id seen)
  (def (hide! r private? seen-ids)
    (let (id (id-of r))
      (unless (memv id seen-ids)
        (when (or private? (on? (hash-ref r 'is_private)))
          (run! "UPDATE action SET is_private = 1 WHERE repo_id = ?" id)
          (run! "UPDATE user SET num_stars = num_stars - 1 WHERE id IN (SELECT uid FROM star WHERE repo_id = ?)" id) (run! "DELETE FROM star WHERE repo_id = ?" id) (run! "UPDATE repository SET num_stars = 0 WHERE id = ?" id))
        (let (hides? (or private? (on? (hash-ref r 'is_private)) (and (eqv? (hash-ref r 'owner_id) org-id) (eqv? seen 2))))
          (when hides?
            (for-each (lambda (f)
                        (unless (on? (hash-ref f 'is_private)) (run! "UPDATE repository SET is_private = 1, updated_unix = ? WHERE id = ?" (at-now) (id-of f)))
                        (hide! f #t (cons id seen-ids)))
                      (rows "SELECT * FROM repository WHERE fork_id = ? ORDER BY id" id)))))))
  (for-each (cut hide! <> #f []) (rows "SELECT * FROM repository WHERE owner_id = ? ORDER BY id" org-id)))
(def (delete-org! org)
  (let (id (id-of org))
    (when (value "SELECT id FROM repository WHERE owner_id = ? LIMIT 1" id) (refuse! "This organization still has repositories."))
    (when (value "SELECT id FROM package WHERE owner_id = ? LIMIT 1" id) (refuse! "This organization still has packages."))
    (keep-copy! of-user id)
    (run! "UPDATE user SET num_following = num_following - 1 WHERE id IN (SELECT user_id FROM follow WHERE follow_id = ?)" id) (delete-projects-of! id)
    ;; its applications too, and what people granted them, or these would get new tokens for ever; and its settings, which hold keys packages are signed with
    (for-each (lambda (t) (run! (string-append "DELETE FROM " t) id))
              '("oauth2_authorization_code WHERE grant_id IN (SELECT id FROM oauth2_grant WHERE application_id IN (SELECT id FROM oauth2_application WHERE uid = ?))" "oauth2_grant WHERE application_id IN (SELECT id FROM oauth2_application WHERE uid = ?)" "oauth2_application WHERE uid = ?" "user_setting WHERE user_id = ?"))
    (for-each (lambda (t) (run! (string-append "DELETE FROM " t " = ?") id))
              '("team WHERE org_id" "org_user WHERE org_id" "team_user WHERE org_id" "team_unit WHERE org_id" "team_invite WHERE org_id" "secret WHERE owner_id" "action_runner WHERE owner_id" "action_runner_token WHERE owner_id" "forgejo_blocked_user WHERE user_id" "follow WHERE follow_id" "user WHERE id"))))
(def (forget-files! org)                    ; after the rows are gone: its folder, only if there is nothing in it, and its picture, if nobody else has it
  (let ((folder (string-append (repositories) "/" (hash-ref org 'lower_name))) (picture (text (hash-ref org 'avatar))))
    (with-catch void (lambda () (when (and (file-exists? folder) (null? (directory-files folder))) (delete-directory folder))))
    (when (and (rx-find "^[0-9a-f]{32,64}$" picture) (not (value "SELECT id FROM user WHERE avatar = ? LIMIT 1" picture))) (forget-kept! "avatars" picture))))

;;; Following and blocking

(def (follow! id other)
  (unless (or (eqv? id other) (value "SELECT id FROM follow WHERE user_id = ? AND follow_id = ?" id other) (value "SELECT id FROM forgejo_blocked_user WHERE (user_id = ? AND block_id = ?) OR (user_id = ? AND block_id = ?)" id other other id))
    (insert! "follow" 'user_id id 'follow_id other 'created_unix (at-now)) (run! "UPDATE user SET num_followers = num_followers + 1 WHERE id = ?" other) (run! "UPDATE user SET num_following = num_following + 1 WHERE id = ?" id)))
(def (unfollow! id other)
  (when (value "SELECT id FROM follow WHERE user_id = ? AND follow_id = ?" id other)
    (run! "DELETE FROM follow WHERE user_id = ? AND follow_id = ?" id other) (run! "UPDATE user SET num_followers = num_followers - 1 WHERE id = ?" other) (run! "UPDATE user SET num_following = num_following - 1 WHERE id = ?" id)))
(def (block! by id)                         ; by: a user or an organisation
  (let (me (id-of by))
    (unless (or (eqv? me id) (value "SELECT id FROM forgejo_blocked_user WHERE user_id = ? AND block_id = ?" me id))
      (insert! "forgejo_blocked_user" 'block_id id 'user_id me 'created_unix (at-now))
      (unfollow! id me) (unfollow! me id)
      (for-each (lambda (r) (set-watch! id (hash-ref r 'repo_id) #f #t))
                (rows "SELECT repo_id FROM watch WHERE user_id = ? AND (watch_selection_issues OR watch_selection_pull_requests OR watch_selection_releases) AND repo_id IN (SELECT id FROM repository WHERE owner_id = ?)" id me))
      (let (shared (rows "SELECT id, repo_id FROM collaboration WHERE user_id = ? AND repo_id IN (SELECT id FROM repository WHERE owner_id = ?)" id me))
        (for-each (lambda (r) (run! "DELETE FROM collaboration WHERE id = ?" (id-of r)) (recalculate! (hash-ref r 'repo_id) id)) shared))
      ;; what the other one offers is refused, and with it goes the look at it that came with the offer (drop-transfer! in repo-changes.ss)
      (let (offered (rows "SELECT c.id, c.repo_id FROM collaboration c JOIN repo_transfer t ON t.repo_id = c.repo_id AND t.recipient_id = c.user_id WHERE t.doer_id = ? AND t.recipient_id = ? AND c.mode = 1 AND c.created_unix = t.created_unix" id me))
        (for-each (lambda (r) (run! "DELETE FROM collaboration WHERE id = ?" (id-of r)) (recalculate! (hash-ref r 'repo_id) me)) offered))
      (run! "UPDATE repository SET status = 0 WHERE id IN (SELECT repo_id FROM repo_transfer WHERE doer_id = ? AND recipient_id = ?)" id me) (run! "DELETE FROM repo_transfer WHERE doer_id = ? AND recipient_id = ?" id me)
      (run! "DELETE FROM action_user WHERE user_id = ? AND repo_id IN (SELECT id FROM repository WHERE owner_id = ?)" id me))))
(def (unblock! by id) (run! "DELETE FROM forgejo_blocked_user WHERE user_id = ? AND block_id = ?" (id-of by) id))
