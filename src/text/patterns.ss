;;; patterns.ss: what :std/text/rx lacks: places in characters, replacing, splitting, quoting. rx never backtracks, so no
;;; text, whoever wrote it, can make a pattern take long. A pattern is a text, compiled once and kept, or what rx-compile
;;; made. \w, \d and \s are ASCII, as in Go. Meant for :std (mighty-gerbils/gerbil).
(import :std/text/rx)
(export text-subst rx-find rx-positions rx-all rx-replace rx-replace* rx-split rx-quote rx-compile rx-text rx-weight)

(def kept (make-hash-table-string))
(def kept-lock (make-mutex 'patterns))
(def most-kept 4000)                         ; patterns can be made of what somebody sends
;; how large what is made of a pattern may be, about: a{1000} is a thousand times an a, and \p{L} is hundreds of steps
(def (rx-weight p)
  (let* ((n (string-length p)) (digit? (lambda (i) (and (fx< i n) (char<=? #\0 (string-ref p i) #\9)))))
    (let loop ((i 0) (size n) (times 1))
      (cond
       ((fx>= i n) (* size times))
       ((and (char=? (string-ref p i) #\\) (fx< (fx+ i 1) n)) (loop (fx+ i 2) (if (memv (string-ref p (fx+ i 1)) '(#\p #\P)) (+ size 500) size) times))
       ((and (char=? (string-ref p i) #\{) (or (digit? (fx+ i 1)) (and (fx< (fx+ i 1) n) (char=? (string-ref p (fx+ i 1)) #\,))))
        (let count ((j (fx+ i 1)) (k 0) (most 1))
          (cond ((digit? j) (let (k (min 100000 (+ (* 10 k) (- (char->integer (string-ref p j)) 48)))) (count (fx+ j 1) k (max most k))))
                ((and (fx< j n) (char=? (string-ref p j) #\,)) (count (fx+ j 1) 0 most)) (else (loop j size (min 1000000000 (* times most)))))))
       (else (loop (fx+ i 1) size times))))))
(def heaviest-kept 20000)                    ; what is larger is made again each time
(def (rx-compile p)
  (if (rx? p) p
    (or (begin (mutex-lock! kept-lock) (let (r (hash-get kept p)) (mutex-unlock! kept-lock) r))
        (let (r (compile-rx p))              ; one that isn't a pattern raises an error here, with nothing locked
          (mutex-lock! kept-lock)
          (when (>= (hash-length kept) most-kept) (hash-clear! kept))
          (when (<= (rx-weight p) heaviest-kept) (hash-put! kept p r))
          (mutex-unlock! kept-lock)
          r))))

;; A text as bytes, and where each byte's character is: #f when every character is one byte. Whoever looks through a long
;; one step by step makes it once, with rx-text, and gives that instead of the text
(defstruct subject (text bytes chars) final: #t)
(def (as-subject s) (if (subject? s) s (rx-text s)))
(def (rx-text s)
  (let* ((n (string-length s)) (b (string->utf8 s)) (size (u8vector-length b)))
    (make-subject s b
      (and (not (fx= n size))
           (let (v (make-vector (fx+ size 1) n))
             (let loop ((i 0) (c -1))
               (if (fx= i size) v
                 (let (c (if (fx= (fxand (u8vector-ref b i) #xc0) #x80) c (fx+ c 1)))
                   (vector-set! v i c) (loop (fx+ i 1) c)))))))))
(def (byte-at sub c)                         ; where the character begins
  (let (chars (subject-chars sub))
    (if (not chars) c
      (let search ((low 0) (high (u8vector-length (subject-bytes sub))))
        (if (fx>= low high) low
          (let (mid (fxquotient (fx+ low high) 2)) (if (fx< (vector-ref chars mid) c) (search (fx+ mid 1) high) (search low mid))))))))
;; => ((from . to) or #f …), in characters: the whole match, then each group; or #f
(def (places re sub from)
  (let (m (rx-match re (subject-bytes sub) (byte-at sub from)))
    (and m
         (let* ((chars (subject-chars sub)) (at (lambda (i) (if chars (vector-ref chars i) i))))
           (let loop ((i (fx- (vector-length m) 2)) (out []))
             (if (fx< i 0) out (loop (fx- i 2) (cons (and (vector-ref m i) (cons (at (vector-ref m i)) (at (vector-ref m (fx+ i 1))))) out))))))))
(def (parts s l) (map (lambda (p) (and p (substring s (car p) (cdr p)))) l))

;; the first match, from a character on: ^ is there
(def (rx-positions p s (from 0)) (places (rx-compile p) (as-subject s) from))
;; its text and its groups' texts, #f for a group that took no part
(def (rx-find p s (from 0)) (let (m (rx-positions p s from)) (and m (parts (if (subject? s) (subject-text s) s) m))))
;; every match, one after the other, as rx-positions has them; ^ is also where the last one ended
(def (rx-all p s)
  (let ((re (rx-compile p)) (sub (as-subject s)) (n (string-length (if (subject? s) (subject-text s) s))))
    (let loop ((from 0) (out []))
      (let (m (and (<= from n) (places re sub from)))
        (if (not m) (reverse out)
          (loop (if (= (caar m) (cdar m)) (+ (cdar m) 1) (cdar m)) (cons m out)))))))

;; new: \0 or \& is the whole match, \1 … a group, \\ a backslash, \$ nothing (after a group's number)
(def (put-new new s m out)
  (let (n (string-length new))
    (let loop ((i 0))
      (when (< i n)
        (let (c (string-ref new i))
          (cond
           ((or (not (char=? c #\\)) (= (+ i 1) n)) (write-char c out) (loop (+ i 1)))
           ((char<=? #\0 (string-ref new (+ i 1)) #\9)
            (let digits ((j (+ i 1)) (k 0))
              (if (and (< j n) (char<=? #\0 (string-ref new j) #\9)) (digits (+ j 1) (+ (* k 10) (- (char->integer (string-ref new j)) 48)))
                (let (p (and (< k (length m)) (list-ref m k))) (when p (write-substring s (car p) (cdr p) out)) (loop j)))))
           (else
            (let (d (string-ref new (+ i 1)))
              (cond ((char=? d #\&) (write-substring s (caar m) (cdar m) out)) ((char=? d #\$)) (else (write-char d out)))
              (loop (+ i 2))))))))))
(def (write-substring s from to out) (write-string (substring s from to) out))
(def (rx-replace p s new) (replaced s new (let (m (rx-positions p s)) (if m [m] []))))
(def (rx-replace* p s new) (replaced s new (rx-all p s)))
(def (replaced s new matches)
  (if (null? matches) s
    (call-with-output-string
      (lambda (out)
        (let loop ((l matches) (from 0))
          (if (null? l) (write-substring s from (string-length s) out)
            (begin (write-substring s from (caaar l) out) (put-new new s (car l) out) (loop (cdr l) (cdaar l)))))))))
;; what lies between the matches; an empty match parts nothing
(def (rx-split p s)
  (let loop ((l (filter-empty (rx-all p s))) (from 0) (out []))
    (if (null? l) (reverse (if (= from (string-length s)) out (cons (substring s from (string-length s)) out)))
      (loop (cdr l) (cdaar l) (cons (substring s from (caaar l)) out)))))
(def (filter-empty l) (cond ((null? l) l) ((= (caaar l) (cdaar l)) (filter-empty (cdr l))) (else (cons (car l) (filter-empty (cdr l))))))
;; a pattern for just this text
(def (rx-quote s)
  (call-with-output-string (lambda (out) (string-for-each (lambda (c) (when (memv c (string->list "\\.?*+|^$[]{}()-")) (write-char #\\ out)) (write-char c out)) s))))

;; every old in s becomes new, from left to right. (:std/string/misc has string-subst, which misses some until our repair of it is in the
;; Gerbil we build with: ("aab" "ab" "_") changed nothing)
(def (text-subst (s : :string) (old : :string) (new : :string)) => :string
  (let* ((n (string-length old)) (end (fx- (string-length s) n)) (here? (lambda (i) (let loop ((j 0)) (or (fx= j n) (and (eq? (string-ref s (fx+ i j)) (string-ref old j)) (loop (fx+ j 1))))))))
    (if (fx= n 0) s
      (let loop ((i 0) (from 0) (out []))
        (cond ((fx> i end) (if (null? out) s (string-concatenate (reverse (cons (substring s from (string-length s)) out)))))
              ((here? i) (loop (fx+ i n) (fx+ i n) (cons new (cons (substring s from i) out)))) (else (loop (fx+ i 1) from out)))))))
