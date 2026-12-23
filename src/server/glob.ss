;;; glob.ss: patterns as github.com/gobwas/glob reads them, for names of branches, tags, files and status checks:
;;; * anything but a separator, ** anything, ? one character but a separator, [abc] [!abc] [a-z] [!a-z], {this,or that}, \ before a
;;; character that is only itself. A pattern becomes a regular expression of :std/text/rx, which takes time linear in the text.
(import :std/text/rx)
(export glob special?)

(def (special? c) (and (memv c '(#\* #\? #\\ #\[ #\] #\{ #\})) #t))

(def (exactly c) (string-append "\\x{" (number->string (char->integer c) 16) "}"))
;; => (lambda (text) …), or #f when the pattern isn't one. separators: a string
(def (glob pattern (separators ""))
  (let (regexp (glob->rx pattern separators))
    (let (compiled (and regexp (with-catch false (lambda () (compile-rx (string-append "^(?s:" regexp ")$"))))))
      (and compiled (lambda (text) (rx-match? compiled text))))))

(def (glob->rx pattern separators)
  (let* ((n (string-length pattern)) (at (lambda (i) (and (< i n) (string-ref pattern i))))
         (one (if (string=? separators "") "." (string-append "[^" (apply string-append (map exactly (string->list separators))) "]"))))
    (def (range i)                          ; after the [ => (values the class, where it ends) or #f
      (let* ((not? (eqv? (at i) #\!)) (i (if not? (+ i 1) i)) (class (lambda (s end) (values (string-append (if not? "[^" "[") s "]") end))))
        (cond
         ((not (at i)) (values #f i))
         ((eqv? (at (+ i 1)) #\-)            ; lo-hi, and nothing else
          (let (hi (at (+ i 2))) (if (and hi (eqv? (at (+ i 3)) #\]) (char<=? (at i) hi)) (class (string-append (exactly (at i)) "-" (exactly hi)) (+ i 4)) (values #f i))))
         (else
          (let loop ((i i) (out []))
            (let (c (at i))
              (cond ((not c) (values #f i)) ((char=? c #\]) (if (null? out) (values #f i) (class (apply string-append (reverse out)) (+ i 1))))
                    ((char=? c #\\) (if (at (+ i 1)) (loop (+ i 2) (cons (exactly (at (+ i 1))) out)) (values #f i)))
                    (else (loop (+ i 1) (cons (exactly c) out))))))))))
    ;; done: how many { are open; each closes at the end by itself, as there
    (let loop ((i 0) (open 0) (out []))
      (let ((c (at i)) (add (lambda (s i) (loop i open (cons s out)))))
        (cond
         ((not c) (apply string-append (reverse (append (make-list open ")") out))))
         ((char=? c #\\) (if (at (+ i 1)) (add (exactly (at (+ i 1))) (+ i 2)) (add "" (+ i 1))))
         ((char=? c #\*) (if (eqv? (at (+ i 1)) #\*) (add ".*" (+ i 2)) (add (string-append one "*") (+ i 1))))
         ((char=? c #\?) (add one (+ i 1)))
         ((char=? c #\[) (let-values (((s end) (range (+ i 1)))) (and s (add s end))))
         ((char=? c #\{) (loop (+ i 1) (+ open 1) (cons "(?:" out)))
         ((and (> open 0) (char=? c #\,)) (add "|" (+ i 1)))
         ((and (> open 0) (char=? c #\})) (loop (+ i 1) (- open 1) (cons ")" out)))
         (else (add (exactly c) (+ i 1))))))))
