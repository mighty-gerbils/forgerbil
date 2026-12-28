;;; settings.ss: Forgejo's app.ini, with Forgejo's defaults given where a setting is asked for.
(import (only-in "places" beside) :std/string/misc "../text/patterns")
(extern namespace: #f ##os-environ)
(export #t)

(def (read-text path) (call-with-input-file [path: path char-encoding: 'UTF-8] (lambda (p) (let (s (read-line p #f)) (if (eof-object? s) "" s)))))
(def (read-file-bytes path)
  (let* ((size (file-info-size (file-info path))) (bytes (make-u8vector size)))
    (call-with-input-file path (lambda (in) (read-subu8vector bytes 0 size in)))
    bytes))

;; Read as Forgejo's library does (gopkg.in/ini.v1): "section.key" => text; the keys before any section, and [common]'s and [DEFAULT]'s, have no
;; section. comments?: a # or ; outside of quotes ends a value, as in app.ini (not in the files of languages)
(def (parse-ini text comments?: (comments? #f))
  (let (table (make-hash-table-string))
    (let loop ((lines (string-split text #\newline)) (section ""))
      (if (null? lines) table
        (let (line (string-trim (car lines)))
          (cond
           ((or (string=? line "") (memv (string-ref line 0) '(#\; #\#))) (loop (cdr lines) section))
           ((and (char=? (string-ref line 0) #\[) (last-place line #\]))
            => (lambda (end) (loop (cdr lines) (let (s (substring line 1 end)) (if (member s '("common" "DEFAULT")) "" (string-append s "."))))))
           ((string-index line (lambda (c) (memv c '(#\= #\:))))
            => (lambda (i)
                 (let-values (((v rest) (ini-value (string-trim (substring line (+ i 1) (string-length line))) (cdr lines) comments?)))
                   (hash-put! table (string-append section (unquoted (string-trim (substring line 0 i)))) v)
                   (loop rest section))))
           (else (loop (cdr lines) section))))))))
(def (last-place s c) (let loop ((i (- (string-length s) 1))) (cond ((< i 0) #f) ((char=? (string-ref s i) c) i) (else (loop (- i 1))))))
;; => the value, and the lines after it: between ` or """ it may take several
(def (ini-value s rest comments?)
  (let (mark (cond ((and (> (string-length s) 3) (string-prefix? "\"\"\"" s)) "\"\"\"") ((string-prefix? "`" s) "`") (else #f)))
    (if (not mark) (values (unquoted (if comments? (without-remark s) s)) rest)
      (let* ((n (string-length mark)) (start (substring s n (string-length s))))
        (let loop ((line start) (l rest) (out []))
          (let (end (last-mark line mark))
            (cond (end (values (string-join (reverse (cons (substring line 0 end) out)) "\n") l))
                  ((null? l) (values s rest)) ; never closed: as it is written
                  (else (loop (car l) (cdr l) (cons line out))))))))))
(def (last-mark s mark) (let (n (string-length mark)) (let loop ((i (- (string-length s) n))) (cond ((< i 0) #f) ((string=? (substring s i (+ i n)) mark) i) (else (loop (- i 1)))))))
(def (without-remark s)
  (let (n (string-length s))
    (let loop ((i 0) (inside #f) (escaped? #f))
      (if (= i n) s
        (let (c (string-ref s i))
          (cond (inside (cond (escaped? (loop (+ i 1) inside #f)) ((and (char=? inside #\") (char=? c #\\)) (loop (+ i 1) inside #t)) (else (loop (+ i 1) (if (char=? c inside) #f inside) #f))))
                ((and (= i 0) (memv c '(#\' #\"))) (loop 1 c #f))
                ((memv c '(#\# #\;)) (string-trim (substring s 0 i)))
                (else (loop (+ i 1) #f #f))))))))

(def (unquoted s)
  (let (n (string-length s))
    (if (and (>= n 2) (memv (string-ref s 0) '(#\" #\` #\')) (char=? (string-ref s 0) (string-ref s (- n 1))) (not (string-index (substring s 1 (- n 1)) (string-ref s 0)))) (substring s 1 (- n 1)) s))) ; not when there are more of them inside, like go-ini

(def ini (make-hash-table-string))
(def (load-settings! path) (use-settings! (read-text path)))
(def (use-settings! text) (let (t (parse-ini text comments?: #t)) (put-environment! t) (fill-in! t) (set! ini t)))
;; a key that a section lacks is looked for in the one above: [service.explore] in [service]
(def (ini-get table name)
  (or (hash-get table name)
      (let* ((end (last-place name #\.)) (above (and end (last-place (substring name 0 end) #\.)))) (and above (ini-get table (string-append (substring name 0 above) (substring name end (string-length name))))))))
;; %(NAME)s in a value: that of the same section, or of those before any; what isn't there stays as it is written
(def (fill-in! table)
  (def (filled name v seen)
    (let loop ((v v) (from 0) (times 0))
      (let* ((a (and (< times 99) (text-from v "%(" from))) (b (and a (text-from v ")s" (+ a 2)))))
        (if (not (and a b (> b (+ a 2)))) v
          (let* ((word (substring v (+ a 2) b)) (dot (last-place name #\.)) (near (if dot (string-append (substring name 0 (+ dot 1)) word) word))
                 (key (cond ((and (not (string=? near name)) (ini-get table near)) near) ((and (not (string=? word name)) (hash-key? table word)) word) (else #f))))
            (if (or (not key) (member key seen)) (loop v (+ b 2) (+ times 1))
              (loop (string-append (substring v 0 a) (filled key (ini-get table key) (cons key seen)) (substring v (+ b 2) (string-length v))) a (+ times 1))))))))
  (for-each (lambda (p) (when (text-from (cdr p) "%(" 0) (hash-put! table (car p) (filled (car p) (cdr p) [(car p)])))) (hash->list table)))
(def (text-from s part from) (let ((n (string-length part)) (end (string-length s))) (let loop ((i from)) (cond ((> (+ i n) end) #f) ((string=? (substring s i (+ i n)) part) i) (else (loop (+ i 1)))))))
;; FORGEJO__section__KEY (or GITEA__…) in the environment counts before the file, as in Forgejo's container; _0x2E_ is a ".", and with __FILE
;; at its end the value is what is in that file
(def (put-environment! table)
  (for-each
   (lambda (p)
     (let* ((name (car p)) (rest (ormap (lambda (start) (and (string-prefix? start name) (substring name (string-length start) (string-length name)))) '("FORGEJO__" "GITEA__")))
            (file? (and rest (string-suffix? "__FILE" rest))) (rest (if file? (substring rest 0 (- (string-length rest) 6)) rest)) (at (and rest (text-from rest "__" 0))))
       (when (and at (< (+ at 2) (string-length rest)))
         (let ((section (string-downcase (from-portable (substring rest 0 at)))) (key (from-portable (substring rest (+ at 2) (string-length rest)))))
           (hash-put! table (if (member section '("" "default")) key (string-append section "." key))
             (if file? (let (s (read-text (cdr p))) (cond ((string-suffix? "\r\n" s) (substring s 0 (- (string-length s) 2))) ((string-suffix? "\n" s) (substring s 0 (- (string-length s) 1))) (else s))) (cdr p)))))))
   (get-environment-variables)))
(def (get-environment-variables) (let (l (##os-environ)) (if (list? l) (filter-map (lambda (s) (let (i (string-index s #\=)) (and i (cons (substring s 0 i) (substring s (+ i 1) (string-length s)))))) l) [])))
(def (from-portable s)                      ; _0x2E_ => .
  (let loop ((s s) (from 0))
    (let* ((a (or (text-from s "_0x" from) (text-from s "_0X" from))) (b (and a (text-from s "_" (+ a 3)))) (hex (and b (substring s (+ a 3) b))))
      (cond ((not b) s)
            ((and (even? (string-length hex)) (> (string-length hex) 0) (andmap (lambda (c) (string->number (string c) 16)) (string->list hex)))
             (let (l (let bytes ((i 0)) (if (= i (string-length hex)) [] (cons (string->number (substring hex i (+ i 2)) 16) (bytes (+ i 2))))))
               (let (word (with-catch (lambda (_) "") (lambda () (utf8->string (apply u8vector l))))) (loop (string-append (substring s 0 a) word (substring s (+ b 1) (string-length s))) (+ a (string-length word))))))
            (else (loop s (+ a 3)))))))
(def (setting name default) (let (v (ini-get ini name)) (if (and v (not (string=? v ""))) v default)))
(def (setting-on? name default)
  (let (v (ini-get ini name)) (cond ((not v) default) ((member (string-downcase v) '("true" "yes" "on" "1" "t" "y")) #t) ((member (string-downcase v) '("false" "no" "off" "0" "f" "n")) #f) (else default))))
;; times as Go reads them, in nanoseconds: 1h30m
(def units '(("ns" . 1) ("us" . 1000) ("µs" . 1000) ("ms" . 1000000) ("s" . 1000000000) ("m" . 60000000000) ("h" . 3600000000000)))
(def (parse-duration s)                     ; => nanoseconds, or #f
  (let* ((minus? (string-prefix? "-" s)) (s (if (or minus? (string-prefix? "+" s)) (substring s 1 (string-length s)) s)))
    (cond
     ((string=? s "0") 0) ((or (string=? s "") (> (string-length s) 60)) #f)
     (else
      (let loop ((s s) (sum 0))
        (if (string=? s "") (and (< sum 9223372036854775808) (if minus? (- sum) sum))
          (let (m (rx-find "^([0-9]*)(?:\\.([0-9]*))?(ns|us|µs|ms|s|m|h)(.*)$" s))
            (and m (let* ((whole (cadr m)) (after (or (caddr m) "")) (digits (string-append whole after)))
                     (and (not (string=? digits "")) (loop (list-ref m 4) (+ sum (floor (/ (* (string->number digits) (cdr (assoc (cadddr m) units))) (expt 10 (string-length after))))))))))))))))
;; a time in thousandths of a second; default: Go's text
(def (milliseconds-setting name default) (quotient (or (parse-duration (setting name default)) (parse-duration default)) 1000000))
(def (words-setting name default) (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split (setting name default) #\,))))

(def (first-setting names default) (or (ormap (lambda (n) (setting n #f)) names) default)) ; the first of several names that is there: a new one, then those it had before
;; a password: in app.ini, or in a file that <name>_URI says ("file:/…"), as Forgejo's
(def (secret-setting . names)
  (let (uri (first-setting (map (cut string-append <> "_URI") names) ""))
    (cond ((string=? uri "") (first-setting names "")) ((not (string-prefix? "file:" uri)) (error "a password's _URI has to be a file" (car names)))
          (else (let (path (substring uri 5 (string-length uri))) (string-trim (call-with-input-file (if (string-prefix? "//" path) (substring path 2 (string-length path)) path) (lambda (in) (let (l (read-line in)) (if (string? l) l ""))))))))))

(def (settings-under prefix) (filter-map (lambda (p) (and (string-prefix? prefix (car p)) (cons (substring (car p) (string-length prefix) (string-length (car p))) (cdr p)))) (hash->list ini))) ; => ((name . text) …)

;; where this server listens, FORGERBIL_LISTEN: "inet4:0.0.0.0:3000", also without its kind ("0.0.0.0:3000", ":3000", "[::1]:3000")
(def (listening-at)                         ; as Gerbil wants it, without brackets
  (let (s (getenv "FORGERBIL_LISTEN" "inet4:127.0.0.1:3000"))
    (cond ((rx-find "^(?:inet6:)?\\[([^\\]]*)\\]:([0-9]+)$" s) => (lambda (m) (string-append "inet6:" (cadr m) ":" (caddr m)))) ((rx-find "^[a-z][a-z0-9]*:.*:" s) s)
          ((rx-find "^\\*?:?([0-9]+)$" s) => (lambda (m) (string-append "inet4:0.0.0.0:" (cadr m)))) ((rx-find "^localhost:([0-9]+)$" s) => (lambda (m) (string-append "inet4:127.0.0.1:" (cadr m)))) (else (string-append "inet4:" s)))))
(def (reached-at)                           ; by who asks from this machine: "127.0.0.1:3000", "[::1]:3000"
  (let (s (listening-at))
    (cond ((rx-find "^inet6:(.*):([0-9]+)$" s) => (lambda (m) (string-append "[" (if (string=? (cadr m) "::") "::1" (cadr m)) "]:" (caddr m)))) (else (rx-replace "^(\\*|0\\.0\\.0\\.0):" (rx-replace "^inet4:" s "") "127.0.0.1:")))))

(def version "17.0.4+gitea-1.22.0")
(def asset-version "17.0.4~gitea-1.22.0")
(def (work-path) (setting "WORK_PATH" "/var/lib/gitea"))
;; what the people who run this server put beside Forgejo's own: templates, public files, options
(def (custom-path) (or (getenv "FORGEJO_CUSTOM" #f) (getenv "GITEA_CUSTOM" #f) (string-append (work-path) "/custom")))
(def (data-path) (setting "server.APP_DATA_PATH" (string-append (work-path) "/data")))
(def (repositories) (setting "repository.ROOT" (string-append (data-path) "/forgejo-repositories")))
(def (app-url) (setting "server.ROOT_URL" "http://localhost:3000/"))
(def (https?) (string-prefix? "https://" (app-url)))
(def (app-name) (setting "APP_NAME" "Forgerbil: A forge in Gerbil Scheme"))
(def (app-display-name)
  (let (slogan (setting "APP_SLOGAN" ""))
    (if (string=? slogan "") (app-name) (text-subst (text-subst (setting "APP_DISPLAY_NAME_FORMAT" "{APP_NAME}: {APP_SLOGAN}") "{APP_NAME}" (app-name)) "{APP_SLOGAN}" slogan))))
;; what Forgejo was unpacked into: templates, public, options
(def own-assets (beside "FORGERBIL_ASSETS" "share/forgerbil" "/usr/share/forgerbil"))
(def (assets) own-assets)

;; where part starts in s, or #f. (string-contains, whose type the compiler doesn't narrow to a number after a test)
(def (text-at s part) => :t (string-contains s part))

;;; Writing: app.ini as it is, remarks and all, with some keys set. l: ((section key . value) …), section "" for those before any

(def (ini-with text l)
  (let loop ((lines (string-split text #\newline)) (l l)) (if (null? l) (string-append (string-join lines "\n") "\n") (loop (ini-line-put lines (caar l) (cadar l) (cddar l)) (cdr l)))))
(def (ini-line-put lines section key value)
  (let (line (string-append key " = " (ini-quoted value)))
    (let loop ((l lines) (now "") (out []))        ; out: what is before, turned around
      (def (put-here) (let split ((blank []) (out out)) (if (and (pair? out) (string=? (string-trim (car out)) "")) (split (cons (car out) blank) (cdr out)) (append (reverse out) [line] blank l))))
      (if (null? l) (if (string=? now section) (put-here) (append (reverse out) (if (or (null? out) (string=? (car out) "")) [] [""]) [(string-append "[" section "]") line ""]))
        (let* ((s (string-trim (car l))) (end (and (not (string=? s "")) (char=? (string-ref s 0) #\[) (last-place s #\]))) (i (and (not end) (not (string=? s "")) (not (memv (string-ref s 0) '(#\; #\#))) (string-index s (lambda (c) (memv c '(#\= #\:)))))))
          (cond (end (if (string=? now section) (if (and (string=? section "") (null? out)) (cons* line "" l) (put-here)) (loop (cdr l) (let (s (substring s 1 end)) (if (member s '("common" "DEFAULT")) "" s)) (cons (car l) out))))
                ((not i) (loop (cdr l) now (cons (car l) out)))
                (else
                 (let-values (((_ rest) (ini-value (string-trim (substring s (+ i 1) (string-length s))) (cdr l) #t)))
                   (if (and (string=? now section) (string=? (unquoted (string-trim (substring s 0 i))) key)) (append (reverse out) (cons line rest))
                     (loop rest now (append (reverse (take-lines l (- (length l) (length rest)))) out)))))))))))
(def (take-lines l n) (if (zero? n) [] (cons (car l) (take-lines (cdr l) (- n 1)))))
(def (ini-quoted s)
  (cond ((string-index s (lambda (c) (memv c '(#\newline #\return #\nul)))) (error "a setting has to be one line" s))
        ((string-index s #\`) (string-append "\"\"\"" s "\"\"\""))
        ((or (string-index s (lambda (c) (memv c '(#\# #\;)))) (not (string=? s (string-trim s))) (and (not (string=? s "")) (memv (string-ref s 0) '(#\" #\')))) (string-append "`" s "`"))
        (else s)))
;; the whole file at once, for its owner's eyes only: it is there as it was, or as it shall be
(def (write-settings! path text)
  (let (new (string-append path ".new"))
    (when (file-exists? new) (delete-file new))
    (call-with-output-file [path: new permissions: #o600 create: #t char-encoding: 'UTF-8] (cut display text <>))
    (rename-file new path)))
