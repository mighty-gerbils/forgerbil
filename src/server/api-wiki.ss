;;; api-wiki.ss: wikis by the API (routers/api/v1/repo/wiki.go). The changes are wiki.ss's; who may is asked here, of call-mode.
(import :std/string/misc "../text/patterns" :std/encoding/base64
        "../template/value" "settings" "helpers" "db" "git" "model" "web" "repo" "wiki" "api" "api-objects" (only-in "api-read" code ok) (only-in "api-write" nothing refuse) (only-in "api-code" content-of))
(export #t)

(def (rfc3339-utc at) (rfc3339 (make-moment at "+0000")))
(def (commit-told c)
  (let (who (lambda (name email at) (vector "name" name "email" email "date" (rfc3339-utc at))))
    (vector "sha" (commit-hash c) "author" (who (commit-author-name c) (commit-author-email c) (commit-author-time c)) "commiter" (who (commit-committer-name c) (commit-committer-email c) (commit-committer-time c)) "message" (commit-message c))))
(def (about-page c web directory id name)
  ["title" (title-of web) "html_url" (string-append (repo-page-url (call-repo c)) "/wiki/" web) "sub_url" web "last_commit" (commit-told (read-commit directory (last-change directory id name)))])
;; use: (lambda (directory commit) …)
(def (in-wiki c use) (let* ((w (as-wiki (call-repo c))) (id (wiki-head w))) (if id (use (repo-path w) id) (missing))))
(def (named c) (flat (raw-below (call-rq c) 7)))
(def (whole-page c web)
  (in-wiki c
    (lambda (directory id)
      (let* ((e (or (page-here directory id web) (missing))) (most (or (string->number (setting "api.DEFAULT_MAX_BLOB_SIZE" "10485760")) 0)) (told (lambda (e) (if (and e (<= (or (entry-size e) 0) most)) (base64-encode (blob directory e)) ""))) (part (lambda (name) (told (page-here directory id name)))))
        (list->vector (append (about-page c web directory id (entry-name e)) ["content_base64" (told e) "commit_count" (changes-of directory id (entry-name e)) "sidebar" (part "_Sidebar") "footer" (part "_Footer")]))))))

(define-repo-api! "wiki/pages" code 5
  (lambda (c)
    (in-wiki c
      (lambda (directory id)
        (let* ((all (list-tree directory id)) (size (page-size c)) (here (first-ones size (let loop ((l all) (n (* size (- (page-at c) 1)))) (if (or (null? l) (<= n 0)) l (loop (cdr l) (- n 1)))))))
          (paged! c (length all) #f)
          (ok (filter-map (lambda (e) (let (web (and (equal? (entry-mode e) "100644") (web-of (entry-name e)))) (and web (list->vector (about-page c web directory id (entry-name e)))))) here)))))))
(define-repo-api! "wiki/page/:" code 5 (lambda (c _) (ok (whole-page c (named c)))))
(define-repo-api! "wiki/revisions/:" code 5
  (lambda (c _)
    (in-wiki c
      (lambda (directory id)
        (let* ((e (or (page-here directory id (named c)) (missing))) (count (changes-of directory id (entry-name e))))
          (paged! c count #f)
          (ok (vector "commits" (map (lambda (i) (commit-told (read-commit directory i))) (history-of directory id (entry-name e) 50 (page-at c))) "count" count)))))))

(def (wiki-writer! c) (unless (can? (call-mode c) (call-repo c) 5 2) (refuse "user should have a permission to write to a repo")))
(def wiki-fields '(("title" text) ("content_base64" text) ("message" text)))
(def (changed! c what old new bytes message)
  (let (done (change-wiki! (call-user c) (call-repo c) what old new bytes message))
    (case done
      ((reserved) (stop 400 (string-append "wiki title is reserved [title: " new "]"))) ((there) (stop 400 (string-append "wiki page already exists [title: " (file-of new) "]"))) ((missing) (missing))
      ((wrong) (stop 422 "git can't keep a page by this name.")) ((moved) (stop 409 "The wiki changed meanwhile.")) (else done))))
(define-repo-change! "POST" "wiki/new" code 5
  (lambda (c)
    (wiki-writer! c)
    (let* ((given (body c wiki-fields limit: 41943040)) (title (given "title" "")) (message (given "message" "")))
      (when (string=? (string-trim title) "") (stop 400 "emptyTitle"))
      (json 201 (whole-page c (changed! c "created" #f (web-from-title title) (content-of (given "content_base64" "")) (if (string=? message "") (string-append "Add " (quoted title)) message)))))))
(define-repo-change! "PATCH" "wiki/page/:" code 5
  (lambda (c _)
    (wiki-writer! c)
    (let* ((given (body c wiki-fields limit: 41943040)) (old (named c)) (title (given "title" "")) (new (if (string=? (string-trim title) "") old (web-from-title title))) (message (given "message" "")))
      (in-wiki c (lambda (directory id) (unless (page-here directory id old) (missing))))
      (ok (whole-page c (changed! c "edited" old new (content-of (given "content_base64" "")) (if (string=? message "") (string-append "Update " (quoted new)) message)))))))
(define-repo-change! "DELETE" "wiki/page/:" code 5
  (lambda (c _) (wiki-writer! c) (let (old (named c)) (changed! c "deleted" old #f #f (string-append "Delete page " (quoted old))) (nothing 204))))
