;;; multipart.ss: the parts of a multipart/form-data body (RFC 7578). Nothing here knows Forgejo: it is to become a
;;; module of :std.
(import :std/string/misc :std/text/pregexp)
(export multipart-boundary multipart-parts part-name part-file-name part-type part-body)

(defstruct part (name file-name type body) final: #t) ; file-name: #f when the part isn't a file; body: bytes

;; the boundary in a Content-Type, or #f when it isn't multipart/form-data
(def (multipart-boundary type)
  (let (m (pregexp-match "^\\s*(?i:multipart/form-data)\\s*;(?:.*;)?\\s*(?i:boundary)=(?:\"([^\"]{1,70})\"|([^\\s;\"]{1,70}))" type))
    (and m (or (cadr m) (caddr m)))))

;; where part begins in bytes, at or after from, or #f
(def (bytes-index (bytes : :u8vector) (part : :u8vector) (from : :fixnum))
  (let* ((n (u8vector-length part)) (end (fx- (u8vector-length bytes) n)) (first (u8vector-ref part 0)))
    (let loop ((i from))
      (cond ((fx> i end) #f)
            ((and (fx= (u8vector-ref bytes i) first)
                  (let same ((j 1)) (or (fx= j n) (and (fx= (u8vector-ref bytes (fx+ i j)) (u8vector-ref part j)) (same (fx+ j 1))))))
             i)
            (else (loop (fx+ i 1)))))))

;; => the parts, in order. Raises an error when the body isn't whole, or has more than most parts.
(def (multipart-parts body boundary most: (most 1000))
  (let* ((mark (string->utf8 (string-append "\r\n--" boundary))) (size (u8vector-length mark)) (body (u8vector-append (u8vector 13 10) body)) (blank (u8vector 13 10 13 10)))
    (let loop ((at (or (bytes-index body mark 0) (error "a multipart body without its boundary"))) (count 0) (parts []))
      (let* ((start (+ at size)) (closing? (and (<= (+ start 2) (u8vector-length body)) (= (u8vector-ref body start) 45) (= (u8vector-ref body (+ start 1)) 45))))
        (if closing? (reverse parts)
          (let ((next (or (bytes-index body mark start) (error "a multipart body that ends too early"))) (head (or (bytes-index body blank start) (error "a part without an end to its headers"))))
            (when (>= count most) (error "too many parts"))
            (when (or (> head next) (> (- head start) 16384)) (error "a part without an end to its headers"))
            (let* ((headers (headers-of (utf8->string (subu8vector body start head)))) (about (header-of headers "content-disposition")) (name (parameter about "name")))
              (unless name (error "a part without a name"))
              (loop next (+ count 1) (cons (make-part name (parameter about "filename") (header-of headers "content-type") (subu8vector body (min next (+ head 4)) next)) parts)))))))))

(def (headers-of text) (filter identity (map (lambda (line) (let (i (string-index line #\:)) (and i (cons (string-downcase (string-trim (substring line 0 i))) (string-trim (substring line (+ i 1) (string-length line))))))) (string-split text #\newline))))
(def (header-of headers name) (let (h (assoc name headers)) (if h (cdr h) "")))
;; name="value"; browsers write a quote, a return and a newline in it as %22, %0D and %0A
(def (parameter header name)
  (let (m (pregexp-match (string-append ";\\s*(?i:" name ")=(?:\"([^\"]*)\"|([^\\s;]*))") header))
    (and m (pregexp-replace* "%0[aA]" (pregexp-replace* "%0[dD]" (pregexp-replace* "%22" (or (cadr m) (caddr m)) "\"") "\r") "\n"))))
