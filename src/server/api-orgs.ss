;;; api-orgs.ss: the API's addresses for organisations, their members, teams, labels and who they blocked (routers/api/v1/org).
;;; Stricter than Forgejo: whoever may not see an organisation is told everywhere that it isn't there, also of its members and
;;; labels; a token for public things stays with public organisations, one for some repositories changes nothing here.
(import "../text/lists" :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "helpers" "db" "model" "web" "issues" "orgs" (only-in "repo-changes" mark-shown-of!) "api" "api-objects" "api-read"
        (only-in "issue-sets" colour-of change-label! delete-label!) (only-in "issue-write" insert!) (only-in "invitations" by-invitation? invite! live?) (only-in "issue-forms" blank-text?) (only-in "api-write" nothing colour-asked label-fields))
(export #t)

(def (change thunk)                         ; all of it or nothing; what can't be done is a 422
  (with-catch (lambda (e) (if (refusal? e) (stop 422 (refusal-words e)) (raise e))) (lambda () (in-transaction thunk))))
(def (public? o) (eqv? (or (hash-ref o 'visibility) 0) 0))

;;; Which organisation, and who asks

(def (no-such-org name) (missing-as "GetOrgByName" (string-append "user redirect does not exist [name: " name "]")))
(def (enter-org! c name)
  (let (org (user-by-name name)) (unless (and org (organization? org)) (no-such-org name)) (seen! c org name) org))
(def (seen! c org name)
  (unless (or (site-admin? c) (sees-owner? (call-user c) org)) (no-such-org name))
  (unless (or (eq? (call-only c) 'all) (public? org)) (stop 403 "token scope is limited to public orgs")))
(def (me c) (row-id (call-user c)))
(def (owner? c org) (or (site-admin? c) (and (call-user c) (org-owner? (me c) (row-id org)))))
(def (owner! c org) (signed! c) (unless (owner? c org) (stop 403 "Must be an organization owner")) (whole-token! c))
(def (member! c org) (signed! c) (unless (or (site-admin? c) (member-of? (me c) (row-id org))) (stop 403 "Must be an organization member")))
(def (whole-token! c)                       ; one for some repositories only can't give rights to all the others
  (unless (or (symbol? (call-only c)) (member (rq-method (call-rq c)) '("GET" "HEAD"))) (stop 403 "This token is for some repositories only.")))
;; an account named in an address: one they may see, or a member of that organisation
(def (person c org name)
  (let (u (user-by-name name)) (if (and u (or (sees-user? c u) (member-of? (row-id u) (row-id org)))) u (missing-as "GetUserByName" (string-append "user does not exist [uid: 0, name: " name "]")))))

(def needed '("organization"))
(def (define-org! method pattern handler) (define-api! method (string-append "orgs/:" pattern) needed (lambda (c name . rest) (apply handler c (enter-org! c name) rest))))

;;; As JSON

(def visibilities '(("public" . 0) ("limited" . 1) ("private" . 2)))
(def (visibility-name n) (car (find (lambda (p) (eqv? (cdr p) (or n 0))) visibilities)))
(def (org-json c o)
  (let (of (cut hash-ref o <>))
    (vector "id" (of 'id) "name" (of 'name) "full_name" (text (of 'full_name)) "email" (if (call-user c) (text (of 'email)) "") "avatar_url" (outer (avatar-link o 0)) "description" (text (of 'description)) "website" (text (of 'website)) "location" (text (of 'location))
      "visibility" (visibility-name (of 'visibility)) "repo_admin_change_team_access" (and (on? (of 'repo_admin_change_team_access)) #t) "created" (time-of (of 'created_unix)) "username" (of 'name))))
(def modes '#("none" "read" "write" "admin" "owner"))
(def (team-json c t whole?)                 ; whole?: with its organisation
  (let* ((of (cut hash-ref t <>)) (level (or (of 'authorize) 0)) (mode (vector-ref modes level)) (units (if (>= level 3) (map (lambda (p) (cons (car p) level)) unit-names) (filter (lambda (p) (assv (car p) unit-names)) (team-units t)))) (name (lambda (p) (cdr (assv (car p) unit-names)))))
    (vector "id" (of 'id) "name" (of 'name) "description" (text (of 'description)) "organization" (if whole? (org-json c (user-by-id (of 'org_id))) null) "includes_all_repositories" (and (on? (of 'includes_all_repositories)) #t) "permission" mode
      "units" (if (null? units) null (map name units)) "units_map" (list->vector (append-map* (lambda (p) [(name p) (vector-ref modes (cdr p))]) (list-sort (lambda (a b) (string<? (name a) (name b))) units)))
      "can_create_org_repo" (and (on? (of 'can_create_org_repo)) #t))))

(set-shown-team! team-json)
(set-transfer-teams! (lambda (t) (map (cut team-json #f <> #f) (filter (lambda (t) t) (map team-by-id (filter number? (json-list (text (hash-ref t 'team_i_ds)))))))))

;;; Organisations

(def (their-orgs c u)
  (let* ((private? (and (eq? (call-only c) 'all) (or (site-admin? c) (eqv? (me c) (row-id u))))))
    (let-values (((l total) (page-or-all c "user" (string-append "user.type = 1 AND user.id IN (SELECT org_id FROM org_user WHERE uid = ?" (if private? ")" " AND is_public = 1) AND user.visibility = 0")) [(row-id u)] "user.lower_name")))
      (listed! c (map (cut org-json c <>) l) total))))
(define-api! "GET" "user/orgs" ["user" "organization"] (lambda (c) (signed! c) (their-orgs c (call-user c))))
(define-api! "GET" "users/:/orgs" ["user" "organization"] (lambda (c name) (let (u (user-named c name)) (signed! c) (their-orgs c u))))
(define-api! "GET" "users/:/orgs/:/permissions" ["user" "organization"]
  (lambda (c name org-name)
    (user-named c name) (signed! c)         ; who isn't there is a 404 to visitors too
    (let* ((u (user-named c name)) (org (enter-org! c org-name)) (id (row-id org)) (flag (lambda (v) (and v #t))))
      (unless (or (site-admin? c) (eqv? (me c) (row-id u)) (member-of? (me c) id)) (stop 403 "Must be an organization member")) ; Forgejo tells anybody
      (unless (sees-owner? u org) (missing-as "HasOrgOrUserVisible"))
      (let (level (or (value "SELECT max(team.authorize) FROM team JOIN team_user ON team_user.team_id = team.id WHERE team_user.uid = ? AND team_user.org_id = ?" (row-id u) id) 0))
        (ok (vector "is_owner" (> level 3) "is_admin" (> level 2) "can_write" (> level 1) "can_read" (> level 0)
              "can_create_repository" (flag (value "SELECT team.id FROM team JOIN team_user ON team_user.team_id = team.id WHERE team.can_create_org_repo = 1 AND team_user.uid = ? AND team_user.org_id = ? LIMIT 1" (row-id u) id))))))))
(define-api! "GET" "orgs" needed
  (lambda (c)
    (let* ((u (call-user c)) (which (cond ((or (not u) (not (eq? (call-only c) 'all))) ["user.visibility = 0"]) ((site-admin? c) ["1 = 1"])
                                          ((on? (hash-ref u 'is_restricted)) ["user.id IN (SELECT org_id FROM org_user WHERE uid = ?)" (row-id u)]) (else ["user.visibility IN (0, 1)"]))))
      (let-values (((l total) (found-page c "user" (string-append "user.type = 1 AND " (car which)) (cdr which) "user.name"))) (listed! c (map (cut org-json c <>) l) total)))))

(def (short! given . limits)                ; (name most) …
  (for-each (lambda (p) (let (v (given (car p))) (when (and v (> (string-length v) (cadr p))) (stop 422 (string-append "[" (car p) "]: MaxSize"))))) limits))
(def org-fields '(("full_name" text) ("email" text) ("description" text) ("website" text) ("location" text) ("visibility" text) ("repo_admin_change_team_access" yes)))
(def (checked-org! given)                   ; => the visibility's number, or #f when it wasn't sent
  (short! given '("full_name" 100) '("email" 255) '("description" 255) '("website" 255) '("location" 50))
  (let ((site (or (given "website") "")) (email (or (given "email") "")) (seen (given "visibility")))
    (unless (or (string=? site "") (let (m (rx-find "^([a-zA-Z][a-zA-Z0-9+.-]*):[^\\s\"<>]*$" site)) (and m (member (string-downcase (cadr m)) (map string-trim (string-split (setting "service.VALID_SITE_URL_SCHEMES" "http,https") #\,))))))
      (stop 422 "[website]: Url"))
    (unless (or (string=? email "") (rx-find "^[a-zA-Z0-9.!#$%&'*+/=?^_`{|}~][a-zA-Z0-9.!#$%&'*+/=?^_`{|}~-]*@[a-zA-Z0-9](?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?$" email)) (stop 422 "[email]: Email"))
    (and seen (let (p (assoc seen visibilities)) (if p (cdr p) (stop 422 "[visibility]: In"))))))
(define-api! "POST" "orgs" needed
  (lambda (c)
    (signed! c) (whole-token! c)
    (let (u (call-user c))
      (unless (or (site-admin? c) (on? (hash-ref u 'is_admin)) (and (on? (hash-ref u 'allow_create_organization)) (not (setting-on? "admin.DISABLE_REGULAR_ORG_CREATION" #f)))) (stop 403 "You are not allowed to create organizations."))
      (let* ((given (body c (cons '("username" text #t) org-fields))) (_ (short! given '("username" 40))) (seen (or (if (equal? (given "visibility") "") 0 (checked-org! given)) 0)) (sent (lambda (name) (or (given name) ""))))
        (unless (or (eqv? seen 0) (eq? (call-only c) 'all)) (stop 403 "token scope is limited to public orgs"))
        (json 201 (org-json c (change (lambda () (new-org! u (sent "username") (sent "full_name") (sent "email") (sent "description") (sent "website") (sent "location") seen (given "repo_admin_change_team_access"))))))))))
(define-org! "GET" "" (lambda (c org) (ok (org-json c org))))
(define-org! "PATCH" ""
  (lambda (c org)
    (owner! c org)
    (let* ((given (body c org-fields)) (seen (checked-org! given)) (kept (lambda (name) (or (given name) (text (hash-ref org (string->symbol name)))))))
      (unless (or (not seen) (eqv? seen 0) (eq? (call-only c) 'all)) (stop 403 "token scope is limited to public orgs"))
      (change (lambda ()
                (change-org! org (kept "full_name") (kept "email") (kept "description") (kept "website") (kept "location") (or seen (hash-ref org 'visibility)) (given "repo_admin_change_team_access" (on? (hash-ref org 'repo_admin_change_team_access))))
                (when (and seen (not (eqv? seen (or (hash-ref org 'visibility) 0)))) (hide-with-owner! (row-id org) seen) (mark-shown-of! (row-id org)))))
      (ok (org-json c (user-by-id (row-id org)))))))
(define-org! "DELETE" "" (lambda (c org) (owner! c org) (change (lambda () (delete-org! org))) (forget-files! org) (nothing 204)))
(define-org! "GET" "/repos"
  (lambda (c org) (found-repos c [["repository.owner_id = ?" (row-id org)]] "repository.id")))

;;; Members. Who isn't one of them learns only of those who say so in public.

(def (members c org all?)
  (let* ((who (if all? ["1 = 1"] (seen-users c))) (condition (string-append "org_user.org_id = ?" (if all? "" (string-append " AND org_user.is_public = 1 AND (" (car who) ")")))) (values* (cons (row-id org) (cdr who))) (table "org_user JOIN user ON user.id = org_user.uid"))
    (let-values (((l total) (found-page c table condition values* "org_user.id")))
      (paged! c total #f)
      (ok (map (cut user-for c <>) (list-sort (lambda (a b) (string<? (hash-ref a 'name) (hash-ref b 'name))) (map (lambda (r) (user-by-id (hash-ref r 'uid))) l)))))))
(define-org! "GET" "/members" (lambda (c org) (signed! c) (members c org (or (site-admin? c) (member-of? (me c) (row-id org))))))
(define-org! "GET" "/public_members" (lambda (c org) (members c org (site-admin? c))))
(def (public-member? u org) (value "SELECT id FROM org_user WHERE uid = ? AND org_id = ? AND is_public = 1" (row-id u) (row-id org)))
(define-org! "GET" "/members/:"
  (lambda (c org name)
    (signed! c)
    (let ((u (person c org name)) (id (row-id org)))
      (cond ((or (site-admin? c) (member-of? (me c) id)) (if (member-of? (row-id u) id) (nothing 204) (missing))) ((eqv? (me c) (row-id u)) (missing))
            (else (redirect (string-append "/api/v1/orgs/" (path-escape (hash-ref org 'name)) "/public_members/" (path-escape (hash-ref u 'name)))))))))
(define-org! "DELETE" "/members/:" (lambda (c org name) (owner! c org) (let (u (person c org name)) (change (lambda () (leave! (row-id org) (row-id u)))) (nothing 204))))
(define-org! "GET" "/public_members/:" (lambda (c org name) (let (u (user-by-name name)) (if (and u (public-member? u org) (sees-user? c u)) (nothing 204) (missing)))))
(def (show-self! c org name public?)
  (member! c org) (whole-token! c)
  (let (u (person c org name))
    (unless (eqv? (row-id u) (me c)) (stop 403 (if public? "Cannot publicize another member" "Cannot conceal another member")))
    (run! "UPDATE org_user SET is_public = ? WHERE org_id = ? AND uid = ?" (if public? 1 0) (row-id org) (me c)) (nothing 204)))
(define-org! "PUT" "/public_members/:" (lambda (c org name) (show-self! c org name #t)))
(define-org! "DELETE" "/public_members/:" (lambda (c org name) (show-self! c org name #f)))

;;; Teams

(define-api! "GET" "user/teams" ["user"]
  (lambda (c)
    (signed! c)
    (let-values (((l total) (found-page c "team" (string-append "team.id IN (SELECT team_id FROM team_user WHERE uid = ?)" (if (eq? (call-only c) 'all) "" " AND team.org_id IN (SELECT id FROM user WHERE visibility = 0)")) [(me c)] "team.lower_name, team.id")))
      (paged! c total #f) (ok (map (cut team-json c <> #t) l)))))
(define-org! "GET" "/teams"
  (lambda (c org) (member! c org) (let-values (((l total) (found-page c "team" "team.org_id = ?" [(row-id org)] "team.lower_name"))) (paged! c total #f) (ok (map (cut team-json c <> #f) l)))))
(define-org! "GET" "/teams/search"
  (lambda (c org)
    (member! c org)
    (let* ((q (string-downcase (string-trim (asked c "q")))) (l (like q))
           (found (every-of [["team.org_id = ?" (row-id org)] (and (not (site-admin? c)) ["team.id IN (SELECT team_id FROM team_user WHERE uid = ?)" (me c)])
                             (and (not (string=? q "")) (if (asked? c "include_desc" #t) ["team.lower_name LIKE ? ESCAPE '\\' OR lower(team.description) LIKE ? ESCAPE '\\'" l l] ["team.lower_name LIKE ? ESCAPE '\\'" l]))])))
      (let-values (((l total) (found-page c "team" (car found) (cdr found) "team.lower_name"))) (listed! c (vector "data" (map (cut team-json c <> #f) l) "ok" #t) total)))))

(def team-fields '(("name" text) ("description" text) ("includes_all_repositories" yes) ("permission" text) ("units" texts) ("units_map" map) ("can_create_org_repo" yes)))
(def (unit-named name) (let (p (find (lambda (p) (string-ci=? (cdr p) name)) unit-names)) (if p (car p) (stop 422 (string-append "There is no such unit: " name)))))
(def (mode-named name) (let (p (assoc name '(("" . 0) ("none" . 0) ("read" . 1) ("write" . 2) ("admin" . 3)))) (if p (cdr p) (stop 422 (string-append "This permission has to be none, read, write or admin: " name)))))
(def (units-asked given mode)               ; => ((unit . mode) …), or #f: none were sent. mode: of those that were only named
  (let ((by-map (or (given "units_map") [])) (by-name (or (given "units") [])))
    (cond ((pair? by-map) (let (l (map (lambda (p) (cons (unit-named (car p)) (mode-named (cdr p)))) by-map)) (unless (= (length l) (length (unique (map car l)))) (stop 422 "[units_map]: the same unit twice")) (list-sort (lambda (a b) (< (car a) (car b))) l)))
          ((pair? by-name) (map (lambda (n) (cons n mode)) (unique (map unit-named by-name)))) (else #f))))
(def (least units mode)                     ; the team's own mode, when each unit has its own: the least of them, trackers and wikis elsewhere left out
  (let (l (filter (lambda (n) (> n 0)) (map cdr (filter (lambda (p) (not (memv (car p) '(6 7)))) units)))) (if (null? l) 0 (least-of l))))
(def (team-name! name) (unless (rx-find "^[0-9a-zA-Z_.-]+$" name) (stop 422 "[name]: AlphaDashDot")))
(def (team-asked c needed)                  ; => the fields
  (let (given (body c (append needed team-fields))) (short! given '("name" 255) '("description" 255)) given))
(define-org! "POST" "/teams"
  (lambda (c org)
    (member! c org) (owner! c org) (private-too! c)
    (let* ((given (team-asked c ['("name" text #t)])) (sent (mode-named (or (given "permission") ""))) (units (units-asked given sent)) (mode (if (and (< sent 3) (pair? (or (given "units_map") []))) (least units sent) sent)))
      (team-name! (given "name"))
      (unless (or units (>= mode 3)) (stop 422 "units permission should not be empty"))
      (json 201 (team-json c (change (lambda () (new-team! org (given "name") (or (given "description") "") mode (given "includes_all_repositories") (given "can_create_org_repo") (if (>= mode 3) (all-units 3) units)))) #t)))))

;; a team by its number: for its members and the organisation's owners; the others in the organisation learn only that it is there
(def (enter-team! c id)
  (let* ((t (or (team-by-id (id-of id)) (missing))) (org (user-by-id (hash-ref t 'org_id))) (o (row-id org)))
    (signed! c)
    (unless (or (owner? c org) (in-team? (me c) t)) (if (member-of? (me c) o) (stop 403 "Must be a team member") (missing)))
    (unless (or (eq? (call-only c) 'all) (public? org)) (stop 403 "token scope is limited to public orgs"))
    (values t org)))
(def (define-team! method pattern handler) (define-api! method (string-append "teams/:" pattern) needed (lambda (c id . rest) (let-values (((t org) (enter-team! c id))) (apply handler c t org rest)))))
(def (team-owner! c org) (unless (owner? c org) (missing)) (private-too! c)) ; a team, and who is in it, has the private repositories too
(define-team! "GET" "" (lambda (c t org) (ok (team-json c t #t))))
;; its units when only a permission is sent: none may stay above it (Forgejo leaves them, and the members go on writing)
(def (at-most t mode) (map (lambda (r) (cons (hash-ref r 'type) (min mode (or (hash-ref r 'access_mode) 0)))) (rows "SELECT type, access_mode FROM team_unit WHERE team_id = ? ORDER BY id" (row-id t))))
(define-team! "PATCH" ""
  (lambda (c t org)
    (team-owner! c org)
    (let* ((given (team-asked c [])) (owners? (owners-team? t)) (name (let (n (or (given "name") "")) (if (string=? n "") (hash-ref t 'name) (begin (team-name! n) n)))) (old (hash-ref t 'authorize)) (asked (let (p (or (given "permission") "")) (and (not owners?) (not (string=? p "")) (mode-named p)))))
      (let* ((units (units-asked given (or asked old))) (mode (cond ((not asked) old) ((and (< asked 3) (pair? (or (given "units_map") []))) (least units asked)) (else asked))))
        (when (and (>= old 3) (< mode 3) (not units)) (stop 422 "units permission should not be empty")) ; Forgejo leaves them the units of an administrator
        (ok (team-json c (change (lambda () (change-team! t name (or (given "description") (text (hash-ref t 'description))) mode (if owners? #t (given "includes_all_repositories" (on? (hash-ref t 'includes_all_repositories)))) (or owners? (given "can_create_org_repo" (on? (hash-ref t 'can_create_org_repo))))
                                                        (cond ((>= mode 3) (all-units 3)) (units) (asked (at-most t asked)) (else #f))))) #f))))))
(define-team! "DELETE" "" (lambda (c t org) (team-owner! c org) (change (lambda () (delete-team! t))) (nothing 204)))

(define-team! "GET" "/members"
  (lambda (c t org) (let-values (((l total) (found-page c "user" "user.id IN (SELECT uid FROM team_user WHERE team_id = ?)" [(row-id t)] "user.full_name, user.name"))) (paged! c total #f) (ok (map (cut user-for c <>) l)))))
(define-team! "GET" "/members/:" (lambda (c t org name) (let (u (person c org name)) (if (in-team? (row-id u) t) (ok (user-for c u)) (missing)))))
(define-team! "PUT" "/members/:"
  (lambda (c t org name)
    (team-owner! c org)
    (let (u (person c org name))
      (change (lambda ()
                (if (and (by-invitation?) (not (eqv? (row-id u) (me c))) (not (member-of? (row-id u) (row-id org))))
                  (if (let (i (row "SELECT * FROM team_invite WHERE team_id = ? AND invited_id = ?" (row-id t) (row-id u))) (and i (live? i))) (stop 409 "This user is already invited to the team.") (invite! (call-user c) t u)) (add-member! t u)))) (nothing 204))))
(define-team! "DELETE" "/members/:" (lambda (c t org name) (team-owner! c org) (let (u (person c org name)) (change (lambda () (remove-member! t (row-id u)))) (nothing 204))))

(define-team! "GET" "/repos"
  (lambda (c t org)
    (let-values (((seen values*) (seen-condition c)))
      (let-values (((l total) (found-page c "repository" (string-append "repository.id IN (SELECT repo_id FROM team_repo WHERE team_id = ?) AND " seen) (cons (row-id t) values*) "repository.name"))) (paged! c total #f) (ok (repo-rows c l))))))
(define-team! "GET" "/repos/:/:" (lambda (c t org owner name) (enter-repo! c owner name) (if (has-repo? t (call-repo c)) (ok (repo-json c (call-repo c))) (missing))))
;; by the organisation's owners, or by who administers the repository when the organisation lets them
(def (team-repo! c org owner name)
  (enter-repo! c owner name) (whole-token! c)
  (unless (or (owner? c org) (and (admin? c) (on? (hash-ref org 'repo_admin_change_team_access)))) (stop 403 "user should be an owner of the organization, or an admin of the repository where that is enough")))
(define-team! "PUT" "/repos/:/:" (lambda (c t org owner name) (team-repo! c org owner name) (change (lambda () (add-team-repo! t (call-repo c)))) (nothing 204)))
(define-team! "DELETE" "/repos/:/:" (lambda (c t org owner name) (team-repo! c org owner name) (change (lambda () (remove-team-repo! t (call-repo c)))) (nothing 204)))

;;; Labels, for all its repositories

(def (org-label-json l org) (label-json l (let (t (make-hash-table)) (hash-put! t 'owner_name (hash-ref org 'name)) t)))
(def (org-label org id) (row "SELECT * FROM label WHERE org_id = ? AND id = ?" (row-id org) (whole-number id)))
(define-org! "GET" "/labels"
  (lambda (c org)
    (let (order (assoc (asked c "sort") '(("reversealphabetically" . "name DESC") ("leastissues" . "num_issues") ("mostissues" . "num_issues DESC"))))
      (let-values (((l total) (page-or-all c "label" "org_id = ?" [(row-id org)] (if order (cdr order) "name")))) (paged! c total #f) (ok (map (cut org-label-json <> org) l))))))
(define-org! "GET" "/labels/:"
  (lambda (c org id) (signed! c) (ok (org-label-json (or (if (rx-find "^-?[0-9]{1,15}$" id) (org-label org id) (row "SELECT * FROM label WHERE org_id = ? AND name = ?" (row-id org) id)) (missing)) org))))
(define-org! "POST" "/labels"
  (lambda (c org)
    (owner! c org)
    (let* ((given (body c (cons* '("name" text #t) '("color" text #t) label-fields))) (colour (colour-asked (string-trim (given "color")))) (now (current-seconds)))
      (when (blank-text? (given "name")) (stop 422 "[name]: Required"))
      (let (id (insert! "label" 'repo_id 0 'org_id (row-id org) 'name (given "name") 'exclusive (if (given "exclusive") 1 0) 'description (or (given "description") "") 'color colour 'num_issues 0 'num_closed_issues 0 'created_unix now 'updated_unix now 'archived_unix (if (given "is_archived") now 0)))
        (json 201 (org-label-json (row "SELECT * FROM label WHERE id = ?" id) org))))))
(define-org! "PATCH" "/labels/:"
  (lambda (c org id)
    (owner! c org)
    (let* ((given (body c label-fields)) (l (or (org-label org id) (missing))) (kept (lambda (name) (or (given name) (text (hash-ref l (string->symbol name)))))) (colour (colour-asked (kept "color"))))
      (when (blank-text? (kept "name")) (stop 422 "[name]: Required"))
      (change (lambda () (change-label! l (kept "name") (kept "description") colour (given "exclusive" (on? (hash-ref l 'exclusive))) (given "is_archived" (> (or (hash-ref l 'archived_unix) 0) 0)))))
      (ok (org-label-json (org-label org id) org)))))
(define-org! "DELETE" "/labels/:" (lambda (c org id) (owner! c org) (let (l (org-label org id)) (when l (change (lambda () (delete-label! (row-id l)))))) (nothing 204)))

;;; Who the organisation doesn't want to hear from

(def (blocked-by c who)
  (let-values (((l total) (page-or-all c "forgejo_blocked_user" "user_id = ?" [(row-id who)] "id"))) (paged! c total #f) (ok (map (lambda (b) (vector "block_id" (hash-ref b 'block_id) "created_at" (time-of (hash-ref b 'created_unix)))) l))))
(def (blocking c who name how)
  (let (u (person c who name)) (when (organization? u) (stop 422 (string-append (hash-ref u 'name) " is an organization not a user"))) (change (lambda () (how who (row-id u)))) (nothing 204)))
(define-org! "GET" "/list_blocked" (lambda (c org) (owner! c org) (blocked-by c org)))
(define-org! "PUT" "/block/:" (lambda (c org name) (owner! c org) (blocking c org name block!)))
(define-org! "PUT" "/unblock/:" (lambda (c org name) (owner! c org) (blocking c org name unblock!)))
;; the same for oneself
(define-api! "GET" "user/list_blocked" ["user"] (lambda (c) (signed! c) (own-too! c) (blocked-by c (call-user c))))
(define-api! "PUT" "user/block/:" ["user"] (lambda (c name) (signed! c) (private-too! c) (blocking c (call-user c) name block!)))
(define-api! "PUT" "user/unblock/:" ["user"] (lambda (c name) (signed! c) (private-too! c) (blocking c (call-user c) name unblock!)))
