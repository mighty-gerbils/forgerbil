;;; lfs-pages.ss: what git-lfs asks (/<owner>/<name>.git/info/lfs/…: services/lfs/server.go, locks.go) and a repository's LFS settings
;;; (routers/web/repo/setting/lfs.go). A SECURITY BOUNDARY: who may is asked here, by name and password, by a token, or by one that SSH gave;
;;; by the pages' cookie files can only be read. Files of any size go through without being held in memory.
(import :std/error :std/io :std/net/http/server :std/string/misc "../text/patterns" :std/encoding/json
        "../template/value" "settings" "locale" "helpers" "db" (only-in "quota" room-for?) "git" "model" "web" "page" "odd" "files" "api" "lfs" "repo" (only-in "webauthn" url-bytes) (only-in "issues" append-map*) (only-in "issue-write" id-of) (only-in "accounts" words)
        (only-in "settings-pages" told sent-on))
(export lfs-call lfs-page lfs-form)

(def media-type "application/vnd.git-lfs+json")
(def (lfs-json status v . headers) (make-answer status (append headers (list (cons "Content-Type" media-type))) (string->utf8 (string-append (go-json v) "\n"))))
(def names '((200 . "OK") (400 . "Bad Request") (401 . "Unauthorized") (403 . "Forbidden") (404 . "Not Found") (413 . "Request Entity Too Large") (415 . "Unsupported Media Type") (416 . "Requested Range Not Satisfiable") (422 . "Unprocessable Entity") (500 . "Internal Server Error")))
(def (said status (words* (cdr (assv status names))) . headers) (apply lfs-json status (vector "Message" words* "documentation_url" "https://codeberg.org/forgejo/forgejo/issues") headers))
(def ask-again '("WWW-Authenticate" . "Basic realm=gitea-lfs"))

;;; Who asks

(def (caller-of rq)                         ; => a call, its user #f for a visitor; or #f: what they sent isn't right
  (let* ((h (string-trim (or (header rq "Authorization") ""))) (bearer (and (> (string-length h) 7) (string-ci=? (substring h 0 7) "bearer ") (string-trim (substring h 7 (string-length h))))) (t (and bearer (read-lfs-token bearer))))
    (cond
     (t (with ([repo id operation] t)
          (let (u (user-by-id id)) (and u (not (barred? u)) (make-call rq u [(if (string=? operation "upload") "write:repository" "read:repository")] [repo] 'token #f #f 0 [])))))
     ((and (string=? h "") (rq-user rq)) (and (member (rq-method rq) '("GET" "HEAD")) (make-call rq (rq-user rq) #f 'all #f #f #f 0 []))) ; the pages' cookie: a picture in a page, never a change
     (else (let (c (with-catch (lambda (e) (if (answer? e) #f (raise e))) (lambda () (who-asks rq)))) (and c (not (and (call-user c) (barred? (call-user c)))) c))))))
;; use: (lambda (call repository) …). Who may only read is asked again for a name, as Forgejo does it; what somebody can't see isn't there
(def (with-lfs rq owner-name repo-name write? signed? words* use)
  (let* ((c (caller-of rq)) (owner (user-by-name owner-name)) (repo (and owner (repo-by-name owner (without-git repo-name)))) (mode (if (and c repo) (mode-by c owner repo) 0)) (in? (and c (call-user c) #t)) (reads? (and repo (can? mode repo 1 1))))
    (cond
     ((or (not c) (and (not in?) (or signed? write? (not reads?) (setting-on? "service.REQUIRE_SIGNIN_VIEW" #f)))) (said 401 words* ask-again))
     ((and (call-scope c) (not (has-scope? (call-scope c) write? "repository"))) (said 403 "This token doesn't reach that far."))
     ((not reads?) (said 404)) ((and write? (not (can? mode repo 1 2))) (said 401 words* ask-again))
     ((and write? (or (on? (hash-ref repo 'is_archived)) (on? (hash-ref repo 'is_mirror)))) (said 403 "This repository can only be read."))
     (else (use c repo)))))
(def (sent-json rq) (let (b (read-body rq 8388608)) (with-catch (lambda (_) #f) (lambda () (let (t (string->json (utf8->string b) (JSONReadOptions object-as-hash: #t))) (and (hash-table? t) (no-nul-in? t) t))))))
(def (accepts? rq) (let (a (or (header rq "Accept") "")) (string=? (substring a 0 (or (string-index a #\;) (string-length a))) media-type)))

;;; What is asked

(def (lfs-call rq owner name rest)
  (let ((method (rq-method rq)) (bad (lambda () (said 415))))
    (def (read words* use) (with-lfs rq owner name #f #f words* use))
    (match rest
      ((? (lambda (_) (not (lfs-on?)))) (plain 404 "Not Found\n"))
      (["objects" "batch"] (cond ((not (equal? method "POST")) (not-found rq)) ((not (accepts? rq)) (bad)) (else (batch rq owner name))))
      (["objects" oid] (if (member method '("GET" "HEAD")) (load-file rq owner name oid #f) (not-found rq)))
      (["objects" oid last] (cond ((member method '("GET" "HEAD")) (load-file rq owner name oid last)) ((equal? method "PUT") (keep-file rq owner name oid last)) (else (not-found rq))))
      (["verify"] (cond ((not (equal? method "POST")) (not-found rq)) ((not (accepts? rq)) (bad)) (else (verify rq owner name))))
      (["locks" . more]
       (if (not (accepts? rq)) (bad)
         (match [method . more]
           ((or ["GET"] ["GET" ""]) (with-lfs rq owner name #f #t "You must have pull access to list locks" (cut list-locks rq <> <>)))
           ((or ["POST"] ["POST" ""]) (with-lfs rq owner name #t #t "You must have push access to create locks" (cut new-lock rq <> <>)))
           (["POST" "verify"] (with-lfs rq owner name #t #t "You must have push access to verify locks" (cut mine-and-theirs rq <> <>)))
           (["POST" id "unlock"] (with-lfs rq owner name #t #t "You must have push access to delete locks" (cut drop-lock rq <> <> id)))
           (else (not-found rq)))))
      (else (not-found rq)))))

(def (size? n) (and (exact-integer? n) (<= 0 n 999999999999999999)))
(def (readable-by c) (lambda (owner repo) (can? (mode-by c owner repo) repo 1 1)))
;; how to get or send each of many files
(def (batch rq owner name)
  (let* ((sent (sent-json rq)) (operation (and sent (hash-get sent "operation"))) (send? (equal? operation "upload")) (files (and sent (hash-get sent "objects"))) (files (cond ((vector? files) (vector->list files)) ((list? files) files) ((or (not files) (void? files)) []) (else #f)))
         (most (or (string->number (setting "server.LFS_MAX_BATCH_SIZE" "0")) 0)) (asked (header rq "Authorization")))
    (def (one c repo f)
      (let* ((oid (and (hash-table? f) (hash-get f "oid"))) (size (and (hash-table? f) (or (hash-get f "size") 0))) (at (string-append (app-url) (path-escape owner) "/" (path-escape (without-git name)) ".git/info/lfs/")))
        (def (wrong code words*) (vector "oid" (if (string? oid) oid "") "size" (if (fixnum? size) size 0) "error" (vector "code" code "message" words*)))
        (def (link address . more) (let (h (append (if asked ['Authorization asked] []) more)) (if (null? h) (vector "href" address) (vector "href" address "header" (apply go-map h)))))
        (def (answer actions) (vector "oid" oid "size" size "actions" actions))
        (if (not (and (oid? oid) (size? size))) (wrong 422 "Oid or size are invalid")
          (let ((there? (lfs-there? oid size)) (r (lfs-row (id-of repo) oid)))
            (cond
             ((and r (not (= size (hash-ref r 'size)))) (wrong 422 (string-append "Object " oid " is not " (number->string size) " bytes")))
             ((not send?) (if (and there? r) (answer (go-map 'download (link (string-append at "objects/" oid)))) (wrong 404 "Not Found")))
             ((and (not there?) (> (largest-lfs) 0) (> size (largest-lfs))) (wrong 422 (string-append "Size must be less than or equal to " (number->string (largest-lfs)))))
             ((and there? (or r (and (reachable? oid (readable-by c)) (not (take-lfs! (id-of repo) oid size void #f))))) (vector "oid" oid "size" size))
             (else (answer (go-map 'upload (link (string-append at "objects/" oid "/" (number->string size))) 'verify (link (string-append at "verify") 'Accept "application/vnd.git-lfs+json;q=0.9, */*;q=0.8")))))))))
    (cond
     ((not (and files (member operation '("upload" "download")))) (said 400))
     (else
      (with-lfs rq owner name send? #f "Unauthorized"
        (lambda (c repo) (if (and (> most 0) (> (length files) most)) (said 413) (lfs-json 200 (vector "objects" (if (null? files) (void) (map (cut one c repo <>) files)))))))))))

(def (keep-file rq owner name oid size)
  (let (size (and (rx-find "^[0-9]{1,18}$" size) (string->number size)))
    (if (not (and size (oid? oid))) (said 422)
      (with-lfs rq owner name #t #f "Unauthorized"
        (lambda (c repo)
          (let (there? (lfs-there? oid size))
            (if (or (and (not there?) (> (largest-lfs) 0) (> size (largest-lfs))) (not (room-for? (hash-ref repo 'owner_id) "size:git:lfs"))) (said 413)
              (using (req (rq-raw rq) : Request)
                (case (take-lfs! (id-of repo) oid size (lambda (take) (drain req.body take)) (not (and there? (or (lfs-row (id-of repo) oid) (reachable? oid (readable-by c))))))
                  ((size) (said 422 "content size does not match")) ((hash) (said 422 "content hash does not match OID")) (else (said 200)))))))))))
(def (verify rq owner name)
  (let* ((sent (sent-json rq)) (oid (and sent (hash-get sent "oid"))))
    (if (not (oid? oid)) (said 422 "Oid or size are invalid")
      (with-lfs rq owner name #t #f "Unauthorized" (lambda (c repo) (let (r (lfs-row (id-of repo) oid)) (said (if (and r (lfs-there? oid (hash-ref r 'size))) 200 404))))))))

;; the file, or from some byte on
(def (load-file rq owner name oid shown-name)
  (if (not (oid? oid)) (said 422 "Oid or size are invalid")
    (with-lfs rq owner name #f #f "Unauthorized"
      (lambda (c repo)
        (let* ((r (lfs-row (id-of repo) oid)) (size (if r (hash-ref r 'size) 0)) (asked (rx-find "^bytes=([0-9]{1,18})-([0-9]{0,18})" (or (header rq "Range") ""))) (from (if asked (string->number (cadr asked)) 0))
               (to (let (n (and asked (string->number (caddr asked)))) (if (and n (>= n from)) (min n (- size 1)) (- size 1)))) (named (and shown-name (with-catch (lambda (_) #f) (lambda () (utf8->string (url-bytes shown-name)))))))
          (cond
           ((not (and r (lfs-there? oid size))) (said 404)) ((and asked (>= from size)) (said 416 "Requested Range Not Satisfiable" (cons "Content-Range" (string-append "bytes */" (number->string size)))))
           (else
            (file-answer rq (if asked 206 200) (lfs-path oid) from (+ 1 (- to from))
              (append '(("Content-Type" . "application/octet-stream") ("X-Content-Type-Options" . "nosniff") ("Content-Security-Policy" . "default-src 'none'; style-src 'unsafe-inline'; sandbox") ("Access-Control-Expose-Headers" . "Content-Disposition, Content-Range"))
                      (if named [(cons "Content-Disposition" (rx-replace "^inline" (named-inline named) "attachment"))] [])
                      (if asked [(cons "Content-Range" (string-append "bytes " (number->string from) "-" (number->string to) "/" (number->string size)))] []))))))))))

;;; Locks

(def (lock-json l) (let (u (user-by-id (hash-ref l 'owner_id))) (vector "id" (number->string (id-of l)) "path" (hash-ref l 'path) "locked_at" (lock-time l) "owner" (vector "name" (if u (hash-ref u 'name) "Ghost")))))
(def (some-locks rq repo)                   ; => (values them, the next page or #f)
  (let* ((n (lambda (k) (let (n (string->number (query rq k))) (if (and (fixnum? n) (> n 0)) n 0)))) (page (n "cursor")) (most (or (string->number (setting "server.LFS_LOCKS_PAGING_NUM" "50")) 50)) (size (if (and (> most 0) (> (n "limit") most)) most (n "limit"))) (l (locks-of (id-of repo) page size)))
    (values l (and (> size 0) (= (length l) size) (number->string (+ page 1))))))
(def (with-next v next) (if next (vector-append v (vector "next_cursor" next)) v))
(def (list-locks rq c repo)
  (let* ((id (query rq "id")) (path (query rq "path")) (one (lambda (l) (lfs-json 200 (vector "locks" (if l [(lock-json l)] []))))))
    (cond ((not (string=? id "")) (if (rx-find "^[0-9]{1,18}$" id) (one (lock-by-id (id-of repo) (string->number id))) (lfs-json 400 (vector "message" "bad request : not a number"))))
          ((not (string=? path "")) (one (lock-at (id-of repo) path)))
          (else (let-values (((l next) (some-locks rq repo))) (lfs-json 200 (with-next (vector "locks" (map lock-json l)) next)))))))
(def (mine-and-theirs rq c repo)
  (let-values (((l next) (some-locks rq repo)))
    (let (mine? (lambda (x) (eqv? (hash-ref x 'owner_id) (id-of (call-user c))))) (lfs-json 200 (with-next (vector "ours" (map lock-json (filter mine? l)) "theirs" (map lock-json (filter (lambda (x) (not (mine? x))) l))) next)))))
(def (new-lock rq c repo)
  (let* ((sent (sent-json rq)) (path (and sent (hash-get sent "path"))))
    (if (not (and (string? path) (not (string=? (clean-lock-path path) "")) (<= (string-length path) 4096))) (said 400)
      (let-values (((l new?) (lock! (id-of (call-user c)) (id-of repo) path)))
        (if new? (lfs-json 201 (vector "lock" (lock-json l))) (lfs-json 409 (vector "message" "already created lock" "lock" (lock-json l))))))))
(def (drop-lock rq c repo id)
  (let* ((sent (sent-json rq)) (l (and (rx-find "^[0-9]{1,18}$" id) (lock-by-id (id-of repo) (string->number id)))))
    (cond ((not sent) (said 400)) ((not l) (lfs-json 404 (vector "message" "unable to delete lock : there is none")))
          ((not (or (eq? #t (hash-get sent "force")) (eqv? (hash-ref l 'owner_id) (id-of (call-user c))))) (lfs-json 403 (vector "message" "user doesn't own lock and force flag is not set")))
          (else (unlock! (id-of l)) (lfs-json 200 (vector "lock" (lock-json l)))))))

;;; The settings: for who administers the repository, asked in repo-settings.ss

(def (whole* s) (let (n (string->number s)) (if (and (exact-integer? n) (>= n 0)) n 0)))
(def (lfs-page rq repo o rest)
  (let* ((link (string-append (repo-link repo) "/settings/lfs")) (id (id-of repo)) (directory (repo-path repo)))
    (def (start! title) (put! rq 'Title title 'PageIsSettingsLFS #t 'LFSFilesLink link))
    (match rest
      ((? (lambda (_) (not (lfs-on?)))) (not-found rq))
      ([]
       (let* ((size (or (string->number (setting "ui.EXPLORE_PAGING_NUM" "20")) 20)) (total (value "SELECT count(*) FROM lfs_meta_object WHERE repository_id = ?" id)) (at (max 1 (min (whole* (query rq "page")) (max 1 (quotient (+ total size -1) size))))))
         (start! (tr-text "repo.settings.lfs"))
         (put! rq 'Total total 'LFSFiles (map (lambda (r) (new-object 'LFSMetaObject 'Oid (hash-ref r 'oid) 'Size (hash-ref r 'size) 'CreatedUnix (hash-ref r 'created_unix))) (rows "SELECT * FROM lfs_meta_object WHERE repository_id = ? ORDER BY id LIMIT ? OFFSET ?" id size (* size (- at 1))))
           'Page (pagination total size at 5))
         (page rq 200 "repo/settings/lfs")))
      (["show" oid]
       (let (r (and (oid? oid) (lfs-row id oid)))
         (if (not (and r (lfs-there? oid (hash-ref r 'size)))) (not-found rq)
           (let* ((size (hash-ref r 'size)) (large? (>= size 8388608)) (bytes (first-of-file (lfs-path oid) (if large? 1024 size))) (kind (detected-type bytes)) (text? (text? bytes)) (of? (lambda (what) (string-prefix? what kind))))
             (start! oid)
             (put! rq 'LFSFile (new-object 'LFSMetaObject 'Oid oid 'Size size) 'IsTextFile text? 'FileSize size 'EscapeStatus plain-status 'RawFileLink (string-append (app-url) (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)) ".git/info/lfs/objects/" oid "/direct"))
             (cond
              ((and text? large?) (put! rq 'IsFileTooLarge #t))
              (text? (let-values (((_ found) (mark-odd (text-of bytes))))
                       (let (l (lines-of (text-of bytes)))
                         (put! rq 'EscapeStatus (escape-status found)
                           'FileContent (html (apply string-append (numbered l (lambda (n line) (string-append "<li class=\"L" n "\" rel=\"L" n "\">" (html-text line) "</li>")))))
                           'LineNums (html (apply string-append (numbered l (lambda (n _) (string-append "<span id=\"L" n "\">" n "</span>")))))))))
              ((of? "application/pdf") (put! rq 'IsPDFFile #t)) ((of? "video/") (put! rq 'IsVideoFile #t)) ((or (of? "audio/") (of? "application/ogg")) (put! rq 'IsAudioFile #t)) ((of? "image/") (put! rq 'IsImageFile #t)))
             (page rq 200 "repo/settings/lfs_file")))))
      (["find"]
       (let* ((oid (query rq "oid")) (size (whole* (query rq "size"))) (sha (query rq "sha")))
         (if (or (not (oid? oid)) (zero? size) (not (or (string=? sha "") (object-id? sha)))) (not-found rq)
           (let (sha (if (string=? sha "") (blob-id (pointer-text oid size) (text (hash-ref repo 'object_format_name))) sha))
             (start! oid) (put! rq 'Oid oid 'Size size 'SHA sha 'Results (commits-with directory sha)) (page rq 200 "repo/settings/lfs_file_find")))))
      (["pointers"]
       (let* ((c (make-call rq (rq-user rq) #f 'all #f #f #f 0 [])) (admin? (site-admin? c)) (l (map (lambda (p)
                         (with ([sha oid . size] p)
                           (let* ((in? (and (lfs-row id oid) #t)) (there? (lfs-there? oid size)) (more? (and there? (not in?) (or admin? (reachable? oid (readable-by c))))))
                             (new-object 'PointerResult 'SHA sha 'Oid oid 'Size size 'InRepo in? 'Exists there? 'Accessible (or in? more?) 'Associatable (and more? #t)))))
                       (pointers-in directory))) (many (lambda (k) (length (filter (lambda (x) (field x k [])) l)))) (in (many 'InRepo)))
         (start! (tr-text "repo.settings.lfs_findpointerfiles"))
         (put! rq 'Pointers l 'NumPointers (length l) 'NumAssociated in 'NumAssociatable (many 'Associatable) 'NumNoExist (- (length l) (many 'Exists)) 'NumNotAssociated (- (length l) in))
         (page rq 200 "repo/settings/lfs_pointers")))
      (["locks"]
       (let* ((size (or (string->number (setting "server.LFS_LOCKS_PAGING_NUM" "50")) 50)) (total (value "SELECT count(*) FROM lfs_lock WHERE repo_id = ?" id)) (at (max 1 (min (whole* (query rq "page")) (max 1 (quotient (+ total size -1) size))))) (l (locks-of id at size))
              (home (branch-commit* directory (text (hash-ref repo 'default_branch)))) (paths (map (cut hash-ref <> 'path) l)))
         (start! (tr-text "repo.settings.lfs_locks"))
         (put! rq 'Total total 'Page (pagination total size at 5)
           'LFSLocks (map (lambda (r) (new-object 'LFSLock 'ID (id-of r) 'Path (hash-ref r 'path) 'Created (lock-seconds r) 'Owner (user-object (or (user-by-id (hash-ref r 'owner_id)) (ghost))))) l)
           'Linkable (map (lambda (p) (and home (entry-at directory home (string-split p #\/)) #t)) paths)
           'Lockables (map (lambda (p) (and home (let (s (git-text directory "check-attr" (string-append "--source=" home) "lockable" "--" p)) (and s (string-suffix? ": set\n" s))))) paths))
         (page rq 200 "repo/settings/lfs_locks")))
      (else (not-found rq)))))
(def (ghost) (hash (id -1) (name "Ghost") (lower_name "ghost") (full_name "")))
(def (branch-commit* directory name) (commit-id directory (string-append "refs/heads/" name)))
(def (numbered l each) (let loop ((l l) (n 1) (out [])) (if (null? l) (reverse out) (loop (cdr l) (+ n 1) (cons (each (number->string n) (car l)) out)))))

;; the commits that brought this object, the oldest first: not those whose parents had it by the same name
(def (commits-with directory blob)
  (let* ((s (or (git-text directory "log" "--all" "--max-count=1000" "--no-renames" "-c" "--raw" "--no-abbrev" (string-append "--find-object=" blob) "--format=%x01%H %at %ai%x02") ""))
         (found (append-map* (lambda (part)
                               (let (i (string-index part (integer->char 2)))
                                 (if (not i) []
                                   (let* ((w (string-split (substring part 0 i) #\space)) (sha (car w)))
                                     (filter-map (lambda (line) (let* ((tab (string-index line #\tab)) (l (if tab (string-split (substring line 0 tab) #\space) []))) (and (>= (length l) 5) (string=? blob (list-ref l (- (length l) 2))) [(string->number (cadr w)) sha (list-ref w 4) (substring line (+ tab 1) (string-length line))])))
                                                 (string-split (substring part (+ i 1) (string-length part)) #\newline))))))
                             (string-split s (integer->char 1))))
         (found (list-sort (lambda (a b) (< (car a) (car b))) found)) (names (map (lambda (f) (cadr f)) found))
         (branches (if (null? names) [] (string-split (string-trim (or (apply git-text directory "name-rev" "--name-only" "--always" "--" names) "")) #\newline))))
    (let loop ((l found) (b branches) (out []))
      (if (null? l) (reverse out)
        (with ([at sha zone path] (car l))
          (loop (cdr l) (if (pair? b) (cdr b) []) (cons (new-object 'LFSResult 'Name path 'SHA sha 'When (make-moment at zone) 'BranchName (let (n (if (pair? b) (car b) "")) (substring n 0 (or (string-index n #\~) (string-length n))))) out)))))))
;; every pointer that lies anywhere in the repository: ((sha oid . size) …)
(def (pointers-in directory)
  (let (ids [])
    (run-git directory ["cat-file" "--batch-all-objects" "--batch-check=%(objectname) %(objecttype) %(objectsize)"] #f
      (lambda (out) (each-line out (lambda (line) (let (w (string-split line #\space)) (when (and (= (length w) 3) (string=? (cadr w) "blob") (let (n (string->number (caddr w))) (and n (< 60 n 1024)))) (set! ids (cons (car w) ids)))))))
      seconds: 600)
    (filter-map (lambda (id) (let (p (pointer-of (or (git-bytes directory "cat-file" "blob" id) (u8vector)))) (and p (cons id p)))) (likely directory (reverse ids)))))
;; of many small files those that begin like a pointer: git reads all in one go
(def (likely directory ids)
  (if (null? ids) []
    (let* ((all (u8vector))
           (_ (run-git directory ["cat-file" "--batch"] (lambda ((in : Writer)) (in.write (string->utf8 (apply string-append (map (cut string-append <> "\n") ids))))) (lambda (out) (set! all (all-of out))) seconds: 600)) (n (u8vector-length all)) (mark (string->utf8 "version https://git-lfs.github.com/spec/v1")))
      (def (marked? at) (and (<= (+ at (u8vector-length mark)) n) (let loop ((i 0)) (or (= i (u8vector-length mark)) (and (eqv? (u8vector-ref mark i) (u8vector-ref all (+ at i))) (loop (+ i 1)))))))
      (let loop ((at 0) (out []))           ; "<id> blob <size>\n", the bytes, "\n"
        (let (end (let scan ((i at)) (cond ((>= i n) #f) ((= 10 (u8vector-ref all i)) i) (else (scan (+ i 1))))))
          (if (not end) (reverse out)
            (let* ((w (string-split (utf8->string (subu8vector all at end)) #\space)) (size (and (= (length w) 3) (string->number (caddr w))))) (if (not size) (loop (+ end 1) out) (loop (+ end 2 size) (if (marked? (+ end 1)) (cons (car w) out) out))))))))))
(def (each-line out use)
  (let (rest "")
    (drain out (lambda (b n) (let loop ((s (string-append rest (text-of (subu8vector b 0 n))))) (let (i (string-index s #\newline)) (if i (begin (use (substring s 0 i)) (loop (substring s (+ i 1) (string-length s)))) (set! rest s))))))))

(def (lfs-form rq u repo rest form)
  (let* ((link (string-append (repo-link repo) "/settings/lfs")) (locks (string-append link "/locks")) (id (id-of repo)))
    (match rest
      ((? (lambda (_) (not (lfs-on?)))) (not-found rq))
      (["delete" oid] (if (not (oid? oid)) (not-found rq) (begin (drop-lfs! id oid) (redirect link))))
      (["pointers" "associate"]
       (let* ((c (make-call rq u #f 'all #f #f #f 0 [])) (admin? (site-admin? c)))
         (for-each (lambda (p)
                     (let (m (and (equal? (car p) "oid") (rx-find "^([0-9a-f]{64}) ([0-9]{1,18})$" (or (cdr p) ""))))
                       (when (and m (lfs-there? (cadr m) (string->number (caddr m))) (or admin? (reachable? (cadr m) (readable-by c)))) (take-lfs! id (cadr m) (string->number (caddr m)) void #f))))
                   form)
         (redirect link)))
      (["locks"]
       (let (path (form-value form "path"))
         (cond
          ((string=? path "") (told rq locks "error" (words "repo.settings.lfs_invalid_locking_path" path))) ((string-suffix? "/" path) (told rq locks "error" (words "repo.settings.lfs_invalid_lock_directory" path)))
          ((or (longer? path 4096) (string=? (clean-lock-path path) "")) (told rq locks "error" (words "repo.settings.lfs_invalid_locking_path" path)))
          (else (let-values (((_ new?) (lock! (id-of u) id path))) (if new? (redirect locks) (told rq locks "error" (words "repo.settings.lfs_lock_already_exists" path))))))))
      (["locks" n "unlock"] (let (l (lock-by-id id (whole* n))) (if l (begin (unlock! (id-of l)) (redirect locks)) (not-found rq))))
      (else (not-found rq)))))
(def (longer? s n) (> (string-length s) n))
