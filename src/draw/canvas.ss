;;; canvas.ss: a picture to draw on, in red, green and blue: rectangles, lines of text, other pictures made larger or smaller (as x/image/draw's
;;; CatmullRom does it); written as PNG and read from it. What is read may be a stranger's: its size is limited, what is broken is #f.
(import :std/io :std/encoding/zlib (only-in "../text/lists" append-all) "font")
(export (struct-out canvas picture) new-canvas rectangle! draw-line! wrapped-lines draw-picture-in! canvas->png read-png)

(defstruct canvas (width height points) final: #t) ; three bytes for each point
(defstruct picture (width height points) final: #t) ; four: red, green, blue and how much of it covers
(def (new-canvas w h) (make-canvas w h (make-u8vector (* 3 w h) 255)))
(def (inside c x0 y0 x1 y1) (values (max 0 x0) (max 0 y0) (min (canvas-width c) x1) (min (canvas-height c) y1)))
(def (rectangle! c x0 y0 x1 y1 colour)      ; colour: a list of three
  (let-values (((x0 y0 x1 y1) (inside c x0 y0 x1 y1)) ((r g b) (apply values colour)) ((p) (canvas-points c)) ((w) (canvas-width c)))
    (do ((y y0 (+ y 1))) ((>= y y1))
      (do ((x x0 (+ x 1)) (i (* 3 (+ (* y w) x0)) (+ i 3))) ((>= x x1)) (u8vector-set! p i r) (u8vector-set! p (+ i 1) g) (u8vector-set! p (+ i 2) b)))))

;;; Text

;; one line in a shade of grey, from x on, standing on y; box: (x0 y0 x1 y1), outside of which nothing is drawn
(def (draw-line! c f size s x y grey box)
  (let-values (((bx0 by0 bx1 by1) (apply inside c box)) ((p) (canvas-points c)) ((w) (canvas-width c)))
    (let loop ((i 0) (pen (* 64 x)))
      (when (and (< i (string-length s)) (< (quotient pen 64) bx1))
        (let* ((g (glyph-of f (string-ref s i))) (m (glyph-mask f g size (modulo pen 64))))
          (when m
            (let ((left (+ (quotient pen 64) (mask-x m))) (top (+ y (mask-y m))) (mw (mask-width m)) (shades (mask-shades m)))
              (do ((py (max by0 top) (+ py 1))) ((>= py (min by1 (+ top (mask-height m)))))
                (do ((px (max bx0 left) (+ px 1))) ((>= px (min bx1 (+ left mw))))
                  (let (a (u8vector-ref shades (+ (* mw (- py top)) (- px left))))
                    (unless (zero? a)
                      (let (at (* 3 (+ (* py w) px)))
                        (do ((k 0 (+ k 1))) ((= k 3)) (u8vector-set! p (+ at k) (quotient (+ (* (u8vector-ref p (+ at k)) (- 255 a)) (* grey a)) 255))))))))))
          (loop (+ i 1) (+ pen (glyph-advance f g size))))))))
;; a text's words in lines no wider than so many points; a word that is wider has one of its own. most: lines nobody would see aren't made
(def (wrapped-lines f size s width most)
  (let ((space (glyph-advance f (glyph-of f #\space) size)) (room (* 64 width)) (words (let loop ((l (string->list s)) (word []) (out [])) (cond ((null? l) (reverse (cons (list->string (reverse word)) out))) ((char=? (car l) #\space) (loop (cdr l) [] (cons (list->string (reverse word)) out))) (else (loop (cdr l) (cons (car l) word) out))))))
    (let loop ((l words) (line []) (w 0) (lines []))
      (let (ended (lambda () (cons (let (words (reverse line)) (foldl (lambda (x s) (if (string=? s "") x (string-append s " " x))) (if (null? words) "" (car words)) (if (null? words) [] (cdr words)))) lines)))
        (cond
         ((>= (length lines) most) (reverse lines))
         ((null? l) (reverse (if (null? line) lines (ended))))
         (else
          (let* ((mine (text-width f size (car l))) (wide (if (null? line) mine (+ w space mine))))
            (cond ((<= wide room) (loop (cdr l) (cons (car l) line) wide lines)) ((pair? line) (loop l [] 0 (ended))) (else (loop (cdr l) [] 0 (cons (car l) lines)))))))))))

;;; A picture in a box, as large as fits, in its middle

(def (draw-picture-in! c x0 y0 x1 y1 pic)
  (let* ((w (- x1 x0)) (h (- y1 y0)) (sw (picture-width pic)) (sh (picture-height pic)) (scale (if (> (/ sw sh) (/ w h)) (/ w sw) (/ h sh))) (whole (lambda (v) (max 1 (floor (+ 1/2 v))))) (dw (min w (whole (* sw scale)))) (dh (min h (whole (* sh scale)))))
    (scaled-onto! c (+ x0 (quotient (- w dw) 2)) (+ y0 (quotient (- h dh) 2)) dw dh pic)))
(def (weight t) (if (< t 1.) (+ (* (- (* 1.5 t) 2.5) t t) 1.) (+ (* (- (* (+ (* -.5 t) 2.5) t) 4.) t) 2.)))
(def (shares to from)                       ; for each point of `to`: the first of `from` that counts, and how much each does
  (let* ((scale (exact->inexact (/ from to))) (half (if (> scale 1.) (* 2. scale) 2.)) (by (if (> scale 1.) (/ 1. scale) 1.)))
    (list->vector
      (map (lambda (x)
             (let* ((center (- (* (+ x .5) scale) .5)) (i (max 0 (inexact->exact (floor (- center half))))) (j (max (+ i 1) (min from (inexact->exact (ceiling (+ center half))))))
                    (l (map (lambda (k) (let (t (abs (* (- center k) by))) (if (>= t 2.) 0. (weight t)))) (iota (- j i) i))) (sum (foldl + 0. l)))
               (cons i (list->f64vector (map (lambda (v) (/ v sum)) l)))))
           (iota to)))))
(def (scaled-onto! c x0 y0 dw dh pic)
  (let* ((sw (picture-width pic)) (sh (picture-height pic)) (from (picture-points pic)) (across (shares dw sw)) (along (shares dh sh)) (between (make-f64vector (* 4 dw sh) 0.)) (p (canvas-points c)) (w (canvas-width c)))
    (do ((y 0 (+ y 1))) ((= y sh))
      (do ((x 0 (+ x 1))) ((= x dw))
        (let* ((share (vector-ref across x)) (first (car share)) (v (cdr share)) (n (f64vector-length v)))
          (let loop ((k 0) (r 0.) (g 0.) (b 0.) (a 0.))
            (if (= k n) (let (at (* 4 (+ (* y dw) x))) (f64vector-set! between at r) (f64vector-set! between (+ at 1) g) (f64vector-set! between (+ at 2) b) (f64vector-set! between (+ at 3) a))
              (let* ((at (* 4 (+ (* y sw) first k))) (cover (u8vector-ref from (+ at 3))) (s (* (f64vector-ref v k) cover)) (t (/ s 255.)))
                (loop (+ k 1) (+ r (* t (u8vector-ref from at))) (+ g (* t (u8vector-ref from (+ at 1)))) (+ b (* t (u8vector-ref from (+ at 2)))) (+ a s))))))))
    (do ((y 0 (+ y 1))) ((= y dh))
      (let* ((share (vector-ref along y)) (first (car share)) (v (cdr share)) (n (f64vector-length v)))
        (do ((x 0 (+ x 1))) ((= x dw))
          (let* ((sum (lambda (part) (let loop ((k 0) (s 0.)) (if (= k n) s (loop (+ k 1) (+ s (* (f64vector-ref v k) (f64vector-ref between (+ part (* 4 (+ (* (+ first k) dw) x)))))))))))
                 (a (max 0. (min 255. (sum 3)))) (at (* 3 (+ (* (+ y0 y) w) x0 x))))
            (do ((k 0 (+ k 1))) ((= k 3))
              (u8vector-set! p (+ at k) (max 0 (min 255 (inexact->exact (floor (+ .5 (max 0. (min a (sum k))) (* (u8vector-ref p (+ at k)) (- 1. (/ a 255.))))))))))))))))

;;; PNG

(def (four n) (u8vector (bitwise-and (arithmetic-shift n -24) 255) (bitwise-and (arithmetic-shift n -16) 255) (bitwise-and (arithmetic-shift n -8) 255) (bitwise-and n 255)))
(def crcs (list->vector (map (lambda (n) (let loop ((c n) (k 8)) (if (zero? k) c (loop (if (odd? c) (bitwise-xor #xEDB88320 (arithmetic-shift c -1)) (arithmetic-shift c -1)) (- k 1))))) (iota 256))))
(def (crc bytes) (let loop ((i 0) (c #xFFFFFFFF)) (if (= i (u8vector-length bytes)) (bitwise-xor c #xFFFFFFFF) (loop (+ i 1) (bitwise-xor (vector-ref crcs (bitwise-and (bitwise-xor c (u8vector-ref bytes i)) 255)) (arithmetic-shift c -8))))))
(def signature '#u8(137 80 78 71 13 10 26 10))
(def (canvas->png c)
  (let* ((w (canvas-width c)) (h (canvas-height c)) (long (* 3 w)) (rows (make-u8vector (* h (+ 1 long)) 0)))
    (def (part name data) (let (named (u8vector-append (string->utf8 name) data)) (u8vector-append (four (u8vector-length data)) named (four (crc named)))))
    (do ((y 0 (+ y 1))) ((= y h)) (subu8vector-move! (canvas-points c) (* y long) (* (+ y 1) long) rows (+ 1 (* y (+ 1 long)))))
    (u8vector-append signature (part "IHDR" (u8vector-append (four w) (four h) '#u8(8 2 0 0 0))) (part "IDAT" (compress rows)) (part "IEND" '#u8()))))
(def most-points 4194304)                   ; 2048 times 2048: what is larger isn't drawn
(def (read-png b) (with-catch (lambda (_) #f) (lambda () (read-png* b))))
(def (parts-of b)                           ; its parts up to the end: ((name . bytes) …)
  (let loop ((at 8) (out []))
    (let* ((big (lambda (at) (let loop ((k 0) (v 0)) (if (= k 4) v (loop (+ k 1) (+ (* 256 v) (u8vector-ref b (+ at k)))))))) (n (big at)) (name (utf8->string (subu8vector b (+ at 4) (+ at 8)))) (to (+ at 8 n)))
      (if (string=? name "IEND") (reverse out) (loop (+ to 4) (cons (cons name (subu8vector b (+ at 8) to)) out))))))
(def weave '((0 0 8 8) (4 0 8 8) (0 4 4 8) (2 0 4 4) (0 2 2 4) (1 0 2 2) (0 1 1 2)))
(def (read-png* b)
  (unless (and (> (u8vector-length b) 33) (equal? (subu8vector b 0 8) signature)) (error "no PNG"))
  (let* ((parts (parts-of b)) (part (lambda (name) (let (p (assoc name parts)) (and p (cdr p))))) (head (part "IHDR")) (big (lambda (at) (foldl (lambda (i v) (+ (* 256 v) (u8vector-ref head (+ at i)))) 0 '(0 1 2 3))))
         (w (big 0)) (h (big 4)) (depth (u8vector-ref head 8)) (kind (u8vector-ref head 9)) (each (cond ((assv kind '((0 . 1) (2 . 3) (3 . 1) (4 . 2) (6 . 4))) => cdr) (else (error "no kind of PNG"))))
         (palette (or (part "PLTE") (u8vector))) (see (part "tRNS")))
    (unless (and (> w 0) (> h 0) (<= (* w h) most-points) (memv depth '(1 2 4 8 16)) (or (memv kind '(0 3)) (>= depth 8)) (not (and (= depth 16) (= kind 3)))) (error "a PNG that isn't drawn"))
    (let* ((passes (map (lambda (p) (with ([x y dx dy] p) (let* ((pw (quotient (+ (- w x) dx -1) dx)) (ph (quotient (+ (- h y) dy -1) dy)) (none? (or (<= pw 0) (<= ph 0)))) [x y dx dy pw (if none? 0 ph) (quotient (+ (* pw each depth) 7) 8)])))
                        (if (= (u8vector-ref head 12) 1) weave '((0 0 1 1)))))
           (need (foldl (lambda (p n) (+ n (* (list-ref p 5) (+ 1 (list-ref p 6))))) 0 passes)) (rows (make-u8vector need)) (points (make-u8vector (* 4 w h))) (step (max 1 (quotient (* each depth) 8))))
      (using (r (open-inflate-reader (open-buffered-reader (u8vector-concatenate (filter-map (lambda (p) (and (string=? (car p) "IDAT") (cdr p))) parts)))) : Reader)
        (unless (= (r.read rows 0 need need) need) (error "it ends too early")))
      (foldl
        (lambda (p from)
          (with ([x0 y0 dx dy pw ph long] p)
            (do ((y 0 (+ y 1))) ((= y ph))
              (let* ((at (+ from (* y (+ long 1)))) (how (u8vector-ref rows at)) (here (+ at 1)) (above (- here long 1)) (left (lambda (i) (if (< i step) 0 (u8vector-ref rows (+ here (- i step)))))) (up (lambda (i) (if (or (zero? y) (< i 0)) 0 (u8vector-ref rows (+ above i))))))
                (def (undo! guess) (do ((i 0 (+ i 1))) ((= i long)) (u8vector-set! rows (+ here i) (bitwise-and (+ (u8vector-ref rows (+ here i)) (guess i)) 255))))
                (case how
                  ((0) (void)) ((1) (undo! left)) ((2) (undo! up)) ((3) (undo! (lambda (i) (quotient (+ (left i) (up i)) 2))))
                  ((4) (undo! (lambda (i) (let* ((a (left i)) (b (up i)) (c (if (< i step) 0 (up (- i step)))) (pa (abs (- b c))) (pb (abs (- a c))) (pc (abs (- (+ a b) (* 2 c))))) (cond ((and (<= pa pb) (<= pa pc)) a) ((<= pb pc) b) (else c))))))
                  (else (error "a row that isn't one")))
                (let* ((raw (lambda (i) (cond ((= depth 8) (u8vector-ref rows (+ here i))) ((= depth 16) (+ (* 256 (u8vector-ref rows (+ here (* 2 i)))) (u8vector-ref rows (+ here (* 2 i) 1))))
                                              (else (let (bit (* i depth)) (bitwise-and (arithmetic-shift (u8vector-ref rows (+ here (quotient bit 8))) (- (modulo bit 8) (- 8 depth))) (- (arithmetic-shift 1 depth) 1)))))))
                       (most (- (arithmetic-shift 1 depth) 1)) (shade (lambda (v) (if (= depth 8) v (quotient (* v 255) most)))) (clear? (lambda (vs) (and see (= (u8vector-length see) (* 2 (length vs))) (let loop ((k 0) (l vs)) (or (null? l) (and (= (car l) (+ (* 256 (u8vector-ref see k)) (u8vector-ref see (+ k 1)))) (loop (+ k 2) (cdr l)))))))))
                  (do ((x 0 (+ x 1))) ((= x pw))
                    (let ((to (* 4 (+ (* w (+ y0 (* y dy))) x0 (* x dx)))) (i (* x each)))
                      (def (put! r g b a) (u8vector-set! points to r) (u8vector-set! points (+ to 1) g) (u8vector-set! points (+ to 2) b) (u8vector-set! points (+ to 3) a))
                      (case kind
                        ((0) (let* ((v (raw i)) (g (shade v))) (put! g g g (if (clear? [v]) 0 255)))) ((4) (let (g (shade (raw i))) (put! g g g (shade (raw (+ i 1))))))
                        ((3) (let* ((v (raw i)) (k (* 3 v))) (put! (u8vector-ref palette k) (u8vector-ref palette (+ k 1)) (u8vector-ref palette (+ k 2)) (if (and see (< v (u8vector-length see))) (u8vector-ref see v) 255))))
                        (else (let ((r (raw i)) (g (raw (+ i 1))) (b (raw (+ i 2)))) (put! (shade r) (shade g) (shade b) (cond ((= kind 6) (shade (raw (+ i 3)))) ((clear? [r g b]) 0) (else 255)))))))))))
            (+ from (* ph (+ long 1)))))
        0 passes)
      (make-picture w h points))))
