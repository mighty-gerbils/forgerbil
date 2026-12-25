;;; api-git.ss: the API's addresses about git's own objects, what other programs say of commits, comparing, a fork brought up to
;;; date, and what the server knows by itself (routers/api/v1/repo/{git_ref,tree,blob,tag,notes,status,compare,sync_fork,patch}.go, misc/).
(import "../text/lists" :std/string/misc "../text/patterns" :std/encoding/base64 :std/encoding/hex (only-in :std/crypto/digest sha1)
        "../template/value" "settings" "locale" "helpers" "db" "git" "model" (only-in "signatures" check-tag) "own-key" "protection" "web" "markup" (only-in "renderers" shown-as file->html) "issues" "issue-write" "pulls" "commits" "merges" "code-write" "templates" (only-in "repo" previewer fork-state editorconfig-in reference-names anywhere) (only-in "editorconfig" editorconfig-for)
        "api" "api-objects" (only-in "issue-sets" label-sets label-set) (only-in "repositories" option-names option-text licenses)
        (only-in "api-read" code ok listed! directory-of empty? home-of row-id) (rename-in (only-in "api-read" named-commit) (named-commit commit-named))
        (only-in "api-write" nothing refuse) (only-in "api-code" code-writer! person file-options branch-asked named-times written-json text-or-none file-statuses))
(export #t)

(def (sha-asked s) (if (rx-find "^[^\\s:?*\\[\\\\]+$" s) s (stop 422 (string-append "no valid ref or sha: " s))))
(def (git-url repo kind id) (string-append (repo-api-url repo) "/git/" kind "/" id))
(def (type-of directory id) (string-trim (or (git-text directory "cat-file" "-t" id) "")))

;;; Refs, trees, blobs, tags

(def (refs-json c prefix)
  (let* ((repo (call-repo c)) (wanted (string-append "refs/" prefix))
         (l (filter-map (lambda (line) (let (f (string-split line #\space)) (and (= (length f) 3) (string-prefix? wanted (caddr f)) (not (string-prefix? "refs/remotes/" (caddr f))) f)))
                        (string-split (or (git-text (directory-of c) "for-each-ref" "--format=%(objectname) %(objecttype) %(refname)") "") #\newline))))
    (when (null? l) (missing))
    (ok (map (lambda (f) (vector "ref" (caddr f) "url" (string-append (repo-api-url repo) "/git/" (path-escape-segments (caddr f))) "object" (vector "type" (cadr f) "sha" (car f) "url" (git-url repo (string-append (cadr f) "s") (car f))))) l))))
(define-repo-api! "git/refs" code 1 (lambda (c) (refs-json c "")))
(define-repo-api! "git/refs/*" code 1 (lambda (c name) (refs-json c name)))

(define-repo-api! "git/trees/:" code 1
  (lambda (c sha)
    (let* ((directory (directory-of c)) (repo (call-repo c)) (id (or (and (object-id? sha) (member (type-of directory sha) '("tree" "commit")) sha) (let (found (commit-named directory sha)) (and found (car found))) (stop 400 (string-append "sha not found [" sha "]"))))
           (most (or (string->number (setting "api.DEFAULT_GIT_TREES_PER_PAGE" "1000")) 1000)) (size (let (n (asked-number c "per_page")) (if (< 0 n most) n most))) (page (max 1 (asked-number c "page")))
           (entries (filter-map (lambda (s) (let (m (rx-positions "^([0-9]{6}) ([a-z]+) ([0-9a-f]+) +([0-9-]+)\t" s)) (and m (append (map (lambda (p) (substring s (car p) (cdr p))) (cdr m)) [(substring s (cdar m) (string-length s))])))) (pieces (or (apply git-text directory (append ["ls-tree" "-l" "-z"] (if (asked? c "recursive" #f) ["-r" "-t"] []) [id])) ""))))
           (total (length entries)) (part (let loop ((l entries) (i 0) (out [])) (cond ((or (null? l) (= i (* page size))) (reverse out)) ((< i (* (- page 1) size)) (loop (cdr l) (+ i 1) out)) (else (loop (cdr l) (+ i 1) (cons (car l) out)))))))
      (header! c "X-Total-Count" (number->string total)) (header! c "Access-Control-Expose-Headers" "X-Total-Count")
      (ok (vector "sha" id "url" (git-url repo "trees" id)
                  "tree" (if (null? part) null
                           (map (lambda (e) (with ([mode type id size name] e)
                                              (vector "path" name "mode" mode "type" type "size" (or (string->number size) 0) "sha" id "url" (cond ((string=? type "tree") (git-url repo "trees" id)) ((string=? type "blob") (git-url repo "blobs" id)) (else ""))))) part))
                  "truncated" (and (pair? part) (> total size)) "page" page "total_count" total)))))

(def (blob-json c id)
  (let ((directory (directory-of c)))
    (unless (and (object-id? id) (string=? (type-of directory id) "blob")) (stop 400 (string-append "object does not exist [id: " id ", rel_path: ]")))
    (let (size (or (string->number (string-trim (or (git-text directory "cat-file" "-s" id) "0"))) 0))
      (vector "content" (if (<= size (or (string->number (setting "api.DEFAULT_MAX_BLOB_SIZE" "10485760")) 0)) (base64-encode (or (git-bytes directory "cat-file" "blob" id) (u8vector))) "") "encoding" "base64" "url" (git-url (call-repo c) "blobs" id) "sha" id "size" size))))
(define-repo-api! "git/blobs" code 1
  (lambda (c)
    (let ((shas (asked c "shas")) (most (or (string->number (setting "api.MAX_RESPONSE_ITEMS" "50")) 50)))
      (when (string=? shas "") (stop 400 "shas not provided"))
      ;; together no more than one alone may have: each is held in memory
      (let loop ((l (string-split shas #\,)) (n 0) (sum 0) (out []))
        (if (or (null? l) (= n most) (> sum 33554432)) (ok (reverse out)) (let (b (blob-json c (car l))) (loop (cdr l) (+ n 1) (+ sum (vector-ref b 9)) (cons b out))))))))
(define-repo-api! "git/blobs/:" code 1 (lambda (c id) (ok (blob-json c id))))

(define-repo-api! "git/tags/:" code 1       ; only a tag that is an object itself
  (lambda (c id)
    (let* ((directory (directory-of c)) (repo (call-repo c)))
      (unless (and (object-id? id) (string=? (type-of directory id) "tag")) (stop 400 (string-append "object does not exist [id: " id ", rel_path: ]")))
      (let* ((s (or (git-text directory "cat-file" "tag" id) "")) (end (or (text-at s "\n\n") (string-length s))) (head (string-split (substring s 0 end) #\newline)) (of (lambda (name) (or (ormap (lambda (l) (and (string-prefix? (string-append name " ") l) (substring l (+ 1 (string-length name)) (string-length l)))) head) "")))
             (message (if (< (+ end 2) (string-length s)) (substring s (+ end 2) (string-length s)) "")) (at (or (text-at message "-----BEGIN PGP SIGNATURE-----") (text-at message "-----BEGIN SSH SIGNATURE-----"))) (signature (and at (substring message at (string-length message)))) (message (if at (substring message 0 at) message))
             (commit (or (commit-id directory (string-append id "^{commit}")) (stop 400 "This tag is not about a commit."))) (person (person-of (of "tagger"))) (name (of "tag")) (release (value "SELECT id FROM release WHERE repo_id = ? AND lower_tag_name = ?" (row-id repo) (string-downcase name)))
             (taken (lambda (type) (or (and release (value "SELECT count FROM repo_archive_download_count WHERE repo_id = ? AND release_id = ? AND type = ?" (row-id repo) release type)) 0))))
        (ok (vector "tag" name "sha" id "url" (git-url repo "tags" id) "message" message "tagger" (vector "name" (car person) "email" (cadr person) "date" (rfc3339 (make-moment (caddr person) (cadddr person))))
                    "object" (vector "type" "commit" "url" (git-url repo "commits" commit) "sha" commit)
                    "verification" (if signature (verdict-json (check-tag directory id (car person) (cadr person)) (string-trim signature) (string-append (substring s 0 end) "\n\n" message)) (verification-json (raw-commit directory commit) directory))
                    "archive_download_count" (vector "zip" (taken 1) "tar_gz" (taken 2))))))))

;;; Notes: refs/notes/commits

(def notes-ref "refs/notes/commits")
(def (note-json c sha)
  (let* ((directory (directory-of c)) (commit (let (found (commit-named directory (sha-asked sha))) (if found (car found) (missing-as sha)))) (notes (or (commit-id directory notes-ref) (missing-as sha)))
         (path (let loop ((done "") (rest commit)) (cond ((<= (string-length rest) 2) (missing-as sha)) ((entry-at directory notes (string-split (string-append done rest) #\/)) (string-append done rest)) (else (loop (string-append done (substring rest 0 2) "/") (substring rest 2 (string-length rest)))))))
         (e (entry-at directory notes (string-split path #\/))) (from (string-trim (or (git-text directory "log" "-1" "--format=%H" notes "--" path) ""))))
    (vector "message" (utf8->string (or (git-bytes directory "cat-file" "blob" (entry-id e)) (u8vector))) "commit" (commit-json c (call-repo c) (if (object-id? from) from notes) stat?: #t))))
(define-repo-api! "git/notes/:" code 1 (lambda (c sha) (ok (note-json c sha))))
(def (change-note! c sha arguments input)
  (code-writer! c)
  (let* ((directory (directory-of c)) (u (call-user c)) (me (identity u)) (found (commit-named directory (sha-asked sha))))
    (unless found (missing-as sha))
    (with-lock merging
      (lambda () (and (git-fed directory (append ["notes"] arguments [(car found)]) input [(string-append "GIT_AUTHOR_NAME=" (car me)) (string-append "GIT_AUTHOR_EMAIL=" (cdr me)) (string-append "GIT_COMMITTER_NAME=" (car me)) (string-append "GIT_COMMITTER_EMAIL=" (cdr me))]) #t)))))
(define-repo-change! "POST" "git/notes/:" code 1
  (lambda (c sha) (let (given (body c '(("message" text)))) (if (change-note! c sha ["add" "-f" "-F" "-"] (string-append (given "message" "") "\n")) (ok (note-json c sha)) (stop 422 "git could not keep this note.")))))
(define-repo-change! "DELETE" "git/notes/:" code 1 (lambda (c sha) (if (change-note! c sha ["remove"] "") (nothing 204) (missing-as sha))))

;;; What other programs say of a commit

(def states '("pending" "success" "error" "failure" "warning" "skipped"))
(def (status-json repo s)
  (let* ((of (cut hash-ref s <>)) (by (let (id (of 'creator_id)) (and id (> id 0) (user-by-id id)))))
    (vector "id" (of 'index) "status" (text (of 'state)) "target_url" (text (of 'target_url)) "description" (text (of 'description)) "url" (string-append (repo-api-url repo) "/statuses/" (text (of 'sha))) "context" (text (of 'context)) "creator" (if by (plain-user by) null)
      "created_at" (time-of (of 'created_unix)) "updated_at" (time-of (of 'created_unix)))))
(def (commit-meant c name)                  ; a branch or a tag first, unlike elsewhere; what isn't there has no statuses
  (let* ((directory (directory-of c)) (found (or (branch-commit directory name) (and (ref-name? name) (commit-id directory (string-append "refs/tags/" name)))))) (or found (let (found (commit-named directory name)) (and found (car found))) name)))
(def (link-allowed? s) (or (string=? s "") (and (rx-find "^(?i:https?://[^/]|[^:/?#]*(?:[/?#]|$))" s) (not (rx-find "[[:cntrl:][:space:]\\\\]" s)) (not (string-prefix? "//" s)))))
(def (say-status! u repo id . more) (let (r (apply status-said! u repo id more)) (look-at-plans! repo id) r))
(def (status-said! u repo id state url words context)
  (in-transaction
   (lambda ()
     (run! "INSERT INTO commit_status_index (repo_id, sha, max_index) VALUES (?, ?, 1) ON CONFLICT (repo_id, sha) DO UPDATE SET max_index = commit_status_index.max_index + 1" (row-id repo) id)
     (let ((n (value "SELECT max_index FROM commit_status_index WHERE repo_id = ? AND sha = ?" (row-id repo) id)) (at (now)))
       (insert! "commit_status" 'index n 'repo_id (row-id repo) 'state state 'sha id 'target_url url 'description words 'context_hash (hex-encode (sha1 (string->utf8 context))) 'context context 'creator_id (row-id u) 'created_unix at 'updated_unix at)
       (let (w (worst (statuses-of (row-id repo) id)))
         (run! "INSERT INTO commit_status_summary (repo_id, sha, state, target_url) VALUES (?, ?, ?, ?) ON CONFLICT (repo_id, sha) DO UPDATE SET state = excluded.state, target_url = excluded.target_url" (row-id repo) id (state-of w) (text (hash-ref w 'target_url))))
       (row "SELECT * FROM commit_status WHERE repo_id = ? AND sha = ? AND \"index\" = ?" (row-id repo) id n)))))
(define-repo-change! "POST" "statuses/:" code 1
  (lambda (c sha)
    (unless (can? (call-mode c) (call-repo c) 1 2) (refuse "user should have a permission to write to a repo"))
    (let* ((given (body c '(("state" text) ("target_url" text) ("description" text) ("context" text)))) (state (given "state" "")) (url (string-trim (given "target_url" ""))) (found (commit-named (directory-of c) sha)))
      (unless (member state states) (stop 422 (string-append "Unknown state: " state)))
      (unless (link-allowed? url) (stop 422 "The target URL has to be http or https."))
      (unless found (missing-as sha))
      (json 201 (status-json (call-repo c) (say-status! (call-user c) (call-repo c) (car found) state url (string-trim (given "description" "")) (string-trim (given "context" ""))))))))
(def (statuses-list c id)
  (let* ((state (string-trim (asked c "state"))) (sort (string-trim (asked c "sort"))) (order (assoc sort '(("oldest" . "created_unix, id") ("recentupdate" . "updated_unix DESC, id DESC") ("leastupdate" . "updated_unix, id") ("leastindex" . "\"index\" DESC") ("highestindex" . "\"index\""))))
         (found (every-of [["repo_id = ? AND sha = ?" (row-id (call-repo c)) id] (and (member state '("pending" "success" "error" "failure" "warning")) ["state = ?" state])])))
    (let-values (((l total) (found-page c "commit_status" (car found) (cdr found) (if order (cdr order) "created_unix DESC, id DESC")))) (listed! c (map (cut status-json (call-repo c) <>) l) total))))
(define-repo-api! "statuses/:" code 1 (lambda (c sha) (statuses-list c (let (found (commit-named (directory-of c) sha)) (if found (car found) sha)))))
(define-repo-api! "commits/:/statuses" code 1 (lambda (c name) (statuses-list c (commit-meant c name))))
(define-repo-api! "commits/:/status" code 1
  (lambda (c name)
    (let* ((id (commit-meant c name)) (repo (call-repo c)) (all (statuses-of (row-id repo) id)))
      (if (null? all) (ok (vector "state" "" "sha" "" "total_count" 0 "statuses" null "repository" null "commit_url" "" "url" ""))
        (let* ((newest (part-of (list-sort (lambda (a b) (> (hash-ref a 'index) (hash-ref b 'index))) all) c)) (part (filter (cut memq <> newest) all)) (state (state-of (worst all))))
          (header! c "X-Total-Count" (number->string (length all))) (header! c "Access-Control-Expose-Headers" "X-Total-Count")
          (ok (vector "state" (if (string=? state "error") "failure" state) "sha" id "total_count" (length part) "statuses" (map (cut status-json repo <>) part) "repository" (repo-json c repo) "commit_url" "" "url" "")))))))
(define-repo-api! "commits/:/pull" code 1
  (lambda (c sha)
    (unless (and (has-unit? c 3) (reads? c 3)) (missing))
    (let (pr (row "SELECT * FROM pull_request WHERE base_repo_id = ? AND merged_commit_id = ? AND has_merged = 1 ORDER BY id LIMIT 1" (row-id (call-repo c)) sha))
      (unless pr (missing-as (string-append "pull request does not exist [id: 0, issue_id: 0, head_repo_id: 0, base_repo_id: " (number->string (row-id (call-repo c))) ", head_branch: , base_branch: ]")))
      (ok (pull-json c pr (row "SELECT * FROM issue WHERE id = ?" (hash-ref pr 'issue_id)) (call-repo c))))))
(define-repo-api! "pulls/:/*" code 3        ; the one between two branches
  (lambda (c base head)
    (let* ((repo (call-repo c)) (colon (string-index head #\:)) (whose (and colon (string-split (substring head 0 colon) #\/))) (branch (if colon (substring head (+ colon 1) (string-length head)) head))
           (from (cond ((not colon) repo) ((> (length whose) 2) #f) (else (let (owner (user-by-name (car whose))) (and owner (repo-by-name owner (if (null? (cdr whose)) (hash-ref repo 'name) (cadr whose)))))))) 
           (pr (and from (row "SELECT * FROM pull_request WHERE base_repo_id = ? AND base_branch = ? AND head_repo_id = ? AND head_branch = ? ORDER BY id LIMIT 1" (row-id repo) base (row-id from) branch))))
      (unless pr (missing)) (ok (pull-json c pr (row "SELECT * FROM issue WHERE id = ?" (hash-ref pr 'issue_id)) repo))))
  last?: #t)

(define-repo-api! "compare/*" code 1
  (lambda (c names)
    (unless (and (has-unit? c 3) (reads? c 3)) (missing))
    (let*-values (((base head direct?) (compare-names (call-repo c) names)) ((x) (compared-between (call-repo c) base head #f #f (call-user c))))
      (let (from (and x (compared-head-repo x)))
        (unless (and x (or (compared-same? x) (can? (mode-by c (user-by-id (hash-ref from 'owner_id)) from) from 1 1))) (let* ((repo (call-repo c)) (there? (compared-between repo base base #f #f (call-user c))) (place (string-append " repository " (hash-ref repo 'owner_name) "/" (hash-ref repo 'name))))
            (missing (string-append "could not find '" (if there? head base) "' to be a commit, branch or tag in the " (if there? (if (string-index head #\:) "head repository" (string-append "head" place)) (string-append "base" place))))))
        (with-both x (call-repo c)
          (lambda ()
            (let* ((directory (repo-path from)) (start (merge-base directory (compared-base x) (compared-head x))) (ids (if start (commits-between directory start (compared-head x)) [])) (files? (asked? c "files" #t)))
              (when (> (length ids) 1000) (stop 422 "There are more than 1000 commits between these two."))
              (ok (vector "total_commits" (length ids) "commits" (map (cut commit-json c from <> stat?: #t files?: files?) ids)
                          "files" (if files? (append-map* (lambda (id) (map (lambda (f) (vector "filename" (car f) "status" (cdr f))) (affected directory id))) ids) []))))))))))

;;; What a repository gives as a start for issues (templates.ss), and what is pinned

(define-repo-api! "issue_templates" code 1 (lambda (c) (let-values (((l bad) (templates-of (call-repo c)))) (ok (if (null? l) null (map template-json l))))))
(define-repo-api! "issue_config" code 1
  (lambda (c) (let (x (car (template-config (call-repo c)))) (ok (vector "blank_issues_enabled" (field x 'BlankIssuesEnabled []) "contact_links" (map (lambda (l) (vector "name" (field l 'Name []) "url" (field l 'URL []) "about" (field l 'About []))) (field x 'ContactLinks [])))))))
(define-repo-api! "issue_config/validate" code 1 (lambda (c) (let (why (cdr (template-config (call-repo c)))) (ok (vector "valid" (not why) "message" (or why ""))))))
(def (pinned-rows c pull?) (rows "SELECT * FROM issue WHERE repo_id = ? AND is_pull = ? AND pin_order > 0 ORDER BY pin_order" (row-id (call-repo c)) (if pull? 1 0)))
(def (may-read! c unit) (unless (and (has-unit? c unit) (reads? c unit)) (missing)))
(define-api-before! "GET" "repos/:/:/issues/pinned" ["issue"] (lambda (c owner name) (enter-repo! c owner name) (may-read! c 2) (ok (map (cut issue-json c <> (call-repo c)) (pinned-rows c #f)))))
(define-api-before! "GET" "repos/:/:/pulls/pinned" ["repository"] (lambda (c owner name) (enter-repo! c owner name) (may-read! c 3) (ok (map (lambda (i) (pull-json c (row "SELECT * FROM pull_request WHERE issue_id = ?" (row-id i)) i (call-repo c))) (pinned-rows c #t)))))
(define-repo-api! "new_pin_allowed" code #f
  (lambda (c) (let (room? (lambda (pull?) (< (length (pinned-rows c pull?)) (or (string->number (setting "repository.issue.MAX_PINNED" "3")) 3)))) (ok (vector "issues" (room? #f) "pull_requests" (room? #t))))))

;;; A fork's branch brought up to date with the same one it came from; the page's button asks forks.ss too

(def (sync-info c branch)
  (let (info (fork-state (call-repo c) branch (lambda (repo) (can? (mode-by c (user-by-id (hash-ref repo 'owner_id)) repo) repo 1 1))))
    (unless info (missing-as (string-append "branch does not exist [repo_id: " (number->string (row-id (call-repo c))) " name: " branch "]"))) info))
(def (sync-answer c branch)
  (unless (on? (hash-ref (call-repo c) 'is_fork)) (stop 400 "The Repo must be a fork"))
  (with ([allowed? mine theirs behind] (sync-info c branch)) (ok (vector "allowed" allowed? "fork_commit" (or mine "") "base_commit" (or theirs "") "commits_behind" behind))))
(def (sync! c branch)
  (code-writer! c)
  (unless (on? (hash-ref (call-repo c) 'is_fork)) (stop 400 "The Repo must be a fork"))
  (unless (car (sync-info c branch)) (stop 400 "You can't sync this branch"))
  (let (done (sync-fork! (call-user c) (call-repo c) branch)) (if (eq? done #t) (nothing 204) (stop (if (string? done) 403 409) (if (string? done) done "The branch changed meanwhile.")))))
(define-repo-api! "sync_fork" code 1 (lambda (c) (sync-answer c (home-of c))))
(define-repo-api! "sync_fork/*" code 1 sync-answer)
(define-repo-change! "POST" "sync_fork" code 1 (lambda (c) (sync! c (home-of c))))
(define-repo-change! "POST" "sync_fork/*" code 1 sync!)

;;; A patch made a commit

(define-repo-change! "POST" "diffpatch" code 1
  (lambda (c)
    (code-writer! c)
    (let* ((given (body c (append '(("content" text #t) ("sha" text)) file-options) limit: 50331648)) (u (call-user c)) (repo (call-repo c)) (message (given "message" "")) (branch (branch-asked given "branch")) (new-branch (branch-asked given "new_branch")))
      (let*-values (((author committer author-at committer-at) (named-times u given))
                    ((id why) (apply-patch! u repo (given "content") branch new-branch (if (string=? message "") "apply-patch" message) author committer author-at committer-at (given "signoff") (given "force_overwrite_new_branch"))))
        (unless id (stop (cond ((eq? (car why) 'patch) 422) (else (cdr (assq (car why) file-statuses)))) (cadr why)))
        (let (r (raw-commit (directory-of c) id)) (json 201 (vector "content" null "commit" (written-json repo id r) "verification" (verification-json r (directory-of c)))))))))

;;; What the server knows by itself

(def misc [])
(def (option-asked kind name) (if (member name (option-names kind)) (option-text kind name) (missing)))
(define-api! "GET" "gitignore/templates" misc (lambda (c) (ok (option-names "gitignore"))))
(define-api! "GET" "gitignore/templates/:" misc (lambda (c name) (ok (vector "name" name "source" (option-asked "gitignore" name)))))
(def (license-url name) (string-append (app-url) "api/v1/licenses/" (path-escape name)))
(define-api! "GET" "licenses" misc (lambda (c) (ok (map (lambda (n) (vector "key" n "name" n "url" (license-url n))) (licenses)))))
(define-api! "GET" "licenses/:" misc
  (lambda (c name) (let (body (option-asked "license" name)) (ok (vector "key" name "name" name "url" (license-url name) "implementation" "Create a text file (typically named LICENSE or LICENSE.txt) in the root of your source code and copy the text of the license into the file" "body" body)))))
(define-api! "GET" "label/templates" misc (lambda (c) (ok label-sets)))
(define-api! "GET" "label/templates/:" misc
  (lambda (c name) (unless (member name label-sets) (missing)) (ok (map (lambda (l) (with ([name colour words exclusive?] l) (vector "name" name "exclusive" exclusive? "color" (rx-replace "^#+" colour "") "description" words))) (label-set name)))))
(define-api! "GET" "nodeinfo" misc
  (lambda (c)
    (unless (setting-on? "federation.ENABLED" #f) (missing))
    (let* ((share? (setting-on? "federation.SHARE_USER_STATISTICS" #t)) (count (lambda (sql . l) (apply value sql l))) (since (lambda (days) (count "SELECT count(*) FROM user WHERE type = 0 AND last_login_unix >= ?" (- (now) (* 86400 days))))) (some (lambda (name n) (if (zero? n) [] [name n]))))
      (ok (vector "version" "2.1" "software" (vector "name" "forgejo" "version" version "repository" "https://codeberg.org/forgejo/forgejo.git" "homepage" "https://forgejo.org/") "protocols" ["activitypub"] "services" (vector "inbound" [] "outbound" ["rss2.0"])
                  "openRegistrations" (not (setting-on? "service.DISABLE_REGISTRATION" #f))
                  "usage" (if share? (list->vector (append ["users" (list->vector (append (some "total" (count "SELECT count(*) FROM user WHERE type = 0")) (some "activeHalfyear" (since 182)) (some "activeMonth" (since 30))))] (some "localPosts" (count "SELECT count(*) FROM issue")) (some "localComments" (count "SELECT count(*) FROM comment")))) (vector "users" (vector)))
                  "metadata" (vector))))))
(def (our-key c) (let (k (own-key)) (make-answer 200 '(("Content-Type" . "text/plain; charset=utf-8") ("Cache-Control" . "max-age=0, private, must-revalidate") ("X-Content-Type-Options" . "nosniff")) (if (and k (eq? (own-format k) 'openpgp)) (string->utf8 (own-public k)) (u8vector)))))
(define-api! "GET" "signing-key.gpg" misc our-key)
(define-api! "GET" "signing-key.ssh" misc (lambda (c) (let (k (own-key)) (if (and k (eq? (own-format k) 'ssh)) (make-answer 200 '(("Content-Type" . "text/plain; charset=utf-8") ("Cache-Control" . "max-age=0, private, must-revalidate") ("X-Content-Type-Options" . "nosniff")) (string->utf8 (own-public k))) (missing)))))
(define-repo-api! "signing-key.gpg" code #f our-key)

;;; Markdown

(def (html-reply s) (make-answer 200 '(("Content-Type" . "text/html; charset=utf-8") ("X-Content-Type-Options" . "nosniff") ("Content-Security-Policy" . "default-src 'none'; sandbox")) (string->utf8 (go-text s))))
(def (base-of context) (rx-replace "/+$" (if (rx-find "^(?i:https?://)" context) context (string-append (app-url) (rx-replace "^/+" context ""))) ""))
;; mode: "markdown" is only that, its links lead from the context as it was sent; "gfm" names people, "comment" issues and commits too
(def (marked-up c s mode context (wiki? #f) (branch ""))
  (let* ((repo (call-repo c)) (raw? (string=? mode "markdown")) (known (if repo (reference-names repo (call-user c) (repo-path repo)) anywhere)) (whole? (string=? mode "comment"))
         (names (if raw? #f (make-names (app-url) (and whole? (base-of (if repo (repo-link repo) ""))) (names-user? known) (if (and whole? repo) (names-commit? known) false) (and repo (base-of (repo-link repo))) (previewer #f)))))
    (html-reply (or (markdown->html s (make-links (if raw? (rx-replace "/+$" context "") (base-of context)) (if (and wiki? (not raw?)) 'wiki branch) "" #f) names comment?: whole?) (stop 422 "This text can't be read as Markdown.")))))
(def (marked-up-file c s context path branch wiki?)
  (let* ((base (rx-replace "/+$" (cond ((rx-find "^(?i:https?://)" context) context) (else (string-append (app-url) (rx-replace "^/+" context "")))) "")) (cut (string-rindex path #\/)) (raw (string-append base "/raw/" branch "/")))
    (html-reply (go-text (or (file->html path (string->utf8 s) (make-links base (if wiki? 'wiki branch) (if cut (substring path 0 cut) "") (not wiki?)) (string-append raw (path-escape-segments path)) (string-append raw (path-escape path))
                                (let* ((repo (call-repo c)) (known (if repo (reference-names repo (call-user c) (repo-path repo)) anywhere))) (make-names (app-url) #f (names-user? known) (names-commit? known) (and repo (base-of (repo-link repo))) (previewer #f)))) (stop 422 "This text can't be shown so."))))))
(def markup-fields '(("text" text) ("mode" text) ("context" text) ("wiki" yes) ("filepath" text) ("branchpath" text)))
(def (markup-api c)
  (signed! c)
  (let* ((given (body c markup-fields)) (mode (given "mode" "")) (s (given "text" "")))
    (cond ((string=? s "") (html-reply "")) ((or (member mode '("markdown" "comment" "gfm")) (and (string=? mode "file") (string=? (shown-as (given "filepath" "")) "markdown"))) (marked-up c s mode (given "context" "") (given "wiki" #f) (if (string=? mode "file") (given "branchpath" "") "")))
          ((and (string=? mode "file") (not (string=? (shown-as (given "filepath" "")) ""))) (marked-up-file c s (given "context" "") (given "filepath" "") (given "branchpath" "") (given "wiki" #f)))
          ((string=? mode "file") (stop 422 (string-append "Unsupported render extension: " (rx-replace "^.*?([.][^./]*)?$" (given "filepath" "") "\\1")))) (else (stop 422 (string-append "Unknown mode: " mode))))))
(def (markdown-api c) (signed! c) (let* ((given (body c markup-fields)) (mode (given "mode" ""))) (marked-up c (given "text" "") (if (member mode '("comment" "gfm")) mode "markdown") (given "context" "") (given "wiki" #f))))
(def (raw-markdown c) (signed! c) (marked-up c (with-catch (lambda (_) (stop 422 "The text has to be UTF-8.")) (lambda () (utf8->string (read-body (call-rq c) 4194304)))) "markdown" ""))
(for-each (lambda (p) (define-api! "POST" (car p) misc (cdr p)) (define-api! "POST" (string-append "repos/:/:/" (car p)) code (lambda (c owner name) (enter-repo! c owner name) ((cdr p) c))))
          (list (cons "markup" markup-api) (cons "markdown" markdown-api) (cons "markdown/raw" raw-markdown)))

;;; What .editorconfig says of a file

(define-repo-api! "editorconfig/*" code 1
  (lambda (c name)
    (let* ((directory (directory-of c)) (ref (string-trim (asked c "ref"))) (found (and (not (empty? c)) (commit-named directory (if (string=? ref "") (home-of c) ref)))) (sections (and found (editorconfig-in directory (car found)))) (told (and sections (editorconfig-for sections name))))
      (unless (pair? told) (missing))
      (ok (list->vector (append-all (filter-map (lambda (k) (let (p (assoc k told)) (and p [k (cdr p)]))) '("charset" "indent_style" "indent_size" "end_of_line"))))))))
