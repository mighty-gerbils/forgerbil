;;; api-people.ss: the API's addresses for one's own account and what concerns people: addresses, settings, followers, access tokens,
;;; what happened (feeds, the heatmap), GPG keys to read (routers/api/v1/user). Who asks may see an account or not: `user-named`;
;;; what of a feed: the repositories of `seen-condition`, which knows the token, and people who don't hide what they do.
(import "../text/lists" :std/string/misc (only-in "oauth" oauth-on? app-by-id redirects good-redirect? new-app! change-app! new-secret! delete-app!) "../template/value" "settings" "locale" "helpers" "db" "model" (only-in "gpg-keys" add-gpg-key! verify-gpg-key! delete-gpg-key! gpg-key-by) (only-in "signatures" key-emails) "web" "api" "api-objects" "accounts" (only-in "activity" kind read-units) (only-in "people-pages" from-follow)
        (only-in "api-read" ok id-of row-id listed! user-named) (only-in "orgs" refusal? refusal-words organization? member-of? follow! unfollow!) (only-in "api-orgs" enter-org! define-team!) (only-in "issue-view" issue-by-id)
        (only-in "settings-pages" themes))
(export #t)

(def (done) (make-answer 204 (cdr api-headers) (u8vector)))
(def (flag? v) (and (on? v) #t))
(def (short*! given . limits) (for-each (lambda (p) (let (v (given (car p))) (when (and v (> (string-length v) (cadr p))) (stop 422 (string-append "[" (car p) "]: MaxSize"))))) limits))
(def (all-of-it! c) (signed! c) (unless (or (symbol? (call-only c)) (member (rq-method (call-rq c)) '("GET" "HEAD"))) (stop 403 "This token is for some repositories only.")))
(def (define-own! method pattern handler) (define-api! method (string-append "user/" pattern) ["user"] (lambda (c . rest) (all-of-it! c) (apply handler c rest))))
(def (define-private! method pattern handler) (define-own! method pattern (lambda (c . rest) (own-too! c) (apply handler c rest))))

;;; Addresses

(def (own-email-json e) (vector "email" (hash-ref e 'email) "verified" (flag? (hash-ref e 'is_activated)) "primary" (flag? (hash-ref e 'is_primary)) "user_id" 0 "username" ""))
(def (own-emails c) (map own-email-json (emails-of (call-user c))))
(def (emails-sent c) (or ((body c '(("emails" texts))) "emails") []))
(define-private! "GET" "emails" (lambda (c) (ok (own-emails c))))
(define-private! "POST" "emails"
  (lambda (c)
    (let (l (emails-sent c))
      (when (null? l) (stop 422 "Email list empty")) (when (> (length l) 50) (stop 422 "[emails]: MaxSize"))
      (in-transaction
       (lambda ()
         (for-each
          (lambda (s)
            (with-catch (lambda (e) (if (refusal? e) (stop 422 (if (and (address? s) (value "SELECT id FROM email_address WHERE lower_email = ?" (string-downcase s))) (string-append "Email address has been used: " s) (string-append "Email address " (go-json s) " invalid"))) (raise e)))
              (lambda () (add-email! (call-user c) s))))
          l)))
      (json 201 (own-emails c)))))
(define-private! "DELETE" "emails"
  (lambda (c)
    (let (l (emails-sent c))
      (in-transaction
       (lambda ()
         (for-each
          (lambda (s)
            (let (e (row "SELECT * FROM email_address WHERE uid = ? AND lower_email = ?" (row-id (call-user c)) (string-downcase s)))
              (cond ((not e) (void)) ((flag? (hash-ref e 'is_primary)) (stop 422 (string-append "Primary email address cannot be deleted: " s))) (else (delete-email! e)))))
          l)))
      (done))))

;;; Settings

(def setting-fields '(("full_name" "full_name" text) ("website" "website" text) ("description" "description" text) ("location" "location" text) ("pronouns" "pronouns" text) ("language" "language" text) ("theme" "theme" text) ("diff_view_style" "diff_view_style" text)
                      ("enable_repo_unit_hints" "enable_repo_unit_hints" yes) ("hide_email" "keep_email_private" yes) ("hide_pronouns" "keep_pronouns_private" yes) ("hide_activity" "keep_activity_private" yes)))
(def (settings-json u)
  (list->vector (append-all (map (lambda (f) (let (v (hash-ref u (string->symbol (cadr f)))) [(car f) (if (eq? (caddr f) 'yes) (flag? v) (text v))])) setting-fields))))
(define-private! "GET" "settings" (lambda (c) (ok (settings-json (call-user c)))))
(define-private! "PATCH" "settings"
  (lambda (c)
    (let* ((given (body c (map (lambda (f) [(car f) (caddr f)]) setting-fields))) (u (call-user c)) (one! (lambda (name fits?) (let (s (given name)) (when (and s (not (string=? s "")) (not (fits? s))) (stop 422 (string-append "[" name "]: unknown"))))))
           (columns (append-all (map (lambda (f) (let (v (given (car f) 'not)) (cond ((eq? v 'not) []) ((eq? (caddr f) 'yes) [(cadr f) (if v 1 0)]) (else [(cadr f) v])))) setting-fields))))
      (short*! given '("full_name" 100) '("website" 255) '("description" 255) '("location" 50) '("pronouns" 50))
      (let (s (given "website")) (when (and s (not (string=? s "")) (not (site? s))) (stop 422 "[Website]: Url")))
      (one! "language" (lambda (s) (ormap (lambda (l) (string=? (field l 'Lang []) s)) (all-languages)))) (one! "theme" (cut member <> (themes))) (one! "diff_view_style" (cut member <> '("unified" "split")))
      (when (pair? columns) (in-transaction (lambda () (apply change-user! u columns))))
      (ok (settings-json (user-by-id (row-id u)))))))

;;; Who follows whom

(def (follow-list c u followers?)
  (let* ((q (from-follow u (call-user c) followers?)) (size (page-size c)) (total (apply value (string-append "SELECT count(*)" (car q)) (cdr q))))
    (paged! c total #f)
    (ok (map (cut user-for c <>) (filter (cut sees-user? c <>) (apply rows (string-append "SELECT user.*" (car q) " ORDER BY user.name LIMIT ? OFFSET ?") (append (cdr q) [size (* size (- (page-at c) 1))])))))))
(def (follows? a b) (value "SELECT id FROM follow WHERE user_id = ? AND follow_id = ?" (row-id a) (row-id b)))
(def (define-theirs! pattern handler) (define-api! "GET" (string-append "users/:/" pattern) ["user"] (lambda (c name . rest) (signed! c) (apply handler c (user-named c name) rest))))
(define-own! "GET" "followers" (lambda (c) (follow-list c (call-user c) #t)))
(define-own! "GET" "following" (lambda (c) (follow-list c (call-user c) #f)))
(define-theirs! "followers" (lambda (c u) (follow-list c u #t)))
(define-theirs! "following" (lambda (c u) (follow-list c u #f)))
(define-theirs! "following/:" (lambda (c u name) (if (follows? u (user-named c name)) (done) (missing))))
(define-own! "GET" "following/:" (lambda (c name) (if (follows? (call-user c) (user-named c name)) (done) (missing))))
(define-own! "PUT" "following/:"
  (lambda (c name)
    (let* ((u (user-named c name)) (a (row-id (call-user c))) (b (row-id u)))
      (when (value "SELECT id FROM forgejo_blocked_user WHERE (user_id = ? AND block_id = ?) OR (user_id = ? AND block_id = ?)" b a a b) (stop 403 "user is blocked by the user"))
      (unless (eqv? a b) (in-transaction (lambda () (follow! a b)))) (done))))
(define-own! "DELETE" "following/:" (lambda (c name) (let (u (user-named c name)) (in-transaction (lambda () (unfollow! (row-id (call-user c)) (row-id u)))) (done))))

;;; Applications

(def (app-json a secret) (vector "id" (row-id a) "name" (text (hash-ref a 'name)) "client_id" (hash-ref a 'client_id) "client_secret" secret "confidential_client" (flag? (hash-ref a 'confidential_client)) "redirect_uris" (redirects a) "created" (time-of (hash-ref a 'created_unix))))
(def (the-app c id) (let (a (app-by-id (whole-number id))) (if (and (oauth-on?) a (eqv? (hash-ref a 'uid) (row-id (call-user c)))) a (missing))))
(def (app-given c)
  (let (given (body c '(("name" text #t) ("confidential_client" yes) ("redirect_uris" texts #t))))
    (short*! given '("name" 255)) (when (string=? (given "name") "") (stop 422 "[Name]: Required"))
    (let (uris (given "redirect_uris")) (when (or (null? uris) (> (length uris) 50) (not (andmap good-redirect? uris))) (stop 422 "[RedirectURIs]: Url")) [(given "name") uris (and (given "confidential_client") #t)])))
(define-private! "GET" "applications/oauth2"
  (lambda (c)
    (let-values (((l total) (found-page c "oauth2_application" "oauth2_application.uid = ?" [(row-id (call-user c))] "oauth2_application.id DESC"))) (paged! c total #f) (ok (map (cut app-json <> "") l)))))
(define-private! "POST" "applications/oauth2"
  (lambda (c)
    (unless (oauth-on?) (missing))
    (let (l (app-given c)) (let-values (((a secret) (in-transaction (lambda () (let (a (apply new-app! (row-id (call-user c)) l)) (values a (new-secret! a))))))) (json 201 (app-json a secret))))))
(define-private! "GET" "applications/oauth2/:" (lambda (c id) (ok (app-json (the-app c id) ""))))
(define-private! "PATCH" "applications/oauth2/:"
  (lambda (c id) (let ((a (the-app c id)) (l (app-given c))) (let-values (((a secret) (in-transaction (lambda () (let (a (apply change-app! a l)) (values a (new-secret! a))))))) (ok (app-json a secret))))))
(define-private! "DELETE" "applications/oauth2/:" (lambda (c id) (let (a (the-app c id)) (in-transaction (lambda () (delete-app! a))) (done))))

;;; Access tokens. Only who sends their password makes or deletes one

(def (repo-meta r) (vector "id" (row-id r) "name" (hash-ref r 'name) "owner" (hash-ref r 'owner_name) "full_name" (string-append (hash-ref r 'owner_name) "/" (hash-ref r 'name))))
(def (token-json c t secret)
  (let (repos (if (or (flag? (hash-ref t 'resource_all_repos)) (not (value "SELECT repo_id FROM access_token_resource_repo WHERE token_id = ? LIMIT 1" (row-id t)))) null
                (map repo-meta (filter (lambda (r) (at-least? (mode-by c (user-by-id (hash-ref r 'owner_id)) r) 1)) (rows "SELECT * FROM repository WHERE id IN (SELECT repo_id FROM access_token_resource_repo WHERE token_id = ?) ORDER BY id" (row-id t))))))
    (vector "id" (row-id t) "name" (hash-ref t 'name) "sha1" secret "token_last_eight" (text (hash-ref t 'token_last_eight)) "scopes" (string-split (text (hash-ref t 'scope)) #\,) "created_at" (time-of (hash-ref t 'created_unix)) "repositories" repos)))
(def (repos-asked c l)                      ; => their rows; one they can't see is told of like one that isn't there
  (map (lambda (g)
         (let* ((owner (or (g "owner") "")) (name (or (g "name") "")) (o (user-by-name owner)) (r (and o (repo-by-name o name))))
           (if (and r (at-least? (mode-by c o r) 1)) r (stop 400 (string-append "repository " owner "/" name " does not exist")))))
       l))
(def scopes-for-some '("read:issue" "write:issue" "read:repository" "write:repository"))
;; password?: only with the password. An administrator's token for everything may have a new one made for others, as it may set their password
(def (token-routes! pattern scopes whose password?)
  (def (by-password! c) (signed! c) (when (and password? (not (eq? (call-how c) 'password))) (stop 401 "auth required")))
  (define-api! "GET" pattern scopes
    (lambda (c name)
      (let-values (((l total) (let (u (whose c name)) (found-page c "access_token" "access_token.uid = ?" [(row-id u)] "access_token.created_unix DESC, access_token.id")))) (paged! c total #f) (ok (map (cut token-json c <> "") l)))))
  (define-api! "POST" pattern scopes
    (lambda (c name)
      (let (u (whose c name))
        (by-password! c)
        (let* ((given (body c '(("name" text #t) ("scopes" texts) ("repositories" (("owner" text) ("name" text)))))) (wanted (given "scopes" [])) (scopes (normal-scopes wanted)) (some? (given "repositories")) (repos (and some? (repos-asked c some?))))
          (short*! given '("name" 255))
          (when (token-named? u (given "name")) (stop 400 "access token name has been used already"))
          (unless scopes (stop 400 "invalid access token scope provided")) (when (null? scopes) (stop 400 "access token must have a scope"))
          (when some?
            (when (null? repos) (stop 400 (tr-text "access_token.error.specified_repos_none")))
            (when (member "public-only" scopes) (stop 400 (tr-text "access_token.error.specified_repos_and_public_only")))
            (unless (andmap (cut member <> scopes-for-some) scopes) (stop 400 (tr-text "access_token.error.specified_repos_and_invalid_scope"))))
          (let (secret (in-transaction (lambda () (new-token! u (given "name") scopes (and some? (map row-id repos))))))
            (json 201 (token-json c (row "SELECT * FROM access_token WHERE uid = ? AND name = ? ORDER BY id DESC LIMIT 1" (row-id u) (given "name")) secret)))))))
  (define-api! "DELETE" (string-append pattern "/:") scopes
    (lambda (c name which)
      (let (u (whose c name))
        (by-password! c)
        (let* ((n (whole-number which)) (l (if (> n 0) [n] (map row-id (rows "SELECT id FROM access_token WHERE uid = ? AND name = ?" (row-id u) which)))))
          (when (null? l) (missing)) (when (pair? (cdr l)) (stop 422 (string-append "multiple matches for token name '" which "'")))
          (unless (in-transaction (lambda () (delete-token! u (car l)))) (missing))
          (done))))))
(token-routes! "users/:/tokens" ["user"]
  (lambda (c name)
    (let (u (user-named c name)) (unless (and (call-user c) (or (site-admin? c) (eqv? (row-id u) (row-id (call-user c))))) (stop 403 "doer should be the site admin or be same as the contextUser")) (when (organization? u) (missing)) u)) #t)

;;; What happened

;; what a feed says of issues, commits … needs a token that may read those too, unless everybody may
(def (told-by c)
  (let (scope (call-scope c))
    (lambda (p) (and scope (not (has-scope? scope #f (if (or (eqv? (car p) 2) (memv 23 p)) "issue" "repository"))) "repository.is_private = 0 AND repository.owner_id NOT IN (SELECT id FROM user WHERE visibility IN (1, 2))"))))
;; condition: on `action`; org: #f, or whose feed it is, whose own doings show then
(def (feed c condition values* whose)
  (let*-values (((seen given) (seen-condition c)) ((units mine) (read-units (call-user c) (told-by c))) ((given) (append given mine)))
    (let* ((me (call-user c)) (id (and me (row-id me))) (all? (site-admin? c)) (day (day-seconds (asked c "date"))) (size (page-size c))
           (doers (cond (all? "") (me (string-append " AND (action.act_user_id = ? OR action.act_user_id IN (SELECT id FROM user WHERE keep_activity_private = 0 AND visibility IN (0, 1))" (cond ((not whose) "") ((organization? whose) " OR action.act_user_id = ?") (else " OR action.act_user_id IN (SELECT org_id FROM team_user WHERE uid = ?)")) ")"))
                        (else " AND action.act_user_id IN (SELECT id FROM user WHERE keep_activity_private = 0 AND visibility = 0)")))
           (from (string-append " FROM action JOIN repository ON repository.id = action.repo_id WHERE " condition " AND " seen units doers (if day " AND action.created_unix >= ? AND action.created_unix <= ?" "")))
           (given (append values* given (cond ((or all? (not me)) []) (whose [id (row-id whose)]) (else [id])) (if day [day (+ day 86399)] []))))
      (paged! c (apply value (string-append "SELECT count(*)" from) given) #f)
      (ok (map (cut activity-json c <>) (apply rows (string-append "SELECT action.*" from " ORDER BY action.created_unix DESC, action.id DESC LIMIT ? OFFSET ?") (append given [size (* size (- (page-at c) 1))])))))))
(def (activity-json c a)
  (let* ((of (cut hash-ref a <>)) (repo (repo-by-id (of 'repo_id))) (m (and (> (or (of 'comment_id) 0) 0) (row "SELECT * FROM comment WHERE id = ?" (of 'comment_id)))) (i (and m (issue-by-id (hash-ref m 'issue_id)))))
    (vector "id" (of 'id) "user_id" (of 'user_id) "op_type" (kind (of 'op_type)) "act_user_id" (of 'act_user_id) "act_user" (user-for c (writer (of 'act_user_id))) "repo_id" (of 'repo_id) "repo" (repo-json c repo (mode-by c (user-by-id (hash-ref repo 'owner_id)) repo))
      "comment_id" (if i (of 'comment_id) 0) "comment" (if i (comment-json m i repo) null) "ref_name" (text (of 'ref_name)) "is_private" (flag? (of 'is_private)) "content" (text (of 'content)) "created" (time-of (of 'created_unix)))))
(def (themselves? c u) (or (site-admin? c) (and (call-user c) (eqv? (row-id u) (row-id (call-user c))))))
(def (public-only? c) (if (eq? (call-only c) 'all) "" " AND action.is_private = 0"))
(define-api! "GET" "users/:/activities/feeds" ["user"]
  (lambda (c name)
    (let (u (user-named c name))
      (feed c (string-append "action.user_id = ?" (if (asked? c "only-performed-by" #f) " AND action.act_user_id = action.user_id" "") (if (themselves? c u) (public-only? c) " AND action.is_private = 0")) [(row-id u)] u))))
(define-api! "GET" "orgs/:/activities/feeds" ["organization"]
  (lambda (c name)
    (let* ((o (enter-org! c name)) (member? (or (site-admin? c) (and (call-user c) (member-of? (row-id (call-user c)) (row-id o))))))
      (feed c (string-append "action.user_id = ?" (if member? (public-only? c) " AND action.is_private = 0")) [(row-id o)] o))))
;; what an organisation's feed has of the repositories one of its teams reaches
(define-team! "GET" "/activities/feeds"
  (lambda (c t org) (feed c (string-append "action.user_id = ? AND action.repo_id IN (SELECT repo_id FROM team_repo WHERE team_id = ?)" (public-only? c)) [(row-id org) (row-id t)] org)))
(define-api! "GET" "repos/:/:/activities/feeds" ["repository"]
  (lambda (c owner name) (enter-repo! c owner name) (feed c "action.repo_id = ? AND action.user_id = action.act_user_id" [(row-id (call-repo c))] #f)))
(define-api! "GET" "users/:/heatmap" ["user"]
  (lambda (c name)
    (unless (setting-on? "service.ENABLE_USER_HEATMAP" #t) (missing))
    (let (u (user-named c name))
      (if (and (flag? (hash-ref u 'keep_activity_private)) (not (themselves? c u))) (ok [])
        (let-values (((seen given) (seen-condition c)) ((units mine) (read-units (call-user c) (told-by c))))
          (ok (map (lambda (r) (vector "timestamp" (hash-ref r 'at) "contributions" (hash-ref r 'n)))
                   (apply rows (string-append "SELECT action.created_unix / 900 * 900 AS at, count(action.user_id) AS n FROM action JOIN repository ON repository.id = action.repo_id WHERE action.user_id = ? AND " seen units
                                              (if (organization? u) "" " AND action.act_user_id = action.user_id") " AND action.created_unix > ? GROUP BY at ORDER BY at")
                     (row-id u) (append given mine [(- (current-seconds) 32054400)])))))))))

;;; GPG keys

(def (gpg-json k emails subkeys)
  (let (of (cut hash-ref k <>))
    (vector "id" (of 'id) "primary_key_id" (text (of 'primary_key_id)) "key_id" (text (of 'key_id)) "public_key" (text (of 'content)) "emails" emails "subkeys" subkeys "can_sign" (flag? (of 'can_sign)) "can_encrypt_comms" (flag? (of 'can_encrypt_comms)) "can_encrypt_storage" (flag? (of 'can_encrypt_storage))
      "can_certify" (flag? (of 'can_sign)) "verified" (flag? (of 'verified)) "created_at" (time-of (of 'created_unix)) "expires_at" (time-of (of 'expired_unix)))))
(def (key-with-parts k)
  (gpg-json k (map (lambda (e) (vector "email" e "verified" #t)) (key-emails k))
    (map (cut gpg-json <> null null) (rows "SELECT * FROM gpg_key WHERE primary_key_id = ? ORDER BY id" (hash-ref k 'key_id)))))
(def (gpg-keys c u) (let-values (((l total) (found-page c "gpg_key" "gpg_key.owner_id = ? AND gpg_key.primary_key_id = ''" [(row-id u)] "gpg_key.id"))) (paged! c total #f) (ok (map key-with-parts l))))
(define-own! "GET" "gpg_keys" (lambda (c) (gpg-keys c (call-user c))))
(define-theirs! "gpg_keys" gpg-keys)
(define-own! "GET" "gpg_keys/:" (lambda (c id) (ok (key-with-parts (or (row "SELECT * FROM gpg_key WHERE id = ? AND owner_id = ? AND primary_key_id = ''" (whole-number id) (row-id (call-user c))) (missing))))))
(def (gpg-refusal u why)
  (let (token (string-append "for the token: " (text-to-sign u)))
    (if (string? why) (stop 422 why)
      (case (car why)
        ((used) (stop 422 "A key with the same id already exists")) ((gone) (missing))
        ((no-email) (stop 404 (string-append "None of the emails attached to the GPG key could be found. It may still be added if you provide a valid signature " token)))
        (else (stop 422 (string-append "The provided GPG key, signature and token do not match or token is out of date. Provide a valid signature " token)))))))
(def (its-gpg-keys! c) (when (feature-off? (call-user c) "manage_gpg_keys") (missing)))
(define-private! "GET" "gpg_key_token" (lambda (c) (make-answer 200 '(("Content-Type" . "text/plain;charset=utf-8") ("Cache-Control" . "max-age=0, private, must-revalidate") ("X-Content-Type-Options" . "nosniff")) (string->utf8 (text-to-sign (call-user c))))))
(define-private! "POST" "gpg_keys"
  (lambda (c)
    (its-gpg-keys! c)
    (let* ((given (body c '(("armored_public_key" text) ("armored_signature" text)))) (key (given "armored_public_key" "")))
      (when (string=? key "") (stop 422 "[ArmoredKey]: Required"))
      (json 201 (key-with-parts (car (try-refused (lambda () (add-gpg-key! (call-user c) key (given "armored_signature" ""))) (cut gpg-refusal (call-user c) <>))))))))
(define-private! "POST" "gpg_key_verify"
  (lambda (c)
    (its-gpg-keys! c)
    (let* ((given (body c '(("key_id" text) ("armored_signature" text)))) (id (given "key_id" "")) (signature (given "armored_signature" "")))
      (when (or (string=? id "") (string=? signature "")) (stop 422 (if (string=? id "") "[KeyID]: Required" "[Signature]: Required")))
      (ok (key-with-parts (try-refused (lambda () (verify-gpg-key! (call-user c) id signature)) (cut gpg-refusal (call-user c) <>)))))))
(def (try-refused f say) (let (x (with-catch (lambda (e) (if (refusal? e) e (raise e))) f)) (if (refusal? x) (say (refusal-words x)) x)))
(define-private! "DELETE" "gpg_keys/:" (lambda (c id) (its-gpg-keys! c) (let (k (gpg-key-by (row-id (call-user c)) (whole-number id))) (when k (delete-gpg-key! k)) (done))))
