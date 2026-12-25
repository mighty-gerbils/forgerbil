;;; qr.ss: bytes as a QR code (ISO/IEC 18004), in the smallest of its 40 sizes that holds them.
(import "../text/lists")
(export qr-code)

(def levels '((L 1) (M 0) (Q 3) (H 2)))     ; how much may be spoilt: 7, 15, 25, 30 %; the number a code names it by
;; for sizes 1 to 40: bytes for correction in a block, and how many blocks
(def correction
  '((L . #(7 10 15 20 26 18 20 24 30 18 20 24 26 30 22 24 28 30 28 28 28 28 30 30 26 28 30 30 30 30 30 30 30 30 30 30 30 30 30 30))
    (M . #(10 16 26 18 24 16 18 22 22 26 30 22 22 24 24 28 28 26 26 26 26 28 28 28 28 28 28 28 28 28 28 28 28 28 28 28 28 28 28 28))
    (Q . #(13 22 18 26 18 24 18 22 20 24 28 26 24 20 30 24 28 28 26 30 28 30 30 30 30 28 30 30 30 30 30 30 30 30 30 30 30 30 30 30))
    (H . #(17 28 22 16 22 28 26 26 24 28 24 28 22 24 24 30 28 28 26 28 30 24 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30 30))))
(def blocks
  '((L . #(1 1 1 1 1 2 2 2 2 4 4 4 4 4 6 6 6 6 7 8 8 9 9 10 12 12 12 13 14 15 16 17 18 19 19 20 21 22 24 25))
    (M . #(1 1 1 2 2 4 4 4 5 5 5 8 9 9 10 10 11 13 14 16 17 17 18 20 21 23 25 26 28 29 31 33 35 37 38 40 43 45 47 49))
    (Q . #(1 1 2 2 4 4 6 6 8 8 8 10 12 16 12 17 16 18 21 20 23 23 25 27 29 34 34 35 38 40 43 45 48 51 53 56 59 62 65 68))
    (H . #(1 1 2 4 4 4 5 6 8 8 11 11 16 16 18 16 19 21 25 25 25 34 30 32 35 37 40 42 45 48 51 54 57 60 63 66 70 74 77 81))))
(def (of table level version) (vector-ref (cdr (assq level table)) (- version 1)))
(def (room version)                         ; bytes in all, for data and correction
  (let* ((n (+ (* 16 version version) (* 128 version) 64)) (marks (+ (quotient version 7) 2)) (n (if (>= version 2) (- n (- (* (- (* 25 marks) 10) marks) 55)) n))) (quotient (if (>= version 7) (- n 36) n) 8)))
(def (data-room level version) (- (room version) (* (of correction level version) (of blocks level version))))

;;; Reed and Solomon's correction, in GF(2^8) with x^8 + x^4 + x^3 + x^2 + 1

(def (times a b)
  (let loop ((i 7) (z 0)) (if (< i 0) z (let (z (bitwise-xor (arithmetic-shift z 1) (if (bit-set? 7 z) #x11D 0))) (loop (- i 1) (if (bit-set? i b) (bitwise-xor z a) z))))))
(def (divisor degree)
  (let (r (make-u8vector degree 0))
    (u8vector-set! r (- degree 1) 1)
    (let loop ((i 0) (root 1))
      (if (= i degree) r
        (begin (let each ((j 0)) (when (< j degree) (u8vector-set! r j (bitwise-xor (times (u8vector-ref r j) root) (if (< (+ j 1) degree) (u8vector-ref r (+ j 1)) 0))) (each (+ j 1)))) (loop (+ i 1) (times root 2)))))))
(def (remainder-of data divisor)
  (let* ((n (u8vector-length divisor)) (r (make-u8vector n 0)))
    (let loop ((i 0))
      (if (= i (u8vector-length data)) r
        (let (factor (bitwise-xor (u8vector-ref data i) (u8vector-ref r 0)))
          (let each ((j 0)) (when (< j n) (u8vector-set! r j (bitwise-xor (if (< (+ j 1) n) (u8vector-ref r (+ j 1)) 0) (times (u8vector-ref divisor j) factor))) (each (+ j 1))))
          (loop (+ i 1)))))))

;; the bytes with what is said about them, filled up; then in blocks, each with its correction, mixed
(def (data-of bytes level version)
  (let* ((size (data-room level version)) (out (make-u8vector size 0)) (at 0) (n (u8vector-length bytes)))
    (def (put! value bits)
      (let loop ((i (- bits 1)))
        (when (>= i 0) (when (bit-set? i value) (let (k (quotient at 8)) (u8vector-set! out k (bitwise-ior (u8vector-ref out k) (arithmetic-shift 1 (- 7 (remainder at 8))))))) (set! at (+ at 1)) (loop (- i 1)))))
    (put! 4 4) (put! n (if (< version 10) 8 16)) (let loop ((i 0)) (when (< i n) (put! (u8vector-ref bytes i) 8) (loop (+ i 1))))
    (put! 0 (min 4 (- (* 8 size) at))) (set! at (* 8 (quotient (+ at 7) 8)))
    (let loop ((fill #xEC)) (when (< at (* 8 size)) (put! fill 8) (loop (bitwise-xor fill #xFD))))
    out))
(def (mixed data level version)
  (let* ((count (of blocks level version)) (more (of correction level version)) (all (room version)) (short-ones (- count (remainder all count))) (short (- (quotient all count) more)) (by (divisor more))
         (parts (let loop ((i 0) (at 0) (out [])) (if (= i count) (reverse out) (let (to (+ at short (if (< i short-ones) 0 1))) (loop (+ i 1) to (cons (subu8vector data at to) out))))))
         (ends (map (cut remainder-of <> by) parts)) (across (lambda (l n) (append-all (map (lambda (i) (filter-map (lambda (b) (and (< i (u8vector-length b)) (u8vector-ref b i))) l)) (iota n))))))
    (list->u8vector (append (across parts (+ short 1)) (across ends more)))))

;;; The square: cells are 1 for dark; fixed: what isn't data

;; => (values size cells): a u8vector, row after row. level: L, M, Q or H. #f, #f: too much for a code
(def (qr-code bytes (level 'M))
  (let (version (find (lambda (v) (<= (+ 4 (if (< v 10) 8 16) (* 8 (u8vector-length bytes))) (* 8 (data-room level v)))) (iota 40 1)))
    (if (not version) (values #f #f)
      (let* ((size (+ 17 (* 4 version))) (cells (make-u8vector (* size size) 0)) (fixed (make-u8vector (* size size) 0)))
        (def (dark? x y) (= 1 (u8vector-ref cells (+ x (* y size)))))
        (def (set-cell! x y on?) (when (and (< -1 x size) (< -1 y size)) (u8vector-set! cells (+ x (* y size)) (if on? 1 0)) (u8vector-set! fixed (+ x (* y size)) 1)))
        (def (square cx cy reach dark?) (for-each (lambda (dy) (for-each (lambda (dx) (set-cell! (+ cx dx) (+ cy dy) (dark? (max (abs dx) (abs dy))))) (iota (+ 1 (* 2 reach)) (- reach)))) (iota (+ 1 (* 2 reach)) (- reach))))
        (def (format! mask)
          (let* ((data (bitwise-ior (arithmetic-shift (cadr (assq level levels)) 3) mask)) (bits (bitwise-xor (with-check data 10 #x537) #x5412)) (bit (cut bit-set? <> bits)))
            (for-each (lambda (i) (set-cell! 8 i (bit i))) (iota 6)) (set-cell! 8 7 (bit 6)) (set-cell! 8 8 (bit 7)) (set-cell! 7 8 (bit 8)) (for-each (lambda (i) (set-cell! (- 14 i) 8 (bit i))) (iota 6 9))
            (for-each (lambda (i) (set-cell! (- size 1 i) 8 (bit i))) (iota 8)) (for-each (lambda (i) (set-cell! 8 (+ (- size 15) i) (bit i))) (iota 7 8)) (set-cell! 8 (- size 8) #t)))
        (def (mask! n)                      ; twice is as before
          (let loop ((y 0) (x 0) (i 0))
            (cond ((= y size)) ((= x size) (loop (+ y 1) 0 i))
                  (else (when (and (zero? (u8vector-ref fixed i)) (masked? n x y)) (u8vector-set! cells i (- 1 (u8vector-ref cells i)))) (loop y (+ x 1) (+ i 1))))))
        (for-each (lambda (i) (set-cell! 6 i (even? i)) (set-cell! i 6 (even? i))) (iota size))
        (for-each (lambda (p) (square (car p) (cdr p) 4 (lambda (d) (not (memv d '(2 4)))))) (list '(3 . 3) (cons (- size 4) 3) (cons 3 (- size 4))))
        (let* ((places (marks version size)) (last (- (length places) 1)))
          (for-each (lambda (a i) (for-each (lambda (b j) (unless (member (cons i j) (list '(0 . 0) (cons 0 last) (cons last 0))) (square a b 2 (lambda (d) (not (= d 1)))))) places (iota (length places)))) places (iota (length places))))
        (format! 0)
        (when (>= version 7) (let (bits (with-check version 12 #x1F25)) (for-each (lambda (i) (let ((a (+ (- size 11) (remainder i 3))) (b (quotient i 3)) (on? (bit-set? i bits))) (set-cell! a b on?) (set-cell! b a on?))) (iota 18))))
        ;; the data: two columns at a time from the right, up and down in turn
        (let* ((all (mixed (data-of bytes level version) level version)) (count (* 8 (u8vector-length all))) (n 0))
          (let loop ((right (- size 1)))
            (when (>= right 1)
              (let (right (if (= right 6) 5 right))
                (for-each (lambda (k) (let (y (if (bit-set? 1 (+ right 1)) k (- size 1 k)))
                                        (for-each (lambda (x) (when (and (zero? (u8vector-ref fixed (+ x (* y size)))) (< n count)) (u8vector-set! cells (+ x (* y size)) (if (bit-set? (- 7 (remainder n 8)) (u8vector-ref all (quotient n 8))) 1 0)) (set! n (+ n 1)))) (list right (- right 1)))))
                          (iota size))
                (loop (- right 2))))))
        ;; of the eight masks the one that is read most easily
        (let loop ((n 0) (best #f) (least #f))
          (if (< n 8)
            (begin (mask! n) (format! n) (let (p (penalty size dark?)) (mask! n) (if (or (not least) (< p least)) (loop (+ n 1) n p) (loop (+ n 1) best least))))
            (begin (mask! best) (format! best))))
        (values size cells)))))
(def (with-check data bits by) (let loop ((r data) (i bits)) (if (zero? i) (bitwise-ior (arithmetic-shift data bits) r) (loop (bitwise-xor (arithmetic-shift r 1) (if (bit-set? (- bits 1) r) by 0)) (- i 1)))))
(def (marks version size)                   ; where the small squares stand
  (if (= version 1) []
    (let* ((n (+ (quotient version 7) 2)) (step (if (= version 32) 26 (* 2 (quotient (+ (* 4 version) (* 2 n) 1) (- (* 2 n) 2)))))) (cons 6 (reverse (map (lambda (i) (- size 7 (* i step))) (iota (- n 1))))))))
(def (masked? n x y)
  (zero? (case n
           ((0) (remainder (+ x y) 2)) ((1) (remainder y 2)) ((2) (remainder x 3)) ((3) (remainder (+ x y) 3)) ((4) (remainder (+ (quotient x 3) (quotient y 2)) 2)) ((5) (+ (remainder (* x y) 2) (remainder (* x y) 3)))
           ((6) (remainder (+ (remainder (* x y) 2) (remainder (* x y) 3)) 2)) (else (remainder (+ (remainder (+ x y) 2) (remainder (* x y) 3)) 2)))))
(def (penalty size dark?)
  (def (line at)                            ; five or more alike in a row, and what looks like a corner's square with a margin
    (let loop ((i 0) (run 0) (was #f) (seen 0) (sum 0))
      (if (= i size) sum
        (let* ((d (at i)) (run (if (eq? d was) (+ run 1) 1)) (seen (bitwise-and (+ (* 2 seen) (if d 1 0)) 2047)))
          (loop (+ i 1) run d seen (+ sum (cond ((= run 5) 3) ((> run 5) 1) (else 0)) (if (and (>= i 10) (memv seen '(#b10111010000 #b00001011101))) 40 0)))))))
  (let ((all (iota size)) (dark 0) (sum 0))
    (for-each (lambda (k) (set! sum (+ sum (line (cut dark? <> k)) (line (cut dark? k <>))))) all)
    (for-each (lambda (y) (for-each (lambda (x) (let (d (dark? x y)) (when d (set! dark (+ dark 1))) (when (and (> x 0) (> y 0) (eq? d (dark? (- x 1) y)) (eq? d (dark? x (- y 1))) (eq? d (dark? (- x 1) (- y 1)))) (set! sum (+ sum 3))))) all)) all)
    (+ sum (* 10 (quotient (abs (- (* 20 dark) (* 10 size size))) (* size size))))))
