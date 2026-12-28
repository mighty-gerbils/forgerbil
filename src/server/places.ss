;;; places.ss: where this program's own files and the programs it starts are. In the image the environment says so (FORGERBIL_…); unpacked
;;; from an archive they are beside the program: bin/forgerbil, libexec/forgerbil/…, share/forgerbil/…; else where a package puts them.
(import (only-in :std/encoding/hex hex-encode) (only-in :std/crypto/random random-bytes) (only-in :std/string/misc string-split string-join))
(export beside program-at path-line scratch in-scratch own-uid own-name own-program)

(def (own-program) (path-normalize (##os-executable-path)))
;; beside: a name below the folder that has bin/, such as "share/forgerbil"
(def (beside variable name usual)
  (or (getenv variable #f)
      (let (path (string-append (path-directory (string-append (path-strip-trailing-directory-separator (path-directory (own-program))))) name)) (and (file-exists? path) path))
      usual))

;; where programs are looked for: the usual folders, then those of our own PATH (whoever started this server said them)
(def folders
  (let loop ((l (append '("/usr/local/bin" "/usr/bin" "/bin") (filter (cut string-prefix? "/" <>) (string-split (getenv "PATH" "") #\:)) '("/opt/homebrew/bin"))) (out []))
    (cond ((null? l) (reverse out)) ((member (car l) out) (loop (cdr l) out)) (else (loop (cdr l) (cons (car l) out))))))
(def path-line (string-append "PATH=" (string-join folders ":")))
;; name: "git", or "/usr/bin/git", which goes first when it is there. The latter comes back when there is none, for the message
(def (program-at name)
  (let (short (path-strip-directory name))
    (or (and (not (string=? short name)) (file-exists? name) name)
        (find file-exists? (map (cut string-append <> "/" short) (append folders '("/usr/sbin" "/usr/local/sbin" "/sbin" "/opt/homebrew/sbin"))))
        name)))

;; a folder for what is needed for a moment, which nobody else on this machine can look into: made when it is first asked for, and gone when this program ends
(def made #f)
(def lock (make-mutex 'scratch))
(def (scratch)
  (or made (getenv "FORGERBIL_TMP" #f)
      (dynamic-wind
          (lambda () (mutex-lock! lock))
          (lambda ()
            (or made
                (let (path (string-append (path-strip-trailing-directory-separator (getenv "TMPDIR" "/tmp")) "/forgerbil-" (hex-encode (random-bytes 12))))
                  (create-directory [path: path permissions: #o700]) ; an error when there is anything of that name
                  (##add-exit-job! (lambda () (with-catch void (lambda () (delete-file-or-directory path #t)))))
                  (set! made path) path)))
          (lambda () (mutex-unlock! lock)))))
(def (in-scratch name) (string-append (scratch) "/" name (hex-encode (random-bytes 12))))

;; whom this program runs as: the owner of what it makes
(def (own-uid)
  (with-catch (lambda (_) (let (path (in-scratch "owner-")) (create-directory path) (let (n (file-info-owner (file-info path))) (delete-directory path) n)))
    (lambda () (file-info-owner (file-info "/proc/self")))))
(def own-name                               ; what app.ini's RUN_USER is when nobody says so
  (let (known #f) (lambda () (or known (let (name (with-catch (lambda (_) (getenv "USER" "git")) (lambda () (user-info-name (user-info (own-uid)))))) (set! known name) name)))))
