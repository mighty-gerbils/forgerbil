;;; code-pages.ss: what else can be looked at in a repository: its branches (with the buttons there), who wrote a line, a search in its
;;; files, finding a file by its name, the graph of commits, what happened lately and who did it, feeds and badges
;;; (routers/web/repo/{branch,blame,search,find,treelist,activity,contributors,code_frequency,recent_commits}.go, feed/, badges/).
(import :std/io :std/net/http/server :std/net/uri :std/string/misc "../text/patterns"
        (only-in "diff" make-budget) "colours" "../template/value" "settings" "locale" "helpers" "db" "git" "model" (only-in "signatures" verification-of-row) "protection" "web" "page" "repo" "odd" "issues" "issue-write" "graph" "code-write" (only-in "code-index" index-on?) (only-in "code-search" code-found-here!)
        (only-in "commits" define-commits-page! named? first-of number-of) (only-in "pulls" user-email) (only-in "merges" with-details move-branch! delete-branch! note-form)
        (only-in "issue-forms" define-form! json-answer go-to whole yes? longer?) (only-in "api" days-to) (only-in "releases" tag-for! release-of-tag) (only-in "release-pages" feed-answer) (only-in "people-pages" feed-item feeds?) (only-in "activity" op-unit))
(export #t)

(def date-utils (delay ((hash-ref helper-functions "DateUtils"))))
(def (ago at) (field (force date-utils) 'TimeSince [at]))
(def (of-code rq repo o mode directory refs home) (assign-ref! rq repo o mode directory refs 'branch (field o 'DefaultBranch []) home []))
;; "branch/…", "tag/…" or "commit/…": use: (lambda (type name id names) …), the page knowing where it is
(def (at-ref rq repo o mode directory refs rest kinds use)
  (if (not (and (pair? rest) (member (car rest) kinds) (pair? (cdr rest)))) (not-found rq)
    (let-values (((type name id names) (resolve directory refs (string->symbol (car rest)) (cdr rest))))
      (if (not type) (not-found rq) (begin (assign-ref! rq repo o mode directory refs type name id names) (use type name id names))))))
(def all-kinds '("branch" "tag" "commit"))
(def (page-of rq) (max 1 (number-of rq "page")))
(def (lines-in s) (filter (lambda (l) (not (string=? l ""))) (string-split (or s "") #\newline)))
(def (size-setting name default) (let (n (string->number (setting name (number->string default)))) (if (and n (> n 0)) n default)))

;;; Branches

(def (apart directory home id) ; => [ahead behind]
  (if (string=? home id) [0 0]
    (or (remembered [directory 'apart home id] (lambda () (let (m (rx-find "^(\\d+)\\s+(\\d+)" (or (git-text directory "rev-list" "--count" "--left-right" (string-append home "..." id) "--") ""))) (and m [(string->number (caddr m)) (string->number (cadr m))])))) [-1 -1])))
(def (branch-object rq repo directory b home pusher?)
  (let* ((of (cut hash-ref b <>)) (name (of 'name)) (deleted? (on? (of 'is_deleted))) (id (text (of 'commit_id))) (default? (string=? name (text (hash-ref repo 'default_branch)))) (d (if (or default? deleted? (not home) (not (branch-commit directory name))) [-1 -1] (apart directory home id)))
         (person (lambda (id) (let (u (and id (> id 0) (user-by-id id))) (if u (user-object u) (void))))) (pr (row "SELECT * FROM pull_request WHERE head_repo_id = ? AND head_branch = ? AND flow = 0 ORDER BY id DESC LIMIT 1" (id-of repo) name)) (base (and pr (repo-by-id (hash-ref pr 'base_repo_id))))
         (pr (and base (or (eqv? (id-of base) (id-of repo)) (can? (mode-of (rq-user rq) (id-of base)) base 3 1)) pr)) (i (and pr (row "SELECT * FROM issue WHERE id = ?" (hash-ref pr 'issue_id)))))
    (new-object 'Branch 'IsProtected (and (rule-for (id-of repo) name) #t) 'IsIncluded (and (eqv? (car d) 0) (not default?)) 'CommitsAhead (car d) 'CommitsBehind (cadr d)
      'DBBranch (new-object 'DBBranch 'ID (of 'id) 'Name name 'CommitID id 'CommitMessage (text (of 'commit_message)) 'CommitTime (of 'commit_time) 'IsDeleted deleted? 'DeletedUnix (or (of 'deleted_unix) 0) 'DeletedBy (if deleted? (user-or-ghost (or (of 'deleted_by_id) -1)) (void)) 'Pusher (if pusher? (person (of 'pusher_id)) (void)))
      'MergeMovedOn (and i (on? (hash-ref pr 'has_merged)) (let (then (commit-id (repo-path base) (string-append "refs/pull/" (number->string (hash-ref pr 'index)) "/head"))) (and then (not (string=? then id)))))
      'LatestPullRequest (if (not i) (void)
                           (new-object 'PullRequest 'HasMerged (on? (hash-ref pr 'has_merged)) 'IsSameRepo (eqv? (hash-ref pr 'base_repo_id) (hash-ref pr 'head_repo_id)) 'IsWorkInProgress (lambda _ (and (work-in-progress (text (hash-ref i 'name))) #t))
                             'BaseRepo (new-object 'Repository 'FullName (string-append (hash-ref base 'owner_name) "/" (hash-ref base 'name)))
                             'Issue (new-object 'Issue 'Index (hash-ref i 'index) 'IsClosed (on? (hash-ref i 'is_closed)) 'Link (issue-link base (hash-ref i 'index) #t)))))))
(define-repo-page! "branches"
  (lambda (rq repo o mode directory refs home rest)
    (cond
     ((equal? rest '("list")) (let ((names (map (cut hash-ref <> 'name) (rows "SELECT name FROM branch WHERE repo_id = ? AND is_deleted = 0 ORDER BY name" (id-of repo)))) (default (text (hash-ref repo 'default_branch))))
                                (json-answer 200 (vector "results" (if (member default names) (cons default (filter (lambda (n) (not (string=? n default))) names)) names)))))
     ((pair? rest) (not-found rq))
     (else
      (of-code rq repo o mode directory refs home)
      (let* ((size (size-setting "git.BRANCHES_RANGE_SIZE" 20)) (at (page-of rq)) (words (string-trim (query rq "q"))) (default (text (hash-ref repo 'default_branch))) (writes? (>= (unit-mode mode 1) 2))
             (where "repo_id = ? AND name <> ? AND name LIKE ? ESCAPE '\\'") (given [(id-of repo) default (like words)]) (total (apply value (string-append "SELECT count(*) FROM branch WHERE " where) given))
             (l (apply rows (string-append "SELECT * FROM branch WHERE " where " ORDER BY is_deleted ASC, commit_time DESC, name ASC LIMIT ? OFFSET ?") (append given [size (* size (- at 1))]))) (first (row "SELECT * FROM branch WHERE repo_id = ? AND name = ?" (id-of repo) default))
             (ids (map (lambda (b) (text (hash-ref b 'commit_id))) (if first (cons first l) l))) (said (statuses-said (id-of repo) ids)) (worst (go-map)) (all (go-map)))
        (for-each (lambda (id) (let-values (((w s) (said id))) (when (pair? s) (hash-put! worst (string->symbol id) w) (hash-put! all (string->symbol id) s)))) ids)
        (put! rq 'Title "Branches" 'IsRepoToolbarBranches #t 'AllowsPulls (and (memv 3 (repo-units repo)) #t) 'IsWriter writes? 'IsMirror (on? (hash-ref repo 'is_mirror)) 'PageIsViewCode #t 'PageIsBranches #t
          'CanPull (or writes? (can-propose? rq repo mode)) 'Keyword words 'CommitStatus worst 'CommitStatuses all 'DefaultBranchBranch (if first (branch-object rq repo directory first home #f) (void)) 'Branches (map (cut branch-object rq repo directory <> home #t) l)
          'Page (pagination total size at 5 (if (string=? words "") "" (string-append "q=" (query-escape words)))))
        (page rq 200 "repo/branch/list"))))))

(def (writes-code? repo mode) (and (can? mode repo 1 2) (not (on? (hash-ref repo 'is_archived))) (not (on? (hash-ref repo 'is_empty)))))
(define-form! "commit"
  (lambda (rq u repo o mode directory rest form) (if (null? rest) (not-found rq) (note-form rq u repo mode directory (car rest) (cdr rest) form (string-append (repo-link repo) "/commit/")))))
(define-form! "branches"
  (lambda (rq u repo o mode directory rest form)
    (let* ((given (lambda (name) (let (s (form-value form name)) (if (string=? s "") (query rq name) s)))) (link (repo-link repo)) (name (given "name")) (back (lambda (kind key name) (flash! rq kind (tr key name)) (go-to (string-append link "/branches?page=" (query-escape (given "page")))))))
      (cond
       ((not (writes-code? repo mode)) (not-found rq))
       ((equal? rest '("delete"))
        (case (delete-branch! u repo name)
          ((#t) (back "success" "repo.branch.deletion_success" name)) ((default) (back "error" "repo.branch.default_deletion_failed" name)) ((protected) (back "error" "repo.branch.protected_deletion_failed" name)) (else (back "error" "repo.branch.deletion_failed" name))))
       ((equal? rest '("restore"))
        (let* ((b (row "SELECT * FROM branch WHERE repo_id = ? AND id = ? AND is_deleted = 1" (id-of repo) (whole (given "branch_id")))) (name (if b (hash-ref b 'name) name)) (id (and b (commit-id directory (hash-ref b 'commit_id)))))
          (cond ((not id) (back "error" "repo.branch.restore_failed" name))
                (else (case (branch-in-the-way directory name)
                        ((branch near) (back "error" "repo.branch.already_exists" name)) ((name) (back "error" "repo.branch.restore_failed" name))
                        (else (if (and (not (change-refusal u repo name #f id)) (move-branch! u repo name #f id)) (back "success" "repo.branch.restore_success" name) (back "error" "repo.branch.restore_failed" name))))))))
       ((and (pair? rest) (string=? (car rest) "_new") (pair? (cdr rest)) (pair? (cddr rest)) (member (cadr rest) all-kinds) (not (on? (hash-ref repo 'is_mirror)))) (new-branch-form rq u repo directory (cadr rest) (cddr rest) form))
       (else (not-found rq))))))
(def (new-branch-form rq u repo directory kind where form)
  (let-values (((type from id names) (resolve directory (all-refs directory) (string->symbol kind) where)))
    (if (not type) (not-found rq)
      (let* ((name (string-trim (form-value form "new_branch_name"))) (tag? (yes? (form-value form "create_tag"))) (link (repo-link repo)) (to (lambda (kind name) (string-append link "/src/" kind "/" (path-escape-segments name)))) (label (tr-text "form.NewBranchName"))
             (refused (lambda (words) (flash! rq "error" words) (redirect (to kind from)))) (rejected (lambda (why) (refused (with-details rq (tr "repo.editor.push_rejected") (tr "repo.editor.push_rejected_summary") why)))))
        (cond
         ((string=? name "") (refused (string-append label (tr-text "form.require_error")))) ((longer? name 100) (refused (string-append label (tr-text "form.max_size_error" "100"))))
         ((not (good-ref? directory (if tag? "tags" "heads") name)) (refused (string-append label (tr-text "form.git_ref_name_error" "a git reference name"))))
         (tag?
          (cond ((not (may-tag? (id-of u) repo name)) (refused (tr "repo.release.tag_name_protected")))
                ((and (not (tag-commit directory name)) (not (release-of-tag repo name))
                       (let-values (((sha count _) (tag-for! u repo name id "")))
                         (and sha (begin (insert! "release" 'repo_id (id-of repo) 'publisher_id (id-of u) 'tag_name name 'original_author "" 'original_author_id 0 'lower_tag_name (string-downcase name) 'target (if (string=? kind "branch") from id) 'title "" 'sha1 sha 'num_commits count 'note "" 'is_draft 0 'is_prerelease 0 'is_tag 1 'created_unix (now)) #t))))
                 (flash! rq "success" (tr "repo.tag.create_success" name)) (redirect (to "tag" name)))
                (else (refused (tr "repo.branch.tag_collision" name)))))
         (else
          (let (made (create-branch! u repo name id))
            (case made
              ((#t) (flash! rq "success" (tr "repo.branch.create_success" name)) (redirect (string-append (to "branch" name) "/" (path-escape-segments (or (clean-file-name (form-value form "current_path")) "")))))
              ((branch moved) (refused (tr "repo.branch.branch_already_exists" name))) ((tag) (refused (tr "repo.branch.tag_collision" name))) ((name) (refused (string-append label (tr-text "form.git_ref_name_error" "a git reference name"))))
              ((near) (refused (tr "repo.branch.branch_name_conflict" name (or (find (lambda (b) (or (string-prefix? (string-append name "/") b) (string-prefix? (string-append b "/") name))) (ref-names (all-refs directory) "refs/heads/")) ""))))
              (else (rejected (text made)))))))))))

;;; Who wrote a line

;; git writes a dozen lines for every part: no regular expressions here, they were half the work of the page
(def (id-before-blank (l : :string) (from : :fixnum))      ; => the commit's id that is there, with a blank after it, or #f
  (let (n (string-length l))
    (let loop ((i from))
      (and (< i n)
           (let (c (string-ref l i))
             (cond ((or (char<=? #\0 c #\9) (char<=? #\a c #\f)) (loop (+ i 1)))
                   ((char=? c #\space) (and (memv (- i from) '(40 64)) (substring l from i)))
                   (else #f)))))))
(def (blamed directory id path ignore)      ; => ((commit [the commit before and the path there, or #f] line …) …), or #f
  (let ()
    (let-values (((code out _) (whole-git directory (append ["blame" "--porcelain"] (if ignore ["--ignore-revs-file=/dev/stdin"] []) [id "--" path]) give: (and ignore (lambda ((in : Writer)) (in.write ignore 0 (u8vector-length ignore)))) seconds: 60)))
      (and (eqv? code 0)
           (let ((before (make-hash-table-string)) (parts []) (sha #f) (lines []))
             (def (close!) (when sha (set! parts (cons (cons sha (reverse lines)) parts))))
             (for-each
              (lambda (l)
                (cond ((string-prefix? "\t" l) (set! lines (cons (substring l 1 (string-length l)) lines)))
                      ((id-before-blank l 0) => (lambda (id) (unless (equal? id sha) (close!) (set! sha id) (set! lines []))))
                      ((and (string-prefix? "previous " l) (id-before-blank l 9)) => (lambda (id) (hash-put! before sha [id (substring l (+ 10 (string-length id)) (string-length l))])))))
              (string-split (text-of out) #\newline))
             (close!)
             (map (lambda (p) (cons (car p) (cons (hash-get before (car p)) (cdr p)))) (reverse parts)))))))
(define-repo-page! "blame"
  (lambda (rq repo o mode directory refs home rest)
    (at-ref rq repo o mode directory refs rest all-kinds
      (lambda (type name id names)
        (let* ((e (and (pair? names) (entry-at directory id names))) (path (joined names "/")) (link (repo-link repo)) (size (and e (or (entry-size e) 0))))
          (if (not (and e (equal? (entry-type e) "blob"))) (if e (not-found rq) (no-such-path rq repo type name path))
            (begin
              (put! rq 'PageIsViewCode #t 'IsBlame #t 'RepositoryUploadEnabled #f 'RawFileLink (string-append link "/raw/" (data rq 'BranchNameSubURL) "/" (path-escape-segments path)) 'FileSize size 'FileName (entry-name e))
              (if (>= size 8388608) (put! rq 'IsFileTooLarge #t)
                (let* ((ignore (let (i (entry-at directory id [".git-blame-ignore-revs"])) (and i (equal? (entry-type i) "blob") (<= (or (entry-size i) 0) 1048576) (not (yes? (query rq "bypass-blame-ignore"))) (blob directory i))))
                       (without (and ignore (blamed directory id path ignore))) (parts (or without (blamed directory id path #f) (raise (plain 500 "git could not tell who wrote this.\n")))) (seen (make-hash-table-string)) (marks []) (n 0) (avatars (data-of avatar-utils)))
                  (for-each (lambda (c) (when c (hash-put! seen (commit-hash c) (cons c (author c))))) (read-commits directory (unique (map car parts))))
                  (let* ((lexer "") (budget (make-budget 4)) (l (append-map* (lambda (p)
                                         (let* ((sha (car p)) (before (cadr p)) (c (or (hash-get seen sha) (let* ((c (read-commit directory sha)) (v (cons c (author c)))) (hash-put! seen sha v) v))) (c-row (car c)) (u (cdr c)) (first? #t))
                                           (map (lambda (line)
                                                  (set! n (+ n 1))
                                                  (let*-values (((tokens called) (if (> (budget) 0) (line-tokens path #f (string-append line "\n")) (values [(cons "" (string-append line "\n"))] ""))) ((text found) (tokens->html tokens)))
                                                    (when (string=? lexer "") (set! lexer called))
                                                    (set! marks (append found marks))
                                                    (let (row (new-object 'BlameRow 'RowNumber n 'Code (html text) 'EscapeStatus (escape-status found)))
                                                      (when first?
                                                        (set! first? #f)
                                                        (for-each (lambda (k v) (hash-put! (object-fields row) k v)) '(Avatar RepoLink PartSha PreviousSha PreviousShaURL CommitURL CommitMessage CommitSince)
                                                          [(if u (avatars 'Avatar u 18) (avatars 'AvatarByEmail (commit-author-email c-row) (commit-author-name c-row) 18 "tw-mr-2")) link sha (if before (car before) "") (if before (string-append link "/blame/commit/" (car before) "/" (path-escape-segments (cadr before))) "")
                                                           (string-append link "/commit/" sha) (commit-message c-row) (ago (make-moment (commit-author-time c-row) (commit-author-zone c-row)))]))
                                                      row)))
                                                (cddr p)))) parts)))
                    (put! rq 'NumLinesSet #t 'NumLines n 'UsesIgnoreRevs (and without #t) 'FaultyIgnoreRevsFile (and ignore (not without)) 'BlameRows l 'CommitCnt (length parts) 'LexerName lexer 'EscapeStatus (escape-status marks)))))
              (page rq 200 "repo/home"))))))))
(def (data-of object) (lambda (name . args) (field object name args)))

;;; A search in the files: git's own, 50 files at most, 20 lines of each

(def grep-files 50)
(def (grep directory id words mode path)    ; => (file (number text . #f or [from to] in bytes) …) …, or #f: git doesn't understand the pattern or it takes too long
  (let* ((terms (if (string=? mode "union") (filter (lambda (w) (not (string=? w ""))) (rx-split "[ \t\n\r\f\v]+" words)) [words])) (found []) (current #f) (ended? #f))
    (def (line! b)
      (let (n (u8vector-length b))
        (cond
         ((= n 0) (when current (set! found (cons (cons (car current) (reverse (cdr current))) found)) (set! current #f)) (>= (length found) grep-files))
         ((not current) (let (i (let loop ((i 0)) (cond ((= i n) #f) ((= (u8vector-ref b i) 58) i) (else (loop (+ i 1)))))) (when i (set! current [(text-of (subu8vector b (+ i 1) n))])) #f))
         ((equal? b (u8vector 45 45)) #f)
         (else
          (let* ((nul (lambda (from) (let loop ((i from)) (cond ((>= i n) #f) ((zero? (u8vector-ref b i)) i) (else (loop (+ i 1))))))) (a (nul 0)) (number (and a (string->number (text-of (subu8vector b 0 a))))) (c (and a (not (string=? mode "regexp")) (nul (+ a 1)))) (at (and c (string->number (text-of (subu8vector b (+ a 1) c)))))
                 (code (if a (subu8vector b (+ (if at c a) 1) n) b)) (size (u8vector-length code)) (from (and at (- at 1)))
                 (to (and from (let (hit (find (lambda (t) (let* ((t (string->utf8 t)) (end (+ from (u8vector-length t)))) (and (<= end size) (string-ci=? (text-of (subu8vector code from end)) (text-of t))))) terms)) (if hit (+ from (u8vector-length (string->utf8 hit))) size)))))
            (when number (set! current (cons (car current) (cons (cons number (cons code (and from (< from size) [from to]))) (cdr current)))))
            #f)))))
    (let/cc enough
      (let-values (((code errors)
                    (run-git directory
                      (append ["grep" "-I" "--null" "--break" "--heading" "--line-number" "--ignore-case" "--full-name"] (if (string=? mode "regexp") ["--perl-regexp"] ["--fixed-strings" "--column"]) ["--context=1" "--max-count=20"]
                              (append-map* (lambda (t) ["-e" t]) terms) [id "--"] (if (string=? path "") (patterns) [(string-append ":(literal)" path)]))
                      #f
                      (lambda (r)
                        (let ((rest (u8vector)) (all 0))
                          (drain r (lambda (buffer n)
                                     (set! all (+ all n))
                                     (let* ((b (u8vector-append rest (subu8vector buffer 0 n))) (m (u8vector-length b)))
                                       (let loop ((i 0) (start 0))
                                         (cond ((= i m) (set! rest (subu8vector b start m)))
                                               ((= (u8vector-ref b i) 10) (when (line! (subu8vector b start i)) (enough (reverse found))) (loop (+ i 1) (+ i 1)))
                                               (else (loop (+ i 1) start))))
                                       (when (or (> (u8vector-length rest) 4194304) (> all 33554432)) (enough (reverse found))))))
                          (when current (line! (u8vector)))))
                      seconds: (max 1 (size-setting "git.timeout.GREP" 2)))))
        (if (or (eqv? code 0) (and (eqv? code 1) (string=? errors ""))) (reverse found) #f)))))
(def (patterns)
  (let (l (lambda (name before) (filter-map (lambda (p) (let (p (string-trim p)) (and (not (string=? p "")) (string-append before p)))) (string-split (setting name "") #\,))))
    (append (l "indexer.REPO_INDEXER_INCLUDE" ":(glob)") (l "indexer.REPO_INDEXER_EXCLUDE" ":(exclude,glob)"))))
(def (shown-line code) (let (n (u8vector-length code)) (text-of (if (and (> n 0) (= 13 (u8vector-ref code (- n 1)))) (subu8vector code 0 (- n 1)) code))))
(define-repo-page! "search"
  (lambda (rq repo o mode directory refs home rest)
    (def (search id)
      (let* ((words (string-trim (query rq "q"))) (path (string-trim (query rq "path"))) (asked (query rq "mode")) (how (if (member asked '("union" "regexp")) asked "exact")) (size (size-setting "ui.REPO_SEARCH_PAGING_NUM" 20)) (at (page-of rq)))
        (put! rq 'PageIsViewCode #t 'Keyword words 'Language (string-trim (query rq "l")) 'CodeSearchPath path 'CodeIndexerDisabled #t 'CodeSearchOptions ["exact" "union" "regexp"] 'CodeSearchMode how)
        (unless (string=? words "")
          (let* ((l (or (grep directory id words how path) [])) (total (length l)) (l (first-of (let loop ((l l) (n (* size (- at 1)))) (if (or (null? l) (zero? n)) l (loop (cdr l) (- n 1)))) size)))
            (put! rq 'Repo (data rq 'Repository) 'SourcePath (repo-link repo) 'SearchResultLanguages []
              'SearchResults (map (lambda (f)
                                    (let* ((lines (cdr f)) (lines (if (and (pair? lines) (zero? (u8vector-length (cadr (last lines))))) (reverse (cdr (reverse lines))) lines)))
                                      (new-object 'Result 'RepoID (id-of repo) 'Filename (car f) 'CommitID id 'Language "" 'Color "" 'UpdatedUnix 0 'Lines (map (lambda (x h) (new-object 'ResultLine 'Num (car x) 'FormattedContent (html h))) lines (search-lines (car f) (map (lambda (x) (cons (shown-line (cadr x)) (cddr x))) lines)))))) l)
              'Page (pagination total size at 5 (joined (filter-map (lambda (p) (and (not (string=? (cdr p) "")) (string-append (car p) "=" (query-escape (cdr p))))) [(cons "q" words) (cons "l" (string-trim (query rq "l"))) (cons "mode" how) (cons "path" path)]) "&")))))
        (page rq 200 "repo/search")))
    (cond ((and (index-on?) (null? rest)) (of-code rq repo o mode directory refs home) (code-found-here! rq repo) (page rq 200 "repo/search"))
          ((index-on?) (not-found rq))   ; the index has the default branch only
          ((null? rest) (of-code rq repo o mode directory refs home) (search home)) (else (at-ref rq repo o mode directory refs rest '("branch" "tag") (lambda (type name id names) (if (null? names) (search id) (not-found rq))))))))

;;; Finding a file by its name

(define-repo-page! "find"
  (lambda (rq repo o mode directory refs home rest)
    (if (null? rest) (not-found rq)
      (let (path (path-escape-segments (joined rest "/")))
        (put! rq 'TreeLink (string-append (repo-link repo) "/src/" path) 'DataLink (string-append (repo-link repo) "/tree-list/" path)) (page rq 200 "repo/find/files")))))
(define-repo-page! "tree-list"
  (lambda (rq repo o mode directory refs home rest)
    (if (not (and (pair? rest) (member (car rest) all-kinds) (pair? (cdr rest)))) (not-found rq)
      (let-values (((type name id names) (resolve directory refs (string->symbol (car rest)) (cdr rest))))
        (if (not type) (not-found rq)
          (json-answer 200
            (remembered [directory 'names id]
              (lambda () (parameterize ((most-of-git 33554432))
                (let* ((all (filter-map (lambda (l) (let (m (rx-find "^(\\d+) blob [0-9a-f]+\t(.*)$" l)) (and m (caddr m)))) (split-nul (or (git-text directory "ls-tree" "-r" "-z" "--full-tree" id) ""))))
                       (vendored (if (> (length all) 20000) (map (lambda (_) #f) all) (map (lambda (n) (eq? 'yes (named? #\v n))) all))))
                  (list-sort natural<? (filter-map (lambda (n v) (and (not v) n)) all vendored))))))))))))

;;; The graph of commits

(define-commits-page! "graph" (lambda (rq repo o mode directory refs home) (commits-drawn rq repo o mode directory refs home)))
(define-repo-page! "graph" (lambda (rq repo o mode directory refs home rest) (if (null? rest) (commits-drawn rq repo o mode directory refs home) (not-found rq))))
(def commits-drawn
  (lambda (rq repo o mode directory refs home)
    (of-code rq repo o mode directory refs home)
    (let* ((flat? (string=? (string-downcase (string-trim (query rq "mode"))) "monochrome")) (hide? (yes? (query rq "hide-pr-refs"))) (many (lambda (name) (filter-map (lambda (p) (and (equal? (car p) name) (cdr p) (not (string=? (cdr p) "")) (cdr p))) (rq-query rq)))) (asked (many "branch")) (files (many "file"))
           (every (lines-in (git-text directory "for-each-ref" "--format=%(refname)"))) (known (filter-map (lambda (b) (find (cut member <> every) [b (string-append "refs/heads/" b) (string-append "refs/tags/" b)])) asked)) (known (if (= (length known) (length asked)) known [])) (size (size-setting "ui.GRAPH_MAX_COMMIT_NUM" 100)) (at (min (page-of rq) 10000))
           (total (or (string->number (string-trim (or (apply git-text directory (append ["--literal-pathspecs" "rev-list" "--count"] (if hide? ["--exclude=refs/pull/*"] []) (if (null? known) ["--all"] []) known ["--"] files)) ""))) 0)) (people (make-hash-table-string)))
      (put! rq 'Title (tr "repo.commit_graph") 'PageIsCommits #t 'PageIsViewCode #t 'Mode (if flat? "monochrome" "color") 'HidePRRefs hide? 'SelectedBranches (if (null? known) [] asked) 'AllRefs (graph-references every) 'CommitCount (data rq 'CommitsCount) 'Username (field (data rq 'Owner) 'Name []) 'Reponame (hash-ref repo 'name)
        'Graph (commit-graph directory at size hide? known files
                 (lambda (id)
                   (let* ((c (read-commit directory id)) (email (commit-author-email c)) (u (hash-ref people email 'none)) (u (if (eq? u 'none) (let (u (or (author c) (void))) (hash-put! people email u) u) u)))
                     ['Commit (known-commit id c repo) 'User u 'Verification (verification-of-row repo c) 'Date (make-moment (commit-author-time c) (commit-author-zone c))])))
        'Page (pagination total size at 5 (joined (append (if flat? ["mode=monochrome"] ["mode=color"]) [(string-append "hide-pr-refs=" (if hide? "true" "false"))] (map (lambda (b) (string-append "branch=" (query-escape b))) (if (null? known) [] asked)) (map (lambda (f) (string-append "file=" (query-escape f))) files)) "&")))
      (page rq 200 (if (yes? (query rq "div-only")) "repo/graph/div" "repo/graph")))))

;;; What happened lately

(def (months-ago at n)
  (let* ((s (rfc3339 at)) (y (string->number (substring s 0 4))) (m (- (string->number (substring s 5 7)) 1 n)) (d (string->number (substring s 8 10))))
    (+ (* 86400 (days-to (+ y (floor (/ m 12))) (+ 1 (modulo m 12)) d)) (modulo at 86400))))
(def (since-of period)                      ; => (values its name, when it began)
  (let ((at (now)) (days (assoc period '(("daily" . 1) ("halfweekly" . 3) ("weekly" . 7)))) (months (assoc period '(("monthly" . 1) ("quarterly" . 3) ("semiyearly" . 6) ("yearly" . 12)))))
    (cond (days (values period (- at (* 86400 (cdr days))))) (months (values period (months-ago at (cdr months)))) (else (values "weekly" (- at 604800))))))
(def no-git (vector 0 0 0 0 0 []))
;; #(commits added removed files authors people): people: (count name . email) …, the busiest first; branch: a commit, or #f for all branches
(def (code-since directory since branch)
  (let ((commits 0) (added 0) (removed 0) (files (make-hash-table-string)) (people (make-hash-table-string)) (n 0) (name ""))
    (for-each
     (lambda (l)
       (cond ((string=? l "---") (set! n 1)) ((> n 0) (set! n (+ n 1)) (case n ((2) (set! commits (+ commits 1))) ((3) (set! name l)) ((4) (hash-update! people (string-downcase l) (lambda (p) (cons (+ 1 (car p)) (cdr p))) (cons 0 (cons name (string-downcase l)))))
                               (else (let (m (rx-find "^(\\d+|-)\\s+(\\d+|-)\\s+(\\S+)" l)) (when m (set! added (+ added (or (string->number (cadr m)) 0))) (set! removed (+ removed (or (string->number (caddr m)) 0))) (hash-put! files (cadddr m) #t))))))))
     (map string-trim (string-split (or (apply git-text directory (append ["log" "--numstat" "--no-merges" "--pretty=format:---%n%h%n%aN%n%aE%n" "--date=iso" (string-append "--since=" (number->string since) " +0000")] (if branch ["--first-parent" branch] ["--branches=*"]) ["--"])) "") #\newline)))
    (vector commits added removed (hash-length files) (hash-length people) (list-sort (lambda (a b) (> (car a) (car b))) (map cdr (hash->list people))))))
(def (user-with email) (owner-of-address email))
(def (busiest directory since)              ; ten at most, as the chart wants them
  (let ((known (make-hash-table-eqv)) (l []))
    (for-each
     (lambda (p)
       (unless (string=? (cddr p) "")
         (let* ((u (user-with (cddr p))) (old (and u (hash-get known (id-of u)))))
           (if old (vector-set! old 0 (+ (vector-ref old 0) (car p)))
             (let (v (vector (car p) (if u (display-name u) (cadr p)) (if u (hash-ref u 'lower_name) "") (outside-link (if u (avatar-link u 0) (email-picture (cddr p) 0))) (if u (string-append "/" (path-escape (hash-ref u 'name))) "")))
               (when u (hash-put! known (id-of u) v)) (set! l (cons v l)))))))
     (vector-ref (code-since directory since #f) 5))
    (map (lambda (v) (vector "name" (vector-ref v 1) "login" (vector-ref v 2) "avatar_link" (vector-ref v 3) "home_link" (vector-ref v 4) "commits" (vector-ref v 0))) (first-of (list-sort (lambda (a b) (> (vector-ref a 0) (vector-ref b 0))) (reverse l)) 10))))
(def (percent a b) (if (zero? b) 0 (quotient (* 100 a) b)))
(def (happened repo since reads? home directory)
  (let* ((id (id-of repo)) (issues? (reads? 2)) (pulls? (reads? 3)) (authors (lambda (l key) (length (unique (map (cut hash-ref <> key) l))))) (small (lambda (i) (new-object 'Issue 'Index (hash-ref i 'index) 'Title (text (hash-ref i 'name)) 'IsPull (on? (hash-ref i 'is_pull)) 'CreatedUnix (hash-ref i 'created_unix) 'ClosedUnix (or (hash-ref i 'closed_unix) 0) 'UpdatedUnix (hash-ref i 'updated_unix))))
         (issues (lambda (on? condition . given) (if on? (apply rows (string-append "SELECT * FROM issue WHERE repo_id = ? AND " condition) id given) [])))
         (pulls (lambda (condition) (if pulls? (rows (string-append "SELECT issue.*, pull_request.merged_unix FROM pull_request JOIN issue ON issue.id = pull_request.issue_id WHERE pull_request.base_repo_id = ? AND " condition) id since) []))) (pull (lambda (i) (new-object 'PullRequest 'Index (hash-ref i 'index) 'MergedUnix (or (hash-ref i 'merged_unix) 0) 'Issue (small i))))
         (merged (pulls "pull_request.has_merged = 1 AND pull_request.merged_unix >= ? ORDER BY pull_request.merged_unix DESC")) (opened (pulls "issue.is_closed = 0 AND issue.created_unix >= ? ORDER BY issue.created_unix")) (closed (issues issues? "is_closed = 1 AND is_pull = 0 AND closed_unix >= ? ORDER BY closed_unix DESC" since))
         (new (issues issues? "is_pull = 0 AND created_unix >= ? ORDER BY created_unix" since)) (active (if issues? (value "SELECT count(*) FROM issue WHERE repo_id = ? AND is_pull = 0 AND (created_unix >= ? OR closed_unix >= ?)" id since since) 0))
         (left (issues (or issues? pulls?) (string-append "is_closed = 0 AND created_unix < ? AND updated_unix >= ?" (if (and issues? pulls?) "" (if pulls? " AND is_pull = 1" " AND is_pull = 0")) " ORDER BY updated_unix DESC") since since))
         (releases (if (reads? 4) (rows "SELECT * FROM release WHERE repo_id = ? AND is_draft = 0 AND created_unix >= ? ORDER BY created_unix DESC" id since) [])) (code (if (and home (reads? 1)) (code-since directory since home) no-git)) (nm (length merged)) (no (length opened)) (nth (cut vector-ref code <>)))
    (new-object 'ActivityStats 'ActivePRCount (+ nm no) 'MergedPRCount nm 'OpenedPRCount no 'MergedPRPerc (percent nm (+ nm no)) 'OpenedPRPerc (percent no (+ nm no)) 'MergedPRs (map pull merged) 'OpenedPRs (map pull opened) 'MergedPRAuthorCount (authors merged 'poster_id) 'OpenedPRAuthorCount (authors opened 'poster_id)
      'ActiveIssueCount active 'OpenedIssueCount (length new) 'ClosedIssueCount (length closed) 'OpenedIssuePerc (percent (length new) active) 'ClosedIssuePerc (percent (length closed) active) 'OpenedIssues (map small new) 'ClosedIssues (map small closed) 'ClosedIssueAuthorCount (authors closed 'poster_id)
      'OpenedIssueAuthorCount (authors (filter (lambda (i) (not (on? (hash-ref i 'is_closed)))) new) 'poster_id) 'UnresolvedIssueCount (length left) 'UnresolvedIssues (map small left) 'PublishedReleaseCount (length releases) 'PublishedReleaseAuthorCount (authors releases 'publisher_id)
      'PublishedReleases (map (lambda (r) (new-object 'Release 'IsTag (on? (hash-ref r 'is_tag)) 'IsPrerelease (on? (hash-ref r 'is_prerelease)) 'TagName (hash-ref r 'tag_name) 'Title (text (hash-ref r 'title)) 'CreatedUnix (hash-ref r 'created_unix))) releases)
      'Code (new-object 'CodeActivityStats 'CommitCount (nth 0) 'Additions (nth 1) 'Deletions (nth 2) 'ChangedFiles (nth 3) 'AuthorCount (nth 4)
              'CommitCountInAllBranches (if (and home (reads? 1)) (or (string->number (string-trim (or (git-text directory "rev-list" "--count" "--no-merges" "--branches=*" (string-append "--since=" (number->string since) " +0000")) ""))) 0) 0)))))
(define-repo-page! "activity"
  (lambda (rq repo o mode directory refs home rest)
    (let ((reads? (lambda (unit) (can? mode repo unit 1))) (show (lambda (title kind . more) (put! rq 'Title (tr title) 'PageIsActivity #t kind #t) (page rq 200 "repo/activity"))))
      (def (with-code name use)
        (if (not (and home (reads? 1))) (not-found rq)
          (cond ((null? rest) (use)) ((null? (cdr rest)) (of-code rq repo o mode directory refs home) (hash-put! (rq-page-data rq) 'repoLink (repo-link repo)) (use)) ((equal? (cdr rest) '("data")) (contributors-data rq repo directory home name)) (else (not-found rq)))))
      (cond
       ((not (ormap reads? '(1 2 3 4))) (not-found rq))
       ((or (null? rest) (and (null? (cdr rest)) (not (member (car rest) '("contributors" "code-frequency" "recent-commits")))))
        (when (and home (reads? 1)) (of-code rq repo o mode directory refs home))
        (let-values (((period since) (since-of (if (pair? rest) (car rest) ""))))
          (put! rq 'Period period 'DateFrom since 'DateUntil (now) 'PeriodText (tr (string-append "repo.activity.period." period)) 'Activity (happened repo since reads? home directory))
          (hash-put! (rq-page-data rq) 'repoActivityTopAuthors (if (and home (reads? 1)) (busiest directory since) (void)))
          (show "repo.activity" 'PageIsPulse)))
       ((string=? (car rest) "contributors") (with-code 'all (lambda () (show "repo.activity.navbar.contributors" 'PageIsContributors))))
       ((string=? (car rest) "code-frequency") (with-code 'weeks (lambda () (show "repo.activity.navbar.code_frequency" 'PageIsCodeFrequency))))
       ((string=? (car rest) "recent-commits") (with-code 'weeks (lambda () (show "repo.activity.navbar.recent_commits" 'PageIsRecentCommits)))) (else (not-found rq))))))
(define-repo-page! "activity_author_data"
  (lambda (rq repo o mode directory refs home rest) (if (and (can? mode repo 1 1) (or (null? rest) (null? (cdr rest)))) (let-values (((_ since) (since-of (if (pair? rest) (car rest) "")))) (json-answer 200 (busiest directory since))) (not-found rq))))

;;; Who wrote how much, week by week. Counting the whole history takes a while: it is done aside, two at a time, and asked for again (202) until it is there.

(def counted (make-hash-table))             ; (folder . commit) => busy, or (all . weeks): the answers
(def counted-lock (make-mutex 'counted))
(def (contributors-data rq repo directory home what)
  (let* ((key (cons directory home))
         (v (with-lock counted-lock
              (lambda ()
                (let (v (hash-get counted key))
                  (cond (v v)
                        ((>= (length (filter (lambda (p) (eq? (cdr p) 'busy)) (hash->list counted))) 2) 'busy)
                        (else (when (> (hash-length counted) 50) (for-each (lambda (p) (unless (eq? (cdr p) 'busy) (hash-remove! counted (car p)))) (hash->list counted)))
                              (hash-put! counted key 'busy) (spawn count-weeks! key) 'busy)))))))
    (if (eq? v 'busy) (make-answer 202 [] (u8vector)) (make-answer 200 '(("Content-Type" . "application/json;charset=utf-8") ("X-Content-Type-Options" . "nosniff")) (string->utf8 (if (eq? what 'all) (car v) (cdr v)))))))
(def (count-weeks! key)
  (let (v (with-catch (lambda (e) (log-line "counting commits: " (call-with-output-string (cut display-exception e <>))) #f) (lambda () (weeks-of (car key) (cdr key)))))
    (with-lock counted-lock (lambda () (if v (hash-put! counted key v) (hash-remove! counted key))))))
(def (all-read! directory arguments take) (let-values (((code errors) (run-git directory arguments #f take seconds: 3600))) (unless (eqv? code 0) (error "git could not count all" errors))))
(def (weeks-of directory id)
  (let ((people (make-hash-table-string)) (known (make-hash-table-string)) (name #f) (email #f) (week #f) (state 0))
    (def (add! who fields added removed)
      (let (p (or (hash-get people who) (let (p (vector fields 0 (make-hash-table-eqv))) (hash-put! people who p) p)))
        (vector-set! p 1 (+ 1 (vector-ref p 1))) (hash-update! (vector-ref p 2) week (lambda (w) [(+ (car w) added) (+ (cadr w) removed) (+ 1 (caddr w))]) [0 0 0])))
    (def (person) (or (hash-get known email)
                      (let* ((u (user-with email)) (p (if u (cons (user-email u) ["name" (display-name u) "login" (hash-ref u 'lower_name) "avatar_link" (avatar-link u 0) "home_link" (string-append "/" (path-escape (hash-ref u 'name)))]) (cons email ["name" name "login" "" "avatar_link" (email-picture email 0) "home_link" ""])))) (hash-put! known email p) p)))
    (def (line! l)
      (case state
        ((1) (set! name (as-text l)) (set! state 2)) ((2) (set! email (as-text l)) (set! state 3))
        ((3) (let (m (rx-find "^(\\d{4})-(\\d\\d)-(\\d\\d)$" l)) (if m (let (day (days-to (string->number (cadr m)) (string->number (caddr m)) (string->number (cadddr m)))) (set! week (* 86400000 (- day (modulo (+ day 4) 7)))) (set! state 4)) (set! state 0))))
        ((4) (cond ((string=? l "---") (set! state 1))
                   ((rx-find "files? changed" l)
                    (let ((number (lambda (rx) (let (m (rx-find rx l)) (if m (string->number (cadr m)) 0)))))
                      (let ((added (number "(\\d+) insertion")) (removed (number "(\\d+) deletion"))) (unless (or (string=? name "") (string=? email "")) (let (p (person)) (add! (car p) (cdr p) added removed) (add! "total" ["name" "Total" "login" "" "avatar_link" "" "home_link" ""] added removed))) (set! state 0))))))
        (else (when (string=? l "---") (set! state 1)))))
    (all-read! directory ["log" "--shortstat" "--no-merges" "--pretty=format:---%n%aN%n%aE%n%as" id]
             (lambda (r) (let (rest "") (drain r (lambda (b n) (let* ((s (string-append rest (bytes->text b n))) (l (string-split s #\newline)) (whole? (string-suffix? "\n" s)))
                                                                (let loop ((l l)) (cond ((null? l) (set! rest "")) ((and (null? (cdr l)) (not whole?)) (set! rest (car l))) (else (line! (string-trim (car l))) (loop (cdr l)))))))) (line! (string-trim rest)))))
    (let* ((weeks (lambda (p) (list->vector (append-map* (lambda (w) (let (v (cdr w)) [(number->string (car w)) (vector "week" (car w) "additions" (car v) "deletions" (cadr v) "commits" (caddr v))])) (list-sort (lambda (a b) (string<? (number->string (car a)) (number->string (car b)))) (hash->list (vector-ref p 2)))))))
           (l (list-sort (lambda (a b) (string<? (car a) (car b))) (hash->list people))) (total (hash-get people "total")))
      (cons (go-json (list->vector (append-map* (lambda (p) [(car p) (list->vector (append (vector-ref (cdr p) 0) ["total_commits" (vector-ref (cdr p) 1) "weeks" (weeks (cdr p))]))]) l))) (if total (go-json (weeks total)) "{}")))))
;; bytes that may end within a character: each byte a character, put together again when a name is shown
(def (as-text s) (text-of (list->u8vector (map char->integer (string->list s)))))
(def (bytes->text b n) (let (s (make-string n)) (let loop ((i 0)) (if (= i n) s (begin (string-set! s i (integer->char (u8vector-ref b i))) (loop (+ i 1)))))))

;;; Feeds: of a branch, of a file, of a repository

(def (commit-feed atom?)
  (lambda (rq repo o mode directory refs home rest)
    (if (not (feeds?)) (not-found rq)
      (at-ref rq repo o mode directory refs rest '("branch")
        (lambda (type name id names)
          (let* ((base (string-append (app-url) (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)))) (path (joined names "/"))
                 (ids (lines-in (if (null? names) (git-text directory "log" "--max-count=10" "--format=%H" id "--") (git-text directory "--literal-pathspecs" "log" "--max-count=50" "--format=%H" id "--" path)))))
            (load-commits! directory ids)
            (feed-answer (if (null? names) (string-append "Latest commits for branch " name) (string-append "Latest commits for file " path)) (string-append base "/" (data rq 'BranchNameSubURL) (if (null? names) "" (string-append "/" (path-escape-segments path)))) (text (hash-ref repo 'description))
              (map (lambda (id) (let* ((c (read-commit directory id)) (words (commit-message c))) (vector (string-trim (first-line words)) (string-append base "/commit/" id) words id (commit-committer-time c) (commit-author-name c) (commit-author-email c) words (commit-committer-zone c)))) ids) atom?)))))))
(define-repo-page! "rss" (commit-feed #f))
(define-repo-page! "atom" (commit-feed #t))
(def (repo-feed rq owner-name name atom?)
  (if (not (feeds?)) (not-found rq)
    (with-repo rq owner-name name
      (lambda (owner repo mode)
        (let*-values (((me) (rq-user rq)) ((date) (query rq "date")) ((day) (and (rx-find "^\\d{4}-\\d{2}-\\d{2}$" date) (day-seconds date)))
                      ((from given) (values (string-append " FROM action WHERE action.repo_id = ? AND action.user_id = action.act_user_id"
                                              (cond ((and me (on? (hash-ref me 'is_admin))) "") (me " AND (action.act_user_id = ? OR action.act_user_id IN (SELECT id FROM user WHERE keep_activity_private = 0 AND visibility IN (0, 1)))") (else " AND action.act_user_id IN (SELECT id FROM user WHERE keep_activity_private = 0 AND visibility = 0)"))
                                              (if day " AND action.created_unix >= ? AND action.created_unix <= ?" ""))
                                      (append [(id-of repo)] (if (and me (not (on? (hash-ref me 'is_admin)))) [(id-of me)] []) (if day [day (+ day 86399)] [])))))
          (let* ((shown? (lambda (a) (let (unit (op-unit (hash-ref a 'op_type))) (can? mode repo (or unit (find (lambda (n) (can? mode repo n 1)) '(1 2 3 4)) 1) 1))))
                 (l (filter shown? (apply rows (string-append "SELECT action.*" from " ORDER BY action.created_unix DESC, action.id DESC LIMIT 60") given))))
            (feed-answer note?: #t (tr-text "home.feed_of" (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name))) (string-append (app-url) (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name))) (text (hash-ref repo 'description))
              (first-of (filter-map (cut feed-item <> me) l) 30) atom?)))))))

;;; Badges: only where to find the picture, which another server draws

(def (badge rq label text color)
  (let* ((e (lambda (s) (path-escape (text-subst s "-" "--")))) (url (rx-replace* "\\{\\{\\s*\\.(label|text|color)\\s*\\}\\}" (setting "badges.GENERATOR_URL_TEMPLATE" "https://img.shields.io/badge/{{.label}}-{{.text}}-{{.color}}") "\x1;\\1\x1;"))
         (url (text-subst (text-subst (text-subst url "\x1;label\x1;" (e label)) "\x1;text\x1;" (e text)) "\x1;color\x1;" (path-escape color))) (more (list-sort (lambda (a b) (string<? (car a) (car b))) (filter (lambda (p) (not (member (car p) '("branch" "event")))) (rq-query rq)))))
    (redirect (if (null? more) url (string-append url "?" (joined (map (lambda (p) (string-append (query-escape (car p)) "=" (query-escape (or (cdr p) "")))) more) "&"))))))
(def run-states '#(("unknown" . "lightgrey") ("success" . "brightgreen") ("failure" . "crimson") ("cancelled" . "orange") ("skipped" . "blue") ("waiting" . "lightgrey") ("running" . "gold") ("blocked" . "yellow")))
(def (workflow-badge rq repo file)
  (let* ((branch (query rq "branch")) (event (query rq "event"))
         (n (apply value (string-append "SELECT status FROM action_run WHERE repo_id = ? AND workflow_id = ?" (if (string=? event "") "" " AND event = ?") (if (string=? branch "") "" " AND ref = ?") " ORDER BY id DESC LIMIT 1")
                   (append [(id-of repo) file] (if (string=? event "") [] [event]) (if (string=? branch "") [] [(string-append "refs/heads/" branch)])))))
    (if (not n) (badge rq file "Not found" "crimson") (let (s (vector-ref run-states (if (< 0 n 8) n 0))) (badge rq file (car s) (cdr s))))))
(define-repo-page! "badges"
  (lambda (rq repo o mode directory refs home rest)
    (let* ((count (lambda (pull? condition) (value (string-append "SELECT count(*) FROM issue WHERE repo_id = ? AND is_pull = " (if pull? "1" "0") condition) (id-of repo))))
           (issues (lambda (label unit pull? condition variant) (if (can? mode repo unit 1) (badge rq label (string-append (number->string (count pull? condition)) variant) "blue") (badge rq label "Not found" "crimson")))) (these (lambda (condition variant) (issues "issues" 2 #f condition variant))) (those (lambda (condition variant) (if (or (on? (hash-ref repo 'is_empty)) (on? (hash-ref repo 'is_mirror))) (badge rq "pulls" "Not found" "crimson") (issues "pulls" 3 #t condition variant)))))
      (if (not (setting-on? "badges.ENABLED" #t)) (not-found rq)
        (match rest
          (["issues.svg"] (these "" "")) (["issues" "open.svg"] (these " AND is_closed = 0" " open")) (["issues" "closed.svg"] (these " AND is_closed = 1" " closed"))
          (["pulls.svg"] (those "" "")) (["pulls" "open.svg"] (those " AND is_closed = 0" " open")) (["pulls" "closed.svg"] (those " AND is_closed = 1" " closed"))
          (["stars.svg"] (badge rq "stars" (number->string (or (hash-ref repo 'num_stars) 0)) "blue"))
          (["release.svg"] (let (tag (and (can? mode repo 4 1) (value "SELECT tag_name FROM release WHERE repo_id = ? AND is_draft = 0 AND is_prerelease = 0 AND is_tag = 0 ORDER BY created_unix DESC, id DESC LIMIT 1" (id-of repo)))) (if tag (badge rq "release" tag "blue") (badge rq "release" "Not found" "crimson"))))
          (["workflows" file "badge.svg"] (if (can? mode repo 10 1) (workflow-badge rq repo file) (badge rq file "Not found" "crimson")))
          (else (not-found rq)))))))

(define-repo-page! "cherry-pick"            ; the page itself wants to know the branch
  (lambda (rq repo o mode directory refs home rest)
    (if (and (pair? rest) (null? (cdr rest)) (rx-find "^[a-f0-9]{4,64}$" (car rest)))
      (redirect (string-append (repo-link repo) "/_cherrypick/" (car rest) "/" (path-escape-segments (text (hash-ref repo 'default_branch))) (if (string=? (query rq "cherry-pick-type") "revert") "?cherry-pick-type=revert" ""))) (not-found rq))))
