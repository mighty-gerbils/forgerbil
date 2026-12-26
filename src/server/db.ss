;;; db.ss: Forgejo's database, SQLite or PostgreSQL. One connection, one statement at a time. SQLite's calls stop every thread
;;; while they run, so a query has to be short. Queries are written as SQLite takes them; postgres.ss makes PostgreSQL's of them.
(import :std/error :std/io :std/iter :std/db/interface :std/db/sqlite (only-in :std/string/misc string-prefix?) "postgres")
(export hold-database! patiently unsettled? how-it-ended open-database! open-postgres! close-database! run-as-it-is! rows row value run! last-id in-transaction in-one? attempt after-commit! look-at-tables-again!)

(def driver #f)
(def lock (make-mutex 'db))
(def owner #f)                              ; the thread in a transaction

(def (open-database! path make?: (make? #f)) ; make?: an empty one, when there is none
  (unless (or make? (file-exists? path)) (error "no such database" path))
  (set! driver (sqlite-open path))
  (for-each (lambda (p) (rows p)) ["PRAGMA busy_timeout = 5000" "PRAGMA foreign_keys = ON"]))

;; PostgreSQL: connect makes a new connection, or raises; booleans are the columns that are 0 or 1 to us, but not `source` and `deleted`,
;; which are numbers in some tables: where those are booleans (watch, tracked_time) queries say TRUE and FALSE
(def connect #f)
(def backend #f)                            ; the number of PostgreSQL's process at the other end
(def booleans #f)
(def open-transaction? #f)
(def (open-postgres! host name user password schema ssl-mode (tries 10))
  (set! connect
    (lambda ()
      (set! prepared (make-hash-table-string)) (set! booleans (make-hash-table-string))
      (set! driver (postgres-open host name user password ssl-mode))
      (with-catch (lambda (e) (when driver (forget-connection!)) (raise e)) (lambda () ; all of it, or no connection: without the booleans every later query would be translated wrongly
      (set! backend (value "SELECT pg_backend_pid() AS pid"))
      (unless (string=? schema "") (rows "SELECT set_config('search_path', ?, false)" schema))
      (let (l (rows "SELECT DISTINCT column_name AS name FROM information_schema.columns WHERE data_type = 'boolean' AND table_schema = current_schema() AND column_name NOT IN (SELECT column_name FROM information_schema.columns WHERE data_type <> 'boolean' AND table_schema = current_schema())")) (for-each (lambda (r) (hash-put! booleans (hash-ref r 'name) #t)) l))))))
  (let loop ((left tries))                  ; it may still be starting
    (with-catch (lambda (e) (if (> left 1) (begin (thread-sleep! 3) (loop (- left 1))) (raise e))) connect)))
(def (forget-connection!) (let (d driver) (set! driver #f) (set! prepared (make-hash-table-string)) (when d (spawn (lambda () (with-catch void (lambda () (Closer-close d)))))))) ; in its own thread: it may still be busy
;; after a change of the tables themselves: what was known of their columns is of before
(def (look-at-tables-again!) (if connect (begin (forget-connection!) (connect)) (begin (hash-for-each (lambda (_ p) (using (stmt (car p) : Statement) (stmt.close))) prepared) (set! prepared (make-hash-table-string)))))
;; A connection that has gone (PostgreSQL started again, say) is made anew for the next query. This one is asked again only if it
;; just reads, or begins, and nothing went before it: nobody knows how far a change got
(def (surely sql thunk)
  (if (not connect) (thunk)
    (begin
      (unless (or driver open-transaction?) (connect))
      (with-catch
       (lambda (e)
         (cond
          ((not driver) (raise e))
          ((timeout-error? e) (forget-connection!) (raise e)) ; nobody waits for it any more: the answer would come to the next one who asks
          ((not (postgres-ended? driver)) (raise e))
          (else (forget-connection!) (if (and (not open-transaction?) (reads? sql)) (begin (connect) (thunk)) (raise e)))))
       thunk))))
;; How many seconds PostgreSQL may take over one statement. All others wait meanwhile, so it is five; what is known to be a lot of work gets more
(def patience (make-parameter 5))
(def (patiently seconds thunk) (parameterize ((patience (max seconds (patience)))) (thunk)))
(def (reads? sql) (or (string-prefix? "SELECT" sql) (string-prefix? "BEGIN" sql)))

(def (locked thunk)
  (if (eq? owner (current-thread)) (thunk)
    (begin (mutex-lock! lock)
           (set! owner (current-thread))
           (unwind-protect (thunk) (begin (set! owner #f) (mutex-unlock! lock))))))

(def (hold-database!) (mutex-lock! lock))   ; for good: the server ends, and no transaction with it

;; prepared statements that aren't in use: the text => (statement . the columns' names, or #f)
(def prepared (make-hash-table-string))
(def (take-statement! sql)
  (let (p (hash-get prepared sql))
    (if p (begin (hash-remove! prepared sql) p) (using (db (or driver (error "The connection to the database has gone")) : Driver) (cons (db.prepare (if connect (postgres-sql sql booleans) sql)) #f)))))
(def (put-back! sql (stmt : Statement) names)
  (if (< (hash-length prepared) 300) (begin (stmt.reset!) (stmt.clear!) (hash-put! prepared sql (cons stmt names))) (stmt.close)))

;; (rows "SELECT a, b FROM t WHERE c = ?" 5) => hash tables by the columns' names; NULL is #f
(def (rows sql . args)
  (locked (lambda () (surely sql (lambda () (rows-now sql args))))))
(def told #f)                               ; PostgreSQL's word for what the last statement did
(def (rows-now sql args)
  (let* ((p (take-statement! sql)) (known (cdr p)) (done? #f))
    (using (stmt (car p) : Statement)
      (unwind-protect
       (begin
         (stmt.bind! (if connect (postgres-arguments stmt args (string-prefix? "SELECT" sql)) args))
         (when connect (postgres-start! stmt (patience)))
         (using (q (stmt.query) : Query)
           (q.start!)
           (let loop ((out []))
             (if (eof-object? (q.fetch!)) (begin (set! done? #t) (when connect (set! told (postgres-told stmt))) (reverse out))
               (let (table (make-hash-table-eq))
                 (unless known (set! known (names-of (q.columns))))
                 (let (r (q.row))
                   (if (and (vector? r) (pair? known) (pair? (cdr known)))
                     (let each ((names known) (i 0)) (when (pair? names) (hash-put! table (car names) (vector-ref r i)) (each (cdr names) (+ i 1))))
                     (when (pair? known) (hash-put! table (car known) r))))
                 (loop (cons table out)))))))
       (if done? (put-back! sql stmt known) (with-catch (lambda (e) (unless connect (raise e))) (lambda () (stmt.close))))))))
(def (names-of columns) (cond ((vector? columns) (map string->symbol (vector->list columns))) ((string? columns) [(string->symbol columns)]) ((pair? columns) (map string->symbol columns)) (else [])))
(def (row sql . args) (let (found (apply rows sql args)) (and (pair? found) (car found))))
;; the first column of the first row
(def (value sql . args) (let (r (apply row sql args)) (and r (cdar (hash->list r)))))
(def (run! sql . args) (apply rows sql args) (void))

(def (last-id) (value (if connect "SELECT lastval()" "SELECT last_insert_rowid()"))) ; of the row just inserted, in the same transaction

;; a statement written for the database there is, untranslated: the tables of a new one
(def (run-as-it-is! sql)
  (locked (lambda () (using (db driver : Driver) (using (stmt (db.prepare sql) : Statement) (stmt.bind! (if connect (postgres-arguments stmt [] #f) [])) (when connect (postgres-start! stmt (max 60 (patience)))) (using (q (stmt.query) : Query) (q.start!) (let loop () (unless (eof-object? (q.fetch!)) (loop)))) (stmt.close))))))
(def (close-database!)                      ; to open another
  (when driver
    (if connect (forget-connection!) (begin (hash-for-each (lambda (_ p) (using (stmt (car p) : Statement) (stmt.close))) prepared) (Closer-close driver)))
    (set! driver #f) (set! connect #f) (set! prepared (make-hash-table-string))))

;; work for when the transaction of this thread is over and the database free again; at once when there is none. A transaction that fails forgets it
(def afterwards [])
(def (in-one?) (and open-transaction? (eq? owner (current-thread))))
(def (after-commit! work) (if (in-one?) (set! afterwards (cons work afterwards)) (work)))

(def (in-transaction thunk) (if (in-one?) (thunk) (own-transaction thunk))) ; within another one: a part of that
(def (own-transaction thunk)
  (let* ((work [])
         (v (locked
             (lambda ()
               (set! afterwards [])
               (run! "BEGIN IMMEDIATE")
               (set! open-transaction? #t)
               (with-catch (lambda (e) (unwind-protect (when (and driver open-transaction?) (run! "ROLLBACK")) (set! open-transaction? #f)) (raise e))
                           (lambda () (let (v (thunk)) (commit!) (set! open-transaction? #f) (set! work (reverse afterwards)) v)))))))
    (for-each (lambda (w) (w)) work)
    v))
;; A connection can go after PostgreSQL was told to commit and before it said that it did. Then nobody knows whether the change is in, and whoever
;; moved folders with it must not guess: it is asked, by the transaction's number, on a new connection. Without an answer an Unsettled is raised:
;; who gets one leaves files and folders as they are
(deferror-class Unsettled () unsettled?)
(def (commit!)
  (if (not connect) (run! "COMMIT")
    (let ((id (value "SELECT txid_current_if_assigned() AS id")) (pid backend)) ; #f: nothing was written
      (with-catch
       (lambda (e)
         (if (not id) (raise e)
           (case (how-it-ended id pid)
             ((in) (complain "warning: the connection to the database was lost at the end of a change; it is in"))
             ((out) (raise e))
             (else (complain "error: the connection to the database was lost at the end of a change, and PostgreSQL can't say whether it is in (transaction " id ")")
                   (raise (Unsettled "nobody knows whether this change is in the database" where: 'commit! irritants: [id]))))))
       (lambda ()
         (patiently 30 (lambda () (run! "COMMIT")))
         (when (equal? told "ROLLBACK") (set! id #f) (error "PostgreSQL took the change back: a part of it had failed")))))))
(def (complain . words) (let (port (current-error-port)) (for-each (cut display <> port) words) (newline port) (force-output port)))
;; => in, out or #f. seconds: how long it is asked. The old process at PostgreSQL's end may still be at work on it: after five seconds it is stopped
(def (how-it-ended id pid (seconds 45))
  (set! open-transaction? #f)               ; so that a new connection may be made
  (let (start (time->seconds (current-time)))
    (let loop ()
      (let ((spent (- (time->seconds (current-time)) start))
            (how (with-catch (lambda (e) (if (string-contains (call-with-output-string (cut display-exception e <>)) "is in the future") "aborted" ; PostgreSQL itself fell, and never wrote it down
                                             (begin (forget-connection!) #f)))
                             (lambda () (value "SELECT txid_status(?) AS how" id)))))
        (cond
         ((equal? how "committed") 'in) ((equal? how "aborted") 'out) ((> spent seconds) #f)
         (else
          (when (and (equal? how "in progress") (> spent 5))
            (with-catch void (lambda () (rows "SELECT pg_terminate_backend(pid) AS ended FROM pg_stat_activity WHERE pid = ? AND CAST(backend_xid AS text) = ?" pid (number->string (modulo id 4294967296))))))
          (thread-sleep! 1) (loop)))))))
;; what may fail without harm to the rest: a part of the transaction that is open, or one of its own. failed is told why
(def (attempt thunk failed)
  (with-catch failed
    (lambda ()
      (if (not (in-one?)) (in-transaction thunk)
        (begin
          (run! "SAVEPOINT part")
          (let (v (with-catch (lambda (e) (run! "ROLLBACK TO SAVEPOINT part") (run! "RELEASE SAVEPOINT part") (raise e)) thunk)) (run! "RELEASE SAVEPOINT part") v))))))
