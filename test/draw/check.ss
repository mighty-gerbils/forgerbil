;;; check.ss <folder> [card.png …]: every PNG of pictures.sh read as ImageMagick reads it, broken ones refused; and a line of text drawn as on Forgejo's own card of
;;; drew/sample (localhost:3017/drew/sample/-/summary-card), given by its name.
;;; tools/run.sh 'gxi test/draw/check.ss /scratch/draw /scratch/ref-card.png'
(import :std/string/misc :forgerbil/src/draw/font :forgerbil/src/draw/canvas)
(def args (let loop ((l (command-line))) (cond ((null? l) []) ((string-suffix? "check.ss" (car l)) (cdr l)) (else (loop (cdr l))))))
(def failed 0) (def tried 0) (def (check what ok) (set! tried (+ tried 1)) (unless ok (set! failed (+ failed 1)) (displayln "FAILED " what)))
(def (bytes path) (call-with-input-file path (lambda (p) (let* ((n (file-size path)) (b (make-u8vector n))) (read-subu8vector b 0 n p) b))))
(def folder (car args))
(def (furthest a b) (if (= (u8vector-length a) (u8vector-length b)) (let loop ((i 0) (m 0)) (if (= i (u8vector-length a)) m (loop (+ i 1) (max m (abs (- (u8vector-ref a i) (u8vector-ref b i))))))) 999))
(def names (filter (lambda (f) (string-suffix? ".rgba" f)) (directory-files folder)))
(check "there are pictures" (> (length names) 30))
(for-each
  (lambda (n)
    (let* ((name (substring n 0 (- (string-length n) 5))) (b (bytes (string-append folder "/" name ".png"))) (p (read-png b)) (off (and p (furthest (picture-points p) (bytes (string-append folder "/" n))))))
      (check [name off] (and off (<= off 1)))
      (check [name 'cut] (not (read-png (subu8vector b 0 (quotient (u8vector-length b) 2)))))
      (do ((k 0 (+ k 1))) ((= k 60)) (let (c (u8vector-copy b)) (u8vector-set! c (+ 8 (random-integer (- (u8vector-length c) 8))) (random-integer 256)) (read-png c))))) ; whatever comes out, it comes back
  names)
(check "nothing" (not (read-png (u8vector)))) (check "no picture" (not (read-png (string->utf8 (make-string 100 #\x)))))
(let (c (new-canvas 10 10)) (rectangle! c -5 3 4 99 '(1 2 3)) (let (p (read-png (canvas->png c))) (check "written and read" (and p (= (u8vector-ref (picture-points p) (* 4 53)) 1) (= (u8vector-ref (picture-points p) (* 4 54)) 255)))))
(when (pair? (cdr args))
  (let* ((theirs (read-png (bytes (cadr args)))) (f (read-font "data/fonts/Go-Regular.ttf")) (c (new-canvas 1200 600)) (box '(60 60 1140 540)) (start (time->seconds (current-time))))
    (draw-line! c f 56 "drew/sample" 70 126 0 box)
    (displayln "drawn in " (- (time->seconds (current-time)) start) " s") (rectangle! c 0 540 1200 600 (let (p (picture-points theirs)) (map (lambda (k) (u8vector-ref p (+ k (* 4 1200 560)))) '(0 1 2))))
    (call-with-output-file (string-append folder "/ours.out") (lambda (p) (let (b (canvas->png c)) (write-subu8vector b 0 (u8vector-length b) p)))) (displayln "and written: " (- (time->seconds (current-time)) start) " s")
    (let loop ((i 0) (n 0) (sum 0) (most 0))
      (if (= i 168000) (begin (displayln n " points differ, by " (exact->inexact (/ sum (max 1 n))) ", at most " most) (check "as Forgejo draws it" (and (< most 24) (< n 3000))))
        (let (d (abs (- (u8vector-ref (canvas-points c) (* 3 i)) (u8vector-ref (picture-points theirs) (* 4 i))))) (loop (+ i 1) (if (zero? d) n (+ n 1)) (+ sum d) (max most d)))))))
(displayln tried " tried, " failed " failed") (exit (if (zero? failed) 0 1))
