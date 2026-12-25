;;; outside.ss: questions to other servers over HTTP: is a password a known one, was a captcha solved. In a thread of its own, for ten seconds at most.
(import :std/error :std/net/http/client)
(export ask-outside ask-outside*)

;; => (status . text); raises when nobody answers in time
(def (ask-outside url headers: (headers []) body: (body #f) seconds: (seconds 10))
  (let* ((t (spawn (lambda ()
                     (with-catch (lambda (e) (cons #f e))
                       (lambda ()
                         (let (r (if body (http-post url headers: headers body: (string->utf8 body) follow-redirects: #f) (http-get url headers: headers follow-redirects: #f)))
                           (let (status (Request-status r)) (cons status (utf8->string (Request-content r))))))))))
         (a (thread-join! t seconds #f)))
    (cond ((not a) (with-catch void (lambda () (thread-terminate! t))) (error "no answer in time" url)) ((not (car a)) (raise (cdr a))) (else a))))
;; the same for a GET, also saying where a redirect leads: => status, text, and that or #f
(def (ask-outside* url seconds: (seconds 10))
  (let* ((t (spawn (lambda ()
                     (with-catch (lambda (e) (cons #f e))
                       (lambda () (let (r (http-get url headers: '(("User-Agent" . "Forgerbil") ("Accept" . "application/json")) follow-redirects: #f)) (let ((status (Request-status r)) (to (find (lambda (h) (string=? (string-downcase (car h)) "location")) (Request-headers r)))) (cons* status (utf8->string (Request-content r)) (and to (cdr to))))))))))
         (a (thread-join! t seconds #f)))
    (cond ((not a) (with-catch void (lambda () (thread-terminate! t))) (error "no answer in time" url)) ((not (car a)) (raise (cdr a))) (else a))))
