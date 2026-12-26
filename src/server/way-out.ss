;;; way-out.ss: by which proxy another server is asked (modules/proxy, services/webhook/deliver.go, golang.org/x/net/http/httpproxy): app.ini's
;;; [proxy] and [webhook] PROXY_URL, and HTTP_PROXY, HTTPS_PROXY and NO_PROXY of the environment, each where Forgejo looks at them. HTTP
;;; proxies and SOCKS5, with a name and password in the address, which no message, page or log ever has.
;;; A SECURITY BOUNDARY. Without a proxy a name is looked up here, all it leads to is held against the list of what is allowed, and the connection
;;; goes to exactly that. A proxy would look the name up again, and stand in the inner network. So it is given the ADDRESS that was looked at, and
;;; the name only when app.ini's list has that name itself. TLS is spoken with the other server through the tunnel, and its certificate has to be
;;; for the name. What is on this machine is asked directly: for the proxy "localhost" is another one.
(import "../text/lists" :std/error :std/io :std/string/misc :std/net/address :std/net/url :std/time/timeout (only-in :std/net/uri uri-decode) :std/encoding/base64 "../text/patterns" "settings" "glob")
(export #t)

;;; Addresses

(def (address-bytes s)                      ; "127.0.0.1" or "::1" => 4 or 16 bytes, #f when it isn't one. ::ffff:a.b.c.d is a.b.c.d
  (cond ((rx-find "^(0|[1-9][0-9]{0,2})\\.(0|[1-9][0-9]{0,2})\\.(0|[1-9][0-9]{0,2})\\.(0|[1-9][0-9]{0,2})$" s) => (lambda (m) (let (l (map string->number (cdr m))) (and (andmap (cut < <> 256) l) (list->u8vector l)))))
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
(def (addresses-of host)                    ; in a program of its own: here it would stop the whole server while nobody answers
  (cond ((address-bytes host) [host])
        ((rx-find "^[A-Za-z0-9_]([A-Za-z0-9_.-]*[A-Za-z0-9_.])?$" host)
         (let* ((port (open-process [path: "getent" arguments: ["ahosts" host] stderr-redirection: #f stdin-redirection: #f])) (out (read-line port #f)))
           (close-port port)
           (let loop ((l (string-split (if (string? out) out "") #\newline)) (found []))
             (if (null? l) (reverse found) (let (a (car (string-split (string-append (car l) " ") #\space))) (loop (cdr l) (if (and (address-bytes a) (not (member a found))) (cons a found) found)))))))
        (else [])))

(def (parts-of url)                         ; => host port, or #f
  (let (m (rx-find "^([Hh][Tt][Tt][Pp][Ss]?)://(?:[^/?#@]*@)?(\\[[0-9A-Fa-f:.]+\\]|[^/?#:@\\[\\]]+)(?::([0-9]{0,5}))?(?:[/?#].*)?$" url))
    (and m (not (or (rx-find "[\\s[:cntrl:]]" url) (string-index url #\\)))
         (let* ((host (caddr m)) (host (if (string-prefix? "[" host) (substring host 1 (- (string-length host) 1)) host)) (port (or (and (cadddr m) (string->number (cadddr m))) (if (string-ci=? (cadr m) "https") 443 80))))
           (and (<= 1 port 65535) (cons host port))))))

;;; Which way. who: hooks (webhooks), usual (what goes by [proxy]: other forges, LFS, issuers of tokens), git, environment (all else: what Go's
;;; own client asks, which never heard of [proxy]: captchas, known passwords, services people sign in with)

(defstruct way (scheme host port user password) final: #t print: (scheme))
(def (no-way) (error "the proxy's address can't be used: it has to be http://host:port or socks5://host:port"))
;; bare?: as in the environment, where "proxy:3128" is one too. => a way, or #f
(def (read-way s bare?)
  (let (m (rx-find "^([A-Za-z][A-Za-z0-9+.-]*)://(?:([^/?#]*)@)?(\\[[0-9A-Fa-f:.]+\\]|[A-Za-z0-9_][A-Za-z0-9_.-]*)(?::([0-9]{1,5}))?(?:[/?#].*)?$" s))
    (cond
     ((and bare? (not (rx-find "://" s))) (read-way (string-append "http://" s) #f))
     ((and m (assoc (string-downcase (cadr m)) '(("http" . 80) ("socks5" . 1080) ("socks5h" . 1080))))
      => (lambda (usual)
           (with-catch false
             (lambda ()
               (let* ((person (caddr m)) (n (and person (string-index person #\:))) (port (if (list-ref m 4) (string->number (list-ref m 4)) (cdr usual))) (host (cadddr m)))
                 (and (<= 1 port 65535)
                      (make-way (if (string=? (car usual) "http") 'http 'socks) (if (string-prefix? "[" host) (substring host 1 (- (string-length host) 1)) host) port
                                (and person (uri-decode (if n (substring person 0 n) person))) (if n (uri-decode (substring person (+ n 1) (string-length person))) ""))))))))
     (else #f))))
(def (known-way s (bare? #f)) (or (read-way (string-trim s) bare?) (no-way))) ; never past a proxy that somebody meant to be there

(def (way-for who url)                      ; => a way, or #f: directly
  (let ((all (setting "proxy.PROXY_URL" "")) (on? (setting-on? "proxy.PROXY_ENABLED" #f)) (hooks (if (eq? who 'hooks) (setting "webhook.PROXY_URL" "") "")))
    (cond ((not (parts-of url)) #f)
          ((not (string=? hooks "")) (if (meant? "webhook.PROXY_HOSTS" url) (known-way hooks) (from-environment url)))
          ((eq? who 'environment) (from-environment url))
          ((and on? (not (string=? all "")) (meant? "proxy.PROXY_HOSTS" url)) (known-way all))
          ((or on? (eq? who 'git)) (from-environment url)) ; git looks there itself, whatever [proxy] says
          (else #f))))
;; the patterns are for the host as it is in the address, with its port when that isn't the usual one
(def (meant? key url)
  (let* ((where (parts-of url)) (host (string-downcase (if (string-index (car where) #\:) (string-append "[" (car where) "]") (car where)))) (whole (string-append host ":" (number->string (cdr where))))
         (names (if (= (cdr where) (if (https-url? url) 443 80)) [host whole] [whole])))
    (ormap (lambda (s) (let (m (glob (string-downcase s))) (and m (ormap m names) #t))) (words-setting key ""))))
(def (https-url? url) (string-prefix? "https:" (string-downcase url)))
(def (variable name) (let (v (getenv name "")) (if (string=? v "") (getenv (string-downcase name) "") v)))
(def (from-environment url)
  (let ((where (parts-of url)) (s (variable (if (https-url? url) "HTTPS_PROXY" "HTTP_PROXY"))))
    (if (or (string=? s "") (left-alone? (string-downcase (car where)) (cdr where) (variable "NO_PROXY"))) #f (known-way s #t))))
;; l: "*", addresses, networks, names (with all below them), ".name" or "*.name" (only those), each with or without a port
(def (left-alone? host port l)
  (let (b (address-bytes host))
    (or (string=? host "localhost") (and b (in-one-of? b loopback) #t)
        (ormap (lambda (s)
                 (let* ((s (string-downcase (string-trim s))) (net (rx-find "^([0-9a-f.:]+)/([0-9]{1,3})$" s)) (ported (and (not (address-bytes s)) (rx-find "^(?:\\[([^\\]]*)\\]|([^:]*)):([0-9]+)$" s)))
                        (name (if ported (or (cadr ported) (caddr ported)) s)) (right? (or (not ported) (eqv? (string->number (cadddr ported)) port))) (one (address-bytes name)))
                   (cond ((string=? s "*") #t) ((string=? name "") #f)
                         (net (let (n (address-bytes* (cadr net))) (and b n (in-one-of? b [(cons n (string->number (caddr net)))]) #t)))
                         (one (and b right? (equal? one b)))
                         (else (let* ((name (if (string-prefix? "*." name) (substring name 1 (string-length name)) name)) (below? (string-prefix? "." name)))
                                 (and (not b) right? (or (string-suffix? (if below? name (string-append "." name)) host) (and (not below?) (string=? name host)))))))))
               (string-split l #\,)))))

;;; What a proxy may be told. l: a list as ALLOWED_HOST_LIST has it

(def (about-addresses? s) (or (member s '("external" "private" "loopback")) (rx-find "^[0-9a-f.:*?]+(/[0-9]{1,3})?$" s))) ; "*" too: whoever is afraid of being wrong takes it for one
(def (host-name? s) (and (not (address-bytes s)) (rx-find "^[A-Za-z0-9_]([A-Za-z0-9_.-]*[A-Za-z0-9_.])?$" s) #t))
;; does the list name this host itself, not only what is at its address
(def (named-in? host l)
  (and (host-name? host)
       (ormap (lambda (s) (and (not (member s '("external" "private" "loopback"))) (not (rx-find "^[0-9a-f.:]+/[0-9]{1,3}$" s)) (let (m (glob s)) (and m (m (string-downcase host)) #t)))) l)))
(def here (append loopback (nets "0.0.0.0/8" "::/128")))
;; found: what a name leads to here, maybe nothing
(def (way-past who url found) (and (not (ormap (lambda (a) (let (b (address-bytes a)) (and b (in-one-of? b here)))) found)) (way-for who url)))

;;; Going there. keep!: gets each connection, to close it when time is up. to: a name, or an address

(def (endpoint-of a port) (string->address (string-append (if (string-index a #\:) (string-append "inet6:" a) (string-append "inet4:" a)) ":" (number->string port))))
(def (close-quietly s) (with-catch void (lambda () (using (s s : StreamSocket) (s.close)))))
(def (to-proxy w keep!)
  (let* ((port (way-port w))
         (sock (let loop ((l (addresses-of (way-host w)))) (and (pair? l) (or (with-catch false (lambda () (tcp-connect (endpoint-of (car l) port)))) (loop (cdr l)))))))
    (unless sock (error "the proxy can't be reached"))
    (keep! sock) sock))
(def (tunnel w keep! to port)
  (let (sock (to-proxy w keep!))
    (with-catch (lambda (e) (close-quietly sock) (raise e))
      (lambda ()
        (using (s sock : StreamSocket)
          (s.set-input-timeout! (IOTimeout 30)) (s.set-output-timeout! (IOTimeout 30))
          (if (eq? (way-scheme w) 'http) (by-connect w sock to port) (by-socks w sock to port))
          (s.set-input-timeout! !NoTimeout) (s.set-output-timeout! !NoTimeout))
        sock))))
(def (say! sock bytes) (using ((s sock : StreamSocket) (w (s.writer) : Writer)) (w.write bytes) (void)))
(def (hear sock n)                          ; exactly so many bytes, and none after them: those are the other server's
  (let (b (make-u8vector n 0))
    (when (> n 0) (using ((s sock : StreamSocket) (r (s.reader) : Reader)) (r.read b 0 n n)))
    b))
(def (person-header w) (if (way-user w) [(cons "Proxy-Authorization" (string-append "Basic " (base64-encode (string->utf8 (string-append (way-user w) ":" (way-password w))))))] []))
(def (by-connect w sock to port)
  (let (where (string-append (if (string-index to #\:) (string-append "[" to "]") to) ":" (number->string port)))
    (say! sock (string->utf8 (string-append "CONNECT " where " HTTP/1.1\r\nHost: " where "\r\nUser-Agent: Forgerbil\r\n" (string-concatenate (map (lambda (h) (string-append (car h) ": " (cdr h) "\r\n")) (person-header w))) "\r\n")))
    (let loop ((l []) (n 0) (ends 0))         ; ends: how much of the empty line is there
      (cond
       ((= ends 4)
        (let* ((head (list->string (map integer->char (reverse l)))) (m (rx-find "^HTTP/1\\.[01] ([0-9]{3})" head)))
          (cond ((not m) (error "the proxy doesn't answer as one")) ((string-prefix? "2" (cadr m)) (void)) ((string=? (cadr m) "407") (error "the proxy asks for another name and password"))
                (else (error (string-append "the proxy doesn't let this through (" (cadr m) ")"))))))
       ((> n 16384) (error "the proxy doesn't answer as one"))
       (else (let (c (u8vector-ref (hear sock 1) 0)) (loop (cons c l) (+ n 1) (cond ((= c (if (even? ends) 13 10)) (+ ends 1)) ((= c 13) 1) (else 0)))))))))
(def (by-socks w sock to port)
  (let* ((counted (lambda (s) (let (b (string->utf8 s)) (unless (<= 1 (u8vector-length b) 255) (error "this can't be said to the proxy: it is too long or empty")) (u8vector-append (u8vector (u8vector-length b)) b)))) (address (address-bytes to)))
    (say! sock (if (way-user w) (u8vector 5 2 0 2) (u8vector 5 1 0)))
    (let (b (hear sock 2))
      (unless (= (u8vector-ref b 0) 5) (error "the proxy doesn't answer as one"))
      (case (u8vector-ref b 1)
        ((0) (void))
        ((2) (unless (way-user w) (error "the proxy asks for another name and password"))
             (say! sock (u8vector-append (u8vector 1) (counted (way-user w)) (counted (way-password w))))
             (unless (= 0 (u8vector-ref (hear sock 2) 1)) (error "the proxy asks for another name and password")))
        (else (error "the proxy asks for another name and password"))))
    (say! sock (u8vector-append (u8vector 5 1 0) (if address (u8vector-append (u8vector (if (= (u8vector-length address) 4) 1 4)) address) (u8vector-append (u8vector 3) (counted to))) (u8vector (quotient port 256) (remainder port 256))))
    (let (b (hear sock 4))
      (unless (= (u8vector-ref b 0) 5) (error "the proxy doesn't answer as one"))
      (unless (= (u8vector-ref b 1) 0) (error (string-append "the proxy doesn't let this through (" (number->string (u8vector-ref b 1)) ")")))
      (hear sock (+ 2 (case (u8vector-ref b 3) ((1) 4) ((4) 16) ((3) (u8vector-ref (hear sock 1) 0)) (else (error "the proxy doesn't answer as one"))))) (void))))
;; to: names and addresses that may be asked. The name when there is one, else each address until one answers, IPv4 first: a proxy surely has that
(def (name-among to) (find (lambda (a) (not (address-bytes a))) to))
(def (tunnel-to w keep! to port)
  (let (name (name-among to))
    (if name (tunnel w keep! name port)
      (let loop ((l (let-values (((six four) (partition (lambda (a) (string-index a #\:)) to))) (append four six))))
        (cond ((null? l) (error "no such host")) ((null? (cdr l)) (tunnel w keep! (car l) port)) (else (or (with-catch false (lambda () (tunnel w keep! (car l) port))) (loop (cdr l)))))))))
;; for http-request: => the URL, what to put in http-connect, the headers. A proxy is asked for http:// itself, as all do, when it can't lead
;; elsewhere than to what was looked at; else there is a tunnel for that too
(def (through w url to headers keep!)
  (using (u (as-url url) : URL)
    (let* ((where (parts-of url)) (whole? (and (eq? (way-scheme w) 'http) (string=? u.proto "http") (or (name-among to) (address-bytes (car where))) #t)))
      (when (DNSAddress? u.address) (using (d u.address : DNSAddress) (set! d.resolved [(endpoint-of "0.0.0.0" (cdr where))]))) ; so nobody looks it up here
      (when whole? (set! u.path (string-append "http://" u.host u.path)))
      (values u (lambda (_) (if whole? (to-proxy w keep!) (tunnel-to w keep! to (cdr where))))
              (if whole? (append (filter (lambda (h) (not (string-ci=? (car h) "proxy-authorization"))) headers) (person-header w)) headers)))))

;;; For git, which can be told of a proxy but not to which address it shall lead: a proxy of our own, on this machine and for as long as f takes,
;;; that leads to the one server only. So git never learns the real one's password either. f: (address-for-git why) …; (why) => what went wrong, or #f

(def (with-relay w host port to f)
  (let* ((server (tcp-listen (string->address "inet4:127.0.0.1:0") backlog: 16)) (lock (make-mutex 'relay)) (open []) (over? #f) (fault #f)
         (keep! (lambda (s) (unless (with-lock lock (lambda () (and (not over?) (< (length open) 64) (begin (set! open (cons s open)) #t)))) (close-quietly s) (error "too late"))))
         (drop! (lambda (s) (close-quietly s) (with-lock lock (lambda () (set! open (filter (lambda (x) (not (eq? x s))) open)))))))
    (using (server server : ServerSocket)
      (unwind-protect
        (begin
          (spawn/name 'relay
            (lambda ()
              (with-catch void
                (lambda ()
                  (let loop ()
                    (let (sock (server.accept))
                      (spawn/name 'relay
                        (lambda ()
                          (let (away #f)
                            (with-catch (lambda (e) (when (and (not away) (Error? e)) (set! fault (Error-message e))))
                              (lambda ()
                                (keep! sock)
                                (when (asked-for? sock host port)
                                  (set! away (with-catch (lambda (e) (with-catch void (lambda () (say! sock (u8vector 5 1 0 1 0 0 0 0 0 0)))) (raise e)) (lambda () (tunnel-to w keep! to port))))
                                  (say! sock (u8vector 5 0 0 1 0 0 0 0 0 0))
                                  (let (back (spawn (lambda () (with-catch void (lambda () (pour sock away))) (close-quietly away))))
                                    (with-catch void (lambda () (pour away sock))) (close-quietly sock) (thread-join! back)))))
                            (drop! sock) (when away (drop! away)))))
                      (loop)))))))
          (f (string-append "socks5h://127.0.0.1:" (number->string (InetAddress-port (server.address)))) (lambda () fault)))
        (with-catch void (lambda () (server.close)))
        (for-each close-quietly (with-lock lock (lambda () (set! over? #t) open)))))))
;; hears what git's libcurl asks by SOCKS5: it has to be the one server
(def (asked-for? sock host port)
  (using (s sock : StreamSocket) (s.set-input-timeout! (IOTimeout 30)))
  (let (b (hear sock 2))
    (and (= (u8vector-ref b 0) 5)
         (begin
           (hear sock (u8vector-ref b 1)) (say! sock (u8vector 5 0))
           (let* ((b (hear sock 4)) (kind (u8vector-ref b 3)) (named (case kind ((1) (hear sock 4)) ((4) (hear sock 16)) ((3) (hear sock (u8vector-ref (hear sock 1) 0))) (else #f))) (n (and named (hear sock 2)))
                  (ours (address-bytes host)) (ours (if (and ours (= kind 4) (= (u8vector-length ours) 4)) (six-bytes host) ours))
                  (right? (and named (= (u8vector-ref b 1) 1) (= port (+ (* 256 (u8vector-ref n 0)) (u8vector-ref n 1))) (if (= kind 3) (string-ci=? (bytes->latin named) host) (equal? named ours)))))
             (using (s sock : StreamSocket) (s.set-input-timeout! !NoTimeout))
             (unless right? (say! sock (u8vector 5 2 0 1 0 0 0 0 0 0)))
             right?)))))
(def (bytes->latin b) (list->string (map integer->char (u8vector->list b))))
(def (pour from to)
  (using ((from from : StreamSocket) (to to : StreamSocket) (r (from.reader) : Reader) (w (to.writer) : Writer))
    (let (b (make-u8vector 65536))
      (let loop () (let (n (r.read b 0 65536 0)) (when (> n 0) (w.write b 0 n) (loop)))))))

;;; Said at the start: a proxy's address that can't be used. Never the address itself: it may have a password

(def (proxy-words)
  (filter-map (lambda (p) (let (s (string-trim (setting (car p) ""))) (and (cdr p) (not (string=? s "")) (not (read-way s #f)) (string-append (car p) " can't be used: it has to be http://host:port or socks5://host:port; what should go by it isn't asked"))))
              [(cons "proxy.PROXY_URL" (setting-on? "proxy.PROXY_ENABLED" #f)) '("webhook.PROXY_URL" . #t)]))
