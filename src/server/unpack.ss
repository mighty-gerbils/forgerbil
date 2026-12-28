;;; unpack.ss: looks into archives somebody sent: a .zip's list and single files, a .tar's files one after the other, plain or gzip.
;;; Nothing is ever written to the disk, names are only compared, and what comes out is counted: a small file that unpacks to a huge one is refused.
(import (only-in "places" program-at path-line scratch) :std/io :std/encoding/zlib :std/string/misc :std/os/process (only-in "git" starter starter?))
(export #t)

(def (bad-archive why) (error (string-append "bad archive: " why)))
(def (bad-archive? e) (and (Error? e) (string? (Error-message e)) (string-prefix? "bad archive: " (Error-message e))))
(def (little b at n) (let loop ((i (- n 1)) (v 0)) (if (< i 0) v (loop (- i 1) (+ (* v 256) (u8vector-ref b (+ at i)))))))
(def (name-text b) (with-catch (lambda (_) (list->string (map integer->char (u8vector->list b)))) (lambda () (utf8->string b))))
;; all of what a reader has, or up to n bytes of it
(def (read-up-to (r : Reader) n) (let* ((b (make-u8vector n)) (got (let loop ((at 0)) (if (= at n) at (let (k (r.read b at n 0)) (if (zero? k) at (loop (+ at k)))))))) (if (= got n) b (subu8vector b 0 got))))

;;; Zip: read from its list at the end

(defstruct zipped (name method packed size at) final: #t)
(def (with-file path use) (let (p (open-input-file path)) (unwind-protect (use p (file-size path)) (close-port p))))
(def (piece p at n) (input-port-byte-position p at) (let* ((b (make-u8vector n)) (got (read-subu8vector b 0 n p n))) (if (= got n) b (bad-archive "it ends too early"))))
(def (zip-entries path)
  (with-file path
    (lambda (p size)
      (let* ((tail (min size 65557)) (b (piece p (- size tail) tail))
             (end (let loop ((i (- tail 22))) (cond ((< i 0) (bad-archive "not a zip")) ((and (= (u8vector-ref b i) 80) (= (little b i 4) 101010256)) i) (else (loop (- i 1))))))
             (n (little b (+ end 10) 2)) (length* (little b (+ end 12) 4)) (from (little b (+ end 16) 4)))
        (when (or (> (+ from length*) size) (> length* 16777216)) (bad-archive "its list isn't where it should be"))
        (let (l (piece p from length*))
          (let loop ((at 0) (n n) (out []))
            (if (zero? n) (reverse out)
              (begin
                (unless (and (<= (+ at 46) length*) (= (little l at 4) 33639248)) (bad-archive "its list is broken"))
                (let* ((name (little l (+ at 28) 2)) (extra (little l (+ at 30) 2)) (note (little l (+ at 32) 2)) (next (+ at 46 name extra note)))
                  (when (> next length*) (bad-archive "its list is broken"))
                  (loop next (- n 1) (cons (make-zipped (name-text (subu8vector l (+ at 46) (+ at 46 name))) (little l (+ at 10) 2) (little l (+ at 20) 4) (little l (+ at 24) 4) (little l (+ at 42) 4)) out)))))))))))
;; one file's bytes, `most` at most: then the rest is left out, or it is a fault
(def (zip-file path z most cut?: (cut? #f))
  (when (and (not cut?) (> (zipped-size z) most)) (bad-archive "a file in it is too big"))
  (with-file path
    (lambda (p size)
      (let* ((h (piece p (zipped-at z) 30)) (from (+ (zipped-at z) 30 (little h 26 2) (little h 28 2))) (n (min (zipped-size z) most)))
        (unless (= (little h 0 4) 67324752) (bad-archive "a file isn't where it should be"))
        (when (> (+ from (zipped-packed z)) size) (bad-archive "it ends too early"))
        (case (zipped-method z)
          ((0) (piece p from (min n (zipped-packed z))))
          ((8)                              ; :std reads zlib's form: its two bytes in front, and its sum at the end is never reached
           (let* ((packed (piece p from (if cut? (min (zipped-packed z) (+ 1024 (* 2 most))) (zipped-packed z)))) (r (open-inflate-reader (open-buffered-reader (u8vector-append (u8vector 120 156) packed)))))
             (read-up-to r n)))
          (else (bad-archive "a file is packed in a way that isn't known")))))))

;;; Tar

;; each: (lambda (name size (lambda (most) bytes)) …) for every plain file; what it doesn't read is skipped. A true answer ends it and is the result
(def (tar-find open each most: (most 1073741824) all?: (all? #f)) ; most: bytes altogether, unpacked, in two million parts at most; all?: folders and links too, as empty ones
  (call-with-reader* open
    (lambda ((r : Reader))
      (let ((block (make-u8vector 512)) (sink (make-u8vector 65536)) (left most) (parts 2000000) (names 134217728))
        (def (full! b n) (let loop ((at 0)) (if (= at n) #t (let (k (r.read b at n 0)) (if (zero? k) (if (zero? at) #f (bad-archive "it ends too early")) (loop (+ at k)))))))
        (def (spend! n) (set! left (- left n)) (when (< left 0) (bad-archive "it unpacks to too much")))
        (def (skip! n) (spend! n) (let loop ((n n)) (when (> n 0) (let (k (r.read sink 0 (min n 65536) 0)) (when (zero? k) (bad-archive "it ends too early")) (loop (- n k))))))
        (def (text at n) (let (to (let loop ((i at)) (if (or (= i (+ at n)) (zero? (u8vector-ref block i))) i (loop (+ i 1))))) (name-text (subu8vector block at to))))
        (def (number at n) (if (> (u8vector-ref block at) 127) (bad-archive "a file in it is too big") (or (string->number (string-trim (text at n)) 8) 0)))
        (def (take n) (set! names (- names n)) (when (or (> n 1048576) (< names 0)) (bad-archive "a name in it is too long")) (spend! n) (let (b (make-u8vector n)) (when (> n 0) (unless (full! b n) (bad-archive "it ends too early"))) (skip! (modulo (- n) 512)) b))
        (let loop ((long #f))
          (spend! 512) (set! parts (- parts 1)) (when (< parts 0) (bad-archive "it holds too many files"))
          (if (or (not (full! block 512)) (zero? (u8vector-ref block 0))) #f
            (let* ((name (text 0 100)) (size (number 124 12)) (kind (integer->char (u8vector-ref block 156))) (before (if (string-prefix? "ustar" (text 257 6)) (text 345 155) "")) (pad (modulo (- size) 512)))
              (case kind
                ((#\L) (let (b (take size)) (loop (name-text (let (n (let find ((i 0)) (if (or (= i (u8vector-length b)) (zero? (u8vector-ref b i))) i (find (+ i 1))))) (subu8vector b 0 n))))))
                ((#\x) (loop (or (pax-path (name-text (take size))) long)))
                ((#\0 #\nul #\7)
                 (let* ((read? #f) (answer (each (or long (if (string=? before "") name (string-append before "/" name))) size
                                             (lambda (most) (when (> size most) (bad-archive "a file in it is too big")) (set! read? #t) (spend! size) (let (b (make-u8vector size)) (when (> size 0) (unless (full! b size) (bad-archive "it ends too early"))) b)))))
                   (or answer (begin (skip! (if read? pad (+ size pad))) (loop #f)))))
                (else (or (and all? (memv kind '(#\1 #\2 #\3 #\4 #\5 #\6)) (each (or long (if (string=? before "") name (string-append before "/" name))) 0 (lambda (_) (u8vector)))) (begin (skip! (+ size pad)) (loop #f))))))))))))
(def (pax-path s)                           ; "23 path=…\n"
  (let loop ((l (string-split s #\newline)))
    (cond ((null? l) #f) ((let (i (string-index (car l) #\space)) (and i (let (rest (substring (car l) (+ i 1) (string-length (car l)))) (and (string-prefix? "path=" rest) (substring rest 5 (string-length rest)))))) => identity) (else (loop (cdr l))))))
;; what a program makes of a file, to be read like one: (tar-find (unpacked-by "/usr/bin/bunzip2" "-c" path) …)
(def (unpacked-by program . args)
  (lambda (use)
    (using (p (start-process! (program-at program) (cons (path-strip-directory program) args) directory: (scratch) environment: [path-line] gxexec: starter? helper: starter) : Process)
      (unwind-protect
       (begin (with-catch void (lambda () (Closer-close (p.stdin)))) (use (p.stdout)))
       (begin (with-catch void (lambda () (p.signal 9))) (with-catch void (lambda () (p.wait))) (p.close))))))
;; open: a path, bytes or (lambda (use) …); gzip is unpacked, what else it may be is read as it is
(def (call-with-reader* open use)
  (def (go (b : BufferedReader))
    (let* ((x (b.peek-u8)) (gzip? (eqv? x 31)))
      (if gzip? (using (r (open-inflate-reader b) : Reader) (unwind-protect (use r) (r.close))) (use (Reader b)))))
  (cond ((procedure? open) (open (lambda (r) (go (open-buffered-reader r))))) ((u8vector? open) (go (open-buffered-reader open))) (else (call-with-file-reader open (lambda (r) (go (open-buffered-reader r)))))))
