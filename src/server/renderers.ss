;;; renderers.ss: files that are shown as more than their text: Markdown, Org, tables, recorded terminals and what one showed (modules/markup).
(import (only-in "places" scratch in-scratch) :std/string/misc :std/io :std/os/process :std/crypto/random :std/encoding/hex "../text/patterns" "settings" (only-in "web" log-line) (only-in "sanitize" set-more-rules! set-schemes! rules-besides) "../template/value" "helpers" "git" "markup" "csv" "terminal")
(export file->html shown-as previewable read-programs!)

(def endings (map (cut cons <> "markdown") '(".md" ".markdown" ".mdown" ".mkd" ".livemd"))) ; [markdown] FILE_EXTENSIONS puts others in their place
(def others-of-ours '((".org" . "orgmode") (".csv" . "csv") (".tsv" . "csv") (".cast" . "asciicast") (".sh-session" . "console")))
(def (all-endings) (append endings others-of-ours))
(def (shown-as name) (let (name (string-downcase name)) (cond ((find (lambda (p) (string-suffix? (car p) name)) others) => (lambda (p) (program-name (cdr p)))) ((find (lambda (p) (string-suffix? (car p) name)) (all-endings)) => cdr) (else ""))))
(def (previewable) (string-join (append (map car others) (map car (all-endings))) ","))

;;; Programs that make HTML of a file ([markup.…] RENDER_COMMAND, modules/markup/external). They get a stranger's file, so they are started
;;; without a shell, with an environment of their own, and ended after half a minute; what they say is sanitized, unless app.ini wants it
;;; as it is (no-sanitizer: then who can write a file can act for whoever looks at it) or in a frame, where it can't reach the page.
(defstruct program (name command file? dress? mode rules) final: #t)
(def others [])                             ; (ending . program): these count before our own
(def (read-programs! say)                   ; once, at the start. say: is told what is wrong
  (set-schemes! (words-setting "markdown.CUSTOM_URL_SCHEMES" ""))
  (let (l (words-setting "markdown.FILE_EXTENSIONS" "")) (unless (null? l) (set! endings (map (lambda (e) (cons (string-downcase e) "markdown")) l))))
  (let* ((of (lambda (name key default) (setting (string-append "markup." name "." key) default)))
         (names (filter-map (lambda (p) (let (m (rx-find "^([^.]+)\\.RENDER_COMMAND$" (car p))) (and m (cadr m)))) (settings-under "markup."))) (rules (read-rules say)))
    (set! others
      (append-all*
       (map (lambda (name)
              (let ((command (filter (lambda (s) (not (string=? s ""))) (string-split (of name "RENDER_COMMAND" "") #\space))) (endings (filter (lambda (s) (and (rx-find "\\.\\w" s) #t)) (map (lambda (s) (string-downcase (string-trim s))) (string-split (of name "FILE_EXTENSIONS" "") #\,))))
                    (mode (of name "RENDER_CONTENT_MODE" (if (setting-on? (string-append "markup." name ".DISABLE_SANITIZER") #f) "no-sanitizer" "sanitized"))) (key (string-append "markup." name)))
                (cond ((not (setting-on? (string-append key ".ENABLED") #f)) [])
                      ((or (null? command) (null? endings)) (say (string-append key ": without RENDER_COMMAND and FILE_EXTENSIONS it does nothing")) [])
                      (else
                       (unless (member mode '("sanitized" "no-sanitizer" "iframe")) (say (string-append key ".RENDER_CONTENT_MODE = " mode ": taken as sanitized")))
                       (let (p (make-program name command (setting-on? (string-append key ".IS_INPUT_FILE") #f) (setting-on? (string-append key ".NEED_POSTPROCESS") #t) mode (filter-map (lambda (r) (and (equal? (car r) name) (cdr r))) rules))) (map (lambda (e) (cons e p)) endings))))))
            names)))
    (set-more-rules! (filter-map (lambda (r) (and (not (find (lambda (o) (equal? (program-name (cdr o)) (car r))) others)) (cdr r))) rules))))
;; what the sanitizer lets through besides: [markup.sanitizer.<any>] for all, [markup.sanitizer.<program>.<any>] for one => ((program or #f . rule) …)
(def (read-rules say)
  (let* ((of (lambda (key) (setting (string-append "markup." key) ""))) (sections (let loop ((l (filter-map (lambda (p) (let (m (rx-find "^(sanitizer(?:\\.[^.]+)*)\\.(?:ELEMENT|ALLOW_ATTR|ALLOW_DATA_URI_IMAGES)$" (car p))) (and m (cadr m)))) (settings-under "markup."))) (out [])) (cond ((null? l) (reverse out)) ((member (car l) out) (loop (cdr l) out)) (else (loop (cdr l) (cons (car l) out)))))))
    (append-all*
     (map (lambda (key)
            (let* ((whose (let (m (rx-find "^sanitizer\\.([^.]+)" key)) (and m (cadr m)))) (element (string-downcase (of (string-append key ".ELEMENT")))) (attribute (string-downcase (of (string-append key ".ALLOW_ATTR")))) (pattern (of (string-append key ".REGEXP"))) (pictures (if (setting-on? (string-append "markup." key ".ALLOW_DATA_URI_IMAGES") #f) [(cons whose 'pictures)] [])))
              (cond ((and (string=? element "") (string=? attribute "")) pictures)
                    ((or (string=? element "") (string=? attribute "")) (say (string-append "markup." key ": it needs ELEMENT and ALLOW_ATTR")) pictures)
                    (else (let (p (and (not (string=? pattern "")) (with-catch (lambda (_) 'bad) (lambda () (rx-compile pattern)))))
                            (if (eq? p 'bad) (begin (say (string-append "markup." key ".REGEXP can't be read")) pictures) (cons (cons whose (cons element (cons attribute p))) pictures)))))))
          sections))))
(def (append-all* l) (if (null? l) [] (append (car l) (append-all* (cdr l)))))
(def most-said 16777216)
;; a program named without its folder: where PATH has it (with an environment of its own nobody looks for it)
(def (in-path name)
  (or (and (not (string-index name #\/)) (ormap (lambda (d) (let (p (string-append d "/" name)) (and (not (string=? d "")) (file-exists? p) p))) (string-split (getenv "PATH" "/usr/local/bin:/usr/bin:/bin") #\:))) name))
(def (made-by p bytes l raw)                ; => what the program says, or #f
  (let* ((src (string-append (links-base l) "/src/" (links-branch l))) (raw-link (string-append (links-base l) "/raw/" (links-branch l))) (fill (lambda (s) (text-subst (text-subst s "$GITEA_PREFIX_SRC" src) "$GITEA_PREFIX_RAW" raw-link)))
         (at (and (program-file? p) (in-scratch "forgerbil-shown-"))) (command (append (map fill (program-command p)) (if at [at] []))) (over? #f) (out #f))
    (unwind-protect
     (with-catch
      (lambda (e) (log-line "warning: markup." (program-name p) ": " (call-with-output-string (cut display-exception e <>))) #f)
      (lambda ()
        (when at (call-with-output-file [path: at permissions: #o600 create: #t] (lambda (o) (write-subu8vector bytes 0 (u8vector-length bytes) o))))
        (using (q (start-process! (in-path (car command)) command directory: (scratch) environment: [(string-append "PATH=" (getenv "PATH" "/usr/local/bin:/usr/bin:/bin")) "LANG=C.UTF-8" "HOME=/tmp" (string-append "GITEA_PREFIX_SRC=" src) (string-append "GITEA_PREFIX_RAW=" raw-link)] gxexec: starter? helper: starter) : Process)
          (spawn (lambda () (thread-sleep! 30) (unless over? (with-catch void (lambda () (q.signal 9))))))
          (unwind-protect
           (let ((errors (spawn (lambda () (with-catch (lambda (_) (u8vector)) (lambda () (some-of (q.stderr) 65536)))))))
             (spawn (lambda () (unless at (with-catch void (lambda () (using (w (q.stdin) : Writer) (w.write bytes 0 (u8vector-length bytes)))))) (with-catch void (lambda () (Closer-close (q.stdin))))))
             (set! out (some-of (q.stdout) most-said))
             (when (> (u8vector-length out) most-said) (q.signal 9))
             (using (end (q.wait) : ProcessExit)
               (set! over? #t)
               (if (and (eqv? end.code 0) (<= (u8vector-length out) most-said)) (text-of out)
                 (begin (log-line "warning: markup." (program-name p) " failed (" (or end.code "ended") "): " (let (s (text-of (thread-join! errors))) (if (> (string-length s) 500) (substring s 0 500) s))) #f))))
           (set! over? #t) (q.close)))))
     (when (and at (file-exists? at)) (delete-file at)))))
(def (some-of (r : Reader) most)            ; what there is, and a little more than most when there is more
  (let (b (make-u8vector 65536)) (let loop ((l []) (n 0)) (let (k (if (> n most) 0 (r.read b 0 65536 0))) (if (= k 0) (u8vector-concatenate (reverse l)) (loop (cons (subu8vector b 0 k) l) (+ n k)))))))
;; the frame tells the page how high it is
(def height-script "<script>{let postHeight = () => {window.parent.postMessage({frameHeight: document.documentElement.offsetHeight || document.documentElement.scrollHeight}, '*')}; window.addEventListener('load', postHeight); window.addEventListener('message', (event) => {if (event.source === window.parent && event.data.requestOffsetHeight) postHeight()});}</script>")
(def (by-program p bytes l raw cast names alone?)
  (let (mode (program-mode p))
    (cond ((and (string=? mode "iframe") (not alone?))
           (let (m (rx-find "^((?:/[^/]+)+?)/raw/((?:branch|tag|commit)/.*)$" cast))
             (and m (html (string-append "\n<iframe src=\"" (html-text (string-append (cadr m) "/render/" (caddr m))) "\"\nclass=\"external-render\"\nwidth=\"100%\" height=\"300\" frameborder=\"0\"\nsandbox=\"allow-scripts\"\n></iframe>")))))
          ((made-by p bytes l raw) => (lambda (s) (cond ((string=? mode "iframe") (html (string-append s height-script))) ((string=? mode "no-sanitizer") (html s)) (else (parameterize ((rules-besides (program-rules p))) (html-text->html s l names (program-dress? p)))))))
          (else #f))))
(def largest 1048576)
;; safe HTML, or #f when there is no such page of it. l: links; raw: the file's own address; cast: the same with every / of its path escaped
(def (file->html name bytes l raw cast (names #f) type: (type (shown-as name)) alone?: (alone? #f))
  (let ( (small? (< (u8vector-length bytes) largest)))
    (cond
     ((find (lambda (o) (string=? (program-name (cdr o)) type)) others) => (lambda (o) (by-program (cdr o) bytes l raw cast names alone?)))
     ((string=? type "markdown") (and small? (markdown->html (text-of bytes) l names)))
     ((string=? type "orgmode") (and small? (org-text->html (text-of bytes) l names)))
     ((string=? type "csv") (html (csv-table name bytes raw)))
     ((string=? type "asciicast") (html (string-append "<div class=\"asciinema-player-container\" data-asciinema-player-src=\"" (html-text cast) "\"></div>")))
     ((string=? type "console") (let (s (terminal->html (text-of bytes))) (and s (html s))))
     (else #f))))
