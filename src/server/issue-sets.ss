;;; issue-sets.ss: a repository's labels and milestones: their pages, forms and buttons (routers/web/repo/issue_label.go, milestone.go).
(import :std/string/misc :std/text/pregexp
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" "page" "repo" "markup" "issues" "issue-view" "issue-write" "issue-forms")
(export fault colour-of new-label! change-label! delete-label! add-milestone! change-milestone! close-milestone! delete-milestone! end-of-day)

(def (labels-link repo) (string-append (repo-link repo) "/labels"))
(def (milestones-link repo) (string-append (repo-link repo) "/milestones"))
(def (reader? mode repo) (or (can? mode repo 2 1) (can? mode repo 3 1)))
(def (writer? mode repo) (or (can? mode repo 2 2) (can? mode repo 3 2)))

;;; A form's faults, in words, or #f: each field is (name words most), most #f for one that may be anything but empty,
;;; and (name words most #t) for one that may be empty
(def (fault form fields)
  (ormap (lambda (f) (let (s (form-value form (car f)))
                  (cond ((and (string=? (string-trim s) "") (null? (cdddr f))) (string-append (cadr f) (tr-text "form.require_error")))
                        ((longer? s (caddr f)) (string-append (cadr f) (tr-text "form.max_size_error" (number->string (caddr f))))) (else #f))))
         fields))

;;; Labels

(def (colour-of s)                          ; "#aabbcc", or #f
  (let* ((s (string-downcase (string-trim s))) (s (if (memv (string-length s) '(3 6)) (string-append "#" s) s)) (m (pregexp-match "^#(?:([0-9a-f])([0-9a-f])([0-9a-f])|[0-9a-f]{6})$" s)))
    (and m (if (= (string-length s) 4) (apply string-append "#" (map (lambda (c) (string-append c c)) (cdr m))) s))))
(def (new-label! repo name description colour exclusive?)
  (let (at (now)) (insert! "label" 'repo_id (id-of repo) 'org_id 0 'name name 'exclusive (if exclusive? 1 0) 'description description 'color colour 'num_issues 0 'num_closed_issues 0 'created_unix at 'updated_unix at 'archived_unix 0)))

(def (change-label! l name description colour exclusive? archived?)
  (run! "UPDATE label SET name = ?, description = ?, color = ?, exclusive = ?, archived_unix = ?, updated_unix = ? WHERE id = ?" name description colour (if exclusive? 1 0)
        (let (old (or (hash-ref l 'archived_unix) 0)) (cond ((not archived?) 0) ((> old 0) old) (else (now)))) (now) (id-of l))
  (count-label! (id-of l)))
(def (delete-label! id) (run! "DELETE FROM label WHERE id = ?" id) (run! "DELETE FROM issue_label WHERE label_id = ?" id) (run! "DELETE FROM comment WHERE label_id = ?" id))

;; the sets of labels a new repository can start with: options/label/. A line "#colour name ; description", or in a
;; .yaml file, "- name: …" with the lines about it below. => ((name colour description exclusive?) …)
(def label-sets '("Advanced" "Default"))
(def (label-set name)
  (let* ((yaml? (string=? name "Advanced")) (lines (string-split (utf8->string (read-file-bytes (string-append (assets) "/options/label/" name (if yaml? ".yaml" "")))) #\newline)))
    (if (not yaml?)
      (filter-map (lambda (s) (let (m (pregexp-match "^\\s*(#\\S+)\\s+([^;]*?)\\s*(?:;\\s*(.*?)\\s*)?$" s)) (and m [(caddr m) (colour-of (cadr m)) (or (cadddr m) "") #f]))) lines)
      (let loop ((l lines) (current #f) (out []))
        (let ((m (and (pair? l) (pregexp-match "^\\s*(- )?\\s*(name|color|description|exclusive):\\s*\"?(.*?)\"?\\s*$" (car l)))) (done (lambda () (if current (cons (let (of (lambda (k) (let (p (assoc k current)) (if p (cdr p) "")))) [(of "name") (colour-of (of "color")) (of "description") (string=? (of "exclusive") "true")]) out) out))))
          (cond ((null? l) (reverse (done))) ((not m) (loop (cdr l) current out)) ((cadr m) (loop (cdr l) [(cons (caddr m) (cadddr m))] (done))) (else (loop (cdr l) (cons (cons (caddr m) (cadddr m)) (or current [])) out))))))))

(define-repo-page! "labels"
  (lambda (rq repo o mode directory refs home rest)
    (if (or (pair? rest) (not (reader? mode repo))) (not-found rq)
      (let* ((sort (query rq "sort")) (order (cond ((string=? sort "reversealphabetically") "name DESC") ((string=? sort "leastissues") "num_issues") ((string=? sort "mostissues") "num_issues DESC") (else "name")))
             (of (lambda (column id) (map label-object (rows (string-append "SELECT * FROM label WHERE " column " = ? ORDER BY " order) id)))) (labels (of "repo_id" (id-of repo))) (owner (user-by-id (hash-ref repo 'owner_id))) (organization? (eqv? (hash-ref owner 'type) 1)))
        (when organization?
          (let (l (of "org_id" (id-of owner)))
            (for-each (lambda (l) (set-field! l 'NumOpenRepoIssues (value "SELECT count(*) FROM issue_label il JOIN issue i ON i.id = il.issue_id WHERE il.label_id = ? AND i.repo_id = ? AND i.is_closed = 0" (field l 'ID []) (id-of repo)))) l)
            (put! rq 'OrgLabels l 'IsOrganizationOwner (and (rq-user rq) (org-owner? (id-of (rq-user rq)) (id-of owner))) 'OrganizationLink (string-append "/org/" (path-escape (hash-ref owner 'name))))))
        (put! rq 'Title (tr-text "repo.labels") 'PageIsIssueList #t 'PageIsLabels #t 'Labels labels 'NumLabels (length labels) 'SortType sort 'State ""
          'LabelTemplateFiles (if (null? labels) (map (lambda (name) (new-object 'OptionFile 'DisplayName name 'Description (joined (map car (label-set name)) ", "))) label-sets) []))
        (page rq 200 "repo/issue/labels")))))

(define-form! "labels"
  (lambda (rq u repo o mode directory rest form)
    (let* ((action (if (= (length rest) 1) (car rest) "")) (back (lambda () (redirect (labels-link repo)))) (failed (lambda (words) (flash! rq "error" words) (back)))
           (fields (list (list "title" (tr-text "repo.issues.label_title") 50) (list "description" (tr-text "repo.issues.label_description") 200 #t) (list "color" (tr-text "repo.issues.label_color") 7)))
           (name (form-value form "title")) (description (form-value form "description")) (colour (colour-of (form-value form "color"))) (exclusive? (yes? (form-value form "exclusive"))) (id (whole (form-value form "id"))))
      (cond
       ((not (writer? mode repo)) (not-found rq))
       ((string=? action "new")
        (cond ((fault form fields) => failed) ((not colour) (failed (tr-text "form.unknown_error"))) (else (new-label! repo name description colour exclusive?) (back))))
       ((string=? action "edit")
        (let (l (row "SELECT * FROM label WHERE id = ? AND repo_id = ?" id (id-of repo)))
          (cond ((not l) (not-found rq)) ((fault form fields) => failed) ((not colour) (failed (tr-text "form.unknown_error")))
                (else
                 (change-label! l name description colour exclusive? (yes? (form-value form "is_archived"))) (back)))))
       ((string=? action "delete")
        (when (value "SELECT id FROM label WHERE id = ? AND repo_id = ?" id (id-of repo))
          (in-transaction (lambda () (delete-label! id))))
        (flash! rq "success" (tr-text "repo.issues.label_deletion_success")) (go-to (labels-link repo)))
       ((string=? action "initialize")
        (let (set (form-value form "template_name"))
          (if (member set label-sets) (in-transaction (lambda () (for-each (lambda (l) (new-label! repo (car l) (caddr l) (cadr l) (cadddr l))) (label-set set)) (back)))
            (failed (tr-text "repo.issues.label_templates.fail_to_load_file" set (string-append "label template \"" set "\" not found"))))))
       (else (not-found rq))))))

;;; Milestones

(def (count-milestones! repo)
  (run! "UPDATE repository SET num_milestones = (SELECT count(*) FROM milestone WHERE repo_id = ?), num_closed_milestones = (SELECT count(*) FROM milestone WHERE repo_id = ? AND is_closed = 1) WHERE id = ?" (id-of repo) (id-of repo) (id-of repo)))
(def (add-milestone! repo title content due) ; => its id
  (let (id (insert! "milestone" 'repo_id (id-of repo) 'name (string-trim title) 'content content 'is_closed 0 'num_issues 0 'num_closed_issues 0 'completeness 0 'created_unix (now) 'updated_unix (now) 'deadline_unix due 'closed_date_unix 0))
    (count-milestones! repo) id))
(def (change-milestone! m title content due) (run! "UPDATE milestone SET name = ?, content = ?, deadline_unix = ?, updated_unix = ? WHERE id = ?" (string-trim title) content due (now) (id-of m)) (count-milestone! (id-of m)))
(def (close-milestone! repo m close?)
  (if close? (run! "UPDATE milestone SET is_closed = 1, closed_date_unix = ?, updated_unix = ? WHERE id = ?" (now) (now) (id-of m)) (run! "UPDATE milestone SET is_closed = 0, updated_unix = ? WHERE id = ?" (now) (id-of m)))
  (count-milestones! repo))
(def (delete-milestone! repo m)
  (run! "DELETE FROM milestone WHERE id = ?" (id-of m)) (count-milestones! repo) (run! "UPDATE issue SET milestone_id = 0 WHERE milestone_id = ?" (id-of m)) (run! "UPDATE repository SET updated_unix = ? WHERE id = ?" (now) (id-of repo)))
(def (milestone-here repo id) (and (pregexp-match "^[1-9][0-9]{0,14}$" id) (row "SELECT * FROM milestone WHERE id = ? AND repo_id = ?" (string->number id) (id-of repo))))
(def (shown-milestone rq repo m directory)
  (let (o (milestone-object m (repo-link repo))) (set-field! o 'RenderedContent (marked (hash-ref m 'content) rq (reference-names repo (rq-user rq) directory))) o))
(def (end-of-day s)                         ; "2027-03-01" => its last second; "" => never; else #f
  (let* ((s (if (string=? s "") "9999-12-31" s)) (at (and (pregexp-match "^[0-9]{4}-[0-9]{2}-[0-9]{2}$" s) (value "SELECT CAST(strftime('%s', ?) AS INTEGER) + 86399 WHERE date(?) = ?" s s s)))) at))
(def (milestone-orders sort)
  (cond ((string=? sort "furthestduedate") "deadline_unix DESC") ((string=? sort "leastcomplete") "completeness") ((string=? sort "mostcomplete") "completeness DESC") ((string=? sort "leastissues") "num_issues") ((string=? sort "mostissues") "num_issues DESC")
        ((string=? sort "id") "id") ((string=? sort "name") "name DESC") (else "deadline_unix, name")))
(def (milestone-list rq repo mode directory)
  (let* ((closed? (string=? (query rq "state") "closed")) (sort (query rq "sort")) (keyword (string-trim (query rq "q"))) (condition "repo_id = ? AND is_closed = ? AND (? = '' OR instr(upper(name), upper(?)) > 0)")
         (count (lambda (closed) (value (string-append "SELECT count(*) FROM milestone WHERE " condition) (id-of repo) closed keyword keyword))) (open (count 0)) (closed (count 1)) (total (if closed? closed open)) (size (or (string->number (setting "ui.ISSUE_PAGING_NUM" "20")) 20)) (at (max 1 (int-of rq "page")))
         (link (lambda (state) (string-append (milestones-link repo) "?state=" state "&q=" (query-escape keyword) "&sort=" (query-escape sort)))) (state (if closed? "closed" "open")))
    (put! rq 'Title (tr-text "repo.milestones") 'PageIsIssueList #t 'PageIsMilestones #t 'OpenCount open 'ClosedCount closed 'OpenLink (link "open") 'ClosedLink (link "closed") 'State state 'SortType sort 'Keyword keyword 'IsShowClosed closed?
      'Milestones (map (cut shown-milestone rq repo <> directory) (rows (string-append "SELECT * FROM milestone WHERE " condition " ORDER BY " (milestone-orders sort) " LIMIT ? OFFSET ?") (id-of repo) (if closed? 1 0) keyword keyword size (* size (- at 1))))
      'Page (pagination total size at 5 (string-append "state=" state "&q=" (query-escape keyword))))
    (page rq 200 "repo/issue/milestones")))
(def (milestone-form! rq edit? title content deadline)
  (put! rq 'Title (tr-text (if edit? "repo.milestones.edit" "repo.milestones.new")) 'PageIsMilestones #t 'title title 'content content 'deadline deadline)
  (put! rq (if edit? 'PageIsEditMilestone 'PageIsIssueList) #t))
(define-repo-page! "milestones"
  (lambda (rq repo o mode directory refs home rest)
    (let (may-write? (and (writer? mode repo) (not (on? (hash-ref repo 'is_archived)))))
      (cond
       ((not (reader? mode repo)) (not-found rq)) ((null? rest) (milestone-list rq repo mode directory))
       ((not (rq-user rq)) (sign-in-first rq)) ((not may-write?) (not-found rq))
       ((equal? rest '("new")) (milestone-form! rq #f "" "" "") (page rq 200 "repo/issue/milestone_new"))
       ((and (= (length rest) 2) (string=? (cadr rest) "edit") (milestone-here repo (car rest)))
        => (lambda (m) (milestone-form! rq #t (hash-ref m 'name) (text (hash-ref m 'content)) (field (milestone-object m (repo-link repo)) 'DeadlineString [])) (page rq 200 "repo/issue/milestone_new")))
       (else (not-found rq))))))
(define-repo-page! "milestone"
  (lambda (rq repo o mode directory refs home rest)
    (let (m (and (= (length rest) 1) (reader? mode repo) (milestone-here repo (car rest))))
      (if (not m) (not-found rq)
        (begin
          (put! rq 'Title (hash-ref m 'name) 'Milestone (shown-milestone rq repo m directory))
          (assign-list! rq repo o mode (cond ((not (can? mode repo 3 1)) #f) ((not (can? mode repo 2 1)) #t) (else 'both)) (id-of m) (int-of rq "project"))
          (put! rq 'NewIssueChooseTemplate #f 'CanWriteIssues (can? mode repo 2 2) 'CanWritePulls (can? mode repo 3 2))
          (page rq 200 "repo/issue/milestone_issues"))))))

(define-form! "milestones"
  (lambda (rq u repo o mode directory rest form)
    (let* ((edit? (and (= (length rest) 2) (string=? (cadr rest) "edit"))) (m (and (= (length rest) 2) (milestone-here repo (car rest)))) (title (form-value form "title")) (content (form-value form "content")) (deadline (form-value form "deadline")) (due (end-of-day deadline))
           (again (lambda (words) (milestone-form! rq edit? title content deadline) (put! rq 'Flash (flash 'ErrorMsg words)) (page rq 200 "repo/issue/milestone_new"))))
      (cond
       ((not (writer? mode repo)) (not-found rq))
       ((or edit? (equal? rest '("new")))
        (cond
         ((and edit? (not m)) (not-found rq))
         ((fault form (list (list "title" (string-append "form.Title") 50))) => (lambda (words) (put! rq 'Err_Title #t) (again words)))
         ((not due) (put! rq 'Err_Deadline #t) (again (tr-text "repo.milestones.invalid_due_date_format")))
         (else
          (in-transaction
           (lambda ()
             (if edit? (change-milestone! m title content due) (add-milestone! repo title content due))))
          (flash! rq "success" (safe-text (tr (if edit? "repo.milestones.edit_success" "repo.milestones.create_success") (if edit? (string-trim title) title)))) (redirect (milestones-link repo)))))
       ((equal? rest '("delete"))
        (let (m (milestone-here repo (form-value form "id")))
          (when m (in-transaction (lambda () (delete-milestone! repo m)))))
        (flash! rq "success" (tr-text "repo.milestones.deletion_success")) (go-to (milestones-link repo)))
       ((not (= (length rest) 2)) (not-found rq))
       ((not (member (cadr rest) '("open" "close"))) (go-to (milestones-link repo)))
       ((not m) (not-found rq))
       (else
        (let (close? (string=? (cadr rest) "close"))
          (unless (eq? close? (on? (hash-ref m 'is_closed)))
            (in-transaction (lambda () (close-milestone! repo m close?))))
          (go-to (string-append (milestones-link repo) "?state=" (cadr rest)))))))))
