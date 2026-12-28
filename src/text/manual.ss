;;; manual.ss: the manual, docs/ and parts of README.md and AGENTS.md, as pages: the same HTML for the site that `make doc` writes (tools/doc.ss) and for
;;; the server's own help (src/server/help.ss). docs/nav.ss says which pages there are and in which order. All of it is our own text, so nothing is
;;; sanitized: never give this anything from outside.
(import :std/string/misc :std/text/markup/md :std/text/markup/xml :std/text/markup/html :std/net/uri "lists" "patterns" "../highlight/lexer")
(export manual-folder manual-title manual-sections manual-pages manual-page page-id page-title page-section page-source page-html page-headings page-words nav-html contents-html pager-html search-pages manual-faults)

(def folder ".")                            ; has README.md, AGENTS.md and docs/
(def (manual-folder new) (set! folder new) (set! read-in #f))
(def (file name) (string-append folder "/" name))
(def (whole-text path) (call-with-input-file [path: path char-encoding: 'UTF-8] (lambda (p) (let (s (read-line p #f)) (if (string? s) s "")))))

;; id: in the address; source: the file; part: the heading of the part of it that is the page, or #f
(defstruct page (id title section source part made headings* words*) final: #t)
(def read-in #f)                            ; (title sections pages), when it was first asked for
(def reading (make-mutex 'manual))
(def (in-turn thunk) (dynamic-wind (lambda () (mutex-lock! reading)) thunk (lambda () (mutex-unlock! reading))))
(def (manual) (or read-in (in-turn (lambda () (or read-in (let (m (read-manual)) (set! read-in m) m))))))
(def (manual-title) (car (manual)))
(def (manual-sections) (cadr (manual)))     ; ((title page …) …)
(def (manual-pages) (caddr (manual)))
(def (manual-page id) (find (lambda (p) (string=? (page-id p) id)) (manual-pages)))

;; docs/nav.ss: (title (section page …) …); a page: "id", then docs/id.md is its file, or (id file) or (id file part)
(def (read-manual)
  (let* ((nav (call-with-input-file (file "docs/nav.ss") read))
         (sections (map (lambda (s)
                          (cons (car s)
                                (map (lambda (p)
                                       (let* ((l (if (string? p) [p (string-append "docs/" p ".md")] p)) (part (and (pair? (cddr l)) (caddr l))) (text (page-text (cadr l) part)))
                                         (make-page (car l) (or part (title-of text)) (car s) (cadr l) part #f #f #f)))
                                     (cdr s))))
                        (cdr nav))))
    [(car nav) sections (append-all (map cdr sections))]))
(def (title-of text) (let (m (rx-find "(?:^|\n)# ([^\n]+)" text)) (if m (cadr m) "")))

;;; Its Markdown

(def (lines-of s) (string-split s #\newline))
(def (fence? l) (and (rx-find "^ *(?:```|~~~)" l) #t))
;; the lines, each with whether it is in a block of code
(def (told-apart lines) (let loop ((l lines) (in? #f) (out [])) (if (null? l) (reverse out) (let (f? (fence? (car l))) (loop (cdr l) (if f? (not in?) in?) (cons (cons (car l) (or in? f?)) out))))))
(def (heading-level l) (let (m (rx-find "^(#+) " l)) (if m (string-length (cadr m)) 0)))
(def (page-text source part)
  (let (text (whole-text (file source)))
    (if (not part) text
      (let loop ((l (told-apart (lines-of text))) (level #f) (out []))
        (def h (if (or (null? l) (cdar l)) 0 (heading-level (caar l))))
        (cond ((null? l) (unless level (error (string-append source " has no part called " part))) (string-join (if (string=? source "AGENTS.md") (append-all (map in-points (reverse out))) (reverse out)) "\n"))
              ((not level) (if (and (> h 0) (string=? (substring (caar l) (+ h 1) (string-length (caar l))) part)) (loop (cdr l) h [(string-append "# " part)]) (loop (cdr l) #f out)))
              ((and (> h 0) (<= h level)) (loop [] level out))
              ((> h 0) (loop (cdr l) level (cons (substring (caar l) (- level 1) (string-length (caar l))) out))) ; its headings one or more levels higher
              (else (loop (cdr l) level (cons (caar l) out))))))))
;; "Known differences in X: a; b; c." of AGENTS.md as a heading and points: it is easier read so
(def (in-points l)
  (let (m (rx-find "^Known differences? ((?:in|with|for) [^:]{1,90}): (.*)$" l))
    (if (not m) [l ""]
      (let (points (parted (caddr m)))
        (cons* (string-append "## " (first-large (cadr m))) "" (map (lambda (s) (string-append "- " (string-trim s))) points))))))
(def (first-large s) (let (s (rx-replace "^(?:in|with|for) (?:the )?" s "")) (string-append (string-upcase (substring s 0 1)) (substring s 1 (string-length s)))))
(def (parted s)                             ; at each ";" that isn't in brackets or code
  (let loop ((i 0) (from 0) (depth 0) (code? #f) (out []))
    (if (= i (string-length s)) (reverse (cons (substring s from i) out))
      (let (c (string-ref s i))
        (cond ((char=? c #\`) (loop (+ i 1) from depth (not code?) out)) (code? (loop (+ i 1) from depth code? out))
              ((memv c '(#\( #\[)) (loop (+ i 1) from (+ depth 1) #f out)) ((memv c '(#\) #\])) (loop (+ i 1) from (max 0 (- depth 1)) #f out))
              ((and (char=? c #\;) (= depth 0)) (loop (+ i 1) (+ i 1) 0 #f (cons (substring s from i) out))) (else (loop (+ i 1) from depth #f out)))))))

;;; HTML

(def dialect (new-md-dialect base: gfm heading-ids: #f task-lists?: #f front-matter?: #f))
(def (element name attributes children) (make-html-element name (map (lambda (a) (make-html-attribute (car a) (cdr a))) attributes) children))
(def (attributes n) (map (lambda (a) (cons (XMLName-local (XMLAttribute-name a)) (XMLAttribute-value a))) (XMLElement-attributes n)))
(def (name-of n) (if (XMLElement? n) (XMLName-local (XMLElement-name n)) ""))
(def (words-of n) (cond ((XMLText? n) (XMLText-data n)) ((XMLElement? n) (string-concatenate (map words-of (XMLElement-children n)))) (else "")))
(def (escaped s) (text-subst (text-subst (text-subst (text-subst s "&" "&amp;") "<" "&lt;") ">" "&gt;") "\"" "&quot;"))
;; as the forge itself makes them (heading-id in markup.ss), so that a link works here and there
(def (anchor-of text)
  (call-with-output-string
   (lambda (out)
     (let loop ((l (string->list text)) (dash? #f) (any? #f))
       (unless (null? l)
         (let (c (car l))
           (if (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_)) (begin (when (and dash? any?) (write-char #\- out)) (write-char (char-downcase c) out) (loop (cdr l) #f #t))
             (loop (cdr l) #t any?))))))))

;; The HTML has links to other pages as "page:<id>#<part>": `placed` makes addresses of them. Beside it what is wrong with it is kept, and its
;; headings: ((level id text) …)
(def (make! p)
  (let ((ids (make-hash-table-string)) (headings []))
    (def (new-id text) (let (base (anchor-of text)) (let try ((id base) (n 1)) (if (hash-get ids id) (try (string-append base "-" (number->string n)) (+ n 1)) (begin (hash-put! ids id #t) id)))))
    (def (inner n) (append-all (map dress (XMLElement-children n))))
    (def (dress n)                          ; => nodes
      (let (name (name-of n))
        (cond
         ((not (XMLElement? n)) [n])
         ((rx-find "^h([1-6])$" name)
          => (lambda (m) (let* ((text (words-of n)) (id (new-id text)))
                           (set! headings (cons [(string->number (cadr m)) id text] headings))
                           [(element name [(cons "id" id)] (append (inner n) (if (string=? name "h1") [] [(element "a" [(cons "class" "to-here") (cons "href" (string-append "#" id)) (cons "aria-label" "Link to this part")] [])])))])))
         ((string=? name "a") [(element "a" (map (lambda (a) (if (string=? (car a) "href") (cons "href" (link-from p (cdr a))) a)) (attributes n)) (inner n))])
         ((string=? name "pre") [(code-block n)])
         ((string=? name "table") [(element "div" '(("class" . "table-box")) [(element "table" [] (inner n))])]) ; a wide one is moved by itself
         (else [(element name (attributes n) (inner n))]))))
    (let* ((made (html->string (md->html-fragment (string->md (page-text (page-source p) (page-part p)) dialect: dialect))))
           (nodes (append-all (map dress (read-html-fragment made scripting?: #t)))) (html (html->string nodes)))
      (set! (page-headings* p) (reverse headings))
      (set! (page-words* p) (rx-replace* "[ \n\t]+" (string-join (map words-of nodes) " ") " "))
      (set! (page-made p) html))))
(def (made p) (unless (page-made p) (make! p)) p)
(def (page-headings p) (page-headings* (made p)))
(def (page-words p) (page-words* (made p)))

(def (code-block n)
  (let* ((c (find (lambda (c) (string=? (name-of c) "code")) (XMLElement-children n))) (class (or (and c (let (a (assoc "class" (attributes c))) (and a (cdr a)))) "")) (m (rx-find "^language-([\\w+#.-]+)" class))
         (language (if m (cadr m) "text")) (lexer (and m (lexer-named language))) (code (words-of (or c n))))
    (element "pre" '(("class" . "code-block"))
      [(element "code" [(cons "class" (string-append "chroma language-" language " display"))]
         (if lexer (map (lambda (t) (if (string=? (car t) "") (XMLText (cdr t)) (element "span" [(cons "class" (car t))] [(XMLText (cdr t))]))) (code->tokens lexer code)) [(XMLText code)]))])))

;;; Links

(def home "https://git.cons.io/mighty-gerbils/forgerbil/src/branch/main/") ; the files that aren't pages
(def (whole-link? s) (and (rx-find "^[a-z][a-z0-9+.-]*:" s) #t))
(def (folded path) (let loop ((l (string-split path #\/)) (out [])) (cond ((null? l) (string-join (reverse out) "/")) ((member (car l) '("" ".")) (loop (cdr l) out)) ((string=? (car l) "..") (loop (cdr l) (if (pair? out) (cdr out) out))) (else (loop (cdr l) (cons (car l) out))))))
;; the page that has this part of a file: for docs/ the file's, for README.md the one with that heading
(def (page-with source anchor)
  (let (l (filter (lambda (p) (string=? (page-source p) source)) (manual-pages)))
    (or (find (lambda (p) (not (page-part p))) l)
        (and (not (string=? anchor "")) (find (lambda (p) (or (string=? anchor (anchor-of (page-part p))) (member anchor (parts-of p)))) l)))))
(def (parts-of p) (filter-map (lambda (l) (and (not (cdr l)) (> (heading-level (car l)) 0) (anchor-of (rx-replace* "[`*]" (car l) "")))) (told-apart (lines-of (page-text (page-source p) (page-part p))))))
(def (link-from p s)
  (if (whole-link? s) s
    (let* ((cut (string-index s #\#)) (path (if cut (substring s 0 cut) s)) (anchor (if cut (substring s (+ cut 1) (string-length s)) ""))
           (folder (let (at (string-rindex (page-source p) #\/)) (if at (substring (page-source p) 0 (+ at 1)) "")))
           (source (if (string=? path "") (page-source p) (folded (string-append folder path)))) (to (if (and (string=? path "") (member anchor (parts-of p))) p (page-with source anchor))) (tail (if (string=? anchor "") "" (string-append "#" anchor))))
      (if to (string-append "page:" (page-id to) (if (and (page-part to) (string=? anchor (anchor-of (page-part to)))) "" tail)) (string-append home source tail)))))
;; address: a page's id => where it is
(def (placed html address)
  (let loop ((l (rx-all "\"page:([a-z0-9-]+)" html)) (from 0) (out []))
    (if (null? l) (string-concatenate (reverse (cons (substring html from (string-length html)) out)))
      (let ((whole (caar l)) (id (cadar l))) (loop (cdr l) (cdr whole) (cons* (address (substring html (car id) (cdr id))) "\"" (substring html from (car whole)) out))))))
(def (page-html p address) (placed (page-made (made p)) address))

;; what is wrong with the pages: links that lead nowhere. => texts
(def (manual-faults)
  (append-all
   (map (lambda (p)
          (filter-map (lambda (m)
                        (let* ((s (substring (page-made p) (caadr m) (cdadr m))) (cut (string-index s #\#)) (to (if cut (substring s 0 cut) s)) (anchor (and cut (substring s (+ cut 1) (string-length s)))) (say (lambda () (string-append (page-source p) " (" (page-id p) "): " s))))
                          (cond ((string-prefix? "page:" to) (let (t (manual-page (substring to 5 (string-length to)))) (and (or (not t) (and anchor (not (assoc-part anchor t)))) (say))))
                                ((string=? to "") (and (not (assoc-part anchor p)) (say)))
                                ((string-prefix? home to) (and (or anchor (not (file-exists? (file (substring to (string-length home) (string-length to)))))) (say)))
                                (else #f))))
                      (rx-all " href=\"([^\"]*)\"" (page-made (made p)))))
        (manual-pages))))
(def (assoc-part anchor p) (find (lambda (h) (string=? (cadr h) anchor)) (page-headings p)))

;;; What is around a page. address: a page's id => where it is

(def (nav-html now address)
  (string-concatenate
   (map (lambda (s)
          (string-append "<h2>" (escaped (car s)) "</h2>\n<ul>\n"
            (string-concatenate (map (lambda (p) (string-append "<li><a href=\"" (address (page-id p)) "\"" (if (and now (string=? (page-id p) (page-id now))) " aria-current=\"page\"" "") ">" (escaped (page-title p)) "</a></li>\n")) (cdr s))) "</ul>\n"))
        (manual-sections))))
(def (contents-html p)                      ; "": too few to need it
  (let (l (filter (lambda (h) (= (car h) 2)) (page-headings p)))
    (if (or (null? l) (null? (cdr l))) "" (string-append "<ul>\n" (string-concatenate (map (lambda (h) (string-append "<li><a href=\"#" (cadr h) "\">" (escaped (caddr h)) "</a></li>\n")) l)) "</ul>\n"))))
(def (pager-html p address)
  (let loop ((l (manual-pages)) (before #f))
    (cond ((null? l) "") ((not (eq? (car l) p)) (loop (cdr l) (car l)))
          (else (let (one (lambda (q class words) (if q (string-append "<a class=\"" class "\" href=\"" (address (page-id q)) "\"><small>" words "</small> " (escaped (page-title q)) "</a>") "<span></span>")))
                  (string-append (one before "before" "Before") (one (and (pair? (cdr l)) (cadr l)) "after" "Next")))))))

;;; Finding: every word has to be there, in any case; those in a title first, then those in a heading. tools/doc/search.js does the same
;; => ((page . the text around the first place) …)
(def (search-pages asked)
  (let (words (filter (lambda (s) (not (string=? s ""))) (string-split (string-downcase (rx-replace* "[ \t\n]+" (if (> (string-length asked) 200) (substring asked 0 200) asked) " ")) #\space)))
    (if (null? words) []
      (let* ((in? (lambda (s) (andmap (lambda (w) (string-contains s w)) words)))
             (rank (lambda (p) (cond ((in? (string-downcase (page-title p))) 0) ((ormap (lambda (h) (in? (string-downcase (caddr h)))) (page-headings p)) 1) ((in? (string-downcase (page-words p))) 2) (else #f))))
             (found (filter car (map (lambda (p) (cons (rank p) p)) (manual-pages)))))
        (map (lambda (f) (cons (cdr f) (around (page-words (cdr f)) (car words)))) (append-all (map (lambda (n) (filter (lambda (f) (= (car f) n)) found)) '(0 1 2))))))))
(def (around s word)
  (let* ((at (or (string-contains (string-downcase s) word) 0)) (from (max 0 (- at 60))) (to (min (string-length s) (+ at 140))))
    (string-append (if (> from 0) "…" "") (substring s from to) (if (< to (string-length s)) "…" ""))))
