;;; project-pages.ss: the boards' pages and what is sent from them: /<owner>/<name>/projects/… and /<name>/-/projects/… (routers/web/repo/projects.go,
;;; routers/web/org/projects.go). A SECURITY BOUNDARY: a board of a person or an organisation holds issues of many repositories; each is
;;; shown, counted and moved only for who may read it, and a board that somebody may not see is a 404 like one that isn't there.
(import (only-in "org-pages" ids->map) (only-in "org-pages" show-profile!) (only-in "people-pages" assign-card!) (only-in "org-pages" the-org) (only-in "org-pages" assign-org!) (only-in "people-pages" with-person) :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" "page" "repo" "projects" (only-in "issues" issue-object like int-of set-field! places) (only-in "issue-view" marked reference-names attachments-of) (only-in "issue-forms" define-form! json-answer fine go-to whole sign-in-first)
        (only-in "issue-write" id-of) (only-in "issue-sets" fault) (only-in "org-pages" the-org assign-org! marked-text ids->map ctx-row) (only-in "people-pages" with-person assign-card! counts! show-profile!))
(export owner-projects owner-projects-form)

;; where the board is: its owner's row, the repository's or #f, what they may do, the address before /projects
(defstruct place (owner repo mode link) final: #t)
(def (projects-of at closed? keyword more . given)
  (let* ((r (place-repo at)) (from (string-append " FROM project WHERE " (if r "repo_id = ? AND type = 2" "owner_id = ? AND type = ?") " AND is_closed = ?" (if (string=? keyword "") "" " AND title LIKE ? ESCAPE '\\'")))
         (values* (append (if r [(id-of r)] [(id-of (place-owner at)) (owner-type (place-owner at))]) [(if closed? 1 0)] (if (string=? keyword "") [] [(like keyword)]))))
    (if more (apply rows (string-append "SELECT *" from more) (append values* given)) (apply value (string-append "SELECT count(*)" from) values*))))
(def (project-here at id) (let (p (project-by-id (whole id))) (and p (let (r (place-repo at)) (if r (and (eqv? (hash-ref p 'type) of-repo) (eqv? (hash-ref p 'repo_id) (id-of r))) (and (not (eqv? (hash-ref p 'type) of-repo)) (eqv? (hash-ref p 'owner_id) (id-of (place-owner at)))))) p)))
(def (may-change? at) (>= (place-mode at) 2))

;;; Whose issues are shown: asked once for each repository

(def (reader u)
  (let (known (make-hash-table))            ; repository => (row owner mode object)
    (def (about id) (kept! known id (lambda () (let* ((r (repo-by-id id)) (owner (and r (user-by-id (hash-ref r 'owner_id))))) (if owner [r owner (access-mode u owner r) (delay (repo-object r owner (repo-units r)))] [#f #f 0 #f])))))
    (values (lambda (i) (with ([r owner mode o] (about (hash-ref i 'repo_id))) (and r (can? mode r (if (on? (hash-ref i 'is_pull)) 3 2) 1))))
            (lambda (i) (with ([r owner mode o] (about (hash-ref i 'repo_id))) (issue-object i r (force o)))))))
(def (issues-of p condition . given) (apply rows (string-append "SELECT issue.*, project_issue.project_board_id AS board FROM issue JOIN project_issue ON project_issue.issue_id = issue.id WHERE project_issue.project_id = ?" condition " ORDER BY project_issue.sorting, issue.created_unix DESC, issue.id DESC") (id-of p) given))
(def (described at rq p)                    ; its text, as the page shows it
  (let ((o (project-object p)) (r (place-repo at))) (set-field! o 'RenderedContent (if r (marked (hash-ref p 'description) rq (reference-names r (rq-user rq) (repo-path r))) (marked-text (hash-ref p 'description)))) o))

;;; Pages

(def (show-list rq at name)
  (let* ((closed? (string=? (string-downcase (string-trim (query rq "state"))) "closed")) (keyword (string-trim (query rq "q"))) (sort (string-trim (query rq "sort"))) (total (projects-of at closed? keyword #f)) (size (or (string->number (setting "ui.ISSUE_PAGING_NUM" "20")) 20)) (n (max 1 (min (whole (query rq "page")) 100000)))
         (order (cond ((string=? sort "oldest") "created_unix, id") ((string=? sort "recentupdate") "updated_unix DESC, id") ((string=? sort "leastupdate") "updated_unix, id") (else "created_unix DESC, id"))) (l (projects-of at closed? keyword (string-append " ORDER BY " order " LIMIT ? OFFSET ?") size (* size (- n 1)))))
    (let-values (((reads? _) (reader (rq-user rq))))
      (def (counted closed) (ids->map (map (lambda (p) (cons (id-of p) (length (filter reads? (issues-of p " AND issue.is_closed = ?" closed))))) l)))
      (put! rq 'IsProjectsPage #t 'Title (tr-text "repo.projects") 'SortType sort 'Keyword keyword 'State (if closed? "closed" "open") 'IsShowClosed closed? 'OpenCount (projects-of at #f (if (or closed? (place-repo at)) "" keyword) #f) 'ClosedCount (projects-of at #t (if (and closed? (not (place-repo at))) keyword "") #f) 'Projects (map (cut described at rq <>) l)
        'NumOpenIssuesInProject (counted 0) 'NumClosedIssuesInProject (counted 1) 'Page (pagination total size n 5 (string-append "state=" (if closed? "closed" "open") "&q=" (query-escape keyword) "&sort=" (query-escape sort)))))
    (page rq 200 (string-append name "/list"))))
(def (no-page rq at) (unless (place-repo at) (put! rq 'EnableFeed #f)) (not-found rq)) ; only what is there is offered as a feed
(def (show-form rq at name p title description card back . words)
  (def (choices known prefix key) (map (lambda (x) (new-object 'Config key (car x) 'Translation (string-append prefix (car x)))) known))
  (put! rq 'Title (tr-text (if p "repo.projects.edit" "repo.projects.new")) 'TemplateConfigs (choices templates-known "repo.projects.type." 'TemplateType) 'CardTypes (choices cards-known "repo.projects.card_type." 'CardType)
    'CancelLink (string-append (place-link at) "/projects" (if p (string-append "/" (number->string (id-of p))) "")) 'title title 'content description 'card_type card 'redirect back 'PageIsEditProjects (and p #t))
  (when (pair? words) (put! rq 'Err_Title #t 'Flash (flash 'ErrorMsg (car words))))
  (page rq 200 (string-append name "/new")))
(def (show-board rq at name p)
  (let-values (((reads? shown) (reader (rq-user rq))))
    (let* ((cs (columns-of (id-of p))) (all (filter reads? (issues-of p ""))) (home (find (lambda (c) (on? (hash-ref c 'default))) (reverse cs))) (linked (make-hash-table)) (pictures (make-hash-table)))
      (def (lies-in? i c) (let (b (or (hash-ref i 'board) 0)) (or (eqv? b (id-of c)) (and (zero? b) home (eqv? (id-of c) (id-of home))))))
      (for-each
       (lambda (i)
         (let (l (filter reads? (rows "SELECT * FROM issue WHERE is_pull = 1 AND id IN (SELECT ref_issue_id FROM comment WHERE issue_id = ? AND ref_is_pull = 1 AND ref_issue_id <> 0) ORDER BY created_unix DESC, id DESC" (id-of i)))) (when (pair? l) (hash-put! linked (id-of i) (map shown l))))
         (when (eqv? 1 (hash-ref p 'card_type))
           (hash-put! pictures (id-of i)
             (map (lambda (a) (let (external (text (hash-ref a 'external_url))) (new-object 'Attachment 'Name (hash-ref a 'name) 'DownloadURL (if (string=? external "") (string-append (app-url) "attachments/" (path-escape (hash-ref a 'uuid))) external))))
                  (rows (string-append "SELECT * FROM attachment WHERE issue_id = ? AND (" (joined (map (lambda (k) (string-append "name LIKE '%." k "'")) '("apng" "avif" "bmp" "gif" "jpg" "jpeg" "jxl" "png" "svg" "webp")) " OR ") ") ORDER BY comment_id DESC, id LIMIT 5") (id-of i))))))
       all)
      (put! rq 'IsProjectsPage #t 'Title (hash-ref p 'title) 'Project (described at rq p) 'LinkedPRs linked 'issuesAttachmentMap pictures
        'Columns (map (lambda (c) (new-object 'Column 'ID (id-of c) 'Title (text (hash-ref c 'title)) 'Color (text (hash-ref c 'color)) 'Sorting (hash-ref c 'sorting) 'Default (on? (hash-ref c 'default)) 'ProjectID (id-of p))) cs)
        'IssuesMap (ids->map (map (lambda (c) (cons (id-of c) (map shown (filter (cut lies-in? <> c) all)))) cs)))
      (page rq 200 (string-append name "/view")))))
(def (projects-page rq at name rest)
  (let ((change? (may-change? at)) (p (and (pair? rest) (project-here at (car rest)))))
    (put! rq 'CanWriteProjects change?)
    (match rest
      ([] (show-list rq at name))
      (["new"] (cond ((not (rq-user rq)) (sign-in-first rq)) (change? (show-form rq at name #f "" "" "" "")) (else (no-page rq at))))
      ([_] (if p (show-board rq at name p) (no-page rq at)))
      ([_ "edit"] (cond ((not (rq-user rq)) (sign-in-first rq)) ((and p change?) (show-form rq at name p (hash-ref p 'title) (text (hash-ref p 'description)) (car (find (lambda (x) (eqv? (cdr x) (or (hash-ref p 'card_type) 0))) cards-known)) (query rq "redirect"))) ((and change? (not p)) (not-found rq)) (else (no-page rq at))))
      (else (no-page rq at)))))

;;; What is sent

(def (no! words*) (json-answer 400 (go-map 'errorMessage words* 'renderFormat "text")))
(def (places-in form key id)                ; {"columns": [{"columnID": 1, "sorting": 0} …]} => ((1 . 0) …), or #f
  (let* ((l (let (x (assoc key form)) (and x (cdr x)))) (l (if (vector? l) (vector->list l) l)))
    (and (list? l) (<= (length l) 5000) (andmap (lambda (t) (and (hash-table? t) (fixnum? (hash-get t id)) (fixnum? (hash-get t "sorting")))) l) (map (lambda (t) (cons (hash-get t id) (hash-get t "sorting"))) l))))
(def (colour? s) (or (string=? s "") (and (rx-find "^#[0-9a-fA-F]{6}$" s) #t)))
(def (projects-form rq at name rest form)
  (let* ((method (rq-method rq)) (post? (equal? method "POST")) (base (string-append (place-link at) "/projects")) (p (and (pair? rest) (project-here at (car rest)))) (c (and p (pair? (cdr rest)) (column-of p (whole (cadr rest))))) (title (string-trim (form-value form "title"))) (color (form-value form "color")))
    (def (column-fault) (cond ((string=? title "") "The title is missing.") ((> (string-length title) 100) "The title is too long.") ((not (colour? color)) "This isn't a colour.") (else #f)))
    (put! rq 'CanWriteProjects #t)
    (cond
     ((not (may-change? at)) (not-found rq))
     ((or (equal? rest '("new")) (and p post? (equal? (cdr rest) '("edit"))))
      (let ((description (form-value form "content")) (card (form-value form "card_type")) (template (form-value form "template_type")) (back (form-value form "redirect")) (edit? (not (equal? rest '("new")))))
        (def (again words*) (show-form rq at name (and edit? p) (form-value form "title") description card back words*))
        (cond
         ((not post?) (not-found rq)) ((fault form (list (list "title" "form.Title" 100))) => again)
         ((not (assoc (if (and edit? (string=? card "")) "text_only" card) cards-known)) (again "This kind of card isn't known.")) ((not (or edit? (assoc (if (string=? template "") "none" template) templates-known))) (again "This template isn't known."))
         (edit?
          (in-transaction (lambda () (change-project! p title description (if (string=? card "") (or (hash-ref p 'card_type) 0) (cdr (assoc card cards-known))))))
          (flash! rq "success" (safe-text (tr "repo.projects.edit_success" title))) (redirect (if (string=? back "project") (string-append base "/" (number->string (id-of p))) base)))
         (else
          (in-transaction (lambda () (new-project! (place-owner at) (place-repo at) title description (cdr (assoc (if (string=? template "") "none" template) templates-known)) (cdr (assoc card cards-known)))))
          (flash! rq "success" (safe-text (tr "repo.projects.create_success" title))) (redirect base)))))
     ((not p) (not-found rq))
     (post?
      (match (cdr rest)
        ([] (cond ((column-fault) => no!) ((in-transaction (lambda () (new-column! p title color (id-of (rq-user rq))))) (fine)) (else (no! "There are too many columns."))))
        (["delete"] (in-transaction (lambda () (delete-project! p))) (flash! rq "success" (tr-text "repo.projects.deletion_success")) (go-to base))
        ([(? (cut member <> '("open" "close")) what)] (in-transaction (lambda () (close-project! p (string=? what "close")))) (go-to (string-append base "/" (number->string (id-of p)))))
        (["move"] (let (l (places-in form "columns" "columnID")) (if (and l (in-transaction (lambda () (move-columns! p l)))) (fine) (no! "These aren't the columns."))))
        ([_ "default"] (if (not c) (not-found rq) (begin (in-transaction (lambda () (make-default! p c))) (fine))))
        ([_ "move"]
         (let-values (((reads? _) (reader (rq-user rq))) ((l) (places-in form "issues" "issueID")))
           (cond ((not c) (not-found rq))
                 ((and l (andmap (lambda (x) (let (i (row "SELECT * FROM issue WHERE id = ?" (car x))) (and i (reads? i)))) l) (in-transaction (lambda () (or (null? l) (move-issues! p c l))))) (fine)) (else (no! "These issues aren't in this project.")))))
        (else (not-found rq))))
     ((or (not c) (pair? (cddr rest))) (not-found rq))
     ((equal? method "PUT") (cond ((column-fault) => no!) (else (in-transaction (lambda () (change-column! c title color))) (fine))))
     ((on? (hash-ref c 'default)) (no! "The default column can't be deleted."))
     (else (in-transaction (lambda () (delete-column! p c))) (fine)))))

;;; Where they are

(def (repo-place repo owner mode) (make-place owner repo (if (and (memv 8 (repo-units repo))) (unit-mode mode 8) 0) (repo-link repo)))
(define-repo-page! "projects"
  (lambda (rq repo o mode directory refs home rest)
    (let (at (repo-place repo (user-by-id (hash-ref repo 'owner_id)) mode))
      (if (< (place-mode at) 1) (not-found rq)
        (begin
               (if (and (pair? rest) (or (equal? (last rest) "new") (equal? (last rest) "edit")) (or (on? (hash-ref repo 'is_archived)) (not (eqv? 0 (hash-ref repo 'status))))) (not-found rq) (projects-page rq at "repo/projects" rest)))))))
(define-form! "projects" (lambda (rq u repo o mode directory rest form) (projects-form rq (repo-place repo (user-by-id (hash-ref repo 'owner_id)) mode) "repo/projects" rest form)))

(def (with-owner rq name rest use)          ; use: (lambda (place)), once the frame of its owner's pages is there
  (let ((u (user-by-name name)) (me (rq-user rq)))
    (if (and u (not (sees-owner? me u))) (not-found rq)
      (with-person rq name (string-append "/-/projects" (apply string-append (map (lambda (n) (string-append "/" (path-escape n))) rest)))
        (lambda (u)
          (let* ((mode (owner-projects-mode me u)) (at (make-place u #f mode (string-append "/" (path-escape (hash-ref u 'name)) "/-"))))
            (if (< mode 1) (not-found rq)
              (begin
                (if (eqv? 1 (hash-ref u 'type)) (assign-org! rq (the-org rq name)) (begin (assign-card! rq u) (show-profile! rq u me) (counts! rq u me)))
                (put! rq 'PageIsViewProjects #t 'HomeLink (string-append "/" (path-escape (hash-ref u 'name))) 'CanReadProjects #t) (use at)))))))))
(def (owner-projects rq name rest) (with-owner rq name rest (lambda (at) (projects-page rq at "org/projects" rest))))
(def (owner-projects-form rq name rest) (if (not (rq-user rq)) (sign-in-first rq) (with-owner rq name rest (lambda (at) (if (may-change? at) (projects-form rq at "org/projects" rest (form rq)) (not-found rq))))))
