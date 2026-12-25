;;; report-pages.ss: reporting something to the administrators (/report_abuse), and what these see and do about it (/admin/moderation,
;;; /admin/abuse_reports; routers/web/moderation, routers/web/admin/reports.go, services/moderation). Who may report a thing is who can read
;;; it: a **security boundary**; the administrators' part is called by `admin-page` only, which lets nobody else in.
(import :std/string/misc :std/encoding/json "../text/patterns" "../template/value" "settings" "locale" "helpers" "db" "model" "web" (only-in "issues" issue-link) (only-in "issue-view" issue-by-id comment-link)
        (only-in "issue-write" insert! id-of delete-comment! delete-issue! after-pin! pinned pull? pending-comment?) "reports" (only-in "issue-forms" sign-in-first html-answer fragment whole after-delete)
        (only-in "orgs" delete-org! forget-files! refusal? refusal-words) (only-in "people-changes" delete-account!) (only-in "accounts" words) (only-in "repo-changes" delete-repo!) (only-in "repositories" try-making) (only-in "signing" wrong!))
(export report-page reports-page report-details act-on-report!)

(def categories '((2 . "moderation.abuse_category.spam") (3 . "moderation.abuse_category.malware") (4 . "moderation.abuse_category.illegal_content") (1 . "moderation.abuse_category.other_violations")))
(def kinds (list (cons "user" of-user) (cons "org" of-user) (cons "repo" of-repo) (cons "issue" of-issue) (cons "pull" of-issue) (cons "comment" of-comment)))
(def (reported-by? u kind id) (and (value "SELECT id FROM abuse_report WHERE status = 1 AND reporter_id = ? AND content_type = ? AND content_id = ? LIMIT 1" (id-of u) kind id) #t))
(def (comment-by-id id) (row "SELECT * FROM comment WHERE id = ?" id))

;; can u see it, and is it something with words
(def (may-report? u kind id)
  (cond
   ((eqv? kind of-user) (let (x (user-by-id id)) (and x (> id 0) (sees-owner? u x))))
   ((eqv? kind of-repo) (let (repo (repo-by-id id)) (and repo (some-unit? (mode-of u id) 1))))
   ((eqv? kind of-issue) (reads-issue? u (issue-by-id id)))
   (else (let (c (comment-by-id id)) (and c (memv (hash-ref c 'type) '(0 21 22 32)) (or (not (pending-comment? c)) (eqv? (hash-ref c 'poster_id) (id-of u))) (reads-issue? u (issue-by-id (hash-ref c 'issue_id))))))))
(def (reads-issue? u i) (let (repo (and i (repo-by-id (hash-ref i 'repo_id)))) (and repo (can? (mode-of u (id-of repo)) repo (if (pull? i) 3 2) 1))))

;;; The form

(def (report-page rq)
  (let ((u (rq-user rq)) (post? (equal? (rq-method rq) "POST")))
    (cond ((not (moderation?)) (not-found rq)) ((not u) (sign-in-first rq))
          (else
           (put! rq 'Title (tr "moderation.report_abuse") 'CancelLink "/")
           (if post? (report! rq u (form rq))
             (let ((id (whole (query rq "id"))) (kind (assoc (query rq "type") kinds)))
               (cond ((or (<= id 0) (not kind)) (wrong! rq (tr "moderation.report_abuse_form.invalid")) (page rq 200 "moderation/new_abuse_report"))
                     ((reported-by? u (cdr kind) id) (wrong! rq (tr "moderation.report_abuse_form.already_reported")) (page rq 200 "moderation/new_abuse_report"))
                     (else (blank-form rq (cdr kind) id)))))))))
(def (blank-form rq kind id)
  (put! rq 'ContentID id 'ContentType kind 'AbuseCategories (map (lambda (c) (new-object 'Category 'Value (car c) 'TranslationKey (cdr c))) categories))
  (page rq 200 "moderation/new_abuse_report"))
(def (report! rq u f)
  (let* ((of (cut form-value f <>)) (id (whole (of "content_id"))) (kind (whole (of "content_type"))) (category (whole (of "abuse_category"))) (remarks (string-trim (of "remarks"))) (long (string-length remarks))
         (back (lambda (kind words) (flash! rq kind words) (redirect "/")))
         (again (lambda (field label why) (put! rq 'abuse_category category 'remarks remarks) (wrong! rq (string-append (tr-text label) why) field) (blank-form rq kind id))))
    (cond
     ((or (<= id 0) (not (<= 1 kind 4))) (wrong! rq (tr "moderation.report_abuse_form.invalid")) (page rq 200 "moderation/new_abuse_report"))
     ((not (assv category categories)) (again 'Err_AbuseCategory "moderation.abuse_category" (tr-text "form.require_error")))
     ((zero? long) (again 'Err_Remarks "moderation.report_remarks" (tr-text "form.require_error")))
     ((< long 20) (again 'Err_Remarks "moderation.report_remarks" (tr-text "form.min_size_error" "20")))
     ((> long 500) (again 'Err_Remarks "moderation.report_remarks" (tr-text "form.max_size_error" "500")))
     ((not (may-report? u kind id)) (back "error" (words "moderation.report_abuse_form.invalid")))
     ((and (eqv? kind of-user) (eqv? id (id-of u))) (back "error" (words "moderation.reporting_failed" "reporting yourself is not allowed")))
     (else
      (in-transaction
       (lambda ()
         (unless (reported-by? u kind id)
           (insert! "abuse_report" 'status 1 'reporter_id (id-of u) 'content_type kind 'content_id id 'category category 'remarks remarks 'resolved_unix 0 'created_unix (current-seconds)))))
      (back "success" (words "moderation.reported_thank_you"))))))

;;; What administrators see

;; => what a report is about: its name for people, its address, who wrote it; #f when it is gone
(def (content-of kind id)
  (def (poster r) (let (id (hash-ref r 'poster_id)) (and (> id 0) (user-by-id id))))
  (cond
   ((eqv? kind of-user) (let (u (user-by-id id)) (and u [(string-append "@" (hash-ref u 'name)) (string-append "/" (path-escape (hash-ref u 'name))) #f])))
   ((eqv? kind of-repo) (let (r (repo-by-id id)) (and r [(string-append (hash-ref r 'owner_name) "/" (hash-ref r 'name)) (repo-link r) #f])))
   ((eqv? kind of-issue)
    (let* ((i (issue-by-id id)) (r (and i (repo-by-id (hash-ref i 'repo_id))))) (and r [(string-append (hash-ref r 'owner_name) "/" (hash-ref r 'name) "#" (number->string (hash-ref i 'index))) (issue-link r (hash-ref i 'index) #f) (poster i)])))
   (else
    (let* ((c (comment-by-id id)) (i (and c (issue-by-id (hash-ref c 'issue_id)))) (r (and i (repo-by-id (hash-ref i 'repo_id)))))
      (and r (let (link (comment-link (issue-link r (hash-ref i 'index) (pull? i)) id)) [link link (poster c)]))))))
(def icons '#("octicon-question" "octicon-person" "octicon-repo" "octicon-issue-opened" "octicon-comment"))
(def (report-object r times about)
  (let* ((of (cut hash-ref r <>)) (kind (of 'content_type)) (who (user-by-id (of 'reporter_id))) (copy (hash-get r 'copied)))
    (new-object 'AbuseReport 'ID (id-of r) 'ContentType kind 'ContentID (of 'content_id) 'Category (of 'category) 'Remarks (text (of 'remarks)) 'CreatedUnix (of 'created_unix) 'ReportedTimes times 'ReporterName (if who (hash-ref who 'name) "")
      'ContentTypeIconName (vector-ref icons kind) 'ContentReference (if about (rx-replace "^/" (car about) "") "") 'ContentURL (if about (substring (cadr about) 1 (string-length (cadr about))) "")
      'ReportedContentIsUser (eqv? kind of-user) 'ReportedContentIsRepo (eqv? kind of-repo) 'ReportedContentIsIssue (eqv? kind of-issue) 'ReportedContentIsComment (eqv? kind of-comment)
      'ShadowCopyID (new-object 'NullInt64 'Valid (and (of 'shadow_copy_id) #t)) 'ShadowCopyDate (or (hash-get r 'copied_unix) 0) 'Copy (if copy (fields-kept kind copy) []))))
(def (moderation-page! rq)
  (let (names (make-hash-table)) (for-each (lambda (c) (hash-put! names (car c) (cdr c))) categories)
    (put! rq 'Title (tr "admin.moderation.reports") 'PageIsAdminModerationReports #t 'AbuseCategories names 'GhostUserName "Ghost")))
(def (reports-page rq)
  (let (l (rows "SELECT r.*, g.times FROM abuse_report r JOIN (SELECT min(id) AS first, count(*) AS times FROM abuse_report WHERE status = 1 GROUP BY content_type, content_id) g ON g.first = r.id ORDER BY r.created_unix, r.id LIMIT 500"))
    (moderation-page! rq)
    (put! rq 'Reports (map (lambda (r) (report-object r (hash-ref r 'times) (content-of (hash-ref r 'content_type) (hash-ref r 'content_id)))) l)
      'MarkAsHandled 1 'MarkAsIgnored 2 'ActionSuspendAccount 1 'ActionDeleteAccount 2 'ActionDeleteRepo 3 'ActionDeleteIssue 4 'ActionDeleteComment 5)
    (page rq 200 "admin/moderation/reports")))
(def (report-details rq kind id)
  (let ((kind (whole kind)) (id (whole id)))
    (if (not (<= 1 kind 4)) (not-found rq)
      (let ((l (rows "SELECT r.*, s.raw_value AS copied, s.created_unix AS copied_unix FROM abuse_report r LEFT JOIN abuse_report_shadow_copy s ON s.id = r.shadow_copy_id WHERE r.status = 1 AND r.content_type = ? AND r.content_id = ? ORDER BY r.created_unix, r.id" kind id)) (about (content-of kind id)))
        (moderation-page! rq)
        (put! rq 'Type kind 'ID id 'Context (void) 'GetShadowCopyMap (make-func (lambda (_ report) (field report 'Copy []))))
        (when (pair? l)
          (put! rq 'Reports (map (cut report-object <> 1 about) l) 'ContentTypeIconName (vector-ref icons kind))
          (if about
            (let (who (caddr about)) (put! rq 'ContentReference (if (eqv? kind of-user) (substring (car about) 1 (string-length (car about))) (car about)) 'ContentURL (cadr about) 'Poster (if who (hash-ref who 'name) "") 'PosterURL (if who (string-append "/" (path-escape (hash-ref who 'name))) "")))
            (let (who (and (memv kind (list of-issue of-comment)) (ormap (lambda (r) (let (id (and (hash-get r 'copied) (hash-get (kept-in (hash-ref r 'copied)) "PosterID"))) (and (exact-integer? id) (> id 0) (user-by-id id)))) l)))
              (put! rq 'ContentReference (tr "admin.moderation.deleted_content_ref" kind id))
              (when who (put! rq 'AbuserName (hash-ref who 'name) 'AbuserURL (string-append "/" (path-escape (hash-ref who 'name))))))))
        (page rq 200 "admin/moderation/report_details")))))

(def (kept-in s) (let (v (with-catch (lambda (_) #f) (lambda () (string->json s (JSONReadOptions object-as-hash: #t))))) (if (hash-table? v) v (make-hash-table))))
(def fields '#(() (Name FullName Email LoginName Location Website Pronouns Description CreatedUnix UpdatedUnix LastLoginUnix Avatar AvatarEmail) (OwnerID OwnerName Name Description Website Topics Avatar CreatedUnix UpdatedUnix)
                  (RepoID Index PosterID Title Content ContentVersion CreatedUnix UpdatedUnix) (PosterID IssueID Content ContentVersion CreatedUnix UpdatedUnix)))
(def (fields-kept kind s)
  (let (t (kept-in s))
    (map (lambda (k)
           (let* ((name (symbol->string k)) (v (hash-get t name)))
             (new-object 'ShadowCopyField 'Key (case k ((PosterID) "Poster") ((LastLoginUnix) "LastLogin") (else name))
               'Value (cond ((and (exact-integer? v) (string-suffix? "Unix" name)) (as-go-prints v)) ((number? v) (number->string v)) ((string? v) v) ((list? v) (joined (filter string? v) ", ")) (else "")))))
         (vector-ref fields kind))))
(def (as-go-prints at)                      ; "2026-12-24 23:05:00 +0000 UTC"
  (let* ((s (rfc3339 at)) (zone (if (string-suffix? "Z" s) "+0000" (string-subst (substring s 19 (string-length s)) ":" "")))) (string-append (substring s 0 10) " " (substring s 11 19) " " zone " " (if (string=? zone "+0000") "UTC" zone))))

;;; What they do about it: answered with a line for the page's script to show

(def (act-on-report! rq me f)
  (let* ((of (lambda (k) (whole (form-value f k)))) (id (of "content_id")) (kind (of "content_type")) (report (of "report_action")) (action (of "content_action"))
         (bad (lambda (name) (plain 400 (string-append "Invalid parameter: " name "\n"))))
         (say (lambda (kind words) (html-answer (fragment rq "base/alert" (go-map 'Flash (flash kind words) 'IsHTMX #t)))))
         (status (lambda () (string-append "Status updated for report(s) with type #" (number->string kind) " and id #" (number->string id))))
         (done (lambda (words) (let (a (say 'SuccessMsg words)) (if (zero? report) a (html-answer (string-append (utf8->string (answer-body (say 'SuccessMsg (status)))) (utf8->string (answer-body a))))))))
         (kept (lambda (words) (let (a (say 'WarningMsg words)) (make-answer 200 (cons '("HX-Reswap" . "none") (answer-headers a)) (answer-body a))))) ; it stays in the list
         (settle! (lambda () (unless (zero? report) (run! "UPDATE abuse_report SET status = ?, resolved_unix = ? WHERE content_type = ? AND content_id = ?" (+ report 1) (current-seconds) kind id))))
         (gone (lambda () (settle!) (kept "This isn't there any more.")))
         (note (lambda (what) (log-line what " " (number->string id) ", reported, by " (hash-ref me 'name)))))
    (cond
     ((<= id 0) (bad "content_id")) ((not (<= 1 kind 4)) (bad "content_type")) ((not (<= 0 report 2)) (bad "report_action")) ((not (<= 0 action 5)) (bad "content_action"))
     ((= 0 report action) (plain 400 "Invalid combination of content_action and report_action parameters\n"))
     ((not (or (zero? action) (eqv? kind (vector-ref '#(0 1 1 2 3 4) action)))) (bad "content_action"))
     ((zero? action) (settle!) (say 'SuccessMsg (status)))
     ((<= action 2)
      (let (u (user-by-id id))
        (cond
         ((eqv? id (id-of me)) (if (= action 1) (say 'WarningMsg (tr "moderation.users.cannot_suspend_self")) (kept (tr "admin.users.cannot_delete_self"))))
         ((not u) (gone))
         ((on? (hash-ref u 'is_admin)) (if (= action 1) (say 'WarningMsg (tr "moderation.users.cannot_suspend_admins")) (kept (tr "moderation.users.cannot_delete_admins"))))
         ((= action 1)
          (cond ((organization? u) (say 'WarningMsg (tr "moderation.users.cannot_suspend_org"))) ((on? (hash-ref u 'prohibit_login)) (say 'InfoMsg (tr "moderation.users.already_suspended")))
                (else (in-transaction (lambda () (run! "UPDATE user SET prohibit_login = 1, updated_unix = ? WHERE id = ?" (current-seconds) id) (settle!))) (note "suspended: account") (done (tr "moderation.users.suspend_success")))))
         (else
          (let (why (with-catch (lambda (e) (if (refusal? e) (refusal-words e) (raise e))) (lambda () (if (organization? u) (whole-org! me u) (delete-account! me u #t)) #f)))
            (if why (kept why) (begin (note "deleted: account") (settle!) (done (tr "admin.users.deletion_success")))))))))
     ((= action 3)
      (let (repo (repo-by-id id))
        (if (not repo) (gone)
          (let (why (try-making (lambda () (delete-repo! me repo) #f) (lambda (kind what) (string-append "It can't be deleted: " (symbol->string kind)))))
            (if why (kept why) (begin (note "deleted: repository") (settle!) (done (tr "repo.settings.deletion_success"))))))))
     ((= action 4)
      (let* ((i (issue-by-id id)) (repo (and i (repo-by-id (hash-ref i 'repo_id)))))
        (if (not repo) (gone)
          (begin (in-transaction (lambda () (when (> (pinned i) 0) (after-pin! i "- 1" (pinned i))) (delete-issue! i) (settle!)))
                 ((after-delete) (repo-path repo) i) (note "deleted: issue") (done (tr "moderation.issue.deletion_success"))))))
     (else
      (let* ((c (comment-by-id id)) (i (and c (issue-by-id (hash-ref c 'issue_id)))) (repo (and i (repo-by-id (hash-ref i 'repo_id)))))
        (if (not repo) (gone)
          (begin (in-transaction (lambda () (delete-comment! me repo c) (settle!))) (note "deleted: comment") (done (tr "moderation.comment.deletion_success")))))))))
(def (whole-org! me org)                    ; with its repositories
  (for-each (cut delete-repo! me <>) (rows "SELECT * FROM repository WHERE owner_id = ? ORDER BY id" (id-of org)))
  (in-transaction (lambda () (delete-org! org))) (forget-files! org))
