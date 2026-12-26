;;; holding.ss: who changes a repository holds its folder meanwhile: one at a time for each, and others go on. So a merge that takes long keeps
;;; nobody waiting but those who want to change the same repository. Moving or deleting a folder holds it too.
;;; Several folders are taken together or not at all, so nobody waits for somebody who waits for them. Hold first, begin a transaction then.
(export holding hold-everything!)

(def held (make-hash-table-string))         ; folder => the thread that holds it
(def gate (make-mutex 'holding))
(def given-back (make-condition-variable 'holding))
(def over? #f)
(def (holding folders thunk)
  (let ((me (current-thread)) (mine []))
    (let loop ()
      (mutex-lock! gate)
      (if (or (and over? (not (ormap (lambda (f) (eq? me (hash-get held f))) folders))) (ormap (lambda (f) (let (t (hash-get held f)) (and t (not (eq? t me))))) folders))
        (begin (mutex-unlock! gate given-back) (loop))
        (begin                              ; what this thread holds already it goes on holding afterwards
          (for-each (lambda (f) (unless (hash-get held f) (hash-put! held f me) (set! mine (cons f mine)))) folders)
          (mutex-unlock! gate))))
    (unwind-protect (thunk)
      (begin
        (mutex-lock! gate)
        (for-each (lambda (f) (hash-remove! held f)) mine)
        (condition-variable-broadcast! given-back)
        (mutex-unlock! gate)))))
;; the server ends: waits until nobody changes a repository, and from then on nobody does
(def (hold-everything!)
  (let loop ()
    (mutex-lock! gate) (set! over? #t)
    (if (zero? (hash-length held)) (mutex-unlock! gate) (begin (mutex-unlock! gate given-back) (loop)))))
