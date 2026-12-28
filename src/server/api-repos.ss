;;; api-repos.ss: the API's addresses that make repositories: one's own, an organisation's, forks, from a template (routers/api/v1/repo).
;;; A token for some repositories makes none, one for public things only public ones; who can't make some in an organisation makes
;;; no fork there either.
(import :std/net/http/server :std/string/misc
        (only-in "git" ref-name?) "../template/value" "settings" "helpers" "db" "model" "web" "orgs" "api" "api-objects" "api-read" "api-orgs" (only-in "pulls" ref-name?) "repositories")
(export #t)

(def repo-fields '(("name" text) ("description" text) ("private" yes) ("issue_labels" text) ("auto_init" yes) ("template" yes) ("gitignores" text) ("license" text) ("readme" text) ("default_branch" text) ("trust_model" text) ("object_format_name" text)))
(def (size! field s most) (when (> (string-length s) most) (stop 422 (string-append "[" field "]: MaxSize"))))
(def (name! s) (when (string=? s "") (stop 422 "[Name]: Required")) (unless (repo-name? s) (stop 422 "[Name]: AlphaDashDot")) (size! "Name" s 100))
(def (may-be! c private?) (when (and (not private?) (always-private?)) (may-be! c #t)) (when (and private? (not (eq? (call-only c) 'all))) (stop 403 "token scope is limited to public repos")))
(def (may-be-of! c owner private?) (may-be! c (or private? (not (eqv? 0 (or (hash-ref owner 'visibility) 0)))))) ; whoever isn't seen by all has no public ones
;; thunk makes one => its answer, for who made it: everything may be done there
(def (made c status thunk)
  (try-making (lambda () (let (r (thunk)) (json status (repo-json c r 4 (repo-units r)))))
    (lambda (kind what)
      (case kind
        ((exists) (stop 409 "The repository with the same name already exists.")) ((forked) (stop 409 "repository is already forked by user")) ((files) (stop 409 "There are files of a repository by this name already. An administrator has to look at them."))
        ((limit) (stop 409 (string-append "user has reached maximum limit of repositories [limit: " (number->string what) "]"))) ((reserved) (stop 422 (string-append "name is reserved [name: " what "]"))) ((pattern) (stop 422 (string-append "name pattern is not allowed [pattern: " what "]")))
        ((chars) (stop 422 "[Name]: AlphaDashDot")) ((template) (stop 422 (string-append "The template can't be used: " what))) (else (stop 422 (string-append "There is no such choice on this server: " what)))))))

(def (make-asked! c owner given)
  (let* ((of (lambda (k) (given k ""))) (branch (of "default_branch")) (labels (of "issue_labels")) (readmes (option-names "readme")) (names '(("init" . "auto_init") ("labels" . "issue_labels") ("branch" . "default_branch") ("format" . "object_format_name") ("trust" . "trust_model"))))
    (name! (of "name")) (size! "Description" (of "description") 2048) (unless (or (string=? branch "") (ref-name? branch)) (stop 422 "[DefaultBranch]: GitRefName")) (size! "DefaultBranch" branch 100) (size! "ObjectFormatName" (of "object_format_name") 6)
    (when (and (given "auto_init" #f) (not (member (of "readme") (cons "" readmes)))) (stop 400 (string-append "readme template does not exist, available templates: [" (joined readmes " ") "]")))
    (may-be-of! c owner (given "private" #f))
    (made c 201 (lambda () (make-repo! (call-user c) owner (of "name") (lambda (k) (let (p (assoc k names)) (given (if p (cdr p) k) #f))))))))
(define-api! "POST" "user/repos" ["user" "repository"] (lambda (c) (signed! c) (whole-token! c) (make-asked! c (call-user c) (body c repo-fields))))
(def (maker-in! c org) (unless (or (site-admin? c) (makes-repos-in? (call-user c) org)) (stop 403 "Given user is not allowed to create repository in organization.")))
(for-each
 (lambda (first)
   (define-api! "POST" (string-append first "/:/repos") ["organization" "repository"]
     (lambda (c name) (signed! c) (let (org (enter-org! c name)) (whole-token! c) (maker-in! c org) (make-asked! c org (body c repo-fields))))))
 '("orgs" "org"))

;; an archived repository can still be forked and taken as a template: nothing changes there
(def (define-copy! pattern handler)
  (define-api! "POST" (string-append "repos/:/:/" pattern) code (lambda (c owner name) (enter-repo! c owner name) (signed! c) (whole-token! c) (reader! c 1) (handler c (call-repo c)))))
(def (forks! c) (when (setting-on? "repository.DISABLE_FORKS" #f) (missing)))
(define-repo-api! "forks" code #f (lambda (c) (forks! c) (found-repos c [["repository.fork_id = ?" (row-id (call-repo c))]] "repository.id")))
(define-copy! "forks"
  (lambda (c repo)
    (forks! c)
    (let* ((given (body c '(("organization" text) ("name" text)))) (org-name (given "organization" #f)) (name (or (given "name" #f) (hash-ref repo 'name))) (org (and org-name (user-by-name org-name))))
      (when org-name
        (unless (and org (organization? org) (or (site-admin? c) (sees-owner? (call-user c) org))) (stop 422 (string-append "org does not exist [id: 0, name: " org-name "]")))
        (maker-in! c org))
      (name! name) (may-be! c (or (on? (hash-ref repo 'is_private)) (eqv? (hash-ref (call-owner c) 'visibility) 2))) (may-be-of! c (or org (call-user c)) #f)
      (let* ((owner (or org (call-user c))) (had (fork-of owner repo)) (full (lambda (r) (string-append (hash-ref r 'owner_name) "/" (hash-ref r 'name)))))
        (when had (stop 409 (string-append "repository is already forked by user [uname: " (hash-ref owner 'name) ", repo path: " (full repo) ", fork path: " (full had) "]")))
        (made c 202 (lambda () (make-fork! (call-user c) owner repo name (text (hash-ref repo 'description)) "")))))))

(def taken '(("content" . "git_content") ("topics" . "topics") ("hooks" . "git_hooks") ("webhooks" . "webhooks") ("avatar" . "avatar") ("labels" . "labels") ("protected" . "protected_branch")))
(define-copy! "generate"
  (lambda (c repo)
    (let* ((given (body c (append '(("owner" text) ("name" text) ("default_branch" text) ("description" text) ("private" yes)) (map (lambda (p) [(cdr p) 'yes]) taken)))) (me (call-user c)) (name (given "name" "")) (owner-name (given "owner" "")) (branch (given "default_branch" "")))
      (name! name) (size! "Description" (given "description" "") 2048)
      (unless (on? (hash-ref repo 'is_template)) (stop 422 "this is not a template repo"))
      (unless (ormap (lambda (p) (given (cdr p) #f)) taken) (stop 422 "must select at least one template item"))
      (unless (or (string=? branch "") (ref-name? branch)) (stop 422 "[DefaultBranch]: GitRefName"))
      (let* ((mine? (string=? owner-name (hash-ref me 'name))) (owner (if mine? me (user-by-name owner-name))) (scope (if mine? "user" "organization")))
        (unless (and owner (or mine? (site-admin? c) (sees-owner? me owner))) (raise (json 404 (vector "error" (string-append "request owner `" owner-name "` does not exist")))))
        (unless (or mine? (site-admin? c)) (unless (organization? owner) (stop 403 "Only admin can generate repository for other user.")) (maker-in! c owner))
        (when (and (call-scope c) (not (has-scope? (call-scope c) #t scope))) (stop 403 (string-append "token requires scope write:" scope " to create a repository owned by a user")))
        (may-be-of! c owner (given "private" #f))
        (made c 201 (lambda () (make-from-template! me owner name repo (lambda (k) (let (p (assoc k taken)) (cond (p (given (cdr p) #f)) ((string=? k "branch") branch) (else (given k #f))))))))))))
