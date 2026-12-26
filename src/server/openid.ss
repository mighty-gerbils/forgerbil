;;; openid.ss: signing in with an address of one's own: OpenID 2 (modules/auth/openid, github.com/yohcop/openid-go, openid-authentication-2_0). The
;;; pages are in openid-pages.ss and security-pages.ss. A SECURITY BOUNDARY: a visitor types an address and this server asks it, so every name is
;;; looked up, all it leads to is held against [openid] ALLOWED_HOST_LIST (only the public internet unless app.ini says otherwise), the connection goes
;;; to exactly that, redirects too; size, number and time are limited. What a browser brings back counts once, for the browser that was sent away; whose
;;; address it is says the address itself, asked again, and only then is the provider it names asked whether it said so.
;;; Stricter than the library: the provider's own name for somebody has to be the one their address says (there any account of the same provider will do),
;;; the address that comes back is held against the lists too, and nickname and e-mail count only when they are signed.
(import :std/io :std/string/misc :std/net/ssl :std/text/markup/xml :std/text/markup/html
        "../text/lists" "../text/patterns" "../template/value" "settings" "helpers" "db" "web" (only-in "git" text-of) (only-in "accounts" random-text) (only-in "api" time-from) (only-in "issue-write" id-of insert!)
        (only-in "hook-sender" allowed-address? addresses-of ask-by make-rules header-in parts-of further why))
(export openid-on? openid-sign-up? normal-address address-fault send-away came-back answered? fault-of-openid? fault-of-openid-words
        openids-of openid-owner add-openid! delete-openid! toggle-openid! services-in head-of links-in meta-location nonce-time)

(def (openid-on?) (setting-on? "openid.ENABLE_OPENID_SIGNIN" #f)) ; as Forgejo has it once it is installed
(def (openid-sign-up?) (setting-on? "openid.ENABLE_OPENID_SIGNUP" (and (openid-on?) (not (setting-on? "service.DISABLE_REGISTRATION" #f)))))

(defstruct fault-of-openid (words) final: #t) ; to be shown; every other error is for the log only
(def (no! words) (raise (make-fault-of-openid words)))

;;; Addresses

(def (without-fragment s) (car (string-split (string-append s "#") #\#)))
(def (normal-address s)                     ; what somebody typed => the address it stands for
  (let (s (string-trim s))
    (cond
     ((string=? s "") (no! "No id provided")) ((or (string-prefix? "xri://" s) (memv (string-ref s 0) '(#\= #\@ #\+ #\$ #\! #\())) (no! "XRI identifiers not supported"))
     (else
      (let* ((s (without-fragment (if (or (string-prefix? "http://" s) (string-prefix? "https://" s)) s (string-append "http://" s)))) (m (rx-find "^(https?://[^/?]*)(.*)$" s)))
        (unless (and m (<= (string-length s) 255) (rx-find "^[!-~]+$" s) (not (string-index (cadr m) #\@)) (parts-of s)) (no! "Invalid address provided as id"))
        (if (string-prefix? "/" (caddr m)) s (string-append (cadr m) "/" (caddr m))))))))
;; [openid] WHITELISTED_URIS and BLACKLISTED_URIS: patterns. One that can't be read lets nobody in. => why not, or #f
(def (address-fault address)
  (let* ((l (lambda (name) (filter (lambda (s) (not (string=? s ""))) (string-split (setting name "") #\space)))) (yes (l "openid.WHITELISTED_URIS"))
         (fits? (lambda (broken) (lambda (p) (with-catch (lambda (_) broken) (lambda () (and (rx-find p address) #t)))))))
    (cond ((pair? yes) (if (ormap (fits? #f) yes) #f "URI not allowed by whitelist")) ((ormap (fits? #t) (l "openid.BLACKLISTED_URIS")) "URI forbidden by blacklist") (else #f))))

;;; Asking other servers

(def most 262144)                           ; of one answer; what counts of a page is at its beginning
(def (first-part status (reader : BufferedReader) length)
  (let (buffer (make-u8vector most))
    (let loop ((n 0)) (if (= n most) buffer (let (k (reader.read buffer n most 0)) (if (= k 0) (subu8vector buffer 0 n) (loop (+ n k))))))))
(def (hosts) (let (l (map string-downcase (words-setting "openid.ALLOWED_HOST_LIST" ""))) (if (null? l) ["external"] l)))
(def (secure? url) (string-prefix? "https:" (string-downcase url)))
;; end: when all has to be over; hops: how often it may lead on. => status, headers, bytes, the address that answered at last
(def (question url end headers: (headers []) hops: (hops 5) method: (method "GET") body: (body #f))
  (let* ((at url) (left hops)
         (where (lambda (to)
                  (let (host (or (parts-of to) (error "this address can't be asked" to)))
                    (when (< left 0) (error "it leads on too often" to))
                    (when (and (secure? url) (not (secure? to))) (error "it leads from https to http" to))
                    (set! left (- left 1)) (set! at to)
                    (let ((found (addresses-of (car host))) (l (hosts)))
                      (when (null? found) (error "no such host" (car host)))
                      (unless (andmap (lambda (a) (allowed-address? (car host) a l)) found) (error "an address that openid.ALLOWED_HOST_LIST doesn't allow" to))
                      found)))))
    (let-values (((status answered b) (ask-by (make-rules where first-part (default-client-ssl-context)) url (cons '("User-Agent" . "Forgerbil") headers) (max 1 (- end (current-seconds))) (lambda () #f) method body)))
      (values status answered b at))))

(def busy 0) (def busy-lock (make-mutex 'openid))
;; every visitor can have others asked: so many at a time. What went wrong on the way is in the log, not told: it says something about other networks
(def (asking words thunk)
  (unless (with-lock busy-lock (lambda () (and (< busy 8) (begin (set! busy (+ busy 1)) #t)))) (no! "Too many people sign in with OpenID just now. Try again in a moment."))
  (try (with-catch (lambda (e) (if (fault-of-openid? e) (raise e) (begin (log-line "OpenID: " (why e)) (no! words)))) thunk)
       (finally (with-lock busy-lock (lambda () (set! busy (- busy 1)))))))

;;; Discovery: who may say that an address is somebody's

(defstruct service (any? endpoint local) final: #t) ; any?: a provider's own address, which is nobody's. local: what the provider calls them, or ""
(def (named? e name) (and (XMLElement? e) (string=? (XMLName-local (XMLElement-name e)) name)))
(def (inside e name) (filter (cut named? <> name) (XMLElement-children e)))
(def (words-in e) (string-trim (string-concatenate (map (lambda (c) (cond ((XMLText? c) (XMLText-data c)) ((XMLCData? c) (XMLCData-data c)) (else ""))) (XMLElement-children e)))))
(def (attribute e name) (let (a (find (lambda (a) (string=? (XMLName-local (XMLAttribute-name a)) name)) (XMLElement-attributes e))) (if a (XMLAttribute-value a) "")))
(def (services-in bytes)                    ; an XRDS document: providers' own first, as the library looks for them
  (let* ((root (with-catch false (lambda () (XMLDocument-root (read-xml bytes))))) (l (if (and root (named? root "XRDS")) (inside root "XRD") []))
         (all (append-all (map (lambda (s)
                (let* ((types (map words-in (inside s "Type"))) (locals (inside s "LocalID")) (local (if (null? locals) "" (words-in (car locals)))) (any? (and (member "http://specs.openid.net/auth/2.0/server" types) #t)))
                  (if (or any? (member "http://specs.openid.net/auth/2.0/signon" types)) (map (lambda (u) (make-service any? (words-in u) (if any? "" local))) (inside s "URI")) [])))
              (if (null? l) [] (inside (last l) "Service"))))))
    (append (filter service-any? all) (filter (lambda (s) (not (service-any? s))) all))))
;; what is in a page's head. Not what is further below, where on some sites anybody may write
(def (head-of bytes)
  (let* ((doc (with-catch false (lambda () (read-html (text-of bytes))))) (root (and doc (find (cut named? <> "html") (HTMLDocument-children doc)))) (heads (if root (inside root "head") []))) (if (null? heads) [] (filter XMLElement? (XMLElement-children (car heads))))))
(def (meta-location head) (ormap (lambda (e) (and (named? e "meta") (string=? (string-downcase (attribute e "http-equiv")) "x-xrds-location") (let (s (string-trim (attribute e "content"))) (and (not (string=? s "")) s)))) head))
(def (links-in head)
  (let* ((of (lambda (rel) (or (ormap (lambda (e) (and (named? e "link") (member rel (string-split (attribute e "rel") #\space)) (let (s (string-trim (attribute e "href"))) (and (not (string=? s "")) s)))) head) ""))) (endpoint (of "openid2.provider")))
    (if (string=? endpoint "") [] [(make-service #f endpoint (of "openid2.local_id"))])))
;; first Yadis, then the page itself. => services, and the address to claim when it was the page, or #f: then the provider says who it is, as with the library
(def (discover address end)
  (let*-values (((status headers b at) (question address end headers: '(("Accept" . "application/xrds+xml")))) ((type) (string-downcase (or (header-in headers "Content-Type") ""))) ((fine?) (= status 200)) ((page) (and fine? (text-at type "text/html") (head-of b)))
                ((there) (and fine? (or (header-in headers "X-XRDS-Location") (and page (meta-location page)))))
                ((l) (cond (there (with-catch (lambda (e) (log-line "OpenID: " (why e)) []) (lambda () (let-values (((status _ b __) (question (further at there) end headers: '(("Accept" . "application/xrds+xml"))))) (if (= status 200) (services-in b) [])))))
                           ((and fine? (text-at type "application/xrds+xml")) (services-in b)) (else []))))
    (cond ((pair? l) (values l #f)) (page (values (links-in page) at))
          (else (let-values (((status _ b at) (question address end))) (values (if (= status 200) (links-in (head-of b)) []) at))))))

;;; There

(def version-2 "http://specs.openid.net/auth/2.0")
(def whoever "http://specs.openid.net/auth/2.0/identifier_select")
(def (fields->query l) (joined (map (lambda (p) (string-append (query-escape (car p)) "=" (query-escape (cdr p)))) l) "&"))
(def (leading-address address return-to asks-more?)
  (asking "Unable to find an OpenID provider at this address."
    (lambda ()
      (let*-values (((l at) (discover address (+ (current-seconds) 20))) ((s) (and (pair? l) (car l))))
        (unless (and s (parts-of (service-endpoint s)) (rx-find "^[!-~]+$" (service-endpoint s))) (error "there is no provider at" address))
        (let* ((to (without-fragment (service-endpoint s))) (claimed (if at (without-fragment at) whoever)) (identity (cond ((not at) whoever) ((string=? (service-local s) "") claimed) (else (service-local s)))))
          (string-append to (if (string-index to #\?) "&" "?")
            (fields->query (list (cons "openid.claimed_id" claimed) (cons "openid.identity" identity) (cons "openid.mode" "checkid_setup") (cons "openid.ns" version-2) (cons "openid.realm" (app-url)) (cons "openid.return_to" return-to)))
            (if asks-more? "&openid.ns.sreg=http%3A%2F%2Fopenid.net%2Fextensions%2Fsreg%2F1.1&openid.sreg.optional=nickname%2Cemail" "")))))))
(def (return-address path state) (string-append (app-url) path "?s=" state))
;; sends a browser to the provider of an address. path: where it comes back to; token: its session's name, or that of somebody without one
(def (send-away token path address remember? asks-more?)
  (let* ((state (random-text 43)) (to (leading-address address (return-address path state) asks-more?)))
    (keep-for! token 'openid (vector path state remember?))
    (make-answer 303 (list (cons "Location" to) '("Cache-Control" . "no-store") '("Referrer-Policy" . "no-referrer")) (u8vector))))

;;; And back

(def (answered? rq) (or (not (string=? (query rq "openid.mode") "")) (not (string=? (query rq "openid.return_to") ""))))
;; => their address, nickname and e-mail ("" when not told), and whether to remember them; raises a fault-of-openid
(def (came-back rq path)
  (let (going (take-kept! (rq-session rq) 'openid))
    (unless (and going (string=? (vector-ref going 0) path) (string=? (query rq "s") (vector-ref going 1))) (no! "This answer isn't for a sign-in that was begun here. Try again."))
    (let-values (((address nick email) (checked-answer (rq-query rq) (return-address path (vector-ref going 1))))) (values address nick email (vector-ref going 2)))))
(def (once-each? l) (or (null? l) (and (not (assoc (caar l) (cdr l))) (once-each? (cdr l)))))
(def must-be-signed '("op_endpoint" "return_to" "response_nonce" "assoc_handle" "claimed_id" "identity"))
(def (checked-answer query return-to)
  (let* ((fields (filter-map (lambda (p) (and (string-prefix? "openid." (car p)) (cons (car p) (or (cdr p) "")))) query)) (of (lambda (name) (let (p (assoc (string-append "openid." name) fields)) (if p (cdr p) ""))))
         (signed (string-split (of "signed") #\,)) (endpoint (of "op_endpoint")) (claimed (of "claimed_id")) (address (without-fragment claimed)) (identity (of "identity")) (said (lambda (name) (let (s (of name)) (if (and (member name signed) (<= (string-length s) 255)) s "")))))
    (cond ((string=? (of "mode") "cancel") (no! "Signing in was broken off at the provider.")) ((not (string=? (of "mode") "id_res")) (no! "The provider says that something went wrong.")))
    (unless (and (<= (length fields) 100) (once-each? fields)) (no! "The provider's answer can't be read"))
    (unless (string=? (of "ns") version-2) (no! "Bad protocol version"))
    (for-each (lambda (name) (when (or (string=? (of name) "") (not (member name signed))) (no! (string-append name " must be signed but isn't")))) must-be-signed)
    (unless (string=? (of "return_to") return-to) (no! "Scheme, host or path don't match in return_to URL"))
    (unless (in-time? (of "response_nonce")) (no! "The provider's answer is too old, or its clock is wrong"))
    (unless (and (rx-find "^[!-~]{1,255}$" claimed) (string=? (normal-address address) address)) (no! "Could not verify the claimed ID"))
    (let (fault (address-fault address)) (when fault (no! fault)))
    (asking "Could not verify the claimed ID"
      (lambda ()
        (let*-values (((end) (+ (current-seconds) 20)) ((l _) (discover address end)))
          (unless (ormap (lambda (s) (and (not (service-any? s)) (string=? (service-endpoint s) endpoint) (if (string=? (service-local s) "") (or (string=? identity address) (string=? identity claimed)) (string=? identity (service-local s))))) l)
            (error "an address that doesn't name this provider, or another account there" address endpoint identity))
          (unless (provider-said-so? endpoint fields end) (no! "Could not verify assertion with provider")))))
    (unless (first-time? endpoint (of "response_nonce")) (no! "Nonce already used"))
    (values claimed (said "sreg.nickname") (said "sreg.email"))))
(def (provider-said-so? endpoint fields end) ; it isn't followed anywhere else: only the endpoint itself can say so
  (let-values (((status _ b __) (question endpoint end hops: 0 method: "POST" headers: '(("Content-Type" . "application/x-www-form-urlencoded"))
                                  body: (string->utf8 (fields->query (cons (cons "openid.mode" "check_authentication") (filter (lambda (p) (not (string=? (car p) "openid.mode"))) fields)))))))
    (let (lines (string-split (text-of b) #\newline)) (and (= status 200) (member "is_valid:true" lines) (member (string-append "ns:" version-2) lines) #t))))

;; an answer's number begins with the time it was made at; it counts once
(def nonce-age 300)
(def (nonce-time s) (let (m (rx-find "^([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z)[!-~]{0,235}$" s)) (let (at (and m (time-from (cadr m)))) (and at (car at)))))
(def (in-time? s) (let (at (nonce-time s)) (and at (< (abs (- (current-seconds) at)) nonce-age))))
(def nonces (make-hash-table-string)) (def nonce-lock (make-mutex 'nonces)) ; provider and number => when it can be forgotten
(def (first-time? endpoint s)
  (let ((key (string-append endpoint " " s)) (now (current-seconds)))
    (with-lock nonce-lock
      (lambda ()
        (for-each (lambda (p) (when (< (cdr p) now) (hash-remove! nonces (car p)))) (hash->list nonces))
        (and (not (hash-key? nonces key)) (begin (hash-put! nonces key (+ now nonce-age nonce-age)) #t))))))

;;; Whose they are

(def (openids-of u) (map (lambda (r) (new-object 'UserOpenID 'ID (id-of r) 'URI (hash-ref r 'uri) 'Show (and (hash-ref r 'show) (not (eqv? (hash-ref r 'show) 0))))) (rows "SELECT id, uri, \"show\" FROM user_open_id WHERE uid = ? ORDER BY id" (id-of u))))
(def (openid-owner address) (row "SELECT u.* FROM user u JOIN user_open_id o ON o.uid = u.id WHERE o.uri = ? AND u.type = 0" address))
;; => #f: it is somebody's already
(def (add-openid! u address)
  (in-transaction (lambda () (and (not (value "SELECT id FROM user_open_id WHERE uri = ?" address)) (begin (insert! "user_open_id" 'uid (id-of u) 'uri address 'show 0) #t)))))
(def (own-openid u id) (row "SELECT id, \"show\" FROM user_open_id WHERE id = ? AND uid = ?" id (id-of u)))
(def (delete-openid! u id) (in-transaction (lambda () (and (own-openid u id) (begin (run! "DELETE FROM user_open_id WHERE id = ? AND uid = ?" id (id-of u)) #t)))))
(def (toggle-openid! u id) (in-transaction (lambda () (let (r (own-openid u id)) (when r (run! "UPDATE user_open_id SET \"show\" = ? WHERE id = ?" (if (memv (hash-ref r 'show) '(0 #f)) 1 0) id))))))
