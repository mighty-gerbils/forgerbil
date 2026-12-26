;;; csv.ss: files of comma separated values as tables, and what changed in one, cell by cell
;;; (Forgejo's modules/csv, modules/markup/csv and services/gitdiff/csv.go).
(import (only-in "../text/patterns" text-subst) :std/string/misc "../template/value" "settings" "locale" "helpers" "git" "diff")
(export csv-name? csv-table csv-changes read-all-csv delimiter-of)

(def (csv-name? name) (or (string-suffix? ".csv" (string-downcase name)) (string-suffix? ".tsv" (string-downcase name))))
(def (limit name default) (or (string->number (setting (string-append "ui.csv." name) "")) default))
(def (max-size) (limit "MAX_FILE_SIZE" 524288))
(def (max-rows) (limit "MAX_ROWS" 2500))

;;; Reading, as Go's encoding/csv does: also what it calls wrong, and that it goes on after that

;; at: where the next line begins; width: how many fields the first record had, #f before it
(defstruct reader (text comma trim? at line width) final: #t)
(defstruct wrong (kind line column) final: #t) ; kind: count, bare or quote

(def (unix-lines s)
  (let (s (if (string-index s #\return) (text-subst s "\r\n" "\n") s))
    (if (string-suffix? "\r" s) (substring s 0 (- (string-length s) 1)) s)))
(def (space? c) (or (memv c '(#\space #\tab #\newline #\return #\x0b #\page #\x85 #\xa0)) #f))

;; => a list of texts, a wrong, or #f at the end
(def (next-record! (r : reader))
  (using ((s (reader-text r) : :string))
    (let* ((n (string-length s)) (comma (reader-comma r)))
      (def (line-end i) (let loop ((i i)) (cond ((fx>= i n) n) ((char=? (string-ref s i) #\newline) (fx+ i 1)) (else (loop (fx+ i 1))))))
      (def (column start i) (+ 1 (u8vector-length (string->utf8 (substring s start i)))))
      (def (done fields end)
        (set! (reader-at r) end)
        (let ((fields (reverse fields)) (width (reader-width r)))
          (unless width (set! (reader-width r) (length fields)))
          fields))
      (def (fail kind line column end fields)
        (set! (reader-at r) end)
        (unless (reader-width r) (set! (reader-width r) (length fields)))
        (make-wrong kind line column))
      ;; a field from i on; the line it is in begins at start and ends before end
      (def (field i start end fields)
        (let* ((last (if (and (fx< start end) (char=? (string-ref s (fx- end 1)) #\newline)) (fx- end 1) end))
               (i (if (reader-trim? r) (let loop ((i i)) (if (and (fx< i last) (space? (string-ref s i))) (loop (fx+ i 1)) i)) i)))
          (if (and (fx< i last) (char=? (string-ref s i) #\"))
            (quoted (fx+ i 1) (fx+ i 1) start end [] fields)
            (let loop ((j i) (bare #f))
              (cond
               ((or (fx>= j last) (char=? (string-ref s j) comma))
                (cond (bare (fail 'bare (reader-line r) (column start bare) end fields))
                      ((fx>= j last) (done (cons (substring s i j) fields) end))
                      (else (field (fx+ j 1) start end (cons (substring s i j) fields)))))
               (else (loop (fx+ j 1) (or bare (and (char=? (string-ref s j) #\") j)))))))))
      ;; inside of quotes; from: what isn't in parts yet
      (def (quoted i from start end parts fields)
        (cond
         ((fx< i end)
          (if (not (char=? (string-ref s i) #\")) (quoted (fx+ i 1) from start end parts fields)
            (let* ((parts (cons (substring s from i) parts)) (next (fx+ i 1)) (c (and (fx< next end) (string-ref s next))) (whole (lambda () (cons (string-concatenate (reverse parts)) fields))))
              (cond ((not c) (done (whole) end))
                    ((char=? c #\") (quoted (fx+ next 1) next start end parts fields))
                    ((char=? c comma) (field (fx+ next 1) start end (whole)))
                    ((char=? c #\newline) (done (whole) end))
                    (else (fail 'quote (reader-line r) (column start i) end fields))))))
         ((fx< end n) (set! (reader-line r) (+ 1 (reader-line r))) (quoted end from end (line-end end) parts fields))
         (else (fail 'quote (reader-line r) (column start end) end fields))))
      (let loop ((at (reader-at r)))
        (cond
         ((fx>= at n) (set! (reader-at r) at) #f)
         (else
          (set! (reader-line r) (+ 1 (reader-line r)))
          (if (char=? (string-ref s at) #\newline) (loop (fx+ at 1))
            (let* ((line (reader-line r)) (width (reader-width r)) (record (field at at (line-end at) [])))
              (if (and width (pair? record) (not (= width (length record)))) (make-wrong 'count line 1) record)))))))))
(def (read-csv text comma trim?) (make-reader (unix-lines text) comma trim? 0 0 #f))
(def (read-all-csv text comma trim?)        ; => every record, or the first wrong
  (let (r (read-csv text comma trim?)) (let loop ((out [])) (let (x (next-record! r)) (cond ((not x) (reverse out)) ((wrong? x) x) (else (loop (cons x out))))))))

;;; Which character is between the fields

(def (delimiter? c) (memv c '(#\, #\@ #\tab #\; #\|)))
(def (from-quotes s)                        ; the one before or after the first text in quotes
  (let* ((n (string-length s)) (first (string-index s #\")) (closing (lambda (i) (string-index s #\" (+ i 1)))) (end (and first (closing first))))
    (and end
         (let* ((before (let loop ((i (- first 1))) (cond ((< i 0) #f) ((char=? (string-ref s i) #\space) (loop (- i 1))) (else (string-ref s i)))))
                (end (let loop ((end end)) (let (next (and (< (+ end 1) n) (char=? (string-ref s (+ end 1)) #\") (closing (+ end 1)))) (if next (loop next) end)))) (after (and (< (+ end 1) n) (string-ref s (+ end 1)))))
           (cond ((and before (delimiter? before)) before) ((and after (delimiter? after)) after) (else #f))))))
(def (without-quoted s)
  (let loop ((at 0) (parts []))
    (let* ((open (string-index s #\" at)) (close (and open (string-index s #\" (+ open 1)))))
      (if close (loop (+ close 1) (cons (substring s at open) parts)) (string-concatenate (reverse (cons (substring s at (string-length s)) parts)))))))
(def (guessed bytes)
  (let* ((cut? (>= (u8vector-length bytes) 10000)) (s (text-of (if cut? (whole-characters bytes 10000) bytes))))
    (or (from-quotes s)
        (let* ((lines (string-split (without-quoted s) #\newline)) (many? (> (length lines) 10)) (lines (cond (many? (take lines 10)) ((and cut? (> (length lines) 1)) (take lines (- (length lines) 1))) (else lines))) (sample (string-join lines "\n")))
          (let loop ((left '(#\, #\tab #\; #\| #\@)) (best #\,) (columns 0))
            (if (null? left) best
              (let* ((rows (read-all-csv sample (car left) #f)) (width (if (pair? rows) (length (car rows)) 0)))
                (if (> width columns) (loop (cdr left) (car left) width) (loop (cdr left) best columns)))))))))
(def (take l n) (if (or (zero? n) (null? l)) [] (cons (car l) (take (cdr l) (- n 1)))))
(def (whole-characters bytes n)             ; not more than n bytes of them, no character cut in two
  (let loop ((n (min n (u8vector-length bytes)))) (if (and (< 0 n (u8vector-length bytes)) (= 128 (bitwise-and 192 (u8vector-ref bytes n)))) (loop (- n 1)) (subu8vector bytes 0 n))))
(def (delimiter-of name bytes) (if (string-suffix? ".tsv" (string-downcase name)) #\tab (guessed bytes)))
(def (reader-of name bytes) (let (c (delimiter-of name bytes)) (read-csv (text-of bytes) c (not (char=? c #\tab)))))

;;; A file as a table

;; => HTML, all of the file's own text escaped; raw: the address of the file itself
(def (csv-table name bytes raw)
  (let* ((most (max-size)) (rows (max-rows)) (large? (and (not (zero? most)) (>= (u8vector-length bytes) most))) (r (reader-of name (if large? (whole-characters bytes most) bytes))))
    (call-with-output-string
     (lambda (out)
       (def (cell element class s) (display "<" out) (display element out) (display class out) (display ">" out) (display (html-text s) out) (display "</" out) (display element out) (display ">" out))
       (display "<table class=\"data-table\">" out)
       (let loop ((row 0))
         (let (fields (and (or (zero? rows) (< row rows)) (next-record! r)))
           (cond
            ((wrong? fields) (loop row))
            (fields
             (let (element (if (zero? row) "th" "td"))
               (display "<tr>" out) (cell element " class=\"line-num\"" (number->string (+ row 1)))
               (for-each (cut cell element "" <>) fields)
               (display "</tr>" out))
             (loop (+ row 1)))
            (else
             (display "</table>" out)
             (when (or large? (and (not (zero? rows)) (>= row rows)))
               (display "<table class=\"data-table\"><tr><td>" out) (display (html-text (tr-text "repo.file_too_large")) out)
               (display " <a href=\"" out) (display (html-text raw) out) (display "\" rel=\"nofollow\">" out) (display (html-text (tr-text "repo.file_view_raw")) out) (display "</a></td></tr></table>" out))))))))))

;;; What changed: columns are matched by their names, then by what is in the first ten rows

(defstruct rows (reader list count) final: #t) ; list: what was read, the last first
(def (failed w) (raise (tr-text (if (eq? (wrong-kind w) 'count) "repo.error.csv.invalid_field_count" "repo.error.csv.unexpected") (wrong-line w) (wrong-column w))))
(def (rows-of r) (let (o (make-rows r (make-vector 16 #f) 0)) (row-at o 9) o))
(def (row-at o n)                           ; => its cells as a vector, or #f after the end
  (let loop ()
    (cond
     ((< n (rows-count o)) (vector-ref (rows-list o) n))
     ((not (rows-reader o)) #f)
     (else
      (let (x (next-record! (rows-reader o)))
        (cond ((not x) (set! (rows-reader o) #f)) ((wrong? x) (failed x))
              (else
               (let ((l (rows-list o)) (k (rows-count o)))
                 (when (= k (vector-length l)) (let (new (make-vector (* 2 k) #f)) (subvector-move! l 0 k new 0) (set! (rows-list o) new)))
                 (vector-set! (rows-list o) k (list->vector x)) (set! (rows-count o) (+ k 1)))))
        (loop))))))
(def (cell-of row i) (and row (< i (vector-length row)) (vector-ref row i)))

(def (mapping a b)                          ; => (values where each column of a is in b, of b in a), -1: nowhere
  (let* ((first-a (or (row-at a 0) (vector))) (first-b (or (row-at b 0) (vector))) (a->b (make-vector (vector-length first-a) -1)) (b->a (make-vector (vector-length first-b) -1)))
    (def (join! i j) (vector-set! a->b i j) (vector-set! b->a j i))
    (def (pairs! same?)
      (let next ((i 0))
        (when (< i (vector-length a->b))
          (when (= -1 (vector-ref a->b i))
            (let try ((j 0)) (when (< j (vector-length b->a)) (if (and (= -1 (vector-ref b->a j)) (same? i j)) (join! i j) (try (+ j 1))))))
          (next (+ i 1)))))
    (def (alike? i j)
      (let loop ((n 1) (same 0)) (if (> n 9) (> same 7) (let ((x (cell-of (row-at a n) i)) (y (cell-of (row-at b n) j))) (loop (+ n 1) (if (and x y (string=? x y)) (+ same 1) same))))))
    ;; those with the same name, the first with the first; then the rest, unless there are too many to hold each against each
    (let (named (make-hash-table-string))
      (let loop ((j (- (vector-length b->a) 1))) (when (>= j 0) (hash-put! named (vector-ref first-b j) (cons j (hash-ref named (vector-ref first-b j) []))) (loop (- j 1))))
      (let loop ((i 0)) (when (< i (vector-length a->b)) (let (l (hash-ref named (vector-ref first-a i) [])) (when (pair? l) (join! i (car l)) (hash-put! named (vector-ref first-a i) (cdr l)))) (loop (+ i 1)))))
    (let (alone (lambda (v) (let loop ((i 0) (n 0)) (if (= i (vector-length v)) n (loop (+ i 1) (if (= -1 (vector-ref v i)) (+ n 1) n))))))
      (when (<= (* (alone a->b) (alone b->a)) 1000000) (pairs! alike?)))
    (values a->b b->a)))

(def (merged lines)                         ; (left . right) of each row; what went and what came side by side
  (let ((out (make-vector (length lines) #f)))
    (let loop ((left lines) (n 0) (open 0)) ; open: the first of the last rows that only lost a line
      (if (null? left) (let collect ((i (- n 1)) (l [])) (if (< i 0) l (collect (- i 1) (cons (vector-ref out i) l))))
        (let* ((l (car left)) (a (dline-left l)) (b (dline-right l)))
          (cond ((and (eqv? a 0) (< open n)) (vector-set! out open (cons (car (vector-ref out open)) b)) (loop (cdr left) n (+ open 1)))
                (else (vector-set! out n (cons a b)) (loop (cdr left) (+ n 1) (if (eqv? b 0) open (+ n 1))))))))))

(def (cell type left right) (new-object 'TableDiffCell 'Type type 'LeftCell left 'RightCell right))
(def (diff-row a b a->b b->a width left right) ; left, right: numbers of lines, 0 for none
  (let* ((row-a (and (> left 0) (or (row-at a (- left 1)) (vector)))) (row-b (and (> right 0) (or (row-at b (- right 1)) (vector)))) (cells (make-vector width (void))) (na (vector-length a->b)) (nb (vector-length b->a)))
    (def (put-cell! i c) (when (< i width) (vector-set! cells i c)))
    (let loop ((i 0) (j 0) (added 0) (gone 0))
      (cond
       ((and (>= i na) (>= j nb)) (new-object 'TableDiffRow 'RowIdx right 'Cells (vector->list cells)))
       ((and (< i na) (= -1 (vector-ref a->b i)) (or (>= j nb) (<= i j)))
        (put-cell! (+ j gone) (cell 4 (or (cell-of row-a i) "") "")) (loop (+ i 1) j added (+ gone 1)))
       (else
        (let (i (let skip ((i i)) (if (and (< i na) (not (= -1 (vector-ref a->b i)))) (skip (+ i 1)) i)))
          (let*-values (((free?) (lambda (j) (and (< j nb) (or (>= i na) (< j i)))))
                        ((j added) (let new ((j j) (added added)) (if (and (free? j) (= -1 (vector-ref b->a j))) (begin (put-cell! (+ j gone) (cell (if row-b 3 4) "" (or (cell-of row-b j) ""))) (new (+ j 1) (+ added 1))) (values j added)))))
            (let same ((j j))
              (if (and (free? j) (not (= -1 (vector-ref b->a j))))
                (let* ((k (vector-ref b->a j)) (x (cell-of row-a k)) (y (cell-of row-b j)) (moved? (not (= (+ j gone) (+ k added)))))
                  (put-cell! (+ j gone)
                             (if (and x y) (if (string=? x y) (cell (if moved? 5 1) "" y) (cell (if moved? 6 2) x y))
                                 (cell (cond ((not row-b) 4) ((not row-a) 3) (else 0)) (or x "") (or y ""))))
                  (same (+ j 1)))
                (loop i j added gone))))))))))

(def (single r type)
  (let loop ((n 1) (out []))
    (let (x (next-record! r))
      (cond ((not x) (list (new-object 'TableDiffSection 'Rows (reverse out)))) ((wrong? x) (failed x))
            (else (loop (+ n 1) (cons (new-object 'TableDiffRow 'RowIdx n 'Cells (map (lambda (s) (if (= type 4) (cell 4 s "") (cell 3 "" s))) x)) out)))))))
(def (both a b sections)
  (let*-values (((a) (rows-of a)) ((b) (rows-of b)) ((a->b b->a) (mapping a b)))
    (let* ((alone (lambda (v) (length (filter (cut = -1 <>) (vector->list v))))) (na (vector-length a->b)) (nb (vector-length b->a)) (width (if (< na nb) (+ nb (alone a->b)) (+ na (alone b->a))))
           (row (cut diff-row a b a->b b->a width <> <>)))
      (let loop ((left sections) (first? #t) (out []))
        (if (null? left) (reverse out)
          (let* ((lines (merged (filter (lambda (l) (not (eqv? 4 (dline-type l)))) (vector->list (car left))))) (made (map (lambda (l) (row (car l) (cdr l))) (filter (lambda (l) (or (> (car l) 0) (> (cdr l) 0))) lines)))
                 (made (if (and first? (pair? lines) (not (equal? (car lines) '(1 . 1)))) (cons (row 1 1) made) made)))
            (loop (cdr left) #f (if (null? made) out (cons (new-object 'TableDiffSection 'Rows made) out)))))))))

;; before, after: the file's bytes, or #f where it isn't. => what the template CSV_DIFF wants
(def (csv-changes f before after)
  (let ((result (lambda (sections error) (new-object 'CsvDiffResult 'Sections sections 'Error error))) (large? (lambda (b) (and b (< 0 (max-size) (u8vector-length b))))))
    (cond
     ((not (or before after)) (result [] ""))
     ((or (large? before) (large? after)) (result [] (tr-text "repo.error.csv.too_large")))
     (else
      (with-catch
       (lambda (e) (if (string? e) (result [] e) (raise e)))
       (lambda ()
         (let ((a (and before (reader-of (dfile-old-name f) before))) (b (and after (reader-of (dfile-name f) after))))
           (result (cond ((and a b) (both a b (dfile-sections f))) (a (single a 4)) (else (single b 3))) ""))))))))
