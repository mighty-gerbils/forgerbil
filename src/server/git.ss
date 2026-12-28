;;; git.ss: the git program, run without a shell. Nothing a visitor writes is given to it as an option: revisions are
;;; resolved behind --end-of-options, and after that only object ids are used.
(import :std/error :std/io :std/os/process :std/string/misc (only-in "../text/lists" append-all) (only-in "../text/patterns" rx-find) (only-in "settings" ini settings-under) (only-in "places" program-at path-line scratch beside))
(export #t)

(def git-program (getenv "FORGERBIL_GIT" (program-at "/usr/bin/git")))
;; gxexec starts git for us: a fork of the server itself costs 15 ms and more, this under one; and git goes when the server does
(def starter (beside "FORGERBIL_GXEXEC" "libexec/forgerbil/gxexec" "/usr/local/bin/gxexec"))
(def starter? (file-exists? starter))
(unless starter? (displayln "forgerbil: no " starter ", so every git command takes 15 ms longer"))
(def more-environment (make-parameter []))   ; variables for the git commands started meanwhile
(def (environment more)
  (append more (more-environment) [path-line "LANG=C.UTF-8" (string-append "HOME=" (getenv "FORGERBIL_GIT_HOME" (scratch))) "GIT_CONFIG_NOSYSTEM=1" "GIT_TERMINAL_PROMPT=0"
                 "GIT_NO_REPLACE_OBJECTS=1" ; or refs/replace/… would show one commit in the place of another, also to whoever asks what a push changes
                 ] (git-settings)))
;; git's settings: Forgejo's own, then an administrator's ([git.config]), then what this server can't do without: of two for one key git takes the later.
;; They count before a repository's own file, and an option -c before them
(def usual-settings
  (append '(("diff.algorithm" . "histogram") ("core.logAllRefUpdates" . "true") ("gc.reflogExpire" . "90") ("transfer.fsckObjects" . "true"))
          (append-all (map (lambda (p) (map (lambda (k) (cons (string-append p k) "ignore")) '("badTimezone" "missingSpaceBeforeDate" "zeroPaddedFilemode"))) '("fsck." "fetch.fsck." "receive.fsck.")))))
(def needed-settings '(("safe.directory" . "*") ("core.quotePath" . "false") ("core.hooksPath" . "/dev/null")))
(def settings-of [#f])                      ; (the app.ini they are from . the variables that say them)
(def (git-settings)
  (let ((now settings-of) (from ini))
    (if (eq? (car now) from) (cdr now)
      (let (l (settings-variables (append usual-settings (chosen-settings) needed-settings))) (set! settings-of (cons from l)) l))))
(def (chosen-settings)                      ; a name that can't be one would have every git command fail
  (filter (lambda (p) (or (and (rx-find "^[A-Za-z][A-Za-z0-9-]*\\.([^\\x00\\n]*\\.)?[A-Za-z][A-Za-z0-9-]*$" (car p)) (not (rx-find "[\\x00\\n]" (cdr p))))
                          (begin (displayln "forgerbil: [git.config] " (car p) " is no setting of git's, it is passed over") #f)))
          (settings-under "git.config.")))
(def (settings-variables l)
  (let loop ((l l) (n 0) (out []))
    (if (null? l) (cons (string-append "GIT_CONFIG_COUNT=" (number->string n)) (reverse out))
      (let (n* (number->string n)) (loop (cdr l) (+ n 1) (cons* (string-append "GIT_CONFIG_VALUE_" n* "=" (cdar l)) (string-append "GIT_CONFIG_KEY_" n* "=" (caar l)) out))))))

(def (drain (reader : Reader) each)
  (let (buffer (make-u8vector 65536))
    (let loop ()
      (let (n (reader.read buffer 0 65536 0))
        (when (> n 0) (each buffer n) (loop))))))

(def (all-of reader)
  (let (parts [])
    (drain reader (lambda (b n) (set! parts (cons (subu8vector b 0 n) parts))))
    (u8vector-concatenate (reverse parts))))
(def (begin-of reader most)                 ; all is read, so much is kept
  (let ((parts []) (left most))
    (drain reader (lambda (b n) (let (k (min n left)) (when (> k 0) (set! left (- left k)) (set! parts (cons (subu8vector b 0 k) parts))))))
    (u8vector-concatenate (reverse parts))))

;; what has to be over by a time: one thread looks each second
(def deadlines [])                          ; ((seconds . what ends it) …)
(def deadline-lock (make-mutex 'deadlines))
(def (now-in-seconds) (time->seconds (current-time)))
(def (deadline! seconds end!) (let (d (cons (+ (now-in-seconds) seconds) end!)) (with-lock deadline-lock (lambda () (set! deadlines (cons d deadlines)))) d))
(def (no-deadline! d) (with-lock deadline-lock (lambda () (set! deadlines (filter (lambda (x) (not (eq? x d))) deadlines)))))
(def deadline-thread
  (spawn (lambda ()
           (let loop ()
             (thread-sleep! 1)
             (let* ((at (now-in-seconds)) (late (with-lock deadline-lock (lambda () (filter (lambda (d) (< (car d) at)) deadlines)))))
               (for-each (lambda (d) (no-deadline! d) (with-catch void (cdr d))) late))
             (loop)))))

;; Comparing trees, git holds all that differs in memory, and a few small trees can name 10^10 files (150 KB on the disk). So such a command gets a
;; gigabyte for what it makes (packs it maps aren't counted), and fails when it wants more. "$0" is git
(def within-memory "ulimit -d 1048576; exec \"$0\" \"$@\"")
(def (command-of args)
  (cond ((null? args) "") ((string=? (car args) "-c") (if (pair? (cdr args)) (command-of (cddr args)) "")) ((string-prefix? "-" (car args)) (command-of (cdr args))) (else (car args))))
(def (comparing? args)
  (or (member (command-of args) '("merge-tree" "diff" "diff-tree" "show" "blame" "format-patch"))
      (ormap (cut member <> '("--name-only" "--name-status" "--numstat" "--shortstat" "--raw" "--cherry-pick")) args)))

;; give: (lambda (stdin) …) writes what git reads, or #f; take: (lambda (stdout) …). => git's exit code and its errors.
;; seconds: git is ended when it takes longer; until: (lambda () …), asked each second, ends it too: the code is -1 then. sparing?: with a limit of memory
(def (run-git directory args give take env: (env []) seconds: (seconds #f) until: (until #f) sparing?: (sparing? (comparing? args)))
  (using (p (start-process! (if sparing? "/bin/sh" git-program) (if sparing? (cons* "sh" "-c" within-memory git-program args) (cons "git" args)) directory: directory environment: (environment env) gxexec: starter? helper: starter) : Process)
    (def over? #f)
    (def (end!) (unless over? (with-catch void (lambda () (p.signal 9)))))
    (def deadline (and seconds (deadline! seconds end!)))
    (when until (spawn (lambda () (let loop () (thread-sleep! 1) (unless over? (if (with-catch false until) (end!) (loop)))))))
    (unwind-protect
     (let ((errors (spawn (lambda () (with-catch (lambda (_) (u8vector)) (lambda () (begin-of (p.stderr) 65536))))))
           (feeder (spawn (lambda ()
                            (with-catch void (lambda () (when give (give (p.stdin)))))
                            (with-catch void (lambda () (Closer-close (p.stdin))))))))
       (take (p.stdout))
       (using (end (p.wait) : ProcessExit) (set! over? #t) (values (or end.code -1) (text-of (thread-join! errors)))))
     (begin (set! over? #t) (when deadline (no-deadline! deadline)) (p.close)))))

;;; What git says, as a whole. Everybody can push what makes it endless, so it is limited in time and size, and what was cut short is never taken
;;; for an answer: it is raised as an error. So a check that can't be done refuses, and `remembered` keeps nothing of it.

(def most-of-git (make-parameter 67108864))  ; the ids of a million and a half commits, the names of half a million files
(def (git-seconds args) (let (c (command-of args)) (cond ((member c '("fetch" "clone" "repack" "gc")) 3600) ((member c '("merge-tree" "diff" "diff-tree")) 120) (else 300))))
;; => (values git's code, what it says, its errors)
(def (whole-git directory args give: (give #f) env: (env []) seconds: (seconds (git-seconds args)))
  (let ((parts []) (size 0) (most (most-of-git)))
    (let-values (((code errors)
                  (let/cc stop
                    (run-git directory args give
                      (lambda (r) (drain r (lambda (b n) (set! size (+ size n)) (when (> size most) (stop 'large "")) (set! parts (cons (subu8vector b 0 n) parts)))))
                      env: env seconds: seconds))))
      (cond ((eq? code 'large) (error "git says more than can be held" (command-of args) directory))
            ((< code 0) (error "git took too long, or was ended" (command-of args) directory))
            ((and (not (zero? code)) (out-of-memory? errors)) (error "git wanted too much memory" (command-of args) directory)))
      (values code (u8vector-concatenate (reverse parts)) errors))))
(def (out-of-memory? errors)
  (ormap (lambda (l) (and (string-prefix? "fatal: " l) (let (l (string-downcase l)) (or (string-contains l "out of memory") (string-contains l "cannot allocate memory"))) #t)) (string-split errors #\newline)))
(def (git-bytes directory . args)           ; #f when git refuses
  (let-values (((code out _) (whole-git directory args))) (and (eqv? code 0) out)))
(def (text-of bytes) (with-catch (lambda (_) (list->string (map integer->char (u8vector->list bytes)))) (lambda () (utf8->string bytes))))
(def (git-text directory . args) (let (b (apply git-bytes directory args)) (and b (text-of b))))

;;; What an id names never changes: such answers are kept, the newest: 4,000 or 64 MB, whichever is less. Keys begin with the folder and the full id.
(def kept (make-hash-table))
(def older (make-hash-table))
(def kept-lock (make-mutex 'kept))
(def absent (gensym))
(def kept-bytes 0)
(def most-kept 33554432)                    ; in each of the two tables
(def most-of-one 8388608)                   ; what is larger is made again each time
;; how much memory a value takes, about; nobody counts further than most
(def (weight value most)
  (let loop ((todo [value]) (n 0))
    (if (or (null? todo) (> n most)) n
      (let ((x (car todo)) (rest (cdr todo)))
        (cond
         ((pair? x) (loop (cons* (car x) (cdr x) rest) (+ n 24)))
         ((string? x) (loop rest (+ n 16 (* 4 (string-length x)))))
         ((u8vector? x) (loop rest (+ n 16 (u8vector-length x))))
         ((vector? x) (parts x (vector-length x) vector-ref 0 rest n loop))
         ((##structure? x) (parts x (##structure-length x) field-at 1 rest n loop)) ; the first is its type, which all share
         (else (loop rest n)))))))
(def (parts x size at from rest n loop) (let each ((i from) (rest rest)) (if (< i size) (each (+ i 1) (let (v (at x i)) (if (or (pair? v) (string? v) (u8vector? v) (vector? v) (##structure? v)) (cons v rest) rest))) (loop rest (+ n 8 (* 8 size))))))
(def (field-at x i) (##unchecked-structure-ref x i #f #f))
(def (remembered key make)
  (let (v (with-lock kept-lock (lambda () (let (v (hash-ref kept key absent)) (if (eq? v absent) (hash-ref older key absent) v)))))
    (if (eq? v absent)
      (let (v (make))
        (when v
          (let (size (+ 200 (weight key most-of-one) (weight v most-of-one)))
            (when (<= size most-of-one)
              (with-lock kept-lock (lambda ()
                (when (or (>= (hash-length kept) 2000) (> (+ kept-bytes size) most-kept)) (set! older kept) (set! kept (make-hash-table)) (set! kept-bytes 0))
                (set! kept-bytes (+ kept-bytes size)) (hash-put! kept key v))))))
        v)
      v)))

;; a repository moved or went: nothing of it may be shown for the next one by its name
(def (forget-folder! directory)
  (with-lock kept-lock
    (lambda () (for-each (lambda (t) (for-each (lambda (k) (when (and (pair? k) (equal? (car k) directory)) (hash-remove! t k))) (hash-keys t))) [kept older]))))

(def (object-id? s) (and (string? s) (memv (string-length s) '(40 64)) (let loop ((i 0)) (or (= i (string-length s)) (let (c (string-ref s i)) (and (or (char<=? #\0 c #\9) (char<=? #\a c #\f)) (loop (+ i 1))))))))

;; a full ref or an object id => the commit's id, or #f. A full ref is that one only: for one that isn't there git would take a tag called refs/heads/x
(def (commit-id directory revision)
  (let (s (and (or (not (string-prefix? "refs/" revision)) (not (ref-name? revision)) (git-text directory "show-ref" "--verify" "--quiet" revision)) (git-text directory "rev-parse" "--verify" "--quiet" "--end-of-options" (string-append revision "^{commit}"))))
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
;; git takes commits whose author or date can't be read, and old repositories have some: those are of 1970
(def (zone iso)
  (let* ((n (string-length iso)) (z (if (< n 5) "" (substring iso (- n 5) n))))
    (if (and (not (string=? z "")) (memv (string-ref z 0) '(#\+ #\-)) (andmap char-numeric? (string->list (substring z 1 5)))) z "+0000")))
(def (unix-time s) (let (n (string->number s)) (if (and n (exact-integer? n) (<= 0 n 253402300799)) n 0)))
(def (read-commit directory id) (remembered [directory 'commit id] (lambda () (read-commit* directory id))))
(def (read-commit* directory id)
  (let (s (and (object-id? id) (git-text directory "log" "-1" (string-append "--format=" commit-format) id))) (and s (commit-of (pieces s)))))
(def (commit-of fields)
  (let* ((f (list->vector fields)) (at (cut vector-ref f <>)))
    (make-commit (at 0) (at 1) (string-split (at 2) #\space) (at 3) (at 4) (unix-time (at 5)) (zone (at 6)) (at 7) (at 8) (unix-time (at 9)) (zone (at 10))
                 (let (m (at 11)) (if (string-suffix? "\n" m) (substring m 0 (- (string-length m) 1)) m)))))
(def (in-lots l n)                         ; a list as lists of n: `apply` takes only so many, and `remembered` keeps only so many
  (let loop ((l l) (k 0) (part []) (out []))
    (cond ((null? l) (reverse (if (null? part) out (cons (reverse part) out)))) ((= k n) (loop l 0 [] (cons (reverse part) out))) (else (loop (cdr l) (+ k 1) (cons (car l) part) out)))))
;; the commits of these ids, however many, in few runs of git; #f for one that isn't there (any more)
(def (read-commits directory ids)
  (reverse (foldl (lambda (some out) (let (new (load-some! directory some)) (foldl (lambda (id out) (cons (hash-get new id) out)) out some))) [] (in-lots ids 500))))
;; reads many at once, for read-commit to find: the last thousand or two of them
(def (load-commits! directory ids) (for-each (cut load-some! directory <>) (in-lots ids 500)))
(def (load-some! directory ids)              ; => a table of them
  (let* ((table (make-hash-table-string)) (new (filter (lambda (id) (and (object-id? id) (let (c (remembered [directory 'commit id] (lambda () #f))) (when c (hash-put! table id c)) (not c)))) ids)))
    (when (pair? new)
      (let (s (apply git-text directory "log" "--no-walk=unsorted" "--ignore-missing" "-z" (string-append "--format=" commit-format) new))
        (if (not s) (for-each (lambda (id) (let (c (read-commit directory id)) (when c (hash-put! table id c)))) new)   ; one of them is no commit: then each by itself
          (let loop ((l (pieces s)))
            (when (>= (length* l 12) 12)
              (let-values (((one rest) (split-12 l))) (let (c (commit-of one)) (hash-put! table (commit-hash c) c) (remembered [directory 'commit (commit-hash c)] (lambda () c))) (loop rest)))))))
    table))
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
(def (list-tree directory tree) (or (if (object-id? tree) (remembered [directory 'tree tree] (lambda () (list-tree* directory tree))) (list-tree* directory tree)) []))
(def (list-tree* directory tree)            ; #f when git refuses
  (let (s (git-text directory "ls-tree" "-l" "-z" tree)) (and s (map entry-of (filter (lambda (l) (string-index l #\tab)) (split-nul s))))))
;; the entry at a path below a tree, walked name by name
(def (entry-at directory tree names)
  (let loop ((tree tree) (names names))
    (let (found (find (lambda (e) (string=? (entry-name e) (car names))) (list-tree directory tree)))
      (cond ((not found) #f) ((null? (cdr names)) found)
            ((equal? (entry-type found) "tree") (loop (entry-id found) (cdr names))) (else #f)))))

;; name => the id of the last commit that changed it, for the entries of a folder ("" or "a/b/"). Those git didn't get to in time are missing
(def (last-commits directory commit folder names)
  (let* ((part #f) (whole (remembered [directory 'last commit folder] (lambda () (let-values (((table whole?) (last-commits* directory commit folder names))) (if whole? table (begin (set! part table) #f)))))))
    (or whole part)))
(def (last-commits* directory commit folder names) ; => (values the table, whether git got to the end)
  (let ((wanted (let (t (make-hash-table-string)) (for-each (cut hash-put! t <> #t) names) t)) (table (make-hash-table-string)) (left (length names)) (until (+ (now-in-seconds) 300))
        (id #f) (parents []) (ahead (make-hash-table-string)) (meeting commit) (since 0) (tried 0)) ; ahead: parents not come to yet; meeting: the last commit all lines of history lead through
    (def (remaining) (if (= left (length names)) (+ left 1) left)) ; the folder itself is one more, until something is found
    (def mark (min 70 (quotient (* 3 (remaining)) 4)))
    ;; At the root git starts again and again from where nothing else is open, for the names still missing, when and as Forgejo does it: asked for fewer
    ;; names it passes over whole branches that brought nothing to them, and that is another answer, not only a sooner one
    (def (over! done)                       ; all of a commit was read
      (when id
        (set! since (+ since 1)) (when (zero? (hash-length ahead)) (set! meeting id) (set! since 0))
        (when (and (string=? folder "") (<= (remaining) mark)) (set! tried (+ tried 1)) (when (> (* 4 tried) (* 3 since)) (done meeting)))
        (for-each (cut hash-put! ahead <> #t) parents)))
    (def (take-line line done)              ; no name git writes begins with a /
      (cond ((string-prefix? "//" line) (over! done) (let (l (string-split (substring line 2 (string-length line)) #\space)) (set! id (car l)) (set! parents (filter object-id? (cdr l))) (hash-remove! ahead id)))
            ((string-prefix? folder line)
             (let* ((below (substring line (string-length folder) (string-length line))) (slash (string-index below #\/)) (name (if slash (substring below 0 slash) below)))
               (when (and (hash-get wanted name) (not (hash-get table name))) (hash-put! table name id) (set! left (- left 1)))))))
    (def (walk start done)                  ; => whether git got to the end; done: a commit to begin at once more, or #t
      (let-values (((code _)
       (run-git directory (append ["--literal-pathspecs" "log" "--format=//%H %P" "--parents" "--name-only" "--no-renames" "-z" "-c" start "--"]
                                  (cond ((not (string=? folder "")) [folder]) ((< (remaining) 70) (filter (lambda (n) (not (hash-get table n))) names)) (else []))) #f
               (lambda (out)
                 (let (rest (u8vector))
                  (drain out
                   (lambda (b n)
                     (let* ((all (u8vector-append rest (subu8vector b 0 n))) (size (u8vector-length all)))
                       (let loop ((i 0) (start 0))
                         (if (= i size) (set! rest (subu8vector all start size))
                           (if (memv (u8vector-ref all i) '(0 10))
                             (begin (when (> i start) (take-line (text-of (subu8vector all start i)) done)) (if (zero? left) (done #t) (loop (+ i 1) (+ i 1))))
                             (loop (+ i 1) start)))))))))
               seconds: (max 1 (- until (now-in-seconds))))))
        (eqv? code 0)))
    (let again ((start commit))
      (let (r (let/cc done (walk start done)))
        (if (string? r) (begin (set! id #f) (set! ahead (make-hash-table-string)) (set! mark (quotient (* 3 (remaining)) 4)) (again r)) (values table r))))))

;; how many commits lead to this one; the last one that changed a path; a small file's bytes
(def (commit-count directory id) (or (remembered [directory 'count id] (lambda () (let (s (git-text directory "rev-list" "--count" id)) (and s (string->number (string-trim s)))))) 0))
(def (last-change directory id path)
  (or (remembered [directory 'change id path]
        (lambda () (let* ((s (git-text directory "--literal-pathspecs" "log" "-1" "--format=%H" id "--" path)) (s (and s (string-trim s)))) (and s (if (object-id? s) s id)))))
      id))
;; All of a file. One of more than 32 MB isn't held in memory: who may meet such a file takes its beginning, or lets it through
(def (blob directory e)
  (when (> (or (entry-size e) 0) 33554432) (error "a file is too large to be held" (entry-name e) directory))
  (let (read (lambda () (git-bytes directory "cat-file" "blob" (entry-id e))))
    (if (< (or (entry-size e) 0) 100000) (remembered [directory 'blob (entry-id e)] read) (read))))
;; its first bytes, so many at most
(def (blob-start directory e most)
  (if (<= (or (entry-size e) (+ most 1)) most) (or (blob directory e) (u8vector))
    (let ((b (make-u8vector most)) (at 0))
      (let/cc enough
        (run-git directory ["cat-file" "blob" (entry-id e)] #f
          (lambda (out) (drain out (lambda (part n) (let (k (min n (- most at))) (subu8vector-move! part 0 k b at) (set! at (+ at k)) (when (= at most) (enough (void)))))))
          seconds: 120 sparing?: #t))
      (when (< at (min most (or (entry-size e) 0))) (error "git gave less of a file than there is" (entry-id e) directory))
      (subu8vector b 0 at))))
;; all of it, piece by piece: (take bytes how-many)
(def (blob-through directory e take)
  (let-values (((code errors) (run-git directory ["cat-file" "blob" (entry-id e)] #f (cut drain <> take) sparing?: #t))) (unless (eqv? code 0) (error "git could not give a file" errors))))
(def (blob-length directory e) (or (entry-size e) (blob-size directory (entry-id e))))
(def (blob-size directory id) (or (string->number (string-trim (or (git-text directory "cat-file" "-s" id) ""))) 0))
