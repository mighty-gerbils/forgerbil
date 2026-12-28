;;; issue-forms.ss: the forms and buttons of issues and pull requests, labels and milestones (routers/web/repo/issue*.go,
;;; milestone.go). A handler checks who asks, then changes everything in one transaction.
(import (only-in "projects" project-by-id why-not-into project-object project-link) :std/net/http/server :std/string/misc "../text/patterns" :std/encoding/json
        "../template/value" "../template/render" "settings" "locale" "helpers" "db" (only-in "quota" quota-on? enough-room-at! form-takes) "files" "events" "model" "git" "web" "repo" "markup" (only-in "renderers" shown-as file->html) "issues" "issue-view" "issue-write" "templates")
(export #t)

;;; Answers of the kind the pages' scripts expect

(def (json-answer status v) (make-answer status '(("Content-Type" . "application/json;charset=utf-8") ("X-Content-Type-Options" . "nosniff")) (string->utf8 (string-append (go-json v) "\n"))))
(def (go-to link) (json-answer 200 (go-map 'redirect link)))
(def (json-error key . args) (json-answer 400 (go-map 'errorMessage (safe-text (apply tr key args)) 'renderFormat "html")))
(def (fine) (json-answer 200 (go-map 'ok #t)))
(def (forbidden) (plain 403 "Forbidden\n"))
(def (fragment rq name data) (utf8->string (render-bytes templates name data (new-object 'TemplateContext 'Locale (locale) 'AvatarUtils avatar-utils 'Data (rq-data rq)))))
(def (html-answer s) (make-answer 200 '(("Content-Type" . "text/html; charset=utf-8") ("X-Content-Type-Options" . "nosniff")) (string->utf8 s)))
(def (whole s (otherwise 0)) (if (rx-find "^-?[0-9]{1,15}$" s) (string->number s) otherwise))
(def (yes? s) (and (member s '("1" "t" "T" "true" "TRUE" "True" "on")) #t))
(def (longer? s most) (> (string-length s) most))
(def (blank-text? s) (string=? (string-trim s) ""))
(def (too-long-error) (json-answer 400 (go-map 'errorMessage (string-append (tr-text "form.Content") (tr-text "form.max_size_error" (number->string most-written))) 'renderFormat "text")))
(def (refused why i)                        ; why an issue can't be closed or opened, in words
  (case why
    ((blocked) (json-error (if (pull? i) "repo.pulls.blocked_by_user" "repo.issues.blocked_by_user")))
    ((dependencies) (json-error (if (pull? i) "repo.issues.dependency.pr_close_blocked" "repo.issues.dependency.issue_close_blocked")))
    (else (fine))))

;; opening a closed pull request again needs its branches looked at: pulls.ss. (u repo i directory) => #t, or why not: [key of the words, what is in them …]
(def reopen-pull (make-parameter #f))
;; before the transaction that does it, for who may do it: the new commits of a closed pull request's branch are fetched. That can take long, and everybody waits for a transaction. (i)
(def bring-head (make-parameter void))
(def (may-reopen? u repo mode i)
  (and (pull? i) (closed? i) (or (write? mode repo i) (and (mine? u i) (not (on? (hash-ref i 'is_locked))))) (not (blocked-here? u repo i))))
(def after-delete (make-parameter void))    ; (directory i): a pull request's ref in the repository goes too

;;; One issue: POST /issues/N/action and /pulls/N/action

(def actions (make-hash-table-string))      ; name => (rq u repo o mode directory i form rest)
(def (define-action! name handler) (hash-put! actions name handler))
(def long-actions (make-hash-table-string)) ; the same for pull requests, but they make their transactions themselves: git works in between
(def (define-long-action! name handler (reads? #t)) (hash-put! long-actions name (cons handler reads?))) ; reads?: whoever does it has seen the page
(def singles (make-hash-table-string))      ; POST /issues/name => (rq u repo o mode directory form); it checks everything itself
(def (define-single! name handler) (hash-put! singles name handler))
(def (write? mode repo i) (can? mode repo (if (pull? i) 3 2) 2))
(def (mine? u i) (eqv? (id-of u) (hash-ref i 'poster_id)))
(def (link-to-issue repo i) (issue-link repo (hash-ref i 'index) (pull? i)))

(def (sent-files form) (if (attachments-on?) (uploads-in form "files") []))
;; after a text was changed; ignore_attachments: only that was meant, a box ticked say
(def (changed-files! u repo i comment form) (unless (yes? (form-value form "ignore_attachments")) (keep-only! (id-of u) (id-of repo) (id-of i) comment (uploads-in form "files[]"))))
(define-action! "comments"
  (lambda (rq u repo o mode directory i form rest)
    (let ((content (form-value form "content")) (files (sent-files form)) (status (form-value form "status")) (link (link-to-issue repo i)))
      (cond
       ((too-long? content) (too-long-error))
       ((and (on? (hash-ref i 'is_locked)) (not (write? mode repo i)) (not (on? (hash-ref u 'is_admin)))) (json-error "repo.issues.comment_on_locked"))
       ((and (or (not (string=? content "")) (pair? files)) (blocked-here? u repo i)) (json-error "repo.comment.blocked_by_user"))
       (else
        (let* ((id (and (or (not (string=? content "")) (pair? files)) (comment! u repo i content files: files))) (done (if id (string-append link "#issuecomment-" (number->string id)) link))
               (merged? (and (pull? i) (on? (value "SELECT has_merged FROM pull_request WHERE issue_id = ?" (id-of i))))))
          (if (or (not (member status '("close" "reopen"))) merged? (not (or (write? mode repo i) (mine? u i)))) (go-to done)
            (let* ((close? (string=? status "close")) (ready (if (and (pull? i) (not close?) (closed? i)) ((reopen-pull) u repo i directory) #t)))
              (if (pair? ready) (apply json-error ready)
                (let (r (set-closed! u repo i close?)) (if (memq r '(#t same)) (go-to done) (refused r i))))))))))))

;; a locked one is changed only by who may write: neither its title, text and comments by who wrote them, nor reactions
(def (shut-out? mode repo i) (and (on? (hash-ref i 'is_locked)) (not (write? mode repo i))))
(define-action! "title"
  (lambda (rq u repo o mode directory i form rest)
    (let (title (string-trim (form-value form "title")))
      (cond ((or (not (or (mine? u i) (write? mode repo i))) (shut-out? mode repo i)) (forbidden))
            ((string=? title "") (plain 400 "Title cannot be empty or spaces\n"))
            ((longer? title 255) (plain 400 "Title cannot be longer than 255 characters\n"))
            ((string=? title (text (hash-ref i 'name))) (json-answer 200 (go-map 'title title)))
            ((blocked-here? u repo i) (forbidden))
            (else (json-answer 200 (go-map 'title (text (hash-ref (rename! u repo i title) 'name)))))))))

(def (text-answer rq content version attachments)
  (let (shown (marked content rq (reference-names (hash-get (rq-data rq) 'repo-row) (rq-user rq) (repo-path (hash-get (rq-data rq) 'repo-row)))))
    (json-answer 200 (go-map 'content shown 'contentVersion version 'attachments (html (fragment rq "repo/issue/view_content/attachments" (go-map 'ctxData (rq-data rq) 'Attachments attachments 'RenderedContent shown)))))))
(define-action! "content"
  (lambda (rq u repo o mode directory i form rest)
    (cond ((not (or (mine? u i) (write? mode repo i))) (forbidden)) ((shut-out? mode repo i) (json-error "discussion.locked")) ((too-long? (form-value form "content")) (too-long-error))
          ((rewrite! u repo i (form-value form "content") (whole (form-value form "content_version"))) => (lambda (i) (changed-files! u repo i 0 form) (text-answer rq (text (hash-ref i 'content)) (hash-ref i 'content_version) (attachments-of (id-of i) 0))))
          (else (json-error (if (pull? i) "repo.pulls.edit.already_changed" "repo.issues.edit.already_changed"))))))

(define-action! "deadline"
  (lambda (rq u repo o mode directory i form rest)
    (let* ((given (assoc "due_date" form)) (s (and given (string? (cdr given)) (cdr given))) (m (and s (rx-find "^(\\d{4}-\\d{2}-\\d{2})T\\d{2}:\\d{2}:\\d{2}(?:\\.\\d+)?(?:Z|[+-]\\d{2}:\\d{2})$" s))) (at (if m (let (at (day-seconds (cadr m))) (and at (+ at 86399))) 0)))
      (cond ((not (write? mode repo i)) (forbidden)) ((or (not at) (and s (not (string=? s "")) (not m))) (plain 422 "This is not a date.\n"))
            (else (set-deadline! u repo i at) (json-answer 201 (go-map 'due_date (if m (string-append (cadr m) "T23:59:59Z") "0001-01-01T00:00:00Z"))))))))

(define-action! "watch"
  (lambda (rq u repo o mode directory i form rest)
    (let (on? (yes? (form-value form "watch")))
      (watch! u i on?)
      (put! rq 'Issue (issue-object i repo o) 'IssueWatch (new-object 'IssueWatch 'IsWatching on?))
      (html-answer (fragment rq "repo/issue/view_content/sidebar/watching" (rq-data rq))))))

(define-action! "lock"
  (lambda (rq u repo o mode directory i form rest)
    (let (reason (form-value form "reason"))
      (cond ((not (write? mode repo i)) (not-found rq)) ((on? (hash-ref i 'is_locked)) (json-error "repo.issues.lock_duplicate"))
            ((not (or (blank-text? reason) (member (string-trim reason) (map string-trim (string-split (setting "repository.issue.LOCK_REASONS" "Too heated,Off-topic,Spam,Resolved") #\,))))) (json-error "repo.issues.lock.unknown_reason"))
            (else (set-locked! u repo i #t reason) (go-to (link-to-issue repo i)))))))
(define-action! "unlock"
  (lambda (rq u repo o mode directory i form rest)
    (cond ((not (write? mode repo i)) (not-found rq)) ((not (on? (hash-ref i 'is_locked))) (json-error "repo.issues.unlock_error"))
          (else (set-locked! u repo i #f "") (go-to (link-to-issue repo i))))))
(define-action! "pin"
  (lambda (rq u repo o mode directory i form rest)
    (cond ((not (at-least? mode 3)) (not-found rq)) ((> (pinned i) 0) (unpin! u repo i) (go-to (link-to-issue repo i)))
          ((pin! u repo i) (go-to (link-to-issue repo i))) (else (plain 500 "There are as many pinned issues as there may be.\n")))))
(define-action! "delete"
  (lambda (rq u repo o mode directory i form rest)
    (cond ((not (at-least? mode 3)) (not-found rq))
          (else
           (when (> (pinned i) 0) (after-pin! i "- 1" (pinned i)))
           (delete-issue! i) ((after-delete) directory i) (redirect (string-append (repo-link repo) (if (pull? i) "/pulls" "/issues")))))))

(def (reaction-blocked? u i comment)
  (blocked? u (hash-ref i 'poster_id) (value "SELECT owner_id FROM repository WHERE id = ?" (hash-ref i 'repo_id)) (if (> comment 0) (value "SELECT poster_id FROM comment WHERE id = ?" comment) (hash-ref i 'poster_id))))
(def (allowed-reactions) (map string-trim (string-split (setting "ui.REACTIONS" (joined known-reactions ",")) #\,)))
(def known-reactions '("+1" "-1" "laugh" "hooray" "confused" "heart" "rocket" "eyes"))
(def (reaction-answer rq u repo mode i comment form rest link)
  (let ((kind (form-value form "content")) (action (if (= (length rest) 1) (car rest) "")))
    (cond
     ((not (member action '("react" "unreact"))) (not-found rq))
     ((not (member kind (allowed-reactions))) (plain 400 "No such reaction.\n")) ((shut-out? mode repo i) (forbidden))
     ((and (string=? action "react") (reaction-blocked? u i comment)) (forbidden))
     (else
      (react! u i comment kind (string=? action "react"))
      (if (not (value "SELECT id FROM reaction WHERE issue_id = ? AND comment_id = ? LIMIT 1" (id-of i) comment)) (json-answer 200 (go-map 'empty #t 'html ""))
        (json-answer 200 (go-map 'html (html (fragment rq "repo/issue/view_content/reactions" (go-map 'ctxData (rq-data rq) 'ActionURL (string-append link "/reactions") 'Reactions (field (reactions-of (id-of i) comment) 'GroupByType [])))))))))))
(define-action! "reactions"
  (lambda (rq u repo o mode directory i form rest) (reaction-answer rq u repo mode i 0 form rest (issue-link repo (hash-ref i 'index) #f))))

;;; Many issues at once: POST /issues/action with issue_ids

(def batches (make-hash-table-string))      ; name => (rq u repo o mode directory issues form)
(def (define-batch! name handler) (hash-put! batches name handler))
;; the issues a form names, or #f when one isn't there to see
(def (named-issues repo mode form)
  (let* ((names (filter (lambda (s) (not (string=? s ""))) (string-split (form-value form "issue_ids") #\,))) (found (and (<= (length names) 1000) (map (lambda (s) (issue-by-id (whole s))) names))))
    (and found (andmap (lambda (i) (and i (eqv? (hash-ref i 'repo_id) (id-of repo)) (can? mode repo (if (pull? i) 3 2) 1))) found) found)))
;; to change others' issues one has to write issues or pull requests here; and each of these too, which Forgejo doesn't ask
(def (writable? mode repo issues) (and (or (can? mode repo 2 2) (can? mode repo 3 2)) (andmap (lambda (i) (write? mode repo i)) issues)))
(define-batch! "status"
  (lambda (rq u repo o mode directory issues form)
    (let (close? (string=? (form-value form "action") "close"))
      (let loop ((l (filter (lambda (i) (not (and (pull? i) (on? (value "SELECT has_merged FROM pull_request WHERE issue_id = ?" (id-of i)))))) issues)))
        (if (null? l) (fine)
          (let* ((i (car l)) (ready (if (and (pull? i) (not close?) (closed? i)) ((reopen-pull) u repo i directory) #t)))
            (if (pair? ready) (apply json-error ready)
              (let (r (set-closed! u repo i close?))
                (case r
                  ((dependencies) (json-answer 412 (go-map 'error (tr "repo.issues.dependency.issue_batch_close_blocked" (hash-ref i 'index))))) ((blocked) (refused r i)) (else (loop (cdr l))))))))))))
(define-batch! "labels"
  (lambda (rq u repo o mode directory issues form)
    (let ((action (form-value form "action")) (l (label-here repo (whole (form-value form "id")))))
      (cond
       ((string=? action "clear") (for-each (lambda (i) (let (l (rows "SELECT label.* FROM label JOIN issue_label il ON il.label_id = label.id WHERE il.issue_id = ?" (id-of i))) (for-each (cut detach-label! u repo i <>) l) (tell! u repo 'issue i "label_cleared" removed: l))) issues) (fine))
       ((not (member action '("attach" "detach" "toggle" "toggle-alt"))) (plain 400 "No such action.\n")) ((not l) (plain 404 "GetLabelByID\n"))
       (else
        (let (attach? (or (string=? action "attach") (and (string=? action "toggle") (or (scope-of-label l) (not (ormap (cut labelled? <> l) issues))))))
          (for-each (lambda (i) (if attach? (attach-label! u repo i l) (detach-label! u repo i l)) (tell-labels! u repo i)) issues) (fine)))))))
(define-batch! "milestone"
  (lambda (rq u repo o mode directory issues form)
    (let (id (whole (form-value form "id")))
      (if (not (or (zero? id) (value "SELECT id FROM milestone WHERE id = ? AND repo_id = ?" id (id-of repo)))) (not-found rq)
        (begin
          (for-each (lambda (i) (set-milestone! u repo i id)) issues)
          (if (or (not (yes? (form-value form "htmx"))) (null? issues)) (fine)
            (let* ((i (issue-by-id (id-of (car issues)))) (issue (issue-object i repo o)) (c (row "SELECT * FROM comment WHERE issue_id = ? AND type = 8 ORDER BY id DESC LIMIT 1" (id-of i))) (owner (user-by-id (hash-ref repo 'owner_id))))
              (set-field! issue 'Comments (if c [(comment-object c issue rq repo owner (reference-names repo u directory))] []))
              (put! rq 'Issue issue 'HasIssuesOrPullsWritePermission #t 'ShouldShowCommentType (hidden-types u) 'IsHTMX #t) (when (> id 0) (put! rq 'OpenMilestones #t))
              (html-answer (fragment rq "htmx/milestone_sidebar" (rq-data rq))))))))))
(def (not-into why rq) (if (eq? why 'gone) (not-found rq) (forbidden)))
(define-batch! "projects"
  (lambda (rq u repo o mode directory issues form)
    (let* ((id (whole (form-value form "id"))) (p (project-by-id id)) (why (and (not (zero? id)) (why-not-into u repo mode p))))
      (if why (not-into why rq) (begin (for-each (lambda (i) (set-project! u repo i p)) issues) (fine))))))
(define-batch! "assignee"
  (lambda (rq u repo o mode directory issues form)
    (let ((id (whole (form-value form "id"))) (assignees (lambda (i) (map (cut hash-ref <> 'assignee_id) (rows "SELECT assignee_id FROM issue_assignees WHERE issue_id = ?" (id-of i))))))
      (cond ((string=? (form-value form "action") "clear") (for-each (lambda (i) (for-each (lambda (a) (toggle-assignee! u repo i a)) (assignees i))) issues) (fine))
            ((not (assignable? repo id)) (plain 400 "This user can't be assigned.\n")) (else (for-each (lambda (i) (toggle-assignee! u repo i id)) issues) (fine))))))

;;; A comment: POST /comments/ID

(def (comment-form rq u repo o mode directory rest form)
  (let* ((c (and (rx-find "^[1-9][0-9]{0,14}$" (car rest)) (row "SELECT * FROM comment WHERE id = ?" (string->number (car rest))))) (i (and c (issue-by-id (hash-ref c 'issue_id)))) (mine? (and c (eqv? (id-of u) (hash-ref c 'poster_id)))))
    (cond
     ((not (and i (eqv? (hash-ref i 'repo_id) (id-of repo)) (can? mode repo (if (pull? i) 3 2) 1) (or mine? (not (pending-comment? c))))) (not-found rq))
     ((and (pair? (cdr rest)) (string=? (cadr rest) "reactions")) (if (memv (hash-ref c 'type) '(0 21 22)) (reaction-answer rq u repo mode i (id-of c) form (cddr rest) (string-append (repo-link repo) "/comments/" (number->string (id-of c)))) (make-answer 204 [] (u8vector))))
     ((not (or mine? (write? mode repo i))) (forbidden)) ((shut-out? mode repo i) (json-error "discussion.locked"))
     ((not (memv (hash-ref c 'type) '(0 21 22))) (make-answer 204 [] (u8vector)))
     ((and (null? (cdr rest)) (too-long? (form-value form "content"))) (too-long-error))
     ((null? (cdr rest))
      (let (new (rewrite-comment! u repo i c (form-value form "content") (whole (form-value form "content_version"))))
        (if new (begin (changed-files! u repo i (id-of c) form) (text-answer rq (text (hash-ref new 'content)) (hash-ref new 'content_version) (attachments-of (id-of i) (id-of c)))) (json-error "repo.comments.edit.already_changed"))))
     ((equal? (cdr rest) '("delete")) (delete-comment! u repo c) (make-answer 200 [] (u8vector)))
     (else (not-found rq)))))

;;; A new issue

(def (choices! rq u repo o mode directory refs pull? form)  ; what the new issue's form offers; form: what was chosen
  (when (can? mode repo (if pull? 3 2) 2)
    (let (chosen (map whole (string-split (form-value form "label_ids") #\,)))
      (label-pickers! rq repo chosen) (team-mentions! rq repo)
      (put! rq 'label_ids (form-value form "label_ids") 'OpenMilestones (milestones repo #f) 'ClosedMilestones (milestones repo #t) 'Assignees (repo-assignees repo u)
        'OpenProjects (projects-shown u repo mode #f) 'ClosedProjects (projects-shown u repo mode #t) 'OwnerHasProjects (owner-has-projects? u repo) 'IsOwnerProjectsEnabled #t 'Branches (branch-names refs (text (hash-ref repo 'default_branch))) 'CanCreateIssueDependencies #t))))
(define-issue-page! "new"
  (lambda (rq repo o mode directory refs pull? rest)
    (let ((u (rq-user rq)) (m (row "SELECT id FROM milestone WHERE id = ? AND repo_id = ?" (int-of rq "milestone") (id-of repo))) (p (and (can? mode repo 2 2) (project-by-id (int-of rq "project")))))
      (cond
       ((or pull? (on? (hash-ref repo 'is_archived))) (not-found rq))
       ((not u) (sign-in-first rq))
       ((and p (why-not-into u repo mode p)) => (cut not-into <> rq))
       ((equal? rest '("choose"))
        (let-values (((l bad) (templates-of repo)) ((config) (template-config repo)))
          (if (not (template-choices? repo)) (redirect (string-append (repo-link repo) "/issues/new?" (raw-query rq)))
            (begin
              (when (pair? bad) (put! rq 'Flash (flash 'WarningMsg (template-problems bad))))
              (put! rq 'Title (tr-text "repo.issues.new") 'PageIsIssueList #t 'IssueTemplates l 'IssueConfig (car config) 'IssueConfigError (or (cdr config) (void)) 'milestone (int-of rq "milestone") 'project (int-of rq "project"))
              (page rq 200 "repo/issue/choose")))))
       ((pair? rest) (not-found rq))
       (else
        (put! rq 'Title (tr-text "repo.issues.new") 'PageIsIssueList #t 'NewIssueChooseTemplate (template-choices? repo) 'PullRequestWorkInProgressPrefixes (map string-trim (string-split (setting "repository.pull-request.WORK_IN_PROGRESS_PREFIXES" "WIP:,[WIP]") #\,)) 'TitleQuery (query rq "title") 'BodyQuery (query rq "body")
          'IsProjectsEnabled (can? mode repo 8 1) 'HasIssuesOrPullsWritePermission (can? mode repo 2 2) 'Tags (map (cut hash-ref <> 'tag_name) (rows "SELECT tag_name FROM release WHERE repo_id = ? AND sha1 <> '' ORDER BY created_unix DESC, id DESC" (id-of repo))))
        (when p (put! rq 'project_id (id-of p) 'Project (project-object p) 'redirect_after_creation "project"))
        (when m (put! rq 'milestone_id (id-of m) 'Milestone (milestone-object (row "SELECT * FROM milestone WHERE id = ?" (id-of m)) (repo-link repo))))
        (upload-context! rq (repo-link repo)) (choices! rq u repo o mode directory refs #f [])
        (if (and (not (with-template! rq repo issue-places 'IssueTemplate)) (not (field (car (template-config repo)) 'BlankIssuesEnabled [])) (template-choices? repo)) (redirect (string-append (repo-link repo) "/issues/new/choose?" (raw-query rq)))
          (page rq 200 "repo/issue/new")))))))
(def (raw-query rq) (using (req (rq-raw rq) : Request) (or req.url.query "")))
;; what the repository gives as a start, put into the page; => was there one?
(file-faults (cons (lambda (path s) (let (why (config-fault path s)) (and why [(string-trim why)]))) (file-faults)))
(def (with-template! rq repo places key)
  (let*-values (((every) (append (repo-labels repo) (org-labels repo))) ((l others) (if (eq? key 'IssueTemplate) (templates-of repo) (values [] [])))
                ((found bad) (use-template! rq repo places key (map (lambda (l) (cons (field l 'ID []) (go-text (field l 'Name [])))) every) (lambda (id) (query rq (string-append "field:" id))))))
    (when found (label-pickers! rq repo (map whole (string-split (go-text (data rq 'label_ids)) #\,))))
    (let (bad (append others (filter (lambda (p) (not (assoc (car p) others))) bad))) (when (pair? bad) (put! rq 'Flash (flash 'WarningMsg (template-problems bad)))))
    found))
;; the text of what is opened: filled in by a form of the repository's, or as it was written
(def (written-text repo form)
  (let* ((file (form-value form "template-file")) (t (and (not (string=? file "")) (let-values (((t bad) (template-here repo [file]))) t)))) (if t (form->markdown t (cut form-value form <>)) (form-value form "content"))))
(def (new-issue-form rq u repo o mode directory form content)
  (let* ((title (form-value form "title")) (write? (can? mode repo 2 2)) (chosen (lambda (name) (if write? (filter (lambda (n) (> n 0)) (map whole (string-split (form-value form name) #\,))) []))) (assignees (append (chosen "assignee_ids") (chosen "assignee_id"))) (milestone (if write? (whole (form-value form "milestone_id")) 0)) (project-id (if write? (whole (form-value form "project_id")) 0)) (project (project-by-id project-id)))
    (cond
     ((not (can? mode repo 2 1)) (not-found rq)) ((blank-text? title) (json-error "repo.issues.new.title_empty")) ((longer? title 255) (json-answer 400 (go-map 'errorMessage (string-append "form.Title" (tr-text "form.max_size_error" "255")) 'renderFormat "text")))
     ((not (andmap (cut assignable? repo <>) assignees)) (plain 400 "This user can't be assigned.\n")) ((blocked? u (hash-ref repo 'owner_id)) (json-error "repo.issues.blocked_by_user"))
     ((and (> project-id 0) (why-not-into u repo mode project)) => (cut not-into <> rq))
     (else (let (i (new-issue! u repo title content milestone (chosen "label_ids") assignees (let (ref (form-value form "ref")) (if (and write? (rx-find "^refs/(?:heads|tags)/[^\\s]{1,200}$" ref)) ref "")) files: (sent-files form)))
             (announce-issue! u repo i) (when project (set-project! u repo i project)) (go-to (if (and project (string=? (form-value form "redirect_after_creation") "project")) (project-link project) (link-to-issue repo i))))))))

;;; Where a form goes

(def (sign-in-first rq) (when (equal? (rq-method rq) "GET") (set-cookie! rq "redirect_to" (query-escape (current-url rq)) #f)) (redirect "/user/login"))
(def forms (make-hash-table-string))        ; the first name below a repository => (rq u repo o mode directory rest form)
(def (define-form! name handler) (hash-put! forms name handler))
;; one that reads what is sent by itself, a file say: the whole path below the repository => (rq u repo mode)
;; one that changes nothing for some addresses below it: who isn't signed in may send it, and in an archived repository it works too; open?: (lambda (rest) …)
(def open-forms (make-hash-table-string)) (def (define-open-form! name open?) (hash-put! open-forms name open?))
(def raw-forms (make-hash-table-string))
(def (define-raw-form! name handler) (hash-put! raw-forms name handler))
(def (repo-form rq owner-name repo-name rest)
  (with-repo rq owner-name repo-name
    (lambda (owner repo mode)
      (let ((u (rq-user rq)) (handler (and (pair? rest) (or (hash-get forms (car rest)) (hash-get raw-forms (joined rest "/"))))))
        (cond
         ((not handler) (not-found rq))
         ((let (open? (hash-get open-forms (car rest))) (and open? (open? (cdr rest)))) (let ((form (form rq)) (o (assign-repo! rq owner repo mode))) (handler rq u repo o mode (repo-path repo) (cdr rest) form)))
         ((not u) (redirect "/user/login")) ((and (or (on? (hash-ref repo 'is_archived)) (eqv? 1 (hash-ref repo 'status))) (not (member (car rest) '("settings" "action" "flags")))) (not-found rq)) ; those look at it themselves
         ((begin (when (quota-on?) (let (what (form-takes rest)) (when (and what (or (member (car rest) '("issues" "pulls")) (at-least? mode 2))) (enough-room-at! repo what)))) (hash-get raw-forms (joined rest "/")))
          => (lambda (handler) (handler rq u repo mode)))
         (else
          (let ((form (form rq)) (o (assign-repo! rq owner repo mode)))
            (put! rq 'repo-row repo)
            (handler rq u repo o mode (repo-path repo) (cdr rest) form))))))))
;; the text that a form brings: read before its transaction
(def (texts-of form) (let (s (form-value form "content")) (if (or (not (string? s)) (string=? s "") (too-long? s)) [] [s])))
(def (issue-form at-pulls?)
  (lambda (rq u repo o mode directory rest form)
    (cond
     ((null? rest) (not-found rq))
     ((and (not at-pulls?) (equal? rest '("new")))
      (let (content (if (can? mode repo 2 1) (written-text repo form) ""))
        (if (too-long? content) (too-long-error) (reading [content] (lambda () (in-transaction (lambda () (new-issue-form rq u repo o mode directory form content))))))))
     ((and (equal? (rq-method rq) "DELETE") (= (length rest) 2) (string=? (car rest) "unpin"))
      (let (i (issue-row repo (whole (cadr rest)))) (if (and i (at-least? mode 3)) (begin (in-transaction (lambda () (unpin! u repo i))) (make-answer 204 [] (u8vector))) (not-found rq))))
     ((equal? rest '("move_pin"))
      (let (i (issue-by-id (whole (go-text (form-value form "id"))))) (if (and i (at-least? mode 3) (eqv? (hash-ref i 'repo_id) (id-of repo))) (begin (in-transaction (lambda () (move-pin! i (whole (go-text (form-value form "position")))))) (make-answer 204 [] (u8vector))) (not-found rq))))
     ((and (not at-pulls?) (null? (cdr rest)) (hash-get singles (car rest))) => (lambda (handler) (handler rq u repo o mode directory form)))
     ((equal? rest '("attachments" "remove")) ((hash-get singles "attachments/remove") rq u repo o mode directory form))
     ((and (null? (cdr rest)) (hash-get batches (car rest)))
      => (lambda (handler) (let (issues (named-issues repo mode form)) (if (and issues (writable? mode repo issues))
                                                                 (begin
                                                                   (when (and (string=? (car rest) "status") (not (string=? (form-value form "action") "close"))) (for-each (lambda (i) (when (may-reopen? u repo mode i) ((bring-head) i))) issues))
                                                                   (in-transaction (lambda () (handler rq u repo o mode directory issues form))))
                                                                 (not-found rq)))))
     ((and (pair? (cdr rest)) (rx-find "^[1-9][0-9]{0,14}$" (car rest)) (hash-get actions (cadr rest)))
      => (lambda (handler)
           (let (i (issue-row repo (string->number (car rest))))
             (if (and i (can? mode repo (if (pull? i) 3 2) 1))
               (begin
                 (when (and (string=? (cadr rest) "comments") (string=? (form-value form "status") "reopen") (may-reopen? u repo mode i)) ((bring-head) i))
                 (reading (if (string=? (cadr rest) "title") [(text (hash-ref i 'content))] (texts-of form)) (lambda () (in-transaction (lambda () (handler rq u repo o mode directory i form (cddr rest)))))))
               (not-found rq)))))
     ((and at-pulls? (pair? (cdr rest)) (rx-find "^[1-9][0-9]{0,14}$" (car rest)) (hash-get long-actions (cadr rest)))
      => (lambda (handler)
           (let (i (issue-row repo (string->number (car rest))))
             (if (and i (pull? i) (can? mode repo 3 1)) (begin (when (cdr handler) (read-by! (id-of u) i)) ((car handler) rq u repo o mode directory i form (cddr rest))) (not-found rq)))))
     (else (not-found rq)))))
(define-form! "issues" (issue-form #f))
(define-form! "pulls" (issue-form #t))
(define-form! "comments" (lambda (rq u repo o mode directory rest form) (if (null? rest) (not-found rq) (reading (texts-of form) (lambda () (in-transaction (lambda () (comment-form rq u repo o mode directory rest form))))))))
(define-form! "markup"                      ; the Preview tab
  (lambda (rq u repo o mode directory rest form)
    (let ((s (form-value form "text")) (mode (form-value form "mode")))
      (cond ((pair? rest) (not-found rq)) ((member mode '("comment" "gfm" "markdown" "")) (html-answer (go-text (let (names (and (string=? mode "comment") (reference-names repo u directory))) (or (and (yes? (form-value form "wiki")) (markdown->html s (make-links (repo-link repo) 'wiki "" #f) names comment?: (string=? mode "comment"))) (marked s rq names (string=? mode "comment"))))))) ((not (string=? mode "file")) (plain 422 (string-append "Unknown mode: " mode "\n"))) ((string=? s "") (html-answer ""))
            ((string=? (shown-as (form-value form "file_path")) "") (plain 422 (string-append "Unsupported render extension: " (form-value form "file_path") "\n")))
            (else (html-answer (go-text (let* ((path (form-value form "file_path")) (cut (string-rindex path #\/)) (raw (string-append (repo-link repo) "/raw/" (form-value form "branch_path") "/"))) (or (file->html path (string->utf8 s) (make-links (repo-link repo) (form-value form "branch_path") (if cut (substring path 0 cut) "") #t) (string-append raw (path-escape-segments path)) (string-append raw (path-escape path)) (reference-names repo u directory)) (html-text s))))))))))

(define-helper! "ExecuteTemplate" (lambda (ctx name data) (html (render templates name data ctx))))
