;;; jwt.ss: signed tokens (RFC 7519) with the keys Forgejo makes for them (modules/jwtx), and bcrypt, which it keeps secrets of
;;; applications with. RSA, ECDSA and Ed25519 by OpenSSL, bcrypt by the C library's crypt. A SECURITY BOUNDARY: a token counts only with the
;;; algorithm of our own key, whatever it says itself.
(import :std/ffi :std/crypto/hmac (only-in :std/crypto/digest sha256) (only-in :std/crypto/random random-bytes) :std/encoding/base64 :std/encoding/json :std/string/misc
        "../template/value" (only-in "helpers" current-seconds) (only-in "password" same?) (rename-in (only-in "sealed" signature-right? der der-number public-key ec rsa) (ec curve-key) (rsa rsa-key)) (only-in "webauthn" url-base64 url-bytes))
(export signer-public public-parts der-inside der-after der-number-at sign-bytes sign-digest bcrypt bcrypt-right? algorithms symmetric? new-private-key make-key signer-algorithm signer-id key->jwk sign-token read-token token-right? jwk->public)
(C-ffi-macrology)
(C-include "<openssl/evp.h>")
(C-include "<openssl/pem.h>")
(C-include "<openssl/x509.h>")
(C-include "<openssl/rsa.h>")
(C-include "<openssl/ec.h>")
(C-include "<openssl/err.h>")
(C-include "<crypt.h>")
(C-include "<string.h>")
(C-declare #<<END-C
/* => how many bytes, or -1 */
static int fg_crypt (const char *password, const char *setting, unsigned char *out, int size)
{ static struct crypt_data d; char *r; int n; memset (&d, 0, sizeof d); r = crypt_r (password, setting, &d); if (!r || (n = strlen (r)) > size) return -1; memcpy (out, r, n); return n; }
static int fg_from_bio (BIO *b, unsigned char *out, int size) { int n = BIO_pending (b); return n > 0 && n <= size && BIO_read (b, out, n) == n ? n : -1; }
/* kind: 0 RSA of that many bits, 1 a curve, 2 Ed25519; => PKCS #8 as PEM */
static int fg_new_key (int kind, int bits, unsigned char *out, int size)
{ int n = -1; EVP_PKEY *key = kind == 0 ? EVP_RSA_gen (bits) : kind == 1 ? EVP_EC_gen (bits == 256 ? "P-256" : bits == 384 ? "P-384" : "P-521") : EVP_PKEY_Q_keygen (NULL, NULL, "ED25519"); BIO *b = BIO_new (BIO_s_mem ());
  if (key && b && PEM_write_bio_PKCS8PrivateKey (b, key, NULL, NULL, 0, NULL, NULL) == 1) n = fg_from_bio (b, out, size);
  BIO_free (b); EVP_PKEY_free (key); ERR_clear_error (); return n; }
static EVP_PKEY *fg_key (const unsigned char *pem, int size) { BIO *b = BIO_new_mem_buf (pem, size); EVP_PKEY *k = b ? PEM_read_bio_PrivateKey (b, NULL, NULL, (void*) "") : NULL; BIO_free (b); return k; }
/* its public part, SubjectPublicKeyInfo */
static int fg_public (const unsigned char *pem, int pem_size, unsigned char *out, int size)
{ EVP_PKEY *key = fg_key (pem, pem_size); int n = key ? i2d_PUBKEY (key, NULL) : -1; unsigned char *p = out; if (n > 0 && n <= size) n = i2d_PUBKEY (key, &p); else n = -1; EVP_PKEY_free (key); ERR_clear_error (); return n; }
static int fg_sign (const unsigned char *pem, int pem_size, int hash, const unsigned char *data, int size, unsigned char *out, int out_size)
{ int n = -1; size_t have = out_size; const EVP_MD *md = hash == 256 ? EVP_sha256 () : hash == 384 ? EVP_sha384 () : hash == 512 ? EVP_sha512 () : hash == 1 ? EVP_sha1 () : NULL;
  EVP_PKEY *key = fg_key (pem, pem_size); EVP_MD_CTX *c = EVP_MD_CTX_new ();
  if (key && c && EVP_DigestSignInit (c, NULL, md, NULL, key) == 1 && EVP_DigestSign (c, out, &have, data, size) == 1) n = (int) have;
  EVP_MD_CTX_free (c); EVP_PKEY_free (key); ERR_clear_error (); return n; }
/* RSA over a SHA-256 that is known already */
static int fg_sign_digest (const unsigned char *pem, int pem_size, const unsigned char *digest, unsigned char *out, int out_size)
{ int n = -1; size_t have = out_size; EVP_PKEY *key = fg_key (pem, pem_size); EVP_PKEY_CTX *c = key ? EVP_PKEY_CTX_new (key, NULL) : NULL;
  if (c && EVP_PKEY_sign_init (c) == 1 && EVP_PKEY_CTX_set_rsa_padding (c, RSA_PKCS1_PADDING) == 1 && EVP_PKEY_CTX_set_signature_md (c, EVP_sha256 ()) == 1 && EVP_PKEY_sign (c, out, &have, digest, 32) == 1) n = (int) have;
  EVP_PKEY_CTX_free (c); EVP_PKEY_free (key); ERR_clear_error (); return n; }
END-C
)
(def-C (crypt* (password :- :u8vector) (setting :- :u8vector) (out :- :u8vector) (size :- :fixnum)) => :fixnum "fg_crypt((char*)___arg1, (char*)___arg2, (unsigned char*)___arg3, ___arg4)")
(def-C (new-key* (kind :- :fixnum) (bits :- :fixnum) (out :- :u8vector) (size :- :fixnum)) => :fixnum "fg_new_key(___arg1, ___arg2, (unsigned char*)___arg3, ___arg4)")
(def-C (public* (pem :- :u8vector) (pem-size :- :fixnum) (out :- :u8vector) (size :- :fixnum)) => :fixnum "fg_public((unsigned char*)___arg1, ___arg2, (unsigned char*)___arg3, ___arg4)")
(def-C (sign* (pem :- :u8vector) (pem-size :- :fixnum) (hash :- :fixnum) (data :- :u8vector) (size :- :fixnum) (out :- :u8vector) (out-size :- :fixnum))
  => :fixnum "fg_sign((unsigned char*)___arg1, ___arg2, ___arg3, (unsigned char*)___arg4, ___arg5, (unsigned char*)___arg6, ___arg7)")
(def-C (sign-digest* (pem :- :u8vector) (pem-size :- :fixnum) (digest :- :u8vector) (out :- :u8vector) (out-size :- :fixnum))
  => :fixnum "fg_sign_digest((unsigned char*)___arg1, ___arg2, (unsigned char*)___arg3, (unsigned char*)___arg4, ___arg5)")
(def (filled size write)                    ; write: buffer, size => how many bytes, or -1; => them, or #f
  (let* ((b (make-u8vector size 0)) (n (write b size))) (and (>= n 0) (subu8vector b 0 n))))

;;; bcrypt

(def (c-text s) (u8vector-append (string->utf8 s) (u8vector 0)))
(def (crypted secret setting) (let (b (and (not (string-index secret #\nul)) (filled 256 (cut crypt* (c-text secret) (c-text setting) <> <>)))) (and b (utf8->string b))))
(def (its-letters s)                        ; base64, with bcrypt's own alphabet
  (list->string (map (lambda (c) (string-ref "./ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789" (string-index "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/" c))) (string->list s))))
(def (bcrypt secret) (or (crypted secret (string-append "$2a$10$" (its-letters (substring (base64-encode (random-bytes 16)) 0 22)))) (error "bcrypt doesn't work here")))
(def (bcrypt-right? secret hash)
  (and (= (string-length hash) 60) (string-prefix? "$2" hash) (<= (u8vector-length (string->utf8 secret)) 72) (memv (string-ref hash 4) '(#\0 #\1)) (string<=? (substring hash 4 6) "14") ; more rounds than that would stop the server for seconds
       (let (h (crypted secret hash)) (and h (same? h hash)))))

;;; Keys

;; name: kind, hash, bits
(def algorithms '(("HS256" hmac 256) ("HS384" hmac 384) ("HS512" hmac 512) ("RS256" rsa 256 2048) ("RS384" rsa 384 3072) ("RS512" rsa 512 4096) ("ES256" ec 256 256) ("ES384" ec 384 384) ("ES512" ec 512 521) ("EdDSA" ed25519 0 0)))
(defstruct signer (algorithm secret public id) final: #t) ; secret: bytes, or a PEM's; public: SubjectPublicKeyInfo, or #f
(def (symmetric? algorithm) (eq? (cadr (assoc algorithm algorithms)) 'hmac))
(def (new-private-key algorithm)            ; => PEM
  (with ([_ kind _ bits] (assoc algorithm algorithms))
    (utf8->string (or (filled 8192 (cut new-key* (case kind ((rsa) 0) ((ec) 1) (else 2)) bits <> <>)) (error "no key could be made")))))
;; secret: bytes for HMAC, else the text of a PEM file => a key, or an error when it isn't one for this algorithm
(def (make-key algorithm secret)
  (if (symmetric? algorithm) (make-signer algorithm secret #f "")
    (let* ((pem (string->utf8 secret)) (public (or (filled 4096 (cut public* pem (u8vector-length pem) <> <>)) (error "this is no private key"))) (k (make-signer algorithm pem public (url-base64 (sha256 public)))))
      (public-numbers k) k)))

;; what of DER is at i => where its content starts, where it ends
(def (at-der b i)
  (let (n (u8vector-ref b (+ i 1)))
    (if (< n 128) (values (+ i 2) (+ i 2 n))
      (let (many (- n 128)) (let loop ((k 0) (size 0)) (if (= k many) (values (+ i 2 many) (+ i 2 many size)) (loop (+ k 1) (+ (* 256 size) (u8vector-ref b (+ i 2 k))))))))))
(def (inside b i) (let-values (((start _) (at-der b i))) start))
(def (after b i) (let-values (((_ end) (at-der b i))) end))
(def (number-at b i) (let-values (((start end) (at-der b i))) (if (and (> (- end start) 1) (zero? (u8vector-ref b start))) (subu8vector b (+ start 1) end) (subu8vector b start end))))
;; an RSA key's SubjectPublicKeyInfo => its modulus and exponent, as bytes
(def (public-parts b) (let (i (inside b (+ 1 (inside b (after b (inside b 0)))))) (values (number-at b i) (number-at b (after b i)))))
(def der-inside inside) (def der-after after) (def der-number-at number-at)
(def (coordinate algorithm) (case (caddr (assoc algorithm algorithms)) ((256) 32) ((384) 48) (else 66)))
(def (public-numbers k)                     ; what a JWK says of it
  (let* ((b (signer-public k)) (bits (+ 1 (inside b (after b (inside b 0))))) (n (u8vector-length b)) (left (- n bits)) (wrong (lambda () (error "the private key is of another kind than" (signer-algorithm k)))))
    (case (cadr (assoc (signer-algorithm k) algorithms))
      ((rsa) (unless (and (> left 200) (= 48 (u8vector-ref b bits))) (wrong)) (let (i (inside b bits)) ['kty "RSA" 'n (url-base64 (number-at b i)) 'e (url-base64 (number-at b (after b i)))]))
      ((ec) (let (size (coordinate (signer-algorithm k)))
              (unless (and (= left (+ 1 size size)) (= 4 (u8vector-ref b bits))) (wrong))
              ['kty "EC" 'crv (case size ((32) "P-256") ((48) "P-384") (else "P-521")) 'x (url-base64 (subu8vector b (+ bits 1) (+ bits 1 size))) 'y (url-base64 (subu8vector b (+ bits 1 size) n))]))
      (else (unless (= left 32) (wrong)) ['kty "OKP" 'crv "Ed25519" 'x (url-base64 (subu8vector b bits n))]))))
(def (key->jwk k) (if (signer-public k) (apply go-map 'alg (signer-algorithm k) 'kid (signer-id k) 'use "sig" (public-numbers k)) (go-map 'alg (signer-algorithm k) 'kty "oct" 'use "sig")))

;; somebody else's public key, a JWK as a table => SubjectPublicKeyInfo, or #f: not one for this algorithm
(def (jwk->public algorithm t)
  (with-catch (lambda (_) #f)
    (lambda ()
      (with ([_ kind hash . _] (assoc algorithm algorithms))
        (let ((is? (lambda (k v) (equal? (hash-get t k) v))) (part (lambda (k) (url-bytes (hash-ref t k)))))
          (case kind
            ((rsa) (and (is? "kty" "RSA") (let ((n (part "n")) (e (part "e"))) (and (<= 256 (u8vector-length n) 1025) (<= 1 (u8vector-length e) 8) (public-key rsa-key (der 48 (der-number n) (der-number e)))))))
            ((ec) (let* ((size (coordinate algorithm)) (x (part "x")) (y (part "y")))
                    (and (is? "kty" "EC") (is? "crv" (case size ((32) "P-256") ((48) "P-384") (else "P-521"))) (<= (u8vector-length x) size) (<= (u8vector-length y) size)
                         (public-key (u8vector-append curve-key (case size ((32) '#u8(6 8 42 134 72 206 61 3 1 7)) ((48) '#u8(6 5 43 129 4 0 34)) (else '#u8(6 5 43 129 4 0 35)))) (u8vector 4) (padded x size) (padded y size)))))
            ((ed25519) (let (x (part "x")) (and (is? "kty" "OKP") (is? "crv" "Ed25519") (= 32 (u8vector-length x)) (public-key '#u8(6 3 43 101 112) x))))
            (else #f)))))))
(def (token-right? algorithm public data s) (right? (make-signer algorithm #f public "") (string->utf8 data) s)) ; is s the signature of data
;;; Signing and checking

(def (hmac-of k data) ((case (caddr (assoc (signer-algorithm k) algorithms)) ((256) hmac-sha256) ((384) hmac-sha384) (else hmac-sha512)) (signer-secret k) data))
(def (padded b size) (let (n (u8vector-length b)) (if (< n size) (u8vector-append (make-u8vector (- size n) 0) b) b)))
(def (signature k data)
  (with ([_ kind hash . _] (assoc (signer-algorithm k) algorithms))
    (if (eq? kind 'hmac) (hmac-of k data)
      (let (s (or (filled 1024 (cut sign* (signer-secret k) (u8vector-length (signer-secret k)) hash data (u8vector-length data) <> <>)) (error "a token can't be signed")))
        (if (eq? kind 'ec) (let* ((size (coordinate (signer-algorithm k))) (i (inside s 0))) (u8vector-append (padded (number-at s i) size) (padded (number-at s (after s i)) size))) s))))) ; the two numbers side by side, not as DER
(def (sign-bytes k hash data) (or (filled 1024 (cut sign* (signer-secret k) (u8vector-length (signer-secret k)) hash data (u8vector-length data) <> <>)) (error "this can't be signed"))) ; hash: 1, 256, 384 or 512
(def (right? k data s)
  (with ([_ kind hash . _] (assoc (signer-algorithm k) algorithms))
    (case kind
      ((hmac) (same? (url-base64 (hmac-of k data)) (url-base64 s)))
      ((ec) (let (size (coordinate (signer-algorithm k))) (and (= (u8vector-length s) (* 2 size)) (signature-right? (signer-public k) hash data (der 48 (der-number (subu8vector s 0 size)) (der-number (subu8vector s size (* 2 size))))))))
      (else (signature-right? (signer-public k) hash data s)))))
(def (sign-digest k digest) (or (and (= 32 (u8vector-length digest)) (filled 1024 (cut sign-digest* (signer-secret k) (u8vector-length (signer-secret k)) digest <> <>))) (error "this can't be signed"))) ; RSA over a SHA-256
;; claims: what go-json writes as an object
(def (sign-token k claims)
  (let* ((head (if (signer-public k) (go-map 'alg (signer-algorithm k) 'kid (signer-id k) 'typ "JWT") (go-map 'alg (signer-algorithm k) 'typ "JWT"))) (part (lambda (v) (url-base64 (string->utf8 (go-json v))))) (data (string-append (part head) "." (part claims))))
    (string-append data "." (url-base64 (signature k (string->utf8 data))))))
;; => its claims, a table with texts as keys, or #f: not ours, or over
(def (read-token k s)
  (and (<= (string-length s) 32767)
       (let (parts (string-split s #\.))
         (and (= (length parts) 3)
              (with-catch (lambda (_) #f)
                (lambda ()
                  (let* ((read (lambda (p) (string->json (utf8->string (url-bytes p)) (JSONReadOptions object-as-hash: #t)))) (head (read (car parts))) (claims #f))
                    (and (hash-table? head) (equal? (hash-get head "alg") (signer-algorithm k)) (right? k (string->utf8 (string-append (car parts) "." (cadr parts))) (url-bytes (caddr parts)))
                         (begin (set! claims (read (cadr parts))) (hash-table? claims))
                         (let (over (hash-get claims "exp")) (or (not over) (and (real? over) (> over (current-seconds)))))
                         claims))))))))
