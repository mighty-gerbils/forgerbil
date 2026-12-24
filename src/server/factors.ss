;;; factors.ss: second factors as rows: one-time codes with their scratch code (models/auth/twofactor.go), security keys (webauthn.go).
;;; Which account it is, callers know; what they may do with it, too. A code counts once.
(import :std/string/misc (only-in :std/crypto/random random-bytes) :std/encoding/base32 "../template/value" "settings" "helpers" "db" "model" "password" "sealed" "webauthn" (only-in "web" log-line))
(export secret-key codes-of keys-of-user right-step code-right? use-code! renew-scratch! use-scratch! new-code-secret enroll! disable-codes! key-named key-known? add-security-key! use-security-key! own-security-key delete-security-key!)

(def (id-of r) (hash-ref r 'id))
(def (secret-key) (let (s (secret-setting "security.SECRET_KEY")) (if (string=? s "") "!#@FDEWREWR&*(" s)))
(def (codes-of u) (row "SELECT * FROM two_factor WHERE uid = ?" (id-of u)))
(def (keys-of-user u) (rows "SELECT * FROM webauthn_credential WHERE user_id = ? ORDER BY id" (id-of u)))
(def (now-step) (quotient (current-seconds) 30))

;;; One-time codes

(def (right-step secret said)               ; the step whose code it is: this one, or one before or after. #f: none
  (find (lambda (step) (same? (one-time-code secret step) said)) (let (n (now-step)) (list n (+ n 1) (- n 1)))))
(def (secret-of t)
  (or (with-catch false (lambda () (unseal (secret-key) "totp" "secret" (id-of t) (hash-ref t 'secret))))
      (begin (log-line "error: the one-time codes of account " (hash-ref t 'uid) " can't be checked: its secret was encrypted with another SECRET_KEY") #f)))
;; for the API, whose programs send the same code more than once in its half minute
(def (code-right? u said) (let* ((t (codes-of u)) (secret (and t (secret-of t)))) (and secret (right-step secret (string-trim said)) #t)))
;; at a page: a code that was taken, or an older one, isn't again. Forgejo keeps only the last one; the step is remembered here
(def used-steps (make-hash-table-eqv))      ; two_factor.id => step
(def (use-code! u said)
  (in-transaction
   (lambda ()
     (let* ((t (codes-of u)) (said (string-trim said)) (secret (and t (secret-of t))) (step (and secret (right-step secret said))))
       (and step (> step (hash-ref used-steps (id-of t) 0)) (not (equal? said (text (hash-ref t 'last_used_passcode))))
            (begin (hash-put! used-steps (id-of t) step) (run! "UPDATE two_factor SET last_used_passcode = ?, updated_unix = ? WHERE id = ?" said (current-seconds) (id-of t)) #t))))))

;; ten letters for when the telephone is lost; they count once
(def code-letters "ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
(def (letters-of bytes) (let (n (foldl (lambda (b n) (+ (* 256 n) b)) 0 (u8vector->list bytes))) (list->string (map (lambda (i) (string-ref code-letters (bitwise-and (arithmetic-shift n (- (* 5 (+ i 1)) 48)) 31))) (iota 10)))))
(def (scratch-hash said salt) (password-hash said "pbkdf2$10000$50" (string->utf8 salt)))
(def (new-scratch) (let ((said (letters-of (random-bytes 6))) (salt (base32-encode (random-bytes 10) padding: #f))) (values said salt (scratch-hash said salt))))
(def (renew-scratch! t)                     ; => the new one, to be shown once
  (let-values (((said salt hash) (new-scratch))) (run! "UPDATE two_factor SET scratch_salt = ?, scratch_hash = ?, updated_unix = ? WHERE id = ?" salt hash (current-seconds) (id-of t)) said))
(def (use-scratch! u said)
  (in-transaction
   (lambda ()
     (let* ((t (codes-of u)) (said (string-upcase (string-trim said))) (hash (and t (text (hash-ref t 'scratch_hash)))))
       (and t (not (string=? said "")) (not (string=? hash "")) (same? hash (scratch-hash said (text (hash-ref t 'scratch_salt)))) (begin (renew-scratch! t) #t))))))

(def (new-code-secret) (base32-encode (random-bytes 40) padding: #f))
(def (enroll! u secret)                     ; in a transaction; in the place of what was there. => the scratch code
  (disable-codes! u)
  (let*-values (((said salt hash) (new-scratch)) ((at) (current-seconds)) ((id) (begin (run! "INSERT INTO two_factor (uid, secret, scratch_salt, scratch_hash, last_used_passcode, created_unix, updated_unix) VALUES (?, ?, ?, ?, ?, ?, ?)" (id-of u) (u8vector 0) salt hash "" at at) (last-id))))
    (run! "UPDATE two_factor SET secret = ? WHERE id = ?" (seal (secret-key) "totp" "secret" id secret) id) said))
(def (disable-codes! u) (let (t (codes-of u)) (when t (hash-remove! used-steps (id-of t)) (run! "DELETE FROM two_factor WHERE id = ?" (id-of t)))))

;;; Security keys

(def (key-named u name) (row "SELECT * FROM webauthn_credential WHERE user_id = ? AND lower_name = ?" (id-of u) (string-downcase name)))
(def (key-known? id) (and (value "SELECT id FROM webauthn_credential WHERE credential_id = ?" id) #t))
(def (add-security-key! u name k)
  (let ((of (cut hash-ref k <>)) (at (current-seconds)))
    (run! "INSERT INTO webauthn_credential (name, lower_name, user_id, credential_id, public_key, attestation_type, aaguid, sign_count, clone_warning, backup_eligible, backup_state, legacy, created_unix, updated_unix) VALUES (?, ?, ?, ?, ?, ?, ?, ?, FALSE, ?, ?, FALSE, ?, ?)"
          name (string-downcase name) (id-of u) (of 'id) (of 'key) (of 'format) (of 'aaguid) (of 'count) (if (of 'eligible) 1 0) (if (of 'state) 1 0) at at)
    (last-id)))
;; => #t, or an error: why not
(def (use-security-key! u form challenge)
  (let-values (((k flags count) (check-assertion form challenge (id-of u) (lambda (id) (row "SELECT * FROM webauthn_credential WHERE user_id = ? AND credential_id = ?" (id-of u) id)))))
    (let ((legacy? (on? (hash-ref k 'legacy))) (eligible (if (bit-set? 3 flags) 1 0)) (at (current-seconds)))
      ;; whether a key can be copied to another device never changes; rows of Gitea's time don't say
      (unless (or legacy? (eq? (on? (hash-ref k 'backup_eligible)) (= eligible 1))) (error "security key: it can be backed up now, or can't any more"))
      (in-transaction
       (lambda ()
         (let (old (or (value "SELECT sign_count FROM webauthn_credential WHERE id = ?" (id-of k)) (error "security key: it was removed")))
           (run! "UPDATE webauthn_credential SET sign_count = ?, updated_unix = ? WHERE id = ?" (checked-counter old count) at (id-of k)))
         (when legacy? (run! "UPDATE webauthn_credential SET legacy = 0, backup_eligible = ?, backup_state = ? WHERE id = ?" eligible (if (bit-set? 4 flags) 1 0) (id-of k)))))
      #t)))
(def (own-security-key u id) (row "SELECT * FROM webauthn_credential WHERE user_id = ? AND id = ?" (id-of u) id))
(def (delete-security-key! k) (run! "DELETE FROM webauthn_credential WHERE id = ?" (id-of k)))
