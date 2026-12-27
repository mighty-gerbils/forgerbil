;;; dump.ss: `forgerbil dump`, for backups (cmd/dump.go): repositories, database as SQL, app.ini, custom, data, log in one archive, with Forgejo's
;;; names in it. The server goes on meanwhile. The database is read first, as it was at one moment; then the files: what it names was there by then,
;;; and what comes later does no harm. What was there and isn't in the archive is said, and the command fails (the archive stays): a backup
;;; somebody only thinks is whole is worse than none. docs/backup.md says how to put it all back.
(import :std/error :std/io :std/encoding/hex (only-in :std/crypto/random random-bytes) :std/string/misc "../text/patterns" "settings" (only-in "storage-settings" own) (only-in "packages" packages-on?) (only-in "storage" area-folder kept-names with-kept-file path-directory* trouble-words)
        (only-in "repositories" remove-folder!) "archive-write" "dump-sql" "command-line")
(export dump)

(def kinds '("zip" "tar" "tar.sz" "tar.gz" "tar.xz" "tar.bz2" "tar.br" "tar.lz4" "tar.zst"))
(def dump-options
  '(("file" text "f") ("verbose" flag "V") ("quiet" flag "q") ("tempdir" text "t") ("database" text "d") ("skip-repository" flag "R") ("skip-log" flag "L") ("skip-custom-dir" flag) ("skip-lfs-data" flag)
    ("skip-attachment-data" flag) ("skip-package-data" flag) ("skip-index" flag) ("skip-repo-archives" flag) ("type" text)))
(def (without-end s end) (substring s 0 (- (string-length s) (string-length end))))

;; ini: app.ini's path; its settings are known already
(def (dump args ini)
  (let-values (((t rest) (options args dump-options)))
    (nothing-more rest)
    (let* ((on? (lambda (name) (hash-ref t name #f))) (type (hash-ref t "type" "zip")) (asked (hash-ref t "file" (string-append "forgejo-dump-" (number->string (inexact->exact (floor (time->seconds (current-time))))) ".zip"))) (pipe? (string=? asked "-"))
           (target (let (d (hash-ref t "database" "")) (cond ((string=? d "") #f) ((member d '("sqlite3" "sqlite")) 'sqlite3) ((member d '("postgres" "postgresql")) 'postgres) (else (fail! "--database can be sqlite3 or postgres here, not " d))))))
      (unless (member type kinds) (fail! "invalid value \"" type "\" for flag -type: allowed values are " (string-join kinds ", ")))
      (when (and (on? "verbose") (on? "quiet")) (fail! "--quiet and --verbose cannot both be set"))
      (unless (setting-on? "security.INSTALL_LOCK" #f) (note "Is '" ini "' really the right config path?") (fail! "forgejo is not initialized"))
      (unless (program-for (way-of type)) (fail! "the program that writes ." type " isn't on this machine: take tar.gz or zip, or --type tar --file - and pack it outside"))
      (when (and pipe? (tty? ##stdout-port)) (fail! "the archive isn't for a terminal: send standard output somewhere"))
      (let* ((file (and (not pipe?) (path-expand (let (end (find (lambda (k) (string-suffix? (string-append "." k) asked)) (append (cdr kinds) ["zip"]))) (string-append (if end (without-end asked (string-append "." end)) asked) "." type)))))
             (_ (when (and file (not (folder? (path-directory* file)))) (fail! "Failed to open " file ": there is no such folder")))
             (temp (string-append (real (or (hash-get t "tempdir") (getenv "TMPDIR" #f) (if file (path-directory* file) (data-path)))) "/.forgejo-dump-" (hex-encode (random-bytes 8)))))
        ;; what other modules say goes to standard output, where the archive may be
        (parameterize ((current-output-port (current-error-port)))
          (with-catch (lambda (e) (fail! "no folder can be made in " (path-directory* temp) " (--tempdir names another): " (why e))) (lambda () (create-directory [path: temp permissions: #o700])))
          (unwind-protect
            (let (lacks (make-dump! t ini type target file temp))
              (when (pair? lacks)
                (note "\nThe dump is written, but it LACKS:") (for-each (lambda (l) (note "  - " l)) lacks)
                (fail! "the dump isn't complete: it lacks " (number->string (length lacks)) " thing" (if (null? (cdr lacks)) "" "s") " (named above)")))
            (with-catch (lambda (_) (note "WARNING: " temp " can't be removed: it holds the database, delete it")) (lambda () (remove-folder! temp)))))))))
(def (way-of type) (if (member type '("zip" "tar")) #f (substring type 4 (string-length type))))

;;; The parts

(def (make-dump! t ini type target file temp)
  (let* ((on? (lambda (name) (hash-ref t name #f))) (lacks []) (tell (if (or (on? "quiet") (not file)) void note)) (warn (lambda words (apply note "WARNING: " words)))
         (source (begin (tell "Dumping database...") (open-source! temp))) (sql (string-append temp "/forgejo-db.sql")) (wanted []) (others []))
    (def (lack! . words) (set! lacks (cons (string-concatenate words) lacks)))
    (unwind-protect
      (let (port (open-output-file [path: sql permissions: #o600 create: #t]))
        (for-each (lambda (what) (lack! what " (of the database)")) (source-sql! source (or target (source-kind* source)) (lambda (text) (let (b (string->utf8 text)) (write-subu8vector b 0 (u8vector-length b) port)))))
        (close-port port)
        (when (and (source-file source) (not (equal? (source-journal source) "wal"))) (warn "the SQLite database isn't in WAL mode, so nothing could be changed in it while it was copied"))
        ;; which files the database speaks of, and which of them are there right now
        (set! wanted (files-named source on?)) (set! others (others-named source)))
      (close-source! source))
    (let* ((there (filter there? wanted)) (final (or file "standard output")) (new (and file (string-append file ".new-" (hex-encode (random-bytes 4))))) (port (if file (open-output-file [path: new permissions: #o600 create: #t]) ##stdout-port)) (whole? #f))
      (unless (= (length there) (length wanted))
        (let (gone (filter (lambda (w) (not (memq w there))) wanted))
          (warn (number->string (length gone)) " files or repositories that the database names aren't on this server's disk either, so they can't be in the dump:")
          (for-each (lambda (w) (note "    " (car w))) (first-of gone 20)) (when (> (length gone) 20) (note "    …"))))
      ;; a disk that isn't mounted, or another bucket: that isn't a file somebody lost
      (for-each (lambda (area) (when (holds-nothing? area) (lack! "data/" area ": the database names files there, but " (place-words area) " there is none at all: is it the right place, and mounted?")))
                (append (filter (lambda (area) (find (lambda (w) (string-prefix? (string-append "data/" area "/") (car w))) wanted)) '("attachments" "lfs" "packages")) others))
      (for-each (lambda (area) (let (f (area-folder area)) (when (and f (not (member area others)) (named-outside? area f) (not (folder? f))) (lack! "data/" area ": app.ini names the folder " f ", which isn't there: is it mounted?")))) (map car other-names))
      (unwind-protect
        (let*-values (((out finish!) (through (way-of type) (port-writer port) (lambda (_) (note "The archive can't be written to " final)))))
          (let* ((d (make-work (new-archive (if (string=? type "zip") 'zip 'tar) out) (make-hash-table-string) [] lack! (if (on? "verbose") (lambda (name) (note "Adding file " name)) void) (make-u8vector 131072 0))) (data (real (data-path))))
            (add! d "forgejo-db.sql" sql)
            (tell "Adding custom configuration file from " ini) (add! d "app.ini" ini)
            (if (on? "skip-repository") (tell "Skipping local repositories") (begin (tell "Dumping local repositories... " (repositories)) (add-repositories! d)))
            (when (source-file source) (add! d (database-name data) (source-file source)))
            ;; stores of their own names, then what is left of data
            (store! d "lfs" (and (on? "skip-lfs-data") "Skipping LFS data") tell)
            (store! d "attachments" (and (on? "skip-attachment-data") "Skipping attachment data") tell)
            (store! d "packages" (cond ((on? "skip-package-data") "Skipping package data") ((not (packages-on?)) "Package registry not enabled - skipping") (else #f)) tell)
            (for-each (lambda (area) (unless (area-folder area) (store! d area (and (string=? area "repo-archive") (on? "skip-repo-archives") "Skipping repository archives data") tell))) other-areas)
            (tell "Packing data directory..." data)
            (set! (work-skip d) (append (map real (append (left-aside on? tell) (if file [new file] []) [temp])) (database-files)))
            (when (folder? data) (walk! d "data" data #t))
            (for-each (lambda (p) (when (file-exists? (cdr p)) (unless (under? data (real (cdr p))) (tell "Adding " (cdr p) ", which is outside of the data directory, as " (car p)) (if (folder? (cdr p)) (walk! d (car p) (real (cdr p)) #f) (add! d (car p) (cdr p)))))) (elsewhere))
            (set! (work-skip d) (append (map real (if file [new file] [])) [temp] (database-files)))
            (let (custom (real (custom-path)))
              (cond ((on? "skip-custom-dir") (tell "Skipping custom directory")) ((not (folder? custom)) (tell "Custom dir " custom " doesn't exist, skipped")) ((and (under? data custom) (folder? data)) (tell "Custom dir " custom " is inside data dir " data ", skipped"))
                    (else (tell "Packing custom directory..." custom) (walk! d "custom" custom #f))))
            (let (log (log-folder)) (cond ((on? "skip-log") (tell "Skipping log files")) ((folder? log) (walk! d "log" (real log) #f))))
            (archive-end! (work-archive d)) (finish!)
            (force-output port)
            (for-each (lambda (w) (unless (hash-key? (work-names d) (car w)) (lack! (car w) ", which was there when the database was read"))) there)
            (for-each (lambda (w) (warn w)) (not-in-files ini))
            (when file (close-port port) (rename-file new file))
            (set! whole? #t)
            (tell "Finished dumping " (if file (string-append "in file " file) "to stdout"))
            (reverse lacks)))
        (unless whole? (when file (with-catch void (lambda () (close-port port))) (with-catch void (lambda () (delete-file new)))))))))
(def (source-kind* s) (if (source-file s) 'sqlite3 'postgres))
(def (first-of l n) (if (or (null? l) (zero? n)) [] (cons (car l) (first-of (cdr l) (- n 1)))))
(def (database-file) (setting "database.PATH" (string-append (data-path) "/forgejo.db")))
(def (sqlite-here?) (member (string-downcase (setting "database.DB_TYPE" "sqlite3")) '("sqlite3" "sqlite")))
(def (database-files) (if (sqlite-here?) (let (f (real (database-file))) (cons f (map (cut string-append f <>) '("-wal" "-shm" "-journal")))) []))
(def (database-name data) (let (f (real (database-file))) (if (under? data f) (string-append "data/" (substring f (+ 1 (string-length data)) (string-length f))) (string-append "data/" (path-strip-directory f)))))
(def (log-folder) (setting "log.ROOT_PATH" (string-append (work-path) "/log")))

;; (name in the archive . path) of all the files and repositories that the database, as it was read, says are there; #f for a path: in S3
(def (there? w) (if (cdr w) (file-exists? (cdr w)) (let* ((n (substring (car w) 5 (string-length (car w)))) (i (string-index n #\/))) (hash-key? (names-away (substring n 0 i)) (substring n (+ i 1) (string-length n))))))
(def away-names (make-hash-table-string))
(def (names-away area) (or (hash-get away-names area) (let (h (make-hash-table-string)) (for-each (lambda (n) (hash-put! h n #t)) (with-catch (lambda (e) (error (trouble-words e))) (lambda () (kept-names area)))) (hash-put! away-names area h) h)))
;; of the areas whose files aren't looked for one by one: how the database says that there are any, and where app.ini names their folder itself
(def other-names
  '(("avatars" "SELECT avatar FROM \"user\" WHERE use_custom_avatar AND avatar <> '' LIMIT 1" ("picture" "AVATAR_UPLOAD_PATH") ("avatar" "PATH") ("storage.avatars" "PATH"))
    ("repo-avatars" "SELECT avatar FROM repository WHERE avatar <> '' LIMIT 1" ("picture" "REPOSITORY_AVATAR_UPLOAD_PATH") ("repo-avatar" "PATH") ("storage.repo-avatars" "PATH"))
    ("actions_log" "SELECT log_filename FROM action_task WHERE log_in_storage AND NOT log_expired AND log_filename <> '' LIMIT 1" ("storage.actions_log" "PATH"))
    ("actions_artifacts" "SELECT storage_path FROM action_artifact WHERE status = 2 AND storage_path <> '' LIMIT 1" ("actions.artifacts" "PATH") ("storage.actions_artifacts" "PATH"))))
(def (others-named source) (filter-map (lambda (o) (and (pair? (source-lines source (cadr o))) (car o))) other-names))
;; the usual place, said once more, is none of its own: a server without any pictures has no folder for them
(def (named-outside? area folder) (and (find (lambda (k) (not (string=? (own (car k) (cadr k)) ""))) (cddr (assoc area other-names))) (not (under? (real (data-path)) (real folder)))))
(def (holds-nothing? area)
  (def (empty? f) (not (and (folder? f) (find (lambda (n) (not (string=? n "tmp"))) (names-in f)))))
  (with-catch (lambda (_) #f)                 ; one that can't be read is said when it is packed
    (lambda ()
      (let (f (area-folder area))
        (if f (and (empty? f) (or (not (member area '("avatars" "repo-avatars"))) (empty? (string-append (data-path) "/" area)))) ; where pictures were before [picture] was read
          (zero? (hash-length (names-away area))))))))
(def (place-words area) (let (f (area-folder area)) (if f (string-append "in " f) "in S3")))
(def (files-named source on?)
  (let ((slices (lambda (s) (string-append (substring s 0 2) "/" (substring s 2 4) "/"))) (hex? (lambda (s) (rx-find "^[0-9a-f]{64}$" s))) (path-of (lambda (folder name) (and folder (string-append folder "/" name)))))
    (append
     (if (on? "skip-repository") []
       (map (lambda (r) (let (n (string-append (string-downcase (vector-ref r 0)) "/" (vector-ref r 1) ".git")) (cons (string-append "repos/" n) (path-of (repositories) n)))) (source-lines source "SELECT owner_name, lower_name FROM repository ORDER BY id")))
     (if (on? "skip-attachment-data") []
       (map (lambda (u) (let (n (string-append (substring u 0 1) "/" (substring u 1 2) "/" u)) (cons (string-append "data/attachments/" n) (path-of (area-folder "attachments") n))))
            (filter (lambda (u) (rx-find "^[0-9a-f-]{36}$" u)) (map text-of (source-lines source "SELECT uuid FROM attachment WHERE external_url IS NULL OR external_url = ''")))))
     (if (on? "skip-lfs-data") []
       (map (lambda (o) (let (n (string-append (slices o) (substring o 4 64))) (cons (string-append "data/lfs/" n) (path-of (area-folder "lfs") n)))) (filter hex? (source-lines source "SELECT DISTINCT oid FROM lfs_meta_object"))))
     (if (or (on? "skip-package-data") (not (packages-on?))) []
       (map (lambda (h) (let (n (string-append (slices h) h)) (cons (string-append "data/packages/" n) (path-of (area-folder "packages") n)))) (filter hex? (source-lines source "SELECT DISTINCT hash_sha256 FROM package_blob")))))))
(def (text-of v) (if (string? v) v ""))

;; folders of data that go elsewhere or nowhere
(def (left-aside on? tell)
  (let (in-data (lambda (p) (if (string-prefix? "/" p) p (string-append (data-path) "/" p))))
    (append (filter-map area-folder '("lfs" "attachments" "packages")) [(repositories) (log-folder) (string-append (data-path) "/sessions") (in-data (setting "session.PROVIDER_CONFIG" "sessions")) (string-append (data-path) "/tmp")]
            (if (on? "skip-index") (begin (tell "Skipping bleve index data") (let* ((at (lambda (key usual) (let (p (setting key (string-append (data-path) usual))) (if (string-prefix? "/" p) p (string-append (work-path) "/" p))))) (code (at "indexer.REPO_INDEXER_PATH" "/indexers/repos.bleve")))
                                                                                       [(at "indexer.ISSUE_INDEXER_PATH" "/indexers/issues.bleve") code (string-append (path-directory* code) "/forgerbil-code")])) []) ; the last: our own, code-index.ss
            (if (on? "skip-repo-archives") (begin (tell "Skipping repository archives data") (filter values [(area-folder "repo-archive")])) []))))
;; what app.ini may keep outside of the data folder: Forgejo's own dump forgets these
(def (elsewhere)
  (let (in-data (lambda (p) (if (string-prefix? "/" p) p (string-append (data-path) "/" p))))
    (append (filter-map (lambda (area) (let (f (area-folder area)) (and f (cons (string-append "data/" area) f)))) '("avatars" "repo-avatars" "actions_log" "actions_artifacts"))
            [(cons "data/home" (in-data (setting "git.HOME_PATH" "home")))]
            (append-map (lambda (k) (let (p (in-data (string-trim k))) [(cons (string-append "data/ssh/" (path-strip-directory p)) p) (cons (string-append "data/ssh/" (path-strip-directory p) ".pub") (string-append p ".pub"))])) (string-split (setting "server.SSH_SERVER_HOST_KEYS" "ssh/gitea.rsa,ssh/gogs.rsa") #\,))
            (map (lambda (p) (cons (string-append "data/jwt/" (path-strip-directory p)) p)) [(in-data (setting "oauth2.JWT_SIGNING_PRIVATE_KEY_FILE" "jwt/private.pem"))]))))
(def (append-map f l) (if (null? l) [] (append (f (car l)) (append-map f (cdr l)))))
;; what a server needs besides these files, in words. Names only, never what they say
(def (not-in-files ini)
  (let ((said (filter-map (lambda (p) (and (rx-find "^(FORGEJO|GITEA)__" (car p)) (not (string=? (car p) "FORGEJO__DEFAULT__WORK_PATH")) (car p))) (get-environment-variables))))
    (append (if (null? said) [] [(string-append "the dump's app.ini doesn't have what the environment says: keep these yourself: " (string-join said ", "))])
            (filter-map (lambda (k) (let (uri (setting (string-append k "_URI") "")) (and (not (string=? uri "")) (string-append "app.ini reads " k " from a file of its own, which isn't in the dump unless it lies in data: " uri))))
                        '("security.SECRET_KEY" "security.INTERNAL_TOKEN" "server.LFS_JWT_SECRET" "oauth2.JWT_SECRET" "database.PASSWD" "mailer.PASSWD")))))

;;; Files into the archive. names: what is in there; skip: paths that don't go in

(defstruct work (archive names skip lack each buffer) final: #t)
(def (info path follow?) (with-catch (lambda (e) (if (no-such-file-or-directory-exception? e) #f (raise e))) (lambda () (file-info path follow?))))
(def (folder? path) (let (i (with-catch false (lambda () (file-info path)))) (and i (eq? (file-info-type i) 'directory))))
(def (real path) (let (p (if (file-exists? path) (path-normalize path) (path-expand path))) (if (and (> (string-length p) 1) (string-suffix? "/" p)) (without-end p "/") p)))
(def (under? folder path) (or (string=? folder path) (string-prefix? (string-append folder "/") path)))
(def (names-in path) (list-sort string<? (directory-files [path: path ignore-hidden: 'dot-and-dot-dot])))
(def (seconds-of i) (max 0 (inexact->exact (floor (time->seconds (file-info-last-modification-time i))))))
(def (mode-of i) (bitwise-and (file-info-mode i) #o777))
(def (why e) (cond ((Error? e) (Error-message e)) ((os-exception? e) (err-code->string (os-exception-code e))) (else (call-with-output-string (cut display-exception e <>)))))

;; the areas of the storage that are only gone to when they are in S3: their folders are found with the data
(def other-areas '("avatars" "repo-avatars" "repo-archive" "actions_log" "actions_artifacts"))
(def (store! d area skip tell)
  (let ((name (string-append "data/" area)) (path (area-folder area)))
    (cond
     (skip (tell skip))
     (path (when (folder? path) (set! (work-skip d) [(string-append (real path) "/tmp")]) (walk! d name (real path) #f) (set! (work-skip d) [])))
     (else                                  ; from S3, one after the other by way of a file here
      (tell "Fetching " name " from S3...")
      (let (l (with-catch (lambda (e) ((work-lack d) name ": S3 doesn't say what is there, " (trouble-words e)) []) (lambda () (hash-keys (names-away area)))))
        (for-each
         (lambda (n)
           (let ((begun? #f) (to (string-append name "/" n)))
             (with-catch (lambda (e) (if begun? (raise e) ((work-lack d) to ": it can't be fetched from S3, " (trouble-words e))))
               (lambda () (with-kept-file area n (lambda (p) (set! begun? #t) (unless (add! d to p) ((work-lack d) to ": it was fetched from S3 and is gone again; was the server started meanwhile?"))))))))
         (list-sort string<? l)))))))
;; a folder and all in it. What went between its being listed and read was deleted meanwhile. top?: of data itself, where earlier dumps may lie
(def (walk! d name path top?)
  (let (i (info path #f))
    (when i
      (folder! d name i)
      (for-each
       (lambda (n)
         (let (p (string-append path "/" n))
           (cond ((member p (work-skip d)))
                 ((rx-find "^\\.forgejo-dump-[0-9a-f]{16}$" n) (note "WARNING: " p " is what a dump that was broken off left, not in this one: delete it"))
                 ((and top? (rx-find "^forgejo-dump-[0-9]+\\.(zip|tar)(\\.|$)" n)) (note "WARNING: an earlier dump isn't in this one: " p))
                 (else (entry! d (string-append name "/" n) p)))))
       (listed d name path)))))
(def (listed d name path) (with-catch (lambda (e) (unless (no-such-file-or-directory-exception? e) ((work-lack d) name ": the folder can't be read, " (why e))) []) (lambda () (names-in path))))
(def (folder! d name i) (unless (hash-key? (work-names d) name) (hash-put! (work-names d) name #t) (archive-folder! (work-archive d) name (mode-of i) (seconds-of i))))
(def (entry! d name path)                   ; => #f when it isn't there any more
  (let (i (info path #f))
    (case (and i (file-info-type i))
      ((#f) #f)
      ((directory) (walk! d name path #f) #t)
      ((regular) (add! d name path))
      ((symbolic-link)                      ; what it leads to, when that is a file, as Forgejo does it
       (let (to (with-catch false (lambda () (file-info path))))
         (cond ((and to (eq? (file-info-type to) 'regular)) (add! d name path)) ;; one that is packed by its own name isn't lacking: LFS on another disk, say
               (to (let (r (real path)) (unless (or (member r (work-skip d)) (find (lambda (p) (and (string=? (car p) name) (string=? (real (cdr p)) r))) (elsewhere))) ((work-lack d) name ": a link that leads to a folder")))) (else (note "WARNING: " name " is a link that leads nowhere, left out"))) #t))
      (else #t))))                          ; sockets and pipes hold nothing
;; a file, as long as it is when it is opened: one that grows is cut there, one that shrinks is filled up and said. => #f when it isn't there any more
(def (add! d name path)
  (with-catch
   (lambda (e) (cond ((no-such-file-or-directory-exception? e) #f) ((unread? e) ((work-lack d) name ": it can't be read, " (why (unread-why e))) #t) (else (raise e))))
   (lambda ()
     (let* ((i (file-info path)) (size (file-info-size i)) (in (with-catch (lambda (e) (raise (if (no-such-file-or-directory-exception? e) e (make-unread e)))) (lambda () (open-input-file path)))) (b (work-buffer d)))
       (unwind-protect
         (begin
           ((work-each d) name) (hash-put! (work-names d) name #t)
           (archive-file! (work-archive d) name size (mode-of i) (seconds-of i)
             (lambda (take)
               (let loop ((left size) (ok? #t))
                 (when (> left 0)
                   (let* ((most (min left (u8vector-length b))) (n (if ok? (with-catch (lambda (_) 0) (lambda () (read-subu8vector b 0 most in most))) 0)))
                     (if (and ok? (> n 0)) (begin (take b 0 n) (loop (- left n) #t))
                       (begin
                         (when ok? ((work-lack d) name ": it became shorter or couldn't be read to its end; filled up with zeros") (u8vector-fill! b 0))
                         (take b 0 most) (loop (- left most) #f)))))))))
         (close-port in))
       #t))))
(defstruct unread (why) final: #t)

;;; Repositories. git may change one while it is read. Branches first and what they lead to afterwards, so that nothing is named that isn't there

(def (add-repositories! d)
  (let (root (real (repositories)))
    (when (folder? root)
      (folder! d "repos" (file-info root))
      (for-each
       (lambda (owner)
         (let ((path (string-append root "/" owner)) (name (string-append "repos/" owner)))
           (cond ((string-prefix? ".forgerbil-" owner)) ; one that is being made or deleted
                 ((not (folder? path)) (entry! d name path))
                 (else (folder! d name (file-info path))
                       (for-each (lambda (n) (let ((p (string-append path "/" n)) (to (string-append name "/" n))) (if (and (folder? p) (file-exists? (string-append p "/HEAD")) (folder? (string-append p "/objects"))) (whole-repository! d to p) (entry! d to p)))) (listed d name path))))))
       (listed d "repos" root)))))
;; its folder has to be the same one afterwards: one deleted, renamed or given away meanwhile is here in part only
(def (whole-repository! d name path)
  (let* ((which (lambda () (let (i (info path #t)) (and i (cons (file-info-device i) (file-info-inode i)))))) (before (which)))
    (when before ; when it is gone already, it is said at the end
      (add-repository! d name path)
      (unless (equal? before (which)) ((work-lack d) name ": it was deleted or moved while it was read, so what is here of it isn't whole")))))
(def (add-repository! d name path)
  (let ((in (lambda (n) (string-append path "/" n))) (to (lambda (n) (string-append name "/" n))))
    (folder! d name (file-info path))
    (when (file-exists? (in "refs")) (refs! d (to "refs") (in "refs")))
    (entry! d (to "packed-refs") (in "packed-refs")) ; after the loose ones: a branch only goes from there into here
    (for-each (lambda (n) (unless (or (member n '("refs" "packed-refs" "objects")) (string-suffix? ".lock" n)) (entry! d (to n) (in n)))) (listed d name path))
    ;; single objects before packs, for the same reason; a pack that goes while this reads has become a part of a new one
    (let ((objects (in "objects")) (named (to "objects")))
      (when (folder? objects)
        (folder! d named (file-info objects))
        (for-each (lambda (n) (unless (or (string=? n "pack") (rx-find "^(incoming-|tmp_)" n)) (let (i (info (string-append objects "/" n) #f)) (if (and i (eq? (file-info-type i) 'directory)) (loose! d (string-append named "/" n) (string-append objects "/" n) i) (entry! d (string-append named "/" n) (string-append objects "/" n)))))) (listed d named objects))
        (let ((packs (string-append objects "/pack")) (named (string-append named "/pack")))
          (when (folder? packs)
            (folder! d named (file-info packs))
            (let again ((times 1))
              (let (gone? #f)
                (for-each (lambda (n) (unless (or (rx-find "^(tmp_|\\.tmp-|multi-pack-index)" n) (string-suffix? ".lock" n) (hash-key? (work-names d) (string-append named "/" n))) (unless (entry! d (string-append named "/" n) (string-append packs "/" n)) (set! gone? #t)))) (listed d named packs))
                (when (and gone? (folder? packs)) (if (< times 6) (again (+ times 1)) ((work-lack d) name ": git went on packing it anew while it was read, some of it may be missing")))))))))))
(def (loose! d name path i) (folder! d name i) (for-each (lambda (n) (unless (string-prefix? "tmp_" n) (entry! d (string-append name "/" n) (string-append path "/" n)))) (listed d name path)))
(def (refs! d name path)
  (let (i (info path #f))
    (cond ((not i)) ((eq? (file-info-type i) 'directory) (folder! d name i) (for-each (lambda (n) (refs! d (string-append name "/" n) (string-append path "/" n))) (listed d name path))) ((string-suffix? ".lock" name)) (else (entry! d name path)))))
