;;; check.ss: gen.go's cases, tried with expand.ss: gxi test/names/check.ss <cases.txt>
(import :forgerbil/src/server/expand)
(def forms (list (cons "snake" snake-case) (cons "kebab" kebab-case) (cons "camel" camel-case) (cons "pascal" pascal-case)))
(def (main file)
  (let ((tried 0) (bad 0))
    (call-with-input-file [path: file char-encoding: 'UTF-8]
      (lambda (in)
        (let loop ()
          (let (name (read in))
            (unless (eof-object? name)
              (for-each (lambda (f) (let* ((want (read in)) (got ((cdr f) name))) (set! tried (+ tried 1)) (unless (string=? want got) (set! bad (+ bad 1)) (when (< bad 20) (displayln "FAILED " (car f) " " (object->string name) ": " (object->string got) ", not " (object->string want)))))) forms)
              (let ((low (read in)) (up (read in)) (title (read in))) (set! tried (+ tried 3)) (unless (and (string=? low (string-downcase name)) (string=? up (string-upcase name)) (string=? title (title-case name))) (set! bad (+ bad 1)) (when (< bad 20) (displayln "FAILED " (object->string name) ": " (title-case name) ", not " title)))) (loop))))))
    (displayln tried " tried, " bad " failed") (exit (if (zero? bad) 0 1))))
(main (car (reverse (command-line))))
