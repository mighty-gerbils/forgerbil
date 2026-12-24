;;; check.ss: gen.go's cases, tried with identicon.ss: gxi test/pictures/check.ss <cases.txt>
(import :std/crypto/digest :std/encoding/hex :forgerbil/src/server/identicon)
(def (points text size)                     ; red, green and blue of each
  (let-values (((rows colours) (identicon-rows text size)))
    (let ((out (make-u8vector (* 3 size size))) (colours (list->vector (map list->u8vector colours))))
      (do ((y 0 (+ y 1))) ((= y size) out)
        (do ((x 0 (+ x 1))) ((= x size)) (subu8vector-move! (vector-ref colours (u8vector-ref rows (+ (* y (+ size 1)) x 1))) 0 3 out (* 3 (+ (* y size) x))))))))
(def (main file)
  (let ((tried 0) (bad 0) (start (time->seconds (current-time))))
    (call-with-input-file file
      (lambda (in) (let loop () (let (text (read in)) (unless (eof-object? text) (let* ((size (read in)) (want (read in))) (set! tried (+ tried 1)) (unless (string=? want (hex-encode (sha256 (points text size)))) (set! bad (+ bad 1)) (when (< bad 20) (displayln "FAILED " text " " size)))) (loop))))))
    (displayln tried " tried, " bad " failed")
    (let (at (time->seconds (current-time))) (identicon "somebody" 512) (displayln "one of 512: " (- (time->seconds (current-time)) at) " s"))
    (exit (if (zero? bad) 0 1))))
(main (car (reverse (command-line))))
