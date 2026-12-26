;;; tasks.ss: what is done by itself now and then (services/cron): each has a name of Forgejo's, and app.ini says in [cron.<name>] whether
;;; (ENABLED), when (SCHEDULE) and whether at the start too (RUN_AT_START). Other modules add theirs by define-task!.
(import "../text/lists" :std/string/misc "../text/patterns" "../template/value" "settings" "helpers" "db" "web")
(export define-task! run-task! tasks-shown task-names start-tasks! notice!)

;; there?: is the part of the server it belongs to switched on? on?: without a word in app.ini. schedule: #f when it only runs by hand
(defstruct task (name on? schedule at-start? there? thunk last next times status said running?) final: #t)
(def tasks [])
(def task-lock (make-mutex 'tasks))
(def (define-task! name on? schedule thunk at-start?: (at-start? #f) there?: (there? (lambda () #t))) (set! tasks (append tasks [(make-task name on? schedule at-start? there? thunk 0 0 0 "" "" #f)])))
(def (key t name) (string-append "cron." (task-name t) "." name))
(def (schedule-of t) (setting (key t "SCHEDULE") (task-schedule t)))
(def (here? t) ((task-there? t)))         ; asked when app.ini is read, which it isn't yet when a task is defined
(def (enabled? t) (and (task-schedule t) (here? t) (setting-on? (key t "ENABLED") (or (task-on? t) (setting-on? "cron.ENABLED" #f)))))

;; for administrators to read: /admin/notices. Type 2: about something done by itself
(def (notice! words (type 2)) (run! "INSERT INTO notice (type, description, created_unix) VALUES (?, ?, ?)" type words (current-seconds)))

;; "@midnight", "@every 72h", "@every 1h30m" … or five or six fields of numbers and stars. => when next after a time, or #f
(def (next-time s from)
  (let* ((s (string-trim s)) (day 86400) (every (rx-find "^@every\\s+((?:[0-9]+[hms])+)$" s)) (low (string-downcase s)))
    (cond
     (every (let loop ((rest (cadr every)) (sum 0))
              (let (m (rx-find "^([0-9]+)([hms])(.*)$" rest))
                (if m (loop (cadddr m) (+ sum (* (string->number (cadr m)) (cdr (assoc (caddr m) '(("h" . 3600) ("m" . 60) ("s" . 1))))))) (+ from (max 60 sum))))))
     ((member low '("@midnight" "@daily")) (* day (+ 1 (quotient from day)))) ((string=? low "@hourly") (* 3600 (+ 1 (quotient from 3600))))
     ((string=? low "@weekly") (next-fitting '(#f (0) (0) #f #f (0)) from)) ((string=? low "@monthly") (next-fitting '(#f (0) (0) (1) #f #f) from)) ((member low '("@annually" "@yearly")) (next-fitting '(#f (0) (0) (1) (1) #f) from))
     (else (let* ((l (filter (lambda (x) (not (string=? x ""))) (rx-split "\\s+" s))) (l (if (= (length l) 5) (cons "0" l) l)))
             (and (= (length l) 6) (let (fields (map field-numbers l '((0 . 59) (0 . 59) (0 . 23) (1 . 31) (1 . 12) (0 . 6)))) (and (andmap (lambda (f) (not (eq? f 'wrong))) fields) (next-fitting (cons #f (cdr fields)) from)))))))))
;; "*", "*/10", "1,2", "1-5" => the numbers, #f for any
(def (field-numbers s range)
  (let* ((low (car range)) (high (cdr range))
         (one (lambda (p) (let (m (rx-find "^(?:\\*|([0-9]{1,2})(?:-([0-9]{1,2}))?)(?:/([0-9]{1,2}))?$" p))
                            (and m (let* ((a (if (cadr m) (string->number (cadr m)) low)) (b (cond ((caddr m) => string->number) ((and (cadr m) (not (cadddr m))) a) (else high))) (step (if (cadddr m) (max 1 (string->number (cadddr m))) 1)))
                                     (and (<= low a b high) (let loop ((n a)) (if (> n b) [] (cons n (loop (+ n step)))))))))))
         (l (map one (string-split s #\,))))
    (cond ((member s '("*" "?")) #f) ((andmap pair? l) (append-all l)) (else 'wrong))))
;; minute by minute is too slow for a year: days first
(def (next-fitting fields from)
  (let ((minutes (list-ref fields 1)) (hours (list-ref fields 2)) (days (list-ref fields 3)) (months (list-ref fields 4)) (weekdays (list-ref fields 5)) (in? (lambda (n l) (or (not l) (memv n l)))))
    (let loop ((day (quotient from 86400)) (left 1500))
      (and (> left 0)
           (let-values (((month date) (month-and-day day)))
             (or (and (in? month months) (in? date days) (in? (modulo (+ day 4) 7) weekdays)
                      (let inside ((minute 0)) (and (< minute 1440) (let (at (+ (* 86400 day) (* 60 minute))) (if (and (> at from) (in? (quotient minute 60) hours) (in? (modulo minute 60) minutes)) at (inside (+ minute 1)))))))
                 (loop (+ day 1) (- left 1))))))))
(def (month-and-day day)                    ; of days since 1970
  (let* ((z (+ day 719468)) (era (quotient z 146097)) (doe (- z (* era 146097))) (yoe (quotient (- doe (quotient doe 1460) (- (quotient doe 36524)) (quotient doe 146096)) 365)) (doy (- doe (- (+ (* 365 yoe) (quotient yoe 4)) (quotient yoe 100)))) (mp (quotient (+ (* 5 doy) 2) 153)))
    (values (if (< mp 10) (+ mp 3) (- mp 9)) (+ 1 (- doy (quotient (+ (* 153 mp) 2) 5))))))

(def (task-by name) (find (lambda (t) (string=? (task-name t) name)) tasks))
(def (listed) (filter (lambda (t) (and (task-schedule t) (here? t))) tasks))
(def (task-names) (map task-name (listed)))
;; in a thread of its own; one that runs already isn't started again. => is there such a task
(def (run-task! name)
  (let (t (task-by name))
    (and t (here? t)
         (begin
           (when (with-lock task-lock (lambda () (and (not (task-running? t)) (begin (set! (task-running? t) #t) #t))))
             (spawn (lambda ()
                      (set! (task-last t) (current-seconds)) (set! (task-times t) (+ 1 (task-times t)))
                      (with-catch
                       (lambda (e)
                         (let (words (call-with-output-string (cut display-exception e <>)))
                           (set! (task-status t) "error") (set! (task-said t) words) (log-line "error: task " name ": " words)
                           (with-catch void (lambda () (notice! (string-append "Task " name ": " words))))))
                       (lambda () (patiently 120 (task-thunk t)) (set! (task-status t) "finished") (set! (task-said t) "")
                               (when (setting-on? (key t "NOTICE_ON_SUCCESS") #f) (notice! (string-append "Cron: " name " has finished")))))
                      (set! (task-running? t) #f))))
           #t))))
(def (start-tasks!)
  (let (now (current-seconds))
    (for-each
     (lambda (t)
       (when (enabled? t)
         (let (next (next-time (schedule-of t) now))
           (unless next (log-line "error: [cron." (task-name t) "] SCHEDULE can't be read: " (schedule-of t)))
           (set! (task-next t) (or next 0)))
         (when (setting-on? (key t "RUN_AT_START") (task-at-start? t)) (run-task! (task-name t)))))
     tasks)
    (spawn (lambda ()
             (let loop ()
               (thread-sleep! 20)
               (let (now (current-seconds))
                 (for-each (lambda (t) (when (and (> (task-next t) 0) (<= (task-next t) now)) (set! (task-next t) (or (next-time (schedule-of t) now) 0)) (run-task! (task-name t)))) tasks))
               (loop))))))
(def never (make-moment -62135596800 "+0000"))
;; also those that are off: they can be started by hand. As Forgejo lists them, one that is new to us last
(def places '("update_mirrors" "repo_health_check" "check_repo_stats" "sync_external_users" "deleted_branches_cleanup" "update_migration_poster_id" "cleanup_hook_task_table" "cleanup_packages" "delete_inactive_accounts" "git_gc_repos" "reinit_missing_repos" "delete_old_actions"
              "delete_old_system_notices" "gc_lfs" "remove_resolved_reports" "rebuild_access_table" "stop_zombie_tasks" "stop_endless_tasks" "cancel_abandoned_jobs" "transfer_lingering_logs" "start_schedule_tasks" "cleanup_actions" "cleanup_offline_runners" "actions_action_user"))
(def (tasks-shown)
  (let (place (lambda (t) (let (l (member (task-name t) places)) (if l (- (length places) (length l)) (length places)))))
    (map (lambda (t) (new-object 'TaskTableRow 'Name (task-name t) 'Spec (if (enabled? t) (schedule-of t) "-") 'Next (if (and (enabled? t) (> (task-next t) 0)) (make-moment (task-next t) "+0000") 0) 'Prev (if (zero? (task-last t)) never (make-moment (task-last t) "+0000")) 'ExecTimes (task-times t) 'Status (task-status t) 'FormatLastMessage (lambda _ (task-said t))))
         (list-sort (lambda (a b) (< (place a) (place b))) (listed)))))
