;;; hook-sender.ss: sends what webhooks.ss has written down (services/webhook/deliver.go, default.go, shared/payloader.go,
;;; modules/hostmatcher). A SECURITY BOUNDARY: anybody who has a repository can have this server ask any address. So a name is looked up
;;; first, every address it has is held against webhook.ALLOWED_HOST_LIST (only the public internet unless app.ini says otherwise), the
;;; connection goes to exactly the address that was looked at, and each redirect is looked at in the same way.
(import "../text/lists" :std/error :std/io :std/string/misc "../text/patterns" :std/net/http/client (only-in :std/net/http/client/request http-connect) :std/net/url :std/net/uri :std/net/address :std/net/ssl
        :std/crypto/hmac (only-in :std/crypto/digest sha256) :std/encoding/hex :std/encoding/base64
        "../template/value" "settings" "helpers" "db" "git" "model" "glob" (only-in "web" log-line) (only-in "issue-write" id-of now) (only-in "pushes" seconds-of) "webhooks" "hook-formats" (only-in "sourcehut" builds-message))
(export hooks-waiting why fetch-outside ask-by make-rules header-in read-by-parts further cleanup! start-sending! allowed-address? address-bytes addresses-of request-for web-address? parts-of)

;;; Which addresses

(def (address-bytes s)                      ; "127.0.0.1" or "::1" => 4 or 16 bytes, #f when it isn't one. ::ffff:a.b.c.d is a.b.c.d
  (cond ((rx-find "^([0-9]{1,3})\\.([0-9]{1,3})\\.([0-9]{1,3})\\.([0-9]{1,3})$" s) => (lambda (m) (let (l (map string->number (cdr m))) (and (andmap (cut < <> 256) l) (list->u8vector l)))))
        ((and (string-index s #\:) (rx-find "^[0-9A-Fa-f:.]+$" s)) (let (b (six-bytes s)) (if (and b (within? b '#u8(0 0 0 0 0 0 0 0 0 0 255 255) 96)) (subu8vector b 12 16) b)))
        (else #f)))
(def (six-bytes s)
  (let* ((four (rx-find "^(.*:)([0-9.]+\\.[0-9.]+)$" s)) (tail (and four (address-bytes (caddr four)))) (hex (lambda (a b) (string-append (number->string (+ (* 256 a) b) 16))))
         (s (if tail (string-append (cadr four) (hex (u8vector-ref tail 0) (u8vector-ref tail 1)) ":" (hex (u8vector-ref tail 2) (u8vector-ref tail 3))) s)) (gap (text-at* s "::"))
         (groups (lambda (s) (if (string=? s "") [] (map (lambda (g) (and (rx-find "^[0-9A-Fa-f]{1,4}$" g) (string->number g 16))) (string-split s #\:)))))
         (before (groups (if gap (substring s 0 gap) s))) (after (if gap (groups (substring s (+ gap 2) (string-length s))) [])) (n (+ (length before) (length after))))
    (and (andmap identity (append before after)) (if gap (< n 8) (= n 8))
         (list->u8vector (append-all (map (lambda (g) [(quotient g 256) (remainder g 256)]) (append before (make-list (- 8 n) 0) after)))))))
(def (text-at* s part) (let ((n (string-length s)) (k (string-length part))) (let loop ((i 0)) (cond ((> (+ i k) n) #f) ((string=? (substring s i (+ i k)) part) i) (else (loop (+ i 1)))))))
(def (within? b net bits)                   ; are the first bits the same
  (let loop ((i 0) (left bits))
    (cond ((<= left 0) #t) ((or (>= i (u8vector-length b)) (>= i (u8vector-length net))) #f)
          ((>= left 8) (and (= (u8vector-ref b i) (u8vector-ref net i)) (loop (+ i 1) (- left 8))))
          (else (let (d (expt 2 (- 8 left))) (= (quotient (u8vector-ref b i) d) (quotient (u8vector-ref net i) d)))))))
(def (nets . l) (map (lambda (s) (let (m (string-split s #\/)) (cons (address-bytes* (car m)) (string->number (cadr m))))) l))
(def (address-bytes* s) (if (string-index s #\:) (six-bytes s) (address-bytes s)))
(def (in-one-of? b l) (ormap (lambda (n) (and (= (u8vector-length (car n)) (u8vector-length b)) (within? b (car n) (cdr n)))) l))
(def loopback (nets "127.0.0.0/8" "::1/128"))
(def private (nets "10.0.0.0/8" "172.16.0.0/12" "192.168.0.0/16" "100.64.0.0/10" "fc00::/7"))
;; neither of these nor anybody's on the internet: this machine or network itself, one cable, many at once, kept back
(def nobodys (nets "0.0.0.0/8" "169.254.0.0/16" "224.0.0.0/4" "240.0.0.0/4" "::/128" "fe80::/10" "fec0::/10" "ff00::/8"))
;; addresses of the new kind that lead to one of the old kind: => that one
(def (inner b)
  (and (= (u8vector-length b) 16)
       (cond ((or (within? b (six-bytes "64:ff9b::") 96) (and (within? b (make-u8vector 12 0) 96) (not (within? b (make-u8vector 15 0) 120)))) (subu8vector b 12 16)) ((within? b (six-bytes "2002::") 16) (subu8vector b 2 6)) (else #f))))
(def (external? b) (and (not (in-one-of? b loopback)) (not (in-one-of? b private)) (not (in-one-of? b nobodys)) (not (within? b (six-bytes "64:ff9b:1::") 48)) (let (i (inner b)) (or (not i) (external? i)))))

(def (listed name default) (filter (lambda (s) (not (string=? s ""))) (map (lambda (s) (string-downcase (string-trim s))) (string-split (let (s (setting name "")) (if (string=? (string-trim s) "") default s)) #\,))))
;; host: as in the address asked for; address: the text of the one to connect to
(def (allowed-address? host address (l (listed "webhook.ALLOWED_HOST_LIST" "external")))
  (let ((b (address-bytes address)) (host (string-downcase host)))
    (and b
         (ormap (lambda (s)
                  (cond ((string=? s "external") (external? b)) ((string=? s "private") (in-one-of? b private)) ((string=? s "loopback") (in-one-of? b loopback)) ((string=? s "*") #t)
                        ((rx-find "^([0-9a-f.:]+)/([0-9]{1,3})$" s) => (lambda (m) (let (net (address-bytes* (cadr m))) (and net (in-one-of? b (list (cons net (string->number (caddr m)))))))))
                        (else (let (m (glob s)) (and m (or (m host) (m address)))))))
                l)
         #t)))
(def (addresses-of host)                    ; in a program of its own: here it would stop the whole server while nobody answers
  (cond ((address-bytes host) [host])
        ((rx-find "^[A-Za-z0-9_]([A-Za-z0-9_.-]*[A-Za-z0-9_.])?$" host)
         (let* ((port (open-process [path: "getent" arguments: ["ahosts" host] stderr-redirection: #f stdin-redirection: #f])) (out (read-line port #f)))
           (close-port port)
           (let loop ((l (string-split (if (string? out) out "") #\newline)) (found []))
             (if (null? l) (reverse found) (let (a (car (string-split (string-append (car l) " ") #\space))) (loop (cdr l) (if (and (address-bytes a) (not (member a found))) (cons a found) found)))))))
        (else [])))

;;; Asking

;; other rules than those of webhooks. addresses: url => those to connect to, or raises; take: (lambda (status reader length) …) gives what is made of the answer; tls: a context
(defstruct rules (addresses take tls) final: #t)
(def other-rules (make-parameter #f))
(def hosts-allowed (make-parameter #f))      ; #f: those of webhooks
(def most-of-an-answer 1048576)
(def (seconds-to-wait) (let (n (string->number (setting "webhook.DELIVER_TIMEOUT" "5"))) (if (and (real? n) (> n 0)) (min n 300) 5)))
(def verified (make-parameter #f))        ; what is asked for keys that tell who somebody is is checked whatever webhooks may skip
(def (tls-context) (if (and (not (verified)) (setting-on? "webhook.SKIP_TLS_VERIFY" #f)) (insecure-client-ssl-context) (default-client-ssl-context)))
(def (parts-of url)                         ; => host port, or #f
  (let (m (rx-find "^([Hh][Tt][Tt][Pp][Ss]?)://(?:[^/?#@]*@)?(\\[[0-9A-Fa-f:.]+\\]|[^/?#:@\\[\\]]+)(?::([0-9]{0,5}))?(?:[/?#].*)?$" url))
    (and m (not (or (rx-find "[\\s[:cntrl:]]" url) (string-index url #\\)))
         (let* ((host (caddr m)) (host (if (string-prefix? "[" host) (substring host 1 (- (string-length host) 1)) host)) (port (or (and (cadddr m) (string->number (cadddr m))) (if (string-ci=? (cadr m) "https") 443 80))))
           (and (<= 1 port 65535) (cons host port))))))

(def (web-address? s) (and (parts-of s) #t))
;; "http://name:password@host/" => the address without them, and the header that says the same; it wins over none, not over one of the hook
(def (without-person url)
  (let (m (rx-find "^([A-Za-z]+://)([^/?#@]*)@(.*)$" url))
    (if m (values (string-append (cadr m) (cadddr m)) (list (cons "Authorization" (string-append "Basic " (base64-encode (string->utf8 (with-catch (lambda (_) (caddr m)) (lambda () (uri-decode (caddr m)))))))))) (values url []))))

;; one question to one address; keep!: gets the connection, to close it when time is up. => status, headers, bytes
(def (ask-once keep! url method headers body)
  (let*-values (((where) (or (parts-of url) (error "this address can't be used" url))) ((host) (car where)) ((others) (other-rules)) ((found) (if others ((rules-addresses others) url) (addresses-of host))) ((url person) (without-person url)) ((headers) (if (header-in headers "authorization") headers (append headers person))))
    (when (null? found) (error "no such host" host))
    ;; all have to be allowed: one of several would be taken by chance
    (unless others (for-each (lambda (a) (unless (let (l (hosts-allowed)) (if l (allowed-address? host a l) (allowed-address? host a))) (error (string-append "webhook can only call allowed HTTP servers (check your webhook.ALLOWED_HOST_LIST setting), deny '" host "(" a ":" (number->string (cdr where)) ")'")))) found))
    (let* ((endpoint (lambda (a) (string->address (string-append (if (string-index a #\:) (string-append "inet6:" a) (string-append "inet4:" a)) ":" (number->string (cdr where))))))
           (connect (lambda (_) (let loop ((l found)) (let (sock (if (null? (cdr l)) (tcp-connect (endpoint (car l))) (with-catch false (lambda () (tcp-connect (endpoint (car l))))))) (if sock (begin (keep! sock) sock) (loop (cdr l)))))))
           (u (using (u (as-url url) : URL) (when (DNSAddress? u.address) (using (d u.address : DNSAddress) (set! d.resolved [(endpoint (car found))]))) u)))
      (using (r (parameterize ((http-connect connect)) (http-request u method: method headers: headers body: (or body (u8vector)) follow-redirects: #f redirect-history: [] max-redirects: 0 ssl-context: (if others (rules-tls others) (tls-context)))) : Request)
        (keep! r)
        (values r.status r.headers (if others (lambda () (let (n (header-in r.headers "Content-Length")) ((rules-take others) r.status r.reader (and n (string->number n))))) (lambda ()
                                      (let* ((b (read-most r.reader)) (length (header-in r.headers "Content-Length")) (length (and length (string->number length))))
                                        (when (and length (< (u8vector-length b) (min length most-of-an-answer))) (error "unexpected EOF"))
                                        b))))))))
(def (read-most (reader : BufferedReader))
  (let (buffer (make-u8vector most-of-an-answer))
    (let loop ((n 0))
      (if (= n most-of-an-answer) buffer
        (let (k (reader.read buffer n most-of-an-answer 0)) (if (= k 0) (subu8vector buffer 0 n) (loop (+ n k))))))))
(def (without headers . names) (filter (lambda (h) (not (member (string-downcase (car h)) names))) headers))
(def (header-in headers name) (let (h (find (lambda (h) (string-ci=? (car h) name)) headers)) (and h (cdr h))))
;; asks ten times at most, as Go's client does
(def (ask keep! url method headers body)
  (let loop ((url url) (method method) (headers headers) (body body) (left 9))
    (let-values (((status answered content) (ask-once keep! url method headers body)))
      (let (to (and (memv status '(301 302 303 307 308)) (header-in answered "Location")))
        (cond ((not to) (values status answered content))
              ((= left 0) (error "stopped after 10 redirects"))
              (else
               (let* ((there (further url to)) (same? (equal? (map* string-downcase (car (or (parts-of url) '("")))) (map* string-downcase (car (or (parts-of there) '("" ))))))  (headers (if same? headers (without headers "authorization"))) (again? (memv status '(307 308))))
                 (if again? (loop there method headers body (- left 1)) (loop there (if (string=? method "HEAD") method "GET") (without headers "content-type") #f (- left 1))))))))))
;; what is at an address of another server that somebody else named: only from these hosts (as ALLOWED_HOST_LIST has them). => status, bytes; raises when it doesn't come in time
(def (fetch-outside url hosts seconds: (seconds 10) redirects?: (redirects? #t) verify?: (verify? #f)) ; without: what leads on is the answer
  (let* ((open #f) (late? #f) (close (lambda (x) (with-catch void (lambda () (cond ((Request? x) (Request-close x)) (else (using (s x : StreamSocket) (s.close)))))))) (keep! (lambda (x) (set! open x) (when late? (close x) (error "too late"))))
         (t (spawn (lambda () (with-catch (lambda (e) (cons #f e)) (lambda () (parameterize ((hosts-allowed hosts) (verified verify?)) (let-values (((status _ content) ((if redirects? ask ask-once) keep! url "GET" '(("User-Agent" . "Forgerbil")) #f))) (cons status (content)))))))))
         (a (thread-join! t seconds #f)))
    (set! late? #t) (when open (close open))
    (cond ((not a) (error "no answer in time" url)) ((not (car a)) (raise (cdr a))) (else (values (car a) (cdr a))))))
;; a question by other rules, in a thread of its own. until: (lambda () …), asked every second: stop? => status, headers, what the rules made of the answer
(def (ask-by rules url headers seconds until (method "GET") (body #f))
  (let* ((open #f) (late? #f) (close (lambda (x) (with-catch void (lambda () (cond ((Request? x) (Request-close x)) (else (using (s x : StreamSocket) (s.close)))))))) (keep! (lambda (x) (set! open x) (when late? (close x) (error "too late"))))
         (t (spawn (lambda () (with-catch (lambda (e) (cons 'failed e)) (lambda () (parameterize ((other-rules rules)) (let-values (((status answered content) (ask keep! url method headers body))) (list status answered (content)))))))))
         (end (+ (current-seconds) seconds)) (stop (lambda (words) (set! late? #t) (when open (close open)) (error words))))
    (let loop ()
      (let (a (thread-join! t 1 #f))
        (cond ((not a) (cond ((until) (stop "canceled")) ((> (current-seconds) end) (stop (string-append "no answer within " (number->string seconds) " seconds"))) (else (loop))))
              ((eq? (car a) 'failed) (when open (close open)) (raise (cdr a)))
              (else (close open) (values (car a) (cadr a) (caddr a))))))))
;; gives each part of an answer to take!: (lambda (bytes start end) …); raises when there is more than so much, or less than was said
(def (read-by-parts (reader : BufferedReader) length most take!)
  (when (and length (> length most)) (error "the answer is too large"))
  (let (buffer (make-u8vector 65536))
    (let loop ((n 0))
      (let (k (reader.read buffer 0 65536 0))
        (cond ((> k 0) (when (> (+ n k) most) (error "the answer is too large")) (take! buffer 0 k) (loop (+ n k)))
              ((and length (< n length)) (error "unexpected EOF")) (else n))))))
(def (map* f s) (f s))
(def (further url to)
  (let ((m (rx-find "^([A-Za-z]+:)(//[^/?#]*)([^?#]*)" url)) (to (car (string-split (string-append to "#") #\#))))
    (cond ((rx-find "^[A-Za-z][A-Za-z0-9+.-]*:" to) to) ((string-prefix? "//" to) (string-append (cadr m) to)) ((string-prefix? "/" to) (string-append (cadr m) (caddr m) to))
          ((string-prefix? "?" to) (string-append (cadr m) (caddr m) (cadddr m) to)) (else (string-append (cadr m) (caddr m) (let (p (rx-find "^.*/" (cadddr m))) (if p (car p) "/")) to)))))

;;; What a hook is sent: (url method headers bytes what-is-written-down)

(def (event-name kind)
  (case kind
    ((issue_assign issue_label issue_milestone) "issues") ((pull_request_assign pull_request_label pull_request_milestone pull_request_sync pull_request_review_request) "pull_request") ((pull_request_comment) "issue_comment")
    ((pull_request_review_approved) "pull_request_approved") ((pull_request_review_rejected) "pull_request_rejected") ((pull_request_review_comment) "pull_request_comment") (else (symbol->string kind))))
(def (our-headers h t kind body)
  (let* ((secret (string->utf8 (text (hash-ref h 'secret)))) (sign (lambda (f) (if (= 0 (u8vector-length secret)) "" (hex-encode (f secret body))))) (sha256 (sign hmac-sha256)) (id (hash-ref t 'uuid)) (event (event-name kind)) (type (symbol->string kind)))
    (append (append-all (map (lambda (who) (list (cons (string-append "X-" who "-Delivery") id) (cons (string-append "X-" who "-Event") event) (cons (string-append "X-" who "-Event-Type") type) (cons (string-append "X-" who "-Signature") sha256))) '("Forgejo" "Gitea" "Gogs")))
            (list (cons "X-Hub-Signature" (string-append "sha1=" (sign hmac-sha1))) (cons "X-Hub-Signature-256" (string-append "sha256=" sha256)) (cons "X-GitHub-Delivery" id) (cons "X-GitHub-Event" event) (cons "X-GitHub-Event-Type" type)))))
(def (request-for h t)
  (let* ((type (hash-ref h 'type)) (kind (string->symbol (hash-ref t 'event_type))) (payload (hash-ref t 'payload_content)) (url (text (hash-ref h 'url))) (method (text (hash-ref h 'http_method))) (json (cons "Content-Type" "application/json")))
    (cond
     ((member type '("forgejo" "gitea" "gogs"))
      (let* ((payload (if (and (string=? type "gitea") (memq kind '(create delete))) (let (p (parsed-payload payload)) (hash-put! p 'ref (short-ref (hash-ref p 'ref))) (go-json p)) payload)) (bytes (string->utf8 payload)) (ours (our-headers h t kind bytes)) (form (lambda () (string-append "payload=" (query-escape payload)))))
        (cond ((string=? method "GET") [(with-field url (form)) "GET" ours #f payload]) ((not (member method '("" "POST"))) (error "invalid http method" method))
              ((eqv? (hash-ref h 'content_type) 2) [url "POST" (cons (cons "Content-Type" "application/x-www-form-urlencoded") ours) (string->utf8 (form)) payload]) (else [url "POST" (cons json ours) bytes payload]))))
     ((if (string=? type "sourcehut_builds") (builds-message (parsed (text (hash-ref h 'meta))) kind (parsed-payload payload)) (message-for type (parsed (text (hash-ref h 'meta))) kind payload))
      => (lambda (m)
           (let* ((s (indented-json m 2)) (bytes (string->utf8 s)))
             (cond ((string=? type "matrix") [(string-append url "/" (nameless (base64-encode (sha256 (string->utf8 payload))))) "PUT" [json] bytes s])
                   (else [url (if (string=? method "") "POST" method) (cons json (if (member type '("packagist" "sourcehut_builds")) [] (our-headers h t kind bytes))) bytes s])))))
     (else (error "webhooks of this type aren't sent by this server yet" type)))))
(def (nameless s) (rx-replace* "=" (rx-replace* "/" (rx-replace* "\\+" s "-") "_") "")) ; base64 for addresses
(def (with-field url field)                 ; the query as Go writes it again: by name
  (let* ((parts (string-split (string-append (car (string-split (string-append url "#") #\#)) "?") #\?)) (fields (if (null? (cdr parts)) [] (filter (lambda (s) (not (or (string=? s "") (string-prefix? "payload=" s)))) (string-split (cadr parts) #\&))))
         (name (lambda (s) (car (string-split (string-append s "=") #\=)))))
    (string-append (car parts) "?" (joined (list-sort (lambda (a b) (string<? (name a) (name b))) (cons field fields)) "&"))))
(def (joined l between) (if (null? l) "" (string-concatenate (cons* (car l) (append-all (map (lambda (s) [between s]) (cdr l)))))))

;;; Sending one

(def (table-of headers)
  (let (t (make-hash-table-eq)) (for-each (lambda (h) (let* ((k (string->symbol (car h))) (had (hash-get t k))) (hash-put! t k (if had (string-append had "," (cdr h)) (cdr h))))) headers) t))
(def (redacted s) (cond ((string-prefix? "Bearer " s) "Bearer ******") ((string-prefix? "Basic " s) "Basic ******") (else "******")))
(def (why e) (let (s (if (Error? e) (call-with-output-string (lambda (out) (display (Error-message e) out) (for-each (lambda (x) (when (or (string? x) (symbol? x) (number? x)) (display " " out) (display x out))) (Error-irritants e)))) (call-with-output-string (cut display-exception e <>)))) (string-trim s)))
(def (deliver! id)
  (let* ((t (row "SELECT * FROM hook_task WHERE id = ?" id)) (h (and t (row "SELECT * FROM webhook WHERE id = ?" (hash-ref t 'hook_id)))))
    (when (and t (not (on? (hash-ref t 'is_delivered))))
      (run! "UPDATE hook_task SET is_delivered = 1 WHERE id = ?" id) ; before it is sent: whatever happens, never twice
      (when h
        (let* ((asked #f) (answered (vector "status" 0 "headers" (hash) "body" "")) (fine? #f) (said? #t)
               (failed (lambda (s) (set! answered (vector "status" 0 "headers" (hash) "body" s)))))
          (with-catch
           (lambda (e) (when (and (Error? e) (equal? (Error-message e) "unsupported webhook event")) (set! said? #f)) (failed (string-append "Delivery: " (why e)))) ; what a service isn't told of says nothing about how its webhook is
           (lambda ()
             (let* ((r (request-for h t)) (header (or (header-of h) (error "the header Authorization was sealed with another SECRET_KEY"))) (headers (caddr r)) (some? (not (string=? header ""))))
               (set! asked (vector "url" (car r) "http_method" (cadr r) "headers" (table-of (append headers (if some? (list (cons "Authorization" (redacted header))) []))) "body" (list-ref r 4)))
               (when (rx-find "[[:cntrl:]]" header) (error "the header Authorization can't be sent"))
               (when (and (on? (hash-ref h 'is_active)) (not (webhooks-off?)))
                 (let-values (((status headers body) (in-time (cut ask <> (car r) (cadr r) (append headers (if some? (list (cons "Authorization" header)) [])) (cadddr r)))))
                   (set! fine? (<= 200 status 299)) (set! answered (vector "status" status "headers" (table-of (map (lambda (p) (cons (proper-name (car p)) (cdr p))) headers)) "body" body)))))))
          (in-transaction
           (lambda ()
             (run! "UPDATE hook_task SET is_succeed = ?, delivered = ?, request_content = ?, response_content = ? WHERE id = ?" (if fine? 1 0) (nanoseconds) (if asked (go-json asked) "") (go-json answered) id)
             (when said? (run! "UPDATE webhook SET last_status = ?, updated_unix = ? WHERE id = ?" (if fine? 1 2) (current-seconds) (id-of h))))))))))
(def (proper-name s) (joined (map (lambda (w) (if (string=? w "") w (string-append (string-upcase (substring w 0 1)) (string-downcase (substring w 1 (string-length w)))))) (string-split s #\-)) "-"))
;; f: (keep!) => status headers (lambda () bytes). All of it, also reading the answer, has to be over in time
(def (in-time f)
  (let* ((open #f) (late? #f) (close (lambda (x) (with-catch void (lambda () (cond ((Request? x) (Request-close x)) (else (using (s x : StreamSocket) (s.close))))))))
         (keep! (lambda (x) (set! open x) (when late? (close x) (error "too late"))))
         (t (spawn (lambda () (with-catch (lambda (e) (cons 'failed e))
                                (lambda () (let-values (((status headers content) (f keep!))) (let (body (with-catch (lambda (e) (string-append "read body: " (why e))) (lambda () (text-of (content))))) [status headers body])))))))
         (a (thread-join! t (seconds-to-wait) #f)))
    (unless a (set! late? #t))
    (when open (close open))
    (cond ((not a) (error (string-append "no answer within " (number->string (seconds-to-wait)) " seconds"))) ((eq? (car a) 'failed) (raise (cdr a))) (else (values (car a) (cadr a) (caddr a))))))

;;; The queue: for each hook what waits for it, one after the other; four hooks at a time

(def queue (make-hash-table))               ; hook => its tasks, the newest first
(def order [])                              ; hooks that wait for a place, the first first
(def busy [])
(def queue-lock (make-mutex 'hooks))
(def (hooks-waiting) (with-lock queue-lock (lambda () (cons (length busy) (hash-fold (lambda (_ l n) (+ n (length l))) 0 queue))))) ; how many are being sent to, how much waits
(def places 4)
(def (send! hook id)
  (with-lock queue-lock (lambda () (hash-put! queue hook (cons id (hash-ref queue hook []))) (unless (or (memv hook busy) (memv hook order)) (set! order (append order [hook])))))
  (next!))
(def (next!)
  (let (hook (with-lock queue-lock (lambda () (and (pair? order) (< (length busy) places) (let (h (car order)) (set! order (cdr order)) (set! busy (cons h busy)) h)))))
    (when hook (spawn/name 'hook (lambda () (serve! hook))))))
(def (serve! hook)                          ; ten, then others get a turn
  (let loop ((n 10))
    (let (id (and (> n 0) (with-lock queue-lock (lambda () (let (l (reverse (hash-ref queue hook []))) (and (pair? l) (begin (hash-put! queue hook (reverse (cdr l))) (car l))))))))
      (when id (with-catch (lambda (e) (log-line "error: what is written down for webhook " hook " couldn't be sent: " (why e))) (lambda () (deliver! id))) (loop (- n 1)))))
  (with-lock queue-lock (lambda () (set! busy (filter (lambda (h) (not (eqv? h hook))) busy)) (if (null? (hash-ref queue hook [])) (hash-remove! queue hook) (set! order (append order [hook])))))
  (next!))

;; what is old goes, a few rows at a time (Forgejo's cron task cleanup_hook_task_table)
(def (cleanup!)
  (let* ((of (lambda (name default) (setting (string-append "cron.cleanup_hook_task_table." name) default))) (last-one (or (value "SELECT max(id) FROM hook_task") 0)))
    (if (string=? (of "CLEANUP_TYPE" "OlderThan") "PerWebhook")
      (let (keep (max 0 (or (string->number (of "NUMBER_TO_KEEP" "10")) 10)))
        (for-each (lambda (h) (let (at (value "SELECT delivered FROM hook_task WHERE hook_id = ? AND is_delivered = 1 ORDER BY delivered DESC LIMIT 1 OFFSET ?" (id-of h) keep)) (when at (run! "DELETE FROM hook_task WHERE hook_id = ? AND is_delivered = 1 AND delivered <= ?" (id-of h) at)) (thread-sleep! .01)))
                  (rows "SELECT id FROM webhook")))
      (let (before (* 1000000000 (- (now) (seconds-of (of "OLDER_THAN" "168h") 604800))))
        (let loop ((from (or (value "SELECT min(id) FROM hook_task") 0)))
          (when (<= from last-one) (run! "DELETE FROM hook_task WHERE id >= ? AND id < ? AND is_delivered = 1 AND delivered < ?" from (+ from 200) before) (thread-sleep! .01) (loop (+ from 200))))))))
(def (start-sending!)
  (on-task! send!)
  (let ((from (or (value "SELECT min(id) FROM hook_task") 0)) (last-one (or (value "SELECT max(id) FROM hook_task") 0)))
    (spawn/name 'hooks
      (lambda ()
        (with-catch (lambda (e) (log-line "error: what webhooks were still to be told couldn't be read: " (why e)))
          (lambda () (let loop ((from from)) (when (<= from last-one) (for-each (lambda (t) (send! (hash-ref t 'hook_id) (id-of t))) (rows "SELECT id, hook_id FROM hook_task WHERE id >= ? AND id < ? AND id <= ? AND is_delivered = 0 ORDER BY id" from (+ from 200) last-one)) (thread-sleep! .01) (loop (+ from 200))))))))))
