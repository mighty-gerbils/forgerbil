;;; mirror-rows.ss: where a mirror comes from, as Forgejo keeps it (models/repo/mirror.go): the address with its password is sealed in the
;;; table; older mirrors have it in git's own config. Also addresses of other servers' repositories taken apart, Go's texts for times,
;;; and the task that brings a repository here (models/admin/task.go).
(import :std/string/misc "../text/patterns" :std/encoding/json (only-in :std/net/uri uri-decode) "../template/value" "settings" "helpers" "db" "git" "sealed" (only-in "factors" secret-key) (only-in "web" put!) (only-in "model" text on?))
(export #t)

;;; Addresses. user and password: texts, or #f

(defstruct remote (scheme user password host port path) final: #t)
(def (decoded s) (with-catch (lambda (_) s) (lambda () (uri-decode s))))
(def (parse-remote s)                       ; => a remote, or #f. A folder of this machine has the scheme "file"
  (cond
   ((or (rx-find "[[:cntrl:]\\s\\\\]" s) (rx-find "%0[0aAdD]" s)) #f)
   ((rx-find "^([A-Za-z]+)://(?:([^/?#@]*)@)?(\\[[0-9A-Fa-f:.]+\\]|[A-Za-z0-9_][A-Za-z0-9_.-]*)(?::([0-9]{1,5}))?(/[^#]*)?$" s)
    => (lambda (m)
         (let* ((person (caddr m)) (n (and person (string-index person #\:))) (port (and (list-ref m 4) (string->number (list-ref m 4)))))
           (and (or (not port) (<= 1 port 65535)) (not (string-ci=? (cadr m) "file"))
                (make-remote (string-downcase (cadr m)) (and person (decoded (if n (substring person 0 n) person))) (and n (decoded (substring person (+ n 1) (string-length person)))) (string-downcase (cadddr m)) port (or (list-ref m 5) ""))))))
   ((rx-find "^(?:file://)?(/.*)$" s) => (lambda (m) (make-remote "file" #f #f "" #f (cadr m))))
   (else #f)))
(def (hidden s)                             ; as Go writes a name or password in an address
  (apply string-append
    (map (lambda (b) (let (c (integer->char b)) (if (or (char<=? #\a c #\z) (char<=? #\A c #\Z) (char<=? #\0 c #\9) (memv c '(#\- #\_ #\. #\~ #\$ #\& #\+ #\, #\; #\=))) (string c) (string-append "%" (if (< b 16) "0" "") (string-upcase (number->string b 16))))))
         (u8vector->list (string->utf8 s)))))
;; person: 'all, 'name (without the password) or #f
(def (remote->url r person)
  (using (r :- remote)
    (if (string=? r.scheme "file") r.path
      (string-append r.scheme "://" (if (and person r.user) (string-append (hidden r.user) (if (and (eq? person 'all) r.password) (string-append ":" (hidden r.password)) "") "@") "") r.host (if r.port (string-append ":" (number->string r.port)) "") r.path))))
;; what git said, without names and passwords in addresses
(def (without-persons s) (rx-replace* "([A-Za-z]+://)[^/?#@\\s'\"]*@" s "\\1"))

;;; Rows

(def (mirror-of repo) (and (on? (hash-ref repo 'is_mirror)) (row "SELECT * FROM mirror WHERE repo_id = ?" (hash-ref repo 'id))))
(def (push-mirrors-of repo) (rows "SELECT * FROM push_mirror WHERE repo_id = ? ORDER BY id" (hash-ref repo 'id)))
(def (remote-of-config directory name) (let (s (git-text directory "config" "--get" (string-append "remote." name ".url"))) (and s (parse-remote (string-trim s)))))
(def (mirror-remote m directory)            ; => a remote, or #f: it can't be read (another SECRET_KEY)
  (let (sealed (hash-ref m 'encrypted_remote_address))
    (if (and (u8vector? sealed) (> (u8vector-length sealed) 0)) (let (s (unseal (secret-key) "pullmirror" "remote_address_auth" (hash-ref m 'id) sealed)) (and s (parse-remote s))) (remote-of-config directory "origin"))))
(def (seal-remote id r) (seal (secret-key) "pullmirror" "remote_address_auth" id (remote->url r 'all)))

(def (mirror-object m directory)
  (new-object 'Mirror 'ID (hash-ref m 'id) 'UpdatedUnix (or (hash-ref m 'updated_unix) 0) 'NextUpdateUnix (or (hash-ref m 'next_update_unix) 0) 'Interval (go-duration (or (hash-ref m 'interval) 0)) 'EnablePrune (on? (hash-ref m 'enable_prune))
    'LFS (on? (hash-ref m 'lfs_enabled)) 'LFSEndpoint (text (hash-ref m 'lfs_endpoint)) 'Remote (delay (mirror-remote m directory))))
(define-helper! "MirrorRemoteAddress"
  (lambda (ctx m)
    (let* ((r (force (hash-ref (object-fields m) 'Remote))) (person? (and r (not (member (remote-scheme r) '("ssh" "file"))))))
      (new-object 'RemoteAddress 'Address (if r (remote->url r #f) "") 'Username (or (and person? (remote-user r)) "") 'Password (if (and person? (remote-password r) (not (string=? (remote-password r) ""))) "set" ""))))) ; the page only asks whether there is one
(def (push-mirror-object m)
  (let (key (string-trim (text (hash-ref m 'public_key))))
    (new-object 'PushMirror 'ID (hash-ref m 'id) 'RemoteName (hash-ref m 'remote_name) 'RemoteAddress (text (hash-ref m 'remote_address)) 'BranchFilter (text (hash-ref m 'branch_filter)) 'SyncOnCommit (on? (hash-ref m 'sync_on_commit)) 'Interval (go-duration (or (hash-ref m 'interval) 0))
      'LastUpdateUnix (or (hash-ref m 'last_update) 0) 'LastError (text (hash-ref m 'last_error)) 'GetPublicKey (lambda _ key))))

;;; Times, as Go writes and reads them, in nanoseconds: 8h0m0s

(def second 1000000000)
(def (go-duration n)
  (cond
   ((zero? n) "0s") ((< n 0) (string-append "-" (go-duration (- n)))) ((< n 1000) (string-append (number->string n) "ns"))
   (else
    (let* ((part (lambda (n unit) (let* ((whole (quotient n unit)) (rest (remainder n unit)) (digits (- (string-length (number->string unit)) 1)))
                                    (string-append (number->string whole)
                                                   (if (zero? rest) "" (let (s (number->string rest)) (string-append "." (let trim ((s (string-append (make-string (- digits (string-length s)) #\0) s))) (if (string-suffix? "0" s) (trim (substring s 0 (- (string-length s) 1))) s))))))))))
      (cond ((< n 1000000) (string-append (part n 1000) "µs")) ((< n second) (string-append (part n 1000000) "ms"))
            (else (let* ((minutes (quotient n (* 60 second))) (hours (quotient minutes 60)) (rest (string-append (part (remainder n (* 60 second)) second) "s")))
                    (string-append (if (> hours 0) (string-append (number->string hours) "h") "") (if (> minutes 0) (string-append (number->string (remainder minutes 60)) "m") "") rest))))))))
(def units `(("ns" . 1) ("us" . 1000) ("µs" . 1000) ("ms" . 1000000) ("s" . ,second) ("m" . ,(* 60 second)) ("h" . ,(* 3600 second))))
(def (parse-duration s)                     ; => nanoseconds, or #f
  (let* ((minus? (string-prefix? "-" s)) (s (if (or minus? (string-prefix? "+" s)) (substring s 1 (string-length s)) s)))
    (cond
     ((string=? s "0") 0) ((or (string=? s "") (> (string-length s) 60)) #f)
     (else
      (let loop ((s s) (sum 0))
        (if (string=? s "") (and (< sum 9223372036854775808) (if minus? (- sum) sum))
          (let (m (rx-find "^([0-9]*)(?:\\.([0-9]*))?(ns|us|µs|ms|s|m|h)(.*)$" s))
            (and m (let* ((whole (cadr m)) (after (or (caddr m) "")) (digits (string-append whole after)))
                     (and (not (string=? digits "")) (loop (list-ref m 4) (+ sum (floor (/ (* (string->number digits) (cdr (assoc (cadddr m) units))) (expt 10 (string-length after))))))))))))))))

;;; What brings a repository here. status: 0 waiting, 1 at work, 3 failed, 4 done

(def (task-of repo) (row "SELECT * FROM task WHERE repo_id = ? AND type = 0 ORDER BY id DESC LIMIT 1" (hash-ref repo 'id)))
(def (being-made? repo) (eqv? 1 (hash-ref repo 'status)))
(def (still-coming? repo) (and (being-made? repo) (let (t (task-of repo)) (and t (memv (hash-ref t 'status) '(0 1)) #t))))
(def (task-options t) (with-catch (lambda (_) (hash)) (lambda () (string->json (hash-ref t 'payload_content) (JSONReadOptions object-as-hash: #t)))))
(def (task-address t) (let (r (parse-remote (text (hash-ref (task-options t) "clone_addr" "")))) (if r (remote->url r #f) "")))
(def (put-migrating! rq o repo)
  (let (t (task-of repo))
    (put! rq 'Repo o 'CloneAddr (if t (task-address t) "") 'Failed (or (not t) (eqv? 3 (hash-ref t 'status))) 'MigrateTask (new-object 'Task 'ID (if t (hash-ref t 'id) 0)))))
