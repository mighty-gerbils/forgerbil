;;; nuget.ss: packages for .NET (routers/api/packages/nuget), in both of the forms its programs ask: Atom feeds (v2) and JSON (v3), and their symbols.
;;; What a .nuspec says comes from somebody else, as in registries.ss.
(import "../text/lists" :std/net/http/server :std/string/misc "../text/patterns" :std/encoding/json :std/text/markup/xml/node :std/text/markup/xml/reader
        "../template/value" "settings" "helpers" "db" "model" "web" "packages" "registry" "registries" (only-in "more-registries" plain-name?) "unpack" (only-in "issue-write" id-of) (only-in "api-objects" time-of))
(export debug-id)

(def (fault* status words*) (as-json status (vector "Message" words*)))
(def (base at) (registry-address at))

;;; Reading a package

(def (raw-text e) (string-concatenate (map (lambda (c) (cond ((XMLText? c) (XMLText-data c)) ((XMLCData? c) (XMLCData-data c)) (else ""))) (XMLElement-children e))))
(def (field e name) (let (l (inside e name)) (if (null? l) "" (raw-text (last l)))))
(def (attribute e name) (let (a (find (lambda (a) (string=? (XMLName-local (XMLAttribute-name a)) name)) (XMLElement-attributes e))) (if a (XMLAttribute-value a) "")))
(def (truth s) (cond ((member (string-trim s) '("true" "True" "TRUE" "1")) #t) ((member (string-trim s) '("" "false" "False" "FALSE" "0")) #f) (else (loses! 400 "the nuspec file can't be read"))))
(def (dependencies e)
  (filter-map (lambda (d) (let ((id (attribute d "id")) (version (attribute d "version"))) (and (not (string=? id "")) (not (string=? version "")) (vector "id" id "version" version)))) (inside e "dependency")))
(def (normal-version v)
  (let* ((l (car v)) (more (if (> (length l) 3) (list-ref l 3) 0))) (string-append (joined (map number->string [(car l) (cadr l) (caddr l)]) ".") (if (> more 0) (string-append "." (number->string more)) "") (if (string=? (cadr v) "") "" (string-append "-" (cadr v))))))
;; the feed writes the framework beside each dependency: long times many would be more than there is room for
(def most-framework 100) (def most-dependencies 5000)
(def (read-nuspec path)                     ; => name version symbols? metadata its-bytes
  (let* ((entries (from-archive (lambda () (zip-entries path)))) (z (or (find (lambda (z) (and (not (string-index (zipped-name z) #\/)) (string-suffix? ".nuspec" (string-downcase (zipped-name z))))) entries) (loses! 400 "Nuspec file is missing"))))
    (when (> (zipped-size z) 3145728) (loses! 400 "Nuspec file is too large"))
    (let* ((bytes (from-archive (lambda () (zip-file path z 3145728)))) (root (XMLDocument-root (with-catch (lambda (_) (loses! 400 "the nuspec file can't be read")) (lambda () (read-xml bytes)))))
           (m (let (l (inside root "metadata")) (if (null? l) (loses! 400 "Nuspec file contains an invalid id") (last l)))) (of (cut field m <>)) (name (of "id")) (v (read-version (of "version") #t)) (deps (make-hash-table)) (readme (of "readme"))
           (symbols? (ormap (lambda (l) (ormap (lambda (t) (string=? (attribute t "name") "SymbolsPackage")) (inside l "packageType"))) (inside m "packageTypes"))))
      (unless (and (rx-find "^\\w+(?:[.\\-]\\w+)*$" name) (<= (string-length name) 200)) (loses! 400 "Nuspec file contains an invalid id"))
      (unless v (loses! 400 "Nuspec file contains an invalid version"))
      (for-each
       (lambda (d)
         (when (pair? (inside d "dependency")) (hash-put! deps '|| (dependencies d)))
         (for-each (lambda (g) (let ((l (dependencies g)) (framework (attribute g "targetFramework"))) (when (> (string-length framework) most-framework) (loses! 400 "Nuspec file contains an invalid target framework")) (when (pair? l) (hash-put! deps (string->symbol framework) l)))) (inside d "group")))
       (inside m "dependencies"))
      (when (> (hash-fold (lambda (_ l n) (+ n (length l))) 0 deps) most-dependencies) (loses! 400 "Nuspec file contains too many dependencies"))
      [name (normal-version v) symbols?
       (without-empty "title" (of "title") "language" (of "language") "description" (of "description") "release_notes" (of "releaseNotes")
         "readme" (let (z (and (not (string=? readme "")) (find (lambda (z) (string=? (zipped-name z) readme)) entries))) (if z (text-subst (name-text (from-archive (lambda () (zip-file path z 1048576 cut?: #t)))) "\x0;" "") ""))
         "authors" (of "authors") "owners" (of "owners") "copyright" (of "copyright") "project_url" (web-link (of "projectUrl")) "repository_url" (let (l (inside m "repository")) (if (null? l) "" (web-link (attribute (last l) "url")))) "license_url" (of "licenseUrl") "icon_url" (of "iconUrl")
         "min_client_version" (attribute m "minClientVersion") "tags" (of "tags") "development_dependency" (truth (of "developmentDependency")) 'always "require_license_acceptance" (truth (of "requireLicenseAcceptance")) "dependencies" deps)
       bytes])))

;; a portable PDB's id, as those who look for it say it: https://github.com/dotnet/runtime/blob/main/docs/design/specs/PortablePdb-Metadata.md
(def (debug-id b)
  (def size (u8vector-length b)) (def (wrong) (loses! 400 "missing PDB stream"))
  (def (number at n) (if (<= 0 at (- size n)) (little b at n) (wrong)))
  (def (hex at n) (let (s (number->string (number at n) 16)) (string-append (make-string (- (* 2 n) (string-length s)) #\0) s)))
  (unless (= (number 0 4) #x424A5342) (loses! 400 "invalid Portable PDB magic number"))
  (let* ((after (+ 16 (number 12 4) 2)) (count (number after 2)))
    (let loop ((i 0) (at (+ after 2)))
      (if (or (>= i count) (> i 100)) (wrong)
        (let* ((offset (number at 4)) (end (let find ((k (+ at 8))) (cond ((>= k size) (wrong)) ((zero? (u8vector-ref b k)) k) (else (find (+ k 1)))))) (name (name-text (subu8vector b (+ at 8) end))))
          (if (string=? name "#Pdb") (string-concatenate (cons* (hex offset 4) (hex (+ offset 4) 2) (hex (+ offset 6) 2) (map (lambda (k) (hex (+ offset 8 k) 1)) (iota 8))))
            (loop (+ i 1) (+ at 8 (* 4 (quotient (+ 4 (- end at 8)) 4))))))))))
(def (read-symbols path)                    ; => (name id . where it is in there) …; one after the other, for they may be large
  (from-archive
   (lambda ()
     (let loop ((l (zip-entries path)) (left 268435456) (out []))
       (if (null? l) (if (null? out) (loses! 400 "package does not contain PDB files") (reverse out))
         (let* ((name (zipped-name (car l))) (file (let (i (string-rindex name #\/)) (if i (substring name (+ i 1) (string-length name)) name))) (kind (let (i (string-rindex file #\.)) (if i (string-downcase (substring file i (string-length file))) ""))))
           (cond ((or (string-suffix? "/" name) (member kind '(".nuspec" ".xml" ".psmdcp" ".rels" ".p7s"))) (loop (cdr l) left out))
                 ((and (string=? kind ".pdb") (plain-name? file)) (let (b (zip-file path (car l) (min left 134217728))) (loop (cdr l) (- left (u8vector-length b)) (cons (cons* file (debug-id b) (car l)) out))))
                 (else (loses! 400 "package contains invalid files")))))))))

;; a file beside those of a version that is there already
(def (add! at v t name key properties*)
  (changing-packages
   (lambda ()
     (unless (version-by-id (id-of v)) (gone!))
     (check-size! (place-user at) (place-owner at) "nuget" (taken-size t)) (add-file! v (keep-blob! t) name #f properties* key))))
(def (upload! at)
  (may-write! at)
  (with-chart at
    (lambda (t path)
      (with ([name version symbols? m bytes] (read-nuspec path))
        (when symbols? (loses! 400 "unexpected package type"))
        (let-values (((v _) (keep-package! at name version t (string-downcase (string-append name "." version ".nupkg")) semver?: #t metadata: (go-json m))))
          (with-taken (lambda (take) (take bytes (u8vector-length bytes))) #f (lambda (t) (add! at v t (string-append (string-downcase name) ".nuspec") "" []))))
        (bare 201)))))
(def (upload-symbols! at)
  (may-write! at)
  (with-chart at
    (lambda (t path)
      (with ([name version symbols? _ _] (read-nuspec path))
        (unless symbols? (loses! 400 "unexpected package type"))
        (let ((l (read-symbols path)) (v (or (version-named (place-owner at) "nuget" name version) (gone!))))
          ;; each is written aside before the first is kept: that moves the package itself away from path, or sends it to S3
          (let unpack ((left l) (ready []))
            (if (pair? left)
              (with-taken (lambda (take) (let (b (zip-file path (cddr (car left)) 134217728)) (take b (u8vector-length b)))) #f (lambda (t) (unpack (cdr left) (cons (cons (car left) t) ready))))
              (begin
                (add! at v t (string-downcase (string-append name "." version ".snupkg")) "" [])
                (for-each (lambda (p) (with ([file id . _] (car p)) (add! at v (cdr p) (string-downcase file) id [(cons "nuget.symbol.id" id)]))) (reverse ready)))))
          (bare 201))))))

;;; Finding

(def (paged at skip take)                   ; as numbers, within limits
  (let* ((n (lambda (k) (let (n (string->number (string-trim (query (place-rq at) k)))) (if (and (fixnum? n) (> n 0)) n 0)))) (t (n take))) (values (n skip) (if (zero? t) 30 (min t 50)))))
(def from-nuget " FROM package_version JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = 'nuget' AND package_version.is_internal = 0")
(def (find-versions at name exact? latest? skip take) ; => (values rows total)
  (let ((condition (string-append from-nuget (cond ((string=? name "") "") (exact? " AND package.lower_name = ?") (else " AND package.lower_name LIKE ? ESCAPE '\\'"))
                     (if latest? " AND package_version.id IN (SELECT max(id) FROM package_version WHERE is_internal = 0 GROUP BY package_id)" "")))
        (args (cons (id-of (place-owner at)) (cond ((string=? name "") []) (exact? [(string-downcase name)]) (else [(string-append "%" (like-text (string-downcase name)) "%")])))))
    (values (apply rows (string-append "SELECT package_version.*" condition " ORDER BY package_version.created_unix DESC, package_version.id DESC LIMIT ? OFFSET ?") (append args [take skip])) (apply value (string-append "SELECT count(*)" condition) args))))
(def (unquoted s) (let* ((s (string-trim s)) (n (string-length s))) (let loop ((a 0) (b n)) (cond ((and (< a b) (char=? (string-ref s a) #\')) (loop (+ a 1) b)) ((and (< a b) (char=? (string-ref s (- b 1)) #\')) (loop a (- b 1))) (else (substring s a b))))))
(def (wanted at)                            ; => (values name exact?)
  (let ((term (unquoted (query (place-rq at) "searchTerm"))) (filter* (query (place-rq at) "$filter")))
    (if (not (string=? term "")) (values term #f) (let (m (rx-find "'([^']+)'" filter*)) (if m (values (string-trim (cadr m)) (and (rx-find "\\s+eq\\s+'" filter*) #t)) (values "" #f))))))
(def (packages-wanted at)                   ; how many
  (let-values (((name exact?) (wanted at))) (let-values (((_ total) (find-versions at name exact? #t 0 1))) total)))
(def (the at name version) (or (version-named (place-owner at) "nuget" name version) (gone!)))
(def (all-of-it at name) (let (l (versions-named (place-owner at) "nuget" name)) (if (null? l) (loses! 404 "") l)))
(def (name-of v) (hash-ref (package-by-id (hash-ref v 'package_id)) 'name))

;;; v3

(def (index-of at name) (string-append (base at) "/registration/" name "/index.json"))
(def (leaf-of at name version) (string-append (base at) "/registration/" name "/" version ".json"))
(def (file-of at name version) (string-append (base at) "/package/" name "/" version "/" name "." version ".nupkg"))
(def (made v) (time-of (hash-ref v 'created_unix)))
(def (groups m) (let (h (hash-get m "dependencies")) (if (hash-table? h) (map (lambda (k) (cons k (filter hash-table? (let (l (hash-ref h k)) (if (vector? l) (vector->list l) (if (list? l) l [])))))) (list-sort string<? (hash-keys h))) [])))
(def (index-v3 at)
  (def (one path type) (vector "@id" (string-append (base at) path) "@type" type))
  (as-json 200 (vector "version" "3.0.0" "resources"
                 (append (map (cut one "/query" <>) '("SearchQueryService" "SearchQueryService/3.0.0-beta" "SearchQueryService/3.0.0-rc")) (map (cut one "/registration" <>) '("RegistrationsBaseUrl" "RegistrationsBaseUrl/3.0.0-beta" "RegistrationsBaseUrl/3.0.0-rc"))
                         [(one "/package" "PackageBaseAddress/3.0.0") (one "" "PackagePublish/2.0.0") (one "/symbolpackage" "SymbolPackagePublish/4.9.0")]))))
(def (entry-v3 at name v)
  (let* ((m (metadata v)) (version (hash-ref v 'version)) (leaf (leaf-of at name version)) (file (file-of at name version)))
    (vector "@id" leaf "packageContent" file "catalogEntry"
      (vector "@id" leaf "packageContent" file "id" name "version" version "description" (get-text m "description") "releaseNotes" (get-text m "release_notes") "authors" (get-text m "authors")
        "requireLicenseAcceptance" (eq? (hash-get m "require_license_acceptance") #t) "projectURL" (get-text m "project_url")
        "dependencyGroups" (map (lambda (g) (vector "targetFramework" (car g) "dependencies" (map (lambda (d) (vector "id" (get-text d "id") "range" (get-text d "version"))) (cdr g)))) (groups m))))))
(def (registration at asked)
  (let* ((l (in-order (all-of-it at asked))) (name (name-of (car l))) (index (index-of at name)))
    (as-json 200 (vector "@id" index "@type" ["catalog:CatalogRoot" "PackageRegistration" "catalog:Permalink"] "count" 1
                   "items" [(vector "@id" index "lower" (hash-ref (car l) 'version) "upper" (hash-ref (last l) 'version) "count" (length l) "items" (map (cut entry-v3 at name <>) l))]))))
(def (search-v3 at)
  (let-values (((skip take) (paged at "skip" "take")))
    (let* ((q (string-downcase (string-trim (query (place-rq at) "q")))) (condition (string-append " FROM package WHERE owner_id = ? AND type = 'nuget' AND is_internal = 0" (if (string=? q "") "" " AND lower_name LIKE ? ESCAPE '\\'"))) (args (cons (id-of (place-owner at)) (if (string=? q "") [] [(string-append "%" (like-text q) "%")])))
           (found (apply rows (string-append "SELECT *" condition " ORDER BY lower_name LIMIT ? OFFSET ?") (append args [take skip]))))
      (as-json 200
        (vector "totalHits" (apply value (string-append "SELECT count(*)" condition) args) "data"
          (filter-map
           (lambda (p)
             (let (l (in-order (versions-of p)))
               (and (pair? l)
                    (let* ((name (hash-ref p 'name)) (v (last l)) (m (metadata v)))
                      (vector "id" name "version" (hash-ref v 'version) "versions" (map (lambda (v) (vector "@id" (leaf-of at name (hash-ref v 'version)) "version" (hash-ref v 'version) "downloads" (hash-ref v 'download_count))) l)
                        "description" (get-text m "description") "authors" (get-text m "authors") "projectURL" (get-text m "project_url") "registration" (index-of at name))))))
           found))))))

;;; v2

(def (xml s) (make-answer 200 '(("Content-Type" . "application/atom+xml; charset=utf-8") ("X-Content-Type-Options" . "nosniff")) (string->utf8 (string-append "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" s))))
(def (plain-xml s) (text-subst (text-subst (text-subst (markup-text (rx-replace* "[\\x00-\\x08\\x0b\\x0c\\x0e-\\x1f]" s "\xfffd;")) "\t" "&#x9;") "\n" "&#xA;") "\r" "&#xD;"))
(def (tag name s . attributes) (string-append "<" name (string-concatenate (let loop ((l attributes)) (if (null? l) [] (cons* " " (car l) "=\"" (plain-xml (cadr l)) "\"" (loop (cddr l)))))) ">" s "</" name ">"))
(def (texted name s . attributes) (apply tag name (plain-xml s) attributes))
(def (index-v2 at)
  (xml (tag "service" (tag "workspace" (string-append (texted "atom:title" "Default" "type" "text") (tag "collection" (texted "atom:title" "Packages" "type" "text") "href" "Packages"))) "base" (base at) "xmlns" "http://www.w3.org/2007/app" "xmlns:atom" "http://www.w3.org/2005/Atom")))
(def feed-spaces '("xmlns:d" "http://schemas.microsoft.com/ado/2007/08/dataservices" "xmlns:m" "http://schemas.microsoft.com/ado/2007/08/dataservices/metadata"))
(def (entry at v alone?)
  (let* ((m (metadata v)) (name (name-of v)) (version (hash-ref v 'version)) (id (string-append (base at) "/Packages(Id='" name "',Version='" version "')")) (of (cut get-text m <>)) (count (number->string (hash-ref v 'download_count))) (time (made v)))
    (def (said k s) (if (string=? s "") "" (texted (string-append "d:" k) s))) (def (typed k type s) (texted (string-append "d:" k) s "type" (string-append "Edm." type))) (def (truth k f) (typed k "Boolean" (if (eq? (hash-get m f) #t) "true" "false")))
    (apply tag "entry"
      (string-append (texted "id" id) (tag "category" "" "term" "NuGetGallery.OData.V2FeedPackage" "scheme" "http://schemas.microsoft.com/ado/2007/08/dataservices/scheme") (tag "link" "" "rel" "self" "href" id) (tag "link" "" "rel" "edit" "href" id)
        (texted "title" name "type" "text") (texted "updated" time) (tag "author" (texted "name" (of "authors"))) (tag "summary" "")
        (tag "m:properties"
          (string-append (texted "d:Version" version) (texted "d:NormalizedVersion" version) (texted "d:Authors" (of "authors")) (said "Owners" (of "owners")) (said "Copyright" (of "copyright")) (said "Language" (of "language"))
            (texted "d:Dependencies" (joined (append-all (map (lambda (g) (map (lambda (d) (string-append (get-text d "id") ":" (get-text d "version") ":" (car g))) (cdr g))) (filter (lambda (g) (<= (string-length (car g)) most-framework)) (groups m)))) "|")) (texted "d:Description" (of "description"))
            (typed "VersionDownloadCount" "Int64" count) (typed "DownloadCount" "Int64" count) (typed "PackageSize" "Int64" (number->string (or (value "SELECT sum(package_blob.size) FROM package_file JOIN package_blob ON package_blob.id = package_file.blob_id WHERE package_file.version_id = ?" (id-of v)) 0)))
            (typed "Created" "DateTime" time) (typed "LastUpdated" "DateTime" time) (typed "Published" "DateTime" time) (said "ProjectUrl" (of "project_url")) (said "LicenseUrl" (of "license_url")) (said "IconUrl" (of "icon_url")) (said "ReleaseNotes" (of "release_notes"))
            (truth "RequireLicenseAcceptance" "require_license_acceptance") (truth "DevelopmentDependency" "development_dependency") (said "Title" (of "title")) (said "MinClientVersion" (of "min_client_version")) (said "Tags" (of "tags")) (said "Id" name)))
        "<content type=\"application/zip\" src=\"" (plain-xml (file-of at name version)) "\"/>")
      (if alone? (append '("xmlns" "http://www.w3.org/2005/Atom") feed-spaces ["xml:base" (base at)]) []))))
(def (feed at l total next)                 ; next: an address or #f
  (xml (apply tag "feed"
         (string-append (texted "id" "http://schemas.datacontract.org/2004/07/") (tag "title" "") (texted "updated" (time-of (current-seconds))) (tag "link" "" "rel" "self" "href" (base at)) (if next (tag "link" "" "rel" "next" "href" next) "")
           (string-concatenate (map (cut entry at <> #f) l)) (texted "m:count" (number->string total)))
         (append '("xmlns" "http://www.w3.org/2005/Atom") feed-spaces ["xml:base" (base at)]))))
(def (next-page at path skip take . given)  ; given: names and values, those that are empty left out
  (let (l (let loop ((l (append ["$skip" (number->string (+ skip take)) "$top" (number->string take)] given))) (cond ((null? l) []) ((string=? (cadr l) "") (loop (cddr l))) (else (cons (cons (car l) (cadr l)) (loop (cddr l)))))))
    (string-append (base at) "/" path "?" (joined (map (lambda (p) (string-append (query-escape (car p)) "=" (query-escape (cdr p)))) (list-sort (lambda (a b) (string<? (car a) (car b))) l)) "&"))))
(def (search-v2 at)
  (let-values (((skip take) (paged at "$skip" "$top")) ((name exact?) (wanted at)))
    (let-values (((l total) (find-versions at name exact? #t skip take)))
      (feed at l total (and (= (length l) take) (next-page at "Search()" skip take "searchTerm" (string-trim (query (place-rq at) "searchTerm")) "$filter" (string-trim (query (place-rq at) "$filter"))))))))
(def (versions-v2 at)
  (let-values (((skip take) (paged at "$skip" "$top")))
    (let (name (unquoted (query (place-rq at) "id")))
      (let-values (((l total) (find-versions at name #t #f skip take))) (feed at l total (and (= (length l) take) (next-page at "FindPackagesById()" skip take "id" name)))))))
(def (counted n) (plain-text 200 (number->string n)))
(def (what-is-here)                         ; $metadata
  (def edm "http://schemas.microsoft.com/ado/2006/04/edm")
  (def (property* name type nullable?) (tag "Property" "" "Name" name "Type" (string-append "Edm." type) "Nullable" (if nullable? "true" "false")))
  (def (import* name parameter) (tag "FunctionImport" (tag "Parameter" "" "Name" parameter "Type" "Edm.String") "Name" name "ReturnType" "Collection(NuGetGallery.OData.V2FeedPackage)" "EntitySet" "Packages"))
  (xml (tag "edmx:Edmx"
         (tag "edmx:DataServices"
           (string-append
             (tag "Schema"
               (tag "EntityType"
                 (string-append (tag "Key" (string-append (tag "PropertyRef" "" "Name" "Id") (tag "PropertyRef" "" "Name" "Version")))
                   (string-concatenate (map (lambda (p) (property* (car p) (cadr p) (pair? (cddr p))))
                                          '(("Id" "String") ("Version" "String") ("NormalizedVersion" "String" #t) ("Authors" "String" #t) ("Created" "DateTime") ("Dependencies" "String") ("Description" "String") ("DownloadCount" "Int64") ("LastUpdated" "DateTime") ("Published" "DateTime")
                                            ("PackageSize" "Int64") ("ProjectUrl" "String" #t) ("ReleaseNotes" "String" #t) ("RequireLicenseAcceptance" "Boolean") ("Title" "String" #t) ("VersionDownloadCount" "Int64")))))
                 "Name" "V2FeedPackage" "m:HasStream" "true")
               "xmlns" edm "Namespace" "NuGetGallery.OData")
             (tag "Schema"
               (tag "EntityContainer" (string-append (tag "EntitySet" "" "Name" "Packages" "EntityType" "NuGetGallery.OData.V2FeedPackage") (import* "Search" "searchTerm") (import* "FindPackagesById" "id")) "Name" "V2FeedContext" "m:IsDefaultEntityContainer" "true")
               "xmlns" edm "Namespace" "NuGetGallery"))
           "xmlns:m" "http://schemas.microsoft.com/ado/2007/08/dataservices/metadata" "m:DataServiceVersion" "2.0" "m:MaxDataServiceVersion" "2.0")
         "xmlns:edmx" "http://schemas.microsoft.com/ado/2007/06/edmx" "Version" "1.0")))

;; NuGet asks for these three without saying who it is
(define-open-ways! "nuget" (lambda (method rest) (and (equal? method "GET") (member rest '(() ("") ("index.json") ("$metadata"))) #t)))
(define-registry! "nuget" fault*
  (lambda (at method rest)
    (cond
     ((equal? method "GET")
      (match rest
        ((or [] [""]) (index-v2 at))
        (["index.json"] (index-v3 at))
        (["$metadata"] (what-is-here))
        (["query"] (search-v3 at))
        (["registration" name "index.json"] (registration at name))
        (["registration" name version]
         (let* ((v (the at name (if (string-suffix? ".json" version) (substring version 0 (- (string-length version) 5)) version))) (name (name-of v)) (version (hash-ref v 'version)))
           (as-json 200 (vector "@id" (leaf-of at name version) "@type" ["Package" "http://schema.nuget.org/catalog#Permalink"] "listed" #t "packageContent" (file-of at name version) "published" (made v) "registration" (index-of at name)))))
        (["package" name "index.json"] (as-json 200 (vector "versions" (map (cut hash-ref <> 'version) (all-of-it at name)))))
        (["package" name version file] (give-named at name version file))
        (["symbols" name id again]
         (let (m (rx-find "^([0-9a-fA-F]{32})[fF]{8}$" id))
           (cond ((not m) #f) ((not (string=? name again)) (loses! 400 ""))
                 (else
                  (let (l (rows "SELECT package_file.* FROM package_file JOIN package_version ON package_version.id = package_file.version_id JOIN package ON package.id = package_version.package_id WHERE package.owner_id = ? AND package.type = 'nuget' AND package_version.is_internal = 0 AND package_file.lower_name = ? AND package_file.composite_key = ?"
                             (id-of (place-owner at)) (string-downcase name) (string-downcase (cadr m))))
                    (if (= (length l) 1) (give at (car l)) (loses! 404 "")))))))
        ([(or "Packages()" "Search()")] (search-v2 at))
        ([(or "Packages()" "Search()") "$count"] (counted (packages-wanted at)))
        (["FindPackagesById()"] (versions-v2 at))
        (["FindPackagesById()" "$count"] (let-values (((_ total) (find-versions at (unquoted (query (place-rq at) "id")) #t #f 0 1))) (counted total)))
        ([one] (let (m (rx-find "^Packages\\(Id='([^']+)',Version='([^']+)'\\)$" one)) (and m (xml (entry at (the at (cadr m) (caddr m)) #t)))))
        (else #f)))
     ((equal? method "PUT") (match rest ((or [] [""]) (upload! at)) (["symbolpackage"] (upload-symbols! at)) (else #f)))
     ((equal? method "DELETE") (match rest ([name version] (may-write! at) (drop-version! at (the at name version)) (bare 204)) (else #f)))
     (else #f))))
