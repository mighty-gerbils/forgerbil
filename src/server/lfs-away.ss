;;; lfs-away.ss: files kept in LFS on other servers: brought here with a repository, and sent to where it is pushed (modules/lfs/client.go,
;;; http_client.go, endpoint.go, modules/repository/repo.go). A SECURITY BOUNDARY: another server says where a file lies, so each address it names
;;; is looked at like one that somebody typed; and a file this server has already is only given to who may read a repository that has it, else it
;;; has to come from there, whole and by its right name. Nothing here is asked inside a transaction.
(import :std/io :std/string/misc :std/encoding/json "../text/patterns" "../template/value" "settings" "helpers" "db" (only-in "quota" room-for?) "git" "model" (only-in "web" log-line) (only-in "issue-write" id-of)
        (only-in "hook-sender" ask-by make-rules read-by-parts why) "mirror-rows" "remotes" (only-in "forges" where-allowed tls parsed-answer whole-answer whole-setting fault-of-forge? fault-of-forge-words) (only-in "storage" kept-whole) "lfs")
(export lfs-endpoint check-endpoint! bring-lfs! send-lfs!)

(def media-type "application/vnd.git-lfs+json")

;;; Where. => a remote, or #f. given: what somebody typed, or "": beside the repository

(def (lfs-endpoint r given)
  (if (not (string=? given "")) (as-web (parse-remote (string-trim given)))
    (let (r (as-web r))
      (cond ((not r) #f) ((string=? (remote-scheme r) "file") r)
            (else (let (path (rx-replace "/+$" (remote-path r) "")) (with-path r (string-append path (if (rx-find "\\.git$" path) "" ".git") "/info/lfs"))))))))
(def (with-path r path) (using (r :- remote) (make-remote r.scheme r.user r.password r.host r.port path)))
(def (as-web r)
  (and r
       (using (r :- remote)
         (cond ((member r.scheme '("http" "https" "file")) r) ((string=? r.scheme "git") (make-remote "https" r.user r.password r.host r.port r.path)) ((string=? r.scheme "ssh") (make-remote "https" #f #f r.host #f r.path)) (else #f)))))
(def (check-endpoint! given doer)           ; raises a fault-of-address
  (unless (string=? (string-trim given) "")
    (let (r (lfs-endpoint #f given)) (if (not r) (raise (make-fault-of-address 'url given)) (allowed-remote! r doer #f)))))

;;; Asking

(def (seconds) (max 600 (seconds-for "MIGRATE" 600)))
(def (at j . keys) (let loop ((j j) (keys keys)) (cond ((null? keys) j) ((hash-table? j) (loop (hash-get j (car keys)) (cdr keys))) (else #f))))
(def (short-words j) (let (m (at j "message")) (if (string? m) (rx-replace* "[[:cntrl:]]+" (if (> (string-length m) 300) (substring m 0 300) m) " ") "")))
;; what the other server says of these files, (oid . size) each => its objects, as hashes
(def (batch doer endpoint operation files until)
  (let*-values (((url) (string-append (rx-replace "/+$" (remote->url endpoint 'all) "") "/objects/batch"))
                ((body) (string->utf8 (go-json (vector "operation" operation "transfers" ["basic"] "objects" (map (lambda (f) (vector "oid" (car f) "size" (cdr f))) files)))))
                ((status _ b) (ask-by (make-rules (where-allowed doer) whole-answer (tls)) url [(cons "Content-Type" media-type) (cons "Accept" media-type) '("User-Agent" . "git-lfs/3 (Forgerbil)")] 120 until "POST" body)))
    (let (j (with-catch (lambda (e) (if (= status 200) (raise e) #f)) (lambda () (parsed-answer b))))
      (unless (= status 200) (error (string-append "it says " (number->string status) " " (short-words j))))
      (unless (member (or (at j "transfer") "basic") '("basic" "")) (error "it wants another way to transfer files"))
      (let (l (at j "objects")) (if (list? l) (filter hash-table? l) [])))))
;; an address it gave for one of these, with the headers that belong to it => (address . headers), or #f
(def (link-in object action)
  (let (l (or (at object "actions" action) (at object "_links" action)))
    (and (hash-table? l) (string? (at l "href"))
         (cons (at l "href")
               (let (h (at l "header"))
                 (if (hash-table? h) (filter (lambda (p) (and (rx-find "^[A-Za-z0-9-]+$" (car p)) (string? (cdr p)) (not (rx-find "[[:cntrl:]]" (cdr p))) (not (member (string-downcase (car p)) '("host" "content-length" "transfer-encoding" "connection"))))) (hash->list h)) []))))))
(def (asked-of object files) (let (oid (at object "oid")) (and (string? oid) (assoc oid files))))
(def (words-of e) (cond ((fault-of-address? e) (string-append "its address isn't allowed: " (fault-of-address-host e))) ((fault-of-forge? e) (fault-of-forge-words e)) (else (why e))))
(def (in-parts l n) (if (null? l) [] (let loop ((l l) (k n) (out [])) (if (or (null? l) (zero? k)) (cons (reverse out) (in-parts l n)) (loop (cdr l) (- k 1) (cons (car l) out))))))
(def (batch-size) (max 1 (min 100 (whole-setting "lfs_client.BATCH_SIZE" 20))))
(def (each-once l) (let (seen (make-hash-table-string)) (filter (lambda (f) (and (not (hash-key? seen (car f))) (begin (hash-put! seen (car f) #t) #t))) l)))
(def (name-of repo) (string-append (text (hash-ref repo 'owner_name)) "/" (text (hash-ref repo 'name))))
(def (try repo doing work) (with-catch (lambda (e) (log-line "error: LFS of " (name-of repo) ": " doing ": " (without-persons (words-of e))) #f) work))

;;; Bringing. What can't be had is said in the log and tried again the next time; the repository is there all the same

(def (bring-lfs! repo doer endpoint until)
  (let* ((id (id-of repo)) (most (largest-lfs)) (reads? (lambda (owner repo) (can? (access-mode doer owner repo) repo 1 1))) (room? (lambda () (room-for? (hash-ref repo 'owner_id) "size:git:lfs"))))
    (try repo "bringing its files"
      (lambda ()
        (let* ((there (filter (lambda (f) (not (lfs-row id (car f)))) (each-once (map cdr (pointers-in (repo-path repo))))))
               (small (filter (lambda (f) (or (zero? most) (<= (cdr f) most))) there))
               (wanted (filter (lambda (f) (not (and (lfs-there? (car f) (cdr f)) (reachable? (car f) reads?) (room?) (not (take-lfs! id (car f) (cdr f) void #f))))) small)))
          (cond
           ((null? wanted) (void))
           ((not endpoint) (error "there is no address to get them from"))
           (else
            (allowed-remote! endpoint doer #f)
            (for-each
             (lambda (files)
               (when (until) (error "it was stopped, or takes too long: the rest comes with the next round"))
               (unless (room?) (error "there is no room for them: the quota is used up"))
               (if (string=? (remote-scheme endpoint) "file") (for-each (lambda (f) (try repo (car f) (lambda () (from-folder! id endpoint f)))) files)
                 (for-each (lambda (o) (let (f (asked-of o files)) (when (and f (not (until))) (try repo (car f) (lambda () (download! id doer o f until)))))) (batch doer endpoint "download" files until))))
             (in-parts wanted (batch-size))))))))
    (let (size (lfs-size id)) (run! "UPDATE repository SET lfs_size = ?, size = coalesce(git_size, 0) + ? WHERE id = ?" size size id))))
(def (kept! id f fill) (let (wrong (take-lfs! id (car f) (cdr f) fill #t)) (when wrong (error (if (eq? wrong 'size) "what came isn't as long as it should be" "what came is another file")))))
(def (download! id doer object f until)
  (when (at object "error") (error (string-append "it says " (short-words (at object "error")))))
  (let (link (or (link-in object "download") (error "it doesn't say where the file is")))
    (let-values (((status _ made)
                  (ask-by (make-rules (where-allowed doer) (lambda (status reader length) (if (= status 200) (begin (kept! id f (lambda (take) (read-by-parts reader length (cdr f) (lambda (b start end) (take b end))))) #t) #f)) (tls))
                          (car link) (append (cdr link) [(cons "Accept" "application/octet-stream") '("User-Agent" . "git-lfs/3 (Forgerbil)")]) (seconds) until)))
      (unless made (error (string-append "it says " (number->string status)))))))
;; a folder of this machine, which only administrators and those they let name
(def (from-folder! id endpoint f)
  (let* ((top (remote-path endpoint)) (top (if (file-exists? (string-append top "/.git")) (string-append top "/.git") top)) (path (string-append top "/lfs/objects/" (substring (car f) 0 2) "/" (substring (car f) 2 4) "/" (car f))))
    (unless (file-exists? path) (error "it isn't there"))
    (kept! id f (lambda (take) (using (r (open-file-reader path) : Reader) (unwind-protect (let (b (make-u8vector 65536)) (let loop () (let (n (r.read b 0 65536 0)) (when (> n 0) (take b n) (loop))))) (r.close)))))))

;;; Sending, before git pushes the pointers. A file is held in memory meanwhile, so a very large one isn't sent

(def most-to-send 268435456)
(def (send-lfs! repo doer endpoint until)
  (let (id (id-of repo))
    (try repo "sending its files"
      (lambda ()
        (let (ours (filter (lambda (f) (and (lfs-row id (car f)) (lfs-there? (car f) (cdr f)))) (each-once (map cdr (pointers-in (repo-path repo))))))
          (when (and (pair? ours) endpoint (not (string=? (remote-scheme endpoint) "file")))
            (allowed-remote! endpoint doer #f)
            (for-each (lambda (files)
                        (when (until) (error "it takes too long: the rest goes with the next round"))
                        (for-each (lambda (o) (let (f (asked-of o files)) (when (and f (not (until))) (try repo (car f) (lambda () (upload! doer o f until)))))) (batch doer endpoint "upload" files until))) (in-parts ours (batch-size)))))))))
(def (upload! doer object f until)
  (when (at object "error") (error (string-append "it says " (short-words (at object "error")))))
  (let ((link (link-in object "upload")) (verify (link-in object "verify"))
        (say (lambda (method link type body)
               (let-values (((status _ b) (ask-by (make-rules (where-allowed doer) whole-answer (tls)) (car link)
                                            (append (cdr link) (if (find (lambda (h) (string-ci=? (car h) "content-type")) (cdr link)) [] [(cons "Content-Type" type)]) [(cons "Accept" media-type) '("User-Agent" . "git-lfs/3 (Forgerbil)")]) (seconds) until method body)))
                 (unless (= status 200) (error (string-append "it says " (number->string status))))))))
    (when link                                ; else it has the file
      (when (> (cdr f) most-to-send) (error "it is too large to be sent"))
      (say "PUT" link "application/octet-stream" (or (kept-whole "lfs" (lfs-place (car f))) (error "the file is missing")))
      (when verify (say "POST" verify media-type (string->utf8 (go-json (vector "oid" (car f) "size" (cdr f)))))))))
