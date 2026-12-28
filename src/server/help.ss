;;; help.ss: /-/help, the manual inside the server: the pages of docs/ that `make doc` makes a site of (src/text/manual.ss), in the frame of
;;; all other pages. They came with the program, into <assets>/manual, and nothing else is ever opened: an address is looked up among the names in
;;; docs/nav.ss, never made into a file's. Where the manual says code.example.org a server shows its own address.
(import :std/string/misc "../text/patterns" "../text/manual" "../template/value" "settings" "locale" "helpers" "web" (only-in "git" remembered))
(export help-page)

(def folder (getenv "FORGERBIL_MANUAL" (string-append (assets) "/manual")))
(def there? (delay (and (file-exists? (string-append folder "/docs/nav.ss")) (begin (manual-folder folder) #t))))
(def (address id) (if (string=? id "index") "/-/help" (string-append "/-/help/" id)))

;; in HTML and in what is typed into a shell: only what an address is made of
(def (host-of url) (let (m (rx-find "^https?://([A-Za-z0-9.:\\[\\]-]+)" url)) (and m (cadr m))))
(def (as-here s)
  (let ((root (rx-replace "/+$" (app-url) "")) (ssh (setting "server.SSH_DOMAIN" (setting "server.DOMAIN" "localhost"))))
    (def (plain? s) (rx-find "^[A-Za-z0-9.:/_~\\[\\]-]+$" s))
    (if (not (and (host-of root) (plain? root) (plain? ssh))) s
      (text-subst (text-subst (text-subst s "https://code.example.org" root) "@code.example.org" (string-append "@" ssh)) "code.example.org" (host-of root)))))
(def (kept key make) (remembered (cons 'help key) make))

;; rest: what follows /-/help
(def (help-page rq rest)
  (let* ((there? (force there?)) (asked (query rq "q")) (p (and there? (cond ((null? rest) (manual-page "index")) ((and (null? (cdr rest)) (not (string=? (car rest) "index"))) (manual-page (car rest))) (else #f)))))
    (cond
     ((not p) (not-found rq))
     (else
      (put! rq 'Title (tr-text "help") 'PageIsHelp #t 'Keyword asked 'Nav (html (nav-html (and (string=? asked "") p) address)))
      (if (string=? (string-trim asked) "")
        (let (id (page-id p))
          (unless (string=? id "index") (put! rq 'Title (string-append (page-title p) " - " (tr-text "help"))))
          (put! rq 'Content (html (kept id (lambda () (as-here (page-html p address))))) 'Contents (html (contents-html p)) 'Pager (html (pager-html p address))))
        (put! rq 'IsSearch #t 'Found (map (lambda (f) (new-object 'HelpFound 'Link (address (page-id (car f))) 'Title (page-title (car f)) 'Around (as-here (cdr f)))) (search-pages asked))))
      (page rq 200 "help/page")))))
