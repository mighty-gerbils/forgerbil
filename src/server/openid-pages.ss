;;; openid-pages.ss: signing in with an OpenID 2 address: /user/login/openid, and for an address nobody has here yet /user/openid/connect and
;;; /user/openid/register (routers/web/auth/openid.go). What makes an address somebody's is in openid.ss. A SECURITY BOUNDARY: an address only counts
;;; here after openid.ss has checked it, in the session that asked; it is kept on the server, never taken from a form.
;;; Unlike Forgejo: a second factor is asked for (there an address alone is enough); who has an account with the same e-mail address isn't told
;;; that account's name; what comes back without having been asked for from here is refused.
(import :std/string/misc
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" "page" "accounts" "captcha" "openid" (only-in "issue-forms" yes?) (only-in "issue-write" id-of) (only-in "settings-pages" told) "signing")
(export openid-names openid-page)

(def openid-names '("login/openid" "openid/connect" "openid/register"))
(def (openid-page rq name)
  (let ((get? (member (rq-method rq) '("GET" "HEAD"))) (post? (equal? (rq-method rq) "POST")))
    (cond
     ((not (or get? post?)) (not-found rq)) ((not (openid-on?)) (plain 403 "Signing in with OpenID is switched off here.\n"))
     ((string=? name "login/openid") (cond (post? (leave! rq)) ((answered? rq) (arrive! rq)) (else (wanted! rq) (if (rq-user rq) (redirect "/") (first-page rq)))))
     ((and (string=? name "openid/register") (not (openid-sign-up?))) (plain 403 "Nobody can register with OpenID here.\n"))
     ((kept-for (rq-session rq) 'openid-known) => (lambda (k) (if (string=? name "openid/connect") (if post? (connect! rq k) (connect-page rq k)) (if post? (register! rq k) (register-page rq k)))))
     (else (redirect "/user/login/openid"))))) ; nobody has shown an address

;;; There and back

(def (first-page rq) (put! rq 'Title (tr "sign_in") 'PageIsSignIn #t 'PageIsLoginOpenID #t) (page rq 200 "user/auth/signin_openid"))
(def (or-again rq thunk) (let (r (with-catch (lambda (e) (if (fault-of-openid? e) e (raise e))) thunk)) (if (fault-of-openid? r) (begin (wrong! rq (fault-of-openid-words r)) (first-page rq)) r)))
(def (leave! rq)
  (let* ((f (form rq)) (typed (form-value f "openid")))
    (typed! rq f "openid")
    (cond
     ((fault f (list (list "openid" "OpenID URI" 256))) => (lambda (why) (wrong! rq why) (first-page rq)))
     (else
      (or-again rq
        (lambda ()
          (let* ((address (normal-address typed)) (why (address-fault address)))
            (if why (begin (wrong! rq why) (first-page rq))
              ;; a name of its own for the session: who is signed in keeps theirs
              (let (token (if (rq-user rq) (rq-session rq) (new-token)))
                (let (a (send-away token "user/login/openid" address (yes? (form-value f "remember")) #t)) (unless (rq-user rq) (set-cookie! rq (session-cookie) token #f)) a))))))))))
(def (arrive! rq)
  (or-again rq
    (lambda ()
      (let-values (((address nick email remember?) (came-back rq "user/login/openid")))
        (cond
         ((openid-owner address) => (lambda (u) (come-in rq u remember? void)))
         (else
          (keep-for! (rq-session rq) 'openid-known (vector address nick email remember?))
          (redirect (if (or (not (openid-sign-up?)) (only-inside?) (and (not (string=? nick "")) (user-by-name nick)) (and (not (string=? email "")) (value "SELECT uid FROM email_address WHERE lower_email = ?" (string-downcase email)))) "/user/openid/connect" "/user/openid/register"))))))))
;; an address is one factor, whatever the source of somebody's password says of others
(def (come-in rq u remember? then) (if (on? (hash-ref u 'prohibit_login)) (begin (end-session! (rq-session rq)) (shut-out rq)) (sign-in! rq u remember? factor?: (second-factor? u) then: then)))
(def (only-inside?) (setting-on? "service.ALLOW_ONLY_INTERNAL_REGISTRATION" #f))

;;; An address nobody has yet: they show whose it is, or make an account

(def address-of (cut vector-ref <> 0))
(def (choice! rq k title) (put! rq 'Title title 'PageIsSignIn #t 'EnableOpenIDSignUp (openid-sign-up?) 'AllowOnlyInternalRegistration (only-inside?) 'OpenID (address-of k)) (unless (hash-key? (rq-data rq) 'user_name) (put! rq 'user_name (vector-ref k 1))))
(def (connect-page rq k) (choice! rq k "OpenID connect") (put! rq 'PageIsOpenIDConnect #t) (page rq 200 "user/auth/signup_openid_connect"))
(def (connect! rq k)
  (let* ((f (form rq)) (name (string-trim (form-value f "user_name"))) (password (form-value f "password")) (address (address-of k)))
    (def (again words . marks) (typed! rq f "user_name") (apply wrong! rq words marks) (connect-page rq k))
    (cond
     ((fault f (list (list "user_name" (tr-text "form.UserName") 254))) => (cut again <> 'Err_UserName)) ((fault f (list (list "password" (tr-text "form.Password") 255))) => (cut again <> 'Err_Password))
     ((tried name (lambda () (checked-user name password #t)))
      => (lambda (u)
           (if (eq? u 'many) (too-many) (if (openid-owner address) (again (words "form.openid_been_used" address))
             (come-in rq u (vector-ref k 3) ; it becomes theirs once the second factor was right too
               (lambda (rq u) (if (add-openid! u address) (begin (log-line (hash-ref u 'name) " has an OpenID address more") (flash! rq "success" (words "settings.add_openid_success"))) (flash! rq "error" (words "form.openid_been_used" address)))))))))
     (else (again (tr "form.username_password_incorrect"))))))

(def (register-page rq k)
  (choice! rq k "OpenID signup") (put! rq 'PageIsOpenIDRegister #t) (unless (hash-key? (rq-data rq) 'email) (put! rq 'email (vector-ref k 2)))
  (captcha-data! rq) (page rq 200 "user/auth/signup_openid_register"))
(def (register! rq k)
  (if (only-inside?) (plain 403 "Nobody can register from outside here.\n")
    (let* ((f (filter (lambda (p) (not (equal? (car p) "password"))) (form rq))) (name (form-value f "user_name")) (email (form-value f "email")) (address (address-of k)))
      (def (again words . marks) (typed! rq f "user_name" "email") (apply wrong! rq words marks) (register-page rq k))
      (cond
       ((sign-up-form-fault f) => (cut apply again <>))
       ((and (captcha-on?) (not (captcha-right? f))) (again (tr "form.captcha_incorrect") 'Err_Captcha))
       ((not (address? email)) (again (tr "form.email_invalid") 'Err_Email)) ((not (allowed-domain? (address? email))) (again (tr "auth.email_domain_blacklisted") 'Err_Email))
       (else
        ;; the password is one that nobody knows; who wants one asks for it by mail
        (let (made (in-transaction (lambda () (cond ((value "SELECT id FROM user_open_id WHERE uri = ?" address) [(words "form.openid_been_used" address)]) ((sign-up-fault name email)) (else (let (u (new-user! name email (random-text 64))) (add-openid! u address) u))))))
          (if (pair? made) (apply again made)
            (begin (take-kept! (rq-session rq) 'openid-known) (log-line "new account by OpenID: " (hash-ref made 'name)) (welcome rq made (lambda () (come-in rq made (vector-ref k 3) void)))))))))))
