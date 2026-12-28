;;; registries.ss: the registries that need little: PyPI, Go modules, Helm charts, Composer, Maven (routers/api/packages/{pypi,goproxy,helm,composer,maven}).
;;; What an archive says about itself comes from somebody else: unpack.ss counts what comes out, and names and versions have to be ones.
(import :std/io :std/net/http/server :std/interface :std/string/misc "../text/patterns" :std/encoding/json :std/encoding/hex :std/crypto/digest :std/text/markup/xml/node :std/text/markup/xml/reader
        "../template/value" "settings" "helpers" "db" "model" "web" "multipart" "yaml" "packages" "registry" (only-in "api" mode-by) "unpack" (only-in "issue-write" id-of) (only-in "api-objects" time-of))
(export #t)

(def (from-archive thunk) (with-catch (lambda (e) (cond ((bad-archive? e) (loses! 400 (Error-message e))) ((and (Error? e) (list? (Error-irritants e)) (memq 'inflate (Error-irritants e))) (loses! 400 "the archive is broken")) ((and (Error? e) (string? (Error-message e)) (rx-find "^(?:gzip|zstd): " (Error-message e))) (loses! 400 (Error-message e))) (else (raise e)))) thunk))
(def (named-versions at name) (let (l (versions-named (place-owner at) (place-type at) name)) (if (null? l) (gone!) l)))
(def (by-text key l) (list-sort (lambda (a b) (string<? (hash-ref a key) (hash-ref b key))) l))
(def (with-body at use) (with-upload at (lambda (t) (use t (taken-path t)))))
(def (markup-text s) (call-with-output-string (lambda (out) (string-for-each (lambda (c) (display (case c ((#\<) "&lt;") ((#\>) "&gt;") ((#\&) "&amp;") ((#\") "&#34;") ((#\') "&#39;") (else c)) out)) s))))
(def (as-go v)                              ; what JSON gave, for go-json
  (cond ((hash-table? v) (let (t (make-hash-table)) (hash-for-each (lambda (k x) (hash-put! t (if (string? k) (string->symbol k) k) (as-go x))) v) t)) ((vector? v) (map as-go (vector->list v))) ((pair? v) (map as-go v)) (else v)))

;;; PyPI: POST / with a form, simple/<name>, files/…

(def (python-name s) (text-subst (text-subst s "." "-") "_" "-"))
(def python-version
  (rx-compile "^v?(?:[0-9]+!)?[0-9]+(?:\\.[0-9]+)*(?:[-_.]?(?:a|b|c|rc|alpha|beta|pre|preview)[-_.]?[0-9]*)?(?:-[0-9]+|[-_.]?(?:post|rev|r)[-_.]?[0-9]*)?(?:[-_.]?dev[-_.]?[0-9]*)?(?:\\+[a-z0-9]+(?:[-_.][a-z0-9]+)*)?$"))
(def (python-name? s) (and (rx-find "^[a-zA-Z0-9](?:[a-zA-Z0-9.\\-_]*[a-zA-Z0-9])?$" s) #t))
(def (upload-python at)
  (let* ((rq (place-rq at)) (boundary (or (multipart-boundary (or (header rq "Content-Type") "")) (loses! 400 "request Content-Type isn't multipart/form-data"))) (fields []) (sent-name #f) (room 4194304))
    (def (of k) (let (p (assoc k fields)) (if p (call-with-output-string (lambda (o) (for-each (lambda (s) (display s o)) (reverse (cdr p))))) "")))
    (with-taken
     (lambda (take)
       (with-catch (lambda (e) (if (broken-form? e) (loses! 400 "the form is broken") (raise e)))
         (lambda ()
           (using (req (rq-raw rq) : Request)
             (multipart-for-each req.body boundary
               (lambda (p)
                 (if (and (string=? (part-name p) "content") (part-file-name p) (not sent-name))
                   (begin (set! sent-name (part-file-name p)) (lambda (b from to) (take (subu8vector b from to) (- to from))))
                   (let (cell (list (part-name p))) (set! fields (append fields [cell])) (lambda (b from to) (set! room (- room (- to from))) (when (< room 0) (loses! 400 "the form is too big")) (set-cdr! cell (cons (subu8vector b from to) (cdr cell)))))))
               most: 1000)))))
     (most-of at)
     (lambda (t)
       (when (eq? t 'big) (loses! 403 "maximum allowed package type size exceeded"))
       (set! fields (map (lambda (p) (list (car p) (let (b (u8vector-concatenate (reverse (cdr p)))) (let (s (with-catch (lambda (_) "") (lambda () (utf8->string b)))) (if (string-index s #\nul) "" s))))) fields))
       (unless (and sent-name (not (string=? (file-only sent-name) ""))) (loses! 400 "http: no such file"))
       (unless (string=? (string-downcase (of "sha256_digest")) (taken-sha256 t)) (loses! 400 "hash mismatch"))
       (let* ((name (python-name (of "name"))) (version (of "version"))
              (home (let loop ((l (filter (lambda (p) (string=? (car p) "project_urls")) fields)))
                      (if (null? l) (of "home_page") (let (m (rx-find "^([^,]*),(.*)$" (cadar l))) (if (and m (string=? (string-downcase (rx-replace* "[^A-Za-z0-9]" (cadr m) "")) "homepage") (not (string=? (string-trim (caddr m)) ""))) (string-trim (caddr m)) (loop (cdr l))))))))
         (unless (and (python-name? name) (rx-find python-version version)) (loses! 400 "invalid name or version"))
         (keep-package! at name version t (file-only sent-name) again?: #t
           metadata: (go-json (without-empty "author" (of "author") "description" (of "description") "long_description" (of "long_description") "summary" (of "summary") "project_url" (web-link home) "license" (of "license") "requires_python" (of "requires_python"))))
         (bare 201))))))
(def (file-only s) (let (i (string-rindex (text-subst s "\\" "/") #\/)) (if i (substring s (+ i 1) (string-length s)) s)))
(def (kind-wanted accept)                   ; of the five there are: the first with the greatest weight
  (let* ((known '("text/html" "application/vnd.pypi.simple.v1+json" "application/vnd.pypi.simple.v1+html" "application/vnd.pypi.simple.latest+json" "application/vnd.pypi.simple.latest+html"))
         (l (map (lambda (s) (let* ((parts (map string-trim (string-split s #\;))) (q (ormap (lambda (p) (let (m (rx-find "^q=([0-9.]{1,6})$" p)) (and m (string->number (cadr m))))) (cdr parts)))) (cons (string-downcase (car parts)) (or q 1)))) (string-split accept #\,))))
    (let loop ((l (list-sort (lambda (a b) (> (cdr a) (cdr b))) l)))
      (cond ((or (null? l) (not (> (cdar l) 0))) #f) ((member (caar l) known) (caar l)) ((member (caar l) '("*/*" "text/*")) "text/html") ((string=? (caar l) "application/*") (cadr known)) (else (loop (cdr l)))))))
(def (python-page at asked)
  (let* ((l (by-text 'version (named-versions at (python-name asked)))) (p (package-by-id (hash-ref (car l) 'package_id))) (address (registry-address at)) (accept (header (place-rq at) "Accept")) (kind (if accept (kind-wanted accept) "text/html"))
         (link (lambda (v f (sure path-escape)) (string-append address "/files/" (sure (hash-ref p 'lower_name)) "/" (sure (hash-ref v 'version)) "/" (sure (hash-ref f 'name))))) (needs (lambda (v) (get-text (metadata v) "requires_python")))
         (sent (lambda (kind s) (make-answer 200 (list (cons "Content-Type" kind) '("X-Content-Type-Options" . "nosniff")) (string->utf8 s)))))
    (def (each-file use) (append-lists* (map (lambda (v) (filter-map (lambda (f) (let (b (blob-by-id (hash-ref f 'blob_id))) (and b (use v f b)))) (files-of v))) l)))
    (cond
     ((not kind) (plain-text 406 "no supported content type in Accept header"))
     ((string-suffix? "json" kind)
      (sent "application/vnd.pypi.simple.v1+json"
        (string-append (go-json (vector "name" (hash-ref p 'name) "meta" (vector "api-version" "1.4") "versions" (map (cut hash-ref <> 'version) (reverse (versions-of p)))
                                  "files" (each-file (lambda (v f b) (vector "filename" (hash-ref f 'name) "url" (link v f values) "hashes" (vector "sha256" (hash-ref b 'hash_sha256)) "requires-python" (needs v) "size" (hash-ref b 'size)))))) "\n")))
     (else
      (sent (if (string=? kind "text/html") kind "application/vnd.pypi.simple.v1+html")
        (string-append "<!DOCTYPE html>\n<html>\n\t<head>\n\t\t<title>Links for " (hash-ref p 'name) "</title>\n\t</head>\n\t<body>\n\t\t<h1>Links for " (hash-ref p 'name) "</h1>\n"
          (joined (each-file (lambda (v f b) (string-append "\t\t\t\t<a href=\"" (markup-text (link v f)) "#sha256=" (hash-ref b 'hash_sha256) "\"" (let (n (needs v)) (if (string=? n "") "" (string-append " data-requires-python=\"" (markup-text n) "\""))) ">" (markup-text (hash-ref f 'name)) "</a><br>\n"))) "")
          "\t</body>\n</html>\n"))))))
(def (append-lists* l) (if (null? l) [] (append (car l) (append-lists* (cdr l)))))
(define-registry! "pypi" plain-text
  (lambda (at method rest)
    (match rest
      ((or [] [""]) (and (equal? method "POST") (begin (may-write! at) (upload-python at))))
      (["files" name version file] (and (equal? method "GET") (give-named at (python-name name) version file)))
      (["simple" name . more] (and (equal? method "GET") (member more '(() (""))) (python-page at name)))
      (else #f))))

;;; Go modules: PUT upload a .zip, <module>/@latest, <module>/@v/list, <version>.info, .mod, .zip

(def (upload-go at)
  (with-body at
    (lambda (t path)
      (let-values (((name version mod)
                    (from-archive
                     (lambda ()
                       (let loop ((l (zip-entries path)) (name #f) (version #f))
                         (if (null? l) (if name (values name version (string-append "module " name)) (loses! 400 "package has invalid structure"))
                           (let* ((slash (string-rindex (zipped-name (car l)) #\/)) (folder (if slash (substring (zipped-name (car l)) 0 slash) ".")) (m (rx-find "^([^@]*)@([^/]*)(/.*)?$" folder)))
                             (cond ((not m) (loop (cdr l) name version))
                                   ((and (not (cadddr m)) (string=? (substring (zipped-name (car l)) (+ slash 1) (string-length (zipped-name (car l)))) "go.mod")) (values (or name (cadr m)) (or version (caddr m)) (name-text (zip-file path (car l) 16777216))))
                                   (else (loop (cdr l) (or name (cadr m)) (or version (caddr m))))))))))))
        (unless (and (rx-find "^[A-Za-z0-9!._~/-]{1,255}$" name) (rx-find "^v[0-9A-Za-z.+!_-]{1,200}$" version) (not (string-index mod #\nul))) (loses! 400 "package has invalid structure"))
        (keep-package! at name version t (string-append version ".zip") version-properties: [(cons "go.mod" mod)]) (bare 201)))))
(def (go-version at name version)
  (if (string=? version "latest") (let (p (package-named (place-owner at) "go" name)) (or (and p (row "SELECT * FROM package_version WHERE package_id = ? AND is_internal = 0 ORDER BY id DESC LIMIT 1" (id-of p))) (gone!))) (or (version-named (place-owner at) "go" name version) (gone!))))
(def (go-info v) (as-json 200 (vector "Version" (hash-ref v 'version) "Time" (time-of (hash-ref v 'created_unix)))))
(define-registry! "go" plain-text
  (lambda (at method rest)
    (let* ((path (joined rest "/")) (m (rx-find "^(.+)/@v/([^/]+)$" path)) (get? (equal? method "GET")))
      (cond
       ((and (equal? method "PUT") (string=? path "upload")) (may-write! at) (upload-go at))
       ((not get?) #f)
       ((and (string-suffix? "/@latest" path) (> (string-length path) 8)) (go-info (go-version at (substring path 0 (- (string-length path) 8)) "latest")))
       ((not m) (bare 404))
       ((string=? (caddr m) "list") (plain-text 200 (string-concatenate (map (lambda (v) (string-append (hash-ref v 'version) "\n")) (reverse (named-versions at (cadr m)))))))
       (else
        (let (x (rx-find "^(.+)\\.(info|mod|zip)$" (caddr m)))
          (if (not x) (bare 404)
            (let (v (go-version at (cadr m) (cadr x)))
              (case (string->symbol (caddr x)) ((info) (go-info v)) ((mod) (plain-text 200 (or (property of-version (id-of v) "go.mod") (gone! "package file")))) (else (let (l (files-of v)) (if (null? l) (gone! "package file") (give at (car l))))))))))))))

;;; Helm: POST api/charts, index.yaml, <file>. The index is written as JSON, which is YAML too

(def (chart-text v) (cond ((string? v) v) ((number? v) (number->string v)) ((eq? v #t) "true") ((eq? v #f) "false") (else "")))
(def (read-chart s)                         ; => what is kept of a Chart.yaml
  (let* ((h (with-catch (lambda (e) (loses! 400 "package chart file is invalid")) (lambda () (parse-yaml s)))) (_ (unless (hash-table? h) (loses! 400 "package chart file is invalid")))
         (in (lambda (h k) (let (v (hash-get h k)) (if (or (not v) (hash-table? v) (list? v) (void? v)) "" (chart-text v))))) (of (cut in h <>)) (items (lambda (h k) (let (v (hash-get h k)) (if (list? v) v []))))
         (yes? (lambda (h k) (and (member (hash-get h k) '(#t "true" "yes" "True")) #t))) (texts (lambda (h k) (map chart-text (filter (lambda (x) (not (or (hash-table? x) (list? x)))) (items h k))))))
    (when (or (string=? (of 'apiVersion) "") (not (member (of 'type) '("" "application" "library")))) (loses! 400 "chart metadata is invalid"))
    (when (or (string=? (of 'name) "") (not (rx-find "^[A-Za-z0-9._-]{1,250}$" (of 'name)))) (loses! 400 "package name is invalid"))
    (unless (read-version (of 'version) #t) (loses! 400 "package version is invalid"))
    (without-empty 'always "api_version" (of 'apiVersion) "type" (of 'type) 'always "name" (of 'name) 'always "version" (of 'version) "app_version" (of 'appVersion) "home" (web-link (of 'home)) "sources" (texts h 'sources) "description" (of 'description) "keywords" (texts h 'keywords)
      "maintainers" (map (lambda (m) (without-empty "name" (in m 'name) "email" (in m 'email) "url" (in m 'url))) (filter hash-table? (items h 'maintainers))) "icon" (of 'icon) "condition" (of 'condition) "tags" (of 'tags) "deprecated" (yes? h 'deprecated)
      "annotations" (let ((a (hash-get h 'annotations)) (t (make-hash-table))) (when (hash-table? a) (hash-for-each (lambda (k v) (hash-put! t k (chart-text v))) a)) t) "kube_version" (of 'kubeVersion)
      "dependencies" (map (lambda (d) (without-empty 'always "name" (in d 'name) "version" (in d 'version) 'always "repository" (in d 'repository) "condition" (in d 'condition) "tags" (texts d 'tags) "enabled" (yes? d 'enabled) "alias" (in d 'alias))) (filter hash-table? (items h 'dependencies))))))
(def (value-of l k) (let loop ((l (vector->list l))) (cond ((null? l) "") ((equal? (car l) k) (cadr l)) (else (loop (cddr l))))))
(def yaml-names '(("api_version" . "apiVersion") ("app_version" . "appVersion") ("kube_version" . "kubeVersion") ("import_values" . "import-values")))
(def (chart-as-yaml m) (let (t (make-hash-table)) (hash-for-each (lambda (k v) (hash-put! t (string->symbol (let (x (assoc k yaml-names)) (if x (cdr x) k))) (as-go v))) m) t))
(def (chart-file name version) (string-downcase (string-append name "-" version ".tgz")))
(define-registry! "helm" json-fault
  (lambda (at method rest)
    (match rest
      (["api" "charts"]
       (and (equal? method "POST")
            (begin
              (may-write! at)
              (with-chart at
                (lambda (t path)
                  (let* ((s (from-archive (lambda () (or (tar-find path (lambda (name size read) (and (string-suffix? "/Chart.yaml" name) (= 2 (length (string-split name #\/))) (name-text (read 1048576))))) (loses! 400 "Chart.yaml file is missing"))))) (m (read-chart s)) (name (value-of m "name")) (version (value-of m "version")))
                    (keep-package! at name version t (chart-file name version) semver?: #t metadata: (go-json m) again?: #t over?: #t) (bare 201)))))))
      (["index.yaml"]
       (and (equal? method "GET")
            (let ((entries (make-hash-table)) (address (string-append (app-url) "api/packages/" (path-escape (hash-ref (place-owner at) 'name)) "/helm")))
              (for-each
               (lambda (v)
                 (let* ((m (metadata v)) (t (chart-as-yaml m)) (k (string->symbol (get-text m "name"))))
                   (hash-put! t 'urls [(string-append address "/" (path-escape (chart-file (get-text m "name") (get-text m "version"))))]) (hash-put! t 'created (time-of (hash-ref v 'created_unix))) (hash-put! entries k (cons t (hash-ref entries k [])))))
               (versions-where "AND package.owner_id = ? AND package.type = 'helm' ORDER BY package_version.created_unix, package_version.id" (id-of (place-owner at))))
              (make-answer 200 '(("Content-Type" . "application/yaml; charset=utf-8") ("X-Content-Type-Options" . "nosniff"))
                (string->utf8 (string-append (go-json (go-map 'apiVersion "v1" 'entries entries 'generated (time-of (current-seconds)) 'serverInfo (go-map 'contextPath (string-append "/api/packages/" (path-escape (hash-ref (place-owner at) 'name)) "/helm")))) "\n"))))))
      ([file]
       (and (equal? method "GET")
            (let (f (row "SELECT package_file.* FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = 'helm' AND package_version.is_internal = 0 AND package_file.lower_name = ? LIMIT 1" (id-of (place-owner at)) (string-downcase file)))
              (if f (give at f) (gone! "package file")))))
      (else #f))))
;; the chart itself or a form with it: `helm cm-push` and curl -F send "chart"
(def (with-chart at use)
  (let* ((rq (place-rq at)) (boundary (multipart-boundary (or (header rq "Content-Type") ""))) (found? #f))
    (if (not boundary) (with-body at use)
      (with-taken
       (lambda (take)
         (with-catch (lambda (e) (if (broken-form? e) (loses! 400 "the form is broken") (raise e)))
           (lambda () (using (req (rq-raw rq) : Request) (multipart-for-each req.body boundary (lambda (p) (and (not found?) (part-file-name p) (begin (set! found? #t) (lambda (b from to) (take (subu8vector b from to) (- to from)))))) most: 20)))))
       (most-of at) (lambda (t) (cond ((eq? t 'big) (loses! 403 "maximum allowed package type size exceeded")) ((not found?) (loses! 400 "no file in form")) (else (use t (taken-path t)))))))))

;;; Composer: PUT a .zip, packages.json, search.json, list.json, p2/<vendor>/<name>.json, files/…

(def (composer-fault status words*) (as-json status (vector "errors" [(vector "status" status "message" words*)])))
(def (one-or-more h k) (let (v (hash-get h k)) (if (string? v) [v] (get-texts h k))))
(def (any-map h k) (let (v (hash-get h k)) (if (hash-table? v) (as-go v) #f)))
(def (read-composer path)                   ; => (values name version type metadata)
  (let* ((l (zip-entries path)) (z (or (find (lambda (z) (and (<= (length (string-split (zipped-name z) #\/)) 2) (string-suffix? "composer.json" (string-downcase (zipped-name z))))) l) (loses! 400 "composer.json file is missing")))
         (h (with-catch (lambda (_) #f) (lambda () (string->json (name-text (zip-file path z 4194304)) (JSONReadOptions object-as-hash: #t))))) (_ (unless (and (hash-table? h) (no-nul-in? h)) (loses! 400 "composer.json is invalid")))
         (folder (let (i (string-rindex (zipped-name z) #\/)) (if i (substring (zipped-name z) 0 (+ i 1)) ""))) (name (get-text h "name")) (version (get-text h "version")) (type (let (t (get-text h "type")) (if (string=? t "") "library" t)))
         (about (let* ((r (get-text h "readme")) (file (string-append folder (if (string=? r "") "README.md" (rx-replace "^\\./" r "")))) (z (find (lambda (z) (string=? (zipped-name z) file)) l))) (if z (text-subst (name-text (zip-file path z 10240 cut?: #t)) "\u0000" "") ""))))
    (unless (and (<= (string-length name) 255) (rx-find "^[a-z0-9](?:[_.-]?[a-z0-9])*/[a-z0-9](?:(?:[_.]|-{1,2})?[a-z0-9])*$" name)) (loses! 400 "package name is invalid"))
    (unless (or (string=? version "") (read-version version #t)) (loses! 400 "package version is invalid"))
    (values name version type
      (without-empty "description" (get-text h "description") "readme" about "keywords" (get-texts h "keywords") "_comments" (one-or-more h "_comments") "homepage" (web-link (get-text h "homepage")) "license" (one-or-more h "license")
        "authors" (map (lambda (a) (without-empty "name" (get-text a "name") "email" (get-text a "email") "homepage" (get-text a "homepage"))) (let (a (hash-get h "authors")) (filter hash-table? (cond ((vector? a) (vector->list a)) ((list? a) a) (else [])))))
        "bin" (one-or-more h "bin") "autoload" (any-map h "autoload") "autoload-dev" (any-map h "autoload-dev") "extra" (any-map h "extra") "require" (get-map h "require") "require-dev" (get-map h "require-dev") "suggest" (get-map h "suggest") "provide" (get-map h "provide")))))
(def (composer-page at vendor name)
  (let* ((full (string-append vendor "/" name)) (l (named-versions at full)) (p (package-by-id (hash-ref (car l) 'package_id))) (r (let (id (or (hash-ref p 'repo_id) 0)) (and (> id 0) (repo-by-id id)))) (seen? (and r (some-unit? (mode-by (place-call at) (user-by-id (hash-ref r 'owner_id)) r) 1))))
    (as-json 200
      (vector "minified" "composer/2.0"
        "packages" (vector (hash-ref p 'name)
                     (map (lambda (v)
                            (let* ((m (metadata v)) (f (let (l (files-of v)) (and (pair? l) (car l)))) (b (and f (blob-by-id (hash-ref f 'blob_id)))) (version (hash-ref v 'version)))
                              (list->vector
                               (append (append-lists* (filter-map (lambda (k) (let (x (hash-get m k)) (and x (list k (as-go x))))) '("description" "readme" "keywords" "_comments" "homepage" "license" "authors" "bin" "autoload" "autoload-dev" "extra" "require" "require-dev" "suggest" "provide")))
                                       ["name" (hash-ref p 'name) "version" version "type" (or (property of-version (id-of v) "composer.type") "") "time" (time-of (hash-ref v 'created_unix))
                                        "dist" (vector "type" "zip" "url" (string-append (registry-address at) "/files/" (query-escape (hash-ref p 'lower_name)) "/" (path-escape (hash-ref v 'lower_version)) "/" (if f (path-escape (hash-ref f 'lower_name)) "")) "shasum" (if b (hash-ref b 'hash_sha1) ""))
                                        "source" (if seen? (vector "url" (string-append (app-url) (path-escape (hash-ref r 'owner_name)) "/" (path-escape (hash-ref r 'name))) "type" "git" "reference" version) (vector "url" "" "type" "" "reference" ""))]))))
                          l))))))
(def (composer-search at)
  (let* ((rq (place-rq at)) (n (lambda (k) (let (n (string->number (query rq k))) (if (and (fixnum? n) (> n 0)) n 0)))) (page (max 1 (n "page"))) (asked (n "per_page")) (size (if (zero? asked) 30 (min asked 50))) (q (string-trim (query rq "q"))) (type (string-trim (query rq "type")))
         (condition (string-append " FROM package_version JOIN package ON package.id = package_version.package_id WHERE package_version.id IN (SELECT max(package_version.id)" version-from "AND package.owner_id = ? AND package.type = 'composer' AND package.lower_name LIKE ? ESCAPE '\\'"
                      (if (string=? type "") "" " AND package_version.id IN (SELECT ref_id FROM package_property WHERE ref_type = 0 AND name = 'composer.type' AND value = ?)") " GROUP BY package_version.package_id)"))
         (given (append [(id-of (place-owner at)) (string-append "%" (like-text (string-downcase q)) "%")] (if (string=? type "") [] [type])))
         (l (apply rows (string-append "SELECT package_version.*" condition " ORDER BY package_version.created_unix DESC, package_version.id DESC LIMIT ? OFFSET ?") (append given [size (* size (- page 1))]))) (total (apply value (string-append "SELECT count(*)" condition) given)))
    (as-json 200
      (without-empty 'always "total" total 'always "results" (map (lambda (v) (vector "name" (hash-ref (package-by-id (hash-ref v 'package_id)) 'name) "description" (get-text (metadata v) "description") "downloads" (or (hash-ref v 'download_count) 0))) l)
        "next" (if (= (length l) size) (string-append (registry-address at) "/search.json?page=" (number->string (+ page 1)) (if (zero? asked) "" (string-append "&per_page=" (number->string asked))) "&q=" (query-escape q) "&type=" (query-escape type)) "")))))
(define-registry! "composer" composer-fault
  (lambda (at method rest)
    (if (equal? method "GET")
      (match rest
        (["packages.json"] (let (a (registry-address at)) (as-json 200 (vector "search" (string-append a "/search.json?q=%query%&type=%type%") "metadata-url" (string-append a "/p2/%package%.json") "list" (string-append a "/list.json")))))
        (["search.json"] (composer-search at))
        (["list.json"] (as-json 200 (vector "packageNames" (map (cut hash-ref <> 'name) (rows "SELECT name FROM package WHERE owner_id = ? AND type = 'composer' AND is_internal = 0 ORDER BY id" (id-of (place-owner at)))))))
        (["p2" vendor file] (let (m (rx-find "^(.+?)(?:~dev)?\\.json$" file)) (and m (composer-page at vendor (cadr m)))))
        (["files" name version file] (give-named at name version file)) (else #f))
      (and (null? rest) (equal? method "PUT")
           (begin
             (may-write! at)
             (with-body at
               (lambda (t path)
                 (let-values (((name version type about) (from-archive (lambda () (read-composer path)))))
                   (let (version (if (string=? version "") (let (v (read-version (string-trim (query (place-rq at) "version")) #f)) (if v (version-text v) (loses! 400 "package version is invalid"))) version))
                     (keep-package! at name version t (string-downcase (string-append (text-subst name "/" "-") "." version ".zip")) semver?: #t metadata: (go-json about) version-properties: [(cons "composer.type" type)]) (bare 201))))))))))

;;; Maven: <group>/<artifact>/<version>/<file>, its digests beside it, and maven-metadata.xml

(def digests '((".md5" . hash_md5) (".sha1" . hash_sha1) (".sha256" . hash_sha256) (".sha512" . hash_sha512)))
(def (ending s) (let (i (string-rindex s #\.)) (if i (substring s i (string-length s)) "")))
(def (cut-ending s) (substring s 0 (- (string-length s) (string-length (ending s)))))
(def (maven-place rest)                     ; => (values group artifact version file whole?), whole?: the list of versions itself
  (def (no!) (loses! 400 "request parameters are invalid"))
  (when (null? rest) (no!))
  (let* ((l (reverse rest)) (file (car l)) (about? (or (string=? file "maven-metadata.xml") (and (assoc (ending file) digests) (string=? (cut-ending file) "maven-metadata.xml")))) (l (cdr l)) (_ (when (null? l) (no!)))
         (whole? (and about? (not (string-suffix? "-SNAPSHOT" (car l))))) (version (if whole? "" (car l))) (l (if whole? l (cdr l))) (_ (when (< (length l) 2) (no!))) (artifact (car l)) (group (joined (reverse (cdr l)) ".")))
    (when (or (string=? file "") (ormap (lambda (s) (rx-find "[\\\\/:\"<>|?*]" s)) [version artifact group])) (no!))
    (values group artifact version file whole? about?)))
(def (versions-xml at name)
  (let* ((l (reverse (named-versions at name))) (l (list-sort (lambda (a b) (< (hash-ref a 'created_unix) (hash-ref b 'created_unix))) l)) (texts (map (cut hash-ref <> 'version) l)) (released (filter (lambda (s) (not (string-suffix? "-SNAPSHOT" s))) texts)) (m (metadata (last l))))
    (def (tag k s) (string-append "<" k ">" (markup-text s) "</" k ">"))
    (def (or-named s part) (if (string=? s "") (part (string-split name #\:)) s)) ; no pom told them
    (string-append "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<metadata>" (tag "groupId" (or-named (get-text m "group_id") car)) (tag "artifactId" (or-named (get-text m "artifact_id") last)) "<versioning>" (if (null? released) "" (tag "release" (last released))) (tag "latest" (last texts)) "<versions>" (string-concatenate (map (cut tag "version" <>) texts)) "</versions></versioning></metadata>")))
(def (digest-of kind bytes) (hex-encode (let (d (case kind ((hash_md5) (Digest::md5)) ((hash_sha1) (Digest::sha1)) ((hash_sha256) (Digest::sha256)) (else (Digest::sha512)))) (digest-update! d bytes 0 (u8vector-length bytes)) (digest-final! d))))
(def (give-maven at rest)
  (let*-values (((group artifact version file whole? _) (maven-place rest)) ((name) (string-append group ":" artifact)) ((sum) (assoc (string-downcase (ending file)) digests)))
    (if whole?
      (let* ((x (versions-xml at name)) (b (string->utf8 x))) (if sum (plain-text 200 (digest-of (cdr sum) b)) (make-answer 200 '(("Content-Type" . "text/xml") ("X-Content-Type-Options" . "nosniff")) b)))
      (let* ((v (or (version-named (place-owner at) "maven" name version) (gone!))) (f (or (row "SELECT * FROM package_file WHERE version_id = ? AND name = ?" (id-of v) (if sum (cut-ending file) file)) (gone! "package file"))))
        (cond (sum (plain-text 200 (hash-ref (or (blob-by-id (hash-ref f 'blob_id)) (gone! "package file")) (cdr sum)))) (else (give at f (cond ((string=? (ending file) ".jar") "application/java-archive") ((string=? (ending file) ".pom") "text/xml") (else "application/octet-stream")))))))))
(def (inside e name) (filter (lambda (c) (and (XMLElement? c) (string=? (XMLName-local (XMLElement-name c)) name))) (XMLElement-children e)))
(def (element-text e) (string-trim (string-concatenate (map (lambda (c) (cond ((XMLText? c) (XMLText-data c)) ((XMLCData? c) (XMLCData-data c)) (else ""))) (XMLElement-children e)))))
(def (text-in e name) (let (l (inside e name)) (if (null? l) "" (element-text (last l)))))
(def (read-pom bytes)
  (let* ((doc (with-catch (lambda (_) (loses! 400 "the POM can't be read")) (lambda () (read-xml bytes)))) (root (XMLDocument-root doc)) (group (let (g (text-in root "groupId")) (if (string=? g "") (let (p (inside root "parent")) (if (null? p) "" (text-in (car p) "groupId"))) g))) (below (lambda (many one) (append-lists* (map (cut inside <> one) (inside root many))))))
    (unless (string=? (XMLName-local (XMLElement-name root)) "project") (loses! 400 "expected element type <project>"))
    (when (string=? group "") (loses! 400 "group ID is missing"))
    (without-empty "group_id" group "artifact_id" (text-in root "artifactId") "name" (text-in root "name") "description" (text-in root "description") "project_url" (web-link (text-in root "url")) "licenses" (filter (lambda (s) (not (string=? s ""))) (map (cut text-in <> "name") (below "licenses" "license")))
      "dependencies" (map (lambda (d) (without-empty "group_id" (text-in d "groupId") "artifact_id" (text-in d "artifactId") "version" (text-in d "version"))) (below "dependencies" "dependency")))))
(def (keep-maven at rest)
  (let*-values (((group artifact version file whole? about?) (maven-place rest)) ((name) (string-append group ":" artifact)) ((sum) (assoc (ending file) digests)))
    (cond
     (whole? (bare 200))                    ; Maven makes the list too: ours is made from what is there
     (sum
      (let* ((v (or (version-named (place-owner at) "maven" name version) (gone!))) (f (or (row "SELECT * FROM package_file WHERE version_id = ? AND name = ?" (id-of v) (cut-ending file)) (gone! "package file"))) (b (blob-by-id (hash-ref f 'blob_id))))
        (if (and b (equal? (name-text (whole-body at 1024)) (hash-ref b (cdr sum)))) (bare 200) (loses! 400 "hash mismatch"))))
     (else
      (when (string=? version "") (loses! 400 "request parameters are invalid"))
      (with-body at
        (lambda (t path)
          (let (about (and (string=? (ending file) ".pom") (if (> (taken-size t) 8388608) (loses! 400 "the POM is too big") (go-json (read-pom (taken-bytes t))))))
            (let-values (((v f) (keep-package! at name version t file lead?: (and about #t) metadata: (or about "null") again?: #t over?: about?)))
              (when about (run! "UPDATE package_version SET metadata_json = ? WHERE id = ?" about (id-of v))) (bare 201)))))))))
(define-registry! "maven" plain-text
  (lambda (at method rest)
    (cond ((member method '("GET" "HEAD")) (give-maven at rest)) ((equal? method "PUT") (may-write! at) (keep-maven at rest)) (else #f))))
