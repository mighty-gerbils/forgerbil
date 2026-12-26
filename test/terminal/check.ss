;;; check.ss <cases>: gen.go's cases by the port's own code. tools/run.sh 'gxi test/terminal/check.ss /scratch/term/cases.json'
(import :std/encoding/json :std/string/misc :forgerbil/src/server/terminal)
(def (all s old new) (let ((n (string-length old)) (end (string-length s))) (call-with-output-string (lambda (out) (let loop ((i 0)) (when (< i end) (if (and (<= (+ i n) end) (string=? (substring s i (+ i n)) old)) (begin (display new out) (loop (+ i n))) (begin (write-char (string-ref s i) out) (loop (+ i 1)))))))))) ; not string-subst: mighty-gerbils/gerbil#1754
(def (same-as s) (all (all (all (all s "&#47;" "/") "&quot;" "&#34;") " rel=\"nofollow\"" "") "&#39;" "'"))
(def failed 0) (def tried 0)
(for-each
 (lambda (c)
   (set! tried (+ tried 1))
   (let ((want (same-as (hash-ref c "out"))) (got (same-as (or (terminal->html (hash-ref c "in")) "#f"))))
     (unless (string=? want got) (set! failed (+ failed 1)) (when (< failed 6) (write (hash-ref c "in")) (newline) (displayln "  want " want) (displayln "  got  " got)))))
 (let (l (call-with-input-file (last (command-line)) (lambda (p) (string->json (read-line p #f) (JSONReadOptions object-as-hash: #t))))) (if (vector? l) (vector->list l) l)))
;; few bytes that ask for much room
(for-each (lambda (s) (set! tried (+ tried 1)) (when (terminal->html s) (set! failed (+ failed 1)) (displayln "FAILED too much is shown")))
  [(string-concatenate (map (lambda (_) "\n\x1b;[159Cx") (iota 20000))) (let (s (make-string 2200000 #\newline)) (let loop ((i 1)) (when (< i 2200000) (string-set! s i #\x) (loop (+ i 2)))) s)])
(displayln tried " tried, " failed " failed") (exit (if (zero? failed) 0 1))
