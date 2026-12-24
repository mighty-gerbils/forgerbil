;;; expand.ss: what a repository made from a template puts in place of $REPO_NAME, ${REPO_OWNER_UPPER} … (services/repository/generate.go;
;;; the ways to write a name are github.com/huandu/xstrings's and golang.org/x/text/cases').
(import :std/string/misc :std/text/pregexp)
(export expand name-forms snake-case kebab-case camel-case pascal-case title-case file-name-safe)

(def (connector? c) (memv c '(#\- #\_ #\space #\tab #\newline #\return)))
(def (letter? c) (char-alphabetic? c))
(def (number? c) (char-numeric? c))
(def (punctuation? c) (and (char<? c #\delete) (memv c (string->list "!\"#%&'()*,./:;?@[\\]{}")) #t))

;; the next word of l, a list of characters: => (values kind word rest)
(def (next-word l)
  (def (run test l) (let loop ((l l) (out [])) (if (and (pair? l) (test (car l))) (loop (cdr l) (cons (car l) out)) (values (reverse out) l))))
  (def (all kind test) (let-values (((word rest) (run test l))) (values kind word rest)))
  (def (small? c) (and (letter? c) (not (char-upper-case? c))))
  (if (null? l) (values 'none [] [])
    (let (c (car l))
      (cond
       ((connector? c) (all 'connector connector?)) ((punctuation? c) (all 'punctuation (lambda (c) (or (punctuation? c) (memv c '(#\- #\_)))))) ; once begun, - and _ belong to it
       ((char-upper-case? c)
        (let-values (((big rest) (run char-upper-case? l)))
          (cond
           ((and (pair? (cdr big)) (pair? rest) (letter? (car rest))) (let (b (reverse big)) (values 'upper (reverse (cdr b)) (cons (car b) rest)))) ; HTTPStatus: HTTP, Status
           ((pair? (cdr big)) (values 'upper big rest))
           (else (let-values (((small rest) (run small? rest))) (values 'upper (append big small) rest))))))
       ((letter? c) (all 'letters small?)) ((number? c) (all 'number number?))
       (else (all 'other (lambda (c) (not (or (connector? c) (letter? c) (number? c) (punctuation? c))))))))))

(def (lowered s connector)
  (let (out [])
    (def (put kind word) (set! out (append (reverse (if (memq kind '(upper connector)) (map (lambda (c) (if (connector? c) connector (char-downcase c))) word) word)) out)))
    (def (join) (set! out (cons connector out)))
    (def (letters-and-numbers kind word rest) ; as many as follow each other
      (if (memq kind '(letters number)) (begin (put kind word) (let-values (((k w r) (next-word rest))) (letters-and-numbers k w r))) (values kind word rest)))
    (let-values (((kind word rest) (next-word (string->list s))))
      (let loop ((kind kind) (word word) (rest rest))
        (if (null? rest) (put kind word)
          (begin
            (unless (eq? kind 'connector) (put kind word))
            (let-values (((k w r) (next-word rest)))
              (case kind
                ((number)
                 (let-values (((k w r) (letters-and-numbers k w r))) (unless (memq k '(none punctuation connector)) (join)) (loop k w r)))
                ((connector) (put kind word) (loop k w r))
                ((punctuation) (loop k w r))
                (else
                 (cond
                  ((not (eq? k 'number)) (unless (memq k '(connector punctuation)) (join)) (loop k w r))
                  ((null? r) (loop k w r))
                  (else
                   (let-values (((k2 w2 r2) (next-word r)))
                     (if (not (eq? k2 'letters)) (begin (put 'number w) (unless (memq k2 '(connector punctuation)) (join)) (loop k2 w2 r2)) ; Bld4Floor: bld4_floor
                       (begin (join) (put 'number w) ; HTTP2xx: http_2xx
                              (let-values (((k w r) (letters-and-numbers k2 w2 r2))) (unless (memq k '(none punctuation connector)) (join)) (loop k w r))))))))))))))
    (list->string (reverse out))))
(def (snake-case s) (lowered s #\_))
(def (kebab-case s) (lowered s #\-))

(def (cameled s big?)
  (let loop ((l (string->list s)) (out []))
    (cond
     ((null? l) (list->string (reverse (if (null? out) out (cons (car out) out))))) ; the library says the last - twice
     ((connector? (car l)) (loop (cdr l) (cons (car l) out)))
     (else
      (let next ((l (cdr l)) (before ((if big? char-upcase char-downcase) (car l))) (upper? (char-upper-case? (car l))) (out out))
        (if (null? l) (list->string (reverse (cons (if (and upper? (not big?)) (char-downcase before) before) out)))
          (let (c (car l))
            (cond
             ((and (connector? c) (connector? before)) (next (cdr l) c upper? (cons before out)))
             ((connector? before) (next (cdr l) (char-upcase c) (char-upper-case? c) out))
             ((and upper? (char-upper-case? c)) (next (cdr l) (char-downcase c) #t (cons before out)))
             (else (next (cdr l) c #f (cons before out)))))))))))
(def (camel-case s) (cameled s #f))
(def (pascal-case s) (cameled s #t))

(def (title-case s)                         ; each word's first letter; a dot, colon or apostrophe between two letters, digits or _ parts no words
  (let loop ((l (string->list s)) (before #f) (inside? #f) (out []))
    (if (null? l) (list->string (reverse out))
      (let* ((c (car l)) (word? (or (letter? c) (number? c) (char=? c #\_))) (part? (lambda (c) (or (letter? c) (number? c) (char=? c #\_)))) (follows? (and before (part? before) (memv c '(#\. #\: #\')) (pair? (cdr l)) (part? (cadr l)))))
        (cond ((letter? c) (loop (cdr l) c #t (cons (if inside? (char-downcase c) (char-upcase c)) out)))
              (word? (loop (cdr l) c inside? (cons c out))) (else (loop (cdr l) c (and inside? follows?) (cons c out))))))))

;; a name's ways: (("REPO_NAME" . "x-Y") ("REPO_NAME_SNAKE" . "x_y") …)
(def (name-forms key s)
  (cons (cons key s)
        (map (lambda (p) (cons (string-append key "_" (car p)) ((cdr p) s)))
             (list (cons "SNAKE" snake-case) (cons "KEBAB" kebab-case) (cons "CAMEL" camel-case) (cons "PASCAL" pascal-case) (cons "LOWER" string-downcase) (cons "UPPER" string-upcase) (cons "TITLE" title-case)))))

;; what a system may not take in a file's name becomes _, and so does "..": a text filled in never leads to another folder
(def (file-name-safe s)
  (string-trim
   (if (pregexp-match "^(?i:con|prn|aux|nul|com[0-9]|lpt[0-9])$" s) "_"
     (let loop ((l (string->list s)) (out []))
       (cond ((null? l) (list->string (reverse out)))
             ((and (char=? (car l) #\.) (pair? (cdr l)) (char=? (cadr l) #\.)) (loop (cddr l) (cons #\_ out)))
             ((or (char<? (car l) #\space) (memv (car l) (string->list "<>:\"/\\|?*"))) (loop (cdr l) (cons #\_ out)))
             (else (loop (cdr l) (cons (car l) out))))))))

;; s with $NAME and ${NAME} filled in; a name that isn't one stays. words: ((name . text) …)
(def (expand s words)
  (def (name? c) (or (char<=? #\a c #\z) (char<=? #\A c #\Z) (char<=? #\0 c #\9) (char=? c #\_)))
  (let (n (string-length s))
    (def (name-end i) (let loop ((i i)) (if (and (< i n) (name? (string-ref s i))) (loop (+ i 1)) i)))
    (call-with-output-string
      (lambda (out)
        (let loop ((i 0) (start 0))
          (def (filled from to end)
            (let (p (and (< from to) (assoc (substring s from to) words)))
              (if (not p) (loop (if (< from to) end (+ i 1)) start) (begin (write-substring s start i out) (write-string (cdr p) out) (loop end end)))))
          (cond
           ((>= i n) (write-substring s start n out))
           ((not (char=? (string-ref s i) #\$)) (loop (+ i 1) start))
           ((and (< (+ i 1) n) (char=? (string-ref s (+ i 1)) #\{))
            (let (to (name-end (+ i 2))) (if (and (< to n) (char=? (string-ref s to) #\})) (filled (+ i 2) to (+ to 1)) (loop (+ i 1) start))))
           (else (let (to (name-end (+ i 1))) (filled (+ i 1) to to)))))))))
