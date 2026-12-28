;;; api-read.ss: what the API can be asked for: the server, users, repositories, code, issues, pull requests.
;;; The addresses and scopes are those of routers/api/v1/api.go.
(import "../text/lists" (only-in "repo" media-file) :std/error :std/io (only-in :std/net/http/server Request) :std/string/misc "../text/patterns"
        "../template/value" "settings" "helpers" "db" "files" "model" "web" "git" "repo" "diff" "issues" "issue-view" "pulls" "commits" "api" "api-objects")
(export #t)

(def (ok v) (json 200 v))
(def (listed! c l total) (paged! c total #t) (ok l))
(def (id-of s) (if (rx-find "^[0-9]{1,15}$" s) (string->number s) 0))
(def (row-id r) (hash-ref r 'id))

;;; The server

(define-api! "GET" "version" [] (lambda (c) (ok (vector "version" version))))
(def (words name default) (map string-trim (string-split (setting name default) #\,)))
(def (amount name default) (or (string->number (setting name default)) (string->number default)))
(define-api! "GET" "settings/ui" []
  (lambda (c) (ok (vector "default_theme" (setting "ui.DEFAULT_THEME" "forgejo-auto") "allowed_reactions" (words "ui.REACTIONS" "+1, -1, laugh, hooray, confused, heart, rocket, eyes") "custom_emojis" (words "ui.CUSTOM_EMOJIS" "git, gitea, codeberg, gitlab, github, gogs, forgejo")))))
(define-api! "GET" "settings/api" []
  (lambda (c) (ok (vector "max_response_items" (amount "api.MAX_RESPONSE_ITEMS" "50") "default_paging_num" (amount "api.DEFAULT_PAGING_NUM" "30") "default_git_trees_per_page" (amount "api.DEFAULT_GIT_TREES_PER_PAGE" "1000") "default_max_blob_size" (amount "api.DEFAULT_MAX_BLOB_SIZE" "10485760")))))
(define-api! "GET" "settings/repository" []
  (lambda (c) (ok (vector "mirrors_disabled" (not (setting-on? "mirror.ENABLED" #t)) "http_git_disabled" (setting-on? "repository.DISABLE_HTTP_GIT" #f) "migrations_disabled" (setting-on? "repository.DISABLE_MIGRATIONS" #f) "stars_disabled" (setting-on? "repository.DISABLE_STARS" #f)
                     "forks_disabled" (setting-on? "repository.DISABLE_FORKS" #f) "time_tracking_disabled" (not (setting-on? "service.ENABLE_TIMETRACKING" #t)) "lfs_disabled" (not (setting-on? "server.LFS_START_SERVER" #f))))))
(define-api! "GET" "settings/attachment" []
  (lambda (c) (ok (vector "enabled" (attachments-on?)
                     "allowed_types" (types-for-issues)
                     "max_size" (amount "attachment.MAX_SIZE" "2048") "max_files" (amount "attachment.MAX_FILES" "5")))))

;;; Users

(define-api! "GET" "user" ["user"] (lambda (c) (signed! c) (ok (user-for c (or (user-by-id (row-id (call-user c))) (call-user c))))))
(def user-orders '(("oldest" . "created_unix, id") ("newest" . "created_unix DESC, id DESC") ("reversealphabetically" . "name DESC") ("recentupdate" . "updated_unix DESC, id DESC") ("leastupdate" . "updated_unix, id")))
(def (seen-users c)
  (let ((me (call-user c)) (public "user.visibility = 0"))
    (cond ((or (not me) (eq? (call-only c) 'public)) [public]) ((site-admin? c) ["1 = 1"])
          (else [(string-append "user.id = ?" (if (on? (hash-ref me 'is_restricted)) "" " OR user.visibility IN (0, 1)")) (row-id me)]))))
(define-api! "GET" "users/search" ["user"]
  (lambda (c)
    (let* ((me (call-user c)) (q (string-trim (asked c "q"))) (uid (asked-number c "uid")) (l (like (string-downcase q)))
           (found (every-of [["user.type IN (0, 5)"] (seen-users c) (and (> uid 0) ["user.id = ?" uid])
                             (and (not (string=? q ""))
                                  (append ["user.lower_name LIKE ? ESCAPE '\\' OR lower(user.full_name) LIKE ? ESCAPE '\\' OR (lower(user.email) LIKE ? ESCAPE '\\' AND (user.keep_email_private = 0 OR ? OR user.id = ?))" l l l] [(if (and me (site-admin? c)) 1 0) (if me (row-id me) 0)]))]))
           (order (assoc (asked c "sort") user-orders)))
      (let-values (((l total) (found-page c "user" (car found) (cdr found) (if order (cdr order) "name"))))
        (listed! c (vector "data" (map (cut user-for c <>) l) "ok" #t) total)))))
(def (user-named c name)                     ; by a name somebody had once, who may see them is sent on
  (let* ((u (user-by-name name)) (rq (call-rq c)) (now (and (not u) (member (rq-method rq) '("GET" "HEAD")) (user-moved name))))
    (when (and now (sees-user? c now))
      (using (req (rq-raw rq) : Request)
        (raise (make-answer 301 (list (cons "Location" (string-append (let on ((l (rq-path rq))) (cond ((null? l) "") ((string=? (car l) name) (string-concatenate (cons* "/" (path-escape (hash-ref now 'name)) (map (lambda (n) (string-append "/" (path-escape n))) (cdr l))))) (else (string-append "/" (path-escape (car l)) (on (cdr l)))))) (if req.url.query (string-append "?" req.url.query) "")))) (u8vector)))))
    (if (and u (sees-user? c u)) u (stop 404 (string-append "user redirect does not exist [name: " name "]")))))
(define-api! "GET" "users/:" ["user"] (lambda (c name) (ok (user-for c (user-named c name)))))

;;; Repositories

(def (repo-rows c l) (map (lambda (r) (repo-json c r (mode-by c (user-by-id (hash-ref r 'owner_id)) r))) l))
(def (found-repos c conditions order (wrap identity) (as repo-rows))
  (let-values (((seen values*) (seen-condition c)))
    (let (all (every-of (cons (cons seen values*) conditions)))
      (let-values (((l total) (found-page c "repository" (car all) (cdr all) (string-append order ", repository.id"))))
        (let (l (as c l)) (listed! c (wrap l) total))))))
(def ways '(("alpha" "owner_name" "name") ("created" "created_unix") ("updated" "updated_unix") ("size" "size") ("git_size" "git_size") ("lfs_size" "lfs_size") ("id" "id") ("stars" "num_stars") ("forks" "num_forks")))
(def (way name down?) (let (w (assoc name ways)) (and w (joined (map (lambda (k) (string-append "repository." k (if down? " DESC" ""))) (cdr w)) ", "))))
(def flat-ways '(("newest" "created" . #t) ("oldest" "created" . #f) ("recentupdate" "updated" . #t) ("leastupdate" "updated" . #f) ("reversealphabetically" "alpha" . #t) ("alphabetically" "alpha" . #f) ("reversesize" "size" . #t) ("size" "size" . #f)
                 ("reversegitsize" "git_size" . #t) ("gitsize" "git_size" . #f) ("reverselfssize" "lfs_size" . #t) ("lfssize" "lfs_size" . #f) ("moststars" "stars" . #t) ("feweststars" "stars" . #f) ("mostforks" "forks" . #t) ("fewestforks" "forks" . #f)))
(def (theirs id) ["repository.owner_id = ? OR repository.id IN (SELECT repo_id FROM access WHERE user_id = ? AND mode > 0)" id id])
(def (shown-to-all id) ["repository.owner_id = ? OR repository.owner_id NOT IN (SELECT org_id FROM org_user WHERE uid = ? AND is_public = 0)" id id]) ; who hides that they are in an organisation isn't told by its repositories
(def (flag c name column) (and (not (string=? (asked c name) "")) [(string-append column " = " (if (asked? c name #f) "1" "0"))]))

(define-api! "GET" "users/:/repos" ["user" "repository"] (lambda (c name) (let (u (user-named c name)) (found-repos c [["repository.owner_id = ?" (row-id u)]] "repository.id"))))
(define-api! "GET" "user/repos" ["user" "repository"]
  (lambda (c)
    (signed! c)
    (let* ((by (string-trim (asked c "order_by"))) (w (assoc by flat-ways)))
      (found-repos c [(theirs (row-id (call-user c)))]
        (cond ((member by '("" "name")) "repository.name") ((string=? by "id") "repository.id") (w (way (cadr w) (cddr w))) (else "repository.name"))))))
(define-api! "GET" "repos/search" ["repository"] (lambda (c) (search-repos c (cut stop 422 <>) repo-rows)))
(def (search-repos c wrong as)              ; for the pages too (/repo/search), which say what is wrong otherwise and show less
  (let* ((q (string-trim (asked c "q"))) (mode (asked c "mode")) (uid (asked-number c "uid")) (first (asked-number c "priority_owner_id")) (sort (asked c "sort")) (order (asked c "order")) (down? (string=? order "desc")) (topic? (asked? c "topic" #f))
         (words (filter (lambda (w) (not (string=? w ""))) (string-split (string-downcase q) #\,))) (slash (string-split (string-downcase q) #\/)) (star (asked-number c "starredBy")) (team (asked-number c "team_id"))
         (hidden? (lambda (id) (and (> id 0) (let (u (user-by-id id)) (and u (not (sees-user? c u))))))) ; what they star or work on isn't told, as at their own address
         (by-topic (lambda (w) (if topic? ["repository.id IN (SELECT rt.repo_id FROM repo_topic rt JOIN topic t ON t.id = rt.topic_id WHERE t.name = ?)" w] ["repository.id IN (SELECT rt.repo_id FROM repo_topic rt JOIN topic t ON t.id = rt.topic_id WHERE t.name LIKE ? ESCAPE '\\')" (like w)])))
         (by-name (lambda (w) ["repository.lower_name LIKE ? ESCAPE '\\'" (like w)])) (by-text (lambda (w) ["lower(repository.description) LIKE ? ESCAPE '\\'" (like w)])) (either (lambda (l) (cons (joined (map (lambda (x) (string-append "(" (car x) ")")) l) " OR ") (append-all (map cdr l)))))
         (by (if (string=? sort "") "repository.name" (or (way sort down?) (wrong (string-append "Invalid sort mode: \"" sort "\""))))))
    (unless (member order '("" "asc" "desc")) (wrong (string-append "Invalid sort order: \"" order "\"")))
    (unless (member mode '("" "source" "fork" "mirror" "collaborative")) (wrong (string-append "Invalid search mode: \"" mode "\"")))
    (found-repos c
      [(and (call-user c) (not (asked? c "private" #t)) ["repository.is_private = 0 AND repository.owner_id NOT IN (SELECT id FROM user WHERE visibility IN (1, 2))"])
       (and (> uid 0) (let (whole (theirs uid)) (cond ((string=? mode "collaborative") ["repository.owner_id <> ? AND repository.id IN (SELECT repo_id FROM access WHERE user_id = ? AND mode > 0)" uid uid]) ((asked? c "exclusive" #f) ["repository.owner_id = ?" uid]) (else whole))))
       (and (> uid 0) (or (not (call-user c)) (not (asked? c "private" #t)) (not (eq? (call-only c) 'all))) (shown-to-all uid))
       (and (or (hidden? uid) (hidden? star)) ["1 = 0"])
       (and (> star 0) ["repository.id IN (SELECT repo_id FROM star WHERE uid = ?)" star]) (and (> team 0) ["repository.id IN (SELECT repo_id FROM team_repo WHERE team_id = ?)" team])
       (and (pair? words) (either (append (map by-topic words) (if topic? [] (append (map by-name words) (if (= (length slash) 2) [["lower(repository.owner_name) LIKE ? ESCAPE '\\' AND repository.lower_name LIKE ? ESCAPE '\\'" (like (car slash)) (like (cadr slash))]] [])
                                                                                     (if (asked? c "includeDesc" #f) (map by-text words) []))))))
       (cond ((string=? mode "source") ["repository.is_fork = 0 AND repository.is_mirror = 0"]) ((string=? mode "fork") ["repository.is_fork = 1"]) ((string=? mode "mirror") ["repository.is_mirror = 1"]) ((string=? mode "collaborative") ["repository.is_mirror = 0"]) (else #f))
       (flag c "template" "repository.is_template") (flag c "archived" "repository.is_archived") (flag c "is_private" "repository.is_private")]
      (if (> first 0) (string-append "CASE WHEN repository.owner_id = " (number->string first) " THEN 0 ELSE repository.owner_id END, " by) by)
      (lambda (l) (vector "ok" #t "data" l)) as)))
(define-api! "GET" "repositories/:" ["repository"]
  (lambda (c id)
    (signed! c)
    (let* ((r (or (repo-by-id (id-of id)) (missing))) (mode (mode-by c (user-by-id (hash-ref r 'owner_id)) r))) (when (not (at-least? mode 1)) (missing)) (set! (call-mode c) mode) (ok (repo-json c r)))))
(def code ["repository"])
(define-repo-api! "" code #f (lambda (c) (ok (repo-json c (call-repo c)))))

;;; Code. A name in the address or in ?ref= or ?sha=: an id, a tag, a branch, or the start of an id; and back from there: main~2, v1^.

(def (directory-of c) (repo-path (call-repo c)))
(def (empty? c) (on? (hash-ref (call-repo c) 'is_empty)))
(def (named-commit directory name)          ; => (id . kind), or #f
  (let (m (rx-find "^([^~^]+)((?:[~^][0-9]{0,6}){1,10})$" name))
    (if (not m) (plainly-named directory name)
      (let* ((from (plainly-named directory (cadr m))) (id (and from (commit-id directory (string-append (car from) (caddr m)))))) (and id (cons id "commit"))))))
(def (plainly-named directory name)
  (def (at kind ref) (let (id (commit-id directory ref)) (and id (cons id kind))))
  (and (ref-name? name)
       (or (and (object-id? name) (at "commit" name)) (at "tag" (string-append "refs/tags/" name)) (at "branch" (string-append "refs/heads/" name))
           (and (string=? name "HEAD") (at "commit" "HEAD")) (and (string-prefix? "refs/" name) (at "commit" name)) (and (rx-find "^[0-9a-f]{4,64}$" name) (at "commit" name)))))
(def (home-of c) (text (hash-ref (call-repo c) 'default_branch)))

(define-repo-api! "branches" code 1
  (lambda (c)
    (let* ((repo (call-repo c)) (directory (directory-of c)))
      (if (empty? c) (listed! c [] 0)
        (let-values (((l total) (found-page c "branch" "branch.repo_id = ? AND branch.is_deleted = 0" [(row-id repo)] "branch.commit_time DESC, branch.name")))
          (let (found (filter-map (lambda (b) (let* ((name (hash-ref b 'name)) (id (branch-commit directory name))) (and id (branch-json c repo name id)))) l))
            (listed! c found (- total (- (length l) (length found))))))))))
(define-repo-api! "branches/*" code 1
  (lambda (c name) (let (id (branch-commit (directory-of c) name)) (unless id (missing (string-append "branch does not exist [name: " name "]"))) (ok (branch-json c (call-repo c) name id)))))
(define-repo-api! "tags" code 1
  (lambda (c) (let (l (if (empty? c) [] (tag-list (directory-of c) "refs/tags/"))) (listed! c (map (cut tag-json (call-repo c) <>) (part-of l c)) (length l)))))
(define-repo-api! "tags/*" code 1
  (lambda (c name) (let (t (and (ref-name? name) (find (lambda (t) (string=? (cadr t) name)) (tag-list (directory-of c) (string-append "refs/tags/" name))))) (unless t (missing-as name)) (ok (tag-json (call-repo c) t)))))

(def (lines-of-ids s) (filter object-id? (string-split (or s "") #\newline)))
(def (commit-pages! c total count?)
  (let* ((size (page-size c)) (pages (quotient (+ total size -1) size)) (at (page-at c)) (t number->string))
    (paged! c total #t (append [(cons "X-Page" (t at)) (cons "X-PerPage" (t size))] (if count? [(cons "X-Total" (t total))] []) [(cons "X-PageCount" (t pages)) (cons "X-HasMore" (if (< at pages) "true" "false"))]))))
(define-repo-api! "commits" code 1
  (lambda (c)
    (when (empty? c) (stop 409 "Git Repository is empty."))
    (let* ((directory (directory-of c)) (sha (asked c "sha")) (path (asked c "path")) (not* (asked c "not")) (from (named-commit directory (if (string=? sha "") (home-of c) sha))) (without (and (not (string=? not* "")) (named-commit directory not*))) (size (page-size c)))
      (unless (and from (or without (string=? not* ""))) (missing))
      (let* ((what (append [(car from)] (if without [(string-append "^" (car without))] []) (if (string=? path "") ["--"] ["--" path]))) (count (string->number (string-trim (or (apply git-text directory "--literal-pathspecs" "rev-list" "--count" what) "0")))))
        (when (and (zero? count) (not (string=? path ""))) (missing-as "FileCommitsCount"))
        (let (ids (lines-of-ids (apply git-text directory "--literal-pathspecs" "log" "--format=%H" (string-append "--max-count=" (number->string size)) (string-append "--skip=" (number->string (* size (- (page-at c) 1)))) what)))
          (commit-pages! c count #t) (ok (map (cut commit-json c (call-repo c) <>) ids)))))))
(define-repo-api! "git/commits/:" code 1
  (lambda (c sha)
    (unless (rx-find "^[^\\s:?*\\[\\\\]+$" sha) (stop 422 (string-append "no valid ref or sha: " sha)))
    (let (m (rx-find "^(.+)\\.(diff|patch)$" sha))
      (when m (let (found (named-commit (directory-of c) (cadr m))) (unless found (missing-as (cadr m))) (raise (raw-diff (call-rq c) (directory-of c) (car found) (read-commit (directory-of c) (car found)) (caddr m))))))
    (let (found (named-commit (directory-of c) sha)) (unless found (missing-as sha)) (ok (commit-json c (call-repo c) (car found))))))

(def (clean-path names) (let (l (filter (lambda (n) (not (member n '("" ".")))) names)) (if (ormap (lambda (n) (or (string=? n "..") (string-ci=? n ".git"))) l) (missing) l)))
(def (contents c path)
  (if (empty? c) (ok [])
    (let* ((directory (directory-of c)) (repo (call-repo c)) (ref (let (r (string-trim (asked c "ref"))) (if (string=? r "") (home-of c) r))) (found (or (named-commit directory ref) (missing-as "GetContentsOrList" (string-append "object does not exist [id: " ref ", rel_path: ]")))) (id (car found)) (names (clean-path (string-split path #\/)))
           (e (and (pair? names) (or (entry-at directory id names) (missing-as "GetContentsOrList" (string-append "object does not exist [id: , rel_path: " (joined names "/") "]"))))) (whole (joined names "/")))
      (if (and e (not (equal? (entry-type e) "tree"))) (ok (contents-json repo directory id ref (cdr found) whole e (last-change directory id whole) #t))
        (let* ((folder (if e (string-append whole "/") "")) (l (list-tree directory (if e (entry-id e) (commit-tree (read-commit directory id))))) (changed (last-commits directory id folder (map entry-name l))))
          (ok (map (lambda (e) (contents-json repo directory id ref (cdr found) (string-append folder (entry-name e)) e (hash-ref changed (entry-name e) id) #f)) l)))))))
(define-repo-api! "contents" code 1 (lambda (c) (contents c "")))
(define-repo-api! "contents/*" code 1 contents)

;; a file as it is; where ?ref= isn't given the path may begin with a branch, a tag or a whole id
(def (by-path media?)
  (lambda (c path)
    (when (empty? c) (missing "repository is empty"))
    (let* ((directory (directory-of c)) (ref (string-trim (asked c "ref"))) (refs (all-refs directory)) (names (string-split path #\/))
           (begins (lambda (prefix) (let loop ((name (car names)) (rest (cdr names))) (let (r (assoc (string-append prefix name) refs)) (cond (r (cons (cdr r) rest)) ((null? rest) #f) (else (loop (string-append name "/" (car rest)) (cdr rest))))))))
           (place (cond ((not (string=? ref "")) (let (found (named-commit directory ref)) (and found (cons (car found) names)))) ((begins "refs/heads/")) ((begins "refs/tags/")) ((object-id? (car names)) (let (id (commit-id directory (car names))) (and id (cons id (cdr names)))))
                        (else (let (id (branch-commit directory (home-of c))) (and id (cons id names)))))) (names (if place (clean-path (cdr place)) (missing))) (e (and (pair? names) (entry-at directory (car place) names))))
      (unless (and e (equal? (entry-type e) "blob")) (missing))
      (let ((kind (if (equal? (entry-mode e) "120000") "symlink" "file")) (a (if media? (media-file (call-rq c) (row-id (call-repo c)) directory e) (raw-file (call-rq c) directory e))))
        (header! c "X-Gitea-Object-Type" kind) (header! c "X-Forgejo-Object-Type" kind) (header! c "Cache-Control" "private, max-age=300") (header! c "Access-Control-Expose-Headers" "Content-Disposition") a))))
(define-repo-api! "raw/*" code 1 (by-path #f))
(define-repo-api! "media/*" code 1 (by-path #t))
(define-repo-api! "languages" code 1
  (lambda (c) (ok (list->vector (append-all (map (lambda (r) [(hash-ref r 'language) (hash-ref r 'size)]) (rows "SELECT language, size FROM language_stat WHERE repo_id = ? ORDER BY size DESC" (row-id (call-repo c)))))))))

;;; Labels and milestones

(def talk ["issue"])
(def (either-unit! c) (unless (or (reads? c 2) (reads? c 3)) (missing))) ; labels and milestones say what the issues are about
;; labels and comments come all at once unless a page is asked for, whatever ?limit= says: so does Forgejo
(def (page-or-all c table condition values* order)
  (if (string=? (asked c "page") "")
    (let (l (apply rows (string-append "SELECT " (car (string-split table #\space)) ".* FROM " table " WHERE " condition " ORDER BY " order) values*)) (values l (length l)))
    (found-page c table condition values* order)))
(define-repo-api! "labels" talk #f
  (lambda (c)
    (either-unit! c)
    (let (order (assoc (asked c "sort") '(("reversealphabetically" . "name DESC") ("leastissues" . "num_issues") ("mostissues" . "num_issues DESC"))))
      (let-values (((l total) (page-or-all c "label" "repo_id = ?" [(row-id (call-repo c))] (if order (cdr order) "name")))) (paged! c total #f) (ok (map (cut label-json <> (call-repo c)) l))))))
(define-repo-api! "labels/:" talk #f
  (lambda (c id)
    (either-unit! c)
    (let* ((n (rx-find "^-?[0-9]{1,15}$" id)) (l (row (string-append "SELECT * FROM label WHERE repo_id = ? AND " (if n "id" "name") " = ?") (row-id (call-repo c)) (if n (string->number id) id)))) (unless l (missing)) (ok (label-json l (call-repo c))))))
(define-repo-api! "milestones" talk #f
  (lambda (c)
    (either-unit! c)
    (let* ((state (asked c "state")) (name (asked c "name")) (found (every-of [["repo_id = ?" (row-id (call-repo c))] (cond ((string=? state "closed") ["is_closed = 1"]) ((string=? state "open") ["is_closed = 0"]) (else #f)) (and (not (string=? name "")) ["lower(name) LIKE ? ESCAPE '\\'" (like (string-downcase name))])])))
      (let-values (((l total) (found-page c "milestone" (car found) (cdr found) "deadline_unix, name, id"))) (paged! c total #f) (ok (map milestone-json l))))))
(def (milestone-named c name)
  (or (and (rx-find "^[0-9]{1,15}$" name) (row "SELECT * FROM milestone WHERE repo_id = ? AND id = ?" (row-id (call-repo c)) (string->number name))) (row "SELECT * FROM milestone WHERE repo_id = ? AND name = ?" (row-id (call-repo c)) name)))
(define-repo-api! "milestones/:" talk #f (lambda (c id) (either-unit! c) (ok (milestone-json (or (milestone-named c id) (missing))))))

;;; Issues

;; the unit of what is asked for: both, one, or it isn't there
(def (kinds! c) (let ((i? (reads? c 2)) (p? (reads? c 3))) (cond ((and i? p?) #f) (i? ["issue.is_pull = 0"]) (p? ["issue.is_pull = 1"]) (else (missing)))))
(def (in-time c column) (let ((since (asked-time c "since")) (before (asked-time c "before"))) [(and (> since 0) [(string-append column " >= ?") since]) (and (> before 0) [(string-append column " <= ?") before])]))
(def (asked-user c name) (let (n (asked c name)) (if (string=? n "") #f (row-id (or (user-by-name n) (missing (string-append "user does not exist [uid: 0, name: " n "]")))))))
(def sorts '("oldest" "recentupdate" "leastupdate" "mostcomment" "leastcomment" "nearduedate" "farduedate"))
(def (known-order s) (order (if (member s sorts) s "")))
(define-repo-api! "issues" talk #f
  (lambda (c)
    (let* ((repo (call-repo c)) (id (row-id repo)) (both (kinds! c)) (state (asked c "state")) (type (asked c "type")) (q (string-trim (asked c "q"))) (split (lambda (name) (filter (lambda (s) (not (string=? s ""))) (string-split (asked c name) #\,))))
           (labels (filter-map (lambda (n) (value "SELECT id FROM label WHERE (repo_id = ? OR org_id = ?) AND name = ?" id (hash-ref repo 'owner_id) n)) (split "labels"))) (miles (filter-map (lambda (n) (let (m (milestone-named c n)) (and m (row-id m)))) (split "milestones")))
           (by (asked-user c "created_by")) (to (asked-user c "assigned_by")) (named (asked-user c "mentioned_by")) (by-way (known-order (string-downcase (asked c "sort")))))
      (when (or (and (string=? type "pulls") (not (reads? c 3))) (and (string=? type "issues") (not (reads? c 2)))) (missing))
      (let (found (every-of (append [["issue.repo_id = ?" id] both (cond ((string=? type "pulls") ["issue.is_pull = 1"]) ((string=? type "issues") ["issue.is_pull = 0"]) (else #f)) (cond ((string=? state "all") #f) ((string=? state "closed") ["issue.is_closed = 1"]) (else ["issue.is_closed = 0"]))
                                     (and (not (string=? q "")) (words-condition (tokens q))) (and (pair? miles) (cons (string-append "issue.milestone_id IN " (places miles)) miles)) (and by (poster-condition by)) (and to (assignee-condition to)) (and named (mention-condition named))]
                                    (map (lambda (l) ["issue.id IN (SELECT issue_id FROM issue_label WHERE label_id = ?)" l]) labels) (in-time c "issue.updated_unix"))))
        (let-values (((l total) (found-page c "issue" (car found) (cdr found) by-way))) (listed! c (map (cut issue-json c <> repo) l) total))))))
(def (the-issue c index)
  (let* ((n (id-of index)) (i (or (issue-row (call-repo c) n) (missing-as "IsErrIssueNotExist" (string-append "issue does not exist [id: 0, repo_id: " (number->string (row-id (call-repo c))) ", index: " (number->string n) "]")))))
    (unless (reads? c (if (on? (hash-ref i 'is_pull)) 3 2)) (missing)) i))
(define-repo-api! "issues/comments" talk #f
  (lambda (c)
    (let (found (every-of (append [["issue.repo_id = ? AND comment.type = 0" (row-id (call-repo c))] (kinds! c)] (in-time c "comment.updated_unix"))))
      (let-values (((l total) (page-or-all c "comment JOIN issue ON issue.id = comment.issue_id" (car found) (cdr found) "comment.created_unix, comment.id"))) (paged! c total #f) (ok (map (lambda (m) (comment-json m (issue-by-id (hash-ref m 'issue_id)) (call-repo c))) l))))))
(define-repo-api! "issues/comments/:" talk #f
  (lambda (c id)
    (let* ((m (or (row "SELECT * FROM comment WHERE id = ?" (id-of id)) (missing (string-append "comment does not exist [id: " id ", issue_id: 0]")))) (i (issue-by-id (hash-ref m 'issue_id))))
      (unless (and i (eqv? (hash-ref i 'repo_id) (row-id (call-repo c))) (reads? c (if (on? (hash-ref i 'is_pull)) 3 2))) (missing))
      (if (eqv? (hash-ref m 'type) 0) (ok (comment-json m i (call-repo c))) (make-answer 204 (cdr api-headers) (u8vector))))))
(def (pinned-ones c pull?) (rows "SELECT * FROM issue WHERE repo_id = ? AND is_pull = ? AND pin_order > 0 ORDER BY pin_order, id" (row-id (call-repo c)) (if pull? 1 0)))
(define-repo-api! "issues/pinned" talk 2 (lambda (c) (ok (map (cut issue-json c <> (call-repo c)) (pinned-ones c #f)))))
(define-repo-api! "issues/:" talk #f (lambda (c index) (ok (issue-json c (the-issue c index) (call-repo c)))))
(define-repo-api! "issues/:/comments" talk #f
  (lambda (c index)
    (let* ((i (the-issue c index)) (found (every-of (append [["issue_id = ? AND type = 0" (row-id i)]] (in-time c "updated_unix")))) (l (apply rows (string-append "SELECT * FROM comment WHERE " (car found) " ORDER BY created_unix, id") (cdr found))))
      (paged! c (length l) #f) (ok (map (cut comment-json <> i (call-repo c)) l)))))
(define-repo-api! "issues/:/labels" talk #f (lambda (c index) (ok (labels-json (row-id (the-issue c index)) (call-repo c)))))

;;; Pull requests

(def (open! c) (when (or (empty? c) (on? (hash-ref (call-repo c) 'is_mirror))) (missing)))   ; neither has pull requests
(def (every-asked c name) (filter-map (lambda (p) (and (equal? (car p) name) (cdr p) (not (string=? (cdr p) "")) (cdr p))) (rq-query (call-rq c))))
(define-repo-api! "pulls" code 3
  (lambda (c)
    (open! c)
    (let* ((repo (call-repo c)) (id (row-id repo)) (state (string-trim (asked c "state"))) (sort (string-trim (asked c "sort"))) (labels (map (lambda (s) (let (n (id-of s)) (if (zero? n) (stop 422 "labels are ids") n))) (every-asked c "labels"))) (milestone (asked-number c "milestone")) (poster (asked c "poster"))
           (branch (lambda (name) (let (b (string-trim (asked c name))) (and (not (string=? b "")) [(string-append "pull_request." name "_branch = ?") b])))) (by (and (not (string=? poster "")) (row-id (or (user-by-name poster) (stop 400 (string-append "user does not exist [uid: 0, name: " poster "]"))))))
           (found (every-of [["pull_request.base_repo_id = ?" id] (state-condition state) (and (pair? labels) (cons (string-append "issue.id IN (SELECT issue_id FROM issue_label WHERE label_id IN " (places labels) ")") labels)) (and (> milestone 0) ["issue.milestone_id = ?" milestone]) (and by ["issue.poster_id = ?" by]) (branch "base") (branch "head")]))
           (by-time "issue.created_unix DESC, issue.id DESC") (by-way (cond ((string=? sort "recentclose") (string-append "issue.closed_unix DESC, " by-time)) ((string=? sort "priority") (string-append "issue.priority DESC, " by-time)) (else (known-order sort)))))
      (let-values (((l total) (found-page c "pull_request JOIN issue ON issue.id = pull_request.issue_id" (car found) (cdr found) by-way))) (listed! c (map (lambda (pr) (pull-json c pr (issue-by-id (hash-ref pr 'issue_id)) repo)) l) total)))))
(def (the-pull c index) (or (row "SELECT * FROM pull_request WHERE base_repo_id = ? AND \"index\" = ?" (row-id (call-repo c)) (id-of index)) (missing)))
(def (ends-of c pr)                         ; (base . head), ids: what the request changes is between them
  (let* ((directory (directory-of c)) (head (commit-id directory (head-ref pr))) (old (commit-id* directory (text (hash-ref pr 'merge_base)))) (branch (and (not (on? (hash-ref pr 'has_merged))) (branch-commit directory (text (hash-ref pr 'base_branch))))) (base (or (and head branch (merge-base directory branch head)) old)))
    (if (and head base) (cons base head) (missing "the commits of this pull request are gone"))))
(define-repo-api! "pulls/pinned" code 3 (lambda (c) (ok (map (lambda (i) (pull-json c (row "SELECT * FROM pull_request WHERE issue_id = ?" (row-id i)) i (call-repo c))) (pinned-ones c #t)))))
(define-repo-api! "new_pin_allowed" code #f
  (lambda (c)
    (let (room? (lambda (pull?) (< (length (pinned-ones c pull?)) (or (string->number (setting "repository.issue.MAX_PINNED" "3")) 3))))
      (ok (vector "issues" (room? #f) "pull_requests" (room? #t))))))
(define-repo-api! "pulls/:" code 3
  (lambda (c index)
    (let (m (rx-find "^([0-9]{1,15})\\.(diff|patch)$" index))
      (if m
        (let* ((pr (the-pull c (cadr m))) (directory (directory-of c)) (head (commit-id directory (head-ref pr))) (base (commit-id* directory (text (hash-ref pr 'merge_base)))))
          (unless (and head base) (missing)) ((pull-download) (call-rq c) directory (issue-by-id (hash-ref pr 'issue_id)) (caddr m)))
        (let (pr (the-pull c index)) (ok (pull-json c pr (issue-by-id (hash-ref pr 'issue_id)) (call-repo c))))))))
(define-repo-api! "pulls/:/commits" code 3
  (lambda (c index)
    (let* ((ends (ends-of c (the-pull c index))) (ids (commits-between (directory-of c) (car ends) (cdr ends)))) (commit-pages! c (length ids) #f) (ok (map (cut commit-json c (call-repo c) <> stat?: #t) (part-of ids c))))))
(define-repo-api! "pulls/:/files" code 3
  (lambda (c index)
    (let* ((pr (the-pull c index)) (ends (ends-of c pr)) (directory (directory-of c)) (from (repo-by-id (hash-ref pr 'head_repo_id))) (repo (if (and from (can? (mode-by c (user-by-id (hash-ref from 'owner_id)) from) from 1 1)) from (call-repo c)))
           (space (assoc (asked c "whitespace") '(("ignore-all" . "-w") ("ignore-change" . "-b") ("ignore-eol" . "--ignore-space-at-eol")))) (all (read-diff directory (append (if space [(cdr space)] []) [(car ends) (cdr ends) "--"]) 0 repo-id: (row-id (call-repo c)))) (skip (asked c "skip-to"))
           (files (if (string=? skip "") all (let loop ((l all)) (cond ((null? l) all) ((string=? (dfile-name (car l)) skip) l) (else (loop (cdr l))))))) (part (part-of files c)))
      (commit-pages! c (length files) #f) (ok (if (and (null? part) (> (page-at c) 1)) null (map (cut changed-file-json <> repo (cdr ends)) part))))))
