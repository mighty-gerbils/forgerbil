;;; multipart.ss: the parts of a multipart/form-data body (RFC 7578). Nothing here knows Forgejo: it is to become a
;;; module of :std.
(import :std/error :std/io :std/string/misc :std/text/pregexp)
(export (struct-out broken-form) multipart-boundary multipart-parts multipart-for-each part-name part-file-name part-type part-body)

(defstruct part (name file-name type body) final: #t) ; file-name: #f when the part isn't a file; body: bytes
(defstruct broken-form (why))             ; raised for a body that isn't one
(def (broken why . _) (raise (make-broken-form why)))

;; the boundary in a Content-Type, or #f when it isn't multipart/form-data
(def (multipart-boundary type)
  (let (m (pregexp-match "^\\s*(?i:multipart/form-data)\\s*;(?:.*;)?\\s*(?i:boundary)=(?:\"([^\"]{1,70})\"|([^\\s;\"]{1,70}))" type))
    (and m (or (cadr m) (caddr m)))))

;; where part begins in bytes, at or after from, or #f
;; (and before limit: only what lies there is looked at)
(def (bytes-index (bytes : :u8vector) (part : :u8vector) (from : :fixnum) (limit : :fixnum := (u8vector-length bytes)))
  (let* ((n (u8vector-length part)) (end (fx- (fxmin limit (u8vector-length bytes)) n)) (first (u8vector-ref part 0)))
    (let loop ((i from))
      (cond ((fx> i end) #f)
            ((and (fx= (u8vector-ref bytes i) first)
                  (let same ((j 1)) (or (fx= j n) (and (fx= (u8vector-ref bytes (fx+ i j)) (u8vector-ref part j)) (same (fx+ j 1))))))
             i)
            (else (loop (fx+ i 1)))))))

;; => the parts, in order. Raises an error when the body isn't whole, or has more than most parts.
(def (multipart-parts body boundary most: (most 1000))
  (let* ((mark (string->utf8 (string-append "\r\n--" boundary))) (size (u8vector-length mark)) (body (u8vector-append (u8vector 13 10) body)) (blank (u8vector 13 10 13 10)))
    (let loop ((at (or (bytes-index body mark 0) (broken "a multipart body without its boundary"))) (count 0) (parts []))
      (let* ((start (+ at size)) (closing? (and (<= (+ start 2) (u8vector-length body)) (= (u8vector-ref body start) 45) (= (u8vector-ref body (+ start 1)) 45))))
        (if closing? (reverse parts)
          (let ((next (or (bytes-index body mark start) (broken "a multipart body that ends too early"))) (head (or (bytes-index body blank start) (broken "a part without an end to its headers"))))
            (when (>= count most) (broken "too many parts"))
            (when (or (> head next) (> (- head start) 16384)) (broken "a part without an end to its headers"))
            (let* ((headers (headers-of (utf8->string (subu8vector body start head)))) (about (header-of headers "content-disposition")) (name (parameter about "name")))
              (unless name (broken "a part without a name"))
              (loop next (+ count 1) (cons (make-part name (parameter about "filename") (header-of headers "content-type") (subu8vector body (min next (+ head 4)) next)) parts)))))))))

(def (headers-of text) (filter identity (map (lambda (line) (let (i (string-index line #\:)) (and i (cons (string-downcase (string-trim (substring line 0 i))) (string-trim (substring line (+ i 1) (string-length line))))))) (string-split text #\newline))))
(def (header-of headers name) (let (h (assoc name headers)) (if h (cdr h) "")))
;; name="value"; browsers write a quote, a return and a newline in it as %22, %0D and %0A
(def (parameter header name)
  (let (m (pregexp-match (string-append ";\\s*(?i:" name ")=(?:\"([^\"]*)\"|([^\\s;]*))") header))
    (and m (pregexp-replace* "%0[aA]" (pregexp-replace* "%0[dD]" (pregexp-replace* "%22" (or (cadr m) (caddr m)) "\"") "\r") "\n"))))

;;; The same without holding the body: one part after another, as it comes in.

;; open: (lambda (part) …), the part without its body, says what takes its bytes: (lambda (buffer start end) …), or #f to skip them.
;; Raises an error when the body isn't whole; what was taken until then is the caller's to throw away.
(def (multipart-for-each (reader : Reader) boundary open most: (most 1000))
  (let* ((mark (string->utf8 (string-append "\r\n--" boundary))) (size (u8vector-length mark)) (blank (u8vector 13 10 13 10)) (room 262144) (buffer (make-u8vector room)) (low 0) (high 2) (count 0))
    (def (more!)                            ; => is there more
      (when (> low 0) (subu8vector-move! buffer low high buffer 0) (set! high (- high low)) (set! low 0))
      (when (= high room) (broken "a part without an end to its headers"))
      (let (n (reader.read buffer high room 0)) (set! high (+ high n)) (> n 0)))
    (def (until-mark! take)                 ; what comes before the next boundary
      (let (at (bytes-index buffer mark low high))
        (if at (begin (when (and take (> at low)) (take buffer low at)) (set! low (+ at size)))
          (let (safe (max low (- high size -1)))
            (when (and take (> safe low)) (take buffer low safe))
            (set! low safe) (unless (more!) (broken "a multipart body that ends too early")) (until-mark! take)))))
    (def (headers!)                         ; after a boundary: => their text, or #f when it was the last
      (cond ((< (- high low) 2) (unless (more!) (broken "a multipart body that ends too early")) (headers!))
            ((and (= (u8vector-ref buffer low) 45) (= (u8vector-ref buffer (+ low 1)) 45)) #f)
            ((bytes-index buffer blank low high) => (lambda (end) (when (> (- end low) 16384) (broken "a part without an end to its headers")) (let (s (utf8->string (subu8vector buffer low end))) (set! low (+ end 2)) s)))   ; its last \r\n may begin the boundary: an empty body
            ((> (- high low) 16384) (broken "a part without an end to its headers"))
            (else (unless (more!) (broken "a multipart body that ends too early")) (headers!))))
    (u8vector-set! buffer 0 13) (u8vector-set! buffer 1 10)   ; a body may begin with its boundary
    (until-mark! #f)
    (let loop ()
      (let (s (headers!))
        (when s
          (set! count (+ count 1)) (when (> count most) (broken "too many parts"))
          (let* ((headers (headers-of s)) (about (header-of headers "content-disposition")) (name (or (parameter about "name") (broken "a part without a name"))) (take (open (make-part name (parameter about "filename") (header-of headers "content-type") (u8vector)))) (blank-line 2))
            ;; the \r\n that ends the headers isn't the body's
            (until-mark! (let (left blank-line) (lambda (b start end) (let (skip (min left (- end start))) (set! left (- left skip)) (when (and take (< (+ start skip) end)) (take b (+ start skip) end))))))
            (loop)))))))
