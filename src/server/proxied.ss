;;; proxied.ss: who somebody is, said by the proxy in front of this server in a header ([service] ENABLE_REVERSE_PROXY_AUTHENTICATION;
;;; services/auth/method/reverseproxy.go). A SECURITY BOUNDARY: whoever can write that header is whom they like, so it counts only from the
;;; addresses in [security] REVERSE_PROXY_TRUSTED_PROXIES, which are the connection's own, never what another header says. The proxy has
;;; to take the header away from what it is sent; nothing here can check that.
(import :std/net/address :std/net/http/server :std/error :std/string/misc "../template/value" "settings" "helpers" "db" "model" "web" "api" "accounts" "mail" "hook-sender" "people-changes" (only-in "files" new-uuid) (only-in "issue-write" id-of) (only-in "orgs" refusal? refusal-words))
(export proxied!)

(def (from-proxy? rq)
  (let ((a (using (req (rq-raw rq) : Request) req.client)) (l (map string-downcase (words-setting "security.REVERSE_PROXY_TRUSTED_PROXIES" "127.0.0.0/8, ::1/128"))))
    (and (InetAddress? a) (IPAddress? (InetAddress-net a))
         (let (s (call-with-output-string (cut display (address-text (InetAddress-net a)) <>))) (allowed-address? "" s l)))))
(def (address-text (a : IPAddress)) (let* ((b a.bytes) (b (if (and (= (u8vector-length b) 16) (equal? (subu8vector b 0 12) (u8vector 0 0 0 0 0 0 0 0 0 0 255 255))) (subu8vector b 12 16) b))) ; ::ffff:127.0.0.1 is 127.0.0.1
  (if (= (u8vector-length b) 4) (joined (map number->string (u8vector->list b)) ".") (joined (let loop ((l (u8vector->list b))) (if (null? l) [] (cons (number->string (+ (* 256 (car l)) (cadr l)) 16) (loop (cddr l))))) ":"))))
(def (said rq name default) (string-trim (or (header rq (setting (string-append "security.REVERSE_PROXY_AUTHENTICATION_" name) default)) "")))
;; => a person's row, or #f: nothing is said, or not of anybody here
(def (named rq)
  (let ((name (said rq "USER" "X-WEBAUTH-USER")) (email (if (setting-on? "service.ENABLE_REVERSE_PROXY_EMAIL" #f) (said rq "EMAIL" "X-WEBAUTH-EMAIL") "")))
    (and (not (and (string=? name "") (string=? email ""))) (no-nul? name) (no-nul? email) (from-proxy? rq)
         (let (u (cond ((not (string=? name "")) (or (user-by-name name) (and (setting-on? "service.ENABLE_REVERSE_PROXY_AUTO_REGISTRATION" #f) (registered! rq name email)))) (else (owner-of-address email))))
           (cond ((and u (eqv? 0 (hash-ref u 'type))) u) (else (log-line "warning: the proxy names somebody who isn't here: " name email) #f))))))
(def (registered! rq name email)            ; the first of all is an administrator, as everywhere
  (let* ((first? (not (value "SELECT id FROM user WHERE type = 0 LIMIT 1"))) (full (if (setting-on? "service.ENABLE_REVERSE_PROXY_FULL_NAME" #f) (said rq "FULL_NAME" "X-WEBAUTH-FULLNAME") ""))
         (made (with-catch (lambda (e) (if (refusal? e) (refusal-words e) (raise e))) (lambda () (make-account! name (if (string=? email "") (string-append (new-uuid) "@localhost") email) (string-append (new-uuid) (new-uuid)) must-change?: #f full-name: (if (> (string-length full) 100) (substring full 0 100) full))))))
    (cond ((hash-table? made) (when first? (run! "UPDATE user SET is_admin = ? WHERE id = ?" 1 (id-of made))) (log-line "account made for who the proxy names: " name) (user-by-id (id-of made)))
          (else (log-line "warning: no account for who the proxy names, " name ": " (with-output-to-string (lambda () (write made)))) #f))))

(def (on?*) (setting-on? "service.ENABLE_REVERSE_PROXY_AUTHENTICATION" #f))
;; for a page: => the session to go on with: the one there is, if it is theirs, or a new one
(def (proxied! rq token)
  (let (u (and (on?*) (named rq)))
    (if (or (not u) (session-there? token (id-of u))) token
      (begin
        (end-session! token)
        (let (new (new-session! (id-of u)))
          (set-cookie! rq (session-cookie) new #f)
          (run! "UPDATE user SET last_login_unix = ? WHERE id = ?" (current-seconds) (id-of u)) new)))))
;; for programs that send no name and password of their own. A page of another site can't use it: the proxy may know somebody by a cookie
(def (proxied-caller rq api?)
  (let (u (and (on?*) (or (not api?) (setting-on? "service.ENABLE_REVERSE_PROXY_AUTHENTICATION_API" #f)) (not (from-elsewhere? rq)) (named rq)))
    (and u (make-call rq u #f 'all 'token #f #f 0 []))))
(set-proxied-caller! proxied-caller)
