;;; commands.ss: what can be done from the shell, as `forgejo` has it (cmd/): accounts, tokens, runners, secrets. Whoever can start this
;;; program with app.ini may do all of it, nobody is asked for a password. A server that runs meanwhile sees what was changed in the database.
(import :std/string/misc :std/encoding/hex (only-in :std/crypto/random random-bytes) "../text/lists" "../template/value" "settings" "helpers" "db" "model" "password" "fresh"
        (only-in "orgs" refusal? refusal-words) (only-in "accounts" check-new-password! set-password! new-token! token-named? normal-scopes)
        (only-in "people-changes" make-account! delete-account! drop-factors!) (only-in "action-settings" registration make-actions-place) (only-in "api" salt-hex) (only-in "issue-write" id-of insert!))
(export command! command-words)

(def command-words "forgerbil: Forgejo 17.0.4 in Gerbil

  forgerbil [--config app.ini]                 the server (also: web)
  forgerbil check                              what app.ini asks for and isn't there
  forgerbil migrate                            makes the tables of a new database, or those of an older Forgejo into 17.0.4's
  forgerbil admin user create --username NAME --email ADDRESS (--password … | --random-password) [--admin] [--restricted] [--fullname …]
                              [--must-change-password=false] [--access-token [--access-token-name …] [--access-token-scopes …]]
  forgerbil admin user list [--admin]
  forgerbil admin user change-password --username NAME --password … [--must-change-password=false]
  forgerbil admin user must-change-password (NAME … | --all [--exclude NAME]) [--unset]
  forgerbil admin user delete (--username NAME | --email ADDRESS | --id N) [--purge]
  forgerbil admin user generate-access-token --username NAME [--token-name …] [--scopes …] [--raw]
  forgerbil admin user reset-mfa --username NAME
  forgerbil actions generate-runner-token [--scope OWNER[/REPOSITORY]]
  forgerbil forgejo-cli actions (generate-runner-token | generate-secret | register --secret … [--scope …] [--name …] [--labels …])
  forgerbil generate secret (SECRET_KEY | INTERNAL_TOKEN | JWT_SECRET)
")

(def (fail! . words) (error (string-concatenate words)))
(def (say . words) (for-each display words) (newline) (force-output))

;; --name value, --name=value, -n value; known: ((name kind . other names) …), kind: text, flag, number or many. => a table, and the words besides
(def (options args known)
  (let (table (make-hash-table-string))
    (def (kind-of word) (or (find (lambda (k) (member word (cons (car k) (cddr k)))) known) (fail! "flag provided but not defined: -" word)))
    (let loop ((l args) (rest []))
      (cond ((null? l) (values table (reverse rest)))
            ((string=? (car l) "--") (values table (append (reverse rest) (cdr l))))
            ((and (string-prefix? "-" (car l)) (> (string-length (car l)) 1))
             (let* ((s (let (s (car l)) (substring s (if (string-prefix? "--" s) 2 1) (string-length s)))) (at (string-index s #\=)) (k (kind-of (if at (substring s 0 at) s))) (given (and at (substring s (+ at 1) (string-length s))))
                    (keep (lambda (v) (hash-put! table (car k) (if (eq? (cadr k) 'many) (append (hash-ref table (car k) []) (string-split v #\,)) v)))))
               (cond ((eq? (cadr k) 'flag) (hash-put! table (car k) (cond ((not given) #t) ((member given '("true" "1" "t" "T" "TRUE" "True")) #t) ((member given '("false" "0" "f" "F" "FALSE" "False")) #f) (else (fail! "invalid boolean value \"" given "\" for -" (car k))))) (loop (cdr l) rest))
                     (given (keep given) (loop (cdr l) rest))
                     ((null? (cdr l)) (fail! "flag needs an argument: -" (car k)))
                     (else (keep (cadr l)) (loop (cddr l) rest)))))
            (else (loop (cdr l) (cons (car l) rest)))))))
(def (nothing-more rest) (when (pair? rest) (fail! "unexpected argument: " (car rest))))
(def (required t . names) (for-each (lambda (n) (unless (hash-key? t n) (fail! n " is not set")) (when (string=? (string-trim (hash-ref t n)) "") (fail! n " is required"))) names))
(def (person name) (or (user-by-name (string-trim name)) (fail! "user does not exist [uid: 0, name: " name "]")))
(def (plain-words s) (let loop ((l (string->list (go-text s))) (in? #f) (out [])) (cond ((null? l) (list->string (reverse out))) ((char=? (car l) #\<) (loop (cdr l) #t (cons #\space out))) ((char=? (car l) #\>) (loop (cdr l) #f out)) (in? (loop (cdr l) #t out)) (else (loop (cdr l) #f (cons (car l) out))))))
(def (refused thunk) (with-catch (lambda (e) (if (refusal? e) (fail! (plain-words (refusal-words e))) (raise e))) thunk))

(def (scopes-of text) (let (l (normal-scopes (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split text #\,))))) (unless l (fail! "invalid access token scope provided: " text)) (when (member l '(() ("public-only"))) (fail! "access token does not have any permission")) l))

;;; admin user

(def typable "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.,:;!?+=*/()")
(def (random-password n)
  (let loop ((times 0))
    (let (s (list->string (let more ((out [])) (if (>= (length out) n) (list-head out n) (more (append (map (lambda (b) (string-ref typable (modulo b (string-length typable)))) (filter (lambda (b) (< b (* 3 (string-length typable)))) (u8vector->list (random-bytes 64)))) out))))))
      (let (why (with-catch (lambda (e) (if (refusal? e) e (raise e))) (lambda () (check-new-password! s) #f))) (cond ((not why) s) ((> times 200) (fail! "no random password of " (number->string n) " letters is good enough for app.ini")) (else (loop (+ times 1))))))))
(def (list-head l n) (if (zero? n) [] (cons (car l) (list-head (cdr l) (- n 1)))))
(def (create-user args)
  (let-values (((t rest) (options args '(("username" text) ("name" text) ("password" text) ("email" text) ("admin" flag) ("random-password" flag) ("must-change-password" flag) ("random-password-length" number) ("access-token" flag) ("access-token-name" text) ("access-token-scopes" text) ("restricted" flag) ("fullname" text)))))
    (nothing-more rest) (required t "email")
    (when (and (hash-key? t "name") (hash-key? t "username")) (fail! "cannot set both --name and --username flags"))
    (unless (or (hash-key? t "name") (hash-key? t "username")) (fail! "one of --name or --username flags must be set"))
    (when (and (hash-key? t "password") (hash-key? t "random-password")) (fail! "cannot set both -random-password and -password flags"))
    (unless (or (hash-key? t "password") (hash-ref t "random-password" #f)) (fail! "must set either password or random-password flag"))
    (when (and (not (hash-ref t "access-token" #f)) (or (hash-key? t "access-token-name") (hash-key? t "access-token-scopes"))) (fail! "access-token-name and access-token-scopes flags are only valid when access-token flag is set"))
    (let* ((name (or (hash-get t "username") (hash-ref t "name"))) (token-name (string-trim (hash-ref t "access-token-name" "gitea-admin"))) (scopes (and (hash-ref t "access-token" #f) (scopes-of (hash-ref t "access-token-scopes" "all")))) (first? (not (value "SELECT id FROM user LIMIT 1")))
           (password (or (hash-get t "password") (let (s (random-password (or (string->number (hash-ref t "random-password-length" "12")) 12))) (say "generated random password is '" s "'") s))))
      (when (and scopes (string=? token-name "")) (fail! "access-token-name cannot be empty")) (when (string=? password "") (fail! "password is required"))
      (let (u (make-account! name (hash-ref t "email") password must-change?: (hash-ref t "must-change-password" (not first?)) full-name: (hash-ref t "fullname" "") restricted?: (if (hash-key? t "restricted") (hash-ref t "restricted") 'usual)))
        (when (pair? u) (fail! "CreateUser: " (plain-words (car u))))
        (run! "UPDATE user SET is_admin = ? WHERE id = ?" (if (hash-ref t "admin" #f) 1 0) (id-of u))
        (say "New user '" name "' has been successfully created!")
        (when scopes (say "Access token was successfully created... " (in-transaction (lambda () (new-token! u token-name scopes #f)))))))))
(def (columns lines)                        ; as Go's tabwriter does it: each as wide as its widest and one more, five at least; not the last
  (let (widths (let loop ((l (car lines)) (i 0)) (if (null? l) [] (cons (max 5 (+ 1 (greatest-of (map (lambda (r) (string-length (list-ref r i))) lines)))) (loop (cdr l) (+ i 1))))))
    (for-each (lambda (r) (say (string-concatenate (let loop ((l r) (w widths)) (if (null? (cdr l)) [(car l)] (cons (string-append (car l) (make-string (- (car w) (string-length (car l))) #\space)) (loop (cdr l) (cdr w)))))))) lines)))
(def (list-users args)
  (let-values (((t rest) (options args '(("admin" flag)))) ((yes) (lambda (v) (if (on? v) "true" "false"))))
    (nothing-more rest)
    (let ((l (rows "SELECT * FROM user WHERE type IN (0, 5) ORDER BY id")) (some (lambda (u) [(number->string (id-of u)) (hash-ref u 'name) (hash-ref u 'email) (yes (hash-ref u 'is_active))])))
      (if (hash-key? t "admin") (columns (cons '("ID" "Username" "Email" "IsActive") (map some (filter (lambda (u) (on? (hash-ref u 'is_admin))) l))))
        (let (two (map (lambda (r) (hash-ref r 'id)) (rows "SELECT uid AS id FROM two_factor UNION SELECT user_id AS id FROM webauthn_credential")))
          (columns (cons '("ID" "Username" "Email" "IsActive" "IsAdmin" "2FA") (map (lambda (u) (append (some u) [(yes (hash-ref u 'is_admin)) (if (memv (id-of u) two) "true" "false")])) l))))))))
(def (change-password args)
  (let-values (((t rest) (options args '(("username" text "u") ("password" text "p") ("must-change-password" flag)))))
    (nothing-more rest) (required t "username" "password")
    (let (u (person (hash-ref t "username")))
      (refused (lambda () (check-new-password! (hash-ref t "password"))))
      (in-transaction (lambda () (set-password! u (hash-ref t "password")) (run! "UPDATE user SET must_change_password = ? WHERE id = ?" (if (hash-ref t "must-change-password" #t) 1 0) (id-of u))))
      (say (hash-ref u 'name) "'s password has been successfully updated!"))))
(def (must-change args)
  (let-values (((t rest) (options args '(("all" flag "A") ("exclude" many "e") ("unset" flag)))) ((low) (lambda (l) (filter (lambda (s) (not (string=? s ""))) (map (lambda (s) (string-downcase (string-trim s))) l)))))
    (when (and (null? rest) (not (hash-key? t "all"))) (fail! "either usernames or --all must be provided"))
    (let* ((wanted (if (hash-ref t "unset" #f) 0 1)) (all? (hash-ref t "all" #f)) (some (low rest)) (not-these (low (hash-ref t "exclude" []))) (_ (when (and (not all?) (null? some)) (fail! "no users to include provided")))
           (l (filter (lambda (u) (and (not (eq? (on? (hash-ref u 'must_change_password)) (= wanted 1))) (or all? (member (hash-ref u 'lower_name) some)) (not (member (hash-ref u 'lower_name) not-these)))) (rows "SELECT id, lower_name, must_change_password FROM user"))))
      (in-transaction (lambda () (for-each (lambda (u) (run! "UPDATE user SET must_change_password = ? WHERE id = ?" wanted (id-of u))) l)))
      (say "Updated " (length l) " users setting MustChangePassword to " (if (= wanted 1) "true" "false")))))
(def (delete-user args)
  (let-values (((t rest) (options args '(("id" number) ("username" text "u") ("email" text "e") ("purge" flag)))))
    (nothing-more rest) (unless (or (hash-key? t "id") (hash-key? t "username") (hash-key? t "email")) (fail! "You must provide the id, username or email of a user to delete"))
    (let* ((id (and (hash-key? t "id") (or (string->number (hash-ref t "id")) (fail! "invalid value \"" (hash-ref t "id") "\" for flag -id")))) (name (hash-get t "username"))
           (u (cond ((hash-get t "email") => (lambda (s) (or (let (id (value "SELECT uid FROM email_address WHERE lower_email = ? AND is_activated = 1" (string-downcase s))) (and id (user-by-id id))) (fail! "user does not exist [uid: 0, name: " s "]")))) (name (person name)) (else (or (user-by-id id) (fail! "user does not exist [uid: " (number->string id) ", name: ]"))))))
      (when (and name (not (string=? (hash-ref u 'lower_name) (string-downcase (string-trim name))))) (fail! "The user " (hash-ref u 'name) " who has email " (hash-ref t "email" "") " does not match the provided username " name))
      (when (and id (not (eqv? id (id-of u)))) (fail! "The user " (hash-ref u 'name) " does not match the provided id " (number->string id)))
      (refused (lambda () (delete-account! u u (hash-ref t "purge" #f)))))))
(def (user-token args)
  (let-values (((t rest) (options args '(("username" text "u") ("token-name" text "t") ("raw" flag) ("scopes" text)))))
    (nothing-more rest) (unless (hash-key? t "username") (fail! "you must provide a username to generate a token for"))
    (let* ((u (person (hash-ref t "username"))) (name (hash-ref t "token-name" "gitea-admin")) (_ (when (token-named? u name) (fail! "access token name has been used already"))) (scopes (scopes-of (hash-ref t "scopes" "all"))) (token (in-transaction (lambda () (new-token! u name scopes #f)))))
      (say (if (hash-ref t "raw" #f) "" "Access token was successfully created: ") token))))
(def (reset-factors args)
  (let-values (((t rest) (options args '(("username" text "u")))))
    (nothing-more rest) (required t "username")
    (let (u (person (hash-ref t "username"))) (in-transaction (lambda () (drop-factors! u))) (say (hash-ref u 'name) "'s two-factor authentication settings have been removed!"))))

;;; Runners

(def (scope-of s)                           ; => (owner . repository)
  (if (string=? s "") (cons 0 0)
    (let* ((at (string-index s #\/)) (u (person (if at (substring s 0 at) s))))
      (if (not at) (cons (id-of u) 0) (let (name (substring s (+ at 1) (string-length s))) (cons 0 (id-of (or (repo-by-name u name) (fail! "repository does not exist [id: 0, uid: 0, owner_name: " (hash-ref u 'name) ", name: " name "]")))))))))
(def (runner-token args) (let-values (((t rest) (options args '(("scope" text "s"))))) (nothing-more rest) (say (registration (make-actions-place (scope-of (hash-ref t "scope" "")) 'site "" void)))))
(def (runner-secret t)
  (let (s (cond ((hash-get t "secret") => values) ((hash-ref t "secret-stdin" #f) (let (s (read-line (current-input-port) #f)) (if (string? s) s ""))) ((hash-get t "secret-file") => read-text) (else (fail! "at least one of the --secret, --secret-stdin, --secret-file options is required"))))
    (unless (= (string-length s) 40) (fail! "the secret must be exactly 40 characters long, not " (number->string (string-length s)) ": generate-secret can provide a secret matching the requirements"))
    (unless (andmap (lambda (c) (or (char<=? #\0 c #\9) (char<=? #\a (char-downcase c) #\f))) (string->list s)) (fail! "the secret must be an hexadecimal string"))
    s))
(def (register-runner args)                 ; the same again changes nothing: its first 16 letters say which runner it is
  (let-values (((t rest) (options args '(("secret" text) ("secret-stdin" flag) ("secret-file" text) ("scope" text "s") ("labels" text) ("keep-labels" flag) ("name" text) ("version" text) ("ephemeral" flag)))))
    (nothing-more rest) (when (and (hash-ref t "keep-labels" #f) (not (string=? (hash-ref t "labels" "") ""))) (fail! "--labels and --keep-labels should not be used together"))
    (let* ((secret (runner-secret t)) (scope (scope-of (hash-ref t "scope" ""))) (h (hex-encode (string->utf8 (substring secret 0 16)))) (uuid (string-join (map (lambda (p) (substring h (car p) (cdr p))) '((0 . 8) (8 . 12) (12 . 16) (16 . 20) (20 . 32))) "-"))
           (labels (let (s (hash-ref t "labels" "")) (if (string=? s "") [""] (string-split s #\,)))) (at (current-seconds)))
      (in-transaction
       (lambda ()
         (let* ((r (row "SELECT * FROM action_runner WHERE uuid = ? AND (deleted IS NULL OR deleted = 0)" uuid)) (id (if r (id-of r) (insert! "action_runner" 'uuid uuid 'name "" 'version "" 'owner_id 0 'repo_id 0 'description "" 'base 0 'repo_range "" 'token_hash "" 'token_salt "" 'last_online 0 'last_active 0 'agent_labels "[]" 'ephemeral 0 'created at 'updated at 'deleted #f)))
                (salt (hex-encode (random-bytes 16))) (known? (and r (password-matches? secret "pbkdf2$10000$50" (text (hash-ref r 'token_hash)) (salt-hex (text (hash-ref r 'token_salt)))))))
           (run! "UPDATE action_runner SET name = ?, owner_id = ?, repo_id = ?, version = ?, ephemeral = ?, updated = ? WHERE id = ?" (hash-ref t "name" "runner") (car scope) (cdr scope) (hash-ref t "version" "") (if (hash-ref t "ephemeral" #f) 1 0) at id)
           (unless (hash-ref t "keep-labels" #f) (run! "UPDATE action_runner SET agent_labels = ? WHERE id = ?" (go-json labels) id))
           (unless known? (run! "UPDATE action_runner SET token_hash = ?, token_salt = ? WHERE id = ?" (password-hash secret "pbkdf2$10000$50" (string->utf8 salt)) salt id)))))
      (display uuid) (force-output))))

;;; Which one

;; before: the words of the command; opens the database when that needs one
(def (command! words open!)
  (def (with-data f args) (open!) (f args))
  (match words
    (["admin" "user" what . args]
     (let (f (assoc what [(cons "create" create-user) (cons "list" list-users) (cons "change-password" change-password) (cons "must-change-password" must-change) (cons "delete" delete-user) (cons "generate-access-token" user-token) (cons "reset-mfa" reset-factors)]))
       (if f (with-data (cdr f) args) (fail! "there is no admin user " what))))
    (["admin" "regenerate" . _] (say "Nothing to do: git over SSH asks the server for each key, and hooks aren't kept in the repositories."))
    (["admin" "auth" . _] (fail! "login sources are made on the page /admin/auths"))
    (["actions" (? (cut member <> '("generate-runner-token" "grt"))) . args] (with-data runner-token args))
    (["forgejo-cli" "actions" "generate-runner-token" . args] (with-data runner-token args))
    (["forgejo-cli" "actions" "register" . args] (with-data register-runner args))
    (["forgejo-cli" "actions" "generate-secret"] (display (hex-encode (random-bytes 20))) (force-output))
    (["generate" "secret" "SECRET_KEY"] (say (new-secret-key)))
    (["generate" "secret" "INTERNAL_TOKEN"] (say (new-internal-token)))
    (["generate" "secret" (? (cut member <> '("JWT_SECRET" "LFS_JWT_SECRET")))] (say (new-jwt-secret)))
    ([(? (cut member <> '("dump" "doctor" "dump-repo" "restore-repo" "embedded" "manager" "migrate-storage" "cert" "docs")) what) . _] (fail! "forgerbil has no `" what "`: Forgejo's own can be run on the same data while this server is stopped"))
    (else (fail! "no such command: " (string-join words " ") ". `forgerbil help` lists them"))))
