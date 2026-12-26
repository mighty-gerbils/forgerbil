;;; mime.ss: a mail read (RFC 5322, 2045 to 2047, 2231): its headers, its parts, their text. Everything here comes from strangers: how deep parts
;;; lie in each other and how many there are is limited, and what can't be read is taken as it is.
(import :std/string/misc :std/encoding/base64 "patterns")
(export read-mail mail-part-headers mail-part-type mail-part-disposition mail-part-file-name mail-part-id mail-part-body mail-header mail-addresses mail-text mail-files bytes->text)

(defstruct mail-part (headers type parameters disposition file-name id body parts) final: #t) ; headers: ((name in small letters . value) …); body: bytes, unpacked
(def most-parts 500) (def deepest 10)

(def (latin bytes) (list->string (map integer->char (u8vector->list bytes))))
(def (high n) (if (<= 128 n 159) (let (c (vector-ref '#(8364 0 8218 402 8222 8230 8224 8225 710 8240 352 8249 338 0 381 0 0 8216 8217 8220 8221 8226 8211 8212 732 8482 353 8250 339 0 382 376) (- n 128))) (if (= c 0) 65533 c)) n)) ; windows-1252
(def (bytes->text bytes (charset ""))
  (let ((charset (string-downcase charset)) (one-each (lambda () (list->string (map (lambda (n) (integer->char (high n))) (u8vector->list bytes))))))
    (text-subst (if (member charset '("iso-8859-1" "iso-8859-15" "latin1" "windows-1252" "cp1252")) (one-each) (with-catch (lambda (_) (one-each)) (lambda () (utf8->string bytes)))) "\x0;" "")))

;;; Headers

(def (find-byte b n from) (let loop ((i from)) (cond ((>= i (u8vector-length b)) #f) ((= (u8vector-ref b i) n) i) (else (loop (+ i 1))))))
;; => the headers, where the body begins. A line that begins with a blank goes on with the one before
(def (read-headers b)
  (let loop ((i 0) (out []) (count 0))
    (let* ((end (or (find-byte b 10 i) (u8vector-length b))) (stop (if (and (> end i) (= (u8vector-ref b (- end 1)) 13)) (- end 1) end)) (next (min (+ end 1) (u8vector-length b))) (line (if (> (- stop i) 65536) "" (bytes->text (subu8vector b i stop)))))
      (cond
       ((or (= stop i) (> count 2000)) (values (reverse out) next))
       ((and (pair? out) (memv (string-ref (string-append line "x") 0) '(#\space #\tab))) (loop* loop next (cons (cons (caar out) (string-append (cdar out) " " (string-trim line))) (cdr out)) count b end))
       ((rx-find "^([!-9;-~]+)[ \t]*:(.*)$" line) => (lambda (m) (loop* loop next (cons (cons (string-downcase (cadr m)) (string-trim (caddr m))) out) count b end)))
       (else (loop* loop next out count b end))))))
(def (loop* loop next out count b end) (if (>= end (u8vector-length b)) (values (reverse out) (u8vector-length b)) (loop next out (+ count 1))))
(def (raw-header headers name) (let (p (assoc name headers)) (if p (cdr p) "")))
(def (mail-header part name) (words-in (raw-header (mail-part-headers part) (string-downcase name))))
;; =?utf-8?B?…?= and =?iso-8859-1?Q?…?=; blanks between two of them don't count
(def (words-in s)
  (rx-replace-each "=\\?([A-Za-z0-9._-]+)(?:\\*[A-Za-z-]*)?\\?([BbQq])\\?([^? ]*)\\?=" (rx-replace* "(\\?=)[ \t]+(=\\?)" s "\\1\\2")
                   (lambda (m) (let (b (if (string-ci=? (caddr m) "b") (unpacked "base64" (string->utf8 (cadddr m))) (unquoted (string->utf8 (text-subst (cadddr m) "_" " ")) #f))) (bytes->text b (cadr m))))))
(def (rx-replace-each pattern s make)
  (let loop ((l (rx-all pattern s)) (from 0) (out []))
    (if (null? l) (string-concatenate (reverse (cons (substring s from (string-length s)) out)))
      (let (m (car l)) (loop (cdr l) (cdar m) (cons (make (map (lambda (p) (if p (substring s (car p) (cdr p)) "")) m)) (cons (substring s from (caar m)) out)))))))
;; text/plain; charset=utf-8; name="a b" => the value in small letters, ((name . value) …)
(def (value-of s)
  (let* ((m (rx-find "^[ \t]*([^; \t]*)" s)) (kind (string-downcase (cadr m))))
    (values kind
            (let* ((l (map (lambda (m) (let (of (lambda (k) (let (p (list-ref m k)) (and p (substring s (car p) (cdr p)))))) (cons (string-downcase (of 1)) (if (of 2) (rx-replace* "\\\\(.)" (of 2) "\\1") (or (of 3) ""))))) (rx-all ";[ \t]*([A-Za-z0-9_*.-]+)[ \t]*=[ \t]*(?:\"((?:[^\"\\\\]|\\\\.)*)\"|([^; \t\"]*))" s))))
              (append (longer l) l)))))
(def (longer l)                             ; name*=utf-8''a%20b, and in pieces: name*0*=…; name*1=…
  (let (names (let loop ((l l) (out [])) (if (null? l) out (let* ((m (rx-find "^([^*]+)\\*" (caar l))) (n (and m (cadr m)))) (loop (cdr l) (if (and n (not (member n out))) (cons n out) out))))))
    (map (lambda (name)
           (let* ((pieces (let loop ((k 0) (out [])) (let ((plain (assoc (string-append name "*" (number->string k)) l)) (coded (assoc (string-append name "*" (number->string k) "*") l))) (cond ((or (> k 100) (not (or plain coded))) (reverse out)) (plain (loop (+ k 1) (cons (cons #f (cdr plain)) out))) (else (loop (+ k 1) (cons (cons #t (cdr coded)) out)))))))
                  (pieces (let (one (assoc (string-append name "*") l)) (if one [(cons #t (cdr one))] pieces))) (m (and (pair? pieces) (caar pieces) (rx-find "^([^']*)'[^']*'(.*)$" (cdar pieces)))) (charset (if m (cadr m) "utf-8")) (pieces (if m (cons (cons #t (caddr m)) (cdr pieces)) pieces)))
             (cons name (string-concatenate (map (lambda (p) (if (car p) (bytes->text (unquoted (string->utf8 (text-subst (text-subst (cdr p) "=" "%3D") "%" "=")) #f) charset) (cdr p))) pieces)))))
         names)))
(def (parameter l name) (let (p (assoc name l)) (if p (words-in (cdr p)) "")))
;; the addresses of a header: "A, B" <a@b>, c@d => (a@b c@d)
(def (mail-addresses part name)
  (let (s (rx-replace* "\"(?:[^\"\\\\]|\\\\.)*\"" (raw-header (mail-part-headers part) (string-downcase name)) ""))
    (filter (lambda (a) (rx-find "^[^@ \t<>]+@[^@ \t<>]+$" a)) (map (lambda (a) (let (m (rx-find "<([^<>]*)>" a)) (string-trim (if m (cadr m) a)))) (string-split s #\,)))))

;;; Bodies

(def (hex c) (let (n (char->integer (char-upcase c))) (cond ((<= 48 n 57) (- n 48)) ((<= 65 n 70) (- n 55)) (else #f))))
(def (unquoted b lines?)                    ; quoted-printable
  (let* ((n (u8vector-length b)) (out (make-u8vector n)) (at (lambda (i) (if (< i n) (u8vector-ref b i) 0))))
    (let loop ((i 0) (k 0))
      (if (>= i n) (subu8vector out 0 k)
        (let (c (u8vector-ref b i))
          (cond ((not (= c 61)) (u8vector-set! out k c) (loop (+ i 1) (+ k 1)))
                ((and lines? (= (at (+ i 1)) 10)) (loop (+ i 2) k)) ((and lines? (= (at (+ i 1)) 13) (= (at (+ i 2)) 10)) (loop (+ i 3) k))
                (else (let ((a (hex (integer->char (at (+ i 1))))) (b (hex (integer->char (at (+ i 2)))))) (if (and a b) (begin (u8vector-set! out k (+ (* 16 a) b)) (loop (+ i 3) (+ k 1))) (begin (u8vector-set! out k c) (loop (+ i 1) (+ k 1))))))))))))
(def (unpacked how b)
  (cond ((string=? how "base64")
         (let* ((n (u8vector-length b)) (o (make-string n)) (k (let loop ((i 0) (k 0)) (if (>= i n) k (let (c (integer->char (u8vector-ref b i))) (if (or (char<=? #\a c #\z) (char<=? #\A c #\Z) (char<=? #\0 c #\9) (memv c '(#\+ #\/))) (begin (string-set! o k c) (loop (+ i 1) (+ k 1))) (loop (+ i 1) k)))))) (k (if (= (remainder k 4) 1) (- k 1) k)))
           (with-catch (lambda (_) (u8vector)) (lambda () (base64-decode (string-append (substring o 0 k) (case (remainder k 4) ((2) "==") ((3) "=") (else ""))))))))
        ((string=? how "quoted-printable") (unquoted b #t)) (else b)))

;;; Parts

;; the pieces between lines that are --boundary
(def (pieces b boundary)
  (let* ((mark (string->utf8 (string-append "--" boundary))) (n (u8vector-length mark)) (size (u8vector-length b))
         (mark-at? (lambda (i) (and (<= (+ i n) size) (let loop ((k 0)) (or (= k n) (and (= (u8vector-ref b (+ i k)) (u8vector-ref mark k)) (loop (+ k 1)))))))))
    (let loop ((i 0) (from #f) (out []))
      (let ((add (lambda (end) (if from (cons (subu8vector b from (let* ((e end) (e (if (and (> e from) (= (u8vector-ref b (- e 1)) 10)) (- e 1) e)) (e (if (and (> e from) (= (u8vector-ref b (- e 1)) 13)) (- e 1) e))) e)) out) out))) (next (let (e (find-byte b 10 i)) (if e (+ e 1) size))))
        (cond ((or (>= i size) (> (length out) most-parts)) (reverse (add size)))
              ((not (mark-at? i)) (loop next from out))
              ((and (<= (+ i n 2) size) (= (u8vector-ref b (+ i n)) 45) (= (u8vector-ref b (+ i n 1)) 45)) (reverse (add i)))
              ((rx-find "^[ \t\r\n]*$" (latin (subu8vector b (+ i n) (min next (+ i n 200))))) (loop next next (add i)))
              (else (loop next from out)))))))
(def (read-mail b (depth 0) (count (vector 0)))
  (let*-values (((headers at) (read-headers b)) ((kind parameters) (value-of (raw-header headers "content-type"))) ((disposition more) (value-of (raw-header headers "content-disposition"))))
    (vector-set! count 0 (+ 1 (vector-ref count 0)))
    (let* ((kind (if (string=? kind "") "text/plain" kind)) (body (subu8vector b at (u8vector-length b))) (boundary (parameter parameters "boundary")) (name (or (find (lambda (n) (not (string=? n ""))) [(parameter more "filename") (parameter parameters "name") (parameter parameters "file")]) ""))
           (parts (if (and (string-prefix? "multipart/" kind) (not (string=? boundary "")) (< depth deepest)) (filter-map (lambda (p) (and (< (vector-ref count 0) most-parts) (read-mail p (+ depth 1) count))) (pieces body boundary)) [])))
      (make-mail-part headers kind parameters disposition (string-trim name) (rx-replace* "^<|>$" (raw-header headers "content-id") "") (if (pair? parts) (u8vector) (unpacked (string-downcase (string-trim (raw-header headers "content-transfer-encoding"))) body)) parts))))
(def (deep p) (cons p (let loop ((l (mail-part-parts p))) (if (null? l) [] (append (deep (car l)) (loop (cdr l)))))))
(def (broad p) (let loop ((l [p]) (out [])) (if (null? l) out (loop (let more ((l l)) (if (null? l) [] (append (mail-part-parts (car l)) (more (cdr l))))) (append out l)))))
(def (many? p) (string-prefix? "multipart/" (mail-part-type p)))
(def (text-in p) (bytes->text (mail-part-body p) (parameter (mail-part-parameters p) "charset")))
;; as enmime sorts them. from-html: makes text of a page, when there is nothing else
(def (mail-text p from-html)
  (let* ((is? (lambda (type) (lambda (p) (and (string=? (mail-part-type p) type) (not (string=? (mail-part-disposition p) "attachment")))))) (plain (filter (is? "text/plain") (if (string=? (mail-part-type p) "multipart/alternative") (broad p) (deep p)))) (plain (if (and (pair? plain) (string=? (mail-part-type p) "multipart/alternative")) [(car plain)] plain)) (page (find (is? "text/html") (deep p))))
    (cond ((pair? plain) (string-join (map text-in plain) "\n--\n")) (page (from-html (text-in page))) (else ""))))
(def (mail-files p)                         ; the parts that are files: sent along, then shown within, then all others
  (let* ((l (if (many? p) (cdr (broad p)) (broad p))) (l (filter (lambda (p) (not (many? p))) l)) (kind mail-part-type) (how mail-part-disposition))
    (append (filter (lambda (p) (or (string=? (how p) "attachment") (string=? (kind p) "application/octet-stream"))) l)
            (filter (lambda (p) (and (string=? (how p) "inline") (not (string=? (kind p) "application/octet-stream")) (not (string=? (mail-part-file-name p) "")) (not (string=? (kind p) "text/plain")))) l)
            (filter (lambda (p) (and (string=? (how p) "") (not (member (kind p) '("application/octet-stream" "text/plain" "text/html"))))) l))))
