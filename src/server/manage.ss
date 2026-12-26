;;; manage.ss: `forgerbil manager …`: the shell tells the server that runs to stop, to start again, to look at its templates anew, to finish what
;;; waits, or asks what it does (cmd/manager.go, routers/private/manager*.go). By HTTP at /api/internal/manager/…, as with Forgejo: a SECURITY
;;; BOUNDARY: only who knows INTERNAL_TOKEN, which is in app.ini, gets an answer.
(import :std/encoding/json :std/string/misc "../text/patterns" "../template/value" "settings" "helpers" "db" "web" "outside" (only-in "password" same?) (only-in "pushes" later) (only-in "stopping" requests stop!)
        (only-in "action-events" soon!) (only-in "letters" after-letters) (only-in "mail" after-mails mail-templates mail-on? send-mail!) (only-in "hook-sender" hooks-waiting) (only-in "mirrors" mirrors-at-rest?) "command-line")
(export manager-call mail-call manager-command ask)


;; waits until ready? says yes. => #f when that takes longer than `until`
(def (wait-for ready? until) (let loop () (cond ((ready?) #t) ((> (time->seconds (current-time)) until) #f) (else (thread-sleep! 0.05) (loop)))))
(def (soon seconds) (+ (time->seconds (current-time)) seconds))

;; What was put in a line before this is done when it comes back: pushes and workflows first, they write letters. => what isn't done in time
(def (flush! seconds)
  (let ((until (soon seconds)) (passed (lambda (put!) (let (done? #f) (put! (lambda () (set! done? #t))) (lambda () done?)))))
    (def (each l) (filter-map (lambda (p) (and (not (wait-for ((cadr p)) until)) (car p))) l))
    (each [["after pushes" (lambda () (passed later))] ["workflows" (lambda () (passed soon!))] ["letters" (lambda () (passed after-letters))] ["mails" (lambda () (passed after-mails))]
           ["webhooks" (lambda () (lambda () (let (h (hooks-waiting)) (and (zero? (car h)) (zero? (cdr h))))))] ["mirrors" (lambda () mirrors-at-rest?)]])))

;; the way a signal goes, in stopping.ss: what is under way is finished first
(def (end! again?) (stop! again? (max 5 (min 3600 (/ (or (parse-duration (setting "server.GRACEFUL_HAMMER_TIME" "60s")) 60000000000) 1000000000)))))

;;; Asked by the shell

(def (reload-templates!)
  (for-each (lambda (set) (with-lock (slot-ref set 'lock) (lambda () (for-each (lambda (table) (let (t (slot-ref set table)) (for-each (lambda (k) (hash-remove! t k)) (hash-keys t)))) '(ready compiled outs trees))))) [templates mail-templates]))
(def (threads) (map (lambda (t) (let (n (thread-name t)) (if (symbol? n) (symbol->string n) "a thread"))) (vector->list (thread-group->thread-vector (thread-thread-group (current-thread))))))
;; => ((number type description since) …): requests, then the threads of each name together
(def (processes no-system?)
  (let (counted (make-hash-table-string))
    (for-each (lambda (name) (hash-update! counted name (cut + <> 1) 0)) (threads))
    (append (map (lambda (r) [(number->string (car r)) "request" (string-append (cadr r) " /" (string-join (caddr r) "/")) (rfc3339 (cdddr r))]) (list-sort (lambda (a b) (< (car a) (car b))) (requests)))
            (if no-system? [] (map (lambda (name) (let (n (hash-ref counted name)) ["" "system" (if (> n 1) (string-append name " * " (number->string n)) name) ""])) (list-sort string<? (hash-keys counted)))))))
(def (processes-answer rq)
  (let* ((on? (lambda (name) (member (query rq name) '("true" "1" "on")))) (l (processes (on? "no-system"))) (n (length (threads))))
    (if (on? "json")
      (make-answer 200 '(("Content-Type" . "application/json; charset=utf-8"))
        (string->utf8 (go-json (go-map 'TotalNumberOfGoroutines n 'TotalNumberOfProcesses (length l) 'Processes (map (lambda (p) (go-map 'PID (car p) 'ParentPID "" 'Description (caddr p) 'Start (cadddr p) 'Type (cadr p))) l)))))
      (plain 200 (string-append (if (on? "stacktraces") (string-append "Total Number of Goroutines: " (number->string n) "\n") "") "Total Number of Processes: " (number->string (length l)) "\n"
                                (string-join (map (lambda (p) (string-append "  + PID: " (car p) "\tType: " (cadr p) "\n  | Description: " (caddr p) "\n" (if (string=? (cadddr p) "") "" (string-append "  | Start:       " (cadddr p) "\n")))) l) "  | \n"))))))
(def (told status words) (make-answer status '(("Content-Type" . "application/json; charset=utf-8")) (string->utf8 (go-json (go-map 'user_msg words)))))
(def (flush-answer rq)
  (let* ((t (with-catch false (lambda () (string->json (utf8->string (read-body rq 4096)) (JSONReadOptions object-as-hash: #t))))) (of (lambda (k usual) (if (hash-table? t) (hash-ref t k usual) usual))) (ns (of "Timeout" 60000000000)) (seconds (min 3000 (/ (if (and (exact-integer? ns) (> ns 0)) ns 60000000000) 1000000000))))
    (if (eq? (of "NonBlocking" #f) #t)
      (begin (spawn (lambda () (let (left (flush! seconds)) (when (pair? left) (log-line "warning: flushing took too long, this is left: " (string-join left ", ")))))) (told 202 "Flushing"))
      (let (left (flush! seconds)) (if (null? left) (plain 200 "success") (told 408 (string-append "not done in time: " (string-join left ", "))))))))
;; everything here asks this first
(def (known? rq) (let ((token (secret-setting "security.INTERNAL_TOKEN")) (given (or (header rq "Authorization") ""))) (and (not (string=? token "")) (string-prefix? "Bearer " given) (same? (substring given 7 (string-length given)) token))))
;; a mail to everybody who can sign in, or to those named (routers/private/mail.go)
(def (mail-call rq)
  (cond ((not (known? rq)) (plain 403 "Forbidden\n")) ((not (equal? (rq-method rq) "POST")) (plain 405 "")) ((not (mail-on?)) (told 500 "Mail service is not enabled."))
        (else
         (let* ((t (with-catch false (lambda () (string->json (utf8->string (read-body rq 1048576)) (JSONReadOptions object-as-hash: #t))))) (of (lambda (k) (let (v (and (hash-table? t) (hash-get t k))) (if (string? v) v "")))) (to (let (l (and (hash-table? t) (hash-get t "to"))) (if (list? l) (filter string? l) [])))
                (people (if (null? to) (rows "SELECT name, email FROM user WHERE type = 0 AND is_active = 1 AND prohibit_login = 0 ORDER BY id") (filter-map (lambda (n) (row "SELECT name, email FROM user WHERE lower_name = ? AND type = 0" (string-downcase n))) to)))
                (l (filter (lambda (e) (not (string=? e ""))) (map (lambda (u) (or (hash-ref u 'email) "")) people))))
           (if (string=? (of "subject") "") (told 400 "a mail needs a subject")
             (begin (for-each (lambda (e) (send-mail! e (of "subject") (of "message") "sendmail, by the shell")) l) (plain 200 (number->string (length l)))))))))
(def (manager-call rq rest)
  (let (post? (equal? (rq-method rq) "POST"))
    (if (not (known? rq)) (plain 403 "Forbidden\n")
      (match rest
        (["processes"] (if (equal? (rq-method rq) "GET") (processes-answer rq) (plain 405 "")))
        ([what] (cond ((not post?) (plain 405 "")) ((string=? what "shutdown") (end! #f) (plain 200 "success")) ((string=? what "restart") (end! #t) (plain 200 "success")) ((string=? what "reload-templates") (reload-templates!) (plain 200 "success"))
                      ((string=? what "flush-queues") (flush-answer rq)) ((string=? what "release-and-reopen-logging") (plain 200 "success")) (else (not-found rq))))
        (else (not-found rq))))))

;;; The shell

(def (here) (string-append "http://" (reached-at)))
(def (ask what body: (body #f) seconds: (seconds 70))
  (let (token (secret-setting "security.INTERNAL_TOKEN"))
    (when (string=? token "") (fail! "app.ini has no INTERNAL_TOKEN: without it nobody can talk to the server"))
    (let* ((a (with-catch (lambda (_) (fail! "Failed to request " (here) ": is the server running? FORGERBIL_LISTEN says where it is")) (lambda () (ask-outside (string-append (here) "/api/internal/" what) headers: [(cons "Authorization" (string-append "Bearer " token)) '("Content-Type" . "application/json")] body: body seconds: seconds))))
           (words (let (t (with-catch false (lambda () (string->json (cdr a) (JSONReadOptions object-as-hash: #t))))) (and (hash-table? t) (hash-get t "user_msg")))))
      (cond ((memv (car a) '(200 202)) (values (cdr a) words)) ((eqv? (car a) 403) (fail! "the server doesn't take this INTERNAL_TOKEN: is it the same app.ini?")) (else (fail! (or words (string-append "the server answered " (number->string (car a)) ": " (string-trim (cdr a))))))))))
(def (do! what usual body: (body "{}") seconds: (seconds 70)) (let-values (((_ words) (ask (string-append "manager/" what) body: body seconds: seconds))) (say (or words usual))))
;; settings!: reads app.ini
(def (manager-command args settings!)
  (def (just what usual) (let-values (((t rest) (options (cdr args) '(("debug" flag))))) (nothing-more rest) (settings!) (do! what usual)))
  (match args
    (["shutdown" . _] (just "shutdown" "Shutting down"))
    (["restart" . _] (just "restart" "Restarting"))
    (["reload-templates" . _] (just "reload-templates" "Reloaded"))
    (["flush-queues" . args]
     (let-values (((t rest) (options args '(("debug" flag) ("timeout" text) ("non-blocking" flag)))))
       (nothing-more rest)
       (let (ns (parse-duration (hash-ref t "timeout" "60s"))) (unless (and ns (>= ns 0)) (fail! "invalid value \"" (hash-ref t "timeout") "\" for flag -timeout: parse error"))
         (settings!) (do! "flush-queues" "Flushed" body: (string-append "{\"Timeout\":" (number->string ns) ",\"NonBlocking\":" (if (hash-ref t "non-blocking" #f) "true" "false") "}") seconds: (+ 10 (if (zero? ns) 60 (/ ns 1e9)))))))
    (["processes" . args]
     (let-values (((t rest) (options args '(("debug" flag) ("flat" flag) ("no-system" flag) ("stacktraces" flag) ("json" flag) ("cancel" text)))))
       (nothing-more rest) (when (hash-key? t "cancel") (fail! "nothing that runs can be stopped one by one in forgerbil"))
       (settings!)
       (let-values (((text _) (ask (string-append "manager/processes?" (string-join (map (lambda (k) (string-append k "=" (if (hash-ref t k #f) "true" "false"))) '("flat" "no-system" "stacktraces" "json")) "&"))))) (display text) (force-output))))
    (["logging" "release-and-reopen" . args] (let-values (((t rest) (options args '(("debug" flag))))) (nothing-more rest) (settings!) (do! "release-and-reopen-logging" "Logging Restarted")))
    (["logging" . _] (fail! "forgerbil writes its log to standard output only: what keeps that (podman, systemd) can pause it, turn it over or send it elsewhere"))
    (else (fail! "there is no such `manager` command: shutdown, restart, reload-templates, flush-queues, processes, logging release-and-reopen"))))
