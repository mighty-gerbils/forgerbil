;;; sources.ss: where accounts come from besides this database (models/auth/source.go, services/auth/source): LDAP and mail servers that say whether
;;; a password is right, and groups there that become teams or quota groups here. A SECURITY BOUNDARY: what an administrator wrote into
;;; login_source decides who gets in. Another server is asked before a transaction begins, never within one.
;;; Unlike Forgejo: no password goes over an open line to another machine's mail server; the last administrator stays one whatever a source says;
;;; a right password is known again for a minute.
(import "../text/lists" :std/error :std/net/smtp (only-in :std/net/ssl default-client-ssl-context insecure-client-ssl-context) :std/string/misc (only-in :std/encoding/json string->json JSONReadOptions) :std/encoding/hex :std/encoding/base64 (only-in :std/crypto/digest sha256) (only-in :std/crypto/random random-bytes)
        "../text/patterns" "../template/value" "settings" "helpers" "db" "model" (only-in "web" keep-elsewhere! keep-not-asked! log-line good-key) "orgs" "accounts" "sealed" "ldap" "smtp" (only-in "pictures" give-picture! picture-fault) (only-in "people-changes" set-account! set-main-email!) (only-in "issue-write" insert! id-of now) (only-in "tasks" define-task!))
(export type-names config-of config-text source-by-id sources-of-type active-provider name-taken? add-source! change-source! delete-source! source-used?
        find-person sync-source! outside-user! mapping-fault dynamic-fault quota-fault teams-by-groups! quota-by-groups! sync-keys! take-picture! source-of skips-factor? flags-say! carefully set? linked-by unlink-source!)

;;; The rows

(def type-names '((2 . "LDAP (via BindDN)") (5 . "LDAP (simple auth)") (3 . "SMTP") (6 . "OAuth2") (4 . "PAM") (8 . "Remote")))
;; what a source of a type says, in the order Forgejo writes it. ? at its end: left out when it is empty
(def fields
  (hash (2 '(("Name" . "") ("Host" . "") ("Port" . 0) ("SecurityProtocol" . 0) ("SkipVerify" . #f) ("BindDN" . "") ("BindPasswordEncrypt" . "") ("BindPassword" . "") ("UserBase" . "") ("UserDN" . "") ("DefaultDomainName" . "") ("AttributeUsername" . "") ("AttributeName" . "") ("AttributeSurname" . "")
             ("AttributeMail" . "") ("AttributesInBind" . #f) ("AttributeSSHPublicKey" . "") ("AttributeAvatar" . "") ("SearchPageSize" . 0) ("Filter" . "") ("AdminFilter" . "") ("RestrictedFilter" . "") ("Enabled" . #f) ("AllowDeactivateAll" . #f) ("GroupsEnabled" . #f) ("GroupDN" . "") ("GroupFilter" . "")
             ("GroupMemberUID" . "") ("GroupTeamMap" . "") ("GroupTeamMapRemoval" . #f) ("UserUID" . "") ("SkipLocalTwoFA" . #f)))
        (3 '(("Auth" . "") ("Host" . "") ("Port" . 0) ("AllowedDomains" . "") ("ForceSMTPS" . #f) ("SkipVerify" . #f) ("HeloHostname" . "") ("DisableHelo" . #f) ("SkipLocalTwoFA" . #f)))
        (4 '(("ServiceName" . "") ("EmailDomain" . "") ("SkipLocalTwoFA" . #f)))
        (6 '(("Provider" . "") ("ClientID" . "") ("ClientSecret" . "") ("OpenIDConnectAutoDiscoveryURL" . "") ("CustomURLMapping" . null) ("IconURL" . "") ("Scopes" . null) ("AttributeSSHPublicKey" . "") ("RequiredClaimName" . "") ("RequiredClaimValue" . "") ("GroupClaimName" . "") ("AdminGroup" . "")
             ("GroupTeamMap" . "") ("GroupTeamMapRemoval" . #f) ("DynGroupMaps" . "") ("DynGroupMapsRemoval" . #f) ("QuotaGroupClaimName" . "") ("QuotaGroupMap" . "") ("QuotaGroupMapRemoval" . #f) ("RestrictedGroup" . "") ("SkipLocalTwoFA" . #f) ("AllowUsernameChange" . #f)))
        (8 '(("URL" . "") ("MatchingSource" . "")))))
(def (fields-of type) (hash-ref fields (if (eqv? type 5) 2 type) []))
(def (as-json s) (with-catch false (lambda () (string->json s (JSONReadOptions object-as-hash: #t)))))
(def (secret-key) (string->utf8 (secret-setting "security.SECRET_KEY")))
(def (sealed-text s) (let (iv (random-bytes 16)) (hex-encode (u8vector-append iv (aes-cfb-encrypt (sha256 (secret-key)) iv (string->utf8 (base64-encode (string->utf8 s))))))))
(def (unsealed-text s)
  (with-catch (lambda (_) (log-line "error: a source's password can't be read: it was sealed with another SECRET_KEY") "")
    (lambda () (let (b (hex-decode s)) (utf8->string (base64-decode (utf8->string (aes-cfb-decrypt (sha256 (secret-key)) (subu8vector b 0 16) (subu8vector b 16 (u8vector-length b))))))))))
;; => a table: a value for each field
(def (config-of source)
  (let* ((s (text (hash-ref source 'cfg))) (read (as-json s)) (read (cond ((hash-table? read) read) ((string? read) (or (as-json read) (hash))) (else (hash)))) (t (make-hash-table-string))) ; written twice over by some old Gitea
    (for-each (lambda (f) (let (v (hash-get read (car f))) (hash-put! t (car f) (if (or (eq? (cdr f) 'null) (and (string? (cdr f)) (string? v)) (and (number? (cdr f)) (exact-integer? v)) (and (boolean? (cdr f)) (boolean? v))) (if (void? v) #f v) (if (eq? (cdr f) 'null) #f (cdr f)))))) (fields-of (hash-ref source 'type)))
    (let (sealed (hash-get t "BindPasswordEncrypt")) (when (and sealed (not (string=? sealed ""))) (hash-put! t "BindPassword" (unsealed-text sealed)) (hash-put! t "BindPasswordEncrypt" "")))
    t))
(def (void? v) (or (eq? v (void)) (eq? v 'null)))
(def (config-text type t)                   ; as Forgejo's json writes it
  (let (of (lambda (k usual) (let (v (hash-get t k)) (cond ((string=? k "BindPasswordEncrypt") (sealed-text (hash-ref t "BindPassword" ""))) ((string=? k "BindPassword") "") (v v) (else usual)))))
    (go-json (list->vector (append-all (map (lambda (f) (let (v (of (car f) (cdr f))) (if (and (string=? (car f) "SkipLocalTwoFA") (not v)) [] [(car f) (if (eq? v 'null) (void) v)]))) (fields-of type)))))))
(def (source-by-id id) (row "SELECT * FROM login_source WHERE id = ?" id))
(def (sources-of-type . types) (filter (lambda (s) (memv (hash-ref s 'type) types)) (rows "SELECT * FROM login_source ORDER BY id")))
(def (active-provider name) (row "SELECT * FROM login_source WHERE name = ? AND type = 6 AND is_active = 1" name))
(def (source-of u) (let (id (or (hash-ref u 'login_source) 0)) (and (> id 0) (source-by-id id))))
;; whoever comes by this source isn't asked for a second factor here: it has its own
(def (skips-factor? u) (let (s (and (memv (hash-ref u 'login_type) '(2 3 5)) (source-of u))) (and s (hash-ref (config-of s) "SkipLocalTwoFA" #f))))
(def (name-taken? name but) (and (value "SELECT id FROM login_source WHERE name = ? AND id <> ?" name but) #t))
(def (add-source! type name active? sync? config)
  (insert! "login_source" 'type type 'name name 'is_active (if active? 1 0) 'is_sync_enabled (if (and sync? (eqv? type 2)) 1 0) 'cfg (config-text type config) 'created_unix (current-seconds) 'updated_unix (current-seconds)))
(def (change-source! source name active? sync? config)
  (run! "UPDATE login_source SET name = ?, is_active = ?, is_sync_enabled = ?, cfg = ?, updated_unix = ? WHERE id = ?" name (if active? 1 0) (if sync? 1 0) (config-text (hash-ref source 'type) config) (current-seconds) (id-of source)))
(def (source-used? source) (and (or (value "SELECT id FROM user WHERE login_source = ? LIMIT 1" (id-of source)) (value "SELECT user_id FROM external_login_user WHERE login_source_id = ? LIMIT 1" (id-of source))) #t))
(def (delete-source! source) (run! "DELETE FROM forgejo_auth_token WHERE login_source_id = ?" (id-of source)) (run! "DELETE FROM login_source WHERE id = ?" (id-of source)))
(def (linked-by u) (rows "SELECT login_source.* FROM external_login_user JOIN login_source ON login_source.id = external_login_user.login_source_id WHERE external_login_user.user_id = ? ORDER BY login_source.id" (id-of u)))
(def (unlink-source! u source) (let (n (value "SELECT count(*) FROM external_login_user WHERE user_id = ? AND login_source_id = ?" (id-of u) source)) (and (> n 0) (begin (run! "DELETE FROM external_login_user WHERE user_id = ? AND login_source_id = ?" (id-of u) source) #t))))

;;; Somebody whom another server knows

(defstruct person (name full-name email keys admin? restricted? picture groups) final: #t) ; admin?, restricted?: 'unsaid: the source has no word on it; picture: bytes or #f

(def (set? s) (not (string=? (string-trim s) "")))
(def (filled-in template name) (text-subst (text-subst template "%[1]s" name) "%s" name))
(def (none-of? s letters) (not (find (lambda (c) (string-index letters c)) (string->list s))))
(def (full-name-of first last* name) (cond ((and (string=? first "") (string=? last* "")) name) ((string=? first "") last*) ((string=? last* "") first) (else (string-append first " " last*))))
(def (connected cfg use)
  (let (c (ldap-connect (hash-ref cfg "Host") (hash-ref cfg "Port") security: (case (hash-ref cfg "SecurityProtocol") ((1) 'tls) ((2) 'starttls) (else 'none)) insecure?: (hash-ref cfg "SkipVerify")))
    (unwind-protect (use c) (ldap-close! c))))
(def (bind-as-asker! c cfg) (let ((dn (hash-ref cfg "BindDN")) (password (hash-ref cfg "BindPassword"))) (unless (or (string=? dn "") (string=? password "")) (ldap-bind! c dn password))))
(def (attributes-wanted cfg) (filter set? (map (cut hash-ref cfg <>) '("AttributeUsername" "AttributeName" "AttributeSurname" "AttributeMail" "UserUID" "AttributeSSHPublicKey" "AttributeAvatar"))))
(def (fits? c dn filter cfg) (pair? (ldap-search c dn filter (filter* set? [(hash-ref cfg "AttributeName")]))))
(def (filter* f l) (filter f l))
(def (groups-of c cfg uid only?)            ; => the DNs of the groups somebody is in. only?: those app.ini … the source's filter lets count
  (let ((base (hash-ref cfg "GroupDN")) (rule (hash-ref cfg "GroupFilter")) (own (string-append "(" (hash-ref cfg "GroupMemberUID") "=" (ldap-escape uid) ")")))
    (if (not (and (none-of? rule "\x0;*\\") (none-of? base "\x0;()*\\'\"#+;<>") (string=? base (string-trim base)))) []
      (filter set? (map entry-dn (ldap-search c base (if (and only? (set? rule)) (string-append "(&(" rule ")" own ")") own) []))))))
(def (as-person c cfg e dn all-groups?)     ; => or #f: in none of the groups it takes
  (let* ((of (lambda (k) (let (a (hash-ref cfg k)) (if (set? a) (entry-text e a) "")))) (rule (lambda (k) (hash-ref cfg k))) (name (of "AttributeUsername")) (admin? (if (set? (rule "AdminFilter")) (fits? c dn (rule "AdminFilter") cfg) 'unsaid))
         (restricted? (cond ((or (eq? admin? #t) (not (set? (rule "RestrictedFilter")))) 'unsaid) ((string=? (rule "RestrictedFilter") "*") #t) (else (fits? c dn (rule "RestrictedFilter") cfg))))
         (uid (if (string=? (string-downcase (rule "UserUID")) "dn") (entry-dn e) (of "UserUID"))) (on? (rule "GroupsEnabled")) (groups (if on? (groups-of c cfg uid #t) [])) (picture (and (set? (rule "AttributeAvatar")) (entry-values e (rule "AttributeAvatar")))))
    (and (not (and on? (set? (rule "GroupFilter")) (null? groups)))
         (make-person name (full-name-of (of "AttributeName") (of "AttributeSurname") name) (of "AttributeMail") (if (set? (rule "AttributeSSHPublicKey")) (entry-texts e (rule "AttributeSSHPublicKey")) []) admin? restricted? (and (pair? picture) (car picture))
                      (if (and on? all-groups? (or (set? (rule "GroupTeamMap")) (rule "GroupTeamMapRemoval"))) (groups-of c cfg uid #f) groups)))))
;; is this password right at that server? => a person or #f
(def (find-person type cfg name password)
  (and (not (string=? password "")) (no-nul? password) (none-of? name "\x0;()*\\")
       (with-catch
        (lambda (e) (if (and (ldap-fault? e) (memv (ldap-fault-code e) '(32 34 48 49 50 53))) #f (raise e))) ; a wrong name or password; anything else is a fault for the log
        (lambda ()
          (connected cfg
            (lambda (c)
              (let* ((direct? (eqv? type 5)) (base (hash-ref cfg "UserBase")) (rule (filled-in (hash-ref cfg "Filter") name)) (typed (and direct? (none-of? name "\x0;()*\\,='\"#+;<>") (filled-in (hash-ref cfg "UserDN") name)))
                     (look (lambda () (let (l (ldap-search c base rule [(hash-ref cfg "AttributeUsername")])) (and (= 1 (length l)) (set? (entry-dn (car l))) (entry-dn (car l)))))) (late? (and (not direct?) (hash-ref cfg "AttributesInBind")))
                     (dn (if direct? (and typed (begin (ldap-bind! c typed password) (if (set? base) (look) typed))) (begin (bind-as-asker! c cfg) (look)))))
                (and dn
                     (begin
                       (unless late? (ldap-bind! c dn password))
                       (let* ((l (ldap-search c dn rule (attributes-wanted cfg))) (p (and (pair? l) (as-person c cfg (car l) dn #f))))
                         (when (and p late?) (ldap-bind! c dn password)) ; its attributes were read as the one who asks
                         p))))))))))
(def (no-nul? s) (not (string-index s #\nul)))
(def (all-people cfg)
  (connected cfg
    (lambda (c)
      (bind-as-asker! c cfg)
      (filter-map (lambda (e) (as-person c cfg e (entry-dn e) #t)) (ldap-search c (hash-ref cfg "UserBase") (filled-in (hash-ref cfg "Filter") "*") (attributes-wanted cfg) page: (hash-ref cfg "SearchPageSize"))))))

;; a mail server that lets somebody in
(def (mail-server-knows? cfg name password)
  (let* ((host (hash-ref cfg "Host")) (port (hash-ref cfg "Port")) (address (string-append "dns:" host ":" (number->string port))) (domains (hash-ref cfg "AllowedDomains")) (at (string-index name #\@)) (own (hash-ref cfg "HeloHostname")) (domain (if (or (string=? own "") (hash-ref cfg "DisableHelo")) (##host-name) own)) (near? (member host '("localhost" "127.0.0.1" "::1")))
         (context (if (hash-ref cfg "SkipVerify") (insecure-client-ssl-context) (default-client-ssl-context))))
    (and (not (string=? password "")) (no-nul? password) (no-nul? name)
         (or (string=? domains "") (and at (member (string-downcase (substring name (+ at 1) (string-length name))) (map (lambda (s) (string-downcase (string-trim s))) (string-split domains #\,)))))
         (using (smtp (if (or (hash-ref cfg "ForceSMTPS") (= port 465)) (smtps-connect address host domain: domain context: context)
                        (smtp-connect address timeout: 10 input-timeout: 60 domain: domain tls: (if near? 'maybe #t) ssl-context: context)) : SMTP)
           (unwind-protect
            (with-catch (lambda (e) (if (text-at (call-with-output-string (cut display-exception e <>)) "53") #f (raise e))) ; 535, 534: the wrong password
              (lambda () (smtp-authenticate smtp name password mechanism: (hash-ref cfg "Auth") plaintext: (and near? #t)) #t))
            (with-catch void (lambda () (smtp.close))))))))

;;; Signing in with a password that isn't kept here. Called by `checked-user` in web

(def known (make-hash-table-string)) (def known-lock (make-mutex 'sources)) ; a hash => when that password was right: git sends it with every request
(def (hash-of . parts) (hex-encode (sha256 (u8vector-append good-key (string->utf8 (joined parts "\x0;"))))))
(def (known? key) (with-lock known-lock (lambda () (let (at (hash-get known key)) (and at (< (- (current-seconds) at) 60))))))
(def (know! key) (with-lock known-lock (lambda () (when (> (hash-length known) 1000) (for-each (lambda (p) (when (> (- (current-seconds) (cdr p)) 60) (hash-remove! known (car p)))) (hash->list known))) (when (< (hash-length known) 5000) (hash-put! known key (current-seconds))))))
(def (failed source e) (log-line "error: the source " (hash-ref source 'name) " can't be asked: " (call-with-output-string (cut display-exception e <>))) #f)

;; u: the account by this name, or #f: nobody has it yet, and every source is asked in turn. => its row, or #f
(def (elsewhere u name password)
  (if u
    (let (s (source-of u))
      (and s (on? (hash-ref s 'is_active)) (asked-at s u (text (hash-ref u 'login_name)) password)))
    (let (name (string-trim name)) (and (set? name) (ormap (lambda (s) (and (on? (hash-ref s 'is_active)) (asked-at s #f name password))) (sources-of-type 2 3 5))))))
(def (asked-at s u name password)
  (let (key (hash-of (number->string (id-of s)) (number->string (hash-ref s 'updated_unix)) (if u (number->string (id-of u)) "") name password))
    (if (and u (known? key)) u
      (with-catch (cut failed s <>)
        (lambda ()
          (let* ((cfg (config-of s)) (type (hash-ref s 'type))
                 (found (case type
                          ((2 5) (let (p (find-person type cfg name password)) (and p (came! s cfg u name p))))
                          ((3) (and (mail-server-knows? cfg name password) (or u (by-mail! s name password)))) (else #f))))
            (when (and found u) (know! key)) found))))))
(def (by-mail! s name password)
  (let (short (string-downcase (car (string-split name #\@)))) (outside-user! s name short "" name password: password)))
;; the account of that name here, if it came from this source: anybody else's isn't theirs
(def (their-account s name)
  (let (u (user-by-name name))
    (when (and u (not (and (eqv? (hash-ref u 'login_type) (hash-ref s 'type)) (eqv? (hash-ref u 'login_source) (id-of s))))) (raise (make-refusal (string-append "the name " name " belongs to an account here that isn't from this source"))))
    u))
(def (came! s cfg u name p)                 ; somebody has just signed in there
  (let* ((their-name (if (string=? (person-name p) "") name (person-name p))) (u (or u (their-account s their-name))) (fresh? (not u)) (email (if (string=? (person-email p) "") (string-append their-name "@localhost.local") (person-email p)))
         (u (or u (outside-user! s name their-name (if (string=? (person-full-name p) "") their-name (person-full-name p)) email admin?: (eq? (person-admin? p) #t) restricted?: (eq? (person-restricted? p) #t)))))
    (when (and (not fresh?) (not (on? (hash-ref u 'prohibit_login)))) (as-they-say! s u p))
    (when (set? (hash-ref cfg "AttributeSSHPublicKey")) (sync-keys! s u (person-keys p)))
    (when (and fresh? (person-picture p)) (take-picture! u (person-picture p)))
    (into-teams! s cfg u p)
    (user-by-id (id-of u))))
(def (as-they-say! s u p) (flags-say! s u (person-admin? p) (person-restricted? p)))
(def (flags-say! s u admin? restricted?)    ; administrator or not, restricted or not: only what the source has a word on
  (let* ((flag (lambda (column key says) (if (or (eq? says 'unsaid) (eq? (and says #t) (and (on? (hash-ref u key)) #t))) [] [column (if says 1 0)]))) (l (append (flag "is_admin" 'is_admin admin?) (flag "is_restricted" 'is_restricted restricted?))))
    (when (pair? l) (carefully s (lambda () (in-transaction (lambda () (apply set-account! u l))))))))
(def (carefully s thunk) (with-catch (lambda (e) (log-line "error: from the source " (hash-ref s 'name) ": " (if (refusal? e) (refusal-words e) (call-with-output-string (cut display-exception e <>))))) thunk))
(def (into-teams! s cfg u p)
  (when (and (hash-ref cfg "GroupsEnabled") (or (set? (hash-ref cfg "GroupTeamMap")) (hash-ref cfg "GroupTeamMapRemoval")))
    (carefully s (lambda () (teams-by-groups! u (person-groups p) (hash-ref cfg "GroupTeamMap") (hash-ref cfg "GroupTeamMapRemoval") "" #f)))))

;; a new account from there; raises when nobody can have that name or address. login-name: what they are called there
(def (outside-user! s login-name name full-name email password: (password "") admin?: (admin? #f) restricted?: (restricted? 'usual) active?: (active? #t))
  (in-transaction
   (lambda ()
     (let (fault (sign-up-fault name email any-domain?: #t prefix?: #f)) (when fault (raise (make-refusal (car fault)))))
     (when (somebody-elses? email name) (raise (make-refusal (words "form.email_invalid"))))
     ;; one person there is one account here, also when two browsers come at once
     (when (and (set? login-name)
                (or (value "SELECT id FROM user WHERE login_type = ? AND login_source = ? AND login_name = ? LIMIT 1" (hash-ref s 'type) (id-of s) login-name)
                    (value "SELECT user_id FROM external_login_user WHERE external_id = ? AND login_source_id = ? LIMIT 1" login-name (id-of s))))
       (raise (make-refusal "They have an account here already.")))
     (let* ((u (new-user! name email password prefix?: #f)) (id (id-of u)))
       (when (string=? password "") (run! "UPDATE user SET passwd = '', passwd_hash_algo = '', salt = '' WHERE id = ?" id))
       (run! "UPDATE user SET full_name = ?, login_type = ?, login_source = ?, login_name = ?, is_active = ?, is_admin = ?, last_login_unix = 0 WHERE id = ?" full-name (hash-ref s 'type) (id-of s) login-name (if active? 1 0) (if admin? 1 0) id)
       (when (boolean? restricted?) (run! "UPDATE user SET is_restricted = ? WHERE id = ?" (if restricted? 1 0) id))
       (run! "UPDATE email_address SET is_activated = ? WHERE uid = ?" (if active? 1 0) id)
       (log-line "new account from the source " (hash-ref s 'name) ": " name)
       (user-by-id id)))))
(def (take-picture! u bytes) (unless (picture-fault bytes) (with-catch (lambda (e) (log-line "error: a picture can't be kept: " (call-with-output-string (cut display-exception e <>)))) (lambda () (give-picture! 'user u bytes)))))

;; their SSH keys there are their keys here, and no others from this source
(def (sync-keys! s u keys)
  (let* ((short (lambda (line) (let (l (filter set? (string-split (string-trim line) #\space))) (and (>= (length l) 2) (string-append (car l) " " (cadr l)))))) (have (rows "SELECT * FROM public_key WHERE owner_id = ? AND login_source_id = ?" (id-of u) (id-of s))) (wanted (filter-map short keys)))
    (for-each (lambda (k) (unless (member (short (hash-ref k 'content)) wanted) (run! "DELETE FROM public_key WHERE id = ?" (id-of k)))) have)
    (for-each (lambda (line) (unless (find (lambda (k) (equal? line (short (hash-ref k 'content)))) have)
                               (with-catch (lambda (e) (log-line "a key of " (hash-ref u 'name) " from the source " (hash-ref s 'name) " isn't taken: " (cond ((and (refusal? e) (string? (refusal-words e))) (refusal-words e)) ((refusal? e) "it is there already") (else "it can't be read"))))
                                 (lambda () (in-transaction (lambda () (let (k (add-key! u line line title-of: (lambda (mark) (string-append (hash-ref s 'name) "-" mark)))) (run! "UPDATE public_key SET login_source_id = ? WHERE id = ?" (id-of s) (id-of k)))))))))
              wanted)))

;;; Groups elsewhere, teams here

;; {"group": {"organisation": ["team", …]}}, ["{org}-{team}", …], {"group": ["quota group", …]}: => words, or #f: it is fine
(def (json-of s) (if (set? s) (as-json s) (hash)))
(def (texts? l) (and (list? l) (andmap string? l)))
(def (mapping-fault s) (let (t (json-of s)) (not (and (hash-table? t) (andmap (lambda (p) (and (hash-table? (cdr p)) (andmap (lambda (q) (texts? (cdr q))) (hash->list (cdr p))))) (hash->list t))))))
(def (dynamic-fault s) (and (set? s) (not (texts? (as-json s)))))
(def (quota-fault s) (let (t (json-of s)) (not (and (hash-table? t) (andmap (lambda (p) (texts? (cdr p))) (hash->list t))))))
(def (patterns-of s)                        ; => ((which comes first . rx) …)
  (filter-map (lambda (s)
                (let* ((s (string-downcase s)) (parts (rx-split "\\{(?:org|team)\\}" s)) (org (text-at s "{org}")) (team (text-at s "{team}")))
                  (and org team (= 3 (length parts)) (cons (if (< org team) 'org 'team) (string-append "^" (rx-quote (car parts)) "([\\w.-]+)" (rx-quote (cadr parts)) "([\\w.-]+)" (rx-quote (caddr parts)) "$")))))
              (or (and (set? s) (let (l (as-json s)) (and (texts? l) l))) [])))
(def (by-pattern patterns group)            ; => (organisation . team) or #f
  (ormap (lambda (p) (let (m (rx-find (cdr p) (string-downcase group))) (and m (if (eq? (car p) 'org) (cons (cadr m) (caddr m)) (cons (caddr m) (cadr m)))))) patterns))
(def (team-named org-name name) (row "SELECT team.* FROM team JOIN user ON user.id = team.org_id WHERE user.type = 1 AND user.lower_name = ? AND team.lower_name = ?" (string-downcase org-name) (string-downcase name)))
(def (teams-by-groups! u groups mapping remove? dynamic remove-others?)
  (let* ((t (or (json-of mapping) (hash))) (in-group (lambda (which?) (append-all (map (lambda (p) (if (eq? which? (and (member (car p) groups) #t)) (append-all (map (lambda (q) (map (cut cons (car q) <>) (cdr q))) (hash->list (cdr p)))) [])) (hash->list t)))))
         (rows-of (lambda (l) (filter-map (lambda (p) (or (team-named (car p) (cdr p)) (begin (log-line "groups of " (hash-ref u 'name) ": there is no team " (cdr p) " in " (car p)) #f))) l)))
         (patterns (patterns-of dynamic)) (into (rows-of (append (in-group #t) (filter-map (cut by-pattern patterns <>) groups)))) (ids (map id-of into))
         (out (if remove-others? (rows "SELECT team.* FROM team JOIN team_user ON team_user.team_id = team.id WHERE team_user.uid = ?" (id-of u)) (if remove? (rows-of (in-group #f)) []))))
    (for-each (lambda (team) (unless (or (memv (id-of team) ids) (not (in-team? (id-of u) team)))
                               (with-catch (lambda (e) (if (refusal? e) (log-line (hash-ref u 'name) " stays in a team: " (refusal-words e)) (raise e))) (lambda () (in-transaction (lambda () (remove-member! team (id-of u)))))))) out) ; the last owner stays
    (for-each (lambda (team) (unless (in-team? (id-of u) team) (in-transaction (lambda () (add-member! team u))))) into)))
(def (quota-by-groups! u groups mapping remove?)
  (let* ((t (or (json-of mapping) (hash))) (names (lambda (which?) (append-all (map (lambda (p) (if (eq? which? (and (member (car p) groups) #t)) (cdr p) [])) (hash->list t))))) (into (names #t)) (mapped (lambda (name) (value "SELECT id FROM quota_group_mapping WHERE kind = 0 AND mapped_id = ? AND group_name = ?" (id-of u) name))))
    (in-transaction
     (lambda ()
       (when remove? (for-each (lambda (name) (unless (member name into) (run! "DELETE FROM quota_group_mapping WHERE kind = 0 AND mapped_id = ? AND group_name = ?" (id-of u) name))) (names #f)))
       (for-each (lambda (name) (when (and (value "SELECT name FROM quota_group WHERE name = ?" name) (not (mapped name))) (insert! "quota_group_mapping" 'kind 0 'mapped_id (id-of u) 'group_name name))) into)))))

;;; Once a day: everybody an LDAP server knows is here, as it says, and who isn't there any more can't sign in

(def (sync-source! s update?)
  (let* ((cfg (config-of s)) (people (all-people cfg)) (ours (rows "SELECT * FROM user WHERE login_type = ? AND login_source = ?" (hash-ref s 'type) (id-of s))) (seen (make-hash-table-eqv)))
    (if (and (null? people) (not (hash-ref cfg "AllowDeactivateAll"))) (log-line "error: the source " (hash-ref s 'name) " knows nobody: it is left as it is")
      (begin
        (for-each
         (lambda (p)
           (carefully s
             (lambda ()
               (let* ((name (person-name p)) (email (person-email p)) (same (lambda (key s) (and (not (string=? s "")) (find (lambda (u) (string=? (string-downcase (text (hash-ref u key))) (string-downcase s))) ours)))) (u (or (same 'lower_name name) (same 'email email))) (domain (hash-ref cfg "DefaultDomainName"))
                      (email (if (string=? email "") (string-append name "@" (if (string=? domain "") "localhost.local" domain)) email)) (full-name (person-full-name p)))
                 (when u (hash-put! seen (id-of u) #t))
                 (cond
                  ((and (not u) (string=? name "")) #f)
                  ((not u)
                   (let (u (outside-user! s name name full-name email admin?: (eq? (person-admin? p) #t) restricted?: (eq? (person-restricted? p) #t)))
                     (sync-keys! s u (person-keys p)) (when (person-picture p) (take-picture! u (person-picture p))) (into-teams! s cfg u p)))
                  (else
                   (when update?
                     (when (set? (hash-ref cfg "AttributeSSHPublicKey")) (sync-keys! s u (person-keys p)))
                     ;; only what the source itself closed is opened again
                     (let (reopen? (and (not (on? (hash-ref u 'is_active))) (equal? (closed-by u) "directory")))
                       (unless (and (string=? (text (hash-ref u 'full_name)) full-name) (not reopen?))
                         (in-transaction (lambda () (apply set-account! u "full_name" full-name (if reopen? ["is_active" 1] []))))))
                     (as-they-say! s (user-by-id (id-of u)) p)
                     (unless (somebody-elses? email (hash-ref u 'name)) (carefully s (lambda () (in-transaction (lambda () (set-main-email! (user-by-id (id-of u)) email))))))
                     (when (and (person-picture p) (not (string=? (text (hash-ref u 'avatar)) (hex-encode (sha256 (u8vector-append (string->utf8 (string-append (number->string (id-of u)) "-")) (person-picture p))))))) (take-picture! u (person-picture p))))
                   (into-teams! s cfg u p)))))))
         people)
        (when update?
          (for-each (lambda (u) (unless (or (hash-get seen (id-of u)) (not (on? (hash-ref u 'is_active)))) (carefully s (lambda () (in-transaction (lambda () (set-account! u "is_active" 0) (closed! u "directory"))) (log-line "the source " (hash-ref s 'name) " doesn't know " (hash-ref u 'name) " any more: closed"))))) ours))))))
(define-task! "sync_external_users" #t "@midnight"
  (lambda ()
    (for-each (lambda (s) (when (and (on? (hash-ref s 'is_active)) (on? (hash-ref s 'is_sync_enabled))) (with-catch (cut failed s <>) (lambda () (sync-source! s (setting-on? "cron.sync_external_users.UPDATE_EXISTING" #t)))))) (sources-of-type 2))))

(keep-elsewhere! elsewhere) (keep-not-asked! skips-factor?)
