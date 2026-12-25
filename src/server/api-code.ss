;;; api-code.ss: what the API changes of a repository's code: files, branches, tags (routers/api/v1/repo/file.go, branch.go,
;;; tag.go). The changes are code-write's; who may is asked here, of call-mode.
(import :std/string/misc "../text/patterns" :std/encoding/base64
        "../template/value" "settings" "locale" "helpers" "db" "git" "model" "protection" "web" "repo" "issues" "issue-write" "pulls" "merges" "code-write" "releases" "api" "api-objects"
        (only-in "api-read" code ok named-commit directory-of empty? home-of) (only-in "api-write" nothing refuse))
(export #t)

(def (code-writer! c)
  (unless (can? (call-mode c) (call-repo c) 1 2) (refuse "user should have a permission to write to a repo"))
  (when (on? (hash-ref (call-repo c) 'is_mirror)) (refuse "Git Repository is a mirror.")))
;; as code-writer!, but who is let into this one branch by a pull request may write that; "" is the default one
(def (branch-writer! c branch)
  (let ((repo (call-repo c)) (u (call-user c)))
    (if (and (not (can? (call-mode c) repo 1 2)) (not (on? (hash-ref repo 'is_mirror))) (can? (call-mode c) repo 1 1) (>= (reach (call-only c) (call-owner c) repo) 2) (delegated? u repo (if (string=? branch "") (text (hash-ref repo 'default_branch)) branch))) (void) (code-writer! c))))
;; a name for a branch: what git takes, 100 letters at most; "" when it wasn't sent
(def (branch-asked given name)
  (let (s (given name ""))
    (cond ((string=? s "") s) ((> (string-length s) 100) (stop 422 (string-append "[" name "]: MaxSize"))) ((not (ref-name? s)) (stop 422 (string-append "[" name "]: GitRefName"))) (else s))))

;;; Files. A body may be large here: what is in it comes in base64.

(def largest-body 50331648)
(def person '(one ("name" text) ("email" text)))
(def file-options `(("message" text) ("branch" text) ("new_branch" text) ("author" ,person) ("committer" ,person) ("dates" (one ("author" time) ("committer" time))) ("signoff" yes) ("force_overwrite_new_branch" yes)))
(def (content-of s)
  (let* ((s (rx-replace* "[\r\n]" s "")) (n (string-length s)))
    (unless (and (zero? (remainder n 4)) (base64? s n)) (stop 422 "This is not base64."))
    (if (zero? n) (u8vector) (base64-decode s))))
(def (base64? (s : :string) (n : :fixnum))
  (let* ((marks (cond ((fxzero? n) 0) ((not (char=? #\= (string-ref s (fx- n 1)))) 0) ((char=? #\= (string-ref s (fx- n 2))) 2) (else 1))) (end (fx- n marks)))
    (let loop ((i 0)) (or (fx= i end) (let (c (string-ref s i)) (and (or (char<=? #\a c #\z) (char<=? #\A c #\Z) (char<=? #\0 c #\9) (char=? c #\+) (char=? c #\/)) (loop (fx+ i 1))))))))

(def (default-message changes)              ; "Add a.txt", …
  (string-trim-eol
   (apply string-append
     (map (lambda (p) (let (l (filter (lambda (c) (string=? (file-change-operation c) (car p))) changes)) (if (null? l) "" (string-append (cadr p) " " (joined (map file-change-path l) ", ") "\n"))))
          '(("create" "Add") ("update" "Update") ("delete" "Delete"))))))
(def (string-trim-eol s) (rx-replace "\n+$" s ""))
;; who has written a commit and who made it, and when: => (values author committer author-at committer-at)
(def (named-times u given)
  (let* ((who (lambda (name) (let (p (given name)) (and p (named-identity u (cons (p "name" "") (p "email" ""))))))) (committer (who "committer")) (author (or (who "author") committer (identity u))) (dates (given "dates"))
         (at (lambda (name) (let (t (and dates (dates name))) (if (and t (> (car t) 0)) (string-append (number->string (car t)) " " (zone-text (cdr t))) (string-append (number->string (now)) " +0000"))))))
    (values author (or committer author) (at "author") (at "committer"))))
;; statuses: what each reason is answered with
(def (change-files! c given changes statuses)
  (let* ((u (call-user c)) (repo (call-repo c))
         (branch (branch-asked given "branch")) (new-branch (branch-asked given "new_branch")) (message (given "message" "")))
    (branch-writer! c (if (string=? new-branch "") branch new-branch))
    (let*-values (((author committer author-at committer-at) (named-times u given))
                  ((id made) (write-files! u repo changes branch new-branch (if (string=? message "") (default-message changes) message) author committer author-at committer-at (given "signoff") (given "force_overwrite_new_branch"))))
      (unless id (stop (cond ((assq (car made) statuses) => cdr) (else (cdr (assq (car made) file-statuses)))) (cadr made)))
      (let* ((directory (repo-path repo)) (name (cond ((not (string=? new-branch "")) new-branch) ((not (string=? branch "")) branch) (else (home-of c)))) (r (raw-commit directory id)))
        (values (map (lambda (path) (let (e (entry-at directory id (string-split path #\/))) (if e (contents-json repo directory id name "branch" path e id #t) null))) made)
                (written-json repo id r) (verification-json r (repo-path repo)))))))
(def file-statuses '((gone . 404) (branch-there . 422) (path . 422) (missing . 404) (there . 422) (sha . 409) (no-sha . 422) (protected . 403) (locked . 403) (moved . 409)))
(def (zone-text east) (let (n (quotient (abs east) 60)) (string-append (if (< east 0) "-" "+") (two (quotient n 60)) (two (remainder n 60)))))
(def (two n) (string-append (if (< n 10) "0" "") (number->string n)))
(def (written-json repo id r)               ; a commit just made
  (let* ((k (raw-of r)) (git (string-append (repo-api-url repo) "/git/")) (person (lambda (name email at) (vector "name" name "email" email "date" (rfc3339 at)))))
    (vector "url" (string-append git "commits/" id) "sha" id "created" never "html_url" (string-append (repo-page-url repo) "/commit/" id) "author" (person (commit-author-name k) (commit-author-email k) (commit-author-time k)) "committer" (person (commit-committer-name k) (commit-committer-email k) (commit-committer-time k))
      "parents" (map (lambda (p) (vector "url" (string-append git "commits/" p) "sha" p "created" never)) (commit-parents k)) "message" (commit-message k) "tree" (vector "url" (string-append git "trees/" (commit-tree k)) "sha" (commit-tree k) "created" never))))
(def (one-file c status given change statuses)
  (let-values (((files commit verification) (change-files! c given [change] statuses))) (json status (vector "content" (car files) "commit" commit "verification" verification))))
(def (text-or-none s) (and s (not (string=? s "")) s))

(define-repo-change! "POST" "contents" code 1
  (lambda (c)
    (let* ((given (body c (append file-options '(("files" (("operation" text #t) ("path" text #t) ("content" text) ("sha" text) ("from_path" text))))) limit: largest-body)) (files (or (given "files") (stop 422 "[files]: Required")))
           (changes (map (lambda (f)
                           (when (> (string-length (f "path")) 500) (stop 422 "[path]: at most 500 characters"))
                           (unless (member (f "operation" "") '("create" "update" "delete")) (stop 422 (string-append "invalid file operation: " (f "operation" "") ", supported operations are create, update, delete")))
                           (make-file-change (f "operation") (f "path") (text-or-none (f "from_path")) (text-or-none (f "sha")) (content-of (f "content" "")))) files)))
      (let-values (((files commit verification) (change-files! c given changes []))) (json 201 (vector "files" files "commit" commit "verification" verification))))))
(define-repo-change! "POST" "contents/*" code 1
  (lambda (c path) (let (given (body c (append file-options '(("content" text))) limit: largest-body)) (one-file c 201 given (make-file-change "create" path #f #f (content-of (given "content" ""))) []))))
(define-repo-change! "PUT" "contents/*" code 1
  (lambda (c path)
    (let (given (body c (append file-options '(("content" text) ("sha" text #t) ("from_path" text))) limit: largest-body))
      (branch-writer! c (let (new (branch-asked given "new_branch")) (if (string=? new "") (branch-asked given "branch") new))) (when (empty? c) (stop 422 "repo is empty"))
      (one-file c 200 given (make-file-change "update" path (text-or-none (given "from_path")) (given "sha") (content-of (given "content" ""))) []))))
(define-repo-change! "DELETE" "contents/*" code 1
  (lambda (c path) (let (given (body c (append file-options '(("sha" text #t))))) (one-file c 200 given (make-file-change "delete" path #f (given "sha") (u8vector)) '((branch-there . 400) (path . 400) (sha . 400))))))

;;; Branches

(def (branches! c) (code-writer! c) (when (empty? c) (stop 404 "Git Repository is empty.")))
(define-repo-change! "POST" "branches" code 1
  (lambda (c)
    (let* ((given (body c '(("new_branch_name" text #t) ("old_branch_name" text) ("old_ref_name" text)))) (name (branch-asked given "new_branch_name")) (old-branch (branch-asked given "old_branch_name")) (old-ref (branch-asked* given "old_ref_name")) (directory (directory-of c)))
      (branches! c)
      (let (id (cond ((not (string=? old-ref "")) (let (found (named-commit directory old-ref)) (if found (car found) (stop 404 "The old reference does not exist"))))
                     (else (or (branch-commit directory (if (string=? old-branch "") (home-of c) old-branch)) (stop 404 "The old branch does not exist")))))
        (case (let (done (create-branch! (call-user c) (call-repo c) name id)) (if (string? done) (refuse done) done))
          ((#t) (json 201 (branch-json c (call-repo c) name id)))
          ((tag) (stop 409 "The branch with the same tag already exists.")) ((near) (stop 409 "The branch with the same name already exists.")) ((name) (stop 422 "[new_branch_name]: GitRefName")) (else (stop 409 "The branch already exists.")))))))
(def (branch-asked* given name) (let (s (given name "")) (if (> (string-length s) 100) (stop 422 (string-append "[" name "]: MaxSize")) s)))   ; main~2 is one too
(define-repo-change! "PATCH" "branches/*" code 1
  (lambda (c from)
    (let* ((given (body c '(("name" text #t)))) (to (branch-asked given "name")))
      (branches! c)
      (case (let (done (rename-branch! (call-user c) (call-repo c) from to (at-least? (call-mode c) 3))) (if (string? done) (refuse done) done))
        ((#t) (nothing 204)) ((there) (stop 422 "Cannot rename a branch using the same name or rename to a branch that already exists.")) ((gone) (stop 404 "Branch doesn't exist.")) ((name) (stop 422 "[name]: GitRefName")) (else (stop 409 "The branch can't have this name: another has one in its way."))))))
(define-repo-change! "DELETE" "branches/*" code 1
  (lambda (c name)
    (branches! c)
    (case (delete-branch! (call-user c) (call-repo c) name)
      ((#t) (nothing 204)) ((default) (refuse "can not delete default branch")) ((protected) (refuse "branch protected")) (else (missing (string-append "branch does not exist [name: " name "]"))))))

;;; Tags

(define-repo-change! "POST" "tags" code 1
  (lambda (c)
    (let* ((given (body c '(("tag_name" text #t) ("message" text) ("target" text)))) (name (given "tag_name")) (repo (call-repo c)) (u (call-user c)) (words (given "message" "")) (target (given "target" "")))
      (code-writer! c)
      (let ((found (named-commit (directory-of c) (if (string=? target "") (home-of c) target))) (there (release-of-tag repo name)))
        (unless found (stop 404 "target not found"))
        (when there (stop 409 (string-append "tag already exists [name: " name "]")))
        (let-values (((sha count made?) (tag-for! u repo name (car found) words)))
          (when (eq? count 'protected) (stop 422 "user not allowed to create protected tag"))
          (unless sha (stop 422 "[tag_name]: this is not a name for a tag, or another is in its way"))
          (insert! "release" 'repo_id (id-of repo) 'publisher_id (id-of u) 'tag_name name 'original_author "" 'original_author_id 0 'lower_tag_name (string-downcase name) 'target (car found) 'title "" 'sha1 sha 'num_commits count 'note "" 'is_draft 0 'is_prerelease 0 'is_tag 1 'created_unix (now)))
        (json 201 (tag-json repo (find (lambda (t) (string=? (cadr t) name)) (tag-list (directory-of c) (string-append "refs/tags/" name)))))))))
(define-repo-change! "DELETE" "tags/*" code 1
  (lambda (c name)
    (code-writer! c)
    (let* ((repo (call-repo c)) (r (or (release-of-tag repo name) (missing))))
      (unless (on? (hash-ref r 'is_tag)) (stop 409 "a tag attached to a release cannot be deleted directly"))
      (unless (may-tag? (id-of (call-user c)) repo name) (stop 422 "user not allowed to delete protected tag"))
      (delete-tag! (call-user c) repo r) (nothing 204))))
