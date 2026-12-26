;;; diff.ss: what a commit changed, as the diff pages show it (services/gitdiff/gitdiff.go): git's output read line by
;;; line, with limits, and made into the objects of the templates. The colours of a line are those it has by itself, as in Forgejo.
(import "../text/lists" :std/error :std/io :std/string/misc :std/text/diff "../text/patterns" :std/encoding/hex :std/crypto/digest
        "../template/value" "settings" "helpers" "db" "git" "odd" "colours")
(export most-lines read-diff read-patch file-object changed-files name-hash section-object (struct-out dline) make-expander excerpt-head opens? blob-lines lines-in sniff-image sniff-played empty-tree make-budget (struct-out dfile))

;; type: 1 the same, 2 added, 3 removed, 4 the head of a section; info: an expander, for a head
(defstruct dline (type left right match text info) final: #t)
(defstruct expander (path last-left last-right left right left-size right-size) final: #t)
(defstruct dfile (index name old-name type created? deleted? binary? lfs? renamed? submodule? sections added removed incomplete? too-long? mode old-mode) final: #t)

(def (positive name default) (let (n (string->number (setting name ""))) (if (and (exact-integer? n) (> n 0)) n default)))
(def (most-lines) (positive "git.MAX_GIT_DIFF_LINES" 1000)) ; of a file among others
(def longest 5000)                          ; bytes of a line that is shown
(def (empty-tree id) (if (= (string-length id) 64) "6ef19b41225c5369f1c104d45d8d85efa9b057b53b14b4b9b939dd74decc5321" "4b825dc642cb6eb9a060e54bf8d69288fbee4904"))
(def (name-hash name) (hex-encode (sha1 (string->utf8 name))))

;;; Reading

(def (next-newline (b : :u8vector) (from : :fixnum) (to : :fixnum))
  => :fixnum
  (let loop ((i from)) (if (and (fx< i to) (not (fx= (u8vector-ref b i) 10))) (loop (fx+ i 1)) (: i :fixnum))))

;; each line of what a reader gives, without its end: (each bytes long?). Of a line no more than 40,000 bytes are kept.
(def (each-line reader each)
  (let ((kept []) (size 0) (most 40000))
    (def (keep! b from to) (when (and (< size most) (< from to)) (set! kept (cons (subu8vector b from (min to (+ from (- most size)))) kept))) (set! size (+ size (- to from))))
    (def (give!)
      (let* ((all (if (and (pair? kept) (null? (cdr kept))) (car kept) (u8vector-concatenate (reverse kept)))) (n (u8vector-length all)) (n (if (and (> n 0) (= (u8vector-ref all (- n 1)) 13)) (- n 1) n)))
        (each (if (= n (u8vector-length all)) all (subu8vector all 0 n)) (>= size longest)) (set! kept []) (set! size 0)))
    (drain reader (lambda (b n) (let loop ((start 0)) (let (end (next-newline b start n)) (keep! b start end) (when (< end n) (give!) (loop (+ end 1)))))))
    (when (> size 0) (give!))))

(def (starts? b text) (let (n (string-length text)) (and (>= (u8vector-length b) n) (let loop ((i 0)) (or (= i n) (and (= (u8vector-ref b i) (char->integer (string-ref text i))) (loop (+ i 1))))))))
(def (after b text) (string-trim (text-of (subu8vector b (string-length text) (u8vector-length b)))))

;; "\\a/one name" "\\b/another": git quotes both, since the prefixes it was told to use have a backslash in them
(def (quoted-names b from)
  (let loop ((i from) (names []) (out #f))
    (if (>= i (u8vector-length b)) (reverse names)
      (let (c (u8vector-ref b i))
        (cond
         ((not out) (loop (+ i 1) names (and (= c 34) [])))
         ((= c 34) (loop (+ i 1) (cons (let (s (text-of (list->u8vector (reverse out)))) (if (> (string-length s) 3) (substring s 3 (string-length s)) "")) names) #f))
         ((and (= c 92) (< (+ i 1) (u8vector-length b)))
          (let (d (u8vector-ref b (+ i 1)))
            (if (and (<= 48 d 51) (< (+ i 3) (u8vector-length b)))
              (loop (+ i 4) names (cons (bitwise-and 255 (+ (* 64 (- d 48)) (* 8 (- (u8vector-ref b (+ i 2)) 48)) (- (u8vector-ref b (+ i 3)) 48))) out))
              (loop (+ i 2) names (cons (case (integer->char d) ((#\a) 7) ((#\b) 8) ((#\t) 9) ((#\n) 10) ((#\v) 11) ((#\f) 12) ((#\r) 13) (else d)) out)))))
         (else (loop (+ i 1) names (cons c out))))))))

;; a diff someone stored has them without quotes when they are plain: a/name b/name
(def (header-names b)
  (let (quoted (quoted-names b 11))
    (if (pair? quoted) quoted
      (let (m (rx-find "^diff --git (?:a|\\\\a)/(.*) (?:b|\\\\b)/(.*)$" (text-of b))) (if m (cdr m) [])))))

(def (hunk-numbers text)                    ; "@@ -1,8 +1,9 @@ …" => 1 8 1 9; a size of one isn't written, and is 0 here as in Forgejo
  (let (m (rx-find "^@@ -([0-9]+)(?:,([0-9]+))? \\+([0-9]+)(?:,([0-9]+))? @@" text)) (if m (apply values (map (lambda (s) (if s (string->number s) 0)) (cdr m))) (values 0 0 0 0))))

;; the files of git diff with these arguments; of each at most so many lines (#f: 20,000)
(def (read-patch text) (read-diff #f text 20000))
(def (read-diff directory arguments most repo-id: (repo-id 0)) ; repo-id: whose files in LFS are known as such; directory #f: arguments is the diff itself
  (let ((files []) (file #f) (in-hunks? #f) (count 0) (left 1) (right 1) (lfs? #f) (limit (or most 20000)))
    (def (begin-file! b)
      (let* ((names (header-names b)) (old (if (pair? names) (car names) "")) (new (if (and (pair? names) (pair? (cdr names))) (cadr names) old)))
        (set! file (make-dfile (+ 1 (length files)) new old 2 #f #f #f #f (not (string=? new old)) #f [] 0 0 #f #f "" "")) (set! files (cons file files))
        (set! in-hunks? #f) (set! count 0) (set! left 1) (set! right 1) (set! lfs? #f)))
    (def (head! b)
      (when (let (n (u8vector-length b)) (and (> n 7) (starts? (subu8vector b (- n 7) n) " 160000") (ormap (cut starts? b <>) '("old mode" "new mode" "new file" "deleted" "index")))) (set! (dfile-submodule? file) #t))
      (cond
       ((starts? b "old mode ") (set! (dfile-old-mode file) (after b "old mode ")))
       ((starts? b "new mode ") (set! (dfile-mode file) (after b "new mode ")))
       ((or (starts? b "rename from ") (starts? b "rename to ")) (set! (dfile-renamed? file) #t) (set! (dfile-type file) 4))
       ((or (starts? b "copy from ") (starts? b "copy to ")) (set! (dfile-renamed? file) #t) (set! (dfile-type file) 5))
       ((starts? b "new file") (set! (dfile-type file) 1) (set! (dfile-created? file) #t) (when (starts? b "new file mode ") (set! (dfile-mode file) (after b "new file mode "))))
       ((starts? b "deleted") (set! (dfile-type file) 3) (set! (dfile-deleted? file) #t))
       ((starts? b "similarity index 100%") (set! (dfile-type file) 4))
       ((starts? b "Binary") (set! (dfile-binary? file) #t))
       ((starts? b "+++ ") (set! in-hunks? #t))))
    (def (add! line) (when (null? (dfile-sections file)) (set! (dfile-sections file) [[]])) (set! (dfile-sections file) (cons (cons line (car (dfile-sections file))) (cdr (dfile-sections file)))))
    (def (full?) (and (>= count limit) (begin (set! (dfile-incomplete? file) #t) #t)))
    (def (hunk-line! c b long?)
      (set! count (+ count 1))
      (case c ((43) (set! (dfile-added file) (+ 1 (dfile-added file)))) ((45) (set! (dfile-removed file) (+ 1 (dfile-removed file)))))
      (when long? (set! (dfile-incomplete? file) #t) (set! (dfile-too-long? file) #t))
      (unless (full?)
        (let (text (text-of (subu8vector b 1 (min longest (u8vector-length b)))))
          (case c
            ((43) (add! (make-dline 2 0 right -1 text #f)) (set! right (+ right 1)))
            ((45) (add! (make-dline 3 left 0 -1 text #f)) (when (> left 0) (set! left (+ left 1))))
            (else (add! (make-dline 1 left right 0 text #f)) (set! left (+ left 1)) (set! right (+ right 1))))
          (cond
           ((string=? text "version https://git-lfs.github.com/spec/v1") (set! lfs? #t))
           ((and lfs? (rx-find "^oid sha256:(.{64})$" text))
            => (lambda (m) (when (value "SELECT id FROM lfs_meta_object WHERE repository_id = ? AND oid = ? LIMIT 1" repo-id (cadr m)) (set! (dfile-binary? file) #t) (set! (dfile-lfs? file) #t))))))))
    (def (line! b long?)
      (cond
       ((zero? (u8vector-length b)) (void))
       ((and (or (not in-hunks?) (= (u8vector-ref b 0) 100)) (starts? b "diff --git ")) (begin-file! b))
       ((not file) (void))
       ((not in-hunks?) (head! b))
       (else
        (let (c (u8vector-ref b 0))
          (case c
            ((64) (unless (full?)
                    (let (text (text-of b))
                      (let-values (((l n r m) (hunk-numbers text)))
                        (set! (dfile-sections file) (cons [(make-dline 4 0 0 0 text (make-expander (dfile-name file) (- left 1) (- right 1) l r n m))] (dfile-sections file)))
                        (set! left l) (set! right r)))))
            ((92) (full?))
            ((43 45 32) (hunk-line! c b long?)))))))
    (def (from-git)
     (let-values (((code errors)
                  (run-git directory (append ["--literal-pathspecs" "diff" "--no-color" "--no-ext-diff" "--no-textconv" "--src-prefix=\\a/" "--dst-prefix=\\b/" "-M"] arguments) #f (cut each-line <> line!))))
      (cond ((eqv? code 0)) ((out-of-memory? errors) (set! files (reverse (too-large-files directory arguments)))) (else (error "git diff failed" errors)))))
    (if directory (from-git) (for-each (lambda (l) (line! (string->utf8 l) #f)) (string-split arguments #\newline)))
    (for-each (lambda (f) (set! (dfile-sections f) (map (lambda (s) (paired (list->vector (reverse s)))) (reverse (dfile-sections f))))) files)
    (reverse files)))

;; git holds a file as a whole to compare it, and may not hold one of a gigabyte: then only what changed is said, not how
(def (too-large-files directory arguments)
  (let (n 0)
    (map (lambda (m)
           (let* ((name (field m 'Name [])) (old (field m 'OldName [])) (type (field m 'Type [])) (moved? (string? old)))
             (set! n (+ n 1))
             (make-dfile n name (if moved? old name) (if (eqv? type 0) 2 type) (eqv? type 1) (eqv? type 3) #f #f moved? #f [] 0 0 #t #f "" "")))
         (changed-files directory arguments 1))))

;; the first removed line of a run stands beside the first added one, and so on
(def (paired v)
  (let loop ((i 0) (last -1))
    (if (= i (vector-length v)) v
      (let (l (vector-ref v i))
        (case (dline-type l)
          ((3) (loop (+ i 1) (if (or (= i 0) (not (= 3 (dline-type (vector-ref v (- i 1)))))) i last)))
          ((2) (if (= last -1) (loop (+ i 1) -1)
                 (begin (set! (dline-match l) last) (set! (dline-match (vector-ref v last)) i)
                        (loop (+ i 1) (if (= 3 (dline-type (vector-ref v (+ last 1)))) (+ last 1) -1)))))
          (else (loop (+ i 1) -1)))))))

;; every file that changed: metadata objects, with the page each is on
(def (changed-files directory arguments size)
  (let loop ((l (pieces (or (apply git-text directory "--literal-pathspecs" "diff" "--no-ext-diff" "--name-status" "-z" arguments) ""))) (n 0) (out []))
    (if (or (null? l) (string=? (car l) "") (null? (cdr l))) (reverse out)
      (let* ((c (string-ref (car l) 0)) (moved? (and (memv c '(#\R #\C)) (pair? (cddr l)))) (old (cadr l)) (name (if moved? (caddr l) old)))
        (loop (if moved? (cdddr l) (cddr l)) (+ n 1)
              (cons (new-object 'DiffFileMetadata 'Name name 'OldName (if moved? old (void)) 'NameHash (name-hash name) 'Type (case c ((#\A) 1) ((#\M) 2) ((#\D) 3) ((#\R) 4) ((#\C) 5) (else 0)) 'IsViewed #f 'OnPage (+ 1 (quotient n size))) out))))))

;;; Objects

;; comparing words takes time: together the lines of a page get this many seconds, those after that aren't compared
(def (make-budget seconds) (let (until (+ seconds (time->seconds (current-time)))) (lambda () (- until (time->seconds (current-time))))))

(def (inline-object pieces)                 ; ((class or #f . text) …)
  (let* ((marked (map (lambda (p) (let-values (((h found) (mark-odd (cdr p) "diff"))) (cons (if (car p) (string-append "<span class=\"" (car p) "\">" h "</span>") h) found))) pieces)) (found (append-all (map cdr marked))))
    (new-object 'DiffInline 'Content (html (if (and (pair? marked) (null? (cdr marked))) (caar marked) (string-concatenate (map car marked)))) 'EscapeStatus (if (null? found) nothing-odd (escape-status found)))))
(def nothing-odd (escape-status []))
(def (code-text s) (if (string=? s "") "\n" s))

;; Forgejo compares lines whose " & ' < > are one character of four bytes, and go-diff counts bytes in some places
(def (weight (s : :string))
  (let (n (string-length s))
    (let loop ((i 0) (sum 0))
      (if (fx< i n)
        (let* ((c (string-ref s i)) (code (char->integer c)))
          (loop (fx+ i 1) (fx+ sum (cond ((memv c '(#\" #\& #\' #\< #\>)) 4) ((fx< code 128) 1) ((fx< code #x800) 2) ((fx< code #x10000) 3) (else 4)))))
        sum))))
(def (compared old new budget)              ; => the edits, or #f when there's no time left
  (let (left (budget)) (and (> left 0) (diff-cleanup-efficiency (diff-cleanup-semantic (string-diff old new timeout: (min left 1)) measure: weight) edit-cost: 100 measure: weight))))

;; the runs of changed lines in a section: (right minus left before it, its removed lines, its added lines), as DiffSection.GetLine finds them
(def (runs-of v)
  (let loop ((i 0) (shift 0) (gone []) (new []) (out []))
    (def (closed) (if (and (null? gone) (null? new)) out (cons [shift (list->vector (reverse gone)) (list->vector (reverse new))] out)))
    (if (= i (vector-length v)) (reverse (closed))
      (let (l (vector-ref v i))
        (case (dline-type l) ((3) (loop (+ i 1) shift (cons l gone) new out)) ((2) (loop (+ i 1) shift gone (cons l new) out)) (else (loop (+ i 1) (- (dline-right l) (dline-left l)) [] [] (closed))))))))
;; the line another is compared with: only in a run with as many lines removed as added
(def (partner runs l)
  (let (add? (= (dline-type l) 2))
    (let loop ((runs runs))
      (and (pair? runs)
           (with ([shift gone new] (car runs))
             (let* ((others (if add? gone new)) (at (if add? dline-left dline-right)) (wanted (if add? (- (dline-right l) shift) (+ (dline-left l) shift))) (i (and (> (vector-length others) 0) (- wanted (at (vector-ref others 0))))))
               (if (and i (< -1 i (vector-length others))) (and (= (vector-length gone) (vector-length new)) (vector-ref others i)) (loop (cdr runs)))))))))

(def (line-object l)
  (let* ((type (dline-type l)) (e (dline-info l)))
    (new-object 'DiffLine 'line (lambda () l) 'LeftIdx (dline-left l) 'RightIdx (dline-right l) 'Match (dline-match l) 'Type type 'GetType type 'GetHTMLDiffLineType (case type ((2) "add") ((3) "del") ((4) "tag") (else "same"))
      'GetLineTypeMarker (case type ((2) "+") ((3) "-") ((4) (if (string-prefix? " " (dline-text l)) " " "")) (else " ")) 'Conversations [] 'CanComment (not (= type 4))
      'SectionInfo (if e (new-object 'DiffLineSectionInfo 'RightIdx (expander-right e) 'LeftIdx (expander-left e)) (void)) 'GetExpandDirection (if e (direction e) 1) 'GetBlobExcerptQuery (lambda () (if e (expander-query e) "")))))
(def (direction e)                          ; 1 none, 2 all of it, 3 up and down, 4 up, 5 down
  (let ((left (- (expander-left e) (expander-last-left e))) (right (- (expander-right e) (expander-last-right e))))
    (cond ((or (<= left 1) (<= right 1)) 1) ((and (<= (expander-last-left e) 0) (<= (expander-last-right e) 0)) 4) ((and (> (- right 1) 20) (> (expander-right-size e) 0)) 3)
          ((and (<= (expander-left-size e) 0) (<= (expander-right-size e) 0)) 5) (else 2))))
(def (expander-query e)
  (string-append (joined (map (lambda (n get) (string-append n "=" (number->string (get e)))) '("last_left" "last_right" "left" "right" "left_hunk_size" "right_hunk_size") [expander-last-left expander-last-right expander-left expander-right expander-left-size expander-right-size]) "&")
                 "&path=" (query-escape (expander-path e))))

(def (coloured-object s status) (new-object 'DiffInline 'Content (html s) 'EscapeStatus (if (null? status) nothing-odd (escape-status status))))
(def (section-object name v budget)
  (let ((runs (delay (runs-of v))) (known (make-hash-table-eq)) (coloured (make-hash-table-eq)) (classes (make-hash-table)))
    ;; a line as text that holds its colours; when time is up, only as text
    (def (colours l)
      (or (hash-get coloured l)
          (let (t (if (> (budget) 0) (let-values (((tokens _) (line-tokens name #f (dline-text l)))) (diff-text tokens classes)) (code-text (dline-text l)))) (hash-put! coloured l t) t)))
    (def (edits-of old new) (let (k (hash-ref known old none)) (if (eq? k none) (let (e (compared (colours old) (colours new) budget)) (hash-put! known old e) e) k)))
    (def (piece mark s) (let-values (((h found) (recovered s classes))) (cons (if mark (string-append "<span class=\"" mark "\">" h "</span>") h) found)))
    (def (inline o . _)
      (let* ((l (field o 'line [])) (type (dline-type l)) (s (dline-text l)))
        (if (= type 4) (let (text (if (string=? s "") s (substring s 1 (string-length s)))) (if (string=? text "") (new-object 'DiffInline 'Content (html "<br>") 'EscapeStatus nothing-odd) (inline-object [(cons #f text)])))
          (let* ((other (and (memv type '(2 3)) (partner (force runs) l))) (edits (and other (if (= type 3) (edits-of l other) (edits-of other l)))))
            (let (l (if edits
                      (filter-map* (lambda (e) (case (car e) ((equal) (piece #f (cdr e))) ((insert) (and (= type 2) (piece "added-code" (cdr e)))) (else (and (= type 3) (piece "removed-code" (cdr e)))))) edits)
                      [(piece #f (colours l))]))
              (coloured-object (string-concatenate (map car l)) (append-all (map cdr l))))))))
    (new-object 'DiffSection 'FileName name 'Name name 'Lines (map line-object (vector->list v)) 'GetComputedInlineDiffFor inline)))
(def (filter-map* f l) (filter identity (map f l)))

(def (file-object f vendored? generated? before after budget (tail? #t)) ; before, after: how many lines the file has in each commit, as promises
  (let* ((name (dfile-name f)) (sections (dfile-sections f)) (tail (and (pair? sections) (= (dfile-type f) 2) (not (dfile-binary? f)) tail? (tail-section f before after))))
    (new-object 'DiffFile 'Name name 'NameHash (name-hash name) 'OldName (dfile-old-name f) 'Index (dfile-index f) 'Addition (dfile-added f) 'Deletion (dfile-removed f) 'Type (dfile-type f) 'IsCreated (dfile-created? f) 'IsDeleted (dfile-deleted? f)
      'IsBin (dfile-binary? f) 'IsLFSFile (dfile-lfs? f) 'IsRenamed (dfile-renamed? f) 'IsSubmodule (dfile-submodule? f) 'IsIncomplete (dfile-incomplete? f) 'IsIncompleteLineTooLong (dfile-too-long? f) 'IsProtected #f 'IsGenerated generated? 'IsVendored vendored? 'IsViewed #f
      'HasChangedSinceLastReview #f 'Mode (dfile-mode f) 'OldMode (dfile-old-mode f) 'GetDiffFileName (if (string=? name "") (dfile-old-name f) name) 'ShouldBeHidden generated? 'ModeTranslationKey mode-key
      'Sections (map (cut section-object name <> budget) (if tail (append sections [tail]) sections)))))
(def (mode-key mode) (cond ((assoc mode '(("040000" . "directory") ("100644" . "normal_file") ("100755" . "executable_file") ("120000" . "symbolic_link") ("160000" . "submodule"))) => (lambda (p) (string-append "git.filemode." (cdr p)))) (else mode)))
(def (tail-section f before after)          ; what is below the last change, to be opened
  (let* ((v (last (dfile-sections f))) (l (vector-ref v (- (vector-length v) 1))) (left (force before)) (right (force after)))
    (and (> left (dline-left l)) (> right (dline-right l)) (vector (make-dline 4 0 0 0 " " (make-expander (dfile-name f) (dline-left l) (dline-right l) left right 0 0))))))

;; the head of the rows that opening more lines gives
(def (excerpt-head e)
  (if (or (> (expander-left-size e) 0) (> (expander-right-size e) 0))
    (string-append "@@ -" (number->string (expander-left e)) "," (number->string (expander-left-size e)) " +" (number->string (expander-right e)) "," (number->string (expander-right-size e)) " @@\n") " "))
(def (opens? e) (> (direction e) 1))

;; as Forgejo counts them: one more than there are newlines, and none in an empty file
(def (blob-lines directory e)
  (or (remembered [directory 'lines (entry-id e)] (lambda () (let ((size 0) (count 0)) (blob-through directory e (lambda (b n) (set! size (+ size n)) (set! count (+ count (newlines (if (= n (u8vector-length b)) b (subu8vector b 0 n))))))) (if (zero? size) 0 (+ 1 count))))) 0))
(def (newlines (b : :u8vector)) (let (n (u8vector-length b)) (let loop ((i 0) (count 0)) (let (j (next-newline b i n)) (if (fx< j n) (loop (fx+ j 1) (fx+ count 1)) count)))))
;; lines from up to (not with) to, counted from 0, without their ends
(def (lines-in (b : :u8vector) from to)
  (let (n (u8vector-length b))
    (let loop ((at 0) (line 0) (out []))
      (if (or (>= at n) (>= line to)) (reverse out)
        (let (end (next-newline b at n)) (loop (+ end 1) (+ line 1) (if (< line from) out (cons (text-of (subu8vector b at (if (and (> end at) (= 13 (u8vector-ref b (- end 1)))) (- end 1) end))) out))))))))

;; what the first bytes say a picture is, or #f (net/http's DetectContentType and modules/typesniffer)
(def (sniff-played b)                       ; what a browser plays or shows by itself, as Go's http.DetectContentType and Forgejo's typesniffer name it
  (let* ((n (min 512 (u8vector-length b))) (s (list->string (map integer->char (u8vector->list (subu8vector b 0 n))))) (at? (lambda (i t) (and (>= n (+ i (string-length t))) (string=? (substring s i (+ i (string-length t))) t)))))
    (cond ((at? 0 "%PDF-") "application/pdf") ((at? 0 "glTF") "model/gltf-binary")
          ((at? 0 "OggS\x0;") (let (head (substring s 0 (min n 256))) (if (or (string-contains head "theora") (string-contains head "dirac")) "video/ogg" "audio/ogg")))
          ((and (at? 0 "ID3") (string-index s #\nul)) "audio/mpeg") ((at? 0 "MThd\x0;\x0;\x0;\x6;") "audio/midi") ((at? 0 ".snd") "audio/basic") ((and (at? 0 "FORM") (at? 8 "AIFF")) "audio/aiff")
          ((and (at? 0 "RIFF") (at? 8 "WAVE")) "audio/wave") ((and (at? 0 "RIFF") (at? 8 "AVI ")) "video/avi") ((at? 0 "\x1a;E\xdf;\xa3;") "video/webm")
          ((and (>= n 12) (at? 4 "ftyp") (let (box (foldl (lambda (x sum) (+ (* 256 sum) x)) 0 (u8vector->list (subu8vector b 0 4)))) (and (<= box n) (zero? (modulo box 4)) (let loop ((i 8)) (and (< i box) (or (and (not (= i 12)) (at? i "mp4")) (loop (+ i 4)))))))) "video/mp4")
          (else #f))))
(def (sniff-image b)
  (let* ((n (min 1024 (u8vector-length b))) (s (list->string (map integer->char (u8vector->list (subu8vector b 0 n))))) (at? (lambda (i t) (and (>= n (+ i (string-length t))) (string=? (substring s i (+ i (string-length t))) t)))))
    (cond ((at? 0 "\x89;PNG\r\n\x1a;\n") "image/png") ((at? 0 "\xff;\xd8;\xff;") "image/jpeg") ((or (at? 0 "GIF87a") (at? 0 "GIF89a")) "image/gif") ((and (at? 0 "RIFF") (at? 8 "WEBPVP")) "image/webp") ((at? 0 "BM") "image/bmp")
          ((or (at? 0 "\x0;\x0;\x1;\x0;") (at? 0 "\x0;\x0;\x2;\x0;")) "image/x-icon") ((at? 4 "ftypavif") "image/avif")
          ((rx-find "^\\s*(?i:(<\\?xml[^>]*\\?>\\s*)?(<!--[^>]*-->\\s*)*(<!doctype\\s+svg[^>]*>\\s*)*<svg\\b)" s) "image/svg+xml") (else #f))))
