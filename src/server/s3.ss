;;; s3.ss: a client of Amazon's S3 and of what speaks like it (MinIO, Ceph, Garage …): as much of it as it takes to keep files there.
;;; Requests are signed with version 4 of its signature, over the bytes they carry too. Files are sent and read piece by piece, large ones
;;; in several parts. Nothing here knows Forgejo.
(import :std/error :std/io :std/string/misc "../text/patterns" :std/net/address :std/net/ssl :std/time/timeout :std/crypto/digest :std/crypto/hmac :std/encoding/hex :std/encoding/base64
        (only-in :std/net/http/common/ioutil read-status-line! read-headers!) (only-in :std/net/http/common/chunked open-chunked-reader))
(export new-s3 s3-ready! s3-size s3-get s3-put! s3-delete! s3-names s3-link s3-fault? s3-fault-status s3-fault-words s3-place signed-with uri-escaped stamp)

;; region: found out when it isn't said. virtual?: the bucket is a part of the host's name
(defstruct s3 (host port tls? unchecked? virtual? bucket id secret token region said?) final: #t)
(defstruct s3-fault (status code words) final: #t) ; status 0: there was no answer
(def (fault! status code . words) (raise (make-s3-fault status code (string-concatenate words))))
(def (s3-place s) (string-append (s3-host s) "/" (s3-bucket s)))

;; endpoint: "host" or "host:port". lookup: auto, dns or path
(def (new-s3 endpoint bucket id secret token: (token "") region: (region "") lookup: (lookup "auto") tls?: (tls? #f) unchecked?: (unchecked? #f))
  (let* ((m (or (rx-find "^(\\[[0-9A-Fa-f:.]+\\]|[A-Za-z0-9._-]+)(?::([0-9]{1,5}))?$" endpoint) (fault! 0 "" "this is no host: " endpoint)))
         (port (if (caddr m) (string->number (caddr m)) (if tls? 443 80))) (host (string-downcase (cadr m))) (region* (if (string=? region "") "us-east-1" region))
         (big? (rx-find "(?:^|\\.)amazonaws\\.com(?:\\.cn)?$|(?:^|\\.)storage\\.googleapis\\.com$|\\.aliyuncs\\.com$" host)))
    (unless (rx-find "^[A-Za-z0-9][A-Za-z0-9._-]{1,254}$" bucket) (fault! 0 "" "this is no bucket's name: " bucket))
    (make-s3 host port tls? unchecked? (cond ((string=? lookup "dns") #t) ((string=? lookup "path") #f) (else (and big? (not (and tls? (string-index bucket #\.))) #t))) bucket id secret token region* (not (string=? region "")))))
;; Amazon's own endpoint without a region leads to that of the bucket
(def (host-of s) (let (h (if (string=? (s3-host s) "s3.amazonaws.com") (string-append "s3." (s3-region s) ".amazonaws.com") (s3-host s))) (if (s3-virtual? s) (string-append (s3-bucket s) "." h) h)))
(def (host-said s) (if (= (s3-port s) (if (s3-tls? s) 443 80)) (host-of s) (string-append (host-of s) ":" (number->string (s3-port s)))))

;;; Signatures (AWS Signature Version 4)

(def (uri-escaped text (slash? #f))         ; all but A-Z a-z 0-9 - . _ ~, and "/" when slash?
  (let (out (open-output-string))
    (for-each (lambda (b) (let (c (integer->char b)) (if (or (<= 65 b 90) (<= 97 b 122) (<= 48 b 57) (memv c '(#\- #\. #\_ #\~)) (and slash? (char=? c #\/))) (write-char c out)
                                                       (begin (write-char #\% out) (when (< b 16) (write-char #\0 out)) (display (string-upcase (number->string b 16)) out)))))
              (u8vector->list (string->utf8 text)))
    (get-output-string out)))
(def (query-text l) (string-join (map (lambda (p) (string-append (car p) "=" (cdr p))) (list-sort (lambda (a b) (string<? (car a) (car b))) (map (lambda (p) (cons (uri-escaped (car p)) (uri-escaped (cdr p)))) l))) "&"))
(def (sha-text b) (hex-encode (sha256 b)))
(def (two n) (if (< n 10) (string-append "0" (number->string n)) (number->string n)))
(def (stamp seconds)                        ; 20261224T081500Z
  (let* ((s (inexact->exact (floor seconds))) (days (quotient s 86400)) (r (remainder s 86400)) (z (+ days 719468)) (era (quotient z 146097)) (doe (- z (* era 146097)))
         (yoe (quotient (- doe (quotient doe 1460) (- (quotient doe 36524)) (quotient doe 146096)) 365)) (doy (- doe (- (+ (* 365 yoe) (quotient yoe 4)) (quotient yoe 100)))) (mp (quotient (+ (* 5 doy) 2) 153))
         (d (+ 1 (- doy (quotient (+ (* 153 mp) 2) 5)))) (m (if (< mp 10) (+ mp 3) (- mp 9))) (y (+ yoe (* era 400) (if (<= m 2) 1 0))))
    (string-append (number->string y) (two m) (two d) "T" (two (quotient r 3600)) (two (quotient (remainder r 3600) 60)) (two (remainder r 60)) "Z")))
(def (now) (stamp (time->seconds (current-time))))
;; headers: ((name-in-small-letters . value) …), all of them signed. => the credential's scope, the signed names, the signature
(def (signed-with id secret region at method path query headers payload)
  (let* ((day (substring at 0 8)) (scope (string-append day "/" region "/s3/aws4_request")) (l (list-sort (lambda (a b) (string<? (car a) (car b))) headers)) (names (string-join (map car l) ";"))
         (asked (string-append method "\n" path "\n" query "\n" (string-concatenate (map (lambda (h) (string-append (car h) ":" (string-trim (cdr h)) "\n")) l)) "\n" names "\n" payload))
         (step (lambda (key text) (hmac-sha256 key (string->utf8 text)))) (key (step (step (step (step (string->utf8 (string-append "AWS4" secret)) day) region) "s3") "aws4_request")))
    (values scope names (hex-encode (step key (string-append "AWS4-HMAC-SHA256\n" at "\n" scope "\n" (sha-text (string->utf8 asked))))))))
(def (path-of s key) (string-append "/" (if (s3-virtual? s) "" (string-append (uri-escaped (s3-bucket s)) (if key "/" ""))) (if key (uri-escaped key #t) "")))

;; an address that gives who has it the object, for so many seconds. more: what the answer's headers shall say, ("response-content-type" . "…")
(def (s3-link s key seconds more)
  (let* ((at (now)) (region (s3-region s)) (path (path-of s key))
         (l (append more [(cons "X-Amz-Algorithm" "AWS4-HMAC-SHA256") (cons "X-Amz-Credential" (string-append (s3-id s) "/" (substring at 0 8) "/" region "/s3/aws4_request")) (cons "X-Amz-Date" at) (cons "X-Amz-Expires" (number->string seconds)) (cons "X-Amz-SignedHeaders" "host")]
              (if (string=? (s3-token s) "") [] [(cons "X-Amz-Security-Token" (s3-token s))]))) (query (query-text l)))
    (let-values (((_ __ signature) (signed-with (s3-id s) (s3-secret s) region at "GET" path query [(cons "host" (host-said s))] "UNSIGNED-PAYLOAD")))
      (string-append (if (s3-tls? s) "https://" "http://") (host-said s) path "?" query "&X-Amz-Signature=" signature))))

;;; One request on one connection

(def silent 60)                             ; seconds without a byte: given up
(def known (make-hash-table-string)) (def known-lock (make-mutex 's3-names)) ; host => (until . addresses): the system's own lookup would stop the whole server
(def most-addresses 4)
(def (addresses-of host)                    ; "127.0.0.1", "::1" …, in the system's order, but one that answered lately comes first
  (cond
   ((rx-find "^\\[(.*)\\]$" host) => (lambda (m) [(cadr m)])) ((rx-find "^[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+$" host) [host])
   (else
    (let ((had (with-lock known-lock (lambda () (hash-get known host)))) (at (time->seconds (current-time))))
      (if (and had (> (car had) at)) (cdr had)
        (let* ((port (open-process [path: "getent" arguments: ["ahosts" host] stderr-redirection: #f stdin-redirection: #f]))
               (lines (unwind-protect (let (l (read-line port #f)) (process-status port) (if (string? l) (string-split l #\newline) [])) (close-port port)))
               (l (foldl (lambda (line l) (let (m (rx-find "^([0-9A-Fa-f:.]+)\\s" line)) (if (and m (not (member (cadr m) l)) (< (length l) most-addresses)) (append l [(cadr m)]) l))) [] lines)))
          (when (null? l) (fault! 0 "" "nothing is known of the host " host))
          (with-lock known-lock (lambda () (hash-put! known host (cons (+ at 60) l)))) l))))))
(def (inet a port) (string->address (string-append (if (string-index a #\:) "inet6:" "inet4:") a ":" (number->string port)))) ; Gerbil wants no brackets around IPv6
;; a name may have an address where nobody listens (localhost is ::1 first): the next one is tried
(def (connected host port)
  (let (all (addresses-of host))
    (let loop ((l all))
      (let (sock (if (null? (cdr l)) (tcp-connect (inet (car l) port) (IOTimeout 15)) (with-catch false (lambda () (tcp-connect (inet (car l) port) (IOTimeout 15))))))
        (cond ((not sock) (loop (cdr l)))
              ((eq? l all) sock)
              (else (with-lock known-lock (lambda () (let (had (hash-get known host)) (when had (hash-put! known host (cons (car had) (cons (car l) (remove (cut equal? <> (car l)) all)))))))) sock))))))

(defstruct body (size sha md5 give) final: #t) ; what a request carries. give: (lambda (take) …), take: (lambda (buffer how-many) …)
(def (bytes-body b) (make-body (u8vector-length b) (sha-text b) (base64-encode (md5 b)) (lambda (take) (take b (u8vector-length b)))))
(def nothing (bytes-body (u8vector)))
(def (each-piece path from count take)      ; of a file
  (let ((port (open-input-file path)) (buffer (make-u8vector 65536)))
    (unwind-protect
      (begin
        (unless (zero? from) (input-port-byte-position port from))
        (let loop ((left count)) (when (> left 0) (let (n (read-subu8vector buffer 0 (min left 65536) port)) (if (zero? n) (error "a file ended early" path) (begin (take buffer n) (loop (- left n))))))))
      (close-port port))))
(def (file-body path from count sha md5?)   ; sha: of just these bytes, or #f: they are read twice then
  (let* ((s (and (not sha) (Digest::sha256))) (m (and md5? (Digest::md5))))
    (when (or s m) (each-piece path from count (lambda (b n) (when s (digest-update! s b 0 n)) (when m (digest-update! m b 0 n)))))
    (make-body count (or sha (hex-encode (digest-final! s))) (and m (base64-encode (digest-final! m))) (lambda (take) (each-piece path from count take)))))

;; use: (lambda (status headers reader) …), called while the connection is open; reader: of what the answer holds
(def (ask s method key query headers body use)
  (let* ((at (now)) (path (path-of s key)) (q (query-text query)) (host (host-said s))
         (l (append [(cons "host" host) (cons "x-amz-content-sha256" (body-sha body)) (cons "x-amz-date" at)] (if (string=? (s3-token s) "") [] [(cons "x-amz-security-token" (s3-token s))]) headers))
         (head (let-values (((scope names signature) (signed-with (s3-id s) (s3-secret s) (s3-region s) at method path q l (body-sha body))))
                 (string-append method " " path (if (string=? q "") "" (string-append "?" q)) " HTTP/1.1\r\n" (string-concatenate (map (lambda (h) (string-append (car h) ": " (cdr h) "\r\n")) l))
                   "authorization: AWS4-HMAC-SHA256 Credential=" (s3-id s) "/" scope ", SignedHeaders=" names ", Signature=" signature "\r\n"
                   (if (member method '("PUT" "POST")) (string-append "content-length: " (number->string (body-size body)) "\r\n") "") "user-agent: Forgerbil\r\nconnection: close\r\n\r\n")))
         (plain (connected (host-of s) (s3-port s)))
         (sock (if (not (s3-tls? s)) plain
                 (with-catch (lambda (e) (with-catch void (lambda () (using (p plain : StreamSocket) (p.close)))) (raise e))
                   (lambda () (ssl-client-upgrade plain timeout: (IOTimeout 15) context: (if (s3-unchecked? s) (insecure-client-ssl-context) (default-client-ssl-context)) host: (host-of s)))))))
    (using (sock sock : StreamSocket)
      (unwind-protect
        (begin
          (sock.set-input-timeout! (IOTimeout silent)) (sock.set-output-timeout! (IOTimeout silent))
          (using ((writer (sock.writer) : Writer) (reader (open-buffered-reader (sock.reader)) : BufferedReader))
            ;; who refuses what is sent may say so and hang up before all of it has come
            (let (broken (with-catch identity (lambda () (let (b (string->utf8 head)) (writer.write b 0 (u8vector-length b))) ((body-give body) (lambda (b n) (writer.write b 0 n))) #f)))
              (let loop ()
                (let*-values (((status _) (with-catch (lambda (e) (raise (or broken e))) (lambda () (read-status-line! reader (box 1024))))) ((l) (read-headers! reader (box 65536))))
                  (if (< status 200) (loop)
                    (let* ((of (lambda (name) (let (h (find (lambda (h) (string=? (string-downcase (car h)) name)) l)) (and h (string-trim (cdr h)))))) (size (string->number (or (of "content-length") ""))))
                      (when (and broken (< status 300)) (raise broken))
                      (use status of
                        (cond ((or (string=? method "HEAD") (memv status '(204 304)) (eqv? size 0)) #f) ((string-ci=? (or (of "transfer-encoding") "") "chunked") (open-chunked-reader reader)) (size (reader.delimit size)) (else reader))))))))))
        (with-catch void (lambda () (sock.close)))))))
(def most-words 4194304)                    ; of an answer that is read whole: a list of a thousand names is far less
(def (all-of reader)
  (if (not reader) (u8vector)
    (using (r reader : Reader)
      (let ((out (open-output-u8vector)) (b (make-u8vector 16384)))
        (let loop ((sum 0)) (let (n (r.read b 0 16384 0)) (when (> (+ sum n) most-words) (fault! 0 "" "an answer has no end")) (if (zero? n) (get-output-u8vector out) (begin (write-subu8vector b 0 n out) (loop (+ sum n))))))))))
(def (words-of b) (with-catch (lambda (_) "") (lambda () (utf8->string b))))
(def (said xml name) (let (m (rx-find (string-append "<" name ">([^<]*)</" name ">") xml)) (and m (unescaped (cadr m)))))
(def (unescaped s) (if (string-index s #\&) (foldl (lambda (p s) (rx-replace* (car p) s (cdr p))) s '(("&lt;" . "<") ("&gt;" . ">") ("&quot;" . "\"") ("&#34;" . "\"") ("&apos;" . "'") ("&#39;" . "'") ("&amp;" . "&"))) s))

;; good: the statuses that aren't faults. use is given (status header reader). What failed on the way or by the other's fault is tried again,
;; as long as nothing was used of an answer: everything asked here can be asked twice
(def (surely s method key query headers body good use)
  (let again ((times 1) (moved? #f))
    (let (what
          (let/cc over
            (let* ((used? #f)
                   (v (with-catch
                       (lambda (e) (if (or used? (s3-fault? e)) (raise e) (over (cons 'fault (make-s3-fault 0 "" (string-append (s3-place s) " can't be reached: " (if (Error? e) (Error-message e) (call-with-output-string (cut display-exception e <>)))))))))
                       (lambda ()
                         (ask s method key query headers body
                           (lambda (status of reader)
                             (if (memv status good) (begin (set! used? #t) (use status of reader))
                               (let* ((xml (words-of (all-of reader))) (code (or (said xml "Code") "")) (region (or (of "x-amz-bucket-region") (said xml "Region"))))
                                 (over (if (and region (not moved?) (not (s3-said? s)) (not (string=? region (s3-region s))) (rx-find "^[A-Za-z0-9_-]{1,64}$" region)) (cons 'region region)
                                         (cons 'fault (make-s3-fault status code (string-append (s3-place s) " says " (number->string status) (if (string=? code "") "" (string-append " " code)) (let (m (said xml "Message")) (if m (string-append ": " m) ""))))))))))))))) 
              (cons 'done v))))
      (case (car what)
        ((done) (cdr what))
        ((region) (s3-region-set! s (cdr what)) (again times #t))
        (else
         (let (status (s3-fault-status (cdr what)))
           (if (and (< times 3) (or (= status 0) (= status 429) (>= status 500))) (begin (thread-sleep! (* times times 0.4)) (again (+ times 1) moved?)) (raise (cdr what)))))))))
(def (none . _) #f)

;;; What is asked

;; the first request of all: is this the right address, key and region; the bucket is made when it isn't there
(def (s3-ready! s)
  (surely s "GET" #f '(("versioning" . "")) [] nothing '(200 301 307 401 403 404 405 501) none) ; 400: something in our settings is wrong
  (unless (surely s "HEAD" #f [] [] nothing '(200 404) (lambda (status _ __) (= status 200)))
    (with-catch
     (lambda (e) (unless (and (s3-fault? e) (member (s3-fault-code e) '("BucketAlreadyOwnedByYou"))) (raise e)))
     (lambda ()
       (surely s "PUT" #f [] [] (if (string=? (s3-region s) "us-east-1") nothing (bytes-body (string->utf8 (string-append "<CreateBucketConfiguration xmlns=\"http://s3.amazonaws.com/doc/2006-03-01/\"><LocationConstraint>" (s3-region s) "</LocationConstraint></CreateBucketConfiguration>"))))
         '(200) none)))))
(def (s3-size s key)                        ; => how many bytes, or #f: it isn't there
  (surely s "HEAD" key [] [] nothing '(200 404) (lambda (status of _) (and (= status 200) (or (string->number (or (of "content-length") "")) (fault! 0 "" (s3-place s) " doesn't say how large " key " is"))))))
;; so many bytes from there on. use: (lambda (total reader) …); total: of the whole object. => what use gave, or #f: it isn't there or ends before
(def (s3-get s key from count use)
  (surely s "GET" key [] [(cons "range" (string-append "bytes=" (number->string from) "-" (number->string (+ from count -1))))] nothing '(200 206 404 416)
    (lambda (status of reader)
      (case status
        ((206) (use (let (m (rx-find "/([0-9]{1,18})$" (or (of "content-range") ""))) (if m (string->number (cadr m)) (fault! 0 "" (s3-place s) " doesn't say how large " key " is"))) reader))
        ((200) (when (> from 0) (fault! 0 "" (s3-place s) " doesn't give parts of objects")) (use (string->number (or (of "content-length") "0")) reader))
        (else #f)))))
(def (s3-delete! s key) (surely s "DELETE" key [] [] nothing '(200 202 204 404) none))
(def (s3-names s prefix)                    ; => all that begin so. A list that is cut short is a fault, never taken for all there is
  (let loop ((token #f) (out []))
    (let* ((xml (surely s "GET" #f (append [(cons "list-type" "2") (cons "prefix" prefix)] (if token [(cons "continuation-token" token)] [])) [] nothing '(200) (lambda (_ __ reader) (words-of (all-of reader)))))
           (out (append (reverse (map (lambda (m) (unescaped (substring xml (caadr m) (cdadr m)))) (rx-all "<Key>([^<]*)</Key>" xml))) out)) (next (and (equal? (said xml "IsTruncated") "true") (said xml "NextContinuationToken"))))
      (cond ((not (equal? (said xml "IsTruncated") "true")) (reverse out)) ((or (not next) (string=? next "") (equal? next token)) (fault! 0 "" (s3-place s) " doesn't say how its list goes on")) (else (loop next out))))))

;; a file, whole or not at all. sha: its sha256 in hexadecimal, when it is known
(def part-size 16777216)
(def stream-type '("content-type" . "application/octet-stream"))
(def (sum-header md5? body) (if md5? [(cons "content-md5" (body-md5 body))] []))
(def (s3-put! s key path sha: (sha #f) md5?: (md5? #f))
  (let (size (file-info-size (file-info path)))
    (if (< size part-size) (let (body (file-body path 0 size sha md5?)) (surely s "PUT" key [] (cons stream-type (sum-header md5? body)) body '(200) none))
      (put-in-parts! s key path size md5?))))
(def (put-in-parts! s key path size md5?)
  (let* ((xml (lambda (_ __ reader) (words-of (all-of reader)))) (id (or (said (surely s "POST" key '(("uploads" . "")) [stream-type] nothing '(200) xml) "UploadId") (fault! 0 "" (s3-place s) " doesn't begin an upload")))
         (each (max part-size (* 1048576 (+ 1 (quotient size (* 9999 1048576)))))) (done? #f)) ; ten thousand parts are the most
    (unwind-protect
      (let* ((l (let loop ((at 0) (n 1) (out []))
                  (if (>= at size) (reverse out)
                    (let* ((body (file-body path at (min each (- size at)) #f md5?)) (tag (surely s "PUT" key [(cons "partNumber" (number->string n)) (cons "uploadId" id)] (sum-header md5? body) body '(200) (lambda (_ of __) (of "etag")))))
                      (unless tag (fault! 0 "" (s3-place s) " doesn't name a part it was sent"))
                      (loop (+ at each) (+ n 1) (cons (string-append "<Part><PartNumber>" (number->string n) "</PartNumber><ETag>" (rx-replace* "[<>]" (rx-replace* "&" tag "\\&amp;") "") "</ETag></Part>") out))))))
             (body (bytes-body (string->utf8 (string-append "<CompleteMultipartUpload xmlns=\"http://s3.amazonaws.com/doc/2006-03-01/\">" (string-concatenate l) "</CompleteMultipartUpload>"))))
             ;; it may answer 200 before it knows, and then say what went wrong
             (answer (with-catch (lambda (e) (if (s3-fault? e) e (raise e))) (lambda () (surely s "POST" key [(cons "uploadId" id)] ['("content-type" . "application/xml")] body '(200) xml)))))
        (unless (and (string? answer) (said answer "ETag"))
          (unless (eqv? (with-catch false (lambda () (s3-size s key))) size) (if (s3-fault? answer) (raise answer) (fault! 0 (or (said answer "Code") "") (s3-place s) " couldn't put the parts of " key " together" (let (m (said answer "Message")) (if m (string-append ": " m) ""))))))
        (set! done? #t))
      (unless done? (with-catch void (lambda () (surely s "DELETE" key [(cons "uploadId" id)] [] nothing '(204 404) none)))))))
