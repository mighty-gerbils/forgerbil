;;; action-values.ss: variables and secrets of workflows (models/actions/variable.go, models/secret, services/actions/secret.go): of everybody's
;;; (variables only), an owner's or a repository's; the nearest counts. A SECURITY BOUNDARY: secrets are sealed with SECRET_KEY, and leave the
;;; server only for a runner that has a job of the repository (action-tasks.ss). No page and no address of the API ever shows one.
(import :std/string/misc "../text/patterns" "../template/value" "db" "helpers" "web" "model" "issue-write" "factors" "sealed")
(export #t)

;; whose: (owner-id . repo-id), one of them 0, or both for what counts everywhere
(def (whose-values table whose) (rows (string-append "SELECT * FROM " table " WHERE repo_id = ? AND owner_id = ? ORDER BY name, id") (cdr whose) (if (zero? (cdr whose)) (car whose) 0)))
(def (value-by-name table whose name) (row (string-append "SELECT * FROM " table " WHERE repo_id = ? AND owner_id = ? AND name = ?") (cdr whose) (if (zero? (cdr whose)) (car whose) 0) (string-upcase name)))
(def (value-by-id table whose id) (row (string-append "SELECT * FROM " table " WHERE repo_id = ? AND owner_id = ? AND id = ?") (cdr whose) (if (zero? (cdr whose)) (car whose) 0) id))
(def (secret-name? s) (and (<= (string-length s) 255) (rx-find "^(?i:[A-Z_][A-Z0-9_]*)$" s) (not (rx-find "^(?i:FORGEJO_|GITEA_|GITHUB_)" s)) #t))
(def (variable-name? s) (and (secret-name? s) (not (string=? (string-upcase s) "CI"))))
(def (one-line-ends s) (string-subst s "\r\n" "\n"))

;;; Variables

(def (add-variable! whose name data)        ; => its row, or #f when there is one of that name
  (in-transaction (lambda () (and (not (value-by-name "action_variable" whose name))
                                  (row "SELECT * FROM action_variable WHERE id = ?" (insert! "action_variable" 'owner_id (if (zero? (cdr whose)) (car whose) 0) 'repo_id (cdr whose) 'name (string-upcase name) 'data (one-line-ends data) 'created_unix (now) 'updated_unix (now)))))))
(def (change-variable! whose v name data)   ; => #f when another has that name
  (in-transaction (lambda () (let (other (value-by-name "action_variable" whose name)) (and (or (not other) (eqv? (id-of other) (id-of v)))
                                                                                            (begin (run! "UPDATE action_variable SET name = ?, data = ?, updated_unix = ? WHERE id = ?" (string-upcase name) (one-line-ends data) (now) (id-of v)) #t))))))
(def (drop-variable! v) (run! "DELETE FROM action_variable WHERE id = ?" (id-of v)))
(def (variables-for repo)                   ; => a table
  (let (t (make-hash-table-string))
    (for-each (lambda (whose) (for-each (lambda (v) (hash-put! t (hash-ref v 'name) (text (hash-ref v 'data)))) (whose-values "action_variable" whose))) (list '(0 . 0) (cons (hash-ref repo 'owner_id) 0) (cons 0 (id-of repo))))
    t))

;;; Secrets

(def (set-secret! whose name data)          ; new, or in place of the one there. => was it new?
  (in-transaction
   (lambda ()
     (let* ((old (value-by-name "secret" whose name)) (id (if old (id-of old) (insert! "secret" 'owner_id (if (zero? (cdr whose)) (car whose) 0) 'repo_id (cdr whose) 'name (string-upcase name) 'data (u8vector) 'created_unix (now)))))
       (run! "UPDATE secret SET data = ? WHERE id = ?" (seal (secret-key) "action_secret" "data" id (one-line-ends data)) id)
       (not old)))))
(def (rename-secret! whose s name)          ; => #f when another has that name
  (in-transaction (lambda () (let (other (value-by-name "secret" whose name)) (and (or (not other) (eqv? (id-of other) (id-of s))) (begin (run! "UPDATE secret SET name = ? WHERE id = ?" (string-upcase name) (id-of s)) #t))))))
(def (drop-secret! s) (run! "DELETE FROM secret WHERE id = ?" (id-of s)))
(def (open-secret s) (unseal (secret-key) "action_secret" "data" (id-of s) (hash-ref s 'data)))
(def (secrets-for repo)                     ; => a table; an error when one was sealed with another SECRET_KEY: a job must not go on as if it weren't there
  (let (t (make-hash-table-string))
    (for-each (lambda (whose) (for-each (lambda (s) (hash-put! t (hash-ref s 'name) (or (open-secret s) (error "a secret can't be read; was SECRET_KEY changed?" (hash-ref s 'name))))) (whose-values "secret" whose))) (list (cons (hash-ref repo 'owner_id) 0) (cons 0 (id-of repo))))
    t))
