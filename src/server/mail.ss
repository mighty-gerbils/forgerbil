;;; mail.ss: letters from this server (services/mailer): Forgejo's own mail templates, sent by SMTP or a sendmail program, one after another
;;; in a thread of their own. What can't be sent is tried twice more, minutes apart, then only said in the log.
(import :std/error :std/io :std/net/ssl :std/net/smtp :std/os/process :std/string/misc "../text/patterns" :std/encoding/hex :std/encoding/base64 (only-in :std/crypto/random random-bytes)
        "../template/value" "../template/render" "settings" "locale" "helpers" "git" "model" "smtp" (only-in "web" log-line))
(export mail-templates mail-on? mail-confirmed? start-mail! after-mails last-tries! unsent-mails send-mail! mail-user! display-name-of letter-name written spoken-for by-language mail-new-user! mail-limited? mail-limit! friendly-minutes mail-date plain-text letter)

(def (of name (default "")) (setting (string-append "mailer." name) default))
(def (mail-on?) (setting-on? "mailer.ENABLED" #f))
(def (mail-confirmed?) (and (mail-on?) (setting-on? "service.REGISTER_EMAIL_CONFIRM" #f))) ; an address counts only once a mail to it was answered
;; app.ini's older names for things count too
(def (server) (let* ((s (of "SMTP_ADDR" (of "HOST"))) (m (rx-find "^(.*):([0-9]+)$" s))) (if (and m (string=? (of "SMTP_ADDR") "")) (cons (if (string=? (cadr m) "") "127.0.0.1" (cadr m)) (caddr m)) (cons s ""))))
(def (protocol)
  (let ((said (string-downcase (of "PROTOCOL"))) (tls (of "IS_TLS_ENABLED")) (port (port-said)))
    (cond ((string=? said "smtp+startls") "smtp+starttls") ((not (string=? said "")) said) ((string=? (of "MAILER_TYPE") "sendmail") "sendmail")
          ((not (string=? tls "")) (if (setting-on? "mailer.IS_TLS_ENABLED" #f) "smtps" "smtp+starttls")) ((string-index (car (server)) #\/) "smtp+unix")
          ((string=? port "25") "smtp") ((string=? port "587") "smtp+starttls") (else "smtps"))))
(def (port-said) (let (p (of "SMTP_PORT")) (if (string=? p "") (cdr (server)) p)))
(def (port) (let (p (port-said)) (if (string=? p "") (case (string->symbol (protocol)) ((smtp) "25") ((smtp+starttls) "587") (else "465")) p)))
(def (user) (first-setting '("mailer.USER" "mailer.USERNAME") ""))

(def (all-matches pattern s)
  (map (lambda (m) (substring s (caar m) (cdar m))) (filter (lambda (m) (< (caar m) (cdar m))) (rx-all pattern s))))

;;; Addresses: "Name <a@b>" => (name . address)

(def (address-parts s)
  (let (m (rx-find "^\\s*(.*?)\\s*<([^<>\\s]+@[^<>\\s]+)>\\s*$" s))
    (cond (m (cons (let (q (rx-find "^\"(.*)\"$" (cadr m))) (if q (rx-replace* "\\\\(.)" (cadr q) "\\1") (cadr m))) (caddr m))) (else (cons "" (string-trim s))))))
(def (from) (address-parts (of "FROM" (user))))
(def (safe-address? s) (rx-find "^[^-@\\s<>,;:\"()\\\\][^@\\s<>,;:\"()\\\\]*@[A-Za-z0-9](?:[A-Za-z0-9.-]*[A-Za-z0-9])?$" s))
(def (ascii? s) (andmap (lambda (c) (char<=? #\space c #\~)) (string->list s)))
;; a text in a header: as it is, or in pieces of base64 of at most 75 letters (RFC 2047)
(def (header-text s)
  (if (ascii? s) s
    (let loop ((l (string->list s)) (piece []) (size 0) (out []))
      (let (done (lambda () (if (null? piece) out (cons (string-append "=?UTF-8?B?" (base64-encode (string->utf8 (list->string (reverse piece)))) "?=") out))))
        (if (null? l) (joined (reverse (done)) " ")
          (let* ((c (if (or (char<? (car l) #\space) (char=? (car l) #\delete)) #\space (car l))) (n (u8vector-length (string->utf8 (string c))))) (if (> (+ size n) 45) (loop (cdr l) [c] n (done)) (loop (cdr l) (cons c piece) (+ size n) out))))))))
(def (address-text name address)
  (cond ((string=? name "") address) ((ascii? name) (string-append "\"" (replaced name (lambda (c) (case c ((#\" #\\) (string #\\ c)) (else #f)))) "\" <" address ">")) (else (string-append (header-text name) " <" address ">"))))

;;; A letter, as bytes: headers, then the same twice, as text and as HTML

(def day-names '#("Thu" "Fri" "Sat" "Sun" "Mon" "Tue" "Wed")) (def month-names '#("Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec"))
(def (mail-date seconds)                    ; Thu, 01 Jan 1970 00:00:00 +0000
  (let* ((d (quotient seconds 86400)) (s (remainder seconds 86400)) (m (rx-find "^([0-9]{4})-([0-9]{2})-([0-9]{2})" (rfc3339 seconds))))
    (string-append (vector-ref day-names (modulo d 7)) ", " (cadddr m) " " (vector-ref month-names (- (string->number (caddr m)) 1)) " " (cadr m) " " (two (quotient s 3600)) ":" (two (quotient (remainder s 3600) 60)) ":" (two (remainder s 60)) " +0000")))
(def (two n) (if (< n 10) (string-append "0" (number->string n)) (number->string n)))
(def (quoted-printable s)                   ; lines of at most 76 letters; ends of lines are \r\n
  (def out (open-output-string))
  (def (put-line line)
    (let (n (u8vector-length line))
      (let loop ((i 0) (column 0))
        (when (< i n)
          (let* ((b (u8vector-ref line i)) (plain? (or (<= 33 b 60) (<= 62 b 126) (and (memv b '(9 32)) (< i (- n 1))))) (piece (if plain? (string (integer->char b)) (string-append "=" (string-upcase (hex-encode (u8vector b)))))) (size (string-length piece)))
            (if (> (+ column size) 75) (begin (display "=\r\n" out) (display piece out) (loop (+ i 1) size)) (begin (display piece out) (loop (+ i 1) (+ column size)))))))))
  (let loop ((l (string-split (rx-replace* "\r\n" s "\n") #\newline)) (first? #t)) (unless (null? l) (unless first? (display "\r\n" out)) (put-line (string->utf8 (car l))) (loop (cdr l) #f)))
  (get-output-string out))
(def (letter to subject body (name #f) (headers [])) ; to: "Name <address>"; name: whom it seems to come from; headers: further ones, or instead
  (let* ((from (from)) (to (address-parts to)) (mark (hex-encode (random-bytes 15))) (prefix (of "SUBJECT_PREFIX")) (text (quoted-printable (plain-text body))) (more (override))
         (head (list (cons "From" (address-text (or name (car from)) (cdr from))) (cons "To" (address-text (car to) (cdr to))) (cons "Subject" (header-text (if (string=? prefix "") subject (string-append prefix " " subject)))) (cons "Date" (mail-date (current-seconds)))
                     (cons "X-Auto-Response-Suppress" "All") (cons "Message-ID" (string-append "<autogen-" (number->string (current-seconds)) "-" (hex-encode (random-bytes 8)) "@" (setting "server.DOMAIN" "localhost") ">")) (cons "MIME-Version" "1.0")))
         (head (append (filter (lambda (h) (not (assoc (car h) headers))) head) headers))
         (head (append (filter (lambda (h) (not (ormap (lambda (o) (string=? (string-downcase (car o)) (string-downcase (car h)))) more))) head) more))
         (part (lambda (type s) (string-append "Content-Type: " type "; charset=UTF-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n" s "\r\n"))))
    (for-each (lambda (h) (when (or (string-index (cdr h) #\return) (string-index (cdr h) #\newline)) (error "a header of a mail in two lines" (car h)))) head)
    (string->utf8
     (string-append (string-concatenate (map (lambda (h) (string-append (car h) ": " (cdr h) "\r\n")) head))
                    (if (setting-on? "mailer.SEND_AS_PLAIN_TEXT" (not (setting-on? "mailer.ENABLE_HTML_ALTERNATIVE" #t))) (part "text/plain" text)
                      (string-append "Content-Type: multipart/alternative;\r\n boundary=" mark "\r\n\r\n--" mark "\r\n" (part "text/plain" text) "--" mark "\r\n" (part "text/html" (quoted-printable body)) "--" mark "--\r\n"))))))
(def (override) (settings-under "mailer.override_header."))

;; Our own HTML as text: paragraphs apart, a link's address behind it unless it is the link's words already
(def (plain-text body)
  (let loop ((l (all-matches "<[^>]*>|[^<]+" (let (i (text-at body "<body>")) (if i (substring body i (string-length body)) body)))) (link #f) (out []))
    (if (null? l) (tidy (string-concatenate (reverse out)))
      (let* ((s (car l)) (m (rx-find "^<(/?)([a-zA-Z0-9]+)([^>]*)>?$" s)))
        (cond
         ((not (char=? (string-ref s 0) #\<)) (let (t (rx-replace* "\\s+" (unescaped s) " ")) (loop (cdr l) (and link (cons (car link) (string-append (cdr link) t))) (cons t out))))
         ((not m) (loop (cdr l) link out))
         (else
          (let ((name (string-downcase (caddr m))) (end? (string=? (cadr m) "/")))
            (cond
             ((and (string=? name "a") (not end?)) (let (h (or (rx-find "href=\"([^\"]*)\"" (cadddr m)) (rx-find "href='([^']*)'" (cadddr m)))) (loop (cdr l) (cons (if h (unescaped (cadr h)) "") "") out)))
             ((string=? name "a") (loop (cdr l) #f (if (and link (not (member (car link) ["" (cdr link)]))) (cons (string-append " ( " (car link) " )") out) out)))
             ((member name '("b" "strong")) (loop (cdr l) link (cons "*" out)))
             ((string=? name "br") (loop (cdr l) link (cons "\n" out))) ((string=? name "li") (loop (cdr l) link (cons (if end? "\n" "* ") out)))
             ((string=? name "h3") (loop (cdr l) link (cons (if end? "\n\x2;\n" "\n\n\x1;") out))) ; its words, then a line under them
             ((member name '("p" "ul" "ol" "h1" "h2" "h4" "blockquote" "table")) (loop (cdr l) link (cons "\n\n" out))) ((member name '("div" "tr")) (loop (cdr l) link (cons "\n" out)))
             (else (loop (cdr l) link out))))))))))
(def (tidy s) (string-trim (rx-replace* "\n{3,}" (joined (underlined (map string-trim (string-split s #\newline))) "\n") "\n\n")))
(def (underlined lines)
  (let loop ((l lines) (size 0) (out []))
    (cond ((null? l) (reverse out)) ((string=? (car l) "\x2;") (loop (cdr l) 0 (cons (string-append (make-string size #\-) "\n") out)))
          (else (let (s (string-trim-prefix "\x1;" (car l))) (loop (cdr l) (if (string=? s "") size (string-length s)) (cons s out)))))))
(def (unescaped s)
  (rx-replace* "&amp;" (foldl (lambda (p s) (rx-replace* (car p) s (cdr p))) s '(("&lt;" . "<") ("&gt;" . ">") ("&#34;" . "\"") ("&quot;" . "\"") ("&#39;" . "'") ("&#43;" . "+") ("&nbsp;" . " "))) "&"))

;;; Sending

(def sender #f)
(def (start-mail!)
  (when (mail-on?)
    (let* ((how (protocol)) (known? (member how '("smtp" "smtps" "smtp+starttls" "sendmail" "dummy"))))
      (cond ((not known?) (log-line "error: no mail is sent: PROTOCOL = " how " isn't ported")) ((not (safe-address? (cdr (from)))) (log-line "error: no mail is sent: FROM in app.ini's [mailer] isn't an address"))
            (else (set! sender (spawn (lambda () (let loop () (let (x (thread-receive)) (if (procedure? x) (x) (apply deliver! x))) (loop))))) (log-line "forgerbil: mail by " how (if (string-prefix? "smtp" how) (string-append " to " (car (server)) ":" (port)) "")))))))
;; info: what the log says about it, never the content
(def (send-mail! to subject body info (name #f) (headers []))
  (cond ((not sender) (log-line "error: a mail can't be sent (" info "): there is no way to")) ((not (safe-address? (cdr (address-parts to)))) (log-line "error: a mail can't be sent (" info "): not an address"))
        (else (let (bytes (letter to subject body name headers)) (set! unsent (+ unsent 1)) (thread-send sender [(cdr (address-parts to)) bytes info 2])))))
(def unsent 0)                              ; how many are neither sent nor given up
(def (unsent-mails) unsent)
(def (after-mails thunk) (if sender (thread-send sender thunk) (thunk))) ; when those before were tried
;; what waits for another try gets its last one now: the server is about to end
(def later-ones [])
(def (last-tries!) (let (l (reverse later-ones)) (set! later-ones []) (for-each (lambda (x) (thread-send sender [(car x) (cadr x) (caddr x) 0])) l)))
(def (deliver! to bytes info tries)
  (with-catch
   (lambda (e)
     (log-line "error: a mail wasn't sent (" info (if (> tries 0) "), it is tried again: " "), for good: ") (rx-replace* "#u8\\([^)]*\\)?" (call-with-output-string (cut display-exception e <>)) "…")) ; what was being sent may be a password
     (if (<= tries 0) (set! unsent (- unsent 1))
       (let (x [to bytes info (- tries 1)])
         (set! later-ones (cons x later-ones))
         (spawn (lambda () (thread-sleep! (if (= tries 2) 60 600)) (when (memq x later-ones) (set! later-ones (filter (lambda (y) (not (eq? x y))) later-ones)) (thread-send sender x)))))))
   (lambda ()
     (let* ((how (protocol)) (envelope (of "ENVELOPE_FROM")) (sent-by (cond ((string=? envelope "") (cdr (from))) ((string=? envelope "<>") "") (else (cdr (address-parts envelope))))))
       (cond ((string=? how "dummy") (log-line "a mail to " to ":\n" (utf8->string bytes))) ((string=? how "sendmail") (by-program! sent-by to bytes)) (else (by-smtp! how sent-by to bytes)))
       (set! unsent (- unsent 1)) (log-line "mail sent: " info)))))
(def (by-smtp! how sent-by to bytes)
  (let* ((host (car (server))) (address (string-append "dns:" host ":" (port))) (domain (if (setting-on? "mailer.ENABLE_HELO" (not (setting-on? "mailer.DISABLE_HELO" #f))) (of "HELO_HOSTNAME" (##host-name)) "localhost")) (near? (member host '("localhost" "127.0.0.1" "::1"))) (password (secret-setting "mailer.PASSWD" "mailer.PASSWORD"))
         (context (if (or (setting-on? "mailer.FORCE_TRUST_SERVER_CERT" #f) (setting-on? "mailer.SKIP_VERIFY" #f)) (insecure-client-ssl-context) (default-client-ssl-context))))
    (when (setting-on? "mailer.USE_CLIENT_CERT" #f) (error "USE_CLIENT_CERT isn't ported"))
    (using (smtp (cond ((string=? how "smtps") (smtps-connect address host domain: domain context: context))
                       ;; starttls was asked for: on another machine nothing is said without it (Forgejo goes on in the open)
                       (else (smtp-connect address timeout: 10 input-timeout: 60 domain: domain tls: (cond ((string=? how "smtp") #f) (near? 'maybe) (else #t)) ssl-context: context))) : SMTP)
      (unwind-protect
       (begin
         (unless (string=? (user) "") (smtp-authenticate smtp (user) password plaintext: (and near? #t)))
         (smtp-send! smtp sent-by to bytes)
         (with-catch void (lambda () (smtp.QUIT))))
       (with-catch void (lambda () (smtp.close)))))))
(def (by-program! sent-by to bytes)
  (let* ((name (of "SENDMAIL_PATH" "sendmail")) (path (if (string-index name #\/) name (or (find file-exists? (map (cut string-append <> "/" name) '("/usr/sbin" "/usr/bin" "/sbin" "/bin" "/usr/local/bin"))) (error "there is no such program" name))))
         (own (map (lambda (m) (rx-replace* "[\"']" m "")) (all-matches "(?:[^\\s\"']+|\"[^\"]*\"|'[^']*')+" (of "SENDMAIL_ARGS")))) (own (if (and (pair? own) (string=? (last own) "--")) own (append own ["--"]))) ; nothing after it is an option
         (bytes (if (setting-on? "mailer.SENDMAIL_CONVERT_CRLF" #t) (string->utf8 (rx-replace* "\r\n" (utf8->string bytes) "\n")) bytes)))
    (using (p (start-process! path (append [name "-f" sent-by "-i"] own [to]) directory: "/tmp" gxexec: starter? helper: starter) : Process)
      (unwind-protect
       (let (errors (spawn (lambda () (with-catch (lambda (_) (u8vector)) (lambda () (all-of (p.stderr)))))))
         (with-catch void (lambda () (using (in (p.stdin) : Writer) (in.write bytes 0 (u8vector-length bytes)))))
         (with-catch void (lambda () (Closer-close (p.stdin))))
         (all-of (p.stdout))
         (let (said (thread-join! errors)) (using (end (p.wait) : ProcessExit) (unless (eqv? end.code 0) (error "sendmail ended with" end.code (utf8->string said))))))
       (p.close)))))

;;; What is in them

(def mail-templates (make-template-set (lambda (name) (own-template (string-append "mail/" name))) helper-functions))
(def (written template . fields) (render mail-templates template (apply go-map 'locale (locale) 'Language (language) fields) (new-object 'TemplateContext 'Locale (locale))))
(def (friendly-minutes n)                   ; 180 => "3 hours"
  (let loop ((left (* 60 n)) (units '((31104000 "tool.1y" "tool.years") (2592000 "tool.1mon" "tool.months") (604800 "tool.1w" "tool.weeks") (86400 "tool.1d" "tool.days") (3600 "tool.1h" "tool.hours") (60 "tool.1m" "tool.minutes"))) (out []))
    (cond ((null? units) (if (null? out) (tr-text "tool.now") (joined (reverse out) ", ")))
          (else (let ((count (quotient left (caar units))) (rest (remainder left (caar units)))) (loop rest (cdr units) (if (zero? count) out (cons (if (= count 1) (tr-text (cadar units)) (tr-text (caddar units) count)) out))))))))
(def (minutes name) (friendly-minutes (or (string->number (setting (string-append "service." name) "180")) 180)))
(def (letter-name u address)                ; "Name <address>", without what could make two of it
  (let (name (list->string (filter (lambda (c) (not (memv c '(#\newline #\return #\< #\> #\, #\: #\;)))) (string->list (display-name-of u))))) (if (string=? name address) address (string-append name " <" address ">"))))
(def (display-name-of u) (let (full (string-trim (text (hash-ref u 'full_name)))) (if (string=? full "") (hash-ref u 'name) full)))
;; mails are in their reader's language
(def (spoken-for u thunk) (spoken-in (text (hash-ref u 'language)) thunk))
(def (by-language l proc)                   ; proc: gets those of l who read the same one
  (let (groups [])
    (for-each (lambda (u) (let* ((name (text (hash-ref u 'language))) (g (assoc name groups))) (if g (set-cdr! g (cons u (cdr g))) (set! groups (cons (list name u) groups))))) l)
    (for-each (lambda (g) (spoken-in (car g) (lambda () (proc (reverse (cdr g)))))) (reverse groups))))
;; to: another address than the account's
(def (mail-user! u template subject . fields)
  (let* ((table (apply go-map fields)) (to (or (hash-get table 'to) (hash-ref u 'email))))
    (send-mail! (if (hash-get table 'nameless) to (letter-name u to)) subject
                (apply written template 'DisplayName (display-name-of u) 'Username (hash-ref u 'name) 'ActiveCodeLives (minutes "ACTIVE_CODE_LIVE_MINUTES") 'ResetPwdCodeLives (minutes "RESET_PASSWD_CODE_LIVE_MINUTES") fields)
                (string-append template " for " (hash-ref u 'name)))))
(def (mail-new-user! u admins)              ; to the administrators, if app.ini wants it
  (when (and (mail-on?) (setting-on? "admin.SEND_NOTIFICATION_EMAIL_ON_NEW_USER" #f) (setting-on? "service.ENABLE_NOTIFY_MAIL" #f))
   (by-language admins (lambda (admins)
    (let* ((subject (tr-text "mail.admin.new_user.subject" (hash-ref u 'name))) (body (tr-text "mail.admin.new_user.text" (string-append (app-url) "admin/users/" (number->string (hash-ref u 'id)))))
           (html (written "notify/admin_new_user" 'NewUser (new-object 'User 'Name (hash-ref u 'name) 'CreatedUnix (hash-ref u 'created_unix)) 'NewUserUrl (string-append (app-url) (path-escape (hash-ref u 'name))) 'Subject subject 'Body body)))
      (for-each (lambda (a) (send-mail! (hash-ref a 'email) subject html (string-append "new account " (hash-ref u 'name)))) admins))))))

;; One mail of a kind to somebody, then none for three minutes
(def limits (make-hash-table-string)) (def limit-lock (make-mutex 'mails))
(def (mail-limited? key) (with-lock limit-lock (lambda () (let (at (hash-get limits key)) (and at (< (- (current-seconds) at) 180))))))
(def limits-swept 0)
(def (mail-limit! key (on? #t))
  (with-lock limit-lock (lambda () (when (or (> (- (current-seconds) limits-swept) 30) (< (hash-length limits) 100)) (set! limits-swept (current-seconds)) (for-each (lambda (p) (when (>= (- (current-seconds) (cdr p)) 180) (hash-remove! limits (car p)))) (hash->list limits))) (if on? (hash-put! limits key (current-seconds)) (hash-remove! limits key)))))
