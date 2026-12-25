;;; webauthn.ss: security keys (W3C's WebAuthn, level 2): what the pages' script asks a browser for, and whether its answer is right.
;;; Forgejo asks a key to show who made it, and looks at the answer without knowing whom to trust; here it isn't asked for.
;;; A check that fails is an error; its words are for the log.
(import :std/string/misc :std/encoding/json :std/encoding/base64 (only-in :std/crypto/digest sha256) (only-in :std/crypto/random random-bytes) "../template/value" "settings" "cbor" "sealed")
(export new-challenge registering-options asserting-options check-registration check-assertion checked-counter url-base64 url-bytes)

(def (no! . why) (error (string-concatenate (cons* "security key: " why))))
(def (url-base64 bytes) (base64-encode bytes urlsafe: #t padding: #f))
(def (url-bytes s (what "a field"))         ; => bytes, or an error
  (let (s (if (string? s) (string-trim-end s) (no! what " isn't there")))
    (unless (and (not (= (modulo (string-length s) 4) 1)) (andmap (lambda (c) (or (char<=? #\a c #\z) (char<=? #\A c #\Z) (char<=? #\0 c #\9) (memv c '(#\- #\_)))) (string->list s))) (no! what " isn't base64"))
    (base64-decode s urlsafe: #t no-padding: #t)))
(def (string-trim-end s) (let loop ((n (string-length s))) (if (and (> n 0) (char=? (string-ref s (- n 1)) #\=)) (loop (- n 1)) (substring s 0 n))))

(def (domain) (setting "server.DOMAIN" "localhost"))
(def (origin)                               ; of ROOT_URL, as browsers write one
  (let* ((url (string-downcase (app-url))) (from (+ 3 (or (text-at url "://") (no! "ROOT_URL isn't an address")))) (to (or (string-index url #\/ from) (string-length url))) (site (substring url 0 to)) (usual (if (string-prefix? "https:" site) ":443" ":80")))
    (if (string-suffix? usual site) (substring site 0 (- (string-length site) (string-length usual))) site)))
(def (new-challenge) (url-base64 (random-bytes 32)))

(def kinds '(-7 -35 -36 -257 -258 -259 -37 -38 -39 -8)) ; the kinds of signature sealed.ss can check
(def (user-handle id)                       ; Go's binary.PutVarint in eight bytes
  (let loop ((n (* 2 id)) (out [])) (if (>= n 128) (loop (quotient n 128) (cons (+ 128 (remainder n 128)) out)) (let (l (reverse (cons n out))) (list->u8vector (append l (map (lambda (_) 0) (iota (max 0 (- 8 (length l)))))))))))
(def (registering-options challenge id name full-name)
  (go-map 'publicKey (go-map 'rp (go-map 'name (app-name) 'id (domain)) 'user (go-map 'name name 'displayName full-name 'id (url-base64 (user-handle id))) 'challenge challenge 'pubKeyCredParams (map (lambda (n) (go-map 'type "public-key" 'alg n)) kinds)
                             'timeout 120000 'authenticatorSelection (go-map 'userVerification "discouraged") 'attestation "none")))
(def (asserting-options challenge ids)
  (go-map 'publicKey (go-map 'challenge challenge 'timeout 120000 'rpId (domain) 'allowCredentials (map (lambda (id) (go-map 'type "public-key" 'id (url-base64 id))) ids) 'userVerification "discouraged")))

;;; Answers. said: the form as web.ss reads JSON, with "response" as a table

(def (said-in form name) (let (p (assoc name form)) (and p (cdr p))))
(def (part table name) (and (hash-table? table) (or (hash-get table name) (hash-get table (string->symbol name)))))
(def (key-id form)
  (let ((id (url-bytes (said-in form "id") "id")) (raw (url-bytes (said-in form "rawId") "rawId")))
    (unless (equal? (said-in form "type") "public-key") (no! "type isn't public-key")) (unless (and (equal? id raw) (<= 1 (u8vector-length id) 1023)) (no! "id isn't one")) id))
;; what the browser says it was asked, by whom => its bytes
(def (check-client! response type challenge)
  (let* ((bytes (url-bytes (part response "clientDataJSON") "clientDataJSON")) (t (string->json (utf8->string bytes) (JSONReadOptions object-as-hash: #t))))
    (unless (equal? (part t "type") type) (no! "asked for something else")) (unless (equal? (part t "challenge") challenge) (no! "another challenge"))
    (unless (equal? (part t "origin") (origin)) (no! "asked by another site")) (when (eq? (part t "crossOrigin") #t) (no! "asked from within another site's page"))
    bytes))
(def (four b at) (foldl (lambda (i n) (+ (* 256 n) (u8vector-ref b (+ at i)))) 0 '(0 1 2 3)))
;; authenticator data: whose site (32 bytes), flags, counter. => (values flags counter)
(def (check-authenticator! b)
  (when (< (u8vector-length b) 37) (no! "authenticatorData is too short")) (unless (equal? (subu8vector b 0 32) (sha256 (string->utf8 (domain)))) (no! "made for another site"))
  (let (flags (u8vector-ref b 32))
    (unless (bit-set? 0 flags) (no! "nobody was there")) (when (and (bit-set? 4 flags) (not (bit-set? 3 flags))) (no! "backed up, though it can't be"))
    (values flags (four b 33))))
(def (check-end! b flags at)                ; after the rest: extensions, if the flags say so, and nothing else
  (let (at (if (bit-set? 7 flags) (let-values (((x to) (cbor-read b at))) (unless (list? x) (no! "extensions aren't a map")) to) at)) (unless (= at (u8vector-length b)) (no! "authenticatorData goes on"))))

(def (backup-eligible? flags) (bit-set? 3 flags)) (def (backed-up? flags) (bit-set? 4 flags))
;; => a table: 'id, 'key (bytes), 'aaguid, 'count, 'eligible, 'state, 'format
(def (check-registration form challenge)
  (let ((id (key-id form)) (response (said-in form "response")))
    (check-client! response "webauthn.create" challenge)
    (let*-values (((all) (url-bytes (part response "attestationObject") "attestationObject")) ((made end) (cbor-read all)) ((of) (lambda (name) (let (p (and (list? made) (assoc name made))) (and p (cdr p))))) ((b) (of "authData")) ((format) (of "fmt")))
      (unless (and (= end (u8vector-length all)) (u8vector? b) (string? format) (<= (string-length format) 100)) (no! "attestationObject isn't one"))
      (let*-values (((flags count) (check-authenticator! b)) ((size) (if (and (bit-set? 6 flags) (> (u8vector-length b) 55)) (+ (* 256 (u8vector-ref b 53)) (u8vector-ref b 54)) (no! "it has no key"))) ((from) (+ 55 size)))
        (unless (and (< from (u8vector-length b)) (equal? id (subu8vector b 55 from))) (no! "another id"))
        (let-values (((key to) (cbor-read b from)))
          (check-end! b flags to)
          (when (or (not (list? key)) (eq? (signed-by? key (u8vector) (u8vector 0)) 'bad)) (no! "a kind of key that can't be used"))
          (go-map 'id id 'key (subu8vector b from to) 'aaguid (subu8vector b 37 53) 'count count 'eligible (backup-eligible? flags) 'state (backed-up? flags) 'format format))))))

;; find: id => its row, or #f. => (values row flags counter); the counter is for checked-counter
(def (check-assertion form challenge handle find)
  (let* ((id (key-id form)) (response (said-in form "response")) (row (or (find id) (no! "not one of theirs"))) (client (check-client! response "webauthn.get" challenge)) (b (url-bytes (part response "authenticatorData") "authenticatorData"))
         (said (part response "userHandle")) (sig (url-bytes (part response "signature") "signature")))
    (when (and (string? said) (not (string=? said "")) (not (equal? (url-bytes said "userHandle") (user-handle handle)))) (no! "somebody else's"))
    (let-values (((flags count) (check-authenticator! b)))
      (when (bit-set? 6 flags) (no! "a new key, not an answer")) (check-end! b flags 37)
      (let-values (((key _) (cbor-read (hash-ref row 'public_key)))) (unless (eq? #t (signed-by? key (u8vector-append b (sha256 client)) sig)) (no! "the signature is wrong")))
      (values row flags count))))
;; a key counts its signatures, or always says 0. One that doesn't go on was copied
(def (checked-counter old new) (if (and (<= new old) (not (= 0 old new))) (no! "its counter went back: there may be a copy of it") new))
