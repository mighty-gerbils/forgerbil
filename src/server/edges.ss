;;; edges.ss: what browsers are told besides: which other sites' scripts may read an answer ([cors], after go-chi/cors), and pictures
;;; from outside loaded by way of a camo server ([camo], modules/markup/camo.go), so that they don't tell who looks at a page.
(import :std/crypto/hmac :std/encoding/base64 :std/string/misc "../text/patterns" "settings" "helpers" "web" (only-in "sanitize" set-through!) (only-in "renderers" read-programs!))
;;; And which sites may show a page inside one of theirs ([cors] X_FRAME_OPTIONS), as Forgejo has it: for all pages that say something of it.
(export start-edges! cors! framed)

;;; Other sites

(defstruct sites (origins methods headers credentials? age) final: #t)
(def (joined* l) (string-join l ", "))
(def (listed name default) (words-setting name default))
(def (usual more) (make-sites (map string-downcase (listed "cors.ALLOW_DOMAIN" "*")) (map string-upcase (listed "cors.METHODS" "GET,HEAD,POST,PUT,PATCH,DELETE,OPTIONS")) (append more (listed "cors.HEADERS" "Content-Type,User-Agent"))
                         (setting-on? "cors.ALLOW_CREDENTIALS" #f) (quotient (milliseconds-setting "cors.MAX_AGE" "10m") 1000)))
(def (git-sites) (let (o (setting "repository.ACCESS_CONTROL_ALLOW_ORIGIN" "")) (and (not (string=? o "")) (make-sites [(string-downcase o)] '("GET" "POST" "HEAD") '("Content-Type" "Authorization" "User-Agent") #f 0))))
;; a header's name as Go writes it: X-Forgejo-Otp
(def (as-written name)
  (string-join (map (lambda (w) (if (string=? w "") w (string-append (string-upcase (substring w 0 1)) (string-downcase (substring w 1 (string-length w)))))) (string-split name #\-)) "-"))
(def (sites-for names)                      ; for which addresses, or #f
  (let (on? (setting-on? "cors.ENABLED" #f))
    (match names
      (["api" "v1" . _] (and on? (usual '("Authorization" "X-Gitea-OTP" "X-Forgejo-OTP"))))
      (["login" "oauth" (? (cut member <> '("access_token" "keys" "introspect" "userinfo")))] (and on? (usual [])))
      ([(? (cut member <> '("assets" ".well-known"))) . _] (and on? (usual []))) (["attachments" _] (and on? (usual [])))
      ([_ _ "info" "refs"] (git-sites)) ([_ _ (? (cut member <> '("git-upload-pack" "git-receive-pack" "HEAD" "objects")))  . _] (git-sites))
      (else #f))))
(def (from-there? s origin)
  (let (origin (string-downcase origin))
    (ormap (lambda (o) (or (string=? o "*") (string=? o origin)
                           (let (m (rx-find "^([^*]*)\\*(.*)$" o)) (and m (>= (string-length origin) (+ (string-length (cadr m)) (string-length (caddr m)))) (string-prefix? (cadr m) origin) (string-suffix? (caddr m) origin)))))
           (sites-origins s))))
(def (allowed s origin) (append [(cons "Access-Control-Allow-Origin" (if (member "*" (sites-origins s)) "*" origin))] (if (sites-credentials? s) ['("Access-Control-Allow-Credentials" . "true")] [])))
;; puts the headers with the answer to come. => #f, or the whole answer when a browser only asks whether it may
(def (cors! rq)
  (let (s (sites-for (rq-path rq)))
    (and s
         (let* ((origin (or (header rq "Origin") "")) (asked (header rq "Access-Control-Request-Method")) (ours? (and (not (string=? origin "")) (from-there? s origin))) (method? (lambda (m) (or (string=? m "OPTIONS") (member m (sites-methods s))))))
           (if (and (equal? (rq-method rq) "OPTIONS") asked (not (string=? asked "")))
             (let* ((method (string-upcase asked)) (wanted (filter (lambda (h) (not (string=? h ""))) (map string-trim (string-split (or (header rq "Access-Control-Request-Headers") "") #\,)))) (known (cons "origin" (map string-downcase (sites-headers s)))))
               (make-answer 200 (append '(("Vary" . "Origin, Access-Control-Request-Method, Access-Control-Request-Headers"))
                                        (if (and ours? (method? method) (or (member "*" known) (andmap (lambda (h) (member (string-downcase h) known)) wanted)))
                                          (append (allowed s origin) [(cons "Access-Control-Allow-Methods" method)] (if (null? wanted) [] [(cons "Access-Control-Allow-Headers" (joined* (map as-written wanted)))]) (if (> (sites-age s) 0) [(cons "Access-Control-Max-Age" (number->string (sites-age s)))] [])) []))
                            (u8vector)))
             (begin
               (set! (rq-cookies rq) (append (rq-cookies rq) (cons '("Vary" . "Origin") (if (and ours? (method? (rq-method rq))) (allowed s origin) []))))
               #f))))))

;;; Pictures

(def (packed bytes) (base64-encode bytes urlsafe: #t padding: #f))
(def (by-camo server key url)
  (if (string-prefix? server url) url
    (string-append (rx-replace "/+$" server "") "/" (packed (hmac-sha1 (string->utf8 key) (string->utf8 url))) "/" (packed (string->utf8 url)))))
(def (start-edges! say)                     ; say: is told what is wrong with the settings
  (read-programs! say)
  (when (setting-on? "camo.ENABLED" #f)
    (let ((server (setting "camo.SERVER_URL" "")) (key (secret-setting "camo.HMAC_KEY")) (always? (setting-on? "camo.ALWAYS" (setting-on? "camo.ALLWAYS" #f))))
      (if (or (string=? server "") (string=? (or key "") "")) (begin (say "camo needs SERVER_URL and HMAC_KEY") (exit 1))
        (set-through! (lambda (url) (if (and (rx-find "^[A-Za-z][A-Za-z0-9+.-]*:" url) (not (string-prefix? (app-url) url)) (or always? (not (rx-find "^(?i:https):" url)))) (by-camo server key url) url)))))))

(def (framed headers)
  (let (said (setting "cors.X_FRAME_OPTIONS" "SAMEORIGIN"))
    (if (string=? said "SAMEORIGIN") headers (map (lambda (h) (if (string=? (car h) "X-Frame-Options") (cons (car h) said) h)) headers))))
