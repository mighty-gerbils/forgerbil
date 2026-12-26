;;; bounded.ss: a text that somebody sent may not keep the server busy or eat its memory: how long the making of one page's HTML may take, and
;;; which texts aren't begun. Whoever makes HTML of a text catches the error raised here and shows the text as it is.
(import :std/text/markup/html/tokenizer)
(export most-seconds for-page in-time still-time! apart too-tangled? check-html!)

;;; Time

(def most-seconds (make-parameter 10))      ; seconds for one text
(def for-page (make-parameter #f))          ; a box: the seconds left for all texts of one answer, or #f. When they are used up,
(def least-seconds 0.1)                     ; each further text gets this: enough for ordinary ones
(def until (make-parameter #f))
(def (seconds-now) (time->seconds (current-time)))
(def (out-of-time) (error "This text takes too long"))
(def (still-time!) (let (end (until)) (when (and end (> (seconds-now) end)) (out-of-time))))
(def (in-time thunk)                        ; within another one: no more time than that has
  (if (until) (begin (still-time!) (thunk))
    (let ((left (for-page)) (began (seconds-now)))
      (unwind-protect (parameterize ((until (+ began (if left (min (most-seconds) (max least-seconds (unbox left))) (most-seconds))))) (thunk))
        (when left (set-box! left (- (unbox left) (- (seconds-now) began))))))))
;; The library doesn't look at the clock: what it does with a text (of so many characters) is done in a thread of its own, which is stopped when the
;; time is over. Only for what holds no lock and asks neither git nor the database
(def (apart size thunk)
  (if (or (not (until)) (< size 4000)) (thunk)
    (let (t (make-thread (lambda () (with-catch (lambda (e) (cons #f e)) (lambda () (cons #t (thunk))))) 'rendering))
      (thread-start! t)
      (let (r (thread-join! t (max 0.001 (- (until) (seconds-now))) #f))
        (cond ((not r) (thread-terminate! t) (out-of-time)) ((car r) (cdr r)) (else (raise (cdr r))))))))

;;; Markdown that costs the library too much before the clock strikes, by what it would have to copy, make or look through (an estimate, never far
;;; below): quotes and lists deep within each other, tables with more columns than their rows fill, addresses with a tail of brackets, signs of
;;; emphasis that find no partner, thousands of lines without an empty one. No text meant for people comes near

(def most-copied 50000000)                  ; characters, for each quote or list around them
(def most-cells 200000)                     ; that no row has written
(def most-trimmed 20000000)                 ; steps
(def most-sought 50000000)                  ; steps
(def most-joined 500000000)                 ; characters: each line of a paragraph copies those before it. A whole comment in lines of eighty fits

(def (white? c) (or (char=? c #\space) (char=? c #\tab)))
(def (digit? c) (char<=? #\0 c #\9))
(def (too-tangled? (s : :string))
  (let (n (string-length s))
    (def (at-word? i word) (let (k (string-length word)) (and (fx<= (fx+ i k) n) (let loop ((j 0)) (or (fx= j k) (and (char=? (string-ref s (fx+ i j)) (string-ref word j)) (loop (fx+ j 1))))))))
    ;; what a line begins with => where its text begins, how many signs of quotes and lists, how many columns of space
    (def (beginning at end)
      (let loop ((i at) (signs 0) (space 0))
        (if (fx>= i end) (values i signs space)
          (let* ((c (string-ref s i)) (alone? (lambda (j) (or (fx>= j end) (white? (string-ref s j))))))
            (cond
             ((char=? c #\space) (loop (fx+ i 1) signs (fx+ space 1))) ((char=? c #\tab) (loop (fx+ i 1) signs (fx+ space 4)))
             ((char=? c #\>) (loop (fx+ i 1) (fx+ signs 1) space))
             ((and (memv c '(#\- #\* #\+)) (alone? (fx+ i 1))) (loop (fx+ i 1) (fx+ signs 1) space))
             ((digit? c) (let (j (let digits ((j i)) (if (and (fx< j end) (digit? (string-ref s j))) (digits (fx+ j 1)) j)))
                           (if (and (fx< j end) (memv (string-ref s j) '(#\. #\))) (alone? (fx+ j 1))) (loop (fx+ j 1) (fx+ signs 1) space) (values i signs space))))
             (else (values i signs space)))))))
    (def (pipes at end) (let loop ((i at) (k 0)) (if (fx>= i end) k (loop (fx+ i 1) (if (and (char=? (string-ref s i) #\|) (not (and (fx> i at) (char=? (string-ref s (fx- i 1)) #\\)))) (fx+ k 1) k)))))
    (def (ruler? at end) (let loop ((i at) (dash? #f)) (if (fx>= i end) dash? (let (c (string-ref s i)) (cond ((char=? c #\-) (loop (fx+ i 1) #t)) ((memv c '(#\| #\: #\space #\tab #\> #\return)) (loop (fx+ i 1) dash?)) (else #f))))))
    ;; one stands alone, but within HTML that began before it it is only text
    (def (heading? at end) (let loop ((i at)) (if (and (fx< i end) (char=? (string-ref s i) #\#)) (loop (fx+ i 1)) (and (fx< 0 (fx- i at) 7) (or (fx= i end) (white? (string-ref s i)))))))
    ;; the brackets and signs behind an address are taken off one by one
    (def (trimmed at end)
      (let words ((i at) (sum 0))
        (if (fx>= i end) sum
          (let (stop (let loop ((j i)) (if (or (fx>= j end) (white? (string-ref s j)) (char=? (string-ref s j) #\<)) j (loop (fx+ j 1)))))
            (words (fx+ stop 1)
              (if (fx< (fx- stop i) 200) sum
                (let* ((tail (let loop ((j stop)) (if (and (fx> j i) (memv (string-ref s (fx- j 1)) '(#\) #\? #\! #\. #\, #\: #\* #\_ #\~ #\' #\"))) (loop (fx- j 1)) j)))
                       (beginnings (let loop ((j i) (k 0)) (if (fx>= j stop) k (loop (fx+ j 1) (if (or (at-word? j "://") (at-word? j "www.")) (fx+ k 1) k))))))
                  ;; each beginning of an address is followed to the end
                  (if (fx> beginnings 0) (+ sum (* (fx+ (fx- stop tail) (fx- beginnings 1)) (fx- stop i))) sum))))))))
    ;; open: signs of emphasis that may begin something, of each kind, since the last empty line or cell. A sign that ends something looks through them
    (def (sought open at end)
      (let loop ((i at) (sum 0))
        (if (fx>= i end) sum
          (let* ((c (string-ref s i)) (kind (case c ((#\*) 0) ((#\_) 1) ((#\~) 2) (else #f))))
            (cond
             ((char=? c #\|) (vector-fill! open 0) (loop (fx+ i 1) sum))
             ((not kind) (loop (fx+ i 1) sum))
             (else
              (let* ((j (let same ((j i)) (if (and (fx< j end) (char=? (string-ref s j) c)) (same (fx+ j 1)) j))) (begins? (and (fx< j end) (not (white? (string-ref s j))))) (ends? (and (fx> i at) (not (white? (string-ref s (fx- i 1)))))) (k (vector-ref open kind)))
                (cond
                 ((and ends? (or (not begins?) (and (fx> k 0) (not (fx= kind 1)))))
                  (when (fx> k 0) (vector-set! open kind (fx- k 1)))
                  (loop j (+ sum (if (fx> k 0) 1 (fx+ (vector-ref open 0) (fx+ (vector-ref open 1) (vector-ref open 2)))))))
                 ((and begins? (not (and ends? (fx= kind 1)))) (vector-set! open kind (fx+ k 1)) (loop j sum))
                 (else (loop j sum))))))))))
    (let ((open (make-vector 3 0)))
      ;; depth: how many quotes and lists the last line can have been in; empty?: whether it was; fence: the sign that ends the code; size: of what
      ;; may be one paragraph
      (let next ((at 0) (depth 0) (empty? #t) (fence #f) (columns 0) (size 0) (copied 0) (cells 0) (steps 0) (looked 0) (joined 0))
        (cond
         ((or (> copied most-copied) (> cells most-cells) (> steps most-trimmed) (> looked most-sought) (> joined most-joined)) #t)
         ((fx>= at n) #f)
         (else
          (let (end (let loop ((i at)) (if (or (fx>= i n) (char=? (string-ref s i) #\newline)) i (loop (fx+ i 1)))))
            (let-values (((text signs space) (beginning at end)))
              (let* ((long (fx- end at)) (nothing? (fx>= text end)))
                (if (and nothing? (fx= signs 0))
                  (begin (vector-fill! open 0) (next (fx+ end 1) depth #t fence 0 0 (+ copied (* depth (fx+ long 8))) cells steps looked joined))
                  (let* ((own (min (fx+ depth signs) (fx+ signs (fxquotient space 2)))) (depth (if empty? own (max depth own))) (mark (and (not nothing?) (cond ((at-word? text "```") #\`) ((at-word? text "~~~") #\~) (else #f)))) (k (pipes text end))
                         (columns (if (and (fx> k 0) (ruler? text end)) (max columns (fx+ k 1)) columns)) (inside? (or fence mark))
                         (item? (and (fx> signs 0) (not (char=? #\> (string-ref s (let loop ((i at)) (if (white? (string-ref s i)) (loop (fx+ i 1)) i))))))) (size (cond ((or inside? (fx> columns 0)) 0) (item? long) ((and (fx= size 0) (fx< space 4) (heading? text end)) 0) (else (fx+ size long)))))
                    (when item? (vector-fill! open 0))
                    (next (fx+ end 1) depth #f (cond ((not mark) fence) ((not fence) mark) ((char=? mark fence) #f) (else fence)) columns size
                          (+ copied (* depth (fx+ long 8))) (+ cells (max 0 (fx- columns (fx+ k 1)))) (+ steps (trimmed text end)) (+ looked (if inside? 0 (sought open text end))) (+ joined size)))))))))))))

;;; HTML in which a sign like <b title=1> is never closed: the reader, as a browser does, puts each of them into every paragraph that follows

(def most-reopened 1000000)                 ; elements, or 64 characters of their attributes
(def reopened '("a" "b" "big" "code" "em" "font" "i" "nobr" "s" "small" "strike" "strong" "tt" "u"))
(def fences '("applet" "caption" "html" "marquee" "math" "object" "select" "svg" "table" "td" "template" "th")) ; within them no end is seen of what began before
(def raw '("iframe" "noembed" "noframes" "noscript" "plaintext" "script" "style" "textarea" "title" "xmp")) ; what is in them only looks like tags
(defstruct tag (name attributes weight) final: #t)
(def (same? a b) (and (string=? (tag-name a) (tag-name b)) (equal? (tag-attributes a) (tag-attributes b))))
(def (without l t) (cond ((null? l) l) ((eq? (car l) t) (cdr l)) (else (cons (car l) (without (cdr l) t)))))
(def (named l name) (find (lambda (t) (string=? (tag-name t) name)) l))
(def (weight-of l) (foldl (lambda (t n) (+ n (tag-weight t))) 0 l))
;; of what is alike three at most are kept, of links the last one
(def (with-tag l t)
  (let* ((one? (member (tag-name t) '("a" "nobr"))) (alike (if one? (named l (tag-name t)) (let loop ((l l) (n 0)) (cond ((null? l) #f) ((same? (car l) t) (if (= n 2) (car l) (loop (cdr l) (+ n 1)))) (else (loop (cdr l) n)))))))
    (cons t (if alike (without l alike) l))))
(def (heavier l t) (let (old (and (member (tag-name t) '("a" "nobr")) (named l (tag-name t)))) (if (and old (> (tag-weight old) (tag-weight t))) l (with-tag l t))))
(def (check-html! (s : :string))
  (when (> (string-length s) 4000)
    (let (tokens (make-html-tokenizer s))
      ;; outer: open before the last table, cell …, for ever then; inner: since; ends?: whether an end tag is believed
      (let next ((outer []) (inner []) (weight 0) (sum 0) (ends? #t))
        (when (> sum most-reopened) (error "This HTML leaves too many elements open"))
        (let (kind (html-tokenizer-next! tokens))
          (cond
           ((eqv? kind html-token-eof) (void))
           ((eqv? kind html-token-start-tag)
            (let (name (html-token-tag-name tokens))
              (cond
               ((member name reopened)
                (let* ((attributes (html-token-attributes tokens)) (t (make-tag name attributes (+ 1 (quotient (foldl (lambda (a n) (+ n (string-length (car a)) (string-length (or (cdr a) "")))) 0 attributes) 64)))) (inner (with-tag inner t)) (weight (+ (weight-of outer) (weight-of inner))))
                  (next outer inner weight (+ sum weight) ends?)))
               ((member name fences) (let (outer (foldl (lambda (t l) (heavier l t)) outer inner)) (next outer [] (weight-of outer) (+ sum weight) ends?)))
               (else (next outer inner weight (+ sum weight) (and ends? (not (member name raw))))))))
           ((eqv? kind html-token-end-tag)
            (let (t (and ends? (named inner (html-token-tag-name tokens))))
              (if t (next outer (without inner t) (- weight (tag-weight t)) (+ sum weight) ends?) (next outer inner weight (+ sum weight) ends?))))
           (else (next outer inner weight (+ sum weight) ends?))))))))
