;;; lists.ss: lists of any length as one. `apply` hands a procedure 8,192 arguments at most: what may be longer (lines of a file, rows) can't go that way.
(export append-all sum-of least-of greatest-of)

(def (append-all lists)
  (let loop ((l (reverse lists)) (all []))
    (if (null? l) all (loop (cdr l) (append (car l) all)))))
(def (sum-of l) (foldl + 0 l))
(def (least-of l) (foldl min (car l) (cdr l)))
(def (greatest-of l) (foldl max (car l) (cdr l)))
