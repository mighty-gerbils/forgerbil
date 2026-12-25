;;; identicon.ss: the picture of an account that has none, as Forgejo draws it (modules/avatar/identicon, after issue9/identicon, MIT):
;;; nine blocks out of what SHA-256 makes of a text, the right side the left one's mirror image.
(import "../text/lists" :std/crypto/digest "png")
(export identicon identicon-rows)

;; what a block shows: polygons in a square of s, by its half m and its quarter q, each closed by its first point
(def shapes
  (vector
   (lambda (s m q) [])
   (lambda (s m q) 'full)
   (lambda (s m q) 'middle)
   (lambda (s m q) [[m 0 s m m s 0 m m 0]])
   (lambda (s m q) [[0 0 s 0 0 s 0 0]])
   (lambda (s m q) [[m 0 s s 0 s m 0]])
   (lambda (s m q) [[0 0 m 0 m s 0 s 0 0]])
   (lambda (s m q) [[0 0 s m s s m s 0 0]])
   (lambda (s m q) (let* ((h (quotient m 2)) (h3 (* 3 h))) [[m 0 h3 m h m m 0] [h m m s 0 s h m] [h3 m s s m s h3 m]]))
   (lambda (s m q) [[0 0 s m m s 0 0]])
   (lambda (s m q) [[m 0 s 0 m m m 0] [0 m m m 0 s 0 m]])
   (lambda (s m q) [[0 0 m 0 m m 0 m 0 0]])
   (lambda (s m q) [[0 m s m m s 0 m]])
   (lambda (s m q) [[m m s s 0 s m m]])
   (lambda (s m q) [[m 0 m m 0 m m 0]])
   (lambda (s m q) [[0 0 m 0 0 m 0 0]])
   (lambda (s m q) [[m 0 s m 0 m m 0] [m m s s 0 s m m]])
   (lambda (s m q) (let (e (- s q)) [[0 0 m 0 0 m 0 0] [e e s e s s e s e e]]))
   (lambda (s m q) [[0 0 m 0 0 s 0 0]])
   (lambda (s m q) [[0 0 m 0 0 m 0 0] [m 0 s 0 s m m 0] [s m s s m s s m] [0 m m s 0 s 0 m]])
   (lambda (s m q) [[q 0 0 s 0 m q 0]])
   (lambda (s m q) [[q 0 0 s 0 m q 0] [q 0 s q s m q 0]])
   (lambda (s m q) [[q 0 0 s 0 m q 0] [q 0 s q s s q 0]])
   (lambda (s m q) [[q 0 0 s 0 m q 0] [q 0 s 0 s q q 0]])
   (lambda (s m q) [[q 0 0 s 0 m q 0] [m 0 s 0 m s m 0]])
   (lambda (s m q) [[0 0 0 s q s 0 0] [0 m s 0 q s 0 m]])
   (lambda (s m q) (let (e (+ m q)) [[0 0 m q q m 0 0] [s 0 e m m q s 0] [s s m e e m s s] [0 s q m m e 0 s]]))
   (lambda (s m q) (let (e (+ m q)) [[0 0 s 0 0 q 0 0] [e 0 s 0 s s e 0] [s e s s 0 s s e] [0 s 0 0 q s 0 s]]))))
(def middle-shapes '#(0 1 2 3 19 26 27))    ; those that may be in the middle
(def (turned points m angle)                ; by so many quarters around the middle
  (if (null? points) []
      (let ((x (- (car points) m)) (y (- (cadr points) m)) (rest (turned (cddr points) m angle)))
        (case angle ((0) (cons* (+ x m) (+ y m) rest)) ((1) (cons* (- m y) (+ x m) rest)) ((2) (cons* (- m x) (- m y) rest)) (else (cons* (+ y m) (- m x) rest))))))
(def (inside? x y points)                   ; a line from the point to the right crosses the edges twice in the same direction
  (let loop ((px (car points)) (py (cadr points)) (l (cddr points)) (r 0))
    (if (null? l) (or (= r 2) (= r -2))
        (let* ((cx (car l)) (cy (cadr l)) (above? (lambda (ax ay) (or (> ay y) (and (> ax x) (= ay y))))))
          (loop cx cy (cddr l) (cond ((eq? (above? px py) (above? cx cy)) r) ((>= (* (- px x) (- cy y)) (* (- cx x) (- py y))) (+ r 1)) (else (- r 1))))))))

;; => the bytes of a PNG, size by size
(def (identicon text size) (let-values (((rows colours) (identicon-rows text size))) (png size size colours rows)))
(def (identicon-rows text size)             ; => rows and colours as `png` wants them
  (let* ((sum (sha256 (string->utf8 text))) (pick (lambda (n . places) (modulo (bitwise-and 255 (sum-of (map (cut u8vector-ref sum <>) places))) n)))
         (one (pick 28 0 1 2)) (two (pick 28 3 4 5)) (middle (vector-ref middle-shapes (pick 7 6 7 8))) (angle1 (pick 4 9 10)) (angle2 (pick 4 11 12)) (colour (+ 1 (pick 124 11 12 15)))
         (pad (quotient (modulo size 3) 2)) (s (quotient size 3)) (m (quotient s 2)) (q (quotient s 4)) (wide (+ size 1)) (rows (make-u8vector (* size wide) 0)))
    (def (dot! x y) (u8vector-set! rows (+ (* y wide) x 1) 1))
    (def (box! x y n) (do ((j 0 (+ j 1))) ((= j n)) (do ((i 0 (+ i 1))) ((= i n)) (dot! (+ x i) (+ y j)))))
    (def (block! shape column row angle)
      (let ((x (+ pad (* column s))) (y (+ pad (* row s))) (polygons ((vector-ref shapes shape) s m q)) (angle (if (= shape 3) 0 (modulo angle 4)))) ; Forgejo doesn't turn the third
        (case polygons
          ((full) (box! x y s)) ((middle) (box! (+ x q) (+ y q) (* 2 q)))
          (else (for-each (lambda (p) (let (p (turned p m angle)) (do ((j 0 (+ j 1))) ((= j s)) (do ((i 0 (+ i 1))) ((= i s)) (when (inside? i j p) (dot! (+ x i) (+ y j))))))) polygons)))))
    (block! middle 1 1 0) (block! one 0 0 angle1) (block! two 1 0 angle2) (block! two 1 2 (+ angle2 2)) (block! one 0 2 (+ angle1 3)) (block! two 0 1 (+ angle2 3))
    (do ((y 0 (+ y 1))) ((= y size))
      (do ((x 1 (+ x 1))) ((>= x (quotient size 2))) (u8vector-set! rows (+ (* y wide) (- size x) 1) (u8vector-ref rows (+ (* y wide) x 1)))))
    (let (part (lambda (n) (* 51 (modulo n 5))))
      (values rows [[255 255 255] [(part (quotient colour 25)) (part (quotient colour 5)) (part colour)]]))))
