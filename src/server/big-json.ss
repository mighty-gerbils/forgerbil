;;; big-json.ss: JSON with a file in it as one text of base64, as npm sends a package: the file goes aside as it comes and is known by its digests, the
;;; rest is read like any JSON. Held at once the whole would take ten times its size. Counted: bytes, depth, parts.
(import :std/io :std/string/misc :std/encoding/hex :std/encoding/json (only-in :std/crypto/random random-bytes) (only-in "web" no-nul-in?) (only-in "storage" forget-aside!) "packages")
(export json-with-files)

(def most-beside 16777216)                  ; what isn't such a file: names, a README
(def usual-text 65536)                      ; a text longer than this that is nothing but base64 is a file
(def values-of                              ; of each letter of base64; 64: "=", 255: none
  (let (v (make-u8vector 256 255))
    (let loop ((l (string->list "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")) (i 0)) (if (null? l) v (begin (u8vector-set! v (char->integer (car l)) i) (loop (cdr l) (+ i 1)))))))

;; use gets what the JSON says (#f: it can't be read) and (lambda (text) …), which tells the file that stood where this text stands now, or #f.
;; The files aside are gone afterwards, unless they were kept. fault: (lambda (status words) …) raises; most: bytes altogether
(def (json-with-files (reader : Reader) most fault use)
  (let ((in (make-u8vector 65536)) (at 0) (end 0) (left most) (out (open-output-u8vector)) (beside 0) (depth 0) (parts 0) (files []) (held (make-u8vector usual-text)))
    (def (next!)                            ; => a byte, or #f at the end
      (if (< at end) (let (b (u8vector-ref in at)) (set! at (+ at 1)) b)
        (let (n (reader.read in 0 65536 0))
          (if (zero? n) #f
            (begin (set! left (- left n)) (when (< left 0) (fault 413 "The request is too large")) (set! at 1) (set! end n) (u8vector-ref in 0))))))
    (def (keep! b) (set! beside (+ beside 1)) (when (> beside most-beside) (fault 413 "The request is too large")) (write-u8 b out))
    (def (between!)                         ; what isn't within a text
      (let (b (next!))
        (when b
          (keep! b)
          (case (integer->char b)
            ((#\") (text!))
            ((#\{ #\[) (set! depth (+ depth 1)) (set! parts (+ parts 1)) (when (or (> depth 100) (> parts 500000)) (fault 400 "The request has too many parts")) (between!))
            ((#\} #\]) (set! depth (- depth 1)) (between!))
            ((#\,) (set! parts (+ parts 1)) (when (> parts 500000) (fault 400 "The request has too many parts")) (between!))
            (else (between!))))))
    (def (text!)                            ; what follows a quotation mark: held until it is known what it is
      (let ()
        (def (give! n) (let loop ((i 0)) (when (< i n) (keep! (u8vector-ref held i)) (loop (+ i 1)))))
        (let loop ((n 0))
          (let (b (next!))
            (cond
             ((not b) (give! n))
             ((= b 34) (give! n) (keep! b) (between!))
             ((= 255 (u8vector-ref values-of b)) (give! n) (keep! b) (when (= b 92) (let (c (next!)) (when c (keep! c)))) (rest!))
             ((= n usual-text) (file! held b))
             (else (u8vector-set! held n b) (loop (+ n 1))))))))
    (def (rest!)                            ; of a text that is no file
      (let (b (next!))
        (when b
          (keep! b)
          (cond ((= b 34) (between!)) ((= b 92) (let (c (next!)) (when c (keep! c)) (rest!))) (else (rest!))))))
    (def (file! held b)
      (let* ((t (take-aside! (decoded held b) #f)) (name (string-append "a file aside: " (hex-encode (random-bytes 16)))))
        (set! files (cons (cons name t) files))
        (for-each keep! (u8vector->list (string->utf8 name))) (keep! 34) (between!)))
    ;; the bytes that these letters say, `held`, then b, then what comes up to the quotation mark
    (def ((decoded held b) take)
      (let ((buffer (make-u8vector 49152)) (n* 0) (sum* 0) (k* 0) (ends 0))
        (def (wrong) (fault 400 "A file in the request isn't base64"))
        (def (feed! (b : :u8vector) (from : :fixnum) (to : :fixnum)) ; => where it stopped: at the quotation mark, or at the end
          (let loop ((i from) (sum sum*) (k k*) (n n*))
            (let ((i (: i :fixnum)) (sum (: sum :fixnum)) (k (: k :fixnum)) (n (: n :fixnum)))
              (if (fx= i to) (begin (set! sum* sum) (set! k* k) (set! n* n) i)
                (let* ((c (u8vector-ref b i)) (v (u8vector-ref values-of c)))
                  (cond
                   ((fx< v 64)
                    (unless (eqv? ends 0) (wrong))
                    (let (sum (fx+ (fx* 64 sum) v))
                      (if (fx< k 3) (loop (fx+ i 1) sum (fx+ k 1) n)
                        (begin
                          (u8vector-set! buffer n (fxquotient sum 65536)) (u8vector-set! buffer (fx+ n 1) (fxand (fxquotient sum 256) 255)) (u8vector-set! buffer (fx+ n 2) (fxand sum 255))
                          (if (fx= n 49149) (begin (take buffer 49152) (loop (fx+ i 1) 0 0 0)) (loop (fx+ i 1) 0 0 (fx+ n 3)))))))
                   ((fx= c 34) (set! sum* sum) (set! k* k) (set! n* n) i)
                   ((fx= v 64) (set! ends (+ ends 1)) (when (> ends 2) (wrong)) (loop (fx+ i 1) sum k n))
                   (else (wrong))))))))
        (feed! held 0 (u8vector-length held)) (feed! (u8vector b) 0 1)
        (let loop ()
          (let (b (next!))                  ; the first of a new piece, or the next of this one
            (if (not b) (wrong)
              (let (stop (feed! in (- at 1) end)) (if (= stop end) (begin (set! at end) (loop)) (set! at (+ stop 1)))))))
        (unless (zero? (modulo (+ k* ends) 4)) (wrong))
        (let (rest (case k* ((0) (u8vector)) ((2) (u8vector (quotient sum* 16))) ((3) (u8vector (quotient sum* 1024) (modulo (quotient sum* 4) 256))) (else (wrong))))
          (when (> n* 0) (take buffer n*)) (take rest (u8vector-length rest)))))
    (unwind-protect
     (begin
       (between!)
       (use (with-catch (lambda (_) #f) (lambda () (let (v (string->json (utf8->string (get-output-u8vector out)) (JSONReadOptions object-as-hash: #t))) (and (no-nul-in? v) v))))
            (lambda (s) (let (f (assoc s files)) (and f (cdr f))))))
     (for-each (lambda (f) (forget-aside! (taken-path (cdr f)))) files))))
