;;; sourcehut.ss: what builds.sr.ht is sent when something is pushed: the repository's own manifest, told what to fetch (services/webhook/sourcehut/builds.go).
(import :std/string/misc "../text/patterns" "settings" "helpers" "git" "model" "../actions/yaml-tree")
(export builds-message manifest-path? adjusted-manifest)

;; a place inside of the repository, as Go's fs.ValidPath reads it
(def (manifest-path? s) (and (not (string=? s "")) (or (string=? s ".") (andmap (lambda (part) (not (member part '("" "." "..")))) (string-split* s #\/))) #t))
(def (string-split* s c) (let loop ((l (string->list s)) (now []) (out [])) (cond ((null? l) (reverse (cons (list->string (reverse now)) out))) ((char=? (car l) c) (loop (cdr l) [] (cons (list->string (reverse now)) out))) (else (loop (cdr l) (cons (car l) now) out)))))
(def query "mutation (
	$manifest: String!
	$tags: [String!]
	$note: String!
	$secrets: Boolean!
	$execute: Boolean!
	$visibility: Visibility!
) {
	submit(
		manifest: $manifest
		tags: $tags
		note: $note
		secrets: $secrets
		execute: $execute
		visibility: $visibility
	) {
		id
	}
}")

;; p: the payload of a push or of a new branch or tag; what else happens isn't told there
(def (builds-message meta kind p)
  (let* ((of (lambda (t k) (let (v (hash-get t k)) (if (string? v) v "")))) (repo (hash-ref p 'repository)) (ref (of p 'ref)) (path (of meta 'manifest_path)) (name (short-name ref)))
    (def (sent commit note)
      (let (m (with-catch (lambda (e) (cons 'fault (if (string? e) e (string-append "could not decode manifest " (object->string path))))) (lambda () (manifest-of (hash-ref repo 'id) commit path))))
        (if (and (pair? m) (eq? (car m) 'fault))
          (vector "error" (string-append (of repo 'full_name) ":" ref " " (cdr m)) "variables" (vector "manifest" "" "tags" (void) "note" "" "secrets" #f "execute" #f "visibility" ""))
          (vector "query" query
            "variables" (vector "manifest" (adjusted-manifest m [(of repo 'clone_url) (of repo 'ssh_url)] (or (eq? #t (hash-get repo 'private)) (setting-on? "repository.DISABLE_HTTP_GIT" #f)) commit ref)
                          "tags" [(of repo 'full_name) (string-append (kind-of ref) "/" name) path] "note" note "secrets" (eq? #t (hash-get meta 'secrets)) "execute" #t "visibility" (let (v (of meta 'visibility)) (if (string=? v "") "PRIVATE" v)))))))
    (case kind
      ((create) (sent (of p 'sha) (string-append (of p 'ref_type) " " name " created")))
      ((push) (let (head (hash-get p 'head_commit)) (if (hash-table? head) (sent (of head 'id) (of head 'message)) (error "unsupported webhook event"))))
      (else (error "unsupported webhook event")))))
(def (kind-of ref) (cond ((string-prefix? "refs/heads/" ref) "branch") ((string-prefix? "refs/tags/" ref) "tag") ((string-prefix? "refs/pull/" ref) "pull") ((string-prefix? "refs/for/" ref) "for") (else "")))
(def (short-name ref) (let (start (find (cut string-prefix? <> ref) '("refs/heads/" "refs/tags/" "refs/pull/" "refs/for/"))) (if start (substring ref (string-length start) (string-length ref)) ref)))

;; => its tree; raises words
(def (manifest-of id commit path)
  (let* ((quoted (object->string path)) (repo (or (repo-by-id id) (raise "could not open repository"))) (directory (repo-path repo)))
    (unless (and (rx-find "^[0-9a-f]{40,64}$" commit) (git-text directory "cat-file" "-e" (string-append commit "^{commit}"))) (raise (string-append "could not get commit " (object->string commit))))
    (let (e (and (manifest-path? path) (entry-at directory commit (string-split path #\/))))
      (unless e (raise (string-append "could not open manifest " quoted)))
      (unless (equal? (entry-type e) "blob") (raise (string-append "could not read manifest " quoted)))
      (let (t (parse-tree (text-of (blob directory e))))
        (unless (and (map? t) (listed-texts? (node-at t "sources")) (named-texts? (node-at t "environment"))) (raise (string-append "could not decode manifest " quoted)))
        t))))
(def (listed-texts? n) (or (null?* n) (and (seq? n) (andmap scalar? (node-items n)))))
(def (named-texts? n) (or (null?* n) (and (map? n) (andmap (lambda (p) (and (scalar? (car p)) (scalar? (cdr p)))) (node-value n)))))
;; addresses: over HTTP and SSH; the source that is this repository gets the commit, or is added
(def (adjusted-manifest t addresses ssh? commit ref)
  (let* ((at (lambda (s) (string-append s "#" commit))) (sources (map node-text (node-items (node-at t "sources")))) (found (find (cut member <> addresses) sources))
         (sources (if found (let loop ((l sources)) (if (string=? (car l) found) (cons (at found) (cdr l)) (cons (car l) (loop (cdr l))))) (append sources [(at (if ssh? (cadr addresses) (car addresses)))])))
         (environment (let (l (node-at t "environment")) (if (map? l) (map (lambda (p) (cons (node-value (car p)) (node-text (cdr p)))) (node-value l)) [])))
         (ours [(cons "BUILD_SUBMITTER" "forgejo") (cons "BUILD_SUBMITTER_URL" (app-url)) (cons "GIT_REF" ref)]))
    (string-append
     (node->text (in-order (node-with (node-with t "sources" (seq (map (cut scalar <>) sources))) "environment"
                            (omap (map (lambda (p) (cons (scalar (car p)) (scalar (cdr p)))) (list-sort (lambda (a b) (string<? (car a) (car b))) (append (filter (lambda (p) (not (assoc (car p) ours))) environment) ours)))))))
     "\n")))
;; as Forgejo writes it: these two, then the rest by name
(def (in-order t)
  (let* ((name (lambda (p) (node-value (car p)))) (first? (lambda (p) (member (name p) '("sources" "environment")))) (l (node-value t)))
    (omap (append (append-map* (lambda (n) (filter (lambda (p) (equal? (name p) n)) l)) '("sources" "environment")) (list-sort (lambda (a b) (string<? (name a) (name b))) (filter (lambda (p) (not (first? p))) l))))))
(def (append-map* f l) (if (null? l) [] (append (f (car l)) (append-map* f (cdr l)))))
