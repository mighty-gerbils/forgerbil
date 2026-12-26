;;; rpm.ss: an .rpm's two headers read, and the first written again with a signature of ours in it; headers as apt-rpm wants them in a pkglist.
;;; Everything read here comes from somebody else: how much there is, and where it lies, is checked before it is taken.
(import (only-in :std/crypto/digest sha1 sha256) :std/encoding/hex "../text/patterns" (only-in "packages" file-fill) "unpack" (only-in "openpgp" bytes-of) "pgp-sign")
(export read-rpm rpm-main rpm-signature rpm-from rpm-to texts-of numbers-of signed-head header-bytes from-there)

(defstruct entry (type count bytes) final: #t)
(defstruct rpm (lead signature from main to) final: #t) ; signature, main: tag => entry; from, to: where the main header begins and ends
(def (big b at n) (let loop ((i 0) (v 0)) (if (= i n) v (loop (+ i 1) (+ (* v 256) (u8vector-ref b (+ at i)))))))
(def magic (u8vector #x8e #xad #xe8 1))
(def (size-of-type type) (case type ((0) 0) ((1 2 7) 1) ((3) 2) ((4) 4) ((5) 8) (else #f))) ; #f: texts, each with a zero at its end
(def (text-type? n) (and (memv n '(6 8 9)) #t))
;; what one tag may have of texts or numbers: a kernel's sources have a tenth of it. Bytes in one piece are only limited by the header
(def most-of-a-tag 500000)

(def (read-header p at size padded?)        ; => (values entries where it ends)
  (when (> (+ at 16) size) (bad-archive "an RPM's header is cut off"))
  (let* ((h (piece p at 16)) (n (big h 8 4)) (length* (big h 12 4)) (length* (if padded? (* 8 (quotient (+ length* 7) 8)) length*)) (from (+ at 16 (* 16 n))) (entries (make-hash-table-eqv)))
    (unless (equal? (subu8vector h 0 4) magic) (bad-archive "bad magic for header"))
    (when (or (> n 65536) (> length* 33554432) (> (+ from length*) size)) (bad-archive "an RPM's header is cut off"))
    (let ((table (piece p (+ at 16) (* 16 n))) (data (piece p from length*)) (taken 0)) ; many tags may name the same bytes, and each gets them for itself
      (let loop ((i 0))
        (when (< i n)
          (let* ((at (* 16 i)) (tag (big table at 4)) (type (big table (+ at 4) 4)) (offset (big table (+ at 8) 4)) (count (big table (+ at 12) 4)) (each (size-of-type type))
                 (end (cond ((or (> offset length*) (> count length*)) (bad-archive "a tag of an RPM is cut off")) (each (+ offset (* each count)))
                            (else (let next ((k count) (at offset)) (if (zero? k) at (let find ((i at)) (cond ((>= i length*) (bad-archive "a tag of an RPM is cut off")) ((zero? (u8vector-ref data i)) (next (- k 1) (+ i 1))) (else (find (+ i 1)))))))))))
            (when (> end length*) (bad-archive "a tag of an RPM is cut off"))
            (when (and (> count most-of-a-tag) (not (= type 7))) (bad-archive "an RPM's header says too much of one thing"))
            (set! taken (+ taken (- end offset))) (when (> taken (+ 65536 (* 2 length*))) (bad-archive "the tags of an RPM lie over each other"))
            (hash-put! entries tag (make-entry type count (subu8vector data offset end))) (loop (+ i 1))))))
    (values entries (+ from length*))))
(def (texts-of header tag)                  ; [] when there is none
  (let (e (hash-get header tag))
    (if (not (and e (text-type? (entry-type e)))) []
      (let* ((b (entry-bytes e)) (n (u8vector-length b))) (let loop ((i 0) (from 0) (out [])) (cond ((= i n) (reverse out)) ((zero? (u8vector-ref b i)) (loop (+ i 1) (+ i 1) (cons (name-text (subu8vector b from i)) out))) (else (loop (+ i 1) from out))))))))
(def (numbers-of header tag)
  (let* ((e (hash-get header tag)) (each (and e (memv (entry-type e) '(1 2 3 4 5)) (size-of-type (entry-type e)))))
    (if (not each) [] (let (b (entry-bytes e)) (let loop ((k (- (entry-count e) 1)) (out [])) (if (< k 0) out (loop (- k 1) (cons (big b (* k each) each) out))))))))
(def (read-rpm path)
  (with-file path
    (lambda (p size)
      (when (< size 112) (bad-archive "file is not an RPM"))
      (let (lead (piece p 0 96))
        (unless (equal? (subu8vector lead 0 4) (u8vector #xed #xab #xee #xdb)) (bad-archive "file is not an RPM"))
        (let*-values (((signature from) (read-header p 96 size #t)) ((main to) (read-header p from size #f)))
          (let ((h256 (texts-of signature 273)) (h1 (texts-of signature 269)) (raw (piece p from (- to from))))
            (unless (cond ((and (pair? h256) (not (string=? (car h256) ""))) (string=? (car h256) (hex-encode (sha256 raw)))) ((and (pair? h1) (not (string=? (car h1) ""))) (string=? (car h1) (hex-encode (sha1 raw)))) (else #t))
              (bad-archive "its header isn't what its digest says")))
          (make-rpm lead signature from main to))))))

;;; Signing: over the main header alone, and over it with all that follows

(def (from-there path from (to #f))         ; a part of a file, for who takes it piece by piece
  (lambda (take) (let (at 0) ((file-fill path) (lambda (b n) (let ((first (max 0 (- from at))) (last (if to (min n (- to at)) n))) (when (< first last) (let (part (subu8vector b first last)) (take part (u8vector-length part)))) (set! at (+ at n))))))))
;; => what stands before the main header in the signed file
(def (signed-head path key)
  (let* ((r (read-rpm path)) (all (let (h (make-hash-table-eqv)) (hash-for-each (lambda (tag e) (unless (or (< tag 64) (memv tag '(1005 267 1008))) (hash-put! h tag e))) (rpm-signature r)) h))
         (put! (lambda (tag b) (hash-put! all tag (make-entry 7 (u8vector-length b) b)))))
    (put! 1002 (pgp-detached-bytes key (from-there path (rpm-from r)))) (put! 268 (pgp-detached-bytes key (from-there path (rpm-from r) (rpm-to r))))
    (let* ((tags (list-sort < (hash-keys all))) (n (length tags)) (table (open-output-u8vector)) (data (open-output-u8vector)) (at 0) (write! (lambda (b port) (write-subu8vector b 0 (u8vector-length b) port))))
      (def (add! tag e)
        (let* ((align (case (entry-type e) ((3) 2) ((4) 4) ((5) 8) (else 1))) (pad (modulo (- at) align)))
          (write! (make-u8vector pad 0) data) (set! at (+ at pad)) (for-each (lambda (n) (write! (bytes-of n 4) table)) [tag (entry-type e) at (entry-count e)])
          (write! (entry-bytes e) data) (set! at (+ at (u8vector-length (entry-bytes e))))))
      (for-each (lambda (tag) (add! tag (hash-ref all tag))) tags)
      (let* ((where at) (back (- 4294967296 (* 16 (+ 1 n)))) (_ (write! (u8vector-append (bytes-of 62 4) (bytes-of 7 4) (bytes-of back 4) (bytes-of 16 4)) data)) (size (+ at 16)))
        (u8vector-append (rpm-lead r) magic (make-u8vector 4 0) (bytes-of (+ n 1) 4) (bytes-of size 4) (bytes-of 62 4) (bytes-of 7 4) (bytes-of where 4) (bytes-of 16 4)
          (get-output-u8vector table) (get-output-u8vector data) (make-u8vector (modulo (- size) 8) 0))))))

;; a header of these: (tag type . values), texts or numbers of four bytes, one after the other
(def (header-bytes l)
  (let ((table (open-output-u8vector)) (data (open-output-u8vector)) (at 0) (write! (lambda (b port) (write-subu8vector b 0 (u8vector-length b) port))))
    (for-each
     (lambda (x)
       (with ([tag type . values*] x)
         (when (= type 4) (let (pad (modulo (- at) 4)) (write! (make-u8vector pad 0) data) (set! at (+ at pad))))
         (for-each (lambda (n) (write! (bytes-of n 4) table)) [tag type at (length values*)])
         (for-each (lambda (v) (let (b (if (string? v) (u8vector-append (string->utf8 v) (u8vector 0)) (bytes-of (modulo v 4294967296) 4))) (write! b data) (set! at (+ at (u8vector-length b))))) values*)))
     l)
    (u8vector-append magic (make-u8vector 4 0) (bytes-of (length l) 4) (bytes-of at 4) (get-output-u8vector table) (get-output-u8vector data))))
