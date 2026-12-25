;;; pgp-sign.ss: OpenPGP keys of the server's own and signatures with them: RSA and SHA-256, version 4, as every program reads them. A key is kept as
;;; Forgejo keeps it: armoured, without a password. Reading keys and checking signatures of others is in openpgp.ss.
(import :std/string/misc :std/encoding/base64 (only-in :std/crypto/digest sha1 digest-update! digest-final! Digest::sha256)
        (only-in "openpgp" armoured armour packets packed packet-tag packet-body mpi bytes-of) (only-in "sealed" der der-number) (only-in "helpers" current-seconds) (only-in "jwt" new-private-key make-key signer-public sign-digest der-inside der-after der-number-at))
(export new-pgp-key new-rsa-pem pem-of read-pgp-secret pgp-detached pgp-detached-bytes pgp-clear-signed pgp-public pem-of-rsa)

(defstruct pgp-secret (body signer) final: #t) ; body: of the public key's packet; signer: what jwt.ss signs with
(def (whole b) (let loop ((i 0) (n 0)) (if (= i (u8vector-length b)) n (loop (+ i 1) (+ (* 256 n) (u8vector-ref b i))))))
(def (bytes n) (bytes-of n (max 1 (quotient (+ (integer-length n) 7) 8))))
(def (as-mpi b) (let* ((n (whole b)) (b (bytes n))) (u8vector-append (bytes-of (integer-length n) 2) b)))
(def (pem-of-rsa b) (pem-of "RSA PRIVATE KEY" b)) ; PKCS #1
(def (pem-of kind b)
  (let (s (base64-encode b))
    (string-append "-----BEGIN " kind "-----\n" (let loop ((i 0) (out [])) (if (>= i (string-length s)) (string-concatenate (reverse out)) (loop (+ i 64) (cons* "\n" (substring s i (min (string-length s) (+ i 64))) out)))) "-----END " kind "-----\n")))
(def (fingerprint body) (sha1 (u8vector-append (u8vector #x99) (bytes-of (u8vector-length body) 2) body)))
(def (key-id body) (subu8vector (fingerprint body) 12 20))

;; PKCS #8 is a number, the algorithm, then PKCS #1 in a string of bytes: that is what we want
(def (new-rsa algorithm) (let* ((b (armoured (new-private-key algorithm) "PRIVATE KEY")) (i (der-inside b 0)) (i (der-after b (der-after b i)))) (subu8vector b (der-inside b i) (der-after b i))))
(def (new-rsa-pem algorithm) (let (private (pem-of-rsa (new-rsa algorithm))) (values private (pem-of "PUBLIC KEY" (signer-public (make-key "RS256" private))))))
;; a new one => (values private public), armoured. words: the name with it, as "Name (remark) <address>"; algorithm: RS256, RS384 or RS512 for 2048, 3072 or 4096 bits
(def (new-pgp-key words (algorithm "RS384"))
  (let* ((b (new-rsa algorithm)) (i (der-inside b 0))
         (l (let loop ((i (der-after b i)) (n 8) (out [])) (if (zero? n) (reverse out) (loop (der-after b i) (- n 1) (cons (der-number-at b i) out))))))
    (with ([n e d p q _ _ inverse] l)
      (let* ((made (current-seconds)) (body (u8vector-append (u8vector 4) (bytes-of made 4) (u8vector 1) (as-mpi n) (as-mpi e)))
             (numbers (u8vector-append (as-mpi d) (as-mpi q) (as-mpi p) (as-mpi inverse))) ; OpenPGP's u is p's inverse modulo q, theirs q's modulo p
             (secret (u8vector-append body (u8vector 0) numbers (bytes-of (modulo (sum numbers) 65536) 2)))
             (key (secret-of secret)) (name (string->utf8 words))
             (self (signature key #x13 (u8vector-append (u8vector #x99) (bytes-of (u8vector-length body) 2) body (u8vector #xb4) (bytes-of (u8vector-length name) 4) name) made
                     (u8vector 2 27 3 2 25 1 2 11 9 2 21 8 2 30 1))) ; may sign and certify, the main name, AES-256, SHA-256, changes are noticed
             (rest (u8vector-append (packed 13 name) self)))
        (values (string-append (armour "PGP PRIVATE KEY BLOCK" #f (u8vector-append (packed 5 secret) rest)) "\n") (string-append (armour "PGP PUBLIC KEY BLOCK" #f (u8vector-append (packed 6 body) rest)) "\n"))))))
(def (sum b) (let loop ((i 0) (n 0)) (if (= i (u8vector-length b)) n (loop (+ i 1) (+ n (u8vector-ref b i))))))
(def (secret-of b)                          ; the body of a secret key's packet
  (unless (and (= 4 (u8vector-ref b 0)) (memv (u8vector-ref b 5) '(1 3))) (error "this OpenPGP key isn't one of RSA"))
  (let*-values (((n i) (mpi b 6)) ((e i) (mpi b i)) ((body) (subu8vector b 0 i)))
    (unless (zero? (u8vector-ref b i)) (error "this OpenPGP key has a password"))
    (let*-values (((d i) (mpi b (+ i 1))) ((p i) (mpi b i)) ((q i) (mpi b i)) ((u _) (mpi b i)))
      (let* ((d* (whole d)) (less (lambda (x) (bytes (modulo d* (- (whole x) 1))))))
        (make-pgp-secret body (make-key "RS256" (pem-of-rsa (der 48 (der-number (u8vector 0)) (der-number n) (der-number e) (der-number d) (der-number q) (der-number p) (der-number (less q)) (der-number (less p)) (der-number u)))))))))
(def (read-pgp-secret text)                 ; armoured, as we or Forgejo made it; what comes first signs
  (let* ((b (or (armoured text "PGP PRIVATE KEY BLOCK") (error "this is no OpenPGP private key"))) (p (car (packets b)))) (unless (eqv? 5 (packet-tag p)) (error "this is no OpenPGP private key")) (secret-of (packet-body p))))
(def (pgp-public key) (pgp-secret-body key))

;; a signature's packet: kind 0 for bytes, 1 for text. data: bytes, or (lambda (take) …), which calls (take bytes how-many) until it has given all
(def (signature key kind data (made (current-seconds)) (more (u8vector)))
  (let* ((body (pgp-secret-body key)) (said (u8vector-append (u8vector 5 2) (bytes-of made 4) (u8vector 22 33 4) (fingerprint body) more)) (head (u8vector-append (u8vector 4 kind 1 8) (bytes-of (u8vector-length said) 2) said))
         (all (let (d (Digest::sha256)) (if (u8vector? data) (digest-update! d data) (data (lambda (b n) (digest-update! d b 0 n)))) (digest-update! d head) (digest-update! d (u8vector-append (u8vector 4 255) (bytes-of (u8vector-length head) 4))) (digest-final! d))) (id (u8vector-append (u8vector 9 16) (key-id body))))
    (packed 2 (u8vector-append head (bytes-of (u8vector-length id) 2) id (subu8vector all 0 2) (as-mpi (sign-digest (pgp-secret-signer key) all))))))
(def (pgp-detached-bytes key data) (signature key 0 data))
(def (pgp-detached key data) (armour "PGP SIGNATURE" #f (signature key 0 data)))
;; a text with its signature below: lines are signed as they are sent by mail, without the blanks at their ends
(def (pgp-clear-signed key text)
  (let* ((l (string-split* text)) (trimmed (lambda (s) (let loop ((n (string-length s))) (if (and (> n 0) (memv (string-ref s (- n 1)) '(#\space #\tab #\return))) (loop (- n 1)) (substring s 0 n))))))
    (string-append "-----BEGIN PGP SIGNED MESSAGE-----\nHash: SHA256\n\n" (string-concatenate (map (lambda (s) (string-append (if (string-prefix? "-" s) "- " "") s "\n")) l))
      (armour "PGP SIGNATURE" #f (signature key 1 (string->utf8 (if (null? l) "" (string-concatenate (cons* (trimmed (car l)) (map (lambda (s) (string-append "\r\n" (trimmed s))) (cdr l)))))))) "\n")))
(def (string-split* text)                   ; into lines; after an end of line at the end there is an empty one, as Go's clearsign has it
  (let loop ((i 0) (from 0) (out []))
    (cond ((= i (string-length text)) (reverse (cons (substring text from i) out))) ((char=? (string-ref text i) #\newline) (loop (+ i 1) (+ i 1) (cons (substring text from i) out))) (else (loop (+ i 1) from out)))))
