;;; api-objects.ss: users, repositories, commits, issues … as the API writes them: the fields of Forgejo's modules/structs in
;;; their order, filled as services/convert does.
(import :std/error :std/io :std/string/misc "../text/patterns" :std/encoding/base64
        "../template/value" "settings" "helpers" "db" "model" (only-in "web" log-line) (only-in "signatures" check-commit verdict-verified verdict-reason verdict-signer verdict-email) "protection" "git" "repo" "diff" "issues" "issue-view" "pulls" "api")
(export #t)

(def null (void))
(def never "0001-01-01T00:00:00Z")          ; Go's time that isn't set
(def (time-of n) (rfc3339 (or n 0)))
(def (time-or-null n) (if (no-time? n) null (rfc3339 n)))
(def outer outside-link)
(def (repo-page-url repo) (outer (repo-link repo)))
(def (repo-api-url repo) (string-append (app-url) "api/v1/repos" (repo-link repo)))
(def (number v) (or v 0))

;; when this is written for a webhook: whose hook it may be, the owner of the repository. It leaves the server then: nobody is shown
;; what only they themselves see, and another repository (a parent, a pull request's head) only when this owner may read it
(def outward (make-parameter #f))
(def (shown-repo? owner repo mode) (if (outward) (at-least? (access-mode (outward) owner repo) 1) (at-least? mode 1)))

;;; Users

(def (hidden-email u) (string-append (hash-ref u 'lower_name) "@" (setting "service.NO_REPLY_ADDRESS" (string-append "noreply." (setting "server.DOMAIN" "localhost")))))
;; signed?: whoever asks has signed in; authed?: it is their own account, or they are an administrator
(def (user-json u signed? authed?)
  (let ((of (cut hash-get u <>)) (own (lambda (v other) (if authed? v other))))
    (vector "id" (of 'id) "login" (of 'name) "login_name" (own (text (of 'login_name)) "") "source_id" (own (number (of 'login_source)) 0) "full_name" (text (of 'full_name))
      "email" (if (and signed? (or authed? (not (on? (of 'keep_email_private))))) (of 'email) (hidden-email u)) "avatar_url" (outer (avatar-link u 0)) "html_url" (if (eqv? (of 'id) -1) "" (string-append (app-url) (path-escape (of 'name))))
      "language" (own (text (of 'language)) "") "is_admin" (own (and (on? (of 'is_admin)) #t) #f) "last_login" (own (time-of (of 'last_login_unix)) never) "created" (time-of (of 'created_unix)) "restricted" (and (on? (of 'is_restricted)) #t)
      "active" (own (and (on? (of 'is_active)) #t) #f) "prohibit_login" (own (and (on? (of 'prohibit_login)) #t) #f) "location" (text (of 'location)) "pronouns" (if (and (on? (of 'keep_pronouns_private)) (not signed?)) "" (text (of 'pronouns)))
      "website" (text (of 'website)) "description" (text (of 'description)) "visibility" (case (of 'visibility) ((1) "limited") ((2) "private") (else "public")) "followers_count" (number (of 'num_followers)) "following_count" (number (of 'num_following))
      "starred_repos_count" (number (of 'num_stars)) "username" (of 'name))))
(def (user-for c u) (let (me (call-user c)) (user-json u (and me #t) (and me (not (outward)) (or (eqv? (hash-ref me 'id) (hash-ref u 'id)) (site-admin? c)) #t))))
(def (plain-user u) (user-json u #f #f))
(def (writer id) (or (and id (> id 0) (user-by-id id)) (if (eqv? id -2) actions-row ghost-row)))
(def (email-owner email) (owner-of-address email))

;;; Repositories. A parent they may not read isn't shown, and the rights in it are theirs in it (Forgejo gives those in the fork).

(def (duration nanoseconds)                 ; Go's text for whole seconds: 8h0m0s
  (let* ((s (quotient (number nanoseconds) 1000000000)) (h (quotient s 3600)) (m (quotient (remainder s 3600) 60)) (t number->string))
    (cond ((zero? s) "0s") ((> h 0) (string-append (t h) "h" (t m) "m" (t (remainder s 60)) "s")) ((> m 0) (string-append (t m) "m" (t (remainder s 60)) "s")) (else (string-append (t s) "s")))))
(def (without-password url) (rx-replace "^([a-zA-Z][a-zA-Z0-9+.-]*://)[^/@]*@" url "\\1"))
(def transfer-teams (lambda (transfer) []))  ; api-orgs.ss knows how a team is shown
(def (set-transfer-teams! f) (set! transfer-teams f))
(def (repo-json c repo (mode (call-mode c)) (units (repo-units repo)) parent?: (parent? #f))
  (let* ((of (cut hash-get repo <>)) (id (of 'id)) (owner (user-by-id (of 'owner_id))) (has (lambda (u) (and (memv u units) #t))) (yes (lambda (k) (and (on? (of k)) #t))) (own-units (repo-units repo)) (owns (lambda (u) (and (memv u own-units) #t)))
         (url (repo-page-url repo)) (api-url (repo-api-url repo)) (code (if (has 1) (unit-mode mode 1) 0)) (issues (and (owns 2) (unit-config repo 2))) (tracker (and (not issues) (owns 7) (unit-config repo 7))) (pulls (and (owns 3) (unit-config repo 3)))
         (base (and (not parent?) (yes 'is_fork) (repo-by-id (of 'fork_id)))) (base-mode (if base (mode-by c (user-by-id (hash-ref base 'owner_id)) base) 0)) (mirror (and (yes 'is_mirror) (row "SELECT interval, updated_unix FROM mirror WHERE repo_id = ?" id))) (transfer (and (eqv? (of 'status) 2) (row "SELECT * FROM repo_transfer WHERE repo_id = ?" id)))
         (allowed (lambda (k) (and pulls (config-on? pulls k #f)))) (config-text (lambda (t k) (text-of-config t k ""))) (topics (let (s (text (of 'topics))) (cond ((string=? s "") null) ((string=? s "null") null) (else (json-list s))))) (ssh (ssh-link repo)) (wiki? (owns 5)))
    (list->vector
     (append
      ["id" id "owner" (user-json owner (and (call-user c) (at-least? mode 1)) #f) "name" (of 'name) "full_name" (string-append (of 'owner_name) "/" (of 'name)) "description" (text (of 'description)) "empty" (yes 'is_empty) "private" (yes 'is_private) "fork" (yes 'is_fork)
       "template" (yes 'is_template) "parent" (if (and base (shown-repo? (user-by-id (hash-ref base 'owner_id)) base base-mode)) (repo-json c base base-mode parent?: #t) null) "mirror" (yes 'is_mirror) "size" (quotient (number (of 'size)) 1024) "language" (or (value "SELECT language FROM language_stat WHERE repo_id = ? AND is_primary = 1" id) "")
       "languages_url" (string-append api-url "/languages") "html_url" url "url" api-url "link" "" "ssh_url" ssh "clone_url" (string-append url ".git") "original_url" (without-password (text (of 'original_url))) "website" (text (of 'website)) "stars_count" (number (of 'num_stars))
       "forks_count" (number (of 'num_forks)) "watchers_count" (number (of 'num_watches)) "open_issues_count" (count-issues repo #f #f) "open_pr_counter" (count-issues repo #t #f) "release_counter" (value "SELECT count(*) FROM \"release\" WHERE repo_id = ? AND is_draft = 0 AND is_tag = 0" id)
       "default_branch" (text (of 'default_branch)) "archived" (yes 'is_archived) "created_at" (time-of (of 'created_unix)) "updated_at" (time-of (of 'updated_unix)) "archived_at" (time-of (of 'archived_unix)) "permissions" (vector "admin" (at-least? mode 3) "push" (>= code 2) "pull" (>= code 1))
       "has_issues" (and (or issues tracker) #t)]
      (if issues ["internal_tracker" (vector "enable_time_tracker" (config-on? issues 'EnableTimetracker #f) "allow_only_contributors_to_track_time" (config-on? issues 'AllowOnlyContributorsToTrackTime #f) "enable_issue_dependencies" (config-on? issues 'EnableDependencies #f))] [])
      (if tracker ["external_tracker" (vector "external_tracker_url" (config-text tracker 'ExternalTrackerURL) "external_tracker_format" (config-text tracker 'ExternalTrackerFormat) "external_tracker_style" (config-text tracker 'ExternalTrackerStyle) "external_tracker_regexp_pattern" (config-text tracker 'ExternalTrackerRegexpPattern))] [])
      ["has_wiki" (or wiki? (owns 6)) "has_wiki_contents" (file-exists? (string-append (without-git (repo-path repo)) ".wiki.git"))]
      (if (and (not wiki?) (owns 6)) ["external_wiki" (vector "external_wiki_url" (config-text (unit-config repo 6) 'ExternalWikiURL))] [])
      (if (string=? (text (of 'wiki_branch)) "") [] ["wiki_branch" (of 'wiki_branch)])
      ["wiki_ssh_url" (string-append (without-git ssh) ".wiki.git") "wiki_clone_url" (string-append url ".wiki.git") "globally_editable_wiki" (and wiki? (eqv? 3 (value "SELECT default_permissions FROM repo_unit WHERE repo_id = ? AND type = 5" id)))
       "has_pull_requests" (and pulls #t) "has_projects" (owns 8) "has_releases" (owns 4) "has_packages" (owns 9) "has_actions" (owns 10) "ignore_whitespace_conflicts" (allowed 'IgnoreWhitespaceConflicts) "allow_merge_commits" (allowed 'AllowMerge) "allow_rebase" (allowed 'AllowRebase)
       "allow_rebase_explicit" (allowed 'AllowRebaseMerge) "allow_squash_merge" (allowed 'AllowSquash) "allow_fast_forward_only_merge" (allowed 'AllowFastForwardOnly) "allow_rebase_update" (and pulls (config-on? pulls 'AllowRebaseUpdate #t)) "default_delete_branch_after_merge" (allowed 'DefaultDeleteBranchAfterMerge)
       "default_merge_style" (if pulls (text-of-config pulls 'DefaultMergeStyle "merge") "merge") "default_allow_maintainer_edit" (allowed 'DefaultAllowMaintainerEdit) "default_update_style" (if pulls (text-of-config pulls 'DefaultUpdateStyle "merge") "merge")
       "avatar_url" (let (a (repo-picture repo)) (if (string=? a "") "" (outer a))) "internal" (and (not (yes 'is_private)) (eqv? (hash-ref owner 'visibility) 2)) "mirror_interval" (if mirror (duration (hash-ref mirror 'interval)) "") "object_format_name" (text (of 'object_format_name))
       "mirror_updated" (if mirror (time-of (hash-ref mirror 'updated_unix)) never)
       "repo_transfer" (if transfer (vector "doer" (plain-user (writer (hash-ref transfer 'doer_id))) "recipient" (plain-user (writer (hash-ref transfer 'recipient_id))) "teams" (if (at-least? mode 3) (transfer-teams transfer) [])) null) "topics" topics]))))

;;; Commits, read as they are: the message with its last line's end, and the signature

(defstruct raw (of signature payload) final: #t)
(def (raw-commit directory id)
  (remembered [directory 'raw id] (lambda () (let (s (and (object-id? id) (git-text directory "cat-file" "commit" id))) (and s (raw-parts id s))))))
(def (raw-parts id s)
  (let* ((end (or (text-at s "\n\n") (string-length s))) (message (if (< (+ end 2) (string-length s)) (substring s (+ end 2) (string-length s)) "")) (tree "") (parents []) (author "") (committer "") (signature []) (payload []) (next 0))
    (let loop ((l (string-split (substring s 0 end) #\newline)) (signing? #f))
      (when (pair? l)
        (let* ((line (car l)) (starts (lambda (p) (string-prefix? p line))) (rest (lambda (p) (substring line (string-length p) (string-length line)))))
          (cond
           ((and signing? (starts " ")) (set! signature (cons (rest " ") signature)) (loop (cdr l) #t))
           ((starts "gpgsig ") (set! signature (cons (rest "gpgsig ") signature)) (loop (cdr l) #t))
           ((starts "gpgsig-sha256 ") (set! signature (cons (rest "gpgsig-sha256 ") signature)) (loop (cdr l) #t))
           ;; git's own order counts: a second author, or a parent after them, is only a line that says so
           (else (cond ((and (= next 0) (starts "tree ")) (set! tree (rest "tree ")) (set! next 1)) ((and (= next 1) (starts "parent ")) (set! parents (cons (rest "parent ") parents)))
                       ((and (= next 1) (starts "author ")) (set! author (rest "author ")) (set! next 2)) ((and (= next 2) (starts "committer ")) (set! committer (rest "committer ")) (set! next 3)))
                 (set! payload (cons line payload)) (loop (cdr l) #f))))))
    (let ((a (person-of author)) (p (person-of committer)) (at list-ref))
      (make-raw (make-commit id tree (reverse parents) (at a 0) (at a 1) (at a 2) (at a 3) (at p 0) (at p 1) (at p 2) (at p 3) message)
                (and (pair? signature) (string-append (joined (reverse signature) "\n") "\n")) (string-append (joined (reverse payload) "\n") "\n\n" message)))))
(def (person-of s)                          ; "Name <address> 1790000000 +0200" => a list of four
  (let (m (rx-find "^(.*?) ?<([^>]*)> ([0-9]+) ([+-][0-9]{4})$" s)) (if m [(cadr m) (caddr m) (string->number (cadddr m)) (list-ref m 4)] [s "" 0 "+0000"])))
(def (authored c) (rfc3339 (make-moment (commit-author-time c) (commit-author-zone c))))
(def (committed c) (rfc3339 (make-moment (commit-committer-time c) (commit-committer-zone c))))

(def (verdict-json v signature payload)
  (vector "verified" (verdict-verified v) "reason" (verdict-reason v) "signature" signature "signer" (if (verdict-signer v) (vector "name" (hash-ref (verdict-signer v) 'name) "email" (verdict-email v) "username" "") null) "payload" payload))
(def (verification-json r directory) (verdict-json (check-commit directory (raw-of r)) (or (raw-signature r) "") (if (raw-signature r) (raw-payload r) "")))
(def (payload-commit repo id)               ; a branch's
  (let* ((r (raw-commit (repo-path repo) id)) (c (raw-of r)) (person (lambda (name email) (vector "name" name "email" email "username" (let (u (email-owner email)) (if u (hash-ref u 'name) ""))))))
    (vector "id" id "message" (commit-message c) "url" (string-append (repo-page-url repo) "/commit/" id) "author" (person (commit-author-name c) (commit-author-email c)) "committer" (person (commit-committer-name c) (commit-committer-email c))
      "verification" (verification-json r (repo-path repo)) "timestamp" (authored c) "added" null "removed" null "modified" null)))

;; What git has to compare for JSON may be too much for it, and is asked for again and again, also by webhooks within a transaction, while everybody waits.
;; So it gets five seconds there, and what failed is said to be nothing for ten minutes, without another try
(def tired (make-hash-table))               ; key => until when
(def tired-lock (make-mutex 'tired))
(def (unless-tired key otherwise make)
  (if (let (until (with-lock tired-lock (lambda () (hash-ref tired key #f)))) (and until (< (current-seconds) until))) otherwise
    (with-catch
     (lambda (e)
       (log-line "error: git can't say what changed: " key " " (Error-message e))
       (with-lock tired-lock (lambda () (when (> (hash-length tired) 1000) (set! tired (make-hash-table))) (hash-put! tired key (+ (current-seconds) 600)))) otherwise)
     (lambda () (remembered key make)))))
(def (heavy directory . args)
  (let-values (((code out _) (whole-git directory args seconds: (if (in-one?) 5 60)))) (and (eqv? code 0) (text-of out))))

;; what a commit changed: ((name . status) …), and its lines
(def (affected directory id)
  (unless-tired [directory 'affected id] []
    (lambda ()
      (let loop ((l (pieces (or (heavy directory "log" "--name-status" "-m" "--pretty=format:" "--first-parent" "--no-renames" "-z" "-1" id) ""))) (added []) (removed []) (modified []))
        (if (or (null? l) (null? (cdr l))) (append (reverse added) (reverse removed) (reverse modified))
          (let ((kind (string-trim (car l))) (name (cadr l)))
            (cond ((string=? kind "A") (loop (cddr l) (cons (cons name "added") added) removed modified)) ((string=? kind "D") (loop (cddr l) added (cons (cons name "removed") removed) modified))
                  ((member kind '("M" "T")) (loop (cddr l) added removed (cons (cons name "modified") modified))) (else (loop (cdr l) added removed modified)))))))))
(def (short-stat directory . arguments)     ; (files added removed)
  (unless-tired [directory 'stat arguments] [0 0 0]
    (lambda () (let* ((s (or (apply heavy directory "diff-tree" "--shortstat" "--find-renames" arguments) "")) (of (lambda (word) (let (m (rx-find (string-append "([0-9]+) " word) s)) (if m (string->number (cadr m)) 0))))) [(of "file") (of "insertion") (of "deletion")]))))

(def (commit-json c repo id stat?: (stat? (asked? c "stat" #t)) files?: (files? (asked? c "files" #t)) verification?: (verification? (asked? c "verification" #t)))
  (let* ((directory (repo-path repo)) (r (raw-commit directory id)) (k (raw-of r)) (api-url (repo-api-url repo)) (url (string-append api-url "/git/commits/" id)) (at (committed k))
         (person (lambda (name email date) (vector "name" name "email" email "date" date))) (account (lambda (email) (let (u (email-owner email)) (if u (plain-user u) null)))) (stat (if stat? (short-stat directory "--no-commit-id" "--root" id) [0 0 0])))
    (vector "url" url "sha" id "created" at "html_url" (string-append (repo-page-url repo) "/commit/" id)
      "commit" (vector "url" url "author" (person (commit-author-name k) (commit-author-email k) (authored k)) "committer" (person (commit-committer-name k) (commit-committer-email k) at) "message" (commit-message k)
                 "tree" (vector "url" (string-append api-url "/git/trees/" id) "sha" id "created" at) "verification" (if verification? (verification-json r directory) null))
      "author" (account (commit-author-email k)) "committer" (account (commit-committer-email k)) "parents" (map (lambda (p) (vector "url" (string-append api-url "/git/commits/" p) "sha" p "created" never)) (commit-parents k))
      "files" (if files? (map (lambda (f) (vector "filename" (car f) "status" (cdr f))) (affected directory id)) null)
      "stats" (if stat? (vector "total" (+ (cadr stat) (caddr stat)) "additions" (cadr stat) "deletions" (caddr stat)) null))))

(def (branch-json c repo name id)
  (let* ((rule (rule-for (hash-ref repo 'id) name)) (u (call-user c)) (writes? (and u (can? (call-mode c) repo 1 2) #t)) (of (lambda (column none) (if rule (hash-ref rule column) none))))
    (vector "name" name "commit" (payload-commit repo id) "protected" (and rule #t) "required_approvals" (or (of 'required_approvals 0) 0) "enable_status_check" (on? (of 'enable_status_check 0)) "status_check_contexts" (if (member (of 'status_check_contexts "[]") '(#f "" "null")) null (contexts-of (or rule (hash (status_check_contexts "[]")))))
      "user_can_push" (and (or writes? (and u (at-least? (call-mode c) 1) (>= (reach (call-only c) (call-owner c) repo) 2))) (may-push? u repo rule name) #t) "user_can_merge" (and writes? (may-merge-into? u repo rule) #t) "effective_branch_protection_name" (if (and rule (at-least? (call-mode c) 3)) (rule-name rule) ""))))

;;; Tags: (name kind object id person message signature)

(def (tag-list directory . patterns)
  (let (l (filter-map (lambda (line) (let (f (pieces line)) (and (>= (length f) 6) f)))
                      (records (or (apply git-text directory "for-each-ref" "--format=%(objecttype)%00%(refname:lstrip=2)%00%(object)%00%(objectname)%00%(creator)%00%(contents)%00%(contents:signature)%00%01" "--sort=-*creatordate" patterns) ""))))
    (list-sort (lambda (a b) (> (caddr (person-of (list-ref a 4))) (caddr (person-of (list-ref b 4))))) l)))
(def (records s) (let loop ((l (split-all s "\x1;")) (out [])) (if (or (null? l) (null? (cdr l))) (reverse out) (loop (cdr l) (cons (let (r (car l)) (if (string-prefix? "\n" r) (substring r 1 (string-length r)) r)) out)))))
(def (tag-json repo t)
  (let* ((of (cut list-ref t <>)) (name (of 1)) (id (of 3)) (object (if (string=? (of 0) "commit") id (of 2))) (person (person-of (of 4))) (message (of 5)) (signed (or (text-at message "-----BEGIN PGP SIGNATURE-----") (text-at message "-----BEGIN SSH SIGNATURE-----"))) (url (repo-page-url repo))
         (release (value "SELECT id FROM \"release\" WHERE repo_id = ? AND lower_tag_name = ?" (hash-ref repo 'id) (string-downcase name))) (taken (lambda (type) (or (and release (value "SELECT count FROM repo_archive_download_count WHERE repo_id = ? AND release_id = ? AND type = ?" (hash-ref repo 'id) release type)) 0))))
    (vector "name" name "message" (string-trim (if signed (substring message 0 signed) message)) "id" id "commit" (vector "url" (string-append (repo-api-url repo) "/git/commits/" id) "sha" object "created" (rfc3339 (make-moment (caddr person) (cadddr person))))
      "zipball_url" (string-append url "/archive/" name ".zip") "tarball_url" (string-append url "/archive/" name ".tar.gz") "archive_download_count" (vector "zip" (taken 1) "tar_gz" (taken 2)))))

;;; Issues

(def (label-json l repo)
  (let (of (cut hash-ref l <>))
    (vector "id" (of 'id) "name" (of 'name) "exclusive" (and (on? (of 'exclusive)) #t) "is_archived" (not (no-time? (of 'archived_unix))) "color" (rx-replace "^#+" (text (of 'color)) "") "description" (text (of 'description))
      "url" (if (on? (of 'repo_id)) (string-append (repo-api-url repo) "/labels/" (number->string (of 'id))) (string-append (app-url) "api/v1/orgs/" (path-escape (hash-ref repo 'owner_name)) "/labels/" (number->string (of 'id)))))))
(def (labels-json issue-id repo) (map (cut label-json <> repo) (rows "SELECT label.* FROM label JOIN issue_label ON issue_label.label_id = label.id WHERE issue_label.issue_id = ? ORDER BY label.name" issue-id)))
(def (milestone-json m)
  (let* ((of (cut hash-ref m <>)) (closed? (and (on? (of 'is_closed)) #t)) (all (number (of 'num_issues))) (closed (number (of 'num_closed_issues))) (due (number (of 'deadline_unix))))
    (vector "id" (of 'id) "title" (text (of 'name)) "description" (text (of 'content)) "state" (if closed? "closed" "open") "open_issues" (- all closed) "closed_issues" closed "created_at" (time-of (of 'created_unix)) "updated_at" (time-of (of 'updated_unix))
      "closed_at" (if closed? (time-of (of 'closed_date_unix)) null) "due_on" (if (< due 253370764800) (time-of due) null))))
(def (file-brief a)
  (let (of (cut hash-ref a <>))
    (vector "id" (of 'id) "name" (of 'name) "size" (number (of 'size)) "download_count" (number (of 'download_count)) "created_at" (time-of (of 'created_unix)) "uuid" (of 'uuid) "browser_download_url" (string-append (app-url) "attachments/" (path-escape (of 'uuid)))
      "type" (if (string=? (text (of 'external_url)) "") "attachment" "external"))))
(def (attachments-json issue-id comment-id) (map file-brief (rows "SELECT * FROM attachment WHERE issue_id = ? AND coalesce(comment_id, 0) = ? ORDER BY id" issue-id comment-id)))
(def (assignees-json issue-id)
  (let (l (rows "SELECT user.* FROM user JOIN issue_assignees ON issue_assignees.assignee_id = user.id WHERE issue_assignees.issue_id = ? ORDER BY issue_assignees.id" issue-id)) (values (if (pair? l) (plain-user (car l)) null) (if (pair? l) (map plain-user l) null))))
(def (issue-url repo i) (outer (issue-link repo (hash-ref i 'index) (on? (hash-ref i 'is_pull)))))
(def (issue-api-url repo i) (string-append (repo-api-url repo) (if (on? (hash-ref i 'is_pull)) "/pulls/" "/issues/") (number->string (hash-ref i 'index))))
(def (milestone-of i) (let (m (and (on? (hash-ref i 'milestone_id)) (row "SELECT * FROM milestone WHERE id = ?" (hash-ref i 'milestone_id)))) (if m (milestone-json m) null)))
(def (issue-json c i repo)
  (let* ((of (cut hash-ref i <>)) (id (of 'id)) (pr (and (on? (of 'is_pull)) (row "SELECT * FROM pull_request WHERE issue_id = ?" id))) (merged? (and pr (on? (hash-ref pr 'has_merged)) #t)) (title (text (of 'name))) (url (issue-url repo i)))
    (let-values (((first all) (assignees-json id)))
      (vector "id" id "url" (issue-api-url repo i) "html_url" url "number" (of 'index) "user" (user-for c (writer (of 'poster_id))) "original_author" (text (of 'original_author)) "original_author_id" (number (of 'original_author_id)) "title" title "body" (text (of 'content))
        "ref" (text (of 'ref)) "assets" (attachments-json id 0) "labels" (labels-json id repo) "milestone" (milestone-of i) "assignee" first "assignees" all "state" (if (on? (of 'is_closed)) "closed" "open") "is_locked" (and (on? (of 'is_locked)) #t) "comments" (number (of 'num_comments))
        "created_at" (time-of (of 'created_unix)) "updated_at" (time-of (of 'updated_unix)) "closed_at" (time-or-null (of 'closed_unix)) "due_date" (time-or-null (of 'deadline_unix))
        "pull_request" (if pr (vector "merged" merged? "merged_at" (if merged? (time-of (hash-ref pr 'merged_unix)) null) "draft" (and (work-in-progress title) #t) "html_url" url) null)
        "repository" (vector "id" (hash-ref repo 'id) "name" (hash-ref repo 'name) "owner" (hash-ref repo 'owner_name) "full_name" (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name))) "pin_order" (number (of 'pin_order))))))
(def (comment-json m i repo)
  (let* ((of (cut hash-ref m <>)) (url (issue-url repo i)) (pull? (on? (hash-ref i 'is_pull))))
    (vector "id" (of 'id) "html_url" (comment-link url (of 'id)) "pull_request_url" (if pull? url "") "issue_url" (if pull? "" url) "user" (plain-user (writer (of 'poster_id))) "original_author" (text (of 'original_author)) "original_author_id" (number (of 'original_author_id))
      "body" (text (of 'content)) "assets" (attachments-json (hash-ref i 'id) (of 'id)) "created_at" (time-of (of 'created_unix)) "updated_at" (time-of (of 'updated_unix)))))

;;; Pull requests

(def shown-team* void)                      ; api-orgs has it
(def (set-shown-team! f) (set! shown-team* f))
(def (shown-team c t) (shown-team* c t #f))
(def (pull-json c pr i repo)
  (let* ((of (cut hash-ref pr <>)) (id (of 'id)) (issue-id (hash-ref i 'id)) (directory (repo-path repo)) (title (text (hash-ref i 'name))) (draft? (and (work-in-progress title) #t)) (merged? (and (on? (of 'has_merged)) #t)) (url (issue-url repo i)) (base (text (of 'base_branch))) (branch (text (of 'head_branch)))
         (agit? (eqv? (of 'flow) 1)) (same? (eqv? (of 'head_repo_id) (of 'base_repo_id))) (head-row (and (not agit?) (repo-by-id (of 'head_repo_id)))) (head-mode (cond ((not head-row) 0) (same? (call-mode c)) (else (mode-by c (user-by-id (hash-ref head-row 'owner_id)) head-row)))) (head-repo (and head-row (or same? (shown-repo? (user-by-id (hash-ref head-row 'owner_id)) head-row head-mode)) head-row))
         (head-directory (and head-row (repo-path head-row))) (branch-at (and head-directory (branch-commit head-directory branch))) (kept (commit-id directory (head-ref pr))) (head (or branch-at (and head-directory (commit-id head-directory (head-ref pr))) (and agit? kept))) (from (commit-id* directory (text (of 'merge_base))))
         (stat (if (and head from (commit-id* directory head)) (short-stat directory from head) [0 0 0])) (base-json (repo-json c repo))
         (reviewers (rows "SELECT reviewer_id FROM review WHERE id IN (SELECT max(id) FROM review WHERE issue_id = ? AND reviewer_team_id = 0 AND type IN (1, 3, 4) AND dismissed = 0 AND original_author_id = 0 GROUP BY issue_id, reviewer_id) ORDER BY updated_unix" issue-id)))
    (let-values (((first all) (assignees-json issue-id)))
      (vector "id" id "url" (issue-api-url repo i) "number" (of 'index) "user" (user-for c (writer (hash-ref i 'poster_id))) "title" title "body" (text (hash-ref i 'content)) "labels" (labels-json issue-id repo) "milestone" (milestone-of i) "assignee" first "assignees" all
        "requested_reviewers" (map (lambda (r) (plain-user (writer (hash-ref r 'reviewer_id)))) (filter (lambda (r) (on? (hash-ref r 'reviewer_id))) reviewers)) "requested_reviewers_teams" (filter-map (lambda (r) (let (t (row "SELECT * FROM team WHERE id = ?" (hash-ref r 'reviewer_team_id))) (and t (shown-team* c t #t))))
                                               (rows "SELECT reviewer_team_id FROM review WHERE id IN (SELECT max(id) FROM review WHERE issue_id = ? AND reviewer_team_id <> 0 AND original_author_id = 0 GROUP BY issue_id, reviewer_team_id) ORDER BY updated_unix" issue-id)) "state" (if (on? (hash-ref i 'is_closed)) "closed" "open") "draft" draft? "is_locked" (and (on? (hash-ref i 'is_locked)) #t)
        "comments" (number (hash-ref i 'num_comments)) "review_comments" (value "SELECT count(*) FROM comment WHERE issue_id = ? AND type = 22" issue-id) "additions" (cadr stat) "deletions" (caddr stat) "changed_files" (car stat) "html_url" url "diff_url" (string-append url ".diff") "patch_url" (string-append url ".patch")
        "mergeable" (and (not draft?) (not (memv (number (of 'status)) '(0 1 4)))) "merged" merged? "merged_at" (if merged? (time-of (of 'merged_unix)) null) "merge_commit_sha" (if merged? (text (of 'merged_commit_id)) null)
        "merged_by" (let (u (and merged? (writer (of 'merger_id)))) (if u (plain-user u) null)) "allow_maintainer_edit" (and (on? (of 'allow_maintainer_edit)) #t)
        "base" (vector "label" base "ref" base "sha" (or (branch-commit directory base) "") "repo_id" (of 'base_repo_id) "repo" base-json)
        ;; a head repository they may not read isn't shown, though Forgejo does
        "head" (vector "label" branch "ref" (if branch-at branch (head-ref pr)) "sha" (or head kept "") "repo_id" (cond (agit? (of 'base_repo_id)) (head-row (hash-ref head-row 'id)) (else -1)) "repo" (cond ((or agit? same?) base-json) (head-repo (repo-json c head-repo head-mode)) (else null)))
        "merge_base" (text (of 'merge_base)) "due_date" (time-or-null (hash-ref i 'deadline_unix)) "created_at" (time-of (hash-ref i 'created_unix)) "updated_at" (time-of (hash-ref i 'updated_unix)) "closed_at" (time-or-null (hash-ref i 'closed_unix)) "pin_order" (number (hash-ref i 'pin_order)) "flow" (number (of 'flow))))))
(def (commit-id* directory id) (and (object-id? id) (commit-id directory id)))
(def (changed-file-json f repo id)
  (let* ((name (dfile-name f)) (path (path-escape-segments name)) (url (repo-page-url repo)) (renamed? (and (dfile-renamed? f) (eqv? (dfile-type f) 4))) (added (dfile-added f)) (removed (dfile-removed f)))
    (list->vector
     (append ["filename" name] (if renamed? ["previous_filename" (dfile-old-name f)] [])
       ["status" (cond ((dfile-deleted? f) "deleted") ((dfile-created? f) "added") ((and (dfile-renamed? f) (eqv? (dfile-type f) 5)) "copied") (renamed? "renamed") ((zero? (+ added removed)) "unchanged") (else "changed"))
        "additions" added "deletions" removed "changes" (+ added removed) "html_url" (string-append url "/src/commit/" id "/" path) "contents_url" (string-append (repo-api-url repo) "/contents/" path "?ref=" id) "raw_url" (string-append url "/raw/commit/" id "/" path)]))))

;;; Files and folders

(def (contents-json repo directory id ref type path e last bytes?)
  (let* ((kind (cond ((equal? (entry-type e) "tree") "dir") ((equal? (entry-type e) "commit") "submodule") ((equal? (entry-mode e) "120000") "symlink") (else "file"))) (at (path-escape-segments path)) (api-url (repo-api-url repo)) (url (repo-page-url repo)) (c (raw-of (raw-commit directory last)))
         (named (if (and (>= (string-length ref) 4) (string-prefix? ref id)) id ref)) (self (string-append api-url "/contents/" at "?ref=" (query-escape ref))) (place (lambda (how) (string-append url how type "/" (path-escape-segments named) "/" at))) (page (if (equal? kind "submodule") null (place "/src/")))
         (git (if (equal? kind "submodule") null (string-append api-url "/git/blobs/" (entry-id e)))) (file? (equal? kind "file")) (size (number (entry-size e))) (small? (<= size (string->number (setting "api.DEFAULT_MAX_BLOB_SIZE" "10485760")))))
    (vector "name" (entry-name e) "path" path "sha" (entry-id e) "last_commit_sha" last "last_commit_when" (committed c) "type" kind "size" size "encoding" (if (and file? bytes?) "base64" null)
      "content" (if (and file? bytes?) (if small? (base64-encode (blob directory e)) "") null) "target" (if (equal? kind "symlink") (text-of (blob-start directory e 4096)) null) "url" self "html_url" page "git_url" git
      "download_url" (if (member kind '("file" "symlink")) (place "/raw/") null) "submodule_git_url" (or (and (equal? kind "submodule") (submodule-url directory id path)) null) "_links" (vector "self" self "git" git "html" page))))
(def (submodule-url directory id path)
  (let* ((e (entry-at directory id [".gitmodules"])) (s (and e (equal? (entry-type e) "blob") (<= (or (entry-size e) 0) 1048576) (text-of (blob directory e)))))
    (and s (let loop ((l (string-split s #\newline)) (path* #f) (url #f))
             (let (done (and path* url (string=? path* path) url))
               (cond (done done) ((null? l) #f) ((rx-find "^\\s*\\[" (car l)) (loop (cdr l) #f #f))
                     ((rx-find "^\\s*path\\s*=\\s*(.*?)\\s*$" (car l)) => (lambda (m) (loop (cdr l) (cadr m) url))) ((rx-find "^\\s*url\\s*=\\s*(.*?)\\s*$" (car l)) => (lambda (m) (loop (cdr l) path* (cadr m)))) (else (loop (cdr l) path* url))))))))

;;; Packages. A repository who asks can't see isn't named

(def (package-json c p v (parent-seen (seen-repository c p)))
  (let (owner (or (user-by-id (hash-ref p 'owner_id)) ghost-row))
    (vector "id" ((lambda (r) (hash-ref r 'id)) v) "owner" (user-for c owner) "repository" (if parent-seen parent-seen (void)) "creator" (user-for c (writer (hash-ref v 'creator_id))) "type" (hash-ref p 'type) "name" (hash-ref p 'name) "version" (hash-ref v 'version)
      "html_url" (string-append (app-url) (path-escape (hash-ref owner 'name)) "/-/packages/" (hash-ref p 'type) "/" (path-escape (hash-ref p 'lower_name)) "/" (path-escape (hash-ref v 'lower_version))) "created_at" (time-of (hash-ref v 'created_unix)))))
(def (seen-repository c p)
  (let* ((id (or (hash-ref p 'repo_id) 0)) (r (and (> id 0) (repo-by-id id))) (owner (and r (user-by-id (hash-ref r 'owner_id)))) (mode (if owner (mode-by c owner r) 0))) (and owner (some-unit? mode 1) (repo-json c r mode))))
