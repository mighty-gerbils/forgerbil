;;; action-logs.ss: what jobs wrote (modules/actions/log.go). While a job runs its log lies in the database, in the tables Forgejo keeps such
;;; files in; when it is over it becomes a file, <data>/actions_log/<owner>/<repository>/<xx>/<task>.log.zst.
(import (only-in "issue-write" id-of) :std/io :std/string/misc (only-in "helpers" rfc3339 make-moment) "settings" "db" (only-in "issue-write" insert!) "model" "zstd")
(export #t)

(def (folder-of key default) (let (s (setting (string-append "storage." default ".PATH") (setting (string-append default ".PATH") default))) (if (string-prefix? "/" s) s (string-append (data-path) "/" s))))
(def (logs-folder) (folder-of "" "actions_log"))
(def (artifacts-folder) (folder-of "" "actions_artifacts"))
(def (safe-name name) (when (or (string=? name "") (string-prefix? "/" name) (string-index name #\nul) (member ".." (string-split name #\/))) (error "not a file's name" name)) name)
(def (log-path name) (string-append (logs-folder) "/" (safe-name name)))
(def (make-folders-for! path) (let loop ((l (cdr (string-split path #\/))) (at "")) (when (and (pair? l) (pair? (cdr l))) (let (at (string-append at "/" (car l))) (unless (file-exists? at) (with-catch (lambda (e) (unless (file-exists? at) (raise e))) (lambda () (create-directory at)))) (loop (cdr l) at)))))

;;; Files in the database: blocks of 32 KB

(def block 32768)
(def (stored name) (row "SELECT * FROM dbfs_meta WHERE full_path = ?" (stored-name name)))
(def (stored-name name) (string-append "actions_log/" name))
(def (micro) (inexact->exact (floor (* 1000000 (time->seconds (current-time))))))
(def (block-at id at) (value "SELECT blob_data FROM dbfs_data WHERE meta_id = ? AND blob_offset = ?" id at))
(def (keep-bytes! name offset bytes)        ; in a transaction
  (let* ((m (or (stored name) (begin (unless (zero? offset) (error "the beginning of this log is missing" name)) (insert! "dbfs_meta" 'full_path (stored-name name) 'block_size block 'file_size 0 'create_timestamp (micro) 'modify_timestamp (micro)) (stored name)))) (id (id-of m)) (size (hash-ref m 'block_size)) (n (u8vector-length bytes)))
    (when (< (hash-ref m 'file_size) offset) (error "a part of this log is missing" name))
    (let loop ((i 0))
      (when (< i n)
        (let* ((at (+ offset i)) (inside (modulo at size)) (start (- at inside)) (count (min (- n i) (- size inside))) (old (block-at id start)) (have (or old (u8vector))) (new (make-u8vector (max (+ inside count) (u8vector-length have)) 0)))
          (subu8vector-move! have 0 (u8vector-length have) new 0) (subu8vector-move! bytes i (+ i count) new inside)
          (if old (run! "UPDATE dbfs_data SET revision = revision + 1, blob_data = ? WHERE meta_id = ? AND blob_offset = ?" new id start) (insert! "dbfs_data" 'revision 1 'meta_id id 'blob_offset start 'blob_size (u8vector-length new) 'blob_data new))
          (loop (+ i count)))))
    (run! "UPDATE dbfs_meta SET modify_timestamp = ?, file_size = ? WHERE id = ?" (micro) (max (hash-ref m 'file_size) (+ offset n)) id)))
(def (stored-slice m start end)
  (let* ((size (hash-ref m 'block_size)) (end (min end (hash-ref m 'file_size))))
    (let loop ((at start) (out []))
      (if (>= at end) (apply u8vector-append (reverse out))
          (let* ((inside (modulo at size)) (b (or (block-at (id-of m) (- at inside)) (u8vector))) (stop (min size (+ inside (- end at)))) (whole (if (< (u8vector-length b) stop) (u8vector-append b (make-u8vector (- stop (u8vector-length b)) 0)) b)))
            (loop (+ at (- stop inside)) (cons (subu8vector whole inside stop) out)))))))
(def (forget-stored! name) (let (m (stored name)) (when m (within* (lambda () (run! "DELETE FROM dbfs_data WHERE meta_id = ?" (id-of m)) (run! "DELETE FROM dbfs_meta WHERE id = ?" (id-of m)))))))
(def (within* thunk) (if (in-one?) (thunk) (in-transaction thunk)))

;;; Lines: when, a space, what

(def most-in-line 65536)
(def (log-line-of seconds nanos content)    ; content: bytes; => bytes with the line's end
  (let* ((content (escaped content)) (part (number->string (quotient nanos 100))))
    (u8vector-append (string->utf8 (string-append (substring (rfc3339 (make-moment seconds "+0000")) 0 19) "." (make-string (- 7 (string-length part)) #\0) part "Z ")) (if (> (u8vector-length content) most-in-line) (subu8vector content 0 most-in-line) content) (u8vector 10))))
(def (escaped b)                            ; a line's end within becomes \n in two letters
  (if (not (memv 10 (u8vector->list b))) b (list->u8vector (let loop ((l (u8vector->list b))) (cond ((null? l) []) ((eqv? (car l) 10) (cons* 92 110 (loop (cdr l)))) (else (cons (car l) (loop (cdr l)))))))))
;; where each line begins, as Go's varints with a sign
(def (indexes->bytes l)
  (let (out (open-output-u8vector)) (for-each (lambda (n) (let loop ((n (* 2 n))) (if (< n 128) (write-u8 n out) (begin (write-u8 (bitwise-ior 128 (bitwise-and n 127)) out) (loop (arithmetic-shift n -7)))))) l) (get-output-u8vector out)))
(def (bytes->indexes b)
  (let loop ((i 0) (n 0) (shift 0) (out []))
    (if (>= i (u8vector-length b)) (reverse out)
        (let* ((x (u8vector-ref b i)) (n (+ n (arithmetic-shift (bitwise-and x 127) shift)))) (if (< x 128) (loop (+ i 1) 0 0 (cons (quotient n 2) out)) (loop (+ i 1) n (+ shift 7) out))))))
(def (indexes-of task) (let (b (hash-ref task 'log_indexes)) (if (u8vector? b) (bytes->indexes b) [])))

;;; When it is over: a file

(def (store-log! name)                      ; => is it there now?
  (let (m (stored name))
    (and m
         (let* ((path (log-path name)) (aside (string-append path ".new")) (size (hash-ref m 'file_size)) (at 0))
           (make-folders-for! path)
           (call-with-output-file aside
             (lambda (port)
               (let ((read (lambda () (and (< at size) (let (b (stored-slice m at (+ at 131072))) (set! at (+ at (u8vector-length b))) b)))) (write (lambda (b) (write-subu8vector b 0 (u8vector-length b) port))))
                 (if (string-suffix? ".zst" name) (seekable-zstd read write) (let loop () (let (b (read)) (when b (write b) (loop))))))))
           (rename-file aside path) #t))))
(def (has-log? task) (not (string=? (text (hash-ref task 'log_filename)) "")))
(def (part-of-file path) (lambda (from count) (call-with-input-file path (lambda (port) (input-port-byte-position port from) (let* ((b (make-u8vector count)) (n (read-subu8vector b 0 count port))) (unless (= n count) (error "a log is shorter than it says" path)) b)))))
(def (log-slice task start end)             ; => bytes, or #f: there is none
  (let (name (text (hash-ref task 'log_filename)))
    (and (has-log? task) (not (on? (hash-ref task 'log_expired)))
         (if (on? (hash-ref task 'log_in_storage))
             (let (path (log-path name))
               (and (file-exists? path)
                    (let* ((size (file-size* path)) (at (part-of-file path))) (if (string-suffix? ".zst" name) (seekable-slice at size start end) (let (end (min end size)) (if (< start end) (at start (- end start)) (u8vector)))))))
             (let (m (stored name)) (and m (stored-slice m start end)))))))
(def (file-size* path) (file-info-size (file-info path)))
(def (remove-log! task)
  (when (has-log? task) (let (name (text (hash-ref task 'log_filename))) (if (on? (hash-ref task 'log_in_storage)) (let (p (log-path name)) (when (file-exists? p) (delete-file p))) (forget-stored! name)))))
