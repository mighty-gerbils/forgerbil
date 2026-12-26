;;; keeping.ss: the tasks done by themselves (services/cron/tasks_*.go) that this server has. The others of Forgejo have nothing to do
;;; here (archives, indexes and made-up pictures aren't kept, keys are looked up when they are used, nobody outside is asked for news), or do
;;; harm: delete_missing_repos would delete every row when a disk isn't mounted.
(import (only-in "packages" packages-on? clean-packages!) (only-in "lfs" lfs-on? sweep-lfs!) (only-in "repositories" folder-names with-folder-aside new-folder! finish-folder! shown? tags-known!) (only-in "repo" after-push ref-commit) (only-in "storage" area-folder) (only-in "web" log-line) :std/string/misc "../text/patterns"
        "../template/value" "settings" "helpers" "db" "git" "model" "reports" "tasks" (only-in "issue-write" id-of now) (only-in "pushes" seconds-of forget-old-branches! tag-facts) "people-changes" (only-in "orgs" refusal? recalculate!) (only-in "hook-sender" cleanup!))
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
    "label SET num_issues = (SELECT count(*) FROM issue_label WHERE issue_label.label_id = label.id), num_closed_issues = (SELECT count(*) FROM issue_label JOIN issue ON issue_label.issue_id = issue.id WHERE issue_label.label_id = label.id AND issue.is_closed = 1)"
    "issue SET num_comments = (SELECT count(*) FROM comment WHERE comment.issue_id = issue.id AND comment.type IN (0, 22))"
    "user SET num_repos = (SELECT count(*) FROM repository WHERE owner_id = user.id), num_stars = (SELECT count(*) FROM star WHERE star.uid = user.id), num_followers = (SELECT count(*) FROM follow WHERE follow_id = user.id), num_following = (SELECT count(*) FROM follow WHERE follow.user_id = user.id)"))
(define-task! "check_repo_stats" #t "@midnight"
  (lambda ()
    (let (parts '(("repository" 100) ("label" 500) ("issue" 200) ("user" 200))) ; some at a time: a query to SQLite stops everybody
      (for-each
       (lambda (sql)
         (let* ((table (car (string-split sql #\space))) (step (cadr (assoc table parts))) (most (or (value (string-append "SELECT max(id) FROM " table)) 0)))
           (let loop ((from 1)) (when (<= from most) (run! (string-append "UPDATE " sql " WHERE id >= ? AND id < ?") from (+ from step)) (thread-sleep! .01) (loop (+ from step))))))
       counts))))
;; At the start, when nobody is at work yet: what a server that was killed left. Uploads that were never finished go. Folders of repositories
;; are only told of: one that was moved aside may be all there is of it
(def (look-for-leftovers!)
  (for-each
   (lambda (folder)
     (for-each (lambda (n) (let (p (string-append folder "/" n)) (when (rx-find "^[0-9a-f]{32}$" n) (with-catch void (lambda () (when (eq? (file-info-type (file-info p #f)) 'regular) (delete-file p)))))))
               (folder-names folder)))
   (filter-map (lambda (area) (let (f (area-folder area)) (and f (string-append f "/tmp")))) '("lfs" "packages")))
  (for-each (lambda (n) (when (rx-find "^\\.forgerbil-(new|gone)-" n) (log-line "warning: a change of a repository was cut short, and its folder is still there. If nothing is missing, it can go: " (repositories) "/" n)))
            (folder-names (repositories))))
;; who never opened the link in their mail
(define-task! "delete_inactive_accounts" #f "@annually"
  (lambda ()
    (for-each (lambda (u) (with-catch (lambda (e) (unless (refusal? e) (raise e))) (lambda () (delete-account! u u #f))))
              (rows "SELECT * FROM user WHERE type = 0 AND is_active = 0 AND last_login_unix = 0 AND created_unix > 0 AND created_unix < ? ORDER BY id" (older-than "delete_inactive_accounts" "168h")))))
(define-task! "gc_lfs" #f "@every 24h" there?: lfs-on? (lambda () (sweep-lfs! (older-than "gc_lfs" "168h") (- (now) (seconds-of (of-task "gc_lfs" "LAST_UPDATED_MORE_THAN_AGO" "72h") 259200)))))
(define-task! "cleanup_packages" #t "@midnight" (lambda () (clean-packages! (older-than "cleanup_packages" "24h"))) at-start?: #t there?: packages-on?)
(define-task! "delete_old_system_notices" #f "@every 168h" (lambda () (run! "DELETE FROM notice WHERE created_unix < ?" (older-than "delete_old_system_notices" "8760h"))))
(define-task! "remove_resolved_reports" #f "@every 24h" there?: moderation? (lambda () (let (kept (seconds-of (setting "moderation.KEEP_RESOLVED_REPORTS_FOR" "168h") 604800)) (when (> kept 0) (forget-resolved! (- (now) kept))))))
;; what the feeds are made of. Some at a time, as each query stops everybody
(define-task! "delete_old_actions" #f "@every 168h"
  (lambda ()
    (let (before (older-than "delete_old_actions" "8760h"))
      (when (< before (now))
        (let loop ()
          (when (value "SELECT id FROM action WHERE created_unix < ? LIMIT 1" before)
            (run! "DELETE FROM action WHERE id IN (SELECT id FROM action WHERE created_unix < ? ORDER BY created_unix, id LIMIT 500)" before) (thread-sleep! .01) (loop)))))))
;; what collaborators and teams may do, worked out anew
(define-task! "rebuild_access_table" #f "@annually"
  (lambda () (for-each (lambda (r) (in-transaction (lambda () (recalculate! (id-of r)))) (thread-sleep! .01)) (rows "SELECT id FROM repository ORDER BY id"))))
;; an empty folder for each repository that has none. Not when all are missing: then it is the disk that isn't there
(define-task! "reinit_missing_repos" #f "@every 72h"
  (lambda ()
    (let* ((ids (map id-of (rows "SELECT id FROM repository WHERE status = 0 ORDER BY id"))) (missing (filter (lambda (id) (let (repo (repo-by-id id)) (and repo (not (file-exists? (repo-path repo)))))) ids)))
      (when (and (= (length missing) (length ids)) (> (length ids) 1)) (error "no repository's folder is there: is the disk with them mounted?" (repositories)))
      (for-each
       (lambda (id)
         (let (repo (repo-by-id id))
           (when repo
             (let ((name (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name))) (place (repo-path repo)))
               (with-catch
                (lambda (e) (notice! (string-append "The missing folder of " name " could not be made: " (call-with-output-string (cut display-exception e <>))) 1))
                (lambda ()
                  (with-folder-aside
                   (lambda (aside)
                     (new-folder! aside (text (hash-ref repo 'object_format_name)) (text (hash-ref repo 'default_branch))) (finish-folder! aside (shown? (on? (hash-ref repo 'is_private)) (user-by-id (hash-ref repo 'owner_id))))
                     (create-directory* (path-directory place)) (unless (file-exists? place) (rename-file aside place) (log-line "warning: the repository " name " had no folder, and has an empty one now"))))))))))
       missing))))
;; By hand only: the rows of branches and tags made as git has them. Of a repository in which git shows nothing nothing is changed: it may be broken
(def (each-with-refs! use) (each-repo! (lambda (repo directory) (let (refs (if (file-exists? directory) (all-refs directory) [])) (unless (null? refs) (use repo directory refs))))))
(define-task! "sync_repo_branches" #f #f
  (lambda ()
    (each-with-refs!
     (lambda (repo directory refs)
       (let ((in-git (map (lambda (n) (cons n (ref-commit refs (string-append "refs/heads/" n)))) (ref-names refs "refs/heads/"))) (known (map (lambda (r) (cons (hash-ref r 'name) (hash-ref r 'commit_id))) (rows "SELECT name, commit_id FROM branch WHERE repo_id = ? AND is_deleted = 0" (id-of repo)))))
         (unless (or (null? in-git) (and (= (length in-git) (length known)) (andmap (cut member <> known) in-git)))
           (in-transaction (lambda () (after-push repo (hash (id 0))) (run! "UPDATE repository SET updated_unix = ? WHERE id = ?" (hash-ref repo 'updated_unix) (id-of repo))))))))))
(define-task! "sync_repo_tags" #f #f
  (lambda ()
    (each-with-refs!
     (lambda (repo directory refs)
       (for-each
        (lambda (r)
          (let* ((ref (string-append "refs/tags/" (hash-ref r 'tag_name))) (id (ref-commit refs ref)))
            (cond ((not id) (if (on? (hash-ref r 'is_tag)) (run! "DELETE FROM release WHERE id = ?" (id-of r)) (run! "UPDATE release SET is_draft = 1, num_commits = 0, sha1 = '' WHERE id = ?" (id-of r))))
                  ((not (string=? id (text (hash-ref r 'sha1)))) (when (read-commit directory id) (let-values (((words author at count _) (tag-facts directory ref id))) (run! "UPDATE release SET sha1 = ?, created_unix = ?, num_commits = ? WHERE id = ?" id at count (id-of r))))))))
        (rows "SELECT id, tag_name, sha1, is_tag FROM release WHERE repo_id = ? AND is_draft = 0" (id-of repo)))
       (tags-known! repo)))))
