;;; invitations.ss: people invited into an organisation's team (models/organization/team_invite.go, services/org/team_invite.go,
;;; services/mailer/mail_team_invite.go): those with an account when app.ini wants them asked first, and anybody by e-mail. Whoever has
;;; the link of an invitation by e-mail can take it; one for an account only that account: a **security boundary**.
(import :std/string/misc (only-in :std/crypto/random random-bytes) :std/encoding/hex "../template/value" "settings" "locale" "helpers" "db" "model" "web" (only-in "mail" spoken-for mail-on? send-mail! written)
        (only-in "issue-write" insert! id-of) (only-in "issue-forms" sign-in-first yes?) (only-in "accounts" words) (only-in "orgs" add-member! make-refusal in-team?))
(export by-invitation? invite! invite-address! open-invitation invited-teams invitation-page live?)

(def (by-invitation?) (setting-on? "service.ADD_MEMBERS_BY_INVITATIONS" #f))
(def (days) (let (n (string->number (setting "service.TEAM_INVITATION_EXPIRY_DAYS" "14"))) (if (and n (exact-integer? n)) n 14)))
(def (live? i) (let (until (or (hash-get i 'expiry_unix) 0)) (or (zero? until) (>= until (current-seconds)))))
(def (deny! key) (raise (make-refusal (words key))))

;; in a transaction; the mail goes when it is over
(def (invite! by t u) (store! by t (hash-ref u 'email) u "members.user_already_invited_to_team"))
(def (invite-address! by t address)
  (when (value "SELECT tu.id FROM team_user tu JOIN user ON user.id = tu.uid WHERE tu.team_id = ? AND lower(user.email) = ? LIMIT 1" (id-of t) (string-downcase address)) (deny! "org.teams.add_duplicate_users"))
  (store! by t (string-downcase address) #f "form.duplicate_invite_to_team"))
(def (store! by t address u twice)
  (for-each (lambda (i) (if (live? i) (deny! twice) (run! "DELETE FROM team_invite WHERE id = ?" (id-of i))))
            (rows "SELECT * FROM team_invite WHERE team_id = ? AND (email = ? OR invited_id = ?)" (id-of t) address (if u (id-of u) -1)))
  (let* ((at (current-seconds)) (token (hex-encode (random-bytes 16))) (days (days)))
    (insert! "team_invite" 'token token 'inviter_id (id-of by) 'org_id (hash-ref t 'org_id) 'team_id (id-of t) 'email address 'invited_id (and u (id-of u)) 'created_unix at 'updated_unix at 'expiry_unix (if (zero? days) #f (+ at (* 86400 days))))
    (after-commit! (lambda () (when (mail-on?) (tell-by-mail! by t address u token days))))))
(def (tell-by-mail! by t address u token days) (spoken-for (or u by) (lambda () (tell-in-words! by t address u token days))))
(def (tell-in-words! by t address u token days)
  (let* ((org (user-by-id (hash-ref t 'org_id))) (known (or u (row "SELECT * FROM user WHERE lower(email) = ? AND type = 0 LIMIT 1" (string-downcase address)))) (name (lambda (x) (field (user-object x) 'DisplayName [])))
         (page (if (or known (setting-on? "service.DISABLE_REGISTRATION" #f) (setting-on? "service.ALLOW_ONLY_EXTERNAL_REGISTRATION" #f)) "login" "sign_up")) (subject (tr-text "mail.team_invite.subject" (name by) (name org))))
    (unless (and known (on? (hash-ref known 'prohibit_login)))
      (send-mail! address subject
        (written "team_invite" 'Inviter (user-object by) 'Organization (user-object org) 'Team (new-object 'Team 'Name (hash-ref t 'name)) 'Invite (new-object 'TeamInvite 'Email address) 'Subject subject 'ExpirationDelay days
                 'InviteURL (string-append (app-url) "user/" page "?redirect_to=" (query-escape (string-append "/org/invite/" token))))
        (string-append "an invitation to " (hash-ref org 'name))))))

;; what u is invited to in an organisation
(def (invitations-for org-id u) (filter live? (rows "SELECT * FROM team_invite WHERE org_id = ? AND invited_id = ? ORDER BY id" org-id (id-of u))))
(def (open-invitation org-id u) (let (l (invitations-for org-id u)) (and (pair? l) (car l))))
(def (invited-teams org-id u) (filter-map (lambda (i) (row "SELECT * FROM team WHERE id = ?" (hash-ref i 'team_id))) (invitations-for org-id u)))

;;; /org/invite/<token>, with /decline

(def (invitation-page rq token rest)
  (let ((u (rq-user rq)) (post? (equal? (rq-method rq) "POST")))
    (if (not u) (sign-in-first rq)
      (let* ((i (row "SELECT * FROM team_invite WHERE token = ?" token)) (mine (lambda () (let (whose (hash-get i 'invited_id)) (or (not whose) (eqv? whose (id-of u)))))) (t (and i (not (string=? token "")) (live? i) (mine) (row "SELECT * FROM team WHERE id = ?" (hash-ref i 'team_id)))) (org (and t (user-by-id (hash-ref t 'org_id)))) (by (and org (user-by-id (hash-ref i 'inviter_id)))))
        (cond
         ((not by) (not-found rq))
         ((null? rest) (if post? (take! rq u i t org) (show rq u i t org by)))
         ((and post? (equal? rest '("decline"))) (run! "DELETE FROM team_invite WHERE id = ?" (id-of i)) (flash! rq "success" (words "org.teams.invitation_declined")) (next-or u i org "/"))
         (else (not-found rq)))))))
(def (show rq u i t org by)
  (put! rq 'Title (tr "org.teams.invite_team_member" (hash-ref t 'name)) 'Invite (new-object 'TeamInvite 'Token (hash-ref i 'token) 'Email (hash-ref i 'email)) 'Organization (user-object org) 'Team (new-object 'Team 'Name (hash-ref t 'name) 'LowerName (hash-ref t 'lower_name)) 'Inviter (user-object by)
    'HiddenMembership (and (value "SELECT id FROM org_user WHERE org_id = ? AND uid = ? AND is_public = 0" (id-of org) (id-of u)) #t) 'DeclineURL (string-append "/org/invite/" (hash-ref i 'token) "/decline"))
  (page rq 200 "org/team/invite"))
(def (take! rq u i t org)
  (let (hidden? (yes? (form-value (form rq) "hide_membership")))
    (if (in-transaction
         (lambda ()                         ; it may have been taken or taken back in the meantime
           (and (value "SELECT id FROM team_invite WHERE id = ?" (id-of i))
                (begin (add-member! t u) (run! "UPDATE org_user SET is_public = ? WHERE org_id = ? AND uid = ?" (if hidden? 0 1) (id-of org) (id-of u)) (run! "DELETE FROM team_invite WHERE id = ?" (id-of i)) #t))))
      (next-or u i org (string-append "/org/" (path-escape (hash-ref org 'name)) "/teams/" (path-escape (hash-ref t 'lower_name)))) (not-found rq))))
(def (next-or u i org to) (let (next (and (hash-get i 'invited_id) (open-invitation (id-of org) u))) (redirect (if next (string-append "/org/invite/" (hash-ref next 'token)) to))))
