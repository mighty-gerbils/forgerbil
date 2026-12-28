;;; signed-registries.ss: packages of distributions: Debian, Alpine, Arch, RPM, ALT (routers/api/packages, services/packages, modules/packages of the
;;; same names). What their programs load first is an index of all there is, signed with a key of the owner's own: it is made anew after every change
;;; and kept as files of a version `_repository` of a package nobody sees, as Forgejo does (`index-anew!` in packages.ss says when and how). It may be
;;; large: it is written into files aside, with what one package says of itself in memory at a time, and never where the database is held. What a package
;;; says of itself comes from somebody else.
;;; A key is made before the store is held, never within: making one takes the database's lock.
(import "../text/lists" (only-in "git" drain) :std/io :std/string/misc "../text/patterns" :std/encoding/json :std/encoding/base64 :std/encoding/hex :std/encoding/zlib (only-in :std/crypto/digest sha1 sha256) (only-in :std/crypto/random random-bytes)
        "../template/value" "settings" "helpers" "db" "model" "web" "api" (only-in "storage" aside-in forget-aside!) "packages" (only-in "accounts" put-user-setting!) "registry" "registries" (only-in "more-registries" plain-name?) (only-in "package-pages" registry-host) "unpack" "zstd" "gzip-part"
        "rpm" "pgp-sign" (only-in "jwt" make-key signer-public sign-bytes) (only-in "issue-write" id-of insert!))
(export tar-entry tar-end)

;;; What they share

(def making-key (make-mutex 'keys))
(def (key-pair owner kind make)             ; => (private . public) as text; made when there is none
  (let ((get (lambda (k) (value "SELECT setting_value FROM user_setting WHERE user_id = ? AND setting_key = ?" (id-of owner) k))) (a (string-append kind ".key.private")) (b (string-append kind ".key.public")))
    (def (there) (let ((x (get a)) (y (get b))) (and x y (not (string=? x "")) (not (string=? y "")) (cons x y))))
    (or (there)
        (with-lock making-key
          (lambda () (or (there) (let-values (((private public) (make))) (in-transaction (lambda () (put-user-setting! owner a private) (put-user-setting! owner b public))) (cons private public))))))))
(def (pgp-pair owner kind)
  (key-pair owner kind
    (lambda () (new-pgp-key (cond ((string=? kind "debian") "(Debian Registry)") ((string=? kind "rpm") "(RPM Registry)") (else (let (name (hash-ref owner 'name)) (string-append name " (Arch Package signature only) <" name "@noreply." (registry-host) ">"))))))))
(def (signer-of owner kind) (read-pgp-secret (car (pgp-pair owner kind))))
(def (give-text at name kind s) (make-answer 200 (append (named-as name) (list (cons "Content-Type" kind) '("X-Content-Type-Options" . "nosniff"))) (if (equal? (rq-method (place-rq at)) "HEAD") (u8vector) (string->utf8 s))))
(def (give-key at kind) (give-text at "repository.key" "application/pgp-keys" (cdr (pgp-pair (place-owner at) kind))))

;; the owner's packages of a kind with that composite key, oldest first: a file's row, its blob, its package
(def of-owner " FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id JOIN package_blob ON package_blob.id = package_file.blob_id WHERE package.owner_id = ? AND package.type = ? AND package_version.is_internal = 0 AND package_file.is_lead = 1 AND package_file.composite_key = ?")
(def (files-with owner type key)
  (rows (string-append "SELECT package_file.id, package_file.name, package_file.version_id, package_blob.size, package_blob.hash_md5, package_blob.hash_sha1, package_blob.hash_sha256, package_blob.hash_sha512, package_blob.hash_blake2b, package.name AS package_name, package_version.version AS version_name"
          of-owner " ORDER BY package.lower_name, package_version.created_unix, package_file.id") (id-of owner) type key))
;; what its properties and its metadata say, asked for one after the other: use gets the row with both. One that went meanwhile is passed over
(def (with-details f use)
  (let ((v (row "SELECT metadata_json FROM package_version WHERE id = ?" (hash-ref f 'version_id))) (l (properties of-file (id-of f))) (about (make-hash-table)) (f (hash-copy f)))
    (when (and v (pair? l))
      (for-each (lambda (p) (hash-put! about (hash-ref p 'name) (text (hash-ref p 'value)))) l)
      (hash-put! f 'metadata_json (hash-ref v 'metadata_json)) (hash-put! f 'about about) (use f))))
;; one property of all of them => (lambda (file) its value or #f)
(def (told-of owner type key name)
  (let (h (make-hash-table-eqv))
    (for-each (lambda (r) (hash-put! h (hash-ref r 'ref_id) (text (hash-ref r 'value)))) (rows (string-append "SELECT ref_id, value FROM package_property WHERE ref_type = 1 AND name = ? AND ref_id IN (SELECT package_file.id" of-owner ")") name (id-of owner) type key))
    (lambda (f) (hash-get h (id-of f)))))
(def (grouped l of)                         ; => a table: what `of` says of them => those, in order
  (let (h (make-hash-table)) (for-each (lambda (f) (let (k (of f)) (when k (hash-put! h k (cons f (or (hash-get h k) [])))))) (reverse l)) h))
;; each architecture has an index of its own, made anew with every upload: nobody needs hundreds
(def (one-more-architecture! at name key architecture)
  (let (l (map (cut hash-ref <> 'value) (rows (string-append "SELECT DISTINCT value FROM package_property WHERE ref_type = 1 AND name = ? AND ref_id IN (SELECT package_file.id" of-owner ")") name (id-of (place-owner at)) (place-type at) key)))
    (when (and (>= (length l) 100) (not (member architecture l))) (loses! 400 "a repository has 100 architectures at most"))))
(def (says f name) (or (hash-get (hash-ref f 'about) name) ""))
(def (file-of-owner at name key)            ; by its name alone
  (row (string-append "SELECT package_file.*" " FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = ? AND package_version.is_internal = 0 AND package_file.lower_name = ? AND package_file.composite_key = ? ORDER BY package_file.id LIMIT 1")
       (id-of (place-owner at)) (place-type at) (string-downcase name) key))
(def (give-it at name key (kind "application/octet-stream")) (give at (or (file-of-owner at name key) (gone! "package file")) kind))
(def (drop-it! at name key) (let (f (or (file-of-owner at name key) (gone! "package file"))) (remove-file! (place-user at) (place-owner at) (version-by-id (hash-ref f 'version_id)) f) (bare 204)))

(def (index-name type) (if (string=? type "alt") "_rpm" (string-append "_" type)))
(def (index-file owner type name key)       ; without making anything
  (row "SELECT package_file.* FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = ? AND package.is_internal = 1 AND package.lower_name = ? AND package_file.lower_name = ? AND package_file.composite_key = ?"
       (id-of owner) type (index-name type) (string-downcase name) key))
(def (give-index at name key) (give at (or (index-file (place-owner at) (place-type at) name key) (gone! "package file"))))
;; in the store held: a small file beside others, in the place of an old one
(def (put-beside! v type name bytes key) (with-taken (lambda (take) (take bytes (u8vector-length bytes))) #f (lambda (t) (add-file! v (keep-blob! t) name #f [] key #t type))))
(def (unique l) (let (seen (make-hash-table)) (filter (lambda (x) (and (not (hash-get seen x)) (begin (hash-put! seen x #t) #t))) l)))
;; files aside, for put!. fill: as in packages.ss
(def (say take s) (let (b (if (string? s) (string->utf8 s) s)) (take b (u8vector-length b))))
(def (aside fill) (take-aside! fill #f))
(def (packed-gz fill)
  (let (path (aside-in "packages"))
    (unwind-protect
     (begin
       (using (out (open-deflate-gz-writer (open-file-writer path)) : Writer) ; closing it closes the file
         (unwind-protect (fill (lambda (b n) (when (> n 0) (out.write b 0 n)))) (out.close)))
       (aside (file-fill path)))
     (forget-aside! path))))
(def (packed-xz t) (aside (lambda (take) (call-with-reader* (unpacked-by "/usr/bin/xz" "-c" (taken-path t)) (lambda (r) (drain r take))))))
(def (sorted l) (list-sort string<? (unique l)))
;; a file aside that may be packed: what tar-find and others read; by its first bytes
(def (opened path)
  (let (b (with-file path (lambda (p size) (piece p 0 (min size 6)))))
    (def (starts? . l) (and (>= (u8vector-length b) (length l)) (andmap = l (u8vector->list (subu8vector b 0 (length l))))))
    (cond ((starts? 40 181 47 253) (values "zst" (unpacked-by "/usr/bin/zstd" "-dcq" path))) ((starts? 253 55 122 88 90) (values "xz" (unpacked-by "/usr/bin/xz" "-dcq" path))) ((starts? 31 139) (values "gz" path)) (else (values #f path)))))
(def (place-name? s) (and (rx-find "^[^\\x00-\\x20\\x7f|/\\\\]{1,100}$" s) (not (member s '("." ".."))) #t))
(def (trimmed-slashes s) (rx-replace "/+$" (rx-replace "^/+" s "") ""))
(def (group-name? s) (and (<= (string-length s) 200) (or (string=? s "") (andmap place-name? (split-on s #\/)))))
(def (split-on s c) (let loop ((i 0) (from 0) (out [])) (cond ((= i (string-length s)) (reverse (cons (substring s from i) out))) ((char=? (string-ref s i) c) (loop (+ i 1) (+ i 1) (cons (substring s from i) out))) (else (loop (+ i 1) from out)))))
(def (kept-lines s) (map (lambda (l) (if (string-suffix? "\r" l) (substring l 0 (- (string-length l) 1)) l)) (split-on (text-subst s "\x0;" "") #\newline)))
(def (whole-number s) (or (and (rx-find "^[+-]?[0-9]{1,18}$" s) (string->number s)) 0))
;; "key = value" lines, without those that begin with #: each is given both
(def (each-setting s proc) (for-each (lambda (l) (unless (string-prefix? "#" l) (let (i (string-index l #\=)) (when i (proc (string-trim (substring l 0 i)) (string-trim (substring l (+ i 1) (string-length l)))))))) (kept-lines s)))
(def (collected) (let (h (make-hash-table)) (values h (lambda (k v) (hash-put! h k (cons v (or (hash-get h k) [])))) (lambda (k) (reverse (or (hash-get h k) []))) (lambda (k) (let (l (or (hash-get h k) [])) (if (null? l) "" (car l)))))))

;; tar, written: Go's own form of it
(def (tar-entry name b mode) (u8vector-append (tar-head name (u8vector-length b) mode) b (tar-fill (u8vector-length b))))
(def (tar-fill size) (make-u8vector (modulo (- size) 512) 0)) ; after so many bytes
(def (tar-head name size mode)
  (let (n (string->utf8 name))
    (def (block name kind size)
      (let (h (make-u8vector 512 0))
        (def (put at s) (let (b (if (string? s) (string->utf8 s) s)) (subu8vector-move! b 0 (u8vector-length b) h at)))
        (def (octal n digits) (let (s (number->string n 8)) (string-append (make-string (- digits (string-length s)) #\0) s)))
        (put 0 name) (put 100 (octal mode 7)) (put 108 (octal 0 7)) (put 116 (octal 0 7)) (put 124 (octal size 11)) (put 136 (octal 0 11)) (put 148 "        ") (put 156 kind) (put 257 "ustar") (put 263 "00") (put 329 (octal 0 7)) (put 337 (octal 0 7))
        (put 148 (string-append (octal (let loop ((i 0) (n 0)) (if (= i 512) n (loop (+ i 1) (+ n (u8vector-ref h i))))) 6) "\x0; ")) h))
    (if (<= (u8vector-length n) 100) (block n "0" size)
      (let* ((rest (string-append " path=" name "\n")) (long (u8vector-length (string->utf8 rest))) (all (let loop ((k (+ long 2))) (let (now (+ long (string-length (number->string k)))) (if (= now k) k (loop now))))) (record (string->utf8 (string-append (number->string all) rest))))
        (u8vector-append (block (string->utf8 "PaxHeaders.0/long") "x" (u8vector-length record)) record (tar-fill (u8vector-length record)) (block (subu8vector n 0 100) "0" size))))))
(def tar-end (make-u8vector 1024 0))

;;; Debian: pool/<distribution>/<component>/upload, dists/…

(def (deb-control path)                     ; the text of `control` in control.tar… in an ar archive
  (let (b (with-file path
            (lambda (p size)
              (unless (and (> size 8) (equal? (piece p 0 8) (string->utf8 "!<arch>\n"))) (bad-archive "invalid ar file"))
              (let loop ((at 8))
                (if (> (+ at 60) size) (bad-archive "control file is missing")
                  (let* ((h (name-text (piece p at 60))) (name (rx-replace "/$" (string-trim (substring h 0 16)) "")) (n (string->number (string-trim (substring h 48 58)))))
                    (unless (and (fixnum? n) (>= n 0) (<= (+ at 60 n) size)) (bad-archive "invalid ar file"))
                    (if (string-prefix? "control.tar" name)
                      (begin (unless (member name '("control.tar" "control.tar.gz" "control.tar.xz" "control.tar.zst")) (bad-archive "unsupported compression algorithm")) (when (> n 16777216) (bad-archive "a file in it is too big")) (piece p (+ at 60) n))
                      (loop (+ at 60 n (modulo n 2))))))))))
    (let (t (take-bytes! b))
      (unwind-protect
       (let-values (((_ open) (opened (taken-path t))))
         (or (tar-find open (lambda (name size read) (and (string=? (rx-replace "^.*/" name "") "control") (name-text (read 1048576)))) most: 268435456) (bad-archive "control file is missing")))
       (forget-aside! (taken-path t))))))
(def (read-control s)                       ; => name version architecture text metadata
  (let ((key "") (about []) (new? #f) (needs []) (of (make-hash-table)) (l (filter (lambda (l) (not (string=? (string-trim l) ""))) (kept-lines s))))
    (for-each
     (lambda (line)
       (let (trimmed (string-trim line))
         (if (memv (string-ref line 0) '(#\space #\tab))
           (cond ((string=? key "Description") (cond ((string=? line " .") (set! about (cons "\n\n" about)) (set! new? #t)) (new? (set! new? #f) (set! about (cons (rx-replace "^ " line "") about))) (else (set! about (cons line about)))))
                 ((string=? key "Depends") (set! needs (cons trimmed needs))))
           (let (i (string-index trimmed #\:))
             (when i
               (let (v (string-trim (substring trimmed (+ i 1) (string-length trimmed))))
                 (set! key (substring trimmed 0 i)) (cond ((string=? key "Description") (set! about [v])) ((string=? key "Depends") (set! needs (cons v needs))) (else (hash-put! of key v)))))))))
     l)
    (let* ((get (lambda (k) (or (hash-get of k) ""))) (name (get "Package")) (version (get "Version")) (architecture (get "Architecture")) (who (get "Maintainer")) (named (rx-find "^\"?([^\"<>]*[^\"<>\\s])\"?\\s*<[^<>\\s]+@[^<>\\s]+>$" who)))
      (unless (rx-find "^[a-z0-9][a-z0-9+,.\\-]+$" name) (loses! 400 "package name is invalid"))
      (unless (rx-find "^(?:[1-9]?[0-9]:)?[a-zA-Z0-9.+~]+(?:-[a-zA-Z0-9.+~\\-]+)?$" version) (loses! 400 "package version is invalid"))
      (unless (rx-find "^[a-zA-Z0-9][a-zA-Z0-9\\-]*$" architecture) (loses! 400 "package architecture is invalid"))
      [name version architecture (string-trim (joined l "\n"))
       (without-empty "maintainer" (if named (cadr named) who) "project_url" (web-link (get "Homepage")) "description" (string-concatenate (reverse about)) "dependencies" (map string-trim (split-on (string-concatenate (reverse needs)) #\,)))])))
(def (deb-file name version architecture) (string-append name "_" version "_" architecture ".deb"))
(def packages-files '("Packages" "Packages.gz" "Packages.xz"))
(def (index-files v) (rows "SELECT package_file.name, package_file.composite_key, package_blob.size, package_blob.hash_md5, package_blob.hash_sha1, package_blob.hash_sha256, package_blob.hash_sha512 FROM package_file JOIN package_blob ON package_blob.id = package_file.blob_id WHERE package_file.version_id = ? ORDER BY package_file.id" (id-of v)))
(define-index! "debian" (index-name "debian")
  (lambda (owner v keys put! drop!)
    (let* ((key (signer-of owner "debian")) (there (index-files v)) (now (make-hash-table)) (new []) (place (lambda (f) (string-append (hash-ref f 'composite_key) "/" (hash-ref f 'name)))))
      ;; now: what is made or dropped here => its row or #f; new: the rows of what is made
      (def (kept! name to t props)
        (put! name to t props)
        (let (f (hash (name name) (composite_key to) (size (taken-size t)) (hash_md5 (taken-md5 t)) (hash_sha1 (taken-sha1 t)) (hash_sha256 (taken-sha256 t)) (hash_sha512 (taken-sha512 t)))) (hash-put! now (place f) f) (set! new (cons f new)) t))
      (for-each
       (lambda (k)
         (with ([distribution component] (split-on k #\|))
           (let* ((architecture (told-of owner "debian" k "debian.architecture")) (by (grouped (files-with owner "debian" k) architecture)) (before (string-append k "|"))
                  (old (filter-map (lambda (f) (let (c (hash-ref f 'composite_key)) (and (string-prefix? before c) (substring c (string-length before) (string-length c))))) there)))
             (for-each
              (lambda (a)
                (let ((l (or (hash-get by a) [])) (to (string-append before a)) (first? #t))
                  (if (null? l) (for-each (lambda (n) (drop! n to) (hash-put! now (string-append to "/" n) #f)) packages-files)
                    (let* ((props [(cons "debian.repository.include_in_release" "") (cons "debian.distribution" distribution) (cons "debian.component" component) (cons "debian.architecture" a)])
                           (plain (kept! "Packages" to
                                    (aside (lambda (take)
                                             (for-each (cut with-details <>
                                                         (lambda (f)
                                                           (say take (string-append (if first? "" "\n") (says f "debian.control") "\nFilename: pool/" distribution "/" component "/" (hash-ref f 'name) "\nSize: " (number->string (hash-ref f 'size)) "\nMD5sum: " (hash-ref f 'hash_md5) "\nSHA1: " (hash-ref f 'hash_sha1)
                                                                       "\nSHA256: " (hash-ref f 'hash_sha256) "\nSHA512: " (hash-ref f 'hash_sha512) "\n"))
                                                           (set! first? #f)))
                                                       l))) props)))
                      (kept! "Packages.gz" to (packed-gz (file-fill (taken-path plain))) props) (kept! "Packages.xz" to (packed-xz plain) props)))))
              (sorted (append old (hash-keys by)))))))
       keys)
      ;; all of the index as it will be: what stays as it is keeps its place
      (let* ((same? (lambda (f g) (equal? (hash-ref f 'hash_sha256) (hash-ref g 'hash_sha256)))) (stays (filter (lambda (f) (let (p (place f)) (or (not (hash-key? now p)) (let (g (hash-get now p)) (and g (same? f g)))))) there)) (known (make-hash-table)))
        (for-each (lambda (f) (hash-put! known (place f) #t)) stays)
        (let (all (append stays (filter (lambda (f) (not (hash-get known (place f)))) (reverse new)))) (for-each (cut debian-release! put! drop! key all <>) (unique (map (lambda (k) (car (split-on k #\|))) keys))))))))
;; whose index it is. A server that says no name in app.ini goes on with the one Forgejo wrote: apt refuses an index whose origin has changed
(def (origin) (setting "APP_NAME" "Forgejo: Beyond coding. We Forge."))
(def (debian-release! put! drop! key files distribution)
  (let (l (filter-map (lambda (f) (let (k (split-on (hash-ref f 'composite_key) #\|)) (and (= 3 (length k)) (string=? (car k) distribution) (cons f (cdr k))))) files))
    (if (null? l) (for-each (cut drop! <> distribution) '("Release" "Release.gpg" "InRelease"))
      (let* ((sums (lambda (title column) (string-append title ":\n" (string-concatenate (map (lambda (x) (string-append " " (hash-ref (car x) column) " " (number->string (hash-ref (car x) 'size)) " " (cadr x) "/binary-" (caddr x) "/" (hash-ref (car x) 'name) "\n")) l)))))
             (us (origin)) (s (string-append "Origin: " us "\nLabel: " us "\nSuite: " distribution "\nCodename: " distribution "\nComponents: " (joined (sorted (map cadr l)) " ") "\nArchitectures: " (joined (sorted (map caddr l)) " ") "\nDate: " (utc-date (current-seconds)) "\nAcquire-By-Hash: yes\n"
                                                                    (sums "MD5Sum" 'hash_md5) (sums "SHA1" 'hash_sha1) (sums "SHA256" 'hash_sha256) (sums "SHA512" 'hash_sha512))))
        (for-each (lambda (name what) (put! name distribution (aside (cut say <> what)) [(cons "debian.distribution" distribution)])) '("Release" "Release.gpg" "InRelease") [s (pgp-detached key (string->utf8 s)) (pgp-clear-signed key s)])))))
(def (utc-date t) (text-subst (http-date t) " GMT" " UTC"))
(def (debian-file at key name)
  (match name
    ([file] (give-index at file key))
    (["by-hash" algorithm hash*]
     (let* ((column (assoc (string-downcase algorithm) '(("md5sum" "hash_md5") ("md5" "hash_md5") ("sha1" "hash_sha1") ("sha256" "hash_sha256") ("sha512" "hash_sha512")))) (_ (unless (and column (rx-find "^[0-9a-fA-F]{32,128}$" hash*)) (gone! "package file"))) (owner (place-owner at)))
       (give at (or (row (string-append "SELECT package_file.* FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id JOIN package_blob ON package_blob.id = package_file.blob_id WHERE package.owner_id = ? AND package.type = 'debian' AND package.is_internal = 1 AND package_blob."
                              (cadr column) " = ? ORDER BY package_file.id LIMIT 1") (id-of owner) (string-downcase hash*)) (gone! "package file")))))
    (else #f)))
(define-registry! "debian" plain-text
  (lambda (at method rest)
    (def get? (member method '("GET" "HEAD")))
    (match rest
      (["repository.key"] (and get? (give-key at "debian")))
      (["dists" distribution . more]
       (and get?
            (match more
              ([file] (debian-file at distribution more))
              (["by-hash" _ _] (and (equal? method "GET") (debian-file at distribution more)))
              ([component architecture . name] (and (or (equal? method "GET") (= 1 (length name))) (debian-file at (string-append distribution "|" component "|" (rx-replace "^binary-" architecture "")) name)))
              (else #f))))
      (["pool" distribution component "upload"]
       (and (equal? method "PUT")
            (let ((distribution (string-trim distribution)) (component (string-trim component)))
              (may-write! at) (unless (and (place-name? distribution) (place-name? component)) (loses! 400 "invalid distribution or component"))
              (with-upload at
                (lambda (t)
                  (with ([name version architecture control m] (from-archive (lambda () (read-control (deb-control (taken-path t))))))
                    (one-more-architecture! at "debian.architecture" (string-append distribution "|" component) architecture)
                    (keep-package! at name version t (deb-file name version architecture) again?: #t metadata: (go-json m) key: (string-append distribution "|" component)
                      file-properties: [(cons "debian.distribution" distribution) (cons "debian.component" component) (cons "debian.architecture" architecture) (cons "debian.control" control)])
                    (bare 201)))))))
      (["pool" distribution component file] (and (equal? method "GET") (string-suffix? ".deb" file) (give-it at file (string-append distribution "|" component) "application/vnd.debian.binary-package")))
      (["pool" distribution component name version architecture] (and (equal? method "DELETE") (begin (may-write! at) (drop-it! at (deb-file name version architecture) (string-append distribution "|" component)))))
      (else #f))))

;;; Alpine: <branch>/<repository> takes a package, <branch>/<repository>/<architecture>/APKINDEX.tar.gz is the index

(def (alpine-pair owner) (key-pair owner "alpine" (lambda () (new-rsa-pem "RS384"))))
(def (fingerprint private) (hex-encode (sha256 (signer-public (make-key "RS256" private)))))
(def (read-apk path)                        ; the text of .PKGINFO and the sum of the part of gzip it is in
  (let* ((b (with-file path (lambda (p size) (piece p 0 (min size 33554432))))) (n (u8vector-length b)))
    (let loop ((from 0) (parts 8))          ; a signature, what the package says, its files: each may unpack to much
      (if (or (>= from n) (zero? parts)) (bad-archive "PKGINFO file is missing")
        (let-values (((part to) (gzip-part b from 67108864)))
          (unless part (bad-archive (if (= from 0) "gzip: invalid header" "PKGINFO file is missing")))
          (let (s (tar-find part (lambda (name size read) (and (string=? name ".PKGINFO") (name-text (read 4194304))))))
            (if s (values s (string-append "Q1" (base64-encode (sha1 (subu8vector b from to))))) (loop to (- parts 1)))))))))
(def (read-pkginfo s sum)                   ; => name version metadata architecture (architecture => the file's metadata)
  (let-values (((_ add! all of) (collected)))
    (each-setting s (lambda (k v) (add! k v)))
    (let ((some (lambda (k) (filter (lambda (s) (not (string=? s ""))) (all k)))) (n (lambda (k) (whole-number (of k)))))
      (when (string=? (of "pkgname") "") (loses! 400 "package name is invalid")) (when (string=? (of "pkgver") "") (loses! 400 "package version is invalid"))
      (unless (rx-find "^[a-zA-Z0-9._+\\-]+$" (of "pkgname")) (loses! 400 "package name is invalid")) (unless (rx-find "^[a-zA-Z0-9._+~\\-]+$" (of "pkgver")) (loses! 400 "package version is invalid"))
      [(of "pkgname") (of "pkgver") (without-empty "description" (of "pkgdesc") "license" (of "license") "project_url" (web-link (of "url")) "maintainer" (of "maintainer")) (of "arch")
       (lambda (architecture)
         (without-empty 'always "checksum" sum "packager" (of "packager") "build_date" (n "builddate") "size" (n "size") "architecture" architecture "origin" (of "origin") "commit_hash" (of "commit") "install_if" (of "install_if")
           "provides" (some "provides") "dependencies" (some "depend") "provider_priority" (n "provider_priority")))])))
(def (from-json s) (let (h (with-catch (lambda (_) #f) (lambda () (string->json s (JSONReadOptions object-as-hash: #t))))) (if (hash-table? h) h (make-hash-table))))
(def (count-in h k) (let (v (hash-get h k)) (if (exact-integer? v) v 0)))
(define-index! "alpine" (index-name "alpine")
  (lambda (owner v keys put! drop!)
    (let* ((private (car (alpine-pair owner))) (key (make-key "RS256" private)))
      (for-each
       (lambda (k)
         (let (l (files-with owner "alpine" k))
           (if (null? l) (drop! "APKINDEX.tar.gz" k)
             (with-taken (lambda (take) (for-each (cut with-details <> (lambda (f) (say take (apk-lines f)))) l)) #f
               (lambda (plain)
                 (let (index (packed-gz (lambda (take) (say take (tar-head "APKINDEX" (taken-size plain) #o600)) ((file-fill (taken-path plain)) take) (say take (tar-fill (taken-size plain))) (say take tar-end))))
                   (unwind-protect
                    (let (signature (compress-gz (tar-entry (string-append ".SIGN.RSA." (hash-ref owner 'lower_name) "@" (fingerprint private) ".rsa.pub") (sign-bytes key 1 (taken-bytes index)) #o600)))
                      (put! "APKINDEX.tar.gz" k (aside (lambda (take) (say take signature) ((file-fill (taken-path index)) take))) []))
                    (forget-aside! (taken-path index)))))))))
       keys))))
(def (apk-lines f)
  (let* ((m (metadata f)) (x (from-json (says f "alpine.metadata"))) (line (lambda (mark s) (string-append mark ":" s "\n"))) (some (lambda (mark s) (if (string=? s "") "" (line mark s)))) (n (lambda (k) (number->string (count-in x k)))))
    (string-append (line "C" (get-text x "checksum")) (line "P" (hash-ref f 'package_name)) (line "V" (hash-ref f 'version_name)) (line "A" (get-text x "architecture")) (some "T" (get-text m "description")) (some "U" (get-text m "project_url")) (some "L" (get-text m "license"))
      (line "S" (number->string (hash-ref f 'size))) (line "I" (n "size")) (line "o" (get-text x "origin")) (line "m" (get-text m "maintainer")) (line "t" (n "build_date")) (some "c" (get-text x "commit_hash")) (some "D" (joined (get-texts x "dependencies") " "))
      (some "p" (joined (get-texts x "provides") " ")) (some "i" (get-text x "install_if")) (if (> (count-in x "provider_priority") 0) (line "k" (n "provider_priority")) "") "\n")))
(define-registry! "alpine" plain-text
  (lambda (at method rest)
    (match rest
      (["key"] (and (equal? method "GET") (let (pair (alpine-pair (place-owner at))) (give-text at (string-append (hash-ref (place-owner at) 'lower_name) "@" (fingerprint (car pair)) ".rsa.pub") "application/x-pem-file" (cdr pair)))))
      ([branch repository]
       (and (equal? method "PUT")
            (let ((branch (string-trim branch)) (repository (string-trim repository)))
              (may-write! at) (unless (and (place-name? branch) (place-name? repository)) (loses! 400 "invalid branch or repository"))
              (with-upload at
                (lambda (t)
                  (with ([name version m architecture about] (from-archive (lambda () (let-values (((s sum) (read-apk (taken-path t)))) (read-pkginfo s sum)))))
                    (let (all (if (string=? architecture "noarch") (let (l (architectures-in (place-owner at) repository)) (if (null? l) ["x86_64"] l)) [architecture]))
                      (unless (andmap place-name? all) (loses! 400 "package architecture is invalid"))
                      (let (there (architectures-in (place-owner at) repository)) (when (and (>= (length there) 100) (not (andmap (cut member <> there) all))) (loses! 400 "a repository has 100 architectures at most")))
                      (for-each
                       (lambda (a)
                         (let* ((path (string-append (taken-path t) "-" a)) (t (begin (copy-file (taken-path t) path) (make-taken path (taken-size t) (taken-md5 t) (taken-sha1 t) (taken-sha256 t) (taken-sha512 t) (taken-blake2b t))))) ; keeping one moves it
                           (unwind-protect
                            (keep-package! at name version t (string-append name "-" version ".apk") again?: #t metadata: (go-json m) key: (string-append branch "|" repository "|" a)
                              file-properties: [(cons "alpine.branch" branch) (cons "alpine.repository" repository) (cons "alpine.architecture" a) (cons "alpine.metadata" (go-json (about a)))])
                            (forget-aside! path))))
                       all)
                      (bare 201))))))))
      ([branch repository architecture "APKINDEX.tar.gz"] (and (equal? method "GET") (give-index at "APKINDEX.tar.gz" (string-append branch "|" repository "|" architecture))))
      ([branch repository architecture file]
       (let (key (string-append branch "|" repository "|" architecture)) (cond ((equal? method "GET") (give-it at file key)) ((equal? method "DELETE") (may-write! at) (drop-it! at file key)) (else #f))))
      (else #f))))
(def (architectures-in owner repository)
  (map (cut hash-ref <> 'value)
    (rows "SELECT DISTINCT package_property.value FROM package_property JOIN package_file ON package_file.id = package_property.ref_id JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = 'alpine' AND package_property.ref_type = 1 AND package_property.name = 'alpine.architecture' AND package_file.id IN (SELECT ref_id FROM package_property WHERE ref_type = 1 AND name = 'alpine.repository' AND value = ?) ORDER BY package_property.value"
          (id-of owner) repository)))

;;; Arch: <group> takes a package, <group>/<architecture>/<file> gives one, its signature, or the index as <anything>.db

(def (read-arch t)                          ; => packed how, the text of .PKGINFO, the names of the files
  (let-values (((kind open) (opened (taken-path t))))
    (unless kind (loses! 400 "not supported compression"))
    (let ((info #f) (tree? #f) (files []) (n 0) (long 0)) ; limits far beyond any package of a distribution
      (tar-find open all?: #t most: 17179869184
        (lambda (name size read)
          (let (base (rx-replace "^.*/([^/]+/?)$" name "\\1"))
            (cond ((string=? base ".PKGINFO") (when info (bad-archive "it says twice what it is")) (set! info (name-text (read 4194304)))) ((string=? base ".MTREE") (set! tree? #t)) ((not (string-prefix? "." base)) (set! n (+ n 1)) (set! long (+ long (string-length name))) (when (or (> n 500000) (> long 33554432)) (bad-archive "it holds too many files")) (set! files (cons (text-subst name "\n" "") files)))) #f)))
      (unless info (loses! 400 ".PKGINFO file not found")) (unless tree? (loses! 400 ".MTREE file not found"))
      (values kind info (reverse files)))))
(def arch-lists '(("group" "groups") ("provides" "provides") ("license" "license") ("depend" "depends") ("optdepend" "opt_depends") ("makedepend" "make_depends") ("checkdepend" "check_depends") ("conflict" "conflicts") ("replaces" "replaces") ("backup" "backup") ("xdata" "xdata")))
(def arch-name "[a-zA-Z0-9@_+][a-zA-Z0-9@._+\\-]*") (def arch-need (string-append "^" arch-name "(?:[<>]?=?(?:[0-9]+:)?[a-zA-Z0-9@._+\\-]+)?"))
(def (read-arch-info s)                     ; => (all-of one-of), checked
  (let-values (((_ add! all of) (collected)))
    (each-setting s (lambda (k v) (unless (or (assoc k arch-lists) (member k '("pkgname" "pkgbase" "pkgver" "pkgdesc" "url" "packager" "arch" "builddate" "size"))) (loses! 400 (string-append "property is not supported " k)))
                      (when (and (member k '("builddate" "size")) (not (rx-find "^[+-]?[0-9]{1,18}$" v))) (loses! 400 (string-append "strconv.ParseInt: parsing " (go-quoted v) ": invalid syntax"))) (add! k v)))
    (def (check pattern k what) (unless (rx-find pattern (of k)) (loses! 400 (string-append "invalid " what))))
    (check (string-append "^" arch-name "$") "pkgname" "package name") (check (string-append "^" arch-name "$") "pkgbase" "package base") (check "^(?:[0-9]+:)?[!-,.0-9;-~]+-[0-9]+(?:\\.[0-9]+)?$" "pkgver" "package version")
    (when (rx-find "[|\"<>/\\\\]" (of "pkgver")) (loses! 400 "invalid package version"))
    (when (string=? (of "arch") "") (loses! 400 "architecture should be specified")) (check "^[a-zA-Z0-9_\\-]+$" "arch" "architecture")
    (unless (string=? (of "url") "") (when (string=? (web-link (of "url")) "") (loses! 400 "invalid project URL")))
    (for-each (lambda (x) (for-each (lambda (s) (unless (rx-find (string-append arch-need (if (string=? (car x) "optdepend") "(?::.*)?$" "$")) s) (loses! 400 (string-append "invalid " (cadr x) ": " s)))) (all (car x))))
              '(("checkdepend" "check dependency") ("depend" "dependency") ("makedepend" "make dependency") ("provides" "provides") ("conflict" "conflicts") ("replaces" "replaces") ("optdepend" "optional dependency")))
    (when (find (cut string-prefix? "/" <>) (all "backup")) (loses! 400 "backup file contains leading forward slash"))
    (values all of)))
(def (go-quoted s) (string-append "\"" (text-subst (text-subst s "\\" "\\\\") "\"" "\\\"") "\""))
(define-index! "arch" (index-name "arch")
  (lambda (owner v keys put! drop!)
    (let ((key (signer-of owner "arch")) (there (files-of v)))
      (for-each
       (lambda (k)
         (let* ((l (reverse (files-with owner "arch" k))) (arch (told-of owner "arch" k "arch.architecture")) (l (filter arch l)) (own (make-hash-table)) (one-of (lambda (f a) (cons (hash-ref f 'version_id) a)))
                (old (filter-map (lambda (f) (and (string=? (hash-ref f 'composite_key) k) (string-suffix? ".db" (hash-ref f 'name)) (substring (hash-ref f 'name) 0 (- (string-length (hash-ref f 'name)) 3)))) there)))
           (for-each (lambda (f) (hash-put! own (one-of f (arch f)) #t)) l)
           (for-each
            (lambda (a)
              ;; of each package the newest version that is there for this architecture, or for any
              (let* ((seen (make-hash-table)) (db (string-append a ".db"))
                     (l (filter (lambda (f) (and (or (string=? (arch f) a) (and (string=? (arch f) "any") (not (hash-get own (one-of f a))))) (not (hash-get seen (hash-ref f 'package_name))) (begin (hash-put! seen (hash-ref f 'package_name) #t) #t))) l)))
                (if (null? l) (begin (drop! db k) (drop! (string-append db ".sig") k))
                  (let (t (put! db k
                            (packed-gz (lambda (take)
                                         (for-each (cut with-details <>
                                                     (lambda (f)
                                                       (let (folder (string-append (hash-ref f 'package_name) "-" (hash-ref f 'version_name)))
                                                         (say take (tar-entry (string-append folder "/desc") (string->utf8 (says f "arch.description")) #o777)) (say take (tar-entry (string-append folder "/files") (string->utf8 (says f "arch.files")) #o777)))))
                                                   (reverse l))
                                         (say take tar-end))) []))
                    (put! (string-append db ".sig") k (aside (cut say <> (pgp-detached-bytes key (file-fill (taken-path t))))) [])))))
            (sorted (append old (map arch l))))))
       keys))))
(define-registry! "arch" plain-text
  (lambda (at method rest)
    (def parts (filter (lambda (s) (not (string=? s ""))) rest)) (def n (length parts))
    (def (group-before k) (joined (list-head parts (- n k)) "/"))
    (cond
     ((and (member method '("GET" "HEAD")) (equal? rest '("repository.key"))) (give-key at "arch"))
     ((member method '("GET" "HEAD"))
      (and (>= n 2)
           (let ((group (group-before 2)) (arch (list-ref parts (- n 2))) (file (last parts)))
             (cond
              ((rx-find "^.*\\.pkg\\.tar\\.\\w+(?:\\.sig)*$" file) (give-it at file group))
              ((rx-find "^.*.(?:db|files)(?:\\.tar\\.gz)*(?:\\.sig)*$" file)
               (let (end (if (string-suffix? ".sig" file) ".db.sig" ".db")) (give at (or (index-file (place-owner at) "arch" (string-append arch end) group) (index-file (place-owner at) "arch" (string-append "any" end) group) (gone! "package file")))))
              (else #f)))))
     ((equal? method "PUT")
      (let (group (joined parts "/"))
        (may-write! at) (unless (group-name? group) (loses! 400 "invalid group"))
        (with-upload at
          (lambda (t)
            (let*-values (((kind info files) (from-archive (lambda () (read-arch t)))) ((all of) (read-arch-info info)) ((key) (values (signer-of (place-owner at) "arch"))))
              (let* ((name (of "pkgname")) (version (of "pkgver")) (file (string-append name "-" version "-" (of "arch") ".pkg.tar." kind)) (signature (pgp-detached-bytes key (file-fill (taken-path t))))
                     (many (lambda (k) (joined (all k) "\n")))
                     (about (apply string-append
                              (map (lambda (x) (if (string=? (cadr x) "") "" (string-append "%" (car x) "%\n" (cadr x) "\n\n")))
                                [["FILENAME" file] ["NAME" name] ["BASE" (of "pkgbase")] ["VERSION" version] ["DESC" (of "pkgdesc")] ["GROUPS" (many "group")] ["CSIZE" (number->string (taken-size t))] ["ISIZE" (number->string (whole-number (of "size")))]
                                 ["MD5SUM" (taken-md5 t)] ["SHA256SUM" (taken-sha256 t)] ["PGPSIG" (base64-encode signature)] ["URL" (of "url")] ["LICENSE" (many "license")] ["ARCH" (of "arch")] ["BUILDDATE" (number->string (whole-number (of "builddate")))] ["PACKAGER" (of "packager")]
                                 ["REPLACES" (many "replaces")] ["CONFLICTS" (many "conflict")] ["PROVIDES" (many "provides")] ["DEPENDS" (many "depend")] ["OPTDEPENDS" (many "optdepend")] ["MAKEDEPENDS" (many "makedepend")] ["CHECKDEPENDS" (many "checkdepend")]])))
                     (m (apply without-empty 'always "base" (of "pkgbase") 'always "description" (of "pkgdesc") 'always "project_url" (of "url") (append-map* (lambda (x) [(cadr x) (all (car x))]) arch-lists))))
                (one-more-architecture! at "arch.architecture" group (of "arch"))
                (begin (keep-package! at name version t file again?: #t metadata: (go-json m) key: group also: (lambda (v) (put-beside! v "arch" (string-append file ".sig") signature group))
                                      file-properties: [(cons "arch.description" about) (cons "arch.files" (string-append "%FILES%\n" (string-concatenate (map (cut string-append <> "\n") files)))) (cons "arch.architecture" (of "arch")) (cons "arch.distribution" group)])
                  (bare 201))))))))
     ((equal? method "DELETE")
      (if (< n 3) (plain-text 400 "")
        (with ([name version arch] (list-tail parts (- n 3)))
          (may-write! at)
          (let* ((group (group-before 3)) (v (or (version-named (place-owner at) "arch" name version) (gone!))) (end (string-append "-" (string-downcase arch) ".pkg.tar"))
                 (l (filter (lambda (f) (and (string=? (hash-ref f 'composite_key) group) (rx-find (string-append (rx-quote end) "\\.[a-z]+(?:\\.sig)?$") (hash-ref f 'lower_name)))) (files-of v))))
            (when (null? l) (loses! 404 "")) ; the package goes last, with it perhaps the version
            (for-each (cut remove-file! (place-user at) (place-owner at) v <>) (list-sort (lambda (a b) (and (string-suffix? ".sig" (hash-ref a 'lower_name)) (not (string-suffix? ".sig" (hash-ref b 'lower_name))))) l)) (bare 204)))))
     (else #f))))
(def (append-map* f l) (append-all (map f l)))
(def (list-head l n) (if (zero? n) [] (cons (car l) (list-head (cdr l) (- n 1)))))

;;; RPM and ALT: <group>/upload; both read the same files, and index them in ways of their own

(def (rpm-entries h names versions flags alt?) ; provided, required …
  (let ((n (texts-of h names)) (v (texts-of h versions)) (f (numbers-of h flags)))
    (if (or (null? n) (not (= (length n) (length v) (length f)))) []
      (map (lambda (name version flags)
             (if alt? (without-empty 'always "name" name "alt_flags" flags "version" version)
               (let* ((less? (odd? (quotient flags 2))) (more? (odd? (quotient flags 4))) (equal*? (odd? (quotient flags 8))) (parts (split-on version #\-)) (first (split-on (car parts) #\:)) (epoch? (= 2 (length first))))
                 (without-empty 'always "name" name "flags" (cond ((and more? equal*?) "GE") ((and less? equal*?) "LE") (more? "GT") (less? "LT") (equal*? "EQ") (else ""))
                   "version" (if (string=? version "") "" (if epoch? (cadr first) (car first))) "epoch" (cond ((string=? version "") "") (epoch? (car first)) (else "0")) "release" (if (and (not (string=? version "")) (pair? (cdr parts))) (cadr parts) "")))))
        n v f))))
(def (rpm-files h)
  (let ((folders (list->vector (texts-of h 1118))) (at (list->vector (numbers-of h 1116))) (flags (list->vector (numbers-of h 1037))) (modes (list->vector (numbers-of h 1030))))
    (let loop ((l (texts-of h 1117)) (i 0) (out []) (room 33554432)) ; one long folder may stand before each of the names
      (cond ((< room 0) (bad-archive "the names of its files are too long")) ((null? l) (reverse out))
            ((or (>= i (vector-length at)) (>= (vector-ref at i) (vector-length folders))) (loop (cdr l) (+ i 1) out room))
            (else
             (let* ((ghost? (and (< i (vector-length flags)) (odd? (quotient (vector-ref flags i) 64)))) (mode (and (not ghost?) (< i (vector-length modes)) (vector-ref modes i))) (folder? (and mode (= 4 (quotient mode 4096)))))
               (loop (cdr l) (+ i 1) (cons (without-empty 'always "path" (string-append (vector-ref folders (vector-ref at i)) (car l)) "type" (cond (ghost? "ghost") (folder? "dir") (else "")) 'always "is_executable" (and mode (not folder?) (not (zero? (bitwise-and mode #o111))) #t)) out) (- room (string-length (car l)) (string-length (vector-ref folders (vector-ref at i)))))))))))
(def (read-rpm-package path alt?)           ; => name version file's-end architecture metadata file-metadata
  (let* ((r (read-rpm path)) (h (rpm-main r)) (of (lambda (tag) (let (l (texts-of h tag)) (if (null? l) "" (car l))))) (n (lambda (h tag) (let (l (numbers-of h tag)) (if (null? l) 0 (car l)))))
         (name (of 1000)) (release (of 1002)) (epoch (number->string (n h 1003))) (architecture (of 1022)) (version (string-append (if (string=? epoch "0") "" (string-append epoch "-")) (of 1001) "-" release))
         (entries (lambda (a b c) (rpm-entries h a b c alt?))) (logs (let ((t (texts-of h 1082)) (who (texts-of h 1081)) (when* (numbers-of h 1080))) (if (= (length t) (length who) (length when*)) (map (lambda (t who when*) (without-empty "author" who "date" when* "text" t)) t who when*) []))))
    (unless (and (plain-name? name) (plain-name? version) (plain-name? architecture) (not (string=? (of 1001) "")) (not (string=? release ""))) (bad-archive "its name, version, release or architecture isn't one"))
    (when (rx-find "[\\s|]" (string-append name version architecture)) (bad-archive "its name, version, release or architecture isn't one"))
    [name version architecture (without-empty "license" (of 1014) "project_url" (web-link (of 1020)) "summary" (of 1004) "description" (of 1005))
     (without-empty "architecture" architecture "epoch" epoch "version" (of 1001) "release" release "vendor" (of 1011) "group" (of 1016) "packager" (of 1015) "source_rpm" (of 1044) "build_host" (of 1007) "build_time" (n h 1006) "file_time" (n h 1034)
       "installed_size" (n h 1009) "archive_size" (n (rpm-signature r) 1007) "provide" (entries 1047 1113 1112) "require" (entries 1049 1050 1048) "conflict" (entries 1054 1055 1053) "obsolete" (entries 1090 1115 1114) "files" (rpm-files h) "changelogs" logs)]))
(def (rpm-file name version architecture) (string-append name "-" version "." architecture ".rpm"))
(def (take-rpm! at group sign?)
  (def alt? (string=? (place-type at) "alt"))
  (def (keep! t)
    (with ([name version architecture m about] (from-archive (lambda () (read-rpm-package (taken-path t) alt?))))
      (one-more-architecture! at "rpm.architecture" group architecture)
      (keep-package! at name version t (rpm-file name version architecture) again?: #t metadata: (go-json m) key: group file-properties: [(cons "rpm.group" group) (cons "rpm.architecture" architecture) (cons "rpm.metadata" (go-json about))])
      (bare 201)))
  (may-write! at) (unless (group-name? group) (loses! 400 "invalid group"))
  (with-upload at
    (lambda (t)
      (if (not sign?) (keep! t)
        (let* ((key (signer-of (place-owner at) "rpm")) (path (taken-path t)) (head (from-archive (lambda () (signed-head path key)))))
          (with-taken (lambda (take) (take head (u8vector-length head)) ((from-there path (rpm-from (read-rpm path))) take)) #f keep!))))))
(def (rpm-config at group with-key?)
  (let* ((owner (place-owner at)) (parts (if (string=? group "") [] (split-on group #\/))) (base (registry-address at)))
    (plain-text 200 (string-append "[gitea-" (joined (cons (hash-ref owner 'lower_name) parts) "-") "]\nname=" (joined (cons* (hash-ref owner 'name) (origin) parts) " - ") "\nbaseurl=" (joined (cons base parts) "/") "\nenabled=1"
                      (if with-key? (string-append "\ngpgcheck=1\ngpgkey=" base "/repository.key") "")))))

;; XML as Go writes it
(def (x s)
  (call-with-output-string
    (lambda (out)
      (string-for-each (lambda (c) (case c ((#\&) (display "&amp;" out)) ((#\<) (display "&lt;" out)) ((#\>) (display "&gt;" out)) ((#\") (display "&#34;" out)) ((#\') (display "&#39;" out)) ((#\tab) (display "&#x9;" out)) ((#\newline) (display "&#xA;" out)) ((#\return) (display "&#xD;" out))
                                     (else (let (n (char->integer c)) (write-char (if (or (< n 32) (<= #xD800 n #xDFFF) (memv n '(#xFFFE #xFFFF))) #\xFFFD c) out))))) s))))
(def (attributes l) (string-concatenate (let loop ((l l)) (if (null? l) [] (cons (string-append " " (car l) "=\"" (x (cadr l)) "\"") (loop (cddr l)))))))
(def (element name l . inside) (element* name l inside))
(def (element* name l inside) (string-append "<" name (attributes l) ">" (string-concatenate inside) "</" name ">")) ; never by apply: a kernel's sources have more files than that takes
(def (some-of . l) (let loop ((l l)) (cond ((null? l) []) ((member (cadr l) '("" "0")) (loop (cddr l))) (else (cons* (car l) (cadr l) (loop (cddr l)))))))
(def xml-head "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n")
(def (tables h k) (filter hash-table? (let (v (hash-get h k)) (cond ((vector? v) (vector->list v)) ((list? v) v) (else [])))))
(define-index! "rpm" (index-name "rpm")
  (lambda (owner v keys put! drop!)
    (let (key (signer-of owner "rpm"))
      (for-each
       (lambda (k)
         (let (l (files-with owner "rpm" k))
           (if (null? l) (for-each (cut drop! <> k) '("primary.xml.gz" "filelists.xml.gz" "other.xml.gz" "repomd.xml" "repomd.xml.asc"))
             (let ((primary #f) (filelists #f) (other #f) (spaces ["xmlns" "http://linux.duke.edu/metadata/other" "packages" (number->string (length l))]) (n number->string))
               (def (part! name l fill) (aside (lambda (take) (say take (string-append xml-head "<" name (attributes l) ">")) (fill take) (say take (string-append "</" name ">")))))
               ;; => what repomd.xml says of it
               (def (put-part! kind plain)
                 (let* ((name (string-append kind ".xml.gz")) (t (put! name k (packed-gz (file-fill (taken-path plain))) [])))
                   (element "data" ["type" kind] (element "checksum" ["type" "sha256"] (taken-sha256 t)) (element "open-checksum" ["type" "sha256"] (taken-sha256 plain)) (element "location" ["href" (string-append "repodata/" name)]) (element "timestamp" [] (n (current-seconds)))
                     (element "size" [] (n (taken-size t))) (element "open-size" [] (n (taken-size plain))))))
               (unwind-protect
                (begin                      ; all three side by side: what a package says of itself is read once
                  (set! primary (part! "metadata" ["xmlns" "http://linux.duke.edu/metadata/common" "xmlns:rpm" "http://linux.duke.edu/metadata/rpm" "packages" (n (length l))]
                    (lambda (take-primary)
                      (set! filelists (part! "filelists" spaces
                        (lambda (take-files)
                          (set! other (part! "otherdata" spaces
                            (lambda (take-other)
                              (for-each (cut with-details <>
                                          (lambda (f) (let ((m (metadata f)) (about (from-json (says f "rpm.metadata")))) (say take-primary (rpm-primary f m about)) (say take-files (rpm-short f about (map rpm-file-element (tables about "files")))) (say take-other (rpm-short f about (map rpm-change (tables about "changelogs")))))))
                                        l))))))))))
                  (let* ((a (put-part! "primary" primary)) (b (put-part! "filelists" filelists)) (c (put-part! "other" other))
                         (all (string->utf8 (string-append xml-head (element "repomd" ["xmlns" "http://linux.duke.edu/metadata/repo" "xmlns:rpm" "http://linux.duke.edu/metadata/rpm"] a b c)))))
                    (put! "repomd.xml" k (aside (cut say <> all)) []) (put! "repomd.xml.asc" k (aside (cut say <> (pgp-detached key all))) [])))
                (for-each (lambda (t) (when t (forget-aside! (taken-path t)))) [primary filelists other]))))))
       keys))))
(def (rpm-version about) (element "version" ["epoch" (get-text about "epoch") "ver" (get-text about "version") "rel" (get-text about "release")]))
(def (rpm-file-element f) (element "file" (some-of "type" (get-text f "type")) (x (get-text f "path"))))
(def (rpm-change c) (element "changelog" ["author" (get-text c "author") "date" (number->string (count-in c "date"))] (x (get-text c "text"))))
(def (rpm-short f about inside) (element* "package" ["pkgid" (hash-ref f 'hash_sha256) "name" (hash-ref f 'package_name) "arch" (get-text about "architecture")] (cons (rpm-version about) inside)))
(def (rpm-primary f m about)
  (let* ((word (lambda (name s) (element name [] (x s)))) (n (lambda (k) (number->string (count-in about k)))) (name (hash-ref f 'package_name)) (version (hash-ref f 'version_name)) (architecture (get-text about "architecture")))
    (element "package" ["type" "rpm"] (word "name" name) (word "arch" architecture) (rpm-version about) (element "checksum" ["type" "sha256" "pkgid" "YES"] (hash-ref f 'hash_sha256)) (word "summary" (get-text m "summary")) (word "description" (get-text m "description"))
      (word "packager" (get-text about "packager")) (word "url" (get-text m "project_url")) (element "time" ["file" (n "file_time") "build" (n "build_time")]) (element "size" ["package" (number->string (hash-ref f 'size)) "installed" (n "installed_size") "archive" (n "archive_size")])
      (element "location" ["href" (string-append "package/" name "/" version "/" architecture "/" (rpm-file name version architecture))])
      (element* "format" []
        (cons* (word "rpm:license" (get-text m "license")) (word "rpm:vendor" (get-text about "vendor")) (word "rpm:group" (get-text about "group")) (word "rpm:buildhost" (get-text about "build_host")) (word "rpm:sourcerpm" (get-text about "source_rpm"))
          (rpm-list "rpm:provides" (tables about "provide")) (rpm-list "rpm:requires" (tables about "require")) (rpm-list "rpm:conflicts" (tables about "conflict")) (rpm-list "rpm:obsoletes" (tables about "obsolete"))
          (map rpm-file-element (filter (lambda (f) (eq? #t (hash-get f "is_executable"))) (tables about "files"))))))))
(def (rpm-list name l)
  (element* name [] (map (lambda (e) (element "rpm:entry" (cons* "name" (get-text e "name") (append (some-of "flags" (get-text e "flags") "alt_flags" (number->string (count-in e "alt_flags"))) (attributes-of e '(("ver" "version") ("epoch" "epoch") ("rel" "release"))))))) l)))
(def (attributes-of e l) (append-map* (lambda (p) (let (s (get-text e (cadr p))) (if (string=? s "") [] [(car p) s]))) l))
(def (path-of rest) (string-append "/" (joined rest "/")))
(define-registry! "rpm" plain-text
  (lambda (at method rest)
    (def path (path-of rest)) (def get? (member method '("GET" "HEAD"))) (def (matched pattern) (rx-find pattern path))
    (cond
     ((and get? (equal? rest '("repository.key"))) (give-key at "rpm"))
     ((and get? (matched "^(.*?)\\.repo$")) => (lambda (m) (rpm-config at (trimmed-slashes (cadr m)) #t)))
     ((and get? (matched "^(.*?)/repodata/([^/]+)$")) => (lambda (m) (give-index at (caddr m) (trimmed-slashes (cadr m)))))
     ((and (equal? method "PUT") (matched "^(.*?)/upload$")) => (lambda (m) (take-rpm! at (trimmed-slashes (cadr m)) (or (setting-on? "packages.DEFAULT_RPM_SIGN_ENABLED" #f) (member (query (place-rq at) "sign") '("1" "t" "T" "true" "TRUE" "True" "on"))))))
     ((and (or get? (equal? method "DELETE")) (matched "^(.*?)/package/([^/]+)/([^/]+)/([^/]+)(?:/([^/]+\\.rpm)|)$")) =>
      (lambda (m) (with ([_ group name version architecture . _] m) (let ((group (trimmed-slashes group)) (file (rpm-file name version architecture))) (if get? (give-it at file group) (begin (may-write! at) (drop-it! at file group)))))))
     (else #f))))

;; ALT's index: for each architecture the headers of all packages one after the other, and two files that say what they are
(define-index! "alt" (index-name "alt")
  (lambda (owner v keys put! drop!)
    (def there (files-of v))
    (for-each
     (lambda (k)
       (let ((by (grouped (files-with owner "alt" k) (told-of owner "alt" k "rpm.architecture"))) (old (filter-map (lambda (f) (let* ((c (hash-ref f 'composite_key)) (end (string-append "__" k))) (and (string-suffix? end c) (substring c 0 (- (string-length c) (string-length end)))))) there)))
         (for-each
          (lambda (a)
            (let ((l (or (hash-get by a) [])) (to (string-append a "__" k)) (us (origin)) (now (number->string (current-seconds))))
              (if (null? l) (for-each (cut drop! <> to) '("pkglist.classic" "pkglist.classic.xz" "release.classic" "release"))
                (let* ((plain (put! "pkglist.classic" to (aside (lambda (take) (for-each (cut with-details <> (lambda (f) (say take (alt-header f)))) l))) [])) (xz (put! "pkglist.classic.xz" to (packed-xz plain) []))
                       (about (put! "release.classic" to (aside (cut say <> (string-append "Archive: " us "\nComponent: classic\nVersion: " now "\nOrigin: " us "\nLabel: " us "\nArchitecture: " a "\nNotAutomatic: false\n"))) []))
                       (sums (lambda (of) (string-concatenate (map (lambda (name t) (string-append " " (of t) " " (number->string (taken-size t)) " base/" name "\n")) '("pkglist.classic" "pkglist.classic.xz" "release.classic") [plain xz about])))))
                  (put! "release" to (aside (cut say <> (string-append "Origin: " us "\nLabel: " us "\nSuite: Unknown\nCodename: " now "\nDate: " (utc-date (current-seconds)) "\nArchitectures: " a "\nMD5Sum:\n" (sums taken-md5) "BLAKE2b:\n" (sums taken-blake2b) "\n\n"))) [])))))
          (sorted (append old (hash-keys by))))))
     keys)))
(def (alt-header f)
  (let* ((m (metadata f)) (about (from-json (says f "rpm.metadata"))) (one (lambda (tag type s) [[tag type s]])) (of (cut get-text about <>)) (n (cut count-in about <>)) (files (map (cut get-text <> "path") (tables about "files"))) (split (lambda (s) (let (i (string-rindex s #\/)) (if i (+ i 1) 0)))))
    (def (three k flags names versions) (let (l (tables about k)) (if (null? l) [] [(cons* flags 4 (map (cut count-in <> "alt_flags") l)) (cons* names 8 (map (cut get-text <> "name") l)) (cons* versions 8 (map (cut get-text <> "version") l))])))
    (header-bytes
     (append (one 1000 6 (hash-ref f 'package_name)) (one 1001 6 (of "version")) (one 1004 9 (get-text m "summary")) (one 1005 9 (get-text m "description")) (one 1002 6 (of "release")) (one 1009 4 (n "installed_size")) (one 1006 4 (n "build_time")) (one 1014 6 (get-text m "license"))
       (one 1015 6 (of "packager")) (one 1016 6 (of "group")) (one 1020 6 (get-text m "project_url"))
       (let (l (tables about "changelogs")) (if (null? l) [] [(cons* 1080 4 (map (cut count-in <> "date") l)) (cons* 1081 8 (map (cut get-text <> "author") l)) (cons* 1082 8 (map (cut get-text <> "text") l))]))
       (one 1022 6 (of "architecture")) (three "provide" 1112 1047 1113) (one 1044 6 (of "source_rpm")) (three "require" 1048 1049 1050)
       (if (null? files) [] [(cons* 1117 8 (map (lambda (s) (substring s (split s) (string-length s))) files)) (cons* 1118 8 (map (lambda (s) (substring s 0 (split s))) files))])
       (one 1000000 6 (hash-ref f 'name)) (one 1000001 4 (hash-ref f 'size)) (one 1000005 6 (hash-ref f 'hash_md5)) (one 1000009 6 (or (hash-ref f 'hash_blake2b) "")) (three "conflict" 1053 1054 1055) (one 1000010 6 "RPMS.classic") (three "obsolete" 1114 1090 1115)))))
(define-registry! "alt" plain-text
  (lambda (at method rest)
    (def path (path-of rest)) (def get? (member method '("GET" "HEAD"))) (def (matched pattern) (rx-find pattern path)) (def (group-of s) (let (s (trimmed-slashes s)) (if (string=? s "alt") "" s)))
    (cond
     ((and get? (matched "^(.*?)\\.repo$")) => (lambda (m) (rpm-config at (trimmed-slashes (cadr m)) #f)))
     ((and get? (matched "^(\\S+)\\.repo/([^/\\s]+)/base/([^/\\s]+)$")) => (lambda (m) (give-index at (cadddr m) (string-append (caddr m) "__" (group-of (cadr m))))))
     ((and (equal? method "PUT") (matched "^(.*?)/upload$")) => (lambda (m) (take-rpm! at (trimmed-slashes (cadr m)) #f)))
     ((and (or get? (equal? method "DELETE")) (matched "^/(.+?)\\.repo/([^/]+)/RPMS\\.([^/]+)/([^/]+\\.rpm)$")) =>
      (lambda (m) (let ((group (group-of (cadr m))) (file (list-ref m 4))) (if get? (give-it at file group) (begin (may-write! at) (drop-it! at file group))))))
     (else #f))))
