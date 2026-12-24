;;; smtp.ss: what :std/net/smtp lacks until our addition to it is in the Gerbil we build with: TLS from the first byte (smtps, port 465: there
;;; `smtp-connect … tls: 'implicit`) and signing in (there :std/net/smtp/auth, the same code as here).
(import :std/error :std/io :std/net/address :std/net/ssl :std/net/smtp (only-in :std/net/smtp/session smtp-expect) :std/time/timeout :std/encoding/hex :std/encoding/base64 :std/crypto/hmac :std/string/misc)
(export smtps-connect smtp-authenticate smtp-send!)

;; address: "dns:host:port"; host: whose certificate it has to be
(def (smtps-connect address host domain: domain timeout: (seconds 10) input-timeout: (input 60) context: (context (default-client-ssl-context)))
  => SMTP
  (let (sock (ssl-connect (string->address address) timeout: (IOTimeout seconds) context: context host: host))
    (using (conn (make-smtp-connection sock (open-buffered-reader (StreamSocket-reader sock)) (smtp-data-writer (open-buffered-writer (StreamSocket-writer sock))) #f []) :- smtp-connection)
      (with-catch
       (lambda (e) (with-catch void (lambda () (conn.sock.close))) (raise e))
       (lambda ()
         (set! conn.this (SMTP conn))
         (conn.sock.set-input-timeout! (IOTimeout input))
         (smtp-expect (conn.this.read-lines) "220")
         (set! conn.ehlo (smtp-expect (conn.this.EHLO domain) "250"))
         conn.this)))))

;; The strongest first. PLAIN and LOGIN show the password to whoever can read
;; the connection.
(def supported-mechanisms '("CRAM-MD5" "PLAIN" "LOGIN"))

(def (smtp-authenticate (smtp : SMTP)
                        (user : :string)
                        (password : :string)
                        mechanism: (mechanism :? :string := #f)
                        plaintext: (plaintext? : :boolean := #f))
  => (List :string)
  ;; PLAIN separates its fields with NUL. Never name the value in the error.
  (when (or (string-index user #\nul) (string-index password #\nul))
    (raise-bad-argument smtp-authenticate "SMTP credentials without NUL" user))
  (let* ((offered (offered-mechanisms smtp))
         (secure? (or plaintext? (is-TLS? (smtp.socket))))
         (usable
          (filter (lambda (name)
                    (and (member name offered)
                         (or (not mechanism) (string-ci=? name mechanism))))
                  supported-mechanisms))
         (chosen
          (find (lambda (name) (or secure? (equal? name "CRAM-MD5"))) usable)))
    (cond
     ((not chosen)
      (raise-io-error smtp-authenticate
                      (if (null? usable)
                        "SMTP server offers no supported authentication mechanism"
                        "Refusing to send a password without TLS")
                      offered))
     ((equal? chosen "CRAM-MD5") (authenticate-cram-md5 smtp user password))
     ((equal? chosen "PLAIN") (authenticate-plain smtp user password))
     (else (authenticate-login smtp user password)))))

(def (offered-mechanisms (smtp : SMTP))
  => (List :string)
  (let loop ((rest (smtp.keywords)) (result []))
    (match rest
      ([] result)
      ([line . rest]
       (match (string-split (string-upcase line) #\space)
         (["AUTH" . names] (loop rest (append result names)))
         (else (loop rest result)))))))

(def (authenticate-plain (smtp : SMTP) (user : :string) (password : :string))
  => (List :string)
  (exchange smtp
            (string-append "AUTH PLAIN "
                           (encode (string-append "\0" user "\0" password)))
            "235"))

(def (authenticate-login (smtp : SMTP) (user : :string) (password : :string))
  => (List :string)
  (exchange smtp "AUTH LOGIN" "334")
  (exchange smtp (encode user) "334")
  (exchange smtp (encode password) "235"))

;; RFC 2195
(def (authenticate-cram-md5 (smtp : SMTP) (user : :string) (password : :string))
  => (List :string)
  (let* ((challenge (decode-challenge (exchange smtp "AUTH CRAM-MD5" "334")))
         (digest (hmac-md5 (string->utf8 password) challenge)))
    (exchange smtp (encode (string-append user " " (hex-encode digest))) "235")))

(def (exchange (smtp : SMTP) (line : :string) (code : :string))
  => (List :string)
  (smtp.send-command line)
  (smtp-expect (smtp.read-lines) code))

(def (encode (text : :string))
  => :string
  (base64-encode (string->utf8 text)))

(def (decode-challenge (reply : (List :string)))
  => :u8vector
  (let* ((line (car reply))
         (text (string-trim (substring line 4 (string-length line)))))
    ;; The decoder skips what isn't base64, so look first.
    (unless (base64-decoded-length text)
      (raise-io-error smtp-authenticate "Malformed SMTP authentication challenge" line))
    (base64-decode text)))

;; bytes: a whole letter, its headers too
(def (smtp-send! (smtp : SMTP) from to bytes)
  (smtp-expect (smtp.MAIL (string-append "<" from ">")) "2") (smtp-expect (smtp.RCPT (string-append "<" to ">")) "2") (smtp-expect (smtp.DATA) "354")
  (let (out (smtp.writer)) (write-data out bytes) (end-data out))
  (smtp-expect (smtp.read-lines) "2") (void))
