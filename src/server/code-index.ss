;;; code-index.ss: the words of the code in all repositories, to be searched ([indexer] REPO_INDEXER_…; modules/indexer/code). Each repository has
;;; a small SQLite file of its own, <data>/indexers/forgerbil-code/<id>.db, so whoever searches opens only those of repositories they may read:
;;; WHICH those are is asked in code-search.ss, nothing here knows about rights. SQLite stops every thread while it works, and in one file it is soon
;;; done. A file has the words, which files have them, and the ids of what was read; the code itself is always read from git.
;;; What has changed is found by comparing the files of the default branch with those known, whatever happened between; each hour all repositories
;;; are looked at. The state is kept here, not in repo_indexer_status: there a Forgejo on the same data finds how far its own index is.
(import "../text/lists" :std/error :std/io :std/db/interface :std/db/sqlite :std/string/misc
        "settings" (only-in "helpers" current-seconds) (only-in "db" rows after-commit!) "events" "git" "glob" (only-in "model" repo-by-id repo-path on? text)
        (only-in "web" log-line) (only-in "colours" file-language) (only-in "../highlight/linguist" vendored?))
(export index-on? index-ready? start-index! index-soon! index-anew! indexed-commit index-hits phrases-of match-of first-match)

(def (index-on?) (setting-on? "indexer.REPO_INDEXER_ENABLED" #f))
(def ready? #f)
(def (index-ready?) ready?)

;; of one repository at most: files, and bytes of text; what is beyond isn't found
(def most-files 100000)
(def most-text 536870912)
(def (largest) (max 0 (or (string->number (setting "indexer.MAX_FILE_SIZE" "1048576")) 1048576)))

;;; Words: a run of letters or of digits, parted within camelCase too, in small letters; of Chinese and the like each character. What is
;;; searched for is taken apart the same way, so `indexRepo(id)` finds these three words in a row, whatever stands between them

(def (each-word (s : :string) use)          ; (use from to)
  (let (n (string-length s))
    (def (class i)                          ; 1 small letter, 2 capital, 3 digit, 4 a word by itself, 0 none of them
      (let* ((c (string-ref s i)) (k (char->integer c)))
        (cond ((< k 128) (cond ((<= 97 k 122) 1) ((<= 65 k 90) 2) ((<= 48 k 57) 3) (else 0)))
              ((char-alphabetic? c) (cond ((>= k #x2E80) 4) ((char-upper-case? c) 2) (else 1)))
              ((char-numeric? c) 3) (else 0))))
    (def (run i k) (if (and (< i n) (eqv? (class i) k)) (run (+ i 1) k) i))
    (let loop ((i 0))
      (when (< i n)
        (let (k (class i))
          (case k
            ((0) (loop (+ i 1)))
            ((4) (use i (+ i 1)) (loop (+ i 1)))
            ((2)                            ; HTTPServer: http, server
             (let (j (run (+ i 1) 2))
               (cond ((not (and (< j n) (eqv? (class j) 1))) (use i j) (loop j))
                     ((= j (+ i 1)) (let (end (run j 1)) (use i end) (loop end)))
                     (else (use i (- j 1)) (loop (- j 1))))))
            (else (let (end (run i k)) (use i end) (loop end)))))))))
(def (word s from to) (string-downcase (substring s from (min to (+ from 100)))))
(def (words-of s) (let (out []) (each-word s (lambda (from to) (set! out (cons (word s from to) out)))) (reverse out)))
(def (words-text s) (call-with-output-string (lambda (port) (each-word s (lambda (from to) (display (word s from to) port) (write-char #\space port))))))

;; what somebody looks for => ((word …) …): one row of words, or with any? each piece between blanks for itself; at most 32 words
(def (phrases-of s any?)
  (let* ((s (if (> (string-length s) 1000) (substring s 0 1000) s)) (l (if any? (string-split (string-map (lambda (c) (if (char-whitespace? c) #\space c)) s) #\space) [s])))
    (let loop ((l (map words-of l)) (left 32) (out []))
      (cond ((or (null? l) (<= left 0)) (reverse out)) ((null? (car l)) (loop (cdr l) left out))
            (else (let (p (first-few (car l) left)) (loop (cdr l) (- left (length p)) (cons p out))))))))
(def (first-few l n) (if (or (null? l) (<= n 0)) [] (cons (car l) (first-few (cdr l) (- n 1)))))
;; as FTS5 wants it: there are only letters and digits in a word, so nothing in it can mean anything else
(def (match-of phrases) (string-join (map (lambda (p) (string-append "\"" (string-join p " ") "\"")) phrases) " OR "))
;; where one of them is first in a text => (from . to), or #f
(def (first-match s phrases)
  (let* ((l []) (v (begin (each-word s (lambda (from to) (set! l (cons (cons from to) l)))) (list->vector (reverse l)))) (n (vector-length v)))
    (def (here? i p)
      (or (null? p) (and (< i n) (let (at (vector-ref v i)) (and (= (min 100 (- (cdr at) (car at))) (string-length (car p))) (string=? (word s (car at) (cdr at)) (car p)))) (here? (+ i 1) (cdr p)))))
    (let loop ((i 0))
      (and (< i n)
           (let (p (find (cut here? i <>) phrases)) (if p (cons (car (vector-ref v i)) (cdr (vector-ref v (+ i (length p) -1)))) (loop (+ i 1))))))))

;;; The files. One lock for all: nobody reads one while it is written, for SQLite would wait, and everybody with it

(def (folder)
  (let* ((p (setting "indexer.REPO_INDEXER_PATH" (string-append (data-path) "/indexers/repos.bleve"))) (p (if (string-prefix? "/" p) p (string-append (work-path) "/" p))))
    (string-append (substring p 0 (string-rindex p #\/)) "/forgerbil-code")))
(def (file-of id) (string-append (folder) "/" (number->string id) ".db"))
(def index-lock (make-mutex 'code-index))
(def (ask db sql . args)                    ; => a vector for each row, or the value when it is only one
  (using ((db db : Driver) (stmt (db.prepare sql) : Statement))
    (unwind-protect
     (begin (stmt.bind! args)
            (using (q (stmt.query) : Query) (q.start!) (let loop ((out [])) (if (eof-object? (q.fetch!)) (reverse out) (loop (cons (q.row) out))))))
     (stmt.close))))
(def version 1)
(def tables
  ["CREATE TABLE state (created INTEGER NOT NULL, commit_id TEXT NOT NULL, rules TEXT NOT NULL)"
   "CREATE TABLE file (id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, blob TEXT NOT NULL, language TEXT NOT NULL, indexed INTEGER NOT NULL, has_words INTEGER NOT NULL)"
   "CREATE VIRTUAL TABLE words USING fts5(code, content='', contentless_delete=1, tokenize='unicode61 remove_diacritics 0')"
   (string-append "PRAGMA user_version = " (number->string version))])
;; use gets the file of a repository, opened; #f when there is none, or one of another version. What wasn't committed when use fails is undone
(def (with-index id make? use)
  (with-lock index-lock
    (lambda ()
      (let (path (file-of id))
        (and (or make? (file-exists? path))
             (let (db (sqlite-open path))
               (unwind-protect
                (begin
                  (when (and make? (equal? (ask db "PRAGMA user_version") [0])) (ask db "BEGIN") (for-each (cut ask db <>) tables) (ask db "COMMIT"))
                  (and (equal? (ask db "PRAGMA user_version") [version]) (use db)))
                (Closer-close db))))))))
(def (state-of db) (let (l (ask db "SELECT created, commit_id, rules FROM state")) (and (pair? l) (vector->list (car l)))))
(def (forget-index! id) (with-lock index-lock (lambda () (for-each (lambda (end) (let (path (string-append (file-of id) end)) (when (file-exists? path) (delete-file path)))) '("" "-journal")))))
;; how far a repository's code is known
(def (indexed-commit id) (with-catch false (lambda () (let (state (with-index id #f state-of)) (and state (cadr state))))))

;; what fits in one repository, whose rights the caller has asked for => (commit #(path language blob when) …), or #f: nothing is known of it.
;; created: when it was made: after a backup was brought back the same number may be another repository
(def (index-hits id created match path language most)
  (with-catch
   (lambda (e) (if (sql-error? e) (begin (damaged! id e) #f) (raise e)))
   (lambda ()
     (with-index id #f
       (lambda (db)
         (let (state (state-of db))
           (when (and state (not (eqv? (car state) created))) (index-soon! id)) ; it isn't that repository's: don't wait for the next round
           (and state (eqv? (car state) created)
                (cons (cadr state)
                      (apply ask db (string-append "SELECT f.path, f.language, f.blob, f.indexed FROM words CROSS JOIN file f ON f.id = words.rowid WHERE words MATCH ?"
                                                   (if (string=? language "") "" " AND f.language = ?") (if (string=? path "") "" " AND (f.path = ? OR substr(f.path, 1, ?) = ?)") " ORDER BY words.rowid LIMIT ?")
                             (append [match] (if (string=? language "") [] [language]) (if (string=? path "") [] [path (+ 1 (string-length path)) (string-append path "/")]) [most]))))))))))
(def (damaged! id e) (unless (memv id anew) (log-line "error: the index of code of repository " id " is made anew: " (words-of-error e)) (index-anew! id)))
(def (words-of-error e) (call-with-output-string (cut display-exception e <>)))

;;; Bringing a repository's file up to date

(def (globs name) (filter-map (cut glob <> "./") (map string-downcase (words-setting name ""))))
(def (rules) (string-join (cons (number->string (largest)) (map (cut setting <> "") '("indexer.REPO_INDEXER_INCLUDE" "indexer.REPO_INDEXER_EXCLUDE" "indexer.REPO_INDEXER_EXCLUDE_VENDORED"))) "\n"))
(def (kind-wanted? repo)
  (let ((types (words-setting "indexer.REPO_INDEXER_REPO_TYPES" "sources,forks,mirrors,templates")) (is? (lambda (k) (on? (hash-ref repo k)))))
    (and (or (member "forks" types) (not (is? 'is_fork))) (or (member "mirrors" types) (not (is? 'is_mirror))) (or (member "templates" types) (not (is? 'is_template)))
         (or (member "sources" types) (is? 'is_fork) (is? 'is_mirror) (is? 'is_template)))))
(def (index-repo! id)
  (let* ((repo (repo-by-id id)) (directory (and repo (repo-path repo)))
         (commit (and repo (kind-wanted? repo) (file-exists? directory) (branch-commit directory (text (hash-ref repo 'default_branch))))))
    (if (not commit) (forget-index! id)
      (let ((created (hash-ref repo 'created_unix)) (rules (rules)) (state (and (not (anew? id)) (with-catch false (lambda () (with-index id #f state-of))))))
        (unless (equal? state [created commit rules])
          (unless (and state (eqv? (car state) created) (equal? (caddr state) rules)) (forget-index! id)) ; half done, another's, damaged or made by other rules
          (update! id directory commit)
          (change! id (lambda (db) (ask db "DELETE FROM state") (ask db "INSERT INTO state (created, commit_id, rules) VALUES (?, ?, ?)" created commit rules))))))))
;; then it rests as long as it took: nobody waits for this
(def (change! id use)
  (let (start (time->seconds (current-time)))
    (with-index id #t (lambda (db) (ask db "BEGIN") (use db) (ask db "COMMIT")))
    (thread-sleep! (min 2 (max .001 (- (time->seconds (current-time)) start))))))

(def (files-of directory commit)            ; => ((path blob size) …), without links and submodules
  (let* ((b (or (git-bytes directory "ls-tree" "-r" "-l" "-z" "--full-tree" commit) (error "git can't list the files" directory commit))) (n (u8vector-length b)))
    (let loop ((i 0) (from 0) (count 0) (out []))
      (cond
       ((or (= i n) (= count most-files)) (reverse out))
       ((not (zero? (u8vector-ref b i))) (loop (+ i 1) from count out))
       (else
        (let* ((s (text-of (subu8vector b from i))) (tab (string-index s #\tab)) (f (if tab (filter (lambda (w) (not (string=? w ""))) (string-split (substring s 0 tab) #\space)) [])) (size (and (= (length f) 4) (string->number (cadddr f)))))
          (if (and size (member (car f) '("100644" "100755"))) (loop (+ i 1) (+ i 1) (+ count 1) (cons [(substring s (+ tab 1) (string-length s)) (caddr f) size] out))
            (loop (+ i 1) (+ i 1) count out))))))))
(def (forget-file! db id words?) (when words? (ask db "DELETE FROM words WHERE rowid = ?" id)) (ask db "DELETE FROM file WHERE id = ?" id))
;; words: a text, or #f for a file that isn't searched: known, so that it isn't looked at again
(def (keep-file! db path blob language words)
  (for-each (lambda (r) (forget-file! db (vector-ref r 0) (eqv? 1 (vector-ref r 1)))) (ask db "SELECT id, has_words FROM file WHERE path = ?" path))
  (ask db "INSERT INTO file (path, blob, language, indexed, has_words) VALUES (?, ?, ?, ?, ?)" path blob language (current-seconds) (if words 1 0))
  (when words (ask db "INSERT INTO words (rowid, code) VALUES (?, ?)" (car (ask db "SELECT last_insert_rowid()")) words)))
(def (in-parts l n use) (let loop ((l l) (part []) (k 0)) (cond ((or (= k n) (and (null? l) (> k 0))) (use part) (loop l [] 0)) ((pair? l) (loop (cdr l) (cons (car l) part) (+ k 1))))))

(def (update! id directory commit)
  (let ((known (make-hash-table-string)) (present (make-hash-table-string)) (there (files-of directory commit)) (include (globs "indexer.REPO_INDEXER_INCLUDE")) (exclude (globs "indexer.REPO_INDEXER_EXCLUDE")) (vendored-out? (setting-on? "indexer.REPO_INDEXER_EXCLUDE_VENDORED" #t)) (largest (largest)) (left most-text))
    (def (wanted? f)
      (let ((name (string-downcase (car f))) (size (caddr f)))
        (and (< 0 size (+ largest 1)) (<= size left) (not (ormap (lambda (g) (g name)) exclude)) (or (null? include) (ormap (lambda (g) (g name)) include)) (not (and vendored-out? (vendored? (car f))))
             (begin (set! left (- left size)) #t))))
    (with-index id #t (lambda (db) (for-each (lambda (r) (hash-put! known (vector-ref r 0) r)) (ask db "SELECT path, blob, id, has_words FROM file"))))
    (for-each (lambda (f) (hash-put! present (car f) #t)) there)
    (in-parts (filter (lambda (r) (not (hash-get present (vector-ref r 0)))) (map cdr (hash->list known))) 200
      (lambda (part) (change! id (lambda (db) (for-each (lambda (r) (forget-file! db (vector-ref r 2) (eqv? 1 (vector-ref r 3)))) part)))))
    (for-each (lambda (f) (let (r (hash-get known (car f))) (when (and r (eqv? 1 (vector-ref r 3)) (equal? (vector-ref r 1) (cadr f))) (set! left (- left (caddr f)))))) there)
    (let loop ((l (filter (lambda (f) (let (r (hash-get known (car f))) (not (and r (equal? (vector-ref r 1) (cadr f)))))) there)) (read []) (passed []))
      (if (pair? l) (if (wanted? (car l)) (loop (cdr l) (cons (car l) read) passed) (loop (cdr l) read (cons (car l) passed)))
        (begin
          (in-parts passed 200 (lambda (part) (change! id (lambda (db) (for-each (lambda (f) (keep-file! db (car f) (cadr f) "" #f)) part)))))
          (when (pair? read) (read-files! id directory (reverse read))))))))
(def (read-files! id directory files)
  (let ((waiting []) (size 0))
    (def (write!) (when (pair? waiting) (let (l (reverse waiting)) (set! waiting []) (set! size 0) (change! id (lambda (db) (for-each (lambda (f) (apply keep-file! db f)) l))))))
    (run-git directory ["cat-file" "--batch"]
      (lambda ((in : Writer)) (for-each (lambda (f) (let (b (string->utf8 (string-append (cadr f) "\n"))) (in.write b 0 (u8vector-length b)))) files))
      (lambda ((out : Reader))
        (let ((buffer (make-u8vector 65536)) (from 0) (to 0))
          (def (more!) (set! from 0) (set! to (out.read buffer 0 65536 0)) (> to 0))
          (def (byte!) (and (or (< from to) (more!)) (let (b (u8vector-ref buffer from)) (set! from (+ from 1)) b)))
          (def (line!) (let loop ((l [])) (let (b (byte!)) (cond ((not b) (error "git ended too soon" directory)) ((= b 10) (list->string (reverse l))) (else (loop (cons (integer->char b) l)))))))
          (def (take! n)
            (let loop ((n n) (parts []))
              (cond ((zero? n) (u8vector-concatenate (reverse parts))) ((and (= from to) (not (more!))) (error "git ended too soon" directory))
                    (else (let* ((k (min n (- to from))) (p (subu8vector buffer from (+ from k)))) (set! from (+ from k)) (loop (- n k) (cons p parts)))))))
          (for-each
           (lambda (f)
             (let* ((head (string-split (line!) #\space)) (n (and (= (length head) 3) (string->number (caddr head)))) (bytes (if n (let (b (take! n)) (byte!) b) (u8vector))))
               (if (or (not n) (binary? bytes)) (set! waiting (cons [(car f) (cadr f) "" #f] waiting))
                 (let* ((s (text-of bytes)) (language (file-language (car f) (substring s 0 (min 16384 (string-length s))))))
                   (set! waiting (cons [(car f) (cadr f) (or language "") (words-text s)] waiting)) (set! size (+ size n))))
               (when (or (> size 524288) (>= (length waiting) 100)) (write!))))
           files))))
    (write!)))
(def (binary? bytes) (let (n (min 8000 (u8vector-length bytes))) (let loop ((i 0)) (and (< i n) (or (zero? (u8vector-ref bytes i)) (loop (+ i 1)))))))

;;; One thread does it, one repository after the other: those just changed first, then those of the hourly round

(def queue-lock (make-mutex 'code-queue))
(def soon [])
(def later [])
(def (index-soon! id) (with-lock queue-lock (lambda () (unless (memv id soon) (set! soon (append soon [id]))))))
;; only the one thread takes a file away: it may be in the middle of writing it
(def anew [])
(def (index-anew! id) (with-lock queue-lock (lambda () (unless (memv id anew) (set! anew (cons id anew))))) (index-soon! id))
(def (anew? id) (with-lock queue-lock (lambda () (and (memv id anew) (begin (set! anew (filter (lambda (x) (not (eqv? x id))) anew)) #t)))))
(def (next!)
  (with-lock queue-lock
    (lambda () (cond ((pair? soon) (let (id (car soon)) (set! soon (cdr soon)) id)) ((pair? later) (let (id (car later)) (set! later (cdr later)) id)) (else #f)))))
;; all repositories, the last changed first; files of those that are gone go. First the files, then the rows: a new one isn't taken for gone
(def (look-at-all!)
  (let* ((files (filter-map (lambda (name) (and (string-suffix? ".db" name) (string->number (substring name 0 (- (string-length name) 3))))) (directory-files (folder))))
         (ids (map (cut hash-ref <> 'id) (rows "SELECT id FROM repository ORDER BY updated_unix DESC, id DESC"))) (there (make-hash-table-eqv)))
    (for-each (cut hash-put! there <> #t) ids)
    (for-each (lambda (id) (unless (hash-get there id) (forget-index! id))) files)
    (with-lock queue-lock (lambda () (set! later ids)))))
(def (work!)
  (let loop ((round 0))
    (let (id (next!))
      (cond
       (id (with-catch (lambda (e) (log-line "error: code of repository " id ": " (words-of-error e)) (when (sql-error? e) (with-catch void (lambda () (forget-index! id))))) ; again with the next round
                       (lambda () (index-repo! id)))
           (loop round))
       ((>= (current-seconds) round) (with-catch (lambda (e) (log-line "error: index of code: " (words-of-error e))) look-at-all!) (loop (+ (current-seconds) 3600)))
       (else (thread-sleep! 1) (loop round))))))
(def (heard u repo kind more)
  (let (id (case kind
             ((push create delete) (and repo (pair? more) (string? (car more)) (string-prefix? "refs/heads/" (car more)) (hash-ref repo 'id)))
             ((default-branch repository) (and repo (hash-ref repo 'id))) ((fork) (hash-ref (car more) 'id)) (else #f)))
    (when (and id (> id 0)) (after-commit! (lambda () (index-soon! id))))))

(def (start-index!)
  (when (index-on?)
    (with-catch
     (lambda (e) (log-line "error: code can't be searched: " (words-of-error e)))
     (lambda ()
       (let (path (folder))
         (create-directory* (substring path 0 (string-rindex path #\/)))
         (unless (file-exists? path) (create-directory [path: path permissions: #o700])) ; words of private code are in there
         (let (db (sqlite-open ":memory:")) (unwind-protect (for-each (cut ask db <>) tables) (Closer-close db)))
         (set! ready? #t) (listen! heard) (spawn work!))))))
