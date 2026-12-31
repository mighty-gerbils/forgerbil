;;; action-pages.ss: /<owner>/<name>/actions: the list of runs, one run with its jobs, logs and artifacts, and the buttons there
;;; (routers/web/repo/actions). A SECURITY BOUNDARY: who may look is asked by `repo-page` and here (unit 10); what changes something
;;; asks for the right to write Actions, and switching workflows or deleting runs for an administrator of the repository.
(import "../text/lists" :std/io :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "git" "model" "web" "page" (except-in "repo" status-object) (only-in "markup" markdown->html make-links make-names) (only-in "issue-write" id-of now) (only-in "issues" user-or-ghost issue-link)
        (only-in "issue-forms" define-form! define-open-form! define-long-action! json-answer json-error go-to whole yes?) (only-in "settings-pages" told) (only-in "code-pages" ago workflow-badge) (only-in "pulls" on-pull-page!) (only-in "action-settings" status-words status-object)
        "action-logs" "action-runs" (except-in "action-events" text-at first-line) (only-in "action-tasks" steps-of task-by-id runner-by-id delete-run! alive) (only-in "runner-api" give-artifact) (only-in "storage" with-kept-file)
        (except-in "../actions/yaml-tree" between) (except-in "../actions/jobs" true?))
(export #t)

(def (reads? mode repo) (and (runs-here? repo) (can? mode repo actions-unit 1)))
(def (writes? mode repo) (and (runs-here? repo) (can? mode repo actions-unit 2)))
(def (number s) (number->string s))
(def (words status text) (plain status (string-append text "\n")))

;;; What the templates ask of a run

(def (branch-of ref) (and (string-prefix? "refs/heads/" ref) (substring ref 11 (string-length ref))))
(def (pull-of ref) (let (m (rx-find "^refs/pull/(.*)$" ref)) (and m (cadr m))))
(def (pretty-ref ref) (cond ((pull-of ref) => (lambda (s) (string-append "#" (if (string-suffix? "/head" s) (substring s 0 (- (string-length s) 5)) s)))) (else (short-of ref))))
(def (escaped-path s) (joined (map path-escape (string-split s #\/)) "/"))
(def (ref-link repo ref)
  (let (here (repo-link repo))
    (cond ((pull-of ref) => (lambda (s) (string-append here "/pulls/" (let (i (string-index s #\/)) (if i (substring s 0 i) s)))))
          ((string-prefix? "refs/tags/" ref) (string-append here "/src/tag/" (escaped-path (short-of ref)))) ((object-id? ref) (string-append here "/src/commit/" ref)) (else (string-append here "/src/branch/" (escaped-path (short-of ref)))))))
(def (commit-link repo run) (string-append (repo-link repo) "/commit/" (hash-ref run 'commit_sha)))
(def (short-id s) (substring s 0 (min 10 (string-length s))))
(def (branch-gone? repo ref) (let (b (branch-of ref)) (and b (not (value "SELECT id FROM branch WHERE repo_id = ? AND name = ? AND is_deleted = 0" (id-of repo) b)))))
(def (run-time run) (nanos-text (+ (* 1000000000 (seconds-taken run)) (or (hash-ref run 'previous_duration) 0))))
(def (nanos-text n) (time-text (quotient n 1000000000)))
(def (run-object repo run)
  (let ((ref (text (hash-ref run 'ref))) (by (text (hash-ref run 'trigger_event))) (status (hash-ref run 'status)))
    (new-object 'ActionRun 'ID (id-of run) 'Index (hash-ref run 'index) 'Title (text (hash-ref run 'title)) 'Link (run-link repo run) 'Status (status-object status) 'Prioritize (on? (hash-ref run 'prioritize)) 'WorkflowID (hash-ref run 'workflow_id)
      'IsScheduledRun (string=? by "schedule") 'IsDispatchedRun (string=? by "workflow_dispatch") 'CommitLink (commit-link repo run) 'CommitSHA (hash-ref run 'commit_sha) 'TriggerUser (user-object (doer-of run)) 'IsRefDeleted (branch-gone? repo ref) 'PrettyRef (pretty-ref ref) 'RefLink (ref-link repo ref)
      'Updated (hash-ref run 'updated) 'Duration (run-time run))))

;;; The list

(def (online-labels repo)
  (let (l (rows (string-append "SELECT agent_labels FROM action_runner WHERE (repo_id = ? OR owner_id = ? OR (repo_id = 0 AND owner_id = 0)) AND last_online > ? AND " alive) (id-of repo) (hash-ref repo 'owner_id) (- (now) 60)))
    (append-all (map (lambda (r) (json-list (hash-ref r 'agent_labels))) l))))
(def (workflow-fault path s)               ; above the file itself
  (and (rx-find "^\\.(?:forgejo|gitea|github)/workflows.*\\.ya?ml$" path)
       (with-catch (lambda (e) (if (yaml-error? e) [(tr "actions.runs.invalid_workflow_helper" (yaml-error-words e))] (raise e))) (lambda () (workflow-events (read-workflow s) cron-wrong) #f))))
(file-faults (cons workflow-fault (file-faults)))
(def (what-is-wrong w labels)               ; => words, or "", and the tree if there is one
  (with-catch
   (lambda (e) (if (yaml-error? e) (values (tr-text "actions.runs.invalid_workflow_helper" (yaml-error-words e)) #f) (raise e)))
   (lambda ()
     (let* ((tree (tree-of w)) (events (workflow-events tree cron-wrong)) (n (node-at tree "jobs")) (jobs (if (and n (eq? (node-kind n) 'map)) (map cdr (node-value n)) [])))
       (values (cond ((null? jobs) (tr-text "actions.runs.no_job")) ((andmap (lambda (j) (pair? (job-needs j))) jobs) (tr-text "actions.runs.no_job_without_needs"))
                     ((find (lambda (l) (not (or (string-contains l "${{") (member l labels)))) (append-all (map job-labels jobs))) => (lambda (l) (tr-text "actions.runs.no_matching_online_runner.helper" l))) (else ""))
               tree)))))
(def (dispatch-object p)
  (let* ((n (cdr p)) (of (cut input-field n <>)) (options (and (eq? (node-kind n) 'map) (node-at n "options"))))
    (new-object 'WorkflowDispatchInput 'Description (of "description") 'Required (string=? (of "required") "true") 'Default (of "default") 'Type (let (t (of "type")) (if (string=? t "") "string" t)) 'Options (if (and options (eq? (node-kind options) 'seq)) (map node-text (node-value options)) []))))
(def (dispatched? tree) (and tree (ormap (lambda (e) (string=? (event-name e) "workflow_dispatch")) (workflow-events tree cron-wrong))))
(def (most-inputs) (let (n (string->number (setting "actions.LIMIT_DISPATCH_INPUTS" "100"))) (if (and (exact-integer? n) (>= n 0)) n 100)))
(def (dispatch! rq tree)
  (let* ((l (list-sort (lambda (a b) (string<? (car a) (car b))) (inputs-wanted tree))) (most (most-inputs)) (inputs (make-hash-table)) (n (length l)))
    (for-each (lambda (p) (hash-put! inputs (string->symbol (car p)) (dispatch-object p))) l)
    (put! rq 'Repo (let (d (rq-data rq)) (new-object 'RepositoryContext 'BranchName (hash-ref d 'BranchName) 'CommitID "" 'RepoLink (hash-ref d 'RepoLink) 'Repository (hash-ref d 'Repository))) 'CurWorkflowDispatch (new-object 'WorkflowDispatch 'Inputs inputs) 'CurWorkflowDispatchInputKeys (map car (if (> n most) (take l most) l)) 'WarnDispatchInputsLimit (> n most) 'DispatchInputsLimit most)))
(def (positive s) (max 0 (whole s)))
(def (statuses) (list-sort (lambda (a b) (string-ci<? (cdr a) (cdr b))) (map (lambda (n) (cons n (status-words n))) '(7 3 2 6 4 1 5))))
(def (string-ci<? a b) (string<? (string-downcase a) (string-downcase b)))
(def (list-page rq repo o mode directory home)
  (let* ((u (rq-user rq)) (name (query rq "workflow")) (actor (whole (query rq "actor"))) (status (whole (query rq "status"))) (at (max 1 (positive (query rq "page")))) (size (let (n (positive (query rq "limit"))) (if (zero? n) 30 (min n 50))))
         (labels (online-labels repo)) (off (disabled-workflows repo)) (id (id-of repo))
         (workflows (map (lambda (w)
                           (let-values (((wrong tree) (what-is-wrong w labels)))
                             (when (and (string=? (workflow-name w) name) (writes? mode repo) (dispatched? tree)) (dispatch! rq tree))
                             (new-object 'Workflow 'Entry (new-object 'TreeEntry 'Name (workflow-name w)) 'ErrMsg wrong)))
                         (if home (workflows-at repo home) [])))
         (where (string-append "repo_id = ?" (if (string=? name "") "" " AND workflow_id = ?") (if (> actor 0) " AND trigger_user_id = ?" "") (if (< 0 status 8) " AND status = ?" "")))
         (given (append [id] (if (string=? name "") [] [name]) (if (> actor 0) [actor] []) (if (< 0 status 8) [status] [])))
         (total (apply value (string-append "SELECT count(*) FROM action_run WHERE " where) given)) (l (apply rows (string-append "SELECT * FROM action_run WHERE " where " ORDER BY id DESC LIMIT ? OFFSET ?") (append given [size (* size (- at 1))])))
         (people (rows (string-append "SELECT * FROM user WHERE id IN (SELECT trigger_user_id FROM action_run WHERE repo_id = ?) ORDER BY " (if (setting-on? "ui.DEFAULT_SHOW_FULL_NAME" #f) "full_name, name" "name")) id))
         (mine (filter (lambda (p) (and u (eqv? (id-of p) (id-of u)))) people)))
    (put! rq 'Title (tr-text "actions.actions") 'PageIsActions #t 'CurWorkflow name 'workflows workflows 'RepoLink (repo-link repo) 'ActionsConfig (new-object 'ActionsConfig 'IsWorkflowDisabled (lambda (n) (and (member n off) #t)))
      'CurActor actor 'CurStatus status 'IsFiltered (or (> actor 0) (> status 0)) 'Runs (map (cut run-object repo <>) l) 'Actors (map user-object (append mine (filter (lambda (p) (not (memq p mine))) people)))
      'StatusInfoList (map (lambda (p) (new-object 'StatusInfo 'Status (car p) 'DisplayedStatus (cdr p))) (statuses)) 'Page (pagination total size at 5 (string-append "workflow=" (query-escape name) "&actor=" (number actor) "&status=" (number status))) 'HasWorkflowsOrRuns (or (pair? workflows) (pair? l)))
    (when (and (not (string=? name "")) (at-least? mode 3)) (put! rq 'AllowDisableOrEnableWorkflow #t 'CurWorkflowDisabled (and (member name off) #t)))
    (page rq 200 (if (yes? (query rq "list_inner")) "repo/actions/list_inner" "repo/actions/list"))))

;;; One run

(def (go-307 to) (make-answer 307 (list (cons "Location" to) '("Cache-Control" . "max-age=0, private, must-revalidate")) (u8vector)))
(def (job-link repo run job) (string-append (run-link repo run) "/jobs/" (number (place-of-job job)) "/attempt/" (number (max 1 (or (hash-ref job 'attempt) 0)))))
(def (full-link link) (string-append (app-url) (substring link 1 (string-length link))))
;; use: (lambda (run job jobs) …)
(def (with-run repo n use) (let (run (and (rx-find "^[0-9]{1,15}$" n) (run-by-index repo (string->number n)))) (if run (use run) (words 404 "run with index does not exist"))))
(def (with-job repo n m use) (with-run repo n (lambda (run) (let* ((jobs (jobs-of (id-of run))) (i (whole m))) (if (null? jobs) (words 404 "Not Found") (use run (if (< -1 i (length jobs)) (list-ref jobs i) (car jobs)) jobs))))))
(def (task-of-attempt job n) (row "SELECT * FROM action_task WHERE job_id = ? AND attempt = ?" (id-of job) n))

(def (description repo run)
  (let ((by (text (hash-ref run 'trigger_event))) (link (commit-link repo run)) (id (short-id (hash-ref run 'commit_sha))) (u (doer-of run)))
    (if (string=? by "schedule") (tr-text "actions.runs.scheduled_description" link id)
        (tr-text (if (string=? by "workflow_dispatch") "actions.runs.workflow_dispatch_description" "actions.runs.on_push_description") link id (user-link u) (html-text (display-name u))))))
(def (user-link u) (string-append "/" (path-escape (hash-ref u 'name))))
(def error-keys '#(#f "event_detection_error" "job_parsing_error" "persistent_incomplete_matrix" "incomplete_matrix_missing_job" "incomplete_matrix_missing_output" "incomplete_matrix_unknown_cause" "incomplete_runson_missing_job" "incomplete_runson_missing_output" "incomplete_runson_missing_matrix_dimension" "incomplete_runson_unknown_cause"
                   "incomplete_with_missing_job" "incomplete_with_missing_output" "incomplete_with_missing_matrix_dimension" "incomplete_with_unknown_cause" "unknown_job_in_needs"))
(def (error-of run)
  (let ((old (text (hash-ref run 'pre_execution_error))) (code (or (hash-ref run 'pre_execution_error_code) 0)) (details (map detail-text (json-list (hash-ref run 'pre_execution_error_details)))))
    (cond ((not (string=? old "")) (html-text old)) ((eqv? code 0) "") ((and (< code (vector-length error-keys)) (vector-ref error-keys code)) => (lambda (k) (safe-text (apply tr (string-append "actions.workflow." k) details)))) (else (html-text (string-append "unsupported error: code=" (number code)))))))
(def (detail-text v) (if (list? v) (string-append "[" (joined (map go-text v) " ") "]") (go-text v)))
;; the secrets that the workflow asks for and this run doesn't get, as the workflow names them: whether there are such isn't told
(def asked-for (make-hash-table-string))    ; run and version => names: the page asks again every second
(def (secrets-kept-back run jobs)
  (if (not (withheld? run)) []
      (let (key (string-append (number->string (id-of run)) ":" (number->string (or (hash-ref run 'version) 0)) ":" (number->string (length jobs))))
        (or (hash-get asked-for key)
            (let (names (unique* (append-all (map (lambda (j) (let (b (hash-ref j 'workflow_payload)) (if (u8vector? b) (secrets-named (utf8->string b)) []))) jobs))))
              (when (> (hash-length asked-for) 1000) (set! asked-for (make-hash-table-string))) (hash-put! asked-for key names) names)))))
(def (warnings-of run jobs)
  (let ((codes (json-list (hash-ref run 'pre_execution_warning_codes))) (details (json-list (hash-ref run 'pre_execution_warning_details))) (kept-back (secrets-kept-back run jobs)))
    (def said (if (null? kept-back) [] [(html-text (string-append "Secrets were withheld from this run: " (joined kept-back ", ") ". It runs what is in a pull request from a fork; only workflows for pull_request_target, which run what is in the target branch, get secrets then."))]))
    (if (null? codes) (if (null? said) (void) said)
        (let loop ((c codes) (d details)) (if (null? c) said (cons (if (eqv? (car c) 1) (safe-text (apply tr "actions.workflow.permissions_warning" (map detail-text (if (and (pair? d) (list? (car d))) (car d) ["" ""])))) (html-text (string-append "unsupported warning: code=" (go-text (car c))))) (loop (cdr c) (if (pair? d) (cdr d) []))))))))
(def (outcome jobs)
  (let (l (map (cut hash-ref <> 'status) jobs)) (cond ((null? l) 0) ((andmap (cut eqv? <> 4) l) 4) ((andmap (cut memv <> '(1 4)) l) 1) ((memv 3 l) 3) ((memv 2 l) 2) (else 0))))
(def (time-running since)
  (if (or (not since) (zero? since)) "-"
      (string-append "<relative-time datetime=\"" (rfc3339 (make-moment since "+0000")) "\" format=\"duration\" prefix=\"\" data-tooltip-content data-tooltip-interactive=\"true\">" (time-text (- (now) since)) "</relative-time>")))
(def (told-of repo run job status task admin?)
  (let ((say (lambda (key . args) [(safe-text (apply tr (string-append "actions.status.info." key) args))])) (ended (lambda () (ago (hash-ref task 'stopped)))) (took (lambda () (time-text (seconds-taken task)))) (just [(status-words status)]))
    (append
     (case status
       ((7) (say "blocked" (html (time-running (hash-ref job 'updated)))))
       ((3) (if task (say "cancelled" (ended) (took)) just)) ((2) (if task (say "failure" (ended) (took)) just)) ((1) (if task (say "success" (ended) (took)) just)) ((6) (if task (say "running" (html (time-running (hash-ref task 'started)))) just))
       ((5) (let (l (labels-wanted job)) [(safe-text (tr-plural (length l) "actions.status.info.waiting" (html (time-running (hash-ref job 'updated))) (joined l ", ")))])) (else just))
     (if (on? (hash-ref run 'need_approval)) [(tr-text "actions.need_approval_desc")] [])
     (let* ((id (and task (hash-ref task 'runner_id))) (r (and id (> id 0) (runner-by-id id))))
       (cond ((not r) []) (admin? (say "assigned_runner_link" (string-append (repo-link repo) "/settings/actions/runners/" (number id)) (hash-ref r 'name) (hash-ref r 'uuid))) (else (say "assigned_runner_no_link" (hash-ref r 'name) (hash-ref r 'uuid))))))))
(def (attempts repo run job admin?)
  (let ((l (rows "SELECT id, attempt, runner_id, status, started, stopped, updated FROM action_task WHERE job_id = ? ORDER BY attempt DESC" (id-of job))) (now-at (or (hash-ref job 'attempt) 0)))
    (append
     (if (or (null? l) (not (eqv? (hash-ref (car l) 'attempt) now-at))) [(vector "number" now-at "time_since_started_html" (tr-text "actions.jobs.not_started") "status" (status-name (hash-ref job 'status)) "status_diagnostics" (told-of repo run job (hash-ref job 'status) #f admin?))] [])
     (map (lambda (t) (vector "number" (hash-ref t 'attempt) "time_since_started_html" (safe-text (ago (hash-ref t 'started))) "status" (status-name (hash-ref t 'status)) "status_diagnostics" (told-of repo run job (hash-ref t 'status) t admin?))) l))))

;; the steps with "Set up job" in front and "Complete job" after them (modules/actions/task_state.go)
(def (step name status started stopped index count) (hash (name name) (status status) (started started) (stopped stopped) (log_index index) (log_length count)))
(def (all-steps task)
  (let* ((l (steps-of task)) (of (cut hash-ref task <>)) (status (of 'status)) (length* (or (of 'log_length) 0)) (first "Set up job") (last* "Complete job") (ran? (lambda (s) (memv (hash-ref s 'status) '(1 2)))))
    (if (null? l)
        [(step first (if (over? status) status 6) (of 'started) (of 'stopped) 0 length*) (step last* (if (over? status) (case status ((1) 1) ((4) 4) (else 3)) 5) (of 'stopped) (of 'stopped) length* 0)]
        (let* ((begun (find (lambda (s) (or (ran? s) (eqv? (hash-ref s 'status) 6))) l)) (back (reverse l)) (ran (find ran? back)) (done (find (lambda (s) (over? (hash-ref s 'status))) back))
               (before (if begun (step first 1 (of 'started) (hash-ref begun 'started) 0 (or (hash-ref begun 'log_index) 0)) (step first status (of 'started) (of 'stopped) 0 length*)))
               (index (+ (hash-ref before 'log_length) (sum-of (map (lambda (s) (or (hash-ref s 'log_length) 0)) l)))) (ran (or ran before)) (begun-after? (or (eqv? (hash-ref ran 'status) 2) (and done (eq? done (car back)))))
               (after (if begun-after? (step last* 6 (hash-ref ran 'stopped) 0 index (- length* index)) (step last* 5 0 0 0 0))))
          (when (over? status) (hash-put! after 'status status) (hash-put! after 'stopped (of 'stopped)))
          (append [before] l [after])))))

(def (summaries rq repo task)
  (let (links (make-links (repo-link repo) (repo-link repo) (repo-link repo) #f))
    (filter-map (lambda (r) (markdown->html (text (hash-ref r 'content)) links)) (rows "SELECT s.content AS content FROM action_task_step_summary s JOIN action_task_step t ON t.id = s.step_id WHERE s.task_id = ? ORDER BY t.\"index\"" (id-of task)))))
(def (filter-map f l) (let loop ((l l) (out [])) (if (null? l) (reverse out) (let (v (f (car l))) (loop (cdr l) (if v (cons v out) out))))))

(def (line-of bytes n)                      ; "2026-01-01T00:00:00.0000000Z what"
  (let* ((s (text-of bytes)) (i (string-index s #\space)) (at (or (and i (moment-of (substring s 0 i))) 0))) (vector "index" n "message" (if i (substring s (+ i 1) (string-length s)) s) "timestamp" at)))
(def (moment-of s)
  (let (m (rx-find "^([0-9]{4}-[0-9]{2}-[0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})(\\.[0-9]{1,9})?Z$" s))
    (and m (let ((n (lambda (i) (string->number (list-ref m i))))) (let (whole (+ (day-seconds (cadr m)) (* 3600 (n 2)) (* 60 (n 3)) (n 4))) (if (list-ref m 5) (short-number (+ whole (/ (string->number (substring (list-ref m 5) 1 (string-length (list-ref m 5)))) (expt 10 (- (string-length (list-ref m 5)) 1))))) whole))))))
(def (short-number q) (if (integer? q) q (exact->inexact q)))
(def (lines-in bytes) (let loop ((i 0) (from 0) (out [])) (cond ((= i (u8vector-length bytes)) (reverse (if (< from i) (cons (subu8vector bytes from i) out) out))) ((eqv? (u8vector-ref bytes i) 10) (loop (+ i 1) (+ i 1) (cons (subu8vector bytes from i) out))) (else (loop (+ i 1) from out)))))
(def most-lines 20000)                      ; in one answer; the page asks for the rest when it has these
(def (log-of task steps cursor)             ; cursor: a table out of the request
  (let* ((of (lambda (k) (let (v (hash-get cursor k)) (if (exact-integer? v) v 0)))) (n (of "step")) (from (of "cursor")))
    (and (eq? (hash-get cursor "expanded") #t) (< -1 n (length steps))
         (let* ((s (list-ref steps n)) (say (lambda (cursor lines) (vector "step" n "cursor" cursor "lines" lines "started" (or (hash-ref s 'started) 0)))))
           (if (on? (hash-ref task 'log_expired))
               (and (eqv? from 0) (say 1 [(vector "index" 1 "message" (tr-text "actions.runs.expire_log_message") "timestamp" (hash-ref task 'updated))]))
               (let* ((places (list->vector (indexes-of task))) (count (or (hash-ref s 'log_length) 0)) (at (+ (or (hash-ref s 'log_index) 0) from)))
                 (if (not (and (>= from 0) (< from count) (< at (vector-length places)))) (say from [])
                     (let* ((stop (min (+ at (min most-lines (- count from))) (vector-length places))) (end (if (< stop (vector-length places)) (vector-ref places stop) (hash-ref task 'log_size))) (b (or (log-slice task (vector-ref places at) end) (u8vector)))
                            (l (lines-in b)) (l (let loop ((l l) (i 1)) (if (null? l) [] (cons (line-of (car l) (+ from i)) (loop (cdr l) (+ i 1)))))))
                       (say (+ from (length l)) l)))))))))

(def (view rq repo mode run job jobs attempt cursors)
  (let* ((writes (writes? mode repo)) (admin? (at-least? mode 3)) (status (hash-ref run 'status)) (over (over? status)) (valid (valid-run? run)) (ref (text (hash-ref run 'ref))) (u (doer-of run)) (title (text (hash-ref run 'title))) (task (task-of-attempt job attempt)) (steps (if task (all-steps task) [])))
    (vector
     "state"
     (vector
      "run"
      (vector "link" (run-link repo run) "title" title "titleHTML" (safe-text ((hash-ref helper-functions "RenderCommitMessage") (void) title (go-map 'names (reference-names repo (rq-user rq) (repo-path repo))))) "status" (status-name status) "estimatedOutcome" (status-name (outcome jobs)) "description" (description repo run)
              "canCancel" (and (not over) writes) "canApprove" (and (on? (hash-ref run 'need_approval)) writes) "canRerun" (and valid over writes) "canDeleteArtifact" (and over writes) "canDelete" (and over admin?) "done" over
              "jobs" (map (lambda (j) (vector "id" (id-of j) "name" (text (hash-ref j 'name)) "status" (status-name (hash-ref j 'status)) "canRerun" (and valid (over? (hash-ref j 'status)) writes) "duration" (time-text (seconds-taken j)))) jobs)
              "commit" (vector "localeWorkflow" (tr-text "actions.runs.workflow") "localeAllRuns" (tr-text "actions.runs.all_runs_link") "shortSHA" (short-id (hash-ref run 'commit_sha)) "link" (commit-link repo run) "pusher" (vector "displayName" (display-name u) "link" (user-link u))
                               "branch" (vector "name" (pretty-ref ref) "link" (ref-link repo ref) "isDeleted" (branch-gone? repo ref)))
              "preExecutionError" (error-of run) "preExecutionWarnings" (warnings-of run jobs))
      "currentJob"
      (vector "title" (text (hash-ref job 'name)) "steps" (map (lambda (s) (vector "summary" (text (hash-ref s 'name)) "duration" (time-text (seconds-taken s)) "status" (status-name (hash-ref s 'status)))) steps) "allAttempts" (attempts repo run job admin?) "summaries" (if task (summaries rq repo task) [])))
     "logs" (vector "stepsLog" (if task (filter-map (cut log-of task steps <>) cursors) [])))))
(def (artifacts-of run)
  (vector "artifacts" (map (lambda (r) (vector "name" (hash-ref r 'artifact_name) "size" (hash-ref r 'size) "status" (if (eqv? (hash-ref r 'most) 4) "expired" "completed")))
                           (rows "SELECT artifact_name, sum(file_size) AS size, max(status) AS most FROM action_artifact WHERE run_id = ? AND status IN (2, 4) GROUP BY artifact_name ORDER BY artifact_name" (id-of run)))))
(def (run-page rq repo mode run job jobs m attempt)
  (let* ((name (hash-ref run 'workflow_id)) (here (string-append (repo-link repo) "/actions")) (from (source-of run)) (folder (text (hash-ref run 'workflow_directory))))
    (put! rq 'PageIsActions #t 'RunIndex (hash-ref run 'index) 'RunID (id-of run) 'JobIndex (whole m) 'ActionsURL here 'AttemptNumber attempt 'WorkflowName name 'WorkflowURL (string-append here "?workflow=" name)
      'WorkflowSourceURL (string-append (repo-link repo) "/src/commit/" from "/" (if (string=? folder "") name (string-append folder "/" name))) 'InitialData (string-append (go-json (view rq repo mode run job jobs attempt [])) "\n") 'InitialArtifactsData (string-append (go-json (artifacts-of run)) "\n"))
    (page rq 200 "repo/actions/view")))

(def (named-file name) (string-append "attachment" (let (s (named-inline name)) (substring s 6 (string-length s)))))
(def (logs-file rq run job attempt)
  (let (task (task-of-attempt job attempt))
    (cond ((eqv? (or (hash-ref job 'task_id) 0) 0) (words 404 "job is not started")) ((not task) (words 404 "there is no such attempt")) ((on? (hash-ref task 'log_expired)) (words 404 "logs have been cleaned up")) ((not (has-log? task)) (words 404 "there are no logs"))
          (else
           (let* ((size (or (hash-ref task 'log_size) 0)) (name (hash-ref run 'workflow_id)) (i (string-index name #\.)) (name (if (and i (> i 0)) (substring name 0 i) name)) (headers (list '("Content-Type" . "text/plain; charset=utf-8") '("X-Content-Type-Options" . "nosniff") (cons "Content-Disposition" (named-file (string-append name "-" (text (hash-ref job 'name)) "-" (number (id-of task)) ".log"))))))
             (make-answer 200 headers
               (lambda (req res) (stream! rq res headers (lambda (take) (let loop ((at 0)) (when (< at size) (let (b (log-slice task at (min size (+ at 131072)))) (when (or (not b) (zero? (u8vector-length b))) (error "a log is missing" (id-of task))) (take b (u8vector-length b)) (loop (+ at (u8vector-length b)))))))))))))))

;;; Artifacts: one .zip as the runner sent it, or files put into one here

(def (one-zip? a) (and (equal? (hash-ref a 'content_encoding) "application/zip") (string=? (hash-ref a 'artifact_path) (string-append (hash-ref a 'artifact_name) ".zip"))))
(def (artifacts-named run what)
  (let (l (rows "SELECT * FROM action_artifact WHERE run_id = ? AND artifact_name = ? ORDER BY id" (id-of run) what)) (if (pair? l) l (let (n (whole what)) (if (> n 0) (rows "SELECT * FROM action_artifact WHERE run_id = ? AND id = ?" (id-of run) n) [])))))
(def (give-artifacts rq l)
  (let (name (string-append (hash-ref (car l) 'artifact_name) ".zip"))
    (if (and (null? (cdr l)) (one-zip? (car l))) (give-artifact rq (car l) (list (cons "Content-Disposition" (named-file name))))
        (let (headers (list '("Content-Type" . "application/zip") '("X-Content-Type-Options" . "nosniff") (cons "Content-Disposition" (named-file name))))
          (make-answer 200 headers (lambda (req res) (stream! rq res headers (lambda (take) (write-zip (map (lambda (a) (cons (hash-ref a 'artifact_path) (reader-of a))) l) take)))))))))
(def (reader-of a)                          ; => (lambda (use) …): use gets the port
  (lambda (use)
    (with-kept-file "actions_artifacts" (hash-ref a 'storage_path) (lambda (path) (if (equal? (hash-ref a 'content_encoding) "gzip") (let (p (open-process [path: "gzip" arguments: ["-dc" path] stdin-redirection: #f])) (unwind-protect (use p) (close-port p))) (call-with-input-file path use))))))
(def crcs (list->vector (map (lambda (n) (let loop ((c n) (k 8)) (if (zero? k) c (loop (if (odd? c) (bitwise-xor #xEDB88320 (arithmetic-shift c -1)) (arithmetic-shift c -1)) (- k 1))))) (iota 256))))
(def (crc-on c bytes n) (let loop ((i 0) (c c)) (if (= i n) c (loop (+ i 1) (bitwise-xor (vector-ref crcs (bitwise-and (bitwise-xor c (u8vector-ref bytes i)) 255)) (arithmetic-shift c -8))))))
(def (little n count) (let ((b (make-u8vector count 0))) (let loop ((i 0) (n n)) (if (= i count) b (begin (u8vector-set! b i (bitwise-and n 255)) (loop (+ i 1) (arithmetic-shift n -8)))))))
(def most-in-zip 4294967295)                ; more would need zip64
(def (write-zip files take)                 ; files: (name . reader) …, stored as they are, sums after each
  (let ((at 0) (names []) (buffer (make-u8vector 65536)))
    (def (put . l) (for-each (lambda (b) (take b (u8vector-length b)) (set! at (+ at (u8vector-length b)))) l))
    (for-each
     (lambda (f)
       (let ((name (string->utf8 (car f))) (start at) (crc #xFFFFFFFF) (size 0))
         (put (little #x04034b50 4) (little 20 2) (little #x0808 2) (little 0 2) (little 0 4) (little 0 4) (little 0 4) (little 0 4) (little (u8vector-length name) 2) (little 0 2) name)
         ((cdr f) (lambda (port) (let loop () (let (n (read-subu8vector buffer 0 65536 port)) (when (> n 0) (set! crc (crc-on crc buffer n)) (set! size (+ size n)) (when (> (+ at n) most-in-zip) (error "too big for a .zip")) (take buffer n) (set! at (+ at n)) (loop))))))
         (let (sums [(little (bitwise-xor crc #xFFFFFFFF) 4) (little size 4) (little size 4)]) (apply put (little #x08074b50 4) sums) (set! names (cons [name start sums] names)))))
     files)
    (let ((from at) (names (reverse names)))
      (for-each (lambda (n) (apply put (append [(little #x02014b50 4) (little 20 2) (little 20 2) (little #x0808 2) (little 0 2) (little 0 4)] (caddr n) [(little (u8vector-length (car n)) 2) (little 0 2) (little 0 2) (little 0 2) (little 0 2) (little 0 4) (little (cadr n) 4) (car n)]))) names)
      (let (size (- at from)) (put (little #x06054b50 4) (little 0 4) (little (length names) 2) (little (length names) 2) (little size 4) (little from 4) (little 0 2))))))

;;; Addresses

(define-repo-page! "actions"
  (lambda (rq repo o mode directory refs home rest)
    (if (not (reads? mode repo)) (not-found rq)
        (match rest
          ([] (list-page rq repo o mode directory home))
          (["runs" "latest"] (let (run (row "SELECT * FROM action_run WHERE repo_id = ? ORDER BY id DESC LIMIT 1" (id-of repo))) (if run (go-307 (full-link (run-link repo run))) (not-found rq))))
          (["runs" n] (with-job repo n "0" (lambda (run job jobs) (go-307 (full-link (job-link repo run job))))))
          (["runs" n "jobs" m] (with-job repo n m (lambda (run job jobs) (go-307 (full-link (job-link repo run job))))))
          (["runs" n "jobs" m "attempt" a] (with-job repo n m (lambda (run job jobs) (run-page rq repo mode run job jobs m (whole a)))))
          (["runs" n "jobs" m "attempt" a "logs"] (with-job repo n m (lambda (run job jobs) (logs-file rq run job (whole a)))))
          (["runs" n "artifacts"] (with-run repo n (lambda (run) (json-answer 200 (artifacts-of run)))))
          (["runs" id "artifacts" what]      ; its number in the database here, not the repository's
           (let* ((run (let (n (whole id)) (and (> n 0) (run-by-id n)))) (run (and run (eqv? (hash-ref run 'repo_id) (id-of repo)) run)) (l (if run (artifacts-named run what) [])))
             (cond ((not run) (words 404 "no such run")) ((null? l) (words 404 "artifact name not found")) ((andmap (lambda (a) (eqv? (hash-ref a 'status) 2)) l) (give-artifacts rq l)) (else (words 404 "artifact not found")))))
          (["workflows" file "badge.svg"] (workflow-badge rq repo file))
          (["workflows" file "runs" "latest"]
           (let* ((event (query rq "event")) (branch (query rq "branch")) (branch (if (string=? branch "") (text (hash-ref repo 'default_branch)) branch))
                  (run (apply row (string-append "SELECT * FROM action_run WHERE repo_id = ? AND workflow_id = ? AND ref = ?" (if (string=? event "") "" " AND event = ?") " ORDER BY id DESC LIMIT 1") (append [(id-of repo) file (string-append "refs/heads/" branch)] (if (string=? event "") [] [event])))))
             (if run (go-307 (full-link (run-link repo run))) (not-found rq))))
          (else (not-found rq))))))

;;; A stranger's pull request: whether its workflows wait for somebody, and who may let them

(def (may-trust? mode u repo) (and u (or (at-least? mode 3) (on? (hash-ref u 'is_admin)) (writes? mode repo))))
;; "once" counts for what somebody saw: Forgejo's form doesn't say what that was, so it is remembered here
(def shown (make-hash-table-string))        ; somebody and a pull request => the number of the last run that waited when they saw its page
(def (shown-key u pr) (string-append (number->string (id-of u)) ":" (number->string (id-of pr))))
(def (remember-shown! u pr) (let (l (waiting-runs pr)) (when (pair? l) (when (> (hash-length shown) 10000) (set! shown (make-hash-table-string))) (hash-put! shown (shown-key u pr) (greatest-of (map id-of l))))))
(on-pull-page!
 (lambda (rq repo mode pr)
   (when (reads? mode repo)
     (when (may-trust? mode (rq-user rq) repo) (remember-shown! (rq-user rq) pr))
     (let (how (trust pr repo (user-by-id (value "SELECT poster_id FROM issue WHERE id = ?" (hash-ref pr 'issue_id)))))
       (put! rq 'PullRequestPosterIsNotTrustedWithActions (eq? how 'no) 'PullRequestPosterIsExplicitlyTrustedWithActions (eq? how 'explicitly) 'PullRequestPosterIsImplicitlyTrustedWithActions (eq? how 'implicitly) 'SomePullRequestRunsNeedApproval (pair? (waiting-runs pr)) 'UserCanDelegateTrustWithPullRequest (may-trust? mode (rq-user rq) repo))))))
(define-long-action! "action-user-trust"
  (lambda (rq u repo o mode directory i form rest)
    (let ((pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (poster (hash-ref i 'poster_id)))
      (def (done) (redirect (string-append (issue-link repo (hash-ref i 'index) #t) "#pull-request-trust-panel")))
      (if (not (and pr (reads? mode repo) (may-trust? mode u repo))) (not-found rq)
          (match (form-value form "trust")
            ("always" (unless (trust-always! (id-of u) (id-of repo) poster) (flash! rq "error" "Who has no account here can't be trusted for good: allow each run by itself.")) (done)) ("once" (unless (trust-once! (id-of u) pr (hash-ref shown (shown-key u pr) 0)) (flash! rq "error" "Nothing was started: more was pushed since you saw this page. Look at what is there now, then decide.")) (done)) ("deny" (turn-away! pr) (done)) ("revoke" (trust-no-more! (id-of repo) poster) (done))
            (else (words 400 "Trust how?")))))))

(def (empty-answer) (json-answer 200 (make-hash-table)))
(def (why-not e) (case (cannot-words e) ((disabled) (json-error "actions.workflow.disabled")) ((job-running) (json-error "actions.workflow.job_rerun_impossible")) (else (json-error "actions.workflow.rerun_impossible"))))
(def (cursors-in form) (let (p (assoc "logCursors" form)) (if (and p (list? (cdr p))) (once-each (filter hash-table? (cdr p))) [])))
(def (once-each l) (let (seen (make-hash-table)) (filter (lambda (c) (let (n (hash-get c "step")) (and (exact-integer? n) (not (hash-get seen n)) (begin (hash-put! seen n #t) #t)))) l))) ; a step named a thousand times is read once
(def (looks? rest) (match rest (["runs" n] #t) (["runs" n "jobs" m] #t) (["runs" n "jobs" m "attempt" a] #t) (else #f))) ; the pages ask again for how it goes, whoever looks
(define-open-form! "actions" looks?)
(define-form! "actions"
  (lambda (rq u repo o mode directory rest form)
    (let* ((given (lambda (name) (let (s (form-value form name)) (if (string=? s "") (query rq name) s)))) (here (string-append (repo-link repo) "/actions")) (delete? (equal? (rq-method rq) "DELETE")) (writes (writes? mode repo)) (admin? (at-least? mode 3))
           (look (lambda (n m a) (with-job repo n m (lambda (run job jobs) (json-answer 200 (view rq repo mode run job jobs a (cursors-in form)))))))
           (back (lambda (name) (string-append here "?workflow=" (query-escape name) "&actor=" (query-escape (given "actor")) "&status=" (query-escape (given "status")))))
           (again (lambda (run thunk) (with-catch (lambda (e) (if (cannot? e) (why-not e) (raise e))) (lambda () (let (jobs (thunk)) (if (null? jobs) (words 500 "no jobs were rerun") (go-to (full-link (job-link repo run (job-by-id (id-of (car jobs))))))))))))
           (switch (lambda (on?) (let (name (given "workflow")) (cond ((not admin?) (not-found rq)) ((string=? name "") (words 400 "Which workflow?")) (else (in-transaction (lambda () (switch-workflow! repo name on?))) (flash! rq "success" (tr (if on? "actions.workflow.enable_success" "actions.workflow.disable_success") name)) (go-to (back name)))))))
           (first (lambda (n first?) (with-run repo n (lambda (run) (put-first! run first?) (told rq (string-append here "?actor=" (number (whole (given "actor"))) "&page=" (number (whole (given "page"))) "&status=" (number (whole (given "status"))) "&workflow=" (query-escape (given "workflow"))) "success" (tr (if first? "actions.runs.prioritization_success" "actions.runs.deprioritization_success") (hash-ref run 'index))))))))
      (cond
       ((not (reads? mode repo)) (not-found rq))
       (delete? (match rest (["runs" n "artifacts" name] (if writes (with-run repo n (lambda (run) (run! "UPDATE action_artifact SET status = 5, updated_unix = ? WHERE run_id = ? AND artifact_name = ? AND status = 2" (now) (id-of run) name) (empty-answer))) (not-found rq))) (else (not-found rq))))
       (else
        (match rest
          (["runs" n] (look n "0" 0)) (["runs" n "jobs" m] (look n m 0)) (["runs" n "jobs" m "attempt" a] (look n m (whole a)))
          (["enable"] (switch #t)) (["disable"] (switch #f))
          ((? (lambda _ (not writes))) (not-found rq))
          (["manual"]
           (let ((name (given "workflow")) (ref (given "ref")))
             (cond ((or (string=? name "") (string=? ref "")) (words 400 "Which workflow, and of which branch?"))
                   (else
                    (with-catch
                     (lambda (e) (if (not-started? e) (if (memq (not-started-kind e) '(invalid input)) (told rq (back name) "error" (if (eq? (not-started-kind e) 'input) (tr "actions.workflow.dispatch.input_required" (not-started-words e)) (html-text (not-started-words e)))) (words 404 (not-started-words e))) (raise e)))
                     (lambda () (start-by-hand! u repo ref name (lambda (key) (form-value form (string-append "inputs[" key "]")))) (told rq (back name) "info" (tr "actions.workflow.dispatch.success"))))))))
          (["runs" n "cancel"] (with-run repo n (lambda (run) (cancel-run! run) (empty-answer))))
          (["runs" n "delete"]
           (if (not admin?) (not-found rq)
               (let (run (and (rx-find "^[0-9]{1,15}$" n) (run-by-index repo (string->number n))))
                 (cond ((not run) (json-answer 200 (go-map 'ok #t))) ((not (over? (hash-ref run 'status))) (json-answer 500 (go-map 'message (tr-text "actions.runs.delete.error_could_not_delete_run")))) (else (delete-run! run) (json-answer 200 (go-map 'ok #t)))))))
          (["runs" n "rerun"] (with-run repo n (lambda (run) (again run (lambda () (run-again! run repo))))))
          (["runs" n "jobs" m "rerun"] (with-job repo n m (lambda (run job jobs) (again run (lambda () (job-again! job run repo))))))
          (["runs" n "prioritize"] (first n #t)) (["runs" n "deprioritize"] (first n #f))
          (else (not-found rq))))))))
