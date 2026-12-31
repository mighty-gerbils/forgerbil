;;; repo.ss: a repository's code pages, and git over HTTP.
(import "../text/lists" (only-in "webauthn" url-base64) (only-in "lfs" lfs-place pointed-to lock-on first-of-lfs) (only-in "storage" kept-answer sent-on) :std/error :std/io :std/net/http/server :std/string/misc :std/encoding/zlib :std/crypto/digest "../text/patterns" "../text/submodules"
        "../template/value" "settings" "locale" "helpers" "db" "model" (only-in "choices" chosen-editors usual-editors) (only-in "signatures" verification-of-row signed-commit?) "reports" "git" "web" "mirror-rows" "language" (only-in "code-index" index-on? index-ready?) (only-in "diff" sniff-image sniff-played) "colours" "markup" "renderers" "odd" "funding" (only-in "vulnerabilities" security-tab?) "protection" (only-in "editorconfig" parse-editorconfig editorconfig-for tab-width-of) (only-in "api" git-caller git-allowed? call-user call-only mode-by reach))
(export rows-of-many shown-below file-warnings file-faults media-file lines-of plain-status editorconfig-in no-such-path sections-of fork-state status-object statuses-said put-statuses! pull-statuses! seen-elsewhere watching text? proposals! can-propose? document-names raw-headers named-inline after-push inviter follower with-repo assign-repo! reference-names previewer anywhere no-such-page set-push-maker! repo-page git-request define-repo-page! assign-ref! resolve ref-commit known-commit commit-object author first-line take lines-of raw-file without-git natural<? plain-status init-wiki! wiki-name)

;; the pages other modules serve below a repository: the first name after it => (rq repo o mode directory refs home rest)
(def repo-pages (make-hash-table-string))
(def (define-repo-page! name handler) (hash-put! repo-pages name handler))

;; an address Forgejo has no page for at all: its 404 doesn't show the repository
(def (no-such-page rq)
  (for-each (lambda (k) (hash-remove! (rq-data rq) k))
    '(Repository ContextUser EnableFeed OpenGraphTitle OpenGraphURL OpenGraphType OpenGraphDescription OpenGraphImageURL OpenGraphImageWidth OpenGraphImageHeight OpenGraphImageAltText))
  (not-found rq))

;; owner, repository and access for a path's first two names; found gets them, else the page isn't there
(def (with-repo rq owner-name repo-name found)
  (let* ((owner (user-by-name owner-name)) (repo (and owner (repo-by-name owner repo-name))) (mode (if repo (access-mode (rq-user rq) owner repo) 0)))
    (cond
     ((at-least? mode 1) (found owner repo mode))
     ((and (not repo) (member (rq-method rq) '("GET" "HEAD")) (seen-elsewhere owner-name repo-name (lambda (owner repo) (access-mode (rq-user rq) owner repo))))
      => (lambda (to) (using (req (rq-raw rq) : Request) (moved (string-append (repo-link to) (string-concatenate (map (lambda (n) (string-append "/" (path-escape n))) (cddr (rq-path rq))))) req.url.query))))
     (else (when (and owner (organization? owner) (sees-owner? (rq-user rq) owner)) (put! rq 'ContextUser (user-object owner))) (not-found rq)))))
;; renamed, or given to somebody else: who may see it there is sent on; to everybody else it says the same as if there had never been one
(def (seen-elsewhere owner-name repo-name mode-there)
  (let* ((to (repo-moved owner-name repo-name)) (owner (and to (user-by-id (hash-ref to 'owner_id))))) (and owner (at-least? (mode-there owner to) 1) to)))
(def (moved to query)
  (let (to (if query (string-append to "?" query) to))
    (make-answer 301 (list (cons "Location" to) '("Content-Type" . "text/html; charset=utf-8") '("Cache-Control" . "max-age=0, private, must-revalidate")) (string->utf8 (string-append "<a href=\"" (html-text to) "\">Moved Permanently</a>.\n\n")))))

;; what a text of this repository may point at
(def (reference-names repo doer directory (reader doer)) ; reader: who gets the page or letter, #f when that can be anybody
  (let (link (repo-link repo))
    (make-names "/" link
      (lambda (name) (let (u (user-by-name name)) (and u (memv (hash-ref u 'type) '(0 1 #f)) (or (eqv? (hash-ref u 'visibility) 0) (and doer (eqv? (hash-ref u 'visibility) 1)) (and doer (or (on? (hash-ref doer 'is_admin)) (eqv? (hash-ref doer 'id) (hash-ref u 'id))))))))
      (lambda (id) (and (commit-id directory id) #t)) link (previewer reader))))
;; lines of a file, as a link in a text shows them: ((HTML . odd characters) …), whether there would be more, and whether such a file has a page of
;; its own; #f to who may not read the code. At most ten of them in a text
(def (previewer reader)
  (let (left 10)
    (lambda (slug id path first last)
      (let (most (min 2000 (let (n (or (string->number (setting "markup.FILEPREVIEW_MAX_LINES" "50")) 50)) (if (< n 0) 2000 n))))
        (and (> most 0) (> left 0)
          (let* ((i (string-index slug #\/)) (owner (user-by-name (substring slug 0 i))) (repo (and owner (repo-by-name owner (substring slug (+ i 1) (string-length slug))))))
            (and repo (can? (mode-of reader (hash-ref repo 'id)) repo 1 1)
              (let* ((directory (repo-path repo)) (commit (commit-id directory id)) (e (and commit (entry-at directory commit (string-split path #\/)))))
                (set! left (- left 1))
                (and e (equal? (entry-type e) "blob") (not (equal? (entry-mode e) "120000")) (<= (or (entry-size e) 0) 1048576)
                  (let (bytes (blob directory e))
                    (and bytes (text? bytes)
                      (let* ((lines (lines-of (text-of bytes))) (there (- (length lines) (- first 1))))
                        (and (> there 0)
                          (let*-values (((wanted) (- last (- first 1))) ((some) (take (list-tail lines (- first 1)) (min wanted most there))) ((small?) (<= (foldl (lambda (l n) (+ n (string-length l))) 0 some) 65536)) ((l _) (if small? (file-colours path #f (string-concatenate some)) (values #f #f))))
                            (and small? [(or l (map (lambda (l) (let-values (((h f) (mark-odd l))) (cons h f))) some)) (> wanted most) (not (string=? (shown-as path) ""))])))))))))))))))
;; for a file of the repository: #1 is no issue there, and no more than a hundred commits are looked for
(def (document-names repo doer directory)
  (let ((n (reference-names repo doer directory)) (left 100))
    (make-names "/" #f (names-user? n) (lambda (id) (and (> left 0) (begin (set! left (- left 1)) ((names-commit? n) id)))) (names-commits n) (names-preview n))))

;; a text shown outside of its repository (the feed): names, and issues given with theirs
(def anywhere (make-names "/" #f (lambda (name) (let (u (user-by-name name)) (and u (memv (hash-ref u 'type) '(0 1 #f)) (eqv? (hash-ref u 'visibility) 0)))) (lambda (_) #f) #f false))
(define-helper! "RenderMarkdownToHtml" (lambda (ctx s) (or (markdown->html (go-text s) (make-links "" "" "" #f) anywhere) (html-text (go-text s)))))

(def (assign-repo! rq owner repo mode)
  (let* ((units (repo-units repo)) (o (repo-object repo owner units)) (link (repo-link repo)) (id (hash-ref repo 'id)) (u (rq-user rq)) (can (lambda (unit) (and (>= (unit-mode mode unit) 2) (memv unit units) #t))) (full (field o 'FullName [])) (about (field o 'Description []))
         (mine (if u (rows "SELECT * FROM repository WHERE fork_id = ? AND (owner_id = ? OR owner_id IN (SELECT org_id FROM org_user WHERE uid = ?))" id (hash-ref u 'id) (hash-ref u 'id)) [])) (own? (lambda (r) (eqv? (hash-ref r 'owner_id) (hash-ref u 'id))))
         (forks (map (lambda (r) (repo-object r (user-by-id (hash-ref r 'owner_id)) (repo-units r))) (append (filter own? mine) (filter (lambda (r) (not (own? r))) mine)))) (forked-by (cons (hash-ref repo 'owner_id) (map (cut hash-ref <> 'owner_id) mine)))
         (can-fork? (and u (or (not (memv (hash-ref u 'id) forked-by)) ; or into an organisation where they may make repositories
                               (ormap (lambda (r) (not (memv (hash-ref r 'org_id) forked-by)))
                                      (rows "SELECT DISTINCT team.org_id FROM team JOIN team_user ON team_user.team_id = team.id WHERE team_user.uid = ? AND (team.authorize = 4 OR team.can_create_org_repo = 1)" (hash-ref u 'id)))))))
    (parents! rq repo o)
    (let (sections (delay (sections-of repo))) (put! rq 'Editorconfig (new-object 'Editorconfig 'TabWidth (lambda (name) (let (l (force sections)) (and l (tab-width-of (editorconfig-for l (go-text name)))))))))
    (hash-put! (object-fields o) 'ComposeMetas (lambda _ (go-map 'names (reference-names repo u (repo-path repo)))))
    (for-each (lambda (t) (put! rq (string->symbol (string-append "UnitType" (symbol->string (car t)))) (cdr t))) unit-types)
    (put! rq 'ContextUser (field o 'Owner []) 'Username (hash-ref owner 'name) 'HasAccess #t 'Permission (permission-object mode units) 'RepoName (hash-ref repo 'name) 'IsEmptyRepo (on? (hash-ref repo 'is_empty))
      'RepoLink link 'RepoRelPath full 'EnableFeed #t 'FeedURL link 'NumTags (value "SELECT count(*) FROM release WHERE repo_id = ? AND sha1 <> ''" id)
      'NumReleases (value "SELECT count(*) FROM release WHERE repo_id = ? AND is_tag = 0 AND (is_draft = 0 OR ? = 1)" id (if (can 4) 1 0)) 'NumPackages (value "SELECT count(*) FROM package WHERE repo_id = ?" id)
      'NumOpenActionRuns (value "SELECT count(*) FROM action_run WHERE repo_id = ? AND status IN (4, 5, 6, 7)" id) 'Title full 'Repository o 'Owner (field o 'Owner []) 'IsRepositoryOwner (at-least? mode 4) 'IsRepositoryAdmin (at-least? mode 3)
      'RepoOwnerIsOrganization (eqv? (hash-ref owner 'type) 1) 'CanWriteCode (can 1) 'CanWriteIssues (can 2) 'CanWritePulls (can 3) 'CanWriteActions (can 10) 'IsModerationEnabled (moderation?)
      'CanSignedUserFork can-fork? 'UserAndOrgForks forks 'ShowForkModal (or (> (length forks) 1) (and can-fork? (pair? forks))) 'RepoCloneLink (field o 'CloneLink []) 'CloneButtonShowHTTPS #t
      'CloneButtonShowSSH (and (not (setting-on? "server.DISABLE_SSH" #f)) (or u (setting-on? "server.SSH_EXPOSE_ANONYMOUS" #f)) #t) 'CloneButtonOriginLink (field o 'CloneLink []) 'RepoSearchEnabled #f
      'OpenGraphTitle (hash-ref repo 'name) 'OpenGraphURL (field o 'HTMLURL []) 'OpenGraphType "object" 'OpenGraphDescription about 'OpenGraphImageURL (string-append (field o 'HTMLURL []) "/-/summary-card") 'OpenGraphImageWidth 1200 'OpenGraphImageHeight 600
      'OpenGraphImageAltText (if (string=? about "") (tr "repo.summary_card_alt" full) (tr "og.repo.summary_card.alt_description" full about)) 'BranchName (field o 'DefaultBranch []) 'CodeSearchOptions (if (index-on?) ["exact" "union"] ["exact" "union" "regexp"]) 'CodeIndexerDisabled (not (index-on?)) 'CodeIndexerUnavailable (and (index-on?) (not (index-ready?))))
    (when (and (memv 1 units) (>= (unit-mode mode 1) 1)) (put-funding! (lambda l (apply put! rq l)) repo (if (string=? (hash-ref repo 'name) ".profile") (field (field o 'Owner []) 'DisplayName []) full)))
    (when (security-tab? u repo mode) (put! rq 'HasSecurityTab #t))
    (let (m (mirror-of repo)) (when m (put! rq 'PullMirror (mirror-object m (repo-path repo)))))
    (when (eqv? 2 (hash-ref repo 'status))
      (let* ((t (transfer-of repo)) (to (and t (user-by-id (hash-ref t 'recipient_id))))) (when to (put! rq 'RepoTransfer (new-object 'RepoTransfer 'Recipient (user-object to)) 'CanUserAcceptTransfer (may-accept? u t)))))
    (when u
      (put! rq 'IsStaringRepo (and (value "SELECT id FROM star WHERE uid = ? AND repo_id = ?" (hash-ref u 'id) id) #t)
        'RepoWatchSelection (watching (row "SELECT * FROM watch WHERE user_id = ? AND repo_id = ?" (hash-ref u 'id) id))))
    o))

;; what it is a fork of, or made from, when who asks may see that; else it isn't said that it is one
(def (parents! rq repo o)
  (let ((put (cut hash-put! (object-fields o) <> <>)) (seen (lambda (k) (let* ((r (repo-by-id (or (hash-ref repo k) 0))) (owner (and r (user-by-id (hash-ref r 'owner_id))))) (and owner (at-least? (access-mode (rq-user rq) owner r) 1) (repo-object r owner (repo-units r)))))))
    (when (on? (hash-ref repo 'is_fork)) (let (r (seen 'fork_id)) (if r (put 'BaseRepo r) (put 'IsFork #f))))
    (when (on? (or (hash-ref repo 'template_id) 0)) (let (r (seen 'template_id)) (if r (put 'TemplateRepo (lambda _ r)) (put 'IsGenerated #f))))))
;; where a pull request from a branch of it would go: to the repository it is a fork of, or into itself
(def (proposals! rq repo o branch allowed?)
  (let* ((base (hash-get (object-fields o) 'BaseRepo)) (out? (and base (field base 'AllowsPulls []) #t)) (to (if out? base o)) (sub (path-escape-segments branch)))
    (put! rq 'CanCompareOrPull (and (field to 'AllowsPulls []) #t) 'BaseRepo to
      'PullRequestCtx (new-object 'PullRequestContext 'Allowed allowed? 'SameRepo (not out?) 'BaseRepo to 'HeadInfoSubURL (if out? (string-append (path-escape (hash-ref repo 'owner_name)) ":" sub) sub)))))
(def (watching w)
  (let (of (lambda (k) (and w (on? (hash-ref w k)))))
    (let ((issues (of 'watch_selection_issues)) (pulls (of 'watch_selection_pull_requests)) (releases (of 'watch_selection_releases)))
      (new-object 'WatchSelection 'Issues issues 'PullRequests pulls 'Releases releases 'IsWatching (or issues pulls releases) 'IsFullyWatching (and issues pulls releases)))))

;; what the .editorconfig of a commit, or of the default branch, says: for editorconfig-for; or #f
(def (editorconfig-in directory id)
  (let (e (and id (entry-at directory id [".editorconfig"])))
    (and e (equal? (entry-type e) "blob") (< (or (entry-size e) 0) 262144) (remembered [directory 'editorconfig (entry-id e)] (lambda () (let (bytes (blob directory e)) (and bytes (parse-editorconfig (text-of bytes)))))))))
(def (sections-of repo) (let (directory (repo-path repo)) (editorconfig-in directory (branch-commit directory (text (hash-ref repo 'default_branch))))))
;; "branch/a/b/c": the longest branch (or tag) that starts the path, and the rest. (values type name commit names) or type #f
(def (resolve directory refs type rest)
  (let try ((n (length rest)))
    (if (zero? n) (values #f #f #f [])
      (let* ((name (joined (take rest n) "/"))
             (id (case type
                   ((branch) (ref-commit refs (string-append "refs/heads/" name))) ((tag) (ref-commit refs (string-append "refs/tags/" name)))
                   (else (and (= n 1) (commit-called directory refs name))))))
        (if (and id (read-commit directory id)) (values type name id (list-tail rest n)) (try (- n 1)))))))
;; what stands after commit/: an id, HEAD, and as in Forgejo a tag's or branch's name, or how an id begins. At least four characters, no other of git's words
(def (commit-called directory refs name)
  (cond ((or (string=? name "HEAD") (rx-find "^([0-9a-f]{40}|[0-9a-f]{64})$" name)) (commit-id directory name)) ((< (string-length name) 4) #f)
        ((or (ref-commit refs (string-append "refs/tags/" name)) (ref-commit refs (string-append "refs/heads/" name))) => values)
        (else (and (rx-find "^[0-9a-fA-F]{4,64}$" name) (commit-id directory name))))) ; git takes capitals too
;; called by less than its id: a header says where the page is for good
(def (say-whole! rq repo directory refs before name rest)
  (let (id (and (not (object-id? name)) (commit-called directory refs name)))
    (when id
      (using (req (rq-raw rq) : Request)
        (let ((q (or req.url.query "")) (link (repo-link repo)))
          (set! (rq-cookies rq)
            (cons (cons "Link" (string-append "<" (app-url) (substring link 1 (string-length link)) "/" before id (below rest) (if (rx-find "^[A-Za-z0-9%&=._~+-]+$" q) (string-append "?" q) "") ">; rel=\"canonical\"")) (rq-cookies rq))))))))
(def (ref-commit refs name) (let (r (assoc name refs)) (and r (cdr r))))
(def (take l n) (if (zero? n) [] (cons (car l) (take (cdr l) (- n 1)))))

;; these check the rights to their own part of a repository; everything else needs those to its code
(def without-code '("projects" "packages" "issues" "pulls" "labels" "milestones" "milestone" "releases" "releases.rss" "releases.atom" "settings" "stars" "watchers" "activity" "badges" "activity_author_data" "wiki" "actions" "security"))
;; these are there before the first commit is
(def without-commits '("-" "projects" "packages" "settings" "stars" "watchers" "issues" "labels" "milestones" "milestone" "_new" "_upload" "badges" "activity" "wiki" "actions" "security"))
(def (repo-page rq owner-name repo-name rest)
  (with-repo rq owner-name repo-name
    (lambda (owner repo mode)
      (let* ((o (assign-repo! rq owner repo mode)) (directory (repo-path repo)) (refs (all-refs directory)) (default (field o 'DefaultBranch [])) (home (ref-commit refs (string-append "refs/heads/" default))))
       (let at-place ((rest rest))
        (cond
         ;; still on its way here: only that is shown, and the settings
         ((and (being-made? repo) (not (equal? rest '())) (not (equal? (car rest) "settings"))) (redirect (repo-link repo)))
         ((and (being-made? repo) (null? rest)) (put-migrating! rq o repo) (page rq 200 "repo/migrate/migrating"))
         ((and (not (can? mode repo 1 1)) (not (and (pair? rest) (member (car rest) without-code))))
          (let (other (and (or (null? rest) (and (equal? (car rest) "src") (pair? (cdr rest)))) (find (lambda (p) (can? mode repo (cdr p) 1)) '(("issues" . 2) ("pulls" . 3) ("releases" . 4))))) (if other (redirect (string-append (repo-link repo) "/" (car other))) (not-found rq))))
         ((and (not home) (or (null? rest) (and (null? refs) (equal? (car rest) "src") (pair? (cdr rest))))) (put! rq 'PageIsViewCode #t 'RepositoryUploadEnabled (setting-on? "repository.upload.ENABLED" #t)) (page rq 200 "repo/empty"))
         ((null? rest) (code-page rq repo o mode directory refs 'branch default home []))
         ((and home (pair? (cdr rest)) (member (car rest) '("src" "raw" "media" "commits" "render" "blame")) (standing-for rq repo directory refs default home (car rest) (cdr rest)))
          => (lambda (to) (if (string? to) (redirect to) (at-place (cons (car rest) to)))))
         ((and (member (car rest) '("raw" "media")) (= (length rest) 3) (string=? (cadr rest) "blob") (rx-find "^([0-9a-f]{40}|[0-9a-f]{64})$" (caddr rest)))
          (let (id (caddr rest)) (if (equal? (string-trim (or (git-text directory "cat-file" "-t" id) "")) "blob") (let (e (entry "100644" "blob" id #f ".")) (if (string=? (car rest) "media") (media-file rq (hash-ref repo 'id) directory e) (raw-file rq directory e))) (not-found rq))))
         ((and (equal? (car rest) "src") (pair? (cdr rest)) (member (cadr rest) '("branch" "tag" "commit")))
          (let-values (((type name id names) (resolve directory refs (string->symbol (cadr rest)) (cddr rest))))
            (if type (code-page rq repo o mode directory refs type name id names) (not-found rq))))
         ((and (member (car rest) '("raw" "media")) (pair? (cdr rest)) (member (cadr rest) '("branch" "tag" "commit")))
          (let-values (((type name id names) (resolve directory refs (string->symbol (cadr rest)) (cddr rest))))
            (let (e (and type (pair? names) (entry-at directory id names)))
              (if (and e (equal? (entry-type e) "blob")) (if (string=? (car rest) "media") (media-file rq (hash-ref repo 'id) directory e) (raw-file rq directory e)) (not-found rq)))))
         ((and (or home (member (car rest) without-commits)) (hash-get repo-pages (car rest))) => (lambda (handler) (handler rq repo o mode directory refs home (cdr rest))))
         ((hash-get repo-pages (car rest)) (not-found rq))  ; a repository with nothing in it
         (else (no-such-page rq))))))))
;; branch/HEAD stands for the default branch: => the path as it is meant. A branch renamed since, and addresses from
;; before they said what kind of name follows (src/main/a.txt): => the link to go to. Or #f
(def (standing-for rq repo directory refs default home kind rest)
  (let ((called (lambda (type) (let-values (((found name id names) (resolve directory refs type (cdr rest)))) found))))
    (cond
     ((and (string=? (car rest) "HEAD") (member kind '("src" "raw" "media" "commits"))) (string-append (repo-link repo) "/" kind "/branch/" (path-escape-segments default) (below (cdr rest))))
     ((null? (cdr rest)) (and (member kind '("src" "raw" "media" "commits")) (not (member (car rest) '("branch" "tag" "commit" "blob"))) (older-link repo directory refs default kind rest)))
     ((string=? (car rest) "branch")
      (cond ((called 'branch) #f) ((string=? (cadr rest) "HEAD") (cons "branch" (cons default (cddr rest))))
            ((renamed-since repo (cdr rest))
             => (lambda (r) (flash! rq "info" (tr-text "repo.branch.renamed" (car r) (cadr r))) (string-append (repo-link repo) "/" kind "/branch/" (path-escape-segments (cadr r)) (below (caddr r)))))
            (else #f)))
     ((string=? (car rest) "commit") (say-whole! rq repo directory refs (string-append kind "/commit/") (cadr rest) (cddr rest)) #f)
     ((or (member (car rest) '("tag" "blob")) (not (member kind '("src" "raw" "media" "commits")))) #f)
     (else (older-link repo directory refs default kind rest)))))
(def (below names) (string-concatenate (map (lambda (n) (string-append "/" (path-escape n))) names)))
(def (older-link repo directory refs default kind rest)
  (let ((at (lambda (type name names) (string-append (repo-link repo) "/" kind "/" type "/" (path-escape-segments name) (below names)))) (as (lambda (type) (let-values (((found name id names) (resolve directory refs type rest))) (and found (cons name names))))))
    (cond ((as 'branch) => (lambda (p) (at "branch" (car p) (cdr p)))) ((as 'tag) => (lambda (p) (at "tag" (car p) (cdr p))))
          ((rx-find "^([0-9a-f]{40}|[0-9a-f]{64})$" (car rest)) (at "commit" (car rest) (cdr rest))) (else (at "branch" default rest)))))
(def (renamed-since repo names)              ; => old name, new name, the rest of the path
  (let try ((n 1))
    (and (<= n (min 20 (length names)))
         (let* ((name (joined (take names n) "/")) (r (row "SELECT * FROM renamed_branch WHERE repo_id = ? AND \"from\" = ? ORDER BY id DESC" (hash-ref repo 'id) name)))
           (if r [name (text (hash-ref r 'to)) (list-tail names n)] (try (+ n 1)))))))
;; render/…: a file as the page would show it, by itself: what is safe as HTML, everything else as its text
(define-repo-page! "render"
  (lambda (rq repo o mode directory refs home rest)
    (let-values (((type name id names) (if (and (pair? rest) (pair? (cdr rest)) (member (car rest) '("branch" "tag" "commit"))) (resolve directory refs (string->symbol (car rest)) (cdr rest)) (values #f #f #f []))))
      (let (e (and type (pair? names) (entry-at directory id names)))
        (cond
         ((not (and e (equal? (entry-type e) "blob"))) (not-found rq)) ((>= (blob-length directory e) shown-below) (raw-file rq directory e))
         (else
          (let* ((bytes (blob directory e)) (path (path-escape-segments (joined names "/"))) (ref (string-append (symbol->string type) "/" (path-escape-segments name))) (raw (string-append (repo-link repo) "/raw/" ref "/"))
                 (h (file->html (entry-name e) bytes (make-links (repo-link repo) ref (joined (take names (- (length names) 1)) "/") #t) (string-append raw path) (string-append raw (path-escape (joined names "/"))) (document-names repo (rq-user rq) directory) alone?: #t))
                 (headers (lambda (type) (list (cons "Content-Type" type) '("X-Content-Type-Options" . "nosniff") '("Content-Security-Policy" . "frame-src 'self'; sandbox allow-scripts")))))
            (cond (h (make-answer 200 (headers "text/html; charset=utf-8") (string->utf8 (go-text h)))) ((text? bytes) (make-answer 200 (headers "text/plain; charset=utf-8") bytes)) (else (plain 500 "Unsupported file type render\n"))))))))))

;; a file as it is: never as a type a browser would run (an SVG's sandbox keeps its scripts from running). A large one goes from git to who asks without being held here
(def shown-below 8388608)                   ; from here on a file isn't shown on a page
(def (raw-file rq directory e)
  (if (<= (blob-length directory e) 1048576) (let (bytes (blob directory e)) (make-answer 200 (raw-headers (entry-name e) bytes) bytes))
    (let (headers (raw-headers (entry-name e) (blob-start directory e 8000)))
      (make-answer 200 headers (if (equal? (rq-method rq) "HEAD") (u8vector) (lambda (req res) (stream! rq res headers (cut blob-through directory e <>))))))))
;; the same, but of one that lies in LFS the file itself
(def (media-file rq repo-id directory e)
  (let (p (and (<= (blob-length directory e) 1024) (pointed-to repo-id (blob directory e)))) ; what points into LFS is small
    (if (not p) (raw-file rq directory e)
      (let ((size (cdr p)) (tag (string-append "\"" (car p) "\"")))
        (if (member tag (map string-trim (string-split (or (header rq "If-None-Match") "") #\,))) (make-answer 304 [(cons "Etag" tag)] (u8vector))
          (or (sent-on rq "lfs" (lfs-place (car p)) (entry-name e))
              (kept-answer rq 200 "lfs" (lfs-place (car p)) 0 size (append (raw-headers (entry-name e) (first-of-lfs (car p) (min size 8000))) [(cons "Etag" tag)]))))))))
(def (raw-headers name bytes)               ; bytes: how it begins is enough
  (let* ((picture (sniff-image bytes)) (svg? (equal? picture "image/svg+xml")) (played (sniff-played bytes)) (pdf? (equal? played "application/pdf")))
    (append (list (cons "Content-Type" (cond (svg? picture) (played) ((text? bytes) "text/plain; charset=utf-8") (else (or picture "application/octet-stream")))) '("X-Content-Type-Options" . "nosniff")
                  (cons "Content-Disposition" (if (and svg? (not (setting-on? "ui.svg.ENABLE_RENDER" #t))) (rx-replace "^inline" (named-inline name) "attachment") (named-inline name))))
            ;; browsers don't show a PDF in a sandbox; its scripts can't leave it. Sound and film have none
            (cond (pdf? '(("Content-Security-Policy" . "default-src 'none'; style-src 'unsafe-inline'"))) (played []) (else '(("Content-Security-Policy" . "default-src 'none'; style-src 'unsafe-inline'; sandbox")))))))
(def (named-inline name) (string-append "inline; filename=\"" (rx-replace* "[\"\\\\]" (rx-replace* "[[:cntrl:]]" name "_") "\\\\\\0") "\"; filename*=UTF-8''" (path-escape name)))
(def (text? bytes) (let (n (min 8000 (u8vector-length bytes))) (let loop ((i 0)) (or (= i n) (and (not (zero? (u8vector-ref bytes i))) (loop (+ i 1)))))))

(def (signature name email time zone) (new-object 'Signature 'Name name 'Email email 'When (make-moment time zone)))
(def (commit-object c)
  (new-object 'Commit 'Message (lambda () (commit-message c)) 'CommitMessage (commit-message c) 'Summary (let (s (first-line (commit-message c))) (if (> (string-length s) 2000) (string-append (substring s 0 2000) "…") s)) 'Signature (void)
    'Author (signature (commit-author-name c) (commit-author-email c) (commit-author-time c) (commit-author-zone c)) 'Committer (signature (commit-committer-name c) (commit-committer-email c) (commit-committer-time c) (commit-committer-zone c)) 'ParentCount (length (commit-parents c))))
(def (first-line m) (let (i (string-index m #\newline)) (if i (substring m 0 i) m)))

;; as people order names: numbers by size, letters whatever their case, and of two alike the small letter first
(def (natural<? a b)
  (let loop ((x (string->list a)) (y (string->list b)))
    (cond ((and (null? x) (null? y)) (string>? a b)) ((null? y) #f) ((null? x) #t)
          ((and (char<=? #\0 (car x) #\9) (char<=? #\0 (car y) #\9))
           (let*-values (((m x) (digits-of x)) ((n y) (digits-of y))) (if (= m n) (loop x y) (< m n))))
          (else (let ((m (char-downcase (car x))) (n (char-downcase (car y)))) (if (char=? m n) (loop (cdr x) (cdr y)) (char<? m n)))))))
(def (digits-of l) (let loop ((l l) (n 0)) (if (and (pair? l) (char<=? #\0 (car l) #\9)) (loop (cdr l) (+ (* 10 n) (- (char->integer (car l)) 48))) (values n l))))

;; what the pages of a branch, tag or commit know of it
(def (assign-ref! rq repo o mode directory refs type name id names)
  (let* ((kind (symbol->string type)) (sub (string-append kind "/" (path-escape-segments name)))
         (branch-link (string-append (repo-link repo) "/src/" sub)) (path (joined names "/")) 
         (paths (let loop ((n 1)) (if (> n (length names)) [] (cons (joined (take names n) "/") (loop (+ n 1)))))))
    (proposals! rq repo o (if (eq? type 'branch) name (field o 'DefaultBranch [])) (can-propose? rq repo mode))
    (put! rq 'RepositoryUploadEnabled #t 'Topics (repo-topics repo)
      'IsViewBranch (eq? type 'branch) 'IsViewTag (eq? type 'tag) 'IsViewCommit (eq? type 'commit) 'CanCreateBranch (and (>= (unit-mode mode 1) 2) (not (on? (hash-ref repo 'is_mirror))) (not (on? (hash-ref repo 'is_archived)))) 'BranchName (if (eq? type 'branch) name (field o 'DefaultBranch [])) 'RefName name 'TagName (if (eq? type 'tag) name "") 'BranchNameSubURL sub 'CommitID id 'TreePath path 'TreeNames names 'Paths paths
      'BranchLink branch-link 'TreeLink (if (null? names) branch-link (string-append branch-link "/" (path-escape-segments path))) 'CommitsCount (commit-count directory id) 'BranchesCount (length (ref-names refs "refs/heads/"))
      'Branches (ref-names refs "refs/heads/") 'Tags (ref-names refs "refs/tags/") 'CanEditReadmeFile (and (eq? type 'branch) (or (>= (unit-mode mode 1) 2) (delegated? (rq-user rq) repo name)) (not (on? (hash-ref repo 'is_archived))) (field o 'CanEnableEditor []))
      'OpenWithEditorApps (map (lambda (a) (let (m (rx-find "^(vscode|vscodium|jetbrains)(:|$)" (cadr a))) (go-map 'DisplayName (car a) 'OpenURL (cadr a) 'IconHTML (svg (if m (string-append "gitea-open-with-" (cadr m)) "gitea-git") 16 "tw-mr-2"))))
                               (let (l (chosen-editors)) (if (null? l) usual-editors l))))))

;; a branch, tag or commit that is there, without such a file
(def (no-such-path rq repo type name path)
  (put! rq 'NotFoundPrompt (tr (string-append "repo.tree_path_not_found." (symbol->string type)) path (path-escape name)) 'NotFoundGoBackURL (string-append (repo-link repo) "/src/" (symbol->string type) "/" (path-escape name)))
  (not-found rq))
(def (above! rq names) (when (pair? names) (put! rq 'HasParentPath #t) (when (> (length names) 1) (put! rq 'ParentPath (string-append "/" (joined (take names (- (length names) 1)) "/"))))))
(def (code-page rq repo o mode directory refs type name id names)
  (let ((commit (read-commit directory id)) (e (and (pair? names) (entry-at directory id names))) (path (joined names "/")))
    (assign-ref! rq repo o mode directory refs type name id names)
    (put! rq 'PageIsViewCode #t 'Title (let (about (field o 'Description [])) (string-append (field o 'FullName []) (if (string=? about "") "" (string-append ": " about)))) 'LanguageStats (language-stats (hash-ref repo 'id)))
    (when (and (null? names) (eq? type 'branch)) (fork-behind! rq repo o name mode))
    (when (or (null? names) e) (lately-pushed! rq repo o))
    (above! rq names)
    (cond
     ((and (pair? names) (not e)) (no-such-path rq repo type name path))
     ((or (not e) (equal? (entry-type e) "tree")) (directory-page rq directory commit (if e (entry-id e) id) (if (null? names) "" (string-append path "/")) id))
     ((equal? (entry-type e) "blob") (file-page rq directory e names))
     (else (not-found rq)))))
;; how a fork's branch stands to the same one of what it was made from. may-read?: of that repository's row. => [may it follow, its commit, the other's, how many it lacks], or #f: no such branch
(def (fork-state repo branch may-read?)
  (let (mine (branch-commit (repo-path repo) branch))
    (and mine
         (let* ((base (and (on? (hash-ref repo 'is_fork)) (not (on? (hash-ref repo 'is_archived))) (row "SELECT * FROM repository WHERE id = ?" (hash-ref repo 'fork_id)))) (there (and base (may-read? base) (repo-path base))) (theirs (and there (branch-commit there branch))))
           (cond ((not base) [#f #f #f 0]) ((or (not theirs) (string=? mine theirs) (not (git-text there "merge-base" "--is-ancestor" mine theirs))) [#f mine theirs 0])
                 (else [#t mine theirs (or (string->number (string-trim (or (git-text there "rev-list" "--count" (string-append mine ".." theirs)) ""))) 0)]))))))
(def (fork-behind! rq repo o branch mode)   ; the button for it
  (when (and (on? (hash-ref repo 'is_fork)) (rq-user rq) (>= (unit-mode mode 1) 2) (not (on? (hash-ref repo 'is_archived))) (may-push? (rq-user rq) repo (rule-for (hash-ref repo 'id) branch)))
    (let (state (fork-state repo branch (lambda (r) (can? (mode-of (rq-user rq) (hash-ref r 'id)) r 1 1))))
      (when (and state (car state))
        (put! rq 'CanSyncFork #t 'ForkCommitsBehind (cadddr state) 'BaseBranchLink (string-append (field (field o 'BaseRepo []) 'HTMLURL []) "/src/branch/" (path-escape-segments branch)))))))
;; who may write to the code, or has a fork of it, can propose a pull request
(def (can-propose? rq repo mode)
  (or (>= (unit-mode mode 1) 2) (and (rq-user rq) (value "SELECT id FROM repository WHERE owner_id = ? AND fork_id = ? LIMIT 1" (hash-ref (rq-user rq) 'id) (hash-ref repo 'id)) #t)))
;; what who looks pushed in the last half hour, to a branch no pull request comes from yet, here or in a fork of one's own: the page offers to compare it
(def (lately-pushed! rq repo o)
  (let ((u (rq-user rq)) (base (hash-get (object-fields o) 'BaseRepo)))
    (def (new-ones r)
      (let* ((directory (repo-path r)) (home (text (hash-ref r 'default_branch))) (head (branch-commit directory home)))
        (map (cut cons r <>)
             (filter (lambda (b) (let (id (hash-ref b 'commit_id)) (and head (not (string=? id head)) (object-id? id) (git-text directory "merge-base" "--is-ancestor" head id))))
                     (rows "SELECT * FROM branch WHERE pusher_id = ? AND is_deleted = 0 AND name <> ? AND repo_id = ? AND commit_time >= ? AND name NOT IN (SELECT p.head_branch FROM pull_request p JOIN issue i ON i.id = p.issue_id WHERE p.head_repo_id = ? AND (p.has_merged = 1 OR i.is_closed = 0)) ORDER BY commit_time DESC LIMIT 2"
                           (hash-ref u 'id) home (hash-ref r 'id) (- (current-seconds) 1800) (hash-ref r 'id))))))
    (when (and u (not (on? (hash-ref repo 'is_mirror))) (or (field o 'AllowsPulls []) (and base (field base 'AllowsPulls []))))
      (let* ((fork (and (not (on? (hash-ref repo 'is_fork))) (row "SELECT * FROM repository WHERE owner_id = ? AND fork_id = ? LIMIT 1" (hash-ref u 'id) (hash-ref repo 'id)))) (l (append (new-ones repo) (if fork (new-ones fork) []))) (to (or base o)))
        (when (pair? l)
          (hash-put! (object-fields o) 'ComposeBranchCompareURL
            (lambda (_ name) (string-append (field to 'Link []) "/compare/" (path-escape-segments (field to 'DefaultBranch [])) "..." (if base (string-append (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)) ":") "") (path-escape-segments name))))
          (put! rq 'RecentlyPushedNewBranches
            (map (lambda (p) (let (r (car p)) (new-object 'Branch 'Name (hash-ref (cdr p) 'name) 'CommitTime (hash-ref (cdr p) 'commit_time) 'GetRepo (lambda _ (new-object 'Repository 'ID (hash-ref r 'id) 'FullName (string-append (hash-ref r 'owner_name) "/" (hash-ref r 'name)) 'Link (repo-link r)))))) l)))))))
(def (repo-topics repo) (map (cut hash-ref <> 'name) (rows "SELECT t.name AS name, t.id AS id FROM topic t JOIN repo_topic r ON r.topic_id = t.id WHERE r.repo_id = ? ORDER BY t.name" (hash-ref repo 'id))))

(def (latest! rq directory id)
  (let (c (read-commit directory id))
    (put! rq 'LatestCommit (known-commit id c (repo-by-id (field (hash-ref (rq-data rq) 'Repository) 'ID []))) 'LatestCommitUser (or (author c) (void)) 'LatestCommitVerification (verification-of-row (repo-by-id (field (hash-ref (rq-data rq) 'Repository) 'ID [])) c))
    (put-statuses! rq id 'LatestCommitStatus 'LatestCommitStatuses)))
;; what other programs said of commits (api-git.ss): each one's last word
(def (status-object s) (new-object 'CommitStatus 'State (state-of s) 'Context (text (hash-ref s 'context)) 'Description (text (hash-ref s 'description)) 'TargetURL (text (hash-ref s 'target_url))))
;; a push may bring ten thousand commits: neither a procedure nor SQLite takes that many arguments at once. ask: (lambda (some-of-them "?, ?, …") rows)
(def (rows-of-many l ask)
  (let loop ((l l) (some []) (n 0) (out []))
    (if (or (= n 500) (and (null? l) (> n 0))) (loop l [] 0 (cons (ask some (joined (map (lambda (_) "?") some) ", ")) out))
      (if (null? l) (append-all (reverse out)) (loop (cdr l) (cons (car l) some) (+ n 1) out)))))
(def (statuses-said repo-id ids)            ; => (lambda (id) …) => (values the worst or (void), all)
  (let (said (make-hash-table-string))
    (when (pair? ids)
      (for-each (lambda (s) (hash-update! said (hash-ref s 'sha) (lambda (l) (cons s (filter (lambda (x) (not (equal? (hash-ref x 'context_hash) (hash-ref s 'context_hash)))) l))) []))
                (rows-of-many ids (lambda (ids marks) (apply rows (string-append "SELECT * FROM commit_status WHERE repo_id = ? AND sha IN (" marks ") ORDER BY \"index\"") repo-id ids)))))
    (lambda (id) (let (l (reverse (hash-ref said id []))) (if (null? l) (values (void) []) (values (status-object (worst l)) (map status-object l)))))))
(def (put-statuses! rq id worst-key all-key) ; of the page's repository
  (let-values (((worst all) ((statuses-said (field (hash-ref (rq-data rq) 'Repository) 'ID []) [id]) id))) (put! rq worst-key worst all-key all)))
;; of the last commits of pull requests in a list: by the pull request's number in the database
(def (pull-statuses! rq issues)
  (let* ((pulls (filter-map (lambda (i) (let (p (field i 'PullRequest [])) (and (object? p) p))) issues)) (last (go-map)) (all (go-map)))
    (for-each
     (lambda (base)
       (when (value "SELECT id FROM commit_status WHERE repo_id = ? LIMIT 1" base)
         (let* ((repo (row "SELECT * FROM repository WHERE id = ?" base)) (directory (and repo (repo-path repo)))
                (heads (if repo (filter-map (lambda (p) (and (eqv? (field p 'BaseRepoID []) base) (let (id (commit-id directory (string-append "refs/pull/" (number->string (field p 'Index [])) "/head"))) (and id (cons (field p 'ID []) id))))) pulls) [])) (said (statuses-said base (map cdr heads))))
           (for-each (lambda (h) (let-values (((w l) (said (cdr h)))) (when (pair? l) (hash-put! last (car h) w) (hash-put! all (car h) l)))) heads))))
     (foldl (lambda (p l) (let (id (field p 'BaseRepoID [])) (if (memv id l) l (cons id l)))) [] pulls))
    (put! rq 'CommitLastStatus last 'CommitStatuses all)))
(def (author c) (let (u (owner-of-address (commit-author-email c))) (and u (user-object u))))
(def (known-commit id c (repo #f))          ; repo: its row, for who wants to say whether it is signed
  (let (o (commit-object c)) (hash-put! (object-fields o) 'ID (new-object 'ObjectID 'String id 'IsZero #f)) (when (and repo (signed-commit? repo c)) (hash-put! (object-fields o) 'Signature #t)) o))

;; a folder that holds nothing but another is shown joined with it, as vendor/lib: names of folders of the tree => how far each leads.
;; git is asked once for each step down
(def (joined-folders directory tree names)
  (let (make (lambda ()
      (let (far (make-hash-table-string))
        (for-each (lambda (n) (hash-put! far n n)) names)
        (let down ((names (if (> (length names) 2000) [] names)) (deep 0))  ; names: those that may lead further
          (when (and (pair? names) (< deep 50))
            (let (inside (make-hash-table-string))      ; a folder's path => #f, or the only folder in it
              (for-each
               (lambda (l)
                 (let* ((tab (string-index l #\tab)) (path (and tab (substring l (+ tab 1) (string-length l)))) (cut (and path (string-rindex path #\/))))
                   (when cut (let (above (substring path 0 cut)) (hash-put! inside above (and (not (hash-key? inside above)) (string-prefix? "040000 tree " l) path))))))
               (split-nul (or (apply git-text directory "--literal-pathspecs" "ls-tree" "-z" "--end-of-options" tree (map (lambda (n) (string-append (hash-ref far n) "/")) names)) "")))
              (down (filter (lambda (n) (let (next (hash-get inside (hash-ref far n))) (and next (begin (hash-put! far n next) #t)))) names) (+ deep 1)))))
        far)))
    (if (object-id? tree) (remembered [directory 'joined tree] make) (make))))
(def (entry-object e folder (far #f))
  (new-object 'TreeEntry 'Name (entry-name e) 'IsDir (equal? (entry-type e) "tree") 'IsSubModule (equal? (entry-type e) "commit") 'IsSubmodule (equal? (entry-type e) "commit") 'IsLink (equal? (entry-mode e) "120000") 'IsExecutable (equal? (entry-mode e) "100755")
    'ModeName (cond ((equal? (entry-mode e) "120000") "symlink") (else (entry-type e))) 'GetSubJumpablePathName (or (and far (hash-get far (entry-name e))) (entry-name e)) 'Size (or (entry-size e) 0)))

(def (directory-page rq directory commit tree folder id)
  (let* ((entries (files! rq directory tree folder id)) (readme (readme-in directory id folder entries #t)))
    (unless (string=? folder "")
      (put! rq 'HideRepoInfo #t 'Title (tr "repo.file.title" (string-append (field (hash-ref (rq-data rq) 'Repository) 'Name []) "/" (hash-ref (rq-data rq) 'TreePath)) (hash-ref (rq-data rq) 'RefName))))
    (when readme (apply show-readme! rq directory readme))
    (page rq 200 "repo/home")))
;; what .gitmodules says of a commit: path => address. Too long a one says nothing, as in Forgejo
(def (submodules-in directory id)
  (let (e (entry-at directory id [".gitmodules"]))
    (if (and e (equal? (entry-type e) "blob") (not (equal? (entry-mode e) "120000")) (<= (or (entry-size e) 0) 65536))
      (remembered [directory 'submodules (entry-id e)] (lambda () (submodule-table (text-of (blob directory e)))))
      (submodule-table ""))))
(def (submodule-object modules path commit)
  (let (url (hash-get modules path))
    (new-object 'Submodule 'Path path 'URL (or url "") 'Commit (new-object 'ObjectID 'String commit 'IsZero #f)
      'ResolveUpstreamURL (lambda (page . _) (submodule-page (or url "") (app-url) (let (page (go-text page)) (if (string-prefix? (app-url) page) (substring page (string-length (app-url)) (string-length page)) page)) (setting "server.SSH_DOMAIN" (setting "server.DOMAIN" "localhost")))))))
;; what lies in a folder, each with its last commit. => its entries
(def (files! rq directory tree folder id)
  (let* ((entries (list-tree directory tree)) (order (lambda (a b) (natural<? (entry-name a) (entry-name b)))) (folder? (lambda (e) (member (entry-type e) '("tree" "commit"))))
         (entries (append (list-sort order (filter folder? entries)) (list-sort order (filter (lambda (e) (not (folder? e))) entries))))
         (last (last-commits directory id folder (map entry-name entries))) (seen (make-hash-table-string)) (far (joined-folders directory tree (map entry-name (filter (lambda (e) (equal? (entry-type e) "tree")) entries))))
         (modules (delay (submodules-in directory id)))
         (the-commit (lambda (cid) (if cid (or (hash-get seen cid) (let (o (known-commit cid (read-commit directory cid))) (hash-put! seen cid o) o)) (void)))))
    (latest! rq directory (if (string=? folder "") id (last-change directory id folder)))
    (put! rq 'IsViewDirectory #t 'Files (map (lambda (e) (go-map 'Entry (entry-object e folder far) 'Commit (the-commit (hash-get last (entry-name e))) 'Submodule (if (equal? (entry-type e) "commit") (submodule-object (force modules) (string-append folder (entry-name e)) (entry-id e)) (void)))) entries))
    entries))
;; the list of files alone: Forgejo's pages fetch it when last commits took too long
(define-repo-page! "lastcommit"
  (lambda (rq repo o mode directory refs home rest)
    (let-values (((name id names) (let-values (((type name id names) (resolve directory refs 'commit rest))) (values name id (filter (lambda (n) (not (string=? n ""))) names)))))
      (let (e (and name (pair? names) (entry-at directory id names)))
        (if (not (and name (or (null? names) (and e (equal? (entry-type e) "tree"))))) (not-found rq)
          (begin
            (say-whole! rq repo directory refs "lastcommit/" name names)
            (assign-ref! rq repo o mode directory refs 'commit name id names) (above! rq names)
            (files! rq directory (if e (entry-id e) id) (if e (string-append (joined names "/") "/") "") id)
            (page rq 200 "repo/view_list")))))))

;; the README of a folder, in the visitors' language first, then Markdown, Org and plain text; at the top also one in docs/, .forgejo/, .gitea/ or .github/.
;; => (its entry, what is in it, its folder, its folder below this one), or #f
;; "zh-CN" => .zh-cn.md, .zh_cn.md, .zh.md, _zh.md, .md, then the same for Org
(def (readme-endings)
  (let* ((lang (string-append "." (string-downcase (language)))) (dash (string-index lang #\-)) (of (lambda (end) (append (if dash [(string-append lang end) (string-append (rx-replace* "-" lang "_") end) (string-append (substring lang 0 dash) end) (string-append "_" (substring lang 1 dash) end)] [(string-append lang end)]) [end]))))
    (append (of ".md") (of ".org") [".txt" ""])))
(def (readme-rank name)
  (let (name (string-downcase name))
    (and (string-prefix? "readme" name)
         (let (rest (substring name 6 (string-length name))) (let loop ((l (readme-endings)) (i 0)) (cond ((null? l) (and (string-prefix? "." rest) i)) ((string=? (car l) rest) i) (else (loop (cdr l) (+ i 1)))))))))
(def (link-end directory id folder e)       ; what a link leads to in the same commit: (path . entry), or #f when it leads nowhere
  (let loop ((folder folder) (e e) (left 8))
    (cond
     ((not (equal? (entry-mode e) "120000")) (cons (if (string=? folder "") (entry-name e) (string-append folder "/" (entry-name e))) e))
     ((or (zero? left) (> (or (entry-size e) 0) 4096)) #f)
     (else
      (let (path (let walk ((l (string-split (text-of (blob directory e)) #\/)) (out (reverse (if (string=? folder "") [] (string-split folder #\/)))))
                   (cond ((null? l) (reverse out)) ((string=? (car l) ".") (walk (cdr l) out)) ((string=? (car l) "..") (and (pair? out) (walk (cdr l) (cdr out)))) ((string=? (car l) "") (and (pair? out) (walk (cdr l) out))) (else (walk (cdr l) (cons (car l) out))))))
        (let (found (and path (pair? path) (entry-at directory id path))) (and found (loop (joined (take path (- (length path) 1)) "/") found (- left 1)))))))))
(def (followed directory id folder e) (let (p (link-end directory id folder e)) (and p (equal? (entry-type (cdr p)) "blob") (cdr p)))) ; a file, itself when it is no link
(def (readme-in directory id folder entries top?)
  (let* ((best (foldl (lambda (e best) (let (rank (and (equal? (entry-type e) "blob") (readme-rank (entry-name e)))) (if (and rank (or (not best) (< rank (car best)) (and (= rank (car best)) (natural<? (entry-name (cadr best)) (entry-name e)))) (followed directory id folder e)) [rank e] best))) #f entries)))
    (cond
     (best [(cadr best) (followed directory id folder (cadr best)) folder ""])
     ((and top? (string=? folder ""))
      (ormap (lambda (names)
               (let (found (ormap (lambda (name) (find (lambda (e) (and (equal? (entry-type e) "tree") (string=? (string-downcase (entry-name e)) name))) entries)) names))
                 (and found (let (r (readme-in directory id (entry-name found) (list-tree directory (entry-id found)) #f)) (and r [(car r) (cadr r) (caddr r) (entry-name found)])))))
             '(("docs") (".gitea" ".forgejo") (".github"))))
     (else #f))))

;; what is shown as a page as HTML that is safe, anything else as its own text
(def plain-status (new-object 'EscapeStatus 'Escaped #f 'HasAmbiguous #f 'HasInvisible #f 'HasBadRunes #f 'HasError #f))
(def (show-text! rq name bytes folder type: (type (shown-as name)))
  (let* ( (data (rq-data rq)) (path (if (string=? folder "") name (string-append folder "/" name))) (raw (string-append (hash-ref data 'RepoLink) "/raw/" (hash-ref data 'BranchNameSubURL) "/")) (repo (repo-by-id (field (hash-ref data 'Repository) 'ID [])))
         (kept (if (text-at (text-of bytes) "/src/commit/") (lambda (key make) (make)) remembered)) ; lines of another repository are shown only as long as they may be read
         (markup (and (not (string=? type ""))
                      (kept ['markup (language) (sha256 bytes) (hash-ref data 'RepoLink) (hash-ref data 'BranchNameSubURL) path (and (rq-user rq) (hash-ref (rq-user rq) 'id))]
                        (lambda ()
                          (let (h (file->html name bytes (make-links (hash-ref data 'RepoLink) (hash-ref data 'BranchNameSubURL) folder #t) (string-append raw (path-escape-segments path)) (string-append raw (path-escape path)) (and repo (document-names repo (rq-user rq) (repo-path repo))) type: type))
                            (and h (let-values (((s found) (mark-odd-html (go-text h)))) (cons (html s) found)))))))))
    (let-values (((text found) (if markup (values (car markup) (cdr markup)) (mark-odd (text-of bytes)))))
      (if markup (put! rq 'IsMarkup #t 'MarkupType type) (put! rq 'IsPlainText #t))
      (put! rq 'FileContent (if markup text (html text)) 'EscapeStatus (escape-status found)))))
;; a text of no known kind whose first 1024 bytes have a terminal's codes is shown as one would
(def (or-console type name bytes)
  (if (string=? type "")
    (let (first (text-of (if (> (u8vector-length bytes) 1024) (subu8vector bytes 0 1024) bytes))) (if (and (string-index first #\x1b) (string=? (file-language name first) "")) "console" ""))
    type))
(def (show-readme! rq directory e target folder below)
  (let*-values (((bytes size lfs) (what-it-holds (field (hash-ref (rq-data rq) 'Repository) 'ID []) directory target)))
    (when lfs (put! rq 'CanEditReadmeFile #f))
    (put! rq 'ReadmeInList #t 'FileName (if (string=? below "") (entry-name e) (string-append below "/" (entry-name e))) 'ReadmeExist #t 'FileIsSymlink (equal? (entry-mode e) "120000") 'FileIsText (text? bytes) 'IsLFSFile (and lfs #t)
      'RawFileLink (if lfs (string-append (repo-link* rq) ".git/info/lfs/objects/" lfs "/" (url-base64 (string->utf8 (entry-name e)))) ""))
    (when (text? bytes) (if (< size 8388608) (show-text! rq (entry-name e) bytes folder) (put! rq 'IsFileTooLarge #t 'IsTextFile #t 'FileSize size)))))

;; what is wrong with a file, said above it: (lambda (path text repo-id) …) => words, or #f
(def file-warnings (make-parameter []))
;; (path text) => a sentence and a list of more, or #f
(def file-faults (make-parameter [(lambda (path s) (and (funding-path? path) (funding-faults s)))]))
;; one file: Markdown rendered, text line by line with its colours, pictures shown, the rest to download
;; => (values its bytes, how many there are, its name in LFS or #f); of a large one only how it begins
(def (what-it-holds repo-id directory e)
  (let* ((size (blob-length directory e)) (bytes (if (>= size shown-below) (blob-start directory e 8000) (or (blob directory e) (u8vector)))) (p (and (<= size 1024) (pointed-to repo-id bytes))))
    (if p (values (first-of-lfs (car p) (if (>= (cdr p) shown-below) 8000 (cdr p))) (cdr p) (car p)) (values bytes size #f))))
(def (file-page rq directory e names)
  (let*-values (((data) (rq-data rq)) ((repo-id) (field (hash-ref data 'Repository) 'ID [])) ((bytes size lfs) (what-it-holds repo-id directory e)) ((lock) (lock-on repo-id (joined names "/"))) ((locked?) (and lock (not (and (rq-user rq) (eqv? (hash-ref lock 'owner_id) (hash-ref (rq-user rq) 'id)))))))
  (let* ((played (sniff-played bytes)) (text? (and (not played) (text? bytes))) (picture (sniff-image bytes)) (svg? (and text? (equal? picture "image/svg+xml"))) (path (joined names "/")) (name (entry-name e)) (repo (hash-ref data 'Repository))
         (last (last-change directory (hash-ref data 'CommitID) path)) (raw (string-append (repo-link* rq) (if lfs "/media/" "/raw/") (hash-ref data 'BranchNameSubURL) "/" (path-escape-segments path)))
         (source? (and text? (equal? (query rq "display") "source"))) (type (if text? (or-console (shown-as name) name bytes) "")) (markup? (not (string=? type ""))) (large? (>= size 8388608)) (may-edit? (hash-ref data 'CanEditReadmeFile)) (branch? (hash-ref data 'IsViewBranch))
         (title (tr "repo.file.title" (string-append (field repo 'Name []) "/" path) (hash-ref data 'RefName))) (tip (lambda (yes no) (tr (cond ((and may-edit? locked?) "repo.editor.this_file_locked") (may-edit? yes) ((not branch?) "repo.editor.must_be_on_a_branch") (else no))))))
    (latest! rq directory last)
    (when lock (let (u (row "SELECT * FROM user WHERE id = ?" (hash-ref lock 'owner_id))) (put! rq 'LFSLock #t 'LFSLockOwner (if u (hash-ref u 'name) "Ghost") 'LFSLockOwnerHomeLink (if u (string-append "/" (path-escape (hash-ref u 'name))) "") 'LFSLockHint (tr "repo.editor.this_file_locked"))))
    (when (equal? (entry-mode e) "120000") (let (to (link-end directory (hash-ref data 'CommitID) (joined (take names (- (length names) 1)) "/") e)) (when to (put! rq 'SymlinkURL (string-append (repo-link* rq) "/src/" (hash-ref data 'BranchNameSubURL) "/" (path-escape-segments (car to)))))))
    (put! rq 'IsViewFile #t 'HideRepoInfo #t 'Title title 'OpenGraphTitle title 'OpenGraphURL (string-append (app-url) (hash-ref data 'Link)) 'OpenGraphNoDescription #t 'FileName name 'FileIsSymlink (equal? (entry-mode e) "120000") 'RawFileLink raw 'FileSize size 'IsLFSFile (and lfs #t)
      'IsTextFile (and text? (not svg?)) 'IsRepresentableAsText text? 'IsDisplayingSource source? 'IsDisplayingRendered (not source?) 'IsTextSource (and text? (or source? (not svg?))) 'IsImageFile svg? 'CanCopyContent text? 'IsExecutable (equal? (entry-mode e) "100755") 'EscapeStatus plain-status 'HasSourceRenderedToggle (or markup? svg?)
      'CanEditFile (and text? may-edit? (not lfs) (not locked?)) 'CanDeleteFile (and may-edit? (not locked?)) 'EditFileTooltip (if lfs (tr "repo.editor.cannot_edit_lfs_files") (if text? (tip "repo.editor.edit_this_file" "repo.editor.fork_before_edit") (tr "repo.editor.cannot_edit_non_text_files"))) 'DeleteFileTooltip (tip "repo.editor.delete_this_file" "repo.editor.must_have_write_access"))
    (when (and text? (not large?)) (let (l (filter-map (lambda (look) (look path (text-of bytes) repo-id)) (file-warnings))) (unless (null? l) (put! rq 'FileWarning (joined l "\n")))))
    (when (and text? (not large?))          ; the first of these that finds something
      (let (f (ormap (lambda (look) (look path (text-of bytes))) (file-faults))) (when f (put! rq 'FileError (car f)) (when (pair? (cdr f)) (put! rq 'FileErrorDetails (cdr f))))))
    (when (and (string=? path ".gitmodules") (> size 65536)) (put! rq 'FileWarning (tr "repo.view.gitmodules_too_large")))
    (cond
     ((not text?) (cond (played (put! rq (cond ((string-prefix? "video/" played) 'IsVideoFile) ((string-prefix? "audio/" played) 'IsAudioFile) ((string-prefix? "model/" played) 'Is3DModelFile) (else 'IsPDFFile)) #t 'IsGLBFile (string-prefix? "model/" played))) (picture (put! rq 'IsImageFile #t 'CanCopyContent #t)) (large? (put! rq 'IsFileTooLarge #t))))
     (large? (put! rq 'IsFileTooLarge #t))
     ((and markup? (not source?)) (put! rq 'ReadmeExist (readme-name? name)) (show-text! rq name bytes (joined (take names (- (length names) 1)) "/") type: type))
     (else
      (let* ((shown (remembered ['coloured (language) (sha256 bytes) name] (lambda () (let-values (((l lexer) (file-colours path #f (text-of bytes)))) (cons l lexer)))))
             (marked (or (car shown) (map (lambda (l) (let-values (((h f) (mark-odd l))) (cons h f))) (lines-of (text-of bytes))))) (all (append-all (map cdr marked))))
        (put! rq 'EscapeStatus (escape-status all) 'ReadmeExist (readme-name? name) 'NumLines (length marked) 'NumLinesSet #t 'HasNoTrailingEOL (and (> size 0) (not (= 10 (u8vector-ref bytes (- size 1))))) 'LexerName (cdr shown) 'LineEscapeStatus (map (lambda (m) (if (null? (cdr m)) plain-status (escape-status (cdr m)))) marked) 'FileContent (map (lambda (m) (html (car m))) marked)))))
    (page rq 200 "repo/home"))))
(def (readme-name? name) (and (rx-find "^(?i:readme(\\.|$))" name) #t))
(def (repo-link* rq) (hash-ref (rq-data rq) 'RepoLink))
(def (lines-of s) (let loop ((i 0) (start 0) (out [])) (cond ((= i (string-length s)) (reverse (if (< start i) (cons (substring s start i) out) out))) ((char=? (string-ref s i) #\newline) (loop (+ i 1) (+ i 1) (cons (substring s start (+ i 1)) out))) (else (loop (+ i 1) start out)))))

;;; git over HTTP: /<owner>/<repo>.git/info/refs?service=git-…, …/git-upload-pack, …/git-receive-pack

;; the wiki's folder, made when it is first needed. w: as-wiki
(def new-wikis (make-mutex 'new-wikis))
(def (init-wiki! w)
  (with-lock new-wikis
    (lambda ()
      (let (path (repo-path w))
        (unless (file-exists? path)
          (create-directory path)
          (unless (and (git-text path "init" "--quiet" "--bare" "--template=" (string-append "--object-format=" (hash-ref w 'object_format_name))) (git-text path "symbolic-ref" "HEAD" (string-append "refs/heads/" (wiki-branch w)))) (error "git could not make a wiki")))))))
(def (wiki-name name) (and (string-suffix? ".wiki" name) (substring name 0 (- (string-length name) 5)))) ; "name.wiki" => "name"
;; set by repositories.ss, which comes later: who may make a repository by pushing to it, and what git hears of one that isn't there yet
(def push-maker (lambda _ #f)) (def nothing-yet void) (def (set-push-maker! maker told) (set! push-maker maker) (set! nothing-yet told))
(def (git-request rq owner-name repo-name action)
  (let* ((service (cond ((equal? action "info/refs") (query rq "service")) (else action))) (push? (equal? service "git-receive-pack"))
         (asked (without-git repo-name)) (wiki (wiki-name asked)) (name (or wiki asked)) (unit (if wiki 5 1)) (owner (user-by-name owner-name)) (row (and owner (repo-by-name owner name))) (repo (and row (if wiki (as-wiki row) row))) (caller (git-caller rq)) (doer (and caller (call-user caller))) (mode (cond ((not repo) 0) (caller (mode-by caller owner repo)) (else (access-mode #f owner repo)))))
    (cond
     ((not (member service '("git-upload-pack" "git-receive-pack"))) (plain 403 "Only git's smart protocol is served.\n"))
     ((and (not doer) (or push? (not (at-least? mode 1)) (header rq "Authorization") (setting-on? "service.REQUIRE_SIGNIN_VIEW" #f))) ; a wrong password is told, also where a visitor may read
      (make-answer 401 '(("WWW-Authenticate" . "Basic realm=\"Gitea\"") ("Content-Type" . "text/plain;charset=utf-8")) (string->utf8 "Unauthorized\n")))
     ((and caller (not (git-allowed? caller push?))) (plain 403 (string-append "This token needs the scope " (if push? "write" "read") ":repository.\n")))
     ((and (not repo) (equal? action "info/refs") (equal? (rq-method rq) "GET") (seen-elsewhere owner-name name (lambda (owner repo) (if caller (mode-by caller owner repo) (access-mode #f owner repo)))))
      => (lambda (to) (moved (string-append (repo-link to) (if wiki ".wiki" "") ".git/info/refs") (string-append "service=" service))))
     ((and push? owner caller (not row) (not wiki) (or (equal? action "info/refs") (equal? (header rq "Content-Type") (string-append "application/x-" service "-request"))) (pushes-checked?) (push-maker doer owner name (eq? (call-only caller) 'all)))
      => (lambda (make!) (cond ((equal? action "info/refs") (if (equal? (rq-method rq) "GET") (nothing-yet (lambda (folder) (advertised rq folder service))) (plain 405 "Method not allowed")))
                               ((and (equal? (rq-method rq) "POST") (make!)) (git-request rq owner-name repo-name action)) (else (plain 404 "Repository not found")))))
     ((or (not repo) (not (can? mode repo unit (if (and push? (not (begins? caller owner repo wiki))) 2 1))) (and wiki (not push?) (not (file-exists? (repo-path repo))))) (plain 404 "Repository not found"))
     ((being-made? repo) (plain 503 "Repository is being created, you could retry after it finished\n"))
     ((and push? (on? (hash-ref repo 'is_archived))) (plain 403 "This repo is archived. You can view files and clone it, but cannot push or open issues/pull-requests."))
     ((and push? (on? (hash-ref repo 'is_mirror))) (plain 403 "mirror repository is read-only"))
     ((and push? (not (pushes-checked?))) (plain 503 "This server can't check pushes: its hook can't be run.\n"))
     ((equal? action "info/refs") (if (equal? (rq-method rq) "GET") (begin (when (and wiki push?) (init-wiki! repo)) (advertise rq repo service)) (plain 405 "Method not allowed")))
     ((not (and (equal? (rq-method rq) "POST") (equal? (header rq "Content-Type") (string-append "application/x-" service "-request")))) (plain 401 ""))
     (else (make-answer 200 [] (lambda (req res) (serve rq req res repo doer service push?)))))))
;; who only reads the code may begin to push as well: a pull request for refs/for/…, or a branch they are let into. What moves is asked by the hook,
;; so a token that can't write there must not get that far
(def (begins? caller owner repo wiki) (and (not wiki) (>= (reach (call-only caller) owner repo) 2) (not (hash-get (call-user caller) 'task_reads_only))))
(def (without-git s) (if (string-suffix? ".git" s) (substring s 0 (- (string-length s) 4)) s))
(def (protocol rq) (let (p (header rq "Git-Protocol")) (if (and p (rx-find "^[0-9a-zA-Z]+=[0-9a-zA-Z]+(:[0-9a-zA-Z]+=[0-9a-zA-Z]+)*$" p)) [(string-append "GIT_PROTOCOL=" p)] [])))
(def no-cache '(("Expires" . "Fri, 01 Jan 1980 00:00:00 GMT") ("Pragma" . "no-cache") ("Cache-Control" . "no-cache, max-age=0, must-revalidate")))

(def (advertise rq repo service) (advertised rq (repo-path repo) service))
(def (advertised rq folder service)
  (let* ((out (u8vector)) (first (string-append "# service=" service "\n")))
    (let-values (((code errors) (run-git folder (append (if (equal? service "git-receive-pack") (push-arguments-for folder) []) [(substring service 4 (string-length service)) "--stateless-rpc" "--advertise-refs" "."]) #f (lambda (r) (set! out (all-of r))) env: (protocol rq))))
      (if (eqv? code 0)
        (make-answer 200 (cons (cons "Content-Type" (string-append "application/x-" service "-advertisement")) no-cache)
                     (u8vector-append (string->utf8 (string-append (pad (number->string (+ 4 (string-length first)) 16) 4 #f #t) first "0000")) out))
        (begin (log-line "git " service ": " errors) (plain 500 "git failed\n"))))))

(def follower (make-parameter void))       ; (doer repo the-refs-before): pushes.ss
(def inviter (make-parameter (lambda _ ""))) ; (repo the-refs-before): what who pushed is told afterwards, ssh.ss
;; a text in git's side band for messages, which it shows after "remote: "; at most 65,520 bytes in each packet
(def (said-aside words)
  (let (b (string->utf8 words))
    (let loop ((at 0) (out []))
      (if (= at (u8vector-length b)) (u8vector-concatenate (reverse out))
        (let (end (min (u8vector-length b) (+ at 65515)))
          (loop end (cons (u8vector-append (string->utf8 (pad (number->string (+ 5 (- end at)) 16) 4 #f #t)) (u8vector 2) (subu8vector b at end)) out)))))))
;; keeps back the last four bytes of git's answer to a push: "0000" ends it, and what is said aside comes before that
(def (hold-end tell)
  (let ((held (u8vector)) (aside? #f) (first? #t))
    (values
     (lambda (b n)
       (let (all (u8vector-append held (subu8vector b 0 n)))
         (when (and first? (>= (u8vector-length all) 5)) (set! first? #f) (set! aside? (and (memv (u8vector-ref all 4) '(1 2)) #t))) ; git and the client agreed on side bands
         (let (end (max 0 (- (u8vector-length all) 4)))
           (set! held (subu8vector all end (u8vector-length all)))
           (when (> end 0) (tell all end)))))
     (lambda (words)
       (when (and aside? (not (string=? words "")) (equal? held (string->utf8 "0000"))) (let (b (said-aside words)) (tell b (u8vector-length b))))
       (when (> (u8vector-length held) 0) (tell held (u8vector-length held)))))))
(def (serve rq (req : Request) (res : ResponseHandler) repo doer service push? (name (and push? (push-begins! doer repo #f))))
  (using (writer (res.begin! (status-code->status 200) (cons (cons "Content-Type" (string-append "application/x-" service "-result")) no-cache)) : BufferedWriter)
    ;; the branches moved, whether who pushed is still there to hear of it or not
    (def (follow!) (when push? (let ((p (push-ended! name)) (repo (and (not (wiki? repo)) (repo-by-id (hash-ref repo 'id))))) (if (and repo (push-moved? p repo)) (begin (after-push repo doer) ((follower) doer repo (push-before p)) (cons repo (push-before p))) #f)))) ; it may have been renamed meanwhile
    (def gone? #f)
    (def (tell b n) (unless gone? (with-catch (lambda (_) (set! gone? #t)) (lambda () (writer.write b 0 n) (writer.flush)))))
    (defvalues (pass end!) (hold-end tell))
    (let-values (((code errors)
                 (with-catch (lambda (e) (follow!) (raise e)) (lambda ()
                  (run-git (repo-path repo) (append (if push? (push-arguments-for (repo-path repo)) []) [(substring service 4 (string-length service)) "--stateless-rpc" "."])
                           (lambda ((stdin : Writer))
                             (if (equal? (header rq "Content-Encoding") "gzip")
                               (using (body (open-inflate-reader req.body) : Reader) (drain body (lambda (b n) (stdin.write b 0 n))))
                               (drain req.body (lambda (b n) (stdin.write b 0 n)))))
                           (lambda (out) (drain out (if push? pass (lambda (b n) (writer.write b 0 n) (writer.flush)))))
                           env: (append (if push? (push-environment name) []) (protocol rq)))))))
      (unless (eqv? code 0) (log-line "git " service " in " (repo-path repo) ": " errors))
      (let (moved (follow!))
        (when push?
          (end! (if (and moved (not gone?)) (with-catch (lambda (e) (log-line "error: after a push: " (call-with-output-string (cut display-exception e <>))) "") (lambda () ((inviter) (car moved) (cdr moved)))) ""))))
      (writer.close))))

(def (unread id) (make-commit id "" [] "" "" 0 "+0000" "" "" 0 "+0000" "")) ; one that can't be read keeps nobody from pushing
;; what Forgejo's hook records of the branches: which there are, and where they point
(def (after-push repo doer)
  (let* ((id (hash-ref repo 'id)) (directory (repo-path repo)) (now (current-seconds)) (refs (all-refs directory)) (names (ref-names refs "refs/heads/"))
         ;; the first branch of an empty repository becomes its home
         (home (and (pair? names) (on? (value "SELECT is_empty FROM repository WHERE id = ?" id)) (cond ((member "master" names) "master") ((member "main" names) "main") (else (car names))))))
    (when home (git-text directory "symbolic-ref" "HEAD" (string-append "refs/heads/" home)))
    (let (commits (map (lambda (n) (let (c (ref-commit refs (string-append "refs/heads/" n))) (list n c (or (with-catch false (lambda () (read-commit directory c))) (unread c))))) names))
      (in-transaction
       (lambda ()
         (for-each
          (lambda (b)
            (with ([name cid c] b)
              (let (old (row "SELECT id, commit_id, is_deleted FROM branch WHERE repo_id = ? AND name = ?" id name))
                (cond
                 ((not old) (run! "INSERT INTO branch (repo_id, name, commit_id, commit_message, pusher_id, is_deleted, deleted_by_id, deleted_unix, commit_time, created_unix, updated_unix) VALUES (?, ?, ?, ?, ?, FALSE, 0, 0, ?, ?, ?)" id name cid (first-line (commit-message c)) (hash-ref doer 'id) (commit-committer-time c) now now))
                 ((or (on? (hash-ref old 'is_deleted)) (not (equal? (hash-ref old 'commit_id) cid)))
                  (run! "UPDATE branch SET commit_id = ?, commit_message = ?, pusher_id = ?, is_deleted = 0, commit_time = ?, updated_unix = ? WHERE id = ?" cid (first-line (commit-message c)) (hash-ref doer 'id) (commit-committer-time c) now (hash-ref old 'id)))))))
          commits)
         (for-each (lambda (r) (unless (member (hash-ref r 'name) names) (run! "UPDATE branch SET is_deleted = 1, deleted_by_id = ?, deleted_unix = ?, updated_unix = ? WHERE id = ?" (hash-ref doer 'id) now now (hash-ref r 'id))))
                   (rows "SELECT id, name FROM branch WHERE repo_id = ? AND is_deleted = 0" id))
         (when home (run! "UPDATE repository SET default_branch = ? WHERE id = ?" home id))
         (run! "UPDATE repository SET is_empty = ?, updated_unix = ? WHERE id = ?" (if (null? names) 1 0) now id))))))
