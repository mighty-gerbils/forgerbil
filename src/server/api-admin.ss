;;; api-admin.ss: the API's addresses for administrators (routers/api/v1/admin): accounts, their keys, tokens and addresses,
;;; organisations, tasks. A security boundary: each asks `admin!`, whatever the token says its scope is.
(import "../text/lists" (only-in "api-orgs" define-org! owner!) :std/string/misc "../template/value" "settings" (only-in "helpers" moment? moment-seconds) "db" "model" "web" "api" "api-objects" "accounts" "people-changes" "tasks" (only-in "sources" source-by-id outside-user!) "adopt" (only-in "repositories" try-making)
        (only-in "api-read" ok id-of row-id listed!) (only-in "issues" like) (only-in "orgs" refusal? refusal-words new-org! organization?) (only-in "api-keys" key-added)
        (only-in "api-orgs" org-json org-fields checked-org! short! change visibility-name) (only-in "api-repos" repo-fields make-asked!) (only-in "api-people" token-routes!))
(export #t)

(def (admin! c) (signed! c) (unless (site-admin? c) (stop 403 "user should be the site admin")))
(def (define-admin-api! method pattern handler) (define-api! method (string-append "admin/" pattern) ["admin"] (lambda (c . rest) (admin! c) (apply handler c rest))))
(def (account name) (or (user-by-name name) (missing-as "GetUserByName" (string-append "user does not exist [uid: 0, name: " name "]"))))
(def (define-account! method pattern handler) (define-admin-api! method (string-append "users/:" pattern) (lambda (c name . rest) (apply handler c (account name) rest))))
(def (or-stop status thunk) (with-catch (lambda (e) (if (refusal? e) (stop status (plain-words (refusal-words e))) (raise e))) thunk))
(def (plain-words s) (let loop ((l (string->list (if (string? s) s (object->string s)))) (out []) (in? #f)) (cond ((null? l) (list->string (reverse out))) ((char=? (car l) #\<) (loop (cdr l) out #t)) ((and in? (char=? (car l) #\>)) (loop (cdr l) out #f)) (else (loop (cdr l) (if in? out (cons (car l) out)) in?)))))
(def (password! s) (let (f (password-fault s)) (when f (stop 400 (plain-words f))))) ; may ask another server: never in a transaction

;;; Accounts

(def user-orders '(("asc" . "user.name") ("desc" . "user.name DESC")))
(def (order-asked c)
  (let* ((by (asked c "sort")) (down? (string=? (asked c "order") "desc")) (column (assoc by '(("created" . "user.created_unix") ("updated" . "user.updated_unix") ("id" . "user.id") ("alpha" . "user.name")))))
    (cond (column (string-append (cdr column) (if down? " DESC" "") ", user.id")) ((assoc by '(("newest" . "user.id DESC") ("oldest" . "user.id") ("reversealphabetically" . "user.name DESC"))) => cdr) (else "user.name"))))
(define-admin-api! "GET" "users"
  (lambda (c)
    (let* ((login (string-trim (asked c "login_name"))) (source (asked c "source_id")) (codes (asked c "is_2fa_enabled"))
           (parts (append (if (string=? login "") [] [["user.login_name = ?" login]]) (if (only-digits? source) [["user.login_source = ?" (string->number source)]] [])
                          (if (string=? codes "") [] [[(string-append "user.id " (if (said-yes? codes) "" "NOT ") "IN (SELECT uid FROM two_factor UNION SELECT user_id FROM webauthn_credential)")]])))
           (condition (joined (cons "user.type = 0" (map car parts)) " AND ")))
      (let-values (((l total) (found-page c "user" condition (append-all (map cdr parts)) (order-asked c)))) (paged! c total #t) (ok (map (cut user-for c <>) l))))))
(def (only-digits? s) (and (< 0 (string-length s) 16) (andmap char-numeric? (string->list s))))
(def seen-numbers '(("public" . 0) ("limited" . 1) ("private" . 2)))
(def (seen-asked given) (let (s (or (given "visibility") "")) (cond ((string=? s "") #f) ((assoc s seen-numbers) => cdr) (else (stop 422 "[Visibility]: In")))))
(define-admin-api! "POST" "users"
  (lambda (c)
    (let* ((given (body c '(("username" text #t) ("email" text #t) ("full_name" text) ("password" text) ("must_change_password" yes) ("send_notify" yes) ("restricted" yes) ("visibility" text) ("created_at" time) ("source_id" number) ("login_name" text))))
           (sent (lambda (name) (or (given name) ""))) (seen (seen-asked given)) (created (given "created_at")))
      (short! given '("username" 40) '("full_name" 100) '("email" 254) '("password" 255))
      (def source (and (not (memv (given "source_id" 0) '(0 #f))) (or (source-by-id (given "source_id")) (stop 422 (string-append "login source does not exist [id: " (number->string (given "source_id")) "]")))))
      (when source
        (let (u (or-stop 422 (lambda () (in-transaction (lambda () (let (u (outside-user! source (sent "login_name") (sent "username") (sent "full_name") (sent "email") restricted?: (given "restricted" 'usual))) (when seen (run! "UPDATE user SET visibility = ? WHERE id = ?" seen (row-id u))) (when created (run! "UPDATE user SET created_unix = ? WHERE id = ?" (car created) (row-id u))) u))))))
          (when (given "send_notify") (mail-account-made! u))
          (raise (json 201 (user-for c (user-by-id (row-id u)))))))
      (password! (sent "password"))
      (let (u (make-account! (sent "username") (sent "email") (sent "password") must-change?: (given "must_change_password" #t) visibility: seen full-name: (sent "full_name") restricted?: (given "restricted" 'usual) created: (and created (car created))))
        (when (pair? u) (stop 422 (plain-words (car u))))
        (when (given "send_notify") (mail-account-made! u))
        (run! "UPDATE user SET login_type = 1, login_name = ? WHERE id = ?" (sent "login_name") (row-id u)) ; Forgejo's "plain": with a password of its own
        (json 201 (user-for c (user-by-id (row-id u))))))))
(define-account! "PATCH" ""
  (lambda (c u)
    (when (organization? u) (stop 422 (string-append (hash-ref u 'name) " is an organization not a user")))
    (let* ((texts '("full_name" "website" "location" "pronouns" "description")) (flags '(("active" . "is_active") ("admin" . "is_admin") ("allow_git_hook" . "allow_git_hook") ("allow_import_local" . "allow_import_local") ("prohibit_login" . "prohibit_login") ("allow_create_organization" . "allow_create_organization") ("restricted" . "is_restricted") ("hide_email" . "keep_email_private") ("must_change_password" . "must_change_password")))
           (given (body c (append (map (cut list <> 'text) texts) (map (lambda (p) (list (car p) 'yes)) flags) '(("source_id" number) ("login_name" text) ("email" text) ("password" text) ("max_repo_creation" number) ("visibility" text)))))
           (password (or (given "password") "")) (seen (seen-asked given)) (site (given "website")) (most (given "max_repo_creation")))
      (short! given '("full_name" 100) '("website" 255) '("location" 50) '("pronouns" 50) '("description" 255) '("email" 254) '("password" 255))
      (when (and site (not (string=? site "")) (not (site? site))) (stop 422 "[Website]: Url"))
      (when (or (given "source_id") (given "login_name"))
        (unless (and (given "source_id") (given "login_name")) (stop 422 "source_id and login_name must be specified together"))
        (unless (or (eqv? (given "source_id") 0) (source-by-id (given "source_id"))) (stop 422 (string-append "login source does not exist [id: " (number->string (given "source_id")) "]"))) (short! given '("login_name" 255)))
      (when (and (eqv? (row-id u) (row-id (call-user c))) (or (given "prohibit_login") (not (given "active" #t)))) (stop 422 "you cannot shut yourself out"))
      (when (and most (not (<= -1 most 2147483647))) (stop 422 "[max_repo_creation]: Range"))
      (unless (string=? password "") (password! password))
      (or-stop 400
        (lambda ()
          (in-transaction
           (lambda ()
             (when (given "source_id") (let (s (source-by-id (given "source_id"))) (run! "UPDATE user SET login_type = ?, login_source = ?, login_name = ? WHERE id = ?" (if s (hash-ref s 'type) 1) (given "source_id") (given "login_name") (row-id u))))
             (unless (or (string=? password "") (memv (hash-ref (user-by-id (row-id u)) 'login_type) '(2 3 5))) (set-password! u password))
             (when (given "email") (set-main-email! u (given "email")))
             (let (columns (append (append-all (map (lambda (n) (if (given n) [n (given n)] [])) texts))
                                   (append-all (map (lambda (p) (let (v (given (car p) 'not)) (if (eq? v 'not) [] [(cdr p) (if v 1 0)]))) flags))
                                    (if most ["max_repo_creation" most] []) (if seen ["visibility" seen] [])))
               (when (pair? columns) (apply set-account! u columns)))
             (when (eq? #f (given "active" 'not)) (closed! u "admin"))))))   ; so the directory doesn't open it again
      (unless (string=? password "") (end-other-sessions! (row-id u) #f))
      (ok (user-for c (user-by-id (row-id u)))))))
(define-account! "DELETE" ""
  (lambda (c u)
    (when (eqv? (row-id u) (row-id (call-user c))) (stop 422 "you cannot delete yourself"))
    (or-stop 422 (lambda () (delete-account! (call-user c) u (asked? c "purge" #f)))) (nothing* 204)))
(def (nothing* status) (make-answer status (cdr api-headers) (u8vector)))
(define-account! "POST" "/rename"
  (lambda (c u)
    (let* ((given (body c '(("new_username" text #t)))) (name (given "new_username")))
      (unless (and (good-name? name) (<= (string-length name) 40)) (stop 422 "[NewName]: Username"))
      (or-stop 422 (lambda () (rename-account! u name #t))) (nothing* 204))))
(define-org! "POST" "/rename"
  (lambda (c org)
    (owner! c org)
    (let* ((given (body c '(("new_name" text #t)))) (name (given "new_name")))
      (unless (good-name? name) (stop 422 "[NewName]: Username"))
      (or-stop 422 (lambda () (rename-account! org name #f))) (nothing* 204))))
(define-account! "POST" "/keys" (lambda (c u) (key-added c u)))
(define-account! "DELETE" "/keys/:"
  (lambda (c u id) (let (k (or (own-key u (whole-number id)) (missing))) (delete-key! k) (nothing* 204))))
(define-account! "GET" "/orgs"
  (lambda (c u) (let-values (((l total) (found-page c "user" "user.type = 1 AND user.id IN (SELECT org_id FROM org_user WHERE uid = ?)" [(row-id u)] "user.lower_name"))) (listed! c (map (cut org-json c <>) l) total))))
(define-account! "POST" "/orgs"
  (lambda (c u)
    (let* ((given (body c (cons '("username" text #t) org-fields))) (_ (short! given '("username" 40))) (seen (or (if (equal? (given "visibility") "") 0 (checked-org! given)) 0)) (sent (lambda (name) (or (given name) ""))))
      (json 201 (org-json c (change (lambda () (new-org! u (sent "username") (sent "full_name") (sent "email") (sent "description") (sent "website") (sent "location") seen (given "repo_admin_change_team_access")))))))))
(define-account! "POST" "/repos" (lambda (c u) (make-asked! c u (body c repo-fields))))
(define-admin-api! "GET" "orgs" (lambda (c) (let-values (((l total) (found-page c "user" "user.type = 1" [] "user.name"))) (listed! c (map (cut org-json c <>) l) total))))

;;; Addresses

(def (email-json e (u #f)) (vector "email" (hash-ref e 'email) "verified" (and (on? (hash-ref e 'is_activated)) #t) "primary" (and (on? (hash-ref e 'is_primary)) #t) "user_id" (if u (row-id u) 0) "username" (if u (hash-ref u 'name) "")))
(def (emails-found c s)
  (let* ((p (like (string-downcase s))) (condition "email_address.uid IN (SELECT id FROM user WHERE type = 0) AND (email_address.lower_email LIKE ? ESCAPE '\\' OR email_address.uid IN (SELECT id FROM user WHERE lower_name LIKE ? ESCAPE '\\' OR lower(full_name) LIKE ? ESCAPE '\\'))"))
    (let-values (((l total) (found-page c "email_address" condition [p p p] "email_address.lower_email, email_address.id")))
      (paged! c total #t) (ok (map (lambda (e) (email-json e (user-by-id (hash-ref e 'uid)))) l)))))
(define-admin-api! "GET" "emails" (lambda (c) (emails-found c "")))
(define-admin-api! "GET" "emails/search" (lambda (c) (emails-found c (string-trim (asked c "q")))))
(define-account! "GET" "/emails" (lambda (c u) (ok (map email-json (emails-of u)))))
(define-account! "DELETE" "/emails"
  (lambda (c u)
    (let* ((given (body c '(("emails" texts)))) (l (or (given "emails") [])))
      (in-transaction
       (lambda ()
         (for-each
          (lambda (s)
            (let (e (row "SELECT * FROM email_address WHERE uid = ? AND lower_email = ?" (row-id u) (string-downcase s)))
              (cond ((not e) (void)) ((on? (hash-ref e 'is_primary)) (stop 422 (string-append "Primary email address cannot be deleted: " s))) (else (delete-email! e)))))
          l)))
      (nothing* 204))))

(token-routes! "admin/users/:/tokens" ["admin"] (lambda (c name) (admin! c) (account name)) #f)

;;; Tasks

(define-admin-api! "GET" "cron"
  (lambda (c)
    (let (l (tasks-shown)) (header! c "X-Total-Count" (number->string (length l)))
      (ok (map (lambda (t) (vector "name" (field t 'Name []) "schedule" (field t 'Spec []) "next" (moment-of (field t 'Next [])) "prev" (moment-of (field t 'Prev [])) "exec_times" (field t 'ExecTimes []))) (part-of l c))))))
(def (moment-of m) (cond ((integer? m) (if (zero? m) never (time-of m))) ((moment? m) (let (n (moment-seconds m)) (if (<= n 0) never (time-of n)))) (else never)))
(define-admin-api! "POST" "cron/:" (lambda (c name) (unless (member name (task-names)) (missing)) (run-task! name) (nothing* 204)))

;;; Folders without a repository

(define-admin-api! "GET" "unadopted"
  (lambda (c) (let (all (left-folders (asked c "query"))) (paged! c (length all) #f) (ok (part-of all c)))))
(def (with-left-folder c owner name work)
  (let (u (user-by-name owner)) (unless (and u (left-folder? u name)) (missing)) (work u)) (nothing* 204))
(define-admin-api! "POST" "unadopted/:/:"
  (lambda (c owner name) (with-left-folder c owner name (lambda (u) (let (why (try-making (lambda () (adopt! (call-user c) u name) #f) (lambda (kind what) (symbol->string kind)))) (when why (stop 422 (string-append "it can't become a repository: " why))))))))
(define-admin-api! "DELETE" "unadopted/:/:" (lambda (c owner name) (with-left-folder c owner name (lambda (u) (unless (delete-left-folder! u name) (missing))))))
