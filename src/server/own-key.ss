;;; own-key.ss: the key this server itself signs commits with, as [repository.signing] in app.ini has it: one of gpg's, in Forgejo's own folder
;;; for it, or an SSH key's file. A SECURITY BOUNDARY: the private part is only ever touched by gpg and ssh-keygen, which git starts.
(import (only-in "places" program-at path-line) :std/error :std/io :std/os/process :std/string/misc :std/encoding/base64 (only-in :std/crypto/digest sha256) "../text/patterns" "settings" "git" "openpgp")
(export own-key (struct-out own) signing-with sign-arguments sign-environment own-key-right?)

;; id: as gpg or git's -S takes it; format: openpgp or ssh; public: the text others may have; keys: pgp-keys, or the line of the SSH key; mark: its fingerprint, for SSH
(defstruct own (id format name email public keys mark) final: #t)
(def (git-home) (let (p (setting "git.HOME_PATH" "home")) (if (string-prefix? "/" p) p (string-append (data-path) "/" p))))
(def sign-environment (delay [(string-append "GNUPGHOME=" (getenv "GNUPGHOME" (string-append (git-home) "/.gnupg")))]))
(def (said-by program args env)             ; => what it writes, or #f when it fails or isn't there
  (with-catch (lambda (_) #f)
    (lambda ()
      (using (p (start-process! program (cons program args) directory: "/" environment: (append env [path-line "LANG=C.UTF-8"]) gxexec: starter? helper: starter) : Process)
        (unwind-protect
         (let (errors (spawn (lambda () (with-catch void (lambda () (all-of (p.stderr)))))))
           (with-catch void (lambda () (Closer-close (p.stdin))))
           (let (b (all-of (p.stdout))) (thread-join! errors) (using (end (p.wait) : ProcessExit) (and (eqv? 0 end.code) (utf8->string b)))))
         (p.close))))))
(def (kept-by-git key) (string-trim (or (said-by git-program ["config" "--global" "--get" key] [(string-append "HOME=" (git-home)) "GIT_CONFIG_NOSYSTEM=1"]) "")))
(def (gpg-key id name email)
  (let* ((public (and (rx-find "^[0-9A-Za-z][^\\x00-\\x1f]*$" id) (said-by (program-at "/usr/bin/gpg") ["--batch" "--export" "-a" id] (force sign-environment)))) (rings (and public (read-keys public))))
    (if (and rings (pair? rings)) (make-own id 'openpgp name email public (apply append (map (lambda (r) (cons (key-ring-key r) (map car (key-ring-subkeys r)))) rings)) "")
      (begin (displayln "forgerbil: gpg has no key " id " to sign with, so nothing is signed") #f))))
(def (ssh-key file name email)
  (let* ((line (with-catch (lambda (_) "") (lambda () (string-trim (call-with-input-file file (lambda (in) (let (l (read-line in)) (if (string? l) l ""))))))))
         (m (rx-find "^([a-z0-9@.-]+) ([A-Za-z0-9+/=]+)" line)))
    (if m (make-own file 'ssh name email (string-append (cadr m) " " (caddr m) "\n") (string-append (cadr m) " " (caddr m)) (string-append "SHA256:" (rx-replace "=+$" (base64-encode (sha256 (base64-decode (caddr m)))) "")))
      (begin (displayln "forgerbil: " file " isn't a public SSH key to sign with, so nothing is signed") #f))))
(def (find-key)
  (let ((id (string-trim (setting "repository.signing.SIGNING_KEY" "default"))) (name (setting "repository.signing.SIGNING_NAME" "")) (email (setting "repository.signing.SIGNING_EMAIL" "")))
    (cond ((string=? id "none") #f)
          ((string=? (string-downcase (setting "repository.signing.FORMAT" "openpgp")) "ssh") (and (not (member id '("" "default"))) (ssh-key id name email)))
          ((not (member id '("" "default"))) (gpg-key id name email))
          ((member (string-downcase (kept-by-git "commit.gpgsign")) '("true" "yes" "on" "1"))
           (let (id (kept-by-git "user.signingkey")) (and (not (string=? id "")) (gpg-key id (kept-by-git "user.name") (kept-by-git "user.email")))))
          (else #f))))
(def known (delay (find-key)))              ; what app.ini says holds until the next start
(def (own-key) (force known))

;; the key a commit is signed with that is made meanwhile, or #f
(def signing-with (make-parameter #f))
(def (sign-arguments k) (if (eq? (own-format k) 'ssh) (values ["-c" "gpg.format=ssh"] [(string-append "-S" (own-id k))]) (values ["-c" "gpg.format=openpgp"] [(string-append "-S" (own-id k))])))
;; was it this server that signed: text is the signature, b the bytes it is about. => the id of the key (SSH: its fingerprint), or #f
(def (own-key-right? text b)
  (let (k (own-key))
    (and k
         (if (string-prefix? "-----BEGIN SSH SIGNATURE-----" text) (and (eq? (own-format k) 'ssh) (ssh-signature-right? (own-keys k) text "git" b) (own-mark k))
           (and (eq? (own-format k) 'openpgp)
                (let* ((s (read-signature text)) (used (and s (eqv? 0 (signature-kind s)) (find (cut signed-by-key? s <> b) (own-keys k))))) (and used (pgp-key-id used))))))))
