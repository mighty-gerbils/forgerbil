;;; security-pages.ss: /user/settings/security: one-time codes and security keys of who is signed in (routers/web/user/setting/security).
;;; and their OpenID 2 addresses (openid.go there; what is checked is in openid.ss). Accounts of other services are linked by provider-pages.ss.
;;; Unlike Forgejo, a wrong code when enrolling anew leaves what was there as it is, and a security key isn't asked who made it.
(import "../text/lists" :std/error :std/string/misc :std/encoding/base64
        "../template/value" "settings" "locale" "helpers" "db" "web" "accounts" "mail" "factors" "webauthn" "qr" "png" "settings-pages" "openid" (only-in "sources" sources-of-type linked-by unlink-source!) (only-in "providers" service-shown service-title) (only-in "model" on?) (only-in "issues" set-field!) (only-in "issue-write" id-of) (only-in "issue-sets" fault) (only-in "issue-forms" go-to json-answer whole))
(export log-refused)

(def (here) (link-to "security"))
(def (back rq . notes) (apply told rq (here) notes))
(def (mailed! u template subject . fields) (told-by-mail! u (lambda () (apply mail-user! u template (tr-text subject) fields))))
(def (log-refused u what e) (log-line what " refused for " (hash-ref u 'name) ": " (if (Error? e) (Error-message e) "not to be read"))) ; what was sent isn't in the log

(define-page! "security" (lambda (rq u _) (if (and (openid-on?) (answered? rq)) (new-openid! rq u) (security-page rq u))))
(def (security-page rq u)
    (put! rq 'Title (tr-text "settings.security") 'PageIsSettingsSecurity #t 'TOTPEnrolled (has-codes? u) 'OpenIDs (openids-of u) 'EnableOpenIDSignIn (openid-on?)
      'WebAuthnCredentials (map (lambda (k) (new-object 'WebAuthnCredential 'ID (id-of k) 'Name (hash-ref k 'name) 'CreatedUnix (hash-ref k 'created_unix))) (keys-of-user u)))
    (let* ((l (sources-of-type 6)) (known (filter service-shown l)) (name (cut hash-ref <> 'name)) (linked (filter (lambda (s) (service-shown s)) (linked-by u))))
      (put! rq 'OrderedOAuth2Names (list-sort string<? (map name (filter (lambda (s) (on? (hash-ref s 'is_active))) known))) 'OAuth2Providers (apply go-map (append-all (map (lambda (s) [(string->symbol (name s)) (service-shown s)]) known)))
        'AccountLinks (if (null? linked) [] (make-func (lambda (each) (for-each (lambda (s) (each (new-object 'Source 'ID (id-of s) 'Name (name s) 'IsActive (and (on? (hash-ref s 'is_active)) #t)) (service-title s))) linked))))))
    (page rq 200 "user/settings/security/security"))
(define-post! "security/account_link"
  (lambda (rq u f)
    (if (in-transaction (lambda () (unlink-source! u (whole (form-value f "id")))))
      (begin (log-line (hash-ref u 'name) " isn't linked to an account of another service any more") (sent-on rq (here) "success" (words "settings.remove_account_link_success")))
      (sent-on rq (here) "error" "There is no such linked account."))))

;;; OpenID addresses: one is somebody's once its provider has said so, to the browser that asked for it

(def openid-here "user/settings/security")
(def (openid-fault rq u words*) (wrong! rq words*) (security-page rq u))
(def (or-said rq u thunk) (let (r (with-catch (lambda (e) (if (fault-of-openid? e) e (raise e))) thunk)) (if (fault-of-openid? r) (openid-fault rq u (fault-of-openid-words r)) r)))
(def (define-openid! name handler) (define-post! name (lambda (rq u f) (if (openid-on?) (handler rq u f) (plain 403 "OpenID is switched off here.\n")))))
(define-openid! "security/openid"
  (lambda (rq u f)
    (cond
     ((fault f (list (list "openid" "OpenID URI" 256))) => (cut openid-fault rq u <>))
     (else
      (or-said rq u
        (lambda ()
          (let (address (normal-address (form-value f "openid")))
            (cond ((address-fault address) => (cut openid-fault rq u <>))
                  ((let (owner (openid-owner address)) (and owner (eqv? (id-of owner) (id-of u)))) (openid-fault rq u (words "form.openid_been_used" address)))
                  (else (send-away (rq-session rq) openid-here address #f #f))))))))))
(def (new-openid! rq u)
  (or-said rq u
    (lambda ()
      (let-values (((address _ __ ___) (came-back rq openid-here)))
        (if (add-openid! u address) (begin (log-line (hash-ref u 'name) " has an OpenID address more") (back rq "success" (words "settings.add_openid_success")))
          (openid-fault rq u (words "form.openid_been_used" address)))))))
(define-openid! "security/openid/delete"
  (lambda (rq u f)
    (if (delete-openid! u (whole (form-value f "id"))) (begin (log-line (hash-ref u 'name) " has an OpenID address less") (sent-on rq (here) "success" (words "settings.openid_deletion_success")))
      (sent-on rq (here) "error" "There is no such OpenID address."))))
(define-openid! "security/openid/toggle_visibility" (lambda (rq u f) (toggle-openid! u (whole (form-value f "id"))) (redirect (here))))

;;; One-time codes

(define-post! "security/two_factor/regenerate_scratch"
  (lambda (rq u f)
    (let (said (in-transaction (lambda () (let (t (codes-of u)) (and t (renew-scratch! t))))))
      (if said (back rq "success" (words "settings.twofa_scratch_token_regenerated" said)) (back rq "error" (words "settings.twofa_not_enrolled"))))))
(define-post! "security/two_factor/disable"
  (lambda (rq u f)
    (cond ((needs-second-factor? u) (not-found rq)) ((not (has-codes? u)) (back rq "error" (words "settings.twofa_not_enrolled")))
          (else (in-transaction (lambda () (disable-codes! u))) (log-line "one-time codes switched off: " (hash-ref u 'name))
                (mailed! u "auth/2fa_disabled" "mail.totp_disabled.subject" 'HasWebAuthn (has-security-key? u)) (back rq "success" (words "settings.twofa_disabled"))))))

;; the secret stays the same, for this session, until a code shows that a telephone has it
(def (otp-link u secret)
  (let ((issuer (list->string (filter (lambda (c) (not (char=? c #\:))) (string->list (string-append (app-name) " (" (setting "server.DOMAIN" "localhost") ")"))))) (in-query (lambda (s) (joined (split-all (query-escape s) "+") "%20"))))
    (string-append "otpauth://totp/" (path-escape issuer) ":" (path-escape (hash-ref u 'name)) "?algorithm=SHA1&digits=6&issuer=" (in-query issuer) "&period=30&secret=" secret)))
(def (picture text)                         ; 320 by 240, the code in its middle
  (let-values (((size cells) (qr-code (string->utf8 text) 'M)))
    (let* ((width 320) (height 240) (each (max 1 (quotient height size))) (width (max width (* each size))) (height (max height (* each size))) (left (quotient (- width (* each size)) 2)) (top (quotient (- height (* each size)) 2)) (rows (make-u8vector (* height (+ width 1)) 0)))
      (for-each (lambda (y) (for-each (lambda (x) (u8vector-set! rows (+ (* (+ top y) (+ width 1)) 1 left x) (u8vector-ref cells (+ (quotient x each) (* size (quotient y each)))))) (iota (* each size)))) (iota (* each size)))
      (png width height '((255 255 255) (0 0 0)) rows))))
(def (enroll-page rq u again?)
  (let (secret (or (kept-for (rq-session rq) 'enrolling) (let (s (new-code-secret)) (keep-for! (rq-session rq) 'enrolling s) s)))
    (put! rq 'Title (tr-text "settings") 'PageIsSettingsSecurity #t 'ReenrollTwofa again? 'TwofaSecret secret 'QrUri (make-safe 'url (string-append "data:image/png;base64," (base64-encode (picture (otp-link u secret))))))
    (page rq 200 "user/settings/security/twofa_enroll")))
(def (enrolling again?)                     ; the page, and its form
  (lambda (rq u f)
    (let ((at (link-to "security" "two_factor" (if again? "reenroll" "enroll"))) (secret (kept-for (rq-session rq) 'enrolling)))
      (cond
       ((not (eq? again? (has-codes? u))) (back rq "error" (words (if again? "settings.twofa_not_enrolled" "settings.twofa_is_enrolled"))))
       ((not f) (enroll-page rq u again?))
       ((fault f (list (list "passcode" "Passcode" 255))) => (lambda (why) (wrong! rq why 'Err_Passcode) (enroll-page rq u again?)))
       ((not secret) (told rq at "error" (words "settings.twofa_failed_get_secret")))
       ((not (right-step secret (string-trim (form-value f "passcode")))) (told rq at "error" (words "settings.passcode_invalid")))
       (else
        (let (scratch (in-transaction (lambda () (and (eq? again? (has-codes? u)) (enroll! u secret (string-trim (form-value f "passcode")))))))
          (take-kept! (rq-session rq) 'enrolling) (unless scratch (raise (back rq "error" (words "settings.twofa_is_enrolled")))) ; somebody was faster
          (log-line "one-time codes switched on: " (hash-ref u 'name))
          (mailed! u "auth/totp_enrolled" "mail.totp_enrolled.subject" 'HasWebAuthn (has-security-key? u)) (back rq "success" (words "settings.twofa_enrolled" scratch))))))))
(for-each (lambda (name again?) (define-page! name (enrolling again?)) (define-post! name (enrolling again?))) '("security/two_factor/enroll" "security/two_factor/reenroll") '(#f #t))

;;; Security keys: the page's script asks here, then the browser, then sends what that said

(def (taken) (plain 409 "Name already taken\n"))
(define-post! "security/webauthn/request_register"
  (lambda (rq u f)
    (let* ((name (form-value f "name")) (name (if (string=? name "") (number->string (* 1000000 (milliseconds)) 16) name)) (challenge (new-challenge)))
      (cond ((> (string-length name) 255) (plain 400 "This name is too long.\n")) ((key-named u name) (taken))
            (else (keep-for! (rq-session rq) 'registering (cons name challenge)) (json-answer 200 (registering-options challenge (id-of u) (hash-ref u 'name) (display-name-of u))))))))
(define-post! "security/webauthn/register"
  (lambda (rq u f)
    (let* ((asked (take-kept! (rq-session rq) 'registering)) (k (and asked (with-catch (lambda (e) (log-refused u "a new security key was" e) #f) (lambda () (check-registration f (cdr asked)))))))
      (if (not k) (plain 400 "This isn't an answer to what was asked for.\n")
        (let (id (in-transaction (lambda () (and (not (key-named u (car asked))) (not (key-known? (hash-ref k 'id))) (add-security-key! u (car asked) k)))))
          (if (not id) (taken) (begin (log-line "a security key more: " (hash-ref u 'name)) (json-answer 201 (go-map 'id (base64-encode (hash-ref k 'id)) 'attestationType (hash-ref k 'format))))))))))
(define-post! "security/webauthn/delete"
  (lambda (rq u f)
    (let (k (own-security-key u (whole (form-value f "id"))))
      (when k
        (in-transaction (lambda () (delete-security-key! k))) (log-line "a security key less: " (hash-ref u 'name))
        (mailed! u "auth/removed_security_key" "mail.removed_security_key.subject" 'HasTwoFactor (second-factor? u) 'SecurityKeyName (hash-ref k 'name)))
      (go-to (here)))))
