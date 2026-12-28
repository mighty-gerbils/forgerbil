;;; stopping.ss: what happens when somebody stops the server (SIGTERM from podman or systemd, SIGINT from a terminal). From then on new requests get
;;; a 503. Those that change something end first, and what follows them: the queues after pushes, for workflows, letters and mails. Webhooks are rows,
;;; so what isn't sent yet waits for the next start; only those being sent are waited for. All of it takes no longer than FORGERBIL_STOP_SECONDS (50),
;;; which has to be less than what podman (--stop-timeout, 10 unless it is told) and systemd give it. A second signal ends it at once.
;;; `forgerbil manager shutdown` and `restart` come this way too; there GRACEFUL_HAMMER_TIME says how long.
(import (only-in "places" own-program) :std/os/exec (only-in "ssh" stop-ssh!) (only-in "helpers" current-seconds) (only-in "db" hold-database! close-database!) (only-in "web" log-line session-lock write-sessions!) (only-in "protection" under-way push-lock push-since) (only-in "holding" hold-everything!) (only-in "pushes" later)
        (only-in "action-events" soon!) (only-in "letters" after-letters) (only-in "incoming" no-more-mails!) (only-in "mail" after-mails last-tries! unsent-mails) (only-in "hook-sender" hooks-waiting stop-sending!)
        (only-in :std/os/signal SIGTERM SIGINT) (only-in :std/os/signal-handler add-signal-handler!))
(export counted requests stop-on-signals! when-stopping! stop!)

(def stopping? #f)
(def words "This server is being started again. Try again in a minute.\n")

;;; Requests

(def changing 0)                            ; how many are at work
(def reading 0)
(def count-lock (make-mutex 'requests))
(def (count! kind n) (with-lock count-lock (lambda () (if (eq? kind 'changes) (set! changing (+ changing n)) (set! reading (+ reading n))))))
;; what `manager processes` shows: number => (method path . since)
(def at-work (make-hash-table-eqv)) (def last-number 0)
(def (requests) (with-lock count-lock (lambda () (hash->list at-work))))
(def (kind-of method path)
  (match path
    (["user" "events" . _] #f)              ; a stream that ends only when the reader goes
    (["api" "internal" . _] 'changes)       ; asked by hooks and sshd, for a push that goes on
    ([_ _ "git-upload-pack" . _] 'reads)
    (else (if (member method '("GET" "HEAD" "OPTIONS")) 'reads 'changes))))
;; use: (lambda (refused) …), refused: #f, or (status . what to say). Counted first, then asked: so none slips in between
(def (counted method path use)
  (let ((kind (kind-of method path)) (n #f))
    (when kind (count! kind 1) (with-lock count-lock (lambda () (set! last-number (+ last-number 1)) (set! n last-number) (hash-put! at-work n (cons* method path (current-seconds))))))
    (unwind-protect
     (use (and stopping?
               (match path
                 (["api" "internal" "ssh" "serve"] (cons 200 (string-append "say\n1\n" words))) ; as tools/forgerbil-ssh reads it: no new session
                 (["api" "internal" . _] #f)
                 (else (cons 503 words)))))
     (when kind (count! kind -1) (with-lock count-lock (lambda () (hash-remove! at-work n)))))))
;; pushes that git is at work on, by HTTP or SSH. A session that was killed never says that it is over, so after an hour nobody waits
(def (pushes-now) (let (now (current-seconds)) (with-lock push-lock (lambda () (hash-fold (lambda (_ p n) (if (< (- now (push-since p)) 3600) (+ n 1) n)) 0 under-way)))))

;;; The end

(def (now) (time->seconds (current-time)))
(def (wait-until done? end) (let loop () (or (done?) (and (< (now) end) (begin (thread-sleep! .05) (loop))))))
;; what waited in the queues when it was called is done. One leads to the next: a push to workflows and letters, a letter to mails
(def (queues-through? end)
  (let (through? #f)
    (last-tries!)
    (later (lambda () (soon! (lambda () (after-letters (lambda () (after-mails (lambda () (set! through? #t)))))))))
    (wait-until (lambda () through?) end)))
(def (settled! end)                         ; => is all done. What is done may lead to more: so until nothing was found to do three times
  (let loop ((quiet 0))
    (or (= quiet 3)
        (let (begun (now))
          (and (wait-until (lambda () (and (= changing 0) (= (pushes-now) 0))) end) (queues-through? end)
               (let (quiet (if (< (- (now) begun) .3) (+ quiet 1) 0)) (thread-sleep! .2) (loop quiet)))))))
(def (seconds) (let (n (string->number (getenv "FORGERBIL_STOP_SECONDS" "50"))) (if (and (real? n) (<= 1 n 3600)) n 50)))
(def stop-server! void)
(def (when-stopping! thunk) (set! stop-server! thunk)) ; main says how
;; again?: in the same process, so a container goes on. What listens has to let go of its address before, and SQLite's file is closed
(def (gone! again?)
  (when again?
    (with-catch (lambda (e) (log-line "error: this server can't start itself again: " (call-with-output-string (cut display-exception e <>))) (exit 1))
      (lambda ()
        (for-each (lambda (thunk) (with-catch (lambda (e) (log-line "error: while stopping: " (call-with-output-string (cut display-exception e <>)))) thunk)) [stop-ssh! (lambda () (thread-join! (spawn (lambda () (with-catch void stop-server!))) 3 #f)) close-database!]) ; a reader of news may keep the second waiting
        (force-output) (execv (if (file-exists? "/proc/self/exe") "/proc/self/exe" (own-program)) (command-line)))))
  (exit 0))
;; asked by the shell; after the answer. => #f when it is stopping already
(def (stop! again? seconds)
  (and (with-lock count-lock (lambda () (and (not stopping?) (begin (set! stopping? #t) #t))))
       (begin (spawn (lambda () (thread-sleep! .3) (leave! again? seconds))) #t)))
(def (leave! again? seconds)
  (let* ((begun (now)) (end (+ begun seconds)) (leaving? #f) (first? (lambda () (with-lock count-lock (lambda () (and (not leaving?) (begin (set! leaving? #t) #t)))))) (after (lambda () (number->string (inexact->exact (round (- (now) begun)))))))
    (log-line "forgerbil: " (if again? "starting again" "stopping") ". What has begun is finished first, for " (inexact->exact (round seconds)) " seconds at most")
    (spawn (lambda ()                       ; whatever hangs below
             (thread-sleep! (- end (now)))
             (unless (first?) (thread-sleep! +inf.0))
             (log-line "warning: stopped before all was done: " changing " requests that change something, " (pushes-now) " pushes, " (unsent-mails) " mails that are lost; webhooks are sent at the next start")
             (gone! again?)))
    (no-more-mails! (min (/ seconds 3) (- end (now) 5)))
    ;; a request that doesn't end has only its part of the time to itself: then what the others left in the queues is done, and what remains is waited for again
    (let (all? (or (settled! (- end (min 12 (/ seconds 3)))) (begin (queues-through? (- end 3)) (settled! (- end 3)))))
      (wait-until (lambda () (= reading 0)) (min (- end 3) (+ begun 15))) ; a clone can be asked for again
      (stop-sending!) (wait-until (lambda () (= 0 (car (hooks-waiting)))) (- end 2))
      (with-lock session-lock write-sessions!)
      (when (> (unsent-mails) 0) (log-line "error: " (unsent-mails) " mails are lost"))
      ;; nobody is in the middle of a merge or a transaction, nor begins one
      (hold-everything!) (hold-database!)
      (unless (first?) (thread-sleep! +inf.0))
      (log-line (if all? "forgerbil: stopped after " "warning: stopped before all was done, after ") (after) " s")
      (gone! again?))))
(def (stop-on-signals!)
  (for-each (lambda (signal) (add-signal-handler! signal (lambda () (if stopping? (exit 1) (begin (set! stopping? #t) (spawn (lambda () (leave! #f (seconds)))))))))
            [SIGTERM SIGINT]))
