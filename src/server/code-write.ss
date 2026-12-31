;;; code-write.ss: what changes a repository's code from here: files, branches, tags (services/repository/files/update.go,
;;; branch.go, services/release/release.go). Commits are made of git's objects in the bare repository, with an index of
;;; their own in /tmp; then the branch moves, if it is still where it was. Callers check who may.
(import (only-in "places" in-scratch) (only-in "lfs" lfs-on? into-lfs! pointed-to lock-on) :std/string/misc "../text/patterns" :std/encoding/hex (only-in :std/crypto/random random-bytes)
        "../template/value" "settings" "locale" "helpers" "db" "events" "git" "model" "protection" "web" "repo" "issues" "issue-write" "pulls" "pushes" "holding" "merges" "will-sign" (only-in "signatures" trust-model))
(export #t)

;; a name git takes for a branch ("heads") or a tag ("tags")
(def (good-ref? directory kind name)
  (and (ref-name? name) (not (string-prefix? "-" name)) (not (and (string=? kind "heads") (string=? name "HEAD"))) (not (string-index name #\nul)) (git-text directory "check-ref-format" (string-append "refs/" kind "/" name)) #t))

;;; Files

;; operation: create, update or delete; from: where it was, or #f; sha: what it was, or #f; bytes: what it is to hold
(defstruct file-change (operation path from sha bytes) final: #t)

;; "/a/./b/../c" => "a/c"; #f: nothing left, or git's own folder
(def (clean-file-name s)
  (let loop ((l (string-split s #\/)) (out []))
    (cond ((null? l) (and (pair? out) (not (ormap (lambda (n) (string-ci=? n ".git")) out)) (not (string-index s #\nul)) (joined (reverse out) "/")))
          ((member (car l) '("" ".")) (loop (cdr l) out)) ((string=? (car l) "..") #f) (else (loop (cdr l) (cons (car l) out))))))

;; (name . address) for a commit: who asks for it unless they name someone (GetAuthorAndCommitterUsers). asked: (name . address)
(def (named-identity u asked)
  (let ((name (string-trim (rx-replace* "[<>[:cntrl:]]" (car asked) ""))) (address (rx-replace* "[<>[:cntrl:]]" (cdr asked) "")))
    (cond ((string=? address "") #f) ((string-ci=? address (text (hash-ref u 'email))) (cons (if (string=? name "") (car (identity u)) name) (hash-ref u 'email)))
          (else (cons (if (string=? name "") (string-append "user-" (number->string (id-of u))) name) address)))))

(def (with-index directory proc)            ; proc: (lambda (git) …), git: a command and its input, with an index of its own; a third: the folder it runs in
  (let (path (in-scratch "forgerbil-index-"))
    (unwind-protect (proc (lambda (arguments input (folder directory)) (git-fed folder arguments input [(string-append "GIT_INDEX_FILE=" path) (string-append "GIT_DIR=" directory)])))
      (for-each (lambda (p) (when (file-exists? p) (delete-file p))) [path (string-append path ".lock")]))))
;; Only with --index, and from an empty folder, git merges a patch into what has changed since (-3); inside the repository it says the index doesn't match
(def (git-applied git patch)
  (let (folder (in-scratch "forgerbil-empty-"))
    (create-directory folder)
    (unwind-protect (git ["apply" "--index" "--cached" "--recount" "--ignore-whitespace" "--whitespace=fix" "--binary" "-3"] patch folder)
      (with-catch void (lambda () (empty-out! folder)))))) ; where a patch doesn't fit git leaves the file there, with the marks of both sides
(def (empty-out! path)                      ; follows no link
  (if (eq? (file-info-type (file-info path #f)) 'directory)
    (begin (for-each (lambda (n) (empty-out! (string-append path "/" n))) (directory-files [path: path ignore-hidden: 'dot-and-dot-dot])) (delete-directory path)) (delete-file path)))

;; Makes one commit of all changes, on branch, or on new-branch from there. author, committer: identities; the times: "seconds +0100".
;; => (values its id, the files' clean names), or (values #f [why words]), why: gone branch-there path missing there sha no-sha protected locked moved
(def (write-files! u repo changes branch new-branch message author committer author-at committer-at signoff? force?)
  (let/cc return
    (def (fail why . words) (return #f [why (string-concatenate words)]))
    (let* ((directory (repo-path repo)) (branch (if (string=? branch "") (text (hash-ref repo 'default_branch)) branch)) (new-branch (if (string=? new-branch "") branch new-branch)) (same? (string=? branch new-branch)) (empty? (on? (hash-ref repo 'is_empty)))
           (old (branch-commit directory branch)) (there (if same? old (branch-commit directory new-branch))) (root (and old (commit-tree (read-commit directory old)))) (names-of (lambda (path) (string-split path #\/))) (at (lambda (path) (and root (entry-at directory root (names-of path)))))
           (changes (map (lambda (c)
                           (let* ((clean (lambda (s) (or (clean-file-name s) (fail 'path "path contains a malformed path component [path: " s "]")))) (path (clean (file-change-path c))))
                             (make-file-change (file-change-operation c) path (if (file-change-from c) (clean (file-change-from c)) path) (file-change-sha c) (file-change-bytes c))))
                         changes)))
      (unless (or old empty?) (fail 'gone "branch does not exist [name: " branch "]"))
      (unless same?
        (unless (good-ref? directory "heads" new-branch) (fail 'path "not a name for a branch: " new-branch))
        (when (and there (not force?)) (fail 'branch-there "branch already exists [name: " new-branch "]")))
      (when (and (not old) (ormap (lambda (c) (string=? (file-change-operation c) "delete")) changes)) (fail 'gone "branch does not exist [name: " branch "]"))
      (let (rule (rule-for (id-of repo) new-branch)) ; the same is asked of the commit below; here it is said by file
        (when rule
          (let ((mine? (may-push? u repo rule)) (free (file-patterns rule 'unprotected_file_patterns)) (kept (file-patterns rule 'protected_file_patterns)))
            (for-each (lambda (path)
                        (unless (or mine? (fits-one? free path)) (fail 'protected "user cannot commit to repo [user: " (hash-ref u 'lower_name) "]"))
                        (when (fits-one? kept path) (fail 'protected "file path is protected and can not be changed [path: " path "]")))
                      (append-map* (lambda (c) (if (string=? (file-change-path c) (file-change-from c)) [(file-change-path c)] [(file-change-from c) (file-change-path c)])) changes)))))
      (for-each (lambda (c) (not-locked! u repo fail (file-change-path c)) (not-locked! u repo fail (file-change-from c))) changes)
      (when old (for-each (cut check-change at names-of same? fail <>) changes))
      (let* ((nothing (make-string (if old (string-length old) (if (equal? (hash-ref repo 'object_format_name) "sha256") 64 40)) #\0))
             (entries
              (let loop ((l changes) (made []) (out []))
                (if (null? l) (reverse out)
                  (let* ((c (car l)) (path (file-change-path c)) (from (file-change-from c)) (was (at from)) (drop (lambda (p) (string-append "0 " nothing "\t" p "\x0;"))))
                    (if (string=? (file-change-operation c) "delete") (loop (cdr l) (filter (lambda (p) (not (string=? p path))) made) (cons (drop path) out))
                      (let* ((create? (string=? (file-change-operation c) "create")) (bytes (file-change-bytes c)) (bytes (if (and (not (and (u8vector? bytes) (pointed-to (id-of repo) bytes))) (in-lfs? directory root path)) (string->utf8 (or (into-lfs! (id-of repo) directory (if (pair? bytes) (cadr bytes) bytes)) (fail 'path "this file is larger than files in LFS may be here [path: " path "]"))) bytes)) (id (if (pair? bytes) (cadr bytes) (string-trim (or (git-fed directory ["hash-object" "-w" "--stdin"] bytes []) (error "git could not keep a file")))))
                             (line (string-append (if (and was (not create?)) (entry-mode was) "100644") " " id "\t" path "\x0;")) (moved? (and was (not (string=? from path)) (not (equal? (entry-type was) "tree")))))
                        (when (and create? (member path made)) (fail 'there "repository file already exists [path: " path "]"))
                        (loop (cdr l) (cons path made) (cons line (if moved? (cons (drop from) out) out)))))))))
             (tree (with-index directory
                     (lambda (git)
                       (unless (or (not root) (git ["read-tree" root] "")) (error "git could not read a tree"))
                       (unless (git ["update-index" "--add" "-z" "--index-info"] (string-concatenate entries)) (fail 'path "git can't keep files by these names."))
                       (string-trim (or (git ["write-tree"] "") (error "git could not write a tree"))))))
             (_ (for-each (lambda (c) (unless (or (string=? (file-change-operation c) "delete") (entry-at directory tree (names-of (file-change-path c)))) (fail 'path "git doesn't keep a file by this name [path: " (file-change-path c) "]"))) changes)) ; it passes over what other systems take for .git
             (id (changed! u repo directory tree old message author committer author-at committer-at signoff?)))
        (let (why (change-refusal u repo new-branch there id)) (when why (fail 'protected why)))
        (unless (move-branch! u repo new-branch there id) (fail 'moved "The branch " new-branch " can't be moved: it changed meanwhile, or another has a name in its way."))
        (values id (map file-change-path changes))))))
;; the commit of a change made here, signed by this server where its rules say so; who committed it is then named below, if that wasn't the author
(def (changed! u repo directory tree old message author committer author-at committer-at signoff?)
  (let (model (trust-model repo))
    (signed-as (signs-change? u directory old) model committer
      (lambda (by)
        (let ((ours? (not (eq? by committer))) (person (lambda (p) (string-append (car p) " <" (cdr p) ">"))))
          (new-commit! directory tree (if old [old] [])
            (string-append (string-trim message) "\n" (if (and ours? (not (equal? author committer))) (string-append "\nCo-authored-by: " (person committer) "\nCo-committed-by: " (person committer) "\n") "")
              (if signoff? (string-append "\nSigned-off-by: " (person by)) ""))
            author by author-at committer-at))))))
;; A patch made a commit on branch, or on new-branch from there. What it changes is only known afterwards, so a rule is asked of the commit
;; => (values its id #f), or (values #f [why words]); why: as above, or patch: it doesn't fit
(def (apply-patch! u repo patch branch new-branch message author committer author-at committer-at signoff? force?)
  (let/cc return
    (def (fail why . words) (return #f [why (string-concatenate words)]))
    (let* ((directory (repo-path repo)) (branch (if (string=? branch "") (text (hash-ref repo 'default_branch)) branch)) (new-branch (if (string=? new-branch "") branch new-branch)) (same? (string=? branch new-branch))
           (old (or (branch-commit directory branch) (fail 'gone "branch does not exist [name: " branch "]"))) (there (if same? old (branch-commit directory new-branch))) (root (commit-tree (read-commit directory old))))
      (unless same?
        (unless (good-ref? directory "heads" new-branch) (fail 'path "not a name for a branch: " new-branch))
        (when (and there (not force?)) (fail 'branch-there "branch already exists [name: " new-branch "]")))
      (let* ((tree (with-index directory
                     (lambda (git)
                       (unless (git ["read-tree" root] "") (error "git could not read a tree"))
                       (unless (git-applied git patch) (fail 'patch "The patch doesn't fit."))
                       (string-trim (or (git ["write-tree"] "") (fail 'patch "The patch doesn't fit."))))))
             (id (changed! u repo directory tree old message author committer author-at committer-at signoff?)))
        (let (why (change-refusal u repo new-branch there id)) (when why (fail 'protected why)))
        (unless (move-branch! u repo new-branch there id) (fail 'moved "The branch " new-branch " can't be moved: it changed meanwhile, or another has a name in its way."))
        (values id #f)))))
;; What a commit changed made again on branch, or taken back there (against its first parent): as apply-patch!
(def (pick! u repo commit revert? branch new-branch message author committer author-at committer-at signoff? force?)
  (let/cc return
    (def (fail why . words) (return #f [why (string-concatenate words)]))
    (let* ((directory (repo-path repo)) (same? (string=? branch new-branch)) (old (or (branch-commit directory branch) (fail 'gone "branch does not exist [name: " branch "]"))) (there (if same? old (branch-commit directory new-branch)))
           (parents (commit-parents (read-commit directory commit))) (parent (if (pair? parents) (car parents) (string-trim (or (git-fed directory ["hash-object" "-w" "-t" "tree" "--stdin"] (u8vector) []) (error "git could not keep an empty tree"))))))
      (unless same?
        (unless (good-ref? directory "heads" new-branch) (fail 'path "not a name for a branch: " new-branch))
        (when (and there (not force?)) (fail 'branch-there "branch already exists [name: " new-branch "]")))
      (let-values (((tree files words) (if revert? (merged-tree directory old parent commit) (merged-tree directory old commit parent))))
        (unless tree (fail 'patch (if (pair? files) (string-append "conflicts in " (car files)) "it doesn't fit")))
        (let* ((id (changed! u repo directory tree old message author committer author-at committer-at signoff?)))
          (let (why (change-refusal u repo new-branch there id)) (when why (fail 'protected why)))
          (unless (move-branch! u repo new-branch there id) (fail 'moved "The branch " new-branch " can't be moved: it changed meanwhile, or another has a name in its way."))
          (values id #f))))))
;; a fork's branch moved on to where the same one is in what it was made from; fork-state (repo.ss) has said that it may. => #t, a text (what a rule says) or moved
(def (sync-fork! u repo branch)
  (holding [(repo-path repo)]
    (lambda ()
      (let* ((directory (repo-path repo)) (base (row "SELECT * FROM repository WHERE id = ?" (hash-ref repo 'fork_id))) (there (and base (repo-path base))) (old (branch-commit directory branch)) (new (and there (branch-commit there branch))))
        (cond ((not (and old new (git-text directory "fetch" "--no-tags" "--no-write-fetch-head" "--quiet" "--end-of-options" there (string-append "refs/heads/" branch)) (equal? (merge-base directory old new) old))) 'moved)
              ((change-refusal u repo branch old new) => values) ((move-branch! u repo branch old new) #t) (else 'moved))))))
;; may it be done to what is there? (handleCheckErrors)
(def (check-change at names-of same? fail c)
  (let* ((operation (file-change-operation c)) (path (file-change-path c)) (from (file-change-from c)) (sha (file-change-sha c)))
    (unless (string=? operation "create")
      (let (was (at from))
        (unless (and was (not (equal? (entry-type was) "tree"))) (fail 'missing "repository file does not exist [path: " from "]"))
        (cond (sha (unless (string=? sha (entry-id was)) (fail 'sha "sha does not match [given: " sha ", expected: " (entry-id was) "]")))
              (same? (fail 'no-sha "a SHA or commit ID must be proved when updating a file")))))
    (unless (string=? operation "delete")
      (let loop ((l (names-of path)) (before ""))
        (let* ((here (string-append before (car l))) (e (at here)))
          (when e
            (cond
             ((pair? (cdr l)) (unless (equal? (entry-type e) "tree") (fail 'path "a file exists where you’re trying to create a subdirectory [path: " here "]")) (loop (cdr l) (string-append here "/")))
             ((equal? (entry-mode e) "120000") (fail 'path "a symbolic link exists where you’re trying to create a subdirectory [path: " here "]"))
             ((equal? (entry-type e) "tree") (fail 'path "a directory exists where you’re trying to create a file [path: " here "]"))
             ((or (string=? operation "create") (not (string=? from path))) (fail 'there "repository file already exists [path: " path "]")))))))))
(def (in-lfs? directory root path)           ; does .gitattributes there want it in LFS
  (and root (lfs-on?) (let (s (git-text directory "check-attr" (string-append "--source=" root) "filter" "--" path)) (and s (string-suffix? ": lfs\n" s)))))
(def (not-locked! u repo fail path)          ; Forgejo looks at uploads only
  (let (l (lock-on (id-of repo) path)) (when (and l (not (eqv? (hash-ref l 'owner_id) (id-of u)))) (let (who (user-by-id (hash-ref l 'owner_id))) (fail 'locked "File is lfs locked [locked by: " (if who (hash-ref who 'name) "Ghost") ", path: " path "]")))))

;;; Branches

;; what keeps a new branch from this name: branch, tag, near (one is a folder of the other) or name; or #f
(def (branch-in-the-way directory name)
  (let (refs (all-refs directory))
    (cond ((not (good-ref? directory "heads" name)) 'name)
          ((assoc (string-append "refs/heads/" name) refs) 'branch)
          ((ormap (lambda (b) (or (string-prefix? (string-append name "/") b) (string-prefix? (string-append b "/") name))) (ref-names refs "refs/heads/")) 'near)
          ((assoc (string-append "refs/tags/" name) refs) 'tag) (else #f))))
;; => #t, or why not: those, moved, or a text: what a rule says
(def (create-branch! u repo name id)
  (cond ((branch-in-the-way (repo-path repo) name)) ((change-refusal u repo name #f id)) ((move-branch! u repo name #f id) #t) (else 'moved)))
;; may the branch have the new name: a rule for the old one's name goes with it, one with a pattern keeps it. admin?: of the repository. => why not, or #f
(def (rename-refusal u repo from to admin?)
  (let ((named (rule-called (id-of repo) from)) (home? (string=? from (text (hash-ref repo 'default_branch)))) (there (rule-for (id-of repo) to)))
    (cond ((and home? (not admin?)) "only repository admins can rename the default branch") ((and named (not admin?)) "only repository admins can rename a protected branch")
          ((and there (not (may-push? u repo there))) (string-append "not allowed to push to protected branch " to))
          ((and (not named) (rule-for (id-of repo) from)) "branch protected") ((and named (rule-called (id-of repo) to)) (string-append "there is a rule for " to " already")) (else #f))))
;; => #t, or why not: there, gone, name, failed, or a text: what a rule says
(def (rename-branch! u seen from to admin?)
  (holding [(repo-path seen)]               ; first, then it is looked at as it is now: its default branch may be another
    (lambda ()
      (let* ((repo (repo-by-id (id-of seen))) (directory (repo-path seen)) (id (id-of seen)) (here? (and repo (string=? (repo-path repo) directory))) (here (and here? (branch-commit directory from))) (home? (and repo (string=? from (text (hash-ref repo 'default_branch))))) (renamed? #f))
        (cond
         ((not here?) 'gone) ((or (string=? from to) (branch-commit directory to)) 'there) ((not here) 'gone) ((not (good-ref? directory "heads" to)) 'name) ((rename-refusal u repo from to admin?) => values)
         (else
          (with-catch
           (lambda (e)
             (when renamed?                 ; git doesn't go back with the rows
               (if (unsettled? e) (log-line "error: look whether the database has the branch " from " of " (repo-link repo) " as " to ". If not, it has to be renamed back by hand")
                 (with-catch (lambda (_) (log-line "error: the branch " to " of " (repo-link repo) " couldn't be named " from " again, as the database has it"))
                   (lambda () (unless (git-text directory "branch" "-m" "--" to from) (error "git refuses")) (when home? (git-text directory "symbolic-ref" "HEAD" (string-append "refs/heads/" from)))))))
             (if (eq? e 'failed) 'failed (raise e)))
           (lambda ()
             (in-transaction
              (lambda ()
                (run! "DELETE FROM branch WHERE repo_id = ? AND name = ? AND is_deleted = 1" id to)
                (run! "UPDATE branch SET name = ?, updated_unix = ? WHERE repo_id = ? AND name = ?" to (now) id from)
                (when home? (run! "UPDATE repository SET default_branch = ?, updated_unix = ? WHERE id = ?" to (now) id))
                (run! "UPDATE pull_request SET base_branch = ? WHERE base_repo_id = ? AND base_branch = ? AND has_merged = 0" to id from) (run! "UPDATE pull_request SET head_branch = ? WHERE head_repo_id = ? AND head_branch = ? AND has_merged = 0 AND flow = 0" to id from)
                (run! "UPDATE protected_branch SET branch_name = ?, updated_unix = ? WHERE repo_id = ? AND branch_name = ?" to (now) id from)
                (insert! "renamed_branch" 'repo_id id 'from from 'to to 'created_unix (now))
                (feed! u repo 'code 17 "" 0 (string-append "refs/heads/" from)) (feed! u repo 'code 5 "" 0 (string-append "refs/heads/" to))
                (unless (git-text directory "branch" "-m" "--" from to) (raise 'failed))   ; last: what is above is undone when git refuses
                (set! renamed? #t)
                (when home? (git-text directory "symbolic-ref" "HEAD" (string-append "refs/heads/" to)))
                (let (repo (repo-by-id id))   ; with its new default branch
                  (tell! u repo 'delete (string-append "refs/heads/" from)) (tell! u repo 'create (string-append "refs/heads/" to) here))
                ;; a look at a pull request that was under way found no row under the old name any more
                (after-commit! (lambda () (later (lambda () (look-at-pulls-for! (repo-by-id id) to)))))
                #t))))))))))

;;; Tags

(def (tag-commit directory name) (and (ref-name? name) (commit-id directory (string-append "refs/tags/" name))))
;; a tag at a commit; with words it is an object of its own, by this server as in Forgejo. => did it
(def (create-tag! u repo name id words)
  (let (directory (repo-path repo))
    (and (good-ref? directory "tags" name)
         (if (string=? words "") (git-text directory "update-ref" (string-append "refs/tags/" name) id "")
           (git-fed directory ["tag" "-a" "-F" "-" "--" name id] words ["GIT_COMMITTER_NAME=Forgerbil" "GIT_COMMITTER_EMAIL=forgejo@fake.local"]))
         (begin (feed! u repo 'code 9 (push-data repo [] (read-commit directory id) no-commit) 0 (string-append "refs/tags/" name)) (tell-tag! u repo (string-append "refs/tags/" name) id id) #t))))
(def (delete-tag! u repo release)
  (let ((directory (repo-path repo)) (name (hash-ref release 'tag_name)))
    (when (tag-commit directory name) (git-text directory "tag" "-d" "--" name))
    (in-transaction
     (lambda ()
       (unless (on? (hash-ref release 'is_draft)) (tell! u repo 'release release "deleted"))
       (run! "DELETE FROM repo_archive_download_count WHERE release_id = ?" (id-of release)) (run! "DELETE FROM attachment WHERE release_id = ?" (id-of release)) (run! "DELETE FROM release WHERE id = ?" (id-of release))
       (feed! u repo 'code 16 (push-data repo [] #f #f) 0 (string-append "refs/tags/" name)) (tell-no-tag! u repo (string-append "refs/tags/" name) (text (hash-ref release 'sha1)))))))
