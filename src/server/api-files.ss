;;; api-files.ss: files of issues, pull requests and comments: issues/N/assets, issues/comments/ID/assets
;;; (routers/api/v1/repo/issue_attachment.go, issue_comment_attachment.go), and the same as the pages' scripts ask for them.
(import :std/net/http/server :std/string/misc
        (only-in "issue-forms" sign-in-first) "../template/value" "settings" "helpers" "db" "files" "events" "model" "multipart" "web" "issues" "issue-view" "issue-write" "releases" "api" "api-objects"
        (only-in "issue-forms" json-answer)
        (only-in "api-read" ok the-issue row-id) (only-in "api-releases" number-of) (only-in "api-write" nothing refuse writes? the-comment time-asked change-at unlocked! unblocked!) (only-in "repo" define-repo-page!))
(export #t)

(def (assets-json issue comment) (map file-brief (files-with issue comment)))
;; whoever may change the text may change its files
(def (may-attach! c i m)
  (unless (or (writes? c i) (eqv? (row-id (call-user c)) (hash-ref (or m i) 'poster_id))) (refuse (if m "user should have permission to edit comment" "user should have permission to write issue")))
  (unlocked! c i) (unblocked! c i))
(def (the-file c i m id)
  (or (row "SELECT * FROM attachment WHERE id = ? AND issue_id = ? AND coalesce(comment_id, 0) = ? AND coalesce(repo_id, 0) IN (0, ?)" (number-of id) (row-id i) (if m (row-id m) 0) (row-id (call-repo c))) (missing)))

(def (attach c i m)
  (may-attach! c i m)
  (unless (attachments-on?) (missing "Attachment is not enabled"))
  (let* ((rq (call-rq c)) (boundary (multipart-boundary (or (header rq "Content-Type") ""))) (name (asked c "name")) (sent #f) (kept #f) (done? #f) (time (asked c "updated_at")))
    (unless boundary (stop 400 "This has to be a form with the file as its part 'attachment'."))
    (unwind-protect
      (using (req (rq-raw rq) : Request)
        (set! kept (keep-file! (lambda (take)
                                 (with-catch (lambda (e) (if (broken-form? e) (stop 400 (string-append "This form can't be read: " (broken-form-why e))) (raise e)))
                                   (lambda ()
                                     (multipart-for-each req.body boundary
                                       (lambda (p)
                                         (cond ((and (string=? (part-name p) "attachment") (part-file-name p)) (when sent (stop 400 "One file at a time.")) (set! sent (base-name (part-file-name p))) take)
                                               ((and (string=? (part-name p) "updated_at") (string=? time "")) (lambda (b from to) (when (> (+ (string-length time) (- to from)) 64) (stop 400 "[updated_at]: this isn't a time")) (set! time (string-append time (with-catch (lambda (_) "?") (lambda () (utf8->string (subu8vector b from to)))))))) (else #f))) most: 20))))))
        (unless kept (stop 413 (string-append "A file may have " (setting "attachment.MAX_SIZE" "2048") " MB at most.")))
        (let ((at (and (not (string=? time "")) (let (at (or (time-from time) (stop 400 "[updated_at]: this has to be a time like 2026-01-02T03:04:05Z"))) (time-asked c (lambda _ at) i)))) (name (if (string=? name "") (or sent "") name)))
          (unless sent (stop 400 "There is no part 'attachment' with a file.")) (when (or (string=? name "") (not (no-nul? name))) (stop 422 "A file needs a name."))
          (unless (file-allowed? (types-for-issues) name (car kept)) (stop 422 "This file extension or type is not allowed to be uploaded."))
          (let (a (change-at at
                   (lambda ()
                     (let (a (add-file! (call-user c) (call-repo c) #f name kept "" (row-id i) (if m (row-id m) 0)))
                       ;; as if the text had been changed, which it wasn't
                       (if m (rewrite-comment! (call-user c) (call-repo c) i m (text (hash-ref m 'content)) (hash-ref m 'content_version)) (rewrite! (call-user c) (call-repo c) i (text (hash-ref i 'content)) (hash-ref i 'content_version)))
                       (if at (begin (run! "UPDATE attachment SET created_unix = ? WHERE id = ?" at (row-id a)) (row "SELECT * FROM attachment WHERE id = ?" (row-id a))) a))) (text (hash-ref (or m i) 'content))))
            (set! done? #t) (json 201 (file-brief a)))))
      (when (and kept (not done?)) (drop-kept! (car kept))))))
(def (rename c i m id)
  (let (given (body c '(("name" text) ("browser_download_url" text))))
    (may-attach! c i m)
    (let ((a (the-file c i m id)) (name (or (given "name") "")))
      (unless (string=? name "")
        (unless (file-allowed? (types-for-issues) name (and (string=? (text (hash-ref a 'external_url)) "") (hash-ref a 'uuid))) (stop 422 "This file extension or type is not allowed to be uploaded."))
        (run! "UPDATE attachment SET name = ? WHERE id = ?" (short-name name) (row-id a)))
      (json 201 (file-brief (the-file c i m id))))))
(def (detach c i m id) (may-attach! c i m) (let (a (the-file c i m id)) (in-transaction (lambda () (drop-files! [a]))) (nothing 204)))

(define-repo-api! "issues/:/assets" ["issue"] #f (lambda (c index) (ok (assets-json (row-id (the-issue c index)) 0))))
(define-repo-api! "issues/:/assets/:" ["issue"] #f (lambda (c index id) (ok (file-brief (the-file c (the-issue c index) #f id)))))
(define-repo-change! "POST" "issues/:/assets" ["issue"] #f (lambda (c index) (attach c (the-issue c index) #f)))
(define-repo-change! "PATCH" "issues/:/assets/:" ["issue"] #f (lambda (c index id) (rename c (the-issue c index) #f id)))
(define-repo-change! "DELETE" "issues/:/assets/:" ["issue"] #f (lambda (c index id) (detach c (the-issue c index) #f id)))
(define-repo-api! "issues/comments/:/assets" ["issue"] #f (lambda (c id) (let-values (((m i) (the-comment c id))) (ok (assets-json (row-id i) (row-id m))))))
(define-repo-api! "issues/comments/:/assets/:" ["issue"] #f (lambda (c id file) (let-values (((m i) (the-comment c id))) (ok (file-brief (the-file c i m file))))))
(define-repo-change! "POST" "issues/comments/:/assets" ["issue"] #f (lambda (c id) (let-values (((m i) (the-comment c id))) (attach c i m))))
(define-repo-change! "PATCH" "issues/comments/:/assets/:" ["issue"] #f (lambda (c id file) (let-values (((m i) (the-comment c id))) (rename c i m file))))
(define-repo-change! "DELETE" "issues/comments/:/assets/:" ["issue"] #f (lambda (c id file) (let-values (((m i) (the-comment c id))) (detach c i m file))))

;;; For the pages' scripts: what is there when a text is being changed

(def kinds '((".avif" . "image/avif") (".css" . "text/css; charset=utf-8") (".gif" . "image/gif") (".htm" . "text/html; charset=utf-8") (".html" . "text/html; charset=utf-8") (".jpeg" . "image/jpeg") (".jpg" . "image/jpeg") (".js" . "text/javascript; charset=utf-8")
             (".json" . "application/json") (".mjs" . "text/javascript; charset=utf-8") (".pdf" . "application/pdf") (".png" . "image/png") (".svg" . "image/svg+xml") (".wasm" . "application/wasm") (".webp" . "image/webp") (".xml" . "text/xml; charset=utf-8")))
(def (kind-by-name name) (let (dot (string-rindex name #\.)) (cond ((and dot (assoc (string-downcase (substring name dot (string-length name))) kinds)) => cdr) (else ""))))
(def (files-answer issue comment)
  (json-answer 200 (map (lambda (a) (list->vector (append (vector->list (file-brief a)) ["mime_type" (kind-by-name (text (hash-ref a 'name)))]))) (files-with issue comment))))
(define-one-issue-page! "attachments"
  (lambda (rq repo o mode directory refs i rest)
    (cond ((not (rq-user rq)) (sign-in-first rq)) ((null? rest) (files-answer (row-id i) 0)) ((null? (cdr rest)) (attachment-page rq (car rest))) (else (not-found rq)))))
(define-repo-page! "comments"
  (lambda (rq repo o mode directory refs home rest)
    (unless (rq-user rq) (raise (sign-in-first rq)))
    (let* ((n (and (= (length rest) 2) (string=? (cadr rest) "attachments") (<= (string-length (car rest)) 15) (string->number (car rest)))) (m (and n (exact-integer? n) (row "SELECT * FROM comment WHERE id = ?" n))) (i (and m (issue-by-id (hash-ref m 'issue_id)))) (u (rq-user rq)))
      (if (and i (eqv? (hash-ref i 'repo_id) (row-id repo)) (can? mode repo (if (pull? i) 3 2) 1) (memv (hash-ref m 'type) '(0 21 22)) (or (not (pending-comment? m)) (and u (eqv? (row-id u) (hash-ref m 'poster_id)))))
        (files-answer (row-id i) (row-id m)) (not-found rq)))))
