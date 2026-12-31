;;; action-runs.ss: runs of workflows and their jobs as rows, and all that moves them on (models/actions, services/actions: run.go, job.go,
;;; job_emitter.go, rerun.go, trust.go, commit_status.go, context.go). What a workflow says comes from whoever may push or open a pull request.
;;; A SECURITY BOUNDARY: `trust` decides whether a stranger's pull request runs at all, and `secrets-of` what a job is told.
;;; A job is a row whose workflow_payload is a workflow with this one job in it. Workflows are read outside of transactions; what follows is
;;; written in one, only if the job is still as it was.
(import "../text/lists" :std/string/misc "../text/patterns" :std/encoding/json
        "../template/value" "settings" "db" "git" "helpers" "model" "web" (only-in "files" new-uuid) "issue-write" (only-in "api-objects" duration) (only-in "protection" statuses-of) (only-in "api-git" say-status!) (only-in "accounts" new-secret) "action-values" (only-in :std/crypto/digest sha256) (only-in :std/encoding/hex hex-encode)
        (except-in "../actions/yaml-tree" between) (except-in "../actions/expressions" blocked? safe float-text plain) (except-in "../actions/jobs" true?))
(export #t)

(def actions-unit 10)
(def (actions-on?) (setting-on? "actions.ENABLED" #t))
(def (runs-here? repo) (and (actions-on?) (memv actions-unit (repo-units repo)) #t))
(def (actions-config repo)                  ; what is switched off there, and in which form tokens name the repository
  (let (t (with-catch false (lambda () (from-json (text (value "SELECT config FROM repo_unit WHERE repo_id = ? AND type = ?" (id-of repo) actions-unit)))))) (if (hash-table? t) t (make-hash-table-string))))
(def (disabled-workflows repo) (let (l (hash-get (actions-config repo) "DisabledWorkflows")) (if (list? l) (filter string? l) [])))
(def (switch-workflow! repo name on?)
  (in-transaction
   (lambda ()
     (let* ((c (actions-config repo)) (l (disabled-workflows repo)) (l (if on? (filter (lambda (x) (not (string=? x name))) l) (if (member name l) l (append l [name])))) (form (hash-get c "OIDCSubjectFormat")))
       (run! "UPDATE repo_unit SET config = ? WHERE repo_id = ? AND type = ?" (go-json (list->vector (append ["DisabledWorkflows" l] (if (and (string? form) (not (string=? form ""))) ["OIDCSubjectFormat" form] [])))) (id-of repo) actions-unit)))))
(def (within thunk) (if (in-one?) (thunk) (in-transaction thunk)))

;;; Where a run, a job or a task stands

(def status-names '#("unknown" "success" "failure" "cancelled" "skipped" "waiting" "running" "blocked"))
(def (status-name n) (vector-ref status-names (or n 0)))
(def (status-number name) (let loop ((i 0)) (cond ((= i 8) #f) ((string=? (vector-ref status-names i) name) i) (else (loop (+ i 1))))))
(def (over? n) (and (memv n '(1 2 3 4)) #t))
(def (state-of-all l)                       ; of jobs that stand so
  (let (some? (lambda (n) (memv n l)))
    (cond ((null? l) 0) ((andmap (lambda (n) (eqv? n 4)) l) 4) ((andmap (lambda (n) (memv n '(1 4))) l) 1) ((some? 6) 6) ((some? 5) 5) ((some? 7) 7) ((some? 3) 3) ((some? 2) 2) (else 0))))
(def (seconds-taken r) (let ((from (or (hash-ref r 'started) 0)) (to (or (hash-ref r 'stopped) 0))) (cond ((zero? from) 0) ((over? (hash-ref r 'status)) (- to from)) (else (- (now) from)))))
(def (time-text seconds) (if (negative? seconds) (string-append "-" (duration (* -1000000000 seconds))) (if (zero? seconds) "0s" (duration (* 1000000000 seconds)))))

(def (run-by-id id) (row "SELECT * FROM action_run WHERE id = ?" id))
(def (run-by-index repo n) (row "SELECT * FROM action_run WHERE repo_id = ? AND \"index\" = ?" (id-of repo) n))
(def (job-by-id id) (row "SELECT * FROM action_run_job WHERE id = ?" id))
(def (jobs-of run-id) (rows "SELECT * FROM action_run_job WHERE run_id = ? ORDER BY id" run-id))
(def (json-list s) (let (l (with-catch false (lambda () (from-json (text s))))) (if (list? l) l [])))
(def (needs-of job) (json-list (hash-ref job 'needs))) (def (labels-wanted job) (json-list (hash-ref job 'runs_on)))
(def (space-of job) (text (hash-ref job 'job_namespace)))
(def (full-name space name) (if (or (string=? space "") (string-prefix? "__namespace." name)) name (string-append "__namespace." space "." name))) ; a job's name wherever it is asked from
(def (name-from space name) (let (own (string-append "__namespace." space ".")) (if (and (not (string=? space "")) (string-prefix? own name)) (substring name (string-length own) (string-length name)) name)))
(def (full-job-name job) (full-name (space-of job) (hash-ref job 'job_id)))
(def (full-needs job) (map (cut full-name (space-of job) <>) (needs-of job)))
(def (piece-of job) (let (b (hash-ref job 'workflow_payload)) (and (u8vector? b) (> (u8vector-length b) 0) (text->piece b))))
(def (cut-bytes s most)                     ; at most so many bytes, no character cut in two
  (if (<= (* 4 (string-length s)) most) s (let loop ((i 0) (n 0)) (if (= i (string-length s)) s (let* ((k (char->integer (string-ref s i))) (n (+ n (cond ((< k 128) 1) ((< k 2048) 2) ((< k 65536) 3) (else 4))))) (if (> n most) (substring s 0 i) (loop (+ i 1) n)))))))
(def (no-nuls s) (text-subst s "\x0;" ""))
(def (change! table id . fields)
  (let loop ((l fields) (names []) (given []))
    (if (pair? l) (loop (cddr l) (cons (string-append "\"" (symbol->string (car l)) "\" = ?") names) (cons (cadr l) given))
        (apply run! (string-append "UPDATE " table " SET " (joined (reverse names) ", ") " WHERE id = ?") (append (reverse given) [id])))))

;; runners ask for work only when this number has changed: for everybody, for the owner, for the repository
(def (new-work! owner-id repo-id)
  (def (one o r) (run! "INSERT INTO action_tasks_version (owner_id, repo_id, version, created_unix, updated_unix) VALUES (?, ?, 1, ?, ?) ON CONFLICT (owner_id, repo_id) DO UPDATE SET version = action_tasks_version.version + 1" o r (now) (now)))
  (one 0 0) (when (> owner-id 0) (one owner-id 0)) (when (> repo-id 0) (one 0 repo-id)))

;;; Who is told: hooks, mails and commits. (listen-runs! (lambda (what row before) …)), what: run-new run job-new job; before: how it stood

(def run-listeners []) (def (listen-runs! f) (set! run-listeners (append run-listeners [f])))
(def (say-moved! what r before) (for-each (lambda (f) (f what r before)) run-listeners))
(def (job-moved! id before)
  (let (job (job-by-id id))
    (unless (or (not job) (eqv? (hash-ref job 'status) before) (unready? job)) (say-moved! 'job job before))))
(def (unready? job) (let (p (piece-of job)) (and p (piece-incomplete? p) #t)))
(def (job-begun! id) (let (job (job-by-id id)) (when (and job (not (unready? job))) (say-moved! 'job-new job #f))))
(def (move-job! job status . more)          ; in a transaction. => did it move?
  (let (before (hash-ref job 'status))
    (apply change! "action_run_job" (id-of job) 'status status 'updated (now) more)
    (hash-put! job 'status status)
    (when (eqv? status 5) (new-work! (hash-ref job 'owner_id) (hash-ref job 'repo_id)))
    (job-moved! (id-of job) before) (status-due! (id-of job))))
(def (look-at-run! id)                      ; where it stands follows from its jobs
  (within
   (lambda ()
     (let* ((run (run-by-id id)) (before (and run (hash-ref run 'status))) (status (state-of-all (map (cut hash-ref <> 'status) (if run (rows "SELECT DISTINCT status FROM action_run_job WHERE run_id = ?" id) [])))))
       (when (and run (not (eqv? before status)))
         (apply change! "action_run" id 'status status 'version (+ 1 (or (hash-ref run 'version) 0)) 'updated (now) (if (over? status) ['stopped (now)] []))
         (when (and (over? status) (not (over? before)) (setting-on? "actions.CONCURRENCY_GROUP_QUEUE_ENABLED" #t)) (new-work! (hash-ref run 'owner_id) (hash-ref run 'repo_id)))
         (say-moved! 'run (run-by-id id) before))))))

;;; What a commit is told of a job, once the change is done

(def (status-due! id) (after-commit! (lambda () (with-catch (lambda (e) (log-line "error: a commit wasn't told of job " id ": " (call-with-output-string (cut display-exception e <>)))) (lambda () (say-job-status! (job-by-id id)))))))
(def pull-events '("pull_request" "pull_request_sync" "pull_request_label" "pull_request_assign" "pull_request_milestone"))
(def (payload-of-run run) (kept! run 'payload (lambda () (let (t (with-catch false (lambda () (from-json (text (hash-ref run 'event_payload)))))) (if (hash-table? t) t (make-hash-table-string))))))
(def (at t . path) (let loop ((v t) (path path)) (cond ((null? path) (if (void? v) #f v)) ((hash-table? v) (loop (hash-get v (car path)) (cdr path))) (else #f))))
(def (say-job-status! job)
  (let* ((run (and job (run-by-id (hash-ref job 'run_id)))) (repo (and run (repo-by-id (hash-ref run 'repo_id)))) (p (and repo (piece-of job))) (event (and run (hash-ref run 'event))))
    (when (and repo (not (and p (piece-lacks p "matrix"))))
      (let-values (((sha event) (cond ((string=? event "push") (values (at (payload-of-run run) "head_commit" "id") "push"))
                                      ((member event pull-events) (values (at (payload-of-run run) "pull_request" "head" "sha") (if (string=? (hash-ref run 'trigger_event) "pull_request_target") "pull_request_target" "pull_request")))
                                      ((string=? event "release") (values (hash-ref run 'commit_sha) "release")) (else (values #f #f)))))
        (when (string? sha)
          (let* ((status (hash-ref job 'status)) (state (case status ((1) "success") ((4) "skipped") ((2 3) "failure") ((5 6 7) "pending") (else "error"))) (took (time-text (seconds-taken job)))
                 (words (case status ((1) (string-append "Successful in " took)) ((2) (string-append "Failing after " took)) ((3) "Has been cancelled") ((4) "Has been skipped") ((6) "Has started running") ((5) "Waiting to run") ((7) "Blocked by required conditions") (else "")))
                 (name (if p (node-text (node-at (piece-tree p) "name")) (last-part (hash-ref run 'workflow_id)))) (context (string-trim (string-append name " / " (text (hash-ref job 'name)) " (" event ")")))
                 (old (find (lambda (s) (string=? (text (hash-ref s 'context)) context)) (statuses-of (id-of repo) sha))))
            (unless (and old (string=? (hash-ref old 'state) state) (string=? (text (hash-ref old 'description)) words))
              (say-status! actions-user repo sha state (string-append (run-link repo run) "/jobs/" (number->string (place-of-job job))) words context))))))))
(def (last-part s) (let (l (string-split s #\/)) (if (null? l) s (last-of l)))) (def (last-of l) (if (null? (cdr l)) (car l) (last-of (cdr l))))
(def (place-of-job job) (value "SELECT count(*) FROM action_run_job WHERE run_id = ? AND id < ?" (hash-ref job 'run_id) (id-of job)))
(def (run-link repo run) (string-append (repo-link repo) "/actions/runs/" (number->string (hash-ref run 'index))))
(def (token-parts) (let-values (((token salt hash) (new-secret))) [token hash salt (substring token 32 40)])) ; as access tokens are kept
(def (doer-of run) (let (id (hash-ref run 'trigger_user_id)) (or (and id (user-by-id id)) (hash (id -1) (name "Ghost") (lower_name "ghost") (full_name "")))))

;;; What workflows are told in `github` (its names are GitHub's)

(def (short-of ref) (cond ((rx-find "^refs/(?:heads|tags)/(.*)$" ref) => cadr) ((rx-find "^refs/pull/(.*)$" ref) => cadr) (else ref)))
(def (type-of-ref ref) (cond ((string-prefix? "refs/heads/" ref) "branch") ((string-prefix? "refs/tags/" ref) "tag") ((string-prefix? "refs/pull/" ref) "pull") ((string-prefix? "refs/for/" ref) "for") (else "")))
(def (github-fields run repo)               ; => pairs, in order
  (let* ((payload (payload-of-run run)) (pull (and (member (hash-ref run 'event) pull-events) (at payload "pull_request"))) (pull (and (at pull "base") (at pull "head") pull)) (event (hash-ref run 'trigger_event))
         (target? (and pull (string=? event "pull_request_target"))) (ref (if target? (string-append "refs/heads/" (or (at pull "base" "label") "")) (text (hash-ref run 'ref)))) (sha (if target? (or (at pull "base" "sha") "") (text (hash-ref run 'commit_sha))))
         (owner (text (hash-ref repo 'owner_name))) (full (string-append owner "/" (hash-ref repo 'name))))
    (list (cons "event" payload) '("event_path" . "") (cons "workflow" (hash-ref run 'workflow_id)) (cons "workflow_ref" (string-append full "/" (hash-ref run 'workflow_directory) "/" (hash-ref run 'workflow_id) "@" ref)) '("run_id" . "")
          (cons "run_number" (number->string (or (hash-get run 'index) 0))) '("run_attempt" . "") (cons "actor" (hash-ref (doer-of run) 'name)) (cons "repository" full) (cons "event_name" event) (cons "sha" sha) (cons "ref" ref) (cons "ref_name" (short-of ref)) (cons "ref_type" (type-of-ref ref))
          (cons "head_ref" (or (at pull "head" "ref") "")) (cons "base_ref" (or (at pull "base" "ref") "")) '("token" . "") '("workspace" . "") '("action" . "") '("action_path" . "") '("action_ref" . "") '("action_repository" . "") '("job" . "") '("job_name" . "")
          (cons "repository_owner" owner) '("retention_days" . "") '("runner_perflog" . "") '("runner_tracking_id" . "") (cons "server_url" (app-url)) (cons "api_url" (string-append (app-url) "api/v1")) '("graphql_url" . ""))))
(def (inputs-of-run run) (let (t (at (payload-of-run run) "inputs")) (if (hash-table? t) t (make-hash-table-string))))
(def (true-inputs run)                      ; for whoever started it by hand
  (inputs-of-run run))

;;; Workflows of other files, for `uses:`. Only a job without `runs-on` is taken apart here; else it is the runner's work

(def workflow-folders '(".forgejo/workflows" ".gitea/workflows" ".github/workflows"))
(def (fail-yaml . l) (raise (make-yaml-error (string-concatenate l))))
(def most-bytes 1000000)
(def (file-at repo commit path)             ; => its text, or an error that says so
  (let* ((directory (repo-path repo)) (names (filter (lambda (x) (not (member x '("" ".")))) (string-split path #\/))) (e (and (pair? names) (entry-at directory (commit-tree (read-commit directory commit)) names))))
    (unless (and e (equal? (entry-type e) "blob")) (fail-yaml "expanding reusable workflow failed to access path " path ": object does not exist [id: , rel_path: " path "]"))
    (when (> (or (entry-size e) 0) most-bytes) (fail-yaml "expanding reusable workflow failed to read path " path ": it is too large"))
    (text-of (blob directory e))))
(def (files-of-commit repo commit) (lambda (job uses) (and (null? (job-labels job)) (file-at repo commit (if (string-prefix? "./" uses) (substring uses 2 (string-length uses)) uses)))))
(def (files-of-server job owner-name name path ref) ; only what everybody may read
  (and (null? (job-labels job))
       (let* ((owner (user-by-name owner-name)) (owner (and owner (eqv? (hash-ref owner 'visibility) 0) owner)) (repo (and owner (repo-by-name owner name))) (repo (and repo (can? (access-mode #f owner repo) repo 1 1) repo)))
         (unless owner (fail-yaml "expanding reusable workflow failed to access user " owner-name ": user does not exist"))
         (unless repo (fail-yaml "expanding reusable workflow failed to access repo " name ": repo does not exist"))
         (file-at repo (or (commit-id (repo-path repo) ref) (fail-yaml "expanding reusable workflow failed to resolve reference \"" ref "\" on repo " owner-name "/" name ": object does not exist [id: " ref ", rel_path: ]")) path))))
(def (source-of run) (let (s (hash-ref run 'workflow_source_commit)) (if (and (string? s) (not (string=? s ""))) s (hash-ref run 'commit_sha))))
(def (around-run run repo . more)
  (apply new-around github: (make-context (github-fields run repo)) vars: (variables-for repo) local: (files-of-commit repo (source-of run)) instance: files-of-server more))

;;; A new run. run: a table with what is known of it; what is missing is filled in

(def (default! t . l) (let loop ((l l)) (when (pair? l) (unless (hash-key? t (car l)) (hash-put! t (car l) (cadr l))) (loop (cddr l)))))
(def (set-concurrency! run tree a)          ; may raise what is wrong with it
  (let-values (((group cancel) (concurrency-of tree a)))
    (hash-put! run 'concurrency_type (cond ((eq? cancel 'unsaid) (if (member (hash-ref run 'event) '("push" "pull_request_sync")) 2 0)) (cancel 2) ((string=? group "") 0) (else 1)))
    (hash-put! run 'concurrency_group (if (string=? group "") (group-of-its-own run) (group-named (if (strangers-code? run) (string-append (hash-ref run 'ref) ":" group) group))))))
;; what runs a stranger's code has its groups for itself: it could name one of the repository's, and stop or hold up what is in it
(def (group-named s) (let (s (string-downcase (no-nuls s))) (if (> (string-length s) 255) (string-append "sha256:" (hex-encode (sha256 (string->utf8 s)))) s)))
(def (group-of-its-own run) (group-named (string-append (hash-ref run 'ref) "_" (hash-ref run 'workflow_id) "_" (hash-ref run 'trigger_event) "__auto")))
(def (set-title! run pieces) (when (and (pair? pieces) (car pieces)) (let (s (no-nuls (piece-run-name (car pieces)))) (unless (string=? s "") (hash-put! run 'title s)))))
(def permissions-page "https://forgejo.org/docs/v17.0/user/api/authorized-integrations/")
;; pieces: as jobs.ss gives them, or (#f): the workflow couldn't be read, but has to be seen. fault: (code detail …) or #f
(def (insert-run! run pieces jobs (fault #f)) ; jobs: of pieces->jobs. => its row
  (let* ((warned (filter (lambda (p) (and p (piece-permissions? p))) pieces)) (approval? (on? (hash-ref run 'need_approval #f))) (at (now))
         (id (within
              (lambda ()
                (run! "INSERT INTO action_run_index (group_id, max_index) VALUES (?, 1) ON CONFLICT (group_id) DO UPDATE SET max_index = action_run_index.max_index + 1" (hash-ref run 'repo_id))
                (hash-put! run 'index (value "SELECT max_index FROM action_run_index WHERE group_id = ?" (hash-ref run 'repo_id)))
                (default! run 'schedule_id 0 'workflow_source_commit #f 'status 5 'started 0 'stopped 0 'previous_duration 0 'notify_email 0 'is_fork_pull_request 0 'pull_request_poster_id 0 'pull_request_id 0 'need_approval 0 'approved_by 0 'concurrency_group "" 'concurrency_type 0)
                (let* ((of (cut hash-ref run <>))
                       (id (insert! "action_run" 'title (cut-bytes (of 'title) 255) 'repo_id (of 'repo_id) 'owner_id (of 'owner_id) 'workflow_id (of 'workflow_id) 'workflow_directory (of 'workflow_directory) 'index (of 'index) 'trigger_user_id (of 'trigger_user_id) 'schedule_id (of 'schedule_id)
                                    'ref (of 'ref) 'commit_sha (of 'commit_sha) 'workflow_source_commit (of 'workflow_source_commit) 'event (of 'event) 'event_payload (of 'event_payload) 'trigger_event (of 'trigger_event) 'status (if fault 2 5) 'version 1 'started 0 'stopped 0 'previous_duration 0 'created at 'updated at
                                    'notify_email (of 'notify_email) 'is_fork_pull_request (of 'is_fork_pull_request) 'pull_request_poster_id (of 'pull_request_poster_id) 'pull_request_id (of 'pull_request_id) 'need_approval (if fault 0 (of 'need_approval)) 'approved_by 0 'concurrency_group (of 'concurrency_group)
                                    'concurrency_type (of 'concurrency_type) 'pre_execution_error "" 'pre_execution_error_code (if fault (car fault) 0) 'pre_execution_error_details (if fault (go-json (cdr fault)) "null") 'pre_execution_warning_codes (go-json (map (lambda (_) 1) warned))
                                    'pre_execution_warning_details (go-json (map (lambda (p) [(piece-job-id p) permissions-page]) warned)) 'priority 0 'prioritize 0)))
                  (insert-jobs! id run jobs)
                  (say-moved! 'run-new (run-by-id id) #f)
                  (for-each (lambda (j) (job-begun! (id-of j)) (status-due! (id-of j))) (jobs-of id))
                  id)))))
    (unless (or fault approval?) (look-at-jobs! id))
    (look-at-run! id)
    (unless fault (look-over! id))
    (run-by-id id)))
;; what a run may come to, with all that is added to it later: each job carries the environment of the whole workflow with it
(def most-in-run (* 16 1024 1024)) (def most-jobs-in-run 2000)
(def (pieces->jobs pieces run approval? (count 0) (size 0)) ; count, size: of the jobs that are there. An error when it is too much
  (with-one-purse
   (lambda ()
     (let loop ((l pieces) (count count) (size size) (out []))
       (if (null? l) (reverse out)
           (let* ((j (piece->job (car l) run approval?)) (count (+ count 1)) (size (+ size (u8vector-length (list-ref j 5)))))
             (when (> count most-jobs-in-run) (fail-yaml "a run can't have more than " (number->string most-jobs-in-run) " jobs"))
             (when (> size most-in-run) (fail-yaml "the jobs of this run, each with the environment of its workflow, are too big: more than " (number->string (quotient most-in-run 1048576)) " MB altogether"))
             (loop (cdr l) count size (cons j out))))))))
(def (piece->job p run approval?)           ; => (piece needs status name labels bytes)
  (if (not p) (list #f [] 2 (hash-ref run 'title) [] (u8vector))
      (let* ((job (piece-job p)) (needs (job-needs job)) (p (piece-without-needs p)))
        (list p needs (cond ((or (pair? needs) approval? (piece-incomplete? p)) 7) ((eq? (piece-goes? p) #f) 4) (else 5)) (node-text (node-at job "name")) (job-labels job) (string->utf8 (piece-text p))))))
(def (insert-jobs! run-id run jobs)
  (let ((of (cut hash-ref run <>)) (at (now)))
    (for-each
     (lambda (j)
       (apply (lambda (p needs status name labels bytes)
                (insert! "action_run_job" 'run_id run-id 'repo_id (of 'repo_id) 'owner_id (of 'owner_id) 'commit_sha (of 'commit_sha) 'is_fork_pull_request (of 'is_fork_pull_request) 'name (cut-bytes (no-nuls name) 255) 'attempt 1 'handle (new-uuid) 'workflow_payload bytes
                         'job_id (if p (piece-job-id p) "") 'job_namespace (if p (piece-namespace p) "") 'needs (if (and p (null? needs)) "null" (go-json needs)) 'runs_on (go-json labels) 'task_id 0 'status status 'started 0 'stopped 0 'created at 'updated at))
              j))
     jobs)
    (when (find (lambda (j) (eqv? (caddr j) 5)) jobs) (new-work! (of 'owner_id) (of 'repo_id)))))

;; why a run couldn't go on: a number and what its words name (pre_execution_errors.go)
(def (fail-run! id code . details)
  (within
   (lambda ()
     (let (run (run-by-id id))
       (when (and run (eqv? (or (hash-ref run 'pre_execution_error_code) 0) 0))
         (change! "action_run" id 'pre_execution_error_code code 'pre_execution_error_details (go-json details) 'version (+ 1 (or (hash-ref run 'version) 0)) 'updated (now))
         (end-run! id 2))))))
(def (look-over! id)                        ; needs of jobs that aren't there, or a matrix that nothing can fill
  (let ((jobs (jobs-of id)) (names (make-hash-table-string)))
    (for-each (lambda (j) (hash-put! names (full-job-name j) #t)) jobs)
    (let loop ((l jobs))
      (when (pair? l)
        (let* ((job (car l)) (unknown (filter (lambda (n) (not (hash-get names (full-name (space-of job) n)))) (needs-of job))) (p (piece-of job)) (matrix (and p (piece-lacks p "matrix"))) (labels (and p (piece-lacks p "runs_on"))))
          (cond ((pair? unknown) (fail-run! id 15 (hash-ref job 'job_id) (joined unknown ", ")))
                ((and matrix (eq? (car matrix) 'needs) (not (member (cadr matrix) (needs-of job)))) (fail-run! id 4 (hash-ref job 'job_id) (cadr matrix) (joined (needs-of job) ", ")))
                ((and labels (eq? (car labels) 'matrix) (not matrix)) (fail-run! id 9 (hash-ref job 'job_id) (cadr labels)))
                (else (loop (cdr l)))))))))

;;; Jobs that waited for others

(def (outputs-of-task id) (let (t (make-hash-table-string)) (for-each (lambda (r) (hash-put! t (hash-ref r 'output_key) (text (hash-ref r 'output_value)))) (if (and id (> id 0)) (rows "SELECT * FROM action_task_output WHERE task_id = ?" id) [])) t))
;; by the full names of jobs what is asked of them, for a matrix makes several of one name
(def (by-name jobs what) (let (t (make-hash-table-string)) (for-each (lambda (j) (let (name (full-job-name j)) (hash-put! t name (cons (what j) (hash-ref t name []))))) (reverse jobs)) t))
(def (needed job jobs)                      ; what the jobs it needs came to: tables by their names seen from it, results and outputs
  (let ((wanted (full-needs job)) (named (by-name jobs identity)) (results (make-hash-table-string)) (outputs (make-hash-table-string)))
    (for-each
     (lambda (name)
       (let (same (hash-ref named name []))
         (when (pair? same)
           (let (local (name-from (space-of job) name))
             (hash-put! results local (status-name (state-of-all (map (cut hash-ref <> 'status) same))))
             (hash-put! outputs local
                        (let loop ((l (filter (lambda (j) (and (over? (hash-ref j 'status)) (> (or (hash-ref j 'task_id) 0) 0))) same)) (all (make-hash-table-string)))
                          (if (null? l) all
                              (let (own (outputs-of-task (hash-ref (car l) 'task_id))) ; of the jobs of a matrix: the last that says something
                                (hash-for-each (lambda (k v) (when (or (not (string=? v "")) (not (hash-key? all k))) (hash-put! all k v))) own) (loop (cdr l) all)))))))))
     (unique* wanted))
    (values results outputs)))
(def (unique* l) (let (seen (make-hash-table-string)) (filter (lambda (x) (and (not (hash-get seen x)) (begin (hash-put! seen x #t) #t))) l)))
(def looking (make-mutex 'action-jobs))     ; one at a time
(def (look-at-jobs! run-id) (with-lock looking (lambda () (let loop ((n 0)) (when (and (< n 50) (released? run-id)) (loop (+ n 1)))))))
(def (released? run-id)                     ; did something change?
  (let* ((run (run-by-id run-id)) (jobs (if run (jobs-of run-id) [])) (states (by-name jobs (cut hash-ref <> 'status))) (changed? #f))
    (def (standing name) (hash-ref states name '(#f)))
    (when (and run (not (on? (hash-ref run 'need_approval))))
      (for-each
       (lambda (job)
         (when (eqv? (hash-ref job 'status) 7)
           (let (states (append-all (map standing (unique* (full-needs job)))))
             (when (andmap over? states)
               (when (eqv? (hash-ref (or (job-by-id (id-of job)) (hash (status 0))) 'status) 7) ; a run that failed meanwhile has none left
                 (set! changed? (or (release! run job jobs states) changed?)))))))
       jobs))
    changed?))
(def (still-blocked id thunk) (in-transaction (lambda () (and (eqv? (value "SELECT status FROM action_run_job WHERE id = ?" id) 7) (begin (thunk) #t)))))
;; what is wrong with the workflow, or too much, is said in the run
(def (release! run job jobs states)
  (with-catch (lambda (e) (let (words (wrong-words e)) (if words (begin (fail-run! (id-of run) 2 words) #f) (raise e)))) (lambda () (released! run job jobs states))))
(def (wrong-words e) (cond ((yaml-error? e) (yaml-error-words e)) ((expression-error? e) (expression-error-words e)) (else #f)))
(def (released! run job jobs states)
  (let* ((p (piece-of job)) (lacks? (and p (piece-incomplete? p))) (id (id-of job)))
    (cond ((not p) (still-blocked id (lambda () (move-job! job 2 'stopped (now)))))
          ((and (piece-outer? p) (not (andmap (lambda (s) (memv s '(1 4))) states))) (let (outputs (outputs-for-caller run job p jobs)) (still-blocked id (lambda () (caller-done! job 2 outputs)))))
          ((and (piece-outer? p) (not (or (piece-lacks p "matrix") (piece-lacks p "with")))) (let (outputs (outputs-for-caller run job p jobs)) (still-blocked id (lambda () (caller-done! job (if (andmap (cut eqv? <> 4) states) 4 1) outputs)))))
          (else
           (let-values (((results outputs) (needed job jobs)))
             (let* ((repo (repo-by-id (hash-ref run 'repo_id))) (a (around-run run repo results: results outputs: outputs needs: (hash-keys results) inputs: (inputs-of-run run)))
                    (new (parse-jobs (utf8->string (hash-ref job 'workflow_payload)) a ours?: #t)))
               (cond ((not lacks?) (still-blocked id (lambda () (move-job! job (if (and (= (length new) 1) (eq? (piece-goes? (car new)) #f)) 4 5)))))
                     (else (put-in-its-place! run job new results)))))))))
(def (put-in-its-place! run job new results) ; a job that couldn't be read whole before, now what it came to
  (let* ((own (hash-ref job 'job_id)) (lacking (ormap (lambda (p) (and (string=? (piece-job-id p) own) (string=? (piece-namespace p) (space-of job)) (ormap (lambda (x) (let (l (piece-lacks p (car x))) (and l (cons (cdr x) l)))) '(("matrix" . 4) ("runs_on" . 7) ("with" . 11))))) new)))
    (if lacking
        (let ((code (car lacking)) (kind (cadr lacking)) (rest (cddr lacking)) (names (joined (needs-of job) ", ")))
          (if (and (eq? kind 'needs) (string=? (hash-ref results (car rest) "") "skipped")) (still-blocked (id-of job) (lambda () (move-job! job 4)))
              (begin (cond ((and (eq? kind 'needs) (string=? (cadr rest) "")) (fail-run! (id-of run) code own (car rest) names)) ((eq? kind 'needs) (fail-run! (id-of run) (+ code 1) own (car rest) (cadr rest)))
                           ((and (eq? kind 'matrix) (not (= code 4))) (fail-run! (id-of run) (+ code 2) own (car rest))) (else (fail-run! (id-of run) (if (= code 4) 6 (+ code 3)) own)))
                     #f)))
        (let* ((there (row "SELECT count(*) AS jobs, sum(length(workflow_payload)) AS bytes FROM action_run_job WHERE run_id = ? AND id <> ?" (id-of run) (id-of job)))
               (jobs (map (lambda (p j) (let (needs (append (job-needs (piece-job p)) (map (cut name-from (piece-namespace p) <>) (full-needs job)))) (cons* (car j) needs (if (pair? needs) 7 (caddr j)) (cdddr j)))) new (pieces->jobs new run #f (hash-ref there 'jobs) (or (hash-ref there 'bytes) 0)))))
          (still-blocked
           (id-of job)
           (lambda ()
             (let (last-one (value "SELECT max(id) FROM action_run_job WHERE run_id = ?" (id-of run)))
               (insert-jobs! (id-of run) run jobs)
               (for-each (lambda (j) (unless (<= (id-of j) last-one) (job-begun! (id-of j)) (status-due! (id-of j)))) (jobs-of (id-of run)))
               (run! "DELETE FROM action_run_job WHERE id = ?" (id-of job)) (look-at-run! (id-of run)))))))))
;; a job that called a workflow runs nowhere itself; its outputs are those of the jobs called
(def (outputs-for-caller run job p jobs)
  (let-values (((results outputs) (needed job jobs))) (call-outputs p (around-run run (repo-by-id (hash-ref run 'repo_id)) results: results outputs: outputs needs: (hash-keys results)))))
(def (caller-done! job status outputs)
  (let* ((at (now)) (secret (token-parts))
         (task (insert! "action_task" 'job_id (id-of job) 'attempt (hash-ref job 'attempt) 'runner_id 0 'status status 'started at 'stopped at 'repo_id (hash-ref job 'repo_id) 'owner_id (hash-ref job 'owner_id) 'commit_sha (hash-ref job 'commit_sha) 'is_fork_pull_request (hash-ref job 'is_fork_pull_request)
                        'token_hash (cadr secret) 'token_salt (caddr secret) 'token_last_eight (cadddr secret) 'log_filename "" 'log_in_storage 0 'log_length 0 'log_size 0 'log_indexes (u8vector) 'log_expired 0 'runner_request_key "" 'created at 'updated at)))
    (for-each (lambda (o) (insert! "action_task_output" 'task_id task 'output_key (car o) 'output_value (cdr o))) outputs)
    (move-job! job status 'task_id task)))

;;; Ending, letting on, once more

(def (end-job! job status)                  ; in a transaction
  (unless (over? (hash-ref job 'status)) (move-job! job status 'stopped (now)) (end-task! (hash-ref job 'task_id) status)))
;; a runner that is taken away stays as a row, with another name in the place of its uuid; one that is there for a single job goes with it
(def (delete-runner! id)
  (let (hex (lambda (i) (let (s (number->string (bitwise-and (arithmetic-shift id (* -8 i)) 255) 16)) (if (= (string-length s) 1) (string-append "0" s) s))))
    (run! "UPDATE action_runner SET uuid = ?, deleted = ? WHERE id = ?" (string-append "ffffffff-ffff-ffff-" (hex 0) (hex 1) "-" (hex 2) (hex 3) (hex 4) (hex 5) (hex 6) (hex 7)) (now) id)))
(def (forget-used-runner! id) (when (and id (> id 0)) (run! "UPDATE action_runner SET deleted = ? WHERE id = ? AND ephemeral = ? AND (deleted IS NULL OR deleted = 0)" (now) id 1)))
(def (end-task! id status)
  (let (task (and id (> id 0) (row "SELECT * FROM action_task WHERE id = ?" id)))
    (when (and task (not (over? (hash-ref task 'status))))
      (change! "action_task" id 'status status 'stopped (now) 'updated (now))
      (run! "UPDATE action_task_step SET started = ? WHERE task_id = ? AND status NOT IN (1, 2, 3, 4) AND started = 0" (now) id)
      (run! "UPDATE action_task_step SET status = ?, stopped = ?, updated = ? WHERE task_id = ? AND status NOT IN (1, 2, 3, 4)" status (now) (now) id)
      (forget-used-runner! (hash-ref task 'runner_id)))))
(def (end-run! id status)
  (within (lambda ()
            (for-each (cut end-job! <> status) (jobs-of id))
            (run! "UPDATE action_run SET need_approval = ?, approved_by = 0 WHERE id = ? AND need_approval = ?" 0 id 1)
            (look-at-run! id))))
(def (cancel-run! run) (end-run! (id-of run) 3))
(def (approve-run! run doer-id)
  (in-transaction (lambda ()
                    (for-each (lambda (j) (when (and (null? (needs-of j)) (eqv? (hash-ref j 'status) 7)) (move-job! j 5))) (jobs-of (id-of run)))
                    (look-at-run! (id-of run)) (run! "UPDATE action_run SET need_approval = ?, approved_by = ? WHERE id = ?" 0 doer-id (id-of run))))
  (look-at-jobs! (id-of run)) (look-at-run! (id-of run)))
(def (cancel-group! repo-id group)
  (for-each (lambda (r) (end-run! (hash-ref r 'id) 3))
            (rows "SELECT DISTINCT r.id FROM action_run r JOIN action_run_job j ON j.run_id = r.id WHERE r.repo_id = ? AND r.concurrency_group = ? AND j.status IN (0, 5, 6, 7)" repo-id (string-downcase group))))
(def (cancel-scheduled! repo) (for-each (lambda (r) (end-run! (hash-ref r 'id) 3)) (rows "SELECT id FROM action_run WHERE repo_id = ? AND ref = ? AND trigger_event = 'schedule' AND status IN (5, 6, 7)" (id-of repo) (hash-ref repo 'default_branch))))

;; the first one waits in no queue: those marked first, then the others in order
(def (set-priorities! repo-id)
  (run! "UPDATE action_run SET priority = 127, updated = ? WHERE repo_id = ? AND status IN (5, 7) AND prioritize = ? AND priority <> 127" (now) repo-id 1)
  (run! "UPDATE action_run SET priority = 0, updated = ? WHERE repo_id = ? AND status IN (5, 7) AND prioritize = ? AND priority <> 0" (now) repo-id 0))
(def (put-first! run first?) (in-transaction (lambda () (change! "action_run" (id-of run) 'prioritize (if first? 1 0) 'updated (now)) (set-priorities! (hash-ref run 'repo_id)))))

(defstruct cannot (words))                  ; why a run can't be done again
(def (valid-run? run) (and (eqv? (or (hash-ref run 'pre_execution_error_code) 0) 0) (string=? (text (hash-ref run 'pre_execution_error)) "")))
(def (try-again? run repo)
  (unless (valid-run? run) (raise (make-cannot 'invalid))) (when (member (hash-ref run 'workflow_id) (disabled-workflows repo)) (raise (make-cannot 'disabled))))
(def (run-begins-again! run)
  (change! "action_run" (id-of run) 'previous_duration (+ (or (hash-ref run 'previous_duration) 0) (* 1000000000 (seconds-taken run))) 'status 5 'need_approval 0 'started 0 'stopped 0 'priority 0 'prioritize 0 'version (+ 1 (or (hash-ref run 'version) 0)) 'updated (now))
  (say-moved! 'run-new (run-by-id (id-of run)) #f) (set-priorities! (hash-ref run 'repo_id)))
(def (forget-artifacts! run-id) (run! "UPDATE action_artifact SET status = 5, updated_unix = ? WHERE run_id = ? AND status IN (2, 1)" (now) run-id))
(def (job-begins-again! job status)
  (change! "action_run_job" (id-of job) 'attempt (+ 1 (or (hash-ref job 'attempt) 0)) 'started 0 'stopped 0 'task_id 0 'handle (new-uuid) 'status status 'updated (now))
  (when (eqv? status 5) (new-work! (hash-ref job 'owner_id) (hash-ref job 'repo_id)))
  (job-begun! (id-of job)) (status-due! (id-of job)))
;; a stranger's own workflow that nobody let run: beginning again isn't letting it run
(def (never-let? run)
  (and (on? (hash-ref run 'is_fork_pull_request)) (string=? (text (hash-ref run 'workflow_source_commit)) "") (not (string=? (text (hash-ref run 'trigger_event)) "pull_request_target")) (eqv? (or (hash-ref run 'approved_by) 0) 0)
       (let ((pr (row "SELECT * FROM pull_request WHERE id = ?" (hash-ref run 'pull_request_id))) (repo (repo-by-id (hash-ref run 'repo_id))))
         (not (and pr repo (not (eq? (trust pr repo (user-by-id (hash-ref run 'pull_request_poster_id))) 'no)))))))
(def (all-begin-again! run)                 ; => its jobs
  (let (waits? (never-let? run))
    (forget-artifacts! (id-of run)) (run-begins-again! run)
    (for-each (lambda (j) (job-begins-again! j (if (or waits? (pair? (needs-of j))) 7 5))) (jobs-of (id-of run)))
    (when waits? (run! "UPDATE action_run SET need_approval = ?, status = 7 WHERE id = ?" 1 (id-of run)))
    (jobs-of (id-of run))))
(def (run-again! run repo)                  ; => its jobs
  (try-again? run repo)
  (in-transaction                           ; how it stands counts now, not when somebody looked: two at once would start it twice
   (lambda ()
     (set! run (or (run-by-id (id-of run)) (raise (make-cannot 'gone)))) (unless (over? (hash-ref run 'status)) (raise (make-cannot 'running)))
     (all-begin-again! run))))
(def (with-those-after job all)             ; and all that need it, one after the other
  (let loop ((l all) (names [(full-job-name job)]) (out [job]))
    (cond ((null? l) (reverse out)) ((member (full-job-name (car l)) names) (loop (cdr l) names out)) ((ormap (cut member <> names) (full-needs (car l))) (loop (cdr l) (cons (full-job-name (car l)) names) (cons (car l) out))) (else (loop (cdr l) names out)))))
(def (job-again! job run repo)
  (try-again? run repo)
  (in-transaction
   (lambda ()
     (set! run (or (run-by-id (id-of run)) (raise (make-cannot 'gone)))) (set! job (or (job-by-id (id-of job)) (raise (make-cannot 'gone)))) (unless (over? (hash-ref job 'status)) (raise (make-cannot 'job-running)))
     (when (and (on? (hash-ref run 'need_approval)) (not (over? (hash-ref run 'status)))) (raise (make-cannot 'job-running)))
     (if (and (over? (hash-ref run 'status)) (never-let? run)) (all-begin-again! run)
       (let (l (with-those-after job (jobs-of (id-of run))))
         (when (over? (hash-ref run 'status)) (run-begins-again! run))
         (forget-artifacts! (id-of run))
         (for-each (lambda (j) (end-job! j 3) (job-begins-again! j (if (and (pair? (needs-of j)) (not (eqv? (id-of j) (id-of job)))) 7 5))) l)
         (look-at-run! (id-of run)) l)))))

;;; May a stranger's pull request run? pr: its row; who opened it is trusted if they may write Actions here, or somebody said so

(def (from-fork? pr) (or (eqv? (or (hash-ref pr 'flow) 0) 1) (not (eqv? (hash-ref pr 'head_repo_id) (hash-ref pr 'base_repo_id)))))
(def (writes-actions? u repo) (let (owner (user-by-id (hash-ref repo 'owner_id))) (and u (> (id-of u) 0) (>= (unit-mode (access-mode u owner repo) actions-unit) 2) (runs-here? repo))))
(def (trust pr repo u)                      ; => implicitly, explicitly or no
  (cond ((or (not (from-fork? pr)) (writes-actions? u repo)) 'implicitly) ((or (not u) (<= (id-of u) 0) (on? (hash-ref u 'is_restricted))) 'no)
        (else (let (r (row "SELECT * FROM action_user WHERE user_id = ? AND repo_id = ?" (id-of u) (id-of repo)))
                (when (and r (> (now) (+ (or (hash-ref r 'last_access) 0) 86400))) (run! "UPDATE action_user SET last_access = ? WHERE id = ?" (now) (id-of r)))
                (if (and r (on? (hash-ref r 'trusted_with_pull_requests))) 'explicitly 'no)))))
;; => which commit's workflows run, head or base, and whether somebody has to let them
(def (how-trusted pr repo poster doer hook)
  (cond ((or (not (from-fork? pr)) (not (eq? (trust pr repo poster) 'no))) (values 'head #f)) ((eq? (trust pr repo doer) 'no) (values 'head #t)) ((string=? hook "pull_request_sync") (values 'head #f)) (else (values 'base #f))))
(def (waiting-runs pr) (rows "SELECT * FROM action_run WHERE repo_id = ? AND pull_request_id = ? AND need_approval = ? ORDER BY id" (hash-ref pr 'base_repo_id) (id-of pr) 1))
(def (runs-of-poster repo-id poster-id) (rows "SELECT * FROM action_run WHERE repo_id = ? AND pull_request_poster_id = ? AND status IN (0, 5, 6, 7) ORDER BY id" repo-id poster-id))
(def (trust-always! doer-id repo-id poster-id)
  (and (> poster-id 0)                      ; all who were never here share a number: => #f for one of them
       (begin (trust-from-now! doer-id repo-id poster-id) #t)))
(def (trust-from-now! doer-id repo-id poster-id)
  (unless (value "SELECT id FROM action_user WHERE user_id = ? AND repo_id = ?" poster-id repo-id) (in-transaction (lambda () (insert! "action_user" 'user_id poster-id 'repo_id repo-id 'trusted_with_pull_requests 1 'last_access (now)))))
  (for-each (cut approve-run! <> doer-id) (runs-of-poster repo-id poster-id)))
(def (trust-no-more! repo-id poster-id)
  ;; also what was let through before: beginning again asks anew
  (run! "UPDATE action_run SET approved_by = 0 WHERE repo_id = ? AND pull_request_poster_id = ? AND approved_by <> 0" repo-id poster-id)
  (run! "DELETE FROM action_user WHERE user_id = ? AND repo_id = ?" poster-id repo-id) (for-each cancel-run! (runs-of-poster repo-id poster-id)))
;; newest: the number of the last run somebody was shown: what was pushed since waits on. => is there nothing newer
(def (trust-once! doer-id pr newest) (let (l (waiting-runs pr)) (and (andmap (lambda (r) (<= (id-of r) newest)) l) (begin (for-each (cut approve-run! <> doer-id) l) #t))))
(def (turn-away! pr) (for-each cancel-run! (rows "SELECT * FROM action_run WHERE repo_id = ? AND pull_request_id = ? AND status IN (0, 5, 6, 7) ORDER BY id" (hash-ref pr 'base_repo_id) (id-of pr))))

;;; Secrets for a job: none when it runs what is in a fork, whoever's doing started it and whosever the workflow is: somebody who puts a label on a
;;; pull request hasn't read it. Only `pull_request_target`, which has the target's code, gets them. A called workflow gets what its caller hands on

(def (strangers-code? run) (and (on? (hash-ref run 'is_fork_pull_request #f)) ; a new run without a pull request doesn't say yet
                                (not (string=? (text (hash-ref run 'trigger_event)) "pull_request_target")) (string-prefix? "refs/pull/" (text (hash-ref run 'ref)))))
(def (withheld? run) (or (strangers-code? run) (and (on? (hash-ref run 'is_fork_pull_request)) (string=? (text (hash-ref run 'workflow_source_commit)) ""))))
(def (secrets-of run job repo jobs (deep 0))
  (when (> deep 10) (fail-yaml "workflows that call each other in a circle"))
  (let (p (piece-of job))
    (cond ((and p (piece-inner? p))
           (let* ((parent (piece-meta p "workflow_call_parent")) (caller (find (lambda (j) (and (not (eqv? (id-of j) (id-of job))) (let (q (piece-of j)) (and q (string=? (piece-meta q "workflow_call_id") parent))))) jobs)))
             (unless caller (error "a called workflow without the job that called it" (id-of job)))
             (let ((given (secrets-of run caller repo jobs (+ deep 1))) (q (piece-of caller)))
               (if (inherits-secrets? (piece-job q)) given
                   (let-values (((results outputs) (needed caller jobs)))
                     (call-secrets q (around-run run repo results: results outputs: outputs needs: (hash-keys results) inputs: (and (string=? (hash-ref run 'trigger_event) "workflow_dispatch") (inputs-of-run run))) given))))))
          ((withheld? run) (make-hash-table-string))
          (else (secrets-for repo)))))
