;;; package-rules.ss: packages as the templates see them, lists of them, and the rules for cleaning up in the settings of people and organisations
;;; (models/packages/descriptor.go, routers/web/shared/packages). A SECURITY BOUNDARY: the repository a package belongs to is only named to who
;;; may see it. Who may see the packages themselves, or change the rules, is asked by the callers.
(import "../text/lists" :std/string/misc "../text/patterns" :std/encoding/json
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" "page" "packages" (only-in "issues" like set-field!) (only-in "issue-forms" whole) (only-in "issue-write" id-of insert!))
(export #t)

;;; What the pages see

;; a word that has methods too, as Go's named strings: equal to its text
(def (type-object name) (let (t (or (assoc name package-types) (list name name "octicon-package"))) (new-object 'PackageType 'String name 'Word name 'Name (cadr t) 'SVGName (caddr t))))
(def all-types (delay (map (lambda (t) (type-object (car t))) package-types)))
(def ghost (hash (id -1) (name "Ghost") (lower_name "ghost") (full_name "") (type 0)))
;; type => struct => ((Field json-name . Go's type) …), data/package-fields.tsv; `*` is the struct of the whole
(def fields-known
  (delay
    (let (t (make-hash-table-string))
      (for-each (lambda (l) (match (string-split l #\tab) ([type struct name key go] (let (k (string-append type " " struct)) (hash-put! t k (append (hash-ref t k []) [(cons* name key go)])))) (else (void)))) (string-split (read-text (string-append (assets) "/data/package-fields.tsv")) #\newline))
      t)))
(def (after s n) (substring s n (string-length s)))
(def (go-value type go v)                   ; what JSON gave, or nothing, as the Go type would have it
  (let (v (if (void? v) #f v))
    (cond
     ((string-prefix? "*" go) (if v (go-value type (after go 1) v) (void)))
     ((string-prefix? "[]" go) (let (l (if (vector? v) (vector->list v) v)) (if (pair? l) (map (cut go-value type (after go 2) <>) l) [])))
     ((string-prefix? "map[string]" go) (let (t (make-hash-table)) (when (hash-table? v) (hash-for-each (lambda (k x) (hash-put! t (if (symbol? k) k (string->symbol k)) (go-value type (after go 11) x))) v)) t))
     ((string=? go "string") (if (string? v) v ""))
     ((string=? go "ImageType") (let (s (if (string? v) v "oci")) (new-object 'ImageType 'String s 'Word s 'Name (if (string=? s "helm") "Helm Chart" "OCI / Docker"))))
     ((string=? go "bool") (eq? v #t))
     ((member go '("int" "int64" "uint64")) (if (number? v) v 0))
     ((string=? go "any") (cond ((string? v) v) ((number? v) v) ((boolean? v) v) (else (go-json v))))
     (else (struct-object type go v)))))
(def (struct-object type struct v)
  (let (o (new-object (string->symbol struct)))
    (for-each (lambda (f) (set-field! o (string->symbol (car f)) (go-value type (cddr f) (and (hash-table? v) (hash-get v (cadr f)))))) (hash-ref (force fields-known) (string-append type " " struct) []))
    o))
(def (property-objects l) (map (lambda (p) (new-object 'PackageProperty 'Name (hash-ref p 'name) 'Value (hash-ref p 'value))) l))
(def (property-list l) (new-object 'PackagePropertyList 'GetByName (lambda (name) (let (p (find (lambda (p) (string=? (hash-ref p 'name) name)) l)) (if p (hash-ref p 'value) "")))))
(def (package-link owner p) (string-append "/" (path-escape (hash-ref owner 'name)) "/-/packages/" (hash-ref p 'type) "/" (path-escape (hash-ref p 'lower_name))))
(def (version-link owner p v) (string-append (package-link owner p) "/" (path-escape (hash-ref v 'lower_version))))
(def (package-object p) (new-object 'Package 'ID (id-of p) 'Type (type-object (hash-ref p 'type)) 'Name (hash-ref p 'name) 'LowerName (hash-ref p 'lower_name)))
(def (version-object v)
  (new-object 'PackageVersion 'ID (id-of v) 'Version (hash-ref v 'version) 'LowerVersion (hash-ref v 'lower_version) 'CreatedUnix (hash-ref v 'created_unix) 'DownloadCount (or (hash-ref v 'download_count) 0) 'LastDownloadUnix (or (hash-ref v 'last_download_unix) 0) 'TotalSize (or (hash-ref v 'total_size) 0)))
;; the repository, if who looks may see it
(def (repository-seen u p)
  (let* ((id (or (hash-ref p 'repo_id) 0)) (r (and (> id 0) (repo-by-id id))) (owner (and r (user-by-id (hash-ref r 'owner_id))))) (and owner (some-unit? (access-mode u owner r) 1) (cons r owner))))
(def (descriptor u owner p v files?)        ; as far as a list needs it, or the whole
  (let* ((r (repository-seen u p)) (files (if files? (files-of v) [])) (blobs (map (lambda (f) (blob-by-id (hash-ref f 'blob_id))) files)))
    (values
     (new-object 'PackageDescriptor 'Package (package-object p) 'Owner (user-object owner) 'Repository (if r (repo-object (car r) (cdr r) (repo-units (car r))) (void)) 'Version (version-object v) 'Creator (user-object (or (user-by-id (or (hash-ref v 'creator_id) 0)) ghost))
       'PackageWebLink (package-link owner p) 'VersionWebLink (version-link owner p v) 'PackageProperties (if files? (property-list (properties of-package (id-of p))) (void)) 'VersionProperties (if files? (property-objects (properties of-version (id-of v))) [])
       'CalculateBlobSize (lambda _ (if files? (sum-of (map (lambda (b) (if b (hash-ref b 'size) 0)) blobs)) (or (hash-ref v 'total_size) 0)))
       'Metadata (if files? (struct-object (hash-ref p 'type) "*" (metadata v)) (void))
       'Files (filter-map (lambda (f b) (and b (new-object 'PackageFileDescriptor 'File (new-object 'PackageFile 'ID (id-of f) 'Name (hash-ref f 'name) 'LowerName (hash-ref f 'lower_name)) 'Blob (new-object 'PackageBlob 'Size (hash-ref b 'size)) 'Properties (property-list (properties of-file (id-of f)))))) files blobs))
     r)))
(def (owner-of p) (or (user-by-id (hash-ref p 'owner_id)) ghost))
(def (list-objects u l) (map (lambda (v) (let* ((p (package-by-id (hash-ref v 'package_id)))) (let-values (((o _) (descriptor u (owner-of p) p v #f))) o))) l))

;;; Lists

(def (page-size) (let (n (string->number (setting "ui.PACKAGES_PAGING_NUM" "20"))) (if (and n (> n 0)) n 20)))
(def (page-at rq) (max 1 (min (whole (query rq "page")) 1000000)))
(def orders '(("name_asc" . "package.name") ("name_desc" . "package.name DESC") ("version_asc" . "package_version.version") ("version_desc" . "package_version.version DESC") ("created_asc" . "package_version.created_unix") ("size_asc" . "package_version.total_size") ("size_desc" . "package_version.total_size DESC")))
(def (order-of sort) (string-append " ORDER BY " (let (o (assoc sort orders)) (if o (cdr o) "package_version.created_unix DESC"))))
;; conditions: (sql value …) …; latest?: of each package only its last version. => (values rows total)
(def (versions-found conditions latest? order size at)
  (let* ((where (string-concatenate (map (lambda (c) (string-append " AND " (car c))) conditions))) (given (append-lists (map cdr conditions)))
         (from (if latest? (string-append " FROM package_version JOIN package ON package.id = package_version.package_id WHERE package_version.id IN (SELECT max(package_version.id)" version-from where " GROUP BY package_version.package_id)") (string-append version-from where))))
    (values (apply rows (string-append "SELECT package_version.*" from order " LIMIT ? OFFSET ?") (append given [size (* size (- at 1))])) (apply value (string-append "SELECT count(*)" from) given))))
(def (append-lists l) (if (null? l) [] (append (car l) (append-lists (cdr l)))))
(def (named-like q type) (if (string=? q "") [] [["package.lower_name LIKE ? ESCAPE '\\'" (like (lower-name q type))]]))
(def (of-type type) (if (member type '("" "all")) [] [["package.type = ?" type]]))
(def (params . l) (let loop ((l l) (out [])) (if (null? l) (joined (reverse out) "&") (loop (cddr l) (cons (string-append (car l) "=" (query-escape (cadr l))) out)))))
(def (show-packages! rq conditions any?)     ; what package/shared/list needs
  (let ((q (string-trim (query rq "q"))) (type (string-trim (query rq "type"))) (at (page-at rq)) (u (rq-user rq)))
    (let*-values (((l total) (versions-found (append conditions (of-type type) (named-like q type)) #t (string-append (order-of "") ", package_version.id DESC") (page-size) at)) ((objects) (list-objects u l)))
      (put! rq 'Title (tr-text "packages.title") 'IsPackagesPage #t 'Query q 'PackageType type 'AvailableTypes (force all-types) 'HasPackages (and any? #t) 'PackageDescriptors objects 'Total total
        'RepositoryAccessMap (let (t (make-hash-table)) (for-each (lambda (o) (let (r (field o 'Repository [])) (unless (void? r) (hash-put! t (field r 'ID []) #t)))) objects) t)
        'Page (pagination total (page-size) at 5 (params "q" q "type" type))))))

;;; Rules for cleaning up. base: the address of the settings, name: where their templates are; f: what was sent or #f

(def (rule-object r)
  (new-object 'PackageCleanupRule 'ID (id-of r) 'Enabled (on? (hash-ref r 'enabled)) 'Type (type-object (hash-ref r 'type)) 'KeepCount (hash-ref r 'keep_count) 'KeepPattern (hash-ref r 'keep_pattern) 'KeepLastDownloadDays (hash-ref r 'keep_last_download_days)
    'RemoveDays (hash-ref r 'remove_days) 'RemoveLastDownloadDays (hash-ref r 'remove_last_download_days) 'RemovePattern (hash-ref r 'remove_pattern) 'MatchFullName (on? (hash-ref r 'match_full_name))))
(def no-rule (hash (id 0) (enabled 0) (type "") (keep_count 0) (keep_pattern "") (keep_last_download_days 0) (remove_days 0) (remove_last_download_days 0) (remove_pattern "") (match_full_name 0)))
(def counts '(0 1 5 10 25 50 100)) (def days '(0 7 14 30 60 90 180))
(def (rules-page rq owner base name rest f)
  (let ((rule (lambda (id) (row "SELECT * FROM package_cleanup_rule WHERE id = ? AND owner_id = ?" (whole id) (id-of owner)))) (link (string-append base "/packages")))
    (def (edit r shown) (put! rq 'IsEditRule (and r #t) 'CleanupRule (rule-object shown) 'AvailableTypes (force all-types)) (page rq 200 (string-append name "_cleanup_rules_edit")))
    (def (told kind words*) (flash! rq kind (tr-text (string-append "packages.owner.settings.cleanuprules.success." words*))))
    (def (save r)
      (let* ((of (cut form-value f <>)) (bit (lambda (k) (if (member (of k) '("on" "true" "1")) 1 0))) (id (if r (id-of r) 0)) (sent (lambda (k) (let (s (of k)) (if (string=? s "") 0 (whole s -1))))) (type (if r (hash-ref r 'type) (of "type")))
             (new (hash (id id) (enabled (bit "enabled")) (type type) (match_full_name (bit "match_full_name")) (keep_count (sent "keep_count")) (keep_last_download_days (sent "keep_last_download_days")) (keep_pattern (of "keep_pattern")) (remove_days (sent "remove_days"))
                    (remove_last_download_days (sent "remove_last_download_days")) (remove_pattern (of "remove_pattern"))))
             (bad (append (if (or r (and (assoc type package-types) (not (value "SELECT id FROM package_cleanup_rule WHERE owner_id = ? AND type = ?" (id-of owner) type)))) [] ['Err_Type])
                          (filter-map (lambda (x) (and (not (memv (hash-ref new (car x)) (cadr x))) (caddr x)))
                            [['keep_count counts 'Err_KeepCount] ['keep_last_download_days days 'Err_KeepLastDownloadDays] ['remove_days days 'Err_RemoveDays] ['remove_last_download_days days 'Err_RemoveLastDownloadDays]])
                          (filter-map (lambda (x) (let (s (hash-ref new (car x))) (and (or (> (string-length s) 200) (not (pattern s))) (cdr x)))) '((keep_pattern . Err_KeepPattern) (remove_pattern . Err_RemovePattern))))))
        (if (pair? bad) (begin (for-each (cut put! rq <> #t) bad) (edit r new))
          (let* ((names '(enabled match_full_name keep_count keep_last_download_days keep_pattern remove_days remove_last_download_days remove_pattern)) (values* (map (cut hash-ref new <>) names)) (at (current-seconds))
                 (id (if r (begin (apply run! (string-append "UPDATE package_cleanup_rule SET " (joined (map (lambda (k) (string-append (symbol->string k) " = ?")) names) ", ") ", updated_unix = ? WHERE id = ?") (append values* [at id])) id)
                       (apply insert-rule! 'owner_id (id-of owner) 'type type 'created_unix at 'updated_unix at (append-lists (map list names values*))))))
            (told "success" "update") (redirect (string-append link "/rules/" (number->string id)))))))
    (put! rq 'Title (tr-text "packages.title"))
    (cond
     ((not (packages-on?)) (not-found rq))
     (else
      (match rest
        ([] (if f (not-found rq) (begin (put! rq 'CleanupRules (map rule-object (rows "SELECT * FROM package_cleanup_rule WHERE owner_id = ? ORDER BY id" (id-of owner))) 'CargoIndexExists (and (repo-by-name owner "_cargo-index") #t)) (page rq 200 name))))
        (["rules" "add"] (if f (save #f) (edit #f no-rule)))
        (["rules" id]
         (let (r (rule id))
           (cond ((not r) (not-found rq)) ((not f) (edit r r))
                 ((string=? (form-value f "action") "remove") (run! "DELETE FROM package_cleanup_rule WHERE id = ?" (id-of r)) (told "success" "delete") (redirect link)) (else (save r)))))
        (["rules" id "preview"]
         (let (r (and (not f) (rule id)))
           (if (not r) (not-found rq)
             (let (l (with-catch (lambda (e) (if (fault? e) [] (raise e))) (lambda () (rule-targets r))))
               (put! rq 'CleanupRule (rule-object r) 'VersionsToRemove (map (lambda (x) (let-values (((o _) (descriptor (rq-user rq) owner (car x) (cdr x) #f))) o)) l)) (page rq 200 (string-append name "_cleanup_rules_preview"))))))
        (["chef" "regenerate_keypair"]     ; one's own only: it is what one signs with
         (if (not (and f (rq-user rq) (eqv? (id-of owner) (id-of (rq-user rq))))) (not-found rq)
           (make-answer 200 (list '("Content-Type" . "application/x-pem-file") '("X-Content-Type-Options" . "nosniff") '("Cache-Control" . "no-store") (cons "Content-Disposition" (string-append "attachment; filename=\"" (hash-ref owner 'name) ".priv\"; filename*=UTF-8''" (hash-ref owner 'name) ".priv")))
             (string->utf8 (chef-key! owner)))))
        (["cargo" (? (cut member <> '("initialize" "rebuild")) what)]
         (if (not f) (not-found rq)
           (let (why (with-catch (lambda (e) (if (fault? e) (fault-words e) (raise e))) (lambda () (cargo-index! (rq-user rq) owner (string=? what "initialize")) #f)))
             (if why (flash! rq "error" (if (string=? why "") (tr-text "packages.owner.settings.cargo.rebuild.no_index") (tr-text (string-append "packages.owner.settings.cargo." what ".error") why))) (flash! rq "success" (tr-text (string-append "packages.owner.settings.cargo." what ".success"))))
             (redirect link))))
        (else (not-found rq)))))))
(def (insert-rule! . l) (apply insert! "package_cleanup_rule" l))
;; more-registries.ss gives this one: (who) => a new private key
(def chef-key! (lambda _ (raise (make-fault 501 "Chef isn't there."))))
(def (set-chef-key! f) (set! chef-key! f))
;; cargo.ss gives this one: (who owner make-it?)
(def cargo-index! (lambda _ (raise (make-fault 501 "Cargo's index isn't there."))))
(def (set-cargo-index! f) (set! cargo-index! f))
