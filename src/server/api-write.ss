;;; api-write.ss: what the API changes besides code: issues, comments, labels, milestones, reactions, pins, locks, who follows
;;; an issue (routers/api/v1/repo). The changes themselves are those of the pages: issue-write, issue-sets.
;;; What someone may do is always asked of call-mode, which the token has already narrowed.
(import :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "events" "model" "web" "issues" "issue-view" "issue-write" (only-in "markup" reading) "issue-sets" "api" "api-objects"
        (only-in "issue-forms" mine? reopen-pull bring-head after-delete allowed-reactions reaction-blocked? blank-text?)
        (only-in "api-read" ok the-issue milestone-named either-unit! row-id page-or-all listed!))
(export #t)

(def (nothing status) (make-answer status (if (eqv? status 204) (cdr api-headers) api-headers) (u8vector)))
(def (refuse words) (stop 403 words))
(def (writes? c i) (or (can? (call-mode c) (call-repo c) (if (pull? i) 3 2) 2) (admin? c)))
(def (writer! c i) (unless (writes? c i) (refuse (if (pull? i) "This needs the right to write pull requests here." "This needs the right to write issues here."))))
(def (unlocked! c i) (when (and (on? (hash-ref i 'is_locked)) (not (writes? c i))) (refuse "You cannot change a locked issue.")))
(def (admin! c) (unless (admin? c) (refuse "user should be an owner or a collaborator with admin write of a repository")))
(def (unblocked! c i) (when (blocked-here? (call-user c) (call-repo c) i) (refuse "You are blocked by who owns the repository or who opened this.")))
;; the time a change shall have been made at, if not now: only who administers the repository may say
(def (time-asked c given i)
  (let (at (given "updated_at"))
    (when at
      (unless (or (at-least? (call-mode c) 3) (site-admin? c)) (refuse "user needs to have admin or repository owner right to set an update date"))
      (unless (<= (hash-ref i 'created_unix) (car at) (current-seconds)) (refuse "unallowed update date, because given date must be between issue creation date and now")))
    (and at (car at))))
;; texts: those that will be looked through for what they name
(def (change-at at thunk . texts) (reading texts (lambda () (parameterize ((acting-at at)) (in-transaction thunk)))))
(def (short-enough s) (if (too-long? s) (stop 422 (string-append "[body]: at most " (number->string most-written) " characters")) s))
(def (issue-now i) (issue-by-id (row-id i)))
(def (issue-answer c status i) (json status (issue-json c (issue-now i) (call-repo c))))

;;; What a change names

;; names of users => their ids, who can all be given work here
(def (assignees-named c given)
  (unique (filter-map (lambda (name)
                        (and (not (string=? name ""))
                             (let (u (or (user-by-name name) (stop 422 (string-append "Assignee does not exist: [name: " name "]"))))
                               (unless (assignable? (call-repo c) (row-id u)) (stop 422 (string-append name " can't be assigned here.")))
                               (row-id u))))
                      (append (or (given "assignees") []) [(or (given "assignee") "")]))))
(def (milestone-asked c id)
  (unless (or (zero? id) (value "SELECT id FROM milestone WHERE id = ? AND repo_id = ?" id (row-id (call-repo c)))) (stop 422 "There is no such milestone here."))
  id)
(def (closing-asked state) (cond ((string=? state "closed") #t) ((string=? state "open") #f) (else (stop 422 "[state]: this has to be open or closed"))))
(def (title-asked given) (let (title (or (given "title") "")) (if (and (not (string=? title "")) (blank-text? title)) (stop 422 "[title]: Required") (string-trim title))))

;;; Issues

(def (assign! c i ids)                      ; exactly these. First who no longer is, then who is new, as Forgejo
  (let (had (map (cut hash-ref <> 'assignee_id) (rows "SELECT assignee_id FROM issue_assignees WHERE issue_id = ? ORDER BY id" (row-id i))))
    (for-each (lambda (id) (unless (memv id ids) (toggle-assignee! (call-user c) (call-repo c) i id))) had)
    (for-each (lambda (id) (unless (memv id had) (toggle-assignee! (call-user c) (call-repo c) i id))) ids)))
(def (label! c i ids)                       ; exactly these; of two that exclude each other, the last
  (let* ((l (filter-map (cut label-here (call-repo c) <>) (unique ids)))
         (l (let loop ((l l)) (cond ((null? l) []) ((and (scope-of-label (car l)) (member (scope-of-label (car l)) (map scope-of-label (cdr l)))) (loop (cdr l))) (else (cons (car l) (loop (cdr l)))))))
         (l (list-sort (lambda (a b) (< (row-id a) (row-id b))) l)))
    (for-each (cut attach-label! (call-user c) (call-repo c) i <>) l)
    (for-each (lambda (had) (unless (memv (row-id had) (map row-id l)) (detach-label! (call-user c) (call-repo c) i had))) (labels-of-issue i "label.id"))))
(def (labels-of-issue i order) (rows (string-append "SELECT label.* FROM label JOIN issue_label il ON il.label_id = label.id WHERE il.issue_id = ? ORDER BY " order) (row-id i)))
(def (retitle! c i title)
  (unless (or (string=? title "") (string=? title (text (hash-ref i 'name)))) (unblocked! c i) (rename! (call-user c) (call-repo c) i title)))
(def (rewrite-issue! c i content)
  (when content (unblocked! c i) (rewrite! (call-user c) (call-repo c) i content (hash-ref (issue-now i) 'content_version))))
(def (merged? i) (and (pull? i) (on? (value "SELECT has_merged FROM pull_request WHERE issue_id = ?" (row-id i)))))
(def (close! c i close?)
  (when (merged? i) (stop 412 "cannot change state of this pull request, it was already merged"))
  (let* ((i (issue-now i)) (u (call-user c)) (repo (call-repo c)))
    (unless (eq? close? (closed? i))
      (unblocked! c i)
      (when (and (pull? i) (not close?)) (let (ready ((reopen-pull) u repo i (repo-path repo))) (when (pair? ready) (stop 409 (apply tr-words ready)))))
      (case (set-closed! u repo i close?)
        ((dependencies) (stop 412 (string-append "cannot close this " (if (pull? i) "pull request" "issue") " because it still has open dependencies"))) ((blocked) (refuse "You are blocked here.")) (else (void))))))
;; before the transaction, for who may do it: what opening a pull request again needs is fetched. close: as asked for, [#t], [#f] or #f
(def (before-opening c i close) (when (and close (not (car close)) (pull? i) (closed? i) (not (blocked-here? (call-user c) (call-repo c) i))) ((bring-head) i)))
(def (tr-words key . args) (rx-replace* "<[^>]*>" (safe-text (apply tr key args)) ""))

(define-repo-change! "POST" "issues" ["issue"] 2
  (lambda (c)
    (let* ((given (body c '(("title" text #t) ("body" text) ("ref" text) ("assignee" text) ("assignees" texts) ("due_date" time) ("milestone" number) ("labels" numbers) ("closed" yes)))) (title (title-asked given)) (u (call-user c)) (repo (call-repo c))
           (writer? (or (can? (call-mode c) repo 2 2) (admin? c))) (mine (lambda (v otherwise) (if writer? (or v otherwise) otherwise))) ; who only reads can't choose these: they are left out without a word, as in Forgejo
           (assignees (if writer? (assignees-named c given) [])))
      (when (blocked? u (hash-ref repo 'owner_id)) (refuse "You are blocked by who owns this repository."))
      (issue-answer c 201
        (change-at #f
         (lambda ()
           (let (i (new-issue! u repo title (or (given "body") "") (mine (given "milestone") 0) (mine (given "labels") []) assignees (or (given "ref") "") #f (if writer? (max 0 (car (or (given "due_date") '(0)))) 0)))
             (announce-issue! u repo i)
             (when (given "closed") (close! c i #t))
             i))
         (short-enough (or (given "body") "")))))))

(define-repo-change! "PATCH" "issues/:" ["issue"] #f
  (lambda (c index)
    (let* ((given (body c '(("title" text) ("body" text) ("ref" text) ("assignee" text) ("assignees" texts) ("milestone" number) ("state" text) ("due_date" time) ("unset_due_date" yes) ("updated_at" time)))) (i (the-issue c index)) (writer? (writes? c i))
           (locked? (on? (hash-ref i 'is_locked))) (theirs? (or writer? (and (mine? (call-user c) i) (not locked?)))) (title (title-asked given))
           (no (append (if (and (given "updated_at") (not (or (at-least? (call-mode c) 3) (site-admin? c)))) ["updated_at"] []) (if (and (given "milestone") (not writer?)) ["milestone"] [])
                       (if theirs? [] (filter-map (lambda (name) (and (if (string=? name "title") (not (string=? title "")) (given name)) (string-append name (if locked? "(locked)" "")))) '("title" "body" "ref" "state"))))))
      (when (pair? no) (refuse (string-append "No permission to edit the following issue fields: " (joined no ","))))
      (let ((at (time-asked c given i)) (due (due-asked c given writer?)) (close (and (given "state") [(closing-asked (given "state"))])) (milestone (and (given "milestone") (milestone-asked c (given "milestone"))))
            ;; who only reads may send these, but they do nothing: as in Forgejo
            (assignees (and writer? (or (given "assignee") (given "assignees")) [(assignees-named c given)])))
        (before-opening c i close)
        (change-at at
         (lambda ()
           (change-issue! c i title (given "body") due (and assignees (car assignees)) milestone (given "ref"))
           (when close (close! c i (car close))))
         (or (short-enough (given "body")) "") (if (string=? title "") "" (text (hash-ref i 'content)))))
      (issue-answer c 201 i))))
;; the day it is due, as [seconds], 0 for none; #f: that isn't asked
(def (due-asked c given may?)
  (and may? (cond ((given "unset_due_date") [0]) ((given "due_date") => (lambda (at) [(max 0 (end-of-that-day at))])) (else #f))))
(def (change-issue! c i title content due assignees milestone (ref #f))
  (let ((u (call-user c)) (repo (call-repo c)))
    (retitle! c i title) (rewrite-issue! c (issue-now i) content) (when (and ref (not (string=? ref (text (hash-ref i 'ref))))) (set-ref! u repo i ref))
    (when due (set-deadline! u repo i (car due))) (when assignees (assign! c i assignees)) (when milestone (set-milestone! u repo i milestone))))

(define-repo-change! "DELETE" "issues/:" ["issue"] #f
  (lambda (c index)
    (admin! c)
    (let (i (the-issue c index))
      (in-transaction
       (lambda ()
         (when (> (pinned i) 0) (after-pin! i "- 1" (pinned i)))
         (delete-issue! i)
         ((after-delete) (repo-path (call-repo c)) i)))
      (nothing 204))))

(define-repo-change! "POST" "issues/:/deadline" ["issue"] #f
  (lambda (c index)
    (let* ((given (body c '(("due_date" time)))) (i (the-issue c index)) (at (given "due_date")) (due (if at (max 0 (end-of-that-day (cons (+ (car at) (cdr at)) 0))) 0))) ; the day as written, ending in the server's time
      (writer! c i) (in-transaction (lambda () (set-deadline! (call-user c) (call-repo c) i due)))
      (json 201 (vector "due_date" (if (zero? due) "0001-01-01T00:00:00Z" (time-of due)))))))

(define-repo-change! "PUT" "issues/:/lock" ["issue"] #f
  (lambda (c index)
    (let* ((given (body c '(("reason" text #t)))) (i (the-issue c index)))
      (writer! c i) (when (on? (hash-ref i 'is_locked)) (stop 409 "This is locked already."))
      (in-transaction (lambda () (set-locked! (call-user c) (call-repo c) i #t (given "reason")))) (nothing 204))))
(define-repo-change! "DELETE" "issues/:/lock" ["issue"] #f
  (lambda (c index)
    (let (i (the-issue c index))
      (writer! c i) (unless (on? (hash-ref i 'is_locked)) (stop 409 "This isn't locked."))
      (in-transaction (lambda () (set-locked! (call-user c) (call-repo c) i #f ""))) (nothing 204))))

(define-repo-change! "POST" "issues/:/pin" ["issue"] #f
  (lambda (c index)
    (admin! c)
    (let (i (the-issue c index))
      (unless (> (pinned i) 0) (unless (in-transaction (lambda () (pin! (call-user c) (call-repo c) i))) (stop 409 "You have reached the maximum number of pinned issues")))
      (nothing 204))))
(define-repo-change! "DELETE" "issues/:/pin" ["issue"] #f
  (lambda (c index) (admin! c) (let (i (the-issue c index)) (in-transaction (lambda () (unpin! (call-user c) (call-repo c) i))) (nothing 204))))
(define-repo-change! "PATCH" "issues/:/pin/:" ["issue"] #f
  (lambda (c index position)
    (admin! c)
    (let ((i (the-issue c index)) (at (whole-number position)))
      (when (and (< at 1) (> (pinned i) 0)) (stop 422 "The Position can't be lower than 1"))
      (in-transaction (lambda () (move-pin! i at))) (nothing 204))))

;;; Labels of an issue

(def (labels-answer c i) (ok (labels-json (row-id i) (call-repo c))))
(def (labels-named c given)                 ; ids, or names, not both; what isn't here is passed over
  (let ((l (or (given "labels") [])) (repo (call-repo c)))
    (cond ((andmap (lambda (v) (and (exact-integer? v) (< (abs v) 9223372036854775808))) l) l)
          ((andmap string? l) (append-map* (lambda (name) (map row-id (rows "SELECT id FROM label WHERE name = ? AND (repo_id = ? OR (org_id <> 0 AND org_id = ?))" name (row-id repo) (hash-ref repo 'owner_id)))) l))
          (else (stop 400 "labels should be an array of strings or integers")))))
(def (define-labels! method change!)
  (define-repo-change! method "issues/:/labels" ["issue"] #f
    (lambda (c index)
      (let* ((given (body c '(("labels" any) ("updated_at" time)))) (i (the-issue c index)) (ids (labels-named c given)))
        (writer! c i) (change-at (time-asked c given i) (lambda () (change! c i ids))) (labels-answer c i)))))
(define-labels! "POST" (lambda (c i ids) (for-each (cut attach-label! (call-user c) (call-repo c) i <>) (list-sort (lambda (a b) (< (row-id a) (row-id b))) (filter-map (cut label-here (call-repo c) <>) (unique ids)))) (labels-told! c i)))
(define-labels! "PUT" (lambda (c i ids) (label! c i ids) (labels-told! c i)))
(def (labels-told! c i) (tell-labels! (call-user c) (call-repo c) i))
(def (unlabel! c i l action at) (change-at at (lambda () (for-each (cut detach-label! (call-user c) (call-repo c) i <>) l) (tell! (call-user c) (call-repo c) 'issue i action))) (nothing 204))
(define-repo-change! "DELETE" "issues/:/labels" ["issue"] #f
  (lambda (c index) (let* ((given (body c '(("updated_at" time)))) (i (the-issue c index))) (writer! c i) (unlabel! c i (labels-of-issue i "label.name") "label_cleared" (time-asked c given i)))))
(define-repo-change! "DELETE" "issues/:/labels/:" ["issue"] #f
  (lambda (c index name)
    (let* ((given (body c '(("updated_at" time)))) (i (the-issue c index)) (repo (call-repo c)) (id (whole-number name)) (at (begin (writer! c i) (time-asked c given i))))
      (unlabel! c i [(or (row "SELECT * FROM label WHERE name = ? AND (repo_id = ? OR (org_id <> 0 AND org_id = ?)) ORDER BY repo_id DESC LIMIT 1" name (row-id repo) (hash-ref repo 'owner_id)) (row "SELECT * FROM label WHERE id = ? AND repo_id = ?" id (row-id repo))
                         (stop 422 (string-append "label does not exist [name: " name "]")))] "label_updated" at))))

;;; Who follows an issue

(def (follow! c index name on?*)
  (let ((i (the-issue c index)) (u (or (user-by-name name) (missing))))
    (unless (or (eqv? (row-id u) (row-id (call-user c))) (site-admin? c)) (refuse (string-append (hash-ref (call-user c) 'name) " is not permitted to change subscriptions for " (hash-ref u 'name))))
    (if (eq? on?* (and (watching-issue? u i (call-repo c)) #t)) (nothing 200) (begin (watch! u i on?*) (nothing 201)))))
(define-repo-change! "PUT" "issues/:/subscriptions/:" ["issue"] #f (lambda (c index name) (follow! c index name #t)))
(define-repo-change! "DELETE" "issues/:/subscriptions/:" ["issue"] #f (lambda (c index name) (follow! c index name #f)))
(define-repo-api! "issues/:/subscriptions/check" ["issue"] #f
  (lambda (c index)
    (signed! c)
    (let* ((i (the-issue c index)) (on? (and (watching-issue? (call-user c) i (call-repo c)) #t)))
      (ok (vector "subscribed" on? "ignored" (not on?) "reason" null "created_at" (time-of (hash-ref i 'created_unix)) "url" (string-append (issue-api-url (call-repo c) i) "/subscriptions") "repository_url" (repo-api-url (call-repo c)))))))
(define-repo-api! "issues/:/subscriptions" ["issue"] #f
  (lambda (c index)
    (let (i (the-issue c index))
      (let-values (((l total) (page-or-all c "user JOIN issue_watch w ON w.user_id = user.id" "w.issue_id = ? AND w.is_watching = 1 AND user.is_active = 1 AND user.prohibit_login = 0" [(row-id i)] "w.id")))
        (paged! c total #f) (ok (map (cut user-for c <>) (filter (cut sees-user? c <>) l)))))))

;;; Reactions

(def (reaction-json c r) (vector "user" (user-for c (writer (hash-ref r 'user_id))) "content" (hash-ref r 'type) "created_at" (time-of (hash-ref r 'created_unix))))
(def (reactions-answer c i comment)
  (let (kinds (allowed-reactions))
    (let-values (((l total) (page-or-all c "reaction" (string-append "issue_id = ? AND coalesce(comment_id, 0) = ? AND type IN (" (joined (map (lambda (_) "?") kinds) ", ") ")") (cons* (row-id i) comment kinds) "created_unix, id")))
      (when (zero? comment) (paged! c total #f))
      (ok (if (null? l) null (map (cut reaction-json c <>) l))))))
(def (reacting c i comment add?)
  (let* ((given (body c '(("content" text)))) (kind (or (given "content") "")) (u (call-user c)))
    (unlocked! c i)
    (cond
     ((not add?) (react! u i comment kind #f) (nothing 200))
     ((not (member kind (allowed-reactions))) (refuse (string-append "'" kind "' is not an allowed reaction"))) ((reaction-blocked? u i comment) (refuse "You are blocked here."))
     (else
      (let* ((there (lambda () (row "SELECT * FROM reaction WHERE issue_id = ? AND coalesce(comment_id, 0) = ? AND user_id = ? AND type = ? AND original_author_id = 0" (row-id i) comment (row-id u) kind))) (before (there)))
        (if before (ok (reaction-json c before)) (begin (react! u i comment kind #t) (json 201 (reaction-json c (there))))))))))
(define-repo-api! "issues/:/reactions" ["issue"] #f (lambda (c index) (reactions-answer c (the-issue c index) 0)))
(define-repo-change! "POST" "issues/:/reactions" ["issue"] #f (lambda (c index) (reacting c (the-issue c index) 0 #t)))
(define-repo-change! "DELETE" "issues/:/reactions" ["issue"] #f (lambda (c index) (reacting c (the-issue c index) 0 #f)))

;;; Comments

;; => (values the comment, its issue). One of a review still being written is there for who writes it only.
(def (the-comment c id)
  (let* ((m (row "SELECT * FROM comment WHERE id = ?" (whole-number id))) (i (and m (issue-by-id (hash-ref m 'issue_id)))) (me (call-user c)))
    (unless (and i (eqv? (hash-ref i 'repo_id) (row-id (call-repo c))) (reads? c (if (pull? i) 3 2)) (or (not (pending-comment? m)) (and me (eqv? (row-id me) (hash-ref m 'poster_id))))) (missing))
    (values m i)))
(def (their-comment c id)                   ; one they may change
  (let-values (((m i) (the-comment c id)))
    (unless (or (eqv? (row-id (call-user c)) (hash-ref m 'poster_id)) (writes? c i)) (refuse "This is someone else's comment."))
    (unlocked! c i) (values m i)))
(define-repo-change! "POST" "issues/:/comments" ["issue"] #f
  (lambda (c index)
    (let (i (the-issue c index))
      (unlocked! c i)
      (let (given (body c '(("body" text #t) ("updated_at" time))))
        (let* ((at (time-asked c given i)) (id (begin (unblocked! c i) (change-at at (lambda () (comment! (call-user c) (call-repo c) i (given "body"))) (short-enough (given "body")))))) (json 201 (comment-json (row "SELECT * FROM comment WHERE id = ?" id) i (call-repo c))))))))
(def (edit-comment c id (index #f))
  (let (given (body c '(("body" text #t) ("updated_at" time))))
    (let-values (((m i) (their-comment c id)))
      (of-issue! i index)
      (if (not (memv (hash-ref m 'type) '(0 21 22))) (nothing 204)
        (begin
          (change-at (time-asked c given i) (lambda () (rewrite-comment! (call-user c) (call-repo c) i m (given "body") (hash-ref m 'content_version))) (short-enough (given "body")))
          (ok (comment-json (row "SELECT * FROM comment WHERE id = ?" (row-id m)) i (call-repo c))))))))
(def (remove-comment c id kind (index #f))  ; kind: 0 a comment, 21 a remark on lines; any other is left alone, as in Forgejo
  (let-values (((m i) (their-comment c id)))
    (of-issue! i index)
    (when (eqv? (hash-ref m 'type) kind)
      (in-transaction (lambda () (delete-comment! (call-user c) (call-repo c) m))))
    (nothing 204)))
(def (of-issue! i index) (when (and index (not (eqv? (whole-number index) (hash-ref i 'index)))) (missing)))
(define-repo-change! "PATCH" "issues/comments/:" ["issue"] #f (lambda (c id) (edit-comment c id)))
(define-repo-change! "DELETE" "issues/comments/:" ["issue"] #f (lambda (c id) (remove-comment c id 0)))
(define-repo-change! "PATCH" "issues/:/comments/:" ["issue"] #f (lambda (c index id) (edit-comment c id index)))   ; the older addresses
(define-repo-change! "DELETE" "issues/:/comments/:" ["issue"] #f (lambda (c index id) (remove-comment c id 0 index)))
(define-repo-api! "issues/comments/:/reactions" ["issue"] #f (lambda (c id) (let-values (((m i) (the-comment c id))) (reactions-answer c i (row-id m)))))
(define-repo-change! "POST" "issues/comments/:/reactions" ["issue"] #f (lambda (c id) (let-values (((m i) (the-comment c id))) (reacting c i (row-id m) #t))))
(define-repo-change! "DELETE" "issues/comments/:/reactions" ["issue"] #f (lambda (c id) (let-values (((m i) (the-comment c id))) (reacting c i (row-id m) #f))))

;;; The labels and milestones there are

(def (sets! c)                              ; who may change them: writers of issues or of pull requests
  (either-unit! c) (unless (or (can? (call-mode c) (call-repo c) 2 2) (can? (call-mode c) (call-repo c) 3 2) (admin? c)) (refuse "user should have a permission to write to a repo")))
(def (colour-asked s) (or (colour-of s) (stop 422 (string-append "bad color code: " s))))
(def (label-row c id) (row "SELECT * FROM label WHERE id = ? AND repo_id = ?" id (row-id (call-repo c))))
(def label-fields '(("name" text) ("exclusive" yes) ("color" text) ("description" text) ("is_archived" yes)))
(define-repo-change! "POST" "labels" ["issue"] #f
  (lambda (c)
    (sets! c)
    (let* ((given (body c (cons* '("name" text #t) '("color" text #t) label-fields))) (colour (colour-asked (given "color"))))
      (json 201 (label-json (in-transaction
                             (lambda ()
                               (let (id (new-label! (call-repo c) (given "name") (or (given "description") "") colour (given "exclusive")))
                                 (when (given "is_archived") (run! "UPDATE label SET archived_unix = ? WHERE id = ?" (now) id))
                                 (label-row c id))))
                            (call-repo c))))))
(define-repo-change! "PATCH" "labels/:" ["issue"] #f
  (lambda (c id)
    (sets! c)
    (let* ((given (body c label-fields)) (l (or (label-row c (whole-number id)) (missing))) (or-as-it-was (lambda (name key) (or (given name) (text (hash-ref l key)))))
           (colour (colour-asked (or-as-it-was "color" 'color))) (name (or-as-it-was "name" 'name)))
      (when (blank-text? name) (stop 422 "[name]: Required"))
      (in-transaction (lambda () (change-label! l name (or-as-it-was "description" 'description) colour (given "exclusive" (on? (hash-ref l 'exclusive))) (given "is_archived" (> (or (hash-ref l 'archived_unix) 0) 0)))))
      (ok (label-json (label-row c (row-id l)) (call-repo c))))))
(define-repo-change! "DELETE" "labels/:" ["issue"] #f
  (lambda (c id) (sets! c) (let (l (label-row c (whole-number id))) (when l (in-transaction (lambda () (delete-label! (row-id l))))) (nothing 204))))

(def milestone-fields '(("title" text) ("description" text) ("due_on" time) ("state" text)))
(def (milestone-answer status id) (json status (milestone-json (row "SELECT * FROM milestone WHERE id = ?" id))))
(define-repo-change! "POST" "milestones" ["issue"] #f
  (lambda (c)
    (sets! c)
    (let* ((given (body c (cons '("title" text #t) milestone-fields))) (title (title-asked given)) (close? (and (given "state") (closing-asked (given "state")))) (due (if (given "due_on") (car (given "due_on")) 253402214400))) ; 9999-12-31: never
      (milestone-answer 201 (in-transaction (lambda () (let (id (add-milestone! (call-repo c) title (or (given "description") "") due)) (when close? (close-milestone! (call-repo c) (row "SELECT * FROM milestone WHERE id = ?" id) #t)) id)))))))
(define-repo-change! "PATCH" "milestones/:" ["issue"] #f
  (lambda (c id)
    (sets! c)
    (let* ((given (body c milestone-fields)) (m (or (milestone-named c id) (missing))) (title (title-asked given)) (close (and (given "state") [(closing-asked (given "state"))])) (due (given "due_on")))
      (in-transaction
       (lambda ()
         (change-milestone! m (if (string=? title "") (text (hash-ref m 'name)) title) (or (given "description") (text (hash-ref m 'content))) (if (and due (not (= (car due) never-at))) (car due) (hash-ref m 'deadline_unix)))
         (when (and close (not (eq? (car close) (on? (hash-ref m 'is_closed))))) (close-milestone! (call-repo c) m (car close)))))
      (milestone-answer 200 (row-id m)))))
(define-repo-change! "DELETE" "milestones/:" ["issue"] #f
  (lambda (c id) (sets! c) (let (m (or (milestone-named c id) (missing))) (in-transaction (lambda () (delete-milestone! (call-repo c) m))) (nothing 204))))
