;;; yaml-tree.ss: YAML as a tree that forgets nothing that matters: maps in their order, a scalar with its text and whether it was quoted. For workflows,
;;; which are read, changed in places, and written again for a runner. Read as go.yaml.in/yaml/v3 does; one document, no "? " keys.
;;; It comes from repositories: a tree is at most so deep and, with what its aliases stand for, so big; reading takes as long as the text is.
(import "../text/lists" :std/string/misc "../text/patterns")
(export #t)

(defstruct node (kind value plain? weight))  ; kind: scalar (value: its text), map (value: pairs of nodes), seq (value: nodes)
(defstruct yaml-error (words))
(def (bad words) (raise (make-yaml-error words)))
(def most-nodes 200000) (def most-deep 150)

(def (scalar text (plain? #f)) (make-node 'scalar text plain? (+ 1 (quotient (string-length text) 100)))) ; a long text weighs more: an alias may stand for it
(def null-node (scalar "null" #t))
(def (heavier l) (let (n (+ 1 (sum-of l))) (when (> n most-nodes) (bad "document contains excessive aliasing")) n))
(def (seq l) (make-node 'seq l #f (heavier (map node-weight l))))
(def (omap l) (make-node 'map l #f (heavier (map (lambda (p) (+ (node-weight (car p)) (node-weight (cdr p)))) l))))
(def (scalar? n) (and n (eq? (node-kind n) 'scalar))) (def (map? n) (and n (eq? (node-kind n) 'map))) (def (seq? n) (and n (eq? (node-kind n) 'seq)))
(def (null?* n) (or (not n) (and (scalar? n) (node-plain? n) (member (node-value n) '("" "~" "null" "Null" "NULL")) #t)))

;;; What a node says

(def (node-at n key)                        ; of a map, by its key's text: a node or #f
  (and (map? n) (let (p (find-pair (node-value n) key)) (and p (cdr p)))))
(def (find-pair l key) (let loop ((l l)) (cond ((not (pair? l)) #f) ((and (scalar? (caar l)) (string=? (node-value (caar l)) key)) (car l)) (else (loop (cdr l))))))
(def (node-with n key v)                    ; the same with that changed, added at the end, or without it (#f)
  (let* ((l (if (map? n) (node-value n) [])) (there (find-pair l key)))
    (omap (cond ((not v) (filter (lambda (p) (not (eq? p there))) l)) (there (map (lambda (p) (if (eq? p there) (cons (car p) v) p)) l)) (else (append l (list (cons (scalar key) v))))))))
(def (keys-of n) (if (map? n) (map (lambda (p) (if (scalar? (car p)) (node-value (car p)) "")) (node-value n)) []))
(def (node-text n) (if (scalar? n) (if (null?* n) "" (node-value n)) ""))
(def (node-string n) (and (scalar? n) (not (null?* n)) (string? (node->value n)) (node-value n))) ; only what is a string
(def (node-items n) (if (seq? n) (node-value n) []))

;; a scalar's value: null (#!void), a truth, a number or its text
(def (resolved s)
  (cond ((member s '("" "~" "null" "Null" "NULL")) (void)) ((member s '("true" "True" "TRUE")) #t) ((member s '("false" "False" "FALSE")) #f)
        ((member s '(".inf" ".Inf" ".INF" "+.inf" "+.Inf" "+.INF")) +inf.0) ((member s '("-.inf" "-.Inf" "-.INF")) -inf.0) ((member s '(".nan" ".NaN" ".NAN")) +nan.0)
        ((not (memv (string-ref s 0) '(#\0 #\1 #\2 #\3 #\4 #\5 #\6 #\7 #\8 #\9 #\+ #\- #\.))) s)
        (else
         (let (t (text-subst s "_" ""))
           (cond ((rx-find "^([-+]?)0[xX]([0-9a-fA-F]+)$" t) => (cut based 16 <>)) ((rx-find "^([-+]?)0[oO]?([0-7]+)$" t) => (cut based 8 <>)) ((rx-find "^([-+]?)0[bB]([01]+)$" t) => (cut based 2 <>))
                 ((rx-find "^[-+]?[1-9][0-9]*$|^[-+]?0$" t) (let (n (string->number (if (char=? (string-ref t 0) #\+) (substring t 1 (string-length t)) t))) (if (and (<= (- (expt 2 63)) n) (< n (expt 2 64))) n (exact->inexact n))))
                 ((rx-find "^[-+]?(\\.[0-9]+|[0-9]+(\\.[0-9]*)?)([eE][-+]?[0-9]+)?$" t)
                  (let (n (string->number (let* ((u (if (char=? (string-ref t 0) #\+) (substring t 1 (string-length t)) t)) (u (if (rx-find "^-?\\." u) (text-subst u "." "0.") u))) (text-subst u "E" "e")))) (if (and n (finite? (exact->inexact n))) (exact->inexact n) s)))
                 (else s))))))
(def (based base m) (let (n (string->number (caddr m) base)) (if (string=? (cadr m) "-") (- n) n)))

;; => Scheme's: a map as a hash with texts for keys, a list, a text, a number, #t, #f, #!void
(def (node->value n (texts? #f))            ; texts?: numbers stay as they are written: 1.10
  (case (node-kind n)
    ((scalar) (if (node-plain? n) (let (v (resolved (node-value n))) (if (and texts? (number? v)) (node-value n) v)) (node-value n)))
    ((seq) (map (cut node->value <> texts?) (node-value n)))
    (else (let (t (make-hash-table-string)) (for-each (lambda (p) (hash-put! t (if (scalar? (car p)) (node-value (car p)) (bad "invalid map key")) (node->value (cdr p) texts?))) (node-value n)) t))))
(def (value->node v)
  (cond ((void? v) null-node) ((string? v) (scalar v)) ((boolean? v) (scalar (if v "true" "false") #t)) ((number? v) (scalar (number-text v) #t)) ((symbol? v) (scalar (symbol->string v)))
        ((hash-table? v) (omap (map (lambda (k) (cons (scalar (key-text k)) (value->node (hash-ref v k)))) (list-sort (lambda (a b) (string<? (key-text a) (key-text b))) (hash-keys v)))))
        ((vector? v) (seq (map value->node (vector->list v)))) ((or (pair? v) (null? v)) (seq (map value->node v))) (else (bad "a value that can't be written"))))
(def (key-text k) (if (symbol? k) (symbol->string k) k))
(def (number-text n)                        ; as YAML and JSON want it
  (cond ((exact-integer? n) (number->string n)) ((nan? n) ".nan") ((infinite? n) (if (> n 0) ".inf" "-.inf"))
        ((and (integer? n) (< (abs n) 1e15)) (number->string (inexact->exact n)))
        (else (let* ((s (number->string n)) (s (cond ((string-prefix? "." s) (string-append "0" s)) ((string-prefix? "-." s) (string-append "-0" (substring s 1 (string-length s)))) (else s)))) (if (string-suffix? "." s) (string-append s "0") s)))))

;;; Written: as JSON is, on one line, which is YAML too; a plain scalar stays as it was, so that 1.20 doesn't become 1.2

(def (node->text n) (call-with-output-string (cut write-node n <>)))
(def (write-node n out)
  (case (node-kind n)
    ((scalar) (let (s (node-value n)) (cond ((not (node-plain? n)) (write-quoted s out)) ((null?* n) (display "null" out)) ((rx-find "^[A-Za-z0-9_.+-]+$" s) (display s out)) (else (write-quoted s out)))))
    ((seq) (display "[" out) (between (lambda (x) (write-node x out)) (node-value n) out) (display "]" out))
    (else (display "{" out) (between (lambda (p) (write-quoted (node-value (car p)) out) (display ": " out) (write-node (cdr p) out)) (node-value n) out) (display "}" out))))
(def (between write l out) (let loop ((l l) (first? #t)) (when (pair? l) (unless first? (display ", " out)) (write (car l)) (loop (cdr l) #f))))
(def (write-quoted s out)
  (display "\"" out)
  (string-for-each
   (lambda (c)
     (let (n (char->integer c))
       (cond ((char=? c #\") (display "\\\"" out)) ((char=? c #\\) (display "\\\\" out)) ((char=? c #\newline) (display "\\n" out)) ((char=? c #\tab) (display "\\t" out))
             ((or (< n 32) (<= 127 n 159) (memv n '(#x2028 #x2029 #xfeff))) (display "\\u" out) (display (let (h (number->string n 16)) (string-append (make-string (- 4 (string-length h)) #\0) h)) out))
             (else (write-char c out)))))
   s)
  (display "\"" out))

;;; Reading: a place in the text, and what begins there. A column tells how deep something is.

(def (parse-tree text)
  (def s (let (t (text-subst text "\r\n" "\n")) (if (and (positive? (string-length t)) (= (char->integer (string-ref t 0)) #xfeff)) (substring t 1 (string-length t)) t)))
  (def n (string-length s))
  (def i 0)                                 ; where we are
  (def anchors (make-hash-table-string))
  (def (c (at i)) (if (< at n) (string-ref s at) #\nul))
  (def (end? (at i)) (>= at n))
  (def (go! k) (set! i (+ i k)))
  (def (blank? ch) (or (char=? ch #\space) (char=? ch #\tab)))
  (def (gap? at) (or (>= at n) (memv (string-ref s at) '(#\space #\tab #\newline)))) ; what has to follow - ? and :
  ;; both are asked for all the time, so each goes on from where it was asked for last
  (def (newline-at? j) (char=? (string-ref s j) #\newline))
  (def asked 0) (def begins 0)              ; the line that has the place `asked` begins at `begins`
  (def (column (at i))
    (if (< at begins) (set! begins (let back ((j at)) (if (or (= j 0) (newline-at? (- j 1))) j (back (- j 1)))))
        (let on ((j (max asked begins))) (when (< j at) (when (newline-at? j) (set! begins (+ j 1))) (on (+ j 1)))))
    (set! asked at) (- at begins))
  (def counted 0) (def lines 1)             ; so many lines begin up to there
  (def (line-number)
    (let (to (min i n))
      (let on () (when (< counted to) (when (newline-at? counted) (set! lines (+ lines 1))) (set! counted (+ counted 1)) (on)))
      (let back () (when (> counted to) (set! counted (- counted 1)) (when (newline-at? counted) (set! lines (- lines 1))) (back)))
      lines))
  (def (fail words) (bad (string-append "yaml: line " (number->string (line-number)) ": " words)))
  ;; go-yaml counts the lines from 0 where lists and mappings go wrong, and names the one these began in; 0 it doesn't say
  (def (fail-in began words) (let (line (if (> began 1) began (line-number))) (bad (string-append "yaml: " (if (> line 1) (string-append "line " (number->string (- line 1)) ": ") "") words))))
  (def (mark? at) (and (= (column at) 0) (< (+ at 2) n) (member (substring s at (+ at 3)) '("---" "...")) (gap? (+ at 3))))
  (def (skip-blanks!) (when (and (< i n) (blank? (c))) (go! 1) (skip-blanks!)))
  (def (skip-comment!) (when (and (char=? (c) #\#) (or (= i 0) (gap? (- i 1)))) (let loop () (unless (or (end?) (char=? (c) #\newline)) (go! 1) (loop)))))
  ;; to the next thing there is, on this line or another; a tab before it on a line of its own can't say how deep it is
  (def (skip!)
    (let loop ((tab? #f))
      (cond ((end?) (void)) ((char=? (c) #\space) (go! 1) (loop tab?)) ((char=? (c) #\tab) (go! 1) (loop (or tab? (= (column (- i 1)) 0)))) ((char=? (c) #\newline) (go! 1) (loop #f))
            ((and (char=? (c) #\#) (or (= i 0) (gap? (- i 1)))) (skip-comment!) (loop #f)) (tab? (fail "found character that cannot start any token")) (else (void)))))
  (def (at-line-end?) (skip-blanks!) (skip-comment!) (or (end?) (char=? (c) #\newline)))
  (def (dash? (at i)) (and (char=? (c at) #\-) (gap? (+ at 1))))

  ;; & and ! before a node => its anchor or #f, its tag or #f
  (def (properties!)
    (let loop ((anchor #f) (tag #f))
      (skip-blanks!)
      (cond ((and (char=? (c) #\&) (not anchor)) (go! 1) (loop (word!) tag)) ((and (char=? (c) #\!) (not tag)) (loop anchor (word!))) (else (values anchor tag)))))
  (def (word!) (let (from i) (let loop () (unless (or (gap? i) (memv (c) '(#\, #\[ #\] #\{ #\}))) (go! 1) (loop))) (substring s from i)))
  (def (kept anchor tag node)
    (let (node (cond ((and tag (scalar? node) (member tag '("!!str" "!"))) (scalar (if (and (node-plain? node) (null?* node) (not (string=? (node-value node) "null"))) "" (node-value node)))) (else node)))
      (when anchor (hash-put! anchors anchor node)) node))
  (def (alias!) (go! 1) (let (name (word!)) (or (hash-get anchors name) (fail (string-append "unknown anchor '" name "' referenced")))))

  ;; anything in a block: deep: the column of what it is in; seq-too?: may a list begin in that very column
  (def (block! deep level seq-too?)
    (when (> level most-deep) (fail "exceeded max depth"))
    (skip!)
    (let (at (column))
      (cond
       ((or (end?) (mark? i)) null-node)
       ((and (= at deep) seq-too? (dash?)) (sequence! at level))
       ((<= at deep) null-node)
       (else
        (let*-values (((from) (values i)) ((anchor tag) (properties!)))
          (cond
           ((and (or anchor tag) (at-line-end?)) (kept anchor tag (block! deep level seq-too?)))
           ((dash?) (when (or anchor tag) (fail "block sequence entries are not allowed in this context")) (sequence! at level))
           ((key-here?) (if (or anchor tag) (begin (set! i from) (mapping! at level)) (mapping! at level)))
           (else (kept anchor tag (inline! deep level)))))))))
  ;; one that begins here and isn't a map's key: words, a text, a flow
  (def (inline! deep level)
    (case (c)
      ((#\*) (alias!)) ((#\|) (literal! deep #f)) ((#\>) (literal! deep #t))
      ((#\" #\' #\[ #\{) (let (v (flow! level deep)) (unless (at-line-end?) (fail (if (char=? (c) #\:) "mapping values are not allowed in this context" "did not find expected <document start>"))) v))
      ((#\? #\-) (if (gap? (+ i 1)) (fail "block sequence entries are not allowed in this context") (plain! deep #f)))
      ((#\@ #\` #\%) (fail "found character that cannot start any token")) (else (plain! deep #f))))
  ;; is it a key: something on one line with a : behind it
  (def (key-here?)
    (let (from i)
      (def (ends-key? at) (let loop ((at at)) (cond ((and (< at n) (blank? (c at))) (loop (+ at 1))) (else (and (char=? (c at) #\:) (gap? (+ at 1)))))))
      (cond
       ((memv (c) '(#\" #\')) (let (to (quoted-end i)) (and to (ends-key? to))))
       ((memv (c) '(#\[ #\{)) #f)
       ((memv (c) '(#\& #\!)) (let (at (let loop ((at i)) (if (gap? at) at (loop (+ at 1))))) (let loop ((at at)) (if (and (< at n) (blank? (c at))) (loop (+ at 1)) (begin (set! i at) (let (k? (and (not (end?)) (not (char=? (c) #\newline)) (key-here?))) (set! i from) k?))))))
       (else
        (let loop ((at i))
          (cond ((or (>= at n) (char=? (c at) #\newline)) #f) ((and (char=? (c at) #\:) (gap? (+ at 1))) #t) ((and (char=? (c at) #\#) (> at i) (blank? (c (- at 1)))) #f) (else (loop (+ at 1)))))))))
  (def (quoted-end at)                      ; behind a text in quotes that ends on this line, or #f
    (let (q (c at))
      (let loop ((j (+ at 1)))
        (cond ((or (>= j n) (char=? (c j) #\newline)) #f) ((and (char=? q #\") (char=? (c j) #\\)) (loop (+ j 2)))
              ((char=? (c j) q) (if (and (char=? q #\') (char=? (c (+ j 1)) #\')) (loop (+ j 2)) (+ j 1))) (else (loop (+ j 1)))))))
  (def (key!)
    (let-values (((anchor tag) (properties!)))
      (let (k (kept anchor tag
                    (case (c)
                      ((#\") (scalar (double!))) ((#\') (scalar (single!))) ((#\*) (alias!))
                      (else (let (from i) (let loop () (unless (and (char=? (c) #\:) (gap? (+ i 1))) (go! 1) (loop))) (scalar (string-trim (substring s from i)) #t))))))
        (skip-blanks!) (unless (char=? (c) #\:) (fail "could not find expected ':'")) (go! 1) k)))
  (def (mapping! at level)
    (let loop ((out []))
      (skip!)
      (if (and (not (end?)) (= (column) at) (not (mark? i)) (not (dash?)))
        (begin
          (unless (key-here?) (fail (if (and (char=? (c) #\?) (gap? (+ i 1))) "explicit keys are not read" "could not find expected ':'")))
          (let* ((k (key!)) (v (value! at level))) (loop (cons (cons k v) out))))
        (begin
          (when (and (not (end?)) (> (column) at) (not (mark? i))) (fail "did not find expected key"))
          (when (and (not (end?)) (= (column) at) (dash?)) (fail "did not find expected key"))
          (as-map (reverse out))))))
  (def (as-map l)                           ; no key twice; what << brings comes behind what is there
    (let ((seen (make-hash-table)) (merged (filter (lambda (p) (merge? (car p))) l)))
      (for-each (lambda (p) (let (k (if (scalar? (car p)) (node-value (car p)) (fail "invalid map key"))) (when (and (hash-key? seen k) (not (merge? (car p)))) (fail (string-append "mapping key \"" k "\" already defined"))) (hash-put! seen k #t))) l)
      (if (null? merged) (omap l)
        (let ((own (filter (lambda (p) (not (merge? (car p)))) l)) (more []))
          (def (take! m)
            (cond ((map? m) (for-each (lambda (p) (unless (or (hash-key? seen (node-text (car p)))) (hash-put! seen (node-text (car p)) #t) (set! more (cons p more)))) (node-value m)))
                  ((seq? m) (for-each (lambda (x) (if (map? x) (take! x) (fail "map merge requires map or sequence of maps as the value"))) (node-value m)))
                  (else (fail "map merge requires map or sequence of maps as the value"))))
          (for-each (lambda (p) (take! (cdr p))) merged) (omap (append own (reverse more)))))))
  (def (merge? k) (and (scalar? k) (node-plain? k) (string=? (node-value k) "<<")))
  (def (value! at level)                    ; behind a key's :
    (if (at-line-end?) (block! at (+ level 1) #t)
      (let-values (((anchor tag) (properties!)))
        (if (at-line-end?) (kept anchor tag (block! at (+ level 1) #t))
          (begin (when (dash?) (fail "block sequence entries are not allowed in this context")) (kept anchor tag (inline! at (+ level 1))))))))
  (def (sequence! at level)
    (let loop ((out []))
      (skip!)
      (if (and (not (end?)) (= (column) at) (dash?) (not (mark? i)))
        (begin (go! 1) (loop (cons (block! at (+ level 1) #f) out)))
        (begin (when (and (not (end?)) (> (column) at) (not (mark? i))) (fail "did not find expected '-' indicator")) (seq (reverse out))))))

  ;; words without quotes, over several lines when the next ones are deeper
  (def (plain! deep flow?)
    (def (stops? at)
      (let (ch (c at))
        (or (>= at n) (char=? ch #\newline) (and (char=? ch #\#) (> at 0) (blank? (c (- at 1))))
            (and (char=? ch #\:) (or (gap? (+ at 1)) (and flow? (memv (c (+ at 1)) '(#\, #\[ #\] #\{ #\})))))
            (and flow? (memv ch '(#\, #\? #\[ #\] #\{ #\})) #t)))) ; a ? too, as go-yaml has it
    (def (line!) (let (from i) (let loop () (unless (stops? i) (go! 1) (loop))) (trim-end (substring s from i))))
    (let loop ((out (list (line!))) (first? #t)) ; the last line first
      (let (here i)
        (def (finish) (set! i here) (scalar (string-concatenate (reverse out)) #t))
        (cond
         ((and (not first?) (not flow?) (char=? (c) #\:)) (fail "mapping values are not allowed in this context"))
         ((and first? (not flow?) (char=? (c) #\:) (gap? (+ i 1))) (fail "mapping values are not allowed in this context"))
         ((not (char=? (c) #\newline)) (finish)) ((end?) (finish))
         (else
          (let gap ((breaks 0))
            (let blanks () (when (and (not (end?)) (blank? (c))) (go! 1) (blanks)))
            (cond ((end?) (finish)) ((char=? (c) #\newline) (go! 1) (gap (+ breaks 1)))
                  ((or (char=? (c) #\#) (mark? i) (and (not flow?) (<= (column) deep)) (stops? i)) (finish))
                  (else (loop (cons* (line!) (if (= breaks 1) " " (make-string (- breaks 1) #\newline)) out) #f)))))))))
  (def (trim-end t) (let loop ((k (string-length t))) (cond ((and (> k 0) (blank? (string-ref t (- k 1)))) (loop (- k 1))) ((= k (string-length t)) t) (else (substring t 0 k)))))
  (def (trimmed out) (if (null? out) [] (let (t (trim-end (car out))) (if (string=? t "") (trimmed (cdr out)) (cons t (cdr out)))))) ; the same for pieces, the last one first

  ;; a line's end within quotes: one is a space, more are one less
  (def (folded! out)                        ; at the newline; out: what is there already => with the end folded
    (let loop ((breaks 0))
      (let blanks () (when (and (not (end?)) (blank? (c))) (go! 1) (blanks)))
      (cond ((end?) (fail "found unexpected end of stream")) ((char=? (c) #\newline) (go! 1) (loop (+ breaks 1))) ((mark? i) (fail "found unexpected document indicator"))
            (else (cons (if (= breaks 1) " " (make-string (- breaks 1) #\newline)) (trimmed out))))))
  (def (single!)
    (go! 1)
    (let loop ((from i) (out []))
      (cond ((end?) (fail "found unexpected end of stream"))
            ((char=? (c) #\') (if (char=? (c (+ i 1)) #\') (let (t (substring s from (+ i 1))) (go! 2) (loop i (cons t out))) (let (t (substring s from i)) (go! 1) (string-concatenate (reverse (cons t out))))))
            ((char=? (c) #\newline) (let (out (folded! (cons (substring s from i) out))) (loop i out)))
            (else (go! 1) (loop from out)))))
  (def (double!)
    (go! 1)
    (let loop ((from i) (out []))
      (cond ((end?) (fail "found unexpected end of stream")) ((char=? (c) #\") (let (t (substring s from i)) (go! 1) (string-concatenate (reverse (cons t out)))))
            ((char=? (c) #\newline) (let (out (folded! (cons (substring s from i) out))) (loop i out)))
            ((char=? (c) #\\)
             (let ((before (substring s from i)) (e (c (+ i 1))))
               (def (hex! k) (let* ((to (+ i 2 k)) (h (and (<= to n) (substring s (+ i 2) to))) (v (and h (rx-find "^[0-9a-fA-F]+$" h) (string->number h 16)))) (unless (and v (< v #x110000) (not (<= #xD800 v #xDFFF))) (fail "found invalid Unicode character escape code")) (go! (+ 2 k)) (string (integer->char v))))
               (cond
                ((char=? e #\newline) (go! 2) (let skip () (cond ((and (not (end?)) (blank? (c))) (go! 1) (skip)))) (loop i (cons before out)))
                ((assv e '((#\0 . 0) (#\a . 7) (#\b . 8) (#\t . 9) (#\tab . 9) (#\n . 10) (#\v . 11) (#\f . 12) (#\r . 13) (#\e . 27) (#\space . 32) (#\" . 34) (#\/ . 47) (#\\ . 92) (#\N . #x85) (#\_ . #xa0) (#\L . #x2028) (#\P . #x2029)))
                 => (lambda (p) (go! 2) (loop i (cons* (string (integer->char (cdr p))) before out))))
                ((char=? e #\x) (let (t (hex! 2)) (loop i (cons* t before out)))) ((char=? e #\u) (let (t (hex! 4)) (loop i (cons* t before out)))) ((char=? e #\U) (let (t (hex! 8)) (loop i (cons* t before out))))
                (else (fail "found unknown escape character")))))
            (else (go! 1) (loop from out)))))

  ;; | and >: lines as they are, or folded; deep: the column of what they are in
  (def (literal! deep fold?)
    (go! 1)
    (let*-values (((chomp given) (let loop ((chomp 'clip) (given #f) (k 0))
                                   (let (ch (c)) (cond ((and (< k 2) (eq? chomp 'clip) (memv ch '(#\+ #\-))) (go! 1) (loop (if (char=? ch #\+) 'keep 'strip) given (+ k 1))) ((and (< k 2) (not given) (char<=? #\1 ch #\9)) (go! 1) (loop chomp (- (char->integer ch) 48) (+ k 1))) (else (values chomp given)))))))
      (unless (at-line-end?) (fail "did not find expected comment or line break")) (unless (end?) (go! 1))
      (let ((indent (and given (+ (max deep 0) given))) (breaks 0))
        ;; past empty lines, to the first character of the next; the first that has something says how deep all are
        (def (eat!)
          (let loop ((most 0))
            (let spaces () (when (and (char=? (c) #\space) (or (not indent) (< (column) indent))) (go! 1) (spaces)))
            (cond ((char=? (c) #\newline) (let (most (max most (column))) (set! breaks (+ breaks 1)) (go! 1) (loop most)))
                  ((not indent) (set! indent (max (if (end?) most (column)) most (+ deep 1) 1)) (when (< (column) indent) (void))))))
        (eat!)
        (let loop ((out []) (lead #f) (lead-blank? #f))   ; lead: a line's end that isn't written yet
          (if (and (not (end?)) (= (column) indent) (not (mark? i)))
            (let* ((blank-now? (blank? (c))) (gap (cond ((and fold? lead (not lead-blank?) (not blank-now?)) (if (= breaks 0) " " "")) (lead "\n") (else ""))) (more (make-string breaks #\newline)) (from i))
              (set! breaks 0) (let line () (unless (or (end?) (char=? (c) #\newline)) (go! 1) (line)))
              (let ((t (substring s from i)) (ended? (not (end?)))) (when ended? (go! 1)) (eat!) (loop (cons* t more gap out) ended? blank-now?)))
            (scalar (string-concatenate (append (reverse out) (if (and lead (not (eq? chomp 'strip))) ["\n"] []) (if (eq? chomp 'keep) [(make-string breaks #\newline)] [])))))))))

  ;; [a, b] and {a: b}, and what is in them
  (def (flow! level deep)
    (when (> level most-deep) (fail "exceeded max depth"))
    (skip!)
    (let-values (((anchor tag) (properties!)))
      (skip!)
      (kept anchor tag
            (case (c)
              ((#\") (scalar (double!))) ((#\') (scalar (single!))) ((#\*) (alias!)) ((#\[) (go! 1) (flow-seq! level deep)) ((#\{) (go! 1) (flow-map! level deep))
              ((#\, #\] #\}) (scalar "" #t))
              (else (when (end?) (fail-in 0 "did not find expected node content")) (if (and (char=? (c) #\:) (gap? (+ i 1))) (scalar "" #t) (plain! deep #t)))))))
  (def (colon?) (skip!) (and (char=? (c) #\:) (begin (go! 1) #t)))
  (def (next! closing began) (skip!) (cond ((char=? (c) #\,) (go! 1) #t) ((char=? (c) closing) #f) (else (fail-in began (string-append "did not find expected ',' or '" (string closing) "'")))))
  (def (flow-seq! level deep (began (line-number)))
    (let loop ((out []))
      (skip!)
      (when (char=? (c) #\,) (fail-in 0 "did not find expected node content"))
      (if (char=? (c) #\]) (begin (go! 1) (seq (reverse out)))
        (let* ((x (flow! (+ level 1) deep)) (x (if (colon?) (omap (list (cons x (flow! (+ level 1) deep)))) x))) (next! #\] began) (loop (cons x out))))))
  (def (flow-map! level deep (began (line-number)))
    (let loop ((out []))
      (skip!)
      (when (char=? (c) #\,) (fail-in 0 "did not find expected node content"))
      (if (char=? (c) #\}) (begin (go! 1) (as-map (reverse out)))
        (let* ((k (flow! (+ level 1) deep)) (v (if (colon?) (flow! (+ level 1) deep) null-node))) (next! #\} began) (loop (cons (cons k v) out))))))

  ;; the first document
  (def (finish-document root) (skip!) (unless (or (end?) (mark? i)) (fail "did not find expected <document start>")) root)
  (let directives () (skip!) (when (and (char=? (c) #\%) (= (column) 0)) (let loop () (unless (or (end?) (char=? (c) #\newline)) (go! 1) (loop))) (directives)))
  (if (and (mark? i) (char=? (c) #\-))
    (begin (go! 3) (let*-values (((anchor tag) (properties!)) ((root) (if (at-line-end?) (block! -1 0 #f) (inline! -1 0)))) (finish-document (kept anchor tag root))))
    (finish-document (block! -1 0 #f))))
