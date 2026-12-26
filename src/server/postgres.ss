;;; postgres.ss: Forgejo's database when it is a PostgreSQL. The queries of this program are written once, as SQLite takes them;
;;; here is what they are for PostgreSQL, and how values go there and come back. db.ss does the rest.
(import :std/error :std/actor :std/db/interface (only-in :std/net/ssl insecure-client-ssl-context default-client-ssl-context) :std/db/postgresql :std/net/address/types (only-in :std/string/misc string-prefix?) "../text/patterns" :std/encoding/hex (only-in :std/db/postgresql-driver start-postgresql-driver!))
(export postgres-start! postgres-told postgres-open postgres-ended? postgres-sql postgres-arguments)

;; host: "name", "name:port", "[::1]:port" or the folder of a socket, as Forgejo's HOST. ssl-mode: PostgreSQL's words
(def (postgres-open host name user password ssl-mode)
  (let* ((m (or (rx-find "^\\[([^]]*)\\](?::([0-9]+))?$" host) (rx-find "^([^:]*)(?::([0-9]+))?$" host) [host host #f])) (server (if (string=? (cadr m) "") "127.0.0.1" (cadr m))) (port (or (and (caddr m) (string->number (caddr m))) 5432))
         (socket? (string-prefix? "/" host)) (mode (string-downcase ssl-mode)))
    (unless (member mode '("" "disable" "allow" "prefer" "require" "verify-ca" "verify-full")) (error "PostgreSQL's SSL_MODE in app.ini isn't one that is known" ssl-mode))
    (Driver (postgresql-connection
             (start-postgresql-driver! (if socket? (UnixAddress (if (text-in? "/.s.PGSQL." host) host (string-append host "/.s.PGSQL.5432"))) (DNSAddress server port)) user password name
               ssl: (cond ((or socket? (member mode '("" "disable"))) #f) ((member mode '("allow" "prefer")) 'maybe) (else #t))
               ;; as libpq: "require" asks for TLS and looks at no certificate; the two that verify want one that is trusted and has the host's name
               ssl-context: (if (member mode '("verify-ca" "verify-full")) (default-client-ssl-context) (insecure-client-ssl-context)))
             server port user name))))
(def (text-in? part s) (and (rx-find (rx-quote part) s) #t))
;; after an error: has the connection gone, or did PostgreSQL only say no? The driver's thread ends with the connection
(def (postgres-ended? driver)
  (let (d (postgresql-connection-driver (interface-instance-object driver)))
    (or (not d) (using (d :- LocalActor) (not (eq? (with-catch (lambda (_) 'ended) (lambda () (thread-join! d.thread 0.1 'alive))) 'alive))))))


;; The driver waits five seconds for the answer to a statement, and PostgreSQL gives it when the statement is done. This waits as long as it is
;; told: it starts a statement whose values are set as `start!` would, which then finds it begun. The driver doesn't export what it is asked with
(extern (query-type std/db/postgresql-driver#!query::t))
(def (postgres-start! statement seconds)
  (using (s (interface-instance-object statement) :- postgresql-statement)
    (using (c s.conn :- postgresql-connection)
      (unless s.input
        (let ((values input token)
               (with-result (->> c.driver (##structure query-type s.name (or s.bind [])) "/std/db/postgres/v0" timeout: seconds)
                 (lambda (what code protocol) (error (string-append "PostgreSQL: " what)))))
          (set! s.token token) (set! s.input input) (set! s.row #f) (set! s.complete #f))))))
;; what PostgreSQL said when it was done: "COMMIT", "UPDATE 3" …, or #f
(def (postgres-told statement) (using (s (interface-instance-object statement) :- postgresql-statement) (let (said s.complete) (and (string? said) said))))

;;; Queries

(def (word? c) (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_)))
;; booleans: the names of the columns that are one there (0 and 1 in SQLite)
(def (postgres-sql sql booleans)
  (let ((end (string-length sql)) (out (open-output-string)))
    (def (skip i ok?) (if (and (< i end) (ok? (string-ref sql i))) (skip (+ i 1) ok?) i))
    (def (say from to) (write-substring sql from to out))
    (def (two-arguments? i)                 ; does the bracket opened at i have a comma of its own
      (let loop ((i (+ i 1)) (depth 0))
        (and (< i end)
             (case (string-ref sql i) ((#\() (loop (+ i 1) (+ depth 1))) ((#\)) (and (> depth 0) (loop (+ i 1) (- depth 1)))) ((#\,) (or (= depth 0) (loop (+ i 1) depth))) (else (loop (+ i 1) depth))))))
    (def (after-boolean to)                 ; is_closed = 0 => is_closed = false; => where to go on
      (let* ((s (substring sql to (min end (+ to 12)))) (m (rx-positions "^\\s*(=|<>|!=)\\s*([01])(?:[^0-9.]|$)" s)) (part (lambda (p) (substring s (car p) (cdr p)))))
        (if m (begin (display (string-append " " (part (cadr m)) (if (string=? (part (caddr m)) "1") " true" " false")) out) (+ to (cdr (caddr m)))) to)))
    (def (after-word word to)               ; => where to go on
      (let* ((key (string-downcase word)) (next (skip to char-whitespace?)) (call? (and (< next end) (char=? (string-ref sql next) #\())))
        (cond
         ((string=? key "user") (display "\"user\"" out) to)
         ((string=? key "like") (display "ILIKE" out) to) ; SQLite's doesn't mind the case
         ((and call? (string=? key "instr")) (display "strpos" out) to)
         ((and call? (member key '("max" "min")) (two-arguments? next)) (display (if (string=? key "max") "greatest" "least") out) to)
         ((and (string=? key "immediate")) to)
         ((hash-get booleans key) (display word out) (after-boolean to))
         (else (display word out) to))))
    (let loop ((i 0) (n 1))
      (if (>= i end) (get-output-string out)
        (let (c (string-ref sql i))
          (cond
           ((memv c '(#\' #\")) (let (to (min end (+ 1 (skip (+ i 1) (lambda (x) (not (char=? x c))))))) (say i to)
                                (loop (if (and (char=? c #\") (< (+ i 1) to) (hash-get booleans (substring sql (+ i 1) (- to 1)))) (after-boolean to) to) n))) ; "default" = 1 too
           ((char=? c #\?) (display "$" out) (display n out) (loop (+ i 1) (+ n 1)))
           ((word? c) (loop (after-word (substring sql i (skip i word?)) (skip i word?)) n))
           (else (write-char c out) (loop (+ i 1) n))))))))

;;; Values

;; 0 and 1 come back for booleans, bytes for bytea, as from SQLite; json, uuid … are text
(defcatalog-default
  ((16) (lambda (x) (if (member x '(#t 1)) "t" "f")) (lambda (s) (if (string=? s "t") 1 0)))
  ((1042) identity (lambda (s) (let loop ((n (string-length s))) (if (and (> n 0) (char=? (string-ref s (- n 1)) #\space)) (loop (- n 1)) (substring s 0 n))))) ; CHAR(16) comes filled up with spaces
  ((1114) identity identity)               ; a DATETIME stays the text it is in SQLite
  ((17) identity (lambda (s) (hex-decode (substring s 2 (string-length s))))))  ; bytes: "\\x" and two letters for each

(def ranges '((21 . 32767) (23 . 2147483647) (20 . 9223372036854775807)))
(def no-uuid "00000000-0000-0000-0000-000000000000")
;; SQLite compares anything with anything; PostgreSQL ends the transaction over a number that is too big for a column or a text
;; that is no uuid. Who only looks (reads?) gets a value nothing has; what would be written is refused
(def (postgres-arguments statement args reads?)
  (let (types (postgresql-statement-params (interface-instance-object statement)))
    (unless (= (length types) (length args)) (error "a query with another number of values" (length types) (length args)))
    (map (lambda (type x)
           (cond
            ((not x) #f)
            ((u8vector? x) (if (= type 17) (string-append "\\x" (hex-encode x)) (error "bytes for a column that takes none")))
            ((eq? x #t) "1")
            ((assv type ranges)
             => (lambda (p)
                  (let ((most (cdr p)) (n (if (string? x) (string->number x) x)))
                    (cond ((and (exact-integer? n) (<= (- -1 most) n most)) (number->string n)) ((not reads?) (error "this number doesn't fit" x)) ((and (real? n) (> n 0)) (number->string most)) (else (number->string (- -1 most)))))))
            ((and (= type 2950) (string? x)) (cond ((rx-find "^[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$" x) x) (reads? no-uuid) (else (error "this isn't a uuid" x))))
            ((string? x) x) ((number? x) (number->string x)) (else (error "a value that isn't for a database" x))))
         types args)))
