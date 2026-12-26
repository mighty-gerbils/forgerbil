;;; source-pages.ss: /admin/auths: where accounts come from besides this database (routers/web/admin/auths.go). `admin-page` has let only administrators in.
;;; Not here: PAM, which this server can't ask. Unlike Forgejo a source keeps its type, whatever a form says.
(import "../text/lists" :std/string/misc "../text/patterns" "../template/value" "locale" "helpers" "db" (only-in "model" text on?) "web" "page" (only-in "issue-forms" yes? whole longer?) (only-in "issue-write" id-of) (only-in "settings-pages" told sent-on) (only-in "accounts" words) (only-in "signing" wrong!) (only-in "ldap" ldap-filter) "sources" "providers")
(export source-objects source-pages source-forms chosen-source form-fault silent-service)

;;; For the pages

(def protocols '("Unencrypted" "LDAPS" "StartTLS"))
(def (type-object n) (new-object 'Type 'Int n))
(def (config-object source)
  (let* ((cfg (config-of source)) (x (new-object 'Config)) (table (object-fields x)) (put (lambda (k v) (hash-put! table k v))))
    (hash-for-each (lambda (k v) (put (string->symbol k) v)) cfg)
    (case (hash-ref source 'type)
      ((2 5) (let (n (hash-ref cfg "SecurityProtocol")) (put 'SecurityProtocol (type-object n)) (put 'SecurityProtocolName (if (<= 0 n 2) (list-ref protocols n) "")) (put 'UsePagedSearch (> (hash-ref cfg "SearchPageSize") 0))))
      ((6)
       (put 'Scopes (let (l (hash-ref cfg "Scopes")) (if (list? l) (filter string? l) [])))
       (put 'CustomURLMapping (let (t (hash-ref cfg "CustomURLMapping")) (and (hash-table? t) (apply new-object 'CustomURLMapping (append-all (map (lambda (k) [(string->symbol k) (let (v (hash-get t k)) (if (string? v) v ""))]) '("AuthURL" "TokenURL" "ProfileURL" "EmailURL" "Tenant")))))))))
    x))
(def (source-object s cfg?)
  (let* ((of (cut hash-ref s <>)) (type (or (of 'type) 0)) (is (lambda (n) (eqv? type n))) (cfg (and cfg? (config-object s))))
    (new-object 'Source 'ID (of 'id) 'Name (text (of 'name)) 'Type (type-object type) 'TypeName (let (t (assv type type-names)) (if t (cdr t) "")) 'IsActive (and (on? (of 'is_active)) #t) 'IsSyncEnabled (and (on? (of 'is_sync_enabled)) #t) 'CreatedUnix (or (of 'created_unix) 0) 'UpdatedUnix (or (of 'updated_unix) 0)
      'IsLDAP (is 2) 'IsDLDAP (is 5) 'IsSMTP (is 3) 'IsPAM (is 4) 'IsOAuth2 (is 6) 'Cfg (or cfg #f) 'SkipVerify (and cfg (let (v (field cfg 'SkipVerify [])) (eq? v #t))))))
(def (source-objects) (map (cut source-object <> #f) (rows "SELECT * FROM login_source ORDER BY id")))
(def (item name n) (new-object 'Item 'Name name 'Type (type-object n)))
(def (heading! rq key) (put! rq 'Title (tr-text key) 'PageIsAdminAuthentications #t))
(def (choices! rq)
  (put! rq 'AuthSources (map (lambda (n) (item (cdr (assv n type-names)) n)) '(2 5 3 6)) 'SecurityProtocols (map item protocols '(0 1 2)) 'SMTPAuths ["PLAIN" "LOGIN" "CRAM-MD5"] 'OAuth2Providers (map kind-shown kinds)))
(def (new-page rq) (heading! rq "admin.auths.new") (choices! rq) (page rq 200 "admin/auth/new"))
(def (edit-page rq s)
  (heading! rq "admin.auths.edit") (choices! rq)
  (let (cfg (config-of s))
    (put! rq 'Source (source-object s #t) 'HasTLS (case (hash-ref s 'type) ((2 5) (> (hash-ref cfg "SecurityProtocol") 0)) ((3) #t) (else #f)))
    (when (eqv? (hash-ref s 'type) 6) (put! rq 'CurrentOAuth2Provider (let (k (kind-named (hash-ref cfg "Provider"))) (if k (kind-shown k) (new-object 'Provider 'Name (hash-ref cfg "Provider") 'DisplayName (hash-ref cfg "Provider") 'IconHTML (lambda _ "") 'CustomURLSettings #f 'CanProvideSSHKeys #f))))))
  (page rq 200 "admin/auth/edit"))
(def (with-source rq id then) (let (s (and (rx-find "^[0-9]{1,15}$" id) (source-by-id (string->number id)))) (if s (then s) (not-found rq))))
(def (source-pages rq rest)
  (match rest
    ([] (heading! rq "admin.authentication") (let (l (source-objects)) (put! rq 'Sources l 'Total (length l))) (page rq 200 "admin/auth/list"))
    (["new"] (put! rq 'type 2 'CurrentTypeName (cdr (assv 2 type-names)) 'CurrentSecurityProtocol (car protocols) 'smtp_auth "PLAIN" 'is_active #t 'is_sync_enabled #t 'oauth2_provider (kind-name (car kinds))) (new-page rq))
    ([id] (with-source rq id (cut edit-page rq <>)))
    (else (not-found rq))))

;;; Forms

;; a source's field and the form's: a text, a number, yes or no
(def for-directory
  '(("Name" "name" text) ("Host" "host" text) ("Port" "port" number) ("SecurityProtocol" "security_protocol" number) ("SkipVerify" "skip_verify" yes) ("BindDN" "bind_dn" text) ("BindPassword" "bind_password" text) ("UserBase" "user_base" text) ("UserDN" "user_dn" text) ("DefaultDomainName" "default_domain_name" text)
    ("AttributeUsername" "attribute_username" text) ("AttributeName" "attribute_name" text) ("AttributeSurname" "attribute_surname" text) ("AttributeMail" "attribute_mail" text) ("AttributesInBind" "attributes_in_bind" yes) ("AttributeSSHPublicKey" "attribute_ssh_public_key" text) ("AttributeAvatar" "attribute_avatar" text)
    ("SearchPageSize" "search_page_size" number) ("Filter" "filter" text) ("AdminFilter" "admin_filter" text) ("RestrictedFilter" "restricted_filter" text) ("AllowDeactivateAll" "allow_deactivate_all" yes) ("GroupsEnabled" "groups_enabled" yes) ("GroupDN" "group_dn" text) ("GroupFilter" "group_filter" text) ("GroupMemberUID" "group_member_uid" text)
    ("GroupTeamMap" "group_team_map" text) ("GroupTeamMapRemoval" "group_team_map_removal" yes) ("UserUID" "user_uid" text) ("SkipLocalTwoFA" "skip_local_two_fa" yes)))
(def for-mail
  '(("Auth" "smtp_auth" text) ("Host" "smtp_host" text) ("Port" "smtp_port" number) ("AllowedDomains" "allowed_domains" text) ("ForceSMTPS" "force_smtps" yes) ("SkipVerify" "skip_verify" yes) ("HeloHostname" "helo_hostname" text) ("DisableHelo" "disable_helo" yes) ("SkipLocalTwoFA" "skip_local_two_fa" yes)))
(def for-service
  '(("Provider" "oauth2_provider" text) ("ClientID" "oauth2_key" text) ("ClientSecret" "oauth2_secret" text) ("OpenIDConnectAutoDiscoveryURL" "open_id_connect_auto_discovery_url" text) ("IconURL" "oauth2_icon_url" text) ("AttributeSSHPublicKey" "oauth2_attribute_ssh_public_key" text)
    ("RequiredClaimName" "oauth2_required_claim_name" text) ("RequiredClaimValue" "oauth2_required_claim_value" text) ("GroupClaimName" "oauth2_group_claim_name" text) ("AdminGroup" "oauth2_admin_group" text) ("GroupTeamMap" "oauth2_group_team_map" text) ("GroupTeamMapRemoval" "oauth2_group_team_map_removal" yes)
    ("DynGroupMaps" "oauth2_dyn_group_maps" text) ("DynGroupMapsRemoval" "oauth2_dyn_group_maps_removal" yes) ("QuotaGroupClaimName" "oauth2_quota_group_claim_name" text) ("QuotaGroupMap" "oauth2_quota_group_map" text) ("QuotaGroupMapRemoval" "oauth2_quota_group_map_removal" yes) ("RestrictedGroup" "oauth2_restricted_group" text)
    ("SkipLocalTwoFA" "skip_local_two_fa" yes) ("AllowUsernameChange" "allow_username_change" yes)))
(def own-addresses '(("AuthURL" . "oauth2_auth_url") ("TokenURL" . "oauth2_token_url") ("ProfileURL" . "oauth2_profile_url") ("EmailURL" . "oauth2_email_url") ("Tenant" . "oauth2_tenant")))
(def (said f name kind) (let (s (form-value f name)) (case kind ((number) (max 0 (whole s))) ((yes) (yes? s)) (else (if (member name '("oauth2_key" "oauth2_secret")) (string-trim s) s)))))
(def (config-from type f)
  (let (t (make-hash-table-string))
    (for-each (lambda (l) (hash-put! t (car l) (said f (cadr l) (caddr l)))) (case type ((2 5) for-directory) ((3) for-mail) (else for-service)))
    (case type
      ((2 5) (hash-put! t "Enabled" #t) (unless (yes? (form-value f "use_paged_search")) (hash-put! t "SearchPageSize" 0)))
      ((6)
       (hash-put! t "Scopes" (let (l (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split (form-value f "oauth2_scopes") #\,)))) (and (pair? l) l)))
       (hash-put! t "CustomURLMapping" (and (yes? (form-value f "oauth2_use_custom_url")) (list->vector (append-all (map (lambda (p) (let (s (string-trim (form-value f (cdr p)))) (if (string=? s "") [] [(car p) s]))) own-addresses)))))))
    t))
;; what was typed stays in the form for a new one
(def (typed-all! rq f)
  (for-each (lambda (l) (put! rq (string->symbol (cadr l)) (said f (cadr l) (caddr l)))) (append for-directory for-mail for-service (map (lambda (p) [(car p) (cdr p) 'text]) own-addresses) '(("" "type" number) ("" "use_paged_search" yes) ("" "oauth2_scopes" text) ("" "oauth2_use_custom_url" yes) ("" "is_active" yes) ("" "is_sync_enabled" yes)))))
(def (bad-filter? s needed?)
  (let (s (string-trim s)) (if (member s '("" "*")) (and needed? (string=? s "")) (with-catch (lambda (_) #t) (lambda () (ldap-filter (text-subst s "%s" "x")) #f)))))
;; => [words mark …], or #f
(def (form-fault type name cfg id)
  (let* ((of (lambda (k) (let (v (hash-get cfg k)) (if (string? v) v "")))) (mapping (lambda (key) [(string-append (tr-text key) (tr-text "form.invalid_group_team_map_error" "it has to be {\"group\": {\"organisation\": [\"team\"]}}"))])))
    (cond
     ((string=? name "") [(string-append (tr-text "form.Name") (tr-text "form.require_error")) 'Err_Name]) ((longer? name 30) [(string-append (tr-text "form.Name") (tr-text "form.max_size_error" "30")) 'Err_Name])
     ((name-taken? name id) [(tr "admin.auths.login_source_exist" name) 'Err_Name])
     ((and (memv type '(2 5)) (not (<= 0 (hash-ref cfg "SecurityProtocol") 2))) ["There is no such security protocol." 'Err_SecurityProtocol])
     ((and (memv type '(2 3 5)) (not (<= 1 (hash-ref cfg "Port") 65535))) ["A port is a number from 1 to 65535."])
     ((and (memv type '(2 3 5)) (string=? (string-trim (of "Host")) "")) ["Where is it? The host is missing."])
     ((and (memv type '(2 5)) (ormap (lambda (k) (bad-filter? (of k) (string=? k "Filter"))) '("Filter" "AdminFilter" "RestrictedFilter"))) => (lambda (_) ["One of the filters can't be read."]))
     ((and (eqv? type 3) (not (member (of "Auth") '("PLAIN" "LOGIN" "CRAM-MD5")))) ["This way to sign in at a mail server isn't known."])
     ((mapping-fault (of "GroupTeamMap")) (mapping (if (eqv? type 6) "form.Oauth2GroupTeamMap" "form.GroupTeamMap")))
     ((not (eqv? type 6)) #f)
     ((dynamic-fault (of "DynGroupMaps")) [(string-append (tr-text "form.Oauth2DynGroupMaps") ": it has to be a list of patterns like [\"{org}:{team}\"]")]) ((quota-fault (of "QuotaGroupMap")) [(string-append (tr-text "form.Oauth2QuotaGroupMap") ": it has to be {\"group\": [\"quota group\"]}")])
     ((not (kind-named (of "Provider"))) ["This service isn't known here."])
     ((and (string=? (of "Provider") "openidConnect") (not (rx-find "^https?://[^/?#]" (of "OpenIDConnectAutoDiscoveryURL")))) [(tr "admin.auths.invalid_openIdConnectAutoDiscoveryURL") 'Err_DiscoveryURL])
     ((ormap (lambda (p) (let (t (hash-get cfg "CustomURLMapping")) (and (vector? t) (let (m (member (car p) (vector->list t))) (and m (not (string=? (car p) "Tenant")) (not (rx-find "^https?://[^/?#]" (cadr m)))))))) own-addresses) ["The addresses of the service have to begin with http:// or https://."])
     (else #f))))
;; asks the service, so not within a transaction
(def (silent-service type active? cfg) (and (eqv? type 6) active? (string=? (hash-ref cfg "Provider") "openidConnect") (check-discovery cfg)))
(def (source-forms rq me rest f)
  (match rest
    (["new"]
     (let* ((type (whole (form-value f "type"))) (name (form-value f "name")) (active? (yes? (form-value f "is_active"))))
       (def (again l) (typed-all! rq f) (put! rq 'CurrentTypeName (cdr (assv type type-names)) 'CurrentSecurityProtocol (let (n (whole (form-value f "security_protocol"))) (if (<= 0 n 2) (list-ref protocols n) "")) 'HasTLS (or (eqv? type 3) (> (whole (form-value f "security_protocol")) 0))) (apply wrong! rq l) (new-page rq))
       (if (not (memv type '(2 3 5 6))) (plain 400 "Accounts can't come from such a source.\n")
         (let (cfg (config-from type f))
           (cond ((form-fault type name cfg 0) => again) ((silent-service type active? cfg) => (lambda (why) (again [(tr "admin.auths.unable_to_initialize_openid" why) 'Err_DiscoveryURL])))
                 (else (in-transaction (lambda () (add-source! type name active? (yes? (form-value f "is_sync_enabled")) cfg))) (log-line "new source of accounts: " name ", by " (hash-ref me 'name)) (told rq "/admin/auths" "success" (words "admin.auths.new_success" name))))))))
    ([id]
     (with-source rq id
       (lambda (s)
         (let* ((type (hash-ref s 'type)) (name (form-value f "name")) (active? (yes? (form-value f "is_active"))) (cfg (and (memv type '(2 3 5 6)) (config-from type f))))
           (def (again l) (apply wrong! rq l) (edit-page rq s))
           (cond ((not cfg) (again ["This kind of source can only be deleted here."])) ((form-fault type name cfg (id-of s)) => again) ((silent-service type active? cfg) => (lambda (why) (again [(tr "admin.auths.unable_to_initialize_openid" why) 'Err_DiscoveryURL])))
                 (else (in-transaction (lambda () (change-source! s name active? (yes? (form-value f "is_sync_enabled")) cfg))) (log-line "source of accounts changed: " name ", by " (hash-ref me 'name)) (told rq (string-append "/admin/auths/" id) "success" (words "admin.auths.update_success"))))))))
    ([id "delete"]
     (with-source rq id
       (lambda (s)
         (if (in-transaction (lambda () (and (not (source-used? s)) (begin (delete-source! s) #t))))
           (begin (log-line "source of accounts deleted: " (hash-ref s 'name) ", by " (hash-ref me 'name)) (sent-on rq "/admin/auths" "success" (words "admin.auths.deletion_success")))
           (sent-on rq (string-append "/admin/auths/" id) "error" (words "admin.auths.still_in_used"))))))
    (else (not-found rq))))

;; "2-7": a type and a source, from the forms of accounts; "0-0": none. => its row, 'local, or #f: there is no such source
(def (chosen-source s)
  (cond ((member s '("" "0-0" "1-0")) 'local) ((rx-find "^[0-9]{1,2}-([0-9]{1,15})$" s) => (lambda (m) (source-by-id (string->number (cadr m))))) (else #f)))
