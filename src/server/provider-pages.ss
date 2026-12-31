;;; provider-pages.ss: signing in through another service: there and back, a new account for who comes the first time, linking them to one they have
;;; (routers/web/auth/oauth.go, linkaccount.go, services/externalaccount). A SECURITY BOUNDARY: what a browser brings back counts only with the state this
;;; server gave the same browser within a quarter of an hour, once, and for the service it was sent to; who somebody is comes from the service itself.
;;; Unlike Forgejo: a service's tokens aren't kept; a name that can't be one here is asked for (500 there); somebody else's account that is linked already is said;
;;; an organisation is never taken for a person by its name; pictures come from the outside or the service's own host only.
(import "../text/lists" :std/error :std/string/misc
        "../text/patterns" "../template/value" "settings" "locale" "helpers" "db" "model" "web" "page" "accounts" "captcha" "sources" "providers" (only-in "mail" mail-confirmed?) (only-in "hook-sender" fetch-outside parts-of) (only-in "orgs" refusal? refusal-words) (only-in "issue-forms" yes?) (only-in "issue-write" id-of insert!)
        (only-in "settings-pages" told) "signing")
(export linking-names linking-page to-service from-service accents-off)

(def (oauth-setting name usual) (setting (string-append "oauth2_client." name) usual))
(def (at cfg k) (let (v (hash-get cfg k)) (if (string? v) v "")))
(def (why e) (cond ((refusal? e) (plain-of (refusal-words e))) ((Error? e) (Error-message e)) (else (call-with-output-string (cut display-exception e <>)))))
(def (plain-of w) (if (string? w) w (go-text w)))
(def (back-to-login rq key) (told rq "/user/login" "error" (words key)))

;;; There

(def (to-service rq name)
  (let* ((s (active-provider name)) (prompt (query rq "prompt")) (prompt (if (rx-find "^[a-z_ ]{1,40}$" prompt) prompt "")))
    (if (not s) (not-found rq)
      (let ((state (random-text 43)) (verifier (random-text 64)))
        (wanted! rq)
        (let (to (with-catch (lambda (e) (log-line "error: the service " name " can't be asked: " (why e)) #f) (lambda () (leading-address name (config-of s) state verifier prompt))))
          (if (not to) (back-to-login rq "auth.oauth.signin.error")
            (let (token (if (rq-user rq) (rq-session rq) (let (t (new-token)) (set-cookie! rq (session-cookie) t #f) t)))
              (keep-for! token 'going (vector name state verifier (string=? prompt "none")))
              (make-answer 307 (list (cons "Location" to) '("Cache-Control" . "no-store") '("Referrer-Policy" . "no-referrer")) (u8vector)))))))))

;;; And back

(def silent-refusals '("login_required" "interaction_required" "consent_required" "account_selection_required"))
(def (from-service rq name)
  (let* ((s (active-provider name)) (going (take-kept! (rq-session rq) 'going)) (ours? (and going (string=? (vector-ref going 0) name) (same-text? (query rq "state") (vector-ref going 1)))) (fault (query rq "error")))
    (cond
     ((not s) (not-found rq))
     ((not (string=? fault ""))
      (cond ((and going (vector-ref going 3) (member fault silent-refusals)) (redirect (string-append "/user/oauth2/" (path-escape name))))
            (else (log-line "the service " name " sends somebody back: " (short fault))
                  (back-to-login rq (cond ((string=? fault "access_denied") "auth.oauth.signin.error.access_denied") ((string=? fault "temporarily_unavailable") "auth.oauth.signin.error.temporarily_unavailable") (else "auth.oauth.signin.error"))))))
     ((or (not ours?) (string=? (query rq "code") "")) (log-line "somebody comes back from the service " name " without having been sent there from here") (back-to-login rq "auth.oauth.signin.error"))
     (else
      (let* ((cfg (config-of s)) (p (with-catch (lambda (e) (log-line "error: the service " name ": " (why e)) #f) (lambda () (checked (fetch-somebody name cfg (query rq "code") (vector-ref going 2)))))))
        (cond ((not p) (back-to-login rq "auth.oauth.signin.error")) ((not (may-enter? cfg p)) (log-line "the service " name " knows somebody who may not come in: " (somebody-id p)) (shut-out rq))
              (else (arrived rq s cfg p))))))))
(def (short s) (list->string (filter (lambda (c) (char<=? #\space c #\~)) (string->list (if (> (string-length s) 80) (substring s 0 80) s)))))
(def (same-text? a b) (and (= (string-length a) (string-length b)) (string=? a b)))
;; what a service says goes into the database: no NUL, nothing longer than its columns
(def (checked p)
  (let (clean (lambda (s) (let (s (list->string (filter (lambda (c) (not (char=? c #\nul))) (string->list s)))) (if (> (string-length s) 255) (substring s 0 255) s))))
    (unless (and (<= (string-length (somebody-id p)) 255) (string=? (clean (somebody-id p)) (somebody-id p))) (error "the service gives somebody a number that can't be one"))
    (make-somebody (somebody-id p) (clean (somebody-nick p)) (clean (somebody-name p)) (clean (somebody-first p)) (clean (somebody-last p)) (clean (string-trim (somebody-email p))) (clean (somebody-picture p)) (clean (somebody-about p)) (clean (somebody-place p)) (somebody-raw p) "" "" #f)))
(def (may-enter? cfg p)                     ; the source may want a claim, or a value of it
  (let ((name (at cfg "RequiredClaimName")) (wanted (at cfg "RequiredClaimValue")))
    (or (string=? name "") (and (hash-key? (somebody-raw p) name) (or (string=? wanted "") (and (member wanted (claim-values (somebody-raw p) name)) #t))))))

(def (whose s p)                            ; => the account that is theirs, or #f
  (or (row "SELECT * FROM user WHERE login_type = 6 AND login_source = ? AND login_name = ? AND type = 0" (id-of s) (somebody-id p))
      (let (id (value "SELECT user_id FROM external_login_user WHERE external_id = ? AND login_source_id = ?" (somebody-id p) (id-of s))) (and id (user-by-id id)))))
(def (arrived rq s cfg p)
  (let (u (whose s p))
    (cond
     (u (come-in rq s cfg u p))
     ((rq-user rq) => (lambda (me) (link! me s p) (log-line (hash-ref me 'name) " is linked to an account of the service " (hash-ref s 'name)) (redirect "/user/settings/security")))
     ((and (auto?) (not (only-inside?)) (enough? p)) (new-account rq s cfg p))
     (else (ask-which rq s p)))))
(def (auto?) (setting-on? "oauth2_client.ENABLE_AUTO_REGISTRATION" #f))
(def (only-inside?) (setting-on? "service.ALLOW_ONLY_INTERNAL_REGISTRATION" #f))
(def (enough? p) (and (address? (somebody-email p)) (not (string=? (their-name p) ""))))

;; what the source's fields make of the groups a service names
(def (groups-in cfg p key) (claim-values (somebody-raw p) (at cfg key)))
(def (flag-by cfg p key) (let (group (at cfg key)) (if (string=? group "") 'unsaid (and (member group (groups-in cfg p "GroupClaimName")) #t))))
(def (as-the-service-says! s cfg u p)
  (flags-say! s u (flag-by cfg p "AdminGroup") (flag-by cfg p "RestrictedGroup"))
  (when (or (set? (at cfg "GroupTeamMap")) (hash-ref cfg "GroupTeamMapRemoval") (set? (at cfg "DynGroupMaps")) (hash-ref cfg "DynGroupMapsRemoval"))
    (carefully s (lambda () (teams-by-groups! u (groups-in cfg p "GroupClaimName") (at cfg "GroupTeamMap") (hash-ref cfg "GroupTeamMapRemoval") (at cfg "DynGroupMaps") (hash-ref cfg "DynGroupMapsRemoval")))))
  (when (or (set? (at cfg "QuotaGroupMap")) (hash-ref cfg "QuotaGroupMapRemoval"))
    (carefully s (lambda () (quota-by-groups! u (groups-in cfg p "QuotaGroupClaimName") (at cfg "QuotaGroupMap") (hash-ref cfg "QuotaGroupMapRemoval"))))))
(def (their-picture! cfg u p)
  (let (url (somebody-picture p))
    (when (and (setting-on? "oauth2_client.UPDATE_AVATAR" #f) (parts-of url))
      (with-catch (lambda (e) (log-line "a picture of " (hash-ref u 'name) " doesn't come: " (why e)))
        (lambda () (let-values (((status bytes) (fetch-outside url (cons "external" (hosts-of cfg))))) (when (and (eqv? status 200) (< 0 (u8vector-length bytes) 1048576)) (take-picture! u bytes))))))))
(def (hosts-of cfg)                         ; the service's own, as the administrator wrote it
  (let* ((t (hash-get cfg "CustomURLMapping")) (l (cons (at cfg "OpenIDConnectAutoDiscoveryURL") (if (hash-table? t) (map (cut at t <>) '("AuthURL" "ProfileURL")) [])))) (filter-map (lambda (url) (let (h (parts-of url)) (and h (not (rx-find "[*?\\[{]" (car h))) (string-downcase (car h))))) l)))
(def (come-in rq s cfg u p)
  (if (on? (hash-ref u 'prohibit_login)) (shut-out rq)
    (begin
      (their-picture! cfg u p)
      (let (field (at cfg "AttributeSSHPublicKey"))
        (when (set? field) (let (keys (hash-get (somebody-raw p) field)) (when (and (list? keys) (andmap string? keys)) (sync-keys! s u keys)))))
      (as-the-service-says! s cfg u p) (note-again! u s p)
      (sign-in! rq (user-by-id (id-of u)) factor?: (and (second-factor? u) (not (hash-ref cfg "SkipLocalTwoFA" #f))) then: (lambda (rq u) (remember-service! rq u (id-of s)))))))

;;; Linked accounts

;; JSON as it was read => as Go writes a map: its names in order
(def (in-order v)
  (cond ((hash-table? v) (list->vector (append-all (map (lambda (k) [k (in-order (hash-ref v k))]) (list-sort string<? (hash-keys v)))))) ((list? v) (map in-order v)) (else v)))
(def (fields-of p s)
  (let (of (lambda (f) (f p))) ['raw_data (go-json (in-order (somebody-raw p))) 'provider (hash-ref s 'name) 'email (of somebody-email) 'name (of somebody-name) 'first_name (of somebody-first) 'last_name (of somebody-last) 'nick_name (of somebody-nick) 'description (of somebody-about) 'avatar_url (of somebody-picture) 'location (of somebody-place)]))
(def (note-again! u s p)                    ; what the service says of them now, if they are linked
  (let (l (fields-of p s))
    (apply run! (string-append "UPDATE external_login_user SET " (joined (names-in l) ", ") " WHERE external_id = ? AND login_source_id = ? AND user_id = ?") (append (values-in l) [(somebody-id p) (id-of s) (id-of u)]))))
(def (names-in l) (if (null? l) [] (cons (string-append (symbol->string (car l)) " = ?") (names-in (cddr l)))))
(def (values-in l) (if (null? l) [] (cons (cadr l) (values-in (cddr l)))))
(def services-brought-from '(("github" . 2) ("gitea" . 3) ("gitlab" . 4) ("gogs" . 5) ("gitbucket" . 7) ("forgejo" . 9))) ; nobody signs in by OneDev, Codebase, Pagure or Bitbucket: a source that is only called so says nothing of their numbers
;; => #t, or #f: they are somebody else's here
(def (link! u s p)
  (in-transaction
   (lambda ()
     (let (has (value "SELECT user_id FROM external_login_user WHERE external_id = ? AND login_source_id = ?" (somebody-id p) (id-of s)))
       (cond
        ((and has (not (eqv? has (id-of u)))) #f) (has #t)
        (else
         (apply run-insert! (append ['external_id (somebody-id p) 'user_id (id-of u) 'login_source_id (id-of s)] (fields-of p s) ['access_token "" 'access_token_secret "" 'refresh_token ""]))
         ;; what they did there, in repositories brought here from there, is theirs now
         (let (kind (assoc (string-downcase (hash-ref s 'name)) services-brought-from))
           (when (and kind (rx-find "^[0-9]{1,18}$" (somebody-id p))) (theirs-now! s (cdr kind) (string->number (somebody-id p)) (id-of u))))
         #t))))))
(def (run-insert! . l) (let (names (let loop ((l l)) (if (null? l) [] (cons (symbol->string (car l)) (loop (cddr l)))))) (apply run! (string-append "INSERT INTO external_login_user (" (joined names ", ") ") VALUES (" (joined (map (lambda (_) "?") names) ", ") ")") (values-in l)))) ; no id of its own to give back
;; only what came from that very service, not from another of its kind: anybody can have a GitLab in which they are number 1
(def (theirs-now! s kind id uid)
  (let* ((cfg (config-of s)) (known (kind-named (at cfg "Provider"))) (auth (cond ((string=? (at cfg "Provider") "openidConnect") (at cfg "OpenIDConnectAutoDiscoveryURL")) (known (let-values (((auth _) ((kind-ends known) cfg))) auth)) (else ""))))
    (for-each
     (lambda (r) (let ((base (service-of (text (hash-ref r 'original_url)) kind)) (repo (id-of r))) (when (and base (string? auth) (string-prefix? (string-append base "/") auth)) (theirs-in! repo id uid))))
     (rows "SELECT id, original_url FROM repository WHERE original_service_type = ? AND original_url <> ''" kind))))
;; https://host/folder/owner/name => https://host/folder; a GitLab has groups in groups, so there only the host is sure
(def (service-of url kind)
  (let* ((m (rx-find "^(https?://)(?:[^/?#@]*@)?([^/?#@]+)(/[^?#]*)$" url)) (folders (if m (filter (lambda (s) (not (string=? s ""))) (string-split (cadddr m) #\/)) [])) (n (- (length folders) 2)))
    (and (>= n 0) (string-append (cadr m) (caddr m) (if (= kind 4) "" (let loop ((l folders) (n n)) (if (zero? n) "" (string-append "/" (car l) (loop (cdr l) (- n 1))))))))))
(def (theirs-in! repo id uid)
  (run! "UPDATE issue SET poster_id = ?, original_author = '', original_author_id = 0 WHERE original_author_id = ? AND repo_id = ?" uid id repo)
  (run! "UPDATE release SET publisher_id = ?, original_author = '', original_author_id = 0 WHERE original_author_id = ? AND repo_id = ?" uid id repo)
  (for-each (lambda (p) (run! (string-append "UPDATE " (car p) " SET " (cdr p) " = ?, original_author = '', original_author_id = 0 WHERE original_author_id = ? AND issue_id IN (SELECT id FROM issue WHERE repo_id = ?)") uid id repo)) '(("comment" . "poster_id") ("review" . "reviewer_id") ("reaction" . "user_id"))))

;;; Somebody new

(def (their-name p)                         ; the name they get here if nobody asks them
  (let ((before (lambda (s) (car (string-split (string-append s "@") #\@)))) (kind (string-downcase (oauth-setting "USERNAME" "nickname"))))
    (cond ((string=? kind "userid") (somebody-id p)) ((string=? kind "email") (accents-off (before (somebody-email p))))
          ((string=? kind "preferred_username") (let (v (hash-get (somebody-raw p) "preferred_username")) (if (string? v) (accents-off (before v)) ""))) (else (accents-off (somebody-nick p))))))
(def letters                                ; a letter with marks => the one without
  (delay (let (t (make-hash-table)) (for-each (lambda (l) (when (> (string-length l) 1) (for-each (lambda (c) (hash-put! t c (string-ref l 0))) (cdr (string->list l))))) (string-split (read-text (string-append (assets) "/data/letters.txt")) #\newline)) t)))
(def (accents-off s)
  (list->string
   (apply append
     (map (lambda (c)
            (cond ((char=? c #\Æ) [#\A #\E]) ((char=? c #\ß) [#\s #\s]) ((memv c '(#\' #\´ #\`)) []) ((or (memv c '(#\~ #\+ #\page #\return)) (char=? c #\space) (char=? c #\tab) (char=? c #\newline)) [#\-])
                  ((<= #x300 (char->integer c) #x36f) []) ((hash-get (force letters) c) => list) (else [c])))
          (string->list s)))))

;; each service says it its own way; one that says nothing doesn't vouch
(def (vouched? cfg p)
  (let* ((raw (somebody-raw p)) (kind (hash-ref cfg "Provider" "")) (yes? (lambda (k) (and (member (hash-ref raw k #f) '(#t "true")) #t))))
    (cond ((equal? kind "openidConnect") (yes? "email_verified"))
          ((equal? kind "gplus") (yes? "verified_email"))
          ((equal? kind "discord") (yes? "verified"))
          ((equal? kind "gitlab") (let (at (hash-ref raw "confirmed_at" #f)) (and (string? at) (not (string=? at "")))))
          ((equal? kind "github") (equal? (hash-ref raw "forgerbil.vouched" #f) (somebody-email p)))
          (else (equal? kind "bitbucket")))))
(def (new-account rq s cfg p)
  (let* ((name (their-name p)) (email (somebody-email p)) (fault (sign-up-fault name email any-domain?: #t prefix?: #f)) (linking (string-downcase (oauth-setting "ACCOUNT_LINKING" "login")))
         ;; a name shows nothing: only an address that the service vouches for and that is confirmed here
         (there (and fault (string=? linking "auto") (vouched? cfg p) (row "SELECT user.* FROM user JOIN email_address e ON e.uid = user.id WHERE e.lower_email = ? AND e.is_primary = 1 AND e.is_activated = 1 AND user.type = 0" (string-downcase email)))))
    (cond
     ((and fault (whose s p)) => (cut come-in rq s cfg <> p)) ; another browser of theirs was faster
     (there (link-and-enter rq there s cfg p #t))
     (fault (ask-which rq s p))
     (else
      (let* ((first? (not (value "SELECT id FROM user WHERE type = 0 LIMIT 1"))) (confirm? (or (setting-on? "oauth2_client.REGISTER_EMAIL_CONFIRM" (setting-on? "service.REGISTER_EMAIL_CONFIRM" #f)) (manual-confirm?)))
             (u (with-catch (lambda (e) (if (refusal? e) #f (raise e))) (lambda () (outside-user! s (somebody-id p) name (somebody-name p) email admin?: (or first? (eq? #t (flag-by cfg p "AdminGroup"))) restricted?: (let (r (flag-by cfg p "RestrictedGroup")) (if (eq? r 'unsaid) 'usual r)) active?: (or first? (not confirm?)))))))
        (cond (u (welcome rq u (lambda () (come-in rq s cfg u p)))) ((whose s p) => (cut come-in rq s cfg <> p)) (else (ask-which rq s p))))))))
(def (link-and-enter rq u s cfg p remember?)
  (if (on? (hash-ref u 'prohibit_login)) (shut-out rq)
    (sign-in! rq u remember? factor?: (second-factor? u) ; also when the source says to skip it: this account was there before
      then: (lambda (rq u) (if (link! u s p) (begin (log-line (hash-ref u 'name) " is linked to an account of the service " (hash-ref s 'name)) (their-picture! cfg u p)) (flash! rq "error" "This account of the other service belongs to somebody else here."))))))

;;; Which account is theirs? They sign in with it, or make one

(def linking-names '("link_account" "link_account_signin" "link_account_signup"))
(def (ask-which rq s p) (keep-for! (rq-session rq) 'linking (cons (hash-ref s 'name) p)) (redirect "/user/link_account"))
(def (no-password?) (or (not (setting-on? "service.REQUIRE_EXTERNAL_REGISTRATION_PASSWORD" #f)) (setting-on? "service.ALLOW_ONLY_EXTERNAL_REGISTRATION" #f)))
(def (asks-captcha?) (and (captcha-on?) (setting-on? "service.REQUIRE_EXTERNAL_REGISTRATION_CAPTCHA" #t)))
(def (closed?) (setting-on? "service.DISABLE_REGISTRATION" #f))
(def (which-page rq . marks)
  (put! rq 'Title (tr "link_account") 'LinkAccountMode #t 'DisablePassword (no-password?) 'DisableRegistration (closed?) 'DisableRegistrationReason (tr "auth.disable_register_prompt") 'AllowOnlyInternalRegistration (only-inside?) 'ShowRegistrationButton #f 'EnableInternalSignIn #t
    'SignInLink "/user/link_account_signin" 'SignUpLink "/user/link_account_signup")
  (when (asks-captcha?) (captcha-data! rq)) (for-each (cut put! rq <> #t) marks) (page rq 200 "user/auth/link_account"))
(def (linking-page rq name)
  (let* ((kept (kept-for (rq-session rq) 'linking)) (s (and kept (active-provider (car kept)))) (p (and kept (cdr kept))) (post? (equal? (rq-method rq) "POST")) (first? (string=? name "link_account")))
    (cond
     ((not (if first? (member (rq-method rq) '("GET" "HEAD")) post?)) (not-found rq))
     ((not s) (redirect "/user/login"))     ; nobody has been sent here by a service
     (first?
      (let ((name (their-name p)) (email (somebody-email p)))
        (put! rq 'user_name name 'email email)
        (when (if (string=? email "") (user-by-name name) (value "SELECT uid FROM email_address WHERE lower_email = ? AND is_activated = 1" (string-downcase email))) (put! rq 'user_exists #t))
        (which-page rq)))
     ((string=? name "link_account_signin") (their-old-one rq s p (form rq))) (else (their-new-one rq s p (form rq))))))
(def (their-old-one rq s p f)
  (let ((name (string-trim (form-value f "user_name"))) (password (form-value f "password")))
    (cond
     ((tried name (lambda () (checked-user name password #t))) => (lambda (u) (if (eq? u 'many) (too-many) (link-and-enter rq u s (config-of s) p (yes? (form-value f "remember"))))))
     (else (typed! rq f "user_name") (wrong! rq (tr "form.username_password_incorrect") 'user_exists) (which-page rq 'LinkAccountModeSignIn)))))
(def (their-new-one rq s p f)
  (let* ((of (cut form-value f <>)) (name (of "user_name")) (email (string-trim (of "email"))) (password (if (no-password?) "" (of "password"))) (domain (address? email)))
    (def (again words . marks) (typed! rq f "user_name" "email") (apply wrong! rq words marks) (which-page rq 'LinkAccountModeRegister))
    (cond
     ((or (closed?) (only-inside?)) (plain 403 "Nobody can register here.\n"))
     ((sign-up-form-fault f) => (cut apply again <>))
     ((and (asks-captcha?) (not (captcha-right? f))) (again (tr "form.captcha_incorrect") 'Err_Captcha))
     ((not domain) (again (tr "form.email_invalid"))) ((not (allowed-domain? domain)) (again (tr "auth.email_domain_blacklisted") 'Err_Email))
     ((and (not (no-password?)) (not (string=? password (of "retype")))) (again (tr "form.password_not_match") 'Err_Password))
     ((and (not (no-password?)) (password-fault password)) => (cut again <> 'Err_Password))
     (else
      (let* ((cfg (config-of s)) (first? (not (value "SELECT id FROM user WHERE type = 0 LIMIT 1")))
             (made (with-catch (lambda (e) (if (refusal? e) (refusal-words e) (raise e)))
                     (lambda () (in-transaction (lambda () (let (fault (sign-up-fault name email prefix?: #f)) (if fault fault (outside-user! s (somebody-id p) name "" email password: password admin?: first? active?: (or first? (not (or (mail-confirmed?) (manual-confirm?))))))))))))) 
        (cond ((list? made) (apply again made)) ((not (hash-table? made)) (again made))
              (else (take-kept! (rq-session rq) 'linking) (welcome rq made (lambda () (as-the-service-says! s cfg made p) (their-picture! cfg made p) (sign-in! rq (user-by-id (id-of made))))))))))))
