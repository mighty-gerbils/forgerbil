;;; api-actions.ss: workflows' runs, jobs, logs and artifacts, secrets, variables and runners by the API (routers/api/v1/repo/action.go,
;;; org/action.go, user/{action,runners}.go, admin/runners.go, shared/runners.go). A SECURITY BOUNDARY: a secret is never told; who may read
;;; Actions sees runs, who may write starts them; secrets, variables and runners are their owner's.
(import :std/string/misc "../text/patterns"
        "../template/value" "settings" "helpers" "db" "model" "web" "api" (except-in "api-objects" number duration) (only-in "api-read" id-of listed! code ok) (only-in "api-write" nothing) (only-in "issue-write" now) (only-in "issues" ghost-row) (only-in "api-orgs" define-org! owner!) (only-in "api-people" define-own!) (only-in "api-admin" define-admin-api!)
        (only-in "action-values" whose-values value-by-name secret-name? variable-name? add-variable! change-variable! drop-variable! set-secret! drop-secret!)
        (only-in "action-runs" actions-unit actions-on? status-name status-number over? seconds-taken run-by-id job-by-id jobs-of json-list run-link place-of-job doer-of cancel-run! run-again! job-again! cannot? cannot-words delete-runner!)
        (only-in "action-tasks" delete-run!) (only-in "action-events" start-by-hand! not-started? not-started-kind not-started-words) (only-in "action-logs" log-slice has-log? indexes-of) (only-in "runner-api" new-runner!)
        (only-in "action-settings" actions-place make-actions-place visible own? runner-here standing registration) (only-in "action-pages" all-steps pretty-ref branch-gone? job-link full-link task-of-attempt lines-in write-zip give-artifacts))
(export #t)

(def (row-id r) (hash-ref r 'id))
(def (n-of r k) (or (hash-ref r k) 0))
(def (time-or-none n) (if (or (not n) (<= n 0)) (void) (time-of n)))

;;; As JSON

(def (outer-event s)                        ; of the kinds hooks know, the one a workflow names
  (cond ((member s '("issue_assign" "issue_label" "issue_milestone")) "issues") ((member s '("pull_request_assign" "pull_request_label" "pull_request_milestone" "pull_request_sync" "pull_request_review_request")) "pull_request")
        ((string=? s "pull_request_comment") "issue_comment") ((string=? s "pull_request_review_approved") "pull_request_approved") ((string=? s "pull_request_review_rejected") "pull_request_rejected") ((string=? s "pull_request_review_comment") "pull_request_comment")
        ((member s '("create" "delete" "fork" "push" "issues" "pull_request" "issue_comment" "wiki" "repository" "release")) s) ((string-prefix? "action_run_" s) s) ((string-prefix? "workflow_run_" s) s) (else "")))
(def (run-json c run repo)                 ; of `actions/run` too, whose address names no repository
  (let ((mode (if (call-repo c) (call-mode c) (mode-by c (user-by-id (hash-ref repo 'owner_id)) repo))) (taken (+ (* 1000000000 (seconds-taken run)) (n-of run 'previous_duration))) (ref (text (hash-ref run 'ref))))
    (list->vector
     (append
      ["id" (row-id run) "title" (text (hash-ref run 'title)) "repository" (repo-json c repo (mode-by c (user-by-id (hash-ref repo 'owner_id)) repo)) "workflow_id" (hash-ref run 'workflow_id) "index_in_repo" (hash-ref run 'index) "trigger_user" (user-for c (whole-user (doer-of run))) "ScheduleID" (n-of run 'schedule_id)
       "prettyref" (pretty-ref ref) "is_ref_deleted" (branch-gone? repo ref) "commit_sha" (hash-ref run 'commit_sha) "is_fork_pull_request" (and (on? (hash-ref run 'is_fork_pull_request)) #t) "need_approval" (and (on? (hash-ref run 'need_approval)) #t) "approved_by" (n-of run 'approved_by)
       "event" (outer-event (hash-ref run 'event)) "event_payload" (if (andmap (lambda (unit) (or (not (memv unit (repo-units repo))) (can? mode repo unit 1))) '(1 2 3)) (text (hash-ref run 'event_payload)) "") "trigger_event" (text (hash-ref run 'trigger_event)) "status" (status-name (hash-ref run 'status)) "started" (time-or-none (hash-ref run 'started)) "stopped" (time-or-none (hash-ref run 'stopped))
       "created" (time-of (hash-ref run 'created)) "updated" (time-of (hash-ref run 'updated))]
      (if (zero? taken) [] ["duration" taken])
      ["html_url" (full-link (run-link repo run))]))))
(def (whole-user u) (if (hash-key? u 'num_followers) u ghost-row))
(def (step-json s n) (vector "number" n "name" (text (hash-ref s 'name)) "status" (status-name (hash-ref s 'status)) "started" (time-or-none (hash-ref s 'started)) "stopped" (time-or-none (hash-ref s 'stopped))))
(def (texts-or-null s) (let (l (json-list s)) (if (and (null? l) (member (text s) '("" "null"))) null l)))
(def (job-json job (steps #f))
  (let* ((run (run-by-id (hash-ref job 'run_id))) (repo (and run (repo-by-id (hash-ref run 'repo_id)))))
    (list->vector
     (append
      ["id" (row-id job) "run_id" (hash-ref job 'run_id) "attempt" (n-of job 'attempt) "handle" (text (hash-ref job 'handle)) "repo_id" (hash-ref job 'repo_id) "owner_id" (hash-ref job 'owner_id) "name" (text (hash-ref job 'name)) "html_url" (if repo (full-link (job-link repo run job)) "")
       "needs" (texts-or-null (hash-ref job 'needs)) "runs_on" (texts-or-null (hash-ref job 'runs_on)) "task_id" (n-of job 'task_id) "status" (status-name (hash-ref job 'status))]
      (if (and steps (pair? steps)) ["steps" (let loop ((l steps) (n 0)) (if (null? l) [] (cons (step-json (car l) n) (loop (cdr l) (+ n 1)))))] [])))))
(def (task-json t repo)
  (let* ((job (job-by-id (hash-ref t 'job_id))) (run (run-by-id (hash-ref job 'run_id))))
    (vector "id" (row-id t) "name" (text (hash-ref job 'name)) "head_branch" (pretty-ref (text (hash-ref run 'ref))) "head_sha" (hash-ref job 'commit_sha) "run_number" (hash-ref run 'index) "event" (text (hash-ref run 'trigger_event)) "display_title" (text (hash-ref run 'title)) "status" (status-name (hash-ref t 'status))
      "workflow_id" (hash-ref run 'workflow_id) "url" (full-link (run-link repo run)) "created_at" (time-of (hash-ref t 'created)) "updated_at" (time-of (hash-ref t 'updated)) "run_started_at" (time-of (hash-ref t 'started)))))
(def (artifact-json repo a)
  (vector "id" (row-id a) "name" (hash-ref a 'artifact_name) "size_in_bytes" (n-of a 'size) "archive_download_url" (string-append (repo-api-url repo) "/actions/artifacts/" (number->string (row-id a)) "/zip") "expired" (eqv? (hash-ref a 'most) 4) "run_id" (hash-ref a 'run_id)
    "created_at" (time-of (hash-ref a 'made)) "updated_at" (time-of (hash-ref a 'changed)) "expires_at" (time-of (hash-ref a 'ends))))
(def (runner-json r)
  (vector "id" (row-id r) "uuid" (hash-ref r 'uuid) "owner_id" (n-of r 'owner_id) "repo_id" (n-of r 'repo_id) "name" (hash-ref r 'name) "status" (standing r) "version" (text (hash-ref r 'version)) "labels" (texts-or-null (hash-ref r 'agent_labels)) "description" (text (hash-ref r 'description)) "ephemeral" (and (on? (hash-ref r 'ephemeral)) #t)))

;;; Secrets, variables, runners: the same for a repository, an organisation and oneself. whose: (owner . repository)

(def (place-for whose) (make-actions-place whose 'api "" void))
(def (name-or-stop good? name) (unless (good? name) (stop 400 (string-append "invalid name: " name))) name)
(def (data-of s) (when (string=? (string-trim s) "") (stop 422 "[Data]: Required")) (when (> (string-length s) 65535) (stop 422 "[Data]: MaxSize")) s)
(def (by-pages c l) (let ((size (page-size c)) (from (* (page-size c) (- (page-at c) 1)))) (let loop ((l l) (i 0) (out [])) (if (or (null? l) (= i (+ from size))) (reverse out) (loop (cdr l) (+ i 1) (if (>= i from) (cons (car l) out) out))))))
(def (many c l show) (listed! c (map show (by-pages c l)) (length l)))
(def (runners-of c where given)
  (let-values (((l total) (apply-found c where given))) (listed! c (map runner-json l) total)))
(def (apply-found c where given) (found-page c "action_runner" (string-append "(deleted IS NULL OR deleted = 0) AND " where) given "last_online DESC, id DESC"))
(def (not-there what id) (string-append what id ": resource does not exist"))
(def (the-runner place id) (or (runner-here place (id-of id)) (stop 404 (not-there "runner with ID " id))))
(def (registered c place)
  (let* ((given (body c '(("name" text #t) ("description" text) ("ephemeral" yes)))) (name (string-trim (given "name"))))
    (when (string=? name "") (stop 422 "[Name]: Required"))
    (let-values (((r token) (new-runner! name (car (place-whose place)) (cdr (place-whose place)) description: (given "description" "") ephemeral?: (given "ephemeral" #f))))
      (json 201 (vector "id" (row-id r) "uuid" (hash-ref r 'uuid) "token" token)))))
(def (place-whose place) (using (p place : actions-place) p.whose))
(def (waiting-jobs c where given)
  (let* ((asked (asked c "labels")) (labels (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split asked #\,)))) (sent? (pair? (filter (lambda (p) (string=? (car p) "labels")) (rq-query (call-rq c)))))
         (l (apply rows (string-append "SELECT * FROM action_run_job WHERE status IN (5, 6)" where " ORDER BY id DESC") given))
         (fits? (lambda (j) (or (not sent?) (let (wanted (json-list (hash-ref j 'runs_on))) (if (null? labels) (null? wanted) (and (pair? wanted) (andmap (cut member <> labels) wanted)))))))
         (l (filter fits? l)))
    (ok (if (null? l) null (map job-json l)))))
;; a registration token lets a runner in, which then sees secrets: more than reading, though it is a GET
(def (writer-scope! c category) (when (and (call-scope c) (not (has-scope? (call-scope c) #t category))) (stop 403 (string-append "token does not have at least one of required scope(s): [write:" category "]"))))

(def (define-runners! define! place-of category jobs-where)
  (define! "GET" "runners/jobs" (lambda (c . x) (let (w (apply jobs-where c x)) (waiting-jobs c (car w) (cdr w)))))
  (define! "GET" "runners/registration-token" (lambda (c . x) (writer-scope! c category) (ok (vector "token" (registration (apply place-of c x))))))
  (define! "GET" "runners"
    (lambda (c . x)
      (let (place (apply place-of c x))
        (if (asked? c "visible" #f) (let-values (((where given) (visible place))) (runners-of c where given))
            (let (whose (place-whose place)) (cond ((> (cdr whose) 0) (runners-of c "repo_id = ?" [(cdr whose)])) ((> (car whose) 0) (runners-of c "owner_id = ?" [(car whose)])) (else (runners-of c "repo_id = 0 AND owner_id = 0" []))))))))
  (define! "POST" "runners" (lambda (c . x) (registered c (apply place-of c x))))
  (define! "GET" "runners/:" (lambda (c . x) (let-values (((id x) (split-last x))) (ok (runner-json (the-runner (apply place-of c x) id))))))
  (define! "DELETE" "runners/:"
    (lambda (c . x) (let*-values (((id x) (split-last x)) ((place) (apply place-of c x)) ((r) (the-runner place id))) (unless (own? place r) (stop 404 "No permission to delete this runner")) (in-transaction (lambda () (delete-runner! (row-id r)))) (nothing 204)))))
(def (split-last l) (let (r (reverse l)) (values (car r) (reverse (cdr r)))))

(def (define-values-of! define! whose-of)
  (define! "GET" "secrets" (lambda (c . x) (many c (whose-values "secret" (apply whose-of c x)) (lambda (s) (vector "name" (hash-ref s 'name) "created_at" (time-of (hash-ref s 'created_unix)))))))
  (define! "PUT" "secrets/:"
    (lambda (c . x) (let-values (((name x) (split-last x))) (let* ((given (body c '(("data" text #t)))) (data (data-of (given "data")))) (name-or-stop secret-name? name) (nothing (if (set-secret! (apply whose-of c x) name data) 201 204))))))
  (define! "DELETE" "secrets/:"
    (lambda (c . x) (let-values (((name x) (split-last x))) (name-or-stop secret-name? name) (drop-secret! (or (value-by-name "secret" (apply whose-of c x) name) (stop 404 "secret was not found [name: ]"))) (nothing 204))))
  (define! "GET" "variables" (lambda (c . x) (many c (whose-values "action_variable" (apply whose-of c x)) variable-json)))
  (define! "GET" "variables/:" (lambda (c . x) (let-values (((name x) (split-last x))) (ok (variable-json (the-variable (apply whose-of c x) name))))))
  (define! "DELETE" "variables/:" (lambda (c . x) (let-values (((name x) (split-last x))) (name-or-stop variable-name? name) (drop-variable! (the-variable (apply whose-of c x) name)) (nothing 204))))
  (define! "POST" "variables/:"
    (lambda (c . x)
      (let-values (((name x) (split-last x)))
        (let* ((whose (apply whose-of c x)) (data (data-of ((body c '(("value" text #t))) "value"))) (taken (lambda () (stop 409 (string-append "variable name " name " already exists")))))
          (when (value-by-name "action_variable" whose name) (taken)) (name-or-stop variable-name? name) (or (add-variable! whose name data) (taken)) (nothing 204)))))
  (define! "PUT" "variables/:"
    (lambda (c . x)
      (let-values (((name x) (split-last x)))
        (let* ((whose (apply whose-of c x)) (given (body c '(("name" text) ("value" text #t)))) (data (data-of (given "value"))) (v (the-variable whose name)) (new (let (s (given "name" "")) (if (string=? s "") name s))))
          (name-or-stop variable-name? new) (unless (change-variable! whose v new data) (stop 409 (string-append "variable name " new " already exists"))) (nothing 204))))))
(def (variable-json v) (vector "owner_id" (n-of v 'owner_id) "repo_id" (n-of v 'repo_id) "name" (hash-ref v 'name) "data" (text (hash-ref v 'data))))
(def (the-variable whose name) (or (value-by-name "action_variable" whose name) (stop 404 "variable not found")))

(def (enabled!) (unless (actions-on?) (missing)))
(def (repo-owner! c) (signed! c) (unless (has-unit? c actions-unit) (missing)) (unless (or (site-admin? c) (and (eq? (call-only c) 'all) (at-least? (call-mode c) 4))) (stop 403 "user should be the owner of the repo")))
(def (define-owned! method pattern handler)
  (define-api! method (string-append "repos/:/:/actions/" pattern) code (lambda (c owner name . rest) (enabled!) (enter-repo! c owner name) (repo-owner! c) (apply handler c rest))))
(def (repo-whose c) (cons 0 (row-id (call-repo c))))
(define-runners! define-owned! (lambda (c) (place-for (repo-whose c))) "repository" (lambda (c) [" AND repo_id = ?" (row-id (call-repo c))]))
(define-values-of! define-owned! repo-whose)

(def (define-orgs! method pattern handler) (define-org! method (string-append "/actions/" pattern) (lambda (c org . rest) (enabled!) (owner! c org) (private-too! c) (apply handler c org rest))))
(define-runners! define-orgs! (lambda (c org) (place-for (cons (row-id org) 0))) "organization" (lambda (c org) [" AND owner_id = ?" (row-id org)]))
(define-values-of! define-orgs! (lambda (c org) (cons (row-id org) 0)))

(def (define-mine! method pattern handler) (define-own! method (string-append "actions/" pattern) (lambda (c . rest) (enabled!) (unless (> (row-id (call-user c)) 0) (stop 403 "A workflow has no account of its own.")) (private-too! c) (apply handler c rest))))
(def (mine c) (cons (row-id (call-user c)) 0))
(define-runners! define-mine! (lambda (c) (place-for (mine c))) "user" (lambda (c) [" AND owner_id = ?" (row-id (call-user c))]))
(define-values-of! define-mine! mine)

(def (define-all! method pattern handler) (define-admin-api! method (string-append "actions/" pattern) (lambda (c . rest) (enabled!) (apply handler c rest))))
(def (all-of-them c) (place-for (cons 0 0)))
(define-runners! define-all! all-of-them "admin" (lambda (c) [""]))
(define-admin-api! "GET" "runners/registration-token" (lambda (c) (enabled!) (writer-scope! c "admin") (ok (vector "token" (registration (all-of-them c))))))
(define-admin-api! "GET" "runners/jobs" (lambda (c) (enabled!) (waiting-jobs c "" [])))

;;; Runs, jobs, artifacts of a repository

(def (define-look! pattern handler) (define-repo-api! (string-append "actions/" pattern) code actions-unit (lambda (c . rest) (enabled!) (apply handler c rest))))
(def (define-work! method pattern handler (least 2))
  (define-repo-change! method (string-append "actions/" pattern) code actions-unit
    (lambda (c . rest) (enabled!) (unless (or (site-admin? c) (if (= least 3) (admin? c) (can? (call-mode c) (call-repo c) actions-unit 2))) (stop 403 "user should have a permission to write to a repo")) (apply handler c rest))))
(def (the-run c id) (let (r (run-by-id (id-of id))) (if (and r (eqv? (hash-ref r 'repo_id) (row-id (call-repo c)))) r (stop 404 (not-there "run with id " id)))))
(def (the-job c id) (let (j (job-by-id (id-of id))) (if (and j (eqv? (hash-ref j 'repo_id) (row-id (call-repo c)))) j (stop 404 (not-there "run job with id " id)))))
(def (all-asked c name) (map (lambda (p) (or (cdr p) "")) (filter (lambda (p) (string=? (car p) name)) (rq-query (call-rq c)))))
(def (statuses-asked c) (map (lambda (s) (or (status-number s) (stop 400 (string-append "unknown status: " s)))) (all-asked c "status")))
(def (marks l) (joined (map (lambda (_) "?") l) ", "))
(def (one-of column l) (if (null? l) "" (string-append " AND " column " IN (" (marks l) ")")))
(define-look! "tasks"
  (lambda (c)
    (let (statuses (statuses-asked c))
      (let-values (((l total) (found-page c "action_task" (string-append "repo_id = ?" (one-of "status" statuses)) (cons (row-id (call-repo c)) statuses) "id DESC")))
        (ok (vector "workflow_runs" (map (cut task-json <> (call-repo c)) l) "total_count" total))))))
(define-look! "runs"
  (lambda (c)
    (let* ((statuses (statuses-asked c)) (events (filter (lambda (s) (not (string=? s ""))) (all-asked c "event"))) (n (asked-number c "run_number")) (same (filter-map (lambda (p) (let (s (asked c (car p))) (and (not (string=? s "")) (cons (cdr p) s)))) '(("head_sha" . "commit_sha") ("ref" . "ref") ("workflow_id" . "workflow_id")))))
      (let-values (((l total) (found-page c "action_run" (string-concatenate (cons* "repo_id = ?" (one-of "status" statuses) (one-of "event" events) (if (> n 0) " AND \"index\" = ?" "") (map (lambda (p) (string-append " AND " (car p) " = ?")) same)))
                                (append [(row-id (call-repo c))] statuses events (if (> n 0) [n] []) (map cdr same)) "id DESC")))
        (ok (vector "workflow_runs" (map (cut run-json c <> (call-repo c)) l) "total_count" total))))))
(define-look! "runs/:" (lambda (c id) (ok (run-json c (the-run c id) (call-repo c)))))
(define-look! "runs/:/jobs" (lambda (c id) (ok (map job-json (jobs-of (row-id (the-run c id)))))))
(define-work! "DELETE" "runs/:" (lambda (c id) (let (run (the-run c id)) (unless (over? (hash-ref run 'status)) (stop 409 "this run isn't over yet: cancel it first")) (delete-run! run) (nothing 204))) 3)
(define-work! "POST" "runs/:/cancel" (lambda (c id) (cancel-run! (the-run c id)) (nothing 204)))
(def (again thunk)
  (with-catch (lambda (e) (if (cannot? e) (stop 400 (case (cannot-words e) ((disabled) "workflow is disabled") ((job-running) "job is still running") ((running) "workflow run is still running") (else "workflow is invalid"))) (raise e)))
              (lambda () (thunk) (nothing 204))))
(define-work! "POST" "runs/:/rerun" (lambda (c id) (let (run (the-run c id)) (again (lambda () (run-again! run (call-repo c)))))))
(define-look! "jobs/:" (lambda (c id) (let* ((job (the-job c id)) (task (and (> (n-of job 'task_id) 0) (row "SELECT * FROM action_task WHERE id = ?" (hash-ref job 'task_id))))) (ok (job-json job (and task (all-steps task)))))))
(define-work! "POST" "jobs/:/rerun" (lambda (c id) (let (job (the-job c id)) (again (lambda () (job-again! job (run-by-id (hash-ref job 'run_id)) (call-repo c)))))))
(define-work! "POST" "workflows/:/dispatches"
  (lambda (c name)
    (let* ((given (body c '(("ref" text) ("inputs" map) ("return_run_info" yes)))) (ref (given "ref" "")) (inputs (given "inputs" [])))
      (when (string=? ref "") (stop 400 "ref is empty"))
      (let-values (((run jobs) (with-catch (lambda (e) (if (not-started? e) (if (memq (not-started-kind e) '(invalid input ref)) (stop 400 (not-started-words e)) (stop 404 (not-started-words e))) (raise e)))
                                           (lambda () (start-by-hand! (call-user c) (call-repo c) ref name (lambda (key) (let (p (assoc key inputs)) (if p (cdr p) ""))))))))
        (if (given "return_run_info" #f) (json 201 (vector "id" (row-id run) "run_number" (hash-ref run 'index) "jobs" jobs)) (nothing 204))))))

(def artifact-fields "SELECT min(id) AS id, run_id, artifact_name, sum(file_size) AS size, max(status) AS most, min(created_unix) AS made, max(updated_unix) AS changed, max(expired_unix) AS ends FROM action_artifact WHERE status IN (2, 4) AND repo_id = ?")
(def (artifacts-listed c run)
  (let* ((name (asked c "name")) (where (string-append (if run " AND run_id = ?" "") (if (string=? name "") "" " AND artifact_name = ?") " GROUP BY run_id, artifact_name")) (given (append [(row-id (call-repo c))] (if run [(row-id run)] []) (if (string=? name "") [] [name]))) (size (page-size c))
         (total (apply value (string-append "SELECT count(*) FROM (SELECT min(id) AS id FROM action_artifact WHERE status IN (2, 4) AND repo_id = ?" where ") a") given)))
    (listed! c (map (cut artifact-json (call-repo c) <>) (apply rows (string-append artifact-fields where " ORDER BY min(id) DESC LIMIT ? OFFSET ?") (append given [size (* size (- (page-at c) 1))]))) total)))
(def (the-artifact c id)                    ; known by the first of its files' numbers
  (let* ((one (row "SELECT run_id, artifact_name FROM action_artifact WHERE id = ? AND repo_id = ?" (id-of id) (row-id (call-repo c)))) (a (and one (row (string-append artifact-fields " AND run_id = ? AND artifact_name = ? GROUP BY run_id, artifact_name") (row-id (call-repo c)) (hash-ref one 'run_id) (hash-ref one 'artifact_name)))))
    (if (and a (eqv? (row-id a) (id-of id))) a (stop 404 "resource does not exist"))))
(define-look! "artifacts" (lambda (c) (artifacts-listed c #f)))
(define-look! "runs/:/artifacts" (lambda (c id) (artifacts-listed c (the-run c id))))
(define-look! "artifacts/:" (lambda (c id) (ok (artifact-json (call-repo c) (the-artifact c id)))))
(define-look! "artifacts/:/zip"
  (lambda (c id)
    (let* ((a (the-artifact c id)) (l (rows "SELECT * FROM action_artifact WHERE run_id = ? AND artifact_name = ? ORDER BY id" (hash-ref a 'run_id) (hash-ref a 'artifact_name))))
      (unless (andmap (lambda (f) (eqv? (hash-ref f 'status) 2)) l) (stop 404 "artifact not confirmed"))
      (give-artifacts (call-rq c) l))))
(define-work! "DELETE" "artifacts/:"
  (lambda (c id) (let (a (the-artifact c id)) (run! "UPDATE action_artifact SET status = 5, updated_unix = ? WHERE run_id = ? AND artifact_name = ? AND status = 2" (now) (hash-ref a 'run_id) (hash-ref a 'artifact_name)) (nothing 204))))

;;; Logs: whole, a step's, only lines with a text in them, each line as JSON; those of a run in a .zip

(def slice 131072)
(def (each-slice task from to use)          ; use gets bytes, one part after the other
  (let loop ((at from)) (when (< at to) (let (b (log-slice task at (min to (+ at slice)))) (when (or (not b) (zero? (u8vector-length b))) (error "a log is missing" (row-id task))) (use b) (loop (+ at (u8vector-length b)))))))
(def (with-log c id use)                    ; use: task, its name as a file, where it begins and ends
  (let* ((job (the-job c id)) (attempt (asked c "attempt")) (step (asked c "step")) (name (string-append "job-" (number->string (row-id job)) "-attempt-"))
         (task (cond ((not (string=? attempt "")) (or (task-of-attempt job (asked-number c "attempt")) (stop 404 "there is no such attempt"))) ((zero? (n-of job 'task_id)) (stop 404 "job has not been executed yet")) (else (row "SELECT * FROM action_task WHERE id = ?" (hash-ref job 'task_id))))))
    (when (or (not task) (on? (hash-ref task 'log_expired))) (stop 404 "logs have expired")) (unless (has-log? task) (stop 404 "there are no logs"))
    (let ((name (string-append name (number->string (n-of task 'attempt)))) (size (n-of task 'log_size)))
      (if (string=? step "") (use task (string-append name ".log") 0 size)
          (let* ((steps (all-steps task)) (n (and (rx-find "^[0-9]{1,9}$" step) (string->number step))) (s (if (and n (< n (length steps))) (list-ref steps n) (stop 404 "step index out of range"))) (places (list->vector (indexes-of task)))
                 (at (lambda (line) (if (< line (vector-length places)) (vector-ref places line) size))) (first (n-of s 'log_index)) (count (n-of s 'log_length)))
            (use task (string-append name "-step-" (number->string n) ".log") (if (zero? count) 0 (at first)) (if (zero? count) 0 (at (+ first count)))))))))
(def (text-of-line b) (let (s (with-catch (lambda (_) #f) (lambda () (utf8->string b)))) (or s (list->string (map integer->char (map (lambda (n) (if (< n 128) n 63)) (u8vector->list b)))))))
(def (content-of line)                      ; bytes => (time . content), or #f: it isn't one of ours
  (let* ((s (text-of-line line)) (i (string-index s #\space))) (and i (rx-find "^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z$" (substring s 0 i)) (cons (substring s 0 i) (substring s (+ i 1) (string-length s))))))
(def (short-time s) (let (m (rx-find "^([^.]*)\\.([0-9]*?)0*Z$" s)) (if m (string-append (cadr m) (if (string=? (caddr m) "") "" (string-append "." (caddr m))) "Z") s))) ; as Go writes a time
(def (each-line task from to use)           ; a line may be cut by the parts it comes in
  (let ((rest (u8vector)))
    (each-slice task from to
      (lambda (b)
        (let* ((b (u8vector-append rest b)) (cut-at (let loop ((i (- (u8vector-length b) 1))) (cond ((< i 0) 0) ((eqv? (u8vector-ref b i) 10) (+ i 1)) (else (loop (- i 1)))))))
          (for-each use (lines-in (subu8vector b 0 cut-at))) (set! rest (subu8vector b cut-at (u8vector-length b))))))
    (when (> (u8vector-length rest) 0) (use rest))))
(define-look! "jobs/:/logs"
  (lambda (c id)
    (with-log c id
      (lambda (task name from to)
        (let* ((rq (call-rq c)) (q (asked c "q")) (any-case? (asked? c "qi" #f)) (json? (string=? (asked c "format") "ndjson")) (needle (if any-case? (string-downcase q) q)))
          (def (answer status headers write) (make-answer status headers (lambda (req res) (stream! rq res headers write status))))
          (if (or json? (not (string=? q "")))
              (answer 200 (list (cons "Content-Type" (if json? "application/x-ndjson" "text/plain; charset=utf-8")) '("X-Content-Type-Options" . "nosniff") (cons "Content-Disposition" (string-append "inline; filename=\"" name "\"")))
                (lambda (take)
                  (each-line task from to
                    (lambda (line)
                      (let (p (content-of line))
                        (when (and p (or (string=? needle "") (string-contains (if any-case? (string-downcase (cdr p)) (cdr p)) needle)))
                          (let (b (if json? (string->utf8 (string-append (go-json (vector "time" (short-time (car p)) "content" (cdr p))) "\n")) (u8vector-append line (u8vector 10)))) (take b (u8vector-length b)))))))))
              (let* ((size (- to from)) (m (rx-find "^bytes=([0-9]{1,18})-([0-9]{0,18})$" (or (header rq "Range") ""))) (a (if m (string->number (cadr m)) 0)) (z (let (n (and m (string->number (caddr m)))) (if (and n (>= n a)) (min (+ n 1) size) size))) (base '(("Accept-Ranges" . "bytes") ("Content-Type" . "text/plain; charset=utf-8") ("X-Content-Type-Options" . "nosniff"))))
                (if (and m (>= a size)) (make-answer 416 (list (cons "Content-Range" (string-append "bytes */" (number->string size)))) (u8vector))
                    (answer (if m 206 200) (append base (list (cons "Content-Length" (number->string (- z a)))) (if m (list (cons "Content-Range" (string-append "bytes " (number->string a) "-" (number->string (- z 1)) "/" (number->string size)))) []))
                      (lambda (take) (each-slice task (+ from a) (+ from z) (lambda (b) (take b (u8vector-length b))))))))))))))
(def (name-in-zip job end)
  (let* ((s (string-trim (list->string (filter (lambda (ch) (not (or (char<? ch #\space) (memv ch '(#\/ #\\ #\delete))))) (string->list (text (hash-ref job 'name))))))) (s (if (string=? s "") "job" s)))
    (string-append s "-" (number->string (row-id job)) "-attempt-" (number->string (n-of job 'attempt)) "." end)))
(define-look! "runs/:/logs"
  (lambda (c id)
    (let* ((run (the-run c id)) (rq (call-rq c)) (headers (list '("Content-Type" . "application/zip") '("X-Content-Type-Options" . "nosniff") (cons "Content-Disposition" (string-append "attachment; filename=\"run-" (number->string (row-id run)) "-logs.zip\""))))
           (lacks (lambda (job words) (cons (name-in-zip job "MISSING") (lambda (use) (use (open-input-u8vector (string->utf8 words)))))))
           (files (map (lambda (job)
                         (let (task (and (> (n-of job 'task_id) 0) (row "SELECT * FROM action_task WHERE id = ?" (hash-ref job 'task_id))))
                           (cond ((not task) (lacks job "job has not been executed yet\n")) ((on? (hash-ref task 'log_expired)) (lacks job "logs have been cleaned up\n")) ((not (has-log? task)) (lacks job "log open failed: file does not exist\n"))
                                 (else (cons (name-in-zip job "log") (lambda (use) (each-slice task 0 (n-of task 'log_size) (lambda (b) (use (open-input-u8vector b))))))))))
                       (jobs-of (row-id run)))))
      (make-answer 200 headers (lambda (req res) (stream! rq res headers (lambda (take) (write-zip files take))))))))

;; which run a job belongs to, asked with its own token
(define-api! "GET" "actions/run" ["misc"]
  (lambda (c)
    (enabled!)
    (let* ((id (and (call-user c) (hash-get (call-user c) 'task_id))) (task (and id (row "SELECT * FROM action_task WHERE id = ?" id))) (job (and task (job-by-id (hash-ref task 'job_id)))) (run (and job (run-by-id (hash-ref job 'run_id)))))
      (unless run (stop 403 "must use an automatic actions token"))
      (ok (run-json c run (repo-by-id (hash-ref run 'repo_id)))))))
