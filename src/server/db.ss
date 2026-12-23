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

;; (rows "SELECT a, b FROM t WHERE c = ?" 5) => hash tables by the columns' names; NULL is #f
(def (rows sql . args)
  (locked
   (lambda ()
     (using ((db driver : Driver) (stmt (db.prepare sql) : Statement))
       (unwind-protect
        (begin
          (stmt.bind! args)
          (using (q (stmt.query) : Query)
            (q.start!)
            (let loop ((out []) (names #f))
              (let (more (q.fetch!))
                (if (eof-object? more) (reverse out)
                  (let* ((names (or names (let (c (q.columns)) (cond ((vector? c) (map string->symbol (vector->list c))) ((string? c) [(string->symbol c)]) (else [])))))
                         (r (q.row)) (values (if (and (vector? r) (pair? names) (pair? (cdr names))) (vector->list r) [r])) (table (make-hash-table-eq)))
                    (for-each (lambda (n v) (hash-put! table n v)) names values)
                    (loop (cons table out) names)))))))
        (stmt.close))))))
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
