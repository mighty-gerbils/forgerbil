;;; commits.ss: a branch's history and a commit's page (routers/web/repo/commit.go and compare.go).
(import "../text/lists" :std/error :std/io :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "model" (only-in "signatures" check-commits verdict-reason verification-object verification-of-row) "git" "web" "page" "repo" "diff" "csv" "sanitize")
(export commit-page listed raw-diff git-answer set-view! show-outdated! assign-diff! totals first-of note! number-of flag-of author named? define-commits-page!)

(def (number-of rq name (otherwise 0)) (let (m (rx-find "^[0-9]{1,9}$" (query rq name))) (if m (string->number (car m)) otherwise)))
(def (flag-of rq name) (and (member (query rq name) '("1" "t" "T" "true" "TRUE" "True")) #t))
(def (all-of-query rq name) (filter-map (lambda (p) (and (equal? (car p) name) (or (cdr p) ""))) (rq-query rq)))
(def (filter-map f l) (filter identity (map f l)))

;;; Lists of commits

(def (commit-ids directory . args) (filter object-id? (string-split (or (apply git-text directory args) "") #\newline)))
(def (user-with-email email) (owner-of-address email))

(def (listed directory repo-id ids)          ; repo-id: whose statuses they are shown with
  (load-commits! directory ids)
  (let ((known (make-hash-table-string)) (said (statuses-said repo-id ids)) (repo (repo-by-id repo-id)))
    (map (lambda (id v)
           (let* ((c (read-commit directory id)) (o (known-commit id c)) (email (commit-author-email c)) (u (hash-ref known email none)))
             (when (eq? u none) (set! u (or (author c) (void))) (hash-put! known email u))
             (let-values (((worst all) (said id))) (for-each (lambda (k v) (hash-put! (object-fields o) k v)) '(User Verification Signature Status Statuses) [u (verification-object v repo) (if (string=? (verdict-reason v) "gpg.error.not_signed_commit") (void) #t) worst all]))
             o))
         ids (check-commits directory (map (cut read-commit directory <>) ids)))))
(def (tags-of repo ids)                     ; a commit's id => its tags and releases
  (let (table (make-hash-table))
    (when (pair? ids)
      (for-each (lambda (r) (hash-update! table (string->symbol (hash-ref r 'sha1)) (cut append <> [(new-object 'Release 'TagName (hash-ref r 'tag_name) 'IsTag (on? (hash-ref r 'is_tag)))]) []))
                (apply rows (string-append "SELECT tag_name, sha1, is_tag FROM release WHERE repo_id = ? AND sha1 IN (" (joined (map (lambda (_) "?") ids) ", ") ")") (hash-ref repo 'id) ids)))
    table))
(def (show-commits rq repo directory ids count)
  (unless (hash-get (rq-data rq) 'FileName) (put! rq 'PageIsCommits #t 'PageIsViewCode #t))
  (put! rq 'Commits (listed directory (hash-ref repo 'id) ids) 'CommitCount count 'Username (field (hash-ref (rq-data rq) 'Owner) 'Name []) 'Reponame (hash-ref repo 'name))
  (page rq 200 "repo/commits"))

(def page-size 50)
(def commits-pages (make-hash-table-string)) ; /commits/name => (rq repo o mode directory refs home)
(def (define-commits-page! name handler) (hash-put! commits-pages name handler))
(define-repo-page! "commits"
  (lambda (rq repo o mode directory refs home rest)
    (cond
     ((and (= (length rest) 1) (hash-get commits-pages (car rest))) => (lambda (handler) (handler rq repo o mode directory refs home)))
     ((not (and (pair? rest) (pair? (cdr rest)) (member (car rest) '("branch" "tag" "commit")))) (not-found rq))
     (else
      (let-values (((type name id names) (resolve directory refs (string->symbol (car rest)) (cdr rest))))
        (cond
         ((not type) (not-found rq))
         ((equal? names '("search")) (assign-ref! rq repo o mode directory refs type name id names) (put! rq 'TreeNames []) (search rq repo directory id))
         (else
          (assign-ref! rq repo o mode directory refs type name id names)
          (if (null? names) (history rq repo directory id) (file-history rq repo o directory id names)))))))))

(def (history rq repo directory id)
  (let* ((at (max 1 (number-of rq "page"))) (size (let (n (number-of rq "limit")) (if (<= 1 n 200) n page-size))) (count (commit-count directory id))
         (ids (remembered [directory 'history id at size] (lambda () (commit-ids directory "log" (string-append "--skip=" (number->string (* size (- at 1)))) (string-append "--max-count=" (number->string size)) "--format=%H" id)))))
    (put! rq 'CommitTagsMap (tags-of repo ids) 'Page (pagination count size at 5))
    (show-commits rq repo directory ids count)))

(def (file-history rq repo o directory id names)
  (let* ((path (joined names "/")) (at (max 1 (number-of rq "page")))
         (count (remembered [directory 'count id path] (lambda () (string->number (string-trim (or (git-text directory "--literal-pathspecs" "rev-list" "--count" id "--" path) "0"))))))
         (ids (commit-ids directory "--literal-pathspecs" "rev-list" (string-append "--max-count=" (number->string page-size)) (string-append "--skip=" (number->string (* page-size (- at 1)))) id "--" path)))
    (if (or (zero? count) (null? ids)) (not-found rq)
      (let* ((oldest (last ids)) (old (let loop ((l (pieces (or (git-text directory "show" "--no-ext-diff" "--name-status" "--pretty=format:" "-z" "--diff-filter=R" oldest) ""))))
                                        (and (pair? l) (pair? (cdr l)) (pair? (cddr l)) (if (equal? (caddr l) path) (cadr l) (loop (cdddr l)))))))
        (when old (put! rq 'OldFilename old 'OldFilenameHistory (string-append (hash-ref (rq-data rq) 'RepoLink) "/commits/commit/" oldest "/" (path-escape old))))
        (put! rq 'FileName path 'Page (pagination count page-size at 5))
        (show-commits rq repo directory ids count)))))

;; words, author:, committer:, after: and before:; a word that is a commit's id finds that commit too
(def (search rq repo directory id)
  (let* ((q (string-trim (query rq "q"))) (all? (flag-of rq "all")) (words (filter (lambda (w) (not (string=? w ""))) (string-split (string-map (lambda (c) (if (char-whitespace? c) #\space c)) q) #\space)))
         (starting (lambda (p) (filter-map (lambda (w) (and (string-prefix? p w) (substring w (string-length p) (string-length w)))) words))) (after (starting "after:")) (before (starting "before:"))
         (plain (filter (lambda (w) (not (ormap (cut string-prefix? <> w) '("author:" "committer:" "after:" "before:")))) words))
         (common (append ["-i"] (map (cut string-append "--author=" <>) (starting "author:")) (map (cut string-append "--committer=" <>) (starting "committer:"))
                         (if (null? after) [] [(string-append "--after=" (last after))]) (if (null? before) [] [(string-append "--before=" (last before))]))))
    (if (string=? q "") (redirect (string-append (hash-ref (rq-data rq) 'RepoLink) "/commits/" (hash-ref (rq-data rq) 'BranchNameSubURL)))
      (let* ((found (apply commit-ids directory (append ["log" "-100" "--format=%H" "--fixed-strings"] (map (cut string-append "--grep=" <>) plain) common (if all? ["--all"] []) [id])))
             (named (filter-map (lambda (w) (and (rx-find "^[0-9a-f]{4,64}$" w) (let (c (commit-id directory w)) (and c (let (l (apply commit-ids directory (append ["log" "-1" "--format=%H"] common [c]))) (and (pair? l) (car l))))))) plain))
             (ids (let loop ((l named) (out found)) (if (null? l) out (loop (cdr l) (if (member (car l) out) out (append out [(car l)])))))))
        (put! rq 'Keyword q)
        (when all? (put! rq 'All #t))
        (show-commits rq repo directory ids (length ids))))))

;;; One commit

(define-repo-page! "commit"
  (lambda (rq repo o mode directory refs home rest)
    (let* ((m (and (pair? rest) (rx-find "^([0-9a-f]{4,64})(?:\\.(diff|patch))?$" (car rest)))) (id (and m (commit-id directory (cadr m)))) (c (and id (read-commit directory id))))
      (cond
       ((not m) (no-such-page rq))
       ((not c) (not-found rq))
       ((and (caddr m) (null? (cdr rest))) (raw-diff rq directory id c (caddr m)))
       ((caddr m) (not-found rq))
       ((null? (cdr rest)) (commit-page rq repo o mode directory refs home id c))
       ((equal? (cdr rest) '("load-branches-and-tags")) (contained-in directory id (hash-ref (rq-data rq) 'RepoLink) (field o 'DefaultBranch [])))
       (else (not-found rq))))))

;; what git says, as plain text
(def (git-answer rq directory arguments)
    (make-answer 200 []
      (lambda (req (res : ResponseHandler))
        (let (headers '(("Content-Type" . "text/plain; charset=utf-8") ("X-Content-Type-Options" . "nosniff") ("Cache-Control" . "max-age=0, private, must-revalidate")))
          (if (equal? (rq-method rq) "HEAD") (res.write! (status-code->status 200) headers (u8vector))
            (stream! rq res headers
              (lambda (take) (let-values (((code errors) (run-git directory arguments #f (cut drain <> take)))) (unless (eqv? code 0) (error "git failed" errors))))))))))
(def (raw-diff rq directory id c kind)
  (let* ((parents (commit-parents c)) (parent (and (pair? parents) (car parents))))
    (git-answer rq directory
                       (cond ((equal? kind "diff") (if parent ["diff" "--no-ext-diff" "--no-textconv" "-M" parent id] ["show" "--no-ext-diff" "--no-textconv" id]))
                             (parent ["format-patch" "--no-ext-diff" "--no-signature" "--stdout" (string-append id "..." parent)]) (else ["format-patch" "--no-ext-diff" "--no-signature" "--stdout" "--root" id])))))

(def (contained-in directory id link default)
  (def (names kind) (filter (lambda (n) (not (string=? n ""))) (string-split (or (git-text directory "for-each-ref" "--sort=-creatordate" "--format=%(refname:lstrip=2)" "--contains" id (string-append "refs/" kind "/")) "") #\newline)))
  (def (links kind) (map (lambda (n) (go-map 'name n 'web_link (string-append link "/src/" (if (string=? kind "heads") "branch/" "tag/") (path-escape-segments n)))) (names kind)))
  (make-answer 200 '(("Content-Type" . "application/json;charset=utf-8")) (string->utf8 (string-append "{\"branches\":" (go-json (links "heads")) ",\"tags\":" (go-json (links "tags")) ",\"default_branch\":" (go-json default) "}"))))

;; unified or split, and which white space counts: asked for in the address, else as the user had it last
(def (set-view! rq)
  (let* ((u (rq-user rq)) (style (query rq "style")) (known? (lambda (s) (member s '("unified" "split")))) (space (let (w (query rq "whitespace")) (if (member w '("" "ignore-all" "ignore-eol" "ignore-change")) w "show-all"))))
    (if (not u) (put! rq 'IsSplitStyle (equal? style "split") 'WhitespaceBehavior (if (string=? space "") "show-all" space))
      (let* ((id (hash-ref u 'id)) (mine (hash-ref u 'diff_view_style)) (style (cond ((known? style) style) ((known? mine) mine) (else "unified")))
             (key "diff.whitespace_behaviour") (saved (value "SELECT setting_value FROM user_setting WHERE user_id = ? AND setting_key = ?" id key)))
        (unless (equal? style mine) (run! "UPDATE user SET diff_view_style = ? WHERE id = ?" style id))
        (unless (or (string=? space "") (equal? space (or saved "show-all")))
          (if saved (run! "UPDATE user_setting SET setting_value = ? WHERE user_id = ? AND setting_key = ?" space id key) (run! "INSERT INTO user_setting (user_id, setting_key, setting_value) VALUES (?, ?, ?)" id key space)))
        (put! rq 'IsSplitStyle (equal? style "split") 'WhitespaceBehavior (if (string=? space "") (or saved "show-all") space))))))

(def (show-outdated! rq)                    ; the same for remarks on lines that have changed since
  (let* ((u (rq-user rq)) (id (and u (hash-ref u 'id))) (key "comment_code.show_outdated") (asked (query rq "show-outdated")) (asked (and (member asked '("true" "false")) asked))
         (saved (and u (value "SELECT setting_value FROM user_setting WHERE user_id = ? AND setting_key = ?" id key))) (shown? (equal? (or asked saved) "true")))
    (when (and u asked (not (equal? asked saved)))
      (if saved (run! "UPDATE user_setting SET setting_value = ? WHERE user_id = ? AND setting_key = ?" asked id key) (run! "INSERT INTO user_setting (user_id, setting_key, setting_value) VALUES (?, ?, ?)" id key asked)))
    shown?))

(def files-shown 20)
;; what changed between two commits, a page of files of it. => the files as the page sees them
(def (assign-diff! rq repo directory parent id (before (or parent (empty-tree id))))
  (let* ((wanted (all-of-query rq "files")) (only? (flag-of rq "file-only")) (at (max 1 (number-of rq "diff-page")))
         (metadata (changed-files directory (append [before id "--"] wanted) files-shown)) (total (length metadata)) (here (first-of (from-place metadata (* files-shown (- at 1))) files-shown))
         (names (append-map* (lambda (m) (let ((n (field m 'Name [])) (old (field m 'OldName []))) (if (string? old) [n old] [n]))) here))
         (space (assoc (hash-ref (rq-data rq) 'WhitespaceBehavior) '(("ignore-all" . "-w") ("ignore-change" . "-b") ("ignore-eol" . "--ignore-space-at-eol")))) (flags (if space [(cdr space)] []))
         (files (if (null? names) [] (read-diff directory (append flags [before id "--"] names) (if (and only? (<= 1 total 2)) #f (most-lines))))) (marks (file-marks directory id (map dfile-name files))) (budget (make-budget 2))
         (objects (map (lambda (f mark) (let (lines (lambda (commit) (delay (let (e (and commit (blob-at directory commit (dfile-name f)))) (if e (blob-lines directory e) 0))))) (file-object f (car mark) (cdr mark) (lines parent) (lines id) budget))) files marks))
         (sums (if only? (cons (sum-of (map (cut field <> 'Addition []) objects)) (sum-of (map (cut field <> 'Deletion []) objects))) (totals directory (append flags [before id]))))
         (link (hash-ref (rq-data rq) 'RepoLink)) (source (lambda (kind commit) (string-append link "/" kind "/commit/" commit))) (pictures (picture-functions directory files)))
    (put! rq 'DiffFileMetadata metadata 'FileSelection wanted 'DiffMetadata (new-object 'DiffMetadata 'HasNext (> total (* files-shown at)) 'CurrentPage (max 1 (min at (quotient (+ total files-shown -1) files-shown))) 'TotalNumberOfFiles total 'NumberOfViewedFiles 0)
      'Diff (new-object 'Diff 'Files objects 'TotalAddition (car sums) 'TotalDeletion (cdr sums)) 'DiffNotAvailable (null? objects) 'AfterCommitID id 'Username (field (hash-ref (rq-data rq) 'Owner) 'Name []) 'Reponame (hash-ref repo 'name)
      'BeforeCommit (if parent (new-object 'Commit 'id (lambda () parent)) (void)) 'HeadCommit (new-object 'Commit 'id (lambda () id)) 'SourcePath (source "src" id) 'RawPath (source "raw" id)
      'SignInLink (string-append "/user/login?redirect_to=" (query-escape (hash-ref (rq-data rq) 'Link)))
      'GetBlobByPathForCommit (car pictures) 'GetSniffedTypeForBlob (cadr pictures) 'IsSniffedTypeAnImage (make-func (lambda (t) (string-prefix? "image/" (field t 'GetMimeType [])))) 'IsCsvFile (make-func (lambda (f) (csv-name? (go-text (field f 'Name [])))))
      'CreateCsvDiff (make-func (lambda (o before after) (let ((f (find (lambda (f) (string=? (dfile-name f) (go-text (field o 'Name [])))) files)) (held (lambda (b) (and (object? b) (let (e (field b 'entry [])) (if (> (or (entry-size e) 0) 8388608) (make-u8vector 8388609) (blob directory e))))))) (if f (csv-changes f (held before) (held after)) (void))))))
    (when parent (put! rq 'BeforeSourcePath (source "src" parent) 'BeforeRawPath (source "raw" parent)))
    objects))
(def (commit-page rq repo o mode directory refs home id c)
  (assign-ref! rq repo o mode directory refs 'branch (field o 'DefaultBranch []) home [])
  (set-view! rq)
  (let* ((parents (commit-parents c)) (parent (and (pair? parents) (car parents))) (message (commit-message c)) (title (string-append (first-line message) " · " (substring id 0 10))) (rest (string-index message #\newline)))
    (assign-diff! rq repo directory parent id)
    (put! rq 'PageIsDiff #t 'CommitID id 'Commit (known-commit id c repo) 'Parents parents 'Author (or (author c) (void)) 'Title title 'Verification (verification-of-row repo c)
      'OpenGraphTitle title 'OpenGraphURL (string-append (field o 'HTMLURL []) "/commit/" id) 'OpenGraphDescription (if rest (substring message (+ rest 1) (string-length message)) ""))
    (put-statuses! rq id 'CommitStatus 'CommitStatuses)
    (note! rq directory id)
    (page rq 200 "repo/commit_page")))
(def (append-map* f l) (append-all (map f l)))
(def (first-of l n) (if (or (null? l) (zero? n)) [] (cons (car l) (first-of (cdr l) (- n 1)))))
(def (from-place l n) (if (or (null? l) (zero? n)) l (from-place (cdr l) (- n 1))))
(def (blob-at directory commit path) (let (e (and (not (string=? path "")) (entry-at directory commit (string-split path #\/)))) (and e (equal? (entry-type e) "blob") e)))

(def (totals directory arguments)
  (let* ((s (or (apply git-text directory "--literal-pathspecs" "diff" "--no-ext-diff" "--shortstat" arguments) "")) (of (lambda (word) (let (m (rx-find (string-append "([0-9]+) " word) s)) (if m (string->number (cadr m)) 0))))) (cons (of "insertion") (of "deletion"))))

;; which files are someone else's or made by a program: .gitattributes says, else the name (go-enry's rules, data/vendored-names.tsv)
(def name-rules
  (delay (map (lambda (l) (cons (string-ref l 0) (rx-compile (substring l 2 (string-length l))))) (filter (lambda (l) (> (string-length l) 2)) (string-split (read-text (string-append (assets) "/data/vendored-names.tsv")) #\newline)))))
(def (named? kind name) (remembered ['named kind name] (lambda () (if (ormap (lambda (r) (and (char=? (car r) kind) (rx-find (cdr r) name) #t)) (force name-rules)) 'yes 'no))))
(def (file-marks directory commit names)
  (let (told (make-hash-table))
    (when (pair? names)
      (run-git directory ["check-attr" (string-append "--source=" commit) "--stdin" "-z" "linguist-vendored" "linguist-generated"] (lambda ((in : Writer)) (for-each (lambda (n) (let (b (string->utf8 (string-append n "\x0;"))) (in.write b 0 (u8vector-length b)))) names))
               (lambda (out) (let loop ((l (pieces (text-of (all-of out))))) (when (and (pair? l) (pair? (cdr l)) (pair? (cddr l))) (hash-put! told (cons (string->symbol (cadr l)) (car l)) (caddr l)) (loop (cdddr l)))))))
    (def (mark attribute kind name) (let (v (hash-ref told (cons attribute name) #f)) (cond ((member v '("set" "true")) #t) ((member v '("unset" "false")) #f) (else (eq? 'yes (named? kind name))))))
    (map (lambda (n) (cons (mark 'linguist-vendored #\v n) (mark 'linguist-generated #\g n))) names)))

;; a picture is told by its first bytes; only files git calls binary and .svg are looked at
(def (picture-functions directory files)
  (let ((looked-at (make-hash-table-string)) (nothing (new-object 'SniffedType 'GetMimeType "")))
    (for-each (lambda (f) (when (or (dfile-binary? f) (csv-name? (dfile-name f)) (string-suffix? ".svg" (string-downcase (dfile-name f)))) (hash-put! looked-at (dfile-name f) #t) (hash-put! looked-at (dfile-old-name f) #t))) files)
    [(make-func (lambda (commit path)
                  (let (e (and (object? commit) (hash-get looked-at path) (blob-at directory (field commit 'id []) path))) (if e (new-object 'Blob 'entry (lambda () e) 'Size (or (entry-size e) 0)) (void)))))
     (make-func (lambda (b)
                  (if (void? b) nothing
                    (let* ((e (field b 'entry [])) (type (remembered ['picture (entry-id e)] (lambda () (or (sniff-image (first-bytes directory e)) 'none))))) (new-object 'SniffedType 'GetMimeType (if (string? type) type "application/octet-stream"))))))]))
(def (first-bytes directory e)
  (let/cc return (run-git directory ["cat-file" "blob" (entry-id e)] #f (lambda ((out : Reader)) (let (b (make-u8vector 1024)) (let loop ((at 0)) (let (n (if (= at 1024) 0 (out.read b at 1024 0))) (if (zero? n) (return (subu8vector b 0 at)) (loop (+ at n)))))))) (u8vector)))

;; what git notes says of a commit. Its tree may be split by the first letters of the ids.
(def (note! rq directory id)
  (let* ((notes (commit-id directory "refs/notes/commits")) (found (and notes (let loop ((left id) (names []))
                                                                               (and (> (string-length left) 2)
                                                                                    (let (path (reverse (cons left names))) (cond ((entry-at directory notes path) => (cut cons path <>)) (else (loop (substring left 2 (string-length left)) (cons (substring left 0 2) names))))))))))
    (when found
      (let* ((text (text-of (blob directory (cdr found)))) (by (last-change directory notes (joined (car found) "/"))) (c (read-commit directory by)))
        (put! rq 'NoteCommit (known-commit by c) 'NoteAuthor (or (author c) (void)) 'NoteRaw text 'NoteRendered (html (html-text text)))))))

;;; More lines around a change: rows for the table of a diff

(define-repo-page! "blob_excerpt"
  (lambda (rq repo o mode directory refs home rest)
    (let* ((wiki? (flag-of rq "wiki")) (directory (if wiki? (repo-path (as-wiki repo)) directory)) (id (and (or (not wiki?) (and (can? mode repo 5 1) (file-exists? directory))) (pair? rest) (null? (cdr rest)) (rx-find "^[0-9a-f]{4,64}$" (car rest)) (commit-id directory (car rest)))) (path (query rq "path")) (e (and id (blob-at directory id path))))
      (if (not e) (not-found rq)
        (let* ((last-left (number-of rq "last_left")) (last-right (number-of rq "last_right")) (left (number-of rq "left")) (right (number-of rq "right")) (left-size (number-of rq "left_hunk_size")) (right-size (number-of rq "right_hunk_size")) (way (query rq "direction")) (bytes (blob directory e)) (far? (> (- left last-left) 20)))
          (def (lines after-left after-right count)
            (let loop ((l (lines-in bytes after-right (+ after-right (min count 20000)))) (i 1)) (if (null? l) [] (cons (make-dline 1 (+ after-left i) (+ after-right i) 0 (car l) #f) (loop (cdr l) (+ i 1))))))
          (let-values (((shown x)
                        (cond ((and (equal? way "up") far?) (values (lines (- left 21) (- right 21) 20) (make-expander path last-left last-right (- left 20) (- right 20) (+ left-size 20) (+ right-size 20))))
                              ((and (equal? way "down") far?) (values (lines last-left last-right 20) (make-expander path (+ last-left 20) (+ last-right 20) left right left-size right-size)))
                              (else (values (lines last-left last-right (max 0 (- right last-right (if (equal? way "down") 0 1)))) #f)))))
            (let* ((head (and x (make-dline 4 0 0 0 (excerpt-head x) x))) (all (cond ((or (not head) (not (opens? x))) shown) ((equal? way "up") (cons head shown)) (else (append shown [head])))))
              (set-view! rq)
              (put! rq 'section (section-object path (list->vector all) (make-budget 1)) 'FileNameHash (name-hash path) 'AfterCommitID (car rest) 'Anchor (query rq "anchor"))
              (page rq 200 "repo/diff/blob_excerpt"))))))))
