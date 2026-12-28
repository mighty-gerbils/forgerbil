;;; integrations.ss: "authorized integrations": tokens (JWT) that another server signs, and that this one takes for a person who said so
;;; (services/auth/authorized_integration.go, services/auth/method/authorized_integration.go, models/auth/authorized_integration.go).
;;; A SECURITY BOUNDARY. A token counts when its issuer and audience name one of them, all rules for its claims are met, the issuer's own
;;; keys, asked for over TLS at the issuer's own host, signed it, and it isn't over. Rules are looked at before anybody is asked, so nobody
;;; can have this server ask others by tokens that would not do anyway. Never asked within a transaction.
(import :std/encoding/json :std/net/uri :std/string/misc "../text/patterns" "../template/value" "settings" "helpers" "db" "glob" "model" "web" "api"
        (only-in "webauthn" url-bytes) (only-in "files" new-uuid) (only-in "issue-write" insert! id-of) (only-in "jwt" token-right? jwk->public signer-public signer-algorithm) (only-in "hook-sender" fetch-outside parts-of)
        (only-in "runner-api" identity-key) (only-in "action-runs" actions-on?))
(export #t)

(def local-issuer "urn:forgejo:authorized-integrations:actions") ; workflows of this server; what is kept instead of its address

;;; Rules for claims

(defstruct claim-rule (claim compare value values* nested) final: #t)
(def most-rules 200) (def deepest 8)
(def (bad-rules . words) (raise (cons 'rules (string-concatenate words))))
;; the text of a form => a list of rules; raises (rules . words)
(def (read-rules text)
  (when (> (string-length text) 65536) (bad-rules "they are too long"))
  (check-rules (with-catch (lambda (_) (bad-rules "this isn't JSON")) (lambda () (string->json text (JSONReadOptions object-as-hash: #t)))) "root" 0))
(def (stored-rules text) (with-catch (lambda (e) (if (and (pair? e) (eq? (car e) 'rules)) #f (raise e))) (lambda () (read-rules text)))) ; => #f when they can't be read: then nothing counts
(def (check-rules v path depth)
  (unless (hash-table? v) (bad-rules "claim rules are missing at " path))
  (when (> depth deepest) (bad-rules "they are nested too deeply"))
  (hash-for-each (lambda (k _) (unless (equal? k "rules") (bad-rules "unknown field \"" k "\""))) v)
  (let (l (hash-get v "rules"))
    (cond ((or (not l) (void? l)) []) ((not (list? l)) (bad-rules "rules isn't a list at " path)) ((> (length l) most-rules) (bad-rules "there are too many at " path))
          (else (let loop ((l l) (i 0) (out [])) (if (null? l) (reverse out) (loop (cdr l) (+ i 1) (cons (check-rule (car l) (string-append path "[" (number->string i) "]") path depth) out))))))))
(def (check-rule v at path depth)
  (unless (hash-table? v) (bad-rules "a rule isn't an object at " at))
  (hash-for-each (lambda (k _) (unless (member k '("claim" "compare" "value" "values" "nested")) (bad-rules "unknown field \"" k "\""))) v)
  (let* ((given (lambda (k) (let (x (hash-get v k)) (and x (not (void? x)) x)))) (text-of (lambda (k) (let (x (given k)) (cond ((not x) "") ((string? x) x) (else (bad-rules k " isn't a text at " at))))))
         (claim (text-of "claim")) (compare (text-of "compare")) (value (text-of "value")) (l (or (given "values") [])))
    (unless (and (list? l) (andmap string? l) (<= (length l) 1000)) (bad-rules "values isn't a list of texts at " at))
    (def (pattern s at) (unless (glob s) (bad-rules "claim glob invalid at " at)))
    (when (string=? claim "") (bad-rules "claim is missing at " at))
    (cond
     ((member compare '("eq" "glob")) (when (string=? value "") (bad-rules "claim value missing at " at ".value")) (when (string=? compare "glob") (pattern value (string-append at ".value"))))
     ((member compare '("in" "glob-in")) (when (null? l) (bad-rules "claim values missing at " at ".values"))
      (when (string=? compare "glob-in") (for-each (lambda (s) (if (string=? s "") (bad-rules "an empty glob matches anything, at " at ".values") (pattern s (string-append at ".values")))) l)))
     ((string=? compare "nest") (void))
     (else (bad-rules "compare \"" compare "\" is not valid at " at)))
    (make-claim-rule claim compare value l (and (or (given "nested") (string=? compare "nest")) (check-rules (or (given "nested") (bad-rules "claim rules are missing at " path "." claim)) (string-append path "." claim) (+ depth 1))))))
(def (rules-json l)                         ; as Forgejo keeps them
  (vector "rules" (map (lambda (r)
                         (let ((v (claim-rule-value r)) (l (claim-rule-values* r)) (nested (claim-rule-nested r)))
                           (list->vector (append ["claim" (claim-rule-claim r) "compare" (claim-rule-compare r)] (if (string=? v "") [] ["value" v]) (if (null? l) [] ["values" l]) (if nested ["nested" (rules-json nested)] [])))))
                       l)))

;; claims: a table; all rules have to be met
(def (rules-met? l claims top?)
  (andmap (lambda (r)
            (let* ((name (claim-rule-claim r)) (said (cond ((and top? (member name '("exp" "nbf" "iat"))) #f) ((and top? (string=? name "aud")) (only-audience claims)) ((and top? (member name '("iss" "sub" "jti"))) (or (hash-get claims name) "")) (else (hash-get claims name))))
                   (matches? (lambda (s) (let (m (glob s)) (and m (m said) #t)))))
              (if (string=? (claim-rule-compare r) "nest") (and (hash-table? said) (rules-met? (claim-rule-nested r) said #f))
                (and (string? said)
                     (cond ((string=? (claim-rule-compare r) "eq") (string=? said (claim-rule-value r))) ((string=? (claim-rule-compare r) "in") (and (member said (claim-rule-values* r)) #t))
                           ((string=? (claim-rule-compare r) "glob") (matches? (claim-rule-value r))) ((string=? (claim-rule-compare r) "glob-in") (ormap matches? (claim-rule-values* r))) (else #f))))))
          l))
(def (only-audience claims) (let* ((a (hash-get claims "aud")) (a (if (and (list? a) (= (length a) 1)) (car a) a))) (and (string? a) (not (string=? a "")) a)))

;;; What an issuer says of itself: /.well-known/openid-configuration, and the keys it names there

(def largest 16384)
(def known (make-hash-table-string)) (def known-lock (make-mutex 'issuers)) ; address => until when, what (a table, or words: why not)
(def (hosts-for-issuers)
  (let (l (map string-downcase (words-setting "authorized_integration.ALLOWED_DOMAINS" "")))
    (append (if (null? l) ["external"] l) (if (setting-on? "authorized_integration.ALLOW_LOCALNETWORKS" #f) ["private" "loopback"] []))))
(def (time-to-keep) (max 0 (quotient (milliseconds-setting "authorized_integration.CACHE_TTL" "10m") 1000)))
(def (blocked? host) (ormap (lambda (s) (let (m (glob (string-downcase s))) (and m (m (string-downcase host))))) (words-setting "authorized_integration.BLOCKED_DOMAINS" "")))
(def (fetched url)                          ; => a table; raises words. Failures are kept for ten seconds, so they can't be repeated without end
  (let (k (with-lock known-lock (lambda () (hash-get known url))))
    (if (and k (> (car k) (current-seconds))) (if (string? (cdr k)) (raise (cons 'issuer (cdr k))) (cdr k))
      (let (v (with-catch (lambda (e) (if (string? e) e (string-append "no answer from " url)))
                (lambda ()
                  (let (p (parts-of url)) (unless (and p (string-prefix? "https://" url)) (raise (string-append "this address can't be asked: " url))) (when (blocked? (car p)) (raise (string-append "this server isn't asked: " (car p)))))
                  (let-values (((status bytes) (fetch-outside url (hosts-for-issuers) seconds: (max 1 (min 60 (quotient (milliseconds-setting "authorized_integration.REQUEST_TIMEOUT" "10s") 1000))) redirects?: #f verify?: #t who: 'usual)))
                    (unless (= status 200) (raise (string-append url " answers " (number->string status))))
                    (when (> (u8vector-length bytes) largest) (raise (string-append url " says more than " (number->string largest) " bytes")))
                    (let (t (with-catch (lambda (_) #f) (lambda () (string->json (utf8->string bytes) (JSONReadOptions object-as-hash: #t))))) (if (hash-table? t) t (raise (string-append url " doesn't answer with a JSON object"))))))))
        (with-lock known-lock (lambda () (when (> (hash-length known) 500) (set! known (make-hash-table-string))) (hash-put! known url (cons (+ (current-seconds) (if (string? v) 10 (time-to-keep))) v))))
        (if (string? v) (raise (cons 'issuer v)) v)))))
(def (host-of url) (let (m (rx-find "^https://([^/?#]+)" url)) (and m (string-downcase (cadr m)))))
;; => the algorithms it signs with, its keys (tables); raises (issuer . words)
(def (issuer-keys issuer)
  (let* ((no (lambda words (raise (cons 'issuer (string-concatenate words))))) (url (string-append (if (string-suffix? "/" issuer) issuer (string-append issuer "/")) ".well-known/openid-configuration")))
    (unless (and (rx-find "^https://[^/?#@\\s]+(?:/[^?#\\s]*)?$" issuer) (<= (string-length issuer) 255)) (no "it has to be an address with https://"))
    (let* ((t (fetched url)) (algorithms (hash-get t "id_token_signing_alg_values_supported")) (keys-at (hash-get t "jwks_uri")))
      (unless (equal? (hash-get t "issuer") issuer) (no url " is about another issuer"))
      (unless (and (list? algorithms) (pair? algorithms)) (no url " lacks id_token_signing_alg_values_supported"))
      (unless (and (string? keys-at) (not (string=? keys-at ""))) (no url " lacks jwks_uri"))
      (unless (equal? (host-of keys-at) (host-of issuer)) (no url " names keys at another host"))
      (let (l (hash-get (fetched keys-at) "keys")) (unless (and (list? l) (pair? l)) (no keys-at " has no keys")) (values algorithms (filter hash-table? l))))))

;;; Who a token is for

(def (read-part s) (with-catch (lambda (_) #f) (lambda () (let (t (string->json (utf8->string (url-bytes s)) (JSONReadOptions object-as-hash: #t))) (and (hash-table? t) t)))))
(def (in-time? claims)
  (let* ((at (current-seconds)) (of (lambda (k) (let (v (hash-get claims k)) (if (void? v) #f v)))) (exp (of "exp")) (nbf (of "nbf")) (iat (of "iat")))
    (and (or (not exp) (and (real? exp) (> exp at))) (or (not nbf) (and (real? nbf) (<= nbf at))) (or (not iat) (and (real? iat) (<= iat at))))))
;; => the row of the integration, or #f
(def (integration-of token)
  (let (parts (and (<= 60 (string-length token) 32767) (string-split token #\.)))
    (and parts (= (length parts) 3)
         (let ((head (read-part (car parts))) (claims (read-part (cadr parts))))
           (and head claims
                (let* ((algorithm (hash-get head "alg")) (kid (hash-get head "kid")) (issuer (hash-get claims "iss")) (audience (only-audience claims)) (local? (and (string? issuer) (string=? issuer (string-append (app-url) "api/actions")))))
                  (and (string? algorithm) (member algorithm '("RS256" "RS384" "RS512" "ES256" "ES384" "ES512" "EdDSA")) (string? kid) (string? issuer) (not (string=? issuer "")) audience (in-time? claims)
                       (let* ((r (row "SELECT * FROM authorized_integration WHERE issuer = ? AND audience = ?" (if local? local-issuer issuer) audience)) (rules (and r (stored-rules (text (hash-ref r 'claim_rules))))))
                         (and r rules (rules-met? rules claims #t)
                              (let (public (if local? (and (actions-on?) (string=? algorithm (signer-algorithm (force identity-key))) (signer-public (force identity-key))) (key-of issuer algorithm kid)))
                                (and public (token-right? algorithm public (string-append (car parts) "." (cadr parts)) (url-bytes (caddr parts))) (in-time? claims) r))))))))))) 
(def (key-of issuer algorithm kid)          ; => a public key, or #f
  (with-catch
   (lambda (e) (if (and (pair? e) (eq? (car e) 'issuer)) (begin (log-line "warning: a token of " issuer " can't be checked: " (cdr e)) #f) (raise e)))
   (lambda ()
     (let-values (((algorithms l) (issuer-keys issuer)))
       (let (k (and (member algorithm algorithms) (find (lambda (k) (equal? (hash-get k "kid") kid)) l)))
         (and k (or (not (hash-get k "alg")) (equal? (hash-get k "alg") algorithm)) (or (not (hash-get k "use")) (equal? (hash-get k "use") "sig")) (jwk->public algorithm k)))))))
(def (by-integration rq token)              ; => a call, or #f
  (let* ((r (with-catch (lambda (e) (if (answer? e) (raise e) (begin (log-line "error: a token of another issuer: " (call-with-output-string (cut display-exception e <>))) #f))) (lambda () (integration-of token)))) (u (and r (user-by-id (hash-ref r 'user_id)))))
    (and u
         (let* ((scope (scopes-of (text (hash-ref r 'scope))))
                (only (cond ((not (on? (hash-ref r 'resource_all_repos))) (map (cut hash-ref <> 'repo_id) (rows "SELECT repo_id FROM authorized_integ_resource_repo WHERE integ_id = ?" (id-of r)))) ((member "public-only" scope) 'public) (else 'all))))
           (when (> (- (current-seconds) (or (hash-ref r 'updated_unix) 0)) 60) (run! "UPDATE authorized_integration SET updated_unix = ? WHERE id = ?" (current-seconds) (id-of r)))
           (make-call rq (within u only) scope only 'token #f #f 0 [])))))
(set-integration-callers! by-integration)

;;; As rows. Whoever calls has checked rules, issuer and repositories, and holds the transaction

(def (integrations-of u) (rows "SELECT * FROM authorized_integration WHERE user_id = ? ORDER BY created_unix DESC" (id-of u)))
(def (integration-row u ui id) (row "SELECT * FROM authorized_integration WHERE id = ? AND user_id = ? AND ui = ?" id (id-of u) ui))
(def (put-repos! id repos) (run! "DELETE FROM authorized_integ_resource_repo WHERE integ_id = ?" id) (for-each (lambda (r) (insert! "authorized_integ_resource_repo" 'integ_id id 'repo_id r 'created_unix (current-seconds))) repos))
(def (new-integration! u ui name about issuer rules scope repos) ; repos: ids, or #f: all; => its id
  (let* ((at (current-seconds)) (id (insert! "authorized_integration" 'user_id (id-of u) 'scope (joined scope ",") 'resource_all_repos (if repos 0 1) 'name name 'description about 'ui ui 'issuer issuer
                                             'audience (string-append "u:" (number->string (id-of u)) ":" (new-uuid)) 'claim_rules (go-json (rules-json rules)) 'created_unix at 'updated_unix at)))
    (put-repos! id (or repos [])) id))
(def (change-integration! r name about issuer rules scope repos)
  (run! "UPDATE authorized_integration SET name = ?, description = ?, issuer = ?, claim_rules = ?, scope = ?, resource_all_repos = ? WHERE id = ?" name about issuer (go-json (rules-json rules)) (joined scope ",") (if repos 0 1) (id-of r))
  (put-repos! (id-of r) (or repos [])))
(def (delete-integration! u id)
  (and (value "SELECT id FROM authorized_integration WHERE id = ? AND user_id = ?" id (id-of u))
       (begin (put-repos! id []) (run! "DELETE FROM authorized_integration WHERE id = ?" id) #t)))
