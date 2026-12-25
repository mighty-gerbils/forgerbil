;;; zstd.ss: Zstandard by the C library, and files of it that can be read from the middle: many frames, then a table of their sizes
;;; (https://github.com/facebook/zstd/blob/dev/contrib/seekable_format). Forgejo keeps logs of workflows so.
(import :std/ffi)
(export zstd-compressed zstd-expanded zstd-unpacked seekable-zstd seekable-slice seekable-size)
(C-ffi-macrology)
(C-include "<stddef.h>")
(C-declare #<<END-C
size_t ZSTD_compress (void *, size_t, const void *, size_t, int); size_t ZSTD_decompress (void *, size_t, const void *, size_t); size_t ZSTD_compressBound (size_t); unsigned ZSTD_isError (size_t);
static int fg_zstd_bound (int size) { return (int) ZSTD_compressBound (size); }
static int fg_zstd (unsigned char *in, int size, unsigned char *out, int room, int back)
{ size_t n = back ? ZSTD_decompress (out, room, in, size) : ZSTD_compress (out, room, in, size, 3); return ZSTD_isError (n) ? -1 : (int) n; }
typedef struct { const void *src; size_t size; size_t pos; } fg_in; typedef struct { void *dst; size_t size; size_t pos; } fg_out;
void *ZSTD_createDStream (void); size_t ZSTD_freeDStream (void *); size_t ZSTD_decompressStream (void *, fg_out *, fg_in *);
/* => bytes written, -1: broken or cut off, -2: more than there is room for */
static int fg_unzstd (unsigned char *in, int size, unsigned char *out, int room)
{ void *d = ZSTD_createDStream (); fg_in i = { in, size, 0 }; fg_out o = { out, room, 0 }; size_t left = 1, was, wrote; int r = -1;
  if (d) while (1) { was = i.pos; wrote = o.pos; left = ZSTD_decompressStream (d, &o, &i);
    if (ZSTD_isError (left)) break;
    if (left == 0 && i.pos == i.size) { r = (int) o.pos; break; }
    if (i.pos == was && o.pos == wrote) { r = o.pos == o.size ? -2 : -1; break; } }
  ZSTD_freeDStream (d); return r; }
END-C
)
(def-C (bound* (size :- :fixnum)) => :fixnum "fg_zstd_bound(___arg1)")
(def-C (zstd* (in :- :u8vector) (size :- :fixnum) (out :- :u8vector) (room :- :fixnum) (back :- :fixnum)) => :fixnum "fg_zstd((unsigned char*)___arg1, ___arg2, (unsigned char*)___arg3, ___arg4, ___arg5)")
(def (zstd-compressed b) (let* ((room (bound* (u8vector-length b))) (out (make-u8vector room)) (n (zstd* b (u8vector-length b) out room 0))) (if (< n 0) (error "zstd can't compress this") (subu8vector out 0 n))))
(def (zstd-expanded b size) (let* ((out (make-u8vector (max 1 size))) (n (zstd* b (u8vector-length b) out size 1))) (if (= n size) (subu8vector out 0 size) (error "this isn't what zstd made of so many bytes" size))))

(def-C (unzstd* (in :- :u8vector) (size :- :fixnum) (out :- :u8vector) (room :- :fixnum)) => :fixnum "fg_unzstd((unsigned char*)___arg1, ___arg2, (unsigned char*)___arg3, ___arg4)")
(def (zstd-unpacked b most)                 ; when nobody says how much it is; an error when it is more than `most`
  (let loop ((room (min most 262144)))
    (let* ((out (make-u8vector room)) (n (unzstd* b (u8vector-length b) out room)))
      (cond ((>= n 0) (subu8vector out 0 n)) ((and (= n -2) (< room most)) (loop (min most (* 8 room)))) (else (error (if (= n -2) "zstd: it unpacks to too much" "zstd: this is broken")))))))
(def (four n) (u8vector (bitwise-and n 255) (bitwise-and (arithmetic-shift n -8) 255) (bitwise-and (arithmetic-shift n -16) 255) (bitwise-and (arithmetic-shift n -24) 255)))
(def (four-at b i) (+ (u8vector-ref b i) (* 256 (u8vector-ref b (+ i 1))) (* 65536 (u8vector-ref b (+ i 2))) (* 16777216 (u8vector-ref b (+ i 3)))))
(def table-mark #x184D2A5E) (def end-mark #x8F92EAB1)
;; read: (lambda () …) => the next piece, at most 128 KB, or #f; write: takes bytes
(def (seekable-zstd read write)
  (let loop ((sizes []))
    (let (piece (read))
      (if piece (let (c (zstd-compressed piece)) (write c) (loop (cons (cons (u8vector-length c) (u8vector-length piece)) sizes)))
          (let (sizes (reverse sizes))
            (write (four table-mark)) (write (four (+ 9 (* 8 (length sizes))))) (for-each (lambda (s) (write (four (car s))) (write (four (cdr s)))) sizes) (write (four (length sizes))) (write (u8vector 0)) (write (four end-mark)))))))
;; at: (lambda (from count) …) => bytes of the file, whose size is known
(def (frames at size)                       ; => (where-in-the-file its-size where-in-the-content its-size) …
  (def (bad) (error "this file has no table of its frames"))
  (when (< size 17) (bad))
  (let* ((foot (at (- size 9) 9)) (n (four-at foot 0)) (each (if (bitwise-bit-set? (u8vector-ref foot 4) 7) 12 8)) (whole (+ 17 (* n each))))
    (unless (and (= (four-at foot 5) end-mark) (<= whole size) (< n 1000000)) (bad))
    (let (table (at (- size whole) (- whole 9)))
      (unless (= (four-at table 0) table-mark) (bad))
      (let loop ((i 0) (from 0) (to 0) (out []))
        (if (= i n) (if (= from (- size whole)) (reverse out) (bad))
            (let* ((a (+ 8 (* i each))) (c (four-at table a)) (d (four-at table (+ a 4)))) (loop (+ i 1) (+ from c) (+ to d) (cons [from c to d] out))))))))
(def (bitwise-bit-set? n k) (not (zero? (bitwise-and n (arithmetic-shift 1 k)))))
(def (seekable-size at size) (foldl (lambda (f n) (+ n (list-ref f 3))) 0 (frames at size)))
(def (seekable-slice at size start end)     ; => the bytes from start to end of what is in it
  (apply u8vector-append
         (map (lambda (f) (apply (lambda (from c to d) (let ((a (max start to)) (z (min end (+ to d)))) (if (< a z) (subu8vector (zstd-expanded (at from c) d) (- a to) (- z to)) (u8vector)))) f)) (frames at size))))
