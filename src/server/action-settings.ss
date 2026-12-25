;;; action-settings.ss: runners, secrets and variables in the settings of a repository, an organisation, one's own account or the server
;;; (routers/web/shared/{actions,secrets}). Whoever calls has asked who it is. A SECURITY BOUNDARY: a runner sees the secrets of the jobs it
;;; gets, so one can only be made, changed or deleted by those it belongs to; its secret is shown once, a workflow's never.
(import (only-in "issue-write" now) (only-in "accounts" new-secret) :std/string/misc "../text/patterns" (only-in :std/crypto/random random-bytes)
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" "page" (only-in "issues" like) (only-in "issue-write" id-of insert!) (only-in "issue-forms" whole yes? longer? json-error json-answer) (only-in "settings-pages" told sent-on wrong! define-pages-below!)
        (only-in "password" new-secret) "action-values" "action-runs" (only-in "action-tasks" alive) (only-in "runner-api" new-runner!))
(export #t)

;; whose: (owner . repository), as in action-values.ss; kind: repo, org, user or admin; link: the address before /runners; page: (lambda (name) …) => a template;
;; start!: (lambda (title) …) puts what all pages of these settings have
(defstruct actions-place (whose kind link start!) final: #t)
(def (list-template kind) (case kind ((repo) "repo/settings/actions") ((org) "org/settings/actions") ((user) "user/settings/actions") (else "admin/actions")))
(def (runner-template kind name) (string-append (case kind ((repo) "repo/settings/runner_") ((org) "org/settings/runners_") ((user) "user/settings/runner_") (else "admin/runners/")) name))

(def (owner-of place) (car (actions-place-whose place))) (def (repo-of place) (cdr (actions-place-whose place)))
(def (settings-of-actions rq place rest form) ; form: #f for a page
  (let ((link (actions-place-link place)) (kind (actions-place-kind place)))
    (match rest
      ((? (lambda _ (not (actions-on?)))) (not-found rq))
      ([] (if form (not-found rq) (redirect (string-append link "/runners"))))
      (["runners" . more] (runners-page rq place (string-append link "/runners") more form))
      (["variables" . more] (variables-page rq place (string-append link "/variables") more form))
      (["secrets" . more] (if (eq? kind 'admin) (not-found rq) (secrets-page rq place (string-append link "/secrets") more form)))
      (else (not-found rq)))))

;; one's own
(define-pages-below! "actions" (lambda (rq u rest form) (settings-of-actions rq (make-actions-place (cons (id-of u) 0) 'user "/user/settings/actions" void) rest form)))

(def (status-words n) (tr-text (string-append "actions.status." (status-name n))))
(def (status-object n) (new-object 'Status 'String (status-name n) 'IsDone (over? n) 'LocaleString (lambda _ (status-words n))))

;;; Runners

(def (visible place)                        ; => a condition and its values
  (let ((o (owner-of place)) (r (repo-of place)))
    (cond ((> r 0) (values "(repo_id = ? OR (owner_id > 0 AND owner_id = (SELECT owner_id FROM repository WHERE id = ?)) OR (repo_id = 0 AND owner_id = 0))" [r r])) ((> o 0) (values "(owner_id = ? OR (repo_id = 0 AND owner_id = 0))" [o])) (else (values "1 = 1" [])))))
(def (own? place r) (let ((o (owner-of place)) (here (repo-of place))) (or (and (zero? o) (zero? here)) (and (> o 0) (eqv? (hash-ref r 'owner_id) o)) (and (> here 0) (eqv? (hash-ref r 'repo_id) here)))))
(def (runner-here place id) (let-values (((where given) (visible place))) (apply row (string-append "SELECT * FROM action_runner WHERE id = ? AND " alive " AND " where) id given)))
(def orders '(("online" . "last_online DESC") ("offline" . "last_online ASC") ("alphabetically" . "name ASC") ("reversealphabetically" . "name DESC") ("newest" . "id DESC") ("oldest" . "id ASC")))
(def (standing r) (let (since (lambda (k) (- (now) (or (hash-ref r k) 0)))) (cond ((> (since 'last_online) 60) "offline") ((> (since 'last_active) 10) "idle") (else "active"))))
(def (kind-object r)
  (let* ((owner (and (> (hash-ref r 'owner_id) 0) (user-by-id (hash-ref r 'owner_id)))) (key (cond ((> (hash-ref r 'repo_id) 0) "concept_code_repository") ((and owner (organization? owner)) "concept_user_organization") (owner "concept_user_individual") (else "concept_system_global"))))
    (new-object 'OwnerType 'LocaleString (lambda _ (tr-text key)))))
(def (whose-name r) (cond ((> (hash-ref r 'repo_id) 0) (let (repo (repo-by-id (hash-ref r 'repo_id))) (if repo (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name)) ""))) ((> (hash-ref r 'owner_id) 0) (let (u (user-by-id (hash-ref r 'owner_id))) (if u (hash-ref u 'name) ""))) (else "")))
(def (runner-object place r (token ""))
  (let ((stands (standing r)) (at (or (hash-ref r 'last_online) 0)))
    (new-object 'ActionRunner 'ID (id-of r) 'Name (hash-ref r 'name) 'UUID (hash-ref r 'uuid) 'Description (text (hash-ref r 'description)) 'Version (text (hash-ref r 'version)) 'Ephemeral (on? (hash-ref r 'ephemeral)) 'Token token 'AgentLabels (json-list (hash-ref r 'agent_labels)) 'LastOnline at
      'BelongsToOwnerType (kind-object r) 'BelongsToOwnerName (whose-name r) 'IsActive (string=? stands "active") 'IsIdle (string=? stands "idle") 'StatusLocaleName (lambda _ (tr-text (string-append "actions.runners.status." stands))) 'Editable (lambda _ (own? place r)))))
(def (token-condition place) (cond ((> (repo-of place) 0) (values "owner_id IS NULL AND repo_id = ?" [(repo-of place)])) ((> (owner-of place) 0) (values "owner_id = ? AND repo_id IS NULL" [(owner-of place)])) (else (values "owner_id IS NULL AND repo_id IS NULL" []))))
(def letters "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
(def (random-text n)                        ; each letter as likely as any other
  (let loop ((out [])) (if (>= (length out) n) (list->string (take-first out n)) (loop (append (map (lambda (b) (string-ref letters (modulo b 62))) (filter (lambda (b) (< b 248)) (u8vector->list (random-bytes 64)))) out)))))
(def (take-first l n) (if (zero? n) [] (cons (car l) (take-first (cdr l) (- n 1)))))
(def (new-registration! place)              ; the ones before it count no more
  (let-values (((where given) (token-condition place)))
    (let (token (random-text 40))
      (within (lambda () (apply run! (string-append "UPDATE action_runner_token SET is_active = 0, updated = ? WHERE " where) (now) given)
                (insert! "action_runner_token" 'token token 'owner_id (and (zero? (repo-of place)) (> (owner-of place) 0) (owner-of place)) 'repo_id (and (> (repo-of place) 0) (repo-of place)) 'is_active 1 'created (now) 'updated (now))))
      token)))
(def (registration place)
  (let-values (((where given) (token-condition place)))
    (let (t (apply row (string-append "SELECT * FROM action_runner_token WHERE " where " ORDER BY id DESC LIMIT 1") given)) (if (and t (on? (hash-ref t 'is_active))) (hash-ref t 'token) (new-registration! place)))))
(def (task-object t)
  (let* ((job (job-by-id (hash-ref t 'job_id))) (run (and job (run-by-id (hash-ref job 'run_id)))) (repo (and run (repo-by-id (hash-ref run 'repo_id)))) (link (lambda (f) (if repo (f) ""))))
    (new-object 'ActionTask 'ID (id-of t) 'Status (status-object (hash-ref t 'status)) 'CommitSHA (hash-ref t 'commit_sha) 'IsStopped (> (or (hash-ref t 'stopped) 0) 0) 'Stopped (hash-ref t 'stopped)
      'GetRunLink (link (lambda () (run-link repo run))) 'GetRepoLink (link (lambda () (repo-link repo))) 'GetRepoName (link (lambda () (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name)))) 'GetCommitLink (link (lambda () (string-append (repo-link repo) "/commit/" (hash-ref t 'commit_sha)))))))

(def (runners-page rq place base rest form)
  (let* ((kind (actions-place-kind place)) (page-of (lambda (name) (page rq 200 (runner-template kind name)))) (list-link (string-append base "/")) (asked (max 1 (whole (query rq "page")))))
    (def (start! title) ((actions-place-start! place)) (put! rq 'Title title 'PageIsSharedSettingsRunners #t 'RunnerOwnerID (owner-of place) 'RunnerRepoID (repo-of place) 'RunnersListLink list-link))
    (def (the id) (and (rx-find "^[0-9]{1,15}$" id) (runner-here place (string->number id))))
    (def (set-up! r token) (start! (tr "actions.runners.runner_setup.page_title" (hash-ref r 'name))) (put! rq 'AppURL (app-url) 'Runner (runner-object place r token)) (page-of "setup"))
    ;; => #f, or an answer that says what is wrong
    (def (checked name description title r template)
      (let (fault (cond ((string=? (string-trim name) "") (string-append (tr-text "form.RunnerName") (tr-text "form.require_error"))) ((longer? name 255) (string-append (tr-text "form.RunnerName") (tr-text "form.max_size_error" "255"))) (else #f)))
        (and fault (begin (start! title) (put! rq 'AppURL (app-url) 'Runner (let (o (if r (runner-object place r) (new-object 'ActionRunner))) (hash-put! (object-fields o) 'Name name) (hash-put! (object-fields o) 'Description description) o)) (wrong! rq fault 'Err_RunnerName) (page-of template)))))
    (match (cons (if form 'post 'get) rest)
      (['get]
       (start! (tr-text "actions.actions"))
       (let*-values (((sort) (query rq "sort")) ((words) (query rq "q")) ((where given) (visible place)) ((where) (string-append "FROM action_runner WHERE " alive " AND " where (if (string=? words "") "" " AND (name LIKE ? ESCAPE '\\' OR uuid LIKE ? ESCAPE '\\')"))) ((given) (append given (if (string=? words "") [] [(like words) (like words)]))) ((total) (apply value (string-append "SELECT count(*) " where) given)))
         (put! rq 'PageType "runners" 'Keyword words 'SortType sort 'Total total 'RegistrationToken (registration place) 'Page (pagination total 100 asked 5)
           'Runners (map (cut runner-object place <>) (apply rows (string-append "SELECT * " where " ORDER BY " (let (o (assoc sort orders)) (if o (cdr o) "last_online DESC")) ", id LIMIT 100 OFFSET ?") (append given [(* 100 (- asked 1))]))))
         (page rq 200 (list-template kind))))
      (['get "new"] (start! (tr-text "actions.runners.create_runner.page_title")) (put! rq 'Runner (new-object 'ActionRunner 'Name "" 'Description "")) (page-of "create"))
      (['post "new"]
       (let ((name (form-value form "runner_name")) (about (form-value form "runner_description")))
         (or (checked name about (tr-text "actions.runners.create_runner.page_title") #f "create") (let-values (((r token) (new-runner! name (owner-of place) (repo-of place) description: about))) (set-up! r token)))))
      ([_ "reset_registration_token"] (new-registration! place) (told rq list-link "success" (tr "actions.runners.reset_registration_token.success")))
      ([method id . more]
       (let (r (the id))
         (cond
          ((not r) (not-found rq))
          ((and (eq? method 'get) (null? more))
           (let-values (((where given) (cond ((> (repo-of place) 0) (values " AND repo_id = ?" [(repo-of place)])) ((> (owner-of place) 0) (values " AND owner_id = ?" [(owner-of place)])) (else (values "" [])))))
             (start! (tr "actions.runners.runner_details.page_title" (hash-ref r 'name)))
             (let (total (apply value (string-append "SELECT count(*) FROM action_task WHERE runner_id = ?" where) (id-of r) given))
               (put! rq 'Runner (runner-object place r) 'IsRepo (eq? kind 'repo) 'IsOrg (eq? kind 'org) 'IsUser (eq? kind 'user) 'IsAdmin (eq? kind 'admin) 'Page (pagination total 30 asked 5)
                 'Tasks (map task-object (apply rows (string-append "SELECT id, job_id, status, commit_sha, stopped FROM action_task WHERE runner_id = ?" where " ORDER BY id DESC LIMIT 30 OFFSET ?") (id-of r) (append given [(* 30 (- asked 1))])))))
             (page-of "details")))
          ((not (own? place r)) (not-found rq))
          ((and (eq? method 'get) (equal? more '("edit"))) (start! (tr "actions.runners.edit_runner.page_title" (hash-ref r 'name))) (put! rq 'Runner (runner-object place r)) (page-of "edit"))
          ((and (eq? method 'post) (equal? more '("edit")))
           (let ((name (form-value form "runner_name")) (about (form-value form "runner_description")))
             (or (checked name about (tr "actions.runners.runner_setup.page_title" (hash-ref r 'name)) r "edit")
                 (let-values (((token salt hash) (if (yes? (form-value form "regenerate_token")) (new-secret) (values #f #f #f))))
                   (in-transaction (lambda () (change! "action_runner" (id-of r) 'name name 'description about 'updated (now)) (when token (change! "action_runner" (id-of r) 'token_hash hash 'token_salt salt))))
                   (if token (set-up! (the id) token) (told rq (string-append list-link id) "success" (tr "actions.runners.update_runner.success")))))))
          ((and (eq? method 'post) (equal? more '("delete"))) (in-transaction (lambda () (delete-runner! (id-of r)))) (sent-on rq list-link "success" (tr "actions.runners.delete_runner.success")))
          (else (not-found rq)))))
      (else (not-found rq)))))

;;; Variables and secrets

(def (field-fault name data data-needed?)
  (def (says field key . more) (string-append (tr-text (string-append "form." field)) (apply tr-text (string-append "form." key) more)))
  (cond ((string=? (string-trim name) "") (says "Name" "require_error")) ((longer? name 255) (says "Name" "max_size_error" "255")) ((and data-needed? (string=? (string-trim data) "")) (says "Data" "require_error")) ((longer? data 65535) (says "Data" "max_size_error" "65535")) (else #f)))
(def (json-fault words) (json-answer 400 (go-map 'errorMessage words 'renderFormat "text")))
(def (id-in s) (if (rx-find "^[0-9]{1,15}$" s) (string->number s) 0))

(def (variables-page rq place base rest form)
  (let* ((whose (actions-place-whose place)) (of (lambda (k) (form-value form k))) (name (if form (of "name") "")) (data (if form (of "data") "")))
    (def (good key other) (sent-on rq base "success" (if other (tr key other) (tr key))))
    (match (cons (if form 'post 'get) rest)
      (['get]
       ((actions-place-start! place))
       (put! rq 'Title (tr-text "actions.variables") 'PageType "variables" 'PageIsSharedSettingsVariables #t 'Variables (map (lambda (v) (new-object 'ActionVariable 'ID (id-of v) 'Name (hash-ref v 'name) 'Data (text (hash-ref v 'data)) 'CreatedUnix (hash-ref v 'created_unix))) (whose-values "action_variable" whose)))
       (page rq 200 (list-template (actions-place-kind place))))
      (['post "new"]
       (cond ((field-fault name data #t) => json-fault) ((not (variable-name? name)) (json-error "actions.variables.creation.failed"))
             ((add-variable! whose name data) => (lambda (v) (good "actions.variables.creation.success" (hash-ref v 'name)))) (else (json-error "actions.variables.creation.failed"))))
      (['post id what]
       (let (v (value-by-id "action_variable" whose (id-in id)))
         (cond ((not (member what '("edit" "delete"))) (not-found rq)) ((not v) (json-error "actions.variables.not_found")) ((string=? what "delete") (drop-variable! v) (good "actions.variables.deletion.success" #f))
               ((field-fault name data #t) => json-fault) ((and (variable-name? name) (change-variable! whose v name data)) (good "actions.variables.update.success" #f)) (else (json-error "actions.variables.update.failed")))))
      (else (not-found rq)))))

(def (secrets-page rq place base rest form)
  (let* ((whose (actions-place-whose place)) (of (lambda (k) (form-value form k))) (name (if form (of "name") "")) (data (if form (of "data") "")))
    (def (good key other) (sent-on rq base "success" (if other (tr key other) (tr key))))
    (match (cons (if form 'post 'get) rest)
      (['get]
       ((actions-place-start! place))
       (put! rq 'Title (tr-text "actions.actions") 'PageType "secrets" 'PageIsSharedSettingsSecrets #t 'DisableSSH (setting-on? "server.DISABLE_SSH" #f) 'Secrets (map (lambda (s) (new-object 'Secret 'ID (id-of s) 'Name (hash-ref s 'name) 'CreatedUnix (hash-ref s 'created_unix))) (whose-values "secret" whose)))
       (page rq 200 (list-template (actions-place-kind place))))
      (['post]
       (cond ((field-fault name data #t) => json-fault) ((or (not (secret-name? name)) (value-by-name "secret" whose name)) (json-error "secrets.creation.failed")) (else (set-secret! whose name data) (good "secrets.creation.success" (string-upcase name)))))
      (['post id what]
       (let (s (value-by-id "secret" whose (id-in id)))
         (cond ((not (member what '("edit" "delete"))) (not-found rq)) ((string=? what "delete") (if s (begin (drop-secret! s) (good "secrets.deletion.success" #f)) (json-error "secrets.deletion.failed"))) ((not s) (not-found rq))
               ((field-fault name data #f) => json-fault) ((and (secret-name? name) (rename-secret! whose s name)) (unless (string=? data "") (set-secret! whose name data)) (good "actions.secrets.mutation.success_message" (string-upcase name))) (else (json-error "actions.secrets.mutation.failure_message" name)))))
      (else (not-found rq)))))
