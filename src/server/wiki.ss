;;; wiki.ss: a repository's wiki, a bare git repository beside it, `name.wiki.git` (services/wiki, routers/web/repo/wiki.go). A page is
;;; one Markdown file at its top. Commits are made of git's objects there, as in code-write.ss; rules for branches don't hold in wikis.
;;; Who may is asked by the callers. Git access to it is in repo.ss and ssh.ss, `as-wiki` in model.ss.
(import :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "events" "git" "model" "web" "page" "repo" "markup" "odd" "issues" (only-in "issue-view" unit-config) (only-in "pulls" text-of-config) "holding" (only-in "merges" git-fed identity new-commit!) "will-sign" (only-in "signatures" trust-model)
        (only-in "code-write" with-index) (only-in "code-pages" grep) (only-in "commits" listed commit-page raw-diff number-of) (only-in "issue-forms" define-form! go-to longer?))
(export #t)

;;; A page's names. In an address: "Home-Page" (web); as a file: "Home-Page.md"; for people: "Home Page" (title). A name with "-"
;;; in its title ends with ".-", then "-" means itself. All else is escaped as in a query, "/" too: there are no folders.

(def (digit-of b) (cond ((<= 48 b 57) (- b 48)) ((<= 65 b 70) (- b 55)) ((<= 97 b 102) (- b 87)) (else #f)))
(def (unescaped s plus?)                    ; plus?: + is a space. #f: that isn't escaped rightly, or hides a NUL
  (let loop ((l (u8vector->list (string->utf8 s))) (out []))
    (cond ((null? l) (text-of (list->u8vector (reverse out))))
          ((= (car l) 37)
           (let ((a (and (pair? (cdr l)) (digit-of (cadr l)))) (b (and (pair? (cdr l)) (pair? (cddr l)) (digit-of (caddr l)))))
             (and a b (not (= 0 a b)) (loop (cdddr l) (cons (+ (* 16 a) b) out)))))
          (else (loop (cdr l) (cons (if (and plus? (= (car l) 43)) 32 (car l)) out))))))
(def (dashed? s) (string-suffix? ".-" s))
(def (without-end s end) (if (string-suffix? end s) (substring s 0 (- (string-length s) (string-length end))) s))
(def (plain-name s) (let (s (if (dashed? s) (without-end s ".-") (text-subst s "-" " "))) (or (unescaped s #t) s)))
(def (web-name s dashed?) (query-escape (if (or dashed? (string-index s #\-) (string-suffix? ".md" s)) (string-append s ".-") (text-subst s " " "-"))))
(def (flat s)                               ; one name, however many slashes were in it
  (let loop ((l (string-split (text-subst s "\\" "/") #\/)) (out []))
    (cond ((null? l) (joined (reverse out) "%2F")) ((member (car l) '("" ".")) (loop (cdr l) out)) ((string=? (car l) "..") (loop (cdr l) (if (pair? out) (cdr out) out))) (else (loop (cdr l) (cons (car l) out))))))

(def (file-of web)                          ; one that ends with .md is a file's own name
  (if (string-suffix? ".md" web) (text-subst (flat (or (unescaped web #f) "")) "%2F" "/")
    (string-append (text-subst (text-subst (web-name (plain-name web) (dashed? web)) "%20" " ") "+" " ") ".md")))
(def (web-of file)                          ; #f: not a page
  (and (string-suffix? ".md" file)
       (let* ((s (without-end file ".md")) (name (unescaped (if (dashed? s) (without-end s ".-") (text-subst s "-" " ")) #t))) (and name (web-name name (dashed? s))))))
(def (title-of web) (plain-name (if (string-suffix? ".md" web) (let (s (without-end web ".md")) (or (unescaped s #f) s)) web)))
(def (web-from-title title) (let (s (flat (web-name (string-trim title) #f))) (if (string=? s "") "unnamed" s)))
(def (reserved? web) (member (plain-name web) '("_pages" "_new" "_edit" "raw")))
;; what an address has after its first n names, still escaped
(def (raw-below rq n)
  (let loop ((l (string-split (using (req (rq-raw rq) : Request) req.url.path) #\/)) (n (+ n 1))) (cond ((null? l) "") ((= n 0) (joined l "/")) (else (loop (cdr l) (- n 1))))))

;;; What is there

(def (wiki-head w) (let (path (repo-path w)) (and (file-exists? path) (branch-commit path (wiki-branch w)))))
(def (file-here directory id name)          ; => its entry, or #f
  (let* ((names (filter (lambda (n) (not (string=? n ""))) (string-split name #\/))) (e (and (pair? names) (entry-at directory id names)))) (and e (equal? (entry-type e) "blob") e)))
(def (find-file directory id name) (or (file-here directory id name) (let (s (unescaped name #t)) (and s (file-here directory id s)))))
(def (page-here directory id web) (find-file directory id (file-of web)))
(def (page-files directory id) (filter-map (lambda (e) (and (equal? (entry-mode e) "100644") (let (web (web-of (entry-name e))) (and web (cons web e))))) (list-tree directory id)))
(def (changes-of directory id name)         ; how many commits changed it
  (or (remembered [directory 'count id name] (lambda () (let (s (git-text directory "--literal-pathspecs" "rev-list" "--count" id "--" name)) (and s (string->number (string-trim s)))))) 0))
(def (history-of directory id name size at)
  (filter object-id? (string-split (or (git-text directory "--literal-pathspecs" "rev-list" (string-append "--max-count=" (number->string size)) (string-append "--skip=" (number->string (* size (- at 1)))) id "--" name) "") #\newline)))

;;; Changing it. => a page's name, or a symbol: reserved, there (another has the name), missing, wrong (git can't keep it), moved

;; what: created, edited or deleted. old: the page it was; new: what it is to be called. An edited page may be a new one, but never takes another's place (it does in Forgejo)
(def (change-wiki! u repo what old new bytes message)
  (if (and new (reserved? new)) 'reserved
    (holding [(repo-path (as-wiki repo))]
      (lambda ()
        (let/cc return
          ;; renamed or given away since it was looked up: nothing is made where it was
          (let (now-is (repo-by-id (hash-ref repo 'id))) (unless (and now-is (string=? (repo-path now-is) (repo-path repo))) (return 'moved)))
          (let* ((w (as-wiki repo)) (directory (begin (init-wiki! w) (repo-path w))) (branch (wiki-branch w)) (head (branch-commit directory branch)) (tree (and head (commit-tree (read-commit directory head))))
                 (here? (lambda (name) (and head (file-here directory head name) #t))) (place (lambda (web) (let (as-is (string-append web ".md")) (if (here? as-is) as-is (file-of web)))))
                 (from (and old (place old))) (to (and new (place new))) (nothing (make-string (if (equal? (hash-ref repo 'object_format_name) "sha256") 64 40) #\0)) (drop (lambda (name) (string-append "0 " nothing "\t" name "\x0;"))))
            (when (and (not to) (not (here? from))) (return 'missing))
            (when (and to (not (equal? from to)) (here? to)) (return 'there))
            (let* ((blob (and to (string-trim (or (git-fed directory ["hash-object" "-w" "--stdin"] bytes []) (error "git could not keep a page")))))
                   (lines (string-append (if (and from (here? from)) (drop from) "") (if to (string-append "100644 " blob "\t" to "\x0;") "")))
                   (tree (with-index directory
                           (lambda (git)
                             (unless (or (not tree) (git ["read-tree" tree] "")) (error "git could not read a tree"))
                             (unless (git ["update-index" "--add" "-z" "--index-info"] lines) (return 'wrong))
                             (string-trim (or (git ["write-tree"] "") (error "git could not write a tree"))))))
                   (me (identity u)) (at (string-append (number->string (current-seconds)) " +0000")) (id (signed-as (signs-wiki? u directory head) (trust-model repo) me (lambda (by) (new-commit! directory tree (if head [head] []) (string-append message "\n") me by at at)))))
              (unless (git-text directory "update-ref" (string-append "refs/heads/" branch) id (or head "")) (return 'moved))
              (in-transaction (lambda () (tell! u repo 'wiki what (or new old) (if to message ""))))
              (or new old))))))))

;;; Its pages. A repository with a wiki elsewhere leads there

(def (with-wiki rq repo mode use)
  (cond ((can? mode repo 6 1) (redirect (text (text-of-wiki repo)))) ((can? mode repo 5 1) (use (as-wiki repo))) (else (not-found rq))))
(def (text-of-wiki repo) (text-of-config (unit-config repo 6) 'ExternalWikiURL "/"))
(def (wiki-link rq) (string-append (go-text (hash-ref (rq-data rq) 'RepoLink)) "/wiki"))
(def (dress! rq repo o mode w)
  (put! rq 'PageIsWiki #t 'CanWriteWiki (and (can? mode repo 5 2) (not (on? (hash-ref repo 'is_archived))))
    'CloneButtonOriginLink (let (r (hash-copy repo)) (hash-put! r 'name (string-append (hash-ref repo 'name) ".wiki")) (clone-object r (string-append (go-text (field o 'HTMLURL [])) ".wiki")))))

(define-repo-page! "wiki"
  (lambda (rq repo o mode code-directory refs home rest)
    (with-wiki rq repo mode
      (lambda (w)
        (let* ((directory (repo-path w)) (id (wiki-head w)) (action (query rq "action")) (web (flat (raw-below rq 3))) (web (if (string=? web "") "Home" web)) (start (lambda () (put! rq 'Title (tr-text "repo.wiki")) (page rq 200 "repo/wiki/start")))
               (commit (and (= (length rest) 2) (string=? (car rest) "commit") (rx-find "^([0-9a-f]{4,64})(?:\\.(diff|patch))?$" (cadr rest)))))
          (dress! rq repo o mode w)
          (cond
           ((equal? rest '("search")) (hash-remove! (rq-data rq) 'PageIsWiki) (search-wiki rq directory id))
           ((and (pair? rest) (string=? (car rest) "raw") (pair? (cdr rest))) (raw-page rq directory id (flat (raw-below rq 4))))
           (commit
            (let* ((found (and id (commit-id directory (cadr commit)))) (c (and found (read-commit directory found))))
              (cond ((not c) (not-found rq)) ((caddr commit) (raw-diff rq directory found c (caddr commit))) (else (commit-page rq repo o mode directory (all-refs directory) id found c)))))
           ((and (member action '("_edit" "_new")) (not (can? mode repo 5 2))) (not-found rq))
           ((equal? action "_new") (put! rq 'Title (tr-text "repo.wiki.new_page") 'title (let (t (query rq "title")) (cond ((not (string=? t "")) t) ((file-exists? directory) (void)) (else "Home")))) (page rq 200 "repo/wiki/new"))
           ((not id) (if (member action '("_pages" "_edit")) (redirect (wiki-link rq)) (start)))
           ((equal? action "_pages") (list-pages rq directory id))
           (else
            (let (e (page-here directory id web))
              (if (not e) (redirect (string-append (wiki-link rq) "/?action=_pages"))
                (let (title (title-of web))
                  (put! rq 'PageURL web 'old_title title 'Title title 'title title 'Author (field (known-commit id (read-commit directory (last-change directory id (entry-name e)))) 'Author []))
                  (cond ((equal? action "_edit") (put! rq 'PageIsWikiEdit #t 'content (text-of (blob directory e)) 'sidebarPresent #f 'footerPresent #f) (page rq 200 "repo/wiki/new"))
                        ((equal? action "_revision") (revisions rq repo directory id e)) (else (view-page rq repo directory id web e)))))))))))))

(def (page-text directory e) (if (>= (blob-length directory e) shown-below) (string-append (text-of (blob-start directory e 8000)) "\n[…]\n") (text-of (blob directory e)))) ; a page that is far too large: how it begins
(def (view-page rq repo directory id web e)
  (let* ((names (reference-names repo (rq-user rq) (repo-path repo))) (names (make-names (names-site names) (names-base names) (names-user? names) (lambda (_) #f) #f (names-preview names)))
         (part (lambda (name) (and (not (string=? web name)) (page-here directory id name)))) (side (part "_Sidebar")) (foot (part "_Footer")) 
         (rendered (lambda (e contents) (let* ((s (page-text directory e)) (small? (< (string-length s) 1048576))) (or (and small? (markdown->html s (make-links (go-text (hash-ref (rq-data rq) 'RepoLink)) 'wiki "" #f) names contents)) (html-text s)))))
         (contents (box "")) (shown! (lambda (e contents text status) (let-values (((s found) (mark-odd-html (go-text (rendered e contents)) "wiki"))) (put! rq text (html s) status (escape-status found))))))
    (shown! e contents 'content 'EscapeStatus)
    (put! rq 'Pages (filter-map (lambda (p) (and (not (member (car p) '("_Sidebar" "_Footer"))) (page-object p 0))) (page-files directory id)) 'sidebarPresent (and side #t) 'footerPresent (and foot #t)
      'CommitCount (changes-of directory id (entry-name e)) 'OpenGraphTitle (hash-ref (rq-data rq) 'Title) 'OpenGraphURL (string-append (app-url) (go-text (hash-ref (rq-data rq) 'Link))))
    (unless (string=? (unbox contents) "") (put! rq 'sidebarTocContent (unbox contents)))
    (when side (shown! side #f 'sidebarContent 'sidebarEscapeStatus)) (when foot (shown! foot #f 'footerContent 'footerEscapeStatus))
    (page rq 200 "repo/wiki/view")))
(def (page-object p at) (new-object 'PageMeta 'Name (title-of (car p)) 'SubURL (car p) 'GitEntryName (entry-name (cdr p)) 'UpdatedUnix at))
(def (list-pages rq directory id)
  (let* ((l (list-sort (lambda (a b) (natural<? (entry-name (cdr a)) (entry-name (cdr b)))) (page-files directory id))) (last (last-commits directory id "" (map (lambda (p) (entry-name (cdr p))) l))))
    (put! rq 'Title (tr-text "repo.wiki.pages") 'Pages (map (lambda (p) (page-object p (commit-author-time (read-commit directory (hash-ref last (entry-name (cdr p)) id))))) l))
    (page rq 200 "repo/wiki/pages")))
(def (revisions rq repo directory id e)
  (let* ((name (entry-name e)) (count (changes-of directory id name)) (at (max 1 (number-of rq "page"))) (size 50))
    (put! rq 'Username (hash-ref repo 'owner_name) 'Reponame (hash-ref repo 'name) 'content (page-text directory e) 'sidebarPresent #f 'footerPresent #f 'CommitCount count
      'Commits (listed directory (hash-ref repo 'id) (history-of directory id name size at)) 'Page (pagination count size at 5 "action=_revision"))
    (page rq 200 "repo/wiki/revision")))
(def (raw-page rq directory id web)
  (let* ((name (file-of web)) (e (and id (or (find-file directory id name) (find-file directory id (without-end name ".md")))))) (if e (raw-file rq directory e) (not-found rq))))
(def (search-wiki rq directory id)          ; ten pages, three lines of each
  (let* ((words (string-trim (query rq "q"))) (found (or (and id (not (string=? words "")) (not (longer? words 1000)) (grep directory id words "union" "")) [])))
    (put! rq 'Results
      (first-ones 10 (filter-map (lambda (f) (let (web (web-of (car f))) (and web (new-object 'SearchContentsResult 'Title (title-of web) 'SubURL web 'LineCodes (first-ones 3 (filter-map (lambda (l) (and (cddr l) (text-of (cadr l)))) (cdr f))))))) found)))
    (page rq 200 "repo/wiki/search")))
(def (first-ones n l) (if (or (= n 0) (null? l)) [] (cons (car l) (first-ones (- n 1) (cdr l)))))

(define-form! "wiki"
  (lambda (rq u repo o mode code-directory rest form)
    (if (not (can? mode repo 5 2)) (not-found rq)
      (let* ((w (as-wiki repo)) (action (let (a (query rq "action")) (if (string=? a "") (form-value form "action") a))) (web (flat (raw-below rq 3))) (title (form-value form "title")) (content (form-value form "content")) (message (form-value form "message")) (link (string-append (repo-link repo) "/wiki/"))
             (empty (lambda (name) (string-append (tr-text (string-append "form." name)) (tr-text "form.require_error"))))
             (again (lambda (words . marks) (put! rq 'Title (tr-text "repo.wiki.new_page") 'title title 'content content 'message message 'Flash (flash 'ErrorMsg words)) (for-each (cut put! rq <> #t) marks) (page rq 200 "repo/wiki/new"))))
        (dress! rq repo o mode w)
        (if (string=? action "_delete")
          (let (done (change-wiki! u repo "deleted" (if (string=? web "") "Home" web) #f #f (string-append "Delete page " (quoted (if (string=? web "") "Home" web)))))
            (if (string? done) (go-to link) (not-found rq)))
          (let (new? (string=? action "_new"))
            (cond
             ((string=? title "") (again (empty "Title") 'Err_Title)) ((string=? content "") (again (empty "Content") 'Err_Content))
             ((string=? (string-trim title) "") (again (tr "repo.issues.new.title_empty")))
             (else
              (let* ((name (web-from-title title)) (done (change-wiki! u repo (if new? "created" "edited") (and (not new?) (if (string=? web "") name web)) name (string->utf8 content) (if (string=? message "") (tr-text (if new? "repo.editor.add" "repo.editor.update") title) message))))
                (case done
                  ((reserved) (again (tr "repo.wiki.reserved_page" name) 'Err_Title)) ((there) (again (tr "repo.wiki.page_already_exists") 'Err_Title)) ((wrong) (again (tr "repo.editor.filename_is_invalid" name) 'Err_Title))
                  ((moved missing) (again (tr "repo.editor.push_out_of_date"))) (else (redirect (string-append link done))))))))))))) 
(def (quoted s) (call-with-output-string (cut write s <>)))
