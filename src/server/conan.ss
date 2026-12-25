;;; conan.ss: Conan, for C and C++ (routers/api/packages/conan, models/packages/conan): recipes, and what was built of them, each with revisions;
;;; every file is by itself, its composite key says of which recipe and package it is. Who shows a name and a password gets a token for a day: the
;;; same as programs for images get, which reaches no further than what it was got with (container.ss).
(import "../text/lists" :std/net/http/server :std/string/misc "../text/patterns" :std/encoding/json "../template/value" "settings" "helpers" "db" "model" "web" "api" "packages" "registry" "registries" (only-in "container" image-token by-image-token)
        (only-in "more-registries" plain-name?) (only-in "unpack" name-text) (only-in "issue-write" id-of) (only-in "api-objects" time-of))

(def recipe-files '("conanfile.py" "conanmanifest.txt" "conan_sources.tgz" "conan_export.tgz"))
(def package-files '("conaninfo.txt" "conanmanifest.txt" "conan_package.tgz"))
(def (conan-json v) (make-answer 200 '(("Content-Type" . "application/json") ("X-Content-Type-Options" . "nosniff")) (string->utf8 (string-append (go-json v) "\n"))))
(def (conan-fault status words*) (make-answer status '(("Content-Type" . "application/json") ("X-Content-Type-Options" . "nosniff")) (string->utf8 (string-append (go-json (vector "message" words*)) "\n"))))
(define-caller! "conan"
  (lambda (rq) (let* ((h (string-trim (or (header rq "Authorization") ""))) (bearer? (and (> (string-length h) 7) (string-ci=? (substring h 0 7) "bearer ")))) (and bearer? (by-image-token rq (string-trim (substring h 7 (string-length h))))))))

;;; A recipe and a package

(defstruct recipe (name version user channel revision) final: #t) ; user and channel: both or neither, then ""
(defstruct built (recipe reference revision) final: #t)
(def (wrong-reference) (loses! 400 "could not validate one or more reference fields"))
(def (its-name? s) (and (rx-find "^[a-zA-Z0-9_][a-zA-Z0-9_+.\\-]{1,50}$" s) #t))
(def (its-revision? s) (and (rx-find "^[a-zA-Z0-9]{1,51}$" s) #t))
(def (recipe-of name version user channel (revision ""))
  (let ((user (if (string=? user "_") "" user)) (channel (if (string=? channel "_") "" channel)) (version (string-trim version)))
    (unless (and (eq? (string=? user "") (string=? channel "")) (its-name? name) (plain-name? version) (not (rx-find "[|\\s]" version)) (or (string=? user "") (and (its-name? user) (its-name? channel))) (or (string=? revision "") (its-revision? revision))) (wrong-reference))
    (make-recipe name version user channel revision)))
(def (built-of r reference (revision "")) (unless (and (its-revision? reference) (or (string=? revision "") (its-revision? revision))) (wrong-reference)) (make-built r reference revision))
(def (or-first s) (if (string=? s "") "0" s))
(def (at-revision r revision) (make-recipe (recipe-name r) (recipe-version r) (recipe-user r) (recipe-channel r) revision))
(def (recipe-key r) (string-append (recipe-user r) "|" (recipe-channel r) "|" (or-first (recipe-revision r))))
(def (key-of x) (if (recipe? x) (recipe-key x) (string-append (recipe-key (built-recipe x)) "|" (built-reference x) "|" (or-first (built-revision x)))))
(def (recipe-in x) (if (recipe? x) x (built-recipe x)))
(def (link-of at x)                         ; where the files of either lie
  (let* ((r (recipe-in x)) (or-none (lambda (s) (if (string=? s "") "_" s))))
    (string-append (registry-address at) "/v1/files/" (joined (map path-escape [(recipe-name r) (recipe-version r) (or-none (recipe-user r)) (or-none (recipe-channel r)) (or-first (recipe-revision r))]) "/")
      (if (recipe? x) "/recipe" (string-append "/package/" (built-reference x) "/" (or-first (built-revision x)))))))

;;; What there is, by what the files' properties say: (value . when), the newest first

(def (values-with at name r . given)        ; given: names and values that have to be there besides the recipe's user and channel
  (let loop ((l (cons* "conan.recipe.user" (recipe-user r) "conan.recipe.channel" (recipe-channel r) given)) (conditions "") (args []))
    (if (pair? l) (loop (cddr l) (string-append conditions " AND package_file.id IN (SELECT ref_id FROM package_property WHERE ref_type = 1 AND name = ? AND value = ?)") (append args [(car l) (cadr l)]))
      (map (lambda (x) (cons (hash-ref x 'value) (hash-ref x 'newest)))
           (apply rows (string-append "SELECT package_property.value, max(package_file.created_unix) AS newest FROM package_property JOIN package_file ON package_file.id = package_property.ref_id WHERE package_property.ref_type = 1 AND package_property.name = ? AND package_file.id IN (SELECT package_file.id FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = 'conan' AND package_version.is_internal = 0 AND package.lower_name = ? AND package_version.lower_version = ?"
                         conditions ") GROUP BY package_property.value ORDER BY max(package_file.created_unix) DESC, max(package_file.id) DESC")
             name (id-of (place-owner at)) (string-downcase (recipe-name r)) (string-downcase (recipe-version r)) args)))))
(def (recipe-revisions at r) (values-with at "conan.recipe.revision" r))
(def (packages-of at r) (values-with at "conan.package.reference" r "conan.recipe.revision" (recipe-revision r)))
(def (package-revisions at b) (values-with at "conan.package.revision" (built-recipe b) "conan.recipe.revision" (recipe-revision (built-recipe b)) "conan.package.reference" (built-reference b)))
(def (no-recipe) (loses! 404 "recipe reference does not exist")) (def (no-package) (loses! 404 "package reference does not exist"))
(def (own-version at r) (or (version-named (place-owner at) "conan" (recipe-name r) (recipe-version r)) (gone!)))
(def (files-at at x) (let (l (filter (lambda (f) (string=? (hash-ref f 'composite_key) (key-of x))) (files-of (own-version at (recipe-in x))))) (if (null? l) (loses! 404 "") l)))
(def (by-file at x value) (let (h (make-hash-table)) (for-each (lambda (f) (hash-put! h (string->symbol (hash-ref f 'name)) (value f))) (files-at at x)) (conan-json h)))
(def (revision-info x) (vector "revision" (car x) "time" (time-of (cdr x))))
(def (list-revisions l) (if (null? l) (no-recipe) (conan-json (vector "revisions" (map revision-info l)))))
(def (snapshot at x) (by-file at x (lambda (f) (let (b (blob-by-id (hash-ref f 'blob_id))) (if b (hash-ref b 'hash_md5) "")))))
(def (addresses at x) (let (base (link-of at x)) (by-file at x (lambda (f) (string-append base "/" (hash-ref f 'name))))))
(def (upload-addresses at x)
  (may-write! at)
  (let ((h (or (json-body at 1048576) (loses! 400 "invalid character"))) (base (link-of at x)) (out (make-hash-table)))
    (unless (hash-table? h) (loses! 400 "json: cannot unmarshal")) (hash-for-each (lambda (k _) (when (member k (if (recipe? x) recipe-files package-files)) (hash-put! out (string->symbol k) (string-append base "/" k)))) h) (conan-json out)))
(def (download at x file) (unless (member file (if (recipe? x) recipe-files package-files)) (loses! 400 "")) (let* ((r (recipe-in x)) (v (own-version at r))) (give at (or (file-named v file (key-of x)) (gone! "package file")))))

;;; What a recipe and a package say about themselves

(def (read-conanfile s)                     ; as Forgejo looks for them: lines like  license = "MIT"
  (let* ((l (string-split s #\newline)) (find-in (lambda (pattern) (let loop ((l l)) (cond ((null? l) "") ((rx-find pattern (car l)) => cadr) (else (loop (cdr l))))))) (said (lambda (name) (find-in (string-append "^\\s*(?i:" name ")\\s*=\\s*['\"(](.+)['\")]")))))
    (without-empty "author" (said "author") "license" (string-subst (string-subst (said "license") "'" "") "\"" "") "project_url" (web-link (said "homepage")) "repository_url" (web-link (said "url")) "description" (said "description")
      "keywords" (let (s (find-in "^\\s*(?i:topics)\\s*=\\s*\\((.+)\\)")) (map (lambda (m) (substring s (car (cadr m)) (cdr (cadr m)))) (rx-all "\\s*['\"](.+?)['\"]\\s*,?" s))))))
(def (read-conaninfo s)
  (let ((parts (make-hash-table)) (name #f))
    (for-each
     (lambda (line)
       (let (line (string-trim line))
         (cond ((string=? line "") (void)) ((and (string-prefix? "[" line) (string-suffix? "]" line)) (set! name (substring line 1 (max 1 (- (string-length line) 1)))) (hash-put! parts name []))
               (name (hash-put! parts name (cons line (hash-ref parts name)))) (else (loses! 400 "invalid conaninfo.txt")))))
     (string-split s #\newline))
    (let* ((lines (lambda (k) (reverse (or (hash-get parts k) [])))) (all (lambda (k) (let (l (lines k)) (if (null? l) (void) l))))
           (table (lambda (k make) (let (l (lines k)) (if (null? l) (void) (let (h (make-hash-table)) (for-each (lambda (s) (let (i (string-index s #\=)) (when (and i (> i 0) (< (+ i 1) (string-length s))) (hash-put! h (string->symbol (substring s 0 i)) (make (substring s (+ i 1) (string-length s))))))) l) h))))) (same (lambda (s) s)))
      (vector "settings" (table "settings" same) "full_settings" (table "full_settings" same) "requires" (all "requires") "full_requires" (all "full_requires") "options" (table "options" same) "full_options" (table "full_options" same)
        "recipe_hash" (let (l (lines "recipe_hash")) (if (null? l) "" (car l))) "environment" (table "env" (lambda (s) (if (and (string-prefix? "[" s) (string-suffix? "]" s)) (string-split s #\,) [s])))))))
(def (upload at x file)
  (let* ((r (recipe-in x)) (recipe-file? (recipe? x)) (_ (may-write! at)) (_ (unless (member file (if recipe-file? recipe-files package-files)) (loses! 400 ""))))
    (with-upload at
      (lambda (t)
        (let* ((first (lambda () (let (b (with-first (taken-path t) 1048576)) (string-subst (name-text b) "\x0;" "")))) (about (and (string=? file "conanfile.py") (go-json (read-conanfile (first))))) (info (and (string=? file "conaninfo.txt") (go-json (read-conaninfo (first))))))
          (let-values (((v _) (keep-package! at (recipe-name r) (recipe-version r) t file lead?: (and about #t) again?: #t over?: #t metadata: (or about "null") key: (key-of x)
                                file-properties: (append [(cons "conan.recipe.user" (recipe-user r)) (cons "conan.recipe.channel" (recipe-channel r)) (cons "conan.recipe.revision" (or-first (recipe-revision r)))]
                                                   (if recipe-file? [] [(cons "conan.package.reference" (built-reference x)) (cons "conan.package.revision" (or-first (built-revision x)))]) (if info [(cons "conan.package.info" info)] [])))))
            (when about (run! "UPDATE package_version SET metadata_json = ? WHERE id = ?" about (id-of v)))
            (bare 201)))))))
(def (with-first path n) (call-with-input-file path (lambda (p) (let* ((b (make-u8vector n)) (got (read-subu8vector b 0 n p n))) (subu8vector b 0 got)))))

;;; Taking away: all files of a recipe or package; of one revision, or of all when `all?`

(def (forget! at r all-recipes? reference revision) ; reference: #f for the recipe with all its packages; revision: #f for all
  (let* ((v (own-version at r)) (user (recipe-user r)) (channel (recipe-channel r))
         (l (filter (lambda (f) (with ([u c . more] (string-split* (hash-ref f 'composite_key))) (and (string=? u user) (string=? c channel) (pair? more) (or all-recipes? (string=? (car more) (or-first (recipe-revision r)))) (or (not reference) (and (= 3 (length more)) (string=? (cadr more) reference) (or (not revision) (string=? (caddr more) revision)))))))
                    (files-of v))))
    (when (null? l) (no-package)) (for-each (cut remove-file! (place-user at) (place-owner at) v <>) l)))
(def (string-split* s) (let loop ((i 0) (from 0) (out [])) (cond ((= i (string-length s)) (reverse (cons (substring s from i) out))) ((char=? (string-ref s i) #\|) (loop (+ i 1) (+ i 1) (cons (substring s from i) out))) (else (loop (+ i 1) from out)))))
(def (forget-packages! at r)                ; v1: those of `package_ids`, or all, in every revision of the recipe
  (may-write! at)
  (let* ((h (or (json-body at 1048576) (loses! 400 "invalid character"))) (ids (get-texts h "package_ids")))
    (for-each (lambda (id) (unless (its-revision? id) (wrong-reference))) ids)
    (for-each (lambda (x) (let (r (at-revision r (car x))) (for-each (lambda (id) (forget! at r #t id #f)) (filter (lambda (id) (pair? (package-revisions at (make-built r id "")))) (if (null? ids) (map car (packages-of at r)) ids))))) (recipe-revisions at r)) (bare 200)))

;;; Looking for something

(def (search-recipes at q)
  (let* ((parts (split-words q)) (part (lambda (i) (let (s (if (> (length parts) i) (list-ref parts i) "")) (if (string=? s "*") "" s)))) (like (lambda (s) (string-subst (string-subst (string-subst (string-subst s "\\" "\\\\") "%" "\\%") "_" "\\_") "*" "%")))
         (condition (lambda (column s) (if (string=? s "") ["" ] [(string-append " AND " column " LIKE ? ESCAPE '\\'") (like (string-downcase s))])))
         (property (lambda (name s) (if (string=? s "") [""] [" AND package_file.id IN (SELECT ref_id FROM package_property WHERE ref_type = 1 AND name = ? AND value LIKE ? ESCAPE '\\')" name (like s)])))
         (all [(condition "package.lower_name" (part 0)) (condition "package_version.lower_version" (part 1)) (property "conan.recipe.user" (part 2)) (property "conan.recipe.channel" (part 3))]) (found (make-hash-table)))
    (for-each (lambda (x) (with ([user channel . _] (string-split* (hash-ref x 'composite_key))) (hash-put! found (string-append (hash-ref x 'name) "/" (hash-ref x 'version) (if (or (string=? user "") (string=? channel "")) "" (string-append "@" user "/" channel))) #t)))
              (apply rows (string-append "SELECT package.name, package_version.version, package_file.composite_key FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package_file.is_lead = 1 AND package.type = 'conan' AND package.owner_id = ? AND package_version.is_internal = 0" (string-concatenate (map car all)) " ORDER BY package_file.id")
                (id-of (place-owner at)) (append-all (map cdr all))))
    (conan-json (vector "results" (list-sort string<? (hash-keys found))))))
(def (split-words q) (string-split (string-subst (string-trim q) "@" "/") #\/))
(def (search-packages at r all?)            ; what was built, each by its newest revision
  (let* ((revisions (recipe-revisions at r)) (_ (when (null? revisions) (if (and (not all?) (string=? (recipe-revision r) "")) (no-recipe) (loses! 404 "")))) (l (cond (all? (map car revisions)) ((string=? (recipe-revision r) "") [(caar revisions)]) (else [(recipe-revision r)]))) (out (make-hash-table)))
    (for-each
     (lambda (revision)
       (let (r (at-revision r revision))
         (for-each
          (lambda (x)
            (let (id (string->symbol (car x)))
              (unless (hash-get out id)
                (let* ((last (package-revisions at (make-built r (car x) ""))) (_ (when (null? last) (no-package))) (info (values-with at "conan.package.info" r "conan.recipe.revision" revision "conan.package.reference" (car x) "conan.package.revision" (caar last))))
                  (when (null? info) (no-package))
                  (hash-put! out id (as-go* (string->json (caar info) (JSONReadOptions object-as-hash: #t))))))))
          (packages-of at r))))
     l)
    (conan-json out)))
(def info-fields '("settings" "full_settings" "requires" "full_requires" "options" "full_options" "recipe_hash" "environment"))
(def (as-go* h) (list->vector (append-all (map (lambda (k) [k (let (v (if (hash-table? h) (hash-get h k) #f)) (if (not v) (if (string=? k "recipe_hash") "" (void)) (as-go v)))]) info-fields))))

;;; The addresses

(define-registry! "conan" conan-fault
  (lambda (at method rest)
    (def get? (equal? method "GET")) (def put? (equal? method "PUT")) (def post? (equal? method "POST")) (def delete? (equal? method "DELETE"))
    (def (gone-now!) (bare 200))
    (match rest
      ([(or "v1" "v2") "ping"] (and get? (bare 200 '("X-Conan-Server-Capabilities" . "revisions"))))
      ([(or "v1" "v2") "users" "authenticate"] (and get? (if (place-user at) (plain-text 200 (image-token (place-rq at) (place-call at))) (loses! 400 ""))))
      ([(or "v1" "v2") "users" "check_credentials"] (and get? (bare (if (place-user at) 200 401))))
      ([(or "v1" "v2") "conans" "search"] (and get? (search-recipes at (query (place-rq at) "q"))))
      (["v1" "conans" name version user channel . more]
       (let (r (recipe-of name version user channel))
         (match more
           ([] (cond (get? (snapshot at r)) (delete? (may-write! at) (forget! at r #t #f #f) (gone-now!)) (else #f)))
           (["search"] (and get? (search-packages at r #t)))
           ([(or "digest" "download_urls")] (and get? (addresses at r)))
           (["upload_urls"] (and post? (upload-addresses at r)))
           (["packages" "delete"] (and post? (forget-packages! at r)))
           (["packages" id] (and get? (snapshot at (built-of r id))))
           (["packages" id (or "digest" "download_urls")] (and get? (addresses at (built-of r id))))
           (["packages" id "upload_urls"] (and post? (upload-addresses at (built-of r id))))
           (else #f))))
      (["v1" "files" name version user channel revision . more]
       (let (r (recipe-of name version user channel revision))
         (match more
           (["recipe" file] (cond (get? (download at r file)) (put? (upload at r file)) (else #f)))
           (["package" id revision file] (let (b (built-of r id revision)) (cond (get? (download at b file)) (put? (upload at b file)) (else #f))))
           (else #f))))
      (["v2" "conans" name version user channel . more]
       (def (r (revision "")) (recipe-of name version user channel revision))
       (def (forget-all-packages! r) (may-write! at) (let (l (packages-of at r)) (when (null? l) (no-package)) (for-each (lambda (x) (forget! at r #f (car x) #f)) l)) (gone-now!))
       (match more
         ([] (and delete? (begin (may-write! at) (forget! at (r) #t #f #f) (gone-now!))))
         (["search"] (and get? (search-packages at (r) #f)))
         (["latest"] (and get? (let (l (recipe-revisions at (r))) (if (null? l) (no-recipe) (conan-json (revision-info (car l)))))))
         (["revisions"] (and get? (list-revisions (recipe-revisions at (r)))))
         (["revisions" revision] (and delete? (begin (may-write! at) (forget! at (r revision) #f #f #f) (gone-now!))))
         (["revisions" revision "search"] (and get? (search-packages at (r revision) #f)))
         (["revisions" revision "files"] (and get? (list-files at (r revision))))
         (["revisions" revision "files" file] (cond (get? (download at (r revision) file)) (put? (upload at (r revision) file)) (else #f)))
         (["revisions" revision "packages"] (and delete? (forget-all-packages! (r revision))))
         (["revisions" revision "packages" id] (and delete? (begin (may-write! at) (built-of (r revision) id) (forget! at (r revision) #f id #f) (gone-now!))))
         (["revisions" revision "packages" id "latest"] (and get? (let (l (package-revisions at (built-of (r revision) id))) (if (null? l) (no-package) (conan-json (revision-info (car l)))))))
         (["revisions" revision "packages" id "revisions"] (and get? (list-revisions (package-revisions at (built-of (r revision) id)))))
         (["revisions" revision "packages" id "revisions" own] (and delete? (begin (may-write! at) (built-of (r revision) id own) (forget! at (r revision) #f id own) (gone-now!))))
         (["revisions" revision "packages" id "revisions" own "files"] (and get? (list-files at (built-of (r revision) id own))))
         (["revisions" revision "packages" id "revisions" own "files" file] (let (b (built-of (r revision) id own)) (cond (get? (download at b file)) (put? (upload at b file)) (else #f))))
         (else #f)))
      (else #f))))
(def (list-files at x) (let (h (make-hash-table)) (for-each (lambda (f) (hash-put! h (string->symbol (hash-ref f 'name)) (void))) (files-at at x)) (conan-json (vector "files" h))))
