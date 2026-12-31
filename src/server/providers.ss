;;; providers.ss: signing in through another service by OAuth2 or OpenID Connect: where somebody is sent, what is asked with what they bring back, and who
;;; the service says they are (services/auth/source/oauth2, github.com/markbates/goth). A SECURITY BOUNDARY: what comes back in somebody's browser
;;; counts only with the state this server gave the same browser, and once (provider-pages.ss looks at that).
;;; An identity token comes straight from the service's own address, so, as in goth, its signature isn't looked at, only for whom, by whom and until when.
;;; Not here: Twitter, which speaks the older OAuth 1.
(import "../text/lists" :std/error :std/encoding/base64 :std/encoding/hex :std/crypto/hmac (only-in :std/crypto/digest sha256) :std/net/uri :std/string/misc (only-in :std/encoding/json string->json JSONReadOptions)
        "../text/patterns" "../template/value" "settings" "helpers" "db" (only-in "model" on?) "sources" "outside" (only-in "webauthn" url-base64 url-bytes) (only-in "accounts" random-text))
(export kind-shown service-shown service-title services-offered kinds kind-named kind-name kind-title kind-urls kind-ends callback-address leading-address fetch-somebody check-discovery somebody make-somebody somebody? somebody-id somebody-nick somebody-name somebody-first somebody-last somebody-email somebody-picture somebody-about somebody-place somebody-raw somebody-access somebody-refresh somebody-until
        claim-values)

;; urls: ((AuthURL usual . needed?) …) that an administrator may change; ends: config => (values where-to-sign-in where-to-get-a-token); scopes: config => a list
(defstruct kind (name title urls ends scopes extra who) final: #t)
(defstruct somebody (id nick name first last email picture about place raw access refresh until) final: #t)

(def (at cfg k) (hash-ref cfg k ""))
(def (own-scopes cfg) (let (l (hash-get cfg "Scopes")) (if (list? l) (filter string? l) [])))
(def (or-else l usual) (if (null? l) usual l))
(def (address-in cfg k usual) (let* ((t (hash-get cfg "CustomURLMapping")) (v (and (hash-table? t) (hash-get t k)))) (if (and (string? v) (not (string=? v ""))) v usual)))
(def (new-kind name title urls auth token scopes who extra: (extra (lambda (cfg) [])))
  (make-kind name title urls (lambda (cfg) (values (address-in cfg "AuthURL" auth) (address-in cfg "TokenURL" token))) scopes extra who))

;;; What they say of somebody. of: "name" or "a.b.c" => a text, "" when there is none

(def (reader raw)
  (lambda (path) (let loop ((v raw) (l (string-split path #\.))) (cond ((null? l) (cond ((string? v) v) ((exact-integer? v) (number->string v)) (else ""))) ((hash-table? v) (loop (hash-get v (car l)) (cdr l))) (else "")))))
(def (or-text a b) (if (string=? a "") b a))
(def (bearer token) [(cons "Authorization" (string-append "Bearer " token)) '("Accept" . "application/json")])
(def (json-at url headers body: (body #f))
  (let (a (ask-outside url headers: (cons '("User-Agent" . "Forgerbil") headers) body: body))
    (unless (eqv? 200 (car a)) (error (string-append "the service answers " (number->string (car a)) " when asked who this is")))
    (or (with-catch false (lambda () (string->json (cdr a) (JSONReadOptions object-as-hash: #t)))) (error "the service's answer isn't JSON"))))
(def (table-at url headers body: (body #f)) (let (t (json-at url headers body: body)) (if (hash-table? t) t (error "the service's answer isn't an object"))))
;; t: the answer with the token; keys: which of its fields say what
(def (made t raw . keys)
  (let* ((of (reader raw)) (get (lambda (k) (let (p (memq k keys)) (cond ((not p) "") ((procedure? (cadr p)) ((cadr p) of)) (else (of (cadr p))))))) (id (get 'id)))
    (make-somebody id (get 'nick) (get 'name) (get 'first) (get 'last) (get 'email) (get 'picture) (get 'about) (get 'place) raw (hash-ref t "access_token") (let (r (hash-get t "refresh_token")) (if (string? r) r "")) (until-of t))))
(def (until-of t) (let* ((n (hash-get t "expires_in")) (n (if (string? n) (string->number n) n))) (and (real? n) (> n 0) (+ (current-seconds) (inexact->exact (floor n))))))
(def (by-header url . keys) (lambda (cfg t) (apply made t (table-at (if (procedure? url) (url cfg) url) (bearer (hash-ref t "access_token"))) keys)))
(def (by-address url . keys) (lambda (cfg t) (apply made t (table-at (string-append (if (procedure? url) (url cfg) url) "?access_token=" (query-escape (hash-ref t "access_token"))) []) keys)))
(def (profile usual) (lambda (cfg) (address-in cfg "ProfileURL" usual)))
(def (list-of cfg url token key) (let (v (json-at url (bearer token))) (let (l (if key (and (hash-table? v) (hash-get v key)) v)) (if (list? l) (filter hash-table? l) []))))
(def (with-email s email) (make-somebody (somebody-id s) (somebody-nick s) (somebody-name s) (somebody-first s) (somebody-last s) email (somebody-picture s) (somebody-about s) (somebody-place s) (somebody-raw s) (somebody-access s) (somebody-refresh s) (somebody-until s)))
(def (auto-registers?) (setting-on? "oauth2_client.ENABLE_AUTO_REGISTRATION" #f))

;; To join an account that is here already only the service's primary and checked address counts: the one shown in the profile needn't be either
(def vouched-key "forgerbil.vouched")
(def (from-github cfg t)
  (let* ((s ((by-header (profile "https://api.github.com/user") 'id "id" 'nick "login" 'name "name" 'email "email" 'picture "avatar_url" 'about "bio" 'place "location") cfg t))
         (public (somebody-email s)) (joins? (string=? (string-downcase (setting "oauth2_client.ACCOUNT_LINKING" "login")) "auto")))
    (hash-remove! (somebody-raw s) vouched-key)
    (if (or (not (find (cut member <> '("user" "user:email")) (github-scopes cfg))) (and (not (string=? public "")) (not joins?))) s
      (let (e (find (lambda (e) (and (eq? #t (hash-get e "primary")) (eq? #t (hash-get e "verified")) (string? (hash-get e "email")))) (list-of cfg (address-in cfg "EmailURL" "https://api.github.com/user/emails") (somebody-access s) #f)))
        (cond (e (hash-put! (somebody-raw s) vouched-key (hash-ref e "email")) (with-email s (hash-ref e "email")))
              ((string=? public "") (error "The user does not have a verified, primary email address on GitHub"))
              (else s))))))
(def (github-scopes cfg) (append (own-scopes cfg) (if (auto-registers?) ["user:email"] [])))
(def (from-bitbucket cfg t)
  (let* ((s ((by-header "https://api.bitbucket.org/2.0/user" 'id "uuid" 'nick "username" 'name "display_name" 'picture "links.avatar.href" 'place "location") cfg t))
         (e (find (lambda (e) (and (eq? #t (hash-get e "is_primary")) (eq? #t (hash-get e "is_confirmed")) (string? (hash-get e "email")))) (list-of cfg "https://api.bitbucket.org/2.0/user/emails" (somebody-access s) "values"))))
    (unless e (error "Bitbucket did not return any confirmed, primary email address")) (with-email s (hash-ref e "email"))))
(def (from-facebook cfg t)
  (let (token (hash-ref t "access_token"))
    (made t (table-at (string-append "https://graph.facebook.com/me?fields=email,first_name,last_name,link,about,id,name,picture,location&access_token=" (query-escape token) "&appsecret_proof=" (hex-encode (hmac-sha256 (string->utf8 (at cfg "ClientSecret")) (string->utf8 token)))) [])
          'id "id" 'nick "name" 'name "name" 'first "first_name" 'last "last_name" 'email "email" 'picture "picture.data.url" 'about "about" 'place "location.name")))
(def (from-dropbox cfg t)
  (made t (table-at "https://api.dropbox.com/2/users/get_current_account" (bearer (hash-ref t "access_token")) body: "")
        'id "account_id" 'nick "email" 'name (lambda (of) (string-trim (string-append (of "name.given_name") " " (of "name.surname")))) 'first "name.given_name" 'last "name.surname" 'email "email" 'picture "profile_photo_url" 'about "name.display_name" 'place "country"))
(def (from-discord cfg t)
  ((by-header "https://discord.com/api/users/@me" 'id "id" 'name "username" 'email "email" 'picture (lambda (of) (let (a (of "avatar")) (if (string=? a "") "" (string-append "https://media.discordapp.net/avatars/" (of "id") "/" a (if (string-prefix? "a_" a) ".gif" ".jpg")))))) cfg t))
(def (from-yandex cfg t)
  (made t (table-at "https://login.yandex.ru/info" [(cons "Authorization" (string-append "OAuth " (hash-ref t "access_token")))])
        'id "id" 'nick "login" 'name "real_name" 'first "first_name" 'last "last_name" 'email "default_email" 'picture (lambda (of) (let (a (of "default_avatar_id")) (if (string=? a "") "" (string-append "https://avatars.yandex.net/get-yapic/" a "/islands-200"))))))
(def graph "https://graph.microsoft.com/v1.0/")
(def (tenant cfg) (address-in cfg "Tenant" "organizations"))
(def (instance cfg) (string-append (rx-replace "/$" (address-in cfg "AuthURL" "https://mastodon.social/") "") "/"))

;;; OpenID Connect: the service itself says where everything is

(def (discovered cfg)
  (let loop ((url (at cfg "OpenIDConnectAutoDiscoveryURL")) (left 5))
    (let* ((a (ask-outside* url)) (to (and (memv (car a) '(301 302 303 307 308)) (cddr a))))
      (cond ((and to (> left 0) (rx-find "^https?://" to)) (loop to (- left 1))) ((not (<= 200 (car a) 299)) (error (string-append "Non-success code for Discovery URL: " (number->string (car a)))))
            (else (let (t (with-catch false (lambda () (string->json (cadr a) (JSONReadOptions object-as-hash: #t))))) (unless (hash-table? t) (error "what is at the discovery address isn't JSON")) t))))))
(def (check-discovery cfg) (with-catch (lambda (e) (if (Error? e) (Error-message e) (call-with-output-string (cut display-exception e <>)))) (lambda () (discovered cfg) #f)))
(def (openid-scopes cfg) (let (l (or-else (filter (lambda (s) (not (string=? s ""))) (string-split (setting "oauth2_client.OPENID_CONNECT_SCOPES" "") #\space)) (own-scopes cfg))) (if (member "openid" l) l (append l ["openid"]))))
(def (from-openid cfg t)
  (let* ((there (discovered cfg)) (of (reader there)) (token (hash-get t "id_token")) (parts (if (string? token) (string-split token #\.) [])) (claims (and (= 3 (length parts)) (with-catch false (lambda () (string->json (utf8->string (url-bytes (cadr parts))) (JSONReadOptions object-as-hash: #t)))))))
    (unless (hash-table? claims) (error "cannot get user information without id_token"))
    (let (aud (hash-get claims "aud")) (unless (or (equal? aud (at cfg "ClientID")) (and (list? aud) (member (at cfg "ClientID") aud))) (error "audience in token does not match client key")))
    (unless (equal? (hash-get claims "iss") (of "issuer")) (error "issuer in token does not match issuer in OpenIDConfig discovery"))
    (let (exp (hash-get claims "exp")) (unless (and (real? exp) (> (+ exp 10) (current-seconds))) (error "user info JWT token is expired")))
    (let ((sub (hash-get claims "sub")) (at-user (of "userinfo_endpoint")))
      (unless (and (string? sub) (not (string=? sub ""))) (error "the token doesn't say whose it is"))
      (unless (string=? at-user "")
        (let (more (table-at at-user (bearer (hash-ref t "access_token"))))
          (unless (equal? sub (hash-get more "sub")) (error "userinfo 'sub' claim did not match id_token 'sub' claim"))
          (hash-for-each (lambda (k v) (hash-put! claims k v)) more))))
    (made t claims 'id "sub" 'nick (lambda (of) (or-text (of "nickname") (of "preferred_username"))) 'name "name" 'first "given_name" 'last "family_name" 'email "email" 'picture "picture" 'place "address")))

;;; All of them, by name

(def kinds
  [(new-kind "azuread" "Azure AD" [] "https://login.microsoftonline.com/common/oauth2/authorize" "https://login.microsoftonline.com/common/oauth2/token" (lambda (cfg) (or-else (own-scopes cfg) ["user_impersonation"]))
             (by-header "https://graph.windows.net/me?api-version=1.6" 'id "userPrincipalName" 'nick "name" 'name "name" 'first "givenName" 'last "surname" 'email "mail" 'place "usageLocation") extra: (lambda (_) [["resource" "https://graph.windows.net/"]]))
   (make-kind "azureadv2" "Azure AD v2" '(("Tenant" "organizations" . #t)) (lambda (cfg) (let (base (string-append "https://login.microsoftonline.com/" (tenant cfg) "/oauth2/v2.0/")) (values (string-append base "authorize") (string-append base "token")))) (lambda (cfg) (or-else (own-scopes cfg) ["openid" "profile" "email" "User.Read"])) (lambda (_) [])
              (by-header (string-append graph "me") 'id "id" 'nick "displayName" 'name "displayName" 'first "givenName" 'last "surname" 'email "mail" 'picture (lambda (of) (string-append graph "users/" (of "id") "/photo/$value")) 'place "officeLocation"))
   (new-kind "bitbucket" "Bitbucket" [] "https://bitbucket.org/site/oauth2/authorize" "https://bitbucket.org/site/oauth2/access_token" (lambda (cfg) (cons "account" (own-scopes cfg))) from-bitbucket)
   (new-kind "discord" "Discord" [] "https://discord.com/api/oauth2/authorize" "https://discord.com/api/oauth2/token" (lambda (cfg) (cons* "identify" "email" (own-scopes cfg))) from-discord extra: (lambda (_) [["access_type" "online"] ["prompt" "none"]]))
   (new-kind "dropbox" "Dropbox" [] "https://www.dropbox.com/oauth2/authorize" "https://api.dropbox.com/oauth2/token" (lambda (_) []) from-dropbox)
   (new-kind "facebook" "Facebook" [] "https://www.facebook.com/dialog/oauth" "https://graph.facebook.com/oauth/access_token" (lambda (cfg) (cons "email" (filter (lambda (s) (not (string=? s "email"))) (own-scopes cfg)))) from-facebook)
   (new-kind "gitea" "Gitea" '(("AuthURL" "https://gitea.com/login/oauth/authorize" . #t) ("TokenURL" "https://gitea.com/login/oauth/access_token" . #t) ("ProfileURL" "https://gitea.com/api/v1/user" . #t)) "https://gitea.com/login/oauth/authorize" "https://gitea.com/login/oauth/access_token" own-scopes
             (by-address (profile "https://gitea.com/api/v1/user") 'id "id" 'nick "login" 'name "full_name" 'email "email" 'picture "avatar_url"))
   (new-kind "github" "GitHub" '(("AuthURL" "https://github.com/login/oauth/authorize" . #f) ("TokenURL" "https://github.com/login/oauth/access_token" . #f) ("ProfileURL" "https://api.github.com/user" . #f) ("EmailURL" "https://api.github.com/user/emails" . #f))
             "https://github.com/login/oauth/authorize" "https://github.com/login/oauth/access_token" github-scopes from-github)
   (new-kind "gitlab" "GitLab" '(("AuthURL" "https://gitlab.com/oauth/authorize" . #f) ("TokenURL" "https://gitlab.com/oauth/token" . #f) ("ProfileURL" "https://gitlab.com/api/v3/user" . #f)) "https://gitlab.com/oauth/authorize" "https://gitlab.com/oauth/token" (lambda (cfg) (append (own-scopes cfg) ["read_user"]))
             (by-address (profile "https://gitlab.com/api/v3/user") 'id "id" 'nick "username" 'name "name" 'email "email" 'picture "avatar_url"))
   (new-kind "gplus" "Google" [] "https://accounts.google.com/o/oauth2/auth" "https://oauth2.googleapis.com/token" (lambda (cfg) (append ["email"] (own-scopes cfg) (if (or (auto-registers?) (setting-on? "oauth2_client.UPDATE_AVATAR" #f)) ["profile"] [])))
             (by-address "https://www.googleapis.com/oauth2/v2/userinfo" 'id "id" 'nick "name" 'name "name" 'first "given_name" 'last "family_name" 'email "email" 'picture "picture") extra: (lambda (_) [["access_type" "offline"]]))
   (make-kind "mastodon" "Mastodon" '(("AuthURL" "https://mastodon.social/" . #t)) (lambda (cfg) (values (string-append (instance cfg) "oauth/authorize") (string-append (instance cfg) "oauth/token"))) own-scopes (lambda (_) [])
              (by-header (lambda (cfg) (string-append (instance cfg) "api/v1/accounts/verify_credentials")) 'id "id" 'nick "username" 'name (lambda (of) (or-text (of "display_name") (of "username"))) 'picture "avatar"))
   (new-kind "microsoftonline" "Microsoft Online" [] "https://login.microsoftonline.com/common/oauth2/v2.0/authorize" "https://login.microsoftonline.com/common/oauth2/v2.0/token" (lambda (cfg) (or-else (own-scopes cfg) ["openid" "offline_access" "user.read"]))
             (by-header (string-append graph "me") 'id "id" 'nick "displayName" 'name "displayName" 'first "givenName" 'last "surname" 'email (lambda (of) (or-text (of "mail") (of "userPrincipalName")))))
   (new-kind "nextcloud" "Nextcloud" '(("AuthURL" "https://<own-server>/apps/oauth2/authorize" . #t) ("TokenURL" "https://<own-server>/apps/oauth2/api/v1/token" . #t) ("ProfileURL" "https://<own-server>/ocs/v2.php/cloud/user?format=json" . #t)) "https://<own-server>/apps/oauth2/authorize" "https://<own-server>/apps/oauth2/api/v1/token" own-scopes
             (by-header (profile "https://<own-server>/ocs/v2.php/cloud/user?format=json") 'id "ocs.data.id" 'name "ocs.data.display-name" 'email "ocs.data.email" 'place "ocs.data.address"))
   (make-kind "openidConnect" "OpenID Connect" [] (lambda (cfg) (let (of (reader (discovered cfg))) (values (of "authorization_endpoint") (of "token_endpoint")))) openid-scopes (lambda (_) []) from-openid)
   (new-kind "yandex" "Yandex" [] "https://oauth.yandex.ru/authorize" "https://oauth.yandex.com/token" (lambda (cfg) (append ["login:email" "login:info" "login:avatar"] (own-scopes cfg))) from-yandex)])
(def (kind-named name) (find (lambda (k) (string=? (kind-name k) name)) kinds))
(def (kind-of cfg) (or (kind-named (at cfg "Provider")) (error (string-append "this service isn't known here: " (at cfg "Provider")))))

;;; There and back

(def (callback-address name) (string-append (app-url) "user/oauth2/" (path-escape name) "/callback"))
(def (query-of pairs) (joined (map (lambda (p) (string-append (query-escape (car p)) "=" (query-escape (cadr p)))) pairs) "&"))
(def (by-name pairs) (list-sort (lambda (a b) (string<? (car a) (car b))) pairs))
;; where somebody is sent; verifier: a secret of which the service gets the hash now, and itself when it is asked for a token
(def (leading-address name cfg state verifier prompt)
  (let*-values (((k) (kind-of cfg)) ((auth _) ((kind-ends k) cfg)) ((scopes) ((kind-scopes k) cfg)))
    (unless (rx-find "^https?://[^/?#]" auth) (error "the service doesn't say where to sign in"))
    (string-append auth (if (string-index auth #\?) "&" "?")
                   (query-of (by-name (append [["client_id" (at cfg "ClientID")] ["redirect_uri" (callback-address name)] ["response_type" "code"] ["state" state]] (if (null? scopes) [] [["scope" (joined scopes " ")]]) ((kind-extra k) cfg))))
                   (if (takes-verifier? cfg) (string-append "&" (query-of [["code_challenge" (url-base64 (sha256 (string->utf8 verifier)))] ["code_challenge_method" "S256"]])) "") (if (string=? prompt "") "" (string-append "&prompt=" (query-escape prompt))))))
(def (takes-verifier? cfg) (string=? (at cfg "Provider") "openidConnect"))
;; code: what they brought back. => somebody; raises when the service doesn't answer as it should
(def (fetch-somebody name cfg code verifier)
  (let*-values (((k) (kind-of cfg)) ((_ url) ((kind-ends k) cfg)))
    (let* ((sent (append [["grant_type" "authorization_code"] ["code" code] ["redirect_uri" (callback-address name)]] (if (takes-verifier? cfg) [["code_verifier" verifier]] []))) (type '("Content-Type" . "application/x-www-form-urlencoded")) (json '("Accept" . "application/json"))
           (basic (cons "Authorization" (string-append "Basic " (base64-encode (string->utf8 (string-append (query-escape (at cfg "ClientID")) ":" (query-escape (at cfg "ClientSecret")))))))) (ok? (lambda (a) (<= 200 (car a) 299)))
           (first (ask-outside url headers: [basic type json] body: (query-of (by-name sent)))) (t (and (ok? first) (token-in (cdr first))))
           (t (or t (let (a (ask-outside url headers: [type json] body: (query-of (by-name (append [["client_id" (at cfg "ClientID")] ["client_secret" (at cfg "ClientSecret")]] sent))))) (or (and (ok? a) (token-in (cdr a))) (error (string-append "the service gives no token: " (why-not (cdr a)) " (" (number->string (car a)) ")"))))))
           (s ((kind-who k) cfg t)))
      (when (string=? (somebody-id s) "") (error "the service doesn't say who this is"))
      s)))
(def (table-in s) (let (t (if (rx-find "^\\s*\\{" s) (with-catch false (lambda () (string->json s (JSONReadOptions object-as-hash: #t)))) (let (t (make-hash-table-string)) (with-catch void (lambda () (for-each (lambda (p) (hash-put! t (car p) (or (cdr p) ""))) (form-url-decode s)))) t))) (if (hash-table? t) t (hash))))
(def (token-in s) (let* ((t (table-in s)) (a (hash-get t "access_token"))) (and (string? a) (not (string=? a "")) (rx-find "^[!-~]+$" a) t)))
(def (why-not s) (let* ((t (table-in s)) (of (lambda (k) (let (v (hash-get t k)) (if (string? v) (short v) ""))))) (string-trim (string-append (of "error") " " (of "error_description")))))
(def (short s) (if (> (string-length s) 200) (substring s 0 200) s))

;; a claim that is a list, or names with commas between
(def (claim-values raw name)
  (let (v (and (hash-table? raw) (not (string=? name "")) (hash-get raw name)))
    (cond ((list? v) (filter-map (lambda (x) (cond ((string? x) x) ((number? x) (number->string x)) (else #f))) v)) ((string? v) (string-split v #\,)) ((number? v) [(number->string v)]) ((boolean? v) (if v ["true"] [])) (else []))))

;;; For the pages: as the templates know them

(def (picture-of k size) (svg (cond ((string=? (kind-name k) "gplus") "gitea-google") ((string=? (kind-name k) "github") "octicon-mark-github") ((string=? (kind-name k) "openidConnect") "gitea-openid") (else (string-append "gitea-" (string-downcase (kind-name k))))) size "tw-mr-2"))
(def (kind-shown k)
  (let* ((urls (kind-urls k)) (attribute (lambda (name) (let (u (assoc name urls)) (if u (new-object 'Attribute 'Value (cadr u) 'Available #t 'Required (cddr u)) (new-object 'Attribute 'Value "" 'Available #f 'Required #f))))))
    (new-object 'Provider 'Name (kind-name k) 'DisplayName (kind-title k) 'IconHTML (lambda (size) (picture-of k size)) 'CanProvideSSHKeys (string=? (kind-name k) "openidConnect")
      'CustomURLSettings (and (pair? urls) (apply new-object 'CustomURLSettings 'Required (and (ormap cddr urls) #t) (append-all (map (lambda (n) [(string->symbol n) (attribute n)]) '("AuthURL" "TokenURL" "ProfileURL" "EmailURL" "Tenant"))))))))
(def (service-title s) (let (k (kind-named (at (config-of s) "Provider"))) (if k (kind-title k) "")))
;; a source of this server; #f: of a service that isn't known here
(def (service-shown s)
  (let* ((cfg (config-of s)) (k (kind-named (at cfg "Provider"))) (name (hash-ref s 'name)) (icon (at cfg "IconURL")))
    (and k (new-object 'Provider 'Name (kind-name k) 'DisplayName name 'IconHTML
             (lambda (size) (if (string=? icon "") (picture-of k size) (let (n (number->string size)) (html (string-append "<img class=\"tw-object-contain tw-mr-2\" width=\"" n "\" height=\"" n "\" src=\"" (html-text icon) "\" alt=\"" (html-text name) "\">")))))))))
(def (services-offered) (list-sort (lambda (a b) (string<? (field a 'Name []) (field b 'Name []))) (filter-map (lambda (s) (and (on? (hash-ref s 'is_active)) (service-shown s))) (sources-of-type 6))))
