;;; signing.ss: signing in and out, a new account, the mail that confirms it, and a forgotten password (routers/web/auth/auth.go, password.go).
;;; and the second factor (2fa.go, webauthn.go). Coming by another service is in provider-pages.ss. With an OpenID 2 address: openid-pages.ss.
;;; Stricter than Forgejo: wrong codes are counted; who has only a security key is asked for it after a new password by mail as well; a forgotten password's form doesn't tell which addresses have an account, wrong passwords are counted at the confirmation
;;; too, a link stays good until the new password is a right one, and a new password ends every session.
(import :std/error :std/net/uri :std/string/misc
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" "accounts" "mail" "captcha" (only-in "openid" openid-on?) "factors" "webauthn" (only-in "security-pages" log-refused) (only-in "issue-forms" go-to json-answer yes?) (only-in "issue-write" id-of) (only-in "issue-sets" fault) (only-in "orgs" refusal? refusal-words) (only-in "settings-pages" settings-page mail-password-changed!) (only-in "sources" skips-factor?) (only-in "providers" services-offered))
(export signing-names signing-page waiting-page fault wrong! typed! wanted! sign-in! shut-out too-many welcome sign-up-form-fault)

(def pages (hash ("login" (cons (lambda (rq) (login rq)) (lambda (rq) (login! rq)))) ("logout" (cons #f (lambda (rq) (logout! rq)))) ("sign_up" (cons (lambda (rq) (sign-up rq)) (lambda (rq) (sign-up! rq))))
                 ("activate" (cons (lambda (rq) (activate rq)) (lambda (rq) (activate! rq)))) ("activate_email" (cons (lambda (rq) (confirm-email! rq)) (lambda (rq) (confirm-email! rq))))
                 ("forgot_password" (cons (lambda (rq) (forgotten rq)) (lambda (rq) (forgotten! rq)))) ("recover_account" (cons (lambda (rq) (recover rq)) (lambda (rq) (recover! rq))))
                 ("two_factor" (cons (lambda (rq) (code-page rq)) (lambda (rq) (code! rq)))) ("two_factor/scratch" (cons (lambda (rq) (scratch-page rq)) (lambda (rq) (scratch! rq))))
                 ("webauthn" (cons (lambda (rq) (key-page rq)) #f)) ("webauthn/assertion" (cons (lambda (rq) (key-question rq)) (lambda (rq) (key! rq))))))
(def signing-names (hash-keys pages))
(def (signing-page rq name)
  (let* ((p (hash-ref pages name)) (handler (cond ((member (rq-method rq) '("GET" "HEAD")) (car p)) ((equal? (rq-method rq) "POST") (cdr p)) (else #f)))) (if handler (handler rq) (not-found rq))))

(def (wrong! rq words . marks) (put! rq 'Flash (flash 'ErrorMsg words) 'HasError #t) (for-each (cut put! rq <> #t) marks))
(def (typed! rq f . names) (for-each (lambda (n) (put! rq (string->symbol n) (form-value f n))) names)) ; what somebody typed stays in the form
(def (too-many) (plain 429 "Too many wrong passwords. Try again in ten minutes.\n"))

;; where somebody wanted to go before they had to sign in
(def (wanted! rq) (let (to (query rq "redirect_to")) (when (own-path? to) (set-cookie! rq "redirect_to" (uri-encode to) #f))))
(def (way-back! rq)
  (let (to (cookie rq "redirect_to")) (when to (set-cookie! rq "redirect_to" "" 0)) (let (to (and to (with-catch false (lambda () (uri-decode to))))) (if (and to (own-path? to)) to "/"))))
(def (on-way! rq) (redirect (way-back! rq)))
;; a password was right, or a mail's code: whoever has a second factor is asked for it, on a cookie that isn't a session
;; then: (rq u) => what happens once they are in, before the page they wanted; factor?: is there one to ask for? Who comes by a source that says so isn't asked for it
(def (sign-in! rq u (remember? #f) then: (then void) factor?: (factor? (and (second-factor? u) (not (skips-factor? u)))))
  (if (not factor?) (begin (when remember? (remember! rq u)) (signed-in! rq u then) (on-way! rq))
    (let (token (new-token))
      (end-session! (rq-session rq)) (keep-for! token 'owes (cons (id-of u) (hash-ref u 'passwd))) (when remember? (keep-for! token 'remember #t)) (keep-for! token 'then then) (set-cookie! rq (session-cookie) token #f)
      (redirect (if (has-security-key? u) "/user/webauthn" "/user/two_factor")))))
;; a session for u: every way in ends here, and nobody gets here who still owes something
(def (signed-in! rq u (then (or (kept-for (rq-session rq) 'then) void)))
  (when (kept-for (rq-session rq) 'remember) (remember! rq u))
  (then rq u)
  (end-session! (rq-session rq)) (set-cookie! rq (session-cookie) (new-session! (id-of u)) #f) (own-language! rq u)
  (run! "UPDATE user SET last_login_unix = ?, updated_unix = ? WHERE id = ?" (current-seconds) (current-seconds) (id-of u)))

;;; The second factor

;; who gave the right password a moment ago, if it is still theirs
(def (owing rq) (let* ((owes (kept-for (rq-session rq) 'owes)) (u (and owes (user-by-id (car owes))))) (and u (equal? (hash-ref u 'passwd) (cdr owes)) (not (on? (hash-ref u 'prohibit_login))) u)))
(def (for-owing rq then) (let (u (owing rq)) (cond (u (then u)) ((rq-user rq) (on-way! rq)) (else (redirect "/user/login")))))
(def (too-many-codes) (plain 429 "Too many wrong codes. Try again in ten minutes.\n"))
(def (show-code rq) (put! rq 'Title (tr "twofa")) (page rq 200 "user/auth/twofa"))
(def (show-scratch rq) (put! rq 'Title (tr "twofa_scratch")) (page rq 200 "user/auth/twofa_scratch"))
(def (code-page rq) (for-owing rq (lambda (_) (show-code rq))))
(def (scratch-page rq) (for-owing rq (lambda (_) (show-scratch rq))))
(def (code! rq)
  (for-owing rq
    (lambda (u)
      (let (said (form-value (form rq) "passcode"))
        (case (tried (code-tries u) (lambda () (use-code! u said)))
          ((many) (too-many-codes)) ((#f) (wrong! rq (tr "auth.twofa_passcode_incorrect")) (show-code rq)) (else (signed-in! rq u) (on-way! rq)))))))
(def (scratch! rq)
  (for-owing rq
    (lambda (u)
      (let (said (form-value (form rq) "token"))
        (case (tried (code-tries u) (lambda () (use-scratch! u said)))
          ((many) (too-many-codes)) ((#f) (wrong! rq (tr "auth.twofa_scratch_token_incorrect")) (show-scratch rq)) (else (after-scratch rq u)))))))
(def (after-scratch rq u) (signed-in! rq u) (log-line "a scratch code was used: " (hash-ref u 'name)) (flash! rq "info" (words "auth.twofa_scratch_used")) (redirect "/user/settings/security"))

(def (key-page rq) (for-owing rq (lambda (u) (if (has-security-key? u) (begin (put! rq 'Title (tr "twofa") 'HasTwoFactor (has-codes? u)) (page rq 200 "user/auth/webauthn")) (redirect "/user/two_factor")))))
(def (nobody-owes) (plain 403 "Sign in with your password first.\n"))
(def (key-question rq)                      ; for the page's script
  (let* ((u (owing rq)) (ids (if u (map (cut hash-ref <> 'credential_id) (keys-of-user u)) [])))
    (if (null? ids) (nobody-owes) (let (challenge (new-challenge)) (keep-for! (rq-session rq) 'asserting challenge) (json-answer 200 (asserting-options challenge ids))))))
(def (key! rq)
  (let* ((u (owing rq)) (challenge (and u (take-kept! (rq-session rq) 'asserting))))
    (cond ((not challenge) (nobody-owes))
          ((let (f (form rq)) (with-catch (lambda (e) (log-refused u "a security key's answer was" e) #f) (lambda () (use-security-key! u f challenge)))) (signed-in! rq u) (go-to (way-back! rq)))
          (else (plain 403 "This security key's answer isn't right.\n")))))

;;; In and out

(def (inside?) (setting-on? "service.ENABLE_INTERNAL_SIGNIN" #t))
(def (asks-at-login?) (setting-on? "service.REQUIRE_CAPTCHA_FOR_LOGIN" #f))
(def (login-page rq status)
  (put! rq 'Title (tr "sign_in") 'OAuth2Providers (services-offered) 'EnableOpenIDSignIn (openid-on?) 'SignInLink "/user/login" 'PageIsSignIn #t 'PageIsLogin #t 'EnableInternalSignIn (inside?) 'DisablePassword (not (inside?)))
  (when (asks-at-login?) (captcha-data! rq)) (page rq status "user/auth/signin"))
(def (login rq)
  (wanted! rq)
  (cond ((rq-user rq) (on-way! rq))
        ((service-remembered rq) => (lambda (found) (forget-code! (car found)) (set-cookie! rq (remember-cookie) "" 0) (redirect (string-append "/user/oauth2/" (path-escape (hash-ref (cdr found) 'name)) "?prompt=none"))))
        (else (login-page rq 200))))
(def (login-form-fault f)
  (let ((name (fault f (list (list "user_name" (tr-text "form.UserName") 254)))) (password (fault f (list (list "password" (tr-text "form.Password") 255)))))
    (cond (name [name 'Err_UserName]) (password [password 'Err_Password]) (else #f))))
(def (login! rq)
  (let* ((f (form rq)) (name (string-trim (form-value f "user_name"))) (password (form-value f "password")))
    (def (again words . marks) (typed! rq f "user_name") (apply wrong! rq words marks) (login-page rq 200))
    (cond
     ((not (inside?)) (plain 403 "Signing in with a password is switched off here.\n"))
     ((login-form-fault f) => (cut apply again <>))
     ((and (captcha-on?) (asks-at-login?) (not (captcha-right? f))) (again (tr "form.captcha_incorrect") 'Err_Captcha))
     ((tried name (lambda () (checked-user name password #t))) => (lambda (u) (if (eq? u 'many) (too-many) (if (on? (hash-ref u 'prohibit_login)) (begin (end-session! (rq-session rq)) (shut-out rq)) (sign-in! rq u (yes? (form-value f "remember")))))))
     (else (again (tr "form.username_password_incorrect"))))))
(def (logout! rq) (forget-me! rq) (end-session! (rq-session rq)) (set-cookie! rq (session-cookie) "" 0) (redirect "/"))
(def (shut-out rq) (put! rq 'Title (tr "auth.prohibit_login")) (page rq 200 "user/auth/prohibit_login"))

;;; Somebody has a session, but may not go on: every address but a few of these pages leads here. why: closed, password or factor

(def (waiting-page rq u why)
  (let* ((names (rq-path rq)) (here? (lambda l (member names l))))
    (def (as-them) (set! (rq-user rq) u) (put! rq 'IsSigned #t 'SignedUserID (id-of u) 'SignedUser (user-object u))) ; for what the page says; nothing else is reached
    (cond
     ((eq? why 'password) (if (here? '("user" "settings" "change_password")) (begin (as-them) (choose-password rq u)) (begin (when (equal? (rq-method rq) "GET") (set-cookie! rq "redirect_to" (uri-encode (current-url rq)) #f)) (redirect "/user/settings/change_password"))))
     ((eq? why 'factor)
      (if (and (> (length names) 2) (equal? (list (car names) (cadr names) (caddr names)) '("user" "settings" "security")))
        (begin (as-them) (put! rq 'MustEnableTwoFactor #t 'HideNavbarLinks #t) (settings-page rq (cddr names))) (redirect "/user/settings/security")))
     ((on? (hash-ref u 'prohibit_login)) (as-them) (shut-out rq))
     ((here? '("user" "activate") '("user" "activate_email") '("user" "forgot_password") '("user" "recover_account")) (as-them) (signing-page rq (cadr names)))
     ((or (not (mail-confirmed?)) (not (awaits-mail? u))) (as-them) (shut-out rq))
     (else (as-them) (activate-page rq 'Title (tr "auth.active_your_account"))))))

;; an administrator made the account, or wants another password
(def (choose-password rq u)
  (def (show) (put! rq 'Title (tr "auth.must_change_password") 'ChangePasscodeLink "/user/settings/change_password" 'HideNavbarLinks #t) (page rq 200 "user/auth/change_passwd"))
  (if (not (equal? (rq-method rq) "POST")) (show)
    (let* ((f (form rq)) (new (form-value f "password")))
      (typed! rq f "password")
      (cond
       ((fault f (list (list "password" (tr-text "form.Password") 255))) => (lambda (why) (wrong! rq why 'Err_Password) (show)))
       ((not (string=? new (form-value f "retype"))) (wrong! rq (tr "form.password_not_match") 'Err_Password) (show))
       ((right-password? new u) (wrong! rq "The new password has to be another one than before." 'Err_Password) (show))
       ((password-fault new) => (lambda (why) (wrong! rq why 'Err_Password) (show)))
       (else
        (in-transaction (lambda () (set-password! u new))) (mail-password-changed! u) (end-other-sessions! (id-of u) (rq-session rq)) (log-line "password changed: " (hash-ref u 'name))
        (flash! rq "success" (words "settings.change_password_success")) (on-way! rq))))))

;;; A new account

(def (sign-up-page rq)
  (put! rq 'Title (tr "sign_up") 'SignUpLink "/user/sign_up" 'OAuth2Providers (services-offered) 'EnableOpenIDSignIn (openid-on?) 'PageIsSignUp #t 'UsernamePrefix (setting "service.USERNAME_PREFIX" ""))
  (unless (registration-open?) (put! rq 'DisableRegistration #t 'DisableRegistrationReason (tr "auth.disable_register_prompt")))
  (captcha-data! rq) (page rq 200 "user/auth/signup"))
(def (sign-up rq) (wanted! rq) (if (rq-user rq) (on-way! rq) (sign-up-page rq)))
(def (sign-up! rq)
  (cond
   ((rq-user rq) (redirect "/")) ((not (registration-open?)) (plain 403 "Nobody can register here.\n"))
   (else
    (let* ((f (form rq)) (of (cut form-value f <>)) (name (of "user_name")) (email (of "email")) (password (of "password")))
      (def (again words . marks) (typed! rq f "user_name" "email" "password" "retype") (apply wrong! rq words marks) (sign-up-page rq))
      (cond
       ((sign-up-form-fault f) => (cut apply again <>))
       ((and (captcha-on?) (not (captcha-right? f))) (again (tr "form.captcha_incorrect") 'Err_Captcha))
       ((not (address? email)) (again (tr "form.email_invalid"))) ((not (allowed-domain? (address? email))) (again (tr "auth.email_domain_blacklisted")))
       ((not (string=? password (of "retype"))) (again (tr "form.password_not_match") 'Err_Password)) ((password-fault password) => (cut again <> 'Err_Password))
       (else
        (let (made (in-transaction (lambda () (or (sign-up-fault name email) (new-user! name email password)))))
          (if (pair? made) (again (car made) (cadr made)) (begin (log-line "new account: " (hash-ref made 'name)) (welcome rq made))))))))))
;; => [words mark] for a name, address or password that can't be one, or #f
(def (sign-up-form-fault f)
  (def (field-fault name key most mark (needed? #t)) (let (why (fault f (list (append (list name (tr-text key) most) (if needed? [] [#t]))))) (and why [why mark])))
  (or (field-fault "user_name" "form.UserName" 1000000 'Err_UserName)
      (and (not (good-name? (form-value f "user_name"))) [(string-append (tr-text "form.UserName") (tr-text (if (setting-on? "service.ALLOW_DOTS_IN_USERNAMES" #t) "form.username_error" "form.username_error_no_dots"))) 'Err_UserName])
      (field-fault "user_name" "form.UserName" 40 'Err_UserName) (field-fault "email" "form.Email" 254 'Err_Email) (field-fault "password" "form.Password" 255 'Err_Password #f)))
;; then: what follows for an account that may be used at once
(def (welcome rq u (then (lambda () (flash! rq "success" (words "auth.sign_up_successful")) (sign-in! rq u))))
  (put! rq 'Title (tr "sign_up"))
  (mail-new-user! u (rows "SELECT * FROM user WHERE type = 0 AND is_admin = 1 AND is_active = 1 ORDER BY id"))
  (cond
   ((on? (hash-ref u 'is_active)) (then)) ((not (mail-confirmed?)) (activate-page rq 'ManualActivationOnly #t))
   (else (mail-activation! u) (mail-limit! (mail-key u)) (activate-page rq 'IsSendRegisterMail #t 'Email (hash-ref u 'email) 'ActiveCodeLives (friendly-minutes (code-minutes))))))
(def (mail-key u) (string-append "to " (hash-ref u 'lower_name)))

;;; The link in the mail about it. Whoever opens it has to know the password as well

(def (activate-page rq . what) (apply put! rq what) (page rq 200 "user/auth/activate"))
(def (code-user code purpose) (let* ((t (code-row code purpose)) (u (and t (user-by-id (hash-ref t 'uid)))) (u (and u (or (not (string=? purpose "user_activation")) (awaits-mail? u)) u))) (values u t)))
(def (activate rq)
  (let ((code (query rq "code")) (u (rq-user rq)))
    (if (string=? code "")
      (cond
       ((not (awaits-mail? u)) (not-found rq)) ((not (mail-confirmed?)) (activate-page rq 'IsActivatePage #t 'ServiceNotEnabled #t)) ((mail-limited? (mail-key u)) (activate-page rq 'IsActivatePage #t 'ResendLimited #t))
       (else (mail-activation! u) (mail-limit! (mail-key u)) (activate-page rq 'IsActivatePage #t 'ActiveCodeLives (friendly-minutes (code-minutes)))))
      (let-values (((u t) (code-user code "user_activation"))) (if u (activate-page rq 'Code code 'NeedsPassword #t) (activate-page rq 'IsCodeInvalid #t))))))
(def (activate! rq)
  (let* ((f (form rq)) (of (lambda (name) (let (s (form-value f name)) (if (string=? s "") (query rq name) s)))) (code (of "code")) (password (form-value f "password")) (email (form-value f "email")) (me (rq-user rq)))
    (if (string=? code "")
      (cond
       ((not (awaits-mail? me)) (not-found rq)) ((or (string=? email "") (not (mail-confirmed?))) (redirect "/user/activate"))
       ((mail-limited? (string-append "change " (mail-key me))) (redirect "/user/activate"))
       ((with-catch (lambda (e) (if (refusal? e) (refusal-words e) (raise e))) (lambda () (in-transaction (lambda () (replace-first-email! me email) #f))))
        => (lambda (why) (wrong! rq (tr "auth.change_unconfirmed_email_error" (html why))) (activate-page rq)))
       (else (mail-limit! (string-append "change " (mail-key me))) (mail-limit! (mail-key me) #f) (redirect "/user/activate")))
      (let-values (((u t) (code-user code "user_activation")))
        (cond
         ((not u) (activate-page rq 'IsCodeInvalid #t)) ((string=? password "") (activate-page rq 'Code code 'NeedsPassword #t))
         (else
          (case (tried (hash-ref u 'name) (lambda () (right-password? password u)))
            ((many) (too-many)) ((#f) (activate-page rq 'IsPasswordInvalid #t))
            (else ; the link and the address it went to may have changed meanwhile
             (if (not (in-transaction (lambda () (let-values (((now t) (code-user code "user_activation"))) (and now (equal? (hash-ref now 'email) (hash-ref u 'email)) (equal? (hash-ref now 'passwd) (hash-ref u 'passwd)) (begin (forget-code! t) (activate-user! now) #t))))))
               (activate-page rq 'IsCodeInvalid #t)
               (begin
          (log-line "account activated: " (hash-ref u 'name))
          (flash! rq "success" (words "auth.account_activated")) (sign-in! rq (user-by-id (id-of u)))))))))))))
;; the link that confirms a further address
(def (confirm-email! rq)
  (let*-values (((email) (query rq "email")) ((u t) (code-user (query rq "code") (string-append "email_activation:" email))))
    (when u
      (in-transaction (lambda () (forget-code! t) (run! "UPDATE email_address SET is_activated = 1 WHERE uid = ? AND lower_email = ?" (id-of u) (string-downcase email)) (run! "UPDATE user SET updated_unix = ? WHERE id = ?" (current-seconds) (id-of u))))
      (mail-limit! (mail-key u) #f) (flash! rq "success" (words "settings.add_email_success")))
    (redirect "/user/settings/account")))

;;; A forgotten password

(def (forgotten-page rq . what) (put! rq 'Title (tr "auth.forgot_password_title")) (apply put! rq what) (page rq 200 "user/auth/forgot_passwd"))
(def (forgotten rq) (if (mail-on?) (forgotten-page rq 'IsResetRequest #t 'Email (query rq "email")) (forgotten-page rq 'IsResetDisable #t)))
(def (local? u) (or (memv (hash-ref u 'login_type) '(0 1 #f)) (and (eqv? (hash-ref u 'login_type) 6) (not (string=? (text (hash-ref u 'passwd)) "")))))
(def (forgotten! rq)
  (if (not (mail-on?)) (not-found rq)
    (let* ((email (string-trim (form-value (form rq) "email"))) (key (string-append "reset " (string-downcase email))) (u (row "SELECT u.* FROM user u JOIN email_address e ON e.uid = u.id WHERE e.lower_email = ? AND u.type = 0" (string-downcase email))))
      (cond
       ((not (and (<= (string-length email) 254) (address? email))) (forgotten-page rq 'IsResetSent #t 'IsResetRequest #t 'Email email 'ResetPwdCodeLives (friendly-minutes (code-minutes)))) ; nobody has that
       ((mail-limited? key) (forgotten-page rq 'ResendLimited #t 'Email email)) ; the same whether there is such an account or not
       (else
        (mail-limit! key)
        (when (and u (local? u) (not (mail-limited? (mail-key u)))) (mail-reset! u) (mail-limit! (mail-key u)))
        (forgotten-page rq 'IsResetSent #t 'IsResetRequest #t 'Email email 'ResetPwdCodeLives (friendly-minutes (code-minutes))))))))

;; => (values user why-not): of the link; the words are HTML
(def (recovering rq code)
  (let-values (((u t) (code-user code "password_reset")))
    (put! rq 'Title (tr "auth.reset_password") 'Code code 'IsResetForm #t) (when (rq-user rq) (put! rq 'user_signed_in #t))
    (when u (put! rq 'user_email (hash-ref u 'email)) (when (has-codes? u) (put! rq 'has_two_factor #t 'scratch_code (yes? (query rq "scratch_code")))))
    (values u (cond ((not u) (words "auth.invalid_code_forgot_password" "/user/forgot_password")) ((not (local? u)) (words "auth.non_local_account"))
                    ((and (rq-user rq) (not (eqv? (id-of u) (id-of (rq-user rq))))) (words "auth.reset_password_wrong_user" (hash-ref (rq-user rq) 'email) (hash-ref u 'email))) (else #f)))))
(def (recover-page rq) (page rq 200 "user/auth/reset_passwd"))
(def (recover rq) (let-values (((u why) (recovering rq (query rq "code")))) (when why (wrong! rq why)) (recover-page rq)))
(def (recover! rq)
  (let* ((f (form rq)) (code (let (s (form-value f "code")) (if (string=? s "") (query rq "code") s))) (new (form-value f "password")))
    (let-values (((u why) (recovering rq code)))
      (cond
       (why (wrong! rq why) (put! rq 'IsResetForm #f) (recover-page rq))
       ((or (fault f (list (list "password" (tr-text "form.Password") 255))) (password-fault new)) => (lambda (why) (if (yes? (form-value f "scratch_code")) (put! rq 'scratch_code #t)) (wrong! rq why 'Err_Password) (recover-page rq)))
       ((and (has-codes? u)
             (let* ((scratch? (yes? (form-value f "scratch_code"))) (r (tried (string-append (code-tries u) " by mail") (lambda () (if scratch? (use-scratch! u (form-value f "token")) (use-code! u (form-value f "passcode")))))))
               (cond ((eq? r 'many) r) (r #f) (scratch? 'scratch) (else 'code))))
        => (lambda (why)
             (case why
               ((many) (too-many-codes))
               ((scratch) (put! rq 'scratch_code #t) (wrong! rq (tr "auth.twofa_scratch_token_incorrect") 'Err_Token) (recover-page rq))
               (else (wrong! rq (tr "auth.twofa_passcode_incorrect") 'Err_Passcode) (recover-page rq)))))
       (else ; with the password go the code itself, "remember me" everywhere, and every session
        (in-transaction (lambda () (set-password! u new))) (end-other-sessions! (id-of u) #f) (mail-password-changed! u) (log-line "password set anew by mail: " (hash-ref u 'name))
        (let (u (user-by-id (id-of u)))
          (cond ((not (has-codes? u)) (sign-in! rq u)) ((yes? (form-value f "scratch_code")) (after-scratch rq u)) (else (signed-in! rq u) (on-way! rq)))))))))
