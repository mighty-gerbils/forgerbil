;;; release-pages.ss: the pages of tags and releases, their feeds, forms and buttons (routers/web/repo/release.go, web/feed/release.go).
;;; What happens to a release is in releases.ss.
(import "../text/lists" :std/error :std/io :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "files" "git" "model" (only-in "signatures" check-tag verification-object) "protection" "multipart" "web" "page" "repo" "issues" "issue-view" "issue-write" "issue-forms" "code-write" "releases" "archives" (only-in "merges" identity) (only-in "pulls" ref-name? branch-commit))
(export set-release-card! archive-page feed-answer release-object listed-files)

(def (releases-link repo) (string-append (repo-link repo) "/releases"))
(def (writes? mode repo) (and (can? mode repo 4 2) #t))
(def (tag-link repo r) (string-append (releases-link repo) "/tag/" (path-escape-segments (text (hash-ref r 'tag_name)))))
(def (shown-title r) (let (title (text (hash-ref r 'title))) (if (and (on? (hash-ref r 'is_tag)) (string=? title "")) (text (hash-ref r 'tag_name)) title)))

;;; Lists

(def (listed-files repo r)
  (let* ((l (files-of r)) (at (string-append (app-url) (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)) "/releases/download/" (path-escape (text (hash-ref r 'tag_name))) "/")) (by-name? (different-names? l)))
    (map (lambda (a)
           (let ((url (text (hash-ref a 'external_url))) (name (text (hash-ref a 'name))) (uuid (hash-ref a 'uuid)))
             (new-object 'Attachment 'ID (id-of a) 'UUID uuid 'Name name 'ExternalURL url 'DownloadCount (or (hash-ref a 'download_count) 0) 'Size (or (hash-ref a 'size) 0) 'CreatedUnix (hash-ref a 'created_unix)
               'DownloadURL (cond ((not (string=? url "")) url) (by-name? (string-append at (path-escape name))) (else (string-append (app-url) "attachments/" uuid))))))
         l)))
(def (release-object r . more)
  (let* ((of (cut hash-ref r <>)) (u (user-by-id (of 'publisher_id))))
    (apply new-object 'Release 'ID (of 'id) 'TagName (text (of 'tag_name)) 'Title (shown-title r) 'Sha1 (text (of 'sha1)) 'Target (text (of 'target)) 'IsTag (on? (of 'is_tag)) 'IsDraft (on? (of 'is_draft)) 'IsPrerelease (on? (of 'is_prerelease))
      'HideArchiveLinks (on? (of 'hide_archive_links)) 'CreatedUnix (of 'created_unix) 'OriginalAuthor (text (of 'original_author)) 'Publisher (user-object (or u ghost-row)) more)))
(def (release-infos rq repo directory home rows*)
  (let ((names (reference-names repo (rq-user rq) directory)) (said (statuses-said (id-of repo) (filter (lambda (s) (not (string=? s ""))) (map (lambda (r) (text (hash-ref r 'sha1))) rows*)))) (counted (make-hash-table-string)) (default (text (hash-ref repo 'default_branch))))
    (def (commits-of branch) (or (hash-get counted branch) (let (n (let (id (branch-commit directory branch)) (and id (commit-count directory id)))) (when n (hash-put! counted branch n)) n)))
    (map (lambda (r)
           (let* ((target (text (hash-ref r 'target))) (branch (if (and (not (string=? target "")) (commits-of target)) target default)) (taken (lambda (type) (or (value "SELECT count FROM repo_archive_download_count WHERE repo_id = ? AND release_id = ? AND type = ?" (id-of repo) (id-of r) type) 0))))
             (let-values (((worst all) (said (text (hash-ref r 'sha1))))) (new-object 'ReleaseInfo 'CommitStatus worst 'CommitStatuses all
               'Release (release-object r 'RenderedNote (marked (hash-ref r 'note) rq names) 'Attachments (listed-files repo r) 'ArchiveDownloadCount (new-object 'TagArchiveDownloadCount 'Zip (taken 1) 'TarGz (taken 2))
                          'NumCommitsBehind (if (on? (hash-ref r 'is_draft)) 0 (- (or (commits-of branch) 0) (or (hash-ref r 'num_commits) 0))) 'TargetBehind (if (on? (hash-ref r 'is_draft)) "" branch))))))
         rows*)))
(def (find-releases repo keyword condition limit offset)  ; => (values rows how-many)
  (let* ((like (string-append "%" (rx-replace* "[\\\\%_]" (string-downcase keyword) "\\\\\\0") "%")) (any? (string=? keyword ""))
         (where (string-append "FROM release WHERE repo_id = ? AND " condition (if any? "" " AND (lower_tag_name LIKE ? ESCAPE '\\' OR lower(title) LIKE ? ESCAPE '\\' OR lower(note) LIKE ? ESCAPE '\\')"))) (given (cons (id-of repo) (if any? [] [like like like]))))
    (values (apply rows (string-append "SELECT * " where " ORDER BY created_unix DESC, id DESC LIMIT ? OFFSET ?") (append given [limit offset])) (apply value (string-append "SELECT count(*) " where) given))))
(def (list-place rq)                        ; => (values page size)
  (let ((size (int-of rq "limit")) (number (lambda (name most) (or (string->number (setting name (number->string most))) most))))
    (values (max 1 (int-of rq "page")) (min (if (> size 0) size (number "repository.release.DEFAULT_PAGING_NUM" 10)) (number "api.MAX_RESPONSE_ITEMS" 50)))))
(def (lists-tags! rq) (put! rq 'IsViewBranch #f 'IsViewTag #t 'CanCreateBranch #f 'HideBranchesInDropdown #t)) ; the menu of branches and tags
(def (releases-here! rq repo mode . more)
  (apply put! rq 'CanCreateRelease (and (writes? mode repo) (not (on? (hash-ref repo 'is_archived)))) 'DisableDownloadSourceArchives (not (archives?))
    'VerifyTag (make-func (lambda (r) (tag-verdict repo (field r 'TagName [])))) 'HasSignature (make-func (lambda (v) (and (object? v) (not (equal? (field v 'Reason []) "gpg.error.not_signed_commit"))))) more))
(def (tag-verdict repo name)                ; void: there is no such tag, or it isn't an object of its own
  (let* ((directory (repo-path repo)) (s (and (ref-name? name) (git-text directory "for-each-ref" "--format=%(objecttype)%00%(objectname)%00%(taggername)%00%(taggeremail:trim)" (string-append "refs/tags/" name)))) (l (if s (split-nul (string-trim s)) [])))
    (if (and (= (length l) 4) (string=? (car l) "tag")) (verification-object (check-tag directory (cadr l) (caddr l) (cadddr l)) repo) (void))))

(def (release-list rq repo mode directory home)
  (let ((keyword (string-trim (query rq "q"))) (drafts? (writes? mode repo)))
    (let*-values (((at size) (list-place rq)) ((l total) (find-releases repo keyword (if drafts? "is_tag = 0" "is_tag = 0 AND is_draft = 0") size (* size (- at 1)))))
      (lists-tags! rq) (releases-here! rq repo mode 'PageIsReleaseList #t 'Title (tr-text "repo.release.releases") 'ShowReleaseSearch #t 'Keyword keyword 'Releases (release-infos rq repo directory home l)
        'Page (pagination total size at 5 (string-append "q=" (query-escape keyword))))
      (page rq 200 "repo/release/list"))))
(def (single-release rq repo mode directory home tag)
  (let (r (row "SELECT * FROM release WHERE repo_id = ? AND tag_name = ? AND (is_draft = 0 OR ? = 1)" (id-of repo) tag (if (writes? mode repo) 1 0)))
    (if (not r) (begin (put! rq 'PageIsReleaseList #t) (not-found rq))
      (let* ((title (shown-title r)) (full (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name))) (base (string-append (app-url) (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)) "/releases/")) (name (path-escape-segments tag)))
        (releases-here! rq repo mode 'PageIsReleaseList #t 'PageIsSingleTag (on? (hash-ref r 'is_tag)) 'Title title 'DefaultBranch (hash-ref repo 'default_branch) 'IsViewBranch #f 'IsViewTag #t 'TagName tag 'Releases (release-infos rq repo directory home [r])
          'OpenGraphTitle (string-append title " - " full) 'OpenGraphDescription (ellipsis (text (hash-ref r 'note)) 300) 'OpenGraphURL (string-append base "tag/" name) 'OpenGraphImageURL (string-append base "summary-card/" name) 'OpenGraphImageAltText (tr "repo.release.summary_card_alt" title full))
        (page rq 200 "repo/release/list")))))
(def (tags-page rq repo mode)
  (let (keyword (string-trim (query rq "q")))
    (let*-values (((at size) (list-place rq)) ((l _) (find-releases repo keyword "sha1 <> ''" size (* size (- at 1)))))
      (lists-tags! rq) (releases-here! rq repo mode 'PageIsTagList #t 'Title (tr-text "repo.release.tags") 'ShowReleaseSearch #t 'Keyword keyword 'Releases (map release-object l) 'PageIsViewCode (not (memv 4 (repo-units repo)))
        'Page (pagination (data rq 'NumTags) size at 5 (string-append "q=" (query-escape keyword))))
      (page rq 200 "repo/tag/list"))))
(def (tag-names repo) (map (cut hash-ref <> 'tag_name) (rows "SELECT tag_name FROM release WHERE repo_id = ? AND sha1 <> '' ORDER BY created_unix DESC, id DESC" (id-of repo))))

;;; Feeds: RSS and Atom, as gorilla/feeds writes them

(def (xml s)
  (call-with-output-string
   (lambda (out)
     (string-for-each
      (lambda (c)
        (case c ((#\&) (display "&amp;" out)) ((#\<) (display "&lt;" out)) ((#\>) (display "&gt;" out)) ((#\") (display "&#34;" out)) ((#\') (display "&#39;" out)) ((#\newline) (display "&#xA;" out)) ((#\tab) (display "&#x9;" out)) ((#\return) (display "&#xD;" out))
              (else (write-char (if (allowed? c) c #\xFFFD) out)))) s))))
(def (allowed? c) (let (n (char->integer c)) (or (>= n 32) (memv n '(9 10 13)))))
(def (cdata s) (string-append "<![CDATA[" (rx-replace* "\\]\\]>" (list->string (map (lambda (c) (if (and (allowed? c) (not (memv (char->integer c) '(#xFFFE #xFFFF)))) c #\xFFFD)) (string->list s))) "]]]]><![CDATA[>") "]]>"))
(def (mail-time at (zone "+0000"))          ; Wed, 23 Dec 2026 00:10:18 +0000
  (let* ((at (+ at (let (m (rx-find "^([+-])(\\d\\d)(\\d\\d)$" zone)) (if m (* (if (string=? (cadr m) "-") -60 60) (+ (* 60 (string->number (caddr m))) (string->number (cadddr m)))) 0)))) (s (rfc3339 at)) (month (string->number (substring s 5 7))))
    (string-append (list-ref '("Thu" "Fri" "Sat" "Sun" "Mon" "Tue" "Wed") (modulo (quotient at 86400) 7)) ", " (substring s 8 10) " " (list-ref '("Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec") (- month 1)) " " (substring s 0 4) " " (substring s 11 19) " " zone)))
;; items: #(title link words id time name email html zone); html and words may be ""; without a zone (minutes, "+0200") the id is marked as
;; no address
(def (feed-answer title link about items atom? note?: (note? #f)) ; note?: that its ids are no links is said, as Forgejo does of what people did
  (let* ((at (current-seconds))
         (one (lambda (i)
                (let ((title (vector-ref i 0)) (link (vector-ref i 1)) (words (vector-ref i 2)) (id (vector-ref i 3)) (at (vector-ref i 4)) (name (vector-ref i 5)) (email (vector-ref i 6)) (note (vector-ref i 7)))
                  (if atom?
                    ["  <entry>\n    <title>" (xml title) "</title>\n    <updated>" (rfc3339 (if (> (vector-length i) 8) (make-moment at (vector-ref i 8)) at)) "</updated>\n    <id>" (xml id) "</id>\n" (if (string=? note "") "" (string-append "    <content type=\"html\">" (xml note) "</content>\n")) "    <link href=\"" (xml link) "\" rel=\"alternate\"></link>\n"
                     (if (string=? words "") "" (string-append "    <summary type=\"html\">" (xml words) "</summary>\n")) "    <author>\n      <name>" (xml name) "</name>\n      <email>" (xml email) "</email>\n    </author>\n  </entry>\n"]
                    ["    <item>\n      <title>" (xml title) "</title>\n      <link>" (xml link) "</link>\n      <description>" (xml words) "</description>\n" (if (string=? note "") "" (string-append "      <content:encoded>" (cdata note) "</content:encoded>\n")) "      <author>" (xml name) "</author>\n      <guid" (if note? " isPermaLink=\"false\"" "") ">" (xml id) "</guid>\n      <pubDate>" (if (> (vector-length i) 8) (mail-time at (vector-ref i 8)) (mail-time at)) "</pubDate>\n    </item>\n"])))))
    (make-answer 200 (list (cons "Content-Type" (if atom? "application/atom+xml;charset=utf-8" "application/rss+xml;charset=utf-8")) '("Cache-Control" . "max-age=0, private, must-revalidate") '("X-Content-Type-Options" . "nosniff"))
      (string->utf8
       (string-concatenate (cons* "<?xml version=\"1.0\" encoding=\"UTF-8\"?>" (if atom?
           (append ["<feed xmlns=\"http://www.w3.org/2005/Atom\">\n  <title>" (xml title) "</title>\n  <id>" (xml link) "</id>\n  <updated>" (rfc3339 at) "</updated>\n" (if (string=? about "") "" (string-append "  <subtitle>" (xml about) "</subtitle>\n")) "  <link href=\"" (xml link) "\"></link>\n"] (append-all (map one items)) ["</feed>"])
           (append ["<rss version=\"2.0\" xmlns:content=\"http://purl.org/rss/1.0/modules/content/\">\n  <channel>\n    <title>" (xml title) "</title>\n    <link>" (xml link) "</link>\n    <description>" (xml about) "</description>\n    <pubDate>" (mail-time at) "</pubDate>\n"] (append-all (map one items)) ["  </channel>\n</rss>"]))))))))
(def (feed-page rq repo directory releases? atom?)
  (let* ((full (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name))) (base (string-append (app-url) (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)))) (names (reference-names repo (rq-user rq) directory)))
    (feed-answer (tr-text (if releases? "repo.release.releases_for" "repo.release.tags_for") full) (string-append base (if releases? "/releases" "/tags")) (text (hash-ref repo 'description))
      (map (lambda (r)
             (let* ((u (or (user-by-id (hash-ref r 'publisher_id)) ghost-row)) (link (string-append base "/releases/tag/" (path-escape-segments (hash-ref r 'tag_name)))))
               (vector (if (on? (hash-ref r 'is_tag)) (hash-ref r 'tag_name) (text (hash-ref r 'title))) link "" (string-append (number->string (id-of r)) ": " link) (hash-ref r 'created_unix) (display-name u) (cdr (identity u)) (go-text (marked (hash-ref r 'note) rq names)))))
           (rows (string-append "SELECT * FROM release WHERE repo_id = ? AND is_draft = 0" (if releases? " AND is_tag = 0" "") " ORDER BY created_unix DESC, id DESC LIMIT ?") (id-of repo) feed-size))
      atom?)))
(def feed-size 1000)                         ; Forgejo's has no end; each brings its text, rendered

;;; The form for a new release and for one that is there

(def (upload-here! rq repo)
  (let (link (string-append (releases-link repo) "/attachments"))
    (put! rq 'IsAttachmentEnabled (attachments-on?) 'UploadUrl link 'UploadRemoveUrl (string-append link "/remove") 'UploadLinkUrl link 'UploadAccepts (rx-replace* "\\|" (setting "repository.release.ALLOWED_TYPES" "") ",")
      'UploadMaxFiles (or (string->number (setting "attachment.MAX_FILES" "5")) 5) 'UploadMaxSize (or (string->number (setting "attachment.MAX_SIZE" "2048")) 2048))))
(def (form-page rq repo mode directory edited . more) ; edited: the release's row, or #f for a new one
  (upload-here! rq repo)
  (put! rq 'Title (tr-text (if edited "repo.release.edit_release" "repo.release.new_release")) 'PageIsReleaseList #t 'DisableDownloadSourceArchives (not (archives?)) 'Assignees (repo-assignees repo (rq-user rq)))
  (if edited (put! rq 'PageIsEditRelease #t 'ID (id-of edited) 'IsDraft (on? (hash-ref edited 'is_draft)) 'attachments (listed-files repo edited))
    (let ((home (text (hash-ref repo 'default_branch))) (names (ref-names (all-refs directory) "refs/heads/"))) (put! rq 'Branches (if (member home names) (cons home (filter (lambda (n) (not (string=? n home))) names)) names) 'Tags (tag-names repo))))
  (apply put! rq more) (page rq 200 "repo/release/new"))
(def (new-page rq repo mode directory)
  (let* ((tag (query rq "tag")) (r (and (not (string=? tag "")) (release-of-tag repo tag))) (latest (latest-release repo)) (target (if r (text (hash-ref r 'target)) "")))
    (when r (put! rq 'tag_name (hash-ref r 'tag_name) 'title (text (hash-ref r 'title)) 'content (text (hash-ref r 'note)) 'attachments (listed-files repo r)))
    (form-page rq repo mode directory #f 'tag_target (if (string=? target "") (hash-ref repo 'default_branch) target) 'hide_archive_links (and latest (on? (hash-ref latest 'hide_archive_links))))))
(def (edit-page rq repo mode directory r . more)
  (put! rq 'tag_name (hash-ref r 'tag_name) 'tag_target (text (hash-ref r 'target)) 'title (text (hash-ref r 'title)) 'content (text (hash-ref r 'note)) 'prerelease (on? (hash-ref r 'is_prerelease)) 'hide_archive_links (on? (hash-ref r 'hide_archive_links)))
  (apply form-page rq repo mode directory r more))

;;; What a form says of files: "files", the names of those just uploaded, and fields that end in a number of the page's or in a file's name

(defstruct changes (uploaded removed renamed outside)) ; renamed: ((uuid name address) …); outside: ((name address) …)
(def (ends form prefix) (filter-map (lambda (p) (and (string-prefix? prefix (car p)) (cons (substring (car p) (string-length prefix) (string-length (car p))) (text (cdr p))))) form))
(def (file-changes form)
  (let* ((of (lambda (l key) (let (p (assoc key l)) (and p (cdr p))))) (names (ends form "attachment-new-name-")) (addresses (ends form "attachment-new-exturl-")) (new-names (ends form "attachment-edit-name-")) (new-addresses (ends form "attachment-edit-exturl-")))
    (if (not (attachments-on?)) (make-changes [] [] [] [])
      (make-changes (map (lambda (p) (text (cdr p))) (filter (lambda (p) (string=? (car p) "files")) form)) (filter-map (lambda (p) (and (string=? (cdr p) "true") (car p))) (ends form "attachment-del-"))
        (map (lambda (p) [(car p) (cdr p) (of new-addresses (car p))]) new-names)
        (filter (lambda (l) (not (and (string=? (car l) "") (string=? (cadr l) "")))) (append (map (lambda (p) [(cdr p) (or (of addresses (car p)) "")]) names) (filter-map (lambda (p) (and (not (of names (car p))) ["" (cdr p)])) addresses)))))))
;; what is wrong with them, in words, or #f: looked at before anything is changed
(def (files-fault ch)
  (or (ormap (lambda (l) (and (not (web-address? (cadr l))) (safe-text (tr "repo.release.invalid_external_url" (cadr l))))) (changes-outside ch))
      (ormap (lambda (l) (and (caddr l) (not (web-address? (caddr l))) (safe-text (tr "repo.release.invalid_external_url" (caddr l))))) (changes-renamed ch))
      (ormap (lambda (l) (and (string=? (string-trim (car l)) "") (string-append (tr-text "repo.release.asset_name") (tr-text "form.require_error")))) (changes-outside ch))
      (ormap (lambda (l) (and (not (file-allowed? (types-for-releases) (cadr l) #f)) (tr-text "repo.release.type_attachment"))) (changes-renamed ch))))
;; only an upload of one's own that belongs to nothing yet can be taken in, only a file of this release renamed or removed
(def (change-files! u repo r ch)
  (for-each (lambda (uuid) (when (uuid? uuid) (run! "UPDATE attachment SET release_id = ? WHERE uuid = ? AND repo_id = ? AND uploader_id = ? AND release_id = 0 AND coalesce(issue_id, 0) = 0 AND coalesce(comment_id, 0) = 0" (id-of r) uuid (id-of repo) (id-of u)))) (changes-uploaded ch))
  (for-each (lambda (l) (add-file! u repo r (car l) #f (cadr l))) (changes-outside ch))
  (let (own (lambda (uuid) (and (uuid? uuid) (row "SELECT * FROM attachment WHERE uuid = ? AND release_id = ?" uuid (id-of r)))))
    (for-each (lambda (l) (let (a (own (car l))) (when a (run! "UPDATE attachment SET name = ?, external_url = ? WHERE id = ?" (if (string=? (string-trim (cadr l)) "") (hash-ref a 'name) (short-name (cadr l))) (let (old (text (hash-ref a 'external_url))) (if (or (string=? old "") (not (caddr l))) old (caddr l))) (id-of a))))) (changes-renamed ch))
    (for-each (lambda (uuid) (let (a (own uuid)) (when a (run! "DELETE FROM attachment WHERE id = ?" (id-of a)) (drop-file! a)))) (changes-removed ch))))

(def (new-release! rq u repo mode directory form)
  (let* ((of (cut form-value form <>)) (tag (of "tag_name")) (target (of "tag_target")) (title (of "title")) (note (of "content")) (tag-only? (not (string=? (of "tag_only") ""))) (draft? (not (string=? (of "draft") ""))) (old (release-of-tag repo tag)) (ch (file-changes form))
         (again (lambda (words . more) (apply form-page rq repo mode directory #f 'Flash (flash 'ErrorMsg words) 'tag_name tag 'tag_target target 'title title 'content note 'prerelease (yes? (of "prerelease")) 'hide_archive_links (yes? (of "hide_archive_links")) more)))
         (bad-tag (lambda (key) (again (tr-text key) 'Err_TagName #t))) (words (if (and (yes? (of "add_tag_msg")) (not (string=? title ""))) (string-append title "\n\n" note) "")))
    (def (back key . args) (flash! rq "error" (safe-text (apply tr key args))) (redirect (string-append (repo-link repo) "/src/branch/" (path-escape-segments (hash-ref repo 'default_branch)))))
    (cond
     ((string=? tag "") (again (string-append (tr-text "repo.release.tag_name") (tr-text "form.require_error")) 'Err_TagName #t))
     ((longer? tag 255) (again (string-append (tr-text "repo.release.tag_name") (tr-text "form.max_size_error" "255")) 'Err_TagName #t))
     ((string-prefix? "-" tag) (bad-tag "repo.release.tag_name_invalid"))
     ((not (good-ref? directory "tags" tag)) (again (string-append (tr-text "repo.release.tag_name") (tr-text "form.git_ref_name_error")) 'Err_TagName #t))
     ((longer? title 255) (again (string-append (tr-text "repo.release.title") (tr-text "form.max_size_error" "255")) 'Err_Title #t))
     ((not (target-commit directory target)) (again (tr-text "form.target_branch_not_exist")))
     ((and (string=? title "") (not tag-only?)) (again (tr-text "repo.release.title_empty")))
     (tag-only?
      (cond
       (old (back "repo.branch.tag_collision" (hash-ref old 'tag_name)))
       (else
        (let-values (((sha count made?) (tag-for! u repo tag target words)))
          (cond ((not sha) (back (name-fault count)))
                (else
                 (insert! "release" 'repo_id (id-of repo) 'publisher_id (id-of u) 'tag_name tag 'original_author "" 'original_author_id 0 'lower_tag_name (string-downcase tag) 'target target 'title "" 'sha1 sha 'num_commits count 'note "" 'is_draft 0 'is_prerelease 0 'is_tag 1 'created_unix (now))
                 (flash! rq "success" (safe-text (tr "repo.tag.create_success" tag))) (redirect (string-append (repo-link repo) "/src/tag/" (path-escape-segments tag)))))))))
     ((and old (not (on? (hash-ref old 'is_tag)))) (bad-tag "repo.release.tag_name_already_exist"))
     ((files-fault ch) => (cut again <> 'Err_TagName #t))
     (else
      (let (id (publish! u repo old (if old (hash-ref old 'tag_name) tag) target title note draft? (yes? (of "prerelease")) (yes? (of "hide_archive_links")) #t words))
        (cond ((symbol? id) (if (eq? id 'target) (again (tr-text "form.target_branch_not_exist")) (bad-tag (name-fault id))))
              (else (change-files! u repo (release-row repo id) ch) (redirect (releases-link repo)))))))))

(def (name-fault why) (if (eq? why 'protected) "repo.release.tag_name_protected" "repo.release.tag_name_invalid"))
(def (edit-release! rq u repo mode directory r form)
  (let* ((of (cut form-value form <>)) (title (of "title")) (note (of "content")) (draft? (not (string=? (of "draft") ""))) (early? (yes? (of "prerelease"))) (no-archives? (yes? (of "hide_archive_links"))) (ch (file-changes form))
         (again (lambda (words . more) (apply edit-page rq repo mode directory r 'Flash (flash 'ErrorMsg words) 'title title 'content note 'prerelease early? 'hide_archive_links no-archives? more))))
    (cond
     ((string=? title "") (again (string-append (tr-text "repo.release.title") (tr-text "form.require_error")) 'Err_Title #t)) ((longer? title 255) (again (string-append (tr-text "repo.release.title") (tr-text "form.max_size_error" "255")) 'Err_Title #t))
     ((files-fault ch) => again)
     (else
      (let (id (publish! u repo r (hash-ref r 'tag_name) (text (hash-ref r 'target)) title note draft? early? no-archives? #f))
        (cond ((symbol? id) (again (tr-text (if (eq? id 'target) "form.target_branch_not_exist" (name-fault id)))))
              (else (change-files! u repo r ch) (redirect (releases-link repo)))))))))

;; releases/delete keeps the tag, tags/delete takes it too
(def (deleted! rq u repo form tag? (releases? #t)) ; releases?: may this one write releases
  (let ((r (release-row repo (whole (form-value form "id")))) (to (if tag? (string-append (repo-link repo) "/tags") (releases-link repo))))
    (cond
     ((or (not r) (not (or releases? (on? (hash-ref r 'is_tag))))) (not-found rq)) ; with its tag a release would go, and its files
     ((and tag? (not (may-tag? (id-of u) repo (hash-ref r 'tag_name)))) (flash! rq "error" (tr-text "repo.release.tag_name_protected")) (go-to to))
     (tag? (let (files (files-of r)) (delete-tag! u repo r) (for-each drop-file! files)) (flash! rq "success" (tr-text "repo.release.deletion_tag_success")) (go-to to))
     (else (withdraw! u repo r) (flash! rq "success" (tr-text "repo.release.deletion_success")) (go-to to)))))

;;; Uploads: one file each, kept until a form names it

(def (upload-form may? types)
  (lambda (rq u repo mode)
    (let (boundary (multipart-boundary (or (header rq "Content-Type") "")))
      (cond
       ((not (may? mode repo)) (not-found rq)) ((not (attachments-on?)) (plain 404 "attachment is not enabled\n")) ((not boundary) (plain 400 "This has to be a form with a file.\n"))
       (else
        (let ((name #f) (kept #f) (done? #f))
          (unwind-protect
            (using (req (rq-raw rq) : Request)
              (set! kept (keep-file! (lambda (take)
                                       (with-catch (lambda (e) (raise (if (broken-form? e) (plain 400 (string-append "This form can't be read: " (broken-form-why e) "\n")) e)))
                                         (lambda () (multipart-for-each req.body boundary (lambda (p) (and (not name) (string=? (part-name p) "file") (part-file-name p) (begin (set! name (base-name (part-file-name p))) take))) most: 20))))))
              (cond
               ((not kept) (plain 413 "This file is too large.\n")) ((or (not name) (string=? name "") (not (no-nul? name))) (plain 400 "There is no file in this form.\n")) ((not (file-allowed? (types) name (car kept))) (plain 400 "This file extension or type is not allowed to be uploaded.\n"))
               (else (let (a (add-file! u repo #f name kept "")) (set! done? #t) (json-answer 200 (go-map 'uuid (hash-ref a 'uuid)))))))
            (when (and kept (not done?)) (drop-kept! (car kept))))))))))
(def (reads-issues? mode repo) (or (can? mode repo 2 1) (can? mode repo 3 1)))
(define-raw-form! "releases/attachments" (upload-form writes? types-for-releases))
(define-raw-form! "issues/attachments" (upload-form reads-issues? types-for-issues))
(define-raw-form! "pulls/attachments" (upload-form reads-issues? types-for-issues))
(define-single! "attachments/remove" (lambda (rq u repo o mode directory form) (if (reads-issues? mode repo) (upload-dropped! rq u repo form) (not-found rq))))
;; only what belongs to nothing yet: a file of a release goes by the release's own form
(def (upload-dropped! rq u repo form)
  (let (a (let (uuid (form-value form "file")) (and (uuid? uuid) (row "SELECT * FROM attachment WHERE uuid = ? AND repo_id = ? AND coalesce(issue_id, 0) = 0 AND coalesce(comment_id, 0) = 0 AND coalesce(release_id, 0) = 0" uuid (id-of repo)))))
    (cond ((not a) (plain 400 "There is no such file.\n")) ((not (eqv? (hash-ref a 'uploader_id) (id-of u))) (forbidden))
          (else (run! "DELETE FROM attachment WHERE id = ?" (id-of a)) (drop-file! a) (json-answer 200 (go-map 'uuid (hash-ref a 'uuid)))))))

;;; Where they are. All need a repository with something in it.

(def (rest-of names) (joined names "/"))
(def (for-page rq repo o mode directory refs home) (assign-ref! rq repo o mode directory refs 'branch (hash-ref repo 'default_branch) home []))
(def release-card (lambda _ (error "nothing draws cards"))) (def (set-release-card! f) (set! release-card f)) ; cards.ss
(define-repo-page! "releases"
  (lambda (rq repo o mode directory refs home rest)
    (let ((first (if (pair? rest) (car rest) "")) (u (rq-user rq)))
      (cond
       ((not (can? mode repo 4 1)) (not-found rq))
       ((and (string=? first "download") (>= (length rest) 3)) (download-page rq repo mode (cdr rest)))
       ((and (string=? first "attachments") (= (length rest) 2)) (attachment-page rq (cadr rest)))
       ((and (string=? first "summary-card") (pair? (cdr rest))) (release-card rq repo mode (rest-of (cdr rest))))
       (else
        (let* ((tag (and (string=? first "tag") (pair? (cdr rest)) (rest-of (cdr rest)))) (id (and tag (tag-commit directory tag))))
          (if id (assign-ref! rq repo o mode directory refs 'tag tag id []) (for-page rq repo o mode directory refs home)))
        (cond
         ((null? rest) (release-list rq repo mode directory home))
         ((and (string=? first "tag") (pair? (cdr rest))) (single-release rq repo mode directory home (rest-of (cdr rest))))
         ((equal? rest '("latest")) (let (r (latest-release repo)) (if r (redirect (tag-link repo r)) (not-found rq))))
         ((not (or (equal? rest '("new")) (and (string=? first "edit") (pair? (cdr rest))))) (no-such-page rq))
         ((not u) (sign-in-first rq)) ((or (not (writes? mode repo)) (on? (hash-ref repo 'is_archived))) (not-found rq))
         ((equal? rest '("new")) (new-page rq repo mode directory))
         (else (let (r (release-of-tag repo (rest-of (cdr rest)))) (if r (edit-page rq repo mode directory r) (begin (put! rq 'PageIsReleaseList #t) (not-found rq)))))))))))
(define-repo-page! "tags"
  (lambda (rq repo o mode directory refs home rest)
    (cond ((not (can? mode repo 1 1)) (not-found rq)) ((equal? rest '("list")) (json-answer 200 (go-map 'results (tag-names repo))))
          ((pair? rest) (no-such-page rq)) (else (for-page rq repo o mode directory refs home) (tags-page rq repo mode)))))
(for-each
 (lambda (f)
   (with ([name releases? atom?] f)
     (define-repo-page! name
       (lambda (rq repo o mode directory refs home rest)
         (if (or (pair? rest) (not (can? mode repo (if releases? 4 1) 1)) (not (setting-on? "other.ENABLE_FEED" #t))) (not-found rq) (feed-page rq repo directory releases? atom?))))))
 '(("releases.rss" #t #f) ("releases.atom" #t #t) ("tags.rss" #f #f) ("tags.atom" #f #t)))
(define-form! "releases"
  (lambda (rq u repo o mode directory rest form)
    (if (or (null? rest) (not (writes? mode repo)) (on? (hash-ref repo 'is_empty))) (not-found rq)
      (let (home (branch-commit directory (hash-ref repo 'default_branch)))
        (cond
         ((equal? rest '("delete")) (deleted! rq u repo form #f)) ((equal? rest '("attachments" "remove")) (upload-dropped! rq u repo form))
         ((not home) (not-found rq))
         ((equal? rest '("new")) (for-page rq repo o mode directory (all-refs directory) home) (new-release! rq u repo mode directory form))
         ((and (string=? (car rest) "edit") (pair? (cdr rest)))
          (let (r (release-of-tag repo (rest-of (cdr rest))))
            (if (and r (not (on? (hash-ref r 'is_tag)))) (begin (for-page rq repo o mode directory (all-refs directory) home) (edit-release! rq u repo mode directory r form)) (not-found rq))))
         (else (not-found rq)))))))
(define-form! "tags" (lambda (rq u repo o mode directory rest form) (if (and (equal? rest '("delete")) (can? mode repo 1 2)) (deleted! rq u repo form #t (can? mode repo 4 2)) (not-found rq))))

;; /owner/name/archive/<reference>.zip; a POST asks whether it is ready, which here it always is
(def (archive-page rq owner-name repo-name names)
  (with-repo rq owner-name repo-name
    (lambda (owner repo mode)
      (if (or (not (can? mode repo 1 1)) (on? (hash-ref repo 'is_empty)) (not (archives?))) (begin (assign-repo! rq owner repo mode) (not-found rq))
        (let-values (((ref id kind) (archive-named (repo-path repo) (joined names "/"))))
          (cond ((not kind) (assign-repo! rq owner repo mode) (not-found rq)) ((not id) (unknown-reference ref)) ((equal? (rq-method rq) "POST") (json-answer 200 (go-map 'complete #t)))
                (else (archive-answer rq repo ref id kind "application/octet-stream" "tar.gz" #t))))))))
