;;; lfs.ss: large files kept beside git (Git LFS): where they lie, which repository has which, who may ask for one, locks, the short-lived
;;; tokens for it (models/git/lfs*.go, modules/lfs, services/auth/method/lfs_token.go). A SECURITY BOUNDARY: all repositories share one store,
;;; named by what the files hold. So knowing a file's name is never enough: who can't read a repository that has it sends it again.
(import :std/io :std/string/misc "../text/patterns" :std/encoding/hex (only-in :std/crypto/random random-bytes) :std/crypto/digest
        "../template/value" "settings" "helpers" "db" "git" "model" (only-in "webauthn" url-bytes) (only-in "files" make-folders! path-directory*) "web" "jwt")
(export #t)

(def (lfs-on?) (setting-on? "server.LFS_START_SERVER" #f))
(def (lfs-folder) (let (s (setting "lfs.PATH" (setting "server.LFS_CONTENT_PATH" "lfs"))) (if (string-prefix? "/" s) s (string-append (data-path) "/" s))))
(def (largest-lfs) (or (string->number (setting "server.LFS_MAX_FILE_SIZE" "0")) 0)) ; 0: any
(def (oid? s) (and (string? s) (= (string-length s) 64) (object-id? s)))
(def (lfs-path oid) (unless (oid? oid) (error "not the name of an LFS file" oid)) (string-append (lfs-folder) "/" (substring oid 0 2) "/" (substring oid 2 4) "/" (substring oid 4 64)))
(def (lfs-there? oid size) (let (p (lfs-path oid)) (and (file-exists? p) (= (file-size p) size))))

;;; Pointers: the little text git keeps in the place of such a file

(def (pointer-text oid size) (string-append "version https://git-lfs.github.com/spec/v1\noid sha256:" oid "\nsize " (number->string size) "\n"))
(def (pointer-of bytes)                     ; => (oid . size), or #f
  (and (< 60 (u8vector-length bytes) 1025)
       (let (m (rx-find "^version https://git-lfs\\.github\\.com/spec/v1[^\n]*\n(?:oid sha256:)?([0-9a-f]{64})\n(?:size )?([0-9]{1,18})(?:\n|$)" (text-of bytes))) (and m (cons (cadr m) (string->number (caddr m)))))))
;; what a file of a repository points to, when that is here and the repository has it: => (oid . size), or #f
(def (pointed-to repo-id bytes)
  (let (p (and (lfs-on?) (pointer-of bytes))) (and p (let (r (lfs-row repo-id (car p))) (and r (lfs-there? (car p) (hash-ref r 'size)) (cons (car p) (hash-ref r 'size)))))))

;; every pointer that lies anywhere in the repository: ((sha oid . size) …)
(def (pointers-in directory)
  (let (ids [])
    (run-git directory ["cat-file" "--batch-all-objects" "--batch-check=%(objectname) %(objecttype) %(objectsize)"] #f
      (lambda (out) (each-line-of out (lambda (line) (let (w (string-split line #\space)) (when (and (= (length w) 3) (string=? (cadr w) "blob") (let (n (string->number (caddr w))) (and n (< 60 n 1024)))) (set! ids (cons (car w) ids)))))))
      seconds: 600)
    (filter-map (lambda (id) (let (p (pointer-of (or (git-bytes directory "cat-file" "blob" id) (u8vector)))) (and p (cons id p)))) (likely directory (reverse ids)))))
;; of many small files those that begin like a pointer: git reads all in one go
(def (likely directory ids)
  (if (null? ids) []
    (let* ((all (u8vector))
           (_ (run-git directory ["cat-file" "--batch"] (lambda ((in : Writer)) (in.write (string->utf8 (string-concatenate (map (cut string-append <> "\n") ids))))) (lambda (out) (set! all (all-of out))) seconds: 600)) (n (u8vector-length all)) (mark (string->utf8 "version https://git-lfs.github.com/spec/v1")))
      (def (marked? at) (and (<= (+ at (u8vector-length mark)) n) (let loop ((i 0)) (or (= i (u8vector-length mark)) (and (eqv? (u8vector-ref mark i) (u8vector-ref all (+ at i))) (loop (+ i 1)))))))
      (let loop ((at 0) (out []))           ; "<id> blob <size>\n", the bytes, "\n"
        (let (end (let scan ((i at)) (cond ((>= i n) #f) ((= 10 (u8vector-ref all i)) i) (else (scan (+ i 1))))))
          (if (not end) (reverse out)
            (let* ((w (string-split (utf8->string (subu8vector all at end)) #\space)) (size (and (= (length w) 3) (string->number (caddr w))))) (if (not size) (loop (+ end 1) out) (loop (+ end 2 size) (if (marked? (+ end 1)) (cons (car w) out) out))))))))))
(def (each-line-of out use)
  (let (rest "")
    (drain out (lambda (b n) (let loop ((s (string-append rest (text-of (subu8vector b 0 n))))) (let (i (string-index s #\newline)) (if i (begin (use (substring s 0 i)) (loop (substring s (+ i 1) (string-length s)))) (set! rest s))))))))

;;; A file as an answer, or a part of it; not in memory

(def (file-answer rq status path from count headers)
  (let (send (lambda (take)
               (call-with-file-reader path
                 (lambda ((r : Reader))
                   (let (b (make-u8vector 65536))
                     (let skip ((left from)) (when (> left 0) (let (n (r.read b 0 (min left 65536) 0)) (if (zero? n) (error "a file ended early" path) (skip (- left n))))))
                     (let loop ((left count)) (when (> left 0) (let (n (r.read b 0 (min left 65536) 0)) (if (zero? n) (error "a file ended early" path) (begin (take b n) (loop (- left n)))))))))))) 
    (if (or (equal? (rq-method rq) "HEAD") (<= count 65536))
      (make-answer status headers (let (parts []) (unless (equal? (rq-method rq) "HEAD") (send (lambda (b n) (set! parts (cons (subu8vector b 0 n) parts))))) (u8vector-concatenate (reverse parts))))
      (make-answer status headers (lambda (req res) (stream! rq res headers send status))))))

(def (first-of-file path n) (call-with-file-reader path (lambda ((r : Reader)) (let (b (make-u8vector n)) (let (got (if (zero? n) 0 (r.read b 0 n n))) (subu8vector b 0 got))))))

;;; Which repository has which

(def (lfs-row repo-id oid) (row "SELECT * FROM lfs_meta_object WHERE repository_id = ? AND oid = ?" repo-id oid))
(def (lfs-size repo-id) (or (value "SELECT sum(size) FROM lfs_meta_object WHERE repository_id = ?" repo-id) 0))
(def store (make-mutex 'lfs))               ; held while a file is taken in or thrown away, so that none goes that somebody just got
(def (claim! repo-id oid size)              ; call with the store held
  (unless (lfs-row repo-id oid) (let (at (current-seconds)) (run! "INSERT INTO lfs_meta_object (oid, size, repository_id, created_unix, updated_unix) VALUES (?, ?, ?, ?, ?)" oid size repo-id at at))))
(def (drop-lfs! repo-id oid)                ; => is the file itself gone too
  (with-lock store
    (lambda ()
      (run! "DELETE FROM lfs_meta_object WHERE repository_id = ? AND oid = ?" repo-id oid)
      (and (not (value "SELECT id FROM lfs_meta_object WHERE oid = ? LIMIT 1" oid)) (let (p (lfs-path oid)) (when (file-exists? p) (delete-file p)) #t)))))
(def (copy-lfs! from to)                    ; a fork has what it was made from has; in the caller's transaction
  (let (at (current-seconds)) (run! "INSERT INTO lfs_meta_object (oid, size, repository_id, created_unix, updated_unix) SELECT oid, size, ?, ?, ? FROM lfs_meta_object WHERE repository_id = ?" to at at from)
    (run! "UPDATE repository SET lfs_size = ?, size = coalesce(git_size, 0) + ? WHERE id = ?" (lfs-size to) (lfs-size to) to)))
;; reads?: (lambda (owner repo) …): may who asks read the code there
(def (reachable? oid reads?)
  (ormap (lambda (r) (let* ((repo (repo-by-id (hash-ref r 'repository_id))) (owner (and repo (user-by-id (hash-ref repo 'owner_id))))) (and owner (reads? owner repo))))
         (rows "SELECT repository_id FROM lfs_meta_object WHERE oid = ? ORDER BY id" oid)))

;;; Taking one in. fill: (lambda (take) …), take: (lambda (buffer how-many) …)

(def (digest-fill size fill write)          ; => the name of what came, or #f: it isn't so many bytes
  (let ((digest (Digest::sha256)) (got 0))
    (and (let/cc stop (fill (lambda (b n) (set! got (+ got n)) (when (> got size) (stop #f)) (when (> n 0) (digest-update! digest b 0 n) (write b n)))) #t) (= got size) (hex-encode (digest-final! digest)))))
;; => #f, or why not: size, hash. sent?: it has to be sent even if it is here, as a proof that who asks has it
(def (take-lfs! repo-id oid size fill sent?)
  (def (mine) (with-lock store (lambda () (and (lfs-there? oid size) (begin (claim! repo-id oid size) #t)))))
  (cond
   ((and (not sent?) (mine)) #f)
   (else
    (let* ((folder (string-append (lfs-folder) "/tmp")) (aside (string-append folder "/" (hex-encode (random-bytes 16)))))
      (make-folders! folder)
      (unwind-protect
        (let (name (using (writer (open-file-writer aside) : Writer) (unwind-protect (digest-fill size fill (lambda (b n) (writer.write b 0 n))) (writer.close))))
          (cond
           ((not name) 'size) ((not (string=? name oid)) 'hash)
           (else
            (make-folders! (path-directory* (lfs-path oid)))
            (with-lock store (lambda () (unless (lfs-there? oid size) (rename-file aside (lfs-path oid))) (claim! repo-id oid size))) #f)))
        (when (file-exists? aside) (delete-file aside)))))))
;; bytes, or a file of git's, kept there instead: => the pointer's text
(def (into-lfs! repo-id directory bytes)    ; bytes: or a git object's id
  (let* ((size (if (string? bytes) (string->number (string-trim (or (git-text directory "cat-file" "-s" bytes) "0"))) (u8vector-length bytes)))
         (fill (lambda (take) (if (string? bytes) (run-git directory ["cat-file" "blob" bytes] #f (lambda (out) (drain out take))) (take bytes size)))) (oid (or (digest-fill size fill void) (error "a file could not be read"))))
    (when (take-lfs! repo-id oid size fill #t) (error "a file could not be kept in LFS"))
    (pointer-text oid size)))

;;; Locks: a path somebody keeps for themselves. Their programs ask before they push; the pages ask too

(def (clean-lock-path s) (let loop ((l (string-split s #\/)) (out [])) (cond ((null? l) (joined (reverse out) "/")) ((member (car l) '("" ".")) (loop (cdr l) out)) ((string=? (car l) "..") (loop (cdr l) (if (pair? out) (cdr out) out))) (else (loop (cdr l) (cons (car l) out))))))
(def (lock-by-id repo-id id) (row "SELECT * FROM lfs_lock WHERE id = ? AND repo_id = ?" id repo-id))
(def (lock-at repo-id path) (row "SELECT * FROM lfs_lock WHERE repo_id = ? AND lower(path) = ?" repo-id (string-downcase (clean-lock-path path))))
(def (lock-on repo-id path) (and (lfs-on?) (row "SELECT * FROM lfs_lock WHERE repo_id = ? AND path = ?" repo-id path))) ; exactly this file, when LFS is served
(def (locks-of repo-id page size)           ; size 0: all
  (if (> size 0) (rows "SELECT * FROM lfs_lock WHERE repo_id = ? ORDER BY id LIMIT ? OFFSET ?" repo-id size (* size (max 0 (- page 1)))) (rows "SELECT * FROM lfs_lock WHERE repo_id = ? ORDER BY id" repo-id)))
(def (lock! user-id repo-id path)           ; => (values the lock there is now, is it new)
  (in-transaction
   (lambda ()
     (let* ((path (clean-lock-path path)) (old (lock-at repo-id path)))
       (if old (values old #f) (begin (run! "INSERT INTO lfs_lock (repo_id, owner_id, path, created) VALUES (?, ?, ?, ?)" repo-id user-id path (db-time (current-seconds))) (values (lock-at repo-id path) #t)))))))
(def (unlock! id) (run! "DELETE FROM lfs_lock WHERE id = ?" id))

;; `created` is a DATETIME: "2026-12-24 08:15:00", in UTC
(def (db-time seconds) (substring (string-subst (rfc3339 (make-moment seconds "+0000")) "T" " ") 0 19))
(def (lock-time l) (string-append (string-subst (substring (text (hash-ref l 'created)) 0 19) " " "T") "Z"))
(def (lock-seconds l) (let (m (rx-find "^(.{10}).([0-9]{2}):([0-9]{2}):([0-9]{2})" (text (hash-ref l 'created)))) (if m (+ (day-seconds (cadr m)) (* 3600 (string->number (caddr m))) (* 60 (string->number (cadddr m))) (string->number (list-ref m 4))) 0)))

;;; Tokens git-lfs gets over SSH: for one repository, for loading or for sending, and soon over (LFS_HTTP_AUTH_EXPIRY)

(def our-key #f)
(def (token-key)
  (or our-key
      (let (b (with-catch (lambda (_) #f) (lambda () (url-bytes (setting "server.LFS_JWT_SECRET" "")))))
        (set! our-key (make-key "HS256" (if (and b (= (u8vector-length b) 32)) b (random-bytes 32)))) our-key))) ; none in app.ini: one until the next start
(def (lfs-token repo-id user-id operation seconds)
  (let (at (current-seconds)) (sign-token (token-key) (go-map 'RepoID repo-id 'Op operation 'UserID user-id 'exp (+ at seconds) 'nbf at))))
(def (read-lfs-token s)                     ; => [repository user operation], or #f
  (let (c (read-token (token-key) s))
    (and c (let ((repo (hash-get c "RepoID")) (u (hash-get c "UserID")) (op (hash-get c "Op")) (from (hash-get c "nbf")))
             (and (hash-get c "exp") (exact-integer? repo) (exact-integer? u) (member op '("upload" "download")) (or (not from) (and (real? from) (<= from (+ 5 (current-seconds))))) [repo u op])))))

;;; Files no commit has any more, for a task (gc_lfs): those older than `before` that weren't looked at since `looked`

(def (blob-id text format)
  (let* ((b (string->utf8 text)) (all (u8vector-append (string->utf8 (string-append "blob " (number->string (u8vector-length b)))) (u8vector 0) b))) (hex-encode (if (string=? format "sha256") (sha256 all) (sha1 all)))))
(def (sweep-lfs! before looked)
  (for-each
   (lambda (r)
     (let* ((repo (repo-by-id (hash-ref r 'repository_id))) (directory (and repo (repo-path repo))))
       (when repo
         (for-each
          (lambda (o)
            (if (git-text directory "cat-file" "-e" (blob-id (pointer-text (hash-ref o 'oid) (hash-ref o 'size)) (text (hash-ref repo 'object_format_name))))
              (run! "UPDATE lfs_meta_object SET updated_unix = ? WHERE id = ?" (current-seconds) (hash-ref o 'id))
              (when (oid? (hash-ref o 'oid)) (drop-lfs! (hash-ref repo 'id) (hash-ref o 'oid)))))
          (rows "SELECT * FROM lfs_meta_object WHERE repository_id = ? AND created_unix < ? AND updated_unix < ? ORDER BY id" (hash-ref repo 'id) before looked)))))
   (rows "SELECT DISTINCT repository_id FROM lfs_meta_object ORDER BY repository_id")))
