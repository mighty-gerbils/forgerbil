;;; check.ss: gen.go's cases, tried with locale.ss: FORGERBIL_ASSETS=… gxi test/languages/check.ss <cases.txt>
(import :forgerbil/src/server/locale :forgerbil/src/template/value)
(def tried 0) (def bad 0)
(def (is? what want got) (set! tried (+ tried 1)) (unless (equal? want got) (set! bad (+ bad 1)) (when (< bad 30) (displayln "FAILED " what ": " (object->string got) ", not " (object->string want)))))
(def (main file)
  (load-locale!)
  (call-with-input-file [path: file char-encoding: 'UTF-8]
    (lambda (in)
      (let loop ()
        (let (kind (read in))
          (unless (eof-object? kind)
            (case kind
              ((word) (let* ((l (read in)) (k (read in)) (want (read in))) (is? (list l k) want (spoken-in l (lambda () (tr-text k))))))
              ((plural) (let* ((l (read in)) (n (read in)) (k (read in)) (want (read in))) (is? (list l n k) want (spoken-in l (lambda () (go-text (tr-plural n k)))))))
              ((number) (let* ((l (read in)) (n (read in)) (want (read in))) (is? (list l n) want (spoken-in l (lambda () (field (locale) 'PrettyNumber [n]))))))
              ((browser) (let* ((h (read in)) (want (read in))) (is? h want (language-for #f #f h)))))
            (loop))))))
  (displayln tried " tried, " bad " failed") (exit (if (zero? bad) 0 1)))
(main (car (reverse (command-line))))
