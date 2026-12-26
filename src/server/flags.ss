;;; flags.ss: marks an administrator puts on a repository ([repository] ENABLE_FLAGS): /<owner>/<name>/flags and the API's repos/:/:/flags
;;; (models/repo/repo_flags.go, routers/web/repo/flags, routers/api/v1/repo/flags.go). Only administrators see or change them.
(import :std/net/http/server :std/string/misc "../template/value" "settings" "locale" "helpers" "db" "model" "web" "page" "repo" "api" (only-in "issue-forms" define-form! sign-in-first)
        (only-in "api-read" ok) (only-in "api-write" nothing) (only-in "settings-pages" told) (only-in "api-admin" admin!) (only-in "issue-write" id-of))
(export flags-on?)

(def (flags-on?) (setting-on? "repository.ENABLE_FLAGS" #f))
(def (settable) (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split (setting "repository.SETTABLE_FLAGS" "") #\,))))
(def (once l) (let loop ((l l) (out [])) (cond ((null? l) (reverse out)) ((member (car l) out) (loop (cdr l) out)) (else (loop (cdr l) (cons (car l) out))))))
(def (add! repo name) (run! "INSERT INTO forgejo_repo_flag (repo_id, name) VALUES (?, ?)" (id-of repo) name))
(def (replace! repo names)                  ; those that stay keep their place
  (in-transaction
    (lambda ()
      (let (had (flags-of repo))
        (for-each (lambda (name) (unless (member name names) (remove! repo name))) had)
        (for-each (lambda (name) (unless (member name had) (add! repo name))) (once names))))))
(def (remove! repo name) (run! "DELETE FROM forgejo_repo_flag WHERE repo_id = ? AND name = ?" (id-of repo) name))
(def (fits? name) (<= 1 (string-length name) 255))

;;; The page
(def (values-of form name) (filter-map (lambda (p) (and (string=? (car p) name) (or (cdr p) ""))) form))
(define-repo-page! "flags"
  (lambda (rq repo o mode directory refs home rest)
    (cond ((or (pair? rest) (not (flags-on?))) (no-such-page rq)) ((not (rq-user rq)) (sign-in-first rq)) ((not (on? (hash-ref (rq-user rq) 'is_admin))) (no-such-page rq))
          (else
           (let ((had (flags-of repo)) (l (make-hash-table-string)))
             (for-each (lambda (name) (hash-put! l name #f)) (settable)) (for-each (lambda (name) (hash-put! l name #t)) had)
             (put! rq 'IsRepoFlagsPage #t 'PageIsAdmin #t 'Title (tr-text "repo.admin.manage_flags") 'Flags l)
             (page rq 200 "repo/flags"))))))
(define-form! "flags"
  (lambda (rq u repo o mode directory rest form)
    (if (or (pair? rest) (not (flags-on?)) (not (on? (hash-ref u 'is_admin)))) (if (or (pair? rest) (not (flags-on?))) (not-found rq) (plain 403 ""))
      (let ((names (values-of form "flags")) (known (append (settable) (flags-of repo)))) ; the page offers no others
        (if (andmap (lambda (n) (and (fits? n) (member n known))) names)
          (begin (replace! repo names) (told rq (string-append (repo-link repo) "/flags") "success" (tr-text "repo.admin.flags_replaced")))
          (told rq (string-append (repo-link repo) "/flags") "error" (tr-text "repo.admin.failed_to_replace_flags")))))))

;;; The API
(def (define-flags! method pattern handler)
  (define-api! method (string-append "repos/:/:/flags" pattern) ["repository" "admin"]
    (lambda (c owner name . rest) (unless (flags-on?) (missing)) (enter-repo! c owner name) (admin! c) (apply handler c (call-repo c) rest))))
(def (total! c n) (header! c "X-Total-Count" (number->string n)) (header! c "Access-Control-Expose-Headers" "X-Total-Count"))
(def (flag! name) (unless (fits? name) (stop 422 "A flag's name has 1 to 255 letters.")) name)
(define-flags! "GET" "" (lambda (c repo) (let (l (list-sort string<? (flags-of repo))) (total! c (length l)) (ok l))))
(define-flags! "PUT" "" (lambda (c repo) (let (l ((body c '(("flags" texts))) "flags" [])) (for-each flag! l) (replace! repo l) (nothing 204))))
(define-flags! "DELETE" "" (lambda (c repo) (replace! repo []) (nothing 204)))
(define-flags! "GET" "/:" (lambda (c repo name) (if (member name (flags-of repo)) (nothing 204) (missing))))
(define-flags! "PUT" "/:" (lambda (c repo name) (flag! name) (in-transaction (lambda () (unless (member name (flags-of repo)) (add! repo name)))) (nothing 204)))
(define-flags! "DELETE" "/:" (lambda (c repo name) (in-transaction (lambda () (remove! repo name))) (nothing 204)))
