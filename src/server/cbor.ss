;;; cbor.ss: reading CBOR (RFC 8949) as security keys write it: every length said beforehand, no tags.
(export cbor-read)

(def (broken why) (error (string-append "CBOR: " why)))
;; => (values what where-it-ends). Numbers, bytes (u8vector), text, lists as vectors, maps as lists of pairs, #t, #f, void for null.
;; What isn't whole, or nested deeper than eight times, is an error
(def (cbor-read (b : :u8vector) (at 0) (deep 8))
  (def end (u8vector-length b))
  (def (need n to) (unless (<= (+ to n) end) (broken "it ends too early")))
  (def (number-at i n) (need n i) (let loop ((k 0) (v 0)) (if (= k n) v (loop (+ k 1) (+ (* 256 v) (u8vector-ref b (+ i k)))))))
  (when (zero? deep) (broken "nested too deep"))
  (need 1 at)
  (let* ((first (u8vector-ref b at)) (kind (arithmetic-shift first -5)) (small (bitwise-and first 31)) (next (+ at 1)))
    (if (= kind 7) (case small ((20) (values #f next)) ((21) (values #t next)) ((22 23) (values (void) next)) (else (broken "a value that isn't known")))
      (let*-values (((n next) (cond ((< small 24) (values small next)) ((< small 28) (let (size (arithmetic-shift 1 (- small 24))) (values (number-at next size) (+ next size)))) (else (broken "a length that isn't said")))))
        (case kind
          ((0) (values n next)) ((1) (values (- -1 n) next))
          ((2 3) (need n next) (let (part (subu8vector b next (+ next n))) (values (if (= kind 2) part (utf8->string part)) (+ next n))))
          ((4) (need n next) (let loop ((k 0) (at next) (out [])) (if (= k n) (values (list->vector (reverse out)) at) (let-values (((x at) (cbor-read b at (- deep 1)))) (loop (+ k 1) at (cons x out))))))
          ((5) (need n next)
           (let loop ((k 0) (at next) (out []))
             (if (= k n) (values (reverse out) at)
               (let*-values (((key at) (cbor-read b at (- deep 1))) ((x at) (cbor-read b at (- deep 1)))) (when (assoc key out) (broken "a name twice in a map")) (loop (+ k 1) at (cons (cons key x) out))))))
          (else (broken "a tag")))))))
