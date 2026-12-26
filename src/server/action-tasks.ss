;;; action-tasks.ss: jobs handed to runners, what these say of them, and the tokens a job gets (services/actions/task.go, auth.go, clear_tasks.go,
;;; cleanup.go). A SECURITY BOUNDARY: a runner gets jobs of its own repository or owner only, says something only of its own tasks, and a job's
;;; token works while the job runs, for its own repository, and only to read when the job is a fork's.
(import (only-in "issue-write" id-of now) (rename-in (only-in "../text/patterns" rx-find) (rx-find rx-find*)) :std/string/misc :std/encoding/base64 (only-in :std/crypto/hmac hmac-sha256) (only-in :std/crypto/random random-bytes)
        "../template/value" "settings" "db" "helpers" "model" "web" (only-in "password" password-matches?) (only-in "api" salt-hex set-task-callers!) (only-in "issue-write" insert!) (only-in "jwt" make-key sign-token read-token) (only-in "webauthn" url-bytes)
        (only-in "tasks" define-task!) (only-in "storage" forget-kept!) "action-values" "action-logs" "action-runs" (except-in "../actions/yaml-tree" between) (except-in "../actions/expressions" blocked? safe float-text plain) (except-in "../actions/jobs" true?) "../actions/protobuf")
(export #t)

(def alive "(deleted IS NULL OR deleted = 0)")
(def (runner-by-id id) (row (string-append "SELECT * FROM action_runner WHERE id = ? AND " alive) id))
(def (secret-right? r secret) (password-matches? secret "pbkdf2$10000$50" (text (hash-ref r 'token_hash)) (salt-hex (text (hash-ref r 'token_salt)))))
(def (task-by-id id) (row "SELECT * FROM action_task WHERE id = ?" id))
(def (steps-of task) (rows "SELECT * FROM action_task_step WHERE task_id = ? ORDER BY \"index\"" (id-of task)))
(def (running-task token)                   ; whose token this is, while it runs
  (and (= (string-length token) 40) (andmap (lambda (c) (or (char<=? #\0 c #\9) (char<=? #\a c #\f))) (string->list token))
       (find (lambda (t) (secret-right? t token)) (rows "SELECT * FROM action_task WHERE token_last_eight = ? AND status = 6" (substring token 32 40)))))
;; who a job's token speaks for: `access-mode` in model.ss knows what this one may do
(def (task-user t) (let (u (hash-copy (user-by-id -2))) (hash-put! u 'task_repo_id (hash-ref t 'repo_id)) (hash-put! u 'task_reads_only (on? (hash-ref t 'is_fork_pull_request))) (hash-put! u 'task_id (id-of t)) u))
(set-task-callers! (lambda (token) (let (t (if (string? token) (running-task token) (let (t (task-by-id token)) (and t (eqv? (hash-ref t 'status) 6) t)))) (and t (task-user t))))) ; or its number, out of something we signed

;;; Handing out

(defstruct no-task ())
(def (setting-number name default) (let (n (string->number (setting name (number->string default)))) (if (and (exact-integer? n) (>= n 0)) n default)))
;; the job that has waited longest of those the runner can do, but for some (not-these). Rows are big and many may wait for other runners: first
;; which labels are wanted at all, then one job. What somebody put first goes before the others of its repository, never before those of another
(def (next-job runner handle not-these)     ; => its number, or #f
  (let-values (((where given) (cond ((> (or (hash-ref runner 'repo_id) 0) 0) (values " AND j.repo_id = ?" [(hash-ref runner 'repo_id)])) ((> (or (hash-ref runner 'owner_id) 0) 0) (values " AND EXISTS (SELECT 1 FROM repository WHERE repository.owner_id = ? AND repository.id = j.repo_id)" [(hash-ref runner 'owner_id)])) (else (values "" [])))))
    (def labels (json-list (hash-ref runner 'agent_labels)))
    (def wanted (filter (lambda (s) (runs-on? s labels)) (map (lambda (r) (text (hash-ref r 'runs_on))) (apply rows (string-append "SELECT DISTINCT j.runs_on FROM action_run_job j WHERE j.task_id = 0 AND j.status = 5" where) given))))
    (def (marks l) (joined (map (lambda (_) "?") l) ", "))
    (def (one l more args order)            ; l: some of what is wanted
      (apply row (string-append "SELECT j.id, j.repo_id, j.updated FROM action_run_job j JOIN action_run r ON j.run_id = r.id JOIN repo_unit u ON j.repo_id = u.repo_id WHERE j.task_id = 0 AND j.status = 5 AND u.type = 10" where
                               " AND j.runs_on IN (" (marks l) ")" (if handle " AND j.handle = ?" "") (if (null? not-these) "" (string-append " AND j.id NOT IN (" (marks not-these) ")")) more
                               ;; behind another run of its group, when it waits for those
                               (if (setting-on? "actions.CONCURRENCY_GROUP_QUEUE_ENABLED" #t)
                                 " AND (r.concurrency_group IS NULL OR r.concurrency_group = '' OR r.concurrency_type <> 1 OR NOT EXISTS (SELECT 1 FROM action_run i WHERE i.id <> r.id AND i.repo_id = r.repo_id AND i.concurrency_group = r.concurrency_group AND i.need_approval = 0 AND (i.status = 6 OR (i.status IN (0, 5, 6, 7) AND i.\"index\" < r.\"index\"))))" "")
                               " ORDER BY " order "j.updated, j.id LIMIT 1") (append given l (if handle [handle] []) not-these args)))
    (def (first-of more args order)
      (let loop ((l wanted) (best #f))
        (if (null? l) best
            (let*-values (((some rest) (split-list l 500)) ((j) (one some more args order)))
              (loop rest (if (or (not best) (and j (< (hash-ref j 'updated) (hash-ref best 'updated)))) j best))))))
    (let* ((j (first-of "" [] "")) (put-first (and j (first-of " AND j.repo_id = ? AND r.priority > 0" [(hash-ref j 'repo_id)] "r.priority DESC, "))))
      (and j (id-of (or put-first j))))))
(def (split-list l n) (let loop ((l l) (n n) (out [])) (if (or (null? l) (zero? n)) (values (reverse out) l) (loop (cdr l) (- n 1) (cons (car l) out)))))
(def (runs-on? wanted labels) (let (wanted (json-list wanted)) (and (pair? wanted) (pair? labels) (andmap (cut member <> labels) wanted))))
(def (step-name n) (let loop ((l '("name" "uses" "run" "id"))) (if (null? l) "" (let (s (node-text (node-at n (car l)))) (if (string=? s "") (loop (cdr l)) s)))))
;; a job that can't be handed out must not keep all others from it: it is passed over, and given up when that happened three times, for the reason
;; may be gone by then (a database that was away)
(def failures (make-hash-table))            ; job => how often
(def (could-not! id e)                      ; => is it given up
  (let ((n (+ 1 (hash-ref failures id 0))) (words (cond ((wrong-words e) => identity) (else "the server couldn't put it together, its log says why"))))
    (log-line "error: job " id " couldn't be given to a runner (" n "): " (or (wrong-words e) (call-with-output-string (cut display-exception e <>))))
    (hash-put! failures id n)
    (and (>= n 3)
         (let (job (job-by-id id))
           (hash-remove! failures id)
           (when (and job (not (over? (hash-ref job 'status)))) (fail-run! (hash-ref job 'run_id) 2 (string-append "job " (text (hash-ref job 'job_id)) " couldn't be given to a runner: " words)))
           #t))))
(def (hand-out! runner key handle)          ; => a Task for the runner, or #f
  (let loop ((not-these []))
    (let* ((trying #f) (got (with-catch (lambda (e) (unless trying (raise e)) (could-not! trying e) 'next) (lambda () (hand-out-one! runner key handle not-these (lambda (id) (set! trying id)))))))
      (cond ((not (eq? got 'next)) (when trying (hash-remove! failures trying)) got) ((< (length not-these) 20) (loop (cons trying not-these))) (else #f)))))
(def (hand-out-one! runner key handle not-these trying!)
  (and (not (and (on? (hash-ref runner 'ephemeral)) (value "SELECT id FROM action_task WHERE runner_id = ? LIMIT 1" (id-of runner))))
       (in-transaction
        (lambda ()
          (let* ((id (next-job runner handle not-these)) (job (and id (begin (trying! id) (job-by-id id)))))
            (and job
                 (let* ((run (run-by-id (hash-ref job 'run_id))) (repo (repo-by-id (hash-ref job 'repo_id))) (piece (piece-of job)) (secret (token-parts)) (at (now))
                        (id (insert! "action_task" 'job_id (id-of job) 'attempt (hash-ref job 'attempt) 'runner_id (id-of runner) 'status 6 'started at 'stopped 0 'repo_id (hash-ref job 'repo_id) 'owner_id (hash-ref job 'owner_id) 'commit_sha (hash-ref job 'commit_sha) 'is_fork_pull_request (hash-ref job 'is_fork_pull_request)
                                     'token_hash (cadr secret) 'token_salt (caddr secret) 'token_last_eight (cadddr secret) 'log_filename "" 'log_in_storage 0 'log_length 0 'log_size 0 'log_indexes (u8vector) 'log_expired 0 'runner_request_key (or key "") 'created at 'updated at))
                        (steps (and piece (node-at (piece-job piece) "steps"))))
                   (change! "action_task" id 'log_filename (string-append (text (hash-ref repo 'owner_name)) "/" (hash-ref repo 'name) "/" (let (h (number->string (modulo id 256) 16)) (if (= (string-length h) 1) (string-append "0" h) h)) "/" (number->string id) ".log" (if (string=? (setting "actions.LOG_COMPRESSION" "zstd") "none") "" ".zst")))
                   (when (and steps (eq? (node-kind steps) 'seq))
                     (let loop ((l (node-value steps)) (i 0)) (when (pair? l) (insert! "action_task_step" 'name (cut-bytes (no-nuls (step-name (car l))) 255) 'task_id id 'index i 'repo_id (hash-ref job 'repo_id) 'status 5 'log_index 0 'log_length 0 'started 0 'stopped 0 'created at 'updated at) (loop (cdr l) (+ i 1)))))
                   (move-job! job 6 'task_id id 'started at) (hash-put! job 'task_id id)
                   (when (zero? (or (hash-ref run 'started) 0)) (change! "action_run" (id-of run) 'started at) (hash-put! run 'started at))
                   (look-at-run! (id-of run))
                   (told-to-runner id (car secret) job run repo))))))))
;; asked again with the same key: what was handed out then, with new tokens, for the old are kept as hashes only
(def (handed-out-before runner key)
  (filter itself
    (map (lambda (t)
           (with-catch
            (lambda (e) (if (could-not! (hash-ref t 'job_id) e) #f (raise e))) ; the runner asks again
            (lambda ()
              (in-transaction
               (lambda ()
                 (let* ((secret (token-parts)) (job (job-by-id (hash-ref t 'job_id))) (run (run-by-id (hash-ref job 'run_id))))
                   (change! "action_task" (id-of t) 'token_hash (cadr secret) 'token_salt (caddr secret) 'token_last_eight (cadddr secret))
                   (told-to-runner (id-of t) (car secret) job run (repo-by-id (hash-ref job 'repo_id)))))))))
         (rows "SELECT * FROM action_task WHERE runner_id = ? AND runner_request_key = ? AND status = 6 ORDER BY id" (id-of runner) key))))
(def (itself x) x)

(def (default-actions) (let (s (setting "actions.DEFAULT_ACTIONS_URL" "https://data.forgejo.org")) (cond ((string=? s "github") "https://github.com") ((string=? s "self") (string-trim-suffix* "/" (app-url))) (else s))))
(def (string-trim-suffix* end s) (if (string-suffix? end s) (substring s 0 (- (string-length s) (string-length end))) s))
(def (told-to-runner id token job run repo) ; => a Task
  (let* ((piece (piece-of job)) (jobs (jobs-of (id-of run))) (context (make-hash-table-string)) (own-workflow-of-fork? (and (on? (hash-ref run 'is_fork_pull_request)) (not (string=? (hash-ref run 'trigger_event) "pull_request_target")))) (tokens? (and piece (piece-tokens? piece) (not own-workflow-of-fork?))) (full (string-append (text (hash-ref repo 'owner_name)) "/" (hash-ref repo 'name))))
    (for-each (lambda (p) (hash-put! context (car p) (cdr p))) (github-fields run repo))
    (when (and piece (piece-inner? piece)) (hash-put! context "event_name" "workflow_call"))
    (for-each (lambda (p) (hash-put! context (car p) (cdr p)))
              (list '("action_status" . "") (cons "actor" (hash-ref (doer-of run) 'name)) (cons "actor_id" (number->string (hash-ref run 'trigger_user_id))) '("env" . "") '("path" . "") '("ref_protected" . #f) (cons "repository_owner_id" (number->string (hash-ref repo 'owner_id))) (cons "repository_id" (number->string (id-of repo)))
                    (cons "repositoryUrl" (string-append (app-url) full)) '("secret_source" . "Actions") '("triggering_actor" . "") (cons "gitea_default_actions_url" (default-actions)) (cons "forgejo_default_actions_url" (default-actions)) (cons "forgejo_server_version" version)
                    (cons "job" (hash-ref job 'job_id)) (cons "run_id" (number->string (id-of run))) (cons "run_attempt" (number->string (hash-ref job 'attempt))) (cons "token" token)))
    (let (runtime (runtime-token id job run repo context tokens?))
      (hash-put! context "gitea_runtime_token" runtime) (hash-put! context "forgejo_runtime_token" runtime)
      (when tokens?
        (hash-put! context "forgejo_actions_id_token_request_token" runtime)
        (hash-put! context "forgejo_actions_id_token_request_url" (string-append (app-url) "api/actions/_apis/pipelines/workflows/" (number->string (id-of run)) "/idtoken?placeholder=true"))))
    (let-values (((results outputs) (needed job jobs)))
      (pb 1 id 2 (pb-present (hash-ref job 'workflow_payload)) 3 (pb-struct context) 4 (pb-map (let (l (hash-copy (secrets-of run job repo jobs))) (for-each (cut hash-put! l <> token) '("GITHUB_TOKEN" "GITEA_TOKEN" "FORGEJO_TOKEN")) l)) 6 (map (lambda (p) (pb 1 (car p) 2 (pb 1 (pb-map (hash-ref outputs (car p))) 2 (let (n (status-number (cdr p))) (if (over? n) n 0))))) (hash->list results)) 7 (pb-map (variables-for repo))))))

;;; The token for artifacts, caches and identity tokens: signed by us, for a day, and only while its task runs

(def runtime-key (delay (let (b (with-catch (lambda (_) #f) (lambda () (url-bytes (secret-setting "oauth2.JWT_SECRET"))))) (make-key "HS256" (hmac-sha256 (if (and b (>= (u8vector-length b) 32)) b (random-bytes 32)) (string->utf8 "forgerbil: jobs"))))))
(def identity-claims '("actor" "actor_id" "base_ref" "event_name" "head_ref" "ref" "ref_protected" "ref_type" "repository" "repository_id" "repository_owner" "repository_owner_id" "run_attempt" "run_id" "run_number" "sha" "workflow" "workflow_ref"))
(def (runtime-token id job run repo context tokens?)
  (let* ((at (now)) (who (string-append (number->string (id-of run)) ":" (number->string (id-of job)))) (say (lambda (k) (let (v (hash-get context k)) (cond ((string? v) v) ((not v) "false") (else ""))))))
    (sign-token (force runtime-key)
      (apply go-map 'exp (+ at 86400) 'nbf at 'scp (string-append "Actions.Results:" who (if tokens? (string-append " generate_id_token:" who) "")) 'TaskID id 'RunID (id-of run) 'JobID (id-of job) 'ac "[{\"Scope\":\"\",\"Permission\":2}]"
             (if tokens? ['oidc_extra (go-json (list->vector (let loop ((l identity-claims)) (if (null? l) [] (cons* (car l) (say (car l)) (loop (cdr l))))))) 'oidc_sub (subject context (hash-get (actions-config repo) "OIDCSubjectFormat"))] [])))))
(def (subject context form)
  (let* ((of (cut hash-ref context <>)) (full (of "repository")) (name (let (i (string-index full #\/)) (substring full (+ i 1) (string-length full)))) (rest (if (string=? (of "event_name") "pull_request") ":pull_request" (string-append ":ref:" (of "ref")))))
    (string-append "repo:" (if (equal? form "legacy-forgejo-15") full (string-append (of "repository_owner") "-" (of "repository_owner_id") "/" name "-" (of "repository_id"))) rest)))
(def (runtime-claims token) (read-token (force runtime-key) token))
(def (task-of-claims claims) (let* ((id (hash-get claims "TaskID")) (t (and (exact-integer? id) (task-by-id id)))) (and t (eqv? (hash-ref t 'status) 6) t)))

;;; What runners say

(def (say-state! runner id result stopped steps) ; steps: (index result started stopped log-index log-length) …; => the task as it is now
  (in-transaction
   (lambda ()
     (let (task (task-by-id id))
       (unless task (error "there is no such task" id)) (unless (eqv? (hash-ref task 'runner_id) (id-of runner)) (error "invalid runner for task"))
       (if (over? (hash-ref task 'status)) task
           (begin
             (for-each
              (lambda (s)
                (let (said (assv (hash-ref s 'index) steps))
                  (when said
                    (apply (lambda (_ result started stopped from count)
                             (change! "action_task_step" (id-of s) 'log_index (max 0 from) 'log_length (max 0 count) 'started started 'stopped stopped 'status (cond ((not (zero? result)) result) ((not (zero? started)) 6) (else (hash-ref s 'status))) 'updated (now)))
                           said))))
              (steps-of task))
             (if (zero? result) (change! "action_task" id 'updated (now))
                 (let ((job (job-by-id (hash-ref task 'job_id))) (stopped (if (zero? stopped) (now) stopped)))
                   (change! "action_task" id 'status result 'stopped stopped 'updated (now))
                   (when (and job (eqv? (hash-ref job 'task_id) id) (not (over? (hash-ref job 'status)))) (move-job! job result 'stopped stopped) (look-at-run! (hash-ref job 'run_id)))
                   (forget-used-runner! (id-of runner))))
             (task-by-id id)))))))
(def (keep-output! id name words) (run! "INSERT INTO action_task_output (task_id, output_key, output_value) VALUES (?, ?, ?) ON CONFLICT (task_id, output_key) DO NOTHING" id name words))
(def (outputs-kept id) (map (cut hash-ref <> 'output_key) (rows "SELECT output_key FROM action_task_output WHERE task_id = ? ORDER BY id" id)))
(def (keep-lines! task from lines no-more?) ; lines: (seconds nanos . bytes) …; => how many there are now. The caller has seen that it is the runner's own
  (let* ((have (or (hash-ref task 'log_length) 0)) (new? (and (pair? lines) (<= from have) (> (+ from (length lines)) have))) (kept? (on? (hash-ref task 'log_in_storage))))
    (when (and new? kept?) (raise 'archived))
    (when new?
      (in-transaction
       (lambda ()
         (let loop ((l (list-tail lines (- have from))) (size (or (hash-ref task 'log_size) 0)) (places []) (out []))
           (if (pair? l) (let (b (log-line-of (caar l) (cadar l) (cddar l))) (loop (cdr l) (+ size (u8vector-length b)) (cons size places) (cons b out)))
               (begin
                 (keep-bytes! (hash-ref task 'log_filename) (or (hash-ref task 'log_size) 0) (all-bytes (reverse out)))
                 (change! "action_task" (id-of task) 'log_indexes (u8vector-append (let (b (hash-ref task 'log_indexes)) (if (u8vector? b) b (u8vector))) (indexes->bytes (reverse places))) 'log_length (+ have (length places)) 'log_size size 'updated (now))
                 (set! have (+ have (length places)))))))))
    (when (and no-more? (not kept?)) (put-away-log! task))
    have))
(def (all-bytes l) (let (out (open-output-u8vector)) (for-each (lambda (b) (write-subu8vector b 0 (u8vector-length b) out)) l) (get-output-u8vector out)))
(def (put-away-log! task)                   ; into a file
  (when (has-log? task)
    (let (name (hash-ref task 'log_filename))
      (when (store-log! name) (in-transaction (lambda () (change! "action_task" (id-of task) 'log_in_storage 1) (forget-stored! name)))))))
(def most-in-summary 1048576)
(def (keep-summaries! task l)               ; (step number . text) …
  (in-transaction
   (lambda ()
     (for-each (lambda (p)
                 (let* ((step (or (row "SELECT id FROM action_task_step WHERE task_id = ? AND \"index\" = ?" (id-of task) (car p)) (raise (list 'unknown-step (car p))))) (words (cut-bytes (cdr p) most-in-summary)) (old (value "SELECT id FROM action_task_step_summary WHERE step_id = ?" (id-of step))))
                   (if old (run! "UPDATE action_task_step_summary SET content = ? WHERE id = ?" words old) (insert! "action_task_step_summary" 'step_id (id-of step) 'task_id (id-of task) 'repo_id (hash-ref task 'repo_id) 'content words))))
               l))))
(def (delete-task! id)                      ; with all that belongs to it; it has to be over
  (let (task (task-by-id id))
    (when task
      (unless (over? (hash-ref task 'status)) (error "this task isn't over" id))
      (within (lambda ()
                (for-each (lambda (t) (run! (string-append "DELETE FROM " t " WHERE task_id = ?") id)) '("action_task_step_summary" "action_task_step" "action_task_output"))
                (forget-used-runner! (hash-ref task 'runner_id)) (run! "DELETE FROM action_task WHERE id = ?" id)
                (unless (on? (hash-ref task 'log_in_storage)) (when (has-log? task) (forget-stored! (hash-ref task 'log_filename))))
                (when (on? (hash-ref task 'log_in_storage)) (after-commit! (lambda () (remove-log! task)))))))))
(def (delete-run! run)
  (unless (over? (hash-ref run 'status)) (error "this run isn't over" (id-of run)))
  (in-transaction
   (lambda ()
     (for-each (lambda (j) (for-each (lambda (t) (delete-task! (id-of t))) (rows "SELECT id FROM action_task WHERE job_id = ?" (id-of j))) (run! "DELETE FROM action_run_job WHERE id = ?" (id-of j))) (jobs-of (id-of run)))
     (let (files (rows "SELECT storage_path FROM action_artifact WHERE run_id = ?" (id-of run)))
       (run! "DELETE FROM action_artifact WHERE run_id = ?" (id-of run))
       (after-commit! (lambda () (for-each (lambda (a) (delete-artifact-file! (text (hash-ref a 'storage_path)))) files))))
     (run! "DELETE FROM action_run WHERE id = ?" (id-of run)))))
(def (delete-artifact-file! name) (unless (string=? name "") (forget-kept! "actions_artifacts" name)))

;;; By the clock

;; once, when the server starts: jobs that were waiting for one that ended just before it stopped, which nobody will tell them again
(def looked? #f)
(def (look-at-all-blocked!)
  (unless looked?
    (set! looked? #t)
    (for-each (lambda (r) (let (id (hash-ref r 'run_id)) (with-catch (lambda (e) (log-line "error: jobs of run " id " that wait: " (call-with-output-string (cut display-exception e <>)))) (lambda () (look-at-jobs! id) (look-at-run! id)))))
              (rows "SELECT DISTINCT j.run_id FROM action_run_job j JOIN action_run r ON r.id = j.run_id WHERE j.status = 7 AND r.need_approval = 0 ORDER BY j.run_id"))))
(def (seconds-of name default)              ; "3h", "10m"
  (let* ((s (setting name default)) (n (let loop ((s s) (sum 0)) (if (string=? s "") sum (let (m (rx-find* "^([0-9]+)(h|m|s)(.*)$" s)) (if m (loop (cadddr m) (+ sum (* (string->number (cadr m)) (case (string-ref (caddr m) 0) ((#\h) 3600) ((#\m) 60) (else 1))))) #f)))))) (or n (seconds-of "" default))))
(def (stop-tasks! where before)
  (for-each
   (lambda (t)
     (let (run-id (value "SELECT run_id FROM action_run_job WHERE id = ?" (hash-ref t 'job_id)))
       (in-transaction (lambda ()
                         (end-task! (id-of t) 2)
                         (let (job (job-by-id (hash-ref t 'job_id))) (when (and job (eqv? (hash-ref job 'task_id) (id-of t))) (unless (over? (hash-ref job 'status)) (move-job! job 2 'stopped (now)) (look-at-run! (hash-ref job 'run_id)))))))
       (put-away-log! (task-by-id (id-of t))) (when run-id (look-at-jobs! run-id))))
   (rows (string-append "SELECT id, job_id FROM action_task WHERE status = 6 AND " where " < ?") before)))
(define-task! "stop_zombie_tasks" #t "@every 5m" there?: actions-on? (lambda () (look-at-all-blocked!) (stop-tasks! "updated" (- (now) (seconds-of "actions.ZOMBIE_TASK_TIMEOUT" "10m")))) at-start?: #t)
(define-task! "stop_endless_tasks" #t "@every 30m" there?: actions-on? (lambda () (stop-tasks! "started" (- (now) (seconds-of "actions.ENDLESS_TASK_TIMEOUT" "3h")))) at-start?: #t)
(define-task! "cancel_abandoned_jobs" #t "@every 6h" there?: actions-on?
  (lambda ()
    (for-each (lambda (j) (in-transaction (lambda () (end-job! (job-by-id (id-of j)) 3) (look-at-run! (hash-ref j 'run_id)))))
              (rows "SELECT j.id, j.run_id FROM action_run_job j JOIN action_run r ON r.id = j.run_id WHERE j.status IN (5, 7) AND j.updated < ? AND r.need_approval = ?" (- (now) (seconds-of "actions.ABANDONED_JOB_TIMEOUT" "24h")) 0)))
  at-start?: #t)
(define-task! "transfer_lingering_logs" #t "@midnight" there?: actions-on? ; of tasks that ended without their runner saying so
  (lambda () (for-each put-away-log! (rows "SELECT * FROM action_task WHERE status IN (1, 2, 3, 4) AND log_in_storage = ? AND log_filename <> '' AND stopped < ? AND log_length > 0 LIMIT 1000" 0 (- (now) 86400)))) at-start?: #t)
(define-task! "cleanup_actions" #t "@midnight" there?: actions-on?
  (lambda ()
    (for-each (lambda (a) (run! "UPDATE action_artifact SET status = ? WHERE id = ?" (if (eqv? (hash-ref a 'status) 5) 6 4) (id-of a)) (delete-artifact-file! (text (hash-ref a 'storage_path))))
              (rows "SELECT * FROM action_artifact WHERE status = 5 OR (expired_unix < ? AND status = 2)" (now)))
    (let loop ()
      (let (l (rows "SELECT * FROM action_task WHERE stopped > 0 AND stopped < ? AND log_expired = ? LIMIT 100" (- (now) (* 86400 (setting-number "actions.LOG_RETENTION_DAYS" 365))) 0))
        (for-each (lambda (t) (with-catch (lambda (e) (log-line "error: the log of task " (id-of t) " couldn't be removed")) (lambda () (remove-log! t))) (change! "action_task" (id-of t) 'log_indexes (u8vector) 'log_expired 1)) l)
        (when (= (length l) 100) (loop))))
    (run! (string-append "UPDATE action_runner SET deleted = ? WHERE ephemeral = ? AND " alive " AND id IN (SELECT runner_id FROM action_task WHERE status IN (1, 2, 3, 4))") (now) 1)))
(define-task! "cleanup_offline_runners" #f "@midnight" there?: actions-on?
  (lambda () (run! (string-append "UPDATE action_runner SET deleted = ? WHERE " alive " AND ((last_online > 0 AND last_online < ?) OR (last_online = 0 AND created < ?))" (if (setting-on? "cron.cleanup_offline_runners.GLOBAL_SCOPE_ONLY" #t) " AND owner_id = 0 AND repo_id = 0" "")) (now) (- (now) (seconds-of "cron.cleanup_offline_runners.OLDER_THAN" "24h")) (- (now) (seconds-of "cron.cleanup_offline_runners.OLDER_THAN" "24h")))))
(define-task! "actions_action_user" #t "@weekly" there?: actions-on? (lambda () (run! "DELETE FROM action_user WHERE last_access < ?" (- (now) (* 86400 90)))) at-start?: #t)
