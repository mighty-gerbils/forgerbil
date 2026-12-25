;;; ldap.ss: a client of LDAP version 3 (RFC 4511): TLS, binding, searching by filters (RFC 4515), page by page (RFC 2696).
;;; Nothing of Forgejo's is in here: it is meant for :std/net/ldap.
(import :std/error :std/io :std/net/address :std/net/ssl :std/time/timeout)
(export ldap-connect ldap-close! ldap-bind! ldap-search ldap-escape ldap-filter ldap-fault? ldap-fault-code ldap-fault-words
        entry? entry-dn entry-values entry-text entry-texts)

(defstruct ldap (sock last) final: #t)      ; last: the number of the last message
(defstruct ldap-fault (code words) final: #t) ; the server said no
(defstruct entry (dn attributes) final: #t) ; attributes: ((name bytes …) …)
(def most-bytes (* 32 1024 1024))           ; of one message
(def most-entries 1000000)                  ; of one search
(def (broken why) (error (string-append "LDAP: " why)))

;;; BER, as much of it as LDAP uses

(def (size-bytes n)
  (if (< n 128) (u8vector n)
    (let loop ((n n) (l [])) (if (zero? n) (list->u8vector (cons (+ 128 (length l)) l)) (loop (quotient n 256) (cons (modulo n 256) l))))))
(def (ber tag . parts) (let (b (apply u8vector-append parts)) (u8vector-append (u8vector tag) (size-bytes (u8vector-length b)) b)))
(def (ber-number n (tag 2))                 ; not below zero
  (let loop ((n n) (l [])) (if (and (zero? n) (pair? l)) (ber tag (list->u8vector (if (>= (car l) 128) (cons 0 l) l))) (loop (quotient n 256) (cons (modulo n 256) l)))))
(def (ber-text s (tag 4)) (ber tag (if (string? s) (string->utf8 s) s)))
(def (ber-truth on? (tag 1)) (ber tag (u8vector (if on? 255 0))))

;; what is at `at` => (values tag start end): of its content
(def (ber-at b at limit)
  (unless (< (+ at 1) limit) (broken "a message ends too early"))
  (let ((tag (u8vector-ref b at)) (n (u8vector-ref b (+ at 1))))
    (let-values (((start size)
                  (if (< n 128) (values (+ at 2) n)
                    (let (many (- n 128))
                      (unless (and (<= 1 many 4) (<= (+ at 2 many) limit)) (broken "a length that can't be read"))
                      (let loop ((k 0) (size 0)) (if (= k many) (values (+ at 2 many) size) (loop (+ k 1) (+ (* 256 size) (u8vector-ref b (+ at 2 k))))))))))
      (unless (<= (+ start size) limit) (broken "a message ends too early"))
      (values tag start (+ start size)))))
;; all that is between start and end => ((tag start . end) …)
(def (parts-of b start end) (let loop ((at start) (l [])) (if (>= at end) (reverse l) (let-values (((tag s e) (ber-at b at end))) (loop e (cons (cons* tag s e) l))))))
(def (part-start p) (cadr p)) (def (part-end p) (cddr p))
(def (inside b p) (parts-of b (part-start p) (part-end p)))
(def (part-bytes b p) (subu8vector b (part-start p) (part-end p)))
(def (part-text b p) (as-text (part-bytes b p)))
(def (part-number b p) (when (> (- (part-end p) (part-start p)) 4) (broken "a number that is too long")) (foldl (lambda (k n) (+ (* 256 n) k)) 0 (u8vector->list (part-bytes b p))))
(def (as-text bytes) (with-catch (lambda (_) (list->string (map integer->char (u8vector->list bytes)))) (lambda () (utf8->string bytes))))

;;; Messages

(def (send! c operation . controls)
  (set! (ldap-last c) (+ 1 (ldap-last c)))
  (let ((sock (ldap-sock c)) (b (apply ber 48 (ber-number (ldap-last c)) operation (if (null? controls) [] [(apply ber 160 controls)]))))
    (using ((sock sock : StreamSocket) (out (sock.writer) : Writer)) (out.write b))))
(def (take c n)
  (let ((b (make-u8vector n)) (sock (ldap-sock c))) (using ((sock sock : StreamSocket) (in (sock.reader) : Reader)) (unless (or (zero? n) (= n (in.read b 0 n n))) (broken "the connection has ended")) b)))
;; exactly one message is read, never more: what comes before TLS begins can't be taken for what comes after
(def (receive c)                            ; => its bytes, and its parts
  (let* ((head (take c 2)) (n (u8vector-ref head 1)))
    (unless (= 48 (u8vector-ref head 0)) (broken "this isn't a message"))
    (let* ((size (if (< n 128) n (let (many (- n 128)) (unless (<= 1 many 4) (broken "a length that can't be read")) (foldl (lambda (k n) (+ (* 256 n) k)) 0 (u8vector->list (take c many)))))) (b (begin (when (> size most-bytes) (broken "a message that is too long")) (take c size))) (parts (parts-of b 0 size)))
      (unless (>= (length parts) 2) (broken "this isn't a message"))
      (if (eqv? (part-number b (car parts)) (ldap-last c)) (values b (cdr parts))
        (if (zero? (part-number b (car parts))) (broken "the server ends the connection") (receive c))))))
;; what an answer says of how it went; it is fine, or raises
(def (check! b p)
  (let (l (inside b p))
    (unless (>= (length l) 3) (broken "an answer that can't be read"))
    (let (code (part-number b (car l))) (unless (zero? code) (raise (make-ldap-fault code (part-text b (caddr l))))))))
(def (asked c tag operation . controls) (apply send! c operation controls) (let-values (((b parts) (receive c))) (unless (eqv? tag (caar parts)) (broken "another answer than to what was asked")) (check! b (car parts))))

;; security: none, tls (from the first byte) or starttls. insecure?: whoever answers is believed
(def (ldap-connect host port security: (security 'none) insecure?: (insecure? #f) seconds: (seconds 10))
  (let* ((address (string->address (string-append (cond ((string-index host #\:) (string-append "inet6:" host)) ((dotted? host) (string-append "inet4:" host)) (else (string-append "dns:" host))) ":" (number->string port))))
         (context (if insecure? (insecure-client-ssl-context) (default-client-ssl-context)))
         (sock (if (eq? security 'tls) (ssl-connect address timeout: (IOTimeout seconds) context: context host: host) (tcp-connect (resolve->endpoint address) (IOTimeout seconds)))) (c (make-ldap sock 0)))
    (limit! c seconds)
    (with-catch (lambda (e) (ldap-close! c) (raise e))
      (lambda ()
        (when (eq? security 'starttls)
          (asked c 120 (ber 119 (ber-text "1.3.6.1.4.1.1466.20037" 128)))
          (set! (ldap-sock c) (ssl-client-upgrade sock timeout: (IOTimeout seconds) context: context host: host)) (limit! c seconds))
        c))))
(def (limit! c seconds) (let (sock (ldap-sock c)) (using (sock sock : StreamSocket) (sock.set-input-timeout! (IOTimeout seconds)) (sock.set-output-timeout! (IOTimeout seconds)))))
(def (dotted? host) (andmap (lambda (k) (or (char-numeric? k) (char=? k #\.))) (string->list host)))
(def (ldap-close! c) (with-catch void (lambda () (send! c (ber 66)))) (with-catch void (lambda () (let (sock (ldap-sock c)) (using (sock sock : StreamSocket) (sock.close))))))

;; an empty password would be right for everybody (RFC 4513, 5.1.2), so it is refused here
(def (ldap-bind! c dn password)
  (when (string=? password "") (raise (make-ldap-fault 49 "an empty password")))
  (asked c 97 (ber 96 (ber-number 3) (ber-text dn) (ber-text password 128))))

;; all entries at and below base that a filter fits; page: so many in each answer, 0: all in one
(def (ldap-search c base filter attributes page: (page 0))
  (let (asks (ber 99 (ber-text base) (ber-number 2 10) (ber-number 0 10) (ber-number 0) (ber-number 0) (ber-truth #f) (if (string? filter) (ldap-filter filter) filter) (apply ber 48 (map ber-text attributes))))
    (let pages ((cookie (u8vector)) (found []))
      (if (zero? page) (send! c asks) (send! c asks (ber 48 (ber-text paging) (ber 4 (ber 48 (ber-number page) (ber-text cookie))))))
      (let answers ((found found))
        (when (> (length found) most-entries) (broken "too many entries"))
        (let-values (((b parts) (receive c)))
          (case (caar parts)
            ((100) (answers (cons (read-entry b (car parts)) found)))
            ((115) (answers found))         ; another server knows more: not asked
            ((101)
             (check! b (car parts))
             (let (next (if (zero? page) (u8vector) (next-page b (cdr parts)))) (if (zero? (u8vector-length next)) (reverse found) (pages next found))))
            (else (broken "another answer than to what was asked"))))))))
(def paging "1.2.840.113556.1.4.319")
(def (read-entry b p)
  (let (l (inside b p))
    (unless (= 2 (length l)) (broken "an entry that can't be read"))
    (make-entry (part-text b (car l)) (map (lambda (a) (let (l (inside b a)) (unless (= 2 (length l)) (broken "an attribute that can't be read")) (cons (part-text b (car l)) (map (cut part-bytes b <>) (inside b (cadr l)))))) (inside b (cadr l))))))
(def (next-page b controls)                 ; => the server's mark, or none
  (let (c (and (pair? controls) (eqv? 160 (caar controls)) (ormap (lambda (p) (let (l (inside b p)) (and (pair? l) (string=? paging (part-text b (car l))) (last l)))) (inside b (car controls)))))
    (if (not c) (u8vector)
      (let (l (inside b c)) (if (and (= 1 (length l)) (= 2 (length (inside b (car l))))) (part-bytes b (cadr (inside b (car l)))) (broken "a page that can't be read"))))))

;; the values of an attribute, names in any case
(def (entry-values e name) (let (a (find (lambda (a) (string=? (string-downcase (car a)) (string-downcase name))) (entry-attributes e))) (if a (cdr a) [])))
(def (entry-texts e name) (map as-text (entry-values e name)))
(def (entry-text e name) (let (l (entry-texts e name)) (if (null? l) "" (car l))))

;;; Filters

;; a value in a filter, so that it is nothing else
(def (ldap-escape s)
  (call-with-output-string
   (lambda (out)
     (for-each (lambda (k) (if (or (memv k '(0 40 41 42 92)) (> k 127)) (begin (write-char #\\ out) (when (< k 16) (write-char #\0 out)) (display (number->string k 16) out)) (write-char (integer->char k) out))) (u8vector->list (string->utf8 s))))))
(def (bad-filter) (broken "a filter that can't be read"))
(def (ldap-filter s)                        ; => BER
  (def end (string-length s))
  (def (at i) (if (< i end) (string-ref s i) #\nul))
  (def (expect i c) (unless (char=? (at i) c) (bad-filter)) (+ i 1))
  (def (one i deep)                         ; "(" … ")" => its BER, and where it ends
    (when (> deep 100) (bad-filter))
    (let (i (expect i #\())
      (case (at i)
        ((#\& #\|) (let-values (((l j) (several (+ i 1) deep))) (values (apply ber (if (char=? (at i) #\&) 160 161) l) (expect j #\)))))
        ((#\() (let-values (((f j) (one i (+ deep 1)))) (values f (expect j #\))))) ; "((a=b))": how a filter for groups is wrapped
        ((#\!) (let-values (((f j) (one (+ i 1) (+ deep 1)))) (values (ber 162 f) (expect j #\)))))
        (else (let (j (closing i)) (values (item (substring s i j)) (+ j 1)))))))
  (def (several i deep) (let loop ((i i) (l [])) (if (char=? (at i) #\() (let-values (((f j) (one i (+ deep 1)))) (loop j (cons f l))) (values (reverse l) i))))
  (def (closing i) (let loop ((i i)) (cond ((>= i end) (bad-filter)) ((char=? (at i) #\)) i) ((char=? (at i) #\() (bad-filter)) (else (loop (+ i 1))))))
  (let-values (((f j) (one 0 0))) (unless (= j end) (bad-filter)) f))
(def (index-of s c) (let loop ((i 0)) (cond ((= i (string-length s)) #f) ((char=? (string-ref s i) c) i) (else (loop (+ i 1))))))
(def (item s)
  (let* ((i (or (index-of s #\=) (bad-filter))) (left (substring s 0 i)) (value (substring s (+ i 1) (string-length s))) (n (string-length left)) (mark (if (zero? n) #\nul (string-ref left (- n 1)))) (name (if (memv mark '(#\~ #\< #\> #\:)) (substring left 0 (- n 1)) left)))
    (when (and (string=? name "") (not (char=? mark #\:))) (bad-filter))
    (case mark
      ((#\~) (ber 168 (ber-text name) (ber-text (unescaped value)))) ((#\>) (ber 165 (ber-text name) (ber-text (unescaped value)))) ((#\<) (ber 166 (ber-text name) (ber-text (unescaped value))))
      ((#\:)                                ; name:dn:rule:=value
       (let* ((l (pieces name #\:)) (dn? (and (pair? (cdr l)) (string=? (cadr l) "dn"))) (rule (if dn? (cddr l) (cdr l))))
         (when (or (> (length rule) 1) (and (string=? (car l) "") (null? rule))) (bad-filter))
         (apply ber 169 (append (if (null? rule) [] [(ber-text (car rule) 129)]) (if (string=? (car l) "") [] [(ber-text (car l) 130)]) [(ber-text (unescaped value) 131)] (if dn? [(ber-truth #t 132)] [])))))
      (else
       (cond
        ((string=? value "*") (ber-text name 135)) ((not (index-of value #\*)) (ber 163 (ber-text name) (ber-text (unescaped value))))
        (else
         (let* ((l (pieces value #\*)) (first (car l)) (final (last l)) (middle (filter (lambda (p) (not (string=? p ""))) (reverse (cdr (reverse (cdr l)))))))
           (ber 164 (ber-text name) (apply ber 48 (append (if (string=? first "") [] [(ber-text (unescaped first) 128)]) (map (lambda (p) (ber-text (unescaped p) 129)) middle) (if (string=? final "") [] [(ber-text (unescaped final) 130)])))))))))))
(def (pieces s c) (let loop ((i 0) (from 0) (l [])) (cond ((= i (string-length s)) (reverse (cons (substring s from i) l))) ((char=? (string-ref s i) c) (loop (+ i 1) (+ i 1) (cons (substring s from i) l))) (else (loop (+ i 1) from l)))))
(def (unescaped s)                          ; \2a is a byte => bytes
  (let loop ((l (string->list s)) (out []))
    (cond ((null? l) (apply u8vector-append (reverse out))) ((not (char=? (car l) #\\)) (loop (cdr l) (cons (string->utf8 (string (car l))) out)))
          (else (let (n (and (pair? (cdr l)) (pair? (cddr l)) (string->number (string (cadr l) (caddr l)) 16))) (if (and n (exact-integer? n) (<= 0 n 255)) (loop (cdddr l) (cons (u8vector n) out)) (bad-filter)))))))
