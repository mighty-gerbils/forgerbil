;;; api-releases.ss: releases and their files in the API (routers/api/v1/repo/release.go, release_tags.go, release_attachment.go).
(import :std/io :std/net/uri :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "files" "git" "model" "multipart" "web" "repo" "issues" "issue-write" "code-write" "releases" "archives" "api" "api-objects"
        (only-in "api-read" code ok listed! every-of like empty? home-of) (only-in "api-write" nothing refuse))
(export #t)

(def (number-of s) (if (rx-find "^[0-9]{1,15}$" s) (string->number s) 0))
(def (writes-releases? c) (can? (call-mode c) (call-repo c) 4 2))
(def (releases-writer! c) (unless (writes-releases? c) (refuse "user should have a permission to write to a repo")))

(def (file-json a (by-name #f))             ; by-name: where the release's files lie by their names
  (let* ((of (cut hash-ref a <>)) (url (text (of 'external_url))))
    (vector "id" (of 'id) "name" (text (of 'name)) "size" (number (of 'size)) "download_count" (number (of 'download_count)) "created_at" (time-of (of 'created_unix)) "uuid" (of 'uuid) "browser_download_url" (cond ((not (string=? url "")) url) (by-name (string-append by-name (path-escape (text (of 'name))))) (else (string-append (app-url) "attachments/" (of 'uuid)))) "type" (if (string=? url "") "attachment" "external"))))
(def (files-json c r)                       ; by their names when no two share one, else by their uuids
  (let* ((l (files-of r)) (unique? (different-names? l)))
    (map (cut file-json <> (and unique? (string-append (repo-page-url (call-repo c)) "/releases/download/" (path-escape (text (hash-ref r 'tag_name))) "/"))) l)))
(def (release-json c r new?)                ; new?: just made, and then Forgejo says nothing of a draft's downloads
  (let* ((of (cut hash-ref r <>)) (repo (call-repo c)) (id (of 'id)) (url (string-append (repo-api-url repo) "/releases/" (number->string id))) (page (repo-page-url repo)) (tag (text (of 'tag_name))) (at (path-escape-segments tag)) (yes (lambda (k) (and (on? (of k)) #t)))
         (taken (lambda (type) (or (value "SELECT count FROM repo_archive_download_count WHERE repo_id = ? AND release_id = ? AND type = ?" (hash-ref repo 'id) id type) 0))))
    (vector "id" id "tag_name" tag "target_commitish" (text (of 'target)) "name" (text (of 'title)) "body" (text (of 'note)) "url" url "html_url" (string-append page "/releases/tag/" at) "tarball_url" (string-append page "/archive/" at ".tar.gz") "zipball_url" (string-append page "/archive/" at ".zip") "hide_archive_links" (yes 'hide_archive_links)
      "upload_url" (string-append url "/assets" (if (equal? (and (call-rq c) (header (call-rq c) "Accept")) "application/vnd.github+json") "{?name,label}" "")) "draft" (yes 'is_draft) "prerelease" (yes 'is_prerelease) "created_at" (time-of (of 'created_unix)) "published_at" (time-of (of 'created_unix)) "author" (plain-user (writer (of 'publisher_id)))
      "assets" (files-json c r) "archive_download_count" (if (and new? (yes 'is_draft)) null (vector "zip" (taken 1) "tar_gz" (taken 2))))))
;; what the asker may see of it; a tag alone isn't a release
(def (the-release c r) (if (and r (not (on? (hash-ref r 'is_tag))) (or (not (on? (hash-ref r 'is_draft))) (writes-releases? c))) r (missing)))
(def (release-by-id c id) (the-release c (release-row (call-repo c) (number-of id))))

(define-repo-api! "releases" code 4
  (lambda (c)
    (let* ((flag (lambda (name column) (let (s (asked c name)) (and (not (string=? s "")) [(string-append column " = ?") (if (said-yes? s) 1 0)])))) (q (string-trim (asked c "q"))) (some (like (string-downcase q)))
           (found (every-of [["repo_id = ? AND is_tag = 0" (id-of (call-repo c))] (and (not (writes-releases? c)) ["is_draft = 0"]) (flag "draft" "is_draft") (flag "pre-release" "is_prerelease")
                             (and (not (string=? q "")) ["(lower_tag_name LIKE ? ESCAPE '\\' OR lower(title) LIKE ? ESCAPE '\\' OR lower(note) LIKE ? ESCAPE '\\')" some some some])])))
      (let-values (((l total) (found-page c "release" (car found) (cdr found) "created_unix DESC, id DESC"))) (listed! c (map (cut release-json c <> #f) l) total)))))
(define-repo-api! "releases/latest" code 4 (lambda (c) (ok (release-json c (the-release c (latest-release (call-repo c))) #f))))
(define-repo-api! "releases/:" code 4 (lambda (c id) (ok (release-json c (release-by-id c id) #f))))
(define-repo-api! "releases/tags/:" code 4 (lambda (c tag) (ok (release-json c (the-release c (release-of-tag (call-repo c) tag)) #f))))

(def (published c old tag target title note draft? early? no-archives? from-tag?)
  (let (id (publish! (call-user c) (call-repo c) old tag target title note draft? early? no-archives? from-tag?))
    (case id ((target) (stop 404 (string-append "target \"" target "\" not found"))) ((protected) (stop 422 (string-append "release tag name is protected [tag_name: " tag "]"))) ((name) (stop 422 "[tag_name]: this is not a name for a tag, or another is in its way")) (else (release-row (call-repo c) id)))))
(def (tag-asked given) (let (tag (given "tag_name" "")) (if (or (string=? tag "") (and (ref-name*? tag) (<= (string-length tag) 255))) tag (stop 422 "[tag_name]: this is not a name for a tag"))))
(def (ref-name*? s) (and (not (string-prefix? "-" s)) (not (rx-find "[\\s~^:?*\\[\\\\[:cntrl:]]|\\.\\.|@\\{|//|^/|/$|\\.$|\\.lock$" s))))
(define-repo-change! "POST" "releases" code 4
  (lambda (c)
    (releases-writer! c)
    (let* ((given (body c '(("tag_name" text #t) ("target_commitish" text) ("name" text) ("body" text) ("draft" yes) ("prerelease" yes) ("hide_archive_links" yes)))) (tag (tag-asked given)) (old (release-of-tag (call-repo c) tag)) (title (given "name" "")) (target (given "target_commitish" "")))
      (when (empty? c) (stop 422 "repo is empty"))
      (when (and old (not (on? (hash-ref old 'is_tag)))) (stop 409 "Release has no Tag"))
      (json 201 (release-json c (published c old (if old (hash-ref old 'tag_name) tag) (if (and (not old) (string=? target "")) (home-of c) target) (if (string=? title "") tag title) (given "body" "") (given "draft") (given "prerelease") (given "hide_archive_links") #t) (not old))))))
(define-repo-change! "PATCH" "releases/:" code 4
  (lambda (c id)
    (releases-writer! c)
    (let* ((given (body c '(("tag_name" text) ("target_commitish" text) ("name" text) ("body" text) ("draft" yes) ("prerelease" yes) ("hide_archive_links" yes)))) (r (release-by-id c id)) (tag (tag-asked given))
           (or-as-it-is (lambda (name column) (let (s (given name "")) (if (string=? s "") (text (hash-ref r column)) s)))) (flag (lambda (name column) (given name (and (on? (hash-ref r column)) #t)))) (other (and (not (string=? tag "")) (release-of-tag (call-repo c) tag))))
      (when (and other (not (eqv? (id-of other) (id-of r)))) (stop 409 "Another release or tag has this name."))
      (ok (release-json c (published c r (or-as-it-is "tag_name" 'tag_name) (or-as-it-is "target_commitish" 'target) (or-as-it-is "name" 'title) (or-as-it-is "body" 'note) (flag "draft" 'is_draft) (flag "prerelease" 'is_prerelease) (flag "hide_archive_links" 'hide_archive_links) #f) #f)))))
(define-repo-change! "DELETE" "releases/:" code 4 (lambda (c id) (releases-writer! c) (withdraw! (call-user c) (call-repo c) (release-by-id c id)) (nothing 204)))
(define-repo-change! "DELETE" "releases/tags/:" code 4 (lambda (c tag) (releases-writer! c) (withdraw! (call-user c) (call-repo c) (the-release c (release-of-tag (call-repo c) tag))) (nothing 204)))

;;; Files of a release

(def (the-file c release-id id)
  (let (r (release-by-id c release-id)) (or (row "SELECT * FROM attachment WHERE id = ? AND release_id = ?" (number-of id) (id-of r)) (missing))))
(define-repo-api! "releases/:/assets" code 4 (lambda (c id) (ok (files-json c (release-by-id c id)))))
(define-repo-api! "releases/:/assets/:" code 4 (lambda (c release-id id) (ok (file-json (the-file c release-id id)))))
;; the file is the whole body, or the part "attachment" of a form; or external_url says where it is
(define-repo-change! "POST" "releases/:/assets" code 4
  (lambda (c id)
    (releases-writer! c)
    (unless (attachments-on?) (missing "Attachment is not enabled"))
    (let* ((rq (call-rq c)) (r (release-by-id c id)) (type (or (header rq "Content-Type") "")) (boundary (multipart-boundary type)) (name (asked c "name")) (url (asked c "external_url")) (kept #f) (sent-name "") (twice? #f) (done? #f)
           (checked (lambda (name (uuid #f)) (cond ((string=? name "") (stop 400 "Missing 'name' parameter")) ((not (file-allowed? (types-for-releases) name uuid)) (stop 400 "This file's type is not allowed in releases here.")) (else name)))) (too-large (lambda () (stop 413 (string-append "A file may have " (setting "attachment.MAX_SIZE" "2048") " MB at most.")))))
      (when (and (not boundary) (string-prefix? "multipart/" (string-downcase type))) (stop 400 "a form in parts without its boundary"))
      (unwind-protect
        (using (req (rq-raw rq) : Request)
          (cond
           (boundary
            ;; a form's fields may come after its file: the file is kept first, and dropped again when they don't allow it
            (set! kept (keep-file! (lambda (take)
                                     (with-catch (lambda (e) (if (broken-form? e) (stop 400 (string-append "This form can't be read: " (broken-form-why e))) (raise e)))
                                       (lambda ()
                                         (multipart-for-each req.body boundary
                                           (lambda (p)
                                             (cond ((and (string=? (part-name p) "attachment") (part-file-name p)) (when twice? (stop 400 "One file at a time.")) (set! twice? #t) (set! sent-name (base-name (part-file-name p))) take)
                                                   ((member (part-name p) '("name" "external_url"))
                                                    (let ((left 4096) (name? (string=? (part-name p) "name")))
                                                      (lambda (b start end)
                                                        (set! left (- left (- end start))) (when (< left 0) (stop 400 "This field is too long."))
                                                        (let (s (text-of (subu8vector b start end))) (if name? (set! name (string-append name s)) (set! url (string-append url s)))))))
                                                   (else #f))) most: 20))))))
            (unless kept (too-large))
            (cond ((and twice? (not (string=? url ""))) (stop 400 "'attachment' and 'external_url' are mutually exclusive")) ((not (or twice? (not (string=? url "")))) (stop 400 "One of 'attachment' or 'external_url' is required"))))
           ((not (string=? url "")) (stop 400 "'attachment' and 'external_url' are mutually exclusive"))
           (else
            (set! twice? #t)
            (set! kept (keep-file! (lambda (take) (drain req.body (lambda (b n) (take b 0 n))))))
            (unless kept (too-large))))
          (let (a (if twice? (add-file! (call-user c) (call-repo c) r (checked (if (string=? name "") sent-name name) (car kept)) kept "")
                      (begin (unless (web-address? url) (stop 400 (string-append "Invalid external URL: '" url "'"))) (add-file! (call-user c) (call-repo c) r (if (string=? name "") (address-name url) name) #f url))))
            (set! done? twice?) (json 201 (file-json a))))
        (when (and kept (not done?)) (drop-kept! (car kept)))))))
(def (address-name url)                     ; what an address ends in, or its server
  (let* ((m (rx-find "^[^/]*//([^/?#]*)([^?#]*)" url)) (l (filter (lambda (s) (not (string=? s ""))) (string-split (caddr m) #\/)))) (if (null? l) (if (string=? (caddr m) "") (cadr m) "/") (uri-decode (last l)))))
(define-repo-change! "PATCH" "releases/:/assets/:" code 4
  (lambda (c release-id id)
    (releases-writer! c)
    (let* ((given (body c '(("name" text) ("browser_download_url" text)))) (a (the-file c release-id id)) (old (text (hash-ref a 'external_url))) (name (given "name" "")) (url (given "browser_download_url" "")))
      (unless (string=? url "") (when (string=? old "") (stop 400 "existing attachment is not external")) (unless (web-address? url) (stop 400 (string-append "Invalid external URL: '" url "'"))))
      (unless (or (string=? name "") (file-allowed? (types-for-releases) name (and (string=? old "") (hash-ref a 'uuid)))) (stop 400 "This file's type is not allowed in releases here."))
      (run! "UPDATE attachment SET name = ?, external_url = ? WHERE id = ?" (if (string=? name "") (hash-ref a 'name) (short-name name)) (if (string=? url "") old url) (id-of a))
      (json 201 (file-json (the-file c release-id id))))))
(define-repo-change! "DELETE" "releases/:/assets/:" code 4
  (lambda (c release-id id) (releases-writer! c) (let (a (the-file c release-id id)) (run! "DELETE FROM attachment WHERE id = ?" (id-of a)) (drop-file! a) (nothing 204))))

;;; Archives

(define-repo-api! "archive/*" code 1 (lambda (c name) (archived c name)))
;; the same with the kind first, as GitHub has it
(for-each (lambda (k) (define-repo-api! (string-append (car k) "/*") code 1 (lambda (c ref) (archived c (string-append ref (cdr k))))))
          '(("tarball" . ".tar.gz") ("zipball" . ".zip") ("bundle" . ".bundle")))
(def (archived c name)
  (when (empty? c) (missing)) (unless (archives?) (missing))
  (let-values (((ref id kind) (archive-named (repo-path (call-repo c)) name)))
    (unless kind (stop 400 (string-append "unknown format: " name))) (unless id (stop 404 (string-append "unrecognized repository reference: " ref)))
    (archive-answer (call-rq c) (call-repo c) ref id kind (cdr (assoc (cadr kind) '(("zip" . "application/zip") ("tar.gz" . "application/gzip") ("bundle" . "application/octet-stream")))) (cadr kind) #f)))
