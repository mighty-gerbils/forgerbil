;;; brought.ss: what forges.ss has read elsewhere (topics, milestones, labels, releases with their files, issues, comments, pull requests, reviews) as
;;; rows here, in Forgejo's order (services/migrations/gitea_uploader.go, update.go). Who wrote something keeps the name they had there; it is shown as
;;; an account's here only when that is certain: A SECURITY BOUNDARY, or a server of somebody's own could put words into anybody's mouth.
;;; Nothing asks the other server, or git, inside a transaction. mirrors.ss calls this once the code is there; the repository shows nothing until all is.
(import :std/string/misc (only-in :std/encoding/json string->json) "../text/patterns" "../template/value" "settings" "helpers" "db" "git" "model" "events" (only-in "web" log-line) (only-in "issue-write" id-of now insert! count-comments!) (only-in "issue-sets" colour-of) (only-in "issues" unique) (only-in "hook-sender" read-by-parts)
        "pushes" (only-in "pulls" lines-of-diff merge-base) (only-in "reviews" cut-around code-lines) (only-in "releases" short-name) "files" (only-in "pictures" give-picture! picture-fault) (only-in "repo-changes" its-tables sorted-topics add-topic! most-topics)
        (only-in "sources" sources-of-type config-of) (only-in "providers" kind-named kind-ends) "tasks" "forges" (only-in "onedev" onedev) (only-in "codebase" codebase) (only-in "pagure" pagure) (only-in "bitbucket" bitbucket))
(export bring-items! drop-items! wants?)

;; milestones, labels: name => id. issues: number => (id . when it was made). people: (id . name) => an account's id, or 0
;; sources: the ways to sign in here that lead to that very forge. said: (number . the comment's id there) => [its id here, who, its first line].
;; opened: pull requests to look at when all is there
(defstruct bringing (doer repo forge directory milestones labels issues people sources heads said opened) final: #t)

(def (wants? given) (ormap given '("issues" "pull_requests" "labels" "milestones" "releases")))
;; say: (say "key" x …) tells who waits how far it is. info: what forge-info gave
(def (bring-items! doer repo f directory info given say until)
  (def (go-on!) (when (until) (error "canceled")))
  (let ((b (make-bringing doer repo f directory (make-hash-table) (make-hash-table) (make-hash-table) (make-hash-table) (sources-for f) (make-hash-table) (make-hash-table) [])) (issues? (and (given "issues") #t)) (pulls? (and (given "pull_requests") (not (gogs? f)) #t)))
    (say "migrate.in_progress.topics") (put-topics! repo (hash-ref info 'topics)) (put-picture! f repo (hash-ref info 'picture))
    (when (given "milestones") (say "migrate.in_progress.milestones") (let (l (forge-milestones f)) (go-on!) (in-pieces l (cut put-milestone! b <>))))
    (when (given "labels") (say "migrate.in_progress.labels") (let (l (forge-labels f)) (go-on!) (in-pieces l (cut put-label! b <>))))
    (when (given "releases") (say "migrate.in_progress.releases") (let (seen (make-hash-table)) (for-each (lambda (r) (go-on!) (let (tag (hash-ref r 'tag)) (unless (hash-ref seen tag #f) (hash-put! seen tag #t) (put-release! b r)))) (forge-releases f))))
    (parameterize ((shifts (if (and (gitlab? f) issues?) (last-issue f) 0)))
      (when issues?
        (say "migrate.in_progress.issues")
        (let (n 0)
          (forge-issues f
            (lambda (l)
              (go-on!)
              (let (l (new-ones b l))
                (in-transaction (lambda () (for-each (lambda (i) (put-issue! b i #f)) l)))
                (put-comments-of! b l go-on!)
                (set! n (+ n (length l))) (say "migrate.in_progress.issues.progress" n))))))
      (when pulls?
        (say "migrate.in_progress.pulls")
        (let (n 0)
          (forge-pulls f
            (lambda (l)
              (go-on!)
              (let* ((l (new-ones b l)) (l (map (lambda (p) (cons p (settle-git! b p))) l)))
                (in-transaction (lambda () (for-each (lambda (p) (put-pull! b (car p) (cdr p))) l)))
                (put-comments-of! b (map car l) go-on!)
                (for-each (lambda (p) (go-on!) (put-reviews! b (forge-reviews f (car p)) (cdr p))) l)
                (set! n (+ n (length l))) (say "migrate.in_progress.pulls.progress" n))))))
      (when (and (all-at-once? f) (or issues? pulls?)) (forge-all-comments f (lambda (l) (go-on!) (in-pieces l (cut put-comment! b <>))) issues? pulls?)))
    (go-on!) (in-transaction (lambda () (count-all! repo)))
    (bringing-opened b)))                   ; => rows of pull requests: whether they can be merged is looked at when the repository is there

(def (in-pieces l put!) (let loop ((l l)) (when (pair? l) (let-values (((some rest) (split-at* l 100))) (in-transaction (lambda () (for-each put! some))) (loop rest)))))
(def (split-at* l n) (let loop ((l l) (n n) (out [])) (if (or (null? l) (= n 0)) (values (reverse out) l) (loop (cdr l) (- n 1) (cons (car l) out)))))
;; while pages are read something new may come and push another onto the next page once more
(def (new-ones b l) (filter (lambda (i) (let (n (hash-ref i 'number)) (and (not (hash-ref (bringing-issues b) n #f)) (begin (hash-put! (bringing-issues b) n #t) #t)))) l))

;; what an attempt before this one has left
(def (drop-items! repo) (patiently 300 (lambda () (drop-items-now! repo))))
(def (drop-items-now! repo)
  (let (id (id-of repo))
    (when (ormap (lambda (t) (value (string-append "SELECT repo_id FROM " t " WHERE repo_id = ? LIMIT 1") id)) '("issue" "label" "milestone" "release" "attachment" "repo_topic"))
      (in-transaction
       (lambda ()
         (drop-files! (rows "SELECT * FROM attachment WHERE repo_id = ?" id))
         (run! "UPDATE topic SET repo_count = repo_count - 1 WHERE id IN (SELECT topic_id FROM repo_topic WHERE repo_id = ?)" id)
         (for-each (lambda (t) (when (member (car (string-split t #\space)) '("reaction" "issue_label" "review" "comment" "pull_request" "label" "milestone" "release" "repo_topic" "issue" "issue_index" "issue_user")) (run! (string-append "DELETE FROM " t) id))) its-tables))))))

;;; Who

;; ways to sign in here whose service is this forge, not only one of its kind: anybody can have a GitLab in which they are number 1
(def (sources-for f)
  (filter-map
   (lambda (s)
     (with-catch false
       (lambda ()
         (let* ((cfg (config-of s)) (name (hash-ref cfg "Provider" "")) (url (if (string=? name "openidConnect") (hash-ref cfg "OpenIDConnectAutoDiscoveryURL" "") (let-values (((auth _) ((kind-ends (kind-named name)) cfg))) auth))))
           (and (member name '("github" "gitlab" "gitea" "forgejo" "openidConnect")) (string? url) (under? url (forge-base f)) (id-of s))))))
   (sources-of-type 6)))
(def (account-of b p)                       ; => an id, or 0
  (let (known (bringing-people b))
    (or (hash-ref known p #f)
        (let* ((f (bringing-forge b)) (id (car p))
               (found (cond ((or (<= id 0) (dialect-of f)) #f)
                            ;; just its address, not one below it: there lie files that anybody here may write
                            ((string=? (app-url) (string-append (forge-base f) "/")) (value "SELECT id FROM user WHERE id = ? AND name = ? AND type = 0" id (cdr p))) ; this very server
                            (else (ormap (lambda (s) (value "SELECT user_id FROM external_login_user WHERE login_source_id = ? AND external_id = ?" s (number->string id))) (bringing-sources b))))))
          (hash-put! known p (or found 0)) (or found 0)))))
;; => the fields of a row; column: how it calls them
(def (whose b p column)
  (let (id (account-of b p)) (if (> id 0) [column id 'original_author "" 'original_author_id 0] [column -1 'original_author (cdr p) 'original_author_id (car p)])))

;;; Topics, the picture, milestones, labels

(def (put-topics! repo l)
  (let-values (((good _) (sorted-topics l)))
    (unless (null? good)
      (in-transaction
       (lambda () (for-each (cut add-topic! repo <>) (let-values (((some _) (split-at* good most-topics))) some)) (run! "UPDATE repository SET topics = ? WHERE id = ?" (go-json (map (cut hash-ref <> 'name) (rows "SELECT topic.name FROM topic JOIN repo_topic ON repo_topic.topic_id = topic.id WHERE repo_topic.repo_id = ? ORDER BY topic.name" (id-of repo)))) (id-of repo)))))))
(def (put-picture! f repo url)              ; not worth failing for. Only one it keeps itself
  (when (under? url (forge-base f))
    (with-catch (lambda (e) (log-line "error: the picture of a repository can't be brought: " (if (fault-of-forge? e) (fault-of-forge-words e) (call-with-output-string (cut display-exception e <>)))))
      (lambda () (let (bytes (get-picture f url)) (unless (picture-fault bytes) (give-picture! 'repository repo bytes)))))))
(def (put-milestone! b m)
  (let* ((created (or (hash-ref m 'created) (hash-ref m 'updated) (hash-ref m 'deadline) (now))) (closed? (hash-ref m 'closed?)))
    (hash-put! (bringing-milestones b) (hash-ref m 'title)
      (insert! "milestone" 'repo_id (id-of (bringing-repo b)) 'name (hash-ref m 'title) 'content (hash-ref m 'content) 'is_closed (if closed? 1 0) 'num_issues 0 'num_closed_issues 0 'completeness 0 'created_unix created 'updated_unix (now)
        'deadline_unix (or (hash-ref m 'deadline) 253370764800) 'closed_date_unix (or (and closed? (hash-ref m 'closed)) 0)))))
(def (put-label! b l)
  (let ((at (now)) (colour (colour-of (hash-ref l 'colour))))
    (hash-put! (bringing-labels b) (hash-ref l 'name)
      (insert! "label" 'repo_id (id-of (bringing-repo b)) 'org_id 0 'name (hash-ref l 'name) 'exclusive (if (hash-ref l 'exclusive?) 1 0) 'description (hash-ref l 'description) 'color (or colour "#ffffff") 'num_issues 0 'num_closed_issues 0 'created_unix at 'updated_unix at 'archived_unix 0))))

;;; Releases. Their files come first, then the row

(def (put-release! b r)
  (let* ((f (bringing-forge b)) (repo (bringing-repo b)) (directory (bringing-directory b)) (tag (hash-ref r 'tag)) (created (or (hash-ref r 'created) (now))) (sha (and (not (string=? tag "")) (commit-id directory (string-append "refs/tags/" tag)))) (done? #f)
         (files (map (lambda (a) (cons a #f)) (hash-ref r 'files))))
    (unwind-protect
     (begin
       (for-each (lambda (a) (when (hash-ref (car a) 'own?) (set-cdr! a (bring-file f (car a))))) files)
       (in-transaction
        (lambda ()
          (let (id (apply insert! "release" 'repo_id (id-of repo) 'tag_name tag 'lower_tag_name (string-downcase tag) 'target (hash-ref r 'target) 'title (hash-ref r 'title) 'sha1 (or sha "") 'hide_archive_links (if (hash-ref r 'no-archives?) 1 0) 'num_commits (if sha (commit-count directory sha) 0) 'note (hash-ref r 'content)
                     'is_draft (if (hash-ref r 'draft?) 1 0) 'is_prerelease (if (hash-ref r 'early?) 1 0) 'is_tag 0 'created_unix created (whose b (hash-ref r 'person) 'publisher_id)))
            (for-each
             (lambda (x)
               (let* ((a (car x)) (kept (cdr x)) (url (if kept "" (hash-ref a 'url))))
                 (when (or kept (web? url))
                   (insert! "attachment" 'uuid (if kept (car kept) (new-uuid)) 'uploader_id 0 'repo_id (id-of repo) 'issue_id 0 'release_id id 'comment_id 0 'name (short-name (hash-ref a 'name)) 'download_count (hash-ref a 'count) 'size (if kept (cdr kept) 0) 'created_unix (or (hash-ref a 'created) created) 'external_url url))))
             files))))
       (set! done? #t))
     (unless done? (for-each (lambda (x) (when (cdr x) (drop-kept! (cadr x)))) files)))))
(def (web? url) (and (<= (string-length url) 2000) (rx-find "^https?://[^/?#@\\s]+([/?#][^\\s[:cntrl:]]*)?$" url) #t))
(def (bring-file f a)                       ; => (uuid . size), or #f: too large for here, so its address is kept
  (let ((size (hash-ref a 'size)) (most (largest-brought)))
    (and (or (not size) (<= size most))
         (get-file f (hash-ref a 'url) (lambda (reader length) (and (or (not length) (<= length most)) (keep-file! (lambda (take) (read-by-parts reader length most take)))))))))

;;; Issues

(def (put-labels! b id names) (for-each (lambda (l) (insert! "issue_label" 'issue_id id 'label_id l)) (unique (filter-map (lambda (n) (hash-ref (bringing-labels b) n #f)) names))))
(def (put-reactions! b issue comment l)
  (let (seen [])
    (for-each
     (lambda (r)
       (let* ((who (whose b (cdr r) 'user_id)) (key (cons (car r) who)))
         (unless (member key seen) (set! seen (cons key seen)) (apply insert! "reaction" 'type (car r) 'issue_id issue 'comment_id comment 'created_unix (now) who))))
     l)))
(def (put-issue! b i pull?)                 ; => its id
  (let* ((repo (bringing-repo b)) (n (hash-ref i 'number)) (closed (hash-ref i 'closed)) (closed? (hash-ref i 'closed?)) (merged-at (and pull? (hash-ref i 'merged-at))) (created (or (hash-ref i 'created) closed merged-at (now))) (updated (or (hash-ref i 'updated) (if pull? created (or closed (now)))))
         (title (let (t (hash-ref i 'title)) (if (and pull? (hash-ref i 'draft?) (not (unfinished? t))) (string-append (car (unfinished-prefixes)) " " t) t)))
         (id (apply insert! "issue" 'repo_id (id-of repo) 'index n 'name (cut-at title 255) 'content (hash-ref i 'content) 'content_version 0 'milestone_id (hash-ref (bringing-milestones b) (hash-ref i 'milestone) 0) 'priority 0 'is_closed (if closed? 1 0) 'is_pull (if pull? 1 0) 'num_comments 0
                    'ref "" 'pin_order 0 'deadline_unix 0 'created 0 'created_unix created 'updated_unix updated 'closed_unix (or (and (or closed? (not pull?)) closed) 0) 'is_locked (if (hash-ref i 'locked?) 1 0) (whose b (hash-ref i 'person) 'poster_id))))
    (put-labels! b id (hash-ref i 'labels)) (put-reactions! b id 0 (hash-ref i 'reactions))
    (hash-put! (bringing-issues b) n (cons id created)) id))
(def (unfinished-prefixes) (let (l (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split (setting "repository.pull-request.WORK_IN_PROGRESS_PREFIXES" "WIP:,[WIP]") #\,)))) (if (null? l) ["WIP:"] l)))
(def (unfinished? title) (let (t (string-upcase title)) (ormap (lambda (p) (string-prefix? (string-upcase p) t)) (unfinished-prefixes))))

(def (put-comments-of! b l go-on!)          ; issue by issue, unless the other server gives all at once
  (unless (all-at-once? (bringing-forge b))
    (for-each (lambda (i) (go-on!) (in-pieces (forge-comments (bringing-forge b) i) (cut put-comment! b <>))) l)))
(def (issue-numbered b n) (let (x (hash-ref (bringing-issues b) n #f)) (and (pair? x) x)))
(def (put-comment! b c)
  (let (issue (issue-numbered b (hash-ref c 'issue))) ; none: one that wasn't brought
    (when issue
      (let* ((at (or (hash-ref c 'created) (cdr issue)))
             (id (comment! b (car issue) (hash-ref c 'kind) (string-append (answering b c) (hash-ref c 'content)) (hash-ref c 'person) at (or (hash-ref c 'updated) at) 'old_ref (hash-ref c 'from) 'new_ref (hash-ref c 'to))))
        (when (hash-ref c 'id #f) (hash-put! (bringing-said b) (cons (hash-ref c 'issue) (hash-ref c 'id)) [id (cdr (hash-ref c 'person)) (let (l (string-split (hash-ref c 'content) #\newline)) (if (null? l) "" (rx-replace "\r$" (car l) "")))]))
        (put-reactions! b (car issue) id (hash-ref c 'reactions)) (count-comments! (car issue))))))
;; an answer to another comment begins with what it answers, as the button "quote reply" does it. Only Bitbucket's say so
(def (answering b c)
  (let* ((n (hash-ref c 'issue)) (to (hash-ref c 'answers #f)) (said (and to (hash-ref (bringing-said b) (cons n to) #f))))
    (if (not said) ""
      (with ([id who line] said)
        (string-append "@" (if (string=? who "") "Ghost" who) " wrote in " (app-url) (substring (repo-link (bringing-repo b)) 1 (string-length (repo-link (bringing-repo b)))) "/pulls/" (number->string n) "#issuecomment-" (number->string id) ":\n> " line "\n\n")))))
(def comment-fields
  '(label_id 0 old_project_id 0 project_id 0 old_milestone_id 0 milestone_id 0 time_id 0 assignee_id 0 removed_assignee 0 assignee_team_id 0 resolve_doer_id 0 old_title "" new_title "" old_ref "" new_ref "" dependent_issue_id 0 commit_id 0 line 0 extra_lines_count 0 tree_path ""
    content_version 0 patch "" commit_sha "" review_id 0 invalidated 0 ref_repo_id 0 ref_issue_id 0 ref_comment_id 0 ref_action 0 ref_is_pull 0))
(def (comment! b issue kind content person created updated . more)
  (apply insert! "comment" 'type kind 'issue_id issue 'content content 'created_unix created 'updated_unix updated
    (append (let loop ((l comment-fields)) (if (null? l) [] (cons* (car l) (let (x (memq (car l) more)) (if x (cadr x) (cadr l))) (loop (cddr l))))) (whose b person 'poster_id))))

;;; Pull requests

;; what git has to know: where the branch ends, by the name the pull request has here. => a table: head (its commit or #f) base (where it left the other branch, or "") branch
(def (settle-git! b p)
  (let* ((directory (bringing-directory b)) (n (hash-ref p 'number)) (there (lambda (id) (and (not (string=? id "")) (commit-id directory id)))) (head (there (hash-ref p 'head-id))) (base (there (hash-ref p 'base-id)))
         (branch (if (and (hash-ref p 'fork?) (not (hash-ref p 'closed?))) (or (and head (not (string=? (hash-ref p 'head) "")) (branch-for! b p head)) "unknown repository") (let (s (hash-ref p 'head)) (if (string=? s "") "unknown repository" s)))))
    (when head (git-text directory "update-ref" "--no-deref" (string-append "refs/pull/" (number->string n) "/head") head))
    (let* ((home (and head (not (string=? (hash-ref p 'base) "")) (branch-commit* directory (hash-ref p 'base)))) (left (and head (or base home) (merge-base directory (or base home) head))))
      (hash (head head) (branch branch) (base (cond ((and left (not (string=? left head))) left) (base base) (left left) (else (hash-ref p 'base-id))))))))
(def (branch-commit* directory name) (commit-id directory (string-append "refs/heads/" name)))
;; the other server has the commits of forks' branches among its own (refs/pull/…), so no fork is asked for them. The branch is called <owner>/<name>. => or #f
(def (branch-for! b p head)
  (let* ((directory (bringing-directory b)) (heads (bringing-heads b)) (name (string-append (hash-ref p 'head-owner) "/" (hash-ref p 'head))) (key (cons name head)) (aside (string-append "head-pr-" (number->string (hash-ref p 'number)) "/" (hash-ref p 'head)))
         (new! (lambda (s) (and (good-name? s) (or (equal? head (branch-commit* directory s)) (and (git-text directory "update-ref" "--create-reflog" (string-append "refs/heads/" s) head "0000000000000000000000000000000000000000") #t)) s))))
    (or (hash-ref heads key #f) (let (s (or (new! name) (new! aside))) (when s (hash-put! heads key s)) s))))
(def (put-pull! b p git)
  (let* ((repo (id-of (bringing-repo b))) (id (put-issue! b p #t)) (merged? (and (hash-ref p 'merged?) (hash-ref p 'merged-at) #t))
         (row* (insert! "pull_request" 'type 0 'status 0 'conflicted_files "null" 'commits_ahead 0 'commits_behind 0 'changed_protected_files "null" 'issue_id id 'index (hash-ref p 'number) 'head_repo_id repo 'base_repo_id repo 'head_branch (cut-at (hash-ref git 'branch) 255) 'base_branch (hash-ref p 'base)
                  'merge_base (hash-ref git 'base) 'allow_maintainer_edit 0 'has_merged (if (hash-ref p 'merged?) 1 0) 'merged_commit_id (if merged? (hash-ref p 'merged-as) "") 'merger_id (if merged? (id-of (bringing-doer b)) 0) 'merged_unix (if merged? (hash-ref p 'merged-at) 0) 'flow (hash-ref p 'flow))))
    (unless (or (hash-ref p 'closed?) (hash-ref p 'merged?)) (set! (bringing-opened b) (cons row* (bringing-opened b))))))

;;; Reviews

(def (put-reviews! b l git)
  (let* ((directory (bringing-directory b)) (diffs (make-hash-table)) (head (hash-ref git 'head)) (base (hash-ref git 'base))
         (l (map (lambda (r) (cons r (filter-map (lambda (m) (and (not (string=? (hash-ref m 'hunk) "")) (cons m (part-of-diff directory diffs base head m)))) (hash-ref r 'remarks)))) l)))
    (in-pieces l
      (lambda (x)
        (let* ((r (car x)) (issue (issue-numbered b (hash-ref r 'issue))) (at (or (hash-ref r 'created) (cdr issue)))
               (id (apply insert! "review" 'type (hash-ref r 'kind) 'reviewer_team_id 0 'issue_id (car issue) 'content (hash-ref r 'content) 'official (if (hash-ref r 'official?) 1 0) 'commit_id "" 'stale 0 'dismissed 0 'created_unix at 'updated_unix at (whose b (hash-ref r 'person) 'reviewer_id))))
          (comment! b (car issue) 22 (hash-ref r 'content) (hash-ref r 'person) at at 'review_id id)
          (for-each
           (lambda (m)
             (let* ((patch (cdr m)) (m (car m)) (created (or (hash-ref m 'created) at)) (person (let (p (hash-ref m 'person)) (if (string=? (cdr p) "") (hash-ref r 'person) p))) (commit (hash-ref m 'commit)))
              (let-values (((line extra) (lines-meant m)))
               (comment! b (car issue) 21 (hash-ref m 'content) person created (or (hash-ref m 'updated) created) 'review_id id 'line (if (zero? line) 1 line) 'extra_lines_count extra 'tree_path (inner-path (hash-ref m 'path)) 'patch patch 'commit_sha (if (string=? commit "") (or head "") commit)))))
           (cdr x))
          (count-comments! (car issue)))))))
;; => its first line (below 0: on the old side) and how many come after it; of more lines than a remark may have here the last
(def (lines-meant m)
  (let* ((line (hash-ref m 'line)) (extra (hash-ref m 'extra 0)) (most (- (code-lines) 1)) (over (max 0 (- extra most)))) (values (if (< line 0) (- line over) (+ line over)) (- extra over))))
(def (inner-path s)                         ; never out of the repository
  (let loop ((l (string-split s #\/)) (out [])) (cond ((null? l) (joined (reverse out) "/")) ((member (car l) '("" ".")) (loop (cdr l) out)) ((string=? (car l) "..") (loop (cdr l) (if (null? out) out (cdr out)))) (else (loop (cdr l) (cons (car l) out))))))
;; the lines around it as this server's git has them; those the other server showed when the commits aren't here
(def (part-of-diff directory diffs base head m)
  (let*-values (((path) (inner-path (hash-ref m 'path))) ((line extra) (lines-meant m)) ((most) (or (string->number (setting "ui.CODE_COMMENT_LINES" "4")) 4))
         ((lines) (cond ((or (not head) (string=? base "") (string=? path "")) []) ((hash-ref diffs path #f) => values) (else (let (l (if (commit-id directory base) (lines-of-diff directory base head path) [])) (hash-put! diffs path l) l))))
         ((piece) (if (or (null? lines) (zero? line)) "" (cut-around lines (+ (abs line) extra) (< line 0) (+ most extra)))))
    (if (and (string=? piece "") (string-prefix? "@@ " (hash-ref m 'hunk))) (string-append "diff --git a/" path " b/" path "\n--- a/" path "\n+++ b/" path "\n" (hash-ref m 'hunk)) piece)))

;;; Counting

(def (count-all! repo)
  (let (id (id-of repo))
    (run! "UPDATE repository SET num_milestones = (SELECT count(*) FROM milestone WHERE repo_id = ?), num_closed_milestones = (SELECT count(*) FROM milestone WHERE repo_id = ? AND is_closed = 1) WHERE id = ?" id id id)
    (run! "UPDATE label SET num_issues = (SELECT count(*) FROM issue_label WHERE label_id = label.id), num_closed_issues = (SELECT count(*) FROM issue_label JOIN issue ON issue_label.issue_id = issue.id WHERE issue_label.label_id = label.id AND issue.is_closed = 1) WHERE repo_id = ?" id)
    (run! "UPDATE milestone SET num_issues = (SELECT count(*) FROM issue WHERE milestone_id = milestone.id), num_closed_issues = (SELECT count(*) FROM issue WHERE milestone_id = milestone.id AND issue.is_closed = 1) WHERE repo_id = ?" id)
    (run! "UPDATE milestone SET completeness = 100 * num_closed_issues / (CASE WHEN num_issues > 0 THEN num_issues ELSE 1 END) WHERE repo_id = ?" id)
    (run! "DELETE FROM issue_index WHERE group_id = ?" id)
    (let (most (value "SELECT max(\"index\") FROM issue WHERE repo_id = ?" id)) (when most (run! "INSERT INTO issue_index (group_id, max_index) VALUES (?, ?)" id most)))))

;;; Who signs in later through the forge something came from gets what is theirs (Forgejo's cron task update_migration_poster_id)

(define-task! "update_migration_poster_id" #t "@midnight" at-start?: #t
  (lambda ()
    (for-each
     (lambda (repo)
       (let* ((r (rx-find "^(https?://[^/?#@]+)(/[^?#]*)$" (text (hash-ref repo 'original_url)))) (folders (and r (split-path (caddr r)))) (base (and r (>= (length folders) 2) (string-append (cadr r) (if (eqv? 4 (hash-ref repo 'original_service_type)) "" (string-concatenate (map (lambda (p) (string-append "/" p)) (list-head* folders (- (length folders) 2)))))))))
         (when base
           (let (sources (sources-for (make-forge (hash-ref repo 'original_service_type) base "" "" (vector) (vector) #f false #f)))
             (for-each
              (lambda (s)
                (for-each (lambda (l) (when (rx-find "^[1-9][0-9]{0,17}$" (hash-ref l 'external_id)) (now-theirs! (id-of repo) (string->number (hash-ref l 'external_id)) (hash-ref l 'user_id))) (thread-sleep! .001)) (rows "SELECT external_id, user_id FROM external_login_user WHERE login_source_id = ?" s)))
              sources)))))
     (rows "SELECT id, original_url, original_service_type FROM repository WHERE original_service_type IN (2, 3, 4, 9) AND original_url <> ''"))))
(def (now-theirs! repo there id)
  (in-transaction
   (lambda ()
     (for-each
      (lambda (t)
        (run! (string-append "UPDATE " (car t) " SET " (cadr t) " = ?, original_author = '', original_author_id = 0 WHERE original_author_id = ? AND " (caddr t)) id there repo))
      '(("issue" "poster_id" "repo_id = ?") ("comment" "poster_id" "issue_id IN (SELECT id FROM issue WHERE repo_id = ?)") ("release" "publisher_id" "repo_id = ?") ("review" "reviewer_id" "issue_id IN (SELECT id FROM issue WHERE repo_id = ?)")))
     (run! "UPDATE reaction SET user_id = ?, original_author = '', original_author_id = 0 WHERE original_author_id = ? AND issue_id IN (SELECT id FROM issue WHERE repo_id = ?) AND NOT EXISTS (SELECT 1 FROM reaction o WHERE o.type = reaction.type AND o.issue_id = reaction.issue_id AND o.comment_id = reaction.comment_id AND o.user_id = ?)" id there repo id))))
