;;; action-told.ss: who is told how a workflow goes: webhooks (services/webhook/notifier.go: action_run_…, workflow_run_…, workflow_job_…)
;;; and, by mail, whoever started one whose job failed (services/mailer/mail_actions.go). action-runs.ss says what has moved, inside the
;;; transaction of the change; hooks' rows are written there, mails afterwards.
(import :std/string/misc
        "../template/value" "settings" "locale" "helpers" "db" "model" (only-in "web" log-line) (only-in "api" make-call) (only-in "api-objects" outward) (only-in "api-admin" plain-words) (only-in "issue-write" id-of) "webhooks" (only-in "mail" spoken-for mail-on? send-mail! written letter-name)
        (only-in "action-runs" listen-runs! status-name over? run-by-id job-by-id run-link doer-of seconds-taken time-text) (only-in "action-pages" job-link full-link) (only-in "api-actions" run-json job-json))
(export #t)

(def (tell-hooks! repo events)              ; events: (kind . a thunk for what is said) …
  (unless (webhooks-off?)
    (attempt
     (lambda ()
       (let (hooks (listening repo))
         (when (pair? hooks)
           (for-each (lambda (event)
                       (let (l (filter (lambda (h) (wants? (events-of h) (car event))) hooks))
                         (when (pair? l) (let (payload (indented-json ((cdr event)) 2)) (for-each (lambda (h) (add-task! (id-of h) (car event) payload)) l)))))
                     events))))
     (lambda (e) (log-line "error: webhooks weren't told of a workflow in repository " (id-of repo) ": " (call-with-output-string (cut display-exception e <>)))))))
(def (kind-of what status) (string->symbol (string-append what (status-name status))))
;; as the repository's owner may see it: that is who hooks belong to
(def (moved! what r before)
  (let* ((run? (memq what '(run run-new))) (run (if run? r (run-by-id (hash-ref r 'run_id)))) (repo (and run (repo-by-id (hash-ref run 'repo_id)))) (status (hash-ref r 'status)) (done? (over? status)) (new? (memq what '(run-new job-new))))
    (when (and repo (not (eqv? status 0)))
      (let* ((owner (user-by-id (hash-ref repo 'owner_id))) (c (make-call #f owner #f 'all 'password owner repo 4 [])) (said (lambda () (parameterize ((outward owner)) (run-json c run repo)))))
        (tell-hooks! repo
          (if run?
              (append (if done? [(cons (if (eqv? status 1) 'action_run_success 'action_run_failure) (lambda () (vector "action" (if (eqv? status 1) "success" "failure") "run" (said) "prior_status" (status-name before))))] [])
                      [(cons (kind-of "workflow_run_" status) (lambda () (vector "action" (cond (new? "new_run_attempt") (done? "run_completed") (else "run_status_changed")) "run" (said))))])
              [(cons (kind-of "workflow_job_" status) (lambda () (vector "action" (cond (new? "new_job_attempt") (done? "job_completed") (else "job_status_changed")) "job" (job-json r) "run" (said))))])))
      (when (and (not run?) (eqv? status 2) (on? (hash-ref run 'notify_email)) (mail-on?) (setting-on? "service.ENABLE_NOTIFY_MAIL" #f))
        (let (id (id-of r)) (after-commit! (lambda () (spawn (lambda () (with-catch (lambda (e) (log-line "error: a mail about a failed job wasn't written: " (call-with-output-string (cut display-exception e <>)))) (lambda () (failure-letter! id))))))))))))
(listen-runs! moved!)

(def (failure-letter! id)
  (let* ((job (job-by-id id)) (run (and job (run-by-id (hash-ref job 'run_id)))) (repo (and run (repo-by-id (hash-ref run 'repo_id)))) (owner (and repo (user-by-id (hash-ref repo 'owner_id)))) (u (and run (doer-of run))) (u (if (and u (> (id-of u) 0)) u owner)))
    (when (and u (not (string=? (text (hash-ref u 'email)) "")) (not (equal? (hash-ref u 'email_notifications_preference) "disabled"))
               (or (eqv? (id-of u) (id-of owner)) (and (on? (hash-ref u 'is_active)) (not (on? (hash-ref u 'prohibit_login))) (can? (access-mode u owner repo) repo 10 1))))
     (spoken-for u (lambda ()
      (let* ((full (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name))) (name (text (hash-ref job 'name))) (link (full-link (job-link repo run job))) (subject (string-append "[" full "] " (plain-words (tr-text "mail.actions.job_failure_subject" name)))))
        (send-mail! (letter-name u (hash-ref u 'email)) subject
          (written "actions/job_failure" 'Link link
            'Job (new-object 'ActionRunJob 'Name name 'Duration (time-text (seconds-taken job)) 'Stopped (new-object 'TimeStamp 'Format (lambda (_) (let-values (((day time zone) (moment-parts (or (hash-ref job 'stopped) 0)))) (string-append day " " time " " (substring zone 0 3) ":" (substring zone (- (string-length zone) 2) (string-length zone))))))
              'Run (new-object 'ActionRun 'Title (text (hash-ref run 'title)) 'HTMLURL (full-link (run-link repo run)) 'Repo (new-object 'Repository 'FullName full 'HTMLURL (full-link (repo-link repo))))))
          subject)))))))
