;;; settings-pages.ss: /user/settings: somebody's own account (routers/web/user/setting). Every page and form is about who is signed in;
;;; a number in a form only finds what is theirs. What happens is in accounts.ss.
;;; Not here yet, so left out of the pages: renaming, pictures, GPG keys, deleting an account.
(import "../text/lists" (only-in "package-rules" rules-page) (only-in "repositories" try-making) (only-in "choices" gravatar-off?) "adopt" (only-in "commits" first-of) :std/error :std/net/http/server :std/string/misc "../text/patterns"
        "pictures" (only-in "oauth" oauth-on? apps-of app-object grants-of) "people-changes" (only-in "repo-changes" mark-shown-of!) (only-in "mirror-rows" go-duration) "../template/value" "settings" "locale" "helpers" "db" (only-in "quota" quota-on?) (only-in "storage-page" storage-overview!) "model" (only-in "gpg-keys" add-gpg-key! verify-gpg-key! delete-gpg-key! gpg-keys-of gpg-key-by) (only-in "signatures" gpg-key-object) "web" "page" "accounts" "mail" (only-in "issues" set-field!) (only-in "issue-write" id-of) (only-in "issue-sets" fault)
        (only-in "issue-forms" go-to json-answer whole yes? longer? sign-in-first) (only-in "orgs" refusal? refusal-words unblock!))
(export repos-named theirs small-repo whole-list repo-scopes bad adopted-or-why settings-page try-to mail-password-changed! define-page! define-post! define-pages-below! link-to told sent-on told-by-mail! wrong! themes)
(def (bad text) (make-answer 400 '(("Content-Type" . "text/plain; charset=utf-8") ("X-Content-Type-Options" . "nosniff")) (string->utf8 text)))

(def base "/user/settings")
(def pages (make-hash-table-string))        ; "GET keys", "POST keys/delete" … => (rq u form); form: #f for a page
(def (define-page! name handler) (hash-put! pages (string-append "GET " name) handler))
(def (define-post! name handler) (hash-put! pages (string-append "POST " name) handler))
;; all below "hooks", say: handler: (rq u names form)
(def branches* (make-hash-table-string))
(def (define-pages-below! name handler) (hash-put! branches* name handler))
(def (settings-page rq rest)
  (let* ((get? (member (rq-method rq) '("GET" "HEAD"))) (rest (if (and get? (pair? rest) (string=? (last rest) "")) (reverse (cdr (reverse rest))) rest))
         (handler (or (hash-get pages (string-append (if get? "GET" (rq-method rq)) " " (joined rest "/")))
                      (let (below (and (pair? rest) (or get? (string=? (rq-method rq) "POST")) (hash-get branches* (car rest)))) (and below (lambda (rq u form) (below rq u (cdr rest) form)))))) (u (rq-user rq)))
    (cond ((not handler) (not-found rq))
          ((not u) (sign-in-first rq))
          (else
           (put! rq 'PageIsUserSettings #t 'EnablePackages (setting-on? "packages.ENABLED" #t) 'EnableQuota (setting-on? "quota.ENABLED" #f) 'EnableActions (setting-on? "actions.ENABLED" #t) 'UserDisabledFeatures (features-off u) 'SignedUser (whole-user u))
           (handler rq u (and (not get?) (form rq)))))))
(def (link-to . rest) (string-append base (if (null? rest) "" "/") (joined rest "/")))
(def (told rq to . notes) (apply flash! rq notes) (redirect to))    ; back to a page that says how it went
(def (sent-on rq to . notes) (apply flash! rq notes) (go-to to))     ; the same for the pages' scripts
;; body in a transaction; a refusal => (otherwise its-words)
(def (try-to thunk otherwise) (let (r (with-catch (lambda (e) (if (refusal? e) e (raise e))) (lambda () (in-transaction thunk)))) (if (refusal? r) (otherwise (refusal-words r)) r)))
(def (wrong! rq . more) (put! rq 'Flash (flash 'ErrorMsg (car more)) 'HasError #t) (for-each (cut put! rq <> #t) (cdr more)))
(def (values-of l name) (filter-map (lambda (p) (and (string=? (car p) name) (or (cdr p) ""))) l))
(def (paged! rq total size at) (put! rq 'Page (pagination total size at 5)))
(def (page-asked rq) (max 1 (whole (query rq "page"))))
(def (per-page) (max 1 (or (string->number (setting "ui.admin.USER_PAGING_NUM" "50")) 50)))

;; what a page doesn't show when it is in here: GPG keys aren't ported
(def (features-off u) (new-object 'Features 'Contains (lambda (name) (feature-off? u name))))
(def (local? u) (<= (or (hash-ref u 'login_type) 0) 1))
(def (whole-user u)
  (let ((o (user-object u)) (of (cut hash-ref u <>)))
    (for-each (lambda (p) (set-field! o (car p) (cdr p)))
              (list (cons 'Pronouns (text (of 'pronouns))) (cons 'Description (text (of 'description))) (cons 'Website (text (of 'website))) (cons 'Location (text (of 'location))) (cons 'Language (text (of 'language)))
                    (cons 'KeepActivityPrivate (on? (of 'keep_activity_private))) (cons 'KeepPronounsPrivate (on? (of 'keep_pronouns_private))) (cons 'UseCustomAvatar (on? (of 'use_custom_avatar))) (cons 'AvatarEmail (text (of 'avatar_email)))
                    (cons 'GetPlaceholderEmail (string-append (of 'lower_name) "@" (setting "service.NO_REPLY_ADDRESS" (string-append "noreply." (setting "server.DOMAIN" "localhost")))))
                    (cons 'MustHaveTwoFactor (needs-second-factor? u)) (cons 'IsLocal (local? u)) (cons 'IsOAuth2 (eqv? (of 'login_type) 6)) (cons 'IsPasswordSet (not (string=? (text (of 'passwd)) "")))))
    o))

;;; Profile

(def (profile-page rq u)
  (put! rq 'Title (tr-text "settings.profile") 'PageIsSettingsProfile #t 'AllowedUserVisibilityModes (map visibility (visibilities)) 'DisableGravatar (gravatar-off?)
    'CooldownPeriod (or (string->number (setting "service.USERNAME_COOLDOWN_PERIOD" "0")) 0) 'CommonPronouns '("he/him" "she/her" "they/them" "it/its" "any pronouns") 'MaxAvatarFileSize (string->number (setting "picture.AVATAR_MAX_FILE_SIZE" "1048576"))
    'MaxAvatarWidth (string->number (setting "picture.AVATAR_MAX_WIDTH" "4096")) 'MaxAvatarHeight (string->number (setting "picture.AVATAR_MAX_HEIGHT" "4096")) 'UserRenameDisabled (not (local? u)) 'IsReverseProxy #f 'ValidSiteURLSchemes (site-schemes)
    'ValidSiteURLPattern (string-append "(" (joined (site-schemes) "|") ")://.+"))
  (page rq 200 "user/settings/profile"))
(define-page! "" (lambda (rq u _) (profile-page rq u)))
(define-post! ""
  (lambda (rq u f)
    (let* ((of (cut form-value f <>)) (name (of "name")) (seen (whole (of "visibility") -1))
           (long (lambda (field key most mark) (and (longer? (of field) most) [(string-append (tr-text key) (tr-text "form.max_size_error" (number->string most))) mark])))
           (bad (or (long "name" "form.Name" 40 'Err_Name) (long "full_name" "form.FullName" 100 'Err_FullName) (and (not (string=? (of "website") "")) (not (site? (of "website"))) [(string-append (tr-text "form.Website") (tr-text "form.url_error" "Url")) 'Err_Website])
                    (long "website" "form.Website" 255 'Err_Website) (long "location" "form.Location" 50 'Err_Location) (long "pronouns" "form.Pronouns" 50 'Err_Pronouns) (long "biography" "form.Biography" 255 'Err_Biography))))
      (cond
       (bad (apply wrong! rq bad) (profile-page rq u))
       ((not (memv seen (visibilities))) (wrong! rq "This visibility isn't one of those allowed here." 'Err_Visibility) (profile-page rq u))
       ((and (not (member name ["" (hash-ref u 'name)])) (not (local? u))) (told rq base "error" (words "form.username_change_not_local_user")))
       ((and (not (member name ["" (hash-ref u 'name)])) (new-name! u name)) => (cut told rq base "error" <>))
       (else
        (in-transaction
         (lambda () (change-user! u "full_name" (of "full_name") "keep_email_private" (bit f "keep_email_private") "description" (of "biography") "pronouns" (of "pronouns") "website" (of "website") "location" (of "location") "visibility" seen
                      "keep_activity_private" (bit f "keep_activity_private") "keep_pronouns_private" (bit f "keep_pronouns_private"))
                    (unless (eqv? seen (or (hash-ref u 'visibility) 0)) (mark-shown-of! (id-of u)))))
        (told rq base "success" (words "settings.update_profile_success")))))))
;; => why not, or #f: then the account has the name
(def (new-name! u name)
  (if (not (good-name? name)) (string-append (tr-text "form.UserName") (tr-text (if (setting-on? "service.ALLOW_DOTS_IN_USERNAMES" #t) "form.username_error" "form.username_error_no_dots")))
    (let (why (with-catch (lambda (e) (cond ((refusal? e) (refusal-words e)) (else (raise e)))) (lambda () (try-making (lambda () (rename-account! u name #f) #f) (lambda (kind what) (string-append "Its folder couldn't be moved: " (go-text what)))))))
      (unless why (log-line "account " (hash-ref u 'name) " is " name " now")) why)))
(def (bit f name) (if (yes? (form-value f name)) 1 0))
(define-post! "avatar" (lambda (rq u f) (let (why (picture-form! 'user u (cut form-value f <>))) (if why (told rq base "error" why) (told rq base "success" (words "settings.update_avatar_success"))))))
(define-post! "avatar/delete" (lambda (rq u f) (drop-picture! 'user u) (go-to base)))

;;; Password and e-mail addresses

;; mails that say something about an account: when one can't be written, what happened stays
(def (told-by-mail! u thunk) (when (mail-on?) (with-catch (lambda (e) (log-line "error: no mail to " (hash-ref u 'name) ": " (call-with-output-string (cut display-exception e <>)))) (lambda () (spoken-for u thunk)))))
(def (mail-password-changed! u) (told-by-mail! u (lambda () (mail-user! u "auth/password_change" (tr-text "mail.password_change.subject")))))
(def (mail-key u) (string-append "to " (hash-ref u 'lower_name)))
(def (confirmation-sent! rq u email) (mail-confirmation! u email) (mail-limit! (mail-key u)) (told rq (link-to "account") "info" (words "settings.add_email_confirmation_sent" email (friendly-minutes (code-minutes)))))
(def (account-page rq u)
  (put! rq 'PageIsSettingsAccount #t 'Email (hash-ref u 'email) 'EnableNotifyMail (and (setting-on? "mailer.ENABLED" #f) (setting-on? "service.ENABLE_NOTIFY_MAIL" #f)) 'EmailNotificationsPreference (text (hash-ref u 'email_notifications_preference)) 'ActivationsPending (and (mail-limited? (mail-key u)) #t) 'CanAddEmails (not (and (mail-confirmed?) (mail-limited? (mail-key u))))
    'Emails (map (lambda (e) (new-object 'EmailAddress 'ID (id-of e) 'Email (hash-ref e 'email) 'IsPrimary (on? (hash-ref e 'is_primary)) 'IsActivated (on? (hash-ref e 'is_activated)) 'CanBePrimary (on? (hash-ref e 'is_activated)))) (emails-of u)))
  (let (most (or (parse-duration (setting "service.USER_DELETE_WITH_COMMENTS_MAX_TIME" "0")) 0)) (when (> most 0) (put! rq 'UserDeleteWithCommentsMaxTime (go-duration most) 'UserDeleteWithComments (young-enough? u))))
  (page rq 200 "user/settings/account"))
(define-page! "account" (lambda (rq u _) (put! rq 'Title (tr-text "settings.account")) (account-page rq u)))
(def (wrong-password? name password u) (let (r (tried name (lambda () (right-password? password u)))) (cond ((not r) 'wrong) ((eq? r 'many) r) (else #f))))
(define-post! "account"
  (lambda (rq u f)
    (let ((old (form-value f "old_password")) (new (form-value f "password")) (at (link-to "account")) (name (hash-ref u 'name)))
      (put! rq 'Title (tr-text "settings"))
      (cond
       ((or (feature-off? u "manage_password") (not (local? u))) (not-found rq))
       ((fault f (list (list "old_password" (tr-text "form.OldPassword") 255 #t) (list "password" (tr-text "form.Password") 255))) => (lambda (why) (wrong! rq why (if (longer? old 255) 'Err_OldPassword 'Err_Password)) (account-page rq u)))
       ((wrong-password? name old u) => (lambda (why) (if (eq? why 'many) (plain 429 "Too many wrong passwords. Try again in ten minutes.\n") (begin (told rq at "error" (words "settings.password_incorrect"))))))
       ((not (string=? new (form-value f "retype"))) (told rq at "error" (words "form.password_not_match")))
       ((password-fault new) => (cut told rq at "error" <>))
       (else ; whoever else is signed in with the old one isn't any more (they stay so in Forgejo), and this session gets another name
        (in-transaction (lambda () (set-password! u new))) (mail-password-changed! u)
        (end-other-sessions! (id-of u) #f) (set-cookie! rq (session-cookie) (new-session! (id-of u)) #f) (when (cookie rq (remember-cookie)) (remember! rq u)) (log-line "password changed: " name)
        (told rq at "success" (words "settings.change_password_success")))))))
(define-post! "account/email"
  (lambda (rq u f)
    (let* ((at (link-to "account")) (what (form-value f "_method")) (e (own-email u (whole (form-value f "id")))))
      (put! rq 'Title (tr-text "settings"))
      (cond
       ((string=? what "PRIMARY")
        (when (and e (on? (hash-ref e 'is_activated))) (in-transaction (lambda () (make-primary! u e)))
          (told-by-mail! u (lambda () (mail-user! u "auth/primary_mail_change" (tr-text "mail.primary_mail_change.subject") 'NewPrimaryMail (hash-ref e 'email) 'to (hash-ref u 'email)))) (log-line "e-mail address changed: " (hash-ref u 'name))) (redirect at))
       ((string=? what "SENDACTIVATION")
        (cond ((or (not (mail-on?)) (mail-limited? (mail-key u)) (not e) (on? (hash-ref e 'is_activated))) (redirect at))
              ((on? (hash-ref e 'is_primary)) (mail-activation! u) (mail-limit! (mail-key u)) (told rq at "info" (words "settings.add_email_confirmation_sent" (hash-ref e 'email) (friendly-minutes (code-minutes)))))
              (else (confirmation-sent! rq u (hash-ref e 'email)))))
       ((string=? what "NOTIFICATION")
        (let (which (form-value f "preference"))
          (if (member which '("enabled" "onmention" "disabled" "andyourown")) (begin (in-transaction (lambda () (change-user! u "email_notifications_preference" which))) (told rq at "success" (words "settings.email_preference_set_success"))) (bad "No such preference.\n"))))
       ((fault f (list (list "email" (tr-text "form.Email") 254))) => (lambda (why) (wrong! rq why 'Err_Email) (account-page rq u)))
       ((not (address? (form-value f "email"))) (wrong! rq (string-append (tr-text "form.Email") (tr-text "form.email_error")) 'Err_Email) (account-page rq u))
       ((and (mail-confirmed?) (mail-limited? (mail-key u))) (redirect at)) ; the page doesn't offer it then: one mail in three minutes
       ((try-to (lambda () (add-email! u (form-value f "email")) #f) values) => (lambda (why) (wrong! rq why) (account-page rq u)))
       ((mail-confirmed?) (confirmation-sent! rq u (form-value f "email")))
       (else (told rq at "success" (words "settings.add_email_success")))))))
(define-post! "account/email/delete"
  (lambda (rq u f)
    (let (e (own-email u (whole (form-value f "id"))))
      (cond ((or (not e) (on? (hash-ref e 'is_primary))) (not-found rq))
            (else (in-transaction (lambda () (delete-email! e))) (sent-on rq (link-to "account") "success" (words "settings.email_deletion_success")))))))

;; with the password, and nothing may be theirs any more: repositories, organisations, packages. An administrator can't
(define-post! "account/delete"
  (lambda (rq u f)
    (let ((at (link-to "account")) (name (hash-ref u 'name)))
      (put! rq 'Title (tr-text "settings"))
      (cond
       ((or (feature-off? u "deletion") (not (local? u))) (not-found rq))
       ((wrong-password? name (form-value f "password") u) => (lambda (why) (if (eq? why 'many) (plain 429 "Too many wrong passwords. Try again in ten minutes.\n") (begin (wrong! rq (words "form.enterred_invalid_password")) (account-page rq u)))))
       ((on? (hash-ref u 'is_admin)) (told rq at "error" (words "form.admin_cannot_delete_self")))
       (else
        (let (why (with-catch (lambda (e) (if (refusal? e) (refusal-words e) (raise e))) (lambda () (delete-account! u u #f) #f)))
          (if why (told rq at "error" (cond ((assoc why (map (lambda (k) (cons (words (string-append "admin.users." k)) (words (string-append "form." k)))) '("still_own_repo" "still_has_org" "still_own_packages"))) => cdr) (else why)))
            (begin (end-other-sessions! (id-of u) #f) (forget-me! rq) (log-line "account deleted by its owner: " name) (redirect "/")))))))))

;;; Appearance

(def usual-themes "forgejo-auto,forgejo-light,forgejo-dark,gitea-auto,gitea-light,gitea-dark,forgejo-auto-deuteranopia-protanopia,forgejo-light-deuteranopia-protanopia,forgejo-dark-deuteranopia-protanopia,forgejo-auto-tritanopia,forgejo-light-tritanopia,forgejo-dark-tritanopia")
(def (themes) (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split (setting "ui.THEMES" usual-themes) #\,))))
(def (theme-name name) (let (key (string-append "themes.names." name)) (if (field (locale) 'HasKey [key]) (tr-text key) name)))
(define-page! "appearance"
  (lambda (rq u _)
    (let (hidden (hidden-remarks u))
      (put! rq 'Title (tr-text "settings.appearance") 'PageIsSettingsAppearance #t 'AllThemes (themes) 'ThemeName (make-func theme-name)
        'IsCommentTypeGroupChecked (make-func (lambda (name) (let (g (assoc name remark-groups)) (and g (ormap (cut bit-set? <> hidden) (cdr g)))))))
      (page rq 200 "user/settings/appearance"))))
(def (looks rq . notes) (apply told rq (link-to "appearance") notes))
(define-post! "appearance/theme"
  (lambda (rq u f)
    (let (name (form-value f "theme"))
      (cond ((or (string=? name "") (longer? name 64)) (redirect (link-to "appearance"))) ((not (member name (themes))) (looks rq "error" (words "settings.theme_update_error")))
            (else (in-transaction (lambda () (change-user! u "theme" name))) (looks rq "success" (words "settings.theme_update_success")))))))
(define-post! "appearance/language"
  (lambda (rq u f)
    (let (name (form-value f "language"))
      (if (not (or (string=? name "") (ormap (lambda (l) (string=? (field l 'Lang []) name)) (all-languages)))) (looks rq "error" (words "settings.update_language_not_found" name))
        (begin (in-transaction (lambda () (change-user! u "language" name)))
               (set-cookie! rq "lang" name #f) (spoken-in name (lambda () (looks rq "success" (words "settings.update_language_success")))))))))
(define-post! "appearance/hints" (lambda (rq u f) (in-transaction (lambda () (change-user! u "enable_repo_unit_hints" (bit f "enable_repo_unit_hints")))) (looks rq "success" (words "settings.update_hints_success"))))
(define-post! "appearance/hidden_comments"
  (lambda (rq u f)
    (let (n (sum-of (map (cut expt 2 <>) (append-all (map cdr (filter (lambda (g) (yes? (form-value f (car g)))) remark-groups))))))
      (in-transaction (lambda () (put-user-setting! u "issue.hidden_comment_types" (number->string n)))) (looks rq "success" (words "settings.saved_successfully")))))

;;; SSH keys

(def (used? r) (> (or (hash-ref r 'updated_unix) 0) (or (hash-ref r 'created_unix) 0)))
(def (lately? r) (> (+ (or (hash-ref r 'updated_unix) 0) 604800) (current-seconds)))
(def (key-object k)
  (let (l (string-split (text (hash-ref k 'content)) #\space))
    (new-object 'PublicKey 'ID (id-of k) 'Name (hash-ref k 'name) 'Fingerprint (hash-ref k 'fingerprint) 'Content (hash-ref k 'content) 'OmitEmail (joined (if (> (length l) 2) [(car l) (cadr l)] l) " ") 'Verified (on? (hash-ref k 'verified))
      'HasUsed (used? k) 'HasRecentActivity (lately? k) 'CreatedUnix (hash-ref k 'created_unix) 'UpdatedUnix (hash-ref k 'updated_unix))))
(def (keys-page rq u)
  (let (l (keys-of u))
    (put! rq 'PageIsSettingsKeys #t 'DisableSSH (setting-on? "server.DISABLE_SSH" #f) 'AllowPrincipals #f 'Keys (map key-object l) 'ExternalKeys (map kept-elsewhere? l) 'GPGKeys (map gpg-key-object (gpg-keys-of (id-of u))) 'Principals [] 'TokenToSign (text-to-sign u) 'VerifyingID (or (hash-get (rq-data rq) 'VerifyingID) (query rq "verify_gpg")) 'VerifyingFingerprint (query rq "verify_ssh"))
    (page rq 200 "user/settings/keys")))
(define-page! "keys" (lambda (rq u _) (put! rq 'Title (tr-text "settings.ssh_gpg_keys")) (keys-page rq u)))
(define-post! "keys"
  (lambda (rq u f)
    (let* ((of (cut form-value f <>)) (title (of "title")) (content (of "content")) (kind (of "type")) (at (link-to "keys")) (again (lambda (why . marks) (apply wrong! rq why marks) (keys-page rq u))))
      (put! rq 'Title (tr-text "settings") 'title title 'content content 'signature (of "signature"))
      (cond
       ((fault f (list (list "title" (tr-text "form.Title") 50) (list "content" (tr-text "form.Content") 100000))) => (cut again <> 'HasSSHError (if (or (string=? title "") (longer? title 50)) 'Err_Title 'Err_Content)))
       ((and (member kind '("ssh" "verify_ssh")) (feature-off? u "manage_ssh_keys")) (not-found rq))
       ((string=? kind "ssh")
        (try-to (lambda () (add-key! u title content) (log-line "SSH key added: " (hash-ref u 'name)) (told rq at "success" (words "settings.add_key_success" title)))
                (lambda (why) (case why ((used) (again (words "settings.ssh_key_been_used") 'HasSSHError 'Err_Content)) ((named) (again (words "settings.ssh_key_name_used") 'HasSSHError 'Err_Title)) (else (told rq at "error" why))))))
       ((string=? kind "verify_ssh")
        (let (key (row "SELECT * FROM public_key WHERE owner_id = ? AND fingerprint = ? AND type = 1" (id-of u) (of "fingerprint")))
          (cond ((not key) (not-found rq))
                ((verified? u key (of "signature")) (run! "UPDATE public_key SET verified = 1, updated_unix = ? WHERE id = ?" (current-seconds) (id-of key)) (told rq at "success" (words "settings.verify_ssh_key_success" (hash-ref key 'fingerprint))))
                (else (put! rq 'Fingerprint (hash-ref key 'fingerprint)) (again (words "settings.ssh_invalid_token_signature") 'HasSSHVerifyError 'Err_Signature)))))
       ((and (member kind '("gpg" "verify_gpg")) (feature-off? u "manage_gpg_keys")) (not-found rq))
       ((member kind '("gpg" "verify_gpg"))
        (let* ((new? (string=? kind "gpg")) (error (if new? 'HasGPGError 'HasGPGVerifyError)))
          (try-to (lambda ()
                    (let (ids (if new? (map (cut hash-ref <> 'key_id) (add-gpg-key! u content (of "signature"))) [(hash-ref (verify-gpg-key! u (of "key_id") (of "signature")) 'key_id)]))
                      (log-line "GPG key " (if new? "added: " "verified: ") (hash-ref u 'name)) (told rq at "success" (words (if new? "settings.add_gpg_key_success" "settings.verify_gpg_key_success") (joined ids ", ")))))
                  (lambda (why)
                    (when (pair? why) (put! rq 'KeyID (cadr why) 'PaddedKeyID (cadr why)) (unless new? (put! rq 'VerifyingID (cadr why))))
                    (cond ((string? why) (told rq at "error" (words "form.invalid_gpg_key" why))) ((eq? (car why) 'gone) (not-found rq)) ((eq? (car why) 'used) (again (words "settings.gpg_key_id_used") error 'Err_Content))
                          (else (again (words (if (eq? (car why) 'no-email) "settings.gpg_no_key_email_found" "settings.gpg_invalid_token_signature")) error (if new? 'Err_Content 'Err_Signature) 'Err_Signature)))))))
       (else (told rq at "warning" "This kind of key isn't known to this server yet."))))))
(define-post! "keys/delete"
  (lambda (rq u f)
    (let* ((at (link-to "keys")) (kind (let (k (query rq "type")) (if (string=? k "") (form-value f "type") k))) (key (own-key u (whole (form-value f "id")))))
      (cond ((and (string=? kind "gpg") (not (feature-off? u "manage_gpg_keys")))
             (let (k (gpg-key-by (id-of u) (whole (form-value f "id")))) (when k (delete-gpg-key! k) (log-line "GPG key deleted: " (hash-ref u 'name))) (sent-on rq at "success" (words "settings.gpg_key_deletion_success"))))
            ((or (not (string=? kind "ssh")) (feature-off? u "manage_ssh_keys") (not key)) (not-found rq))
            ((kept-elsewhere? key) (sent-on rq at "error" (words "settings.ssh_externally_managed")))
            (else (delete-key! key) (log-line "SSH key deleted: " (hash-ref u 'name)) (sent-on rq at "success" (words "settings.ssh_key_deletion_success")))))))

;;; Access tokens

(def (scope-object s) (new-object 'AccessTokenScope 'StringSlice (string-split s #\,)))
(def (seen-repo id u) (let* ((r (repo-by-id id)) (o (and r (user-by-id (hash-ref r 'owner_id))))) (and o (at-least? (access-mode u o r) 1) (small-repo r o))))
(def (small-repo r o) (repo-object r o []))
(define-page! "applications"
  (lambda (rq u _)
    (put! rq 'Title (tr-text "settings.applications") 'PageIsSettingsApplications #t 'EnableOAuth2 (oauth-on?) 'IsAdmin (on? (hash-ref u 'is_admin)) 'Applications (map app-object (apps-of (id-of u)))
      'Grants (map (lambda (g) (new-object 'OAuth2Grant 'ID (id-of g) 'ApplicationID (hash-ref g 'application_id) 'CreatedUnix (hash-ref g 'created_unix) 'Application (new-object 'OAuth2Application 'Name (text (hash-ref g 'app_name))))) (grants-of (id-of u)))
      'TokensWithResources
      (map (lambda (t)
             (let (scope (text (hash-ref t 'scope)))
               (new-object 'TokenWithResources 'Repositories (filter-map (lambda (r) (seen-repo (hash-ref r 'repo_id) u)) (rows "SELECT repo_id FROM access_token_resource_repo WHERE token_id = ? ORDER BY id" (id-of t)))
                 'Token (new-object 'AccessToken 'ID (id-of t) 'Name (hash-ref t 'name) 'ResourceAllRepos (on? (hash-ref t 'resource_all_repos)) 'DisplayPublicOnly (and (member "public-only" (string-split scope #\,)) #t) 'Scope (scope-object scope)
                          'HasUsed (used? t) 'HasRecentActivity (lately? t) 'CreatedUnix (hash-ref t 'created_unix) 'UpdatedUnix (hash-ref t 'updated_unix)))))
           (tokens-of u)))
    (page rq 200 "user/settings/applications")))
;; the repositories named "owner/name", by name; #f when one isn't there or may not be seen: it isn't told which
(def (repos-named names u)
  (let (l (map (lambda (s) (let* ((i (string-index s #\/)) (o (and i (user-by-name (substring s 0 i)))) (r (and o (repo-by-name o (substring s (+ i 1) (string-length s)))))) (and r (at-least? (access-mode u o r) 1) (cons r o)))) (once names)))
    (and (andmap values l) (list-sort (lambda (a b) (string<? (hash-ref (car a) 'name) (hash-ref (car b) 'name))) l))))
(def (once l) (let loop ((l l) (out [])) (cond ((null? l) (reverse out)) ((ormap (cut string=? (string-downcase (car l)) <>) (map string-downcase out)) (loop (cdr l) out)) (else (loop (cdr l) (cons (car l) out))))))
(def (theirs u q but)                       ; repositories they own or work in, by a part of the name => condition, values
  (let-values (((readable values*) (readable-condition u)))
    (let* ((parts (string-split (string-downcase q) #\/)) (l (if (string=? q "") [] (map like* (string-split (string-downcase q) #\,)))) (both (if (= (length parts) 2) (map like* parts) [])))
      (values (string-append "repository.is_archived = 0 AND " readable " AND (repository.owner_id = ? OR repository.id IN (SELECT repo_id FROM access WHERE user_id = ? AND mode > 0))"
                             (if (null? l) "" (string-append " AND (" (joined (map (lambda (_) "repository.lower_name LIKE ? ESCAPE '\\'") l) " OR ") (if (null? both) "" " OR (lower(repository.owner_name) LIKE ? ESCAPE '\\' AND repository.lower_name LIKE ? ESCAPE '\\')") ")"))
                             (if (null? but) "" (string-append " AND repository.id NOT IN (" (joined (map number->string but) ", ") ")")))
              (append values* [(id-of u) (id-of u)] l both)))))
(def (like* s) (string-append "%" (string-concatenate (map (lambda (c) (if (memv c '(#\% #\_ #\\)) (string #\\ c) (string c))) (string->list s))) "%"))
(def (whole-list l most) (if (> (length l) most) (raise (bad "Too many repositories.\n")) l))
;; fields: of the address, or of a form that was wrong. It is built up with several requests, all but the last of them only reading
(def (token-page rq u fields sent?)
  (let* ((of (cut form-value fields <>)) (add (if sent? "" (of "add_selected_repo"))) (less (if sent? "" (of "remove_selected_repo"))) (q (if sent? "" (of "repo_search")))
         (names (whole-list (filter (lambda (n) (not (string=? n less))) (append (values-of fields "selected_repo") (if (string=? add "") [] [add]))) 200))
         (chosen (or (repos-named names u) (raise (bad "getSelectedRepos\n")))) (at (if sent? 1 (let ((to (whole (of "set_page"))) (was (whole (of "page")))) (cond ((> to 0) to) ((> was 0) was) (else 1))))) (scopes (values-of fields "scope")))
    (let*-values (((condition values*) (theirs u q (map (lambda (p) (id-of (car p))) chosen))) ((total) (apply value (string-append "SELECT count(*) FROM repository WHERE " condition) values*)))
      (put! rq 'PageIsSettingsApplications #t 'AccessTokenScopePublicOnly "public-only" 'IsAdmin (on? (hash-ref u 'is_admin)) 'Categories (append '("activitypub") (if (on? (hash-ref u 'is_admin)) '("admin") []) '("issue" "misc" "notification" "organization" "package" "repository" "user"))
        'name (of "name") 'resource (of "resource") 'scope scopes 'repo_search q 'SelectedRepos (map (lambda (p) (small-repo (car p) (cdr p))) chosen)
        'Repos (map (lambda (r) (small-repo r (user-by-id (hash-ref r 'owner_id)))) (apply rows (string-append "SELECT repository.* FROM repository WHERE " condition " ORDER BY repository.name, repository.id LIMIT 10 OFFSET ?") (append values* [(* 10 (- (min at 100000) 1))])))
        'Page (pagination total 10 at 3) 'Autofocus (cond (sent? "") ((null? scopes) "name") ((string=? (of "set_page") "1") "search") (else "")))
      (page rq 200 "user/settings/access_token_edit"))))
(define-page! "applications/tokens/new" (lambda (rq u _) (put! rq 'Title (tr-text "settings.applications")) (token-page rq u (rq-query rq) #f)))
(def repo-scopes '("read:issue" "write:issue" "read:repository" "write:repository"))
(define-post! "applications/tokens/new"
  (lambda (rq u f)
    (let* ((of (cut form-value f <>)) (name (of "name")) (resource (of "resource")) (scopes (or (normal-scopes (values-of f "scope")) (raise (bad "No such scope.\n")))) (some? (not (member resource '("all" "public-only"))))
           (again (lambda (why . marks) (put! rq 'Title (tr-text "settings")) (apply wrong! rq why marks) (token-page rq u f #t)))
           (repos (and some? (string=? resource "repo-specific") (or (repos-named (whole-list (values-of f "selected_repo") 200) u) (raise (bad "getSelectedRepos\n"))))))
      (cond
       ((fault f (list (list "name" (tr-text "settings.token_name") 255))) => (cut again <> 'Err_Name))
       ((string=? resource "") (again (string-append (tr-text "settings.repo_and_org_access") (tr-text "form.require_error")) 'Err_Resource))
       ((member scopes '(() ("public-only"))) (again (words "settings.at_least_one_permission")))
       ((token-named? u name) (again (words "settings.generate_token_name_duplicate" name)))
       ((and some? (or (not repos) (null? repos))) (again (words "access_token.error.specified_repos_none")))
       ((and some? (member "public-only" scopes)) (again (words "access_token.error.specified_repos_and_public_only")))
       ((and some? (not (andmap (cut member <> repo-scopes) scopes))) (again (words "access_token.error.specified_repos_and_invalid_scope")))
       (else
        (let* ((scopes (if (and (string=? resource "public-only") (not (member "public-only" scopes))) (cons "public-only" scopes) scopes)) (token (in-transaction (lambda () (new-token! u name scopes (and some? (map (lambda (p) (id-of (car p))) repos)))))))
          (told rq (link-to "applications") "success" (words "settings.generate_token_success") "info" token)))))))
(define-post! "applications/tokens/delete"
  (lambda (rq u f) (if (in-transaction (lambda () (delete-token! u (whole (form-value f "id"))))) (sent-on rq (link-to "applications") "success" (words "settings.delete_token_success")) (sent-on rq (link-to "applications") "error" (words "error.not_found")))))
(define-post! "applications/tokens/regenerate"
  (lambda (rq u f)
    (let (token (in-transaction (lambda () (renew-token! u (whole (form-value f "id"))))))
      (if token (sent-on rq (link-to "applications") "success" (words "settings.regenerate_token_success") "info" token) (sent-on rq (link-to "applications") "error" (words "error.not_found"))))))

;;; Organisations, repositories, who is blocked

(define-page! "organization"
  (lambda (rq u _)
    (let* ((size (per-page)) (at (page-asked rq)) (total (value "SELECT count(*) FROM org_user JOIN user ON user.id = org_user.org_id WHERE org_user.uid = ? AND user.type = 1" (id-of u))))
      (put! rq 'Title (tr-text "settings.organization") 'PageIsSettingsOrganization #t
        'Orgs (map (lambda (o) (let (x (user-object o)) (set-field! x 'OrganisationLink (string-append "/org/" (path-escape (hash-ref o 'name)))) (set-field! x 'Description (text (hash-ref o 'description))) x))
                   (rows "SELECT user.* FROM org_user JOIN user ON user.id = org_user.org_id WHERE org_user.uid = ? AND user.type = 1 ORDER BY user.lower_name LIMIT ? OFFSET ?" (id-of u) size (* size (- (min at 100000) 1)))))
      (paged! rq total size at)
      (page rq 200 "user/settings/organization"))))
(define-page! "repos"                       ; for who may take on or delete folders without a repository: the folders
  (lambda (rq u _)
    (let* ((size (per-page)) (at (page-asked rq)) (adopts? (may-adopt? u)) (deletes? (may-delete-folders? u))
           (shown (lambda (r)
                    (let* ((x (small-repo r u)) (from (and (on? (hash-ref r 'is_fork)) (seen-repo (or (hash-ref r 'fork_id) 0) u))))
                      (if from (set-field! x 'BaseRepo from) (set-field! x 'IsFork #f)) x)))) ; of one they can't see any more, not even the name
      (put! rq 'Title (tr-text "settings.repos") 'PageIsSettingsRepos #t 'allowAdopt adopts? 'allowDelete deletes? 'ContextUser (hash-get (rq-data rq) 'SignedUser))
      (if (or adopts? deletes?)
        (let* ((all (folders-of u)) (l (first-of (let (from (* size (- (min at 100000) 1))) (if (>= from (length all)) [] (list-tail all from))) size)) (t (make-hash-table)))
          (for-each (lambda (name) (let (r (repo-by-name u name)) (when r (hash-put! t (string->symbol name) (shown r))))) l)
          (put! rq 'Dirs l 'ReposMap t) (paged! rq (length all) size at))
        (begin
          (put! rq 'Repos (map shown (rows "SELECT * FROM repository WHERE owner_id = ? ORDER BY updated_unix DESC, id LIMIT ? OFFSET ?" (id-of u) size (* size (- (min at 100000) 1)))))
          (paged! rq (value "SELECT count(*) FROM repository WHERE owner_id = ?" (id-of u)) size at)))
      (page rq 200 "user/settings/repos"))))
(define-post! "repos/unadopted"
  (lambda (rq u f)
    (let ((name (form-value f "id")) (what (form-value f "action")) (to "/user/settings/repos"))
      (cond ((and (string=? what "adopt") (may-adopt? u) (left-folder? u name)) (adopted-or-why rq to name (lambda () (adopt! u u name))))
            ((and (string=? what "delete") (may-delete-folders? u) (left-folder? u name)) (delete-left-folder! u name) (told rq to "success" (tr "repo.delete_preexisting_success" name)))
            (else (redirect to))))))
(def (adopted-or-why rq to shown work)
  (let (why (try-making (lambda () (work) #f) (lambda (kind what) (string-append (go-text what) " can't become a repository: " (symbol->string kind)))))
    (if why (told rq to "error" why) (told rq to "success" (tr "repo.adopt_preexisting_success" shown)))))
(define-page! "blocked_users"
  (lambda (rq u _)
    (put! rq 'Title (tr-text "settings.blocked_users") 'PageIsBlockedUsers #t
      'BlockedUsers (map (lambda (b) (let (x (user-object b)) (set-field! x 'CreatedUnix (hash-ref b 'since)) x)) (rows "SELECT user.*, b.created_unix AS since FROM user JOIN forgejo_blocked_user b ON user.id = b.block_id WHERE b.user_id = ? ORDER BY b.id" (id-of u))))
    (page rq 200 "user/settings/blocked_users")))
(define-post! "blocked_users/unblock" (lambda (rq u f) (in-transaction (lambda () (unblock! u (whole (form-value f "user_id"))))) (told rq (link-to "blocked_users") "success" (words "settings.user_unblock_success"))))

;;; Rules for old packages

(define-pages-below! "packages" (lambda (rq u rest form) (put! rq 'PageIsSettingsPackages #t) (rules-page rq u base "user/settings/packages" rest form)))
(define-page! "storage_overview" (lambda (rq u f) (if (quota-on?) (begin (storage-overview! rq (id-of u)) (page rq 200 "user/settings/storage_overview")) (not-found rq))))
