;;; gzip-part.ss: a file of gzip may be several, one after the other: this unpacks one and says where the next begins. Alpine's packages are made so,
;;; and signed by what the single parts are.
(import :std/ffi)
(export gzip-part)
(C-ffi-macrology)
(C-include "<zlib.h>")
(C-include "<string.h>")
(C-declare #<<END-C
/* => bytes written after the first four, which say how many were read; -1: broken or cut off, -2: more than there is room for */
static int fg_gzip_part (unsigned char *in, int from, int size, unsigned char *out, int room)
{ z_stream s; int r, n; unsigned int used; memset (&s, 0, sizeof s); if (inflateInit2 (&s, 31) != Z_OK) return -1;
  s.next_in = in + from; s.avail_in = size - from; s.next_out = out + 4; s.avail_out = room - 4; r = inflate (&s, Z_FINISH);
  n = r == Z_STREAM_END ? (int) s.total_out : s.avail_out == 0 ? -2 : -1; used = (unsigned int) s.total_in; inflateEnd (&s);
  out[0] = used & 255; out[1] = (used >> 8) & 255; out[2] = (used >> 16) & 255; out[3] = (used >> 24) & 255; return n; }
END-C
)
(def-C (gzip-part* (in :- :u8vector) (from :- :fixnum) (size :- :fixnum) (out :- :u8vector) (room :- :fixnum)) => :fixnum "fg_gzip_part((unsigned char*)___arg1, ___arg2, ___arg3, (unsigned char*)___arg4, ___arg5)")
;; what begins at `from` => (values its bytes, where it ends), or #f #f when it is broken; an error when it is more than `most`
(def (gzip-part b from most)
  (let loop ((room 65536))
    (let* ((out (make-u8vector (+ 4 room))) (n (gzip-part* b from (u8vector-length b) out (+ 4 room))) (at (lambda (i) (u8vector-ref out i))))
      (cond ((>= n 0) (values (subu8vector out 4 (+ 4 n)) (+ from (at 0) (* 256 (at 1)) (* 65536 (at 2)) (* 16777216 (at 3))))) ((= n -1) (values #f #f))
            ((< room most) (loop (min most (* 8 room)))) (else (error "gzip: it unpacks to too much"))))))
