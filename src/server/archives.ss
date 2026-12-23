;;; archives.ss: a commit's files as one .zip, .tar.gz or .bundle (services/repository/archiver). Forgejo makes each once, in the background, and
;;; keeps it a day; here git writes it into the answer each time, and nothing is kept.
(import :std/error :std/io :std/net/http/server :std/string/misc :std/text/pregexp :std/encoding/hex (only-in :std/crypto/random random-bytes)
        "settings" "helpers" "db" "git" "model" "web" "repo" "issues" "issue-write" "code-write" "releases" (only-in "pulls" ref-name?))
(export unknown-reference archive-named archive-answer archives?)

(def (archives?) (not (setting-on? "repository.DISABLE_DOWNLOAD_SOURCE_ARCHIVES" #f)))
(def kinds '((".zip" "zip" 1) (".tar.gz" "tar.gz" 2) (".bundle" "bundle" 3)))
;; "v1.0.zip" => (values its reference, the object's id, the kind). No kind: (values #f #f #f); no such object: the id is #f
(def (archive-named directory name)
  (let (kind (find (lambda (k) (string-suffix? (car k) name)) kinds))
    (if (not kind) (values #f #f #f)
      (let (ref (substring name 0 (- (string-length name) (string-length (car kind)))))
        (values ref (object-of directory ref) kind)))))
(def (object-of directory name)             ; as git reads a name: a tag before a branch, main~2 the second before main; a tag with words is an object of its own
  (let (found (lambda (s) (let (s (git-text directory "rev-parse" "--verify" "--quiet" "--end-of-options" s)) (and s (object-id? (string-trim s)) (string-trim s)))))
    (and (ref-name? (pregexp-replace "([~^][0-9]*)+$" name "")) (or (found (string-append "refs/tags/" name)) (found (string-append "refs/heads/" name)) (found name)))))

;; type: what the answer says it is. In the API the link names the same kind, on the pages always a .tar.gz: Nix reads it
;; count?: Forgejo counts what is loaded from the pages, a HEAD too, not what the API gives
(def (archive-answer rq repo ref id kind type link-kind count?)
  (let* ((directory (repo-path repo)) (name (string-append (hash-ref repo 'name) "-" (without-slashes ref) "." (cadr kind))) (release (release-of-tag repo ref))
         (headers (list (cons "Content-Type" type) (cons "Content-Disposition" (string-append "attachment" (substring (named-inline name) 6 (string-length (named-inline name))))) '("Access-Control-Expose-Headers" . "Content-Disposition") '("Cache-Control" . "private, max-age=300") '("X-Content-Type-Options" . "nosniff")
                        (cons "Link" (string-append "<" (app-url) "api/v1/repos/" (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)) "/archive/" id "." link-kind "?rev=" id ">; rel=\"immutable\"")))))
    (cond
     ((not (commit-id directory id)) (unknown-reference ref))
     (else
      (when (and release count?) (count! repo release (caddr kind)))
      (if (equal? (rq-method rq) "HEAD") (make-answer 200 headers (u8vector))
       (make-answer 200 headers
        (lambda (req res)
          (stream! rq res headers (lambda (take) (written directory (string-append (hash-ref repo 'lower_name) "/") id (cadr kind) (cut drain <> take)))))))))))
(def (unknown-reference ref) (make-answer 404 '(("Content-Type" . "text/plain; charset=utf-8") ("X-Content-Type-Options" . "nosniff")) (string->utf8 (string-append "unrecognized repository reference: " ref "\n"))))
(def (without-slashes s) (list->string (map (lambda (c) (if (char=? c #\/) #\- c)) (string->list s))))
(def (count! repo release type)
  (in-transaction
   (lambda ()
     (if (value "SELECT id FROM repo_archive_download_count WHERE repo_id = ? AND release_id = ? AND type = ?" (id-of repo) (id-of release) type)
       (run! "UPDATE repo_archive_download_count SET count = count + 1 WHERE repo_id = ? AND release_id = ? AND type = ?" (id-of repo) (id-of release) type)
       (insert! "repo_archive_download_count" 'repo_id (id-of repo) 'release_id (id-of release) 'type type 'count 1)))))

(def (written directory prefix id kind take)
  (def (git where args (env []))
    (let-values (((code errors) (run-git where args #f take env: env))) (unless (eqv? code 0) (error "git could not make an archive" where errors))))
  (if (not (string=? kind "bundle"))
    (git directory (append ["archive"] (if (setting-on? "repository.PREFIX_ARCHIVE_FILES" #t) [(string-append "--prefix=" prefix)] []) [(string-append "--format=" kind) id]))
    ;; a bundle holds branches: a repository of its own, with one called "bundle" and this one's objects
    (let ((path (string-append "/tmp/forgerbil-bundle-" (hex-encode (random-bytes 12)))) (env [(string-append "GIT_OBJECT_DIRECTORY=" directory "/objects")]))
      (create-directory path)
      (unwind-protect
        (let (quietly (lambda args (let-values (((code errors) (run-git path args #f (lambda (out) (drain out void)) env: env))) (unless (eqv? code 0) (error "git could not make a bundle" errors)))))
          (quietly "init" "--bare" "--quiet" "--initial-branch=bundle") (quietly "update-ref" "refs/heads/bundle" (commit-id directory id))
          (git path ["bundle" "create" "--quiet" "-" "bundle" "HEAD"] env))
        (remove-folder path)))))
;; one of ours in /tmp, a few small files: links aren't followed
(def (remove-folder path)
  (for-each (lambda (n) (let (p (string-append path "/" n)) (if (eq? (file-info-type (file-info p #f)) 'directory) (remove-folder p) (delete-file p)))) (directory-files (list path: path ignore-hidden: 'dot-and-dot-dot)))
  (delete-directory path))
