;;; incoming.ss: mails that come in ([email.incoming], services/mailer/incoming): an answer to a letter about an issue becomes a comment, and a
;;; mail to the address for it ends one's letters about the issue. Each letter to somebody names an address that holds a token.
;;; A SECURITY BOUNDARY. A token stands for one person and one issue or comment, signed with a secret of theirs that changes with their
;;; password (`user.rands`), and ends after a year. Whoever has the mail may write so, as in Forgejo: nobody asks who sent it. What the
;;; person may do is looked at when it comes, as for the form of the page.
(import :std/string/misc :std/encoding/base32 :std/crypto/hmac "../text/patterns" "../text/mime" "../text/html-text" "../text/reply" (only-in "markup" reading) "../template/value" "settings" "helpers" "db" "model" "imap"
        (only-in "web" log-line) (only-in "issue-write" id-of now blocked-here? comment! comment-row watch! pull?) (only-in "issue-forms" write?) (only-in "issue-view" issue-by-id) (only-in "reviews" add-remark! tell-of-remark!)
        (only-in "quota" over-quota? quota-on? enough-room-at!) (only-in "files" attachments-on? drop-kept! keep-file! file-allowed? types-for-issues take-files!) (only-in "releases" add-file!))
(export incoming? reply-token unsubscribe-token reply-address reply-reference start-incoming! no-more-mails! handle-mail! token-names gob-int gob-byte gob-bytes unpack)

(def (of name default) (setting (string-append "email.incoming." name) default))
(def (incoming?) (setting-on? "email.incoming.ENABLED" #f))
(def place "%{token}")
(def (address-fault)                        ; what is wrong with REPLY_TO_ADDRESS, or #f
  (let* ((a (of "REPLY_TO_ADDRESS" "")) (l (string-split a #\@)))
    (cond ((not (and (= (length l) 2) (rx-find "^[^ <>,;\"]+$" a))) "it isn't an address") ((not (= 1 (length (rx-all "%\\{token\\}" (car l))))) (string-append place " has to be in it once, before the @")) (else #f))))

;;; Tokens. Forgejo packs them with Go's gob: for each value its length, the number of its type, 0, and itself

(def (gob-uint n) (if (< n 128) (u8vector n) (let loop ((n n) (l [])) (if (= n 0) (u8vector-append (u8vector (- 256 (length l))) (list->u8vector l)) (loop (quotient n 256) (cons (remainder n 256) l))))))
(def (gob-value type bytes) (let (b (u8vector-append (u8vector (* 2 type) 0) bytes)) (u8vector-append (gob-uint (u8vector-length b)) b)))
(def (gob-int n) (gob-value 2 (gob-uint (if (< n 0) (+ 1 (* 2 (- -1 n))) (* 2 n))))) (def (gob-byte n) (gob-value 3 (gob-uint n))) (def (gob-bytes b) (gob-value 5 (u8vector-append (gob-uint (u8vector-length b)) b)))
(def (bad-token) (raise 'bad-token))
(def (read-uint b i)                        ; => the number, where it ends
  (let (n (if (< i (u8vector-length b)) (u8vector-ref b i) (bad-token)))
    (if (< n 128) (values n (+ i 1))
      (let* ((k (- 256 n)) (end (+ i 1 k))) (when (or (> k 8) (> end (u8vector-length b))) (bad-token)) (let loop ((j (+ i 1)) (v 0)) (if (= j end) (values v end) (loop (+ j 1) (+ (* 256 v) (u8vector-ref b j)))))))))
(def (unpack b i types)                     ; types: of the values to come, int, byte or bytes; nothing may follow them
  (if (null? types) (if (= i (u8vector-length b)) [] (bad-token))
    (let*-values (((size at) (read-uint b i)) ((end) (+ at size)))
      (when (or (> end (u8vector-length b)) (< size 3) (not (= (u8vector-ref b at) (case (car types) ((int) 4) ((byte) 6) (else 10)))) (not (= 0 (u8vector-ref b (+ at 1))))) (bad-token))
      (let-values (((n after) (read-uint b (+ at 2))))
        (case (car types)
          ((bytes) (unless (= (+ after n) end) (bad-token)) (cons (subu8vector b after end) (unpack b end (cdr types))))
          (else (unless (= after end) (bad-token)) (cons (if (eq? (car types) 'byte) n (if (odd? n) (- -1 (quotient n 2)) (quotient n 2))) (unpack b end (cdr types)))))))))
(def (sign u payload) (subu8vector (hmac-sha256 (string->utf8 (text (hash-ref u 'rands))) payload) 0 16))
(def (token u kind what id)                 ; kind: 1 an answer, 2 no more letters; what: 0 an issue, 1 a comment
  (let* ((inner (u8vector-append (u8vector 1) (gob-byte what) (gob-int id))) (year (* 366 86400)) (payload (u8vector-append (gob-int (+ (current-seconds) year)) (gob-byte kind) (gob-bytes inner))))
    (base32-encode (u8vector-append (u8vector 2) (gob-int (id-of u)) (gob-bytes (sign u payload)) (gob-bytes payload)) padding: #f)))
(def (reply-token u i c) (if c (token u 1 1 (id-of c)) (token u 1 0 (id-of i))))
(def (unsubscribe-token u i) (token u 2 0 (id-of i)))
(def (reply-address token) (text-subst (of "REPLY_TO_ADDRESS" "") place token))
(def (reply-reference token) (string-append "<reply-" token "@" (setting "server.DOMAIN" "localhost") ">"))
;; => person, kind, what, id; or #f
(def (token-names s)
  (with-catch
   (lambda (e) (if (eq? e 'bad-token) #f (raise e)))
   (lambda ()
     (unless (and (<= 20 (string-length s) 1000) (rx-find "^[A-Za-z2-7]+$" s)) (bad-token))
     (let (b (with-catch (lambda (_) (bad-token)) (lambda () (base32-decode (let (s (string-upcase s)) (string-append s (make-string (modulo (- (string-length s)) 8) #\=)))))))
       (unless (and (> (u8vector-length b) 1) (= 2 (u8vector-ref b 0))) (bad-token))
       (let* ((l (unpack b 1 '(int bytes bytes))) (u (user-by-id (car l))) (payload (caddr l)))
         (unless (and u (not (string=? (text (hash-ref u 'rands)) "")) (same-bytes? (cadr l) (sign u payload))) (bad-token))
         (let* ((p (unpack payload 0 '(int byte bytes))) (inner (caddr p)))
           (unless (and (> (car p) (current-seconds)) (> (u8vector-length inner) 1) (= 1 (u8vector-ref inner 0))) (bad-token))
           (let (r (unpack inner 1 '(byte int))) [u (cadr p) (car r) (cadr r)])))))))
(def (same-bytes? a b) (and (= (u8vector-length a) (u8vector-length b)) (let loop ((i 0) (d 0)) (if (= i (u8vector-length a)) (= d 0) (loop (+ i 1) (bitwise-ior d (bitwise-xor (u8vector-ref a i) (u8vector-ref b i))))))))

;;; A mail

(def (by-itself? m)                         ; sent by a program, such as "I'm away"
  (or (not (member (string-downcase (mail-header m "auto-submitted")) '("" "no"))) (string=? (string-downcase (mail-header m "x-autoreply")) "yes") (member (string-downcase (mail-header m "precedence")) '("auto_reply" "bulk" "junk")) (not (string=? (mail-header m "x-autorespond") ""))))
(def (token-in m)
  (let* ((l (string-split (of "REPLY_TO_ADDRESS" "") #\@)) (cut (car (rx-all "%\\{token\\}" (car l)))) (before (string-downcase (substring (car l) 0 (caar cut)))) (after (string-downcase (string-append (substring (car l) (cdar cut) (string-length (car l))) "@" (cadr l))))
         (between (lambda (before after s) (and (string-prefix? before (string-downcase s)) (string-suffix? after (string-downcase s)) (> (string-length s) (+ (string-length before) (string-length after))) (substring s (string-length before) (- (string-length s) (string-length after)))))))
    (or (ormap (lambda (a) (between before after a)) (append (mail-addresses m "to") (mail-addresses m "delivered-to")))
        (ormap (lambda (p) (between "reply-" (string-append "@" (string-downcase (setting "server.DOMAIN" "localhost"))) p)) (map (lambda (r) (let (s (mail-header m "references")) (substring s (caadr r) (cdadr r)))) (rx-all "<([^<>]*)>" (mail-header m "references")))))))
;; => is it dealt with (and may be deleted); or raises
(def (handle-mail! bytes)
  (let (m (read-mail bytes))
    (cond
     ((by-itself? m) #f)
     ((token-in m)
      => (lambda (s)
           (match (token-names s)
             ([u kind what id] (cond ((not (memv what '(0 1))) #f) ((or (not (on? (hash-ref u 'is_active))) (on? (hash-ref u 'prohibit_login))) (log-line "an answer by mail isn't taken: " (hash-ref u 'name) " may not sign in") #f)
                                     ((eqv? kind 1) (answer! u what id m)) ((and (eqv? kind 2) (eqv? what 0)) (no-more! u id)) (else #f)))
             (else (log-line "an answer by mail isn't taken: its token isn't good, or not any more") #f))))
     (else #f))))
(def (place-of u what id)                   ; => issue, comment or #f, repository, mode; or #f: not there, or not for them
  (let* ((c (and (eqv? what 1) (comment-row id))) (i (if (eqv? what 0) (issue-by-id id) (and c (issue-by-id (hash-ref c 'issue_id))))) (repo (and i (repo-by-id (hash-ref i 'repo_id)))) (mode (and repo (access-mode u (user-by-id (hash-ref repo 'owner_id)) repo))))
    (and repo (can? mode repo (if (pull? i) 3 2) 1) [i c repo mode])))
(def (no-more! u id) (match (place-of u 0 id) ([i _ _ _] (watch! u i #f) #t) (else #t)))
(def (answer! u what id m)
  (match (place-of u what id)
    ([i c repo mode]
     (cond
      ((or (on? (hash-ref repo 'is_archived)) (blocked-here? u repo i) (and (on? (hash-ref i 'is_locked)) (not (write? mode repo i)) (not (on? (hash-ref u 'is_admin))))) #t)
      ((and c (not (memv (hash-ref c 'type) '(0 1 2 9 21 22 28 32)))) #t) ; to a letter about closing, merging …: a comment too
      ((and c (> (or (hash-ref c 'review_id) 0) 0) (eqv? 0 (value "SELECT type FROM review WHERE id = ?" (hash-ref c 'review_id)))) #t) ; still being written
      (else
       (let* ((written (mail-text m html->plain-text)) (words (string-trim (text-subst (mail-reply (if (> (string-length written) 200000) (substring written 0 200000) written)) "\x0;" ""))) (words (if (> (string-length words) 65535) (substring words 0 65535) words)) (kept (if (attachments-on?) (keep-files! u repo (mail-files m)) [])))
         (if (and (string=? words "") (null? kept)) (begin (drop! kept) #t)
           (begin
             (with-catch (lambda (e) (drop! kept) (raise e))
               (lambda ()
                 (reading [words] (lambda () (in-transaction
                  (lambda ()
                    (let (uuids (map (lambda (k) (hash-ref (add-file! u repo #f (car k) (cdr k) "") 'uuid)) kept))
                      (if (and c (eqv? (hash-ref c 'type) 21))
                        (let (id (add-remark! u repo i (hash-ref c 'review_id) words (hash-ref c 'tree_path) (or (hash-ref c 'extra_lines_count) 0) (hash-ref c 'commit_sha) (hash-ref c 'line) (text (hash-ref c 'patch)) (on? (hash-ref c 'invalidated)))) (take-files! (id-of u) (id-of repo) (id-of i) id uuids) (tell-of-remark! u repo i id words))
                        (comment! u repo i words files: uuids)))))))))
             (log-line "an answer by mail: " (hash-ref u 'name) " in " (hash-ref repo 'owner_name) "/" (hash-ref repo 'name) "#" (number->string (hash-ref i 'index))) #t))))))
    (else #t)))
(def (drop! kept) (for-each (lambda (k) (drop-kept! (cadr k))) kept))
(def (keep-files! u repo l)                 ; => ((name uuid . size) …): those that may be sent, ten at most
  (let loop ((l l) (n 0) (out []))
    (if (or (null? l) (= n (max 0 (or (string->number (setting "attachment.MAX_FILES" "5")) 5)))) (reverse out)
      (let* ((p (car l)) (b (mail-part-body p)) (name (rx-replace* "[[:cntrl:]/\\\\]" (name-of p) "_")) (kept (and (with-catch (lambda (e) (if (over-quota? e) #f (raise e))) (lambda () (enough-room-at! repo "size:assets:attachments:issues") #t)) (keep-file! (lambda (take) (take b 0 (u8vector-length b)))))))
        (cond ((not kept) (loop (cdr l) n out)) ((file-allowed? (types-for-issues) name (car kept)) (loop (cdr l) (+ n 1) (cons (cons name kept) out))) (else (drop! [(cons name kept)]) (loop (cdr l) n out)))))))
(def endings '(("image/png" . ".png") ("image/jpeg" . ".jpg") ("image/gif" . ".gif") ("image/webp" . ".webp") ("image/svg+xml" . ".svg") ("application/pdf" . ".pdf") ("text/csv" . ".csv") ("text/x-patch" . ".patch") ("application/zip" . ".zip") ("application/json" . ".json")))
(def (name-of p) (let (n (mail-part-file-name p)) (if (not (string=? n "")) n (string-append (if (string=? (mail-part-id p) "") "unnamed_file" (mail-part-id p)) (cond ((assoc (mail-part-type p) endings) => cdr) (else ".unknown"))))))

;;; The mailbox

(def (start-incoming!)
  (when (incoming?)
    (let (fault (address-fault))
      (if fault (begin (log-line "error: email.incoming.REPLY_TO_ADDRESS: " fault) (exit 1))
        (spawn (lambda () (let loop () (with-catch (lambda (e) (log-line "error: incoming mails: " (rx-replace* "#u8\\([^)]*\\)?" (call-with-output-string (cut display-exception e <>)) "…"))) read-all!) (thread-sleep! 10) (loop))))))))
;; A mail counts as read once it is fetched: so it is fetched and dealt with under this lock, and a server that stops takes the lock and keeps it
(def taking (make-mutex 'incoming))
(def (no-more-mails! seconds) (mutex-lock! taking (max .1 seconds))) ; => #f: one takes longer than that
(def (read-all!)
  (let* ((tls? (setting-on? "email.incoming.USE_TLS" #f)) (port (string->number (of "PORT" "0"))) (most (max 1024 (or (string->number (of "MAXIMUM_MESSAGE_SIZE" "10485760")) 10485760)))
         (c (imap-connect (of "HOST" "") (if (memv port '(#f 0)) (if tls? 993 143) port) tls?: tls? insecure?: (setting-on? "email.incoming.SKIP_TLS_VERIFY" #f))))
    (unwind-protect
     (begin
       (imap-login! c (of "USERNAME" (of "USER" "")) (secret-setting "email.incoming.PASSWORD" "email.incoming.PASSWD")) (imap-select! c (of "MAILBOX" "INBOX"))
       (let loop ()
         (let (done (filter (lambda (n)
                              (with-lock taking
                                (lambda ()
                                  (let (b (imap-fetch c n most))
                                    (and b (with-catch (lambda (e) (log-line "error: an incoming mail: " (call-with-output-string (cut display-exception e <>))) #f) (lambda () (handle-mail! b))))))))
                            (imap-search c most)))
           (when (and (pair? done) (setting-on? "email.incoming.DELETE_HANDLED_MESSAGE" #t)) (imap-delete! c done))
           (imap-idle c 1200) (thread-sleep! 1) (loop))))
     (imap-logout! c))))
