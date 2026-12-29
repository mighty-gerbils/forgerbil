;;; api-packages.ss: /api/v1/packages/<owner>/…: what packages there are, their files, deleting, and which repository they belong to
;;; (routers/api/v1/packages). A SECURITY BOUNDARY: `mode-for` in registry.ss knows the token as well as the person.
(import :std/string/misc "../template/value" "settings" "db" "model" "web" "api" "api-objects" "packages" (only-in "registry" mode-for) (only-in "package-rules" versions-found of-type named-like order-of) (only-in "api-read" ok listed! row-id) (only-in "api-write" nothing))
(export #t)

;; the owner, when who asks may do so much with their packages there
(def (owner-for c name need)
  (let* ((u (and (packages-on?) (user-by-name name))) (mode (if u (mode-for c u) 0)))
    (cond ((< mode 1) (missing)) ((< mode need) (signed! c) (stop 403 "reqPackageAccess")) (else u))))
(def (define-package-api! method path need handler)
  (define-api! method (string-append "packages/:" path) ["package"] (lambda (c owner . rest) (when (> need 1) (signed! c)) (apply handler c (owner-for c owner need) rest))))
(def (the-version owner type name version) (or (version-named owner type name version) (stop 404 "package does not exist")))
(def (the-package owner type name) (or (package-named owner type name) (stop 404 "package does not exist")))
(define-package-api! "GET" "" 1
  (lambda (c owner)
    (let ((q (string-trim (query (call-rq c) "q"))) (type (string-trim (query (call-rq c) "type"))))
      (let-values (((l total) (versions-found (cons ["package.owner_id = ?" (row-id owner)] (append (of-type type) (named-like q type))) #f (string-append (order-of "") ", package_version.id DESC") (page-size c) (page-at c))))
        (listed! c (map (lambda (v) (package-json c (package-by-id (hash-ref v 'package_id)) v)) l) total)))))
(define-package-api! "POST" "/:/:/-/link/:" 2
  (lambda (c owner type name repo-name)
    (let* ((p (the-package owner type name)) (r (or (repo-by-name owner repo-name) (missing))) (mode (mode-by c owner r)))
      (cond ((not (some-unit? mode 1)) (missing)) ((not (can? mode r 9 2)) (stop 403 "permission denied")) ((> (or (hash-ref p 'repo_id) 0) 0) (stop 400 "invalid argument"))
            (else (run! "UPDATE package SET repo_id = ? WHERE id = ?" (row-id r) (row-id p)) (nothing 201))))))
(define-package-api! "POST" "/:/:/-/unlink" 2
  (lambda (c owner type name)
    (let* ((p (the-package owner type name)) (id (or (hash-ref p 'repo_id) 0)) (r (and (> id 0) (repo-by-id id))) (u (call-user c)))
      (cond ((zero? id) (stop 400 "invalid argument")) ((and r (not (can? (mode-by c owner r) r 9 2))) (stop 403 "permission denied"))
            (else (run! "UPDATE package SET repo_id = 0 WHERE id = ?" (row-id p)) (nothing 204))))))
(define-package-api! "GET" "/:/:/:" 1 (lambda (c owner type name version) (let (v (the-version owner type name version)) (ok (package-json c (package-by-id (hash-ref v 'package_id)) v)))))
(define-package-api! "DELETE" "/:/:/:" 2 (lambda (c owner type name version) (remove-version! (call-user c) owner (the-version owner type name version)) (nothing 204)))
(define-package-api! "GET" "/:/:/:/files" 1
  (lambda (c owner type name version)
    (ok (filter-map (lambda (f) (let (b (blob-by-id (hash-ref f 'blob_id))) (and b (vector "id" (row-id f) "Size" (hash-ref b 'size) "name" (hash-ref f 'name) "md5" (hash-ref b 'hash_md5) "sha1" (hash-ref b 'hash_sha1) "sha256" (hash-ref b 'hash_sha256) "sha512" (hash-ref b 'hash_sha512))))) (files-of (the-version owner type name version))))))
