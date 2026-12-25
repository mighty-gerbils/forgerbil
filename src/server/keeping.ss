;;; keeping.ss: the tasks done by themselves (services/cron/tasks_*.go) that this server has; the others of Forgejo have nothing to do
;;; here (archives and indexes aren't kept, keys are looked up when they are used) or aren't there yet.
(import (only-in "packages" packages-on? clean-packages!) (only-in "lfs" lfs-on? sweep-lfs!) :std/string/misc "../text/patterns"
        "../template/value" "settings" "helpers" "db" "git" "model" "reports" "tasks" (only-in "issue-write" id-of now) (only-in "pushes" seconds-of forget-old-branches!) "people-changes" (only-in "orgs" refusal?) (only-in "hook-sender" cleanup!))
(export #t)

(def (of-task name key default) (setting (string-append "cron." name "." key) default))
(def (older-than name default) (- (now) (seconds-of (of-task name "OLDER_THAN" default) (seconds-of default 86400))))
(def (arguments s) (filter (lambda (a) (not (string=? a ""))) (string-split s #\space)))
;; one after the other, so that the server has room for its visitors
(def (each-repo! use) (for-each (lambda (r) (let (repo (repo-by-id (id-of r))) (when (and repo (not (on? (hash-ref repo 'is_empty)))) (use repo (repo-path repo)) (thread-sleep! .05)))) (rows "SELECT id FROM repository ORDER BY id")))
(def (limit-of name default) (max 1 (seconds-of (of-task name "TIMEOUT" (string-append (number->string default) "s")) default)))

(define-task! "deleted_branches_cleanup" #t "@midnight" forget-old-branches! at-start?: #t)
(define-task! "cleanup_hook_task_table" #t "@midnight" cleanup!)
(define-task! "repo_health_check" #t "@midnight"
  (lambda ()
    (each-repo!
     (lambda (repo directory)
       (let-values (((code words) (run-git directory (append ["fsck"] (arguments (of-task "repo_health_check" "ARGS" ""))) #f all-of seconds: (limit-of "repo_health_check" 60))))
         (unless (eqv? code 0) (notice! (string-append "Repository health check failed, " (hash-ref repo 'owner_name) "/" (hash-ref repo 'name) ": " (ellipsis words 1000)) 1)))))))
(define-task! "git_gc_repos" #f "@every 72h"
  (lambda ()
    (each-repo!
     (lambda (repo directory)
       (let-values (((code words) (run-git directory (append ["gc"] (arguments (of-task "git_gc_repos" "ARGS" (setting "git.GC_ARGS" "")))) #f all-of seconds: (limit-of "git_gc_repos" 60))))
         (unless (eqv? code 0) (notice! (string-append "Repository garbage collection failed for " (hash-ref repo 'owner_name) "/" (hash-ref repo 'name) ": " (ellipsis words 1000)) 1)))))))
;; numbers that are kept beside what they count
(def counts
  '("repository SET num_watches = (SELECT count(*) FROM watch WHERE watch.repo_id = repository.id AND (watch_selection_issues = 1 OR watch_selection_pull_requests = 1 OR watch_selection_releases = 1)), num_stars = (SELECT count(*) FROM star WHERE star.repo_id = repository.id), num_forks = (SELECT count(*) FROM repository f WHERE f.fork_id = repository.id)"
    "repository SET num_issues = (SELECT count(*) FROM issue WHERE issue.repo_id = repository.id AND issue.is_pull = 0), num_closed_issues = (SELECT count(*) FROM issue WHERE issue.repo_id = repository.id AND issue.is_pull = 0 AND issue.is_closed = 1), num_pulls = (SELECT count(*) FROM issue WHERE issue.repo_id = repository.id AND issue.is_pull = 1), num_closed_pulls = (SELECT count(*) FROM issue WHERE issue.repo_id = repository.id AND issue.is_pull = 1 AND issue.is_closed = 1)"
    "label SET num_issues = (SELECT count(*) FROM issue_label WHERE issue_label.label_id = label.id), num_closed_issues = (SELECT count(*) FROM issue_label JOIN issue ON issue_label.issue_id = issue.id WHERE issue_label.label_id = label.id AND issue.is_closed = 1)"
    "issue SET num_comments = (SELECT count(*) FROM comment WHERE comment.issue_id = issue.id AND comment.type IN (0, 22))"))
(define-task! "check_repo_stats" #t "@midnight"
  (lambda ()
    (let (parts '(("repository" 100) ("label" 500) ("issue" 200))) ; some at a time: a query to SQLite stops everybody
      (for-each
       (lambda (sql)
         (let* ((table (car (string-split sql #\space))) (step (cadr (assoc table parts))) (most (or (value (string-append "SELECT max(id) FROM " table)) 0)))
           (let loop ((from 1)) (when (<= from most) (run! (string-append "UPDATE " sql " WHERE id >= ? AND id < ?") from (+ from step)) (thread-sleep! .01) (loop (+ from step))))))
       counts))
    (run! "UPDATE user SET num_repos = (SELECT count(*) FROM repository WHERE owner_id = user.id), num_stars = (SELECT count(*) FROM star WHERE star.uid = user.id), num_followers = (SELECT count(*) FROM follow WHERE follow_id = user.id), num_following = (SELECT count(*) FROM follow WHERE follow.user_id = user.id)")))
;; who never opened the link in their mail
(define-task! "delete_inactive_accounts" #f "@annually"
  (lambda ()
    (for-each (lambda (u) (with-catch (lambda (e) (unless (refusal? e) (raise e))) (lambda () (delete-account! u u #f))))
              (rows "SELECT * FROM user WHERE type = 0 AND is_active = 0 AND last_login_unix = 0 AND created_unix > 0 AND created_unix < ? ORDER BY id" (older-than "delete_inactive_accounts" "168h")))))
(when (lfs-on?) (define-task! "gc_lfs" #f "@every 24h" (lambda () (sweep-lfs! (older-than "gc_lfs" "168h") (- (now) (seconds-of (of-task "gc_lfs" "LAST_UPDATED_MORE_THAN_AGO" "72h") 259200))))))
(when (packages-on?) (define-task! "cleanup_packages" #t "@midnight" (lambda () (clean-packages! (older-than "cleanup_packages" "24h"))) at-start?: #t))
(define-task! "delete_old_system_notices" #f "@every 168h" (lambda () (run! "DELETE FROM notice WHERE created_unix < ?" (older-than "delete_old_system_notices" "8760h"))))
(when (moderation?) (define-task! "remove_resolved_reports" #f "@every 24h" (lambda () (let (kept (seconds-of (setting "moderation.KEEP_RESOLVED_REPORTS_FOR" "168h") 604800)) (when (> kept 0) (forget-resolved! (- (now) kept)))))))
