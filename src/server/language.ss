;;; language.ss: how much of a repository is in which language (models/repo/language_stats.go).
(import :std/string/misc "../template/value" "settings" "db")
(export language-stats color)

;; github/linguist's colours, by way of go-enry 2.9.6 (data/language-colors.tsv)
(def colors
  (delay (let (t (make-hash-table-string)) (for-each (lambda (l) (let (i (string-index l #\tab)) (when i (hash-put! t (substring l 0 i) (substring l (+ i 1) (string-length l)))))) (string-split (read-text (string-append (assets) "/data/language-colors.tsv")) #\newline)) t)))
(def (color name) (if (equal? name "other") "#cccccc" (or (hash-get (force colors) name) "#cccccc")))

;; the five largest, in tenths of a percent that add up to a hundred, and the others together
(def (language-stats id)
  (let* ((l (map (lambda (r) (cons (hash-ref r 'language) (hash-ref r 'size))) (rows "SELECT language, size FROM language_stat WHERE repo_id = ? ORDER BY size DESC" id))) (total (apply + (map cdr l))))
    (if (zero? total) []
      (let* ((shares (map (lambda (p) (cons (car p) (/ (* 1000 (cdr p)) total))) l)) (small? (lambda (p) (<= (cdr p) 1))) (kept (filter (lambda (p) (not (small? p))) shares)) (rest (apply + (map cdr (filter small? shares))))
             (all (rounded (if (> rest 0) (append kept [(cons "other" rest)]) kept))) (named (filter (lambda (p) (not (equal? (car p) "other"))) all)) (top (first named 5))
             (other (apply + (map cdr (filter (lambda (p) (not (memq p top))) all)))))
        (map (lambda (p) (new-object 'LanguageStat 'Language (car p) 'Percentage (/ (exact->inexact (cdr p)) 10.) 'Color (color (car p)))) (if (> other 0) (append top [(cons "other" other)]) top))))))
(def (first l n) (if (or (zero? n) (null? l)) [] (cons (car l) (first (cdr l) (- n 1)))))
(def (rounded shares)                       ; the largest remainders get what the whole numbers leave
  (let* ((whole (map (lambda (p) (floor (cdr p))) shares)) (left (- 1000 (apply + whole))) (order (list-sort > (map (lambda (p w) (- (cdr p) w)) shares whole))) (least (if (and (> left 0) (<= left (length order))) (list-ref order (- left 1)) 2)))
    (let loop ((s shares) (w whole) (left left) (out []))
      (if (null? s) (reverse out)
        (let (up? (and (> left 0) (>= (- (cdar s) (car w)) least))) (loop (cdr s) (cdr w) (if up? (- left 1) left) (cons (cons (caar s) (if up? (+ 1 (car w)) (car w))) out)))))))
