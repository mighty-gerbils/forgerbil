;;; reports.ss: what somebody reported to the administrators (models/moderation): before it is changed or deleted, a copy of it as it was
;;; is kept with the reports (Forgejo's shadow copy). Whatever changes such things calls `keep-copy!` first, in the transaction of the change.
(import :std/encoding/json "../template/value" "settings" "helpers" "db" "model")
(export #t)

(def (moderation?) (setting-on? "moderation.ENABLED" #f))
(def of-user 1) (def of-repo 2) (def of-issue 3) (def of-comment 4)

(def (keep-copy! kind id)
  (when (value "SELECT id FROM abuse_report WHERE content_type = ? AND content_id = ? AND shadow_copy_id IS NULL LIMIT 1" kind id)
    (let (r (row (string-append "SELECT * FROM " (vector-ref '#("" "user" "repository" "issue" "comment") kind) " WHERE id = ?") id))
      (when r
        (run! "INSERT INTO abuse_report_shadow_copy (raw_value, created_unix) VALUES (?, ?)" (go-json (as-kept kind r)) (current-seconds))
        (run! "UPDATE abuse_report SET shadow_copy_id = ? WHERE content_type = ? AND content_id = ? AND shadow_copy_id IS NULL" (last-id) kind id)))))
(def (as-kept kind r)
  (let ((of (lambda (k) (text (hash-ref r k)))) (n (lambda (k) (or (hash-ref r k) 0))))
    (cond
     ((eqv? kind of-user)
      (vector "Name" (of 'name) "FullName" (of 'full_name) "Email" (of 'email) "LoginName" (of 'login_name) "Location" (of 'location) "Website" (of 'website) "Pronouns" (of 'pronouns) "Description" (of 'description)
              "CreatedUnix" (n 'created_unix) "UpdatedUnix" (n 'updated_unix) "LastLoginUnix" (n 'last_login_unix) "Avatar" (of 'avatar) "AvatarEmail" (of 'avatar_email)))
     ((eqv? kind of-repo)
      (vector "OwnerID" (n 'owner_id) "OwnerName" (of 'owner_name) "Name" (of 'name) "Description" (of 'description) "Website" (of 'website)
              "Topics" (with-catch (lambda (_) (void)) (lambda () (let (l (string->json (of 'topics))) (if (list? l) l (void))))) "Avatar" (of 'avatar) "CreatedUnix" (n 'created_unix) "UpdatedUnix" (n 'updated_unix)))
     ((eqv? kind of-issue)
      (vector "RepoID" (n 'repo_id) "Index" (n 'index) "PosterID" (n 'poster_id) "Title" (of 'name) "Content" (of 'content) "ContentVersion" (n 'content_version) "CreatedUnix" (n 'created_unix) "UpdatedUnix" (n 'updated_unix)))
     (else (vector "PosterID" (n 'poster_id) "IssueID" (n 'issue_id) "Content" (of 'content) "ContentVersion" (n 'content_version) "CreatedUnix" (n 'created_unix) "UpdatedUnix" (n 'updated_unix))))))
(def (keep-copies! kind which . values*) (for-each (lambda (r) (keep-copy! kind (hash-ref r 'content_id))) (apply rows (string-append "SELECT DISTINCT content_id FROM abuse_report WHERE shadow_copy_id IS NULL AND content_type = ? AND content_id IN (" which ")") kind values*)))
;; an issue goes, with all that was said in it; a repository, with all its issues
(def (keep-issue! id) (keep-copy! of-issue id) (keep-copies! of-comment "SELECT id FROM comment WHERE issue_id = ?" id))
(def (keep-repo! id)
  (keep-copy! of-repo id) (keep-copies! of-issue "SELECT id FROM issue WHERE repo_id = ?" id)
  (keep-copies! of-comment "SELECT c.id FROM comment c JOIN issue i ON i.id = c.issue_id WHERE i.repo_id = ?" id))

;; those dealt with are forgotten after some time, with their copies
(def (forget-resolved! before)
  (in-transaction
   (lambda ()
     (for-each (lambda (r)
                 (run! "DELETE FROM abuse_report WHERE id = ?" (hash-ref r 'id))
                 (when (and (hash-ref r 'shadow_copy_id) (not (value "SELECT id FROM abuse_report WHERE shadow_copy_id = ? LIMIT 1" (hash-ref r 'shadow_copy_id)))) (run! "DELETE FROM abuse_report_shadow_copy WHERE id = ?" (hash-ref r 'shadow_copy_id))))
               (rows "SELECT id, shadow_copy_id FROM abuse_report WHERE status IN (2, 3) AND resolved_unix < ?" before)))))
