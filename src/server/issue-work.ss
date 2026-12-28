;;; issue-work.ss: what an issue waits for, and the time spent on it: dependencies, stopwatches, times written down by hand
;;; (models/issues/{dependency,stopwatch,tracked_time}.go, routers/web/repo/issue_{dependency,timetrack,stopwatch}.go). First the rows:
;;; who calls these has checked that somebody may, and is in a transaction. Then the forms.
(import "../text/patterns"
        (only-in "locale" tr-text) "../template/value" "settings" "helpers" "db" "model" "web" "issues" "issue-view" "issue-write" "issue-forms")
(export #t)

;;; What may be done where

(def (dependencies-on? repo) (and (setting-on? "service.ENABLE_ISSUE_DEPENDENCIES" #t) (memv 2 (repo-units repo)) (config-on? (unit-config repo 2) 'EnableDependencies #t)))

;;; Dependencies: issue waits for the other

(def (waits? issue other) (and (value "SELECT id FROM issue_dependency WHERE issue_id = ? AND dependency_id = ? LIMIT 1" (id-of issue) (id-of other)) #t))
;; => #t, or why not: exists, circular, same
(def (depend! u issue other)
  (cond ((eqv? (id-of issue) (id-of other)) 'same) ((waits? issue other) 'exists) ((waits? other issue) 'circular)
        (else (insert! "issue_dependency" 'user_id (id-of u) 'issue_id (id-of issue) 'dependency_id (id-of other) 'created_unix (now) 'updated_unix (now))
              (tell-both! u issue other 19) #t)))
(def (undepend! u issue other from: (from issue)) ; from: where it was taken away, which is told first. => was there one
  (and (waits? issue other)
       (begin (run! "DELETE FROM issue_dependency WHERE issue_id = ? AND dependency_id = ?" (id-of issue) (id-of other))
              (tell-both! u from (if (eq? from issue) other issue) 20) #t)))
(def (tell-both! u a b type)
  (let (say (lambda (i about) (add-comment! u (repo-by-id (hash-ref i 'repo_id)) i type 'dependent_issue_id (id-of about))))
    (say a b) (say b a)))

;;; Time

(def (stopwatch-of u i) (row "SELECT * FROM stopwatch WHERE user_id = ? AND issue_id = ?" (id-of u) (id-of i)))
(def (start-watch! u repo i)                ; one runs at a time: any other stops, and its time is kept
  (for-each (lambda (w) (let (other (issue-by-id (hash-ref w 'issue_id))) (if other (stop-watch! u (repo-by-id (hash-ref other 'repo_id)) other) (run! "DELETE FROM stopwatch WHERE id = ?" (id-of w)))))
            (rows "SELECT * FROM stopwatch WHERE user_id = ?" (id-of u)))
  (insert! "stopwatch" 'issue_id (id-of i) 'user_id (id-of u) 'created_unix (now))
  (add-comment! u repo i 12))
(def (cancel-watch! u repo i)
  (let (w (stopwatch-of u i)) (when w (run! "DELETE FROM stopwatch WHERE id = ?" (id-of w)) (add-comment! u repo i 15))))
(def (bar seconds) (string-append "|" (number->string seconds))) ; how a comment keeps a time
(def (add-time! u repo i seconds (at (now))) ; => its id
  (let (id (insert! "tracked_time" 'issue_id (id-of i) 'user_id (id-of u) 'created_unix at 'time seconds 'deleted 0))
    (add-comment! u repo i 14 'content (bar seconds) 'time_id id)
    id))
(def (time-by-id id) (row "SELECT * FROM tracked_time WHERE id = ?" id))
(def (delete-time! repo i t)                ; the comment is in the name of whose time it was, as in Forgejo
  (run! "UPDATE tracked_time SET deleted = ? WHERE id = ?" 1 (id-of t))
  (add-comment! (or (user-by-id (hash-ref t 'user_id)) (hash (id -1))) repo i 26 'content (bar (hash-ref t 'time))))
(def (forget-times! u repo i)               ; all of theirs on this issue. => were there any
  (let (all (or (value "SELECT sum(time) FROM tracked_time WHERE issue_id = ? AND user_id = ? AND deleted = FALSE" (id-of i) (id-of u)) 0))
    (and (> all 0)
         (begin (run! "UPDATE tracked_time SET deleted = ? WHERE issue_id = ? AND user_id = ? AND deleted = FALSE" 1 (id-of i) (id-of u))
                (add-comment! u repo i 26 'content (bar all)) #t))))

;;; Forms: /<owner>/<repo>/issues/N/…, also below pulls

(def (back-to repo i) (redirect (link-to-issue repo i)))
(def (number-in form name) (let (s (go-text (form-value form name))) (if (rx-find "^[0-9]{1,15}$" s) (string->number s) 0)))
(define-action! "dependency"
  (lambda (rq u repo o mode directory i form rest)
    (def (no key) (flash! rq "error" (tr-text (string-append "repo.issues.dependency.add_error_" key))) (back-to repo i))
    (cond
     ((not (and (dependencies-on? repo) (write? mode repo i))) (plain 403 "CanCreateIssueDependencies\n"))
     ((equal? rest '("add"))
      (let* ((other (issue-by-id (number-in form "newDependency"))) (there (and other (repo-by-id (hash-ref other 'repo_id)))) (here? (and there (eqv? (id-of there) (id-of repo)))))
        (cond
         ((not there) (no "dep_issue_not_exist"))
         ((and (not here?) (not (setting-on? "service.ALLOW_CROSS_REPOSITORY_DEPENDENCIES" #t))) (no "dep_not_same_repo"))
         ((not (may-read? u there (pull? other))) (no "dep_issue_not_exist")) ; the same as if there were none
         (else (case (depend! u i other) ((same) (no "same_issue")) ((exists) (no "dep_exists")) ((circular) (no "cannot_create_circular")) (else (back-to repo i)))))))
     ((equal? rest '("delete"))
      (let* ((other (issue-by-id (number-in form "removeDependencyID"))) (way (go-text (form-value form "dependencyType"))))
        (cond
         ((not (member way '("blockedBy" "blocking"))) (plain 400 "GetDependencyType\n"))
         ;; one in another repository is changed too, and gets a line: who can't read it changes nothing there, and what waits is its writers' to say
         ((not (let (there (and other (repo-by-id (hash-ref other 'repo_id)))) (and there (can? (mode-of u (id-of there)) there (if (pull? other) 3 2) (if (string=? way "blocking") 2 1))))) (no "dep_not_exist"))
         ((if (string=? way "blockedBy") (undepend! u i other) (undepend! u other i from: i)) (back-to repo i))
         (else (no "dep_not_exist")))))
     (else (not-found rq)))))
(define-action! "times"
  (lambda (rq u repo o mode directory i form rest)
    (cond
     ((not (may-track? u repo i mode)) (not-found rq))
     ((equal? rest '("add"))
      (let (seconds (+ (* 3600 (number-in form "hours")) (* 60 (number-in form "minutes"))))
        (cond ((<= seconds 0) (flash! rq "error" (tr-text "repo.issues.add_time_sum_to_small"))) ((> seconds 315360000) (flash! rq "error" "This is more than ten years.")) (else (add-time! u repo i seconds)))
        (back-to repo i)))
     ((equal? rest '("stopwatch" "toggle"))
      (if (stopwatch-of u i) (stop-watch! u repo i) (begin (start-watch! u repo i) (flash! rq "success" (tr-text "repo.issues.tracker_auto_close"))))
      (back-to repo i))
     ((equal? rest '("stopwatch" "cancel")) (cancel-watch! u repo i) (back-to repo i))
     ((and (= (length rest) 2) (string=? (cadr rest) "delete"))
      (let (t (time-by-id (let (s (car rest)) (if (rx-find "^[0-9]{1,15}$" s) (string->number s) 0))))
        (cond ((or (not t) (on? (hash-ref t 'deleted)) (not (eqv? (hash-ref t 'issue_id) (id-of i)))) (not-found rq))
              ((not (or (eqv? (hash-ref t 'user_id) (id-of u)) (on? (hash-ref u 'is_admin)))) (plain 403 "not allowed\n"))
              (else (delete-time! repo i t) (flash! rq "success" (tr-text "repo.issues.del_time_history" (seconds->text (hash-ref t 'time)))) (back-to repo i)))))
     (else (not-found rq)))))
