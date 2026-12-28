;;; signatures.ss: whose signature a commit or tag has, and what it is worth in a repository (models/asymkey/*_object_verification.go).
;;; A SECURITY BOUNDARY: "verified" is said here only, and rules that want signed commits believe it. Forgejo's rules, but an address counts only as
;;; long as it is its owner's and confirmed (Forgejo keeps what it was when the key was added). The server's own key (own-key) counts for the server.
(import :std/error :std/io :std/string/misc :std/encoding/json :std/encoding/base64
        "../template/value" "settings" "helpers" "db" "git" "model" "openpgp" "own-key")
(export check signed-of load-signed! check-commits check-commit check-tag trust-of trust-model (struct-out verdict) verification-object verification-of-row signed-commit? right-by-key? key-emails gpg-parts gpg-key-object)

;;; What is signed, and by what: bytes as git keeps them

(def none-signed 'none)
(def (starts? b at end word) (let (n (u8vector-length word)) (and (<= (+ at n) end) (let loop ((i 0)) (or (= i n) (and (eqv? (u8vector-ref b (+ at i)) (u8vector-ref word i)) (loop (+ i 1))))))))
(def (line-end b at) (let (n (u8vector-length b)) (let loop ((i at)) (if (or (= i n) (= 10 (u8vector-ref b i))) i (loop (+ i 1))))))
(def sign-headers (map string->utf8 '("gpgsig " "gpgsig-sha256 ")))
(def (commit-parts b)                       ; => (the signature's text . the bytes signed), or 'none
  (let (n (u8vector-length b))
    (let loop ((at 0) (signature []) (payload []) (signing? #f))
      (let* ((end (line-end b at)) (next (min n (+ end 1))) (header (and (not signing?) (find (lambda (w) (starts? b at end w)) sign-headers))))
        (cond
         ((or (= at n) (= end at)) (if (null? signature) none-signed (cons (text-of (u8vector-concatenate (reverse signature))) (u8vector-concatenate (reverse (cons (subu8vector b at n) payload))))))
         ((and signing? (= 32 (u8vector-ref b at))) (loop next (cons (subu8vector b (+ at 1) next) signature) payload #t))
         ((and header (null? signature)) (loop next (cons (subu8vector b (+ at (u8vector-length header)) next) signature) payload #t))
         (header 'none)                     ; two of them: nobody can say which counts
         (else (loop next signature (cons (subu8vector b at next) payload) #f)))))))
(def tag-marks (map string->utf8 '("-----BEGIN PGP SIGNATURE-----\n" "-----BEGIN SSH SIGNATURE-----\n")))
(def (tag-parts b)                          ; a tag's is its last lines
  (let (n (u8vector-length b))
    (let loop ((at 0) (body? #f) (found #f))
      (if (>= at n) (if found (cons (string-trim (text-of (subu8vector b found n))) (subu8vector b 0 found)) none-signed)
        (let (end (line-end b at)) (loop (+ end 1) (or body? (= end at)) (if (and body? (ormap (lambda (w) (starts? b at (min n (+ end 1)) w)) tag-marks)) at found)))))))
(def (signed-of directory id (tag? #f))
  (if (object-id? id) (remembered [directory 'signed id] (lambda () (let (b (git-bytes directory "cat-file" (if tag? "tag" "commit") id)) (if b (if tag? (tag-parts b) (commit-parts b)) none-signed)))) none-signed))
;; many commits at once, however many => a table of what signed-of says of them. Not only remembered: that keeps the last few thousand, and each one
;; it has dropped again would cost a run of git. One git doesn't give is left out: signed-of asks for it by itself
(def (load-signed! directory ids)
  (let (known (make-hash-table-string))
    (for-each
     (lambda (some)
       (let (new (filter (lambda (id) (and (object-id? id) (let (p (remembered [directory 'signed id] false)) (when p (hash-put! known id p)) (not p)))) some))
         (when (and (pair? new) (pair? (cdr new)))
           (let (all (u8vector))
             (run-git directory ["cat-file" "--batch"] (lambda ((in : Writer)) (in.write (string->utf8 (string-concatenate (map (cut string-append <> "\n") new))))) (lambda (out) (set! all (all-of out))) seconds: 60)
             (let loop ((at 0))             ; "<id> commit <size>\n", the bytes, "\n"
               (when (< at (u8vector-length all))
                 (let* ((end (line-end all at)) (w (string-split (text-of (subu8vector all at end)) #\space)) (size (and (= (length w) 3) (string->number (caddr w)))) (from (+ end 1)))
                   (cond ((not size) (loop from))
                         ((<= (+ from size) (u8vector-length all))
                          (when (string=? (cadr w) "commit") (let (p (commit-parts (subu8vector all from (+ from size)))) (hash-put! known (car w) p) (remembered [directory 'signed (car w)] (lambda () p))))
                          (loop (+ from size 1)))))))))))
     (in-lots ids 500))
    known))

;;; Whose

(def (their-address? uid email) (and (value "SELECT id FROM email_address WHERE uid = ? AND lower_email = ? AND is_activated = 1" uid (string-downcase email)) #t))
(def (key-emails k)                         ; those the key itself names, which its owner has and has confirmed
  (let (l (with-catch (lambda (_) []) (lambda () (let (v (string->json (text (hash-ref k 'emails)) (JSONReadOptions object-as-hash: #t))) (if (list? v) v [])))))
    (filter (lambda (e) (and (string? e) (their-address? (hash-ref k 'owner_id) e))) (map (lambda (e) (and (hash-table? e) (hash-get e "Email"))) l))))
(def (first-email k) (value "SELECT email FROM email_address WHERE uid = ? AND is_activated = 1 ORDER BY id LIMIT 1" (hash-ref k 'owner_id)))
(def (counting-email keys)                  ; => an address by which one of these keys counts, or #f
  (ormap (lambda (k) (let (l (key-emails k)) (cond ((pair? l) (car l)) ((on? (hash-ref k 'verified)) (first-email k)) (else #f)))) keys))

;;; Is it right? What a key says of a signature never changes, so it is kept

(def (kept-right about content check) (if about (remembered [(car about) 'right (cdr about) content] check) (check))) ; about: (folder . an object's id), or #f
(def (right-by-key? s k payload (about #f))
  (and (on? (hash-ref k 'can_sign))
       (let* ((content (text (hash-ref k 'content))) (check (lambda () (let (key (packet-key content)) (if (and key (string=? (pgp-key-id key) (hash-ref k 'key_id)) (signed-by-key? s key payload)) 'yes 'no)))))
         (eq? 'yes (kept-right about content check)))))
(def (gpg-parts k) (rows "SELECT * FROM gpg_key WHERE primary_key_id = ? AND owner_id = ? ORDER BY id" (hash-ref k 'key_id) (hash-ref k 'owner_id)))
(def (right-by? s k payload about) (find (lambda (k) (right-by-key? s k payload about)) (cons k (gpg-parts k)))) ; => the key or subkey

;; committer: a row or #f, then a name and address; signer: a row or #f; key: (gpg . its id), (ssh . its fingerprint) or #f
(defstruct verdict (verified warning reason committer committer-name committer-email signer email key) final: #t)
(def (check parts name email about)
  (let* ((committer (owner-of-address email)) (say (lambda (verified? warning? reason signer address key) (make-verdict verified? warning? reason committer name email signer address key))) (no (lambda (reason warning? key) (say #f warning? reason #f "" key))))
    (def (by-us kind)                       ; signed by this server itself: nobody's account, unless somebody here has the key as theirs
      (let (id (if about (let (x (remembered [(car about) 'ours (cdr about)] (lambda () (or (own-key-right? (car parts) (cdr parts)) 'no)))) (and (string? x) x)) (own-key-right? (car parts) (cdr parts))))
        (and id (let (k (own-key)) (say #t #f (string-append (own-name k) " / " id) (hash (id 0) (name (own-name k)) (email (own-email k))) (own-email k) (cons kind id))))))
    (def (right signer address k) (say #t #f (string-append (hash-ref signer 'name) " / " (hash-ref k 'key_id)) signer address (cons 'gpg (hash-ref k 'key_id))))
    (def (by-ssh)
      (let (k (and committer (find (lambda (k) (eq? 'yes (kept-right about (hash-ref k 'content) (lambda () (if (ssh-signature-right? (hash-ref k 'content) (car parts) "git" (cdr parts)) 'yes 'no)))))
                                   (rows "SELECT * FROM public_key WHERE owner_id = ? AND verified = 1 AND type = 1 ORDER BY id" (hash-ref committer 'id)))))
        (if k (say #t #f (string-append (hash-ref committer 'name) " / " (hash-ref k 'fingerprint)) committer email (cons 'ssh (hash-ref k 'fingerprint))) (or (by-us 'ssh) (no "gpg.error.no_gpg_keys_found" #f #f)))))
    (def (by-gpg)
      (let (s (read-signature (car parts)))
        (if (or (not s) (not (eqv? 0 (signature-kind s)))) (no "gpg.error.extract_sign" #f #f)
          (let* ((id (signature-issuer s)) (named (if (string=? id "") [] (rows "SELECT * FROM gpg_key WHERE key_id = ? ORDER BY id" id)))
                 (by-name (ormap (lambda (k)
                                   (let* ((main (text (hash-ref k 'primary_key_id))) (address (counting-email (cons k (if (string=? main "") [] (rows "SELECT * FROM gpg_key WHERE key_id = ? AND owner_id = ?" main (hash-ref k 'owner_id)))))) (signer (and address (user-by-id (hash-ref k 'owner_id)))) (used (and signer (right-by? s k (cdr parts) about))))
                                     (and used (right signer address used)))) named)))
            (or by-name
                (and committer
                     (ormap (lambda (k) (and (or (on? (hash-ref k 'verified)) (member (string-downcase email) (map string-downcase (key-emails k)))) (let (used (right-by? s k (cdr parts) about)) (and used (right committer email used)))))
                            (rows "SELECT * FROM gpg_key WHERE owner_id = ? AND primary_key_id = '' ORDER BY id" (hash-ref committer 'id))))
                (by-us 'gpg)
                (if (pair? named) (no "gpg.error.probable_bad_signature" #t (cons 'gpg id)) (no "gpg.error.no_gpg_keys_found" #f (cons 'gpg id))))))))
    (cond ((eq? parts 'none) (no "gpg.error.not_signed_commit" #f #f)) ((string-prefix? "-----BEGIN SSH SIGNATURE-----" (car parts)) (by-ssh)) (else (by-gpg)))))
(def (check-commit directory c (parts #f)) (check (or parts (signed-of directory (commit-hash c))) (commit-committer-name c) (commit-committer-email c) (cons directory (commit-hash c))))
(def (check-commits directory cs) (let (known (load-signed! directory (map commit-hash cs))) (map (lambda (c) (check-commit directory c (hash-get known (commit-hash c)))) cs)))
(def (check-tag directory id name email) (check (signed-of directory id #t) name email (cons directory id)))

;;; What it is worth in a repository: "" unless it is right

(def (trust-model repo)
  (let (n (or (hash-ref repo 'trust_model) 0))
    (if (memv n '(1 2 3)) n (let (p (assoc (string-downcase (setting "repository.signing.DEFAULT_TRUST_MODEL" "collaborator")) '(("committer" . 1) ("collaborator" . 2) ("collaboratorcommitter" . 3)))) (if p (cdr p) 2)))))
(def (belongs? repo uid)
  (or (eqv? uid (hash-ref repo 'owner_id))
      (and (value "SELECT id FROM collaboration WHERE repo_id = ? AND user_id = ?" (hash-ref repo 'id) uid) #t)
      (and (value "SELECT tu.id FROM team_user tu JOIN team_repo tr ON tr.team_id = tu.team_id JOIN team_unit x ON x.team_id = tu.team_id WHERE tr.repo_id = ? AND x.type = 1 AND tu.uid = ? LIMIT 1" (hash-ref repo 'id) uid) #t)))
(def (trust-of v repo)
  (if (not (verdict-verified v)) ""
    (let* ((id (hash-ref (verdict-signer v) 'id)) (nobody? (and (eqv? id 0) (not (verdict-committer v)) (equal? (verdict-email v) (verdict-committer-email v)))) (same? (or nobody? (and (verdict-committer v) (eqv? id (hash-ref (verdict-committer v) 'id))))) (model (trust-model repo)))
      (cond ((= model 1) (if same? "trusted" "unmatched"))
            ((eqv? id 0) (if (and (= model 3) (not nobody?)) "untrusted" "trusted")) ; this server's
            ((not (belongs? repo id)) (if same? "untrusted" "unmatched"))
            ((and (= model 3) (not same?)) "unmatched") (else "trusted")))))
(def (person row name email) (if row (user-object row) (new-object 'User 'ID 0 'Name name 'Email email 'GetDisplayName name 'HomeLink "")))
(def (verification-object v repo)           ; repo: its row
  (let* ((key (verdict-key v)) (gpg (and key (eq? 'gpg (car key)) (cdr key))))
    (new-object 'Verification 'Verified (verdict-verified v) 'Warning (verdict-warning v) 'Reason (verdict-reason v) 'TrustStatus (trust-of v repo)
      'CommittingUser (person (verdict-committer v) (verdict-committer-name v) (verdict-committer-email v)) 'SigningUser (let (s (verdict-signer v)) (cond ((not s) (void)) ((eqv? 0 (hash-ref s 'id)) (person #f (hash-ref s 'name) (hash-ref s 'email))) (else (user-object s)))) 'SigningEmail (verdict-email v)
      'SigningKey (if gpg (new-object 'GPGKey 'KeyID gpg 'PaddedKeyID (padded-id gpg)) (void)) 'SigningSSHKey (if (and key (not gpg)) (new-object 'PublicKey 'Fingerprint (cdr key)) (void)))))
(def (verification-of-row repo c) (verification-object (check-commit (repo-path repo) c) repo))
(def (signed-commit? repo c) (not (eq? 'none (signed-of (repo-path repo) (commit-hash c)))))
(def (padded-id s) (if (> (string-length s) 15) s (string-append (make-string (- 16 (string-length s)) #\0) s)))
(def (gpg-key-object k)
  (new-object 'GPGKey 'ID (hash-ref k 'id) 'KeyID (hash-ref k 'key_id) 'PaddedKeyID (padded-id (hash-ref k 'key_id)) 'Verified (on? (hash-ref k 'verified)) 'AddedUnix (hash-ref k 'added_unix) 'ExpiredUnix (let (at (or (hash-ref k 'expired_unix) 0)) (if (> at 0) at 0))
    'Emails (map (lambda (e) (new-object 'EmailAddress 'Email e)) (key-emails k)) 'SubsKey (map gpg-key-object (if (string=? "" (text (hash-ref k 'primary_key_id))) (gpg-parts k) []))))
