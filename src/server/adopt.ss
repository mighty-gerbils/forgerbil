;;; adopt.ss: folders among the repositories that no row of the database knows: found, made into repositories, or deleted
;;; (services/repository/adopt.go). Callers ask who may. Names are checked before they are part of a path; a link is no folder.
(import "../text/lists" :std/string/misc "../text/patterns" "settings" "helpers" "db" "glob" "git" "model" "web" "events" "pushes" "repo" (only-in "issue-write" id-of) "repositories" (only-in "mirrors" choose-home! settle-config! tags-known! languages!))
(export folders-of left-folder? left-folders adopt! delete-left-folder! may-adopt? may-delete-folders?)

(def (admin? u) (on? (hash-ref u 'is_admin)))
(def (may-adopt? u) (or (admin? u) (setting-on? "repository.ALLOW_ADOPTION_OF_UNADOPTED_REPOSITORIES" #f)))
(def (may-delete-folders? u) (or (admin? u) (setting-on? "repository.ALLOW_DELETION_OF_UNADOPTED_REPOSITORIES" #f)))
(def (folder? path) (let (i (with-catch false (lambda () (file-info path #f)))) (and i (eq? (file-info-type i) 'directory))))
(def (usable? name) (and (string=? name (string-downcase name)) (not (try-making (lambda () (check-repo-name! name) #f) (lambda _ #t)))))
(def (names-in owner-name)                  ; of folders that could be repositories
  (let (top (string-append (repositories) "/" owner-name))
    (list-sort string<? (filter-map (lambda (n) (and (string-suffix? ".git" n) (let (name (substring n 0 (- (string-length n) 4))) (and (usable? name) (folder? (string-append top "/" n)) name)))) (folder-names top)))))
(def (folders-of owner) (names-in (string-downcase (hash-ref owner 'name))))
(def (left-folder? owner name) (let (low (string-downcase name)) (and (usable? low) (folder? (folder-of owner low)) (not (repo-by-name owner low)))))
;; "owner/name" of all that no repository knows; asked: a pattern for the owner, or for owner/name
(def (left-folders asked)
  (let* ((parts (let* ((s (string-downcase asked)) (i (string-index s #\/))) (if i (cons (substring s 0 i) (substring s (+ i 1) (string-length s))) (cons s "")))) (fits (lambda (s) (if (string=? s "") (lambda (_) #t) (or (glob s) (lambda (_) #f))))) (owner? (fits (car parts))) (name? (fits (cdr parts))))
    (append-map
     (lambda (top)
       (let (u (and (owner? top) (folder? (string-append (repositories) "/" top)) (user-by-name top)))
         (if (not u) []
           (let (known (make-hash-table-string))
             (for-each (lambda (r) (hash-put! known (hash-ref r 'lower_name) #t)) (rows "SELECT lower_name FROM repository WHERE owner_id = ?" (id-of u)))
             (filter-map (lambda (n) (and (name? n) (not (hash-key? known n)) (string-append top "/" n))) (names-in top))))))
     (list-sort string<? (filter (lambda (n) (string=? n (string-downcase n))) (folder-names (repositories)))))))
(def (append-map f l) (append-all (map f l)))
;; one folder at a time is adopted or deleted: two who ask at once don't both get it. => was it there?
(def folder-lock (make-mutex 'left-folders))
(def (delete-left-folder! owner name)
  (with-lock folder-lock
    (lambda () (let (place (folder-of owner name)) (and (folder? place) (not (repo-by-name owner name)) (begin (forget-folder! place) (remove-folder! place) #t))))))

;; => the new repository, private; raises a fault-of-repo, and then the folder is where it was
(def (adopt! doer owner name) (with-lock folder-lock (lambda () (adopted! doer owner name))))
(def (adopted! doer owner name)
  (check-repo-name! name)
  (unless (or (admin? doer) (room-for-repo? owner)) (fault! 'limit (most-repos owner)))
  (when (repo-by-name owner name) (fault! 'exists name))
  (let (place (folder-of owner name))
    (unless (folder? place) (fault! 'files name))
    ;; what lies there was no repository of this server: git isn't to run what its settings or hooks say
    (unless (equal? (string-trim (or (git-text place "rev-parse" "--is-bare-repository") "")) "true") (fault! 'template name))
    ;; one that borrows its objects from another folder would show what is in there
    (when (ormap (lambda (n) (in-the-way? (string-append place "/objects/info/" n))) '("alternates" "http-alternates")) (fault! 'files name))
    (with-folder-aside
     (lambda (aside)
       (let (back? #t)
         (unwind-protect
          (begin
            (rename-file place aside)
            (for-each (lambda (n) (remove-folder! (string-append aside "/" n))) '("hooks" "config.worktree" "info/grafts"))
            (call-with-output-file (string-append aside "/config") (cut display (string-append "[core]\n\trepositoryformatversion = " (if (sha256? aside) "1" "0") "\n\tfilemode = true\n\tbare = true\n" (if (sha256? aside) "[extensions]\n\tobjectformat = sha256\n" "")) <>))
            (let ((home (choose-home! aside)) (format (string-trim (or (git-text aside "rev-parse" "--show-object-format") "sha1"))))
              (unless home (git-text aside "symbolic-ref" "HEAD" (string-append "refs/heads/" (usual-branch))))
              (finish-folder! aside #f)
              (let (repo (put-in-place! doer owner name aside
                           (lambda () (repo-rows! doer owner name (first-units "DEFAULT_REPO_UNITS" '(1 2 3 4 5 8 9 10)) 'is_private 1 'is_empty (if home 0 1) 'default_branch (or home (usual-branch)) 'wiki_branch "" 'is_fsck_enabled 1
                                        'close_issues_via_commit_in_any_branch (if (setting-on? "repository.DEFAULT_CLOSE_ISSUES_VIA_COMMITS_IN_ANY_BRANCH" #f) 1 0) 'object_format_name format)) #f))
                (set! back? #f)
                (forget-folder! place)
                (when home (after-push repo owner) (run! "UPDATE branch SET pusher_id = 0 WHERE repo_id = ?" (id-of repo)) (tags-known! repo) (languages! repo))
                (repo-by-id (id-of repo)))))
          (when (and back? (folder? aside) (not (in-the-way? place))) (rename-file aside place))))))))
(def (sha256? path) (let (s (with-catch (lambda (_) "") (lambda () (read-text (string-append path "/config"))))) (and (rx-find "(?i)objectformat\\s*=\\s*\"?sha256" s) #t)))
