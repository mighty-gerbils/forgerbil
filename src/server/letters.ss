;;; letters.ss: mails about what has happened (services/mailer: mail_issue.go, mail_comment.go, mail_release.go, mail_repo.go): issues, pull
;;; requests, reviews, releases, repositories offered and new collaborators. What changes something says so by `post!` (events.ss), inside
;;; its transaction; what is to be written is worked out after it, in a thread of its own, from the rows as they are then. Who gets one is
;;; decided in `readers`: only who may read the thing now, and wants mail.
(import :std/string/misc "../text/patterns" :std/encoding/json
        "../template/value" "settings" "locale" "helpers" "db" "events" "model" "markup" "mail" "repo" "issues" "pulls" (only-in "web" log-line) (only-in "issue-write" id-of comment-row)
        (only-in "issue-view" comment-link issue-by-id) (only-in "release-pages" release-object listed-files) (only-in "incoming" incoming? reply-token unsubscribe-token reply-address reply-reference))
(export start-letters! after-letters)

(def writer #f)
(def (start-letters!)
  (when (and (mail-on?) (setting-on? "service.ENABLE_NOTIFY_MAIL" #f))
    (set! writer (spawn (lambda () (let loop () (let (work (thread-receive)) (with-catch (lambda (e) (log-line "error: mails weren't written: " (call-with-output-string (cut display-exception e <>)))) work)) (loop)))))
    (on-post! (lambda (u repo what kind comment named commit where)
                (after-commit! (lambda () (thread-send writer (lambda () (write! u repo what kind comment named commit where)))))))))
(def (after-letters thunk) (if writer (thread-send writer thunk) (thunk))) ; when those that wait are written
(def (write! u repo what kind comment named commit where)
  (case kind
    ((release) (release-letters u repo (id-of what))) ((offer) (offer-letters u repo what)) ((collaborator) (collaborator-letter u repo what))
    (else (let (i (issue-by-id (id-of what))) (when i (issue-letters u repo i kind comment named commit (or where repo)))))))

(def (full-name repo) (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name)))
(def (url-of repo) (let (link (repo-link repo)) (string-append (app-url) (substring link 1 (string-length link)))))
(def (domain) (setting "server.DOMAIN" "localhost"))
;; whom it seems to come from: app.ini's FROM_DISPLAY_NAME_FORMAT
(def (sender-name u)
  (foldl (lambda (p s) (rx-replace* (string-append "\\{\\{\\s*\\." (car p) "\\s*\\}\\}") s (rx-replace* "\\\\" (cdr p) "\\\\\\\\")))
         (setting "mailer.FROM_DISPLAY_NAME_FORMAT" "{{ .DisplayName }}") (list (cons "DisplayName" (field (user-object u) 'GetDisplayName [])) (cons "AppName" (app-name)) (cons "Domain" (domain)))))
;; Markdown for a mail: every address has to be a whole one
(def (whole-text s repo u)
  (let (s (text s))
    (if (string=? (string-trim s) "") (html "")
      (let (h (markdown->html s (make-links (repo-link repo) "" "" #f) (reference-names repo u (repo-path repo) #f) comment?: #t))
        (if (not h) (html-text s) (html (rx-replace* "( (?:href|src)=\")/([^/])" (go-text h) (string-append "\\1" (rx-replace* "\\\\" (app-url) "\\\\\\\\") "\\2"))))))))

;;; Who gets one

(def (wants-mail? w mention?) (let (p (text (hash-ref w 'email_notifications_preference))) (or (member p '("enabled" "andyourown" "")) (and mention? (string=? p "onmention")))))
(def (reader id repo unit) ; => their row, if they may read it and can get mail
  (let (w (user-by-id id)) (and w (eqv? (hash-ref w 'type) 0) (on? (hash-ref w 'is_active)) (not (on? (hash-ref w 'prohibit_login))) (can? (access-mode w (user-by-id (hash-ref repo 'owner_id)) repo) repo unit 1) w)))
(def (ids sql . values*) (map (cut hash-ref <> 'id) (apply rows sql values*)))
(def (blocking u) (ids "SELECT user_id AS id FROM forgejo_blocked_user WHERE block_id = ?" (id-of u)))
(def (readers l u repo unit mention? seen)
  (filter-map (lambda (id) (and (not (memv id seen)) (let (w (reader id repo unit)) (and w (wants-mail? w mention?) w)))) (unique l)))
(def (taking-part i pull? watchers?)
  (append (if watchers? (ids (string-append "SELECT user_id AS id FROM watch WHERE repo_id = ? AND " (if pull? "watch_selection_pull_requests" "watch_selection_issues") " = 1") (hash-ref i 'repo_id)) [])
          [(hash-ref i 'poster_id)] (ids "SELECT assignee_id AS id FROM issue_assignees WHERE issue_id = ?" (id-of i))
          (ids "SELECT DISTINCT comment.poster_id AS id FROM comment LEFT JOIN review ON review.id = comment.review_id WHERE comment.issue_id = ? AND comment.type IN (0, 21, 22) AND (review.type IS NULL OR review.type <> 0)" (id-of i))
          (ids "SELECT user_id AS id FROM issue_watch WHERE issue_id = ? AND is_watching = 1" (id-of i))))

;;; About an issue. kind: new, comment, close, reopen, merge, review, dismissed, ready, push; assigned and asked are for `named` only, and mentioned

(def (issue-letters u repo i kind comment named commit where)
  (let* ((pull? (on? (hash-ref i 'is_pull))) (unit (if pull? 3 2)) (c (and (> comment 0) (comment-row comment))) (review (and c (> (count-of (hash-ref c 'review_id)) 0) (row "SELECT * FROM review WHERE id = ?" (hash-ref c 'review_id))))
         (own (if (equal? (hash-ref (or (user-by-id (id-of u)) u) 'email_notifications_preference) "andyourown") [] [(id-of u)])) (send (lambda (l mention?) (unless (null? l) (send-issue! u repo i kind c review pull? commit where l mention?)))))
    (unless (and (> comment 0) (not c))     ; deleted in the meantime
      (case kind
        ((assigned asked) (send (filter-map (lambda (id) (let (w (reader id repo unit)) (and w (not (equal? (hash-ref w 'email_notifications_preference) "disabled")) w))) (filter (lambda (id) (not (eqv? id (id-of u)))) named)) #f))
        ((mentioned) (send (readers named u repo unit #t (cons (id-of u) (blocking u))) #t))
        (else
         (let* ((away (append own (blocking u))) (called (readers named u repo unit #t away)))
           (send called #t)
           (send (readers (taking-part i pull? (or (not pull?) (eq? kind 'new) (not (work-in-progress (text (hash-ref i 'name)))))) u repo unit #f (append away (map id-of called) (ids "SELECT user_id AS id FROM issue_watch WHERE issue_id = ? AND is_watching = 0" (id-of i)))) #f)))))))
(def (action-name kind review)
  (case kind ((new) "new") ((comment mentioned) "comment") ((close) "close") ((reopen) "reopen") ((merge) "merge") ((dismissed) "review_dismissed") ((ready) "ready_for_review") ((push) "push") ((assigned) "assigned")
    ((review) (case (and review (hash-ref review 'type)) ((1) "approve") ((3) "reject") (else "review"))) (else "default")))
(def (send-issue! u repo i kind c review pull? commit where l mention?) (by-language l (lambda (l) (send-in-words! u repo i kind c review pull? commit where l mention?))))
(def (send-in-words! u repo i kind c review pull? commit where l mention?)
  (let* ((owner (user-by-id (hash-ref repo 'owner_id))) (o (repo-object repo owner (repo-units repo))) (issue (issue-object i repo o)) (index (hash-ref i 'index)) (url (field issue 'HTMLURL [])) (link (if c (comment-link url (id-of c)) url)) (name (action-name kind review)) (title (text (hash-ref i 'name)))
         (content (case kind ((new ready) (hash-ref i 'content)) ((comment mentioned review dismissed) (hash-ref c 'content)) ((asked) (string-append "Requested to review " url ".")) ((assigned) (string-append "Assigned #" (number->string index) ".")) (else "")))
         (subject (subject-text (string-append (if (eq? kind 'new) "" "Re: ") "[" (full-name repo) "] " title " (" (if pull? "PR" "Issue") " #" (number->string index) ")")))
         (remarks (if (eq? kind 'review) (map (lambda (r) (new-object 'Comment 'TreePath (text (hash-ref r 'tree_path)) 'Patch (text (hash-ref r 'patch)) 'RenderedContent (whole-text (hash-ref r 'content) repo u))) (rows "SELECT * FROM comment WHERE type = 21 AND review_id = ? ORDER BY id" (id-of review))) []))
         (body (written (if (eq? kind 'assigned) "issue/assigned" "issue/default") 'FallbackSubject subject 'Subject subject 'Body (whole-text content repo u) 'Link link 'Issue issue 'Comment (if c (comment-for c issue review pull?) (void)) 'IsPull pull? 'User (user-object owner) 'Repo (full-name repo) 'Doer (user-object u)
                        'IsMention mention? 'SubjectPrefix (if (eq? kind 'new) "" "Re: ") 'ActionType (if pull? "pull" "issue") 'ActionName name 'ReviewComments remarks 'CanReply (and (incoming?) (not (and c (eqv? 29 (hash-ref c 'type))))) 'CloseIssueByCommit (if pull? "" commit) 'CloseIssueByCommitInRepo (if (or pull? (string=? commit "")) "" (new-object 'Repository 'HTMLURL (url-of where)))))
         (path (string-append (full-name repo) (if pull? "/pulls/" "/issues/") (number->string index))) (now (lambda (what) (string-append "/" what "/" (number->string (inexact->exact (floor (* 1000 (time->seconds (current-time)))))))))
         (id (lambda (more) (string-append "<" path more "@" (domain) ">"))) (about (id "")))
    (for-each
     (lambda (w)
       (send-mail! (hash-ref w 'email) subject body (string-append "issue " (full-name repo) "#" (number->string index) ", " name ", for " (hash-ref w 'name)) (sender-name u)
                   (append [(cons "Message-ID" (id (if c (string-append "/comment/" (number->string (id-of c))) (case kind ((close) (now "close")) ((reopen) (now "reopen")) ((merge) (now "merge")) ((ready) (now "ready")) (else ""))))) (cons "In-Reply-To" about)]
                           (if (not (incoming?)) (list (cons "References" about) (cons "List-Unsubscribe" (string-append "<" url ">")))
                             (let ((reply (and (or (not c) (memv (hash-ref c 'type) '(0 1 2 9 21 22 28 32))) (reply-token w i c))) (no-more (cons "List-Unsubscribe" (string-append "<" url ">, <mailto:" (reply-address (unsubscribe-token w i)) ">"))))
                               (if reply (list (cons "Reply-To" (reply-address reply)) (cons "List-Post" (string-append "<mailto:" (reply-address reply) ">")) (cons "References" (string-append about " " (reply-reference reply))) no-more) (list (cons "References" about) no-more))))
                           (headers-for u repo index url (if pull? "pull" "issue") w))))
     l)))
(def (headers-for u repo index url reason w)
  (let* ((name (hash-ref repo 'name)) (full (full-name repo)) (n (number->string index)) (to (list (cons "Reason" reason) (cons "Sender" (hash-ref u 'name)) (cons "Recipient" (hash-ref w 'name)) (cons "Recipient-Address" (hash-ref w 'email)))) (at (list (cons "Repository" name) (cons "Repository-Path" full) (cons "Repository-Link" (url-of repo)) (cons "Issue-ID" n) (cons "Issue-Link" url)))
         (named (lambda (prefix l) (map (lambda (p) (cons (string-append prefix (car p)) (cdr p))) l))))
    (append (list (cons "List-ID" (string-append full " <" name "." (hash-ref repo 'owner_name) "." (domain) ">")) (cons "List-Archive" (string-append "<" (url-of repo) ">")) (cons "X-Mailer" "Forgerbil"))
            (named "X-Gitea-" (append to at)) (named "X-Forgejo-" (append to at)) (named "X-GitHub-" to)
            (list (cons "X-GitLab-NotificationReason" reason) (cons "X-GitLab-Project" name) (cons "X-GitLab-Project-Path" full) (cons "X-GitLab-Issue-IID" n)))))
(def (subject-text s) (let (s (string-trim (rx-replace* "[\r\n]+" (with-aliases s) " "))) (if (> (string-length s) 256) (substring s 0 256) s)))
;; what the letter asks of a comment: of a push its commits, of a review dropped whose it was
(def (comment-for c issue review pull?)
  (let ((o (new-object 'Comment 'ID (id-of c) 'Issue issue 'Type (hash-ref c 'type) 'Content (text (hash-ref c 'content)) 'IsForcePush #f 'OldCommit "" 'NewCommit "" 'Commits [] 'CommitsNum 0
                       'Review (if review (new-object 'Review 'Reviewer (user-or-ghost (hash-ref review 'reviewer_id)) 'Type (hash-ref review 'type)) (void)))))
    (when (eqv? (hash-ref c 'type) 29) (pushed-commits! o (repo-path (row "SELECT * FROM repository WHERE id = (SELECT repo_id FROM issue WHERE id = ?)" (hash-ref c 'issue_id))) 0))
    o))

;;; About a release, for who watches them; not for one that is early

(def (release-letters u repo id)
  (let (r (row "SELECT * FROM release WHERE id = ?" id))
    (when (and r (not (on? (hash-ref r 'is_draft))) (not (on? (hash-ref r 'is_prerelease))))
      (let* ((l (readers (ids "SELECT user_id AS id FROM watch WHERE repo_id = ? AND watch_selection_releases = 1" (id-of repo)) u repo 4 #f (cons (hash-ref r 'publisher_id) (blocking u)))) (tag (text (hash-ref r 'tag_name))) (at (url-of repo)) (path (path-escape-segments tag)) (url (string-append at "/releases/tag/" path)))
       (by-language l (lambda (l)
        (let (subject (tr-text "mail.release.new.subject" tag (full-name repo)))
          (let* ((publisher (or (user-by-id (hash-ref r 'publisher_id)) u)) (repo-shown (repo-object repo (user-by-id (hash-ref repo 'owner_id)) []))
                 (body (written "release" 'Subject subject 'Link url
                                'Release (release-object r 'Repo repo-shown 'HTMLURL url 'RenderedNote (whole-text (hash-ref r 'note) repo u) 'ZipURL (string-append at "/archive/" path ".zip") 'TarURL (string-append at "/archive/" path ".tar.gz") 'Attachments (listed-files repo r)))))
            (for-each (lambda (w) (send-mail! (letter-name w (hash-ref w 'email)) subject body (string-append "release " tag " of " (full-name repo) " for " (hash-ref w 'name)) (sender-name publisher) (list (cons "Message-ID" (string-append "<" (full-name repo) "/releases/" (number->string id) "@" (domain) ">"))))) l)))))))))

;;; A repository offered to somebody, and who may work on one now

(def (offer-letters u repo to)
  (by-language (offered-to to) (lambda (l) (offer-in-words u repo to l))))
(def (offered-to to) (if (eqv? (hash-ref to 'type) 1) (filter-map user-by-id (ids "SELECT DISTINCT team_user.uid AS id FROM team_user JOIN team ON team.id = team_user.team_id WHERE team.org_id = ? AND (team.authorize = 4 OR team.can_create_org_repo = 1)" (id-of to))) [to]))
(def (offer-in-words u repo to l)
  (let* ((org? (eqv? (hash-ref to 'type) 1)) (name (display-name-of u)) (subject (if org? (tr-text "mail.repo.transfer.subject_to" name (full-name repo) (display-name-of to)) (tr-text "mail.repo.transfer.subject_to_you" name (full-name repo))))
         (body (written "notify/repo_transfer" 'Subject subject 'Repo (full-name repo) 'Link (url-of repo) 'Doer (user-object u) 'Destination (if org? (display-name-of to) (tr-text "mail.repo.transfer.to_you")))))
    (for-each (lambda (w) (when (on? (hash-ref w 'is_active)) (send-mail! (letter-name w (hash-ref w 'email)) subject body (string-append (full-name repo) " offered to " (hash-ref w 'name)) (sender-name u)))) l)))
(def (collaborator-letter u repo w)
  (when (on? (hash-ref w 'is_active))
   (spoken-for w (lambda ()
    (let (subject (tr-text "mail.repo.collaborator.added.subject" (display-name-of u) (full-name repo)))
      (send-mail! (letter-name w (hash-ref w 'email)) subject (written "notify/collaborator" 'Subject subject 'RepoName (full-name repo) 'Link (url-of repo)) (string-append (hash-ref w 'name) " may work on " (full-name repo))))))))
