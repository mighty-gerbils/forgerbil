;;; gunzip.ss: what somebody sent as gzip, or in zlib's form, made long again up to a size: a few kilobytes of it can stand for gigabytes.
(import :std/io (only-in :std/encoding/zlib open-inflate-reader))
(export gunzip)

;; => the bytes, or #f when there are more than `most`: then no more than that was ever kept. What is broken or cut off is an error
(def (gunzip bytes most)
  (using (r (open-inflate-reader (open-buffered-reader bytes) strict: #t) : Reader)
    (unwind-protect
     (let loop ((chunks []) (size 0))
       (let* ((chunk (make-u8vector 65536)) (n (r.read chunk 0 65536 0)))
         (cond ((zero? n) (u8vector-concatenate (reverse chunks)))
               ((> (+ size n) most) #f)
               (else (loop (cons (if (= n 65536) chunk (subu8vector chunk 0 n)) chunks) (+ size n))))))
     (r.close))))
