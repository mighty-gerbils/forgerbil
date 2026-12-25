;;; sealed.ss: what is encrypted in Forgejo's database (modules/keying), one-time codes (RFC 6238), and signatures of security keys. By OpenSSL.
(import "../text/lists" :std/ffi :std/crypto/hmac :std/encoding/base32 (only-in :std/crypto/random random-bytes) "password")
(export aes-cfb-decrypt aes-cfb-encrypt seal unseal one-time-code signed-by? signature-right? der der-number public-key ec rsa)
(C-ffi-macrology)
(C-include "<openssl/evp.h>")
(C-include "<openssl/x509.h>")
(C-include "<openssl/rsa.h>")
(C-include "<openssl/err.h>")
(C-declare #<<END-C
/* 1: done, or the seal is right */
static int fg_chacha (int seal, const unsigned char *key, const unsigned char *nonce, const unsigned char *aad, int aad_size, const unsigned char *in, int size, unsigned char *out, unsigned char *tag)
{ int n, ok; EVP_CIPHER_CTX *c = EVP_CIPHER_CTX_new ();
  if (!c) return 0;
  ok = EVP_CipherInit_ex (c, EVP_chacha20_poly1305 (), NULL, NULL, NULL, seal) == 1 && EVP_CIPHER_CTX_ctrl (c, EVP_CTRL_AEAD_SET_IVLEN, 12, NULL) == 1 && EVP_CipherInit_ex (c, NULL, NULL, key, nonce, seal) == 1
    && (seal || EVP_CIPHER_CTX_ctrl (c, EVP_CTRL_AEAD_SET_TAG, 16, tag) == 1) && EVP_CipherUpdate (c, NULL, &n, aad, aad_size) == 1 && EVP_CipherUpdate (c, out, &n, in, size) == 1 && EVP_CipherFinal_ex (c, out + n, &n) == 1
    && (!seal || EVP_CIPHER_CTX_ctrl (c, EVP_CTRL_AEAD_GET_TAG, 16, tag) == 1);
  EVP_CIPHER_CTX_free (c); ERR_clear_error (); return ok; }
static int fg_cfb_seal (const unsigned char *key, const unsigned char *iv, const unsigned char *in, int size, unsigned char *out)
{ int n = 0, ok; EVP_CIPHER_CTX *c = EVP_CIPHER_CTX_new ();
  if (!c) return 0;
  ok = EVP_EncryptInit_ex (c, EVP_aes_256_cfb128 (), NULL, key, iv) == 1 && EVP_EncryptUpdate (c, out, &n, in, size) == 1 && n == size;
  EVP_CIPHER_CTX_free (c); ERR_clear_error (); return ok; }
static int fg_cfb (const unsigned char *key, const unsigned char *iv, const unsigned char *in, int size, unsigned char *out)
{ int n = 0, ok; EVP_CIPHER_CTX *c = EVP_CIPHER_CTX_new ();
  if (!c) return 0;
  ok = EVP_DecryptInit_ex (c, EVP_aes_256_cfb128 (), NULL, key, iv) == 1 && EVP_DecryptUpdate (c, out, &n, in, size) == 1 && n == size;
  EVP_CIPHER_CTX_free (c); ERR_clear_error (); return ok; }
/* 1: right, 0: wrong, -1: this key can't be used. hash: 0 for Ed25519 */
static int fg_signed (const unsigned char *der, int der_size, int hash, int pss, const unsigned char *data, int size, const unsigned char *sig, int sig_size)
{ int r = -1; const unsigned char *p = der; const EVP_MD *md = hash == 256 ? EVP_sha256 () : hash == 384 ? EVP_sha384 () : hash == 512 ? EVP_sha512 () : hash == 1 ? EVP_sha1 () : NULL;
  EVP_PKEY *key = d2i_PUBKEY (NULL, &p, der_size); EVP_MD_CTX *c = EVP_MD_CTX_new (); EVP_PKEY_CTX *k = NULL;
  if (key && c && p == der + der_size && EVP_DigestVerifyInit (c, &k, md, NULL, key) == 1
      && (!pss || (EVP_PKEY_CTX_set_rsa_padding (k, RSA_PKCS1_PSS_PADDING) == 1 && EVP_PKEY_CTX_set_rsa_pss_saltlen (k, RSA_PSS_SALTLEN_AUTO) == 1)))
    r = EVP_DigestVerify (c, sig, sig_size, data, size) == 1;
  EVP_MD_CTX_free (c); EVP_PKEY_free (key); ERR_clear_error (); return r; }
END-C
)
(def-C (chacha (seal :- :fixnum) (key :- :u8vector) (nonce :- :u8vector) (aad :- :u8vector) (aad-size :- :fixnum) (in :- :u8vector) (size :- :fixnum) (out :- :u8vector) (tag :- :u8vector))
  => :fixnum
  "fg_chacha(___arg1, (unsigned char*)___arg2, (unsigned char*)___arg3, (unsigned char*)___arg4, ___arg5, (unsigned char*)___arg6, ___arg7, (unsigned char*)___arg8, (unsigned char*)___arg9)")
(def-C (cfb (key :- :u8vector) (iv :- :u8vector) (in :- :u8vector) (size :- :fixnum) (out :- :u8vector))
  => :fixnum
  "fg_cfb((unsigned char*)___arg1, (unsigned char*)___arg2, (unsigned char*)___arg3, ___arg4, (unsigned char*)___arg5)")
(def-C (cfb-seal (key :- :u8vector) (iv :- :u8vector) (in :- :u8vector) (size :- :fixnum) (out :- :u8vector))
  => :fixnum
  "fg_cfb_seal((unsigned char*)___arg1, (unsigned char*)___arg2, (unsigned char*)___arg3, ___arg4, (unsigned char*)___arg5)")
(def (aes-cfb-encrypt (key : :u8vector) (iv : :u8vector) (in : :u8vector))
  (unless (and (= 32 (u8vector-length key)) (= 16 (u8vector-length iv))) (error "a key has 32 bytes, its beginning 16"))
  (let (out (make-u8vector (u8vector-length in))) (if (or (zero? (u8vector-length in)) (= 1 (cfb-seal key iv in (u8vector-length in) out))) out (error "this can't be encrypted"))))
;; what Forgejo sealed before 14 (AES-256-CFB): key of 32 bytes, iv of 16
(def (aes-cfb-decrypt (key : :u8vector) (iv : :u8vector) (in : :u8vector))
  (unless (and (= 32 (u8vector-length key)) (= 16 (u8vector-length iv))) (error "a key has 32 bytes, its beginning 16"))
  (let (out (make-u8vector (u8vector-length in))) (if (or (zero? (u8vector-length in)) (= 1 (cfb key iv in (u8vector-length in) out))) out (error "this can't be decrypted"))))
(def-C (check-signature (der :- :u8vector) (der-size :- :fixnum) (hash :- :fixnum) (pss :- :fixnum) (data :- :u8vector) (size :- :fixnum) (sig :- :u8vector) (sig-size :- :fixnum))
  => :fixnum
  "fg_signed((unsigned char*)___arg1, ___arg2, ___arg3, ___arg4, (unsigned char*)___arg5, ___arg6, (unsigned char*)___arg7, ___arg8)")

;;; XChaCha20-Poly1305: a nonce of 24 bytes; the first 16 make another key (HChaCha20)

(def (word b i) (+ (u8vector-ref b i) (* 256 (u8vector-ref b (+ i 1))) (* 65536 (u8vector-ref b (+ i 2))) (* 16777216 (u8vector-ref b (+ i 3)))))
(def (other-key key nonce)
  (let (s (list->vector (append '(#x61707865 #x3320646e #x79622d32 #x6b206574) (map (lambda (i) (word key (* 4 i))) (iota 8)) (map (lambda (i) (word nonce (* 4 i))) (iota 4)))))
    (def (turn! to a b bits)                ; to: what is turned after b was added to a
      (vector-set! s a (bitwise-and (+ (vector-ref s a) (vector-ref s b)) #xFFFFFFFF))
      (let (x (bitwise-xor (vector-ref s to) (vector-ref s a))) (vector-set! s to (bitwise-and (bitwise-ior (arithmetic-shift x bits) (arithmetic-shift x (- bits 32))) #xFFFFFFFF))))
    (def (quarter! a b c d) (turn! d a b 16) (turn! b c d 12) (turn! d a b 8) (turn! b c d 7))
    (let loop ((i 0))
      (when (< i 10)
        (quarter! 0 4 8 12) (quarter! 1 5 9 13) (quarter! 2 6 10 14) (quarter! 3 7 11 15) (quarter! 0 5 10 15) (quarter! 1 6 11 12) (quarter! 2 7 8 13) (quarter! 3 4 9 14) (loop (+ i 1))))
    (list->u8vector (append-all (map (lambda (i) (let (w (vector-ref s i)) (map (lambda (k) (bitwise-and (arithmetic-shift w (* -8 k)) 255)) (iota 4)))) '(0 1 2 3 12 13 14 15))))))
(def (inner-nonce nonce) (u8vector-append (make-u8vector 4 0) (subu8vector nonce 16 24)))

;; Forgejo makes a key for each table out of app.ini's SECRET_KEY (HKDF, RFC 5869, without a salt); one of 32 bytes needs one round
(def (key-for secret table) (hmac-sha256 (hmac-sha256 (make-u8vector 32 0) (string->utf8 secret)) (u8vector-append (string->utf8 table) (u8vector 1))))
(def (column-and-id column id) (u8vector-append (string->utf8 (string-append column ":")) (list->u8vector (map (lambda (k) (bitwise-and (arithmetic-shift id (* -8 (- 7 k))) 255)) (iota 8)))))
;; text for a column of a table's row: nonce, what is hidden, seal
(def (seal secret table column id text)
  (let* ((nonce (random-bytes 24)) (in (string->utf8 text)) (n (u8vector-length in)) (out (make-u8vector n)) (tag (make-u8vector 16)) (aad (column-and-id column id)))
    (unless (= 1 (chacha 1 (other-key (key-for secret table) nonce) (inner-nonce nonce) aad (u8vector-length aad) in n out tag)) (error "a secret can't be encrypted"))
    (u8vector-append nonce out tag)))
(def (unseal secret table column id bytes)  ; => the text, or #f: made with another SECRET_KEY, or for another row
  (let (n (- (u8vector-length bytes) 40))
    (and (>= n 0)
         (let ((nonce (subu8vector bytes 0 24)) (out (make-u8vector n)) (aad (column-and-id column id)))
           (and (= 1 (chacha 0 (other-key (key-for secret table) nonce) (inner-nonce nonce) aad (u8vector-length aad) (subu8vector bytes 24 (+ 24 n)) n out (subu8vector bytes (+ 24 n) (+ 40 n)))) (utf8->string out))))))

;;; Six digits for a secret (base32) and a step of thirty seconds

(def (one-time-code secret step)
  (let* ((h (hmac-sha1 (base32-decode (string-upcase secret) no-padding: #t) (list->u8vector (map (lambda (k) (bitwise-and (arithmetic-shift step (* -8 (- 7 k))) 255)) (iota 8))))) (at (bitwise-and (u8vector-ref h 19) 15)) (b (lambda (i) (u8vector-ref h (+ at i))))
         (s (number->string (modulo (+ (* 16777216 (bitwise-and (b 0) 127)) (* 65536 (b 1)) (* 256 (b 2)) (b 3)) 1000000))))
    (string-append (make-string (- 6 (string-length s)) #\0) s)))

;;; Is sig one of data by a key as security keys write it (COSE, RFC 9053; here as cbor.ss reads it)? => #t, #f, or bad: not a key we can use

(def (der kind . parts)
  (let* ((body (u8vector-concatenate parts)) (n (u8vector-length body))) (u8vector-append (u8vector kind) (cond ((< n 128) (u8vector n)) ((< n 256) (u8vector 129 n)) (else (u8vector 130 (quotient n 256) (remainder n 256)))) body)))
(def (der-number b)                         ; a positive one
  (let* ((n (u8vector-length b)) (i (let loop ((i 0)) (if (and (< i (- n 1)) (zero? (u8vector-ref b i))) (loop (+ i 1)) i))) (b (subu8vector b i n))) (der 2 (if (bit-set? 7 (u8vector-ref b 0)) (u8vector-append (u8vector 0) b) b))))
(def (public-key about . parts) (der 48 (der 48 about) (apply der 3 (u8vector 0) parts)))
(def ec '#u8(6 7 42 134 72 206 61 2 1))
(def rsa '#u8(6 9 42 134 72 134 247 13 1 1 1 5 0))
(def kinds ; the algorithm's number: hash, PSS, then for a curve its number, the bytes of a coordinate and its name
  '((-7 256 0 1 32 #u8(6 8 42 134 72 206 61 3 1 7)) (-35 384 0 2 48 #u8(6 5 43 129 4 0 34)) (-36 512 0 3 66 #u8(6 5 43 129 4 0 35)) (-8 0 0) (-257 256 0) (-258 384 0) (-259 512 0) (-37 256 1) (-38 384 1) (-39 512 1)))
(def (signed-by? key data sig)
  (let* ((of (lambda (n) (let (p (and (list? key) (assoc n key))) (and p (cdr p))))) (bytes (lambda (n least most) (let (b (of n)) (and (u8vector? b) (<= least (u8vector-length b) most) b)))) (type (of 1)) (kind (assv (of 3) kinds))
         (spki (cond
                ((not kind) #f)
                ((and (eqv? type 2) (= (length kind) 6)) (with ([curve size name] (list-tail kind 3)) (let ((x (bytes -2 size size)) (y (bytes -3 size size))) (and x y (eqv? (of -1) curve) (public-key (u8vector-append ec name) (u8vector 4) x y)))))
                ((and (eqv? type 1) (eqv? (car kind) -8)) (let (x (bytes -2 32 32)) (and x (eqv? (of -1) 6) (public-key '#u8(6 3 43 101 112) x))))
                ((and (eqv? type 3) (<= (car kind) -37) (not (= (length kind) 6))) (let ((n (bytes -1 256 1024)) (e (bytes -2 1 4))) (and n e (public-key rsa (der 48 (der-number n) (der-number e))))))
                (else #f))))
    (if (not spki) 'bad (case (check-signature spki (u8vector-length spki) (cadr kind) (caddr kind) data (u8vector-length data) sig (u8vector-length sig)) ((1) #t) ((0) #f) (else 'bad)))))
;; the same for a public key as SubjectPublicKeyInfo; hash: 256, 384, 512, or 0 for Ed25519
(def (signature-right? spki hash data sig) (= 1 (check-signature spki (u8vector-length spki) hash 0 data (u8vector-length data) sig (u8vector-length sig))))
