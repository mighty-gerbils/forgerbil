;;; oauth-pages.ss: what other programs and people see of the OAuth2 provider (routers/web/auth/oauth.go): asking somebody, codes and
;;; tokens, who somebody is; and the pages of applications for people, organisations and administrators. A SECURITY BOUNDARY: an
;;; address that isn't the application's own is never led to, and what an application sends is said by itself only with its secret.
(import :std/net/http/server :std/string/misc "../text/patterns" :std/encoding/json :std/net/uri
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" "oauth" "jwt" (only-in "api" basic-pair by-grant call-user call-scope barred? has-scope?) (only-in "issue-forms" sign-in-first whole yes? go-to json-answer) (only-in "issue-write" id-of)
        (only-in "issue-sets" fault) (only-in "settings-pages" told sent-on define-pages-below!) (only-in "accounts" words))
(export oauth-page oauth-call well-known apps-page! apps-post!)

(def (answer-json status v) (make-answer status '(("Content-Type" . "application/json;charset=utf-8") ("Cache-Control" . "no-store") ("X-Content-Type-Options" . "nosniff") ("X-Frame-Options" . "SAMEORIGIN")) (string->utf8 (string-append (go-json v) "\n"))))
(def (no-method) (make-answer 405 [] (u8vector)))

;;; An address with more in its query, as Go writes one: by name

(def (with-query uri . more)
  (let* ((hash (string-index uri #\#)) (before (if hash (substring uri 0 hash) uri)) (after (if hash (substring uri hash (string-length uri)) "")) (n (string-index before #\?))
         (old (if n (map (lambda (p) (cons (car p) (or (cdr p) ""))) (decoded-query (substring before (+ n 1) (string-length before)))) [])) (new (let loop ((l more)) (if (null? l) [] (cons (cons (car l) (cadr l)) (loop (cddr l))))))
         (all (list-sort (lambda (a b) (string<? (car a) (car b))) (append (filter (lambda (p) (not (assoc (car p) new))) old) new))))
    (string-append (if n (substring before 0 n) before) "?" (joined (map (lambda (p) (string-append (query-escape (car p)) "=" (query-escape (cdr p)))) all) "&") after)))
(def (led-back uri error words state) (redirect (with-query uri "error" error "error_description" words "state" state)))
(def (not-granted rq error words state)     ; no address to lead to
  (put! rq 'Error (new-object 'AuthorizeError 'ErrorCode error 'ErrorDescription words 'State state)) (page rq 400 "user/auth/grant_error"))

;;; /login/oauth/authorize and grant: somebody is asked

(def (oauth-page rq what)
  (let ((u (rq-user rq)) (post? (equal? (rq-method rq) "POST")))
    (cond
     ((not (oauth-on?)) (plain 404 "Not found.\n"))
     ((and (string=? what "authorize") (member (rq-method rq) '("GET" "HEAD" "POST"))) (if u (authorize rq u (if post? (form rq) (rq-query rq))) (sign-in-first rq)))
     ((and (string=? what "grant") post?) (if u (grant! rq u (form rq)) (sign-in-first rq)))
     (else (not-found rq)))))
(def (authorize rq u f)
  (let* ((of (cut form-value f <>)) (uri (of "redirect_uri")) (state (of "state")) (a (app-by-client (of "client_id"))) (method (of "code_challenge_method")) (challenge (of "code_challenge")) (confidential? (and a (on? (hash-ref a 'confidential_client)))))
    (cond
     ((not a) (not-granted rq "unauthorized_client" "Client ID not registered" state))
     ((not (its-redirect? a uri)) (not-granted rq "invalid_request" "Unregistered Redirect URI" state))
     ((not (string=? (of "response_type") "code")) (led-back uri "unsupported_response_type" "Only code response type is supported." state))
     ((and (string=? method "") (not confidential?)) (led-back uri "invalid_request" "PKCE is required for public clients" state))
     ((not (member method '("" "S256" "plain"))) (led-back uri "invalid_request" "unsupported code challenge method" state))
     ((and (not (string=? method "")) (string=? challenge "")) (led-back uri "invalid_request" "code_challenge is missing" state))
     ((and confidential? (grant-of (id-of u) a)) ; it was granted before, and only the application itself can do something with a code
      => (lambda (g)
           (if (string=? (text (hash-ref g 'scope)) (of "scope"))
             (redirect (coded uri state (in-transaction (lambda () (nonce! g (of "nonce")) (new-code! g uri challenge method)))))
             (ask rq u a uri state (of "scope") (of "nonce") method challenge))))
     (else (ask rq u a uri state (of "scope") (of "nonce") method challenge)))))
(def (coded uri state code) (if (string=? state "") (with-query uri "code" code) (with-query uri "code" code "state" state)))
(def (ask rq u a uri state scope nonce method challenge)
  (let (maker (and (> (or (hash-ref a 'uid) 0) 0) (user-by-id (hash-ref a 'uid))))
    (keep-for! (rq-session rq) 'granting [(hash-ref a 'client_id) uri state scope nonce method challenge])
    (put! rq 'Application (app-object a) 'RedirectURI uri 'State state 'Scope scope 'Nonce nonce
      'ApplicationCreatorLinkHTML (html (if maker (string-append "<a href=\"" (html-text (field (user-object maker) 'HomeLink [])) "\">@" (html-text (hash-ref maker 'name)) "</a>") (string-append "<a href=\"/\">" (html-text (setting "DEFAULT.APP_NAME" "Forgerbil: A forge in Gerbil Scheme")) "</a>")))
      'ApplicationRedirectDomainHTML (html (string-append "<strong>" (html-text uri) "</strong>")))
    (page rq 200 "user/auth/grant")))
(def (grant! rq u f)
  (let* ((of (cut form-value f <>)) (kept (take-kept! (rq-session rq) 'granting)))
    (if (not (and kept (equal? [(of "client_id") (of "redirect_uri") (of "state") (of "scope") (of "nonce")] (let loop ((l kept) (n 5)) (if (zero? n) [] (cons (car l) (loop (cdr l) (- n 1)))))))) (plain 400 "Bad Request\n") ; not what was asked
      (with ([client uri state scope nonce method challenge] kept)
        (let (a (app-by-client client))
          (cond
           ((not a) (plain 400 "Bad Request\n"))
           ((not (yes? (of "granted"))) (led-back uri "access_denied" "the request is denied" state))
           (else
            (let (code (in-transaction
                        (lambda ()
                          (let (g (or (grant-of (id-of u) a) (new-grant! (id-of u) a scope))) (and (string=? (text (hash-ref g 'scope)) scope) (begin (nonce! g nonce) (log-line "granted: " (hash-ref a 'name) " by " (hash-ref u 'name)) (new-code! g uri challenge method)))))))
              (if code (redirect (coded uri state code)) (led-back uri "server_error" "a grant exists with different scope" state))))))))))

;;; For programs, without cookies: /login/oauth/access_token, introspect, keys, userinfo

(def (oauth-call rq what)
  (let ((post? (equal? (rq-method rq) "POST")) (get? (member (rq-method rq) '("GET" "HEAD"))))
    (cond
     ((not (oauth-on?)) (plain 404 "Not found.\n"))
     ((equal? (rq-method rq) "OPTIONS") (no-method))
     ((string=? what "keys") (if get? (make-answer 200 '(("Content-Type" . "application/json")) (string->utf8 (string-append (go-json (go-map 'keys [(key->jwk (server-key))])) "\n"))) (no-method)))
     ((string=? what "access_token") (if post? (tokens! rq (sent rq)) (no-method)))
     ((string=? what "introspect") (if post? (introspect rq (sent rq)) (no-method)))
     ((or get? post?) (userinfo rq (if post? (sent rq) [])))
     (else (no-method)))))
(def (sent rq) (append (form rq) (rq-query rq)))
(def (refused error words) (answer-json 400 (vector "error" error "error_description" words)))
(def (tokens! rq f)
  (let* ((of (cut form-value f <>)) (h (string-trim (or (header rq "Authorization") ""))) (id (of "client_id")) (secret (of "client_secret")) (basic? (and (or (string=? id "") (string=? secret "")) (>= (string-length h) 6) (string=? (string-downcase (substring h 0 6)) "basic "))) (pair (and basic? (basic-pair h))))
    (cond
     ((and basic? (not pair)) (refused "invalid_request" "cannot parse basic auth header"))
     ((and pair (not (string=? id "")) (not (string=? id (car pair)))) (refused "invalid_request" "client_id in request body inconsistent with Authorization header"))
     ((and pair (not (string=? secret "")) (not (string=? secret (cdr pair)))) (refused "invalid_request" "client_secret in request body inconsistent with Authorization header"))
     (else
      (let* ((id (if pair (car pair) id)) (secret (if pair (cdr pair) secret)) (kind (of "grant_type")) (refresh? (string=? kind "refresh_token")) (a (app-by-client id)))
        (cond
         ((not (member kind '("refresh_token" "authorization_code"))) (refused "unsupported_grant_type" "Only refresh_token or authorization_code grant type is supported"))
         ((not a) (refused "invalid_client" (if refresh? (string-append "cannot load client with client id: " (go-quote id)) (string-append "cannot load client with client id: '" id "'"))))
         ((and (on? (hash-ref a 'confidential_client)) (not (secret-right? a secret))) (refused (if refresh? "invalid_client" "unauthorized_client") (if (string=? secret "") "invalid empty client secret" "invalid client secret")))
         (else (if refresh? (refresh! a secret (of "refresh_token")) (exchange! a secret of)))))))))
(def (client-key a secret) (if (symmetric? (signing-algorithm)) (make-key (signing-algorithm) (string->utf8 secret)) (server-key)))
;; whom a grant is for may have been shut out since
(def (made-tokens g a secret)
  (let (u (user-by-id (hash-ref g 'user_id)))
    (if (or (not u) (barred? u)) (refused "invalid_request" "cannot find user")
      (let (made (tokens-for! g (client-key a secret))) (if made (answer-json 200 (list->vector made)) (refused "invalid_grant" "cannot increase the grant counter"))))))
(def (refresh! a secret token)
  (let (p (token-grant token #f))
    (cond
     ((not p) (refused "unauthorized_client" "unable to parse refresh token"))
     ((not (eqv? 1 (hash-get (cdr p) "tt"))) (refused "unauthorized_client" "token is not a refresh token"))
     ((not (eqv? (hash-ref (car p) 'application_id) (id-of a))) (refused "invalid_grant" "refresh token was not issued to this client"))
     ((and (once-only?) (not (and (hash-get (cdr p) "cnt") (eqv? (hash-get (cdr p) "cnt") (hash-ref (car p) 'counter))))) (log-line "a refresh token was used twice: grant " (hash-ref (car p) 'id)) (refused "unauthorized_client" "token was already used"))
     (else (in-transaction (lambda () (made-tokens (car p) a secret)))))))
(def (exchange! a secret of)
  (let ((uri (of "redirect_uri")) (c (code-by (of "code"))))
    (cond
     ((and (not (string=? uri "")) (not (its-redirect? a uri))) (refused "unauthorized_client" "unexpected redirect URI"))
     ((not c) (refused "unauthorized_client" "client is not authorized"))
     ((not (proven? c (of "code_verifier"))) (refused "unauthorized_client" "failed PKCE code challenge"))
     ((and (not (string=? (text (hash-ref c 'redirect_uri)) "")) (not (string=? uri (hash-ref c 'redirect_uri)))) (refused "unauthorized_client" "redirect_uri does not match the authorization request"))
     (else
      (in-transaction
       (lambda ()
         (let (g (grant-by-id (hash-ref c 'grant_id)))
           (cond ((not g) (refused "unauthorized_client" "client is not authorized")) ((not (eqv? (hash-ref g 'application_id) (id-of a))) (refused "invalid_grant" "invalid grant"))
                 ((not (use-code! c)) (refused "invalid_request" "cannot proceed your request")) (else (made-tokens g a secret))))))))))
(def (introspect rq f)                      ; is this token good, and whose is it? Asked by an application with its secret
  (let* ((h (string-trim (or (header rq "Authorization") ""))) (pair (and (>= (string-length h) 6) (string=? (string-downcase (substring h 0 6)) "basic ") (basic-pair h))) (a (and pair (app-by-client (car pair)))))
    (if (not (and a (secret-right? a (cdr pair)))) (make-answer 401 '(("Content-Type" . "text/plain;charset=utf-8") ("WWW-Authenticate" . "Basic realm=\"\"")) (string->utf8 "no valid authorization"))
      (let* ((p (token-grant (form-value f "token") #f)) (g (and p (car p))) (its (and g (app-by-id (hash-ref g 'application_id)))) (u (and g (user-by-id (hash-ref g 'user_id)))))
        (if (not (and its (eqv? (id-of its) (id-of a)) u (not (barred? u)))) ; another application's is none (RFC 7662, 4)
          (answer-json 200 (vector "active" #f))
          (answer-json 200 (list->vector (append ["active" #t] (if (string=? (text (hash-ref g 'scope)) "") [] ["scope" (hash-ref g 'scope)]) ["username" (hash-ref u 'name) "iss" (issuer) "sub" (number->string (id-of u)) "aud" [(hash-ref its 'client_id)]]))))))))
(def (userinfo rq f)
  (let* ((h (string-trim (or (header rq "Authorization") ""))) (words (filter (lambda (w) (not (string=? w ""))) (string-split h #\space))) (kind (if (pair? words) (string-downcase (car words)) "")) (asked (lambda (n) (let (s (form-value f n)) (if (string=? s "") (query rq n) s))))
         (token (cond ((not (string=? (asked "token") "")) (asked "token")) ((not (string=? (asked "access_token") "")) (asked "access_token")) ((and (= (length words) 2) (member kind '("bearer" "token"))) (cadr words))
                      ((and (string=? kind "basic") (>= (string-length h) 6) (basic-pair h)) => (lambda (p) (if (member (cdr p) '("" "x-oauth-basic")) (car p) (cdr p)))) (else "")))
         (c (by-grant rq token)) (u (and c (call-user c))))
    (cond
     ((or (not u) (barred? u)) (make-answer 401 '(("Content-Type" . "text/plain;charset=utf-8") ("WWW-Authenticate" . "Bearer realm=\"\"")) (string->utf8 "no valid authorization")))
     ;; one given for something else, repositories say, tells nothing of the person
     ((not (or (has-scope? (call-scope c) #f "user") (granted? (car (token-grant token 0)) "openid"))) (make-answer 403 '(("Content-Type" . "text/plain;charset=utf-8")) (string->utf8 "this token needs the scope openid or read:user")))
     (else
      (let (groups (groups-of u (joined (call-scope c) " ")))
        (answer-json 200 (list->vector (append ["sub" (number->string (id-of u)) "name" (field (user-object u) 'DisplayName []) "preferred_username" (hash-ref u 'name) "email" (text (hash-ref u 'email)) "picture" (picture u)] (if (null? groups) [] ["groups" groups])))))))))
(def (well-known rq)                        ; /.well-known/openid-configuration
  (if (not (oauth-on?)) (make-answer 404 [] (u8vector))
    (begin (put! rq 'SigningAlg (signing-algorithm) 'Issuer (issuer)) (let (a (page rq 200 "user/auth/oidc_wellknown")) (make-answer 200 '(("Content-Type" . "application/json;charset=utf-8")) (answer-body a))))))

;;; The pages of applications: whose are they, the list's address, the template of one. Who calls has asked who it is

(def (apps-page! rq owner base one rest)
  (match rest
    ([id] (let (a (own-app owner id)) (if a (begin (put! rq 'Title "") (shown rq a base one)) (not-found rq))))
    (else (not-found rq))))
(def (own-app owner id) (let (a (app-by-id (whole id))) (and a (eqv? (or (hash-ref a 'uid) 0) owner) a)))
(def (shown rq a base one) (put! rq 'App (app-object a) 'FormActionPath (string-append base "/oauth2/" (number->string (id-of a)))) (page rq 200 one))
(def (uris-of s) (filter (lambda (l) (not (string=? l ""))) (map string-trim (string-split s #\newline))))
(def (app-fault f)                          ; => words, or #f
  (let (uris (uris-of (form-value f "redirect_uris")))
    (cond ((fault f (list (list "application_name" (tr-text "settings.oauth2_application_name") 255))) => values)
          ((or (null? uris) (> (length uris) 50) (not (andmap good-redirect? uris))) (string-append (tr-text "settings.oauth2_redirect_uris") (tr-text "form.url_error" (let (bad (filter (lambda (u) (not (good-redirect? u))) uris)) (if (pair? bad) (car bad) ""))))) (else #f))))
(def (apps-post! rq owner base one rest f)
  (def (of-form a) [(form-value f "application_name") (uris-of (form-value f "redirect_uris")) (yes? (form-value f "confidential_client"))])
  (match rest
    ([]
     (cond ((app-fault f) => (cut told rq base "error" <>))
           (else (let-values (((a secret) (in-transaction (lambda () (let* ((a (apply new-app! owner (of-form #f)))) (values a (new-secret! a)))))))
                   (log-line "application added: " (hash-ref a 'name)) (put! rq 'Flash (flash 'SuccessMsg (words "settings.create_oauth2_application_success")) 'ClientSecret secret) (shown rq a base one)))))
    ([id . what]
     (let (a (own-app owner id))
       (cond
        ((not a) (not-found rq))
        ((built-in? a) (told rq base "error" (words "settings.oauth2_application_locked")))
        (else
         (match what
           ([] (let (why (app-fault f)) (if why (begin (put! rq 'Flash (flash 'ErrorMsg why)) (shown rq a base one)) (begin (in-transaction (lambda () (apply change-app! a (of-form a)))) (told rq base "success" (words "settings.update_oauth2_application_success"))))))
           (["regenerate_secret"] (let (secret (in-transaction (lambda () (new-secret! a)))) (put! rq 'Flash (flash 'SuccessMsg (words "settings.update_oauth2_application_success")) 'ClientSecret secret) (shown rq a base one)))
           (["delete"] (in-transaction (lambda () (delete-app! a))) (log-line "application deleted: " (hash-ref a 'name)) (sent-on rq base "success" (words "settings.remove_oauth2_application_success")))
           (else (not-found rq)))))))))
;; one's own: /user/settings/applications/oauth2/…
(define-pages-below! "applications"
  (lambda (rq u names f)
    (let ((base "/user/settings/applications") (one "user/settings/applications_oauth2_edit"))
      (put! rq 'Title (tr-text "settings") 'PageIsSettingsApplications (and f #t))
      (match names
        ((? (lambda (_) (not (oauth-on?)))) (not-found rq))
        (["oauth2" _ "revoke" id] (if f (begin (in-transaction (lambda () (revoke! (whole id) (id-of u)))) (sent-on rq base "success" (words "settings.revoke_oauth2_grant_success"))) (not-found rq)))
        (["oauth2" . rest] (if f (apps-post! rq (id-of u) base one rest f) (apps-page! rq (id-of u) base one rest)))
        (else (not-found rq))))))
