;;; password.ss: Forgejo's password hashes (modules/auth/password/hash): pbkdf2$<iterations>$<length> (its default), argon2$<time>$<memory>$<lanes>$<length>
;;; and scrypt$<n>$<r>$<p>$<length> by OpenSSL, bcrypt$<cost> by the C library's crypt. Old accounts have those.
(import :std/ffi :std/encoding/hex :std/string/misc)
(export password-matches? password-hash known-algorithm fresh-salt? same?)
(C-ffi-macrology)
(C-include "<openssl/evp.h>")
(C-include "<openssl/kdf.h>")
(C-include "<openssl/core_names.h>")
(C-include "<openssl/params.h>")
(C-include "<openssl/err.h>")
(C-include "<crypt.h>")
(C-include "<string.h>")
(C-declare #<<END-C
static int fg_pbkdf2 (unsigned char *pass, int pass_size, unsigned char *salt, int salt_size, int rounds, unsigned char *out, int size)
{ return PKCS5_PBKDF2_HMAC ((char*)pass, pass_size, salt, salt_size, rounds, EVP_sha256 (), size, out); }
static int fg_argon2 (unsigned char *pass, int pass_size, unsigned char *salt, int salt_size, int rounds, int memory, int lanes, unsigned char *out, int size)
{ int ok = 0; unsigned int t = rounds, m = memory, l = lanes; OSSL_PARAM p[6];
  EVP_KDF *k = EVP_KDF_fetch (NULL, "ARGON2ID", NULL); EVP_KDF_CTX *c = k ? EVP_KDF_CTX_new (k) : NULL;
  p[0] = OSSL_PARAM_construct_octet_string (OSSL_KDF_PARAM_PASSWORD, pass, pass_size); p[1] = OSSL_PARAM_construct_octet_string (OSSL_KDF_PARAM_SALT, salt, salt_size);
  p[2] = OSSL_PARAM_construct_uint32 (OSSL_KDF_PARAM_ITER, &t); p[3] = OSSL_PARAM_construct_uint32 (OSSL_KDF_PARAM_ARGON2_MEMCOST, &m);
  p[4] = OSSL_PARAM_construct_uint32 (OSSL_KDF_PARAM_ARGON2_LANES, &l); p[5] = OSSL_PARAM_construct_end ();
  if (c) ok = EVP_KDF_derive (c, out, size, p) == 1;
  EVP_KDF_CTX_free (c); EVP_KDF_free (k); ERR_clear_error (); return ok; }
static int fg_scrypt (unsigned char *pass, int pass_size, unsigned char *salt, int salt_size, int n, int r, int p, unsigned char *out, int size)
{ int ok = EVP_PBE_scrypt ((char*)pass, pass_size, salt, salt_size, n, r, p, (uint64_t)1 << 30, out, size); ERR_clear_error (); return ok; }
/* pass and setting end with a NUL; out has 61 bytes */
static int fg_bcrypt (char *pass, char *setting, char *out)
{ static struct crypt_data d; char *s; memset (&d, 0, sizeof d); s = crypt_r (pass, setting, &d);
  if (!s || strlen (s) != 60) return 0;
  memcpy (out, s, 61); memset (&d, 0, sizeof d); return 1; }
END-C
)
(def-C (pbkdf2 (pass :- :u8vector) (pass-size :- :fixnum) (salt :- :u8vector) (salt-size :- :fixnum) (rounds :- :fixnum) (out :- :u8vector) (size :- :fixnum))
  => :fixnum
  "fg_pbkdf2((unsigned char*)___arg1, ___arg2, (unsigned char*)___arg3, ___arg4, ___arg5, (unsigned char*)___arg6, ___arg7)")

(def-C (argon2 (pass :- :u8vector) (pass-size :- :fixnum) (salt :- :u8vector) (salt-size :- :fixnum) (rounds :- :fixnum) (memory :- :fixnum) (lanes :- :fixnum) (out :- :u8vector) (size :- :fixnum))
  => :fixnum
  "fg_argon2((unsigned char*)___arg1, ___arg2, (unsigned char*)___arg3, ___arg4, ___arg5, ___arg6, ___arg7, (unsigned char*)___arg8, ___arg9)")
(def-C (scrypt (pass :- :u8vector) (pass-size :- :fixnum) (salt :- :u8vector) (salt-size :- :fixnum) (n :- :fixnum) (r :- :fixnum) (p :- :fixnum) (out :- :u8vector) (size :- :fixnum))
  => :fixnum
  "fg_scrypt((unsigned char*)___arg1, ___arg2, (unsigned char*)___arg3, ___arg4, ___arg5, ___arg6, ___arg7, (unsigned char*)___arg8, ___arg9)")
(def-C (bcrypt (pass :- :u8vector) (setting :- :u8vector) (out :- :u8vector))
  => :fixnum
  "fg_bcrypt((char*)___arg1, (char*)___arg2, (char*)___arg3)")

(def (same? a b)                            ; every letter is looked at, whatever differs
  (and (= (string-length a) (string-length b))
       (let loop ((i 0) (diff 0))
         (if (= i (string-length a)) (zero? diff) (loop (+ i 1) (bitwise-ior diff (bitwise-xor (char->integer (string-ref a i)) (char->integer (string-ref b i)))))))))

;; what an algorithm asks for: (kind number …), or #f for one that isn't known or asks for more than is sensible. "" is Forgejo's oldest
(def (algorithm-parts algorithm)
  (let* ((parts (string-split (if (string=? algorithm "") "pbkdf2" algorithm) #\$)) (kind (car parts)) (numbers (map (lambda (s) (and (<= 1 (string-length s) 9) (andmap char-numeric? (string->list s)) (string->number s))) (cdr parts))))
    (def (with-default l) (cond ((null? numbers) l) ((and (= (length numbers) (length l)) (andmap (lambda (n) (and n (> n 0))) numbers)) numbers) (else #f)))
    (def (within l . most) (and l (andmap <= l most) (cons kind l)))
    (cond ((string=? kind "pbkdf2") (within (with-default '(10000 50)) 10000000 512))
          ((string=? kind "argon2") (within (with-default '(2 65536 8 50)) 100 1048576 255 512))
          ((string=? kind "scrypt") (within (with-default '(65536 16 2 50)) 1048576 64 64 512))
          ((string=? kind "bcrypt") (within (with-default '(10)) 16)) (else #f))))
;; PASSWORD_HASH_ALGO's names as they are kept with a password (setting.go's aliases); what can't be done becomes Forgejo's usual one
(def (known-algorithm name)
  (let* ((whole (cond ((assoc name '(("pbkdf2" . "pbkdf2$50000$50") ("pbkdf2_v2" . "pbkdf2$50000$50") ("pbkdf2_hi" . "pbkdf2$320000$50") ("argon2" . "argon2$2$65536$8$50") ("scrypt" . "scrypt$65536$16$2$50") ("bcrypt" . "bcrypt$10"))) => cdr) (else name)))
         (parts (algorithm-parts whole)))
    (if (and parts (string-index whole #\$) (or (not (string=? (car parts) "pbkdf2")) (>= (cadr parts) 50000))
             (case (string->symbol (car parts)) ((bcrypt) (>= (cadr parts) 10)) ((argon2) (and (>= (caddr parts) 19456) (>= (last parts) 16))) ((scrypt) (and (>= (cadr parts) 16384) (>= (last parts) 16))) (else (>= (last parts) 16))))
      whole "pbkdf2$320000$50")))
(def (fresh-salt? salt) (= (string-length salt) 32))

(def (nul-ended s) (u8vector-append (string->utf8 s) (u8vector 0)))
;; what crypt makes of a password and a setting ($2a$10$ and 22 letters, or a whole hash); crypt stops at a NUL, so there may be none
(def (crypted password setting)
  (let (out (make-u8vector 61 0))
    (and (not (string-index password #\nul)) (= 1 (bcrypt (nul-ended password) (nul-ended setting) out)) (utf8->string (subu8vector out 0 60)))))
(def bcrypt-letters "./ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
(def (bcrypt-salt b)                        ; 16 bytes as 22 letters
  (list->string (map (lambda (i)
                       (let* ((bit (* i 6)) (at (quotient bit 8)) (two (+ (* 256 (u8vector-ref b at)) (if (< (+ at 1) 16) (u8vector-ref b (+ at 1)) 0))))
                         (string-ref bcrypt-letters (bitwise-and 63 (arithmetic-shift two (- (- 10 (remainder bit 8))))))))
                     (iota 22))))

;; salt: hex as Forgejo keeps an account's, or ten letters taken as they are (its oldest ones); a u8vector as it is.
;; => the hash in hex (bcrypt's as it writes it, with a salt of its own in it), or #f for an algorithm that isn't known
(def (password-hash password algorithm salt)
  (let (parts (algorithm-parts algorithm))
    (and parts
         (let* ((pass (string->utf8 password)) (salt (cond ((u8vector? salt) salt) ((= (string-length salt) 10) (string->utf8 salt)) (else (hex-decode salt)))) (size (last parts)))
           (def (hashed by . numbers)
             (let (out (make-u8vector size)) (and (= 1 (apply by pass (u8vector-length pass) salt (u8vector-length salt) (append numbers [out size]))) (hex-encode out))))
           (case (string->symbol (car parts))
             ((pbkdf2) (hashed pbkdf2 (cadr parts)))
             ((argon2) (hashed argon2 (cadr parts) (caddr parts) (cadddr parts)))
             ((scrypt) (hashed scrypt (cadr parts) (caddr parts) (cadddr parts)))
             (else (and (= (u8vector-length salt) 16) (<= (u8vector-length pass) 72)
                        (crypted password (string-append "$2b$" (if (< size 10) "0" "") (number->string size) "$" (bcrypt-salt salt))))))))))
(def (password-matches? password algorithm hash salt)
  (let* ((parts (algorithm-parts algorithm)) (bcrypt? (and parts (string=? (car parts) "bcrypt")))
         (found (cond ((not bcrypt?) (password-hash password algorithm salt)) ((and (= (string-length hash) 60) (string-prefix? "$2" hash)) (crypted password hash)) (else #f))))
    (and found (same? found hash))))
