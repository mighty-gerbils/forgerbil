;;; oauth.ss: this server as an OAuth2 provider, the rows (models/auth/oauth2.go): applications, what somebody granted them, codes, and the
;;; tokens made out of a grant. A SECURITY BOUNDARY: a code counts once and for ten minutes, a token as long as its grant is there.
(import "../text/lists" :std/string/misc "../text/patterns" :std/encoding/json :std/encoding/base32 (only-in :std/crypto/random random-bytes) (only-in :std/crypto/digest sha256)
        "../template/value" "settings" "helpers" "db" "model" (only-in "password" same?) (only-in "webauthn" url-base64 url-bytes) (only-in "files" new-uuid) "jwt")
(export #t)

(def (oauth-on?) (setting-on? "oauth2.ENABLED" (setting-on? "oauth2.ENABLE" #t)))
(def (number-set name default) (or (string->number (setting name default)) (string->number default)))
(def (token-life) (number-set "oauth2.ACCESS_TOKEN_EXPIRATION_TIME" "3600"))
(def (refresh-life) (* 3600 (number-set "oauth2.REFRESH_TOKEN_EXPIRATION_TIME" "730")))
(def (once-only?) (setting-on? "oauth2.INVALIDATE_REFRESH_TOKENS" #t)) ; a refresh token counts once
(def (issuer) (let (s (app-url)) (if (string-suffix? "/" s) (substring s 0 (- (string-length s) 1)) s)))

;;; The key of the tokens

(def our-key #f)
(def (signing-algorithm) (let (a (setting "oauth2.JWT_SIGNING_ALGORITHM" "RS256")) (if (assoc a algorithms) a (error "app.ini: oauth2.JWT_SIGNING_ALGORITHM isn't known" a))))
(def (server-key)
  (or our-key
      (begin
        (set! our-key
          (let (algorithm (signing-algorithm))
            (if (symmetric? algorithm)
              (let (b (with-catch (lambda (_) #f) (lambda () (url-bytes (secret-setting "oauth2.JWT_SECRET")))))
                (unless (and b (= (u8vector-length b) 32)) (error "app.ini: oauth2.JWT_SECRET has to be 32 bytes in base64 for this algorithm"))
                (make-key algorithm b))
              (let* ((file (setting "oauth2.JWT_SIGNING_PRIVATE_KEY_FILE" "jwt/private.pem")) (path (if (string-prefix? "/" file) file (string-append (data-path) "/" file))))
                (unless (file-exists? path)
                  (make-folders path)
                  (call-with-output-file [path: path permissions: #o600 create: #t] (cut display (new-private-key algorithm) <>)))
                (make-key algorithm (read-text path))))))
        our-key)))
(def (make-folders path) (let (folder (path-strip-trailing-directory-separator (path-directory path))) (unless (or (string=? folder "") (file-exists? folder)) (make-folders folder) (create-directory folder))))

;;; Applications

(def built-in ; as Forgejo has them: client id, name in app.ini, shown name
  '(("a4792ccc-144e-407e-86c9-5e7d8d9c3269" "git-credential-oauth" "git-credential-oauth") ("e90ee53c-94e2-48ac-9358-a874fb9e0662" "git-credential-manager" "Git Credential Manager") ("d57cb8c4-630c-4168-8324-ec79935e18d4" "tea" "tea")))
(def (built-in? a) (and (assoc (hash-ref a 'client_id) built-in) #t))
(def (redirects a) (let (l (with-catch (lambda (_) []) (lambda () (string->json (text (hash-ref a 'redirect_uris)))))) (if (list? l) (filter string? l) (if (vector? l) (filter string? (vector->list l)) []))))
(def (app-by-id id) (row "SELECT * FROM oauth2_application WHERE id = ?" id))
(def (app-by-client id) (and (not (string=? id "")) (row "SELECT * FROM oauth2_application WHERE client_id = ?" id)))
(def (apps-of owner) (rows "SELECT * FROM oauth2_application WHERE uid = ? ORDER BY id DESC" owner)) ; owner: 0 for those of the server
(def (app-object a) (new-object 'OAuth2Application 'ID (hash-ref a 'id) 'UID (or (hash-ref a 'uid) 0) 'Name (text (hash-ref a 'name)) 'ClientID (hash-ref a 'client_id) 'ConfidentialClient (on? (hash-ref a 'confidential_client)) 'RedirectURIs (redirects a)))
(def (add-app! owner client name uris confidential?)
  (let (at (current-seconds))
    (run! "INSERT INTO oauth2_application (uid, name, client_id, client_secret, confidential_client, redirect_uris, created_unix, updated_unix) VALUES (?, ?, ?, '', ?, ?, ?, ?)" owner name client (if confidential? 1 0) (go-json uris) at at)
    (app-by-client client)))
(def (new-app! owner name uris confidential?) (add-app! owner (new-uuid) name uris confidential?))
(def (change-app! a name uris confidential?)
  (run! "UPDATE oauth2_application SET name = ?, redirect_uris = ?, confidential_client = ?, updated_unix = ? WHERE id = ?" name (go-json uris) (if confidential? 1 0) (current-seconds) (hash-ref a 'id)) (app-by-id (hash-ref a 'id)))
(def (random-word before) (string-append before (string-downcase (base32-encode (random-bytes 32) padding: #f))))
(def (new-secret! a) (let (s (random-word "gto_")) (run! "UPDATE oauth2_application SET client_secret = ?, updated_unix = ? WHERE id = ?" (bcrypt s) (current-seconds) (hash-ref a 'id)) s)) ; it is shown this once
(def (secret-right? a s) (and (not (string=? s "")) (bcrypt-right? s (text (hash-ref a 'client_secret)))))
(def (delete-app! a)                        ; with everything granted to it
  (let (id (hash-ref a 'id))
    (run! "DELETE FROM oauth2_authorization_code WHERE grant_id IN (SELECT id FROM oauth2_grant WHERE application_id = ?)" id)
    (run! "DELETE FROM oauth2_grant WHERE application_id = ?" id) (run! "DELETE FROM oauth2_application WHERE id = ?" id)))
;; at the start: the applications app.ini names are there, the others of ours aren't
(def (start-oauth!)
  (when (oauth-on?)
    (server-key)
    (let (wanted (map string-trim (string-split (setting "oauth2.DEFAULT_APPLICATIONS" "git-credential-oauth, git-credential-manager, tea") #\,)))
      (for-each (lambda (n) (unless (or (string=? n "") (ormap (lambda (b) (string=? (cadr b) n)) built-in)) (error "app.ini: oauth2.DEFAULT_APPLICATIONS names an unknown one" n))) wanted)
      (in-transaction
       (lambda ()
         (for-each (lambda (b) (let ((a (app-by-client (car b))) (wanted? (member (cadr b) wanted))) (cond ((and a (not wanted?)) (delete-app! a)) ((and wanted? (not a)) (add-app! 0 (car b) (caddr b) '("http://127.0.0.1" "https://127.0.0.1") #f)))))
                   built-in))))))

;; may an application be answered at this address? Upper and lower case and a last "/" don't matter; a program on somebody's own machine
;; (a public client) listens at whatever port is free
(def (its-redirect? a uri)
  (def (plain s) (let (s (if (rx-find "^[!-~]*$" s) (string-upcase s) s)) (if (string-suffix? "/" s) (substring s 0 (- (string-length s) 1)) s)))
  (def (listed? s) (and (member (plain s) (map plain (redirects a))) #t))
  (and (not (string=? uri "")) (not (rx-find "[[:cntrl:]\\s]" uri))
       (or (listed? uri)
           (and (not (on? (hash-ref a 'confidential_client)))
                (let (m (rx-find "^http://(127\\.[0-9]{1,3}\\.[0-9]{1,3}\\.[0-9]{1,3}|\\[::1\\]):[0-9]{1,5}((?:[/?].*)?)$" uri)) (and m (listed? (string-append "http://" (cadr m) (caddr m)))))))))
;; an address one may give: with http or https as Forgejo's, or an application's own scheme
(def (good-redirect? s)
  (and (<= (string-length s) 2048) (not (rx-find "[[:cntrl:]\\s]" s)) (rx-find "^https?://[^/?#@]+([/?].*)?$" s) #t))

;;; What somebody granted

(def (grant-by-id id) (row "SELECT * FROM oauth2_grant WHERE id = ?" id))
(def (grant-of user a) (row "SELECT * FROM oauth2_grant WHERE user_id = ? AND application_id = ?" user (hash-ref a 'id)))
(def (new-grant! user a scope)
  (let (at (current-seconds)) (run! "INSERT INTO oauth2_grant (user_id, application_id, counter, scope, nonce, created_unix, updated_unix) VALUES (?, ?, 0, ?, '', ?, ?)" user (hash-ref a 'id) scope at at) (grant-of user a)))
(def (nonce! g nonce) (unless (string=? nonce "") (run! "UPDATE oauth2_grant SET nonce = ?, updated_unix = ? WHERE id = ?" nonce (current-seconds) (hash-ref g 'id))))
(def (grants-of user) (rows "SELECT g.*, a.name AS app_name FROM oauth2_grant g JOIN oauth2_application a ON g.application_id = a.id WHERE g.user_id = ? ORDER BY g.id" user))
(def (revoke! id user)
  (when (value "SELECT id FROM oauth2_grant WHERE id = ? AND user_id = ?" id user) (run! "DELETE FROM oauth2_authorization_code WHERE grant_id = ?" id) (run! "DELETE FROM oauth2_grant WHERE id = ?" id)))
(def (granted? g scope) (and (member scope (string-split (text (hash-ref g 'scope)) #\space)) #t))

;;; Codes. One without an end is of a Forgejo that was here before, which never gave them any: it counts no more

(def (new-code! g uri challenge method)
  (let (code (random-word "gta_"))
    (run! "DELETE FROM oauth2_authorization_code WHERE valid_until <= ?" (current-seconds))
    (run! "INSERT INTO oauth2_authorization_code (grant_id, code, code_challenge, code_challenge_method, redirect_uri, valid_until) VALUES (?, ?, ?, ?, ?, ?)" (hash-ref g 'id) code challenge method uri (+ (current-seconds) 600)) code))
(def (code-by s) (and (not (string=? s "")) (let (c (row "SELECT * FROM oauth2_authorization_code WHERE code = ?" s)) (and c (> (or (hash-ref c 'valid_until) 0) (current-seconds)) c))))
(def (use-code! c) (and (value "SELECT id FROM oauth2_authorization_code WHERE id = ?" (hash-ref c 'id)) (begin (run! "DELETE FROM oauth2_authorization_code WHERE id = ?" (hash-ref c 'id)) #t))) ; in a transaction
;; who asked for the code is who brings it (RFC 7636)
(def (proven? c verifier)
  (let ((method (text (hash-ref c 'code_challenge_method))) (challenge (text (hash-ref c 'code_challenge))))
    (cond ((and (string=? method "") (string=? challenge "")) #t) ((string=? verifier "") #f)
          ((string=? method "S256") (same? (url-base64 (sha256 (string->utf8 verifier))) challenge)) ((string=? method "plain") (same? verifier challenge)) (else #f))))

;;; Tokens

(def (tokens-for! g client-key)             ; in a transaction; => a table's fields, or #f: the grant was used meanwhile. client-key: signs what is said of the person
  (let* ((now (current-seconds)) (id (hash-ref g 'id)) (g* (grant-by-id id)) (counter (and g* (hash-ref g* 'counter))))
    (and g* (or (not (once-only?)) (eqv? counter (hash-ref g 'counter)))
         (let ((counter (if (once-only?) (+ counter 1) counter)) (over (+ now (token-life))) (k (server-key)))
           (when (once-only?) (run! "UPDATE oauth2_grant SET counter = ?, updated_unix = ? WHERE id = ?" counter now id))
           (append ["access_token" (sign-token k (vector "gnt" id "tt" 0 "exp" over "iat" now)) "token_type" "bearer" "expires_in" (token-life)
                    "refresh_token" (sign-token k (vector "gnt" id "tt" 1 "cnt" counter "exp" (+ now (refresh-life)) "iat" now))]
                   (if (granted? g* "openid") ["id_token" (sign-token client-key (person-claims g* over now))] []))))))
(def (person-claims g over now)
  (let* ((u (user-by-id (hash-ref g 'user_id))) (o (user-object u)) (of (lambda (k) (text (hash-ref u k)))) (some (lambda (name v) (if (or (equal? v "") (null? v) (not v)) [] [name v]))) (scope? (cut granted? g <>)))
    (list->vector
     (append ["iss" (issuer) "sub" (number->string (hash-ref u 'id)) "aud" [(hash-ref (app-by-id (hash-ref g 'application_id)) 'client_id)] "exp" over "iat" now] (some "nonce" (text (hash-ref g 'nonce)))
             (if (scope? "profile")
               (append (some "name" (field o 'DisplayName [])) (some "preferred_username" (of 'name)) (some "profile" (field o 'HTMLURL [])) (some "picture" (picture u)) (some "website" (of 'website)) (some "locale" (of 'language)) (some "updated_at" (hash-ref u 'updated_unix))) [])
             (if (scope? "email") (append (some "email" (of 'email)) (some "email_verified" (on? (hash-ref u 'is_active)))) [])
             (if (scope? "groups") (some "groups" (groups-of u (text (hash-ref g 'scope)))) [])))))
(def (picture u) (outside-link (avatar-link u 0)))
;; organisations, and "organisation:team"
;; for public things only: those everybody sees, where it is no secret that they belong to them
(def (groups-of u scope)
  (let* ((l (string-split (text-subst scope "," " ") #\space)) (open? (and (member "public-only" l) #t)) (public? (or open? (and (setting-on? "oauth2.ENABLE_ADDITIONAL_GRANT_SCOPES" #f) (not (ormap (cut member <> l) '("all" "read:organization" "read:admin")))))))
    (append-map* (lambda (o)
                   (cons (hash-ref o 'name)
                         (map (lambda (t) (string-append (hash-ref o 'name) ":" (hash-ref t 'lower_name)))
                              (rows "SELECT lower_name FROM team WHERE org_id = ? AND id IN (SELECT team_id FROM team_user WHERE uid = ?) ORDER BY CASE WHEN lower_name = 'owners' THEN '' ELSE name END, id" (hash-ref o 'id) (hash-ref u 'id)))))
                 (rows (string-append "SELECT * FROM user WHERE type = 1" (if open? " AND visibility = 0" "") " AND id IN (SELECT org_id FROM org_user WHERE uid = ?" (if public? " AND is_public = 1" "") ") ORDER BY lower_name") (hash-ref u 'id)))))
(def (append-map* f l) (append-all (map f l)))

;; a token somebody sends => (grant . its claims), or #f. kind: 0 to use the API, 1 to get new ones
(def (token-grant s kind)
  (and (oauth-on?) (rx-find "^[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+\\.[A-Za-z0-9_-]+$" s)
       (let* ((claims (read-token (server-key) s)) (id (and claims (hash-get claims "gnt"))) (g (and (exact-integer? id) (grant-by-id id))))
         (and g (or (not kind) (eqv? (hash-get claims "tt") kind)) (cons g claims)))))
;; what a grant lets its tokens do here: those of its scopes that are ours; none at all: everything, as in Forgejo
(def (api-scopes g known?)
  (let (l (filter known? (filter (lambda (s) (not (member s '("" "openid" "profile" "email" "groups")))) (string-split (text (hash-ref g 'scope)) #\space)))) (if (null? l) ["all"] l)))
