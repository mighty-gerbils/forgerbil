;;; gpg-keys.ss: somebody's GPG keys as rows (models/asymkey/gpg_key*.go). A key is theirs when it names an address they have confirmed, or when
;;; they sign a text of ours with it. A SECURITY BOUNDARY: signatures.ss believes these rows. Raises a `refusal`: words, or a list of used, no-email or
;;; not-signed and the key's id.
(import (only-in "openpgp" key-can-sign?) :std/string/misc "../text/patterns"
        "../template/value" "helpers" "db" "model" "openpgp" "signatures" (only-in "orgs" make-refusal) (only-in "issue-write" id-of insert!) (only-in "accounts" text-to-sign))
(export add-gpg-key! verify-gpg-key! delete-gpg-key! gpg-keys-of gpg-key-by exported-keys)

(def (gpg-keys-of uid) (rows "SELECT * FROM gpg_key WHERE owner_id = ? AND primary_key_id = '' ORDER BY id" uid))
(def (gpg-key-by uid id) (row "SELECT * FROM gpg_key WHERE id = ? AND owner_id = ? AND primary_key_id = ''" id uid))
(def (refuse! why) (raise (make-refusal why)))

;; a text of ours counts for five minutes, and with an end of a line behind it, as `echo` writes one
(def (signs-for-us? u signature keys)       ; keys: pgp-keys => the one that did, or #f
  (let (s (and (< (string-length signature) 20000) (read-signature signature)))
    (and s (memv (signature-kind s) '(0 1))
         (ormap (lambda (ago) (let (t (text-to-sign u ago)) (ormap (lambda (end) (find (cut signed-by-key? s <> (string->utf8 (string-append t end))) keys)) '("" "\n" "\r\n" "\n\n")))) '(0 1 2 3 4 5)))))
(def (ring-id r) (pgp-key-id (key-ring-key r)))
(def (ring-keys r) (cons (key-ring-key r) (map car (key-ring-subkeys r))))
(def (address-in name) (let (m (rx-find "<([^<>]*)>\\s*$" name)) (string-downcase (string-trim (if m (cadr m) name)))))

(def (add-gpg-key! u text signature)        ; => the new rows
  (let* ((rings (or (and (<= (string-length text) 100000) (read-keys text)) (refuse! "failed to parse gpg key openpgp: this is no public key"))) (signed? (not (string=? (string-trim signature) "")))
         (rings (if signed? (let (r (find (lambda (r) (signs-for-us? u signature (ring-keys r))) rings)) (if r [r] (refuse! (list 'not-signed (ring-id (car rings)))))) (once rings))))
    (in-transaction (lambda () (map (cut add-ring! u text <> signed?) rings)))))
(def (once rings) (let loop ((l rings) (ids []) (out [])) (cond ((null? l) (reverse out)) ((member (ring-id (car l)) ids) (loop (cdr l) ids out)) (else (loop (cdr l) (cons (ring-id (car l)) ids) (cons (car l) out))))))
(def forever -62135596800)                  ; Go's time that isn't set
(def (add-ring! u text r verified?)
  (let* ((key (key-ring-key r)) (id (pgp-key-id key)) (at (current-seconds)) (uid (id-of u)) (expires (if (zero? (key-ring-expires r)) forever (key-ring-expires r)))
         (named (map address-in (map car (filter (lambda (n) (not (cdr n))) (key-ring-names r))))) (mine (filter (lambda (e) (member (hash-ref e 'lower_email) named)) (rows "SELECT * FROM email_address WHERE uid = ? AND is_activated = 1 ORDER BY id" uid))))
    (when (value "SELECT id FROM gpg_key WHERE key_id = ? LIMIT 1" id) (refuse! (list 'used id)))
    (when (and (null? mine) (not verified?)) (refuse! (list 'no-email id)))
    (def (keep! k main ends emails)
      (let ((sign? (if (key-can-sign? k) 1 0)) (hide? (if (memv (pgp-key-algorithm k) '(1 2 16 18 25 26)) 1 0)))
        (insert! "gpg_key" 'owner_id uid 'key_id (pgp-key-id k) 'primary_key_id main 'content (packet-text k (not (string=? main ""))) 'created_unix at 'expired_unix ends 'added_unix at 'emails emails 'verified (if (and verified? (string=? main "")) 1 0)
          'can_sign sign? 'can_encrypt_comms hide? 'can_encrypt_storage hide? 'can_certify sign?)))
    (run! "DELETE FROM gpg_key_import WHERE key_id = ?" id) (run! "INSERT INTO gpg_key_import (key_id, content) VALUES (?, ?)" id text)
    (let (new (keep! key "" expires (go-json (map (lambda (e) (vector "ID" (id-of e) "UID" uid "Email" (hash-ref e 'email) "LowerEmail" (hash-ref e 'lower_email) "IsActivated" #t "IsPrimary" (and (on? (hash-ref e 'is_primary)) #t))) mine))))
      (for-each (lambda (s) (keep! (car s) id (if (zero? (cdr s)) expires (cdr s)) "null")) (key-ring-subkeys r))
      (row "SELECT * FROM gpg_key WHERE id = ?" new))))

(def (verify-gpg-key! u id signature)       ; id: a key's as people write it => its row
  (let* ((k (or (row "SELECT * FROM gpg_key WHERE owner_id = ? AND key_id = ? AND primary_key_id = ''" (id-of u) (string-upcase id)) (refuse! (list 'gone id))))
         (keys (filter identity (map (lambda (k) (and (on? (hash-ref k 'can_sign)) (packet-key (text (hash-ref k 'content))))) (cons k (gpg-parts k))))))
    (unless (signs-for-us? u signature keys) (refuse! (list 'not-signed (hash-ref k 'key_id))))
    (run! "UPDATE gpg_key SET verified = 1 WHERE id = ?" (id-of k)) (row "SELECT * FROM gpg_key WHERE id = ?" (id-of k))))
(def (delete-gpg-key! k)
  (in-transaction
   (lambda ()
     (run! "DELETE FROM gpg_key_import WHERE key_id = ?" (hash-ref k 'key_id))
     (run! "DELETE FROM gpg_key WHERE primary_key_id = ? AND owner_id = ?" (hash-ref k 'key_id) (hash-ref k 'owner_id)) (run! "DELETE FROM gpg_key WHERE id = ?" (id-of k)))))

(def (exported-keys uid)                    ; /<name>.gpg
  (let* ((l (gpg-keys-of uid)) (one (lambda (k) (key-packets (or (value "SELECT content FROM gpg_key_import WHERE key_id = ?" (hash-ref k 'key_id)) "") (hash-ref k 'key_id)))) (parts (map one l)) (lost (filter-map (lambda (k b) (and (zero? (u8vector-length b)) (hash-ref k 'key_id))) l parts)))
    (armour "PGP PUBLIC KEY BLOCK" (cond ((pair? lost) (string-append "The keys with the following IDs couldn't be exported and need to be reuploaded " (joined lost ", "))) ((null? l) "This user hasn't uploaded any GPG keys.") (else #f)) (apply u8vector-append parts))))
(def (filter-map f a b) (filter identity (map f a b)))
