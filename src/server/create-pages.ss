;;; create-pages.ss: the pages that make repositories: /repo/create, /<owner>/<name>/fork, and what they need: /repo/search (the box
;;; that looks for a template, the dashboard's list) and the list of forks (routers/web/repo/repo.go, pull.go). How one is made is
;;; in repositories.ss; who may is decided here.
(import :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" "page" "repo" (only-in "issue-write" id-of) (only-in "issue-view" branch-names) (only-in "git" all-refs) (only-in "code-write" sync-fork!)
        (only-in "issue-sets" label-sets label-set) (only-in "issue-forms" define-form! whole yes? longer? sign-in-first) (only-in "settings-pages" wrong!)
        (only-in "api" make-call call-headers) (only-in "api-objects" null) (only-in "api-read" search-repos) "repositories")
(export say-why! limit-words create-page repo-search-page fork-by-id fork-page forks-page owner-asked open-orgs private-at-first? form-fault)

(def (get? rq) (member (rq-method rq) '("GET" "HEAD")))
(def (forbidden) (make-answer 403 '(("Content-Type" . "text/plain; charset=utf-8") ("X-Content-Type-Options" . "nosniff")) (string->utf8 "Forbidden\n")))
(def (admin? u) (on? (hash-ref u 'is_admin)))
(def (limit-words owner) (let (n (most-repos owner)) (tr-text (if (eqv? n 1) "repo.form.reach_limit_of_creation_1" "repo.form.reach_limit_of_creation_n") n)))
;; whom it is for: u, or an organisation where u may make some. => a row, or #f: not allowed
(def (owner-asked u id)
  (if (or (zero? id) (eqv? id (id-of u))) u
    (let (o (user-by-id id)) (cond ((not o) u) ((not (organization? o)) #f) ((or (admin? u) (makes-repos-in? u o)) o) (else #f)))))
(def (open-orgs u) (let (l (orgs-to-make-in u)) (if (admin? u) l (filter room-for-repo? l))))
;; what is wrong with a form, before anything else is looked at: => what wrong! takes, or #f
(def (form-fault of branch?)
  (def (fault name words) [(string-append (tr-text (string-append "form." name)) words) (string->symbol (string-append "Err_" name))])
  (let ((name (of "repo_name")) (branch (of "default_branch")) (most (lambda (n) (tr-text "form.max_size_error" (number->string n)))))
    (cond ((zero? (whole (of "uid"))) (fault "UID" (tr-text "form.require_error"))) ((string=? name "") (fault "RepoName" (tr-text "form.require_error")))
          ((not (repo-name? name)) (fault "RepoName" (tr-text "form.alpha_dash_dot_error"))) ((longer? name 100) (fault "RepoName" (most 100)))
          ((longer? (of "description") 2048) (fault "Description" (most 2048)))
          ((and branch? (not (string=? branch "")) (not (branch-name? branch))) (if (longer? branch 100) (fault "DefaultBranch" (most 100)) (fault "DefaultBranch" (tr-text "form.git_ref_name_error"))))
          (else #f))))
;; why none was made, on the page again
(def (say-why! rq u owner kind what)
  (let (name (lambda (words) (wrong! rq words 'Err_RepoName)))
    (case kind
      ((limit) (wrong! rq (limit-words owner))) ((exists forked) (name (tr-text (if (eq? kind 'exists) "form.repo_name_been_taken" "repo.settings.new_owner_has_same_repo"))))
      ((files) (name (tr-text (let ((adopt? (setting-on? "repository.ALLOW_ADOPTION_OF_UNADOPTED_REPOSITORIES" #f)) (delete? (setting-on? "repository.ALLOW_DELETION_OF_UNADOPTED_REPOSITORIES" #f)))
                                (cond ((or (admin? u) (and adopt? delete?)) "form.repository_files_already_exist.adopt_or_delete") (adopt? "form.repository_files_already_exist.adopt") (delete? "form.repository_files_already_exist.delete") (else "form.repository_files_already_exist"))))))
      ((reserved) (name (tr-text "repo.form.name_reserved" what))) ((pattern) (name (tr-text "repo.form.name_pattern_not_allowed" what))) ((chars) (name (string-append (tr-text "form.RepoName") (tr-text "form.alpha_dash_dot_error"))))
      ((hooks) (wrong! rq "Git hooks of a template can't be taken along on this server. Leave them out.")) ((template) (wrong! rq (string-append "The template can't be used: " what ".")))
      (else (wrong! rq (string-append "There is no such choice on this server: " what))))))

;;; A new repository

(def (format-object name) (new-object 'ObjectFormat 'Name name))
(def (show-create rq) (page rq 200 "repo/create"))
(def yes-fields '("private" "auto_init" "template" "git_content" "topics" "git_hooks" "webhooks" "avatar" "labels" "protected_branch"))
(def text-fields '("repo_name" "description" "default_branch" "gitignores" "issue_labels" "license" "readme" "object_format_name"))
(def (template-of rq id)                    ; one whose code who is signed in may read. => a row or #f
  (let* ((r (and (> id 0) (repo-by-id id))) (owner (and r (user-by-id (hash-ref r 'owner_id))))) (and owner (can? (access-mode (rq-user rq) owner r) r 1 1) r)))
(def (create-page rq)
  (let (u (rq-user rq))
    (cond
     ((not u) (sign-in-first rq))
     (else
      (let* ((f (if (get? rq) [] (form rq))) (of (lambda (k) (let (s (form-value f k)) (if (string=? k "repo_name") (string-trim s) s)))) (id (whole (if (get? rq) (query rq "org") (of "uid")))) (owner (owner-asked u id)))
        (if (not owner) (forbidden)
          (let (template (template-of rq (whole (if (get? rq) (query rq "template_id") (of "repo_template")))))
            (put! rq 'Title (tr-text "new_repo.title") 'Gitignores (option-names "gitignore") 'LabelTemplateFiles (map (lambda (n) (new-object 'OptionFile 'DisplayName n 'Description (joined (map car (label-set n)) ", "))) label-sets) 'Licenses (licenses) 'Readmes (option-names "readme")
              'IsForcedPrivate (always-private?) 'Orgs (map user-object (open-orgs u)) 'ContextUser (user-object owner) 'CanCreateRepo (room-for-repo? u) 'MaxCreationLimit (most-repos u) 'SupportedObjectFormats (map format-object '("sha1" "sha256")) 'DefaultObjectFormat (format-object "sha1")
              'repo_template_name (if template (hash-ref template 'name) (tr "repo.template_select")))
            (when template (put! rq 'repo_template (id-of template)))
            (cond
             ((get? rq) (put! rq 'readme "Default" 'private (private-at-first? u) 'default_branch (usual-branch)) (show-create rq))
             (else
              (for-each (lambda (k) (put! rq (string->symbol k) (yes? (of k)))) yes-fields) (for-each (lambda (k) (put! rq (string->symbol k) (of k))) text-fields)
              (let ((fault (form-fault of #t)) (asked (whole (of "repo_template"))))
                (cond
                 (fault (apply wrong! rq fault) (show-create rq))
                 ((and (> asked 0) (not (ormap (lambda (k) (yes? (of k))) '("git_content" "topics" "git_hooks" "webhooks" "avatar" "labels" "protected_branch")))) (wrong! rq (tr-text "repo.template.one_item")) (show-create rq))
                 ((and (> asked 0) (not template)) (not-found rq))
                 ((and template (not (on? (hash-ref template 'is_template)))) (wrong! rq (tr-text "repo.template.invalid")) (show-create rq))
                 (else
                  (try-making
                   (lambda ()
                     (redirect (repo-link (if template (make-from-template! u owner (of "repo_name") template (lambda (k) (let (p (assoc k template-fields)) (cond (p (yes? (of (cdr p)))) ((string=? k "description") (of k)) (else #f)))))
                                              (make-repo! u owner (of "repo_name") (lambda (k) (let (p (assoc k new-fields)) (and p (if (member (cdr p) yes-fields) (yes? (of (cdr p))) (of (cdr p)))))))))))
                   (lambda (kind what) (say-why! rq u owner kind what) (show-create rq)))))))))))))))
;; what repositories.ss calls it => the form's name
(def new-fields '(("description" . "description") ("private" . "private") ("template" . "template") ("init" . "auto_init") ("gitignores" . "gitignores") ("license" . "license") ("readme" . "readme") ("labels" . "issue_labels") ("branch" . "default_branch") ("format" . "object_format_name")))
(def template-fields '(("private" . "private") ("content" . "git_content") ("topics" . "topics") ("hooks" . "git_hooks") ("webhooks" . "webhooks") ("avatar" . "avatar") ("labels" . "labels") ("protected" . "protected_branch")))
(def (private-at-first? u) (let (s (string-downcase (setting "repository.DEFAULT_PRIVATE" "last"))) (cond ((string=? s "private") #t) ((string=? s "public") #f) (else (on? (hash-ref u 'last_repo_visibility))))))

;;; Looking for repositories, for the pages' scripts: as the API does it, for who is signed in, with a few of the fields

(def no-time "0001-01-01T00:00:00Z")
(def (few-fields r)
  (let ((of (cut hash-ref r <>)) (link (repo-link r)) (flag (lambda (k) (and (on? (hash-ref r k)) #t))))
    (vector "id" (of 'id) "owner" null "name" "" "full_name" (string-append (of 'owner_name) "/" (of 'name)) "description" "" "empty" #f "private" (flag 'is_private) "fork" (flag 'is_fork) "template" (flag 'is_template) "parent" null "mirror" (flag 'is_mirror)
      "size" 0 "language" "" "languages_url" "" "html_url" (string-append (app-url) (substring link 1 (string-length link))) "url" "" "link" link "ssh_url" "" "clone_url" "" "original_url" "" "website" "" "stars_count" (or (of 'num_stars) 0) "forks_count" 0 "watchers_count" 0
      "open_issues_count" 0 "open_pr_counter" 0 "release_counter" 0 "default_branch" "" "archived" #f "created_at" no-time "updated_at" no-time "archived_at" no-time "has_issues" #f "has_wiki" #f "has_wiki_contents" #f "wiki_ssh_url" "" "wiki_clone_url" "" "globally_editable_wiki" #f
      "has_pull_requests" #f "has_projects" #f "has_releases" #f "has_packages" #f "has_actions" #f "ignore_whitespace_conflicts" #f "allow_merge_commits" #f "allow_rebase" #f "allow_rebase_explicit" #f "allow_squash_merge" #f "allow_fast_forward_only_merge" #f "allow_rebase_update" #f
      "default_delete_branch_after_merge" #f "default_merge_style" "" "default_allow_maintainer_edit" #f "default_update_style" "" "avatar_url" "" "internal" (and (not (flag 'is_private)) (eqv? (hash-ref (user-by-id (of 'owner_id)) 'visibility) 2)) "mirror_interval" "" "object_format_name" ""
      "mirror_updated" no-time "repo_transfer" null "topics" null)))
;; the worst word on the last commit of its default branch, as Forgejo's cache has it
(def (status-few r)
  (let (s (row "SELECT s.state, s.target_url FROM commit_status_summary s JOIN branch b ON b.repo_id = s.repo_id AND b.commit_id = s.sha WHERE b.repo_id = ? AND b.name = ? AND b.is_deleted = 0" (id-of r) (text (hash-ref r 'default_branch))))
    (if (not s) null (vector "ID" 0 "Index" 0 "RepoID" 0 "Repo" null "State" (hash-ref s 'state) "SHA" "" "TargetURL" (text (hash-ref s 'target_url)) "Description" "" "ContextHash" "" "Context" "" "Creator" null "CreatorID" 0 "CreatedUnix" 0 "UpdatedUnix" 0))))
(def (repo-search-page rq) (if (rq-user rq) (found-for-pages rq) (sign-in-first rq)))
(def (found-for-pages rq)
  (let* ((c (make-call rq (rq-user rq) #f 'all #f #f #f 0 [])) (count? (yes? (query rq "count_only")))
         (a (search-repos c (lambda (words) (raise (plain 422 (string-append words "\n")))) (lambda (c l) (if count? [] (map (lambda (r) (vector "repository" (few-fields r) "latest_commit_status" (status-few r) "locale_latest_commit_status" (let (s (status-few r)) (if (eq? s null) "" (tr-text (string-append "repo.commitstatus." (vector-ref s 9))))))) l)))))
         (headers (append (filter (lambda (h) (member (car h) '("X-Total-Count"))) (call-headers c)) '(("Access-Control-Expose-Headers" . "X-Total-Count")))))
    (if count? (json-answer* headers (string->utf8 "{\"ok\":true}\n")) (json-answer* headers (answer-body a)))))
(def (json-answer* headers bytes) (make-answer 200 (append headers '(("Content-Type" . "application/json;charset=utf-8") ("Cache-Control" . "max-age=0, private, must-revalidate") ("X-Content-Type-Options" . "nosniff") ("X-Frame-Options" . "SAMEORIGIN"))) bytes))

;;; Forks

(def (forks-off?) (setting-on? "repository.DISABLE_FORKS" #f))
(def (fork-by-id rq id)
  (let (u (rq-user rq))
    (if (not u) (sign-in-first rq)
      (let (r (template-of rq (whole id))) (if (or (not r) (forks-off?)) (not-found rq) (make-answer 301 (list (cons "Location" (string-append (repo-link r) "/fork")) '("Cache-Control" . "max-age=0, private, must-revalidate")) (u8vector)))))))
(def (into? owner base) (not (or (eqv? (id-of owner) (hash-ref base 'owner_id)) (fork-of owner base) (find (lambda (r) (eqv? (hash-ref r 'owner_id) (id-of owner))) (origins base)))))
(def (fork-page rq owner-name name)
  (let (u (rq-user rq))
    (cond
     ((not u) (sign-in-first rq)) ((forks-off?) (not-found rq))
     (else
      (with-repo rq owner-name name
        (lambda (base-owner base mode)
          (if (or (not (can? mode base 1 1)) (on? (hash-ref base 'is_empty))) (begin (assign-repo! rq base-owner base mode) (not-found rq))
            (let* ((o (assign-repo! rq base-owner base mode)) (f (if (get? rq) [] (form rq))) (of (lambda (k) (let (s (form-value f k)) (if (string=? k "repo_name") (string-trim s) s)))) (self? (into? u base)) (orgs (filter (cut into? <> base) (orgs-to-make-in u)))
                   (owner (if (get? rq) (cond (self? u) ((pair? orgs) (car orgs)) (else #f)) (owner-asked u (whole (of "uid"))))) (show (lambda () (page rq 200 "repo/pulls/fork"))))
              (put! rq 'Title (tr-text "new_fork") 'ForkRepo o 'repo_name (hash-ref base 'name) 'description (text (hash-ref base 'description)) 'IsPrivate (or (on? (hash-ref base 'is_private)) (eqv? (hash-ref base-owner 'visibility) 2)) 'CanForkToUser self? 'Orgs (map user-object orgs)
                'CanForkRepo (or (not (get? rq)) (room-for-fork? u)) 'ContextUser (user-object (or owner u)) 'Branches (branch-names (all-refs (repo-path base)) (text (hash-ref base 'default_branch))))
              (cond
               ((and (not (get? rq)) (not owner)) (forbidden))
               ((and (not self?) (null? orgs)) (put! rq 'CanForkRepo #f) (wrong! rq (tr-text "repo.fork_no_valid_owners")) (show))
               ((get? rq) (unless (room-for-fork? u) (wrong! rq (limit-words u))) (show))
               (else
                (put! rq 'repo_name (of "repo_name") 'description (of "description"))
                (let ((fault (form-fault of #f)) (had (ormap (lambda (r) (fork-of owner r)) (origins base))))
                  (cond
                   (fault (apply wrong! rq fault) (show))
                   ((find (lambda (r) (eqv? (hash-ref r 'owner_id) (id-of owner))) (origins base)) (wrong! rq (tr-text "repo.settings.new_owner_has_same_repo")) (show))
                   (had (redirect (repo-link had))) ; there already
                   ((and (organization? owner) (not (makes-repos-in? u owner)) (not (admin? u))) (forbidden))
                   (else
                    (try-making (lambda () (redirect (repo-link (make-fork! u owner base (of "repo_name") (of "description") (of "fork_single_branch")))))
                      (lambda (kind what) (if (eq? kind 'exists) (wrong! rq (tr-text "repo.settings.new_owner_has_same_repo") 'Err_RepoName) (say-why! rq u owner kind what)) (show))))))))))))))))
(def forks-shown 40)
(def (forks-page rq owner-name name)
  (with-repo rq owner-name name
    (lambda (owner repo mode)
      (if (not (can? mode repo 1 1)) (begin (assign-repo! rq owner repo mode) (not-found rq))
        (let-values (((seen values*) (readable-condition (rq-user rq))))
          (assign-repo! rq owner repo mode)
          (let* ((condition (string-append "FROM repository WHERE fork_id = ? AND (" seen ")")) (values* (cons (id-of repo) values*)) (at (max 1 (whole (query rq "page"))))
                 (l (apply rows (string-append "SELECT * " condition " ORDER BY id LIMIT ? OFFSET ?") (append values* [forks-shown (* forks-shown (- at 1))]))))
            (put! rq 'Title (tr-text "repo.forks") 'Forks (map (lambda (r) (repo-object r (user-by-id (hash-ref r 'owner_id)) (repo-units r))) l) 'Page (pagination (apply value (string-append "SELECT count(*) " condition) values*) forks-shown at 5))
            (page rq 200 "repo/forks")))))))
;; the button that brings a fork's branch up to date
(define-form! "sync_fork"
  (lambda (rq u repo o mode directory rest form)
    (let ((branch (form-value form "branch")) (reads? (lambda (r) (can? (mode-of u (hash-ref r 'id)) r 1 1))))
      (if (or (pair? rest) (not (>= (unit-mode mode 1) 2)) (on? (hash-ref repo 'is_mirror))) (not-found rq)
        (let (state (fork-state repo branch reads?))
          (cond ((not state) (not-found rq))
                (else
                 (let (done (if (car state) (sync-fork! u repo branch) #t))
                   (unless (eq? done #t) (flash! rq "error" (if (string? done) done (tr-text "repo.pulls.merge_out_of_date"))))
                   (redirect (string-append (repo-link repo) "/src/branch/" (path-escape-segments branch)))))))))))
