;;; password.ss: Forgejo's password hashes, by OpenSSL: pbkdf2$<iterations>$<length> (its default).
(import :std/ffi :std/encoding/hex :std/string/misc)
(export password-matches? password-hash same?)
(C-ffi-macrology)
(C-include "<openssl/evp.h>")
(C-declare #<<END-C
static int fg_pbkdf2 (unsigned char *pass, int pass_size, unsigned char *salt, int salt_size, int rounds, unsigned char *out, int size)
{ return PKCS5_PBKDF2_HMAC ((char*)pass, pass_size, salt, salt_size, rounds, EVP_sha256 (), size, out); }
END-C
)
(def-C (pbkdf2 (pass :- :u8vector) (pass-size :- :fixnum) (salt :- :u8vector) (salt-size :- :fixnum) (rounds :- :fixnum) (out :- :u8vector) (size :- :fixnum))
  => :fixnum
  "fg_pbkdf2((unsigned char*)___arg1, ___arg2, (unsigned char*)___arg3, ___arg4, ___arg5, (unsigned char*)___arg6, ___arg7)")

(def (same? a b)                            ; every letter is looked at, whatever differs
  (and (= (string-length a) (string-length b))
       (let loop ((i 0) (diff 0))
         (if (= i (string-length a)) (zero? diff) (loop (+ i 1) (bitwise-ior diff (bitwise-xor (char->integer (string-ref a i)) (char->integer (string-ref b i)))))))))

;; salt: hex as Forgejo keeps an account's, or ten letters taken as they are (its oldest ones); a u8vector as it is.
;; => the hash in hex, or #f for any other algorithm than pbkdf2
(def (password-hash password algorithm salt)
  (let (parts (string-split algorithm #\$))
    (and (equal? (car parts) "pbkdf2") (<= (length parts) 3)
         (let* ((rounds (if (pair? (cdr parts)) (string->number (cadr parts)) 10000)) (size (if (= (length parts) 3) (string->number (caddr parts)) 50))
                (pass (string->utf8 password)) (salt (cond ((u8vector? salt) salt) ((= (string-length salt) 10) (string->utf8 salt)) (else (hex-decode salt)))) (out (make-u8vector size)))
           (and (= 1 (pbkdf2 pass (u8vector-length pass) salt (u8vector-length salt) rounds out size)) (hex-encode out))))))
(def (password-matches? password algorithm hash salt)
  (let (found (password-hash password algorithm salt)) (and found (same? found hash))))
