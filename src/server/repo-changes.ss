;;; repo-changes.ss: what changes a repository as a whole: its name, owner, visibility, parts, collaborators, deploy keys, topics; who
;;; watches and stars it; archiving and deleting it (services/repository/repository.go, transfer.go, delete.go, models/repo_transfer.go,
;;; models/asymkey/ssh_key_deploy.go, models/repo/topic.go, star.go). Callers have checked who may. What can't be done is raised as
;;; `fault-of-repo` (repositories.ss). Rows and folders change together or not at all: folders move last, and back when anything fails.
(import (only-in "lfs" drop-orphans!) :std/string/misc "../text/patterns" :std/encoding/hex :std/encoding/json (only-in :std/crypto/random random-bytes)
        (only-in "issue-view" issue-by-id) "../template/value" "settings" "helpers" "db" (only-in "quota" enough-room!) "reports" "events" "git" "model" "web" "issues" "issue-write" "pushes" "holding" "orgs" "repositories"
        (only-in "accounts" key-line-of fingerprint-of) (only-in "files" uuid? place-of-file) (only-in "storage" forget-kept! forget-below!) (only-in "git" branch-commit) (only-in "vulnerabilities" forget-reports-of!))
(export #t)

;;; Rows and folders together

;; body gets (move! from to). It runs in a transaction, and no merge or change of files runs beside it in the folders that may move.
;; places: (lambda () …) => those. A repository may have got another name while we waited for its folder: then we wait for that one
(def (with-moves places body)
  (let again ()
    (let* ((l (places)) (done (holding l (lambda () (and (equal? l (places)) [(moving body)]))))) (if done (car done) (again)))))
(def (folders-of repo) (let (repo (repo-by-id (id-of repo))) (if repo [(repo-path repo) (wiki-path repo)] [])))
(def (moving body)
      (let (done [])
        (def (move! from to) (rename-file from to) (set! done (cons (cons from to) done)))
        (def (back! m) (with-catch (lambda (_) (log-line "error: a folder has to be moved back by hand, from " (cdr m) " to " (car m))) (lambda () (rename-file (cdr m) (car m)))))
        (def (left! m) (log-line "error: look whether the change is in the database. If not, this folder has to be moved back by hand, from " (cdr m) " to " (car m)))
        (with-catch (lambda (e) (for-each (if (unsettled? e) left! back!) done) (raise e))
                    (lambda () (in-transaction (lambda () (body move!)))))))
(def (as-now repo) (or (repo-by-id (id-of repo)) (fault! 'gone (hash-ref repo 'name)))) ; as it is now: somebody may have been faster
(def (wiki-path repo) (let (p (repo-path repo)) (string-append (substring p 0 (- (string-length p) 4)) ".wiki.git")))
(def (check-place! owner name)              ; nothing by this name, neither rows nor folders
  (when (repo-by-name owner name) (fault! 'exists name))
  (let (path (folder-of owner name)) (when (or (in-the-way? path) (in-the-way? (string-append (substring path 0 (- (string-length path) 4)) ".wiki.git"))) (fault! 'files name))))
(def (take-along! move! old new)            ; its folders, to where its rows say they are now
  (let ((from (repo-path old)) (to (repo-path new)))
    (unless (string=? from to)
      (let (folder (path-directory to)) (unless (file-exists? folder) (create-directory folder)))
      (move! from to) (when (in-the-way? (wiki-path old)) (move! (wiki-path old) (wiki-path new)))
      (forget-folder! from) (forget-folder! to))))
(def (leave-word! owner-id low id)          ; who comes by the old address is sent on
  (run! "DELETE FROM repo_redirect WHERE owner_id = ? AND lower_name = ?" owner-id low)
  (insert! "repo_redirect" 'owner_id owner-id 'lower_name low 'redirect_repo_id id))
(def (nothing-leads-away! owner-id low) (run! "DELETE FROM repo_redirect WHERE owner_id = ? AND lower_name = ?" owner-id low))

;;; Name, description, website, visibility. changes: ((name . text) (description . text) (website . text) (template . #t or #f) (private . #t or #f)), those that are to change

(def (change-repo! doer repo changes)       ; => its row afterwards
  (let (new (with-moves (lambda () (folders-of repo))
             (lambda (move!)
               (let* ((repo (as-now repo)) (id (id-of repo)) (given (lambda (k now) (let (p (assq k changes)) (if p (cdr p) now)))) (was? (and (on? (hash-ref repo 'is_private)) #t)))
                 (rename-rows! doer repo (given 'name (hash-ref repo 'name)))
                 (keep-copy! of-repo id)
                 (run! "UPDATE repository SET description = ?, website = ?, is_template = ?, updated_unix = ? WHERE id = ?" (given 'description (text (hash-ref repo 'description))) (given 'website (text (hash-ref repo 'website))) (if (on? (given 'template (hash-ref repo 'is_template))) 1 0) (now) id)
                 (let (private? (let (base (and (on? (hash-ref repo 'is_fork)) (repo-by-id (or (hash-ref repo 'fork_id) 0)))) (if base (hides? base) (and (given 'private was?) #t)))) ; a fork is seen by who sees what it was made from
                   (unless (eq? private? was?)
                     (when (and was? (always-private?) (not (on? (hash-ref doer 'is_admin)))) (fault! 'public (hash-ref repo 'name)))
                     (set-private! id private?)))
                 (let (new (repo-by-id id)) (take-along! move! repo new) new)))))
    (mark-shown! (id-of new)) new))
(def (rename-rows! doer repo name)
  (let ((low (string-downcase name)) (old (hash-ref repo 'lower_name)) (id (id-of repo)) (owner (user-by-id (hash-ref repo 'owner_id))))
    (cond
     ((string=? name (hash-ref repo 'name)))
     ((begin (keep-copy! of-repo id) #f))
     ((string=? low old) (run! "UPDATE repository SET name = ? WHERE id = ?" name id))
     (else
      (check-repo-name! name) (check-place! owner name)
      (run! "UPDATE repository SET name = ?, lower_name = ? WHERE id = ?" name low id)
      (nothing-leads-away! (id-of owner) low) (leave-word! (id-of owner) old id)
      (feed! doer (repo-by-id id) 'code 2 (hash-ref repo 'name) 0)))))
(def (hides? repo) (and (or (on? (hash-ref repo 'is_private)) (eqv? 2 (hash-ref (user-by-id (hash-ref repo 'owner_id)) 'visibility))) #t))
(def (forks-of id) (rows "SELECT * FROM repository WHERE fork_id = ? ORDER BY id" id))
;; and its forks with it, and their forks: that is what Forgejo's page warns of
(def (set-private! id private? (seen []))
  (unless (memv id seen)
    (run! "UPDATE repository SET is_private = ?, updated_unix = ? WHERE id = ?" (if private? 1 0) (now) id)
    (when private?
      (run! "UPDATE action SET is_private = 1 WHERE repo_id = ?" id)
      (run! "UPDATE user SET num_stars = num_stars - 1 WHERE id IN (SELECT uid FROM star WHERE repo_id = ?)" id) (run! "DELETE FROM star WHERE repo_id = ?" id) (run! "UPDATE repository SET num_stars = 0 WHERE id = ?" id))
    (recalculate! id)
    (let (below? (hides? (repo-by-id id))) (for-each (lambda (f) (set-private! (id-of f) below? (cons id seen))) (forks-of id)))))
(def (mark-shown! id (seen []))             ; the file by which git's own server tells public ones
  (let* ((r (and (not (memv id seen)) (repo-by-id id))) (owner (and r (user-by-id (hash-ref r 'owner_id)))))
    (when owner
      (let (shown? (shown? (on? (hash-ref r 'is_private)) owner))
        (for-each
         (lambda (folder)                   ; the wiki's too, when there is one
           (when (in-the-way? folder)
             (let (file (string-append folder "/git-daemon-export-ok"))
               (with-catch (lambda (_) (log-line "error: could not be written or removed: " file))
                 (lambda () (cond ((eq? shown? (in-the-way? file))) (shown? (call-with-output-file file void)) (else (delete-file file))))))))
         [(repo-path r) (wiki-path r)]))
      (for-each (lambda (f) (mark-shown! (id-of f) (cons id seen))) (forks-of id)))))

;; when who owns them becomes hidden or public: the files of all their repositories
(def (mark-shown-of! id) (after-commit! (lambda () (for-each (lambda (r) (mark-shown! (id-of r))) (rows "SELECT id FROM repository WHERE owner_id = ?" id)))))
(def (set-trust! repo n) (unless (eqv? n (or (hash-ref repo 'trust_model) 0)) (run! "UPDATE repository SET trust_model = ?, updated_unix = ? WHERE id = ?" n (now) (id-of repo))))
(def (set-health-check! repo on?*) (run! "UPDATE repository SET is_fsck_enabled = ?, updated_unix = ? WHERE id = ?" (if on?* 1 0) (now) (id-of repo)))
(def (set-archived! repo archived?)
  (in-transaction
   (lambda ()
     (run! "UPDATE repository SET is_archived = ?, archived_unix = ? WHERE id = ?" (if archived? 1 0) (if archived? (now) 0) (id-of repo))
     (if archived? (forget-schedules! (id-of repo)) (tell! #f (repo-by-id (id-of repo)) 'default-branch)))))
(def (forget-schedules! id) (run! "DELETE FROM action_schedule_spec WHERE repo_id = ?" id) (run! "DELETE FROM action_schedule WHERE repo_id = ?" id))
(def (convert-fork! repo)                   ; it stands for itself from now on
  (in-transaction
   (lambda ()
     (let (repo (as-now repo))
       (unless (on? (hash-ref repo 'is_fork)) (fault! 'gone (hash-ref repo 'name)))
       (run! "UPDATE repository SET num_forks = num_forks - 1 WHERE id = ?" (hash-ref repo 'fork_id))
       (run! "UPDATE repository SET is_fork = 0, fork_id = 0, updated_unix = ? WHERE id = ?" (now) (id-of repo))))))

;;; Its parts. on: ((type config default-permissions) …), off: types. closes-anywhere?: a commit in any branch closes the issues it names

(def (set-units! repo on off closes-anywhere?)
  (in-transaction
   (lambda ()
     (let (id (id-of repo))
       (for-each (lambda (t) (run! "DELETE FROM repo_unit WHERE repo_id = ? AND type = ?" id t)) (append off (map car on)))
       (for-each (lambda (u) (insert! "repo_unit" 'repo_id id 'type (car u) 'config (cadr u) 'created_unix (now) 'default_permissions (caddr u))) on)
       (when (memv 10 off) (forget-schedules! id))
       (unless (eqv? closes-anywhere? (and (on? (hash-ref repo 'close_issues_via_commit_in_any_branch)) #t))
         (run! "UPDATE repository SET close_issues_via_commit_in_any_branch = ?, updated_unix = ? WHERE id = ?" (if closes-anywhere? 1 0) (now) id))))))

;;; Collaborators; in a transaction

(def (collaborator repo uid) (row "SELECT * FROM collaboration WHERE repo_id = ? AND user_id = ?" (id-of repo) uid))
(def (set-collaborator! repo uid mode)      ; mode: 1 to 3
  (let (c (collaborator repo uid))
    (cond ((not c) (insert! "collaboration" 'repo_id (id-of repo) 'user_id uid 'mode mode 'created_unix (now) 'updated_unix (now)))
          ((not (eqv? mode (hash-ref c 'mode))) (run! "UPDATE collaboration SET mode = ?, updated_unix = ? WHERE id = ?" mode (now) (id-of c))))
    (recalculate! (id-of repo) uid) (unassign-if-lost! uid (id-of repo))))
(def (remove-collaborator! repo uid)        ; #f: they weren't one
  (and (collaborator repo uid)
       (let (id (id-of repo))
         (run! "DELETE FROM collaboration WHERE repo_id = ? AND user_id = ?" id uid) (recalculate! id uid)
         (set-watch! uid id #f #t) (forget-if-lost! uid id) (unassign-if-lost! uid id) #t)))

;;; Deploy keys: a key that opens one repository. The same key may open several, but never be somebody's own as well; in a transaction

(def (deploy-keys repo) (rows "SELECT d.*, k.content FROM deploy_key d JOIN public_key k ON k.id = d.key_id WHERE d.repo_id = ? ORDER BY d.id" (id-of repo)))
(def (deploy-key repo id) (row "SELECT d.*, k.content FROM deploy_key d JOIN public_key k ON k.id = d.key_id WHERE d.id = ? AND d.repo_id = ?" id (id-of repo)))
(def (add-deploy-key! repo title line write?) ; line: what key-line-of gave => its row
  (let* ((mark (fingerprint-of (cadr (string-split line #\space)))) (id (id-of repo)) (mode (if write? 2 1)) (at (now)) (known (row "SELECT * FROM public_key WHERE fingerprint = ?" mark)))
    (when (and known (not (eqv? (hash-ref known 'type) 2))) (fault! 'key-taken title))
    (when (and known (value "SELECT id FROM deploy_key WHERE key_id = ? AND repo_id = ?" (id-of known) id)) (fault! 'key-here title))
    (when (value "SELECT id FROM deploy_key WHERE repo_id = ? AND name = ?" id title) (fault! 'key-named title))
    (let (key (if known (id-of known) (insert! "public_key" 'owner_id 0 'name title 'fingerprint mark 'content line 'mode mode 'type 2 'login_source_id 0 'created_unix at 'updated_unix at 'verified 0)))
      (deploy-key repo (insert! "deploy_key" 'key_id key 'repo_id id 'name title 'fingerprint mark 'mode mode 'created_unix at 'updated_unix at)))))
(def (drop-deploy-key! key)                 ; the key itself goes with its last use
  (run! "DELETE FROM deploy_key WHERE id = ?" (id-of key)) (forget-key! (hash-ref key 'key_id)))
(def (forget-key! id) (run! "DELETE FROM public_key WHERE id = ? AND type = 2 AND id NOT IN (SELECT key_id FROM deploy_key)" id))

;;; Stars and topics; in a transaction

(def (starred? u repo) (and (value "SELECT id FROM star WHERE uid = ? AND repo_id = ?" (id-of u) (id-of repo)) #t))
(def (star! u repo on?*)
  (unless (eq? on?* (starred? u repo))
    (if on?* (insert! "star" 'uid (id-of u) 'repo_id (id-of repo) 'created_unix (now)) (run! "DELETE FROM star WHERE uid = ? AND repo_id = ?" (id-of u) (id-of repo)))
    (let (n (if on?* 1 -1)) (run! "UPDATE repository SET num_stars = num_stars + ? WHERE id = ?" n (id-of repo)) (run! "UPDATE user SET num_stars = num_stars + ? WHERE id = ?" n (id-of u)))))

(def most-topics 25)
(def (topic-name? s) (and (<= (string-length s) 35) (rx-find "^[a-z0-9][-.a-z0-9]*$" s) #t))
(def (sorted-topics l)                      ; what was typed => the good ones, the bad ones
  (let (l (unique (filter (lambda (s) (not (string=? s ""))) (map (lambda (s) (string-downcase (string-trim s))) l)))) (values (filter topic-name? l) (filter (lambda (s) (not (topic-name? s))) l))))
(def (topics-of repo) (map (cut hash-ref <> 'name) (rows "SELECT topic.name FROM topic JOIN repo_topic ON repo_topic.topic_id = topic.id WHERE repo_topic.repo_id = ? ORDER BY topic.name" (id-of repo))))
(def (add-topic! repo name)
  (let* ((t (row "SELECT * FROM topic WHERE name = ?" name)) (at (now)))
    (if t (run! "UPDATE topic SET repo_count = repo_count + 1, updated_unix = ? WHERE id = ?" at (id-of t)) #f)
    (let (id (if t (id-of t) (insert! "topic" 'name name 'repo_count 1 'created_unix at 'updated_unix at)))
      (run! "INSERT INTO repo_topic (repo_id, topic_id) VALUES (?, ?)" (id-of repo) id))))
(def (drop-topic! repo name)
  (let (t (row "SELECT * FROM topic WHERE name = ?" name))
    (run! "UPDATE topic SET repo_count = repo_count - 1, updated_unix = ? WHERE id = ?" (now) (id-of t)) (run! "DELETE FROM repo_topic WHERE repo_id = ? AND topic_id = ?" (id-of repo) (id-of t))))
(def (set-topics! repo names)
  (let (had (topics-of repo))
    (for-each (lambda (n) (unless (member n had) (add-topic! repo n))) names)
    (for-each (lambda (n) (unless (member n names) (drop-topic! repo n))) had)
    (run! "UPDATE repository SET topics = ?, updated_unix = ? WHERE id = ?" (go-json (topics-of repo)) (now) (id-of repo))))

;;; Giving it away. At once when who gives it could make it there themselves, else when the other side says yes

(def (transfer! doer repo to teams)         ; teams: of an organisation it goes to => its row, and #t when it is there already
  (let (done? (with-moves (lambda () (folders-of repo))
               (lambda (move!)
                 (let (repo (as-now repo))
                   (check-teams! to teams) (enough-room! to "size:repos:all") (when (blocked? doer (id-of to)) (fault! 'blocked (hash-ref to 'name)))
                   (unless (eqv? 0 (hash-ref repo 'status)) (fault! (if (eqv? 2 (hash-ref repo 'status)) 'waiting 'busy) (hash-ref repo 'name)))
                   (cond
                    ((or (on? (hash-ref doer 'is_admin)) (eqv? (id-of doer) (id-of to)) (and (organization? to) (makes-repos-in? doer to))) (give-away! doer repo to teams move!) #t)
                    (else
                     (when (repo-by-name to (hash-ref repo 'name)) (fault! 'exists (hash-ref repo 'name)))
                     (offer! doer repo to teams) #f))))))
    (let (new (repo-by-id (id-of repo))) (when done? (mark-shown! (id-of new))) (values new done?))))
(def (check-teams! to teams) (for-each (lambda (t) (unless (eqv? (hash-ref t 'org_id) (id-of to)) (fault! 'team (hash-ref t 'name)))) teams))
(def (offer! doer repo to teams)
  (let ((id (id-of repo)) (at (now)))
    ;; who is to decide has to see it
    (unless (or (organization? to) (value "SELECT id FROM access WHERE repo_id = ? AND user_id = ? AND mode > 0" id (id-of to)) (not (hides? repo)))
      (set-collaborator! repo (id-of to) 1) (run! "UPDATE collaboration SET created_unix = ? WHERE repo_id = ? AND user_id = ?" at id (id-of to))) ; the same second as the offer's: so drop-transfer! knows it
    (run! "UPDATE repository SET status = 2 WHERE id = ?" id)
    (insert! "repo_transfer" 'doer_id (id-of doer) 'recipient_id (id-of to) 'repo_id id 'team_i_ds (go-json (map id-of teams)) 'created_unix at 'updated_unix at)
    (for-each (lambda (uid) (insert! "notification" 'user_id uid 'repo_id id 'status 1 'source 4 'issue_id 0 'comment_id 0 'created_unix at 'updated_unix at))
              (if (organization? to) (map (cut hash-ref <> 'uid) (rows "SELECT DISTINCT team_user.uid FROM team_user JOIN team ON team.id = team_user.team_id WHERE team.org_id = ? AND (team.authorize = 4 OR team.can_create_org_repo = 1) ORDER BY team_user.uid" (id-of to))) [(id-of to)]))
    (post! doer repo to 'offer)))
(def (accept-transfer! u repo)              ; => its row at the new place
  (let (new (with-moves (lambda () (folders-of repo))
             (lambda (move!)
               (let* ((repo (as-now repo)) (t (transfer-of repo)))
                 (unless (and t (may-accept? u t)) (fault! 'gone (hash-ref repo 'name)))
                 (let ((to (user-by-id (hash-ref t 'recipient_id))) (ids (let (l (with-catch (lambda (_) []) (lambda () (string->json (text (hash-ref t 'team_i_ds))))))  (if (list? l) l []))))
                   (enough-room! to "size:repos:all")
                   (give-away! (or (user-by-id (hash-ref t 'doer_id)) u) repo to (filter (lambda (t) (and t (eqv? (hash-ref t 'org_id) (id-of to)))) (map team-by-id ids)) move!))
                 (repo-by-id (id-of repo))))))
    (mark-shown! (id-of new)) new))
;; refused or taken back; in a transaction. Who was let in only to decide has nothing to see there any more (Forgejo leaves them in)
(def (drop-transfer! repo)
  (let (l (rows "SELECT c.user_id FROM collaboration c JOIN repo_transfer t ON t.repo_id = c.repo_id AND t.recipient_id = c.user_id WHERE t.repo_id = ? AND c.mode = 1 AND c.created_unix = t.created_unix" (id-of repo)))
    (for-each (lambda (r) (remove-collaborator! repo (hash-ref r 'user_id))) l))
  (run! "UPDATE repository SET status = 0 WHERE id = ?" (id-of repo)) (run! "DELETE FROM repo_transfer WHERE repo_id = ?" (id-of repo)))

(def (give-away! doer repo to teams move!)
  (let* ((id (id-of repo)) (old (user-by-id (hash-ref repo 'owner_id))) (org? (organization? old)) (watchers (map (cut hash-ref <> 'user_id) (rows "SELECT user_id FROM watch WHERE repo_id = ?" id))))
    (check-place! to (hash-ref repo 'name))
    (run! "UPDATE repository SET owner_id = ?, owner_name = ?, status = 0, updated_unix = ? WHERE id = ?" (id-of to) (hash-ref to 'name) (now) id)
    (run! "DELETE FROM collaboration WHERE repo_id = ? AND (user_id = ? OR user_id IN (SELECT uid FROM org_user WHERE org_id = ?) OR user_id IN (SELECT block_id FROM forgejo_blocked_user WHERE user_id = ?))" id (id-of to) (id-of to) (id-of to))
    (when org? (forget-teams! id))
    ;; its runners belong to who gave it away: they would be told the new owner's secrets
    (run! "UPDATE action_runner SET deleted = ? WHERE repo_id = ? AND (deleted IS NULL OR deleted = 0)" (now) id) (run! "DELETE FROM action_runner_token WHERE repo_id = ?" id)
    (let (new (repo-by-id id))
      (when (organization? to)
        (for-each (lambda (t) (unless (has-repo? t new) (give-repo! t id))) (append (rows "SELECT * FROM team WHERE org_id = ? AND includes_all_repositories = 1 ORDER BY CASE WHEN authorize = 4 THEN 0 ELSE 1 END, lower_name" (id-of to)) teams)))
      (recalculate! id)
      (run! "UPDATE user SET num_repos = num_repos + 1 WHERE id = ?" (id-of to)) (run! "UPDATE user SET num_repos = num_repos - 1 WHERE id = ?" (id-of old))
      (set-watch! (id-of doer) id #t #t)
      (when org?
        (set-watch! (id-of old) id #f #t)
        (let ((theirs "(SELECT label.id FROM label WHERE label.org_id <> 0 AND label.org_id <> ?)") (used (map id-of (rows "SELECT id FROM label WHERE org_id = ? AND id IN (SELECT label_id FROM issue_label WHERE issue_id IN (SELECT id FROM issue WHERE repo_id = ?))" (id-of old) id))))
          (run! (string-append "DELETE FROM issue_label WHERE issue_id IN (SELECT id FROM issue WHERE repo_id = ?) AND label_id IN " theirs) id (id-of to))
          (run! (string-append "DELETE FROM comment WHERE type = 7 AND issue_id IN (SELECT id FROM issue WHERE repo_id = ?) AND label_id IN " theirs) id (id-of to))
          (for-each count-label! used)))
      (for-each (lambda (uid) (let (u (user-by-id uid)) (when (and u (not (organization? u))) (forget-if-lost! uid id)))) watchers)
      (run! "DELETE FROM repo_transfer WHERE repo_id = ?" id)
      (nothing-leads-away! (id-of to) (hash-ref repo 'lower_name)) (leave-word! (id-of old) (hash-ref repo 'lower_name) id)
      (feed! doer new 'code 8 (string-append (hash-ref old 'name) "/" (hash-ref repo 'name)) 0)
      (take-along! move! repo new))))
(def (forget-teams! id)
  (let (teams (map (cut hash-ref <> 'team_id) (rows "SELECT team_id FROM team_repo WHERE repo_id = ?" id))) (run! "DELETE FROM team_repo WHERE repo_id = ?" id) (for-each count-team! teams)))

;;; Deleting it, with all that names it. Forgejo leaves a few rows behind (reviews, assignees, transfers, renamed branches)

(def its-issues "(SELECT id FROM issue WHERE repo_id = ?)")
(def its-tasks "(SELECT id FROM action_task WHERE repo_id = ?)")
(def its-tables                             ; in an order the database's own rules allow; each names the repository once
  (append
   (map (cut string-append <> " IN " its-issues)
        '("stopwatch WHERE issue_id" "tracked_time WHERE issue_id" "reaction WHERE issue_id" "issue_content_history WHERE issue_id" "issue_label WHERE issue_id" "issue_dependency WHERE issue_id" "issue_dependency WHERE dependency_id" "issue_assignees WHERE issue_id" "issue_user WHERE issue_id"
          "issue_watch WHERE issue_id" "project_issue WHERE issue_id" "review WHERE issue_id" "comment WHERE dependent_issue_id" "comment WHERE issue_id"))
   '("review_state WHERE pull_id IN (SELECT id FROM pull_request WHERE base_repo_id = ?)" "pull_auto_merge WHERE pull_id IN (SELECT id FROM pull_request WHERE base_repo_id = ?)" "pull_request WHERE base_repo_id = ?" "comment WHERE ref_repo_id = ?"
     "issue_label WHERE label_id IN (SELECT id FROM label WHERE repo_id = ?)" "project_issue WHERE project_id IN (SELECT id FROM project WHERE repo_id = ?)" "project_board WHERE project_id IN (SELECT id FROM project WHERE repo_id = ?)" "hook_task WHERE hook_id IN (SELECT id FROM webhook WHERE repo_id = ?)"
     "action_task_step_summary WHERE repo_id = ?")
   (map (cut string-append <> " IN " its-tasks) '("action_task_output WHERE task_id"))
   (map (cut string-append <> " WHERE repo_id = ?")
        '("action_task_step" "action_task" "action_run_job" "action_run" "action_runner" "action_runner_token" "action_schedule_spec" "action_schedule" "action_artifact" "action_user" "action_variable" "action_tasks_version" "secret"
          "access" "access_token_resource_repo" "authorized_integ_resource_repo" "action" "attachment" "branch" "collaboration" "commit_status" "commit_status_index" "commit_status_summary" "deploy_key" "following_repo" "forgejo_repo_flag" "label" "language_stat" "lfs_lock" "milestone" "mirror"
          "notification" "project" "protected_branch" "protected_tag" "push_mirror" "release" "renamed_branch" "repo_archive_download_count" "repo_archiver" "repo_indexer_status" "repo_topic" "repo_transfer" "repo_unit" "star" "task" "watch" "webhook" "issue"))
   '("lfs_meta_object WHERE repository_id = ?" "issue_index WHERE group_id = ?" "action_run_index WHERE group_id = ?" "repo_redirect WHERE redirect_repo_id = ?" "repository WHERE id = ?")))

(def (delete-repo! doer repo) (patiently 300 (lambda () (delete-repo-now! doer repo)))) ; a big one has many rows
(def (delete-repo-now! doer repo)
  (close-pulls-from! doer repo)
  (let* ((id (id-of repo)) (files []) (large []) (aside (string-append (repositories) "/.forgerbil-gone-" (hex-encode (random-bytes 12)))) (aside-wiki (string-append aside "-wiki")))
    (with-moves (lambda () (folders-of repo))
     (lambda (move!)
       (let ((repo (as-now repo)) (keys (map (cut hash-ref <> 'key_id) (rows "SELECT key_id FROM deploy_key WHERE repo_id = ?" id))))
         (keep-repo! id) (set! files (files-of repo)) (set! large (map (cut hash-ref <> 'oid) (rows "SELECT oid FROM lfs_meta_object WHERE repository_id = ?" id)))
         (tell! doer repo 'repository "deleted") ; before its own hooks go
         (run! "UPDATE user SET num_stars = num_stars - 1 WHERE id IN (SELECT uid FROM star WHERE repo_id = ?)" id)
         (run! "UPDATE user SET num_repos = num_repos - 1 WHERE id = ?" (hash-ref repo 'owner_id))
         (run! "UPDATE topic SET repo_count = repo_count - 1 WHERE id IN (SELECT topic_id FROM repo_topic WHERE repo_id = ?)" id)
         (when (on? (hash-ref repo 'is_fork)) (run! "UPDATE repository SET num_forks = num_forks - 1 WHERE id = ?" (hash-ref repo 'fork_id)))
         (run! "UPDATE repository SET fork_id = 0, is_fork = 0 WHERE fork_id = ?" id) (run! "UPDATE package SET repo_id = 0 WHERE repo_id = ?" id)
         (forget-teams! id)
         (forget-reports-of! id)            ; private reports of holes: vulnerabilities.ss
         (for-each (lambda (t) (run! (string-append "DELETE FROM " t) id)) its-tables)
         (for-each forget-key! keys)
         (when (in-the-way? (repo-path repo)) (move! (repo-path repo) aside)) (when (in-the-way? (wiki-path repo)) (move! (wiki-path repo) aside-wiki))
         (forget-folder! (repo-path repo)))))
    (for-each (lambda (path) (with-catch (lambda (_) (log-line "error: could not be removed: " path)) (lambda () (remove-folder! path)))) [aside aside-wiki])
    (for-each (lambda (f) ((if (string=? (car f) "repo-archive") forget-below! forget-kept!) (car f) (cdr f))) files)
    (after-commit! (lambda () (with-catch (lambda (e) (log-line "error: LFS files of a deleted repository were left: " (call-with-output-string (cut display-exception e <>)))) (lambda () (drop-orphans! large)))))))
;; its branches go: pull requests from them into other repositories can't be merged any more
(def (close-pulls-from! doer repo)
  (for-each (lambda (r) (let (i (issue-by-id (hash-ref r 'issue_id))) (when i (in-transaction (lambda () (set-closed! doer (repo-by-id (hash-ref i 'repo_id)) i #t))))))
            (rows "SELECT p.issue_id FROM pull_request p JOIN issue i ON i.id = p.issue_id WHERE p.head_repo_id = ? AND p.base_repo_id <> ? AND p.has_merged = 0 AND i.is_closed = 0 ORDER BY p.id" (id-of repo) (id-of repo))))
(def (plain-path? s) (and (not (string=? s "")) (andmap (lambda (n) (not (member n '("" "." "..")))) (string-split s #\/))))
(def (files-of repo)                        ; outside of its folder: what belongs to nothing else, ((area . name) …). LFS files aren't here: somebody may be getting one just now (drop-orphans!)
  (let* ((id (id-of repo)) (under (lambda (area names) (map (cut cons area <>) (filter plain-path? (map text names))))) (column (lambda (k sql . values*) (map (cut hash-ref <> k) (apply rows sql values*)))))
    (append
     (filter-map (lambda (u) (and (uuid? u) (cons "attachments" (place-of-file u))))
                 (column 'uuid "SELECT uuid FROM attachment WHERE repo_id = ? OR issue_id IN (SELECT id FROM issue WHERE repo_id = ?) OR release_id IN (SELECT id FROM release WHERE repo_id = ?)" id id id))
     [(cons "repo-archive" (number->string id))]
     (under "repo-avatars" (let (a (text (hash-ref repo 'avatar))) (if (rx-find "^[0-9a-f-]+$" a) [a] [])))
     (under "actions_log" (column 'log_filename "SELECT log_filename FROM action_task WHERE repo_id = ? AND log_in_storage = 1" id))
     (under "actions_artifacts" (column 'storage_path "SELECT storage_path FROM action_artifact WHERE repo_id = ?" id)))))

(def (delete-wiki! repo)                    ; the row and the folder together, then what was moved aside goes
  (let ((aside (string-append (repositories) "/.forgerbil-gone-" (hex-encode (random-bytes 12)) "-wiki")) (moved? #f))
    (with-moves (lambda () [(wiki-path repo)]) (lambda (move!) (let (path (wiki-path repo)) (run! "DELETE FROM repo_unit WHERE repo_id = ? AND type = 5" (id-of repo)) (when (in-the-way? path) (move! path aside) (set! moved? #t)))))
    (forget-folder! (wiki-path repo))
    (when moved? (with-catch (lambda (_) (log-line "error: could not be removed: " aside)) (lambda () (remove-folder! aside))))))
(def (rename-wiki-branch! repo (to (usual-branch)))
  (let ((path (wiki-path repo)) (from (let (b (text (hash-ref repo 'wiki_branch))) (if (string=? b "") (usual-branch) b))))
    (holding [path]
      (lambda ()
        (when (and (in-the-way? path) (not (string=? from to)) (branch-commit path from) (not (branch-commit path to)))
          (surely! (git-text path "branch" "-m" from to) "rename the wiki's branch") (surely! (git-text path "symbolic-ref" "HEAD" (string-append "refs/heads/" to)) "name the wiki's branch"))
        (run! "UPDATE repository SET wiki_branch = ? WHERE id = ?" to (id-of repo))))))
