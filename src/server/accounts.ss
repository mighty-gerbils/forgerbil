;;; accounts.ss: what somebody can change about their own account, as rows: SSH keys, access tokens, the password, e-mail addresses,
;;; preferences (models/asymkey, models/auth/access_token.go, services/user). Callers know who asks and hold the transaction.
;;; What can't be done is raised as a `refusal`; its words are HTML, ready to be shown.
(import (only-in "places" program-at scratch in-scratch) "../text/lists" :std/error :std/io :std/os/process :std/string/misc "../text/patterns" :std/encoding/hex :std/encoding/base64 (only-in :std/net/uri uri-encode uri-decode) (only-in :std/crypto/random random-bytes) (only-in :std/crypto/digest sha256 sha1)
        "../template/value" "settings" "locale" "helpers" "db" "git" "model" "password" "reports" "outside" "mail" (only-in "web" good-key new-algorithm log-line cookie set-cookie! new-session! session-cookie) (only-in "orgs" draw-picture! refusal refusal? refusal-words make-refusal) (only-in "issue-write" insert! id-of))
(export #t)

(def (words key . args) (safe-text (apply tr key args)))
(def (deny! key . args) (raise (make-refusal (apply words key args))))
(def (listed name default) (map (lambda (s) (string-downcase (string-trim s))) (string-split (setting name default) #\,)))
;; what app.ini takes from everybody, or from those who sign in another way: "manage_ssh_keys", "manage_password" …
(def (feature-off? u feature)
  (or (and (> (or (hash-ref u 'login_type) 0) 1) (member feature (listed "admin.EXTERNAL_USER_DISABLE_FEATURES" ""))) (and (member feature (listed "admin.USER_DISABLED_FEATURES" "")) #t)))

;;; SSH keys

;; the fields of a key's data (RFC 4253): each has its length in four bytes before it. => u8vectors, or #f
(def (key-fields bytes)
  (let (end (u8vector-length bytes))
    (let loop ((i 0) (out []))
      (cond ((= i end) (reverse out)) ((> (+ i 4) end) #f)
            (else (let* ((n (+ (* 16777216 (u8vector-ref bytes i)) (* 65536 (u8vector-ref bytes (+ i 1))) (* 256 (u8vector-ref bytes (+ i 2))) (u8vector-ref bytes (+ i 3)))) (to (+ i 4 n))) (and (<= to end) (loop to (cons (subu8vector bytes (+ i 4) to) out)))))))))
(def (bit-length bytes)                     ; of a positive number
  (let loop ((i 0)) (cond ((= i (u8vector-length bytes)) 0) ((zero? (u8vector-ref bytes i)) (loop (+ i 1))) (else (+ (* 8 (- (u8vector-length bytes) i 1)) (integer-length (u8vector-ref bytes i)))))))
(def (number-of bytes) (foldl (lambda (b n) (+ (* 256 n) b)) 0 (u8vector->list bytes)))
(def curves '(("ecdsa-sha2-nistp256" "nistp256" 65 256) ("ecdsa-sha2-nistp384" "nistp384" 97 384) ("ecdsa-sha2-nistp521" "nistp521" 133 521)))
(def (utf8 b) (with-catch (lambda (_) "") (lambda () (utf8->string b))))
(def (point? b size) (and (= (u8vector-length b) size) (= (u8vector-ref b 0) 4)))
;; => (kind . bits), as ssh-keygen says them, or #f: not a key of a type we know, or not a whole one
(def (key-kind type fields)
  (let ((is? (lambda (n) (= (length fields) n))) (curve (assoc type curves)) (at (cut list-ref fields <>)))
    (cond
     ((string=? type "ssh-ed25519") (and (is? 2) (= (u8vector-length (at 1)) 32) '("ed25519" . 256)))
     ((string=? type "ssh-rsa")
      (and (is? 3) (<= 1 (u8vector-length (at 1)) 4) (<= 1 (u8vector-length (at 2)) 2049) (< (u8vector-ref (at 1) 0) 128) (< (u8vector-ref (at 2) 0) 128) (let (e (number-of (at 1))) (and (>= e 3) (odd? e))) (cons "rsa" (bit-length (at 2)))))
     (curve (and (is? 3) (string=? (utf8 (at 1)) (cadr curve)) (point? (at 2) (caddr curve)) (cons "ecdsa" (cadddr curve))))
     ((string=? type "sk-ssh-ed25519@openssh.com") (and (is? 3) (= (u8vector-length (at 1)) 32) '("ed25519-sk" . 256)))
     ((string=? type "sk-ecdsa-sha2-nistp256@openssh.com") (and (is? 4) (string=? (utf8 (at 1)) "nistp256") (point? (at 2) 65) '("ecdsa-sk" . 256)))
     (else #f))))
(def least-bits '(("ed25519" . 256) ("ed25519-sk" . 256) ("ecdsa" . 256) ("ecdsa-sk" . 256) ("rsa" . 3071)))
(def (bits-needed kind) (or (string->number (setting (string-append "ssh.minimum_key_sizes." kind) (setting (string-append "ssh.minimum_key_sizes." (string-upcase kind)) ""))) (cdr (assoc kind least-bits))))

(def (key-data s)                           ; base64 => bytes, or #f
  (and (<= 16 (string-length s) 12002) (rx-find "^[A-Za-z0-9+/]+={0,2}$" s) (zero? (modulo (string-length s) 4)) (with-catch (lambda (_) #f) (lambda () (base64-decode s)))))
;; what somebody pasted => "type data comment", one line, or a refusal (CheckPublicKeyString)
(def (key-line-of pasted)
  (let* ((s (string-trim pasted)) (wrong (lambda (why) (deny! "form.invalid_ssh_key" why))))
    (when (> (string-length s) 20000) (wrong "this is too long for a key")) ; before its lines are looked at: there may be a million
    (when (or (text-at s "PRIVATE KEY") (string-prefix? "PuTTY-User-Key-File" s)) (deny! "form.must_use_public_key"))
    (when (text-at s "-----BEGIN") (wrong "this server takes a key as one line, as in ~/.ssh/id_ed25519.pub, not in PEM form"))
    (let*-values (((lines) (map (lambda (l) (if (string-suffix? "\r" l) (substring l 0 (- (string-length l) 1)) l)) (string-split s #\newline)))
                  ((type data comment)
                   (if (string-prefix? "---- BEGIN SSH2 PUBLIC KEY ----" s) (values "" (ssh2-data lines) "")
                     (let* ((line (string-concatenate lines)) (i (string-index line #\space)) (rest (if i (substring line (+ i 1) (string-length line)) "")) (j (string-index rest #\space)))
                       (cond ((not i) (values "" line "")) (j (values (substring line 0 i) (substring rest 0 j) (string-trim (substring rest (+ j 1) (string-length rest))))) (else (values (substring line 0 i) rest "")))))))
      (let* ((bytes (or (key-data data) (wrong "this isn't the data of a key"))) (fields (or (key-fields bytes) (wrong "the data of the key isn't whole"))) (own (if (pair? fields) (utf8 (car fields)) "")) (type (if (string=? type "") own type)))
        (unless (string=? type own) (wrong (string-append "key type and content does not match: " type " - " own)))
        (when (ormap (lambda (c) (or (char<? c #\space) (char=? c #\delete))) (string->list comment)) (wrong "only a single line with a single key please"))
        (let (kind (or (key-kind type fields) (wrong (string-append "key type is not allowed, or the key isn't whole: " type))))
          (when (and (setting-on? "server.MINIMUM_KEY_SIZE_CHECK" #t) (< (cdr kind) (bits-needed (car kind)))) (wrong (string-append "key length is not enough: got " (number->string (cdr kind)) ", needs " (number->string (bits-needed (car kind))))))
          (string-trim (string-append type " " data " " comment)))))))
(def (ssh2-data lines)                      ; without the first and the last line, and what is said about the key
  (let loop ((l lines) (goes-on? #f) (out []))
    (cond ((null? l) (string-concatenate (reverse out))) ((or goes-on? (string-index (car l) #\:) (string-index (car l) #\-)) (loop (cdr l) (string-suffix? "\\" (car l)) out)) (else (loop (cdr l) #f (cons (string-trim (car l)) out))))))
(def (fingerprint-of data) (string-append "SHA256:" (rx-replace "=+$" (base64-encode (sha256 (base64-decode data))) "")))

(def (keys-of u) (rows "SELECT * FROM public_key WHERE owner_id = ? AND type <> 3 ORDER BY id" (id-of u)))
(def (add-key! u title pasted title-of: (title-of #f)) ; => its row. title-of: makes the title out of the fingerprint
  (let* ((line (key-line-of pasted)) (mark (fingerprint-of (cadr (string-split line #\space)))) (title (if title-of (title-of mark) title)))
    (when (value "SELECT id FROM public_key WHERE fingerprint = ?" mark) (raise (make-refusal 'used)))
    (when (value "SELECT id FROM public_key WHERE owner_id = ? AND name = ?" (id-of u) title) (raise (make-refusal 'named)))
    (let (at (current-seconds))
      (row "SELECT * FROM public_key WHERE id = ?" (insert! "public_key" 'owner_id (id-of u) 'name title 'fingerprint mark 'content line 'mode 2 'type 1 'login_source_id 0 'created_unix at 'updated_unix at 'verified 0)))))
;; one's own only (Forgejo lets an administrator take away anybody's here, by its number). => #f: there is none
(def (own-key u id) (row "SELECT * FROM public_key WHERE id = ? AND owner_id = ? AND type = 1" id (id-of u)))
(def (kept-elsewhere? key) (let (id (or (hash-ref key 'login_source_id) 0)) (and (> id 0) (value "SELECT id FROM login_source WHERE id = ?" id) #t))) ; LDAP, say, gives it back anyway
(def (delete-key! key) (run! "DELETE FROM public_key WHERE id = ?" (id-of key)))

;; Showing that one has the private half: a text to sign, which counts for five to six minutes and for this person only
(def (text-to-sign u (ago 0)) (hex-encode (sha256 (u8vector-append good-key (string->utf8 (string-append "verify " (number->string (id-of u)) " " (number->string (- (quotient (current-seconds) 60) ago))))))))
(def keygen (getenv "FORGERBIL_SSH_KEYGEN" (program-at "/usr/bin/ssh-keygen")))
(def (signed? key text signature)           ; ssh-keygen says so
  (let* ((at (in-scratch "forgerbil-signed-")) (signers (string-append at ".key")) (sig (string-append at ".sig")) (l (string-split (hash-ref key 'content) #\space))
         (write-new (lambda (path s) (call-with-output-file [path: path create: #t permissions: #o600] (lambda (out) (write-subu8vector s 0 (u8vector-length s) out))))))
    (unwind-protect
     (begin
       (write-new signers (string->utf8 (string-append "somebody " (car l) " " (cadr l) "\n"))) (write-new sig (string->utf8 signature))
       (using (p (start-process! keygen ["ssh-keygen" "-Y" "verify" "-f" signers "-I" "somebody" "-n" (setting "server.DOMAIN" "localhost") "-s" sig] directory: (scratch) environment: ["PATH=/usr/bin:/bin" "LANG=C.UTF-8"] gxexec: starter? helper: starter) : Process)
         (unwind-protect
          (let (errors (spawn (lambda () (with-catch void (lambda () (all-of (p.stderr)))))))
            (with-catch void (lambda () (using (in (p.stdin) : Writer) (let (b (string->utf8 text)) (in.write b 0 (u8vector-length b))))))
            (with-catch void (lambda () (Closer-close (p.stdin))))
            (all-of (p.stdout)) (thread-join! errors)
            (using (end (p.wait) : ProcessExit) (eqv? end.code 0)))
          (p.close))))
     (for-each (lambda (f) (when (file-exists? f) (delete-file f))) [signers sig]))))
;; also as Windows' shells send it, with a line's end behind it
(def (verified? u key signature)
  (and (< (string-length signature) 20000)
       (ormap (lambda (ago) (let (t (text-to-sign u ago)) (or (signed? key t signature) (and (< ago 2) (signed? key (string-append t "\r\n") signature))))) '(0 1 2 3 4 5))))

;;; Access tokens

(def letters "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
(def (random-text n) (list->string (map (lambda (b) (string-ref letters (modulo b 64))) (u8vector->list (random-bytes n)))))
(def (new-secret)                           ; => the token, its salt and its hash
  (let ((token (hex-encode (random-bytes 20))) (salt (random-text 22))) (values token salt (password-hash token "pbkdf2$10000$50" (string->utf8 salt)))))
(def categories* '("activitypub" "admin" "misc" "notification" "organization" "package" "issue" "repository" "user"))
;; as Forgejo keeps them: each once, in its order, without what another one says already; "all" for all. #f: one we don't know
(def (normal-scopes l)
  (let* ((l (filter (lambda (s) (not (member s '("" "sudo")))) l)) (all? (member "all" l)) (has? (lambda (s) (member s l))))
    (and (andmap (lambda (s) (or (member s '("all" "public-only")) (ormap (lambda (c) (member s [(string-append "read:" c) (string-append "write:" c)])) categories*))) l)
         (let* ((of (map (lambda (c) (cond ((or all? (has? (string-append "write:" c))) (string-append "write:" c)) ((has? (string-append "read:" c)) (string-append "read:" c)) (else #f))) categories*))
                (rest (if (andmap (lambda (s) (and s (string-prefix? "write:" s))) of) ["all"] (filter values of))))
           (if (has? "public-only") (cons "public-only" rest) rest)))))
(def (tokens-of u) (rows "SELECT * FROM access_token WHERE uid = ? ORDER BY created_unix DESC" (id-of u)))
(def (token-named? u name) (and (value "SELECT id FROM access_token WHERE uid = ? AND name = ?" (id-of u) name) #t))
;; repos: their ids, or #f: every one. => the token, which nobody can be told again
(def (new-token! u name scopes repos)
  (let-values (((token salt hash) (new-secret)))
    (let* ((at (current-seconds)) (id (insert! "access_token" 'uid (id-of u) 'name name 'token_hash hash 'token_salt salt 'token_last_eight (substring token 32 40) 'scope (joined scopes ",") 'created_unix at 'updated_unix at 'resource_all_repos (if repos 0 1))))
      (when repos (for-each (lambda (r) (insert! "access_token_resource_repo" 'token_id id 'repo_id r 'created_unix at)) repos))
      token)))
(def (renew-token! u id)                    ; => the new one, or #f: they have none by this number
  (and (value "SELECT id FROM access_token WHERE id = ? AND uid = ?" id (id-of u))
       (let-values (((token salt hash) (new-secret)))
         (run! "UPDATE access_token SET token_hash = ?, token_salt = ?, token_last_eight = ?, updated_unix = ? WHERE id = ?" hash salt (substring token 32 40) (current-seconds) id) token)))
(def (delete-token! u id)                   ; => #f: they have none by this number
  (and (value "SELECT id FROM access_token WHERE id = ? AND uid = ?" id (id-of u))
       (begin (run! "DELETE FROM access_token_resource_repo WHERE token_id = ?" id) (run! "DELETE FROM access_token WHERE id = ?" id) #t)))

;;; The password

(def kinds-of-letters
  '(("lower" "abcdefghijklmnopqrstuvwxyz" "form.password_lowercase_one") ("upper" "ABCDEFGHIJKLMNOPQRSTUVWXYZ" "form.password_uppercase_one") ("digit" "0123456789" "form.password_digit_one")
    ("spec" " !\"#$%&'()*+,-./:;<=>?@[\\]^_{|}~`" "form.password_special_one")))
(def (letters-needed)
  (let (l (filter (lambda (s) (not (string=? s ""))) (listed "security.PASSWORD_COMPLEXITY" "off")))
    (if (member l '(() ("off"))) [] (let (found (filter (lambda (k) (member (car k) l)) kinds-of-letters)) (if (null? found) kinds-of-letters found)))))
(def (check-new-password! s)
  (let ((least (or (string->number (setting "security.MIN_PASSWORD_LENGTH" "8")) 8)) (needed (letters-needed)))
    (when (< (u8vector-length (string->utf8 s)) least) (deny! "auth.password_too_short" least))
    (unless (andmap (lambda (k) (ormap (lambda (c) (string-index (cadr k) c)) (string->list s))) needed)
      (raise (make-refusal (string-append (words "form.password_complexity") "<ul>" (string-concatenate (map (lambda (k) (string-append "<li>" (words (caddr k)) "</li>")) needed)) "</ul>"))))
    (when (setting-on? "security.PASSWORD_CHECK_PWN" #f)
      (let (known? (with-catch (lambda (e) (log-line "error: whether a password is a known one can't be asked: " (call-with-output-string (cut display-exception e <>))) (deny! "auth.password_pwned_err")) (lambda () (stolen? s))))
        (when known? (deny! "auth.password_pwned" "https://haveibeenpwned.com/Passwords"))))))
;; the same as a value: what is wrong with it, or #f. It may ask another server, so never in a transaction
(def (password-fault s) (with-catch (lambda (e) (if (refusal? e) (refusal-words e) (raise e))) (lambda () (check-new-password! s) #f)))
;; haveibeenpwned.com is told the first five letters of the password's hash, never the password, and answers with all hashes it has that begin so
(def pwned (getenv "FORGERBIL_PWNED" "https://api.pwnedpasswords.com/range/"))
(def (stolen? s)
  (let* ((hash (string-upcase (hex-encode (sha1 (string->utf8 s))))) (rest (substring hash 5 40)) (a (ask-outside (string-append pwned (substring hash 0 5)) headers: '(("User-Agent" . "Forgerbil") ("Add-Padding" . "true")))))
    (unless (eqv? (car a) 200) (error "not an answer to go by" (car a)))
    (ormap (lambda (line) (let (m (rx-find "^([0-9A-Fa-f]{35}):([0-9]+)\\s*$" line)) (and m (string=? (string-upcase (cadr m)) rest) (not (zero? (string->number (caddr m))))))) (string-split (cdr a) #\newline))))
(def (set-password! u s)                    ; "remember me" ends everywhere, and so does what the tokens in letters allow (incoming.ss)
  (let* ((salt (hex-encode (random-bytes 16))) (algorithm (new-algorithm s)) (hash (password-hash s algorithm salt)))
    (run! "DELETE FROM forgejo_auth_token WHERE uid = ?" (id-of u))
    (run! "UPDATE user SET passwd = ?, passwd_hash_algo = ?, salt = ?, must_change_password = 0, rands = ?, updated_unix = ? WHERE id = ?" hash algorithm salt (hex-encode (random-bytes 16)) (current-seconds) (id-of u))))

;;; E-mail addresses

(def (emails-of u) (rows "SELECT * FROM email_address WHERE uid = ? ORDER BY id" (id-of u)))
(def (own-email u id) (row "SELECT * FROM email_address WHERE id = ? AND uid = ?" id (id-of u)))
(def (glob->regexp g) (string-append "^" (string-concatenate (map (lambda (c) (case c ((#\*) ".*") ((#\?) ".") (else (if (or (char-alphabetic? c) (char-numeric? c) (char=? c #\-)) (string c) (string #\\ c))))) (string->list g))) "$"))
(def (address? s)                           ; plainer than what mail allows: no quotes, comments or names
  (let (m (rx-find "^([a-zA-Z0-9!#$%&'*+/=?^_`{|}~][a-zA-Z0-9!#$%&'*+/=?^_`{|}~-]*(?:\\.[a-zA-Z0-9!#$%&'*+/=?^_`{|}~-]+)*)@([a-zA-Z0-9](?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?)$" s))
    (and m (not (text-at (caddr m) "..")) (caddr m))))
(def (allowed-domain? domain)
  (let* ((among (lambda (names) (filter (lambda (g) (not (string=? g ""))) (append-all (map (cut listed <> "") names))))) (yes (among '("service.EMAIL_DOMAIN_ALLOWLIST" "service.EMAIL_DOMAIN_WHITELIST"))) (no (among '("service.EMAIL_DOMAIN_BLOCKLIST"))) (domain (string-downcase domain))
         (in? (lambda (l) (ormap (lambda (g) (and (rx-find (glob->regexp g) domain) #t)) l))))
    (if (pair? yes) (in? yes) (not (in? no)))))
;; the address that stands for a hidden one is its owner's: whoever else had it would have their commits too
(def (somebody-elses? s name) (let ((s (string-downcase s)) (end (string-append "@" (string-downcase (no-reply))))) (and (string-suffix? end s) (not (string=? s (string-append (string-downcase name) end))))))
(def (add-email! u s)
  (let (domain (address? s))
    (unless (and domain (allowed-domain? domain) (not (somebody-elses? s (hash-ref u 'name)))) (deny! "form.email_invalid"))
    (when (value "SELECT id FROM email_address WHERE lower_email = ?" (string-downcase s)) (deny! "form.email_been_used"))
    (insert! "email_address" 'uid (id-of u) 'email s 'lower_email (string-downcase s) 'is_activated (if (mail-confirmed?) 0 1) 'is_primary 0)))
;; does an account wait for its mail to be answered? Who isn't active though the address is confirmed was shut out by an administrator, and no link lets them in again
(def (awaits-mail? u) (and u (not (on? (hash-ref u 'is_active))) (not (on? (hash-ref u 'prohibit_login))) (not (closed-by u)) (value "SELECT id FROM email_address WHERE uid = ? AND lower_email = ? AND is_activated = 0" (id-of u) (string-downcase (text (hash-ref u 'email)))) #t))
;; who switched an account off, "admin" or "directory" (a source that didn't know it any more), or #f
(def (closed-by u) (value "SELECT setting_value FROM user_setting WHERE user_id = ? AND setting_key = 'forgerbil.closed'" (id-of u)))
(def (closed! u who) (if who (put-user-setting! u "forgerbil.closed" who) (run! "DELETE FROM user_setting WHERE user_id = ? AND setting_key = 'forgerbil.closed'" (id-of u))))
(def (delete-email! e) (run! "DELETE FROM email_address WHERE id = ? AND is_primary = 0" (id-of e)))
(def (make-primary! u e)
  (keep-for-reports! u)
  (run! "UPDATE user SET email = ?, updated_unix = ? WHERE id = ?" (hash-ref e 'email) (current-seconds) (id-of u))
  (run! "UPDATE email_address SET is_primary = (id = ?) WHERE uid = ?" (id-of e) (id-of u))
  (run! "DELETE FROM forgejo_auth_token WHERE uid = ? AND purpose IN ('password_reset', 'user_activation')" (id-of u))) ; links in letters to the old address

;;; The profile

(def (keep-for-reports! u) (keep-copy! of-user (id-of u)))
(def profile-columns '("full_name" "website" "location" "description" "pronouns"))
(def (change-user! u . columns+values)      ; the names of columns are ours, never of a form
  (when (let loop ((l columns+values)) (and (pair? l) (or (member (car l) profile-columns) (loop (cddr l))))) (keep-for-reports! u))
  (let loop ((l columns+values) (names []) (values* []))
    (if (pair? l) (loop (cddr l) (cons (car l) names) (cons (cadr l) values*))
      (apply run! (string-append "UPDATE user SET " (joined (map (cut string-append <> " = ?") (reverse names)) ", ") ", updated_unix = ? WHERE id = ?") (append (reverse values*) [(current-seconds) (id-of u)])))))
(def (site-schemes) (filter (lambda (s) (not (string=? s ""))) (listed "service.VALID_SITE_URL_SCHEMES" "http,https")))
(def (site? s)                              ; an address a profile may link to
  (let (m (rx-find "^([A-Za-z][A-Za-z0-9+.-]*)://([^\\s/?#\"<>\\\\]+)([^\\s\"<>\\\\]*)$" s))
    (and m (member (string-downcase (cadr m)) (site-schemes)) (rx-find "^[^:]*(?::[0-9]*)?$|^\\[[0-9a-fA-F:.]+\\](?::[0-9]*)?$" (rx-replace "^.*@" (caddr m) "")) #t)))
(def (visibilities)                         ; those app.ini lets people choose: 0 public, 1 limited, 2 private
  (let* ((l (listed "service.ALLOWED_USER_VISIBILITY_MODES" "public,limited,private")) (found (filter (lambda (n) (member (list-ref '("public" "limited" "private") n) l)) '(0 1 2)))) (if (null? found) '(0 1 2) found)))

(def (put-user-setting! u key s)
  (if (value "SELECT id FROM user_setting WHERE user_id = ? AND setting_key = ?" (id-of u) key) (run! "UPDATE user_setting SET setting_value = ? WHERE user_id = ? AND setting_key = ?" s (id-of u) key)
    (insert! "user_setting" 'user_id (id-of u) 'setting_key key 'setting_value s)))
;; the kinds of remarks in an issue's history that somebody doesn't want to see, by the names of the form
(def remark-groups '(("reference" 3 4 5 6) ("label" 7) ("milestone" 8) ("assignee" 9) ("title" 10) ("branch" 11 25) ("time_tracking" 12 13 14 15 26) ("deadline" 16 17 18) ("dependency" 19 20) ("lock" 23 24) ("review_request" 27) ("pull_request_push" 29) ("project" 30 31) ("issue_ref" 33)))
(def (hidden-remarks u) (let (s (value "SELECT setting_value FROM user_setting WHERE user_id = ? AND setting_key = 'issue.hidden_comment_types'" (id-of u))) (or (and s (rx-find "^[0-9]{1,30}$" s) (string->number s)) 0)))

;;; A new account

;; not for anybody: addresses of this server begin with them (models/user/user.go)
(def reserved-names '("." ".." "-" ".well-known" "api" "metrics" "v2" "assets" "attachments" "avatar" "avatars" "repo-avatars" "captcha" "login" "org" "repo" "user" "admin" "explore" "issues" "pulls" "milestones" "notifications" "report_abuse"
                      "favicon.ico" "manifest.json" "robots.txt" "sitemap.xml" "ssh_info" "swagger.v1.json" "ghost" "gitea-actions" "forgejo-actions" "actor"))
(def (good-name? s) (and (rx-find (if (setting-on? "service.ALLOW_DOTS_IN_USERNAMES" #t) "^[0-9a-zA-Z][-._0-9a-zA-Z]*$" "^[0-9a-zA-Z][-_0-9a-zA-Z]*$") s) (not (rx-find "[-._][-._]|[-._]$" s))))
(def (whole-name name) (let (prefix (setting "service.USERNAME_PREFIX" "")) (if (string-prefix? prefix name) name (string-append prefix name))))
;; why somebody can't have this name and address, as [words mark-of-the-field], or #f
(def (sign-up-fault name email any-domain?: (any-domain? #f) prefix?: (prefix? #t)) ; any-domain?: an administrator makes it
  (let* ((name (if prefix? (whole-name name) name)) (lower (string-downcase name)) (domain (address? email)) (days (or (string->number (setting "service.USERNAME_COOLDOWN_PERIOD" "0")) 0)) (was (and (> days 0) (value "SELECT created_unix FROM user_redirect WHERE lower_name = ?" lower))) (until (and was (+ was (* 86400 days)))))
    (cond ((or (not (good-name? name)) (> (string-length name) 40)) [(words "user.form.name_chars_not_allowed" name) 'Err_UserName]) ((member lower reserved-names) [(words "user.form.name_reserved" lower) 'Err_UserName])
          ((ormap (lambda (end) (and (string-suffix? end lower) end)) '(".keys" ".gpg" ".rss" ".atom" ".png")) => (lambda (end) [(words "user.form.name_pattern_not_allowed" (string-append "*" end)) 'Err_UserName]))
          ((and until (> until (current-seconds))) [(words "form.username_claiming_cooldown" (mail-date until)) 'Err_UserName])
          ((not (and domain (or any-domain? (and (allowed-domain? domain) (not (somebody-elses? email name)))))) [(words "form.email_invalid") 'Err_Email])
          ((value "SELECT id FROM user WHERE lower_name = ?" lower) [(words "form.username_been_taken") 'Err_UserName])
          ((or (value "SELECT id FROM email_address WHERE lower_email = ?" (string-downcase email)) (value "SELECT id FROM user WHERE lower(email) = ? LIMIT 1" (string-downcase email))) [(words "form.email_been_used") 'Err_Email])
          (else #f))))
(def (manual-confirm?) (and (not (setting-on? "service.REGISTER_EMAIL_CONFIRM" #f)) (setting-on? "service.REGISTER_MANUAL_CONFIRM" #f)))
;; => its row. The very first account of a server is its administrator's
(def (new-user! name email password prefix?: (prefix? #t))
  (let* ((name (if prefix? (whole-name name) name)) (at (current-seconds)) (salt (hex-encode (random-bytes 16))) (algorithm (new-algorithm password)) (on (lambda (key default) (if (setting-on? key default) 1 0))) (first? (not (value "SELECT id FROM user WHERE type = 0 LIMIT 1"))) (active (if (or first? (not (or (mail-confirmed?) (manual-confirm?)))) 1 0)))
    (run! "DELETE FROM user_redirect WHERE lower_name = ?" (string-downcase name))
    (let (id (insert! "user" 'lower_name (string-downcase name) 'name name 'full_name "" 'email email 'keep_email_private (on "service.DEFAULT_KEEP_EMAIL_PRIVATE" #f) 'email_notifications_preference (setting "admin.DEFAULT_EMAIL_NOTIFICATIONS" "enabled") 'passwd (password-hash password algorithm salt) 'passwd_hash_algo algorithm 'must_change_password 0
                       'login_type 0 'login_source 0 'login_name "" 'type 0 'location "" 'website "" 'pronouns "" 'rands (hex-encode (random-bytes 16)) 'salt salt 'language "" 'description "" 'created_unix at 'updated_unix at 'last_login_unix (if first? at 0) 'last_repo_visibility 0 'max_repo_creation -1 'is_active active 'is_admin (if first? 1 0)
                       'is_restricted (on "service.DEFAULT_USER_IS_RESTRICTED" #f) 'allow_git_hook 0 'allow_import_local 0 'allow_create_organization (if (setting-on? "admin.DISABLE_REGULAR_ORG_CREATION" #f) 0 (on "service.DEFAULT_ALLOW_CREATE_ORGANIZATION" #t)) 'prohibit_login 0 'avatar (draw-picture! email) 'avatar_email email 'use_custom_avatar 0
                       'num_followers 0 'num_following 0 'num_stars 0 'num_repos 0 'num_teams 0 'num_members 0 'visibility (usual-visibility) 'repo_admin_change_team_access 0 'diff_view_style "" 'theme (setting "ui.DEFAULT_THEME" "forgejo-auto") 'keep_activity_private 0 'keep_pronouns_private 0 'enable_repo_unit_hints 1))
      (insert! "email_address" 'uid id 'email email 'lower_email (string-downcase email) 'is_activated active 'is_primary 1)
      (user-by-id id))))
(def (usual-visibility)
  (let* ((allowed (visibilities)) (asked (assoc (string-downcase (setting "service.DEFAULT_USER_VISIBILITY" "")) '(("public" . 0) ("limited" . 1) ("private" . 2))))) (if (and asked (memv (cdr asked) allowed)) (cdr asked) (car allowed))))

;;; What a mail's link is good for: "lookup:validator". The table keeps only the validator's hash; purpose: user_activation, password_reset, or email_activation:<address>

(def (code-minutes) (or (string->number (setting "service.ACTIVE_CODE_LIVE_MINUTES" "180")) 180))
(def (new-code! u purpose (seconds (* 60 (code-minutes))) source: (source #f)) ; source: #f is NULL
  (let ((lookup (hex-encode (random-bytes 32))) (validator (random-bytes 32)))
    (insert! "forgejo_auth_token" 'uid (id-of u) 'lookup_key lookup 'hashed_validator (hex-encode (sha256 validator)) 'purpose purpose 'login_source_id source 'expiry (+ (current-seconds) seconds))
    (string-append lookup ":" (hex-encode validator))))
(def (code-row code purpose)                ; => its row, or #f: unknown, too old, or for something else
  (let* ((m (rx-find "^([0-9a-f]{64}):([0-9a-f]{64})$" code)) (t (and m (row "SELECT * FROM forgejo_auth_token WHERE lookup_key = ? AND purpose = ?" (cadr m) purpose))))
    (cond ((not t) #f) ((<= (hash-ref t 'expiry) (current-seconds)) (run! "DELETE FROM forgejo_auth_token WHERE id = ?" (id-of t)) #f)
          ((same? (hash-ref t 'hashed_validator) (hex-encode (sha256 (hex-decode (caddr m))))) t) (else #f))))
(def (forget-code! t) (run! "DELETE FROM forgejo_auth_token WHERE id = ?" (id-of t)))
(def (activate-user! u)
  (run! "UPDATE user SET is_active = 1, rands = ?, updated_unix = ? WHERE id = ?" (hex-encode (random-bytes 16)) (current-seconds) (id-of u))
  (run! "UPDATE email_address SET is_activated = 1 WHERE uid = ? AND lower_email = ?" (id-of u) (string-downcase (hash-ref u 'email))))
;; the address of an account that waits for its mail was wrong: another in its place; links sent to the old one count no more
(def (replace-first-email! u s)
  (add-email! u s)
  (run! "UPDATE user SET email = ?, updated_unix = ? WHERE id = ?" s (current-seconds) (id-of u))
  (run! "UPDATE email_address SET is_primary = (lower_email = ?) WHERE uid = ?" (string-downcase s) (id-of u))
  (run! "DELETE FROM forgejo_auth_token WHERE uid = ?" (id-of u))
  (run! "DELETE FROM email_address WHERE uid = ? AND is_primary = 0 AND lower_email = ?" (id-of u) (string-downcase (hash-ref u 'email))))

;;; "Remember me": the same kind of code in a cookie of its own. It leads to a new session when there is none any more (one
;;; lasts a day); it ends with a new password, another main address, or signing out

(def (remember-cookie) (setting "security.COOKIE_REMEMBER_NAME" "persistent"))
(def long-term "long_term_authorization")
(def (remember! rq u)
  (remember-as! rq u long-term #f))
(def (remember-as! rq u purpose source)
  (let (seconds (* 86400 (max 1 (or (string->number (setting "security.LOGIN_REMEMBER_DAYS" "31")) 31))))
    (set-cookie! rq (remember-cookie) (uri-encode (in-transaction (lambda () (new-code! u purpose seconds source: source)))) seconds)))
(def (remembered-code rq (purpose long-term)) (let (c (cookie rq (remember-cookie))) (and c (< 0 (string-length c) 200) (let (s (with-catch false (lambda () (uri-decode c)))) (and s (code-row s purpose))))))
;; who came by another service: the code only says which one, and that is asked again, without a word if it still knows them
(def by-service "long_term_authorization_sso")
(def (remember-service! rq u source) (remember-as! rq u by-service source))
(def (service-remembered rq)                ; => the code's row and the service's, or #f
  (let* ((t (remembered-code rq by-service)) (s (and t (row "SELECT * FROM login_source WHERE id = ? AND type = 6 AND is_active = 1" (or (hash-ref t 'login_source_id) 0))))) (and s (cons t s))))
(def (forget-me! rq) (when (cookie rq (remember-cookie)) (let (t (or (remembered-code rq) (remembered-code rq by-service))) (when t (forget-code! t))) (set-cookie! rq (remember-cookie) "" 0)))
;; => a new session's name for who has such a cookie, or #f; a cookie that is no good goes. Who may not sign in is stopped after it, like with any session
(def (session-again! rq)
  (and (cookie rq (remember-cookie))
       (let* ((t (remembered-code rq)) (u (and t (let (u (user-by-id (hash-ref t 'uid))) (and u (not (on? (hash-ref u 'must_change_password))) u)))))
         (if (not u) (begin (unless (service-remembered rq) (set-cookie! rq (remember-cookie) "" 0)) #f)
           (let (token (new-session! (id-of u))) (set-cookie! rq (session-cookie) token #f) (own-language! rq u) token)))))
;; who signs in goes on in the language of their account; without one that becomes the one spoken now. Till the browser is closed, then the account says it again
(def (own-language! rq u)
  (let* ((name (text (hash-ref u 'language))) (name (if (string=? name "") (let (now (language)) (run! "UPDATE user SET language = ? WHERE id = ?" now (id-of u)) now) name)))
    (set-cookie! rq "lang" name #f)))

;; The mails about an account that need a code
(def (mail-code! u purpose template subject . more) (spoken-for u (lambda () (apply mail-user! u template (tr-text subject) 'Code (in-transaction (lambda () (new-code! u purpose))) more))))
(def (mail-activation! u) (mail-code! u "user_activation" "auth/activate" "mail.activate_account"))
(def (mail-reset! u) (mail-code! u "password_reset" "auth/reset_passwd" "mail.reset_password"))
(def (mail-confirmation! u email) (mail-code! u (string-append "email_activation:" email) "auth/activate_email" "mail.activate_email" 'Email email 'to email 'nameless #t))
