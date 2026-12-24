;;; releases.ss: releases and the files that belong to them (services/release, services/attachment). A release is a row about a
;;; tag; a tag without one is a row too, with is_tag. A draft's tag is made when it is published.
(import :std/error :std/io :std/net/http/server :std/net/url :std/string/misc :std/text/pregexp
        "../template/value" "settings" "locale" "helpers" "db" "files" "events" "git" "model" "protection" "multipart" "web" "repo" "issues" "issue-write" "pulls" "pushes" "code-write"
        (only-in "api" git-caller git-allowed? who-asks check-account! has-scope? mode-by call-user call-scope))
(export #t)

(def (release-row repo id) (row "SELECT * FROM release WHERE repo_id = ? AND id = ?" (id-of repo) id))
(def (release-of-tag repo name) (row "SELECT * FROM release WHERE repo_id = ? AND lower_tag_name = ?" (id-of repo) (string-downcase name)))
(def (latest-release repo) (row "SELECT * FROM release WHERE repo_id = ? AND is_draft = 0 AND is_prerelease = 0 AND is_tag = 0 ORDER BY created_unix DESC, id DESC LIMIT 1" (id-of repo)))

;; The tag a release that isn't a draft needs, made if it isn't there. => (values sha1 number-of-commits made?), or (values #f why #f): target, name, protected
(def (tag-for! u repo name target words)
  (let* ((directory (repo-path repo)) (there (tag-commit directory name)) (id (or there (target-commit directory target))))
    (cond ((not id) (values #f 'target #f)) ((and (not there) (not (may-tag? (id-of u) repo name))) (values #f 'protected #f)) ((and (not there) (not (create-tag! u repo name id words))) (values #f 'name #f)) (else (values id (commit-count directory id) (not there))))))
(def (target-commit directory name)         ; a branch, a tag or a commit
  (and (ref-name? name) (or (branch-commit directory name) (tag-commit directory name) (commit-id directory name))))

;; row: what is there already for the tag or the release, or #f; fields: as in the table. => the release's id, or why not: target, name, protected
(def (publish! u repo old tag target title note draft? early? no-archives? from-tag? (words "")) ; words: for the tag, when it is made
  (let-values (((sha count made?) (if draft? (values (if old (text (hash-ref old 'sha1)) "") (if old (or (hash-ref old 'num_commits) 0) 0) #f) (tag-for! u repo tag target words))))
    (if (not sha) count
      (let ((at (if (or made? draft? (not old)) (now) (hash-ref old 'created_unix))) (yes (lambda (b) (if b 1 0))) (title (cut-at title 255)))
        (in-transaction
         (lambda ()
           (let (id (if old
                      (begin (run! "UPDATE release SET publisher_id = ?, tag_name = ?, lower_tag_name = ?, target = ?, title = ?, sha1 = ?, hide_archive_links = ?, num_commits = ?, note = ?, is_draft = ?, is_prerelease = ?, is_tag = 0, created_unix = ? WHERE id = ?"
                                   (if from-tag? (id-of u) (hash-ref old 'publisher_id)) tag (string-downcase tag) target title sha (yes no-archives?) count note (yes draft?) (yes early?) at (id-of old)) (id-of old))
                      (insert! "release" 'repo_id (id-of repo) 'publisher_id (id-of u) 'tag_name tag 'original_author "" 'original_author_id 0 'lower_tag_name (string-downcase tag) 'target target 'title title 'sha1 sha 'hide_archive_links (yes no-archives?) 'num_commits count 'note note 'is_draft (yes draft?) 'is_prerelease (yes early?) 'is_tag 0 'created_unix at)))
             (when (and (not draft?) (or (not old) from-tag? made?)) (feed! (if old (or (user-by-id (if from-tag? (id-of u) (hash-ref old 'publisher_id))) u) u) repo 'release 24 title 0 tag))
             (unless draft? (tell! u repo 'release (release-row repo id) (if (or (not old) from-tag? made?) "published" "updated")) (when (or (not old) from-tag? made?) (post! u repo (release-row repo id) 'release)))
             id)))))))
;; the tag stays, its files go
(def (withdraw! u repo release)
  (let (files (files-of release))
    (in-transaction (lambda () (run! "UPDATE release SET is_tag = 1 WHERE id = ?" (id-of release)) (unless (on? (hash-ref release 'is_draft)) (tell! u repo 'release release "deleted")) (run! "DELETE FROM attachment WHERE release_id = ?" (id-of release))))
    (for-each drop-file! files)))

;;; Its files: files.ss has where they lie

(def (files-of release) (rows "SELECT * FROM attachment WHERE release_id = ? ORDER BY name, id" (id-of release)))
;; 255 characters at most, the ending stays
(def (short-name s)
  (let (n (string-length s)) (if (<= n 255) s (let* ((dot (string-rindex s #\.)) (end (if (and dot (< (- n dot) 20)) (substring s dot n) ""))) (string-append (substring s 0 (- 255 (string-length end))) end)))))
(def (add-file! u repo release name kept url (issue 0) (comment 0))  ; kept: from keep-file!, or #f and url; release: #f when it waits for one. => its row
  (let (id (insert! "attachment" 'name (short-name name) 'uuid (if kept (car kept) (new-uuid)) 'uploader_id (id-of u) 'repo_id (id-of repo) 'issue_id issue 'release_id (if release (id-of release) 0) 'comment_id comment 'download_count 0 'size (if kept (cdr kept) 0) 'created_unix (now) 'external_url url))
    (row "SELECT * FROM attachment WHERE id = ?" id)))
(def (web-address? s) (and (pregexp-match "^(?i:https?)://[^\\s/?#\"<>\\\\]+(?:[/?#][^\\s\"<>\\\\]*)?$" s) (let (port (pregexp-match "^[^/]*//(?:[^/?#@]*@)?(?:\\[[^\\]]*\\]|[^/?#:]*):([^/?#]*)" s)) (or (not port) (and (pregexp-match "^[0-9]{0,5}$" (cadr port)) #t)))))

;; /attachments/<uuid>: for who may see what it belongs to. Whoever sends a name or a token is that one, not the session's.
(def (attachment-page rq uuid)
  (let (a (and (uuid? uuid) (row "SELECT * FROM attachment WHERE uuid = ?" uuid))) (if a (send-file rq a) (not-found rq))))
(def (send-file rq a)
  (let* ((c (and (header rq "Authorization") (let (c (who-asks rq)) (check-account! c) c))) (release? (on? (hash-ref a 'release_id))) (issue (and (not release?) (on? (hash-ref a 'issue_id)) (row "SELECT * FROM issue WHERE id = ?" (hash-ref a 'issue_id))))
         (repo (repo-by-id (cond (release? (value "SELECT repo_id FROM release WHERE id = ?" (hash-ref a 'release_id))) (issue (hash-ref issue 'repo_id)) (else #f)))) (owner (and repo (user-by-id (hash-ref repo 'owner_id)))) (u (if c (call-user c) (rq-user rq)))
         (mode (cond ((not owner) 0) (c (mode-by c owner repo)) (else (access-mode u owner repo)))) (unit (cond (release? 4) ((and issue (on? (hash-ref issue 'is_pull))) 3) (else 2))) (draft? (and release? (on? (value "SELECT is_draft FROM release WHERE id = ?" (hash-ref a 'release_id)))))
         (url (text (hash-ref a 'external_url))) (name (text (hash-ref a 'name))) (tag (string-append "\"" (hash-ref a 'uuid) "\"")) (mark (or (header rq "If-None-Match") "")))
    (cond
     ((and c (call-scope c) (not (has-scope? (call-scope c) #f (if release? "repository" "issue")))) (plain 403 "This token needs another scope for this.\n"))
     ((not (if repo (can? mode repo unit (if draft? 2 1)) (and u (eqv? (hash-ref a 'uploader_id) (id-of u))))) (not-found rq))
     ((not (string=? url "")) (redirect url))
     (else
      (let (path (file-path (hash-ref a 'uuid)))
        (cond
         ((not (file-exists? path)) (not-found rq))
         (else
          (run! "UPDATE attachment SET download_count = download_count + 1 WHERE id = ?" (id-of a))
          (let* ((size (file-size path)) (first (call-with-file-reader path (lambda ((r : Reader)) (let* ((b (make-u8vector 8000)) (n (r.read b 0 8000 (min size 8000)))) (subu8vector b 0 n)))))
                 (headers (append (raw-headers name first) [(cons "Content-Disposition" (named-inline name)) '("Access-Control-Expose-Headers" . "Content-Disposition") '("Cache-Control" . "private, max-age=300") (cons "Etag" tag)])))
            (cond
             ((member tag (map string-trim (string-split mark #\,))) (make-answer 304 [(cons "Etag" tag)] (u8vector)))
             ((or (<= size 65536) (equal? (rq-method rq) "HEAD")) (make-answer 200 headers (if (<= size 65536) (read-file-bytes path) (u8vector))))
             (else
              (make-answer 200 headers
                (lambda (req res) (stream! rq res headers (lambda (take) (call-with-file-reader path (cut drain <> take)))))))))))))))) 

;; /owner/name/releases/download/<tag>/<file>, the tag "latest" being the latest release's unless one is called so
(def (download-page rq repo mode names)
  (let* ((n (length names)) (tag (joined (take names (- n 1)) "/")) (r (or (row "SELECT * FROM release WHERE repo_id = ? AND tag_name = ? AND is_tag = 0" (id-of repo) tag) (and (string=? tag "latest") (latest-release repo)))) (a (and r (can? mode repo 4 (if (on? (hash-ref r 'is_draft)) 2 1)) (row "SELECT * FROM attachment WHERE release_id = ? AND name = ? ORDER BY id LIMIT 1" (id-of r) (last names)))))
    (if a (send-file rq a) (make-answer 404 '(("Content-Type" . "text/plain; charset=utf-8") ("X-Content-Type-Options" . "nosniff")) (string->utf8 "Not Found\n")))))
;; each file has a name of its own: then their addresses are made of names
(def (different-names? files)
  (let (names (list-sort string<? (map (lambda (a) (text (hash-ref a 'name))) files))) (or (null? names) (not (ormap string=? names (append (cdr names) [""]))))))
(def (base-name s) (let (i (string-rindex s #\/)) (if i (substring s (+ i 1) (string-length s)) s)))
