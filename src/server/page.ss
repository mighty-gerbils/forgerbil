;;; page.ss: the numbers under a long list (modules/paginator).
(import "../template/value")
(export pagination)

(def (pagination total size current shown (parameters ""))
  (let* ((pages (if (zero? total) 1 (quotient (+ total size -1) size))) (current (max 1 (min current pages))) (more? (> total (* current size))))
    (new-object 'Pagination 'GetParams (make-safe 'url parameters)
      'Paginater (new-object 'Paginator 'TotalPages pages 'Total total 'Current current 'PagingNum size 'IsFirst (= current 1) 'HasPrevious (> current 1) 'Previous (max 1 (- current 1))
                             'HasNext more? 'Next (if more? (+ current 1) current) 'IsLast (or (zero? total) (not more?)) 'Pages (map (lambda (n) (new-object 'Page 'Num n 'IsCurrent (= n current))) (numbers pages current shown))))))

;; -1 stands for the pages left out
(def (numbers pages current shown)
  (if (<= pages shown) (from-to 1 pages)
    (let* ((before (min (- (quotient (+ shown 1) 2) 1) (- current 1))) (after (- shown before 1)) (over (max 0 (- (+ current after) pages))) (after (- after over)) (before (+ before over)))
      (append (if (> (- current before) 1) [-1] []) (from-to (- current before) (+ current after)) (if (< (+ current after) pages) [-1] [])))))
(def (from-to a b) (if (> a b) [] (cons a (from-to (+ a 1) b))))
