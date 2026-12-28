;;; package-pages.ss: the pages of packages: /<name>/-/packages/…, /<owner>/<name>/packages, and the administrators' list (routers/web/user/package.go, repo/packages.go, shared/packages, admin/packages.go).
;;; A SECURITY BOUNDARY: `package-mode` is asked before anything is shown, and the repository a package belongs to is only named to who may see it.
(import :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" "page" "repo" "packages" "package-rules" (only-in "registry" give make-place) (only-in "issues" like) (only-in "issue-forms" define-form! go-to whole sign-in-first)
        (only-in "issue-write" id-of) (only-in "org-pages" the-org assign-org! show-profile!) (only-in "people-pages" with-person assign-card! counts!))
(export #t)

(define-repo-page! "packages"
  (lambda (rq repo o mode directory refs home rest)
    (if (not (and (null? rest) (packages-on?) (memv 9 (repo-units repo)) (can? mode repo 9 1))) (not-found rq)
      (let (id (id-of repo))
        (show-packages! rq [["package.repo_id = ?" id] ["package.owner_id = ?" (hash-ref repo 'owner_id)]] (value "SELECT id FROM package WHERE repo_id = ? AND is_internal = 0 LIMIT 1" id))
        (put! rq 'CanWritePackages (can? mode repo 9 2)) (page rq 200 "repo/packages")))))

;;; /<name>/-/packages/…

(def (with-owner rq name rest use)          ; use: (lambda (owner mode)), once the frame of its owner's pages is there
  (let ((u (user-by-name name)) (me (rq-user rq)))
    (if (or (not (packages-on?)) (and u (or (not (sees-owner? me u)) (< (package-mode me u) 1)))) (not-found rq)
      (with-person rq name (string-append "/-/packages" (string-concatenate (map (lambda (n) (string-append "/" (path-escape n))) rest)))
        (lambda (u)
          (let (mode (package-mode me u))
            (if (< mode 1) (not-found rq)
              (begin (if (eqv? 1 (hash-ref u 'type)) (assign-org! rq (the-org rq name)) (begin (assign-card! rq u) (show-profile! rq u me) (counts! rq u me)))
                     (put! rq 'IsPackagesPage #t 'CanReadPackages #t 'CanWritePackages (>= mode 2) 'HomeLink (string-append "/" (path-escape (hash-ref u 'name)))) (use u mode)))))))))
(def (owner-packages rq name rest)
  (with-owner rq name rest
    (lambda (owner mode)
      (def (gone) (put! rq 'EnableFeed #f) (not-found rq))
      (def (package-here type name) (and (assoc type package-types) (package-named owner type name)))
      (def (with-version type name version use) (let* ((p (package-here type name)) (v (and p (version-named owner type name version)))) (if v (use p v) (gone))))
      (match rest
        ([] (show-packages! rq [["package.owner_id = ?" (id-of owner)]] (value (string-append "SELECT package.id" version-from "AND package.owner_id = ? LIMIT 1") (id-of owner))) (page rq 200 "user/overview/packages"))
        ([type name]
         (let* ((p (package-here type name)) (v (and p (row "SELECT * FROM package_version WHERE package_id = ? AND is_internal = 0 ORDER BY id DESC LIMIT 1" (id-of p))))) (if v (redirect (version-link owner p v)) (gone))))
        ([type name "versions"] (let (p (package-here type name)) (if p (versions-page rq owner p) (gone))))
        ([type name version] (with-version type name version (cut show-version rq owner <> <>)))
        ([type name version "files" id]
         (with-version type name version
           (lambda (_ v) (let* ((f (row "SELECT * FROM package_file WHERE id = ? AND version_id = ?" (whole id) (id-of v))) (b (and f (blob-by-id (hash-ref f 'blob_id))))) (if (and b (blob-there? b)) (give-file rq f b) (gone))))))
        ([type name version "settings"] (cond ((not (rq-user rq)) (sign-in-first rq)) ((< mode 2) (gone)) (else (with-version type name version (cut settings-of rq owner <> <>)))))
        (else (gone))))))
(def (give-file rq f b) (give (make-place rq #f (rq-user rq) #f 1 "") f)) ; to be kept, never shown by the browser as a page of ours
(def tagged-condition "package_version.id IN (SELECT ref_id FROM package_property WHERE ref_type = 0 AND name = 'container.manifest.tagged')")
(def (versions-page rq owner p)
  (let* ((q (string-trim (query rq "q"))) (sort (string-trim (query rq "sort"))) (at (page-at rq)) (image? (string=? (hash-ref p 'type) "container")) (tagged (string-trim (query rq "tagged"))))
    (let*-values (((conditions) (append [["package.id = ?" (id-of p)]] (if (string=? q "") [] [["package_version.lower_version LIKE ? ESCAPE '\\'" (like (string-downcase q))]]) (if image? [[(if (member tagged '("" "tagged")) tagged-condition (string-append "NOT " tagged-condition))]] [])))
                  ((l total) (versions-found conditions #f (string-append (order-of sort) (if image? ", package_version.id" ", package_version.id DESC")) (page-size) at)))
      (put! rq 'Title (tr-text "packages.title") 'PackageDescriptor (new-object 'PackageDescriptor 'Package (package-object p) 'PackageWebLink (package-link owner p)) 'Query q 'Sort sort 'Tagged tagged 'PackageDescriptors (list-objects (rq-user rq) l) 'Total total
        'Page (pagination total (page-size) at 5 (apply params (append ["q" q "sort" sort] (if image? ["tagged" tagged] [])))))
      (page rq 200 "user/overview/package_versions"))))
(def marks-of                               ; what some kinds say about their files: (name in the page . property) …
  '(("alpine" ("Branches" . "alpine.branch") ("Repositories" . "alpine.repository") ("Architectures" . "alpine.architecture")) ("arch" ("Groups" . "arch.distribution"))
    ("debian" ("Distributions" . "debian.distribution") ("Components" . "debian.component") ("Architectures" . "debian.architecture")) ("rpm" ("Groups" . "rpm.group") ("Architectures" . "rpm.architecture")) ("alt" ("Groups" . "rpm.group") ("Architectures" . "rpm.architecture"))))
(def (show-version rq owner p v)
  (let*-values (((type) (hash-ref p 'type)) ((image?) (string=? type "container")) ((o r) (descriptor (rq-user rq) owner p v #t))
                ((l total) (versions-found (cons ["package.id = ?" (id-of p)] (if image? [[tagged-condition]] [])) #f (string-append (order-of "") (if image? ", package_version.id" ", package_version.id DESC")) 5 1)))
    (for-each (lambda (m) (put! rq (string->symbol (car m)) (map (cut hash-ref <> 'value) (rows "SELECT DISTINCT value FROM package_property WHERE ref_type = 1 AND name = ? AND ref_id IN (SELECT id FROM package_file WHERE version_id = ?) ORDER BY value" (cdr m) (id-of v))))) (let (x (assoc type marks-of)) (if x (cdr x) [])))
    (put! rq 'Title (hash-ref p 'name) 'PackageDescriptor o 'PackageRegistryHost (registry-host) 'SignMail (string-append (hash-ref owner 'name) "@noreply." (registry-host)) 'LatestVersions (map version-object l) 'TotalVersionCount total 'HasRepositoryAccess (and r #t))
    (page rq 200 "package/view")))
(def (registry-host) (let (m (rx-find "^[a-z]+://([^/]+)" (app-url))) (if m (cadr m) "localhost")))
;; the owner's repositories that who is here may see: Forgejo names all of them
(def (linkable u owner) (filter (lambda (r) (some-unit? (access-mode u owner r) 1)) (rows "SELECT * FROM repository WHERE owner_id = ? ORDER BY lower_name" (id-of owner))))
(def (settings-of rq owner p v)
  (let-values (((o _) (descriptor (rq-user rq) owner p v #t)))
    (put! rq 'Title (hash-ref p 'name) 'PackageDescriptor o 'Repos (map (lambda (r) (new-object 'Repository 'ID (id-of r) 'Name (hash-ref r 'name))) (linkable (rq-user rq) owner))) (page rq 200 "package/settings")))
(def (owner-packages-form rq name rest)
  (let ((me (rq-user rq)) (f (form rq)))
    (if (not me) (sign-in-first rq)
      (with-owner rq name rest
        (lambda (owner mode)
          (match rest
            ([type name version "settings"]
             (let* ((p (and (>= mode 2) (package-named owner type name))) (v (and p (version-named owner type name version))) (link (and v (string-append (version-link owner p v) "/settings"))) (action (form-value f "action")))
               (cond
                ((not v) (not-found rq))
                ((string=? action "link")
                 ;; the page doesn't tell of a repository who is here can't see: then nothing chosen leaves it as it is
                 (let* ((was (or (hash-ref p 'repo_id) 0)) (hidden? (and (> was 0) (repo-by-id was) (not (repository-seen me p)))) (asked (whole (form-value f "repo_id") 0)) (id (if (and hidden? (zero? asked)) was asked))
                        (r (and (> id 0) (find (lambda (r) (and (eqv? (id-of r) id) (can? (access-mode me owner r) r 9 2))) (linkable me owner)))))
                   (if (or r (zero? id) (and (= id was) (or (not hidden?) (zero? asked)))) (begin (run! "UPDATE package SET repo_id = ? WHERE id = ?" id (id-of p)) (flash! rq "success" (tr-text "packages.settings.link.success"))) (flash! rq "error" (tr-text "packages.settings.link.error")))
                   (redirect link)))
                ((string=? action "delete")
                 (remove-version! me owner v) (flash! rq "success" (tr-text "packages.settings.delete.success"))
                 (redirect (if (pair? (versions-of p)) (package-link owner p) (string-append "/" (path-escape (hash-ref owner 'name)) "/-/packages"))))
                (else (not-found rq)))))
            (else (not-found rq))))))))

;;; /admin/packages; the caller has asked for an administrator

(def (admin-packages rq)
  (let ((q (string-trim (query rq "q"))) (type (string-trim (query rq "type"))) (sort (string-trim (query rq "sort"))) (at (page-at rq)))
    (let-values (((l total) (versions-found (append (of-type type) (named-like q type)) #f (string-append (order-of sort) ", package_version.id DESC") (page-size) at)))
      (let ((unused (or (value "SELECT sum(size) FROM package_blob WHERE NOT EXISTS (SELECT id FROM package_file WHERE blob_id = package_blob.id)") 0)) (all (or (value "SELECT sum(size) FROM package_blob") 0)))
        (put! rq 'Title (tr-text "packages.title") 'PageIsAdminPackages #t 'Query q 'PackageType type 'AvailableTypes (force all-types) 'SortType sort 'PackageDescriptors (list-objects (rq-user rq) l) 'TotalCount total 'TotalBlobSize (- all unused) 'TotalUnreferencedBlobSize unused
          'Page (pagination total (page-size) at 5 (params "q" q "type" type "sort" sort)))))
    (page rq 200 "admin/packages/list")))
(def (admin-packages-form rq what f)
  (match what
    (["delete"]
     (let* ((v (version-by-id (whole (form-value f "id")))) (p (and v (package-by-id (hash-ref v 'package_id)))) (back (string-append "/admin/packages?" (params "page" (query rq "page") "q" (query rq "q") "type" (query rq "type")))))
       (if (or (not p) (on? (hash-ref v 'is_internal))) (not-found rq) (begin (remove-version! (rq-user rq) (owner-of p) v) (flash! rq "success" (tr-text "packages.settings.delete.success")) (go-to back)))))
    (["cleanup"] (clean-packages! (current-seconds)) (flash! rq "success" (tr-text "admin.packages.cleanup.success")) (redirect "/admin/packages"))
    (else (not-found rq))))
