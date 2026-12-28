;;; npm.ss: npm's registry, /api/packages/<owner>/npm (routers/api/packages/npm, modules/packages/npm).
(import (only-in "settings" app-url) :std/net/http/server :std/string/misc "../text/patterns" :std/encoding/base64 :std/encoding/hex :std/crypto/digest
        "../template/value" "helpers" "db" "model" "web" (only-in "storage" forget-aside!) "packages" "registry" (only-in "api" mode-by) "big-json" (only-in "issue-write" id-of))
(export #t)

(def tag-property "npm.tag")
(def (npm-name? s) (and (<= (string-length s) 214) (rx-find "^(@[a-z0-9-][a-z0-9._-]*/)?[a-z0-9-][a-z0-9._-]*$" s) #t))
(def (person h k)                           ; a text or an object
  (let (v (and (hash-table? h) (hash-get h k))) (cond ((string? v) v) ((hash-table? v) (get-text v "name")) (else ""))))
(def (where-from h) (let (r (and (hash-table? h) (hash-get h "repository"))) (cond ((hash-table? r) (vector "type" (get-text r "type") "url" (get-text r "url"))) (else (vector "type" "" "url" "")))))
(def (decoded s) (with-catch (lambda (_) #f) (lambda () (base64-decode s))))

;; what npm publish sends: a table with one version and its file => (name version tags metadata file repository's address). file-of: a text => its file aside, or #f
(def (read-npm h file-of)
  (let* ((versions (and (hash-table? h) (hash-get h "versions"))) (m (and (hash-table? versions) (let (l (hash-values versions)) (and (pair? l) (car l))))))
    (def (bad words*) (loses! 400 words*))
    (unless (hash-table? m) (bad "package is invalid"))
    (let* ((name (get-text m "name")) (_ (unless (npm-name? name) (bad "package name is invalid"))) (v (or (read-version (get-text m "version") #t) (bad "package version is invalid"))) (slash (string-index name #\/))
           (files (hash-get h "_attachments")) (file (and (hash-table? files) (let (l (hash-values files)) (and (pair? l) (car l))))) (t (let (s (get-text file "data")) (and (not (string=? s "")) (file-of s))))
           (_ (unless t (bad "package attachment is invalid"))) (said (rx-find "^([^-]*)-(.*)$" (get-text (hash-get m "dist") "integrity"))) (sum (and said (decoded (caddr said))))
           (_ (unless (and sum (equal? (hex-encode sum) (cond ((string=? (cadr said) "sha1") (taken-sha1 t)) ((string=? (cadr said) "sha512") (taken-sha512 t)) (else #f)))) (bad "failed to validate integrity"))) (tags (hash-get h "dist-tags")) (from (where-from m)))
      [name (version-text v) (if (hash-table? tags) (hash-keys tags) [])
       (without-empty "scope" (if slash (substring name 0 slash) "") "name" (if slash (substring name (+ slash 1) (string-length name)) name) "description" (get-text m "description") "author" (person m "author") "license" (get-text m "license") "project_url" (web-link (get-text m "homepage"))
         "keywords" (get-texts m "keywords") "dependencies" (get-map m "dependencies") "bundleDependencies" (get-texts m "bundleDependencies") "development_dependencies" (get-map m "devDependencies") "peer_dependencies" (get-map m "peerDependencies") "optional_dependencies" (get-map m "optionalDependencies")
         "bin" (get-map m "bin") "readme" (get-text m "readme") 'always "repository" from)
       t (vector-ref from 3)])))

(def (name-and-version-ok? tag) (and (not (string=? tag "")) (not (read-version tag #f)) (<= (string-length tag) 256)))
(def (set-tag! p-id v tag)                  ; v: whose it is from now on, or #f; within a transaction
  (run! "DELETE FROM package_property WHERE ref_type = 0 AND name = ? AND value = ? AND ref_id IN (SELECT id FROM package_version WHERE package_id = ?)" tag-property tag p-id)
  (when v (property! of-version (id-of v) tag-property tag)))
(def (publish-npm at)
  (may-write! at)
  (let (most (most-of at))                  ; of the package: a third more as base64, and the words around it
    (using (req (rq-raw (place-rq at)) : Request)
      (json-with-files req.body (if most (+ 16777216 (quotient (* 4 most) 3)) 268435456)
        (lambda (status words*) (if (and most (= status 413)) (loses! 403 "maximum allowed package type size exceeded") (loses! status words*)))
        (lambda (h aside)
          (let (small [])                   ; those that were short enough to be read with the rest
            (unwind-protect
             (keep-npm! at (read-npm h (lambda (s) (or (aside s) (let (b (decoded s)) (and b (let (t (take-bytes! b)) (set! small (cons t small)) t)))))))
             (for-each (lambda (t) (forget-aside! (taken-path t))) small))))))))
(def (keep-npm! at read)
  (with ([name version tags about t from] read)
    (for-each (lambda (t) (unless (name-and-version-ok? t) (loses! 400 "The tag name is invalid"))) tags)
    (when (> (length tags) 100) (loses! 400 "There are too many tags")) ; npm sends one
    (let (repo (let (r (repository-of-url from)) (and r (some-unit? (mode-by (place-call at) (user-by-id (hash-ref r 'owner_id)) r) 1) r))) ; one they, or their token, can't see is as one that isn't there
      (when (and repo (not (may-link? at repo))) (loses! 403 "no permission to upload this package"))
      (check-size! (place-user at) (place-owner at) "npm" (taken-size t))
      (let-values (((v _) (keep-package! at name version t (string-append (string-downcase (let (i (string-index name #\/)) (if i (substring name (+ i 1) (string-length name)) name))) "-" (string-downcase version) ".tgz") semver?: #t metadata: (go-json about))))
        (in-transaction (lambda () (for-each (cut set-tag! (hash-ref v 'package_id) v <>) tags) (when repo (run! "UPDATE package SET repo_id = ? WHERE id = ?" (id-of repo) (hash-ref v 'package_id))))))
      (bare 201))))
;; a repository of this server by its address, and whether who asks may give a package to it
(def (repository-of-url s)
  (let* ((base (app-url)) (s (rx-replace "\\.git$" (rx-replace "^git\\+" s "") "")) (path (and (string-prefix? base s) (substring s (string-length base) (string-length s)))) (parts (and path (string-split path #\/))))
    (and parts (= (length parts) 2) (let (o (user-by-name (car parts))) (and o (repo-by-name o (cadr parts)))))))
(def (may-link? at repo)
  (let (mode (mode-by (place-call at) (user-by-id (hash-ref repo 'owner_id)) repo)) ; as far as the token reaches
    (and (some-unit? mode 1) (or (eqv? (hash-ref repo 'owner_id) (id-of (place-user at))) (can? mode repo 9 2)))))

(def (tags-of vs) (let (t (make-hash-table)) (for-each (lambda (v) (for-each (lambda (x) (when (string=? (hash-ref x 'name) tag-property) (hash-put! t (string->symbol (hash-ref x 'value)) (hash-ref v 'version)))) (properties of-version (id-of v)))) vs) t))
(def (named words*) (vector "name" words*))
(def (described at p v)
  (let* ((m (metadata v)) (f (let (l (files-of v)) (and (pair? l) (car l)))) (b (and f (blob-by-id (hash-ref f 'blob_id)))) (name (hash-ref p 'name)) (version (hash-ref v 'version)) (map* (lambda (k) (get-map m k))))
    (without-empty 'always "_id" (string-append name "@" version) 'always "name" name 'always "version" version 'always "description" (get-text m "description") 'always "author" (named (get-text m "author")) "homepage" (get-text m "project_url") "license" (get-text m "license") 'always "repository" (vector "type" "" "url" "")
      "dependencies" (map* "dependencies") "bundleDependencies" (get-texts m "bundleDependencies") "devDependencies" (map* "development_dependencies") "peerDependencies" (map* "peer_dependencies") "bin" (map* "bin") "optionalDependencies" (map* "optional_dependencies") "readme" (get-text m "readme")
      'always "dist" (vector "integrity" (if b (string-append "sha512-" (base64-encode (hex-decode (hash-ref b 'hash_sha512)))) "") "shasum" (if b (hash-ref b 'hash_sha1) "")
                       "tarball" (string-append (registry-address at) "/" (query-escape name) "/-/" (path-escape version) "/" (if f (path-escape (hash-ref f 'lower_name)) ""))))))
(def (about-npm at name)
  (let* ((p (or (package-named (place-owner at) "npm" name) (loses! 404 ""))) (vs (in-order (versions-of p))) (_ (when (null? vs) (loses! 404 ""))) (m (metadata (last vs))) (times (make-hash-table)) (all (make-hash-table)))
    (for-each (lambda (v) (let (k (string->symbol (hash-ref v 'version))) (hash-put! times k (rfc3339 (make-moment (hash-ref v 'created_unix) "+0000"))) (hash-put! all k (described at p v)))) vs)
    (as-json 200
      (without-empty 'always "_id" (hash-ref p 'name) 'always "name" (hash-ref p 'name) 'always "description" (get-text m "description") "dist-tags" (tags-of vs) 'always "versions" all "readme" (get-text m "readme") "time" times "homepage" (get-text m "project_url") 'always "repository" (where-from m)
        'always "author" (named (get-text m "author")) "license" (get-text m "license")))))
(def (search-npm at)
  (let-values (((vs total) (searched at)))
    (as-json 200
      (vector "objects"
        (map (lambda (v)
               (let (m (metadata v))
                 (vector "package" (without-empty 'always "scope" (let (s (get-text m "scope")) (if (string=? s "") "unscoped" s)) 'always "name" (get-text m "name") 'always "version" (hash-ref v 'version) 'always "date" (rfc3339 (hash-ref v 'created_unix)) 'always "description" (get-text m "description")
                                     'always "author" (named (get-text m "author")) 'always "publisher" (named (hash-ref (place-owner at) 'name)) 'always "maintainers" [] "keywords" (get-texts m "keywords")
                                     'always "links" (without-empty 'always "npm" (registry-address at) "homepage" (get-text m "project_url"))))))
             vs)
        "total" total))))

(def (npm-call at method rest)
  (def is? (cut equal? method <>))
  (def (versions name) (versions-named (place-owner at) "npm" name))
  (def (tagged name rest)
    (match rest
      ([] (and (is? "GET") (as-json 200 (tags-of (versions name)))))
      ([tag]
       (and (or (is? "PUT") (is? "DELETE"))
            (begin
              (may-write! at)
              (let (v (if (is? "PUT") (or (version-named (place-owner at) "npm" name (text-subst (utf8->string (whole-body at 1024)) "\"" "")) (gone!)) (let (l (versions name)) (and (pair? l) (car l)))))
                (when v (unless (name-and-version-ok? tag) (loses! 400 "The tag name is invalid")) (in-transaction (lambda () (set-tag! (hash-ref v 'package_id) (and (is? "PUT") v) tag)))) (bare 200)))))
      (else #f)))
  (def (one name rest)
    (match rest
      ([] (cond ((is? "GET") (about-npm at name)) ((is? "PUT") (publish-npm at)) (else #f)))
      (["-" file] (and (is? "GET") (let (l (filter (lambda (v) (file-named v file)) (versions name))) (if (= (length l) 1) (give at (file-named (car l) file)) (loses! 404 "")))))
      (["-" version file] (and (is? "GET") (give-named at name version file)))
      (["-" version file "-rev" _] (and (is? "DELETE") (begin (may-write! at) (drop-version! at (or (version-named (place-owner at) "npm" name version) (gone!))) (bare 200))))
      (["-rev" _] (cond ((is? "PUT") (may-write! at) (bare 200)) ((is? "DELETE") (may-write! at) (let (l (versions name)) (when (null? l) (loses! 404 "")) (for-each (cut drop-version! at <>) l) (bare 200))) (else #f)))
      (else #f)))
  (match rest
    (["-" "v1" "search"] (and (is? "GET") (search-npm at)))
    (["-" "package" (? (cut string-prefix? "@" <>) scope) id "dist-tags" . more] (tagged (string-append scope "/" id) more))
    (["-" "package" id "dist-tags" . more] (tagged id more))
    ([(? (cut string-prefix? "@" <>) scope) id . more] (if (string-index scope #\/) (one scope (cons id more)) (one (string-append scope "/" id) more)))
    ([id . more] (one id more))
    (else #f)))
(define-registry! "npm" json-fault npm-call)
