;;; container.ss: images, /v2/… as Docker, podman and helm ask (routers/api/packages/container, services/packages/container; OCI's
;;; distribution-spec). A SECURITY BOUNDARY: a program first gets a short-lived token for its name and password; it reaches no further than
;;; what it was got with, and ends with it. A layer can be taken from another image only by who may read that one.
(import (only-in :std/os/fcntl O_CREAT O_APPEND) :std/io :std/net/http/server :std/string/misc "../text/patterns" :std/encoding/hex :std/encoding/json (only-in :std/crypto/random random-bytes) (only-in :std/crypto/digest sha256) (only-in :std/crypto/hmac hmac-sha256)
        "../template/value" "settings" "helpers" "db" "model" "web" "api" "jwt" "lfs" "packages" "registry" (only-in "npm" repository-of-url may-link?) (only-in "webauthn" url-bytes) (only-in "storage" make-folders!) (only-in "issue-write" id-of insert!))
(export image-token by-image-token images-call image-name? sha-name tagged-versions)

(def version-header '("Docker-Distribution-Api-Version" . "registry/2.0"))
(def (answer* status . headers) (make-answer status (cons version-header headers) (u8vector)))
(def (image-json status v . headers) (make-answer status (append headers (list version-header '("Content-Type" . "application/json"))) (string->utf8 (string-append (go-json v) "\n"))))
(def codes '((BLOB_UNKNOWN . 404) (BLOB_UPLOAD_INVALID . 400) (BLOB_UPLOAD_UNKNOWN . 404) (DIGEST_INVALID . 400) (MANIFEST_BLOB_UNKNOWN . 404) (MANIFEST_INVALID . 400) (MANIFEST_UNKNOWN . 404) (NAME_INVALID . 400) (NAME_UNKNOWN . 404) (SIZE_INVALID . 400) (UNAUTHORIZED . 401) (UNSUPPORTED . 501)))
(def (said code (message "") (status (cdr (assq code codes))) . headers) (apply image-json status (vector "errors" [(vector "code" (symbol->string code) "message" message)]) headers))
(def (fails! code (message "") (status (cdr (assq code codes)))) (raise (said code message status)))
(def (who-are-you) (said 'UNAUTHORIZED "" 401 (cons "WWW-Authenticate" (string-append "Bearer realm=\"" (app-url) "v2/token\",service=\"container_registry\",scope=\"*\""))))
(def (image-name? s) (and (<= (string-length s) 255) (rx-find "^[a-z0-9]+([._-][a-z0-9]+)*(/[a-z0-9]+([._-][a-z0-9]+)*)*$" s) #t))
(def (reference? s) (and (rx-find "^[a-zA-Z0-9_][a-zA-Z0-9._-]{0,127}$" s) (not (string-ci=? s "_upload")) #t)) ; that is the version for what no manifest names yet
(def (sha-name b) (string-append "sha256:" (hash-ref b 'hash_sha256)))

;;; Tokens: for a day, for whom, with what scopes; also what they were got with: another password or a removed token ends them

(def image-key
  (delay (let (b (with-catch (lambda (_) #f) (lambda () (url-bytes (secret-setting "oauth2.JWT_SECRET"))))) (make-key "HS256" (hmac-sha256 (if (and b (>= (u8vector-length b) 32)) b (random-bytes 32)) (string->utf8 "forgerbil: images"))))))
(def (proof-of u) (substring (hex-encode (sha256 (string->utf8 (string-append (text (hash-ref u 'passwd)) "|" (text (hash-ref u 'salt)))))) 0 32))
(def (got-by rq c)                          ; the access token's id; 0: a password
  (if (eq? (call-how c) 'token)
    (let* ((h (string-trim (or (header rq "Authorization") ""))) (pair (and (> (string-length h) 6) (string-ci=? (substring h 0 6) "basic ") (basic-pair h))) (t (if pair (or (token-row (cdr pair)) (token-row (car pair))) (let (i (string-index h #\space)) (and i (token-row (string-trim (substring h i (string-length h)))))))))
      (if t (id-of t) -1))
    0))
(def (image-token rq c)
  (let* ((at (current-seconds)) (u (call-user c)))
    (sign-token (force image-key)
      (go-map 'exp (+ at 86400) 'nbf at 'UserID (if u (id-of u) -1) 'Scope (if (call-scope c) (joined (call-scope c) ",") "") 'By (cond ((not u) 0) ((actions-user? u) (hash-ref u 'task_id)) (else (got-by rq c))) 'Proof (if u (proof-of u) "")))))
;; => a call, or #f: this isn't one, or it has ended
(def (by-image-token rq s)
  (let* ((h (read-token (force image-key) s)) (id (and h (hash-get h "UserID"))) (from (and h (hash-get h "nbf"))) (by (and h (hash-get h "By"))))
    (and h (exact-integer? id) (exact-integer? by) (real? from) (<= from (+ 5 (current-seconds)))
         (if (= id -1) (make-call rq #f #f 'all #f #f #f 0 [])
           (let (u (user-by-id id))
             (and u (not (barred? u))
                  (cond
                   ((actions-user? u) (by-task-number rq by)) ; while that job runs
                   ((> by 0) (let (t (row "SELECT * FROM access_token WHERE id = ? AND uid = ?" by id)) (and t (by-token rq t))))
                   ((and (zero? by) (equal? (hash-get h "Proof") (proof-of u))) (make-call rq u #f 'all 'password #f #f 0 [])) ; what an application was given (-1) is sent each time instead
                   (else #f))))))))
(def (image-caller rq)                      ; => a call; nobody at all is a call without a user, and only good for a token
  (let* ((h (string-trim (or (header rq "Authorization") ""))) (bearer (and (> (string-length h) 7) (string-ci=? (substring h 0 7) "bearer ") (string-trim (substring h 7 (string-length h))))) (c (and bearer (by-image-token rq bearer))))
    (or c
        (with-catch (lambda (e) (if (answer? e) (raise (if (eqv? (answer-status e) 429) (said 'UNAUTHORIZED "Too many wrong passwords. Try again in ten minutes." 429) (who-are-you))) (raise e)))
          (lambda () (let (c (who-asks rq)) (when (and (call-user c) (barred? (call-user c))) (raise (who-are-you))) c))))))
(def (known? rq c) (or (call-user c) (let (h (or (header rq "Authorization") "")) (and (not (string=? h "")) (not (setting-on? "service.REQUIRE_SIGNIN_VIEW" #f)))))) ; a visitor needs a token too

;;; The addresses. An image's name may have slashes, so they are read from the end

(def (images-call rq rest)
  (let ((method (rq-method rq)))
    (with-catch (lambda (e) (if (fault? e) (answer* (fault-status e)) (raise e)))
      (lambda ()
        (cond
         ((not (packages-on?)) (plain-text 404 "404 page not found\n"))
         ((equal? rest '("token")) (if (equal? method "GET") (let (c (image-caller rq)) (if (and (not (call-user c)) (setting-on? "service.REQUIRE_SIGNIN_VIEW" #f)) (who-are-you) (as-json 200 (vector "token" (image-token rq c))))) (answer* 404)))
         (else
          (let (c (image-caller rq))
            (cond
             ((not (known? rq c)) (who-are-you))
             ((or (null? rest) (equal? rest '(""))) (answer* 200))
             ((equal? rest '("_catalog")) (if (equal? method "GET") (catalogue rq c) (answer* 404)))
             (else
              (let (owner (user-by-name (car rest)))
                (if (not owner) (plain-text 404 "Not found.\n")
                  (let (at (make-place rq c (call-user c) owner (mode-for c owner) "container"))
                    (if (< (place-mode at) 1) (who-may-not at) (image-call at method (cdr rest)))))))))))))))
(def (who-may-not at) (if (place-user at) (plain-text 401 "reqPackageAccess\n" '("WWW-Authenticate" . "Basic realm=\"Gitea Package API\"")) (who-are-you)))
(def (split-name parts) (joined parts "/"))
(def (image-call at method rest)
  (let* ((back (reverse (let (r (reverse rest)) (if (and (pair? r) (string=? (car r) "")) (reverse (cdr r)) rest)))) (is? (cut equal? method <>)))
    (def (named parts use) (let (name (split-name (reverse parts))) (if (image-name? name) (use name) (said 'NAME_INVALID))))
    (def (writes parts use) (if (and (place-user at) (>= (place-mode at) 2)) (begin (room-for-more! at) (named parts use)) (who-may-not at)))
    (match back
      ((cons "uploads" (cons "blobs" (? pair? n))) (if (is? "POST") (writes n (cut begin-upload at <>)) (answer* 404)))
      ((cons id (cons "uploads" (cons "blobs" (? pair? n))))
       (cond ((is? "GET") (writes n (lambda (name) (let (u (upload-of at name id)) (answer* 204 (cons "Range" (string-append "0-" (number->string (hash-ref u 'bytes_received)))) (cons "Docker-Upload-Uuid" id))))))
             ((is? "PATCH") (writes n (cut go-on at <> id))) ((is? "PUT") (writes n (cut end-upload at <> id)))
             ((is? "DELETE") (writes n (lambda (name) (upload-of at name id) (upload-over! id) (answer* 204)))) (else (answer* 404))))
      ((cons digest (cons "blobs" (? pair? n)))
       (cond ((or (is? "GET") (is? "HEAD")) (named n (lambda (name) (send-blob at (or (and (digest? digest) (blob-of (place-owner at) name digest)) (fails! 'BLOB_UNKNOWN))))))
             ((is? "DELETE") (writes n (lambda (name) (unless (digest? digest) (fails! 'BLOB_UNKNOWN)) (changing-packages (lambda () (for-each drop-file-row! (files-where (place-owner at) name digest #f #f)))) (answer* 202)))) (else (answer* 404))))
      ((cons reference (cons "manifests" (? pair? n)))
       (cond ((or (is? "GET") (is? "HEAD")) (named n (lambda (name) (send-blob at (or (manifest-of (place-owner at) name reference) (fails! 'MANIFEST_UNKNOWN))))))
             ((is? "PUT") (writes n (cut take-manifest at <> reference)))
             ((is? "DELETE") (writes n (cut drop-manifest at <> reference))) (else (answer* 404))))
      ((cons "list" (cons "tags" (? pair? n))) (if (is? "GET") (named n (cut list-tags at <>)) (answer* 404)))
      (else (answer* 404)))))

;;; Rows

(def (files-where owner name digest tag manifest?) ; the files of an image; digest and tag: or #f
  (apply rows (string-append "SELECT package_file.* FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.type = 'container' AND package.owner_id = ? AND package.lower_name = ?"
                (if tag " AND package_version.lower_version = ?" "") (if manifest? " AND package_file.lower_name = 'manifest.json'" "") (if digest " AND package_file.id IN (SELECT ref_id FROM package_property WHERE ref_type = 1 AND name = 'container.digest' AND value = ?)" "") " ORDER BY package_file.id")
         (id-of owner) name (append (if tag [(string-downcase tag)] []) (if digest [digest] []))))
(def (blob-of owner name digest) (find (lambda (f) (let (b (blob-by-id (hash-ref f 'blob_id))) (and b (blob-there? b)))) (files-where owner name digest #f #f)))
(def (manifest-of owner name reference) (let (l (cond ((digest? reference) (files-where owner name reference #f #t)) ((reference? reference) (files-where owner name #f reference #t)) (else []))) (and (pair? l) (car l))))
;; a layer's type is what somebody wrote into a manifest: never one that a browser would open as a page
(def (send-blob at f)
  (let* ((b (blob-by-id (hash-ref f 'blob_id))) (about (lambda (k) (property of-file (id-of f) k))) (digest (or (about "container.digest") (sha-name b))) (kind (or (about "container.mediatype") "application/octet-stream")) (kind (if (and (rx-find "^application/[A-Za-z0-9.+;= _-]+$" kind) (not (rx-find "(?i)html|xml|script|pdf" kind))) kind "application/octet-stream")))
    (give at f kind #f version-header (cons "Docker-Content-Digest" digest) (cons "ETag" (string-append "\"" digest "\"")))))

(def (catalogue rq c)
  (let* ((n (let (n (string->number (query rq "n"))) (if (and (fixnum? n) (<= 1 n 100)) n 100))) (last-one (string-downcase (string-trim (query rq "last"))))
         (all (rows "SELECT package_property.value AS name, package.owner_id AS owner FROM package JOIN package_property ON package_property.ref_id = package.id WHERE package.type = 'container' AND package_property.ref_type = 2 AND package_property.name = 'container.repository' AND package_property.value > ? AND EXISTS (SELECT id FROM package_version WHERE package_id = package.id AND is_internal = 0) ORDER BY package_property.value" last-one))
         (known (make-hash-table)) (seen? (lambda (id) (kept! known id (lambda () (let (o (user-by-id id)) (and o (>= (mode-for c o) 1))))))) (l (let loop ((l all) (n n)) (cond ((or (null? l) (zero? n)) []) ((seen? (hash-ref (car l) 'owner)) (cons (hash-ref (car l) 'name) (loop (cdr l) (- n 1)))) (else (loop (cdr l) n))))))
    (apply image-json 200 (vector "repositories" l) (if (= (length l) n) [(cons "Link" (string-append "</v2/_catalog?last=" (query-escape (last l)) "&n=" (number->string n) ">; rel=\"next\""))] []))))
(def (tagged-versions p) (rows "SELECT * FROM package_version WHERE package_id = ? AND is_internal = 0 AND id IN (SELECT ref_id FROM package_property WHERE ref_type = 0 AND name = 'container.manifest.tagged') ORDER BY lower_version" (id-of p)))
(def (list-tags at name)
  (let* ((rq (place-rq at)) (owner (place-owner at)) (p (or (package-named owner "container" name) (fails! 'NAME_UNKNOWN))) (asked (string-trim (query rq "n"))) (n (if (string=? asked "") -1 (or (string->number asked) 0))) (last-one (string-downcase (string-trim (query rq "last"))))
         (l (filter (lambda (t) (string>? t last-one)) (map (cut hash-ref <> 'lower_version) (tagged-versions p)))) (l (if (and (fixnum? n) (>= n 0) (< n (length l))) (let loop ((l l) (n n)) (if (zero? n) [] (cons (car l) (loop (cdr l) (- n 1))))) l)) (full (string-append (hash-ref owner 'lower_name) "/" name)))
    (apply image-json 200 (vector "name" full "tags" l)
      (if (null? l) [] [(cons "Link" (string-append "</v2/" full "/tags/list?last=" (query-escape (last l)) (if (> n 0) (string-append "&n=" (number->string n)) "") ">; rel=\"next\""))]))))

;;; Layers

(def (image! at name)                       ; the image and its version for what no manifest names yet; in changing-packages
  (let* ((owner (place-owner at)) (p (package! owner "container" name #f (list (cons "container.repository" (string-append (hash-ref owner 'lower_name) "/" name)) '("container.repository.autolinking-pending" . "yes")))))
    (values p (or (row "SELECT * FROM package_version WHERE package_id = ? AND lower_version = '_upload'" (id-of p)) (version-row! p (id-of owner) "_upload" #t "null" 0)))))
(def (waiting! at name b)
  (let-values (((_ v) (image! at name)))
    (let (file (string-append "sha256_" (hash-ref b 'hash_sha256))) (unless (file-named v file) (add-file! v b file #f (list (cons "container.digest" (sha-name b))))))))
(def (keep-layer! at name t) (check-size! (place-user at) (place-owner at) "container" (taken-size t)) (changing-packages (lambda () (waiting! at name (keep-blob! t)))))
(def (kept-as at name digest) (answer* 201 (cons "Location" (string-append "/v2/" (hash-ref (place-owner at) 'lower_name) "/" name "/blobs/" digest)) (cons "Docker-Content-Digest" digest) (cons "ETag" (string-append "\"" digest "\""))))
(def (begin-upload at name)
  (let* ((rq (place-rq at)) (mount (string-trim (query rq "mount"))) (digest (string-trim (query rq "digest"))) (there (and (digest? mount) (readable-layer (place-call at) (string-trim (query rq "from")) mount))))
    (cond
     (there (changing-packages (lambda () (waiting! at name there))) (kept-as at name mount))
     ((not (string=? digest "")) (with-upload at (lambda (t) (unless (string=? digest (string-append "sha256:" (taken-sha256 t))) (fails! 'DIGEST_INVALID)) (keep-layer! at name t) (kept-as at name digest))))
     (else (let (id (new-upload!)) (with-lock begun-lock (lambda () (hash-put! begun id (cons (id-of (place-owner at)) name)))) (answer* 202 (cons "Location" (string-append "/v2/" (hash-ref (place-owner at) 'lower_name) "/" name "/blobs/uploads/" id)) '("Range" . "0-0") (cons "Docker-Upload-Uuid" id)))))))
(def (readable-layer c from digest)         ; a layer of another image, `owner/name`, that who asks may read; => its row
  (let* ((i (string-index from #\/)) (owner (and i (user-by-name (substring from 0 i)))) (f (and owner (>= (mode-for c owner) 1) (blob-of owner (string-downcase (substring from (+ i 1) (string-length from))) digest)))) (and f (blob-by-id (hash-ref f 'blob_id)))))
;; an upload is its beginner's image's alone, whoever learns its name; after a new start of the server the name has to do, as in Forgejo
(def begun (make-hash-table)) (def begun-lock (make-mutex 'begun))
(def (upload-of at name id)
  (let ((u (upload-by-id id)) (whose (with-lock begun-lock (lambda () (hash-get begun id)))))
    (if (and u (or (not whose) (equal? whose (cons (id-of (place-owner at)) name)))) u (fails! 'BLOB_UPLOAD_UNKNOWN))))
(def (upload-over! id) (forget-upload! id) (with-lock begun-lock (lambda () (hash-remove! begun id))))
(def busy (make-hash-table)) (def busy-lock (make-mutex 'uploads)) ; one request at a time for an upload
(def (alone id use) (unless (with-lock busy-lock (lambda () (and (not (hash-get busy id)) (begin (hash-put! busy id #t) #t)))) (fails! 'BLOB_UPLOAD_INVALID "This upload is being written to" 409)) (unwind-protect (use) (with-lock busy-lock (lambda () (hash-remove! busy id)))))
(def (append-body! at id)                   ; => how many bytes there are now
  (let* ((path (upload-path id)) (there (if (file-exists? path) (file-size path) 0)) (most (most-of at)) (got there))
    (make-folders! (uploads-folder))
    (using (writer (open-file-writer path flags: (bitwise-ior O_CREAT O_APPEND)) : Writer)
      (unwind-protect ((body-fill (place-rq at)) (lambda (b n) (set! got (+ got n)) (when (and most (> got most)) (loses! 403 "maximum allowed package type size exceeded")) (when (> n 0) (writer.write b 0 n)))) (writer.close)
        (run! "UPDATE package_blob_upload SET bytes_received = ?, hash_state_bytes = NULL, updated_unix = ? WHERE id = ?" (if (file-exists? path) (file-size path) 0) (current-seconds) id)))
    got))
(def (go-on at name id)
  (alone id
    (lambda ()
      (let* ((u (upload-of at name id)) (range (header (place-rq at) "Content-Range")) (m (and range (rx-find "^\\s*([0-9]{1,18})-([0-9]{1,18})" range))))
        (cond ((and range (not m)) (fails! 'BLOB_UPLOAD_INVALID)) ((and m (not (= (string->number (cadr m)) (hash-ref u 'bytes_received)))) (fails! 'BLOB_UPLOAD_INVALID "" 416)) ((and (not m) (not (zero? (hash-ref u 'bytes_received)))) (fails! 'BLOB_UPLOAD_INVALID "Stream uploads after first write are not allowed")))
        (let (got (append-body! at id)) (answer* 202 (cons "Location" (string-append "/v2/" (hash-ref (place-owner at) 'lower_name) "/" name "/blobs/uploads/" id)) (cons "Range" (string-append "0-" (number->string (- got 1)))) (cons "Docker-Upload-Uuid" id)))))))
(def (end-upload at name id)
  (let (digest (string-trim (query (place-rq at) "digest")))
    (when (string=? digest "") (fails! 'DIGEST_INVALID))
    (alone id
      (lambda ()
        (upload-of at name id)
        (append-body! at id)
        (with-taken (file-fill (upload-path id)) #f (lambda (t) (unless (string=? digest (string-append "sha256:" (taken-sha256 t))) (fails! 'DIGEST_INVALID)) (keep-layer! at name t)))
        (upload-over! id) (kept-as at name digest)))))

;;; Manifests: what an image is made of, or an index of several for different machines

(def (its-kind? s) (or (string-prefix? "application/vnd.docker." s) (string-prefix? "application/vnd.oci." s)))
(def (one-image? s) (member (string-downcase s) '("application/vnd.oci.image.manifest.v1+json" "application/vnd.docker.distribution.manifest.v2+json")))
(def (index? s) (member (string-downcase s) '("application/vnd.oci.image.index.v1+json" "application/vnd.docker.distribution.manifest.list.v2+json")))
(def (parsed bytes) (with-catch (lambda (_) #f) (lambda () (let (h (string->json (utf8->string bytes) (JSONReadOptions object-as-hash: #t))) (and (hash-table? h) (no-nul-in? h) h)))))
(def (items h k) (let (v (and (hash-table? h) (hash-get h k))) (filter hash-table? (cond ((vector? v) (vector->list v)) ((list? v) v) (else [])))))
(def (take-manifest at name reference)
  (let* ((tagged? (not (digest? reference))) (_ (unless (or (not tagged?) (reference? reference)) (fails! 'MANIFEST_INVALID "Tag is invalid"))) (bytes (with-catch (lambda (e) (if (answer? e) (fails! 'MANIFEST_INVALID "Manifest exceeds maximum size" 413) (raise e))) (lambda () (whole-body at 10485760))))
         (h (or (parsed bytes) (fails! 'MANIFEST_INVALID "This isn't JSON"))) (_ (unless (eqv? (hash-get h "schemaVersion") 2) (fails! 'UNSUPPORTED "Schema version is not supported"))) (sent (or (header (place-rq at) "Content-Type") ""))
         (kind (if (its-kind? sent) sent (get-text h "mediaType"))) (_ (unless (its-kind? kind) (fails! 'MANIFEST_INVALID "MediaType not recognized"))) (digest (string-append "sha256:" (hex-encode (sha256 bytes)))))
    (unless (or tagged? (string=? reference digest)) (fails! 'DIGEST_INVALID))
    (unless (or (one-image? kind) (index? kind)) (fails! 'MANIFEST_INVALID))
    (check-size! (place-user at) (place-owner at) "container" (u8vector-length bytes))
    ;; the store holds the database: what takes long is refused, or read, before
    (when (or (> (length (items h "layers")) 1000) (> (length (items h "manifests")) 500)) (fails! 'MANIFEST_INVALID "An image has 1000 layers at most, an index 500 images"))
    (def about (and (one-image? kind) (description-of at name h)))
    (with-taken (lambda (take) (take bytes (u8vector-length bytes))) #f
      (lambda (t)
        (changing-packages
         (lambda ()
           (let-values (((metadata* parts references) (if (one-image? kind) (an-image at name h about) (an-index at name h))))
             (let* ((u (place-user at)) (owner (place-owner at)) (low (string-downcase reference)))
               (let-values (((p waiting) (image! at name)))
                 (link-image! at p name metadata*)
                 (let* ((old (row "SELECT * FROM package_version WHERE package_id = ? AND lower_version = ?" (id-of p) low)) (_ (when old (drop-version-rows! old)))
                        (v (version-row! p (id-of u) low #f (go-json (apply without-empty 'always "type" (car metadata*) 'always "is_tagged" tagged? (cdr metadata*))) (if old (hash-ref old 'download_count) 0))))
                   (check-count! u owner)
                   (when tagged? (property! of-version (id-of v) "container.manifest.tagged" ""))
                   (for-each (cut property! of-version (id-of v) "container.manifest.reference" <>) references)
                   (for-each
                    (lambda (x)             ; (file media-type digest)
                      (let* ((f (car x)) (b (blob-by-id (hash-ref f 'blob_id))) (file (string-append "sha256_" (hash-ref b 'hash_sha256))))
                        (unless (file-named v file)
                          (add-file! v b file #f (list (cons "container.mediatype" (cadr x)) (cons "container.digest" (caddr x))))
                          (when (eqv? (hash-ref f 'version_id) (id-of waiting)) (drop-file-row! f)))))
                    parts)
                   (add-file! v (keep-blob! t) "manifest.json" #t (list (cons "container.mediatype" kind) (cons "container.digest" digest)))
                   (tell-package! "created" u owner p (version-by-id (id-of v)))))))))))
    (answer* 201 (cons "Location" (string-append "/v2/" (hash-ref (place-owner at) 'lower_name) "/" name "/manifests/" reference)) (cons "Docker-Content-Digest" digest) (cons "ETag" (string-append "\"" digest "\"")))))
;; => (values (type . metadata's fields) ((file media-type digest) …) [])
(def (description-of at name h)             ; an image's own JSON, which its manifest calls "config": read outside of the store
  (let* ((digest (get-text (hash-get h "config") "digest")) (f (or (and (digest? digest) (blob-of (place-owner at) name digest)) (fails! 'BLOB_UNKNOWN))) (b (blob-by-id (hash-ref f 'blob_id))) (_ (when (> (hash-ref b 'size) 8388608) (fails! 'MANIFEST_INVALID "The image's description is too long")))
         (bytes (blob-bytes b)))
    (if (zero? (u8vector-length bytes)) (make-hash-table) (or (parsed bytes) (fails! 'MANIFEST_INVALID "The image's description isn't JSON")))))
(def (an-image at name h about)
  (def known (make-hash-table))             ; an empty layer may stand there many times
  (def (part d) (let (k (cons (get-text d "digest") (hash-get d "size"))) (or (hash-get known k) (let (x (found d)) (hash-put! known k x) x))))
  (def (found d)
    (let* ((digest (get-text d "digest")) (f (or (and (digest? digest) (blob-of (place-owner at) name digest)) (fails! 'BLOB_UNKNOWN)))) (unless (eqv? (hash-get d "size") (hash-ref (blob-by-id (hash-ref f 'blob_id)) 'size)) (fails! 'SIZE_INVALID)) [f (get-text d "mediaType") digest]))
  (let* ((first (part (hash-get h "config"))) (layers (let loop ((l (map part (items h "layers"))) (out [])) (cond ((null? l) (reverse out)) ((memq (car l) out) (loop (cdr l) out)) (else (loop (cdr l) (cons (car l) out)))))) (annotations ["annotations" (get-map h "annotations")]))
    (values (append (if (string-ci=? (cadr first) "application/vnd.cncf.helm.config.v1+json") (chart-fields about) (image-fields about)) annotations) (cons first layers) [])))
(def (platform os machine variant) (string-append os "/" machine (if (string=? variant "") "" (string-append "/" variant))))
(def (image-fields h)
  (let* ((labels (get-map (hash-get h "config") "Labels")) (label (lambda (k) (or (and labels (hash-get labels (string->symbol (string-append "org.opencontainers.image." k)))) ""))) (os (get-text h "os")) (machine (get-text h "architecture"))
         (steps (filter (lambda (s) (not (string=? s ""))) (map (lambda (x) (let* ((s (get-text x "created_by")) (i (string-contains s "#(nop) "))) (if i (string-trim (substring s (+ i 7) (string-length s))) s))) (items h "history")))))
    ["oci" "platform" (if (or (string=? os "") (string=? machine "")) "linux/amd64" (platform os machine (get-text h "variant"))) "description" (label "description") "authors" (let (a (label "authors")) (if (string=? a "") [] [a])) "license" (label "licenses") "project_url" (web-link (label "url")) "repository_url" (web-link (label "source")) "documentation_url" (web-link (label "documentation"))
     "labels" labels "layer_creation" steps]))
(def (chart-fields h)
  (let (from (get-texts h "sources")) ["helm" "description" (get-text h "description") "authors" (map (cut get-text <> "name") (items h "maintainers")) "project_url" (web-link (get-text h "home")) "repository_url" (if (pair? from) (web-link (car from)) "")]))
(def (an-index at name h)
  (let* ((known (make-hash-table)) (size-of (lambda (v) (kept! known v (lambda () (or (value "SELECT sum(size) FROM package_blob WHERE id IN (SELECT blob_id FROM package_file WHERE version_id = ?)" v) 0)))))
         (l (map (lambda (m)
                 (unless (one-image? (get-text m "mediaType")) (fails! 'MANIFEST_INVALID))
                 (let* ((digest (get-text m "digest")) (f (or (and (digest? digest) (manifest-of (place-owner at) name digest)) (fails! 'MANIFEST_BLOB_UNKNOWN))) (p (hash-get m "platform")))
                   (vector "platform" (if (hash-table? p) (platform (get-text p "os") (get-text p "architecture") (get-text p "variant")) "linux/amd64") "digest" digest "size" (size-of (hash-ref f 'version_id)))))
               (items h "manifests"))))
    (values ["oci" "manifests" l] [] (map (cut vector-ref <> 3) l))))
;; the first time: to the repository its label names, or of the same name
(def (link-image! at p name fields)
  (when (property of-package (id-of p) "container.repository.autolinking-pending")
    (forget-properties! of-package (id-of p) "container.repository.autolinking-pending")
    (let* ((of (lambda (k) (let (m (member k fields)) (and m (cadr m))))) (marks (of "annotations")) (named-in (lambda (s) (and s (not (string=? s "")) (repository-of-url s)))) (slash (string-index name #\/))
           (repo (or (named-in (and marks (hash-get marks '|org.opencontainers.image.source|))) (named-in (of "repository_url")) (repo-by-name (place-owner at) (if slash (substring name 0 slash) name)))))
      (when (and repo (may-link? at repo)) (run! "UPDATE package SET repo_id = ? WHERE id = ?" (id-of repo) (id-of p))))))
(def (drop-manifest at name reference)
  (let (l (cond ((digest? reference) (files-where (place-owner at) name reference #f #t)) ((reference? reference) (files-where (place-owner at) name #f reference #t)) (else [])))
    (when (null? l) (fails! 'MANIFEST_UNKNOWN)) (for-each (lambda (f) (let (v (version-by-id (hash-ref f 'version_id))) (when v (drop-version! at v)))) l) (answer* 202)))
