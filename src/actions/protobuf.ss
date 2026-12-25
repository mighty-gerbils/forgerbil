;;; protobuf.ss: protocol buffers on the wire, as far as runners need them. A message is written from numbers and values, and read into a list
;;; of (number . value): a whole number or a u8vector. Fields nobody knows are kept, so passed over.
(export pb-raw pb pb-map pb-present pb-struct pb-time pb-read pb-number pb-text pb-bytes pb-flag pb-all pb-texts pb-table pb-seconds)

(defstruct message (bytes) final: #t)       ; to be written even when it is empty
(def pb-raw message-bytes)
(def (varint n)
  (let loop ((n (if (negative? n) (+ n (expt 2 64)) n)) (out [])) (if (< n 128) (list->u8vector (reverse (cons n out))) (loop (arithmetic-shift n -7) (cons (bitwise-ior 128 (bitwise-and n 127)) out)))))
(def (chunk k b) (u8vector-append (varint (bitwise-ior (arithmetic-shift k 3) 2)) (varint (u8vector-length b)) b))
;; (pb 1 5 2 "text" 3 #t 4 [message …]) => a message. 0, "", #f and () aren't written, as proto3 has it
(def (pb . fields) (make-message (let loop ((l fields) (out [])) (if (null? l) (joined-bytes (reverse out)) (loop (cddr l) (append (reverse (field (car l) (cadr l))) out))))))
(def (joined-bytes l) (let (out (open-output-u8vector)) (for-each (lambda (b) (write-subu8vector b 0 (u8vector-length b) out)) l) (get-output-u8vector out)))
(def (field k v)
  (cond ((or (not v) (null? v) (eqv? v 0) (equal? v "") (equal? v (u8vector))) []) ((eq? v #t) [(varint (arithmetic-shift k 3)) (varint 1)]) ((integer? v) [(varint (arithmetic-shift k 3)) (varint v)])
        ((string? v) [(chunk k (string->utf8 v))]) ((u8vector? v) [(chunk k v)]) ((message? v) [(chunk k (message-bytes v))]) (else (let loop ((l v) (out [])) (if (null? l) (reverse out) (loop (cdr l) (append (if (equal? (car l) "") [(chunk k (u8vector))] (reverse (field k (car l)))) out)))))))
(def (pb-present v) (make-message (if (string? v) (string->utf8 v) v))) ; a text or bytes that are there even when empty
(def (pb-map table) (map (lambda (p) (pb 1 (car p) 2 (cdr p))) (hash->list table))) ; map<string, …>

;; google.protobuf.Struct of what JSON knows
(def (pb-struct table) (pb 1 (map (lambda (p) (pb 1 (car p) 2 (value->pb (cdr p)))) (if (hash-table? table) (hash->list table) table))))
(def (value->pb v)
  (def (tagged k b) (make-message (u8vector-append (varint (arithmetic-shift k 3)) b)))
  (cond ((string? v) (make-message (chunk 3 (string->utf8 v)))) ((boolean? v) (tagged 4 (varint (if v 1 0)))) ((and (real? v) (not (nan? (exact->inexact v)))) (make-message (u8vector-append (u8vector 17) (double v))))
        ((hash-table? v) (make-message (chunk 5 (message-bytes (pb-struct v))))) ((list? v) (make-message (chunk 6 (message-bytes (pb 1 (map value->pb v)))))) (else (tagged 1 (varint 0)))))
(def (double x)                             ; its eight bytes, the lowest first
  (let* ((x (exact->inexact x)) (bits (##flonum->ieee754-64 x))) (let (b (make-u8vector 8)) (let loop ((i 0) (n bits)) (if (= i 8) b (begin (u8vector-set! b i (bitwise-and n 255)) (loop (+ i 1) (arithmetic-shift n -8))))))))
(def (pb-time seconds) (pb 1 seconds))

(def (broken) (error "this isn't a protocol buffer"))
(def (pb-read b)
  (let (end (u8vector-length b))
    (def (number i) (let loop ((i i) (shift 0) (n 0)) (if (or (>= i end) (> shift 63)) (broken) (let* ((x (u8vector-ref b i)) (n (bitwise-ior n (arithmetic-shift (bitwise-and x 127) shift)))) (if (< x 128) (values (bitwise-and n #xffffffffffffffff) (+ i 1)) (loop (+ i 1) (+ shift 7) n))))))
    (def (some i n) (if (> (+ i n) end) (broken) (subu8vector b i (+ i n))))
    (let loop ((i 0) (out []))
      (if (= i end) (reverse out)
          (let*-values (((key i) (number i)) ((k) (arithmetic-shift key -3)))
            (case (bitwise-and key 7)
              ((0) (let-values (((n i) (number i))) (loop i (cons (cons k (if (>= n (expt 2 63)) (- n (expt 2 64)) n)) out))))
              ((1) (loop (+ i 8) (cons (cons k (some i 8)) out))) ((5) (loop (+ i 4) (cons (cons k (some i 4)) out)))
              ((2) (let-values (((n i) (number i))) (let (v (some i n)) (loop (+ i n) (cons (cons k v) out)))))
              (else (broken))))))))
(def (last-of m k) (let loop ((l m) (v #f)) (if (null? l) v (loop (cdr l) (if (eqv? (caar l) k) (cdar l) v)))))
(def (pb-number m k (default 0)) (let (v (last-of m k)) (cond ((not v) default) ((integer? v) v) (else (broken)))))
(def (pb-bytes m k) (let (v (last-of m k)) (cond ((not v) #f) ((u8vector? v) v) (else (broken)))))
(def (pb-text m k (default "")) (let (b (pb-bytes m k)) (if b (utf8->string b) default)))
(def (pb-flag m k) (not (zero? (pb-number m k))))
(def (pb-all m k) (let loop ((l m) (out [])) (cond ((null? l) (reverse out)) ((not (eqv? (caar l) k)) (loop (cdr l) out)) ((u8vector? (cdar l)) (loop (cdr l) (cons (cdar l) out))) (else (broken)))))
(def (pb-texts m k) (map utf8->string (pb-all m k)))
(def (pb-table m k) (map (lambda (b) (let (e (pb-read b)) (cons (pb-text e 1) (pb-text e 2)))) (pb-all m k)))
(def (pb-seconds m k) (let (b (pb-bytes m k)) (if b (let (t (pb-read b)) (values (pb-number t 1) (pb-number t 2))) (values 0 0))))
