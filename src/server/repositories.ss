;;; repositories.ss: making repositories: empty, with a first commit, from a template, as a fork (services/repository/create.go,
;;; init.go, generate.go, fork.go, modules/repository/create.go). git's part is made in a folder aside, before the database is asked:
;;; a big fork must not hold its lock. Then, in one transaction, the rows are written and the folder takes its place.
;;; Callers check who may; the limits, the names and what is there already are looked at here.
(import "../text/lists" (only-in "lfs" copy-lfs!) :std/string/misc "../text/patterns" :std/encoding/hex (only-in :std/crypto/random random-bytes) (only-in :std/crypto/digest sha256)
        "../template/value" "settings" "locale" "helpers" "db" (only-in "storage" away? kept-whole keep-whole! trouble-words) (only-in "quota" enough-room!) "events" "git" (only-in "git-hooks" copy-git-hooks!) "model" "web" "repo" "glob" "expand" "sealed" "factors" "issues" "issue-write" "issue-sets" (only-in "pulls" branch-commit ref-name?) "pushes" "merges" "will-sign" (only-in "signatures" trust-model) "code-write" "orgs")
(export #t)

;; why one can't be made. kind: limit exists files reserved pattern chars option forked template; what: the name or number meant
(defstruct fault-of-repo (kind what) final: #t)
(def (fault! kind what) (raise (make-fault-of-repo kind what)))
(def (try-making thunk otherwise) (let (r (with-catch (lambda (e) (if (fault-of-repo? e) e (raise e))) thunk)) (if (fault-of-repo? r) (otherwise (fault-of-repo-kind r) (fault-of-repo-what r)) r)))

(def (string-append* l) (string-concatenate l))
;;; Names and limits

(def (number-setting name default) (let (n (string->number (setting name ""))) (if (exact-integer? n) n default)))
(def (repo-name? s) (and (rx-find "^[A-Za-z0-9_.-]+$" s) #t))
(def (check-repo-name! name)
  (let (low (string-downcase name))
    (unless (repo-name? name) (fault! 'chars name)) (when (> (string-length name) 100) (fault! 'chars name))
    (when (member low '("." ".." "-")) (fault! 'reserved low))
    (for-each (lambda (end) (when (string-suffix? end low) (fault! 'pattern (string-append "*" end)))) '(".git" ".wiki" ".rss" ".atom"))))
(def (most-repos owner) (let (n (or (hash-ref owner 'max_repo_creation) -1)) (if (<= n -1) (number-setting "repository.MAX_CREATION_LIMIT" -1) n)))
(def (room-for-repo? owner) (or (on? (hash-ref owner 'is_admin)) (let (n (most-repos owner)) (or (<= n -1) (< (or (hash-ref owner 'num_repos) 0) n)))))
(def (room-for-fork? owner) (or (setting-on? "repository.ALLOW_FORK_WITHOUT_MAXIMUM_LIMIT" #t) (room-for-repo? owner)))
;; organisations where u may make repositories: as an owner, or by a team that may
(def (orgs-to-make-in u)
  (rows "SELECT DISTINCT user.* FROM user JOIN team_user ON team_user.org_id = user.id JOIN team ON team.id = team_user.team_id WHERE team_user.uid = ? AND (team.authorize = 4 OR team.can_create_org_repo = 1) ORDER BY user.name" (id-of u)))
(def (always-private?) (setting-on? "repository.FORCE_PRIVATE" #f))
(def (usual-branch) (setting "repository.DEFAULT_BRANCH" "main"))
(def (branch-name? s) (and (ref-name? s) (<= (string-length s) 100) (good-ref? (repositories) "heads" s)))

;;; What a first commit can hold: options/<kind>/, and one's own in custom/options/<kind>/

(def (option-folders kind) (list (string-append (custom-path) "/options/" kind) (string-append (assets) "/options/" kind)))
(def (folder-names path) (with-catch (lambda (_) []) (lambda () (directory-files [path: path ignore-hidden: 'dot-and-dot-dot]))))
(def kept-options (make-hash-table-string))
(def (option-names kind)                    ; read once
  (or (hash-get kept-options kind)
      (let (l (unique (list-sort string<? (append-all (map (lambda (folder) (filter (lambda (n) (file? (string-append folder "/" n))) (folder-names folder))) (option-folders kind)))))) (hash-put! kept-options kind l) l)))
(def (file? path) (let (i (with-catch false (lambda () (file-info path)))) (and i (eq? (file-info-type i) 'regular))))
(def (option-text kind name)
  (unless (member name (option-names kind)) (fault! 'option name))
  (utf8->string (read-file-bytes (find file? (map (lambda (folder) (string-append folder "/" name)) (option-folders kind))))))
(def (licenses)                             ; those wanted first are first
  (let* ((all (option-names "license")) (first (map string-trim (string-split (setting "repository.PREFERRED_LICENSES" "Apache-2.0,MIT") #\,))) (same (lambda (n) (find (lambda (a) (string=? (string-downcase a) (string-downcase n))) all))))
    (let (first (filter same first)) (append first (filter (lambda (n) (not (member (string-downcase n) (map string-downcase first)))) all)))))

(def (license-text name owner email repo)
  (let* ((replace (lambda (s from to) (text-subst s from to))) (year (this-year))
         (all (lambda (names to) (map (cut cons <> to) names)))
         (words (cond
                 ((string=? name "0BSD") (append (all '("AUTHOR") owner) (all '("EMAIL") email) (all '("YEAR") year)))
                 (else
                  (append (all '("<name of author>" "<owner>" "[NAME]" "[name of copyright owner]" "[name of copyright holder]" "<COPYRIGHT HOLDERS>" "<copyright holders>" "<AUTHOR>" "<author's name or designee>"
                                 "[one or more legally recognised persons or entities offering the Work under the terms and conditions of this Licence]") owner)
                          (if (string=? name "BSD-4-Clause") (all '("COPYRIGHT HOLDER" "the organization") owner) [])
                          (all '("[EMAIL]") email) (all '("<program>" "<one line to give the program's name and a brief idea of what it does.>") repo) (all '("<year>" "[YEAR]" "{YEAR}" "[yyyy]" "[Year]" "[year]") year)))))
         (lines (string-split (option-text "license" name) #\newline)))
    (string-append*
     (map (lambda (l)
            (let (l (if (string-suffix? "\r" l) (substring l 0 (- (string-length l) 1)) l))
              (string-append (if (and (string=? name "0BSD") (not (text-at l "Copyright (C) YEAR by AUTHOR EMAIL"))) l (foldl (lambda (p l) (if (text-at l (car p)) (replace l (car p) (cdr p)) l)) l words)) "\n")))
          lines))))
(def (this-year) (substring (zoned-time (now) "+0000") 0 4))
(def (readme-text name words)               ; {Name}: what words has, else it stays
  (let (s (option-text "readme" name)) (foldl (lambda (p s) (text-subst s (string-append "{" (car p) "}") (cdr p))) s words)))

;;; Folders

(def (folder-of owner name) (string-append (repositories) "/" (string-downcase (hash-ref owner 'name)) "/" (string-downcase name) ".git"))
;; there, but no repository of the database knows it: only an administrator can say what is to become of it
(def (in-the-way? path) (and (with-catch false (lambda () (file-info path #f))) #t))
(def (remove-folder! path)                  ; and all in it; follows no link
  (let (i (with-catch false (lambda () (file-info path #f))))
    (cond ((not i)) ((eq? (file-info-type i) 'directory) (for-each (lambda (n) (remove-folder! (string-append path "/" n))) (folder-names path)) (delete-directory path)) (else (delete-file path)))))
;; proc is given the name of a folder that isn't there yet, on the repositories' own disk; what is left of it afterwards goes
(def (with-folder-aside proc)
  (let (path (string-append (repositories) "/.forgerbil-new-" (hex-encode (random-bytes 12))))
    (unwind-protect (proc path) (with-catch (lambda (e) (log-line "error: a folder could not be removed: " path)) (lambda () (remove-folder! path))))))
(def (surely! done what) (or done (error (string-append "git could not " what))))
(def (new-folder! path format branch)       ; like Forgejo's: without git's examples
  (create-directory path)
  (surely! (git-text path "init" "--quiet" "--bare" "--template=" (string-append "--object-format=" format)) "make a repository")
  (surely! (git-text path "symbolic-ref" "HEAD" (string-append "refs/heads/" branch)) "name its branch"))
(def (finish-folder! path shown?)
  (surely! (git-text path "update-server-info") "write its list of branches")
  (when shown? (call-with-output-file (string-append path "/git-daemon-export-ok") void)))
(def (shown? private? owner) (and (not private?) (eqv? (or (hash-ref owner 'visibility) 0) 0)))

;; the first commit: lines for update-index, over a tree or none
(def (first-commit! doer model path tree lines author branch) ; model: the number of the trust it will have
  (let* ((tree (with-index path (lambda (git)
                                  (when tree (surely! (git ["read-tree" tree] "") "read a tree"))
                                  (unless (null? lines) (unless (git ["update-index" "--add" "--replace" "-z" "--index-info"] (string-append* lines)) (fault! 'template "its files can't be kept by these names")))
                                  (string-trim (surely! (git ["write-tree"] "") "write a tree")))))
         (id (signed-as (signs-first? doer) (trust-model (hash (trust_model model))) author (lambda (by) (commit! path tree [] "Initial commit" author by)))))
    (surely! (git-text path "update-ref" (string-append "refs/heads/" branch) id) "make a branch")))
(def (file-line path name mode bytes)
  (string-append mode " " (string-trim (surely! (git-fed path ["hash-object" "-w" "--stdin"] bytes []) "keep a file")) "\t" name "\x0;"))

;;; Rows

(def (config-json . pairs) (go-json (list->vector pairs)))
(def (unit-text unit)                       ; how a part is set at first
  (def (on name) (setting-on? name #t))
  (case unit
    ((2) (config-json "EnableTimetracker" (on "service.DEFAULT_ENABLE_TIMETRACKING") "AllowOnlyContributorsToTrackTime" (on "service.DEFAULT_ALLOW_ONLY_CONTRIBUTORS_TO_TRACK_TIME") "EnableDependencies" (on "service.DEFAULT_ENABLE_DEPENDENCIES")))
    ((3) (config-json "IgnoreWhitespaceConflicts" #f "AllowMerge" #t "AllowRebase" #t "AllowRebaseMerge" #t "AllowSquash" #t "AllowFastForwardOnly" #t "AllowManualMerge" #f "AutodetectManualMerge" #f "AllowRebaseUpdate" #t "DefaultDeleteBranchAfterMerge" #f
                      "DefaultMergeStyle" (setting "repository.pull-request.DEFAULT_MERGE_STYLE" "merge") "DefaultUpdateStyle" (setting "repository.pull-request.DEFAULT_UPDATE_STYLE" "merge") "DefaultAllowMaintainerEdit" #f))
    (else #f)))
(def (first-units key usual)
  (let ((off (append [6 7] (units-off))) (own (unique (units-named key)))) (filter (lambda (u) (not (memv u off))) (if (null? own) usual own))))
(def (units-named key) (filter-map (lambda (n) (let (n (string-downcase (string-trim n))) (let (p (find (lambda (p) (string=? (cdr p) n)) unit-names)) (and p (car p))))) (string-split (setting (string-append "repository." key) "") #\,)))
(def (units-off) (append (units-named "DISABLED_REPO_UNITS") (if (setting-on? "packages.ENABLED" #t) [] [9]) (if (setting-on? "actions.ENABLED" #t) [] [10]))) ; nowhere on this server
(vector-set! switched-off 0 units-off)

;; the rows of a new repository, in a transaction (CreateRepositoryByExample). more: 'column value … => its row
(def (repo-rows! doer owner name units . more)
  (let* ((name-low (string-downcase name)) (at (now)))
    (when (value "SELECT id FROM repository WHERE owner_id = ? AND lower_name = ?" (id-of owner) name-low) (fault! 'exists name))
    (when (in-the-way? (folder-of owner name)) (fault! 'files name))
    (let* ((given (let loop ((l more)) (if (null? l) [] (cons (cons (car l) (cadr l)) (loop (cddr l))))))
           (all (map (lambda (p) (or (assq (car p) given) p))
                     `((owner_id . ,(id-of owner)) (owner_name . ,(hash-ref owner 'name)) (lower_name . ,name-low) (name . ,name) (description . "") (website . "") (original_service_type . 0) (original_url . "") (default_branch . "") (wiki_branch . "")
                       (num_watches . 0) (num_stars . 0) (num_forks . 0) (num_milestones . 0) (num_closed_milestones . 0) (num_projects . 0) (num_closed_projects . 0) (is_private . 0) (is_empty . 0) (is_archived . 0) (is_mirror . 0) (status . 0) (is_fork . 0) (fork_id . 0)
                       (is_template . 0) (template_id . 0) (size . 0) (git_size . 0) (lfs_size . 0) (is_fsck_enabled . 0) (close_issues_via_commit_in_any_branch . 0) (topics . "[]") (object_format_name . "sha1") (trust_model . 0) (avatar . "") (created_unix . ,at) (updated_unix . ,at) (archived_unix . 0))))
           (id (apply insert! "repository" (append-map* (lambda (p) [(car p) (cdr p)]) all))) (repo (repo-by-id id)) (private? (on? (hash-ref repo 'is_private))))
      (run! "DELETE FROM repo_redirect WHERE owner_id = ? AND lower_name = ?" (id-of owner) name-low)
      (for-each (lambda (u) (insert! "repo_unit" 'repo_id id 'type u 'config (unit-text u) 'created_unix at 'default_permissions 0)) units)
      (run! "UPDATE user SET last_repo_visibility = ?, num_repos = num_repos + 1, updated_unix = ? WHERE id = ?" (if private? 1 0) at (id-of owner))
      (if (organization? owner)
        (begin
          (for-each (cut give-repo! <> id) (rows "SELECT * FROM team WHERE org_id = ? AND includes_all_repositories = 1 ORDER BY CASE WHEN authorize = 4 THEN 0 ELSE 1 END, lower_name" (id-of owner)))
          (unless (or (on? (hash-ref doer 'is_admin)) (at-least? (mode-of doer id) 3)) ; who makes it can always look after it
            (insert! "collaboration" 'repo_id id 'user_id (id-of doer) 'mode 3 'created_unix at 'updated_unix at) (recalculate! id)))
        (recalculate! id))
      (watch-as-usual! (id-of doer) id)
      (copy-hooks! "repo_id = 0 AND owner_id = 0 AND is_system_webhook = 0" [] id #t)
      (repo-by-id id))))
;; all?: with the header they sign in by, sealed anew for its new number
(def (copy-hooks! condition values* id all?)
  (for-each
   (lambda (h)
     (let* ((of (cut hash-ref h <>)) (sealed (of 'header_authorization_encrypted)) (header (and all? (u8vector? sealed) (> (u8vector-length sealed) 0) (unseal (secret-key) "webhook" "header_authorization_encrypted" (id-of h) sealed)))
            (new (insert! "webhook" 'repo_id id 'owner_id (of 'owner_id) 'is_system_webhook 0 'url (of 'url) 'http_method (of 'http_method) 'content_type (of 'content_type) 'secret (of 'secret) 'events (of 'events) 'is_active (if (on? (of 'is_active)) 1 0)
                          'type (of 'type) 'meta (of 'meta) 'last_status 0 'header_authorization_encrypted #f 'created_unix (now) 'updated_unix (now))))
       (when header (run! "UPDATE webhook SET header_authorization_encrypted = ? WHERE id = ?" (seal (secret-key) "webhook" "header_authorization_encrypted" new header) new))))
   (apply rows (string-append "SELECT * FROM webhook WHERE " condition " ORDER BY id") values*)))

;; the rows and the folder together, or neither. write: (lambda () …) => the new row. => the row, as it is afterwards
(def (put-in-place! doer owner name aside write (new? #t)) ; new?: is it told in the feeds
  (let ((place (folder-of owner name)) (moved? #f) (size (folder-size aside)))
    (let (repo (with-catch
                (lambda (e) (when (and moved? (unsettled? e)) (log-line "error: look whether the database has this repository; if not, its folder has to go: " place) (set! moved? #f))
                            (when moved? (with-catch (lambda (_) (log-line "error: a folder without its repository was left: " place)) (lambda () (remove-folder! place)))) (raise e))
                (lambda ()
                  (in-transaction
                   (lambda ()
                     (let (repo (write))
                       (run! "UPDATE repository SET size = ? + coalesce(lfs_size, 0), git_size = ? WHERE id = ?" size size (id-of repo))
                       (when new? (feed! doer repo 'code 1 "" 0))
                       (let (folder (path-directory place)) (unless (file-exists? folder) (create-directory folder)))
                       (rename-file aside place) (set! moved? #t)
                       repo))))))
      (repo-by-id (id-of repo)))))
(def (branches-known! repo doer) (after-push repo doer) (repo-by-id (id-of repo)))

;;; A new one. given: a procedure, (given "name") => a text, #t or #f: description private template init gitignores license readme labels branch format trust

(def (make-repo! doer owner name given)
  (when (actions-user? doer) (fault! 'limit 0)) ; a workflow makes none
  (check-repo-name! name) (enough-room! owner "size:repos:all")
  (unless (or (on? (hash-ref doer 'is_admin)) (room-for-repo? owner)) (fault! 'limit (most-repos owner)))
  (let* ((of (lambda (k) (or (given k) ""))) (yes (lambda (k) (and (given k) #t))) (branch (if (string=? (of "branch") "") (usual-branch) (of "branch"))) (format (if (string=? (of "format") "") "sha1" (of "format"))) (private? (or (yes "private") (always-private?)))
         (labels (cond ((string=? (of "labels") "") []) ((member (of "labels") label-sets) (label-set (of "labels"))) (else (fault! 'option (of "labels"))))) (init? (yes "init")))
    (unless (branch-name? branch) (fault! 'option branch)) (unless (member format '("sha1" "sha256")) (fault! 'option format))
    (check-free! owner name)
    (with-folder-aside
     (lambda (aside)
       (new-folder! aside format branch)
       (when init?
         (let* ((row (hash (owner_name (hash-ref owner 'name)) (name name))) (who (identity owner)) (https (string-append (app-url) (hash-ref owner 'name) "/" name ".git"))
                (readme (readme-text (if (string=? (of "readme") "") "Default" (of "readme")) (list (cons "Name" name) (cons "Description" (of "description")) (cons "CloneURL.SSH" (ssh-link row)) (cons "CloneURL.HTTPS" https) (cons "OwnerName" (hash-ref owner 'name)))))
                (ignored (string-append* (map (lambda (n) (string-append "# ---> " n "\n" (option-text "gitignore" n) "\n")) (if (string=? (of "gitignores") "") [] (once-each (string-split (of "gitignores") #\,))))))
                (license (if (string=? (of "license") "") "" (license-text (of "license") (hash-ref owner 'name) (cdr who) name))) (line (lambda (file s) (if (string=? s "") [] [(file-line aside file "100644" (string->utf8 s))]))))
           (first-commit! doer (trust-number (of "trust")) aside #f (append [(file-line aside "README.md" "100644" (string->utf8 readme))] (line ".gitignore" ignored) (line "LICENSE" license)) (identity doer) branch)))
       (finish-folder! aside (shown? private? owner))
       (let (repo (put-in-place! doer owner name aside
                    (lambda ()
                      (let (repo (repo-rows! doer owner name (first-units "DEFAULT_REPO_UNITS" '(1 2 3 4 5 8 9 10)) 'description (of "description") 'is_private (if private? 1 0) 'is_empty (if init? 0 1) 'is_template (if (yes "template") 1 0) 'default_branch branch 'wiki_branch (usual-branch)
                                             'is_fsck_enabled 1 'close_issues_via_commit_in_any_branch (if (setting-on? "repository.DEFAULT_CLOSE_ISSUES_VIA_COMMITS_IN_ANY_BRANCH" #f) 1 0) 'object_format_name format 'trust_model (trust-number (of "trust"))))
                        (for-each (lambda (l) (with ([name colour words exclusive?] l) (new-label! repo name words colour exclusive?))) labels)
                        repo))))
         (announced! doer (if init? (branches-known! repo doer) repo)))))))
(def (once-each l) (let (seen (make-hash-table-string)) (filter (lambda (s) (and (not (hash-get seen s)) (begin (hash-put! seen s #t) #t))) l))) ; a form may name one a million times
(def (announced! doer repo) (tell! doer repo 'repository "created") repo)
(def (check-free! owner name)               ; before the work; the transaction looks again
  (when (repo-by-name owner name) (fault! 'exists name)) (when (in-the-way? (folder-of owner name)) (fault! 'files name)))
(def (trust-number s) (let (p (assoc (string-downcase (string-trim s)) '(("committer" . 1) ("collaborator" . 2) ("collaboratorcommitter" . 3)))) (if p (cdr p) 0)))

;;; From a template. given: description private branch, and what to take along: content topics hooks webhooks avatar labels protected

(def (make-from-template! doer owner name template given)
  (when (actions-user? doer) (fault! 'limit 0)) ; a workflow makes none
  ;; whoever reads a template may copy what they can read. Its webhooks have addresses and secrets in them that open other doors, its
  ;; git hooks run on this machine with what is pushed to the copy: for its administrators
  (let* ((mode (mode-of doer (id-of template))) (runs-it? (at-least? mode 3)))
    (when (and (given "webhooks") (not runs-it?)) (fault! 'template "only its administrators can take its webhooks along"))
    (when (and (given "hooks") (not (or runs-it? (may-edit-hooks? doer)))) (fault! 'template "only its administrators can take its git hooks along"))
    (when (and (given "labels") (not (or runs-it? (can? mode template 2 1) (can? mode template 3 1)))) (fault! 'template "you can't see its labels")))
  (enough-room! owner "size:repos:all")
  (check-repo-name! name)
  (unless (or (on? (hash-ref doer 'is_admin)) (room-for-repo? owner)) (fault! 'limit (most-repos owner)))
  (let* ((of (lambda (k) (or (given k) ""))) (directory (repo-path template)) (home (text (hash-ref template 'default_branch))) (branch (if (string=? (string-trim (of "branch")) "") home (of "branch"))) (format (text (hash-ref template 'object_format_name)))
         (private? (or (and (given "private") #t) (always-private?))) (start (and (given "content") (not (on? (hash-ref template 'is_empty))) (branch-commit directory home))))
    (unless (branch-name? branch) (fault! 'option branch))
    (check-free! owner name)
    (with-folder-aside
     (lambda (aside)
       (new-folder! aside (if (string=? format "") "sha1" format) branch)
       (when start                          ; the template's objects are lent while the commit is made, then those it needs are copied
         (parameterize ((more-environment (cons (string-append "GIT_ALTERNATE_OBJECT_DIRECTORIES=" (absolute directory) "/objects") (more-environment))))
           (first-commit! owner (or (hash-ref template 'trust_model) 0) aside (commit-tree (read-commit directory start)) (template-lines aside directory start (template-words owner name (of "description") template)) (identity owner) branch)
           (surely! (git-text aside "repack" "-a" "-d" "-q") "copy the template's files")))
       (when (given "hooks") (copy-git-hooks! directory aside))
       (finish-folder! aside (shown? private? owner))
       (let (repo (put-in-place! doer owner name aside
                    (lambda ()
                      (let* ((repo (repo-rows! doer owner name (first-units "DEFAULT_REPO_UNITS" '(1 2 3 4 5 8 9 10)) 'description (of "description") 'is_private (if private? 1 0) 'is_empty (if start 0 1) 'default_branch (if (or start (not (string=? (of "branch") ""))) branch "")
                                                   'is_fsck_enabled (if (on? (hash-ref template 'is_fsck_enabled)) 1 0) 'template_id (id-of template) 'trust_model (or (hash-ref template 'trust_model) 0) 'object_format_name (if (string=? format "") "sha1" format)))
                             (id (id-of repo)) (from (id-of template)))
                        (when start (copy-lfs! from id))
                        (when (given "topics") (copy-topics! from id))
                        (when (given "webhooks") (copy-hooks! "repo_id = ?" [from] id #f))
                        (when (given "avatar") (copy-picture! template id))
                        (when (given "labels") (for-each (lambda (l) (new-label! repo (hash-ref l 'name) (text (hash-ref l 'description)) (hash-ref l 'color) (on? (hash-ref l 'exclusive)))) (rows "SELECT * FROM label WHERE repo_id = ? ORDER BY name" from)))
                        (when (given "protected") (copy-rows! "protected_branch" from id) (unless (at-least? (mode-of doer from) 3) (forget-lists! id)))
                        repo))))
         (announced! doer (if start (branches-known! repo doer) repo)))))))
(def (forget-lists! id)                     ; who was named by the rules isn't told to who couldn't see them
  (run! (string-append "UPDATE protected_branch SET " (joined (map (cut string-append <> " = ?") '("whitelist_user_i_ds" "whitelist_team_i_ds" "merge_whitelist_user_i_ds" "merge_whitelist_team_i_ds" "approvals_whitelist_user_i_ds" "approvals_whitelist_team_i_ds")) ", ") " WHERE repo_id = ?") "[]" "[]" "[]" "[]" "[]" "[]" id))
(def (absolute path) (path-expand path))
(def (template-words owner name description template)
  (let* ((there (string-split (zoned-time (now) "+0000") #\-)) (month (cadr there)) (day (substring (caddr there) 0 2)) (link (lambda (o n) (string-append "/" (path-escape o) "/" (path-escape n)))) (https (lambda (o n) (string-append (app-url) (path-escape o) "/" (path-escape n) ".git")))
         (ssh (lambda (o n) (ssh-link (hash (owner_name o) (name n))))) (o (hash-ref owner 'name)) (to (hash-ref template 'owner_name)) (tn (hash-ref template 'name))
         (english (vector-ref '#("January" "February" "March" "April" "May" "June" "July" "August" "September" "October" "November" "December") (- (string->number month) 1))))
    (append [(cons "YEAR" (car there)) (cons "MONTH" month) (cons "DAY" day) (cons "REPO_DESCRIPTION" description) (cons "TEMPLATE_DESCRIPTION" (text (hash-ref template 'description))) (cons "REPO_LINK" (link o name)) (cons "TEMPLATE_LINK" (link to tn))
             (cons "REPO_HTTPS_URL" (https o name)) (cons "TEMPLATE_HTTPS_URL" (https to tn)) (cons "REPO_SSH_URL" (ssh o name)) (cons "TEMPLATE_SSH_URL" (ssh to tn))]
            (name-forms "MONTH_ENGLISH" english) (name-forms "REPO_NAME" name) (name-forms "TEMPLATE_NAME" tn) (name-forms "REPO_OWNER" o) (name-forms "TEMPLATE_OWNER" to))))
;; what of the template's tree becomes something else: .forgejo/template (or .gitea/template) goes, and the files its patterns name are
;; filled in, their contents and their names. A link stays as it is, and no name leads out of the repository or into .git.
(def (template-lines aside directory start words)
  (let* ((e (ormap (lambda (folder) (let (e (entry-at directory start [folder "template"])) (and e (equal? (entry-type e) "blob") (not (equal? (entry-mode e) "120000")) (cons folder e)))) '(".forgejo" ".gitea"))))
    (if (not e) []
      (let* ((nothing (make-string (string-length start) #\0)) (gone (lambda (path) (string-append "0 " nothing "\t" path "\x0;"))) (own (string-append (car e) "/template"))
             (patterns (filter-map (lambda (l) (let (l (string-trim l)) (and (not (string=? l "")) (not (string-prefix? "#" l)) (glob l "/")))) (string-split (text-of (blob directory (cdr e))) #\newline)))
             (bytes-text (lambda (b) (list->string (map integer->char (u8vector->list b))))) (byte-words (map (lambda (p) (cons (car p) (bytes-text (string->utf8 (cdr p))))) words)) (safe-words (map (lambda (p) (cons (car p) (file-name-safe (cdr p)))) words)))
        (cons (gone own)
              (if (null? patterns) []
                (append-map*
                 (lambda (l)
                   (let* ((m (rx-find "^([0-7]+) ([a-z]+) ([0-9a-f]+)\t((?:.|\n)*)$" l)) (path (and m (list-ref m 4))))
                     (if (not (and m (string=? (caddr m) "blob") (not (string=? (cadr m) "120000")) (not (string=? path own)) (ormap (lambda (fits?) (fits? path)) patterns))) []
                       (let* ((old (git-bytes directory "cat-file" "blob" (cadddr m))) (new (list->u8vector (map char->integer (string->list (expand (bytes-text old) byte-words))))) (to (clean-file-name (expand path safe-words))))
                         (append (if (equal? to path) [] [(gone path)]) (if to [(file-line aside to (cadr m) new)] []))))))
                 (split-nul (text-of (or (git-bytes directory "ls-tree" "-r" "-z" "--full-tree" start) (u8vector)))))))))))

(def (copy-topics! from id)
  (for-each (lambda (r) (insert! "repo_topic" 'repo_id id 'topic_id (hash-ref r 'topic_id)) (run! "UPDATE topic SET repo_count = repo_count + 1, updated_unix = ? WHERE id = ?" (now) (hash-ref r 'topic_id))) (rows "SELECT topic_id FROM repo_topic WHERE repo_id = ? ORDER BY topic_id" from))
  (run! "UPDATE repository SET topics = ? WHERE id = ?" (go-json (map (cut hash-ref <> 'name) (rows "SELECT topic.name FROM topic JOIN repo_topic ON repo_topic.topic_id = topic.id WHERE repo_topic.repo_id = ? ORDER BY topic.name" id))) id))
(def (copy-picture! template id)            ; pictures are kept by what they are and whose
  (let* ((name (text (hash-ref template 'avatar)))
         (copy! (lambda () (let (bytes (kept-whole "repo-avatars" name)) (when bytes (let (new (picture-name id bytes)) (keep-whole! "repo-avatars" new bytes) (run! "UPDATE repository SET avatar = ? WHERE id = ?" new id)))))))
    (when (rx-find "^[0-9a-f-]+$" name)     ; S3 isn't asked before the transaction is over
      (if (away? "repo-avatars") (after-commit! (lambda () (with-catch (lambda (e) (log-line "error: a picture couldn't be copied: " (trouble-words e))) copy!))) (copy!)))))
(def (picture-name id bytes) (hex-encode (sha256 (u8vector-append (string->utf8 (string-append (number->string id) "-")) bytes))))
(def (copy-rows! table from id)             ; the same for another repository
  (for-each
   (lambda (r)
     (apply insert! table (append-map* (lambda (p) (let ((k (car p)) (v (cdr p))) (case k ((id) []) ((repo_id) [k id]) ((created_unix updated_unix) [k (now)]) (else [k (if (boolean? v) (and v 1) v)])))) (hash->list r))))
   (rows (string-append "SELECT * FROM " table " WHERE repo_id = ? ORDER BY id") from)))

;;; Forks

(def (fork-of owner repo) (row "SELECT * FROM repository WHERE fork_id = ? AND owner_id = ? LIMIT 1" (id-of repo) (id-of owner)))
(def (origins repo) (let loop ((r repo) (n 0)) (if (or (not r) (= n 50)) [] (cons r (loop (and (on? (hash-ref r 'is_fork)) (repo-by-id (hash-ref r 'fork_id))) (+ n 1)))))) ; itself, what it is a fork of, and so on
(def (make-fork! doer owner base name description only-branch)
  (when (actions-user? doer) (fault! 'limit 0)) ; a workflow makes none
  (enough-room! owner "size:repos:all")
  (check-repo-name! name)
  (unless (or (on? (hash-ref doer 'is_admin)) (room-for-fork? owner)) (fault! 'limit (most-repos owner)))
  (let (had (fork-of owner base)) (when had (fault! 'forked (hash-ref had 'name))))
  (check-free! owner name)
  (let* ((directory (absolute (repo-path base))) (base-owner (user-by-id (hash-ref base 'owner_id))) (private? (or (on? (hash-ref base 'is_private)) (eqv? (hash-ref base-owner 'visibility) 2))) (one? (not (string=? only-branch ""))) (branch (if one? only-branch (text (hash-ref base 'default_branch)))))
    (when (and one? (not (and (branch-name? branch) (branch-commit directory branch)))) (fault! 'option branch))
    (with-folder-aside
     (lambda (aside)
       (surely! (apply git-text (absolute (repositories)) (append ["clone" "--quiet" "--bare"] (if one? ["--single-branch" "--branch" branch] []) ["--" directory (absolute aside)])) "copy the repository")
       (finish-folder! aside (shown? private? owner))
       (let (repo (put-in-place! doer owner name aside
                    (lambda ()
                      (let (had (fork-of owner base)) (when had (fault! 'forked (hash-ref had 'name))))
                      (let* ((repo (repo-rows! doer owner name (first-units "DEFAULT_FORK_REPO_UNITS" '(1 3)) 'description description 'is_private (if private? 1 0) 'is_empty (if (on? (hash-ref base 'is_empty)) 1 0) 'default_branch branch 'is_fork 1 'fork_id (id-of base) 'object_format_name (text (hash-ref base 'object_format_name)))))
                        (run! "UPDATE repository SET num_forks = num_forks + 1 WHERE id = ?" (id-of base))
                        (copy-rows! "language_stat" (id-of base) (id-of repo)) (copy-lfs! (id-of base) (id-of repo))
                        repo))))
         (let (repo (branches-known! repo doer))
           (tags-known! repo) (tell! doer base 'fork repo) (if (eqv? (hash-ref owner 'type) 1) (announced! doer repo) repo)))))))
(def (tags-known! repo)                     ; a row for each tag, as after a push, but nobody is told
  (let* ((directory (repo-path repo)) (refs (all-refs directory)) (there (map (cut hash-ref <> 'tag_name) (rows "SELECT tag_name FROM release WHERE repo_id = ?" (hash-ref repo 'id)))))
    (in-transaction
     (lambda ()
       (for-each
        (lambda (name)
          (let* ((ref (string-append "refs/tags/" name)) (id (ref-commit refs ref)))
            (when (read-commit directory id) (let-values (((words author at count _) (tag-facts directory ref id))) (tag-row! repo name author "" id count words at)))))
        (filter (lambda (n) (not (member n there))) (list-sort string<? (ref-names refs "refs/tags/"))))))))

;;; Made by pushing to it ([repository] ENABLE_PUSH_CREATE_USER, ENABLE_PUSH_CREATE_ORG)

;; => what makes it, or #f: doer may not, or it is switched off. whole?: does the token reach everything of theirs?
(def (push-maker doer owner name whole?)
  (let (org? (organization? owner))
    (and whole? doer (> (id-of doer) 0) (not (actions-user? doer)) (repo-name? name) (setting-on? (if org? "repository.ENABLE_PUSH_CREATE_ORG" "repository.ENABLE_PUSH_CREATE_USER") #f)
         (or (on? (hash-ref doer 'is_admin)) (if org? (makes-repos-in? doer owner) (eqv? (id-of doer) (id-of owner))))
         (lambda ()                         ; => is it there now
           (try-making (lambda () (make-repo! doer owner name (lambda (k) (and (string=? k "private") (setting-on? "repository.DEFAULT_PUSH_CREATE_PRIVATE" #t)))) (log-line "repository made by a push: " (hash-ref owner 'name) "/" name) #t)
                       (lambda (kind _) (log-line "warning: a push can't make " (hash-ref owner 'name) "/" name ": " (symbol->string kind)) #f))))))
;; what git is told of a repository that will only be there when it sends something
(def (nothing-yet answer) (with-folder-aside (lambda (aside) (new-folder! aside "sha1" (usual-branch)) (answer aside))))
(set-push-maker! push-maker nothing-yet)
