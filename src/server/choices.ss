;;; choices.ss: settings that administrators change on a page: rows of `system_setting`, before what app.ini says (models/system/setting.go,
;;; modules/setting/config.go), and what follows from them: whose pictures come from Gravatar, and which editors are offered.
(import :std/string/misc (only-in :std/encoding/json string->json JSONReadOptions) :std/encoding/hex (only-in :std/crypto/digest md5) "../text/patterns" "settings" "helpers" "db")
(export choice choose! gravatar-off? federated-pictures? email-picture hash-picture default-picture outside-link usual-editors chosen-editors editors-text)

(def kept #f) (def turn 0)                  ; key => value, as last read; a change makes it be read again
(def (all)
  (or kept
      (let ((t (make-hash-table-string)) (mine turn))
        (for-each (lambda (r) (hash-put! t (hash-ref r 'setting_key) (or (hash-ref r 'setting_value) ""))) (rows "SELECT setting_key, setting_value FROM system_setting"))
        (when (= mine turn) (set! kept t))
        t)))
(def (choice key) (hash-get (all) key))     ; => its text, JSON, or #f
(def (choose! key text)
  (in-transaction
   (lambda ()
     (let (at (current-seconds))
       (unless (row "SELECT id FROM system_setting WHERE setting_key = 'revision'") (run! "INSERT INTO system_setting (setting_key, setting_value, version, created, updated) VALUES ('revision', '', 1, ?, ?)" at at))
       (run! "UPDATE system_setting SET version = version + 1 WHERE setting_key = 'revision'")
       (if (row "SELECT id FROM system_setting WHERE setting_key = ?" key) (run! "UPDATE system_setting SET version = version + 1, setting_value = ? WHERE setting_key = ?" text key)
         (run! "INSERT INTO system_setting (setting_key, setting_value, version, created, updated) VALUES (?, ?, 0, ?, ?)" key text at at)))))
  (set! turn (+ turn 1)) (set! kept #f))
(def (flag key name default) (let (v (choice key)) (if v (string=? (string-trim v) "true") (setting-on? name default))))

;;; Pictures

(def default-picture "/assets/img/avatar_default.png")
(def (offline?) (setting-on? "server.OFFLINE_MODE" #t))
(def (gravatar-off?) (flag "picture.disable_gravatar" "picture.DISABLE_GRAVATAR" (offline?)))
(def (federated-pictures?) (flag "picture.enable_federated_avatar" "picture.ENABLE_FEDERATED_AVATAR" #f))
(def (source) (let (s (setting "picture.GRAVATAR_SOURCE" "")) (cond ((member s '("" "gravatar")) "https://secure.gravatar.com/avatar/") ((string=? s "libravatar") "https://seccdn.libravatar.org/avatar/") (else s))))
(def (at-source hash size) (string-append (rx-replace "/*$" (source) "/") hash "?d=identicon" (if (> size 0) (string-append "&s=" (number->string size)) "")))
(def (hash-of email) (hex-encode (md5 (string->utf8 (string-downcase (string-trim email))))))
;; the picture that belongs to an address, wherever it is kept
(def (email-picture email size)
  (cond ((string=? (string-trim email) "") default-picture) ((federated-pictures?) (string-append "/avatar/" (hash-of email))) ((gravatar-off?) default-picture) (else (at-source (hash-of email) size))))
;; where /avatar/<hash> leads, or #f: nowhere outside. A domain's own server of pictures isn't looked for (DNS): all of them ask the same one
(def (hash-picture hash size) (and (rx-find "^[0-9a-f]{32}$" hash) (or (federated-pictures?) (not (gravatar-off?))) (at-source hash size)))
(def (outside-link path) (if (string-prefix? "/" path) (string-append (app-url) (substring path 1 (string-length path))) path))

;;; Editors a repository can be opened with: (name address) …

(def usual-editors '(("VS Code" "vscode://vscode.git/clone?url={url}") ("VSCodium" "vscodium://vscode.git/clone?url={url}") ("Intellij IDEA" "jetbrains://idea/checkout/git?idea.required.plugins.id=Git4Idea&checkout.repo={url}")))
(def (chosen-editors)                       ; [] when none were chosen
  (let* ((v (choice "repository.open-with.editor-apps")) (l (and v (not (string=? v "")) (with-catch false (lambda () (string->json v (JSONReadOptions object-as-hash: #t))))))
         (l (cond ((vector? l) (vector->list l)) ((list? l) l) (else []))))
    (filter-map (lambda (a) (and (hash-table? a) (let ((name (of a "DisplayName")) (link (of a "OpenURL"))) (and (string? name) (string? link) [name link])))) l)))
(def of hash-get)
(def (editors-text l) (string-concatenate (map (lambda (a) (string-append (car a) " = " (cadr a) "\n")) l)))
