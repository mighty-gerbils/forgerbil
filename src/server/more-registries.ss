;;; more-registries.ss: more of those that need little: pub, Vagrant, CRAN, Conda, Chef, Swift, RubyGems (routers/api/packages/{pub,vagrant,cran,conda,
;;; chef,swift,rubygems}). As in registries.ss: what an archive says about itself comes from somebody else. Chef's own way of saying who asks, by
;;; signed headers, is a SECURITY BOUNDARY: the signature has to be right for this address and these ten minutes.
(import :std/io :std/net/http/server :std/interface :std/string/misc "../text/patterns" :std/encoding/json :std/encoding/base64 :std/encoding/hex :std/encoding/zlib :std/crypto/digest
        (except-in "../actions/yaml-tree" between) "../template/value" "settings" "helpers" "db" "model" (only-in "git" all-of) "web" "multipart" "api" "packages" (only-in "package-rules" set-chef-key!) "registry" "registries" "unpack" "zstd"
        (only-in "sealed" signature-right?) (only-in "jwt" new-private-key make-key signer-public public-parts) (only-in "issue-write" id-of insert!) (only-in "api-objects" time-of))
(export marshalled chef-signed? clean-path plain-name?)

;;; What they share

(def (read-tar path each) (from-archive (lambda () (tar-find path each))))
(def (clean s) (if (string-index s #\nul) (text-subst s "\x0;" "") s))
(def (file-text b) (clean (name-text b)))
(def (base-name s) (let (i (string-rindex s #\/)) (if i (substring s (+ i 1) (string-length s)) s)))
(def (slashes s) (let loop ((i 0) (n 0)) (if (= i (string-length s)) n (loop (+ i 1) (if (char=? (string-ref s i) #\/) (+ n 1) n)))))
(def (json-of s (words* "the package's description isn't JSON")) ; a table, or a refusal
  (let (h (with-catch (lambda (_) #f) (lambda () (string->json s (JSONReadOptions object-as-hash: #t))))) (if (and (hash-table? h) (no-nul-in? h)) h (loses! 400 words*))))
(def (yaml-of b (texts? #f))                      ; the same of YAML, its keys as text
  (let (h (with-catch (lambda (e) (if (yaml-error? e) (loses! 400 (string-append "yaml: " (yaml-error-words e))) (raise e))) (lambda () (node->value (parse-tree (clean (name-text b))) texts?))))
    (if (hash-table? h) h (loses! 400 "the package's description isn't a map"))))
(def (get-table h k) (let (v (and (hash-table? h) (hash-get h k))) (if (hash-table? v) v (make-hash-table))))
(def (get-number h k) (let (v (and (hash-table? h) (hash-get h k))) (if (and (exact-integer? v) (< -9223372036854775808 v 9223372036854775807)) v 0)))
(def (get-list h k) (let (v (and (hash-table? h) (hash-get h k))) (cond ((vector? v) (vector->list v)) ((list? v) v) (else []))))
(def (own-version at name version) (or (version-named (place-owner at) (place-type at) name version) (gone!)))
(def (own-versions at name) (let (l (versions-named (place-owner at) (place-type at) name)) (if (null? l) (loses! 404 "") l)))
(def (first-file v) (let (l (files-of v)) (if (null? l) (gone! "package file") (car l))))
(def (name-of v) (hash-ref (package-by-id (hash-ref v 'package_id)) 'name))
(def (made v) (time-of (hash-ref v 'created_unix)))
(def (plain-name? s) (and (<= 1 (string-length s) 255) (not (member s '("." ".."))) (not (rx-find "[\\x00-\\x1f/\\\\]" s))))

;; a form with one file and perhaps fields: use is given what was taken, its path, and the fields as (name . bytes). The file may be sent as a field too
(def (with-form at wanted use)
  (let* ((rq (place-rq at)) (boundary (or (multipart-boundary (or (header rq "Content-Type") "")) (loses! 400 "request Content-Type isn't multipart/form-data"))) (found? #f) (fields []) (room 4194304))
    (with-taken
     (lambda (take)
       (with-catch (lambda (e) (if (broken-form? e) (loses! 400 "the form is broken") (raise e)))
         (lambda ()
           (using (req (rq-raw rq) : Request)
             (multipart-for-each req.body boundary
               (lambda (p)
                 (if (and (not found?) (string=? (part-name p) wanted))
                   (begin (set! found? #t) (lambda (b from to) (take (subu8vector b from to) (- to from))))
                   (let (cell (list (part-name p)))
                     (set! fields (cons cell fields)) (lambda (b from to) (set! room (- room (- to from))) (when (< room 0) (loses! 400 "the form is too big")) (set-cdr! cell (cons (subu8vector b from to) (cdr cell)))))))
               most: 100)))))
     (most-of at)
     (lambda (t)
       (cond ((eq? t 'big) (loses! 403 "maximum allowed package type size exceeded")) ((not found?) (loses! 400 "http: no such file"))
             (else (use t (taken-path t) (map (lambda (c) (cons (car c) (u8vector-concatenate (reverse (cdr c))))) (reverse fields)))))))))

;;; pub, for Dart: GET api/packages/versions/new says where to send a .tar.gz, api/packages/<name>[/<version>], …/files/<version>.tar.gz

(def (pub-json status v) (make-answer status '(("Content-Type" . "application/vnd.pub.v2+json") ("X-Content-Type-Options" . "nosniff")) (string->utf8 (string-append (go-json v) "\n"))))
(def (status-words n) (case n ((400) "Bad Request") ((401) "Unauthorized") ((403) "Forbidden") ((404) "Not Found") ((409) "Conflict") ((413) "Request Entity Too Large") ((501) "Not Implemented") (else "Internal Server Error")))
(def (pub-fault status words*) (pub-json status (vector "error" (vector "code" (status-words status) "message" words*))))
(def (pub-base at) (string-append (registry-address at) "/api/packages"))
(def (pub-version at name v) (let (spec (hash-get (metadata v) "pubspec")) (without-empty 'always "version" (hash-ref v 'version) 'always "archive_url" (string-append (pub-base at) "/" (path-escape name) "/files/" (path-escape (hash-ref v 'version)) ".tar.gz") 'always "published" (made v) "pubspec" (and spec (as-go spec)))))
(def (read-pubspec path)                    ; => name version metadata
  (let ((spec #f) (readme #f))
    (read-tar path
      (lambda (name size read)
        (cond ((string=? name "pubspec.yaml") (when spec (bad-archive "it says twice what it is")) (when (> size 131072) (loses! 400 "Pubspec file is too large")) (set! spec (read 131072)) #f)
              ((and (not readme) (string=? (string-downcase name) "readme.md")) (set! readme (file-text (read 1048576))) #f) (else #f))))
    (unless spec (loses! 400 "Pubspec file is missing"))
    (let* ((h (yaml-of spec)) (name (get-text h "name")) (version (let (v (hash-get (yaml-of spec #t) "version")) (and v (read-version (chart-text v) #t)))))
      (unless (rx-find "^[a-zA-Z_][a-zA-Z0-9_]*$" name) (loses! 400 "package name is invalid"))
      (unless version (loses! 400 "package version is invalid"))
      [name (version-text version)
       (without-empty "description" (get-text h "description") "project_url" (web-link (get-text h "homepage")) "repository_url" (web-link (get-text h "repository"))
         "documentation_url" (web-link (get-text h "documentation")) "readme" (or readme "") 'always "pubspec" (as-go h))])))
(define-registry! "pub" pub-fault
  (lambda (at method rest)
    (def get? (equal? method "GET"))
    (match rest
      (["api" "packages" "versions" "new"] (and get? (begin (may-write! at) (pub-json 200 (vector "url" (string-append (pub-base at) "/versions/new/upload") "fields" (make-hash-table))))))
      (["api" "packages" "versions" "new" "upload"]
       (and (equal? method "POST")
            (begin
              (may-write! at)
              (with-form at "file"
                (lambda (t path _)
                  (with ([name version m] (read-pubspec path))
                    (keep-package! at name version t (string-downcase (string-append version ".tar.gz")) semver?: #t metadata: (go-json m))
                    (bare 204 (cons "Location" (string-append (pub-base at) "/versions/new/finalize/" (path-escape name) "/" (path-escape version))))))))))
      (["api" "packages" "versions" "new" "finalize" name version] (and get? (begin (may-write! at) (own-version at name version) (pub-json 200 (vector "success" (vector "message" ""))))))
      (["api" "packages" name]
       (and get? (let* ((l (in-order (own-versions at name))) (name (name-of (car l)))) (pub-json 200 (vector "name" name "latest" (pub-version at name (newest l)) "versions" (map (cut pub-version at name <>) l))))))
      (["api" "packages" name "files" file] (and get? (give at (first-file (own-version at name (if (string-suffix? ".tar.gz" file) (substring file 0 (- (string-length file) 7)) file))))))
      (["api" "packages" name version] (and get? (let (v (own-version at name version)) (pub-json 200 (pub-version at (name-of v) v)))))
      (else #f))))
(def (newest l)                             ; the last that is no trial, if there is one
  (or (find (lambda (v) (let (n (read-version (hash-ref v 'version) #f)) (and n (string=? (cadr n) "")))) (reverse l)) (last l)))

;;; Vagrant: <name> lists the boxes, <name>/<version>/<provider>.box

(def (vagrant-fault status words*) (as-json status (vector "errors" [words*])))
(def (read-box path)
  (let ((author "") (description "") (home "") (repository "") (s (read-tar path (lambda (name size read) (and (string=? name "info.json") (file-text (read 1048576)))))))
    (when s
      (hash-for-each
       (lambda (k v)
         (when (string? v)
           (case (string->symbol (string-downcase k))
             ((description short_description) (set! description v)) ((website homepage url) (unless (string=? (web-link v) "") (set! home v)))
             ((repository source) (unless (string=? (web-link v) "") (set! repository v))) ((author authors) (set! author v)))))
       (json-of s)))
    (without-empty "author" author "description" description "project_url" home "repository_url" repository)))
(define-registry! "vagrant" vagrant-fault
  (lambda (at method rest)
    (def get? (equal? method "GET"))
    (match rest
      (["authenticate"] (and get? (if (place-user at) (bare 200) (loses! 401 "Invalid access token"))))
      ([name]
       (cond
        ((equal? method "HEAD") (own-versions at name) (bare 200 '("Content-Type" . "application/json;charset=utf-8")))
        (get?
         (let* ((l (in-order (own-versions at name))) (name (name-of (car l))) (base (string-append (app-url) "api/packages/" (path-escape (hash-ref (place-owner at) 'name)) "/vagrant/" (path-escape name) "/")))
           (as-json 200
             (without-empty 'always "name" name "description" (get-text (metadata (last l)) "description")
               'always "versions"
               (map (lambda (v)
                      (vector "version" (hash-ref v 'version) "status" "active" "providers"
                        (map (lambda (f) (vector "name" (or (property of-file (id-of f) "vagrant.provider") "") "url" (string-append base (path-escape (hash-ref v 'version)) "/" (path-escape (hash-ref f 'name)))
                                           "checksum" (let (b (blob-by-id (hash-ref f 'blob_id))) (if b (hash-ref b 'hash_sha512) "")) "checksum_type" "sha512"))
                          (files-of v))))
                 l)))))
        (else #f)))
      ([name version file]
       (cond
        (get? (give-named at name version file))
        ((equal? method "PUT")
         (may-write! at)
         (unless (plain-name? name) (loses! 400 "package name is invalid"))
         (unless (read-version version #t) (loses! 400 (string-append "Malformed version: " version)))
         (unless (and (string-suffix? ".box" file) (plain-name? file)) (loses! 400 ""))
         (with-chart at
           (lambda (t path)
             (keep-package! at name version t (string-downcase file) semver?: #t again?: #t metadata: (go-json (read-box path)) file-properties: [(cons "vagrant.provider" (substring file 0 (- (string-length file) 4)))])
             (bare 201))))
        (else #f)))
      (else #f))))

;;; CRAN, for R: src/contrib/PACKAGES[.gz], src/contrib/<file>, PUT src; bin/<platform>/contrib/<version of R>/…, PUT bin?platform=…&rversion=…

(def (comma-list s)                         ; parted by ", "
  (let (n (string-length s))
    (let loop ((i 0) (from 0) (out []))
      (cond ((>= (+ i 1) n) (map string-trim (reverse (cons (substring s from n) out)))) ((and (char=? (string-ref s i) #\,) (char=? (string-ref s (+ i 1)) #\space)) (loop (+ i 2) (+ i 2) (cons (substring s from i) out))) (else (loop (+ i 1) from out))))))
(def (read-r-description s)                 ; => name version metadata
  (let (h (make-hash-table))
    (def (keep! parts) (let* ((field (string-concatenate (reverse parts))) (i (string-index field #\:))) (when i (hash-put! h (string-trim (substring field 0 i)) (string-trim (substring field (+ i 1) (string-length field)))))))
    (let loop ((l (string-split s #\newline)) (field []))
      (if (null? l) (keep! field)
        (let (line (string-trim (car l)))
          (cond ((string=? line "") (loop (cdr l) field)) ((rx-find "^\\S+:" line) (keep! field) (loop (cdr l) [line])) (else (loop (cdr l) (cons* line " " field)))))))
    (let* ((of (lambda (k) (hash-ref h k ""))) (l-of (lambda (k) (if (hash-key? h k) (comma-list (of k)) []))) (name (of "Package")) (version (of "Version")))
      (unless (rx-find "^[a-zA-Z][a-zA-Z0-9.]*[a-zA-Z0-9]$" name) (loses! 400 "package name is invalid"))
      (unless (rx-find "^[0-9]+(?:[.\\-][0-9]+){1,3}$" version) (loses! 400 "package version is invalid"))
      [name version
       (without-empty "title" (of "Title") "description" (of "Description") "project_url" (filter (lambda (s) (not (string=? (web-link s) ""))) (l-of "URL")) "license" (of "License")
         "authors" (if (hash-key? h "Author") (comma-list (string-trim (rx-replace* "[\\[\\(].+?[\\]\\)]" (of "Author") ""))) []) "depends" (l-of "Depends") "imports" (l-of "Imports") "suggests" (l-of "Suggests")
         "linking_to" (l-of "LinkingTo") 'always "needs_compilation" (string=? (of "NeedsCompilation") "yes"))])))
(def (upload-r at key properties*)
  (with-chart at
    (lambda (t path)
      (let* ((gzip? (let (b (take-first path 2)) (equal? b '#u8(31 139)))) (wanted? (lambda (name) (and (<= (slashes name) 1) (string=? (base-name name) "DESCRIPTION"))))
             (s (if gzip? (read-tar path (lambda (name size read) (and (wanted? name) (file-text (read 1048576)))))
                  (from-archive (lambda () (let (z (find (lambda (z) (wanted? (zipped-name z))) (zip-entries path))) (and z (file-text (zip-file path z 1048576)))))))))
        (with ([name version m] (read-r-description (or s (loses! 400 "DESCRIPTION file is missing"))))
          (keep-package! at name version t (string-append name "_" version (if gzip? ".tar.gz" ".zip")) again?: #t key: key metadata: (go-json m) file-properties: properties*) (bare 201))))))
(def (take-first path n) (call-with-file-reader path (lambda (r) (read-up-to r n))))
(def (r-packages at key packed?)            ; the latest version of each, when it has such a file
  (let (l (rows "SELECT package_version.metadata_json, package_version.version, package.name AS package_name, package_blob.hash_md5 AS sum FROM package_version JOIN package ON package.id = package_version.package_id JOIN package_file ON package_file.version_id = package_version.id JOIN package_blob ON package_blob.id = package_file.blob_id WHERE package.owner_id = ? AND package.type = 'cran' AND package_file.composite_key = ? AND package_version.id IN (SELECT max(id) FROM package_version WHERE is_internal = 0 GROUP BY package_id) ORDER BY package.name, package_file.id"
             (id-of (place-owner at)) key))
    (when (null? l) (loses! 404 ""))
    (let (s (string->utf8
             (joined
              (map (lambda (r)
                     (let (m (metadata r))
                       (def (line k v) (if (string=? v "") "" (string-append k ": " v "\n")))
                       (string-append "Package: " (hash-ref r 'package_name) "\nVersion: " (hash-ref r 'version) "\n" (line "License" (get-text m "license"))
                         (string-concatenate (map (lambda (k) (line (car k) (joined (get-texts m (cdr k)) ", "))) '(("Depends" . "depends") ("Imports" . "imports") ("LinkingTo" . "linking_to") ("Suggests" . "suggests"))))
                         "NeedsCompilation: " (if (eq? (hash-get m "needs_compilation") #t) "yes" "no") "\nMD5sum: " (hash-ref r 'sum) "\n")))
                l)
              "\n")))
      (if packed? (make-answer 200 '(("Content-Type" . "application/x-gzip")) (compress-gz s)) (make-answer 200 '(("Content-Type" . "text/plain;charset=utf-8") ("X-Content-Type-Options" . "nosniff")) s)))))
(def (r-file at key name)
  (let (f (row "SELECT package_file.* FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = 'cran' AND package_version.is_internal = 0 AND package_file.composite_key = ? AND package_file.lower_name = ? ORDER BY package_file.id LIMIT 1" (id-of (place-owner at)) key (string-downcase name)))
    (if f (give at f) (gone! "package file"))))
(def (r-file-or-list at key name) (cond ((string=? name "PACKAGES") (r-packages at key #f)) ((string=? name "PACKAGES.gz") (r-packages at key #t)) ((string-prefix? "PACKAGES" name) (loses! 404 "")) (else (r-file at key name))))
(define-registry! "cran" plain-text
  (lambda (at method rest)
    (def get? (equal? method "GET"))
    (match rest
      (["src"] (and (equal? method "PUT") (begin (may-write! at) (upload-r at "" [(cons "cran.type" "source")]))))
      (["src" "contrib" "Archive" _ name] (and get? (r-file at "" name)))
      (["src" "contrib" name] (and get? (r-file-or-list at "" name)))
      (["bin"]
       (and (equal? method "PUT")
            (let* ((q (lambda (k) (string-trim (query (place-rq at) k)))) (platform (q "platform")) (version (q "rversion")))
              (may-write! at) (when (or (string=? platform "") (string=? version "")) (loses! 400 ""))
              (upload-r at (string-append platform "|" version) [(cons "cran.type" "binary") (cons "cran.platform" platform) (cons "cran.rvserion" version)])))) ; spelled as in Forgejo
      (["bin" platform "contrib" version name] (and get? (r-file-or-list at (string-append platform "|" version) name)))
      (else #f))))

;;; Conda: [<channel>/]<architecture>/repodata.json, …/<file>, PUT [<channel>/]<file>

(def (conda-fault status words*) (as-json status (vector "reason" (status-words status) "message" words*)))
(def (read-conda path conda?)               ; => name version folder metadata file's-metadata build
  (let ((index #f) (about #f))
    (from-archive
     (lambda ()
       (tar-find
        (if conda?
          (let (z (or (find (lambda (z) (let (n (zipped-name z)) (and (string-prefix? "info-" n) (string-suffix? ".tar.zst" n)))) (zip-entries path)) (loses! 400 "package structure is invalid")))
            (with-catch (lambda (e) (if (or (fault? e) (bad-archive? e)) (raise e) (loses! 400 "package structure is invalid"))) (lambda () (zstd-unpacked (zip-file path z 33554432) 67108864))))
          (unpacked-by "/usr/bin/bunzip2" "-c" path))
        (lambda (name size read)
          (when (or (and index (string=? name "info/index.json")) (and about (string=? name "info/about.json"))) (bad-archive "it says twice what it is"))
          (cond ((string=? name "info/index.json") (set! index (json-of (file-text (read 1048576))))) ((string=? name "info/about.json") (set! about (json-of (file-text (read 1048576))))))
          (and index about)))))
    (unless index (loses! 400 "package structure is invalid"))
    (let* ((of (cut get-text index <>)) (a (lambda (k) (get-text about k))) (name (of "name")) (version (of "version")) (build (of "build")) (bad? (lambda (s more) (or (string=? s "") (rx-find (string-append "[=@#$%^&*:;\"'\\\\|<>?/ \\x00-\\x1f" more "]") s)))))
      (when (or (bad? name "!") (not (string=? name (string-downcase name)))) (loses! 400 "package name is invalid"))
      (when (bad? version "\\-") (loses! 400 "package version is invalid"))
      (when (or (and (not (string=? build "")) (bad? build "")) (and (not (string=? (of "subdir") "")) (bad? (of "subdir") ""))) (loses! 400 "package structure is invalid"))
      [name version (of "subdir")
       (without-empty "description" (a "description") "summary" (a "summary") "project_url" (web-link (a "home")) "repository_url" (web-link (a "dev_url")) "documentation_url" (web-link (a "doc_url")) "license" (of "license") "license_family" (of "license_family"))
       (without-empty 'always "is_conda" conda? "architecture" (of "arch") "noarch" (of "noarch") "build" build "build_number" (get-number index "build_number") 'always "dependencies" (get-texts index "depends") "platform" (of "platform") "timestamp" (get-number index "timestamp"))
       build])))
(def (conda-files at channel folder . name)
  (apply rows (string-append "SELECT package_file.*, package_version.version AS version, package_version.metadata_json AS metadata_json, package.id AS package_id FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = 'conda' AND package_version.is_internal = 0 AND package_file.composite_key = ? AND package.id IN (SELECT ref_id FROM package_property WHERE ref_type = 2 AND name = 'conda.channel' AND value = ?)"
                (if (pair? name) " AND package_file.lower_name = ?" "") " ORDER BY package_file.id")
         (id-of (place-owner at)) folder channel (map string-downcase name)))
(def (repodata at channel folder packed?)
  (let ((l (conda-files at channel folder)) (old (make-hash-table)) (new (make-hash-table)))
    (when (null? l) (loses! 404 ""))
    (for-each
     (lambda (f)
       (let* ((m (with-catch (lambda (_) (make-hash-table)) (lambda () (json-of (or (property of-file (id-of f) "conda.metadata") "{}"))))) (v (metadata f)) (b (blob-by-id (hash-ref f 'blob_id))))
         (when b
           (hash-put! (if (eq? (hash-get m "is_conda") #t) new old) (string->symbol (hash-ref f 'name))
             (vector "name" (or (property of-package (hash-ref f 'package_id) "conda.name") "") "version" (hash-ref f 'version) "noarch" (get-text m "noarch") "subdir" folder "timestamp" (get-number m "timestamp") "build" (get-text m "build") "build_number" (get-number m "build_number")
               "depends" (get-texts m "dependencies") "license" (get-text v "license") "license_family" (get-text v "license_family") "md5" (hash-ref b 'hash_md5) "sha256" (hash-ref b 'hash_sha256) "size" (hash-ref b 'size))))))
     l)
    (let (s (string->utf8 (string-append (go-json (vector "info" (vector "subdir" folder) "packages" old "packages.conda" new "removed" (make-hash-table))) "\n")))
      (if packed? (make-answer 200 '(("Content-Type" . "application/x-bzip2")) (bzip2 s)) (make-answer 200 '(("Content-Type" . "application/json")) s)))))
(def (bzip2 b)
  (with-taken (lambda (take) (take b (u8vector-length b))) #f
    (lambda (t) (let (out ((unpacked-by "/usr/bin/bzip2" "-c" (taken-path t)) all-of)) (if (> (u8vector-length out) 0) out (error "bzip2 failed"))))))
(def (no-slash s) (if (and s (string-suffix? "/" s)) (substring s 0 (- (string-length s) 1)) (or s "")))
(define-registry! "conda" conda-fault
  (lambda (at method rest)
    (let (path (joined rest "/"))
      (cond
       ((equal? method "GET")
        (let (m (rx-find "^(.+/)?([^/]+)/([^/]+(?:\\.tar\\.bz2|\\.conda)|(?:current_)?repodata\\.json(?:\\.bz2)?)$" path))
          (cond
           ((not m) (bare 404))
           ((rx-find "^(?:current_)?repodata\\.json(\\.bz2)?$" (cadddr m)) => (lambda (x) (repodata at (no-slash (cadr m)) (caddr m) (and (cadr x) #t))))
           (else (let (l (conda-files at (no-slash (cadr m)) (caddr m) (cadddr m))) (if (= (length l) 1) (give at (car l)) (loses! 404 "")))))))
       ((equal? method "PUT")
        (may-write! at)
        (let (m (rx-find "^(.+/)?([^/]+(\\.tar\\.bz2|\\.conda))$" path))
          (if (not m) (bare 404)
            (with-chart at
              (lambda (t path)
                (let ((channel (no-slash (cadr m))) (conda? (not (string-suffix? ".tar.bz2" (string-downcase (caddr m))))))
                  (with ([name version folder about of-the-file build] (read-conda path conda?))
                    (keep-package! at (if (string=? channel "") name (string-append channel "/" name)) version t (string-append name "-" version "-" build (if conda? ".conda" ".tar.bz2")) again?: #t key: folder metadata: (go-json about)
                      package-properties: [(cons "conda.name" name) (cons "conda.channel" channel)] file-properties: [(cons "conda.subdir" folder) (cons "conda.metadata" (go-json of-the-file))])
                    (bare 201))))))))
       (else #f)))))

;;; Chef: api/v1/universe, search, cookbooks/<name>[/versions/<version>[/download]]

(def (chef-fault status words*) (as-json status (vector "error_messages" [words*])))
(def (chef-base at) (string-append (registry-address at) "/api/v1"))
(def (or-null v) (or v (void)))
(def (read-cookbook path)
  (let* ((h (json-of (or (read-tar path (lambda (name size read) (and (= 1 (slashes name)) (string=? (base-name name) "metadata.json") (file-text (read 4194304))))) (loses! 400 "metadata.json file is missing")))) (of (cut get-text h <>)))
    (unless (and (rx-find "^\\S+$" (of "name")) (plain-name? (of "name"))) (loses! 400 "package name is invalid"))
    (unless (rx-find "^[0-9]+\\.[0-9]+(?:\\.[0-9]+)?$" (of "version")) (loses! 400 "package version is invalid"))
    [(of "name") (of "version") (without-empty "description" (of "description") "long_description" (of "long_description") "author" (of "maintainer") "license" (of "license") "repository_url" (web-link (of "source_url")) "dependencies" (get-map h "dependencies"))]))
(def (cookbooks at)
  (let* ((rq (place-rq at)) (n (lambda (k) (let (n (string->number (string-trim (query rq k)))) (if (and (fixnum? n) (> n 0)) n 0)))) (skip (n "start")) (items (n "items"))
         (order (if (member (string-downcase (string-trim (query rq "order"))) '("recently_updated" "recently_added")) "package_version.created_unix DESC, package_version.id DESC" "package.name, package_version.id DESC")))
    (let-values (((l total) (latest-versions at (string-trim (query rq "q")) skip (if (zero? items) 30 (min items 50)) order)))
      (as-json 200 (vector "start" skip "total" total "items"
                     (map (lambda (v) (let ((m (metadata v)) (name (name-of v))) (vector "cookbook_name" name "cookbook_maintainer" (get-text m "author") "cookbook_description" (get-text m "description") "cookbook" (string-append (chef-base at) "/cookbooks/" (path-escape name))))) l))))))
(define-registry! "chef" chef-fault
  (lambda (at method rest)
    (def get? (equal? method "GET")) (def remove? (equal? method "DELETE"))
    (match rest
      (["api" "v1" "universe"]
       (and get?
            (let (all (make-hash-table))
              (for-each
               (lambda (v)
                 (let* ((name (name-of v)) (k (string->symbol name)) (t (or (hash-get all k) (let (t (make-hash-table)) (hash-put! all k t) t))))
                   (hash-put! t (string->symbol (hash-ref v 'version))
                     (vector "location_type" "opscode" "location_path" (chef-base at) "download_url" (string-append (chef-base at) "/cookbooks/" (path-escape name) "/versions/" (hash-ref v 'version) "/download") "dependencies" (or-null (get-map (metadata v) "dependencies"))))))
               (versions-where "AND package.owner_id = ? AND package.type = 'chef' ORDER BY package_version.id" (id-of (place-owner at))))
              (as-json 200 all))))
      (["api" "v1" (or "search" "cookbooks")]
       (cond (get? (cookbooks at))
             ((and (equal? method "POST") (equal? (last rest) "cookbooks"))
              (may-write! at)
              (with-form at "tarball"
                (lambda (t path _) (with ([name version m] (read-cookbook path)) (keep-package! at name version t (string-append version ".tar.gz") semver?: #t metadata: (go-json m)) (as-json 201 (make-hash-table))))))
             (else #f)))
      (["api" "v1" "cookbooks" name]
       (cond
        (get?
         (let* ((l (in-order (own-versions at name))) (v (last l)) (m (metadata v)) (base (string-append (chef-base at) "/cookbooks/" (path-escape name) "/versions/")))
           (as-json 200 (vector "name" (name-of v) "maintainer" (get-text m "author") "description" (get-text m "description") "category" "" "latest_version" (string-append base (hash-ref v 'version)) "source_url" (get-text m "repository_url")
                          "created_at" (made v) "updated_at" (made v) "deprecated" #f "versions" (map (lambda (v) (string-append base (hash-ref v 'version))) l)))))
        (remove? (may-write! at) (for-each (cut drop-version! at <>) (own-versions at name)) (bare 200))
        (else #f)))
      (["api" "v1" "cookbooks" name "versions" version]
       (cond
        (get?
         (let* ((v (own-version at name (text-subst version "_" "."))) (m (metadata v)) (base (string-append (chef-base at) "/cookbooks/" (path-escape (name-of v)))) (b (blob-by-id (hash-ref (first-file v) 'blob_id))))
           (as-json 200 (vector "version" (hash-ref v 'version) "tarball_file_size" (if b (hash-ref b 'size) 0) "published_at" (made v) "cookbook" base "file" (string-append base "/versions/" (hash-ref v 'version) "/download")
                          "license" (get-text m "license") "dependencies" (or-null (get-map m "dependencies"))))))
        (remove? (may-write! at) (drop-version! at (own-version at name version)) (bare 200))
        (else #f)))
      (["api" "v1" "cookbooks" name "versions" version "download"] (and get? (give at (first-file (own-version at name version)))))
      (else #f))))

;; X-Ops-Userid, X-Ops-Sign: version=1.3, X-Ops-Timestamp and X-Ops-Authorization-1, -2 …: a signature by the key whose public half is in the settings
(define-caller! "chef"
  (lambda (rq)
    (let (name (or (header rq "X-Ops-Userid") ""))
      (and (not (string=? name ""))
           (let* ((u (user-by-name name)) (pem (and u (= 0 (or (hash-ref u 'type) 0)) (value "SELECT setting_value FROM user_setting WHERE user_id = ? AND setting_key = 'chef.public_pem'" (id-of u)))) (key (and pem (pem-bytes pem))))
             (if (and key (chef-signed? rq name key)) (make-call rq u #f 'all #f #f #f 0 []) (raise (plain-text 401 "authGroup.Verify" ask-again))))))))
(def (pem-bytes s) (let (m (rx-find "^-----BEGIN PUBLIC KEY-----([A-Za-z0-9+/=\\s]+)-----END PUBLIC KEY-----\\s*$" s)) (and m (with-catch (lambda (_) #f) (lambda () (base64-decode (rx-replace* "\\s" (cadr m) "")))))))
(def (clean-path s)                         ; as Go's path.Clean of one that begins with a slash
  (let loop ((l (string-split s #\/)) (out []))
    (cond ((null? l) (string-append "/" (joined (reverse out) "/"))) ((member (car l) '("" ".")) (loop (cdr l) out)) ((string=? (car l) "..") (loop (cdr l) (if (pair? out) (cdr out) out))) (else (loop (cdr l) (cons (car l) out))))))
(def (chef-signed? rq name key)
  (let* ((h (lambda (k) (or (header rq k) ""))) (at (let (t (time-from (h "X-Ops-Timestamp"))) (and (pair? t) (car t)))) (sign (h "X-Ops-Sign")) (version (let (m (rx-find "version=([0-9]+\\.[0-9]+)" sign)) (and m (cadr m)))) (kind (let (m (rx-find "algorithm=(\\w+)" sign)) (and m (cadr m))))
         (sha1-of (lambda (s) (base64-encode (sha1 (string->utf8 s))))) (path (clean-path (joined (rq-path rq) "/")))
         (signature
          (let loop ((i 1) (out []))
            (let (s (header rq (string-append "X-Ops-Authorization-" (number->string i))))
              (if (and s (<= i 20)) (loop (+ i 1) (cons s out)) (with-catch (lambda (_) #f) (lambda () (base64-decode (string-concatenate (reverse out))))))))))
    (and at (<= (abs (- (current-seconds) at)) 600) (member version '("1.0" "1.1" "1.2" "1.3")) (or (not kind) (string=? kind "sha1") (and (string=? kind "sha256") (string=? version "1.3"))) signature (> (u8vector-length signature) 0)
         (let (data (string->utf8
                     (if (string=? version "1.3")
                       (string-append "Method:" (rq-method rq) "\nPath:" path "\nX-Ops-Content-Hash:" (h "X-Ops-Content-Hash") "\nX-Ops-Sign:version=1.3\nX-Ops-Timestamp:" (h "X-Ops-Timestamp") "\nX-Ops-UserId:" name "\nX-Ops-Server-API-Version:" (h "X-Ops-Server-Api-Version"))
                       (string-append "Method:" (rq-method rq) "\nHashed Path:" (sha1-of path) "\nX-Ops-Content-Hash:" (h "X-Ops-Content-Hash") "\nX-Ops-Timestamp:" (h "X-Ops-Timestamp") "\nX-Ops-UserId:" (if (string=? version "1.0") name (sha1-of name))))))
           (cond ((string=? version "1.3") (signature-right? key 256 data signature)) ((string=? version "1.2") (signature-right? key 1 data signature)) (else (signed-raw? key data signature)))))))
;; 1.0 and 1.1 sign the text itself, not a hash of it: 0 1 255 … 255 0 <text>, and nothing else will do
(def (signed-raw? key data signature)
  (with-catch (lambda (_) #f)
    (lambda ()
      (let* ((number (lambda (b) (let loop ((i 0) (n 0)) (if (= i (u8vector-length b)) n (loop (+ i 1) (+ (* 256 n) (u8vector-ref b i))))))) (parts (let-values (((n e) (public-parts key))) [n e])) (size (u8vector-length (car parts))) (n (number (car parts))) (e (number (cadr parts))) (fill (- size 3 (u8vector-length data))))
        (and (= (u8vector-length signature) size) (>= size 256) (< 2 e 4294967296) (>= fill 8)
             (= (power-of (number signature) e n) (number (u8vector-append (u8vector 0 1) (make-u8vector fill 255) (u8vector 0) data))))))))
(def (power-of x e n) (let loop ((x (modulo x n)) (e e) (out 1)) (if (zero? e) out (loop (modulo (* x x) n) (quotient e 2) (if (odd? e) (modulo (* out x) n) out)))))
;; a new pair: the public half is kept, the private one is given out once
(def (new-chef-key! u)                      ; => the private key's PEM
  (let* ((pem (new-private-key "RS512")) (k (make-key "RS512" pem)) (public (pem-text "PUBLIC KEY" (signer-public k))))
    (if (value "SELECT id FROM user_setting WHERE user_id = ? AND setting_key = 'chef.public_pem'" (id-of u)) (run! "UPDATE user_setting SET setting_value = ? WHERE user_id = ? AND setting_key = 'chef.public_pem'" public (id-of u))
      (insert! "user_setting" 'user_id (id-of u) 'setting_key "chef.public_pem" 'setting_value public))
    pem))
(set-chef-key! new-chef-key!)
(def (pem-text what b)
  (let (s (base64-encode b))
    (string-append "-----BEGIN " what "-----\n" (let loop ((i 0) (out "")) (if (>= i (string-length s)) out (loop (+ i 64) (string-append out (substring s i (min (string-length s) (+ i 64))) "\n")))) "-----END " what "-----\n")))

;;; Swift: <scope>/<name>[.json], <scope>/<name>/<version>[.json|.zip], …/Package.swift, identifiers?url=…

(def swift-version '("Content-Version" . "1"))
(def (swift-json status v . more) (apply as-json status v swift-version more))
(def (swift-fault status words*) (make-answer status (list '("Content-Type" . "application/problem+json") swift-version) (string->utf8 (string-append (go-json (vector "status" status "detail" words*)) "\n"))))
(def (short-version v) (let (l (car v)) (string-append (number->string (car l)) "." (number->string (cadr l)) (if (zero? (caddr l)) "" (string-append "." (number->string (caddr l)))))))
(def (read-swift path about)                ; => what is kept, and the addresses of its repositories
  (let ((found (make-hash-table)) (n 0))
    (from-archive
     (lambda ()
       (for-each
        (lambda (z)
          (let (m (rx-find "^Package(?:@swift-([0-9]+(?:\\.[0-9]+)?(?:\\.[0-9]+)?))?\\.swift$" (base-name (zipped-name z))))
            (when m
              (when (> (zipped-size z) 131072) (loses! 400 "Package.swift file is too large"))
              (set! n (+ n 1)) (when (> n 50) (loses! 400 "manifest version is invalid"))
              (let* ((s (file-text (zip-file path z 131072))) (tools (rx-find "^// swift-tools-version:([0-9]+(?:\\.[0-9]+)?(?:\\.[0-9]+)?)" s)) (short (lambda (x) (short-version (or (read-version x #t) (loses! 400 "manifest version is invalid"))))))
                (hash-put! found (string->symbol (if (cadr m) (short (cadr m)) "")) (without-empty 'always "content" s "tools_version" (if tools (short (cadr tools)) "")))))))
        (zip-entries path))))
    (unless (hash-get found '||) (loses! 400 "Package.swift file is missing"))
    (let* ((h (if about (json-of (name-text about)) (make-hash-table))) (person (lambda (h . more) (apply without-empty "name" (get-text h "name") "email" (get-text h "email") "description" (get-text h "description") (append more ["url" (get-text h "url")]))))
           (author (get-table h "author")) (org (get-table author "organization")) (author? (hash-table? (hash-get h "author"))) (org? (hash-table? (hash-get author "organization"))) (addresses (get-texts h "repositoryURLs")))
      (when (and author? (string=? (get-text author "name") "")) (loses! 400 "if metadata.author exists, its name can't be empty"))
      (when (and org? (string=? (get-text org "name") "")) (loses! 400 "if metadata.author.organization exists, its name can't be empty"))
      (values (vector "Manifests" found "Metadata"
                (without-empty "author" (and author? (person author "organization" (and org? (person org)))) "description" (get-text h "description") "licenseURL" (get-text h "licenseURL") "originalPublicationTime" (get-text h "originalPublicationTime") "readmeURL" (get-text h "readmeURL") "repositoryURLs" addresses))
              addresses))))
(def (wants! at kind) (let (a (or (header (place-rq at) "Accept") "")) (unless (member a ["" kind]) (loses! 400 (string-append "Unexpected accept header. Should be '" kind "'.")))))
(def (swift-kind what) (string-append "application/vnd.swift.registry.v1+" what))
(def (swift-base at scope name) (string-append (app-url) "api/packages/" (string-downcase (hash-ref (place-owner at) 'name)) "/swift/" (path-escape scope) "/" (path-escape name) "/"))
(def (without-end s end) (if (string-suffix? end s) (substring s 0 (- (string-length s) (string-length end))) s))
(define-open-ways! "swift" (lambda (method rest) (and (equal? method "POST") (member rest '(() ("") ("login"))) #t)))
(define-registry! "swift" swift-fault
  (lambda (at method rest)
    (def get? (equal? method "GET"))
    (match rest
      ((or [] [""] ["login"]) (and (equal? method "POST") (if (place-user at) (bare 200) (loses! 401 ""))))
      (["identifiers"]
       (and get?
            (let (url (string-trim (query (place-rq at) "url")))
              (wants! at (swift-kind "json")) (when (string=? url "") (loses! 400 ""))
              (let (l (rows "SELECT package.name FROM package_version JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = 'swift' AND package_version.id IN (SELECT max(id) FROM package_version WHERE is_internal = 0 GROUP BY package_id) AND package_version.id IN (SELECT ref_id FROM package_property WHERE ref_type = 0 AND name = 'swift.repository_url' AND value = ?) ORDER BY package_version.created_unix DESC, package_version.id DESC"
                         (id-of (place-owner at)) url))
                (if (null? l) (loses! 404 "") (swift-json 200 (vector "identifiers" (map (cut hash-ref <> 'name) l))))))))
      ([scope name]
       (and get?
            (let* ((_ (wants! at (swift-kind "json"))) (name (without-end name ".json")) (l (in-order (own-versions at (string-append scope "." name)))) (base (swift-base at scope name)) (all (make-hash-table)))
              (for-each (lambda (v) (let (n (hash-ref v 'version)) (hash-put! all (string->symbol n) (vector "url" (string-append base n))))) l)
              (swift-json 200 (vector "releases" all) (cons "Link" (string-append "<" base (hash-ref (last l) 'version) ">; rel=\"latest-version\""))))))
      ([scope name version "Package.swift"]
       (and get?
            (let* ((_ (wants! at (swift-kind "swift"))) (v (own-version at (string-append scope "." name) version)) (wanted (string-trim (query (place-rq at) "swift-version"))) (n (and (not (string=? wanted "")) (read-version wanted #f))) (wanted (if n (short-version n) wanted))
                   (m (hash-get (get-table (metadata v) "Manifests") wanted)))
              (if (not m) (bare 303 swift-version (cons "Location" (string-append (swift-base at scope name) (path-escape version) "/Package.swift")))
                (make-answer 200 (append (named-as (if (string=? wanted "") "Package.swift" (string-append "Package@swift-" wanted ".swift"))) (list swift-version '("Content-Type" . "text/x-swift") '("X-Content-Type-Options" . "nosniff"))) (string->utf8 (get-text m "content")))))))
      ([scope name version]
       (def id (string-append scope "." name))
       (cond
        ((and get? (string-suffix? ".zip" version))
         (wants! at (swift-kind "zip"))
         (let* ((f (first-file (own-version at id (without-end version ".zip")))) (b (blob-by-id (hash-ref f 'blob_id)))) (give at f "application/zip" (hash-ref f 'name) swift-version (cons "Digest" (string-append "sha256=" (if b (hash-ref b 'hash_sha256) ""))))))
        (get?
         (wants! at (swift-kind "json"))
         (let* ((v (own-version at id (without-end version ".json"))) (b (blob-by-id (hash-ref (first-file v) 'blob_id))))
           (swift-json 200 (vector "id" id "version" (hash-ref v 'version) "resources" [(vector "name" "source-archive" "type" "application/zip" "checksum" (if b (hash-ref b 'hash_sha256) ""))] "metadata" (as-go (get-table (metadata v) "Metadata"))))))
        ((equal? method "PUT")
         (may-write! at) (wants! at (swift-kind "json"))
         (let (n (read-version version #f))
           (unless (and n (rx-find "^[a-zA-Z0-9][a-zA-Z0-9\\-]{0,38}$" scope) (rx-find "^[a-zA-Z0-9][a-zA-Z0-9\\-_]{0,99}$" name)) (loses! 400 (if n "" (string-append "Malformed version: " version))))
           (let (version (joined (map number->string (car n)) "."))
             (with-form at "source-archive"
               (lambda (t path fields)
                 (let (about (assoc "metadata" fields))
                   (let-values (((m addresses) (read-swift path (and about (> (u8vector-length (cdr about)) 0) (cdr about)))))
                     (keep-package! at id version t (string-append name "-" version ".zip") semver?: #t metadata: (go-json m) package-properties: [(cons "swift.scope" scope) (cons "swift.name" name)] version-properties: (map (cut cons "swift.repository_url" <>) addresses))
                     (bare 201 swift-version))))))))
        (else #f)))
      (else #f))))

;;; RubyGems: specs.4.8.gz and its like in Ruby's own format, info/<name>, versions, gems/<file>, api/v1/gems

;; what Ruby's Marshal writes: () nil, texts, truths, numbers, lists as vectors, and (user <class> <value>), (packed <class> <value>)
(def (marshalled v)
  (let ((names []) (out (open-output-u8vector)))
    (def (byte n) (write-u8 n out)) (def (bytes b) (write-subu8vector b 0 (u8vector-length b) out))
    (def (number n) (cond ((zero? n) (byte 0)) ((< 0 n 123) (byte (+ n 5))) ((> n 0) (let (l (let loop ((n n)) (if (zero? n) [] (cons (remainder n 256) (loop (quotient n 256)))))) (byte (length l)) (for-each byte l))) (else (error "no such numbers here"))))
    (def (text s) (let (b (string->utf8 s)) (number (u8vector-length b)) (bytes b)))
    (def (name s) (let (at (list-index* s names)) (if at (begin (byte 59) (number at)) (begin (set! names (append names [s])) (byte 58) (text s)))))
    (def (go v)
      (cond ((null? v) (byte 48)) ((eq? v #t) (byte 84)) ((eq? v #f) (byte 70)) ((fixnum? v) (byte 105) (number v))
            ((string? v) (byte 73) (byte 34) (text v) (number 1) (name "E") (byte 84))
            ((vector? v) (byte 91) (number (vector-length v)) (vector-for-each go v))
            ((eq? (car v) 'user) (byte 85) (name (cadr v)) (go (caddr v)))
            (else (let (b (marshalled (caddr v))) (byte 117) (name (cadr v)) (number (u8vector-length b)) (bytes b)))))
    (byte 4) (byte 8) (go v) (get-output-u8vector out)))
(def (list-index* s l) (let loop ((l l) (i 0)) (cond ((null? l) #f) ((string=? (car l) s) i) (else (loop (cdr l) (+ i 1))))))
;; what a gem needs is written into lines for others' programs: nothing in it may end one or part it otherwise
(def (requirements r)                       ; [[">=", {version: "0"}] …]
  (filter-map (lambda (x) (and (list? x) (= (length x) 2) (string? (car x)) (hash-table? (cadr x)) (let (v (hash-get (cadr x) "version")) (and (string? v) (or (and (member (car x) '("=" "!=" ">" "<" ">=" "<=" "~>")) (rx-find "^[0-9A-Za-z.\\-]*$" v)) (loses! 400 "package requirement is invalid")) (not (and (string=? (car x) ">=") (string=? v "0"))) (vector "restriction" (car x) "version" v))))) (get-list r "requirements")))
(def (read-gem path)                        ; => name version platform metadata
  (let* ((packed (or (read-tar path (lambda (name size read) (and (string=? name "metadata.gz") (read 4194304)))) (loses! 400 "metadata.gz file is missing")))
         (h (yaml-of (from-archive (lambda () (let (b (call-with-reader* packed (cut read-up-to <> 8388609))) (if (> (u8vector-length b) 8388608) (bad-archive "a file in it is too big") b)))) #t))
         (of (cut get-text h <>)) (name (of "name")) (version (let (v (hash-get (get-table h "version") "version")) (if (void? v) "" (chart-text v)))))
    (unless (and (plain-name? name) (not (rx-find "[\\s,|]" name))) (loses! 400 "package name is invalid"))
    (unless (rx-find "^[0-9]+(?:\\.[0-9a-zA-Z]+)*(?:-[0-9A-Za-z\\-]+(?:\\.[0-9A-Za-z\\-]+)*)?$" version) (loses! 400 "package version is invalid"))
    (unless (rx-find "^[A-Za-z0-9._\\-]*$" (of "platform")) (loses! 400 "package platform is invalid"))
    (let* ((deps (filter hash-table? (get-list h "dependencies"))) (these (lambda (runtime?) (filter-map (lambda (d) (and (eq? runtime? (string=? (get-text d "type") ":runtime")) (or (rx-find "^[A-Za-z0-9._\\-]+$" (get-text d "name")) (loses! 400 "package dependency is invalid")) (vector "name" (get-text d "name") "version" (requirements (get-table d "requirement"))))) deps))))
      [name version (of "platform")
       (without-empty "platform" (of "platform") "description" (of "description") "summary" (of "summary") "authors" (get-texts h "authors") "licenses" (get-texts h "licenses") "required_ruby_version" (requirements (get-table h "required_ruby_version"))
         "required_rubygems_version" (requirements (get-table h "required_rubygems_version")) "project_url" (web-link (of "homepage")) "runtime_dependencies" (these #t) "development_dependencies" (these #f))])))
(def (gem-file name version platform) (string-append (string-downcase (string-append name "-" version (if (member platform '("" "ruby")) "" (string-append "-" platform)))) ".gem"))
(def (gem-version v) (list 'user "Gem::Version" (vector (hash-ref v 'version))))
(def (gems at only-latest?)
  (rows (string-append "SELECT package_version.*, package.name AS package_name FROM package_version JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = 'rubygems' AND package_version.is_internal = 0"
          (if only-latest? " AND package_version.id IN (SELECT max(id) FROM package_version WHERE is_internal = 0 GROUP BY package_id)" "") " ORDER BY package_version.created_unix DESC, package_version.id DESC") (id-of (place-owner at))))
(def (gem-list name l) (make-answer 200 (append (named-as (string-append name ".gz")) '(("Content-Type" . "application/octet-stream") ("X-Content-Type-Options" . "nosniff")))
                         (compress-gz (marshalled (list->vector (map (lambda (v) (vector (hash-ref v 'package_name) (gem-version v) (get-text (metadata v) "platform"))) l))))))
(def (written l) (joined (map (lambda (r) (string-append (get-text r "restriction") " " (get-text r "version"))) (if (null? l) [(hash ("restriction" ">=") ("version" "0"))] l)) "&"))
(def (gem-info name l)
  (string-append "---\n"
    (string-concatenate
      (map (lambda (v)
             (let* ((m (metadata v)) (platform (get-text m "platform")) (f (file-named v (gem-file name (hash-ref v 'version) platform))) (b (and f (blob-by-id (hash-ref f 'blob_id)))) (more (lambda (k title) (let (l (get-list m k)) (if (null? l) "" (string-append "," title ":" (written l)))))))
               (string-append (hash-ref v 'version) (if (member platform '("" "ruby")) "" (string-append "-" platform)) " " (joined (map (lambda (d) (string-append (get-text d "name") ":" (written (get-list d "version")))) (get-list m "runtime_dependencies")) ",")
                 "|checksum:" (if b (hash-ref b 'hash_sha256) "") (more "required_ruby_version" "ruby") (more "required_rubygems_version" "rubygems") "\n")))
        l))))
(def (gem-of at file)                       ; the version whose file that is
  (let (l (rows "SELECT package_file.* FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = 'rubygems' AND package_version.is_internal = 0 AND package_file.lower_name = ?" (id-of (place-owner at)) (string-downcase file)))
    (if (= (length l) 1) (car l) (loses! 404 ""))))
(define-registry! "rubygems" plain-text
  (lambda (at method rest)
    (def get? (equal? method "GET"))
    (match rest
      (["specs.4.8.gz"] (and get? (gem-list "specs.4.8" (gems at #f))))
      (["latest_specs.4.8.gz"] (and get? (gem-list "latest_specs.4.8" (gems at #t))))
      (["prerelease_specs.4.8.gz"] (and get? (gem-list "prerelease_specs.4.8" [])))
      (["info" name] (and get? (let (l (versions-named (place-owner at) "rubygems" name)) (if (null? l) (loses! 404 (string-append "Could not find package " name)) (plain-text 200 (gem-info (name-of (car l)) l))))))
      (["versions"]
       (and get?
            (plain-text 200
              (string-concatenate (cons* "---\n" (map (lambda (p)
                       (let ((name (hash-ref p 'name)) (l (versions-of p)))
                         (if (null? l) ""
                           (string-append name " " (joined (map (lambda (v) (let (platform (get-text (metadata v) "platform")) (string-append (hash-ref v 'version) (if (member platform '("" "ruby")) "" (string-append "_" platform))))) l) ",")
                             " " (hex-encode (md5 (string->utf8 (gem-info name l)))) "\n"))))
                  (rows "SELECT * FROM package WHERE owner_id = ? AND type = 'rubygems' AND is_internal = 0 ORDER BY lower_name" (id-of (place-owner at)))))))))
      (["quick" "Marshal.4.8" file]
       (and get?
            (let* ((_ (unless (string-suffix? ".gemspec.rz" file) (loses! 501 ""))) (f (gem-of at (string-append (without-end file "gemspec.rz") "gem"))) (v (version-by-id (hash-ref f 'version_id))) (m (metadata v)) (of (cut get-text m <>)) (platform (of "platform")) (many (lambda (k) (let (l (get-texts m k)) (list->vector l)))))
              (make-answer 200 (append (named-as file) '(("Content-Type" . "application/octet-stream") ("X-Content-Type-Options" . "nosniff")))
                (compress (marshalled (list 'packed "Gem::Specification"
                                        (vector "3.2.3" 4 (name-of v) (gem-version v) [] (of "summary") [] [] platform (vector) [] "" (many "authors") (of "description") (of "project_url") #t platform [] (many "licenses")))))))))
      (["gems" file] (and get? (give at (gem-of at file))))
      ((or ["api" "v1" "gems"] ["api" "v1" "gems" ""])
       (and (equal? method "POST")
            (begin
              (may-write! at)
              (with-chart at (lambda (t path) (with ([name version platform m] (read-gem path)) (keep-package! at name version t (gem-file name version platform) semver?: #t metadata: (go-json m)) (bare 201)))))))
      (["api" "v1" "gems" "yank"]
       (and (equal? method "DELETE")
            (let* ((_ (may-write! at)) (f (form (place-rq at))) (of (lambda (k) (let (v (form-value f k)) (if (and (string? v) (not (string=? v ""))) v (query (place-rq at) k)))))) (drop-version! at (own-version at (of "gem_name") (of "version"))) (bare 200))))
      (else #f))))
