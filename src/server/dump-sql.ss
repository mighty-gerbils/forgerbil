;;; dump-sql.ss: the whole database as SQL, as it was at one moment, while the server goes on: from PostgreSQL in one transaction that only
;;; reads (there is no pg_dump in the image), from SQLite out of a copy that SQLite makes itself. What the tables are is asked of the database,
;;; so this doesn't have to know them; only for the other kind of database data/schema-*.sql says what to make.
(import (only-in :std/io Closer-close) :std/db/interface :std/db/sqlite :std/string/misc "../text/patterns" "settings" "postgres")
(export open-source! close-source! source-lines source-file source-sql! source-journal)

;; kind: sqlite3 or postgres; file: SQLite's copy, or #f; journal: how the original writes (wal, delete …)
(defstruct source (kind db file journal) final: #t)
(def (each-of (db : Driver) sql take)       ; rows as they come: one text, or a vector of them
  (using (stmt (db.prepare sql) : Statement)
    (unwind-protect
      (begin (stmt.bind! []) (using (q (stmt.query) : Query) (q.start!) (let loop () (unless (eof-object? (q.fetch!)) (take (q.row)) (loop)))))
      (with-catch void (lambda () (stmt.close))))))
(def (all-of db sql) (let (l []) (each-of db sql (lambda (r) (set! l (cons r l)))) (reverse l)))
(def (source-lines s sql) (all-of (source-db s) sql))
(def (literal s) (string-append "'" (text-subst s "'" "''") "'"))
(def (named s) (string-append "\"" (text-subst s "\"" "\"\"") "\""))

(def (open-source! folder)                  ; folder: of our own, for SQLite's copy
  (let ((kind (string-downcase (setting "database.DB_TYPE" "sqlite3"))) (of (lambda (name default) (setting (string-append "database." name) default))))
    (cond
     ((member kind '("sqlite3" "sqlite"))
      (let ((file (setting "database.PATH" (string-append (data-path) "/forgejo.db"))) (copy (string-append folder "/forgejo.db")))
        (unless (file-exists? file) (error (string-append "there is no database " file)))
        (let* ((db (sqlite-open file)) (_ (all-of db "PRAGMA busy_timeout = 60000")) (journal (car (all-of db "PRAGMA journal_mode"))))
          (unwind-protect (all-of db (string-append "VACUUM INTO " (literal copy))) (Closer-close db))
          (let (db (sqlite-open copy)) (when (equal? journal "wal") (all-of db "PRAGMA journal_mode = WAL")) (make-source 'sqlite3 db copy journal)))))
     ((member kind '("postgres" "postgresql"))
      (let ((db (postgres-open (of "HOST_PRIMARY" (of "HOST" "")) (of "NAME" "gitea") (of "USER" "root") (secret-setting "database.PASSWD") (of "SSL_MODE" "disable"))) (schema (of "SCHEMA" "")))
        (for-each (lambda (q) (all-of db q))
          (append ["SET statement_timeout = 0" "SET lock_timeout = 0" "SET idle_in_transaction_session_timeout = 0" "SET bytea_output = 'hex'" "SET datestyle = 'ISO, YMD'" "SET intervalstyle = 'postgres'" "SET extra_float_digits = 3" "SET timezone = 'UTC'"]
                  (if (string=? schema "") [] [(string-append "SELECT set_config('search_path', " (literal schema) ", false)")])
                  ["BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY"]))
        (make-source 'postgres db #f #f)))
     (else (error (string-append "Forgerbil reads SQLite and PostgreSQL; app.ini says DB_TYPE is " kind))))))
(def (close-source! s) (when (eq? (source-kind s) 'postgres) (with-catch void (lambda () (all-of (source-db s) "ROLLBACK")))) (with-catch void (lambda () (Closer-close (source-db s)))))

;; target: sqlite3 or postgres; put: (lambda (text) …). => what isn't in there, in words
(def (source-sql! s target put)
  (put (string-append "-- The database of a Forgejo " version ", for " (if (eq? target 'postgres) "PostgreSQL: psql -v ON_ERROR_STOP=1 -f <this file> <an empty database>" "SQLite: sqlite3 <a new file> < <this file>") "\n\n"))
  (cond ((and (eq? target 'postgres) (eq? (source-kind s) 'postgres)) (postgres-as-it-is! (source-db s) put))
        ((eq? (source-kind s) target) (sqlite-as-it-is! (source-db s) put))
        (else (translated! s target put))))
(def postgres-head "SET client_encoding = 'UTF8';\nSET standard_conforming_strings = on;\nSET client_min_messages = warning;\nBEGIN;\n\n")
(def (line put) (lambda parts (put (string-append (string-concatenate parts) ";\n"))))

;; rows as INSERTs of about 64 KB. row: SQL that gives a row's values as one text
(def (rows! db put table names row from)
  (let ((held []) (size 0) (head (string-append "INSERT INTO " table " (" (string-join names ", ") ") VALUES\n")))
    (def (flush!) (when (pair? held) (put (string-append head "(" (string-join (reverse held) "),\n(") ");\n")) (set! held []) (set! size 0)))
    (each-of db (string-append "SELECT " row " FROM " from) (lambda (r) (set! held (cons r held)) (set! size (+ size (string-length r))) (when (> size 65536) (flush!))))
    (flush!)))
(def (row-of values) (string-join values " || ',' || "))

;;; PostgreSQL as it is

(def here "(SELECT oid FROM pg_namespace WHERE nspname = current_schema())")
(def (postgres-tables db)                   ; => ((oid name-as-written name) …)
  (map vector->list (all-of db (string-append "SELECT c.oid::text, quote_ident(c.relname)::text, c.relname::text FROM pg_class c WHERE c.relkind = 'r' AND NOT c.relispartition AND c.relnamespace = " here " ORDER BY c.relname"))))
(def (postgres-columns db oid)              ; => ((name-as-written type not-null default special name) …)
  (map vector->list
       (all-of db (string-append "SELECT quote_ident(a.attname)::text, format_type(a.atttypid, a.atttypmod)::text, CASE WHEN a.attnotnull THEN ' NOT NULL' ELSE '' END, coalesce(pg_get_expr(d.adbin, d.adrelid), '')::text, (a.attidentity::text || a.attgenerated::text)::text, a.attname::text"
                                 " FROM pg_attribute a LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum WHERE a.attrelid = " oid " AND a.attnum > 0 AND NOT a.attisdropped ORDER BY a.attnum"))))
(def (postgres-value name type)
  (if (member type '("bigint" "integer" "smallint" "boolean")) (string-append "coalesce(" name "::text, 'NULL')") (string-append "quote_nullable(" name "::text)")))
(def (postgres-counters db)                 ; => ((sequence's literal name table column last-value called?) …), as they are now: never behind the rows
  (map (lambda (r) (let* ((l (vector->list r)) (now (vector->list (car (all-of db (string-append "SELECT last_value::text, CASE WHEN is_called THEN 'true' ELSE 'false' END FROM " (cadr l))))))) (append l now)))
       (all-of db (string-append "SELECT quote_literal(quote_ident(c.relname))::text, quote_ident(c.relname)::text, coalesce(t.relname, '')::text, coalesce(a.attname, '')::text FROM pg_class c LEFT JOIN pg_depend d ON d.objid = c.oid AND d.classid = 'pg_class'::regclass AND d.refclassid = 'pg_class'::regclass AND d.deptype = 'a'"
                                 " LEFT JOIN pg_class t ON t.oid = d.refobjid LEFT JOIN pg_attribute a ON a.attrelid = d.refobjid AND a.attnum = d.refobjsubid WHERE c.relkind = 'S' AND c.relnamespace = " here " ORDER BY c.relname"))))
(def (postgres-as-it-is! db put)
  (let* ((say (line put)) (left []) (tables (map (lambda (t) (append t [(postgres-columns db (car t))])) (postgres-tables db))) (counters (postgres-counters db)))
    (put postgres-head)
    (each-of db (string-append "SELECT 'CREATE SEQUENCE ' || quote_ident(c.relname) || ' AS ' || format_type(s.seqtypid, NULL) || ' START WITH ' || s.seqstart || ' INCREMENT BY ' || s.seqincrement || ' MINVALUE ' || s.seqmin || ' MAXVALUE ' || s.seqmax || ' CACHE ' || s.seqcache || CASE WHEN s.seqcycle THEN ' CYCLE' ELSE '' END"
                               " FROM pg_sequence s JOIN pg_class c ON c.oid = s.seqrelid WHERE c.relnamespace = " here " ORDER BY c.relname") say)
    (for-each
     (lambda (t)
       (say "CREATE TABLE " (cadr t) " (" (string-join (map (lambda (c) (string-append (car c) " " (cadr c) (if (string=? (cadddr c) "") "" (string-append " DEFAULT " (cadddr c))) (caddr c))) (cadddr t)) ", ") ")")
       (for-each (lambda (c) (unless (string=? (list-ref c 4) "") (set! left (cons (string-append "how " (caddr t) "." (list-ref c 5) " gets its value by itself (identity or generated)") left)))) (cadddr t)))
     tables)
    (put "\n")
    (for-each (lambda (t) (when (pair? (cadddr t)) (rows! db put (cadr t) (map car (cadddr t)) (row-of (map (lambda (c) (postgres-value (car c) (cadr c))) (cadddr t))) (string-append "ONLY " (cadr t))))) tables)
    (put "\n")
    (for-each (lambda (c) (say "SELECT setval(" (car c) ", " (list-ref c 4) ", " (list-ref c 5) ")") (unless (string=? (caddr c) "") (say "ALTER SEQUENCE " (cadr c) " OWNED BY " (named (caddr c)) "." (named (cadddr c))))) counters)
    (each-of db (string-append "SELECT 'ALTER TABLE ONLY ' || quote_ident(r.relname) || ' ADD CONSTRAINT ' || quote_ident(c.conname) || ' ' || pg_get_constraintdef(c.oid, true) FROM pg_constraint c JOIN pg_class r ON r.oid = c.conrelid"
                               " WHERE r.relkind = 'r' AND NOT r.relispartition AND r.relnamespace = " here " AND c.contype IN ('p', 'u', 'c', 'x', 'f') ORDER BY CASE c.contype WHEN 'p' THEN 1 WHEN 'f' THEN 3 ELSE 2 END, r.relname, c.conname") say)
    (each-of db (string-append "SELECT pg_get_indexdef(i.indexrelid, 0, true)::text FROM pg_index i JOIN pg_class r ON r.oid = i.indrelid JOIN pg_class x ON x.oid = i.indexrelid WHERE r.relkind = 'r' AND NOT r.relispartition AND r.relnamespace = " here
                               " AND NOT EXISTS (SELECT 1 FROM pg_constraint c WHERE c.conindid = i.indexrelid AND c.contype IN ('p', 'u', 'x')) ORDER BY x.relname") say)
    (put "\nCOMMIT;\n")
    (each-of db (string-append "SELECT * FROM (SELECT (CASE c.relkind WHEN 'v' THEN 'the view ' WHEN 'm' THEN 'the materialized view ' WHEN 'p' THEN 'the partitioned table ' ELSE 'the foreign table ' END || c.relname)::text AS what FROM pg_class c WHERE c.relkind IN ('v', 'm', 'p', 'f') AND c.relnamespace = " here
                               " UNION ALL SELECT ('the trigger ' || t.tgname || ' of ' || r.relname)::text FROM pg_trigger t JOIN pg_class r ON r.oid = t.tgrelid WHERE NOT t.tgisinternal AND r.relnamespace = " here
                               " UNION ALL SELECT ('the function ' || p.proname)::text FROM pg_proc p WHERE p.pronamespace = " here " AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.classid = 'pg_proc'::regclass AND d.deptype = 'e')"
                               " UNION ALL SELECT ('the type ' || t.typname)::text FROM pg_type t WHERE t.typtype IN ('e', 'd') AND t.typnamespace = " here
                               " UNION ALL SELECT ('the extension ' || e.extname)::text FROM pg_extension e WHERE e.extname <> 'plpgsql') l ORDER BY 1")
      (lambda (w) (set! left (cons w left))))
    (reverse left)))

;;; SQLite as it is

(def (sqlite-tables db) (all-of db "SELECT name, sql FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' ORDER BY rowid"))
(def (sqlite-columns db table) (all-of db (string-append "SELECT name FROM pragma_table_info(" (literal table) ") ORDER BY cid")))
(def (sqlite-counters db) (if (null? (all-of db "SELECT name FROM sqlite_master WHERE name = 'sqlite_sequence'")) [] (all-of db "SELECT name, CAST(seq AS TEXT) FROM sqlite_sequence ORDER BY name")))
(def (sqlite-as-it-is! db put)
  (let* ((say (line put)) (left []) (virtual? (lambda (t) (rx-find "^(?i:create virtual)" (vector-ref t 1)))) (tables (filter (lambda (t) (or (not (virtual? t)) (begin (set! left (cons (string-append "the virtual table " (vector-ref t 0)) left)) #f))) (sqlite-tables db))))
    (put "PRAGMA foreign_keys = OFF;\nBEGIN TRANSACTION;\n\n")
    (for-each (lambda (t) (say (vector-ref t 1))) tables)
    (put "\n")
    (for-each (lambda (t) (let (names (sqlite-columns db (vector-ref t 0))) (rows! db put (named (vector-ref t 0)) (map named names) (row-of (map (lambda (n) (string-append "quote(" (named n) ")")) names)) (named (vector-ref t 0))))) tables)
    (put "\n")
    (let (counters (sqlite-counters db)) (when (pair? counters) (say "DELETE FROM sqlite_sequence") (for-each (lambda (c) (say "INSERT INTO sqlite_sequence (name, seq) VALUES (" (literal (vector-ref c 0)) ", " (vector-ref c 1) ")")) counters)))
    (each-of db "SELECT sql FROM sqlite_master WHERE type IN ('index', 'view', 'trigger') AND sql IS NOT NULL ORDER BY CASE type WHEN 'index' THEN 1 WHEN 'view' THEN 2 ELSE 3 END, rowid" say)
    (put "\nCOMMIT;\n")
    (reverse left)))

;;; From one kind to the other: the tables are Forgejo 17.0.4's, from data/, the values are changed to what they are there

(def (schema-lines target)                  ; Forgejo's, and those of this program (own-*.sql)
  (let (of (lambda (which) (filter (lambda (l) (not (string=? (string-trim l) ""))) (string-split (read-text (string-append (assets) "/data/" which "-" (if (eq? target 'postgres) "postgres" "sqlite") ".sql")) #\newline))))
    (append (of "schema") (of "own"))))
(def (tables-of lines target)               ; => ((table (column . type) …) …)
  (filter-map
   (lambda (l)
     (let (m (rx-find (if (eq? target 'postgres) "^CREATE TABLE \"?([A-Za-z0-9_]+)\"? \\(" "^CREATE TABLE `([^`]+)` \\(") l))
       (and m (cons (cadr m) (map (lambda (p) (cons (substring l (car (cadr p)) (cdr (cadr p))) (substring l (car (caddr p)) (cdr (caddr p)))))
                                  (rx-all (if (eq? target 'postgres) "(?:\\(|,) \"?([A-Za-z0-9_]+)\"? ([a-z]+)" "[(,] ?`([^`]+)` ([A-Z]+)") l))))))
   lines))
(def (value-for target type name source-type) ; an expression of the source that gives the text of a value there
  (cond
   ((eq? target 'postgres)
    (cond ((string=? type "boolean") (string-append "CASE WHEN " name " IS NULL THEN 'NULL' WHEN " name " THEN 'true' ELSE 'false' END"))
          ((string=? type "bytea") (string-append "CASE WHEN " name " IS NULL THEN 'NULL' ELSE '''\\x' || hex(" name ") || '''' END"))
          ((member type '("bigint" "integer" "smallint" "real" "double" "numeric")) (string-append "quote(" name ")"))
          (else (string-append "quote(CAST(" name " AS TEXT))"))))
   ((string=? source-type "boolean") (string-append "CASE WHEN " name " IS NULL THEN 'NULL' WHEN " name " THEN '1' ELSE '0' END"))
   ((string=? source-type "bytea") (string-append "coalesce('X''' || encode(" name ", 'hex') || '''', 'NULL')"))
   ((member source-type '("bigint" "integer" "smallint" "real" "double precision")) (string-append "coalesce(" name "::text, 'NULL')"))
   (else (string-append "coalesce('''' || replace(" name "::text, '''', '''''') || '''', 'NULL')"))))
(def (translated! s target put)
  (let* ((say (line put)) (db (source-db s)) (left []) (lines (schema-lines target)) (tables (tables-of lines target)) (after? (lambda (l) (or (rx-find "^CREATE (UNIQUE )?INDEX" l) (rx-find " ADD CONSTRAINT " l)))) (written (if (eq? target 'postgres) named (lambda (n) (string-append "`" n "`"))))
         (ours (if (eq? target 'postgres) (map (lambda (t) (cons (vector-ref t 0) (map (lambda (c) (cons c "")) (sqlite-columns db (vector-ref t 0))))) (sqlite-tables db))
                   (map (lambda (t) (cons (caddr t) (map (lambda (c) (cons (list-ref c 5) (cadr c))) (postgres-columns db (car t))))) (postgres-tables db)))))
    (def (leave! what) (set! left (cons what left)))
    (put (if (eq? target 'postgres) postgres-head "PRAGMA foreign_keys = OFF;\nBEGIN TRANSACTION;\n\n"))
    (for-each (lambda (l) (unless (after? l) (say l))) lines)
    (put "\n")
    (for-each
     (lambda (t)
       (let (there (assoc (car t) tables))
         (if (not there) (leave! (string-append "the table " (car t) ", which isn't one of Forgejo 17.0.4's"))
           (let (columns (filter (lambda (c) (or (assoc (car c) (cdr there)) (begin (leave! (string-append "the column " (car t) "." (car c) ", which isn't one of Forgejo 17.0.4's")) #f))) (cdr t)))
             (when (pair? columns) (rows! db put (written (car t)) (map (lambda (c) (written (car c))) columns) (row-of (map (lambda (c) (value-for target (cdr (assoc (car c) (cdr there))) (named (car c)) (cdr c))) columns)) (named (car t))))))))
     ours)
    (put "\n")
    (if (eq? target 'postgres)
      (let (counters (sqlite-counters db))
        (for-each (lambda (l) (let (m (rx-find "^ALTER SEQUENCE \"?([^\" ]+)\"? OWNED BY \"?([^\". ]+)\"?\\.\"?([^\" ]+)\"?" l))
                                (when m (let ((at (find (lambda (c) (string=? (vector-ref c 0) (caddr m))) counters)) (name (literal (named (cadr m)))) (column (named (cadddr m))))
                                  (if (and at (not (string=? (vector-ref at 1) "0"))) (say "SELECT setval(" name ", " (vector-ref at 1) ", true)") (say "SELECT setval(" name ", coalesce(max(" column "), 1), max(" column ") IS NOT NULL) FROM " (named (caddr m))))))))
                  lines))
      (for-each (lambda (c) (when (and (string=? (list-ref c 5) "true") (assoc (caddr c) tables)) (say "DELETE FROM sqlite_sequence WHERE name = " (literal (caddr c))) (say "INSERT INTO sqlite_sequence (name, seq) VALUES (" (literal (caddr c)) ", " (list-ref c 4) ")"))) (postgres-counters db)))
    (for-each (lambda (l) (when (after? l) (say l))) lines)
    (put "\nCOMMIT;\n")
    (reverse left)))
