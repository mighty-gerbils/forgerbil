;;; outside.ss: questions to other servers over HTTP: is a password a known one, was a captcha solved. In a thread of its own, for ten seconds at most.
;;; By the proxy that the environment names (way-out.ss). Only addresses from app.ini and of the services people sign in with come here.
(import :std/error :std/net/http/client (only-in :std/net/http/client/request http-request http-connect) (only-in :std/net/ssl default-client-ssl-context) "way-out")
(export ask-outside ask-outside*)

(def (asked method url headers body)
  (let ((w (way-for 'environment url)) (body (if body (string->utf8 body) (u8vector))))
    (cond (w (let-values (((u connect headers) (through w url [(car (parts-of url))] headers void)))
               (parameterize ((http-connect connect)) (http-request u method: method headers: headers body: body follow-redirects: #f redirect-history: [] max-redirects: 0 ssl-context: (default-client-ssl-context)))))
          ((string=? method "POST") (http-post url headers: headers body: body follow-redirects: #f)) (else (http-get url headers: headers follow-redirects: #f)))))
;; => (status . text); raises when nobody answers in time
(def (ask-outside url headers: (headers []) body: (body #f) seconds: (seconds 10))
  (let* ((t (spawn (lambda ()
                     (with-catch (lambda (e) (cons #f e))
                       (lambda ()
                         (let (r (asked (if body "POST" "GET") url headers body))
                           (let (status (Request-status r)) (cons status (utf8->string (Request-content r))))))))))
         (a (thread-join! t seconds #f)))
    (cond ((not a) (with-catch void (lambda () (thread-terminate! t))) (error "no answer in time" url)) ((not (car a)) (raise (cdr a))) (else a))))
;; the same for a GET, also saying where a redirect leads: => status, text, and that or #f
(def (ask-outside* url seconds: (seconds 10))
  (let* ((t (spawn (lambda ()
                     (with-catch (lambda (e) (cons #f e))
                       (lambda () (let (r (asked "GET" url '(("User-Agent" . "Forgerbil") ("Accept" . "application/json")) #f)) (let ((status (Request-status r)) (to (find (lambda (h) (string=? (string-downcase (car h)) "location")) (Request-headers r)))) (cons* status (utf8->string (Request-content r)) (and to (cdr to))))))))))
         (a (thread-join! t seconds #f)))
    (cond ((not a) (with-catch void (lambda () (thread-terminate! t))) (error "no answer in time" url)) ((not (car a)) (raise (cdr a))) (else a))))
