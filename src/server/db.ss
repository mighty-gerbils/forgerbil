;;; db.ss: Forgejo's SQLite database. One connection, one statement at a time: SQLite's calls stop every thread while
;;; they run, so a query has to be short.
(import :std/error :std/iter :std/db/interface :std/db/sqlite)
(export open-database! rows row value run! in-transaction)

(def driver #f)
(def lock (make-mutex 'db))
(def owner #f)                              ; the thread in a transaction

(def (open-database! path)
  (unless (file-exists? path) (error "no such database" path))
  (set! driver (sqlite-open path))
  (for-each (lambda (p) (rows p)) ["PRAGMA busy_timeout = 5000" "PRAGMA foreign_keys = ON"]))

(def (locked thunk)
  (if (eq? owner (current-thread)) (thunk)
    (begin (mutex-lock! lock)
           (set! owner (current-thread))
           (unwind-protect (thunk) (begin (set! owner #f) (mutex-unlock! lock))))))

;; prepared statements that aren't in use: the text => (statement . the columns' names, or #f)
(def prepared (make-hash-table-string))
(def (take-statement! sql)
  (let (p (hash-get prepared sql))
    (if p (begin (hash-remove! prepared sql) p) (using (db driver : Driver) (cons (db.prepare sql) #f)))))
(def (put-back! sql (stmt : Statement) names)
  (if (< (hash-length prepared) 300) (begin (stmt.reset!) (stmt.clear!) (hash-put! prepared sql (cons stmt names))) (stmt.close)))

;; (rows "SELECT a, b FROM t WHERE c = ?" 5) => hash tables by the columns' names; NULL is #f
(def (rows sql . args)
  (locked
   (lambda ()
     (let* ((p (take-statement! sql)) (known (cdr p)) (done? #f))
       (using (stmt (car p) : Statement)
         (unwind-protect
          (begin
            (stmt.bind! args)
            (using (q (stmt.query) : Query)
              (q.start!)
              (let loop ((out []))
                (if (eof-object? (q.fetch!)) (begin (set! done? #t) (reverse out))
                  (let (table (make-hash-table-eq))
                    (unless known (set! known (names-of (q.columns))))
                    (let (r (q.row))
                      (if (and (vector? r) (pair? known) (pair? (cdr known)))
                        (let each ((names known) (i 0)) (when (pair? names) (hash-put! table (car names) (vector-ref r i)) (each (cdr names) (+ i 1))))
                        (when (pair? known) (hash-put! table (car known) r))))
                    (loop (cons table out)))))))
          (if done? (put-back! sql stmt known) (stmt.close))))))))
(def (names-of columns) (cond ((vector? columns) (map string->symbol (vector->list columns))) ((string? columns) [(string->symbol columns)]) (else [])))
(def (row sql . args) (let (found (apply rows sql args)) (and (pair? found) (car found))))
;; the first column of the first row
(def (value sql . args) (let (r (apply row sql args)) (and r (cdar (hash->list r)))))
(def (run! sql . args) (apply rows sql args) (void))

(def (in-transaction thunk)
  (locked
   (lambda ()
     (run! "BEGIN IMMEDIATE")
     (with-catch (lambda (e) (run! "ROLLBACK") (raise e))
                 (lambda () (let (v (thunk)) (run! "COMMIT") v))))))
