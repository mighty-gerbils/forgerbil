;;; integration-pages.ss: /user/settings/authorized-integrations: whose tokens this server takes for somebody
;;; (routers/web/user/setting/authorized_integrations*.go). Two ways to describe one: for workflows of this server, and in general.
(import "../text/lists" :std/net/http/server :std/net/uri :std/string/misc "../text/patterns" "../template/value" "settings" "locale" "helpers" "db" "glob" "model" "web" "page"
        (only-in "accounts" words normal-scopes) (only-in "issue-write" id-of) (only-in "issue-forms" whole) (only-in "issues" set-field!) (only-in "settings-pages" define-page! define-post! define-pages-below! link-to told sent-on wrong! repos-named theirs small-repo whole-list repo-scopes bad)
        "integrations")
(export #t)

(def actions-ui "forgejo-actions-local")
(def (ui-object id icon words) (new-object 'UI 'UIIdentifier id 'Icon (lambda (size) (html (icon-svg icon size "img"))) 'Label (lambda _ (tr words))))
(def (icon-svg name size class) (go-text (svg name size class)))
(def (uis) (list (ui-object actions-ui "gitea-forgejo" "settings.authorized_integration.ui.forgejo_actions_local") (ui-object "generic" "octicon-cloud" "settings.authorized_integration.ui.generic")))
(def (used? r) (> (hash-ref r 'updated_unix) (hash-ref r 'created_unix)))
(def (titled! rq) (put! rq 'Title (tr-text "settings.authorized_integrations") 'PageIsSettingsAuthorizedIntegrations #t))
(define-page! "authorized-integrations"
  (lambda (rq u _)
    (titled! rq)
    (put! rq 'UIs (uis)
      'AuthorizedIntegrations (map (lambda (r) (new-object 'AuthorizedIntegration 'ID (id-of r) 'UI (hash-ref r 'ui) 'Name (text (hash-ref r 'name)) 'CreatedUnix (hash-ref r 'created_unix) 'UpdatedUnix (hash-ref r 'updated_unix) 'HasBeenUsed (used? r)
                                                 'HasRecentActivity (and (used? r) (> (+ (hash-ref r 'updated_unix) 604800) (current-seconds)))))
                                   (integrations-of u)))
    (page rq 200 "user/settings/authorized_integrations")))
(define-post! "authorized-integrations/delete"
  (lambda (rq u f)
    (let ((id (whole (let (s (form-value f "id")) (if (string=? s "") (query rq "id") s)))) (at (link-to "authorized-integrations")))
      (if (in-transaction (lambda () (delete-integration! u id))) (begin (log-line "authorized integration deleted: " (hash-ref u 'name)) (sent-on rq at "success" (words "settings.authorized_integration.deleted"))) (sent-on rq at "error" (words "error.not_found"))))))

;;; The form. It is built up with several requests, as that of tokens is; fields: of the address, or of a form that was wrong

(def (values-of fields name) (filter-map (lambda (p) (and (string=? (car p) name) (not (string=? (or (cdr p) "") "")) (cdr p))) fields))
(def (number-of fields name) (whole (form-value fields name)))
(def (page-of fields to was) (min 100000 (let ((to (number-of fields to)) (was (number-of fields was))) (cond ((> to 0) to) ((> was 0) was) (else 1)))))
(def (found-repos u q but page more)        ; => repositories, pages
  (let*-values (((condition values*) (theirs u q but)) ((condition) (string-append condition more)) ((total) (apply value (string-append "SELECT count(*) FROM repository WHERE " condition) values*)))
    (values (map (lambda (r) (small-repo r (user-by-id (hash-ref r 'owner_id)))) (apply rows (string-append "SELECT repository.* FROM repository WHERE " condition " ORDER BY repository.name, repository.id LIMIT 10 OFFSET ?") (append values* [(* 10 (- page 1))])))
            (pagination total 10 page 3))))
(def (named-or-bad names u) (or (repos-named names u) (raise (bad "getSelectedRepos\n"))))
(def (form-page rq u ui new? fields)
  (let* ((of (cut form-value fields <>)) (add (of "add_selected_repo")) (less (of "remove_selected_repo")) (names (whole-list (filter (lambda (n) (not (string=? n less))) (append (values-of fields "selected_repo") (if (string=? add "") [] [add]))) 200)) (chosen (named-or-bad names u))
         (source (joined (first-of* (values-of fields "source_repo")) "")) (scopes (values-of fields "scope")))
    (titled! rq)
    (let-values (((l pages) (found-repos u (of "repo_search") (map (lambda (p) (id-of (car p))) chosen) (page-of fields "set_page" "page") "")))
      (put! rq 'IsNew new? 'Categories (append '("activitypub") (if (on? (hash-ref u 'is_admin)) '("admin") []) '("issue" "misc" "notification" "organization" "package" "repository" "user"))
        'SelectedRepos (map (lambda (p) (small-repo (car p) (cdr p))) chosen) 'Repos l 'Page pages
        'Form (new-object 'Form 'Name (of "name") 'Description (of "description") 'Audience (of "audience") 'Resource (of "resource") 'Scope scopes 'ScopeAll (and (or (member "all" scopes) (not (string=? (of "scope_all") ""))) #t) 'RepoSearch (of "repo_search")
                'Issuer (of "issuer") 'ClaimRules (of "claim_rules") 'SourceRepo source 'WorkflowFile (of "workflow_file") 'GitRef (of "git_ref") 'Event (values-of fields "event") 'ActionRepoSearch (of "action_repo_search"))))
    (when (string=? ui actions-ui)
      (if (string=? source "")
        (let-values (((l pages) (found-repos u (of "action_repo_search") [] (page-of fields "action_set_page" "action_page") " AND repository.id IN (SELECT repo_id FROM repo_unit WHERE type = 10)"))) (put! rq 'ActionsRepos l 'ActionsPage pages))
        (let (r (car (named-or-bad [source] u))) (put! rq 'SourceRepo (small-repo (car r) (cdr r))))))
    (page rq 200 (string-append "user/settings/authorized_integrations/" (if (string=? ui actions-ui) "actions_local" "generic") "/view"))))
(def (first-of* l) (if (null? l) [] [(car l)]))
;; nothing in it yet: what is there is shown
(def (empty? ui fields) (andmap (lambda (n) (null? (values-of fields n))) (append '("name" "description" "audience" "resource" "selected_repo" "scope") (if (string=? ui actions-ui) '("source_repo" "workflow_file" "git_ref") '("issuer" "claim_rules")))))

(def (fields-of u r)                        ; an integration as the form that would make it
  (let* ((scopes (string-split (text (hash-ref r 'scope)) #\,)) (rules (or (stored-rules (text (hash-ref r 'claim_rules))) [])))
    (append (list (cons "name" (text (hash-ref r 'name))) (cons "description" (text (hash-ref r 'description))) (cons "audience" (hash-ref r 'audience)) (cons "issuer" (hash-ref r 'issuer)) (cons "claim_rules" (indented-json (rules-json rules) 2))
                  (cons "resource" (cond ((not (on? (hash-ref r 'resource_all_repos))) "repo-specific") ((member "public-only" scopes) "public-only") (else "all"))))
            (map (cut cons "scope" <>) scopes)
            (filter-map (lambda (x) (let ((name (seen-name u (hash-ref x 'repo_id)))) (and name (cons "selected_repo" name)))) (rows "SELECT repo_id FROM authorized_integ_resource_repo WHERE integ_id = ? ORDER BY id" (id-of r)))
            (if (string=? (hash-ref r 'ui) actions-ui)
              (append-all
               (map (lambda (rule)
                      (let ((is? (lambda (name compare) (and (string=? (claim-rule-claim rule) name) (string=? (claim-rule-compare rule) compare)))) (v (claim-rule-value rule)))
                        (cond ((is? "repository_id" "eq") (let (name (seen-name u (whole v))) (if (and name (ormap (lambda (o) (and (string=? (claim-rule-claim o) "repository_owner_id") (equal? (claim-rule-value o) (number->string (hash-ref (repo-by-id (whole v)) 'owner_id))))) rules)) [(cons "source_repo" name)] [])))
                              ((is? "repository_owner_id" "eq") []) ((is? "workflow" "glob") [(cons "workflow_file" v)]) ((is? "ref" "glob") [(cons "git_ref" v)]) ((is? "event_name" "in") (map (cut cons "event" <>) (claim-rule-values* rule)))
                              (else (raise (plain 500 "This integration has rules its page doesn't know.\n"))))))
                    rules))
              []))))
(def (seen-name u id) (let* ((r (repo-by-id id)) (o (and r (user-by-id (hash-ref r 'owner_id))))) (and o (at-least? (access-mode u o r) 1) (string-append (hash-ref r 'owner_name) "/" (hash-ref r 'name)))))

;; what the form asks for => issuer, rules; or raises: (field words) to mark and say
(def (asked-rules u ui f)
  (let ((of (cut form-value f <>)) (no (lambda (field key . args) (raise (list 'field field (apply words (string-append "settings.authorized_integration." key) args))))))
    (if (not (string=? ui actions-ui))
      (values (of "issuer") (with-catch (lambda (e) (if (and (pair? e) (eq? (car e) 'rules)) (no 'Err_ClaimRules "claim_rules.invalid" (string-append "invalid claim rules: " (cdr e))) (raise e))) (lambda () (read-rules (of "claim_rules")))))
      (let ((source (values-of f "source_repo")) (pattern (lambda (name field claim key) (let (s (of name)) (cond ((string=? s "") []) ((and (<= (string-length s) 1000) (glob s)) (list (make-claim-rule claim "glob" s [] #f))) (else (no field (string-append "forgejo_actions_local." key ".error") "invalid glob")))))))
        (when (null? source) (no 'Err_SourceRepo "forgejo_actions_local.repo.required"))
        (let ((repo (caar (named-or-bad [(car source)] u))) (events (whole-list (values-of f "event") 100)) (is (lambda (claim v) (make-claim-rule claim "eq" (number->string v) [] #f))))
          (values local-issuer (append (list (is "repository_id" (id-of repo)) (is "repository_owner_id" (hash-ref repo 'owner_id))) (pattern "workflow_file" 'Err_WorkflowFile "workflow" "workflow_file") (pattern "git_ref" 'Err_GitRef "ref" "git_ref")
                                       (if (null? events) [] (list (make-claim-rule "event_name" "in" "" events #f))))))))))
(def (save-form rq u ui r f)                ; r: the row, or #f: a new one
  (with-catch
   (lambda (e) (if (and (pair? e) (eq? (car e) 'field)) (begin (for-each (lambda (k) (put! rq k #t)) (let (k (cadr e)) (if (list? k) k [k]))) (wrong! rq (caddr e)) (form-page rq u ui (not r) (if r (cons (cons "audience" (hash-ref r 'audience)) (filter (lambda (p) (not (string=? (car p) "audience"))) f)) f))) (raise e)))
   (lambda ()
     (let*-values (((issuer rules) (asked-rules u ui f)) ((name) (string-trim (form-value f "name"))) ((about) (string-trim (form-value f "description"))) ((resource) (form-value f "resource")) ((scopes) (or (normal-scopes (values-of f "scope")) (raise (bad "No such scope.\n"))))
                   ((some?) (not (member resource '("all" "public-only")))) ((repos) (and some? (if (string=? resource "repo-specific") (map (lambda (p) (id-of (car p))) (named-or-bad (whole-list (values-of f "selected_repo") 200) u)) [])))
                   ((scopes) (if (and (string=? resource "public-only") (not (member "public-only" scopes))) (cons "public-only" scopes) scopes)) ((no) (lambda (fields key . args) (raise (list 'field fields (apply words (string-append "settings.authorized_integration." key) args))))))
       (when (string=? name "") (no 'Err_Name "name.required"))
       (when (or (> (string-length name) 255) (> (string-length about) 65535)) (raise (list 'field 'Err_Name (words "form.max_size_error" "255"))))
       (unless (string=? issuer local-issuer)
         (with-catch (lambda (e) (if (and (pair? e) (eq? (car e) 'issuer)) (no 'Err_Issuer "issuer.invalid" (string-append "invalid issuer: " (cdr e))) (raise e))) (lambda () (issuer-keys issuer))))
       (when (and some? (null? repos)) (no 'Err_SelectedRepo "specified_repos_none"))
       (when (and some? (member "public-only" scopes)) (no 'Err_SelectedRepo "specified_repos_and_public_only"))
       (when (and some? (not (andmap (cut member <> repo-scopes) scopes))) (no '(Err_SelectedRepo Err_Scope) "specified_repos_and_invalid_scope"))
       (let (id (in-transaction (lambda () (if r (begin (change-integration! r name about issuer rules scopes repos) (id-of r)) (new-integration! u ui name about issuer rules scopes repos)))))
         (log-line "authorized integration " (if r "changed: " "made: ") (hash-ref u 'name))
         (if r (redirect (link-to "authorized-integrations")) (told rq (link-to (string-append "authorized-integrations/" ui "/" (number->string id))) "success" (words "settings.authorized_integration.create_success" name))))))))
(define-pages-below! "authorized-integrations"
  (lambda (rq u names f)
    (let ((ui (and (= (length names) 2) (member (car names) ["generic" actions-ui]) (car names))) (get? (member (rq-method rq) '("GET" "HEAD"))))
      (cond
       ((not ui) (not-found rq))
       ((string=? (cadr names) "new") (if get? (form-page rq u ui #t (if (empty? ui (rq-query rq)) (append (list (cons "resource" "all") (cons "claim_rules" "{\n  \"rules\":[]\n}")) (filter (lambda (p) (not (member (car p) '("resource" "claim_rules")))) (rq-query rq))) (rq-query rq))) (save-form rq u ui #f f)))
       ((integration-row u ui (whole (cadr names))) => (lambda (r) (if get? (form-page rq u ui #f (if (empty? ui (rq-query rq)) (append (fields-of u r) (rq-query rq)) (rq-query rq))) (save-form rq u ui r f))))
       (else (not-found rq))))))
