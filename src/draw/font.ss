;;; font.ss: letters of a TrueType font as pictures, without hinting: what golang/freetype makes of them, to within a shade. Kerning isn't looked at
;;; (Go's font has none). The font is a file of ours, never somebody's.
(import (only-in "../text/lists" append-all))
(export read-font font? glyph-of glyph-advance glyph-mask text-width (struct-out mask))

(defstruct font (bytes tables cmap unit long? wide loaded) final: #t)
(defstruct mask (x y width height shades) final: #t) ; x, y: from the pen's place on the line; shades: 0 to 255 for each point

(def (u16 b i) (+ (* 256 (u8vector-ref b i)) (u8vector-ref b (+ i 1))))
(def (s16 b i) (let (v (u16 b i)) (if (>= v 32768) (- v 65536) v)))
(def (u32 b i) (+ (* 65536 (u16 b i)) (u16 b (+ i 2))))
(def (read-font path)
  (let* ((b (call-with-input-file path (lambda (p) (let* ((n (file-size path)) (b (make-u8vector n))) (read-subu8vector b 0 n p) b)))) (tables (make-hash-table-string)))
    (for-each (lambda (i) (let (at (+ 12 (* 16 i))) (hash-put! tables (utf8->string (subu8vector b at (+ at 4))) (u32 b (+ at 8))))) (iota (u16 b 4)))
    (let* ((head (hash-ref tables "head")) (hhea (hash-ref tables "hhea")) (cmap (hash-ref tables "cmap")))
      (make-font b tables (+ cmap (u32 b (+ cmap 8))) (u16 b (+ head 18)) (not (zero? (u16 b (+ head 50)))) (u16 b (+ hhea 34)) (make-hash-table-eqv)))))

;; a letter's number in the font (its table of format 4), 0 for one it doesn't have
(def (glyph-of f c)
  (let* ((b (font-bytes f)) (at (font-cmap f)) (n (quotient (u16 b (+ at 6)) 2)) (ends (+ at 14)) (starts (+ ends (* 2 n) 2)) (deltas (+ starts (* 2 n))) (offsets (+ deltas (* 2 n))) (c (char->integer c)))
    (if (> c 65535) 0
      (let loop ((i 0))
        (cond
         ((= i n) 0) ((< (u16 b (+ ends (* 2 i))) c) (loop (+ i 1))) ((> (u16 b (+ starts (* 2 i))) c) 0)
         (else
          (let ((delta (u16 b (+ deltas (* 2 i)))) (o (+ offsets (* 2 i))))
            (if (zero? (u16 b o)) (modulo (+ c delta) 65536)
              (let (g (u16 b (+ o (u16 b o) (* 2 (- c (u16 b (+ starts (* 2 i)))))))) (if (zero? g) 0 (modulo (+ g delta) 65536)))))))))))

;; everything below is in 64ths of a point, as freetype has it. size: how high letters are, in points
(def (scaled f size v) (let ((v (* v size 64)) (unit (font-unit f))) (if (>= v 0) (quotient (+ v (quotient unit 2)) unit) (- (quotient (+ (- v) (quotient unit 2)) unit)))))
(def (metrics f g)                          ; => its width and how far left of its own zero it begins, in the font's units
  (let* ((b (font-bytes f)) (at (hash-ref (font-tables f) "hmtx")) (wide (font-wide f)))
    (if (< g wide) (values (u16 b (+ at (* 4 g))) (s16 b (+ at (* 4 g) 2))) (values (u16 b (+ at (* 4 (- wide 1)))) (s16 b (+ at (* 4 wide) (* 2 (- g wide))))))))
(def (glyph-advance f g size) (let-values (((wide _) (metrics f g))) (scaled f size wide)))
(def (text-width f size s) (let loop ((i 0) (w 0)) (if (= i (string-length s)) w (loop (+ i 1) (+ w (glyph-advance f (glyph-of f (string-ref s i)) size))))))

;; its outlines: lists of points, each (on the curve? x . y)
(def (contours f g size (depth 0))
  (let* ((b (font-bytes f)) (loca (hash-ref (font-tables f) "loca")) (glyf (hash-ref (font-tables f) "glyf"))
         (place (lambda (g) (if (font-long? f) (u32 b (+ loca (* 4 g))) (* 2 (u16 b (+ loca (* 2 g))))))) (from (+ glyf (place g))) (to (+ glyf (place (+ g 1)))))
    (if (or (> (+ from 10) to) (> depth 8)) []
      (let (n (s16 b from)) (if (>= n 0) (simple f b (+ from 10) n size) (compound f b (+ from 10) size depth))))))
(def (simple f b at n size)
  (let* ((ends (map (lambda (i) (+ 1 (u16 b (+ at (* 2 i))))) (iota n))) (at (+ at (* 2 n))) (at (+ at 2 (u16 b at))) (count (if (null? ends) 0 (last ends))) (flags (make-vector count 0)))
    (def (coordinates at short same)        ; => a vector, and where the next begins
      (let (v (make-vector count 0))
        (let loop ((i 0) (at at) (x 0))
          (if (= i count) (values v at)
            (let (flag (vector-ref flags i))
              (let-values (((x at) (cond ((not (zero? (bitwise-and flag short))) (values ((if (zero? (bitwise-and flag same)) - +) x (u8vector-ref b at)) (+ at 1))) ((zero? (bitwise-and flag same)) (values (+ x (s16 b at)) (+ at 2))) (else (values x at)))))
                (vector-set! v i (scaled f size x)) (loop (+ i 1) at x)))))))
    (let (at (let loop ((i 0) (at at))
               (if (>= i count) at
                 (let* ((flag (u8vector-ref b at)) (more (if (zero? (bitwise-and flag 8)) 0 (u8vector-ref b (+ at 1)))) (next (min count (+ i 1 more))))
                   (do ((j i (+ j 1))) ((= j next)) (vector-set! flags j flag)) (loop next (+ at (if (zero? (bitwise-and flag 8)) 1 2)))))))
      (let*-values (((xs at) (coordinates at 2 16)) ((ys _) (coordinates at 4 32)))
        (let loop ((from 0) (ends ends) (out []))
          (if (null? ends) (reverse out)
            (loop (car ends) (cdr ends) (cons (map (lambda (i) (cons (odd? (vector-ref flags i)) (cons (vector-ref xs i) (vector-ref ys i)))) (iota (- (car ends) from) from)) out))))))))
(def (compound f b at size depth)
  (let loop ((at at) (out []))
    (let* ((flags (u16 b at)) (g (u16 b (+ at 2))) (words? (odd? flags)) (has? (lambda (bit) (not (zero? (bitwise-and flags bit))))) (s8 (lambda (i) (let (v (u8vector-ref b i)) (if (> v 127) (- v 256) v))))
           (dx (scaled f size (if words? (s16 b (+ at 4)) (s8 (+ at 4))))) (dy (scaled f size (if words? (s16 b (+ at 6)) (s8 (+ at 5))))) (at (+ at (if words? 8 6)))
           (by (cond ((has? 8) (let (v (s16 b at)) [v 0 0 v])) ((has? 64) [(s16 b at) 0 0 (s16 b (+ at 2))]) ((has? 128) (map (lambda (i) (s16 b (+ at i))) '(0 2 4 6))) (else #f))) (at (+ at (cond ((has? 8) 2) ((has? 64) 4) ((has? 128) 8) (else 0))))
           (times (lambda (v m) (arithmetic-shift (+ (* v m) 8192) -14))) (grid (lambda (v) (if (has? 4) (* 64 (floor (/ (+ v 32) 64))) v)))
           (moved (lambda (p) (let ((x (cadr p)) (y (cddr p))) (let-values (((x y) (if by (with ([a b c d] by) (values (+ (times x a) (times y c)) (+ (times x b) (times y d)))) (values x y)))) (cons (car p) (cons (+ x (grid dx)) (+ y (grid dy))))))))
           (out (append out (if (has? 2) (map (cut map moved <>) (contours f g size (+ depth 1))) []))))
      (if (has? 32) (loop at out) out))))

;; a glyph's picture when the pen is fx 64ths right of a whole point, or #f: there is nothing to see
(def (glyph-mask f g size fx)
  (let (key (+ (* g 1048576) (* size 128) fx))
    (let (had (hash-get (font-loaded f) key))
      (if had (if (mask? had) had #f)
        (let* ((all (contours f g size)) (b (font-bytes f)) (at (+ (hash-ref (font-tables f) "glyf") (if (font-long? f) (u32 b (+ (hash-ref (font-tables f) "loca") (* 4 g))) (* 2 (u16 b (+ (hash-ref (font-tables f) "loca") (* 2 g)))))))
               (left (let-values (((_ lsb) (metrics f g))) (if (null? all) 0 (scaled f size (- (s16 b (+ at 2)) lsb))))) ; its own zero, when that isn't the pen's
               (m (and (pair? (append-all all)) (drawn (map (cut map (lambda (p) (cons (car p) (cons (- (cadr p) left) (cddr p)))) <>) all) fx))))
          (when (> (hash-length (font-loaded f)) 4000) (hash-clear! (font-loaded f)))
          (hash-put! (font-loaded f) key (or m 'nothing)) m)))))
(def (down v) (arithmetic-shift v -6))
(def (drawn all fx)
  (let* ((points (append-all all)) (xs (map cadr points)) (ys (map cddr points)) (x0 (down (+ fx (foldl min (car xs) xs)))) (x1 (down (+ fx 63 (foldl max (car xs) xs)))) (y0 (down (- (foldl max (car ys) ys)))) (y1 (down (- 63 (foldl min (car ys) ys))))
         (w (- x1 x0)) (h (- y1 y0)) (cells (make-f64vector (* (+ w 2) (+ h 1)) 0.)) (dx (- fx (* 64 x0))) (dy (- (* 64 y0))) (ax 0) (ay 0))
    (def (cell! row column v) (let (i (+ (* row (+ w 2)) column)) (f64vector-set! cells i (+ v (f64vector-ref cells i)))))
    ;; what a line covers of the points it goes through; the rest to its right is made up when a row is added up
    (def (line-to! bx by)
      (let*-values (((down?) (< ay by)) ((x y to-x to-y) (if down? (values ax ay bx by) (values bx by ax ay))) ((sign) (if down? 1. -1.)))
        (unless (= y to-y)
          (let* ((x (/ x 64.)) (y (/ y 64.)) (to-x (/ to-x 64.)) (to-y (/ to-y 64.)) (slope (/ (- to-x x) (- to-y y))))
            (let loop ((row (inexact->exact (floor y))) (x x) (y y))
              (when (< y to-y)
                (let* ((end (min to-y (+ row 1.))) (dy (- end y)) (next (if (= end to-y) to-x (+ x (* slope dy)))) (d (* sign dy)) (a (min x next)) (z (max x next)) (first (inexact->exact (floor a))) (past (inexact->exact (ceiling z))))
                  (if (<= past (+ first 1))
                    (let (right (* d (- (* .5 (+ x next)) first))) (cell! row first (- d right)) (cell! row (+ first 1) right))
                    (let* ((s (/ 1. (- z a))) (covered (lambda (c) (let (v (- c a)) (cond ((<= v 0.) 0.) ((>= c z) (- c (* .5 (+ a z)))) (else (* .5 s v v))))))) ; how much of the row left of c lies right of the line
                      (let each ((c first) (before 0.) (last 0.))
                        (if (<= c past)
                          (let* ((v (covered (+ c 1.))) (mine (- v before))) (cell! row c (* d (- mine last))) (each (+ c 1) v mine))
                          (void)))))
                  (loop (+ row 1) next end)))))))
      (set! ax bx) (set! ay by))
    (def (curve-to! bx by cx cy)
      (let (splits (let loop ((d (quotient (max (abs (+ ax (* -2 bx) cx)) (abs (+ ay (* -2 by) cy))) 64)) (n 0)) (if (zero? d) n (loop (quotient d 4) (+ n 1)))))
        (let split ((n splits) (x0 ax) (y0 ay) (x1 bx) (y1 by) (x2 cx) (y2 cy))
          (if (zero? n) (begin (line-to! (quotient (+ x0 (* 2 x1) x2) 4) (quotient (+ y0 (* 2 y1) y2) 4)) (line-to! x2 y2))
            (let* ((half (lambda (a b) (quotient (+ a b) 2))) (xa (half x0 x1)) (ya (half y0 y1)) (xb (half x1 x2)) (yb (half y1 y2)) (xm (half xa xb)) (ym (half ya yb)))
              (split (- n 1) x0 y0 xa ya xm ym) (split (- n 1) xm ym xb yb x2 y2))))))
    (for-each
      (lambda (c)
        (let* ((c (map (lambda (p) (cons (car p) (cons (+ dx (cadr p)) (- dy (cddr p))))) c)) (half (lambda (p q) (cons (quotient (+ (cadr p) (cadr q)) 2) (quotient (+ (cddr p) (cddr q)) 2)))))
          (when (pair? c)
            (let-values (((start others) (cond ((caar c) (values (cdar c) (cdr c))) ((car (last c)) (values (cdr (last c)) (reverse (cdr (reverse c))))) (else (values (half (car c) (last c)) c)))))
              (set! ax (car start)) (set! ay (cdr start))
              (let loop ((l others) (before #f))    ; before: a point off the curve that waits for the next
                (if (null? l) (if before (curve-to! (cadr before) (cddr before) (car start) (cdr start)) (line-to! (car start) (cdr start)))
                  (let (p (car l))
                    (cond
                     ((and (car p) before) (curve-to! (cadr before) (cddr before) (cadr p) (cddr p)) (loop (cdr l) #f))
                     ((car p) (line-to! (cadr p) (cddr p)) (loop (cdr l) #f))
                     (before (let (m (half before p)) (curve-to! (cadr before) (cddr before) (car m) (cdr m))) (loop (cdr l) p))
                     (else (loop (cdr l) p))))))))))
      all)
    (let (shades (make-u8vector (* w h) 0))
      (do ((row 0 (+ row 1))) ((= row h))
        (let loop ((c 0) (sum 0.))
          (when (< c w)
            (let* ((sum (+ sum (f64vector-ref cells (+ (* row (+ w 2)) c)))) (a (bitwise-and (inexact->exact (round (* 4096. (abs sum)))) 8191)) (a (cond ((> a 4096) (- 8192 a)) ((= a 4096) 4095) (else a)))) ; twice covered is a hole
              (u8vector-set! shades (+ (* row w) c) (quotient (+ (* 16 a) (quotient a 256)) 256)) (loop (+ c 1) sum)))))
      (make-mask x0 y0 w h shades))))
