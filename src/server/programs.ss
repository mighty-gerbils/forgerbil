;;; programs.ss: the programs this server has started and that still run (git above all, whether for a page, a clone, a mirror or by SSH), read
;;; from /proc, and stopping one (modules/process, /admin/monitor/stacktrace). A SECURITY BOUNDARY: only what descends from this very
;;; process can be stopped, whatever number is sent; callers ask who may.
(import (only-in :std/os/signal kill SIGTERM SIGKILL) (only-in :std/os/pid getpid) :std/string/misc "../text/patterns" "../template/value" "settings" (only-in "helpers" make-moment current-seconds) "git" (only-in "web" log-line))
(export programs-shown programs-count stop-program!)

(defstruct program (pid parent start name words) final: #t) ; start: in ticks since the machine started; with the pid it names one program for good
(def (id-of-program p) (string-append (number->string (program-pid p)) "-" (number->string (program-start p))))

;; files in /proc say that they are empty. => bytes, or #f: gone meanwhile
(def (proc-bytes . path)
  (with-catch (lambda (_) #f)
    (lambda ()
      (let* ((port (open-input-file (list path: (string-append "/proc/" (string-concatenate path)) char-encoding: 'ISO-8859-1))) (s (unwind-protect (read-line port #f) (close-port port))))
        (if (string? s) (list->u8vector (map char->integer (string->list (if (> (string-length s) 4096) (substring s 0 4096) s)))) (u8vector))))))
(def (program-of pid)                       ; one that has ended and only waits to be fetched is none
  (let* ((b (proc-bytes pid "/stat")) (s (and b (text-of b))) (end (and s (string-rindex s #\)))) (l (if end (filter (lambda (w) (not (string=? w ""))) (string-split (substring s (+ end 1) (string-length s)) #\space)) [])))
    (and (> (length l) 19) (not (member (car l) '("Z" "X")))
         (let* ((b (or (proc-bytes pid "/cmdline") (u8vector))) (name (substring s (min end (+ 1 (or (string-index s #\() 0))) end)) (words (string-trim (list->string (map (lambda (c) (if (char<? c #\space) #\space c)) (string->list (text-of b)))))))
           (make-program (string->number pid) (string->number (cadr l)) (string->number (list-ref l 19)) name (if (string=? words "") name words))))))
(def (all-programs) (filter-map (lambda (n) (and (rx-find "^[1-9][0-9]{0,9}$" n) (program-of n))) (with-catch (lambda (_) []) (lambda () (directory-files "/proc")))))
;; => trees: (program . trees). Each is seen once, so a list read while things change can't go round in circles
(def (started)
  (let ((all (all-programs)) (seen (make-hash-table)))
    (let below ((pid (getpid)))
      (filter-map (lambda (p) (and (not (hash-key? seen (program-pid p))) (begin (hash-put! seen (program-pid p) #t) (cons p (below (program-pid p))))))
                  (filter (lambda (p) (eqv? (program-parent p) pid)) all)))))
(def (flat trees) (let loop ((l trees) (out [])) (if (null? l) (reverse out) (loop (append (cdar l) (cdr l)) (cons (caar l) out)))))

;; passwords of addresses go by the environment here, but an administrator's own program may be started otherwise
(def (shown-words s)
  (let* ((s (rx-replace* "//[^/@ ]*@" s "//***@")) (s (rx-replace* "(?i:authorization: *[a-z]+) +[^ ]+" s "Authorization: ***"))) (if (> (string-length s) 200) (string-append (substring s 0 200) " …") s)))
(def (machine-start) (let* ((b (proc-bytes "stat")) (m (and b (rx-find "(?:^|\n)btime ([0-9]+)" (text-of b))))) (if m (string->number (cadr m)) (current-seconds))))
;; sshd and who is connected by it: ended with the server only. What runs for a session can be stopped
(def (keeps-running? p) (string-prefix? "sshd" (program-name p)))
(def (programs-shown)
  (let (zero (machine-start))
    (let shown ((trees (started)))
      (map (lambda (t)
             (let (p (car t))
               (new-object 'Process 'PID (id-of-program p) 'Type (if (keeps-running? p) "system" "normal") 'Description (shown-words (program-words p)) 'Start (make-moment (+ zero (quotient (program-start p) 100)) "+0000") 'Stacks [] 'Children (shown (cdr t)))))
           trees))))
(def (programs-count) (length (flat (started))))

;; it and all it started: asked to end first, so git takes its lock files away; who doesn't within five seconds is ended.
;; => #t, or #f: there is none like that, or it can't be stopped
(def (stop-program! id)
  (def (find-tree trees) (let loop ((l trees)) (and (pair? l) (if (string=? (id-of-program (caar l)) id) (car l) (loop (append (cdar l) (cdr l)))))))
  (def (signal! p what) (let (now (program-of (number->string (program-pid p)))) (and now (eqv? (program-start now) (program-start p)) (with-catch (lambda (_) #f) (lambda () (kill (program-pid p) what) #t)))))
  (let (tree (find-tree (started)))
    (and tree (not (keeps-running? (car tree)))
         (let* ((l (flat [tree])) (ok? (signal! (car l) SIGTERM)))
           (for-each (cut signal! <> SIGTERM) (cdr l))
           (when ok?
             (log-line "stopped by an administrator: " (shown-words (program-words (car tree))))
             (spawn (lambda () (thread-sleep! 5) (for-each (cut signal! <> SIGKILL) l))))
           ok?))))
