;;; packages.ss: packages, their versions and files as rows, and where the files lie: the storage's area "packages", ab/cd/<sha256>, each once, however many
;;; packages have it (models/packages, services/packages). A SECURITY BOUNDARY: who may is `package-mode`, asked by everybody who calls;
;;; a file is only given out through a version of a package that who asks may read.
(import "../text/lists" :std/io :std/string/misc "../text/patterns" :std/encoding/hex :std/encoding/json (only-in :std/crypto/random random-bytes) :std/crypto/digest
        "../template/value" "settings" "helpers" "db" (only-in "quota" bytes-setting enough-room!) "model" "events" (only-in "web" log-line) "storage" (only-in "projects" org-unit-mode owner-type) (only-in "issue-write" insert! id-of))
(export #t)

(def (packages-on?) (setting-on? "packages.ENABLED" #t))
;; type => its name as shown, its picture
(def package-types
  '(("alpine" "Alpine" "gitea-alpine") ("arch" "Arch" "gitea-arch") ("cargo" "Cargo" "gitea-cargo") ("chef" "Chef" "gitea-chef") ("composer" "Composer" "gitea-composer") ("conan" "Conan" "gitea-conan") ("conda" "Conda" "gitea-conda")
    ("container" "Container" "octicon-container") ("cran" "CRAN" "gitea-cran") ("debian" "Debian" "gitea-debian") ("generic" "Generic" "octicon-package") ("go" "Go" "gitea-go") ("helm" "Helm" "gitea-helm") ("maven" "Maven" "gitea-maven")
    ("npm" "npm" "gitea-npm") ("nuget" "NuGet" "gitea-nuget") ("pub" "Pub" "gitea-pub") ("pypi" "PyPI" "gitea-python") ("rpm" "RPM" "gitea-rpm") ("alt" "ALT" "gitea-alt") ("rubygems" "RubyGems" "gitea-rubygems") ("swift" "Swift" "gitea-swift")
    ("vagrant" "Vagrant" "gitea-vagrant")))
(def (type-title type) (let (t (assoc type package-types)) (if t (cadr t) type)))
(def (lower-name name type) (if (string=? type "maven") name (string-downcase name)))

;;; Who may: 0 nothing, 1 read, 2 write, more. Of an organisation as its teams' unit for packages says

(def (package-mode u owner)
  (if (and (not u) (setting-on? "service.REQUIRE_SIGNIN_VIEW" #f)) 0
    (cond ((actions-user? u) (let (r (repo-by-id (hash-get u 'task_repo_id))) (cond ((and r (eqv? (hash-ref r 'owner_id) (id-of owner))) (if (hash-get u 'task_reads_only) (if (eqv? (hash-ref owner 'visibility) 2) 0 1) 2)) ((eqv? (hash-ref owner 'visibility) 0) 1) (else 0)))) ; a job: its repository's owner's
      ((and u (on? (hash-ref u 'is_admin))) 4) ((eqv? (hash-ref owner 'type) 1) (max (org-unit-mode u owner 9) (general-mode u owner) (if (sees-owner? u owner) 1 0))) ((and u (eqv? (id-of u) (id-of owner))) 4) ((sees-owner? u owner) 1) (else 0))))

;; what somebody's teams may do as a whole counts too, as in Forgejo: older ones say it that way
(def (general-mode u org) (or (and u (value "SELECT max(team.authorize) FROM team JOIN team_user ON team_user.team_id = team.id WHERE team.org_id = ? AND team_user.uid = ?" (id-of org) (id-of u))) 0))

;;; Files. All go through a file aside, read as they come, and are known by five digests

(def (uploads-folder) (let (s (setting "packages.CHUNKED_UPLOAD_PATH" "tmp/package-upload")) (if (string-prefix? "/" s) s (string-append (data-path) "/" s))))
(def (blob-place sha256)
  (unless (and (string? sha256) (rx-find "^[0-9a-f]{64}$" sha256)) (error "not the name of a package's file" sha256))
  (string-append (substring sha256 0 2) "/" (substring sha256 2 4) "/" sha256))
(defstruct taken (path size md5 sha1 sha256 sha512 blake2b) final: #t)
;; fill: (lambda (take) …), take: (lambda (buffer how-many) …). => a taken, 'big when more than `most` came
(def (take-aside! fill most)
  (let* ((path (aside-in "packages")) (got 0) (big? #f) (ds (list (Digest::md5) (Digest::sha1) (Digest::sha256) (Digest::sha512) (Digest::blake2b512))))
    (try
     (using (writer (open-file-writer path) : Writer)
       (unwind-protect
         (let/cc stop
           (fill (lambda (b n) (set! got (+ got n)) (when (and most (> got most)) (set! big? #t) (stop #f)) (when (> n 0) (for-each (lambda (d) (digest-update! d b 0 n)) ds) (writer.write b 0 n)))))
         (writer.close)))
     (catch (e) (forget-aside! path) (raise e)))
    (if big? (begin (forget-aside! path) 'big) (with ([a b c d e] (map (lambda (d) (hex-encode (digest-final! d))) ds)) (make-taken path got a b c d e)))))
(def (take-bytes! bytes) (take-aside! (lambda (take) (take bytes (u8vector-length bytes))) #f))
(def (file-fill path) (lambda (take) (call-with-file-reader path (lambda ((r : Reader)) (let (b (make-u8vector 65536)) (let loop () (let (n (r.read b 0 65536 0)) (when (> n 0) (take b n) (loop)))))))))
;; use: (lambda (taken) …); the file aside is gone afterwards, unless it was kept
(def (with-taken fill most use) (let (t (take-aside! fill most)) (if (eq? t 'big) (use t) (unwind-protect (use t) (forget-aside! (taken-path t))))))
(def (taken-bytes t) (read-bytes (taken-path t)))
(def (read-bytes path) (let* ((parts []) (_ ((file-fill path) (lambda (b n) (set! parts (cons (subu8vector b 0 n) parts)))))) (u8vector-concatenate (reverse parts))))

(def package-lock (make-mutex 'packages))          ; held while rows and files change together, so that no file goes that somebody just got
;; files that got their place in a change that fails go again, unless a row still has them
(def placed [])
(def (changing-packages proc)
  (if (away? "packages") (changing-away proc)
    (with-lock package-lock
      (lambda ()
        (set! placed [])
        (with-catch (lambda (e) (unless (unsettled? e) (for-each gone-with-its-row! placed)) (raise e)) ; a change of which nobody knows whether it is in: a file too many does no harm
          (lambda () (in-transaction proc)))))))
(def (gone-with-its-row! name)              ; with the store held
  (with-catch (lambda (e) (log-line "error: could not be removed: packages/" name ": " (trouble-words e))) ; the database may have gone too: then it stays
    (lambda () (unless (or (value "SELECT id FROM package_blob WHERE hash_sha256 = ? LIMIT 1" name) (held? "packages" (blob-place name))) (forget-now! "packages" (blob-place name))))))

;; With the files in S3, which must not be asked within the transaction: proc is run, and what it wants to keep or read is only noted. When it
;; was anything, the transaction is undone, the files are sent and fetched, and proc runs again and finds all it wants. So proc may change
;; rows only, and says the same when it runs twice. An index is made before (`index-anew!`)
(defstruct change (ready bytes wanted) final: #t) ; ready: names of files that are in S3 for sure; bytes: name => what was fetched; wanted: ((name size . path-aside) …), ((name) …) to be fetched
(def changing (make-parameter #f))
(def (changing-away proc)
  (let (c (make-change (make-hash-table-string) (make-hash-table-string) []))
    (def done? #f) (def result #f)          ; done?: or nobody knows: then no file goes
    (def (forget-noted!) (for-each (lambda (w) (when (pair? (cdr w)) (forget-aside! (cddr w)))) (change-wanted c)) (change-wanted-set! c []))
    (def (round)                            ; => is it done; with the store held
      (set! result
        (in-transaction
         (lambda ()
           (let (v (with-catch (lambda (e) (raise (if (eq? e c) 'again e))) (lambda () (parameterize ((changing c)) (proc)))))
             (unless (null? (change-wanted c)) (raise 'again)) v)))) #t)
    (def (try-it) (with-catch (lambda (e) (when (unsettled? e) (set! done? #t)) (if (eq? e 'again) #f (raise e))) round))
    (def (settle! alone)                    ; what was noted; alone: calls with the store held, or just calls when it is held already
      (for-each
       (lambda (w)
         (let* ((name (car w)) (place (blob-place name)))
           (unless (hash-get (change-ready c) name) (alone (lambda () (hold! "packages" place))) (hash-put! (change-ready c) name 'held))
           (if (null? (cdr w)) (hash-put! (change-bytes c) name (or (kept-whole "packages" place) (error "a package's file is missing" name)))
             (begin (unless (eqv? (cadr w) (kept-size "packages" place)) (put-away! "packages" place (cddr w) name)) (hash-put! (change-ready c) name 'there)))))
       (reverse (change-wanted c)))
      (forget-noted!))
    (def (over! alone) (alone (lambda () (let (names (hash-keys (change-ready c))) (for-each (lambda (name) (let-go! "packages" (blob-place name))) names) (unless done? (for-each gone-with-its-row! names))))))
    (def (locked thunk) (with-lock package-lock thunk))
    (unwind-protect
      (let loop ((n 1))
        (cond
         ((locked try-it) (set! done? #t))
         ((< n 3) (settle! locked) (loop (+ n 1)))
         (else                              ; others change the same all the time: they wait now
          (settle! locked)
          (locked (lambda () (let last ((n n)) (cond ((try-it) (set! done? #t)) ((> n 6) (error "a package's files can't be settled")) (else (settle! (lambda (thunk) (thunk))) (last (+ n 1))))))))))
      (forget-noted!) (over! locked))
    result))
(def (want! c name . more) (change-wanted-set! c (cons (cons name (if (pair? more) (cons (car more) (cadr more)) [])) (change-wanted c))))
;; what a package's file holds, for a small one
(def (blob-bytes b)
  (let ((c (changing)) (name (hash-ref b 'hash_sha256)))
    (cond ((not c) (or (kept-whole "packages" (blob-place name)) (error "a package's file is missing" name))) ((hash-get (change-bytes c) name)) (else (want! c name) (raise c)))))
(def (blob-by-id id) (row "SELECT * FROM package_blob WHERE id = ?" id))
(def (blob-there? b) (or (away? "packages") (and (kept-size "packages" (blob-place (hash-ref b 'hash_sha256))) #t))) ; what has a row is in S3: that is only asked when it is read
;; call with the store held; => its row
(def (keep-blob! t)
  (using (t : taken)
    (unless (changing) (young-again! "packages" (blob-place t.sha256))) ; before the row is asked for or made
    (let* ((there (row "SELECT * FROM package_blob WHERE hash_sha256 = ? AND size = ? AND hash_sha512 = ? AND hash_md5 = ?" t.sha256 t.size t.sha512 t.md5)) (place (blob-place t.sha256)) (c (changing))
           (b (or there (blob-by-id (insert! "package_blob" 'size t.size 'hash_md5 t.md5 'hash_sha1 t.sha1 'hash_sha256 t.sha256 'hash_sha512 t.sha512 'hash_blake2b t.blake2b 'created_unix (current-seconds))))))
      (cond
       ((not c) (unless (kept-size "packages" place) (put-away! "packages" place t.path) (set! placed (cons t.sha256 placed))))
       ((or (eq? 'there (hash-get (change-ready c) t.sha256)) (find (lambda (w) (and (string=? (car w) t.sha256) (pair? (cdr w)))) (change-wanted c))) (void))
       (else (let (path (aside-in "packages")) (create-link t.path path) (want! c t.sha256 t.size path)))) ; t's own file may be gone by then
      b)))

;;; Properties

(def of-version 0) (def of-file 1) (def of-package 2)
(def (property! kind id name value) (insert! "package_property" 'ref_type kind 'ref_id id 'name name 'value value))
(def (properties kind id) (rows "SELECT name, value FROM package_property WHERE ref_type = ? AND ref_id = ? ORDER BY id" kind id))
(def (property kind id name) (value "SELECT value FROM package_property WHERE ref_type = ? AND ref_id = ? AND name = ? ORDER BY id LIMIT 1" kind id name))
(def (forget-properties! kind id . name) (if (pair? name) (run! "DELETE FROM package_property WHERE ref_type = ? AND ref_id = ? AND name = ?" kind id (car name)) (run! "DELETE FROM package_property WHERE ref_type = ? AND ref_id = ?" kind id)))

;;; Packages and versions

(def (package-by-id id) (row "SELECT * FROM package WHERE id = ?" id))
(def (package-named owner type name) (row "SELECT * FROM package WHERE owner_id = ? AND type = ? AND lower_name = ? AND is_internal = 0" (id-of owner) type (lower-name name type)))
(def (version-by-id id) (row "SELECT * FROM package_version WHERE id = ?" id))
(def version-from " FROM package_version JOIN package ON package.id = package_version.package_id WHERE package_version.is_internal = 0 ")
(def (versions-where condition . given) (apply rows (string-append "SELECT package_version.*" version-from condition) given))
(def (version-named owner type name version) (row (string-append "SELECT package_version.*" version-from "AND package.owner_id = ? AND package.type = ? AND package.lower_name = ? AND package_version.lower_version = ?") (id-of owner) type (lower-name name type) (string-downcase version)))
(def (versions-of p) (rows "SELECT * FROM package_version WHERE package_id = ? AND is_internal = 0 ORDER BY created_unix DESC, id DESC" (id-of p)))
(def (versions-named owner type name) (let (p (package-named owner type name)) (if p (versions-of p) [])))
(def (files-of v) (rows "SELECT * FROM package_file WHERE version_id = ? ORDER BY id" (id-of v)))
(def (file-named v name (key "")) (row "SELECT * FROM package_file WHERE version_id = ? AND lower_name = ? AND composite_key = ?" (id-of v) (string-downcase name) key))
(def (metadata v) (let (s (text (hash-ref v 'metadata_json))) (let (h (with-catch (lambda (_) #f) (lambda () (string->json s (JSONReadOptions object-as-hash: #t))))) (if (hash-table? h) h (make-hash-table)))))

(def (count-size! version-id) (run! "UPDATE package_version SET total_size = (SELECT coalesce(sum(package_blob.size), 0) FROM package_file JOIN package_blob ON package_blob.id = package_file.blob_id WHERE package_file.version_id = ?) WHERE id = ? AND is_internal = 0" version-id version-id))
;; What follows is called in `changing-packages`. A refusal is raised as (fault status words)
(defstruct fault (status words) final: #t)
(def (check-names! . names)
  (for-each (lambda (s) (when (> (string-length s) 255) (raise (make-fault 400 "This name is too long")))) names) ; PostgreSQL's columns take no more
  (when (find (lambda (s) (rx-find "^(?:.*/)?\\.\\.?(?:[^A-Za-z0-9_].*)?$" s)) names) (raise (make-fault 400 "This name leads elsewhere"))))
(def (package! owner type name semver? properties*) ; => its row, made when there is none
  (or (row "SELECT * FROM package WHERE owner_id = ? AND type = ? AND lower_name = ?" (id-of owner) type (lower-name name type))
      (let (id (insert! "package" 'owner_id (id-of owner) 'repo_id 0 'type type 'name name 'lower_name (lower-name name type) 'semver_compatible (if semver? 1 0) 'is_internal 0))
        (for-each (lambda (p) (property! of-package id (car p) (cdr p))) properties*) (package-by-id id))))
(def (version-row! p creator-id version internal? metadata-text downloads)
  (version-by-id (insert! "package_version" 'package_id (id-of p) 'creator_id creator-id 'version version 'lower_version (string-downcase version) 'created_unix (current-seconds) 'is_internal (if internal? 1 0) 'metadata_json metadata-text 'download_count downloads 'last_download_unix 0 'total_size 0)))
(def (internal-version! owner type name version)
  (let* ((p (or (row "SELECT * FROM package WHERE owner_id = ? AND type = ? AND lower_name = ?" (id-of owner) type name) (package-by-id (insert! "package" 'owner_id (id-of owner) 'repo_id 0 'type type 'name name 'lower_name name 'semver_compatible 0 'is_internal 1)))))
    (or (row "SELECT * FROM package_version WHERE package_id = ? AND lower_version = ?" (id-of p) version) (version-row! p (id-of owner) version #t "null" 0))))
(def (limit name) (let (s (setting (string-append "packages." name) "-1")) (bytes-setting s)))
(def (check-count! who owner)
  (let (most (string->number (setting "packages.LIMIT_TOTAL_OWNER_COUNT" "-1")))
    (when (and most (> most -1) (not (on? (hash-ref who 'is_admin))) (> (value (string-append "SELECT count(*)" version-from "AND package.owner_id = ?") (id-of owner)) most)) (raise (make-fault 403 "maximum allowed package count exceeded")))))
(def (check-size! who owner type size)
  (unless (on? (hash-ref who 'is_admin))
    (let ((most (limit (string-append "LIMIT_SIZE_" (string-upcase type)))) (all (limit "LIMIT_TOTAL_OWNER_SIZE")))
      (when (and (> most -1) (< most size)) (raise (make-fault 403 "maximum allowed package type size exceeded")))
      (when (and (> all -1) (> (+ size (owner-size owner)) all)) (raise (make-fault 403 "maximum allowed package storage quota exceeded"))))))
(def (owner-size owner) (or (value "SELECT sum(size) FROM package_blob WHERE id IN (SELECT package_file.blob_id FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND (package_version.is_internal = 0 OR package_version.lower_version = '_upload'))" (id-of owner)) 0)) ; what no image names yet counts too
;; => (values version is-it-new). again?: may there be one already
(def (version! who owner type name version semver? metadata-text package-properties version-properties again?)
  (check-names! name version)
  (let* ((p (package! owner type name semver? package-properties)) (old (row "SELECT * FROM package_version WHERE package_id = ? AND lower_version = ?" (id-of p) (string-downcase version))))
    (cond
     ((and old (not again?)) (raise (make-fault 409 "package version already exists")))
     (old (values old #f))
     (else
      (let (v (version-row! p (id-of who) version #f metadata-text 0)) (check-count! who owner) (for-each (lambda (x) (property! of-version (id-of v) (car x) (cdr x))) version-properties) (values v #t))))))
;; a file into a version. over?: may it take the place of one of that name; => its row
(def (add-file! v b name lead? properties* (key "") (over? #f) (type ""))
  (check-names! name key)
  (let* ((low (lower-name name type)) (there (row "SELECT * FROM package_file WHERE version_id = ? AND lower_name = ? AND composite_key = ?" (id-of v) low key)))
    (cond
     ((and there over? (eqv? (hash-ref there 'blob_id) (id-of b))) there)
     ((and there (not over?)) (raise (make-fault 409 "package file already exists")))
     (else
      (when there (drop-file-row! there))
      (let (id (insert! "package_file" 'version_id (id-of v) 'blob_id (id-of b) 'name name 'lower_name low 'composite_key key 'is_lead (if lead? 1 0) 'created_unix (current-seconds)))
        (for-each (lambda (x) (property! of-file id (car x) (cdr x))) properties*) (count-size! (id-of v)) (row "SELECT * FROM package_file WHERE id = ?" id))))))
(def (drop-file-row! f) (forget-properties! of-file (id-of f)) (run! "DELETE FROM package_file WHERE id = ?" (id-of f)) (count-size! (hash-ref f 'version_id)))
(def (drop-version-rows! v) (for-each drop-file-row! (files-of v)) (forget-properties! of-version (id-of v)) (run! "DELETE FROM package_version WHERE id = ?" (id-of v)))
;; to the hooks of its repository, or of its owner: a repository that isn't one (id -1) stands for "none"
(def (tell-package! what who owner p v) (tell! who (or (let (id (or (hash-ref p 'repo_id) 0)) (and (> id 0) (repo-by-id id))) (hash (id -1) (owner_id (id-of owner)))) 'package what p v))

;; Some kinds have indexes made of all their packages, files of a version `_repository` of a package nobody sees. To make one may take long, so it isn't
;; done where the database is held: each change leaves a mark at that version, in its own transaction, which says for which composite keys the index is
;; old, and when it is done `index-anew!` makes them. It reads the marks first, then the rows, outside; then all new files and the end of those marks are
;; one short transaction. One at a time for each owner and kind: who waited for another's often finds its own marks gone, its package being in that one's
;; index already. What changes meanwhile leaves a mark that stays, for who made the change is waiting. What a crash or an error leaves is made
;; with the next change, or by `clean-packages!`, at the start too.
;; make: (lambda (owner version keys put! drop!) …), (put! name key taken properties) => taken, (drop! name key)
(def indexes (make-hash-table))
(def index-mark "forgerbil.index-due")
(def (define-index! type name make) (hash-put! indexes type (cons name make)))
(def (index-due! owner type keys)           ; in the transaction of a change
  (let (it (hash-get indexes type))
    (when (and it (pair? keys))
      (let ((v (internal-version! owner type (car it) "_repository")) (seen (make-hash-table)))
        (for-each (lambda (k) (unless (hash-get seen k) (hash-put! seen k #t) (property! of-version (id-of v) index-mark k))) keys)))))
(def index-locks (make-hash-table)) (def index-locks-lock (make-mutex 'indexes))
(def (index-anew! owner type)               ; when the change is done
  (let (it (hash-get indexes type))
    (when it
      (after-commit!
       (lambda ()
         (with-lock (let (k (cons (id-of owner) type)) (with-lock index-locks-lock (lambda () (or (hash-get index-locks k) (let (m (make-mutex 'index)) (hash-put! index-locks k m) m)))))
           (lambda ()
             (with-catch (lambda (e) (log-line "error: the index of " (hash-ref owner 'name) "'s packages for " (type-title type) " couldn't be made, it is tried again with the next change: " (call-with-output-string (cut display-exception e <>))))
               (lambda () (make-index! owner type it))))))))))
(def (make-index! owner type it)
  (let* ((v (row "SELECT package_version.* FROM package_version JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = ? AND package.lower_name = ? AND package_version.lower_version = '_repository'" (id-of owner) type (car it)))
         (marks (if v (rows "SELECT id, value FROM package_property WHERE ref_type = 0 AND ref_id = ? AND name = ? ORDER BY id" (id-of v) index-mark) [])) (new []) (gone []) (seen (make-hash-table)))
    (when (pair? marks)
      (unwind-protect
       (begin
         ((cdr it) owner v (filter (lambda (k) (and (not (hash-get seen k)) (begin (hash-put! seen k #t) #t))) (map (cut hash-ref <> 'value) marks))
          (lambda (name key t props) (set! new (cons [name key t props] new)) t) (lambda (name key) (set! gone (cons (cons name key) gone))))
         (changing-packages
          (lambda ()
            (when (version-by-id (id-of v)) ; else the owner went meanwhile
              (for-each (lambda (x) (let (f (file-named v (car x) (cdr x))) (when f (drop-file-row! f)))) gone)
              (for-each (lambda (x) (with ([name key t props] x) (add-file! v (keep-blob! t) name #f props key #t type))) (reverse new))
              (for-each (lambda (m) (run! "DELETE FROM package_property WHERE id = ?" (id-of m))) marks)))))
       (for-each (lambda (x) (forget-aside! (taken-path (caddr x)))) new)))))
(def (indexes-left!)                        ; those that something kept from being made
  (for-each (lambda (r) (let (owner (user-by-id (hash-ref r 'owner_id))) (when owner (index-anew! owner (hash-ref r 'type)))))
            (rows "SELECT DISTINCT package.owner_id, package.type FROM package_property JOIN package_version ON package_version.id = package_property.ref_id JOIN package ON package.id = package_version.package_id WHERE package_property.ref_type = 0 AND package_property.name = ?" index-mark)))
(def (composite-keys v) (map (cut hash-ref <> 'composite_key) (files-of v)))

;; the usual way: a package's version with one file. also: (lambda (version) …), what else belongs to the change. => (values version file)
(def (publish! who owner type name version t file-name lead?: (lead? #t) semver?: (semver? #f) metadata: (metadata-text "null") package-properties: (package-properties []) version-properties: (version-properties []) file-properties: (file-properties []) key: (key "") over?: (over? #f) again?: (again? #f) also: (also void))
  (let-values
   (((v f)
     (changing-packages
   (lambda ()
     (let-values (((v new?) (version! who owner type name version semver? metadata-text package-properties version-properties again?)))
       (check-size! who owner type (taken-size t))
       (let (f (add-file! v (keep-blob! t) file-name lead? file-properties key over? type))
         (also v) (index-due! owner type [key])
         (when new? (tell-package! "created" who owner (package-by-id (hash-ref v 'package_id)) (version-by-id (id-of v))))
         (values v f)))))))
   (index-anew! owner type) (values v f)))
(def (remove-version! who owner v)
  (let ((type (hash-ref (package-by-id (hash-ref v 'package_id)) 'type)))
    (changing-packages
     (lambda () (when (version-by-id (id-of v)) (tell-package! "deleted" who owner (package-by-id (hash-ref v 'package_id)) v) (index-due! owner type (composite-keys v)) (drop-version-rows! v))))
    (index-anew! owner type)))
;; a file, and its version with the last of them
(def (remove-file! who owner v f)
  (let (type (hash-ref (package-by-id (hash-ref v 'package_id)) 'type))
    (changing-packages
     (lambda ()
       (drop-file-row! f) (index-due! owner type [(hash-ref f 'composite_key)])
       (unless (value "SELECT id FROM package_file WHERE version_id = ? LIMIT 1" (id-of v)) (tell-package! "deleted" who owner (package-by-id (hash-ref v 'package_id)) v) (drop-version-rows! v))))
    (index-anew! owner type)))
(def (loaded! f) (when (on? (hash-ref f 'is_lead)) (run! "UPDATE package_version SET download_count = download_count + 1, last_download_unix = ? WHERE id = ?" (current-seconds) (hash-ref f 'version_id))))
(def (remove-packages-of! owner)            ; all, before an account goes; not in a transaction
  (changing-packages
   (lambda ()
     (for-each (lambda (p) (for-each drop-version-rows! (rows "SELECT * FROM package_version WHERE package_id = ?" (id-of p))) (forget-properties! of-package (id-of p)) (run! "DELETE FROM package WHERE id = ?" (id-of p))) (rows "SELECT * FROM package WHERE owner_id = ?" (id-of owner)))
     (run! "DELETE FROM package_cleanup_rule WHERE owner_id = ?" (id-of owner)))))

;;; Rules: which old versions go by themselves

;; Go's (?i)\A…\z. => a matcher, or #f: this isn't a pattern
(def (pattern s) (with-catch (lambda (_) #f) (lambda () (let (rx (rx-compile (string-append "^(?i:" s ")$"))) (lambda (t) (and (rx-find rx t) #t))))))
(def (digest? s) (and (rx-find "^sha256:[0-9a-f]{64}$" s) #t))
(def (rule-targets rule)                    ; => [(package . version) …]
  (let* ((at (current-seconds)) (day 86400) (before (lambda (k) (- at (* day (hash-ref rule k))))) (match-of (lambda (k) (let (s (hash-ref rule k)) (and (not (string=? s "")) (or (pattern s) (raise (make-fault 422 "This pattern can't be read.")))))))
         (keeps? (match-of 'keep_pattern)) (goes? (match-of 'remove_pattern)) (out []))
    (for-each
     (lambda (p)
       (let (n 0)
         (for-each
          (lambda (v)
            (let* ((low (hash-ref v 'lower_version)) (last (let (d (or (hash-ref v 'last_download_unix) 0)) (if (zero? d) (hash-ref v 'created_unix) d))) (as (if (on? (hash-ref rule 'match_full_name)) (string-append (hash-ref p 'lower_name) "/" low) low)))
              (unless (and (string=? (hash-ref rule 'type) "container") (or (string=? low "latest") (digest? low)))
                (set! n (+ n 1))
                (unless (or (<= n (hash-ref rule 'keep_count)) (and keeps? (keeps? as)) (> last (before 'keep_last_download_days)) (> (hash-ref v 'created_unix) (before 'remove_days)) (> last (before 'remove_last_download_days)) (and goes? (not (goes? as))))
                  (set! out (cons (cons p v) out))))))
          (versions-of p))))
     (rows "SELECT * FROM package WHERE owner_id = ? AND type = ? AND is_internal = 0 ORDER BY id" (hash-ref rule 'owner_id) (hash-ref rule 'type)))
    (reverse out)))

;;; What is left over: rules first, then what nobody has any more

(def (clean-packages! before)               ; before: seconds; younger things stay
  (for-each
   (lambda (rule)
     (let (owner (user-by-id (hash-ref rule 'owner_id)))
       (with-catch (lambda (e) (unless (fault? e) (raise e)))
         (lambda () (changing-packages (lambda () (let* ((l (rule-targets rule)) (keys (append-all (map (lambda (x) (composite-keys (cdr x))) l)))) (for-each (lambda (x) (drop-version-rows! (cdr x))) l) (when owner (index-due! owner (hash-ref rule 'type) keys)))))))))
   (rows "SELECT * FROM package_cleanup_rule WHERE enabled = 1 ORDER BY id"))
  (indexes-left!)
  (for-each (lambda (u) (forget-upload! (hash-ref u 'id))) (rows "SELECT id FROM package_blob_upload WHERE updated_unix < ?" before))
  (changing-packages
   (lambda ()
     (let (named (make-hash-table))         ; images by digest stay as long as an index names them
       (for-each (lambda (r) (hash-put! named (hash-ref r 'value) #t)) (rows "SELECT value FROM package_property WHERE ref_type = 0 AND name = 'container.manifest.reference'"))
       (for-each (lambda (v) (unless (hash-get named (hash-ref v 'lower_version)) (drop-version-rows! v)))
                 (rows "SELECT package_version.* FROM package_version JOIN package ON package.id = package_version.package_id WHERE package.type = 'container' AND package_version.lower_version LIKE 'sha256:%' AND package_version.created_unix < ?" before)))
     (for-each drop-file-row! (rows "SELECT package_file.* FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.type = 'container' AND package_version.is_internal = 1 AND package_version.lower_version = '_upload' AND package_file.created_unix < ?" before))
     (for-each drop-version-rows! (rows "SELECT package_version.* FROM package_version JOIN package ON package.id = package_version.package_id WHERE package.type = 'container' AND package_version.is_internal = 1 AND package_version.lower_version = '_upload' AND NOT EXISTS (SELECT id FROM package_file WHERE version_id = package_version.id)"))
     (for-each (lambda (p) (forget-properties! of-package (id-of p)) (run! "DELETE FROM package WHERE id = ?" (id-of p))) (rows "SELECT id FROM package WHERE NOT EXISTS (SELECT id FROM package_version WHERE package_id = package.id)"))))
  (for-each
   (lambda (b) (with-lock package-lock (lambda () (gone-with-its-row! (hash-ref b 'hash_sha256)))))
   (with-lock package-lock
     (lambda ()
       (let (l (rows "SELECT id, hash_sha256 FROM package_blob WHERE created_unix < ? AND NOT EXISTS (SELECT id FROM package_file WHERE blob_id = package_blob.id)" before))
         (in-transaction (lambda () (for-each (lambda (b) (run! "DELETE FROM package_blob WHERE id = ?" (id-of b))) l))) l)))))

;;; Files that come in parts (images): what is there lies in the uploads' folder; its digests are counted when it is whole

(def (upload-by-id id) (and (rx-find "^[0-9a-z_-]{16,64}$" id) (row "SELECT id, bytes_received FROM package_blob_upload WHERE id = ?" id)))
(def (upload-path id) (string-append (uploads-folder) "/" id))
(def (new-upload!)
  (let* ((letters "0123456789abcdefghijklmnopqrstuvwxyz") (id (list->string (map (lambda (b) (string-ref letters (modulo b 36))) (u8vector->list (random-bytes 44))))) (at (current-seconds)))
    (run! "INSERT INTO package_blob_upload (id, bytes_received, created_unix, updated_unix) VALUES (?, 0, ?, ?)" id at at) id))
(def (forget-upload! id) (run! "DELETE FROM package_blob_upload WHERE id = ?" id) (forget-aside! (upload-path id)))
;; images are known by their owner's name too; called where the account gets its new one, in its transaction
(def (rename-images! owner-id low)
  (for-each (lambda (p) (forget-properties! of-package (id-of p) "container.repository") (property! of-package (id-of p) "container.repository" (string-append low "/" (hash-ref p 'lower_name)))) (rows "SELECT id, lower_name FROM package WHERE owner_id = ? AND type = 'container'" owner-id)))
