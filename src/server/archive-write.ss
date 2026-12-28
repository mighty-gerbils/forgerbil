;;; archive-write.ss: a .zip or a .tar written as it comes, to where nothing can be changed afterwards (a pipe, too), with permissions and times.
;;; :std/encoding/zip wants all of it in memory. `through` puts gzip or a program (zstd, xz, bzip2 …) between the archive and where it goes.
(import (only-in "places" program-at) :std/io :std/interface :std/encoding/zlib :std/os/process :std/string/misc "git")
(export port-writer new-archive archive-folder! archive-file! archive-end! through program-for)

;; a port as a Writer. Closing it closes nothing: zlib's writer closes what it writes to
(defstruct port-end (port) final: #t)
(implement Closer port-end (close (lambda (self) (void))))
(implement Writer port-end (write (lambda (self buf start end) (write-subu8vector buf start end self.port) (fx- end start))))
(def (port-writer port) (Writer (make-port-end port)))
;; what is written goes to a procedure
(defstruct taker (take) final: #t)
(implement Closer taker (close (lambda (self) (void))))
(implement Writer taker (write (lambda (self buf start end) (self.take buf start end) (fx- end start))))

(def (little n k) (let (b (make-u8vector k 0)) (let loop ((i 0) (n n)) (if (= i k) b (begin (u8vector-set! b i (modulo n 256)) (loop (+ i 1) (quotient n 256)))))))
(def (joint . parts) (u8vector-concatenate parts))

;; kind: zip or tar; at: how much is written; list: zip's directory, the last first
(defstruct archive (kind out at list) final: #t)
(def (new-archive kind out) (make-archive kind out 0 []))
(def (put! a b (from 0) (to (u8vector-length b)))
  (using (out (archive-out a) : Writer) (out.write b from to))
  (set! (archive-at a) (+ (archive-at a) (- to from))))

(def (archive-folder! a name mode mtime) (if (eq? (archive-kind a) 'zip) (zip-whole! a (string-append name "/") (u8vector) (+ 16384 mode) mtime) (tar-head! a (string-append name "/") 0 mode mtime "5")))
;; fill: (lambda (take) …) says all of the file's `size` bytes, no more and no less, by (take buffer from to)
(def (archive-file! a name size mode mtime fill)
  (cond ((eq? (archive-kind a) 'tar) (tar-head! a name size mode mtime "0") (fill (lambda (b from to) (put! a b from to))) (put! a (make-u8vector (modulo (- size) 512) 0)))
        ((< size 1048576) (let ((b (make-u8vector size 0)) (at 0)) (fill (lambda (part from to) (subu8vector-move! part from to b at) (set! at (+ at (- to from))))) (zip-whole! a name b (+ 32768 mode) mtime)))
        (else (zip-stream! a name size (+ 32768 mode) mtime fill))))
(def (archive-end! a) (if (eq? (archive-kind a) 'zip) (zip-end! a) (put! a (make-u8vector 1024 0))))

;;; zip

(def (dos-time mtime)                       ; => 4 bytes, in UTC; the exact time is in a field of its own
  (let* ((days (quotient mtime 86400)) (s (modulo mtime 86400)) (z (+ days 719468)) (era (quotient z 146097)) (doe (- z (* era 146097)))
         (yoe (quotient (- doe (quotient doe 1460) (- (quotient doe 36524)) (quotient doe 146096)) 365)) (doy (- doe (- (+ (* 365 yoe) (quotient yoe 4)) (quotient yoe 100)))) (mp (quotient (+ (* 5 doy) 2) 153))
         (day (+ 1 (- doy (quotient (+ (* 153 mp) 2) 5)))) (month (if (< mp 10) (+ mp 3) (- mp 9))) (year (+ yoe (* era 400) (if (<= month 2) 1 0))))
    (if (or (< year 1980) (> year 2107)) (u8vector 0 0 33 0)
      (joint (little (+ (* 2048 (quotient s 3600)) (* 32 (quotient (modulo s 3600) 60)) (quotient (modulo s 60) 2)) 2) (little (+ (* 512 (- year 1980)) (* 32 month) day) 2)))))
(def (exact-time mtime) (joint (little #x5455 2) (little 5 2) (u8vector 1) (little (min mtime #x7fffffff) 4)))
(def large #xffffffff)
(def (zip-whole! a name b mode mtime)
  (let* ((packed (if (zero? (u8vector-length b)) b (compress b raw: #t))) (less? (< (u8vector-length packed) (u8vector-length b))) (kept (if less? packed b)) (method (if less? 8 0)) (crc (if (zero? (u8vector-length b)) 0 (crc32 b))) (n (string->utf8 name)) (at (archive-at a)))
    (put! a (joint (little #x04034b50 4) (little 20 2) (little #x800 2) (little method 2) (dos-time mtime) (little crc 4) (little (u8vector-length kept) 4) (little (u8vector-length b) 4) (little (u8vector-length n) 2) (little 9 2) n (exact-time mtime)))
    (put! a kept)
    (remember! a n #x800 method crc (u8vector-length kept) (u8vector-length b) mode mtime at #f)))
(def (zip-stream! a name size mode mtime fill) ; its sum and length are only known afterwards, and said behind it
  (let ((n (string->utf8 name)) (at (archive-at a)) (big? (>= size #xff000000)) (crc 0))
    (put! a (joint (little #x04034b50 4) (little (if big? 45 20) 2) (little #x808 2) (little 8 2) (dos-time mtime) (little 0 4) (little (if big? large 0) 4) (little (if big? large 0) 4) (little (u8vector-length n) 2) (little (if big? 29 9) 2) n
                   (if big? (joint (little 1 2) (little 16 2) (little 0 16)) (u8vector)) (exact-time mtime)))
    (let (begun (archive-at a))
      (using (w (open-deflate-writer (Writer (make-taker (lambda (b from to) (put! a b from to)))) raw: #t) : Writer)
        (fill (lambda (b from to) (set! crc (crc32 b crc from to)) (w.write b from to)))
        (w.close))
      (let (packed (- (archive-at a) begun))
        (put! a (joint (little #x08074b50 4) (little crc 4) (little packed (if big? 8 4)) (little size (if big? 8 4))))
        (remember! a n #x808 8 crc packed size mode mtime at big?)))))
(def (remember! a n flags method crc packed size mode mtime at big?)
  (let* ((far? (>= at large)) (more (if (or big? far?) (let (l (joint (if big? (joint (little size 8) (little packed 8)) (u8vector)) (if far? (little at 8) (u8vector)))) (joint (little 1 2) (little (u8vector-length l) 2) l)) (u8vector))))
    (set! (archive-list a)
      (cons (joint (little #x02014b50 4) (little (+ 768 45) 2) (little (if (or big? far?) 45 20) 2) (little flags 2) (little method 2) (dos-time mtime) (little crc 4) (little (if big? large packed) 4) (little (if big? large size) 4)
                   (little (u8vector-length n) 2) (little (+ 9 (u8vector-length more)) 2) (little 0 6) (little (+ (* 65536 mode) (if (>= mode 32768) 0 16)) 4) (little (if far? large at) 4) n more (exact-time mtime))
            (archive-list a)))))
(def (zip-end! a)
  (let ((start (archive-at a)) (count (length (archive-list a))))
    (for-each (lambda (b) (put! a b)) (reverse (archive-list a)))
    (let* ((end (archive-at a)) (size (- end start)))
      (when (or (>= count 65535) (>= start large) (>= size large))
        (put! a (joint (little #x06064b50 4) (little 44 8) (little (+ 768 45) 2) (little 45 2) (little 0 8) (little count 8) (little count 8) (little size 8) (little start 8)
                       (little #x07064b50 4) (little 0 4) (little end 8) (little 1 4))))
      (put! a (joint (little #x06054b50 4) (little 0 4) (little (min count 65535) 2) (little (min count 65535) 2) (little (min size large) 4) (little (min start large) 4) (little 0 2))))))

;;; tar: ustar, and pax's lines before what doesn't fit in there

(def (tar-head! a name size mode mtime type)
  (let* ((n (string->utf8 name)) (long? (or (> (u8vector-length n) 99) (not (= (u8vector-length n) (string-length name))))) (big? (>= size 8589934592)))
    (when (or long? big?)
      (let (lines (joint (if long? (pax-line "path" n) (u8vector)) (if big? (pax-line "size" (string->utf8 (number->string size))) (u8vector))))
        (tar-block! a (string->utf8 "pax") (u8vector-length lines) #o600 mtime "x") (put! a lines) (put! a (make-u8vector (modulo (- (u8vector-length lines)) 512) 0))))
    (tar-block! a n (if big? 0 size) mode mtime type)))
(def (pax-line key value)                   ; "17 path=…\n": the number counts itself
  (let* ((rest (joint (string->utf8 (string-append " " key "=")) value (u8vector 10))) (n (u8vector-length rest)))
    (let loop ((digits 1)) (let (all (number->string (+ n digits))) (if (= (string-length all) digits) (joint (string->utf8 all) rest) (loop (+ digits 1)))))))
(def (tar-block! a n size mode mtime type)
  (let (b (make-u8vector 512 0))
    (def (set-bytes! at l) (subu8vector-move! l 0 (u8vector-length l) b at))
    (def (set-number! at width v) (let (s (number->string v 8)) (set-bytes! at (string->utf8 (string-append (make-string (- width 1 (string-length s)) #\0) s)))))
    (set-bytes! 0 (subu8vector n 0 (min 100 (u8vector-length n))))
    (set-number! 100 8 mode) (set-number! 108 8 0) (set-number! 116 8 0) (set-number! 124 12 size) (set-number! 136 12 mtime)
    (set-bytes! 156 (string->utf8 type)) (set-bytes! 257 (string->utf8 "ustar")) (set-bytes! 263 (string->utf8 "00"))
    (set-bytes! 148 (string->utf8 "        "))
    (let (sum (let loop ((i 0) (sum 0)) (if (= i 512) sum (loop (+ i 1) (+ sum (u8vector-ref b i))))))
      (set-number! 148 7 sum))              ; six digits, a NUL and the blank that is there
    (put! a b)))

;;; What makes it smaller

(def (program-for way)                      ; => (path . arguments), #t: none is needed, #f: it isn't on this machine
  (let (l (assoc way '(("zst" "zstd" "-q" "-c") ("xz" "xz" "-q" "-c") ("bz2" "bzip2" "-c") ("br" "brotli" "-c") ("lz4" "lz4" "-q" "-c") ("sz" "snzip" "-c"))))
    (or (not l) (let (path (let (path (program-at (cadr l))) (and (string-prefix? "/" path) path))) (and path (cons path (cddr l)))))))
;; way: #f, "gz", or a program's as above; trouble: told why, when what comes out can't be written. => where to write, and what ends it
(def (through way (out : Writer) trouble)
  (cond ((not way) (values out void))
        ((string=? way "gz") (let (w (Writer (open-deflate-gz-writer out))) (values w (lambda () (Closer-close w)))))
        (else (let (program (program-for way)) (through-program (car program) (cdr program) out trouble)))))
(def (through-program path args (out : Writer) trouble)
  (let (p (start-process! path (cons path args) directory: "/" gxexec: starter? helper: starter))
    (using (p : Process)
      (let* ((failed #f)
             (pump (spawn (lambda () (with-catch (lambda (e) (set! failed e) (trouble e) (with-catch void (lambda () (p.close)))) (lambda () (drain (p.stdout) (lambda (b n) (out.write b 0 n))))))))
             (errors (spawn (lambda () (with-catch (lambda (_) (u8vector)) (lambda () (all-of (p.stderr))))))))
        (values (Writer (p.stdin))
                (lambda ()
                  (Closer-close (p.stdin)) (thread-join! pump) (when failed (raise failed))
                  (let (said (thread-join! errors)) (using (end (p.wait) : ProcessExit) (unless (eqv? end.code 0) (error (string-append path " failed: " (utf8->string said))))))
                  (p.close)))))))
