;;; make.ss [OUT]: writes the manual as a site into OUT (build/doc): `make doc` starts it. The pages are those of the server's own help
;;; (src/text/manual.ss); here they get a frame that needs neither server nor script. It ends with 1 when a link leads nowhere.
(import :std/encoding/json :std/string/misc "../../src/text/lists" "../../src/text/patterns" "../../src/text/manual")

(def (write-file path s) (call-with-output-file [path: path char-encoding: 'UTF-8 create: 'maybe truncate: #t] (cut write-string s <>)))
(def (address id) (string-append id ".html"))
(def forge "https://git.cons.io/mighty-gerbils/forgerbil")
(def (escaped s) (text-subst (text-subst (text-subst s "&" "&amp;") "<" "&lt;") "\"" "&quot;"))
(def (frame p)
  (let* ((start? (string=? (page-id p) "index")) (contents (contents-html p)))
    (string-append "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<title>"
      (if start? "Forgerbil: a forge in Gerbil Scheme" (string-append (escaped (page-title p)) " - Forgerbil"))
      "</title>\n<link rel=\"icon\" href=\"favicon.svg\" type=\"image/svg+xml\">\n<link rel=\"stylesheet\" href=\"site.css\">\n</head>\n<body>\n<a class=\"skip\" href=\"#content\">To the text</a>\n"
      "<header><a class=\"home\" href=\"index.html\"><img src=\"logo.svg\" width=\"36\" height=\"36\" alt=\"\"> Forgerbil</a>\n<form id=\"search\" role=\"search\" hidden><input type=\"search\" name=\"q\" placeholder=\"Search the manual\" aria-label=\"Search the manual\" autocomplete=\"off\"></form>\n<a href=\"" forge "\">Source</a> <a href=\"" forge "/releases/latest\">Download</a></header>\n"
      "<div class=\"columns\">\n<nav class=\"pages\" aria-label=\"Pages\"><details open><summary>All pages</summary>\n" (nav-html p address) "</details></nav>\n<main id=\"content\">\n<div id=\"found\" hidden></div>\n<article>\n" (page-html p address)
      "</article>\n<nav class=\"pager\" aria-label=\"Before and next\">" (pager-html p address) "</nav>\n<p class=\"source\"><a href=\"" forge "/src/branch/main/" (page-source p) "\">The text of this page</a></p>\n</main>\n"
      (if (string=? contents "") "" (string-append "<nav class=\"contents\" aria-label=\"On this page\"><h2>On this page</h2>\n" contents "</nav>\n"))
      "</div>\n<footer>Forgerbil is free software under the GPL, version 3 or later, and not made or endorsed by the Forgejo project.</footer>\n<script src=\"search-text.js\" defer></script>\n<script src=\"search.js\" defer></script>\n</body>\n</html>\n")))

(def (main (out "build/doc"))
  (manual-folder ".")
  (create-directory* out)
  (for-each (lambda (p) (write-file (string-append out "/" (page-id p) ".html") (frame p))) (manual-pages))
  (for-each (lambda (from) (copy-file* from (string-append out "/" (path-strip-directory from)))) '("tools/doc/site.css" "tools/doc/search.js" "assets/img/logo.svg" "assets/img/favicon.svg"))
  (let (l (map (lambda (p) (hash (id (page-id p)) (title (page-title p)) (section (page-section p)) (source (page-source p)) (headings (map caddr (page-headings p))))) (manual-pages)))
    (write-file (string-append out "/index.json") (json->string l))
    ;; a script, not only JSON: a browser doesn't let a page opened from a folder read files
    (write-file (string-append out "/search-text.js") (string-append "window.manual=" (text-subst (json->string (map (lambda (p h) (hash-put! h 'text (page-words p)) h) (manual-pages) l)) "</" "<\\/") ";\n")))
  (let (faults (manual-faults))
    (for-each (lambda (s) (displayln "leads nowhere: " s)) faults)
    (displayln (length (manual-pages)) " pages in " out)
    (exit (if (null? faults) 0 1))))
(def (copy-file* from to) (when (file-exists? to) (delete-file to)) (copy-file from to))
(apply main (let (l (member "--" (command-line))) (if l (cdr l) [])))
