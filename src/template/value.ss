;;; value.ss: Go's values as the templates see them, and how they are printed.
;;;   nil #!void · bool · int, float · string · a slice: a list · a map: a hash table with symbols (or numbers) as keys
;;;   a struct: an object, whose fields are values or procedures (methods, called with the arguments given)
;;;   template.HTML, .URL …: safe, a string marked with what it is safe as
(import :std/error)
(export #t)

(defstruct safe (kind text) final: #t transparent: #t)   ; kind: html url js jsstr css attr srcset
(defstruct object (type (fields : HashTable)) final: #t)
(defstruct func (procedure) final: #t)                   ; a function as a value, for {{call}}

(def (html s) (make-safe 'html s))
(def (nil? v) (void? v))

;; fields: name value …
(def (new-object type . fields)
  (let (table (make-hash-table-eq))
    (fill! table fields)
    (make-object type table)))
(def (go-map . fields)
  (let (table (make-hash-table))
    (fill! table fields)
    table))
(def (fill! table fields)
  (let loop ((rest fields))
    (unless (null? rest)
      (hash-put! table (car rest) (cadr rest))
      (loop (cddr rest)))))

;; what a page asked for that nobody gives yet: a procedure (type name), for development
(def current-missing (make-parameter void))

(def (field v name args)
  (cond
   ((object? v)
    (let (x (hash-ref (object-fields v) name none))
      (cond ((eq? x none) ((current-missing) (object-type v) name) (void))
            ((procedure? x) (apply x args))
            (else x))))
   ((hash-table? v)
    (let (x (hash-ref v name none))
      (cond ((eq? x none) ((current-missing) #f name) (void))
            ((procedure? x) (apply x args))
            (else x))))
   ((void? v) v)
   ((assq name number-methods) => (lambda (p) (apply (cdr p) v args)))
   (else (error "no field in this value" name v))))
;; Go gives methods to its number and time types too (FormatDate, Format): name => a procedure of the value
(def number-methods [])
(def (define-number-method! name f) (set! number-methods (cons (cons name f) number-methods)))
(def none (list 'none))

(def (true? v)
  (cond ((boolean? v) v) ((void? v) #f) ((number? v) (not (zero? v))) ((string? v) (> (string-length v) 0))
        ((null? v) #f) ((safe? v) (> (string-length (safe-text v)) 0)) ((hash-table? v) (> (hash-length v) 0)) (else #t)))

(def (key->go k) (if (symbol? k) (symbol->string k) k))
(def (go->key k) (cond ((string? k) (string->symbol k)) ((safe? k) (string->symbol (safe-text k))) (else k)))

(def (key<? a b)
  (cond ((and (number? a) (number? b)) (< a b))
        ((number? a) #t) ((number? b) #f)
        (else (string<? (if (symbol? a) (symbol->string a) a) (if (symbol? b) (symbol->string b) b)))))
(def (sorted-keys table) (list-sort key<? (hash-keys table)))

(def (go-length v)
  (cond ((list? v) (length v)) ((string? v) (u8vector-length (string->utf8 v))) ((safe? v) (go-length (safe-text v)))
        ((hash-table? v) (hash-length v)) ((void? v) 0) ((and (object? v) (hash-get (object-fields v) 'Len)) => identity) (else (error "len of this value" v))))

(def (go-index v . keys)
  (if (null? keys) v
    (apply go-index
      (let (k (car keys))
        (cond ((list? v) (list-ref v k))
              ((hash-table? v) (hash-ref v (go->key k) (void)))
              ((string? v) (char->integer (string-ref v k)))
              ((void? v) v)
              (else (error "index of this value" v k))))
      (cdr keys))))

(def (go-slice v (from 0) (to #f))
  (cond ((string? v) (substring v from (or to (string-length v))))
        ((list? v) (let loop ((l (list-tail v from)) (n (- (or to (length v)) from)))
                     (if (zero? n) [] (cons (car l) (loop (cdr l) (- n 1))))))
        ((void? v) [])
        (else (error "slice of this value" v))))

;; Go's named strings have methods: here an object with its text as 'Word
(def (word-of v) (cond ((string? v) v) ((object? v) (hash-get (object-fields v) 'Word)) (else #f)))
(def (go-equal? a b)
  (cond ((and (number? a) (number? b)) (= a b))
        ((safe? a) (go-equal? (safe-text a) b))
        ((safe? b) (go-equal? a (safe-text b)))
        ((or (object? a) (object? b)) (or (eq? a b) (let ((x (word-of a)) (y (word-of b))) (and x y (string=? x y)))))
        (else (equal? a b))))
(def (go-less? a b)
  (cond ((and (number? a) (number? b)) (< a b))
        ((and (string? a) (string? b)) (string<? a b))
        (else (error "these can't be compared" a b))))

;; %v
(def (go-text v)
  (cond ((string? v) v) ((safe? v) (safe-text v)) ((void? v) "<nil>") ((boolean? v) (if v "true" "false"))
        ((exact-integer? v) (number->string v))
        ((real? v) (float-text v))
        ((null? v) "[]")
        ((list? v) (string-append "[" (joined (map go-text v) " ") "]"))
        ((hash-table? v)
         (string-append "map[" (joined (map (lambda (k) (string-append (go-text (key->go k)) ":" (go-text (hash-ref v k)))) (sorted-keys v)) " ") "]"))
        ((object? v)
         (let (s (hash-ref (object-fields v) 'String #f))
           (if s (if (procedure? s) (s) s) (string-append "{" (symbol->string (object-type v)) "}"))))
        ((func? v) "func")
        (else (error "a value Go doesn't have" v))))

(def (float-text v)
  (cond ((not (= v v)) "NaN") ((= v +inf.0) "+Inf") ((= v -inf.0) "-Inf") (else (finite-text v))))
(def (finite-text v)
  (if (and (= v (floor v)) (< (abs v) 1e21)) (number->string (inexact->exact (floor v)))
    (let (s (number->string (exact->inexact v)))
      (cond ((char=? (string-ref s 0) #\.) (string-append "0" s))
            ((and (char=? (string-ref s 0) #\-) (char=? (string-ref s 1) #\.)) (string-append "-0" (substring s 1 (string-length s))))
            (else s)))))

(def (joined strings between) (string-join strings between))

;; s with some characters written another way. table: char => its replacement or #f. The text itself when there is none
(def (replaced (s : :string) (table : :procedure))
  => :string
  (let (n (string-length s))
    (let loop ((i 0) (start 0) (out []))
      (if (< i n)
        (let (r (table (string-ref s i)))
          (if r (loop (+ i 1) (+ i 1) (cons r (if (< start i) (cons (substring s start i) out) out)))
            (loop (+ i 1) start out)))
        (if (null? out) s
          (string-join (reverse (if (< start n) (cons (substring s start n) out) out)) ""))))))

;; fmt.Sprint: a space between two that are no strings
(def (go-print . vs)
  (let loop ((vs vs) (before-string? #t) (out []))
    (if (null? vs) (string-concatenate (reverse out))
      (let (text? (or (string? (car vs)) (safe? (car vs))))
        (loop (cdr vs) text?
              (cons (go-text (car vs)) (if (or before-string? text?) out (cons " " out))))))))

(def (pad s width left? zero?)
  (let (n (- width (string-length s)))
    (cond ((<= n 0) s)
          (left? (string-append s (make-string n #\space)))
          ((and zero? (> (string-length s) 0) (char=? (string-ref s 0) #\-))
           (string-append "-" (make-string n #\0) (substring s 1 (string-length s))))
          (else (string-append (make-string n (if zero? #\0 #\space)) s)))))

(def (fixed v places)
  (let* ((scale (expt 10 places)) (n (round (* (abs (inexact->exact v)) scale)))
         (whole (number->string (quotient n scale))) (part (pad (number->string (remainder n scale)) places #f #t)))
    (string-append (if (and (< v 0) (> n 0)) "-" "") whole (if (zero? places) "" (string-append "." part)))))

(def (go-quote s)
  (call-with-output-string
   (lambda (out)
     (write-char #\" out)
     (string-for-each
      (lambda (c)
        (case c
          ((#\") (display "\\\"" out)) ((#\\) (display "\\\\" out)) ((#\newline) (display "\\n" out)) ((#\tab) (display "\\t" out)) ((#\return) (display "\\r" out))
          (else (write-char c out))))
      s)
     (write-char #\" out))))

;; fmt.Sprintf: %s %d %v %t %q %x %c %f %%, flags - 0 +, width, precision, [n]
(def (go-printf fmt . args)
  (def n (string-length fmt))
  (def given (list->vector args))
  (call-with-output-string
   (lambda (out)
     (let loop ((i 0) (arg 0))
       (when (< i n)
         (let (c (string-ref fmt i))
           (if (not (char=? c #\%)) (begin (write-char c out) (loop (+ i 1) arg))
             (let flags ((i (+ i 1)) (left? #f) (zero? #f) (plus? #f) (arg arg) (star #f)) ; star: a width that is an argument
               (let (c (if (< i n) (string-ref fmt i) #\!))
                 (case c
                   ((#\-) (flags (+ i 1) #t zero? plus? arg star))
                   ((#\0) (flags (+ i 1) left? #t plus? arg star))
                   ((#\+) (flags (+ i 1) left? zero? #t arg star))
                   ((#\#) (flags (+ i 1) left? zero? plus? arg star))
                   ((#\*) (flags (+ i 1) left? zero? plus? (+ arg 1) (let (w (and (< arg (vector-length given)) (vector-ref given arg))) (if (exact-integer? w) (max 0 (min w 100000)) 0))))
                   ((#\[) (let (close (let find ((j i)) (if (char=? (string-ref fmt j) #\]) j (find (+ j 1)))))
                            (flags (+ close 1) left? zero? plus? (- (string->number (substring fmt (+ i 1) close)) 1) star)))
                   (else
                    (let*-values (((width i) (if star (values star i) (digits fmt i))) 
                                  ((places i) (if (and (< i n) (char=? (string-ref fmt i) #\.)) (digits fmt (+ i 1)) (values #f i)))
                                  ((arg i) (if (and (< i n) (char=? (string-ref fmt i) #\[)) ; %04[1]X
                                             (let (close (let find ((j i)) (if (char=? (string-ref fmt j) #\]) j (find (+ j 1))))) (values (- (string->number (substring fmt (+ i 1) close)) 1) (+ close 1)))
                                             (values arg i))))
                      (let ((verb (string-ref fmt i)) (put (lambda (s) (display (pad s (or width 0) left? zero?) out))))
                        (cond
                         ((char=? verb #\%) (write-char #\% out) (loop (+ i 1) arg))
                         ((>= arg (vector-length given)) (display (string-append "%!" (string verb) "(MISSING)") out) (loop (+ i 1) arg))
                         (else
                          (let (v (vector-ref given arg))
                            (case (if (and (void? v) (not (char=? verb #\v))) 'nothing verb)
                              ((nothing) (put (string-append "%!" (string verb) "(<nil>)")))
                              ((#\d) (put (string-append (if (and plus? (number? v) (>= v 0)) "+" "") (go-text (let (n (if (object? v) (field v 'Number []) (void))) (if (number? n) n v))))))
                              ((#\f) (put (fixed v (or places 6))))
                              ((#\q) (put (go-quote (go-text v))))
                              ((#\x) (put (if (number? v) (number->string v 16) (hex-text (string->utf8 (go-text v))))))
                              ((#\X) (put (string-upcase (if (number? v) (number->string v 16) (hex-text (string->utf8 (go-text v)))))))
                              ((#\c) (put (string (integer->char v))))
                              (else (put (let (s (go-text v)) (if (and places (< places (string-length s))) (substring s 0 places) s))))))
                          (loop (+ i 1) (+ arg 1)))))))))))))))))

(def (hex-text bytes)
  (string-concatenate (map (lambda (b) (pad (number->string b 16) 2 #f #t)) (u8vector->list bytes))))

(def (digits s i)
  (let loop ((j i))
    (if (and (< j (string-length s)) (char<=? #\0 (string-ref s j) #\9)) (loop (+ j 1))
      (values (and (> j i) (string->number (substring s i j))) j))))

;; url.QueryEscape
(def (query-escape v)
  (let (bytes (string->utf8 (if (void? v) "" (go-text v))))
    (call-with-output-string
     (lambda (out)
       (for-each
        (lambda (b)
          (cond ((or (<= 48 b 57) (<= 65 b 90) (<= 97 b 122) (memv b '(45 46 95 126))) (write-char (integer->char b) out))
                ((= b 32) (write-char #\+ out))
                (else (write-char #\% out) (display (string-upcase (pad (number->string b 16) 2 #f #t)) out))))
        (u8vector->list bytes))))))

;; the same over several lines, as Go's MarshalIndent: step spaces for each level
(def (indented-json v step) (call-with-output-string (lambda (out) (write-indented v out step 0))))
(def (write-indented v out step level)
  (def (line! level) (newline out) (write-string (make-string (* step level) #\space) out))
  (def (body! open close l one)             ; one writes an entry of l
    (write-char open out)
    (unless (null? l)
      (let loop ((l l)) (line! (+ level 1)) (one (car l)) (when (pair? (cdr l)) (write-char #\, out) (loop (cdr l))))
      (line! level))
    (write-char close out))
  (def (field! p) (write-json-string (car p) out) (write-string ": " out) (write-indented (cdr p) out step (+ level 1)))
  (cond ((list? v) (body! #\[ #\] v (lambda (x) (write-indented x out step (+ level 1)))))
        ((and (vector? v) (not (object? v))) (body! #\{ #\} (let loop ((l (vector->list v))) (if (null? l) [] (cons (cons (car l) (cadr l)) (loop (cddr l))))) field!))
        ((hash-table? v) (body! #\{ #\} (map (lambda (k) (cons (go-text (key->go k)) (hash-ref v k))) (sorted-keys v)) field!))
        (else (write-json v out))))

;; encoding/json as Go writes it: maps by key, <, > and & as \u003c …
(def (go-json v)
  (call-with-output-string (lambda (out) (write-json v out))))

(def (write-json v out)
  (cond
   ((void? v) (display "null" out))
   ((boolean? v) (display (if v "true" "false") out))
   ((number? v) (display (go-text v) out))
   ((string? v) (write-json-string v out))
   ((safe? v) (write-json-string (safe-text v) out))
   ((list? v) (write-char #\[ out) (between v (lambda (x) (write-json x out)) out) (write-char #\] out))
   ((object? v) (write-json (object-fields v) out))
   ((vector? v)                              ; #(name value …): a struct, its fields in this order
    (write-char #\{ out)
    (let loop ((l (vector->list v)))
      (unless (null? l)
        (write-json-string (car l) out) (write-char #\: out) (write-json (cadr l) out)
        (when (pair? (cddr l)) (write-char #\, out))
        (loop (cddr l))))
    (write-char #\} out))
   ((hash-table? v)
    (write-char #\{ out)
    (between (sorted-keys v)
             (lambda (k) (write-json-string (go-text (key->go k)) out) (write-char #\: out) (write-json (hash-ref v k) out)) out)
    (write-char #\} out))
   (else (error "no JSON for this value" v))))

(def (between items each out)
  (let loop ((items items) (first? #t))
    (unless (null? items)
      (unless first? (write-char #\, out))
      (each (car items))
      (loop (cdr items) #f))))

(def (write-json-string s out)
  (write-string (string-append "\"" (replaced s json-special) "\"") out))
(def (json-special (c : :char))
  (let (n (char->integer c))
    (cond ((char=? c #\") "\\\"") ((char=? c #\\) "\\\\")
          ((and (>= n 32) (not (memv n '(38 60 62 #x2028 #x2029)))) #f)
          ((char=? c #\newline) "\\n") ((char=? c #\return) "\\r") ((char=? c #\tab) "\\t")
          ((= n 8) "\\b") ((= n 12) "\\f")
          (else (string-append "\\u" (pad (number->string n 16) 4 #f #t))))))
