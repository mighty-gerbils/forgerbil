;;; lexer.ss: colours code as Forgejo does: Chroma's lexers (data/lexers, made by tools/lexers) are tables of states whose rules say what a
;;; piece of text is; here they are followed. What comes out has the classes of Forgejo's own style sheets.
(import "../text/lists" :std/string/misc "regex")
(export lexers-folder lexer-named lexer-for-file lexer-name code->tokens tokens->lines code->lines code->html code->html* time-for-one)

(def lexers-folder (let (at "data/lexers") (case-lambda (() at) ((new) (set! at new))))) ; no parameter: one that is set is so in its own thread only
(def time-for-one (make-parameter 2.0))     ; seconds for one text; what is left then stays without colours

;;; Which there are

(defstruct entry (name file priority aliases files more (lexer :? :t)) final: #t)
(def (read-data name) (call-with-input-file (path-expand (string-append name ".ss") (lexers-folder)) read))
(def entries #f) (def by-name (make-hash-table-string)) (def by-lower-name (make-hash-table-string)) (def by-alias (make-hash-table-string)) (def by-lower-alias (make-hash-table-string)) (def seen-files (make-hash-table-string))
(def (all-entries)
  (or entries
      (let (l (map (lambda (r) (with ([name file priority aliases files more] r) (make-entry name file (if (zero? priority) 1 priority) aliases files more #f))) (read-data "index")))
        (for-each (lambda (e) (let (put! (lambda (t k) (hash-put! t k e)))
                                (put! by-name (entry-name e)) (put! by-lower-name (string-downcase (entry-name e))) (for-each (lambda (a) (put! by-alias a) (put! by-lower-alias (string-downcase a))) (entry-aliases e)))) l)
        (set! entries l) l)))
(def odd-endings '("~" ".bak" ".old" ".orig" ".dpkg-dist" ".dpkg-old" ".ucf-dist" ".ucf-new" ".ucf-old" ".rpmnew" ".rpmorig" ".rpmsave" ".in"))
(def (glob? pattern s)                      ; filepath.Match: *, ?, […]
  (def m (string-length pattern)) (def n (string-length s))
  (let match ((i 0) (j 0))
    (if (= i m) (= j n)
      (let (c (string-ref pattern i))
        (case c
          ((#\*) (let try ((j j)) (or (match (+ i 1) j) (and (< j n) (try (+ j 1))))))
          ((#\?) (and (< j n) (match (+ i 1) (+ j 1))))
          ((#\[) (let (close (string-index pattern #\] (+ i 2)))
                   (and close (< j n)
                        (let* ((no? (memv (string-ref pattern (+ i 1)) '(#\^ #\!))) (c (string-ref s j))
                               (in? (let loop ((k (if no? (+ i 2) (+ i 1)))) (and (< k close) (if (and (< (+ k 2) close) (char=? (string-ref pattern (+ k 1)) #\-)) (or (char<=? (string-ref pattern k) c (string-ref pattern (+ k 2))) (loop (+ k 3))) (or (char=? (string-ref pattern k) c) (loop (+ k 1))))))))
                          (and (if no? (not in?) in?) (match (+ close 1) (+ j 1)))))))
          ((#\\) (and (< (+ i 1) m) (< j n) (char=? (string-ref pattern (+ i 1)) (string-ref s j)) (match (+ i 2) (+ j 1))))
          (else (and (< j n) (char=? c (string-ref s j)) (match (+ i 1) (+ j 1)))))))))
(def (base-name s) (let (cut (string-rindex s #\/)) (if cut (substring s (+ cut 1) (string-length s)) s)))
(def (matching name)
  (let* ((name (base-name name)) (kept (hash-get seen-files name)))
    (if kept (car kept)
      (let* ((names (cons name (filter-map (lambda (e) (and (string-suffix? e name) (substring name 0 (- (string-length name) (string-length e))))) odd-endings)))
             (fits? (lambda (g) (if (and (> (string-length g) 1) (char=? (string-ref g 0) #\*) (not (string-index g #\* 1)) (not (string-index g #\[)) (not (string-index g #\?)))
                                  (let (end (substring g 1 (string-length g))) (ormap (cut string-suffix? end <>) names))
                                  (ormap (cut glob? g <>) names))))
             (best (lambda (files) (foldl (lambda (e best) (if (and (ormap fits? (files e)) (or (not best) (> (entry-priority e) (entry-priority best)))) e best)) #f (all-entries))))
             (found (or (best entry-files) (best entry-more))))
        (when (> (hash-length seen-files) 5000) (hash-clear! seen-files))
        (hash-put! seen-files name [found]) found))))
(def (lexer-for-file name) (matching (string-downcase name)))
;; by name, another name, or as the ending of a file
(def (lexer-named name)
  (all-entries)
  (or (hash-get by-name name) (hash-get by-alias name) (hash-get by-lower-name (string-downcase name)) (hash-get by-lower-alias (string-downcase name))
      (let ((a (matching (string-append "filename." name))) (b (matching name))) (cond ((not a) b) ((not b) a) ((> (entry-priority b) (entry-priority a)) b) (else a)))))
(def (lexer-name e) (if e (entry-name e) "fallback"))

;;; One lexer: a procedure of a text, the state it begins in, and whether it is part of another's => tokens (class . text) …

(defstruct rule (pattern flags emitter changes (regex :? :t)) final: #t)
(def (rule-rx (r : rule)) (or r.regex (let (rx (regex r.pattern r.flags)) (set! r.regex rx) rx)))
(def (tokens-of (e : entry) text state nested?)
  (let (lexer (or e.lexer (let (l (prepared (read-data e.file))) (set! e.lexer l) l)))
    (lexer text state nested?)))
(def (prepared data)
  (case (car data)
    ((rules) (rules-lexer (cadr data) (caddr data) (cdddr data)))
    ((within) (let ((root (cadr data)) (inner (prepared (caddr data)))) (lambda (text state nested?) (woven root (inner text state nested?) state nested?))))
    ((renamed) (let ((names (make-hash-table)) (inner (prepared (caddr data))))
                 (for-each (lambda (w) (hash-put! names (cons (car w) (cadr w)) (caddr w))) (cadr data))
                 (lambda (text state nested?) (map (lambda (t) (let (to (hash-get names t)) (if to (cons to (cdr t)) t))) (inner text state nested?)))))
    (else (error "unknown kind of lexer" (car data)))))
;; what the inner lexer leaves to others ("x") is read by the outer one, as if the rest weren't there
(def (woven root tokens state nested?)
  (let* ((tokens (joined-up tokens)) (rest (string-concatenate (filter-map (lambda (t) (and (string=? (car t) "x") (cdr t))) tokens))) (e (lexer-named root)))
    (let loop ((l tokens) (outer (joined-up (tokens-of e rest state nested?))) (out []))
      (cond
       ((null? l) (append (reverse out) outer))
       ((not (string=? (caar l) "x")) (loop (cdr l) outer (cons (car l) out)))
       (else
        (let take ((n (string-length (cdar l))) (outer outer) (out out))
          (cond ((or (zero? n) (null? outer)) (loop (cdr l) outer out))
                ((<= (string-length (cdar outer)) n) (take (- n (string-length (cdar outer))) (cdr outer) (cons (car outer) out)))
                (else (let (s (cdar outer)) (loop (cdr l) (cons (cons (caar outer) (substring s n (string-length s))) (cdr outer)) (cons (cons (caar outer) (substring s 0 n)) out)))))))))))
(def (joined-up tokens)                     ; those of one kind that follow each other as one, empty ones left out
  (let loop ((l (filter (lambda (t) (not (string=? (cdr t) ""))) tokens)) (out []))
    (cond ((null? l) (reverse out))
          (else (let same ((rest (cdr l)) (parts [(cdar l)])) (if (and (pair? rest) (string=? (caar rest) (caar l))) (same (cdr rest) (cons (cdar rest) parts)) (loop rest (cons (cons (caar l) (if (null? (cdr parts)) (car parts) (string-concatenate (reverse parts)))) out))))))))
(def end-of-time (make-parameter #f))

(def (rules-lexer flags newline? data)
  (def states (make-hash-table-string))
  (def (rules-in name (above []))           ; with what they include
    (when (member name above) (error "a state includes itself" name))
    (or (hash-get states name)
        (let (l (append-map* (lambda (r)
                               (with ([pattern emitter . changes] r)
                                 (cond
                                  ((and (pair? changes) (eq? (caar changes) 'include)) (vector->list (rules-in (cadar changes) (cons name above))))
                                  ((and (pair? changes) (eq? (caar changes) 'combined))
                                   (let (name (string-append "__combined_" (string-join (cdar changes) "__")))
                                     (unless (hash-get states name) (hash-put! states name (vector)) (hash-put! states name (list->vector (append-map* (lambda (s) (vector->list (rules-in s))) (cdar changes)))))
                                     [(make-rule pattern flags emitter [['push name]] #f)]))
                                  (else [(make-rule pattern flags emitter changes #f)]))))
                             (cdr (or (assoc name data) (error "no such state" name)))))
          (let (v (list->vector l)) (hash-put! states name v) v))))
  (def (self text state nested?)
    (let* ((text (if nested? text (one-newline text))) (added? (and newline? (not nested?) (not (string-suffix? "\n" text)))) (text (if added? (string-append text "\n") text)) (n (string-length text)) (end (if added? (- n 1) n)))
      (let loop ((at 0) (stack [state]) (out []) (still 0) (count 0))
        (cond
         ((fx>= at end) (reverse out))
         ((null? stack) (reverse (cons (cons "err" (substring text at n)) out)))
         ((and (fx= 0 (fxand count 63)) (end-of-time) (> (time->seconds (current-time)) (end-of-time))) (reverse (cons (cons "" (substring text at end)) out)))
         (else
          (let ((rules (rules-in (car stack))) (ch (string-ref text at)))
            (let try ((k 0))
              (if (fx= k (vector-length rules))
                (if (and (char=? ch #\newline) (not (string=? (car stack) state)) ) (loop at [state] out (fx+ still 1) (fx+ count 1))
                  (loop (fx+ at 1) stack (cons (cons "err" (string ch)) out) 0 (fx+ count 1)))
                (let* ((r (vector-ref rules k)) (rx (rule-rx r)) (m (and (regex-may-start? rx ch) (regex-match rx text at))))
                  (if (not m) (try (fx+ k 1))
                    (let* ((to (vector-ref m 1)) (stack (changed stack (rule-changes r))) (still (if (fx= to at) (fx+ still 1) 0)))
                      (if (fx> still 200) (loop (fx+ at 1) stack (cons (cons "err" (string ch)) out) 0 (fx+ count 1))
                        (loop to stack (emit (rule-emitter r) text m out) still (fx+ count 1)))))))))))))) 
  (def (emit e text m out)
    (def (group g) (let (a (vector-ref m (fx* 2 g))) (if a (substring text a (vector-ref m (fx+ 1 (fx* 2 g)))) "")))
    (def groups (fx- (quotient (vector-length m) 2) 1))
    (def (one e s out)
      (cond ((not e) out) ((string? e) (cons (cons e s) out)) ((eq? e 'ignore) out)
            (else
             (case (car e)
               ((self) (append (reverse (self s (cadr e) #t)) out))
               ((using) (append (reverse (tokens-of (lexer-named (cadr e)) s "root" #t)) out))
               ((template) (append (reverse (map (lambda (t) (if (string=? (car t) "x") (cons (cadr e) (cdr t)) t)) (tokens-of (lexer-named "Go Text Template") s "root" #t))) out))
               (else (cons (cons "" s) out))))))
    (cond
     ((and (pair? e) (memq (car e) '(groups named)))
      (let* ((named? (eq? (car e) 'named)) (l (if named? (cdddr e) (cdr e))) (sub (and named? (not (string=? (group (cadr e)) "")) (lexer-named (group (cadr e))))))
        (if (not (fx= (length l) groups)) (cons (cons "err" (group 0)) out)
          (let loop ((l l) (g 1) (out out))
            (cond ((null? l) out)
                  ((and sub (fx= g (caddr e))) (loop (cdr l) (fx+ g 1) (append (reverse (tokens-of sub (group g) "root" #f)) out)))
                  (else (loop (cdr l) (fx+ g 1) (one (car l) (group g) out))))))))
     ((and (pair? e) (eq? (car e) 'code))   ; reStructuredText: which language, the first group of the code, what the groups before it are
      (let* ((sub (lexer-named (group (cadr e)))) (first (caddr e)) (code (string-concatenate (map group (iota (fx+ 1 (fx- groups first)) first)))))
        (let loop ((l (cdddr e)) (g 1) (out out))
          (cond ((pair? l) (loop (cdr l) (fx+ g 1) (cons (cons (car l) (group g)) out))) (sub (append (reverse (tokens-of sub code "root" #f)) out)) (else (cons (cons "s" code) out))))))
     (else (one e (group 0) out))))
  self)
(def (changed stack changes)
  (if (null? changes) stack
    (let* ((c (car changes)) (state (and (pair? stack) (car stack))))
      (changed
       (case (car c)
         ((pop) (let loop ((n (cadr c)) (s stack)) (if (or (zero? n) (null? s)) s (loop (- n 1) (cdr s)))))
         ((push) (if (null? (cdr c)) (if state (cons state stack) stack) (foldl (lambda (to s) (if (string=? to "#pop") (if (pair? s) (cdr s) s) (cons to s))) stack (cdr c))))
         (else stack))
       (cdr changes)))))
(def (append-map* f l) (append-all (map f l)))
(def (one-newline s)                        ; \r\n and \r as \n
  (if (not (string-index s #\return)) s
    (let (n (string-length s))
      (call-with-output-string (lambda (out) (let loop ((i 0)) (when (< i n) (let (c (string-ref s i)) (if (char=? c #\return) (unless (and (< (+ i 1) n) (char=? (string-ref s (+ i 1)) #\newline)) (write-char #\newline out)) (write-char c out))) (loop (+ i 1)))))))))

;;; As HTML

(def (escaped s out)
  (let (n (string-length s))
    (let loop ((i 0) (from 0))
      (if (fx= i n) (write-substring s from n out)
        (let (to (case (string-ref s i) ((#\&) "&amp;") ((#\<) "&lt;") ((#\>) "&gt;") ((#\") "&#34;") ((#\') "&#39;") (else #f)))
          (if to (begin (write-substring s from i out) (write-string to out) (loop (fx+ i 1) (fx+ i 1))) (loop (fx+ i 1) from)))))))
(def (put-token class s out)
  (if (string=? class "") (escaped s out) (begin (write-string "<span class=\"" out) (write-string class out) (write-string "\">" out) (escaped s out) (write-string "</span>" out))))
(def (all-tokens e text)
  (if (not e) [(cons "" (one-newline text))]
    (parameterize ((end-of-time (+ (time->seconds (current-time)) (time-for-one)))) (tokens-of e text "root" #f))))
;; => HTML of each line, with its newline; e: #f is plain text
(def (code->lines e text)
  (let (out (open-output-string))
    (let loop ((l (all-tokens e text)) (lines []) (begun? #f))
      (if (null? l) (reverse (if (memq begun? '(#f empty)) lines (cons (get-output-string out) lines)))
        (let* ((class (caar l)) (s (cdar l)) (n (string-length s)))
          (let cut ((from 0) (lines lines) (begun? begun?))
            (let (at (string-index s #\newline from))
              (cond
               (at (put-token class (substring s from (+ at 1)) out)
                   (let ((lines (cons (get-output-string out) lines)) (from (+ at 1)))
                     (if (= from n) (loop (cdr l) lines #f) (cut from lines #f))))
               (else (put-token class (if (= from 0) s (substring s from n)) out)
                     (loop (cdr l) lines (if (and (not begun?) (= from n)) 'empty #t)))))))))))
(def (code->html e text)                    ; as one, without a newline at its end
  (let (s (call-with-output-string (lambda (out) (for-each (lambda (t) (put-token (car t) (cdr t) out)) (all-tokens e text)))))
    (if (string-suffix? "\n" s) (substring s 0 (- (string-length s) 1)) s)))
;; the same as pieces (class . text); a line keeps its newline, and a last line of nothing isn't one
(def (code->tokens e text) (all-tokens e text))
(def (tokens->lines tokens)                 ; never copies what is left of a text: one piece can be a whole file
  (let loop ((l tokens) (line []) (lines []))
    (if (null? l) (reverse (if (andmap (lambda (t) (string=? (cdr t) "")) line) lines (cons (reverse line) lines)))
      (let* ((class (caar l)) (s (cdar l)) (n (string-length s)))
        (let cut ((from 0) (line line) (lines lines))
          (let (at (string-index s #\newline from))
            (cond
             (at (let ((lines (cons (reverse (cons (cons class (substring s from (+ at 1))) line)) lines)) (from (+ at 1)))
                   (if (= from n) (loop (cdr l) [] lines) (cut from [] lines))))
             ((= from 0) (loop (cdr l) (cons (car l) line) lines))
             (else (loop (cdr l) (cons (cons class (substring s from n)) line) lines)))))))))
(def (code->html* e text) (call-with-output-string (lambda (out) (for-each (lambda (t) (put-token (car t) (cdr t) out)) (all-tokens e text)))))
