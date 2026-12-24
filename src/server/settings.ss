;;; settings.ss: Forgejo's app.ini, with Forgejo's defaults given where a setting is asked for.
(import :std/string/misc)
(export #t)

(def (read-text path) (call-with-input-file [path: path char-encoding: 'UTF-8] (lambda (p) (let (s (read-line p #f)) (if (eof-object? s) "" s)))))
(def (read-file-bytes path)
  (let* ((size (file-info-size (file-info path))) (bytes (make-u8vector size)))
    (call-with-input-file path (lambda (in) (read-subu8vector bytes 0 size in)))
    bytes))

;; "section.key" => text; the keys before any section, and [common]'s and [DEFAULT]'s, have no section
(def (parse-ini text)
  (let (table (make-hash-table-string))
    (let loop ((lines (string-split text #\newline)) (section ""))
      (if (null? lines) table
        (let (line (string-trim (car lines)))
          (cond
           ((or (string=? line "") (memv (string-ref line 0) '(#\; #\#))) (loop (cdr lines) section))
           ((and (char=? (string-ref line 0) #\[) (string-index line #\]))
            => (lambda (end) (loop (cdr lines) (let (s (substring line 1 end)) (if (member s '("common" "DEFAULT")) "" (string-append s "."))))))
           ((string-index line #\=)
            => (lambda (i)
                 (hash-put! table (string-append section (unquoted (string-trim (substring line 0 i)))) (unquoted (string-trim (substring line (+ i 1) (string-length line)))))
                 (loop (cdr lines) section)))
           (else (loop (cdr lines) section))))))))

(def (unquoted s)
  (let (n (string-length s))
    (if (and (>= n 2) (memv (string-ref s 0) '(#\" #\` #\')) (char=? (string-ref s 0) (string-ref s (- n 1)))) (substring s 1 (- n 1)) s)))

(def ini (make-hash-table-string))
(def (load-settings! path) (set! ini (parse-ini (read-text path))))
(def (setting name default) (let (v (hash-get ini name)) (if (and v (not (string=? v ""))) v default)))
(def (setting-on? name default)
  (let (v (hash-get ini name)) (if v (and (member (string-downcase v) '("true" "yes" "on" "1" "t" "y")) #t) default)))

(def (first-setting names default) (or (ormap (lambda (n) (setting n #f)) names) default)) ; the first of several names that is there: a new one, then those it had before
;; a password: in app.ini, or in a file that <name>_URI says ("file:/…"), as Forgejo's
(def (secret-setting . names)
  (let (uri (first-setting (map (cut string-append <> "_URI") names) ""))
    (cond ((string=? uri "") (first-setting names "")) ((not (string-prefix? "file:" uri)) (error "a password's _URI has to be a file" (car names)))
          (else (let (path (substring uri 5 (string-length uri))) (string-trim (call-with-input-file (if (string-prefix? "//" path) (substring path 2 (string-length path)) path) (lambda (in) (let (l (read-line in)) (if (string? l) l ""))))))))))

(def (settings-under prefix) (filter-map (lambda (p) (and (string-prefix? prefix (car p)) (cons (substring (car p) (string-length prefix) (string-length (car p))) (cdr p)))) (hash->list ini))) ; => ((name . text) …)

(def version "17.0.4+gitea-1.22.0")
(def asset-version "17.0.4~gitea-1.22.0")
(def (work-path) (setting "WORK_PATH" "/var/lib/gitea"))
(def (data-path) (setting "server.APP_DATA_PATH" (string-append (work-path) "/data")))
(def (repositories) (setting "repository.ROOT" (string-append (data-path) "/forgejo-repositories")))
(def (app-url) (setting "server.ROOT_URL" "http://localhost:3000/"))
(def (https?) (string-prefix? "https://" (app-url)))
(def (app-name) (setting "APP_NAME" "Forgejo: Beyond coding. We Forge."))
(def (app-display-name) (let (slogan (setting "APP_SLOGAN" "")) (if (string=? slogan "") (app-name) (string-append (app-name) ": " slogan))))
;; what Forgejo was unpacked into: templates, public, options
(def (assets) (getenv "FORGERBIL_ASSETS" "/usr/share/forgerbil"))

;; where part starts in s, or #f. (string-contains, whose type the compiler doesn't narrow to a number after a test)
(def (text-at s part) => :t (string-contains s part))
