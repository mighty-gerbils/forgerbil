;;; git.ss: the git program, run without a shell. Nothing a visitor writes is given to it as an option: revisions are
;;; resolved behind --end-of-options, and after that only object ids are used.
(import :std/error :std/io :std/os/process :std/string/misc)
(export #t)

(def git-program (getenv "FORGERBIL_GIT" "/usr/bin/git"))
;; gxexec starts git for us: a fork of the server itself costs 15 ms and more, this under one; and git goes when the server does
(def starter (getenv "FORGERBIL_GXEXEC" (path-expand "~~bin/gxexec")))
(def starter? (file-exists? starter))
(unless starter? (displayln "forgerbil: no " starter ", so every git command takes 15 ms longer"))
(def more-environment (make-parameter []))   ; variables for the git commands started meanwhile
(def (environment more)
  (append more (more-environment) ["PATH=/usr/local/bin:/usr/bin:/bin" "LANG=C.UTF-8" (string-append "HOME=" (getenv "FORGERBIL_GIT_HOME" "/tmp")) "GIT_CONFIG_NOSYSTEM=1" "GIT_TERMINAL_PROMPT=0"
                 "GIT_CONFIG_COUNT=5" "GIT_CONFIG_KEY_0=safe.directory" "GIT_CONFIG_VALUE_0=*" "GIT_CONFIG_KEY_1=core.quotePath" "GIT_CONFIG_VALUE_1=false"
                 "GIT_CONFIG_KEY_2=core.hooksPath" "GIT_CONFIG_VALUE_2=/dev/null"
                 "GIT_CONFIG_KEY_3=core.logAllRefUpdates" "GIT_CONFIG_VALUE_3=true" "GIT_CONFIG_KEY_4=gc.reflogExpire" "GIT_CONFIG_VALUE_4=90"])) ; where branches were, for whoever has to get one back

(def (drain (reader : Reader) each)
  (let (buffer (make-u8vector 65536))
    (let loop ()
      (let (n (reader.read buffer 0 65536 0))
        (when (> n 0) (each buffer n) (loop))))))

(def (all-of reader)
  (let (parts [])
    (drain reader (lambda (b n) (set! parts (cons (subu8vector b 0 n) parts))))
    (apply u8vector-append (reverse parts))))

;; give: (lambda (stdin) …) writes what git reads, or #f; take: (lambda (stdout) …). => git's exit code and its errors.
;; seconds: git is ended when it takes longer; until: (lambda () …), asked each second, ends it too
(def (run-git directory args give take env: (env []) seconds: (seconds #f) until: (until #f))
  (using (p (start-process! git-program (cons "git" args) directory: directory environment: (environment env) gxexec: starter? helper: starter) : Process)
    (def over? #f)
    (when until (spawn (lambda () (let loop () (thread-sleep! 1) (unless over? (if (with-catch false until) (with-catch void (lambda () (p.signal 9))) (loop)))))))
    (when seconds (spawn (lambda () (thread-sleep! seconds) (unless over? (with-catch void (lambda () (p.signal 9)))))))
    (unwind-protect
     (let ((errors (spawn (lambda () (with-catch (lambda (_) (u8vector)) (lambda () (all-of (p.stderr)))))))
           (feeder (spawn (lambda ()
                            (with-catch void (lambda () (when give (give (p.stdin)))))
                            (with-catch void (lambda () (Closer-close (p.stdin))))))))
       (take (p.stdout))
       (using (end (p.wait) : ProcessExit) (set! over? #t) (values (or end.code -1) (utf8->string (thread-join! errors)))))
     (p.close))))

(def (git-bytes directory . args)           ; #f when git refuses
  (let* ((out #f) (take (lambda (r) (set! out (all-of r)))))
    (let-values (((code _) (run-git directory args #f take))) (and (eqv? code 0) out))))
(def (text-of bytes) (with-catch (lambda (_) (list->string (map integer->char (u8vector->list bytes)))) (lambda () (utf8->string bytes))))
(def (git-text directory . args) (let (b (apply git-bytes directory args)) (and b (text-of b))))

;;; What an id names never changes: such answers are kept, the newest four thousand or so. Keys begin with the folder and the full id.
(def kept (make-hash-table))
(def older (make-hash-table))
(def kept-lock (make-mutex 'kept))
(def absent (gensym))
(def (remembered key make)
  (let (v (with-lock kept-lock (lambda () (let (v (hash-ref kept key absent)) (if (eq? v absent) (hash-ref older key absent) v)))))
    (if (eq? v absent)
      (let (v (make))
        (when v (with-lock kept-lock (lambda () (when (> (hash-length kept) 2000) (set! older kept) (set! kept (make-hash-table))) (hash-put! kept key v))))
        v)
      v)))

;; a repository moved or went: nothing of it may be shown for the next one by its name
(def (forget-folder! directory)
  (with-lock kept-lock
    (lambda () (for-each (lambda (t) (for-each (lambda (k) (when (and (pair? k) (equal? (car k) directory)) (hash-remove! t k))) (hash-keys t))) [kept older]))))

(def (object-id? s) (and (string? s) (memv (string-length s) '(40 64)) (let loop ((i 0)) (or (= i (string-length s)) (let (c (string-ref s i)) (and (or (char<=? #\0 c #\9) (char<=? #\a c #\f)) (loop (+ i 1))))))))

;; a full ref or an object id => the commit's id, or #f
(def (commit-id directory revision)
  (let (s (git-text directory "rev-parse" "--verify" "--quiet" "--end-of-options" (string-append revision "^{commit}")))
    (let (id (and s (string-trim s))) (and (object-id? id) id))))

;; a name git takes for a branch or tag, and nothing it would read as something else
(def (ref-name? s)
  (and (not (string=? s "")) (not (string-contains s "..")) (not (string-contains s "@{"))
       (let loop ((i 0)) (or (= i (string-length s)) (let (c (string-ref s i)) (and (char>? c #\space) (not (memv c '(#\^ #\~ #\: #\? #\* #\[ #\\ #\delete))) (loop (+ i 1))))))))
(def (branch-commit directory name) (and (ref-name? name) (commit-id directory (string-append "refs/heads/" name))))
(def (split-nul s) (let (parts (string-split s #\nul)) parts))

;; every branch and tag: (full name . the commit's id), the newest first
(def (all-refs directory)
  (filter pair?
    (map (lambda (l)
           (let (f (string-split l #\space))
             (and (>= (length f) 2) (cons (car f) (if (and (pair? (cddr f)) (object-id? (caddr f))) (caddr f) (cadr f))))))
         (string-split (or (git-text directory "for-each-ref" "--sort=-creatordate" "--format=%(refname) %(objectname) %(*objectname)" "refs/heads/" "refs/tags/") "") #\newline))))
;; of those, the names below refs/heads/ or refs/tags/
(def (ref-names refs prefix)
  (map (lambda (r) (substring (car r) (string-length prefix) (string-length (car r)))) (filter (lambda (r) (string-prefix? prefix (car r))) refs)))

(defstruct commit (hash tree parents author-name author-email author-time author-zone committer-name committer-email committer-time committer-zone message) final: #t)
(def commit-format "%H%x00%T%x00%P%x00%an%x00%ae%x00%at%x00%ai%x00%cn%x00%ce%x00%ct%x00%ci%x00%B")
(def (zone iso) (substring iso (- (string-length iso) 5) (string-length iso)))
(def (read-commit directory id) (remembered [directory 'commit id] (lambda () (read-commit* directory id))))
(def (read-commit* directory id)
  (let (s (and (object-id? id) (git-text directory "log" "-1" (string-append "--format=" commit-format) id))) (and s (commit-of (pieces s)))))
(def (commit-of fields)
  (let* ((f (list->vector fields)) (at (cut vector-ref f <>)))
    (make-commit (at 0) (at 1) (string-split (at 2) #\space) (at 3) (at 4) (string->number (at 5)) (zone (at 6)) (at 7) (at 8) (string->number (at 9)) (zone (at 10))
                 (let (m (at 11)) (if (string-suffix? "\n" m) (substring m 0 (- (string-length m) 1)) m)))))
;; reads many at once, for read-commit to find
(def (load-commits! directory ids)
  (let (new (filter (lambda (id) (and (object-id? id) (not (remembered [directory 'commit id] (lambda () #f))))) ids))
    (when (pair? new)
      (let loop ((l (pieces (or (apply git-text directory "log" "--no-walk=unsorted" "-z" (string-append "--format=" commit-format) new) ""))))
        (when (>= (length* l 12) 12)
          (let-values (((one rest) (split-12 l))) (let (c (commit-of one)) (remembered [directory 'commit (commit-hash c)] (lambda () c))) (loop rest)))))))
(def (length* l most) (let loop ((l l) (n 0)) (if (or (null? l) (= n most)) n (loop (cdr l) (+ n 1)))))
(def (split-12 l) (let loop ((l l) (n 0) (out [])) (if (= n 12) (values (reverse out) l) (loop (cdr l) (+ n 1) (cons (car l) out)))))
(def (pieces s)                             ; string-split drops an empty last piece
  (let loop ((i 0) (start 0) (out []))
    (cond ((= i (string-length s)) (reverse (cons (substring s start i) out)))
          ((char=? (string-ref s i) #\nul) (loop (+ i 1) (+ i 1) (cons (substring s start i) out)))
          (else (loop (+ i 1) start out)))))

(defstruct entry (mode type id size name) final: #t)
(def (entry-of line)                        ; "100644 blob <id>      12\tname"
  (let* ((tab (string-index line #\tab)) (f (filter (lambda (x) (not (string=? x ""))) (string-split (substring line 0 tab) #\space))))
    (make-entry (car f) (cadr f) (caddr f) (string->number (cadddr f)) (substring line (+ tab 1) (string-length line)))))
(def (list-tree directory tree) (if (object-id? tree) (remembered [directory 'tree tree] (lambda () (list-tree* directory tree))) (list-tree* directory tree)))
(def (list-tree* directory tree)
  (map entry-of (filter (lambda (l) (string-index l #\tab)) (split-nul (or (git-text directory "ls-tree" "-l" "-z" tree) "")))))
;; the entry at a path below a tree, walked name by name
(def (entry-at directory tree names)
  (let loop ((tree tree) (names names))
    (let (found (find (lambda (e) (string=? (entry-name e) (car names))) (list-tree directory tree)))
      (cond ((not found) #f) ((null? (cdr names)) found)
            ((equal? (entry-type found) "tree") (loop (entry-id found) (cdr names))) (else #f)))))

;; name => the id of the last commit that changed it, for the entries of a folder ("" or "a/b/")
(def (last-commits directory commit folder names) (remembered [directory 'last commit folder] (lambda () (last-commits* directory commit folder names))))
(def (last-commits* directory commit folder names)
  (let ((wanted (let (t (make-hash-table-string)) (for-each (cut hash-put! t <> #t) names) t)) (table (make-hash-table-string)) (left (length names)) (id #f) (rest (u8vector)))
    (def (take-line line)
      (cond ((string-prefix? "commit " line) (set! id (substring line 7 (string-length line))))
            ((string-prefix? folder line)
             (let* ((below (substring line (string-length folder) (string-length line))) (slash (string-index below #\/)) (name (if slash (substring below 0 slash) below)))
               (when (and (hash-get wanted name) (not (hash-get table name))) (hash-put! table name id) (set! left (- left 1)))))))
    (let/cc done
      (run-git directory (append ["--literal-pathspecs" "log" "--format=commit %H" "--name-only" "--no-renames" "-z" "-c" commit "--"] (if (string=? folder "") [] [folder])) #f
               (lambda (out)
                 (drain out
                   (lambda (b n)
                     (let* ((all (u8vector-append rest (subu8vector b 0 n))) (size (u8vector-length all)))
                       (let loop ((i 0) (start 0))
                         (if (= i size) (set! rest (subu8vector all start size))
                           (if (memv (u8vector-ref all i) '(0 10))
                             (begin (when (> i start) (take-line (text-of (subu8vector all start i)))) (if (zero? left) (done (void)) (loop (+ i 1) (+ i 1))))
                             (loop (+ i 1) start))))))))))
    table))

;; how many commits lead to this one; the last one that changed a path; a small file's bytes
(def (commit-count directory id) (remembered [directory 'count id] (lambda () (string->number (string-trim (or (git-text directory "rev-list" "--count" id) "0"))))))
(def (last-change directory id path)
  (remembered [directory 'change id path]
    (lambda () (let (s (string-trim (or (git-text directory "--literal-pathspecs" "log" "-1" "--format=%H" id "--" path) ""))) (if (object-id? s) s id)))))
(def (blob directory e)
  (let (read (lambda () (git-bytes directory "cat-file" "blob" (entry-id e))))
    (if (< (or (entry-size e) 0) 100000) (remembered [directory 'blob (entry-id e)] read) (read))))
