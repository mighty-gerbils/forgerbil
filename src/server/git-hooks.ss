;;; git-hooks.ss: programs git runs at a push, written by an administrator or somebody they trust with it (modules/git/hook.go). A SECURITY
;;; BOUNDARY: who may write one may do on this machine whatever the server may. Who may is may-edit-hooks? in model.ss: nobody unless app.ini has [security] DISABLE_GIT_HOOKS = false;
;;; those that lie in a repository run either way, as in Forgejo. tools/hooks/own runs them, after this server's own check of the push.
(import (only-in "../text/patterns" text-subst) :std/string/misc "../template/value" "settings" "helpers")
(export #t)

(def hook-names '("pre-receive" "update" "post-receive"))
(defstruct git-hook (name active? content sample) final: #t)
(def (hook-folder directory name) (string-append directory "/hooks/" name ".d"))
(def (text-in path) (and (file-exists? path) (call-with-input-file [path: path char-encoding: 'UTF-8] (lambda (p) (let (s (read-line p #f)) (if (string? s) s ""))))))
(def (hook-of directory name)               ; => a git-hook, or #f for a name that isn't one
  (and (member name hook-names)
       (let (content (text-in (string-append (hook-folder directory name) "/" name)))
         (make-git-hook name (and content #t) (or content "") (or (and (not content) (text-in (string-append directory "/hooks/" name ".sample"))) "")))))
(def (git-hooks-of directory) (map (cut hook-of directory <>) hook-names))
(def (set-hook! directory name content)     ; nothing but spaces: the hook goes
  (let* ((folder (hook-folder directory name)) (path (string-append folder "/" name)))
    (if (string=? (string-trim content) "")
      (when (file-exists? path) (delete-file path))
      (let (aside (string-append directory "/hooks/.new-" name))
        (create-directory* folder)
        (when (file-exists? aside) (delete-file aside))
        (call-with-output-file [path: aside char-encoding: 'UTF-8 create: #t permissions: #o755] (cut display (text-subst content "\r" "") <>))
        (rename-file aside path)))))
(def (copy-git-hooks! from to) (for-each (lambda (h) (when (git-hook-active? h) (set-hook! to (git-hook-name h) (git-hook-content h)))) (git-hooks-of from)))
;; is there one, whoever put it there? Forgejo's own scripts lie beside them and don't count
(def (own-hooks? directory)
  (ormap (lambda (name)
           (let (folder (hook-folder directory name))
             (and (file-exists? folder) (ormap (lambda (f) (not (string=? f "gitea"))) (with-catch (lambda (_) []) (lambda () (directory-files folder)))))))
         hook-names))
