;;; editor-pages.ss: a repository's code changed from the pages: writing, uploading and deleting files, patches, taking over or taking
;;; back a commit (routers/web/repo/editor.go, patch.go, cherry_pick.go). The commits are code-write.ss's; who may is asked here, and
;;; rules of a branch there. Stricter than Forgejo: an upload can be taken in or dropped by its uploader only, into the same repository.
(import "../text/lists" :std/io :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "git" "model" "protection" "web" "page" "repo" "markup" (only-in "renderers" previewable) "diff" "multipart" "issues" "issue-view" "issue-write"
        (only-in "files" new-uuid uploads-in allowed-bytes? megabytes limit-in-bytes shown-limit) (only-in "storage" aside-in forget-aside!) (only-in "commits" set-view!) (only-in "pulls" user-email merge-base) (only-in "merges" with-details git-fed) "code-write" "will-sign" (only-in "own-key" own-key own-id) "editorconfig"
        (only-in "issue-forms" define-form! define-raw-form! json-answer html-answer fragment sign-in-first whole yes? longer?) (only-in "settings-pages" wrong!))
(export #t)

;;; What every one of these pages has

(def (editable? u repo mode branch)         ; branch: which one, or #f: any at all
  (and (or (can? mode repo 1 2) (delegated? u repo branch)) (not (on? (hash-ref repo 'is_mirror))) (not (on? (hash-ref repo 'is_archived)))))
;; the branch the address begins with, and the path after it. use: (lambda (branch commit names) …); commit #f: there is nothing in the repository yet
(def (on-branch rq repo o mode directory rest use)
  (cond
   ((andmap (cut string=? <> "") rest) (not-found rq))  ; no branch named
   ((not (rq-user rq)) (sign-in-first rq)) ((not (editable? (rq-user rq) repo mode #f)) (not-found rq))
   (else
    (let* ((refs (all-refs directory)) (default (field o 'DefaultBranch [])) (home (ref-commit refs (string-append "refs/heads/" default))) (rest (filter (lambda (n) (not (string=? n ""))) rest)))
      (let-values (((type name id names) (resolve directory refs 'branch rest)))
        (cond ((and type (not (editable? (rq-user rq) repo mode name))) (not-found rq))
              (type (assign-ref! rq repo o mode directory refs 'branch name id names) (put! rq 'TreePath (joined names "/") 'CommitID id) (use name id names))
              ((and (not home) (on? (hash-ref repo 'is_empty)))
               (put! rq 'BranchName default 'BranchNameSubURL "" 'TreePath "" 'CommitID "" 'IsViewBranch #t 'BranchLink (string-append (repo-link repo) "/src/branch/" (path-escape-segments default))) (use default #f []))
              (else (not-found rq))))))))
(def (commit-rights u repo branch)          ; => (values may they commit to it, what the page says of that)
  (let* ((rule (rule-for (id-of repo) branch)) (push? (may-push? u repo rule branch)) (signed? (and rule (on? (hash-ref rule 'require_signed_commits)))) (will? (signs-change? u (repo-path repo) (branch-commit (repo-path repo) branch))) (ok? (and push? (or (not signed?) (eq? will? #t)) #t)))
    (values ok?
            (new-object 'CanCommitToBranchResults 'CanCommitToBranch ok? 'EditorEnabled #t 'UserCanPush (and push? #t) 'RequireSigned (and signed? #t) 'WillSign (eq? will? #t) 'SigningKey (if (eq? will? #t) (own-id (own-key)) "") 'WontSignReason (if (eq? will? #t) "" (symbol->string will?))))))
(def (free-branch-name directory u)
  (let loop ((i 1)) (let (name (string-append (hash-ref u 'lower_name) "-patch-" (number->string i))) (cond ((> i 1000) "") ((branch-commit directory name) (loop (+ i 1))) (else name)))))
(def (placeholder-address u) (string-append (hash-ref u 'lower_name) "@" (setting "service.NO_REPLY_ADDRESS" (string-append "noreply." (setting "server.DOMAIN" "localhost")))))
(def (addresses-of u)
  (let ((l (map (lambda (r) (new-object 'ActivatedEmailAddress 'ID (hash-ref r 'id) 'Email (hash-ref r 'email))) (rows "SELECT id, email FROM email_address WHERE uid = ? AND is_activated = 1 ORDER BY id" (id-of u)))) (none (new-object 'ActivatedEmailAddress 'ID -1 'Email (placeholder-address u))))
    (if (on? (hash-ref u 'keep_email_private)) (cons none l) (append l [none]))))
(def (pulls-somewhere repo)                 ; where a pull request from it could go: the repository itself, or what it is a fork of; or #f
  (if (memv 3 (repo-units repo)) repo
    (let (base (and (on? (hash-ref repo 'is_fork)) (repo-by-id (hash-ref repo 'fork_id)))) (and base (memv 3 (repo-units base)) base))))
(def (editing! rq u repo directory branch id)
  (let-values (((may? said) (commit-rights u repo branch)))
    (put! rq 'CanCommitToBranch said 'CanCreatePullRequest (and (pulls-somewhere repo) #t) 'CommitMails (addresses-of u) 'DefaultCommitMail (user-email u) 'commit_summary "" 'commit_message "" 'commit_choice (if may? "direct" "commit-to-new-branch")
      'new_branch_name (free-branch-name directory u) 'last_commit (or id "") 'LineWrapExtensions (setting "repository.editor.LINE_WRAP_EXTENSIONS" ".txt,.md,.markdown,.mdown,.mkd,.livemd,") 'PreviewableExtensions (previewable))
    may?))
(def (paths! rq names) (put! rq 'TreeNames names 'TreePaths (let loop ((l names) (before "")) (if (null? l) [] (let (p (string-append before (car l))) (cons p (loop (cdr l) (string-append p "/"))))))))

;; what an .editorconfig on the default branch says
(def (settings-json repo path)
  (let (sections (sections-of repo))
    (if (not sections) "null" (go-json (list->vector (append-all (map (lambda (p) (if (string=? (car p) "tab_width") [] [(car p) (cdr p)])) (editorconfig-for sections path))))))))

;;; What is sent with every one of the forms: how to commit, and where

;; use: (lambda (message new-branch identity signoff?) …) => (values a commit, what else), or (values #f [why words]); then: (lambda (branch commit more) an answer)
(def (commit-asked rq u repo directory branch id form default-message again use then)
  (let* ((of (lambda (name) (form-value form name))) (choice (of "commit_choice")) (new? (string=? choice "commit-to-new-branch")) (name (string-trim (of "new_branch_name"))) (to (if new? name branch)) (may? (editing! rq u repo directory branch id)) (mail (whole (of "commit_mail_id")))
         (address (cond ((eqv? mail -1) (placeholder-address u)) ((eqv? mail 0) #f) (else (value "SELECT email FROM email_address WHERE id = ? AND uid = ? AND is_activated = 1" mail (id-of u))))) (summary (string-trim (of "commit_summary"))) (more (string-trim (text-subst (of "commit_message") "\r" ""))))
    (def (refused words . marks) (apply wrong! rq words marks) (again))
    (put! rq 'PageHasPosted #t 'commit_summary (of "commit_summary") 'commit_message (of "commit_message") 'commit_choice choice 'new_branch_name (of "new_branch_name"))
    (cond
     ((not (member choice '("direct" "commit-to-new-branch"))) (refused (string-append (tr-text "form.CommitChoice") (tr-text "form.require_error"))))
     ((longer? (of "commit_summary") 100) (refused (string-append (tr-text "form.CommitSummary") (tr-text "form.max_size_error" "100"))))
     ((and new? (or (string=? name "") (longer? name 100))) (refused (string-append (tr-text "form.NewBranchName") (if (string=? name "") (tr-text "form.require_error") (tr-text "form.max_size_error" "100"))) 'Err_NewBranchName))
     ((and new? (not (good-ref? directory "heads" name))) (refused (string-append (tr-text "form.NewBranchName") (tr-text "form.git_ref_name_error" "a git reference name")) 'Err_NewBranchName))
     ((and (string=? to branch) (not may?)) (put! rq 'commit_choice "commit-to-new-branch") (refused (tr "repo.editor.cannot_commit_to_protected_branch" to) 'Err_NewBranchName))
     ((not address) (refused (tr "repo.editor.invalid_commit_mail") 'Err_CommitMailID))
     (else
      (let (message (string-append (if (string=? summary "") default-message summary) (if (string=? more "") "" (string-append "\n\n" more))))
        (let-values (((made what) (use message to (named-identity u (cons (hash-ref u 'name) address)) (yes? (of "signoff")))))
          (if made (then (if new? to #f) made what) (why-not rq repo branch id to form what refused))))))))
(def (why-not rq repo branch id to form what refused)
  (let ((path (form-value form "tree_path")) (words (cadr what)))
    (case (car what)
      ((gone) (refused (tr "repo.editor.branch_does_not_exist" branch))) ((branch-there) (refused (tr "repo.editor.branch_already_exists" to) 'Err_NewBranchName))
      ((missing) (refused (tr (if (hash-get (rq-data rq) 'PageIsDelete) "repo.editor.file_deleting_no_longer_exists" "repo.editor.file_editing_no_longer_exists") (or (hash-get (rq-data rq) 'TreePath) ""))))
      ((there) (refused (tr "repo.editor.file_already_exists" path) 'Err_TreePath)) ((sha) (refused (tr "repo.editor.commit_id_not_matching"))) ((moved) (refused (tr "repo.editor.push_out_of_date")))
      ((path) (let (m (rx-find "^a (symbolic link|directory|file) exists .*\\[path: (.*)\\]$" words))
                (refused (if m (tr (cdr (assoc (cadr m) '(("symbolic link" . "repo.editor.file_is_a_symlink") ("directory" . "repo.editor.filename_is_a_directory") ("file" . "repo.editor.directory_is_a_file")))) (caddr m)) (tr "repo.editor.filename_is_invalid" path)) 'Err_TreePath)))
      ((locked) (let (m (rx-find "^.*?locked by: (.*?), path: (.*)\\]$" words)) (refused (tr "repo.editor.upload_file_is_locked" (caddr m) (cadr m)))))
      ((protected) (refused (html (with-details rq (tr "repo.editor.push_rejected") (tr "repo.editor.push_rejected_summary") words))))
      ((patch) (refused (tr "repo.editor.fail_to_apply_patch" words))) (else (refused (string-append (text words)))))))
;; after a commit to a new branch: on to a pull request from it
(def (after-commit rq repo branch new-branch path)
  (let (to (and new-branch (pulls-somewhere repo)))
    (redirect
     (cond ((not to) (string-append (repo-link repo) "/src/branch/" (path-escape-segments (or new-branch branch)) "/" (path-escape-segments path)))
           ((eq? to repo) (string-append (repo-link repo) "/compare/" (path-escape-segments branch) "..." (path-escape-segments new-branch)))
           (else (string-append (repo-link to) "/compare/" (path-escape-segments (hash-ref to 'default_branch)) "..." (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)) ":" (path-escape-segments new-branch)))))))

;;; A file: a new one, or one that is there

(def (clean-names names) (let (clean (clean-file-name (joined names "/"))) (if clean (string-split clean #\/) [])))
(def (editor new?)
  (lambda (rq repo o mode directory refs home rest)
    (on-branch rq repo o mode directory rest
      (lambda (branch id names)
        (let* ((clean (clean-names names)) (asked (query rq "filename")) (cut (string-rindex asked #\/)) (folder (if cut (filter (lambda (n) (not (member n '("" "." "..")))) (string-split (substring asked 0 cut) #\/)) [])) (file (if cut (substring asked (+ cut 1) (string-length asked)) asked))
               (e (and (not new?) id (pair? names) (entry-at directory id names))) (bytes (and e (equal? (entry-type e) "blob") (< (or (entry-size e) 0) 8388608) (blob directory e))))
          (cond
           ((not (equal? clean names)) (redirect (string-append (repo-link repo) (if new? "/_new/" "/_edit/") (path-escape-segments branch) "/" (path-escape-segments (joined clean "/")))))
           ((and (not new?) (not e)) (no-such-path rq repo 'branch branch (joined names "/"))) ((and (not new?) (or (not bytes) (not (text? bytes)))) (not-found rq))
           (else
            (editing! rq (rq-user rq) repo directory branch id) (paths! rq (append names folder (if new? [file] [])))
            (put! rq 'PageIsEdit #t 'IsNewFile new? 'EditorconfigJson (settings-json repo (joined names "/")) 'TreePath (joined names "/"))
            (unless new? (put! rq 'FileSize (u8vector-length bytes) 'FileName (entry-name e) 'FileContent (text-of bytes)))
            (page rq 200 "repo/editor/edit"))))))))
(define-repo-page! "_edit" (editor #f))
(define-repo-page! "_new" (editor #t))
(def (editor-form new?)
  (lambda (rq u repo o mode directory rest form)
    (on-branch rq repo o mode directory rest
      (lambda (branch id names)
        (let* ((path (form-value form "tree_path")) (content (text-subst (form-value form "content") "\r" "")) (again (lambda () (page rq 200 "repo/editor/edit"))) (from (joined names "/")) (last (form-value form "last_commit")) (old (and (not new?) (object-id? last) (pair? names) (commit-id directory last) (entry-at directory last names))))
          (put! rq 'PageIsEdit #t 'IsNewFile new? 'TreePath path 'FileContent (form-value form "content") 'EditorconfigJson (settings-json repo path)) (paths! rq (if (string=? path "") [""] (string-split path #\/)))
          (cond
           ((or (string=? (string-trim path) "") (longer? path 500)) (editing! rq u repo directory branch id) (wrong! rq (string-append (tr-text "form.TreePath") (if (longer? path 500) (tr-text "form.max_size_error" "500") (tr-text "form.require_error"))) 'Err_TreePath) (again))
           (else
            (commit-asked rq u repo directory branch id form (tr-text (if new? "repo.editor.add" "repo.editor.update") path) again
              (lambda (message to who signoff?)
                (write-files! u repo [(make-file-change (if new? "create" "update") path (if new? #f from) (and (not new?) (if old (entry-id old) (make-string 40 #\0))) (string->utf8 content))] branch to message who who (seconds-now) (seconds-now) signoff? #f))
              (lambda (new-branch made files) (after-commit rq repo branch new-branch (car files)))))))))))
(def (seconds-now) (string-append (number->string (now)) " +0000"))
(define-form! "_edit" (editor-form #f))
(define-form! "_new" (editor-form #t))

;; what would change: the same file as it is and as it is written there, as git tells them apart
(define-form! "_preview"
  (lambda (rq u repo o mode directory rest form)
    (on-branch rq repo o mode directory rest
      (lambda (branch id names)
        (let (e (and id (pair? names) (entry-at directory id names)))
          (cond
           ((not e) (not-found rq)) ((not (equal? (entry-type e) "blob")) (plain 422 "This is not a file.\n"))
           (else
            (let* ((root (commit-tree (read-commit directory id))) (path (joined names "/")) (new (string-trim (or (git-fed directory ["hash-object" "-w" "--stdin"] (string->utf8 (text-subst (form-value form "content") "\r" "")) []) "")))
                   (tree (with-index directory (lambda (git) (and (git ["read-tree" root] "") (git ["update-index" "-z" "--index-info"] (string-append (entry-mode e) " " new "\t" path "\x0;")) (string-trim (or (git ["write-tree"] "") ""))))))
                   (files (if tree (read-diff directory [root tree "--"] (most-lines) repo-id: (hash-ref repo 'id)) [])))
              (if (null? files) (plain 200 (tr-text "repo.editor.no_changes_to_show"))
                (let* ((lines (lambda (blob) (delay (blob-lines directory (make-entry "100644" "blob" blob 0 (entry-name e)))))) (f (file-object (car files) #f #f (lines (entry-id e)) (lines new) (make-budget 2) #f)))
                  (put! rq 'File f) (html-answer (fragment rq "repo/editor/diff_preview" (rq-data rq)))))))))))))

;;; Deleting one

(define-repo-page! "_delete"
  (lambda (rq repo o mode directory refs home rest)
    (on-branch rq repo o mode directory rest
      (lambda (branch id names)
        (let (clean (clean-names names))
          (if (not (equal? clean names)) (redirect (string-append (repo-link repo) "/_delete/" (path-escape-segments branch) "/" (path-escape-segments (joined clean "/"))))
            (begin (editing! rq (rq-user rq) repo directory branch id) (put! rq 'PageIsDelete #t) (page rq 200 "repo/editor/delete"))))))))
(define-form! "_delete"
  (lambda (rq u repo o mode directory rest form)
    (on-branch rq repo o mode directory rest
      (lambda (branch id names)
        (let* ((path (joined names "/")) (last (form-value form "last_commit")) (old (and (object-id? last) (pair? names) (commit-id directory last) (entry-at directory last names))))
          (put! rq 'PageIsDelete #t)
          (commit-asked rq u repo directory branch id form (tr-text "repo.editor.delete" path) (lambda () (page rq 200 "repo/editor/delete"))
            (lambda (message to who signoff?) (write-files! u repo [(make-file-change "delete" path #f (if old (entry-id old) (make-string 40 #\0)) #f)] branch to message who who (seconds-now) (seconds-now) signoff? #f))
            (lambda (new-branch made files)
              (flash! rq "success" (tr "repo.editor.file_delete_success" path))
              (after-commit rq repo branch new-branch ; to the nearest folder that is still there
                (let loop ((l (reverse (cdr (reverse names))))) (cond ((null? l) "") ((entry-at directory made l) (joined l "/")) (else (loop (reverse (cdr (reverse l)))))))))))))))

;;; Uploads: each file is kept as an object of the repository's until the form names it; whose it is is kept in memory only, so after a
;;; restart it has to be sent again. git itself throws away what nothing came of.

(def uploads (make-hash-table-string))      ; uuid => [user's id, repository's id, name, blob, when]
(def uploads-lock (make-mutex 'uploads))
(def (upload-setting name default) (or (string->number (setting (string-append "repository.upload." name) default)) (string->number default)))
(def (uploads-on?) (setting-on? "repository.upload.ENABLED" #t))
(def (upload-page! rq repo)
  (let (link (repo-link repo))
    (put! rq 'PageIsUpload #t 'UploadUrl (string-append link "/upload-file") 'UploadRemoveUrl (string-append link "/upload-remove") 'UploadLinkUrl (string-append link "/upload-file") 'UploadAccepts (text-subst (setting "repository.upload.ALLOWED_TYPES" "") "|" ",")
      'UploadMaxFiles (upload-setting "MAX_FILES" "5") 'UploadMaxSize (shown-limit (megabytes "repository.upload.FILE_MAX_SIZE" 50)))))
(define-repo-page! "_upload"
  (lambda (rq repo o mode directory refs home rest)
    (if (not (uploads-on?)) (not-found rq)
      (on-branch rq repo o mode directory rest
        (lambda (branch id names)
          (let (clean (clean-names names))
            (if (not (equal? clean names)) (redirect (string-append (repo-link repo) "/_upload/" (path-escape-segments branch) "/" (path-escape-segments (joined clean "/"))))
              (begin (upload-page! rq repo) (editing! rq (rq-user rq) repo directory branch id) (paths! rq (if (null? names) [""] names)) (page rq 200 "repo/editor/upload")))))))))
;; it goes to the disk as it comes, never into memory: FILE_MAX_SIZE = 0 is no limit
(define-raw-form! "upload-file"
  (lambda (rq u repo mode)
    (let ((boundary (multipart-boundary (or (header rq "Content-Type") ""))) (most (limit-in-bytes (megabytes "repository.upload.FILE_MAX_SIZE" 50))) (name #f) (size 0) (start []) (begun 0))
      (cond
       ((not (and (uploads-on?) (editable? u repo mode #f))) (not-found rq)) ((not boundary) (plain 400 "This has to be a form with a file.\n"))
       (else
        (let (path (aside-in "attachments"))
          (unwind-protect
            (if (not (using (writer (open-file-writer path) : Writer)
                       (unwind-protect
                         (let/cc stop
                           (with-catch (lambda (e) (raise (if (broken-form? e) (plain 400 (string-append "This form can't be read: " (broken-form-why e) "\n")) e)))
                             (lambda ()
                               (using (req (rq-raw rq) : Request)
                                 (multipart-for-each req.body boundary
                                   (lambda (p) (and (not name) (string=? (part-name p) "file") (part-file-name p)
                                                    (begin (set! name (part-file-name p))
                                                           (lambda (b from end)
                                                             (set! size (+ size (- end from))) (when (> size most) (stop #f))
                                                             (when (< begun 1024) (let (n (min (- 1024 begun) (- end from))) (set! start (cons (subu8vector b from (+ from n)) start)) (set! begun (+ begun n))))
                                                             (writer.write b from end))))) most: 20)))) #t)
                         (writer.close))))
              (plain 413 "This file is too large.\n")
              (let (clean (and name (no-nul? name) (clean-file-name name)))
                (cond
                 ((not clean) (plain 400 "Upload file name is invalid\n")) ((not (allowed-bytes? (setting "repository.upload.ALLOWED_TYPES" "") clean (u8vector-concatenate (reverse start)))) (plain 400 "This file extension or type is not allowed to be uploaded.\n"))
                 (else
                  (let ((blob (string-trim (or (git-text (repo-path repo) "hash-object" "-w" "--no-filters" "--" path) (error "git could not keep a file")))) (uuid (new-uuid)) (at (now)))
                    (with-lock uploads-lock
                      (lambda ()
                        (when (> (hash-length uploads) 2000) (for-each (lambda (p) (when (< (list-ref (cdr p) 4) (- at 86400)) (hash-remove! uploads (car p)))) (hash->list uploads)))
                        (when (> (hash-length uploads) 20000) (raise (plain 429 "There are too many uploads waiting.\n")))
                        (hash-put! uploads uuid [(id-of u) (id-of repo) clean blob at])))
                    (json-answer 200 (go-map 'uuid uuid)))))))
            (forget-aside! path))))))))
(def (upload-of u repo uuid) (with-lock uploads-lock (lambda () (let (p (hash-get uploads uuid)) (and p (eqv? (car p) (id-of u)) (eqv? (cadr p) (id-of repo)) p)))))
(define-form! "upload-remove"
  (lambda (rq u repo o mode directory rest form)
    (let (uuid (form-value form "file"))
      (if (or (pair? rest) (not (uploads-on?)) (not (editable? u repo mode #f))) (not-found rq)
        (begin (when (upload-of u repo uuid) (with-lock uploads-lock (lambda () (hash-remove! uploads uuid)))) (make-answer 204 [] (u8vector)))))))
(define-form! "_upload"
  (lambda (rq u repo o mode directory rest form)
    (if (not (uploads-on?)) (not-found rq)
      (on-branch rq repo o mode directory rest
        (lambda (branch id names)
          (let* ((asked (form-value form "tree_path")) (folder (or (clean-file-name asked) "")) (again (lambda () (page rq 200 "repo/editor/upload"))) (named (uploads-in form "files")) (kept (map (cut upload-of u repo <>) named)) (paths (filter-map (lambda (p) (and (equal? (car p) "full_paths") (or (cdr p) ""))) form)))
            (upload-page! rq repo) (put! rq 'TreePath folder) (paths! rq (if (string=? folder "") [""] (string-split folder #\/)))
            (cond
             ((or (longer? asked 500) (> (length named) (upload-setting "MAX_FILES" "5"))) (editing! rq u repo directory branch id) (wrong! rq (tr "repo.editor.filename_is_invalid" asked) 'Err_TreePath) (again))
             ((or (memq #f kept) (not (= (length kept) (length paths)))) (editing! rq u repo directory branch id) (wrong! rq (tr "repo.editor.unable_to_upload_files" folder "these files have to be uploaded again")) (again))
             ((null? kept) (after-commit rq repo branch #f folder))
             (else
              (commit-asked rq u repo directory branch id form (tr-text "repo.editor.upload_files_to_dir" (if (string=? folder "") "/" folder)) again
                (lambda (message to who signoff?)
                  (let* ((changes (map (lambda (k path)
                                         (let* ((path (string-append (if (string=? folder "") "" (string-append folder "/")) (or (clean-file-name path) (caddr k)))) (e (and id (entry-at directory id (string-split path #\/)))) (e (and e (equal? (entry-type e) "blob") e)))
                                           (make-file-change (if e "update" "create") path #f (and e (entry-id e)) ['blob (cadddr k)]))) kept paths)))
                    (write-files! u repo changes branch to message who who (seconds-now) (seconds-now) signoff? #f)))
                (lambda (new-branch made files) (with-lock uploads-lock (lambda () (for-each (cut hash-remove! uploads <>) named))) (after-commit rq repo branch new-branch folder)))))))))))

;;; A patch

(define-repo-page! "_diffpatch"
  (lambda (rq repo o mode directory refs home rest)
    (on-branch rq repo o mode directory rest
      (lambda (branch id names) (if (not id) (not-found rq) (begin (editing! rq (rq-user rq) repo directory branch id) (put! rq 'PageIsPatch #t) (page rq 200 "repo/editor/patch")))))))
(def (moved-on rq repo id form)             ; somebody committed since the page was shown
  (let (last (form-value form "last_commit")) (and (not (string=? last "")) (not (equal? last id)) (tr "repo.editor.file_changed_while_editing" (string-append (repo-link repo) "/compare/" (path-escape last) "..." id)))))
(def (to-commit-or-pull rq repo branch new-branch otherwise) (if (and new-branch (memv 3 (repo-units repo))) (after-commit rq repo branch new-branch "") (redirect (string-append (repo-link repo) otherwise))))
(define-form! "_diffpatch"
  (lambda (rq u repo o mode directory rest form)
    (on-branch rq repo o mode directory rest
      (lambda (branch id names)
        (let (again (lambda () (page rq 200 "repo/editor/patch")))
          (put! rq 'PageIsPatch #t 'FileContent (form-value form "content"))
          (cond
           ((not id) (not-found rq)) ((moved-on rq repo id form) => (lambda (words) (editing! rq u repo directory branch id) (wrong! rq words) (again)))
           (else
            (commit-asked rq u repo directory branch id form (tr-text "repo.editor.patch") again
              (lambda (message to who signoff?) (apply-patch! u repo (text-subst (form-value form "content") "\r" "") branch to message who who (seconds-now) (seconds-now) signoff? #f))
              (lambda (new-branch made _) (to-commit-or-pull rq repo branch new-branch (string-append "/commit/" made)))))))))))

;;; Taking over a commit from elsewhere, or taking one back

(def (picked-commit directory rest) (let (m (and (pair? rest) (rx-find "^[a-f0-9]{4,64}$" (car rest)))) (and m (commit-id directory (car rest)))))
(def (pick-page! rq sha kind) (put! rq 'SHA sha 'CherryPickType kind 'TreePath ""))
(define-repo-page! "_cherrypick"
  (lambda (rq repo o mode directory refs home rest)
    (let (commit (picked-commit directory rest))
      (if (not commit) (not-found rq)
        (on-branch rq repo o mode directory (cdr rest)
          (lambda (branch id names)
            (let* ((message (commit-message (read-commit directory commit))) (cut (string-index message #\newline)) (revert? (string=? (query rq "cherry-pick-type") "revert")))
              (editing! rq (rq-user rq) repo directory branch id) (pick-page! rq (car rest) (if revert? "revert" "cherry-pick"))
              (put! rq 'commit_summary (if revert? (string-append "revert " (car rest)) (if cut (substring message 0 cut) message)) 'commit_message (if revert? (string-append "revert " message) (if cut (substring message (+ cut 1) (string-length message)) "")))
              (page rq 200 "repo/editor/cherry_pick"))))))))
(define-form! "_cherrypick"
  (lambda (rq u repo o mode directory rest form)
    (let ((commit (picked-commit directory rest)) (revert? (yes? (form-value form "revert"))) (again (lambda () (page rq 200 "repo/editor/cherry_pick"))))
      (if (not commit) (not-found rq)
        (on-branch rq repo o mode directory (cdr rest)
          (lambda (branch id names)
            (pick-page! rq (car rest) (if revert? "revert" "cherry-pick"))
            (cond
             ((not id) (not-found rq)) ((moved-on rq repo id form) => (lambda (words) (editing! rq u repo directory branch id) (wrong! rq words) (again)))
             (else
              (commit-asked rq u repo directory branch id form (tr-text (if revert? "repo.commit.revert-header" "repo.commit.cherry-pick-header") (car rest)) again
                (lambda (message to who signoff?) (pick! u repo commit revert? branch to message who who (seconds-now) (seconds-now) signoff? #f))
                (lambda (new-branch made _) (to-commit-or-pull rq repo branch new-branch (string-append "/src/branch/" (path-escape-segments (or new-branch branch))))))))))))))
