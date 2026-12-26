;;; action-events.ss: what starts workflows: what happens in a repository (services/actions/notifier*.go), the clock (schedule_tasks.go) and
;;; somebody by hand (workflows.go). What happened is looked at by one thread, after the change is done. A SECURITY BOUNDARY: a stranger's pull
;;; request runs its own workflows only when somebody lets it, and those for `pull_request_target` come from the target branch.
(import :std/string/misc :std/encoding/json
        "../template/value" "settings" "db" "git" "helpers" "model" "web" "events" (only-in "webhooks" event-of payload-of option) (only-in "issue-write" insert! id-of now) (only-in "api-objects" repo-json plain-user) (only-in "api" make-call) (only-in "tasks" define-task!)
        "action-values" "action-runs" (except-in "../actions/yaml-tree" between) (except-in "../actions/expressions" blocked? safe float-text plain) (except-in "../actions/jobs" true?) "../actions/matching" (except-in "../actions/zones" zone) "../actions/cron")
(export #t)

;;; One after the other

(def worker (spawn (lambda () (let loop () (let (work (thread-receive)) (with-catch (lambda (e) (log-line "error: while starting workflows: " (call-with-output-string (cut display-exception e <>)))) work) (loop))))))
(def (soon! thunk) (thread-send worker thunk) (void))

;;; The workflows of a commit

(defstruct workflow (folder name text) final: #t) ; name: below the folder; text: #f when the file is too large to be read
(def (tree-of w) (read-workflow (or (workflow-text w) (fail-yaml "the file is too large, more than " (number->string most-bytes) " bytes aren't read"))))
(def (workflows-at repo commit)
  (let* ((directory (repo-path repo)) (tree (commit-tree (read-commit directory commit))))
    (let loop ((l workflow-folders))
      (if (null? l) []
          (let (e (entry-at directory tree (string-split (car l) #\/)))
            (if (and e (equal? (entry-type e) "tree")) (map (lambda (p) (make-workflow (car l) (car p) (and (<= (or (entry-size (cdr p)) 0) most-bytes) (text-of (blob directory (cdr p)))))) (files-in directory (entry-id e) "" 0)) (loop (cdr l))))))))
(def (files-in directory tree under depth)  ; => (path . entry) …
  (append-map* (lambda (e)
                 (let (path (string-append under (entry-name e)))
                   (cond ((equal? (entry-type e) "tree") (if (< depth 8) (files-in directory (entry-id e) (string-append path "/") (+ depth 1)) []))
                         ((and (equal? (entry-type e) "blob") (or (string-suffix? ".yml" path) (string-suffix? ".yaml" path))) [(cons path e)]) (else []))))
               (list-tree directory tree)))
(def (append-map* f l) (let loop ((l l) (out [])) (if (null? l) (reverse out) (loop (cdr l) (append (reverse (f (car l))) out)))))
(def (cron-wrong text) (with-catch (lambda (e) (if (cron-fault? e) (cron-fault-words e) (raise e))) (lambda () (parse-cron text) #f)))
(def (events-in w)                          ; => what it waits for, or a text: why that can't be read
  (with-catch (lambda (e) (if (yaml-error? e) (yaml-error-words e) (raise e))) (lambda () (workflow-events (tree-of w) cron-wrong))))
(def (names-changed repo)
  (lambda (from to)
    (and (object-id? to) (or (not from) (object-id? from))
         (let (out (apply git-text (repo-path repo) (append '("diff-tree" "--name-only" "--root" "--no-commit-id" "-r" "-z") (if from [from] []) [to])))
           (and out (filter (lambda (s) (not (string=? s ""))) (string-split out #\nul)))))))
(defstruct found (workflow event fault base) final: #t) ; event: a name; fault: why nothing more is known of it; base: the commit it is from, if that is the target's
(def (detect repo commit hook payload base?)
  (append-map* (lambda (w)
                 (let (l (events-in w))
                   (if (string? l) [(make-found w hook l (and base? commit))] ; it has to be seen that something is wrong
                       (let (ev (find (lambda (ev) (starts? ev hook payload (names-changed repo))) l)) (if ev [(make-found w (event-name ev) #f (and base? commit))] [])))))
               (workflows-at repo commit)))

;;; What happened

(def (hear! u repo kind more)
  (when (and u (not (eq? kind 'default-branch)) (runs-here? repo) (not (on? (hash-ref repo 'is_archived))) (not (eq? kind 'repository)))
    (for-each (lambda (one) (after-commit! (lambda () (soon! (lambda () (happened! u (car one) kind (cadr one) (caddr one))))))) (told-of repo kind more)))
  (when (eq? kind 'default-branch) (after-commit! (lambda () (soon! (lambda () (schedules-of-branch! repo)))))))
;; (repository what-was-told label). Several labels at once are several events, each with its own
(def (told-of repo kind more)
  (cond ((eq? kind 'package) (let (r (and (pair? (cdr more)) (package-place (cadr more)))) (if r [[r more #f]] [])))
        ((and (eq? kind 'issue) (member (cadr more) '("label_updated" "label_cleared")))
         (let* ((i (car more)) (take (lambda (k) (let (l (hash-get i k)) (hash-remove! i k) (reverse (or l []))))) (new (take 'labels-came)) (gone (take 'labels-went)))
           (append (map (lambda (l) [repo (cons* (car more) "label_updated" (cddr more)) l]) new) (map (lambda (l) [repo (cons* (car more) "label_cleared" (cddr more)) l]) gone))))
        (else [[repo more #f]])))
(def (package-place p) (let (id (hash-get p 'repo_id)) (and id (> id 0) (repo-by-id id))))
(listen! hear!)

(def (pull-told more kind) (and (memq kind '(issue comment)) (on? (hash-ref (car more) 'is_pull)) (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of (car more)))))
(def (label-told l) (vector "id" (id-of l) "name" (hash-ref l 'name) "exclusive" (on? (hash-ref l 'exclusive)) "is_archived" (> (or (hash-ref l 'archived_unix) 0) 0) "color" (let (c (text (hash-ref l 'color))) (if (string-prefix? "#" c) (substring c 1 (string-length c)) c)) "description" (text (hash-ref l 'description))))
(def (happened! u repo kind more label)
  (let* ((repo (repo-by-id (id-of repo))) (hook (symbol->string (event-of kind more))) (home (and repo (string-append "refs/heads/" (hash-ref repo 'default_branch)))) (ref (and (memq kind '(create push)) (car more))) (schedules? (and (eq? kind 'push) (equal? ref home) (caddr more))))
    (when (and repo (runs-here? repo) (not (on? (hash-ref repo 'is_empty))) (not (on? (hash-ref repo 'is_archived))))
      (if (eqv? (id-of u) -2) (when schedules? (schedules-of-branch! repo)) ; what a workflow does starts no other
          (let* ((pr (pull-told more kind)) (target? (default-branch-event? hook)) (merged? (and pr (eq? kind 'issue) (string=? (cadr more) "closed") (on? (hash-ref pr 'has_merged))))
                 (ref (cond (target? home) (merged? (hash-ref pr 'merged_commit_id)) (pr (string-append "refs/pull/" (number->string (hash-ref pr 'index)) "/head")) ((eq? kind 'release) (string-append "refs/tags/" (hash-ref (car more) 'tag_name))) (ref ref) (else home)))
                 (commit (or (and (eq? kind 'push) (or (list-ref more 4) (caddr more))) (commit-id (repo-path repo) ref))))
            (when (and commit (not (left-out? repo commit hook pr)))
              (let ((payload (let (p #f) (lambda () (or p (begin (set! p (let (v (payload-of u repo kind more)) (go-json (if label (list->vector (append (vector->list v) ["label" (label-told label)])) v)))) p)))))
                    (base (and pr (not target?) (branch-commit (repo-path repo) (hash-ref pr 'base_branch)))))
                (when (and (or (pair? (workflows-at repo commit)) (and base (pair? (workflows-at repo base)))) (or base target? (not pr)))
                  (let* ((told (from-json (payload))) (own (detect repo commit hook told #f)) (off (disabled-workflows repo)) (approval? #f)
                         (targets (if base (filter (lambda (f) (and (string=? (found-event f) "pull_request_target") (not (member (workflow-name (found-workflow f)) off)))) (detect repo base hook told #t)) []))
                         (own (if (not base) own
                                  (let-values (((which approval) (how-trusted pr repo (user-by-id (hash-ref (car more) 'poster_id)) u hook)))
                                    (set! approval? approval) (if (eq? which 'base) (detect repo base hook told #t) own)))))
                    (when schedules? (set-schedules! repo commit))
                    (for-each (lambda (f) (start! u repo f ref commit hook (payload) pr (and (not target?) #t) #f)) targets)
                    (for-each (lambda (f) (unless (or (member (workflow-name (found-workflow f)) off) (string=? (found-event f) "pull_request_target")) (start! u repo f ref commit hook (payload) pr (not target?) approval?))) own)))
                (when (and schedules? (null? (workflows-at repo commit))) (set-schedules! repo commit)))))))))
(def skip-words '("[skip ci]" "[ci skip]" "[no ci]" "[skip actions]" "[actions skip]"))
(def (words-that-skip) (let (s (setting "actions.SKIP_WORKFLOW_STRINGS" "")) (if (string=? s "") skip-words (filter (lambda (w) (not (string=? w ""))) (map string-trim (string-split s #\,))))))
(def (left-out? repo commit hook pr)
  (or (and (member hook '("push" "pull_request" "pull_request_sync"))
           (let ((message (commit-message (read-commit (repo-path repo) commit))) (title (and pr (value "SELECT name FROM issue WHERE id = ?" (hash-ref pr 'issue_id))))) (ormap (lambda (w) (or (text-at message w) (and title (text-at title w)))) (words-that-skip))))
      (and (string=? hook "pull_request_sync") (value "SELECT id FROM action_run WHERE event = 'pull_request' AND repo_id = ? AND commit_sha = ? LIMIT 1" (id-of repo) commit))))
(def (text-at s part) (string-contains s part))
(def (first-line s) (let (l (string-split s #\newline)) (if (null? l) "" (car l))))
(def (tells? tree) (let (v (node-at tree "enable-email-notifications")) (and v (eq? (node->value v) #t))))
(def (start! u repo f ref commit hook payload pr pull? approval?)
  (with-catch
   (lambda (e) (log-line "error: workflow " (workflow-name (found-workflow f)) " of repository " (id-of repo) " couldn't be started: " (call-with-output-string (cut display-exception e <>))))
   (lambda ()
     (let* ((w (found-workflow f))
            (run (hash (title (first-line (commit-message (read-commit (repo-path repo) commit)))) (repo_id (id-of repo)) (owner_id (hash-ref repo 'owner_id)) (workflow_id (workflow-name w)) (workflow_directory (workflow-folder w)) (trigger_user_id (id-of u)) (ref ref) (commit_sha commit)
                       (workflow_source_commit (found-base f)) (event hook) (event_payload payload) (trigger_event (found-event f)))))
       (when (and pr pull?)
         (hash-put! run 'is_fork_pull_request (if (from-fork? pr) 1 0)) (hash-put! run 'pull_request_poster_id (value "SELECT poster_id FROM issue WHERE id = ?" (hash-ref pr 'issue_id))) (hash-put! run 'pull_request_id (id-of pr)) (hash-put! run 'need_approval (if approval? 1 0)))
       (begin-run! run repo (workflow-text w) (found-fault f) #f)))))
;; reads the workflow and writes the run. strict?: what is wrong with it is raised, not kept in a run that failed
(def (begin-run! run repo content fault strict? inputs: (inputs #f))
  (let* ((tree (if fault #f (try-yaml strict? (lambda () (read-workflow content))))) (a (around-run run repo inputs: inputs outputs: (make-hash-table-string))))
    (hash-put! run 'notify_email (if (and tree (tells? tree)) 1 0))
    (hash-put! run 'concurrency_type (if (member (hash-ref run 'event) '("push" "pull_request_sync")) 2 0)) (hash-put! run 'concurrency_group (group-of-its-own run))
    ;; as in Forgejo a run goes on without the group or title that can't be worked out; but not when working it out costs too much
    (def (or-without what thunk)
      (with-catch (lambda (e) (cond ((or strict? (not (wrong-words e))) (raise e)) ((too-much? e) (set! fault [2 (wrong-words e)])) (else (log-line "workflow " (hash-ref run 'workflow_id) " of repository " (id-of repo) " runs without its " what ": " (wrong-words e))))) thunk))
    (when tree (or-without "concurrency group" (lambda () (set-concurrency! run tree a))))
    (let (pieces (if fault '(#f) (with-catch (lambda (e) (cond ((or strict? (not (wrong-words e))) (raise e)) (else (set! fault [2 (wrong-words e)]) '(#f)))) (lambda () (parse-jobs content a)))))
      (when (string? fault) (set! fault [1 fault]))
      (unless fault (or-without "title" (lambda () (set-title! run pieces))))
      (when (and (not fault) (null? pieces)) (if strict? (fail-yaml "it has no jobs") (set! fault [2 "it has no jobs"])))
      (def jobs
        (and (not fault)
             (with-catch (lambda (e) (if (or strict? (not (wrong-words e))) (raise e) (begin (set! fault [2 (wrong-words e)]) #f))) (lambda () (pieces->jobs pieces run (on? (hash-ref run 'need_approval #f)))))))
      (when (eqv? (hash-ref run 'concurrency_type) 2) (cancel-group! (hash-ref run 'repo_id) (hash-ref run 'concurrency_group)))
      (if fault (insert-run! run '(#f) (pieces->jobs '(#f) run #f) fault) (insert-run! run pieces jobs)))))
(def (try-yaml strict? thunk) (with-catch (lambda (e) (if (and (not strict?) (wrong-words e)) #f (raise e))) thunk))

;;; By the clock

(def (zone-or-utc name) (if (string=? (text name) "") utc (or (zone (text name)) utc)))
(def (default-zone) (setting "time.DEFAULT_UI_LOCATION" ""))
(def (next-time spec zone-name from) (next-run (parse-cron spec) from (zone-or-utc (if (string=? (text zone-name) "") (default-zone) zone-name))))
(def (forget-schedules! repo-id) (in-transaction (lambda () (run! "DELETE FROM action_schedule_spec WHERE repo_id = ?" repo-id) (run! "DELETE FROM action_schedule WHERE repo_id = ?" repo-id))))
(def (schedules-of-branch! repo)
  (let* ((repo (repo-by-id (id-of repo))) (commit (and repo (runs-here? repo) (not (on? (hash-ref repo 'is_empty))) (not (on? (hash-ref repo 'is_archived))) (branch-commit (repo-path repo) (hash-ref repo 'default_branch)))))
    (when commit (set-schedules! repo commit "schedule"))))
(def (set-schedules! repo commit (event "push"))
  (let (found (filter-map* (lambda (w) (let (l (events-in w)) (and (list? l) (let (all (append-map* (lambda (e) (or (event-schedules e) [])) l)) (and (pair? all) (cons w all)))))) (workflows-at repo commit)))
    (when (or (pair? found) (value "SELECT id FROM action_schedule WHERE repo_id = ? LIMIT 1" (id-of repo)))
      (in-transaction
       (lambda ()
         (forget-schedules!* (id-of repo))
         (for-each
          (lambda (p)
            (let* ((w (car p)) (at (now)) (name (node-text (node-at (tree-of w) "name")))
                   (id (insert! "action_schedule" 'title (if (string=? name "") (string-append (workflow-folder w) "/" (workflow-name w)) name) 'repo_id (id-of repo) 'owner_id (hash-ref repo 'owner_id) 'workflow_id (workflow-name w) 'workflow_directory (workflow-folder w) 'trigger_user_id -2
                                'ref (string-append "refs/heads/" (hash-ref repo 'default_branch)) 'commit_sha commit 'event event 'event_payload "{\"action\":\"schedule\"}" 'content (string->utf8 (workflow-text w)) 'created at 'updated at)))
              (for-each (lambda (s) (insert! "action_schedule_spec" 'repo_id (id-of repo) 'schedule_id id 'next (or (next-time (car s) (cdr s) at) 0) 'prev 0 'spec (car s) 'time_zone (if (string=? (cdr s) "") #f (cdr s)) 'created at 'updated at)) (cdr p))))
          found))))))
(def (forget-schedules!* repo-id) (run! "DELETE FROM action_schedule_spec WHERE repo_id = ?" repo-id) (run! "DELETE FROM action_schedule WHERE repo_id = ?" repo-id))
(def (filter-map* f l) (let loop ((l l) (out [])) (if (null? l) (reverse out) (let (v (f (car l))) (loop (cdr l) (if v (cons v out) out))))))
(def (run-of-schedule schedule)
  (let (run (make-hash-table))
    (for-each (lambda (k) (hash-put! run k (hash-ref schedule k))) '(title repo_id owner_id workflow_id workflow_directory trigger_user_id ref commit_sha event event_payload))
    (hash-put! run 'trigger_event "schedule") (hash-put! run 'schedule_id (id-of schedule)) (hash-put! run 'workflow_source_commit #f)
    run))
(def (start-due!)
  (for-each
   (lambda (s)
     (let ((repo (repo-by-id (hash-ref s 'repo_id))) (schedule (row "SELECT * FROM action_schedule WHERE id = ?" (hash-ref s 'schedule_id))))
       (when (and repo schedule (runs-here? repo) (not (on? (hash-ref repo 'is_archived))) (not (member (hash-ref schedule 'workflow_id) (disabled-workflows repo))))
         (with-catch
          (lambda (e)
            (log-line "error: schedule of " (hash-ref schedule 'workflow_id) " in repository " (id-of repo) ": " (or (wrong-words e) (and (cron-fault? e) (cron-fault-words e)) (call-with-output-string (cut display-exception e <>))))
            (when (wrong-words e) (begin-run! (run-of-schedule schedule) repo "" [2 (wrong-words e)] #f)) ; so that somebody sees why it is off
            (when (or (wrong-words e) (cron-fault? e)) (switch-workflow! repo (hash-ref schedule 'workflow_id) #f))) ; it would go wrong each time
          (lambda ()
            (begin-run! (run-of-schedule schedule) repo (utf8->string (hash-ref schedule 'content)) #f #t)
            (run! "UPDATE action_schedule_spec SET prev = next, next = ?, updated = ? WHERE id = ?" (or (next-time (hash-ref s 'spec) (hash-ref s 'time_zone) (+ (now) 60)) 0) (now) (id-of s)))))))
   (rows "SELECT * FROM action_schedule_spec WHERE next <= ? AND next > 0 ORDER BY id" (now))))
(define-task! "start_schedule_tasks" #t "@every 1m" there?: actions-on? (lambda () (start-due!)))

;;; By hand

(defstruct not-started (kind words))        ; kind: missing (the workflow), ref, invalid, input: then the words are its name
(def (cannot-start kind . l) (raise (make-not-started kind (string-concatenate l))))
(def (whole-ref repo ref)                   ; as git reads a short name
  (let (known (lambda (r) (and (ref-name? r) (commit-id (repo-path repo) r) r)))
    (or (and (string-prefix? "refs/" ref) (known ref)) (known (string-append "refs/tags/" ref)) (known (string-append "refs/heads/" ref)) (cannot-start 'ref "reference '" ref "' does not exist"))))
(def (inputs-wanted tree)                   ; => (name . node) …, for `workflow_dispatch`
  (let* ((on (node-at tree "on")) (d (and on (eq? (node-kind on) 'map) (node-at on "workflow_dispatch"))) (in (and d (eq? (node-kind d) 'map) (node-at d "inputs")))) (if (and in (eq? (node-kind in) 'map)) (map (lambda (p) (cons (node-value (car p)) (cdr p))) (node-value in)) [])))
(def (input-field n key) (if (and n (eq? (node-kind n) 'map)) (node-text (node-at n key)) ""))
(def (start-by-hand! u repo ref name given) ; given: (lambda (input) …) => a text. => the run and the names of its jobs
  (let* ((ref (whole-ref repo ref)) (commit (commit-id (repo-path repo) ref)) (w (or (find (lambda (w) (string=? (workflow-name w) name)) (workflows-at repo commit)) (cannot-start 'missing "workflow not found"))) (path (string-append (workflow-folder w) "/" name)) (inputs (make-hash-table-string)) (typed (make-hash-table-string)))
    (with-catch
     (lambda (e) (if (wrong-words e) (cannot-start 'invalid (wrong-words e)) (raise e)))
     (lambda ()
       (let* ((tree (tree-of w)) (title (node-text (node-at tree "name"))) (jobs (node-at tree "jobs")))
         (for-each
          (lambda (p)
            (let* ((n (cdr p)) (v (given (car p))) (type (input-field n "type")) (v (cond ((string=? v "") (input-field n "default")) ((and (string=? type "boolean") (string=? v "on")) "true") (else v))))
              (if (string=? v "") (when (string=? (input-field n "required") "true") (cannot-start 'input (let (d (input-field n "description")) (if (string=? d "") (car p) d))))
                  (begin (hash-put! inputs (car p) v) (hash-put! typed (car p) (if (string=? type "boolean") (string=? v "true") v))))))
          (inputs-wanted tree))
         (when (> (hash-length inputs) (let (n (string->number (setting "actions.LIMIT_DISPATCH_INPUTS" "100"))) (if (exact-integer? n) n 100))) (cannot-start 'invalid "too many inputs"))
         (let* ((owner (user-by-id (hash-ref repo 'owner_id))) (c (make-call #f u #f 'all 'password owner repo 0 []))
                (payload (go-json (vector "inputs" (let (t (make-hash-table)) (hash-for-each (lambda (k v) (hash-put! t (string->symbol k) v)) inputs) t) "ref" ref "repository" (repo-json c repo 0) "sender" (plain-user u) "workflow" path)))
                (run (hash (title (if (string=? title "") path title)) (repo_id (id-of repo)) (owner_id (hash-ref repo 'owner_id)) (workflow_id name) (workflow_directory (workflow-folder w)) (trigger_user_id (id-of u)) (ref ref) (commit_sha commit) (workflow_source_commit #f) (event "workflow_dispatch") (event_payload payload) (trigger_event "workflow_dispatch"))))
           (values (begin-run! run repo (workflow-text w) #f #t inputs: typed) (if (and jobs (eq? (node-kind jobs) 'map)) (map (lambda (p) (node-value (car p))) (node-value jobs)) []))))))))
