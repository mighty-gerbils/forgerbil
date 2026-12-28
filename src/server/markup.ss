;;; markup.ss: Markdown as Forgejo shows it (modules/markup/markdown and html.go).
;;; Not yet: colours in code, and links for @names, #numbers and commit ids.
(import "../text/lists" (only-in :std/net/uri uri-decode) :std/text/markup/md (only-in :std/text/markup/base/ast markup-container? markup-container-children markup-container-children-set! markup-soft-break? markup-document? markup-document-footnotes markup-link? markup-link-destination markup-image? markup-image-destination markup-node-attributes markup-attribute-value markup-textual-text markup-textual-text-set!) :std/text/markup/xml :std/text/markup/html "../text/patterns" "../text/bounded" :std/string/misc
        (only-in "db" in-one?) (only-in "colours" block-tokens) "../template/value" "settings" "locale" "helpers" "sanitize" "org")
(export markdown->html org-text->html html-text->html (struct-out links) emoji-html title-html with-aliases emoji-of references-in mentions-in reading reading-within (struct-out names))

;; base: /owner/repo; branch: "branch/main", "" or, for pages of its wiki, wiki; folder: where the file is; file?: a file of the repository
(defstruct links (base branch folder file?) final: #t)


;;; Addresses

(def (absolute? s) (or (rx-find "^[A-Za-z][A-Za-z0-9-]*://" s) (string-prefix? "//" s)))
(def (scheme? s) (rx-find "^[A-Za-z][A-Za-z0-9+.-]*:" s))
(def (folded path)                          ; without . and ..
  (let loop ((parts (string-split path #\/)) (out []))
    (cond ((null? parts) (let (s (join (reverse out))) (if (and (string-suffix? "/" path) (pair? out)) (string-append s "/") s)))
          ((member (car parts) '("" ".")) (loop (cdr parts) out)) ((string=? (car parts) "..") (loop (cdr parts) (if (pair? out) (cdr out) out))) (else (loop (cdr parts) (cons (car parts) out))))))
(def (join l) (if (null? l) "" (let loop ((l (cdr l)) (s (car l))) (if (null? l) s (loop (cdr l) (string-append s "/" (car l)))))))
(def (encoded s)                            ; what isn't allowed in an address as it is
  (call-with-output-string
   (lambda (out)
     (for-each (lambda (b) (if (and (< 32 b 127) (not (memv b '(34 60 62 92 94 96 123 124 125)))) (write-char (integer->char b) out)
                               (begin (write-char #\% out) (display (string-upcase (pad (number->string b 16) 2 #f #t)) out))))
               (u8vector->list (string->utf8 s))))))
(def (url-join base rel)                    ; base: a path here, or a whole address
  (cond
   ((scheme? rel) rel)
   ((rx-find "^(?i:https?)://[^/]*" base) => (lambda (m) (string-append (car m) (url-join (substring base (string-length (car m)) (string-length base)) rel))))
   (else
    (let* ((m (rx-find "^([^?#]*)(.*)$" rel)) (path (cadr m)) (path (if (and (string-suffix? "/" path) (not (string=? path "/"))) (substring path 0 (- (string-length path) 1)) path)))
      (string-append "/" (encoded (folded (if (string-prefix? "/" path) path (string-append base "/" path)))) (encoded (caddr m)))))))
(def (place l kind root?)
  (cond
   ((eq? (links-branch l) 'wiki) (string-append (links-base l) (if (string=? kind "media") "/wiki/raw" "/wiki")))
   ((string=? (links-branch l) "") (links-base l))
   (else (string-append (links-base l) "/" kind "/" (links-branch l) (if (or root? (string=? (links-folder l) "")) "" (string-append "/" (path-escape-segments (links-folder l))))))))
(def (without-slashes s) (if (string-prefix? "/" s) (without-slashes (substring s 1 (string-length s))) s))
(def (link-address l s)
  (cond ((string=? s "") s) ((char=? (string-ref s 0) #\#) (string-append "#user-content-" (substring s 1 (string-length s)))) ((or (absolute? s) (string-prefix? "mailto:" s)) s)
        (else (let (root? (and (string-prefix? "/" s) (links-file? l))) (url-join (place l "src" root?) (if root? (without-slashes s) s))))))
(def (image-address l s)
  (if (or (string=? s "") (absolute? s)) s
    (let (root? (and (string-prefix? "/" s) (links-file? l))) (url-join (place l "media" root?) (without-slashes s)))))

;; the ids of the headings so far, in the text being made, each with the number that the next of the same name is tried with
(def ids (make-parameter #f))
(def (heading-id text)
  (let* ((base (call-with-output-string
                (lambda (out)
                  (let loop ((l (string->list text)) (dash? #f) (any? #f))
                    (unless (null? l)
                      (let (c (car l))
                        (if (or (char-alphabetic? c) (char-numeric? c) (char=? c #\_)) (begin (when (and dash? any?) (write-char #\- out)) (write-char (char-downcase c) out) (loop (cdr l) #f #t))
                          (loop (cdr l) #t any?))))))))
         (base (string-append "user-content-" (if (string=? base "") "heading" base))))
    (let try ((id base) (n (or (hash-get (ids) base) 1)))
      (if (hash-get (ids) id) (try (string-append base "-" (number->string n)) (+ n 1)) (begin (hash-put! (ids) base n) (hash-put! (ids) id 1) id)))))

;; the headings so far, the last first: (level id text)
(def headings (make-parameter (vector [])))
(def (contents-list l level)                ; => (a list of them, below each other as they are . those left)
  (let loop ((l l) (out []))
    (cond ((or (null? l) (< (caar l) level)) (cons (element "ul" [] (reverse out)) l))
          ((> (caar l) level) (let (r (contents-list l (+ level 1))) (loop (cdr r) (cons (car r) out))))
          (else (let (h (car l)) (loop (cdr l) (cons (element "li" [] [(element "a" [(cons "href" (string-append "#" (query-escape (cadr h))))] [(XMLText (caddr h))])]) out)))))))
(def (contents-of l open?)                  ; the table of contents
  (element "details" (if open? '(("open" . "open")) []) [(element "summary" [] [(XMLText (tr-text "toc"))]) (car (contents-list l (foldl min 6 (map car l))))]))

;;; What the renderer made, in Forgejo's dress. HTML of the text itself is still raw here and passes as it is.

(def (element name attributes children) (make-html-element name (map (lambda (a) (make-html-attribute (car a) (cdr a))) attributes) children))
(def (attributes n) (map (lambda (a) (cons (XMLName-local (XMLAttribute-name a)) (XMLAttribute-value a))) (XMLElement-attributes n)))
(def (attribute n k) (let (a (assoc k (attributes n))) (and a (cdr a))))
(def (but l . names) (filter (lambda (a) (not (member (car a) names))) l))
(def (element? n name) (and (XMLElement? n) (string=? (local-name n) name)))
(def (children-text n) (cond ((XMLText? n) (XMLText-data n)) ((XMLElement? n) (string-concatenate (map children-text (XMLElement-children n)))) (else "")))
(def (gather f l) (append-all (map f l)))

(def (dress n l in-link?)                   ; => nodes
  (still-time!)
  (if (not (XMLElement? n)) [n]
    (let* ((name (local-name n)) (a (attributes n)) (inside (lambda () (gather (cut dress <> l in-link?) (XMLElement-children n)))) (auto (lambda (a) (append a '(("dir" . "auto"))))))
      (cond
       ((member name '("h1" "h2" "h3" "h4" "h5" "h6")) (let (id (heading-id (children-text n)))
          (vector-set! (headings) 0 (cons [(- (char->integer (string-ref name 1)) 48) id (children-text n)] (vector-ref (headings) 0)))
          [(element name [(cons "id" id) '("dir" . "auto")] (inside))]))
       ((string=? name "p") [(element name (auto a) (inside))])
       ((member name '("ul" "ol")) [(element name (auto (but a "class")) (inside))])
       ((string=? name "li") [(task-item n a (inside))])
       ((string=? name "blockquote") [(callout n l)])
       ((string=? name "pre") (code-block n))
       ((string=? name "code") [(let (c (string-downcase (children-text n))) (if (colour? c) (element "code" a (append (inside) [(element "span" [["class" . "color-preview"] (cons "style" (string-append "background-color: " c))] [])])) n))])
       ((and (string=? name "span") (rx-find "^math (inline|display)$" (or (attribute n "class") "")))
        => (lambda (m) (if (not (setting-on? "markdown.ENABLE_MATH" #t)) (let ((t (children-text n)) (sign (if (equal? (cadr m) "display") "$$" "$"))) [(XMLText (string-append sign (substring t 2 (- (string-length t) 2)) sign))])
                        [(element "code" [(cons "class" (if (equal? (cadr m) "display") "language-math display is-loading" "language-math is-loading"))] [(XMLText (let (t (children-text n)) (string-trim (substring t 2 (- (string-length t) 2)))))])])))
       ((string=? name "table") [(table n l)])
       ((and (string=? name "section") (equal? (attribute n "role") "doc-endnotes")) [(element "div" [] (gather (cut dress-note <> l) (XMLElement-children n)))])
       ((and (string=? name "a") (equal? (attribute n "role") "doc-noteref")) ; a footnote's number
        (let (id (note-name (attribute n "href"))) [(element "sup" [(cons "id" (string-append "fnref:" id))] [(element "a" [(cons "href" (string-append "#fn:" id))] [(XMLText (children-text n))])])]))
       ((and (string=? name "a") (string-prefix? "www." (children-text n)) (equal? (attribute n "href") (string-append "http://" (children-text n)))) (XMLElement-children n)) ; only with a scheme
       ((and (string=? name "a") (attribute n "href")) [(element "a" (cons (cons "href" (link-address l (attribute n "href"))) (but a "href")) (gather (cut dress <> l #t) (XMLElement-children n)))])
       ((string=? name "img")
        (let* ((src (image-address l (or (attribute n "src") ""))) (a (cons (cons "src" src) (but a "src"))) (title (assoc "title" a)))
          (if in-link? [(element "img" a [])]
            [(element "a" (append [(cons "href" src) '("target" . "_blank")] (if title [title] [])) [(element "img" (append a '(("loading" . "lazy"))) [])])])))
       (else [(element name a (inside))])))))

(def (task-item n a inside)               ; "[x] done": the library knows them only in bullet lists, and all or none of a list
  (let* ((l (without-ends inside)) (deep? (and (pair? l) (element? (car l) "p"))) (first (if deep? (XMLElement-children (car l)) l)) (m (and (pair? first) (XMLText? (car first)) (rx-find "^\\[([ xX])\\]\\s" (XMLText-data (car first))))))
    (if (not m) (element "li" a inside)
      (let* ((text (XMLText-data (car first))) (rest (cons (XMLText (substring text 4 (string-length text))) (cdr first))))
        (element "li" [["class" . "task-list-item"]]
                 (cons (element "input" (append '(("type" . "checkbox") ("disabled" . "")) (if (string=? (cadr m) " ") [] '(("checked" . "")))) [])
                       (if deep? (cons (element "p" (attributes (car l)) rest) (cdr l)) rest)))))))
(def (blank? n) (and (XMLText? n) (string=? (string-trim (XMLText-data n)) "")))
(def (without-ends l)                       ; without the line breaks around what is in it
  (let* ((first (lambda (l) (cond ((null? l) l) ((blank? (car l)) (cdr l)) ((XMLText? (car l)) (cons (XMLText (rx-replace "^\\n+" (XMLText-data (car l)) "")) (cdr l))) (else l))))
         (last (lambda (l) (reverse (let (l (reverse l)) (cond ((null? l) l) ((blank? (car l)) (cdr l)) ((XMLText? (car l)) (cons (XMLText (rx-replace "\\n+$" (XMLText-data (car l)) "")) (cdr l))) (else l)))))))
    (last (first l))))

;; the first row is the head; where a column stands is said with align
(def (table n l)
  (let* ((rows (filter (cut element? <> "tr") (XMLElement-children n))) (line (XMLText "\n"))
         (cell (lambda (c) (let (m (rx-find "text-align: *(left|center|right)" (or (attribute c "style") ""))) (element (local-name c) (if m [(cons "align" (cadr m))] []) (gather (cut dress <> l #f) (XMLElement-children c))))))
         (row (lambda (r) [(element "tr" [] (cons line (gather (lambda (c) (if (XMLElement? c) [(cell c) line] [])) (XMLElement-children r)))) line])))
    (element "table" []
      (append [line] (if (null? rows) [] [(element "thead" [] (cons line (row (car rows)))) line]) (if (or (null? rows) (null? (cdr rows))) [] [(element "tbody" [] (cons line (gather row (cdr rows)))) line])))))

(def (note-name address) (let (m (rx-find "^#?fn(?:ref)?(.*)$" (or address ""))) (string-append "user-content-" (if m (cadr m) ""))))
(def (dress-note n l)
  (cond
   ((not (XMLElement? n)) [n])
   ((string=? (local-name n) "li") [(element "li" [(cons "id" (string-append "fn:" (note-name (attribute n "id"))))] (gather (cut dress-note <> l) (XMLElement-children n)))])
   ((equal? (attribute n "role") "doc-backlink") [(XMLText " ") (element "a" [(cons "href" (string-append "#fnref:" (note-name (attribute n "href"))))] (XMLElement-children n))])
   ((member (local-name n) '("ol" "p")) [(element (local-name n) (if (string=? (local-name n) "p") '(("dir" . "auto")) []) (gather (cut dress-note <> l) (XMLElement-children n)))])
   (else (dress n l #f))))

;; ```scheme … ```
(def (code-pieces language code)
  (let (l (block-tokens language code)) (and l (map (lambda (t) (if (string=? (car t) "") (XMLText (cdr t)) (element "span" [(cons "class" (car t))] [(XMLText (cdr t))]))) l))))
(def (code-block n)
  (let* ((c (find (lambda (c) (element? c "code")) (XMLElement-children n))) (class (or (and c (attribute c "class")) "")) (m (rx-find "^language-([\\w+#.-]+)" class)))
    (if (not m) [(element "pre" '(("class" . "code-block")) [(element "code" '(("class" . "chroma language-text display")) (if c (XMLElement-children c) (XMLElement-children n)))])]
      (let (language (string-downcase (cadr m)))
        [(element "pre" [(cons "class" (if (member language '("math" "mermaid")) "code-block is-loading" "code-block"))] [(element "code" [(cons "class" (string-append "chroma language-" language " display"))] (or (code-pieces language (children-text c)) (XMLElement-children c)))])]))))

;; > [!NOTE]
(def callouts '(("note" "octicon-info" "Note") ("tip" "octicon-light-bulb" "Tip") ("important" "octicon-report" "Important") ("warning" "octicon-alert" "Warning") ("caution" "octicon-stop" "Caution")))
(def (callout n l)
  (let* ((inside (filter (lambda (c) (not (and (XMLText? c) (string=? (string-trim (XMLText-data c)) "")))) (XMLElement-children n))) (first (and (pair? inside) (element? (car inside) "p") (car inside)))
         (m (and first (rx-find "^\\s*\\[!([A-Za-z]+)\\][ \\t]*(\\n|$)" (children-text first)))) (kind (and m (assoc (string-downcase (cadr m)) callouts))) (dressed (lambda (nodes) (gather (cut dress <> l #f) nodes))))
    (if (not kind) (element "blockquote" (attributes n) (dressed (XMLElement-children n)))
      (let (rest (after-marker (XMLElement-children first) (string-length (car m))))
        (element "blockquote" [(cons "class" (string-append "attention-header attention-" (car kind)))]
          (append [(element "p" '(("class" . "attention-title") ("dir" . "auto")) [(make-html-raw (safe-text (svg (cadr kind)))) (element "strong" [(cons "class" (string-append "attention-" (car kind)))] [(XMLText (caddr kind))])])]
                  (if (null? rest) [] [(element "p" '(("dir" . "auto")) (dressed rest))]) (dressed (cdr inside))))))))
(def (after-marker nodes n)                 ; without the first n characters of text
  (cond ((or (null? nodes) (zero? n)) nodes)
        (else (let* ((t (children-text (car nodes))) (k (string-length t))) (if (<= k n) (after-marker (cdr nodes) (- n k)) (cons (XMLText (substring t n k)) (cdr nodes)))))))

(def (colour? s)
  (or (rx-find "^#([0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})$" s) (rx-find "^hsla?\\( *\\d{1,3}, *\\d{1,3}%, *\\d{1,3}%(, *(1|1\\.0|0|0\\.\\d+))?\\)$" s) (rx-find "^rgba?\\(( *\\d{1,3}%?,){2} *\\d{1,3}%?(, *(1(\\.0)?|0|0\\.\\d+))?\\)$" s)))

;;; What is done to all of it once it is parsed: ids of its own, images' addresses, emoji

(def (own s) (if (or (string-prefix? "user-content-" s) (rx-find "^fn(ref)?:" s)) s (string-append "user-content-" s)))
(def (written-out n)                        ; an address that is its own name
  (let (h (and (element? n "a") (not (attribute n "class")) (attribute n "href")))
    (and h (rx-find "^https?://" h) (match (XMLElement-children n) ([t] (and (XMLText? t) (string=? h (XMLText-data t)) (whole-address h (current-names)))) (else #f)))))
(def (finish n l in-link? plain?) (with-previews n l in-link? plain?))
(def (finish-one n l in-link? plain?)
  (still-time!)
  (cond
   ((XMLText? n) (cond (plain? [n]) (in-link? (with-emoji (XMLText-data n))) (else (with-short-links (XMLText-data n) l (lambda (s) (with-references s (current-names)))))))
   ((not (XMLElement? n)) [])
   ((and (current-names) (not in-link?) (not plain?) (written-out n)) => list)
   (else
    (let* ((name (local-name n)) (raw-src (and (string=? name "img") (attribute n "src"))))
      [(make-html-element name
        (map (lambda (a)
               (let ((k (XMLName-local (XMLAttribute-name a))) (v (XMLAttribute-value a)))
                 (cond ((not (string=? (XMLName-uri (XMLAttribute-name a)) "")) a)
                       ((string=? k "id") (make-html-attribute k (own v)))
                       ((and (string=? k "href") (string-prefix? "#" v)) (make-html-attribute k (string-append "#" (own (substring v 1 (string-length v))))))
                       ((and raw-src (string=? k "src") (not (string-prefix? (string-append (place l "media" #t) "/") v))) (make-html-attribute k (image-address l v)))
                       (else a))))
             (XMLElement-attributes n))
        (if (and (string=? name "i") (rx-find "\\bicon\\b" (or (attribute n "class") ""))) []
          (gather (cut finish <> l (or in-link? (string=? name "a")) (or plain? (and (member name '("code" "pre" "svg")) #t))) (XMLElement-children n)))
        namespace: (XMLName-uri (XMLElement-name n)))]))))

;; An address of lines of a file here: below it those lines are shown, to who may read them (modules/markup/file_preview.go). A box can't be
;; within a paragraph: that ends before it, and what comes after is one of its own.
(def (with-previews n l in-link? plain?)
  (let (name (and (XMLElement? n) (current-names) (not in-link?) (not plain?) (local-name n)))
    (if (not (and name (member name '("p" "span" "em" "strong" "div" "li" "td" "th" "details")))) (finish-one n l in-link? plain?)
      (let loop ((kids (XMLElement-children n)) (before []) (out []))
        (def (part kids) (if (member name '("p" "span" "em" "strong")) (finish-one (make-html-element name (XMLElement-attributes n) kids namespace: (XMLName-uri (XMLElement-name n))) l in-link? plain?) kids))
        (cond
         ((null? kids)
          (cond ((null? out) (finish-one n l in-link? plain?))
                ((member name '("p" "span" "em" "strong")) (append (reverse out) (part (reverse before))))
                (else (finish-one (make-html-element name (XMLElement-attributes n) (append (reverse out) (reverse before)) namespace: (XMLName-uri (XMLElement-name n))) l in-link? plain?))))
         ((preview-of (car kids)) => (lambda (box) (loop (cdr kids) [] (cons box (append (reverse (part (reverse before))) out)))))
         (else (loop (cdr kids) (cons (car kids) before) out)))))))
(def (preview-of n)
  (let (h (and (element? n "a") (not (attribute n "class")) (attribute n "href")))
    (and h (text-at h "/src/commit/") (< (string-length h) 2000) (match (XMLElement-children n) ([t] (and (XMLText? t) (string=? h (XMLText-data t)))) (else #f)) (file-preview h (current-names)))))
(def (file-preview h names)
  (let* ((here (slug-of (or (names-commits names) (names-base names)))) (site (app-url)) (n (string-length site))
         (m (and here (string-prefix? site h) (rx-find "^([^\\s/]+/[^\\s/]+)/src/commit/([0-9a-f]{4,64})/(\\S+)#(L(\\d{1,9})(?:-L?(\\d{1,9}))?)$" (substring h n (string-length h))))))
    (and m
      (with ([_ slug id path hash a b] m)
        (let* ((source "?display=source") (source? (string-suffix? source path)) (path (if source? (substring path 0 (- (string-length path) (string-length source))) path)) (name (without-escapes path))
               (first (string->number a)) (last (if b (string->number b) first)) (found (and name (<= 1 first last) ((names-preview names) slug id name first last))))
          (and found
            (with ([lines cut? rendered?] found)
              (let* ((other? (not (equal? slug here))) (repo (string-append site slug)) (commit (string-append repo "/src/commit/" id)) (short (substring id 0 (min 7 (string-length id)))) (odd? (ormap (lambda (l) (pair? (cdr l))) lines))
                     (link (lambda (to text class) (string-append "<a href=\"" (html-text to) "\"" (if class (string-append " class=\"" class "\"") "") ">" (html-text text) "</a>")))
                     (at (html (link commit (if other? (string-append slug "@" short) short) "text black"))))
                (make-html-raw
                 (safe-text
                  (html
                   (string-append
                    "<div class=\"file-preview-box\"><div class=\"header\"><div>" (if other? (string-append (link repo slug #f) " – ") "")
                    (link (if (or source? (not rendered?)) h (string-append commit "/" path source "#" hash)) name "muted") "</div><span class=\"text grey\">"
                    (go-text (if b (tr "markup.filepreview.lines" first last at) (tr "markup.filepreview.line" first at))) "</span></div>"
                    (if cut? (string-append "<div class=\"ui warning message tw-text-left\">" (html-text (tr-text "markup.filepreview.truncated")) "</div>") "")
                    "<div class=\"ui table\"><table class=\"file-preview\"><tbody>"
                    (string-concatenate
                     (let loop ((l lines) (i first) (out []))
                       (if (null? l) (reverse out)
                         (loop (cdr l) (+ i 1)
                               (cons (string-append "<tr><td class=\"lines-num\"><span data-line-number=\"" (number->string i) "\"></span></td>"
                                       (cond ((not odd?) "") ((null? (cdar l)) "<td class=\"lines-escape\"></td>")
                                             (else (string-append "<td class=\"lines-escape\"><button class=\"toggle-escape-button btn interact-bg\" title=\""
                                                     (html-text (string-append (if (memq 'hidden (cdar l)) (string-append (tr-text "repo.invisible_runes_line") " ") "") (if (memq 'alike (cdar l)) (tr-text "repo.ambiguous_runes_line") ""))) "\"></button></td>")))
                                       "<td class=\"lines-code chroma\"><code class=\"code-inner\">" (caar l) "</code></td></tr>") out)))))
                    "</tbody></table></div></div>"))))))))))))

;; [[address]], [[name|address]] or [[address|name]], also with title=… and alt=…: links between the pages of a wiki, most of all. rest: what
;; becomes of the text around them. The sanitizer sees what is made here like all else.
(def (with-short-links s l rest)
  (let (n (string-length s))
    (def (two? i c) (and (< (+ i 1) n) (char=? (string-ref s i) c) (char=? (string-ref s (+ i 1)) c)))
    (if (> n 100000) (rest s)
      (let loop ((i 0) (from 0) (out []))
        (cond
         ((>= i n) (if (= from 0) (rest s) (append-reverse* out (rest (substring s from n)))))
         ((not (two? i #\[)) (loop (+ i 1) from out))
         (else
          (let (end (let scan ((j (+ i 2))) (if (or (>= j n) (char=? (string-ref s j) #\newline) (two? j #\])) j (scan (+ j 1)))))
            (if (not (two? end #\])) (loop (+ end 1) from out)
              (let (after (let scan ((j (+ end 2))) (if (and (< j n) (let (c (string-ref s j)) (or (char<=? #\a c #\z) (char<=? #\A c #\Z) (char<=? #\0 c #\9) (char=? c #\_)))) (scan (+ j 1)) j)))
                (loop after after (cons (short-link (substring s (+ i 2) end) (substring s (+ end 2) after) l) (append-reverse* (rest (substring s from i)) out))))))))))))
(def picture-ends '(".jpg" ".jpeg" ".png" ".tif" ".tiff" ".webp" ".gif" ".bmp" ".ico" ".svg"))
(def quotes '((#\" . #\") (#\' . #\') (#\“ . #\”) (#\‘ . #\’) (#\' . #\’)))
(def (without-quotes s) (let (n (string-length s)) (if (and (> n 1) (member (cons (string-ref s 0) (string-ref s (- n 1))) quotes)) (substring s 1 (- n 1)) s)))
(def (short-link s tail l)
  (let loop ((parts (string-split s #\|)) (name "") (link "") (title "") (alt ""))
    (if (pair? parts)
      (let* ((v (car parts)) (at (string-index v #\=)))
        (cond
         (at (let ((k (substring v 0 at)) (it (without-quotes (substring v (+ at 1) (string-length v)))))
               (loop (cdr parts) (if (string=? k "name") it name) (if (string=? k "link") it link) (if (string=? k "title") it title) (if (string=? k "alt") it alt))))
         ((not (string=? name "")) (loop (cdr parts) name (string-trim v) title alt))
         ((absolute? v) (loop (cdr parts) link (string-trim v) title alt)) ; of two addresses the first is the name
         (else (loop (cdr parts) v link title alt))))
      (let* ((address (if (string=? link "") name link)) (shown (string-append (cond ((not (string=? title "")) title) ((not (string=? name "")) name) (else address)) tail))
             (end (let (m (rx-find "\\.[^./]*$" address)) (if m (car m) ""))) (picture? (and (member end picture-ends) #t)) (out? (absolute? address))
             (escaped (let (a (text-subst address " " (if picture? "+" "-"))) (if (string-index a #\/) a (path-escape a))))
             (href (cond (out? address) (else (let (root? (and (string-prefix? "/" escaped) (links-file? l))) (url-join (place l (if picture? "media" "src") root?) (cond (root? (without-slashes escaped)) ((scheme? escaped) (string-append "./" escaped)) (else escaped))))))))
        (element "a" [(cons "href" href)]
          (if picture? [(element "img" [(cons "src" href) (cons "title" (cond ((not (string=? title "")) title) ((not (string=? alt "")) alt) (else (last (string-split (string-append "/" shown) #\/))))) (cons "alt" alt)] [])] [(XMLText shown)]))))))

(def emoji                                  ; first letter => (code description alias), the longest first; and by alias
  (delay
    (let ((codes (make-hash-table)) (names (make-hash-table-string)))
      (for-each
       (lambda (line)
         (let (p (rx-find "^([^\t]+)\t([^\t]*)\t(.*)$" line))
           (when p
             (let* ((aliases (string-split (cadddr p) #\space)) (e [(cadr p) (caddr p) (car aliases)]))
               (hash-update! codes (string-ref (cadr p) 0) (cut cons e <>) [])
               (for-each (lambda (a) (hash-put! names a e)) aliases)))))
       (string-split (read-text (string-append (assets) "/data/emoji.tsv")) #\newline))
      (hash-for-each (lambda (k l) (hash-put! codes k (list-sort (lambda (a b) (> (string-length (car a)) (string-length (car b)))) l))) (hash-copy codes))
      (cons codes names))))
(def (at? s part i) (let (k (string-length part)) (and (<= (+ i k) (string-length s)) (let loop ((j 0)) (or (= j k) (and (char=? (string-ref s (+ i j)) (string-ref part j)) (loop (+ j 1))))))))
(def (emoji-node e) (element "span" [["class" . "emoji"] (cons "aria-label" (cadr e)) (cons "data-alias" (caddr e))] [(XMLText (car e))]))
(def custom '("git" "gitea" "codeberg" "gitlab" "github" "gogs" "forgejo"))
(def (with-emoji s)
  (let ((codes (car (force emoji))) (names (cdr (force emoji))) (n (string-length s)))
    (def (text from to rest) (if (= from to) rest (cons (XMLText (substring s from to)) rest)))
    (let loop ((i 0) (from 0) (out []))
      (if (= i n) (reverse (text from n out))
        (let* ((c (string-ref s i)))
          (cond
           ((char=? c #\:)
            (let* ((end (let scan ((j (+ i 1))) (and (< j n) (< j (+ i 60)) (let (d (string-ref s j)) (cond ((char=? d #\:) j) ((or (char-alphabetic? d) (char-numeric? d) (memv d '(#\_ #\- #\+))) (scan (+ j 1))) (else #f)))))) (name (and end (substring s (+ i 1) end))) (e (and name (hash-get names name))))
              (cond (e (loop (+ end 1) (+ end 1) (cons (emoji-node e) (text from i out))))
                    ((and name (member name custom))
                     (loop (+ end 1) (+ end 1) (cons (element "span" [["class" . "emoji"] (cons "aria-label" name) (cons "data-alias" name)] [(element "img" [(cons "alt" (string-append ":" name ":")) (cons "src" (string-append "/assets/img/emoji/" name ".png"))] [])]) (text from i out))))
                    (else (loop (+ i 1) from out)))))
           ((and (char>? c #\delete) (let (l (hash-ref codes c [])) (and (pair? l) (begin (still-time!) (find (lambda (e) (at? s (car e) i)) l)))))
            => (lambda (e) (let (j (+ i (string-length (car e)))) (loop j j (cons (emoji-node e) (text from i out))))))
           (else (loop (+ i 1) from out))))))))

(def dialect (new-md-dialect base: gfm heading-ids: #f task-lists?: #f front-matter?: #t))
;; a footnote's text right below another's: the library takes it for more of the first
(def (apart-notes text)
  (if (not (text-at text "\n[^")) text
    (let loop ((lines (string-split text #\newline)) (note? #f) (out []))
      (if (null? lines) (join-lines (reverse out))
        (let (this? (and (rx-find "^\\[\\^[^\\]\\s]+\\]:" (car lines)) #t))
          (loop (cdr lines) this? (cons (car lines) (if (and this? note?) (cons "" out) out))))))))
(def (join-lines l) (call-with-output-string (lambda (out) (for-each (lambda (x) (display x out) (newline out)) l))))

;; the YAML at the top, as a table of its names when it is that simple, else as it is
(def (front-matter yaml)
  (if (or (not yaml) (string=? (string-trim yaml) "")) []
    (let* ((lines (filter (lambda (s) (not (string=? (string-trim s) ""))) (string-split yaml #\newline))) (pairs (map (lambda (s) (rx-find "^([\\w-]+):[ \t]+([^\\[\\{|>&*!].*)$" s)) lines)))
      [(element "details" []
         [(element "summary" [] [(element "i" '(("class" . "icon table")) [])])
          (if (andmap values* pairs)
            (element "table" [] [(element "thead" [] [(element "tr" [] (map (lambda (p) (element "th" [] [(XMLText (cadr p))])) pairs))]) (element "tbody" [] [(element "tr" [] (map (lambda (p) (element "td" [] [(XMLText (unquoted (string-trim (caddr p))))])) pairs))])])
            (element "pre" [] [(element "code" [] [(XMLText yaml)])]))])])))
(def (values* x) x)

;; where its YAML wants the table of contents: include_toc: true or main, or false; else beside a page of the wiki
(def (contents-place yaml) (let (m (and yaml (rx-find "(?:^|\n)[ \t]*include_toc:[ \t]*[\"']?([a-z]+)" yaml))) (cond ((not m) 'beside) ((member (cadr m) '("true" "main")) 'above) ((string=? (cadr m) "false") #f) (else 'beside))))
;; in a comment (issues, releases, milestones, mails) each new line of the text is one on the page, in a document (files, wikis) it is only a space
(def (hard-lines? comment?) (if comment? (setting-on? "markdown.ENABLE_HARD_LINE_BREAK_IN_COMMENTS" #t) (setting-on? "markdown.ENABLE_HARD_LINE_BREAK_IN_DOCUMENTS" #f)))
(def (break-lines! node)
  (when (markup-container? node)
    (for-each break-lines! (markup-container-children node))
    (set! (markup-container-children node) (map (lambda (c) (if (markup-soft-break? c) (make-md-hard-break [] [] #f) c)) (markup-container-children node)))))
;; a \| in a table's cell is a | in code too; the library keeps the \ there (repaired in work for :std: when our Gerbil has it, this goes, or a\\|b loses two)
(def (cells-code! node)
  (def (look n cell?)
    (cond ((and cell? (md-verbatim? n)) (set! (markup-textual-text n) (text-subst (markup-textual-text n) "\\|" "|")))
          ((markup-container? n) (let (cell? (or cell? (md-cell? n))) (for-each (cut look <> cell?) (markup-container-children n))))))
  (look node #f))
;; safe HTML, or #f when it can't be made (nested too deep). contents: a box that takes the table of contents, when one belongs beside it
(def raw-sign "<(?i:a|b|big|code|em|font|i|nobr|s|small|strike|strong|tt|u)(?:[\\s/>]|$)") ; HTML of the text's own that could stay open
(def (markdown->html given l (names #f) (contents #f) comment?: (comment? #f) (text (if (string-index given #\return) (rx-replace* "\r\n?" given "\n") given))) ; places in it are counted as the browser counts them
  (with-catch
   (lambda (e) #f)
   (lambda ()
    (when (too-tangled? text) (error "This Markdown is too tangled"))
    (parameterize ((most-seconds (if (in-one?) (min 2 (most-seconds)) (most-seconds)))) (in-time (lambda () ; everybody waits for a transaction
    (parameterize ((ids (make-hash-table-string)) (current-names names) (asked (new-asked)) (headings (vector [])))
     (let* ((hard? (hard-lines? comment?))
            (read (apart (string-length text) (lambda () (let (document (string->md (apart-notes text) dialect: dialect)) (check-repeated! document (string-length text)) (cells-code! document) (for-each (lambda (p) (cells-code! (cdr p))) (markup-document-footnotes document)) (when hard? (break-lines! document)) (cons (md-document-front-matter document) (md->html-fragment document))))))
            (nodes (let* ((yaml (car read)) (dressed (gather (cut dress <> l #f) (cdr read))) (l (reverse (vector-ref (headings) 0))) (where (and (pair? l) (contents-place yaml))))
                                                                      (when (and contents (eq? where 'beside)) (set-box! contents (html->string [(contents-of l #t)])))
                                                                      (append (front-matter yaml) (if (eq? where 'above) [(contents-of l #f)] []) dressed))) (parsed (parse-html (html->string nodes) (and (rx-find raw-sign text) #t))))
       (let (safe (sanitize-nodes (gather (cut finish <> l #f #f) parsed))) (html (with-positions safe text)))))))))))
;; one address may be named by many links: "[a]: http://…" once and [a] a thousand times, and the library writes it into each. Those written out in the
;; links themselves are together no longer than the text; what is beyond that comes from repeating
(def most-repeated 2000000)                 ; characters
(def (check-repeated! document size)
  (let (left (+ size most-repeated))
    (def (spend! s) (when s (set! left (- left (string-length s))) (when (< left 0) (error "This Markdown repeats too long an address"))))
    (def (look n)
      (when (or (markup-link? n) (markup-image? n))
        (spend! (if (markup-link? n) (markup-link-destination n) (markup-image-destination n)))
        (for-each (lambda (a) (spend! (markup-attribute-value a))) (markup-node-attributes n)))
      (when (markup-container? n) (for-each look (markup-container-children n))))
    (look document)
    (for-each (lambda (p) (look (cdr p))) (markup-document-footnotes document))))

;;; Org

(def (org-code s language inline?)
  (html->string [(element "pre" [] [(element "code" [(cons "class" (string-append "chroma language-" language))] (or (code-pieces language s) [(XMLText s)]))])]))
(def (org-address l url kind)
  (let (s (if (string-prefix? "file:" url) (substring url 5 (string-length url)) url))
    (if (or (string=? s "") (absolute? s) (char=? (string-ref s 0) #\#) (string-prefix? "mailto:" s)) s
      (let* ((root? (string-prefix? "/" s)) (file-root? (and root? (links-file? l))) (s (if (or file-root? (and root? (eq? (links-branch l) 'wiki))) (without-slashes s) s))
             (search (and (eq? kind 'regular) (rx-find "^(.*?)::(.*)$" s))) (s (if search (string-append (cadr search) (if (rx-find "^[0-9]+$" (caddr search)) (string-append "#L" (caddr search)) "")) s)))
        (url-join (place l (if (eq? kind 'regular) "src" "media") file-root?) s)))))
(def ((org-link l) protocol url kind file words)
  (let ((url (escape-html (org-address l url kind))) (file (and file (escape-html (org-address l file 'image)))))
    (cond ((and file (eq? kind 'video)) (string-append "<a href=\"" url "\"><video src=\"" file "\">" file "</video></a>")) (file (string-append "<a href=\"" url "\"><img src=\"" file "\" alt=\"" file "\" /></a>"))
          ((eq? kind 'video) (string-append "<video src=\"" url "\">" url "</video>")) ((eq? kind 'image) (string-append "<img src=\"" url "\" alt=\"" url "\" />")) (else (string-append "<a href=\"" url "\">" (or words url) "</a>")))))
;; safe HTML, or #f when it would take too long
(def (org-text->html text l (names #f))
  (with-catch
   (lambda (e) #f)
   (lambda ()
     (in-time
      (lambda ()
        (parameterize ((ids (make-hash-table-string)) (current-names names) (asked (new-asked)))
          (html (sanitize-nodes (gather (cut finish <> l #f #f) (parse-html (org->html text code: org-code link: (org-link l))))))))))))

;; the same for HTML that another program made of a file ([markup.…])
(def (html-text->html text l names dress?)
  (with-catch
   (lambda (e) #f)
   (lambda ()
     (in-time
      (lambda ()
        (parameterize ((ids (make-hash-table-string)) (current-names names) (asked (new-asked)))
          (let (nodes (parse-html text)) (html (sanitize-nodes (if dress? (gather (cut finish <> l #f #f) nodes) nodes))))))))))

;; where in the text each box to tick is, for the page's script to change it: "[ ]" counted from the text's start, in
;; bytes. None when the text has more or fewer of them than the page.
(def box "<input type=\"checkbox\" disabled=\"\"")
(def (box-places text)
  (let loop ((lines (string-split text #\newline)) (at 0) (fence #f) (out []))
    (if (null? lines) (reverse out)
      (let* ((s (car lines)) (next (+ at 1 (u8vector-length (string->utf8 s)))) (f (rx-find "^[ \t>]*(```|~~~)" s)) (m (and (not fence) (not f) (rx-positions "^[ \t>]*(?:(?:[-*+]|[0-9]{1,9}[.)])[ \t]+)+\\[[ xX]\\]\\s" s))))
        (loop (cdr lines) next (cond ((not f) fence) ((not fence) (cadr f)) ((string=? fence (cadr f)) #f) (else fence))
              (if m (cons (+ at (u8vector-length (string->utf8 (substring s 0 (string-index s #\[))))) out) out))))))
(def (with-positions s text)
  (if (not (text-at s box)) s
    (let ((parts (let loop ((i 0) (from 0) (out [])) (let (i (string-index s #\< i)) (cond ((not i) (reverse (cons (substring s from (string-length s)) out))) ((at? s box i) (let (end (+ i (string-length box))) (loop end end (cons (substring s from i) out)))) (else (loop (+ i 1) from out)))))) (places (box-places text)))
      (if (not (= (length parts) (+ 1 (length places)))) s
        (string-concatenate (cons* (car parts) (append-map* (lambda (part at) [box " data-source-position=\"" (number->string at) "\"" (let (end (string-index part #\>)) (if (and end (not (string-prefix? "/" (substring part (max 0 (- end 1)) end)))) (string-append (substring part 0 end) "/" (substring part end (string-length part))) part))]) (cdr parts) places)))))))
(def (append-map* f a b) (append-all (map f a b)))

;; the notes above a page: words of the locale, with names in them
(define-helper! "SanitizeHTML" (lambda (s) (html (sanitize (go-text s)))))

;;; What a text points at: #12, !12, owner/repo#12, @name and a commit's id (modules/references). user? and commit?
;;; say whether there is one; base: the address of the repository, site: that of the server, with a / at the end.

;; site: before a name or "owner/repository"; base: the repository's own address, or #f: then #1 is only text; commits: the address before /commit/, or #f
;; preview: (owner/name commit path first-line last-line) => what is shown of a file behind a link to its lines, or #f
(defstruct names (site base user? commit? commits preview) final: #t)
(def current-names (make-parameter #f))
;; people and commits already asked for in the text being made, and so many different ones at most: each commit is a question to git
(def asked (make-parameter #f))
(def (new-asked) (cons (make-hash-table-string) (make-hash-table-string)))
(def most-people 1000) (def most-commits (make-parameter 500))
(def (ask-once table most ask name)
  (let (known (hash-ref table name 'unknown))
    (cond ((not (eq? known 'unknown)) known) ((>= (hash-length table) most) #f) (else (still-time!) (let (answer (and (ask name) #t)) (hash-put! table name answer) answer)))))
(def link-patterns
  (list (cons 'issue "(?:\\s|^|\\(|\\[|'|\")([#!][0-9]+)(?:\\s|$|\\)|\\]|'|\"|[:;,.?!]\\s|[:;,.?!]$)")
        (cons 'other "(?:\\s|^|\\(|\\[)([0-9a-zA-Z_.-]+/[0-9a-zA-Z_.-]+[#!][0-9]+)(?:\\s|$|\\)|\\]|[:;,.?!]\\s|[:;,.?!]$)")
        (cons 'user "(?:\\s|^|\\(|\\[)(@[0-9a-zA-Z_](?:[0-9a-zA-Z_.-]*[0-9a-zA-Z_-])?)(?:'|\\s|[:,;.?!]\\s|[:,;.?!]?$|\\)|\\])")
        (cons 'commit "(?:^|\\s)[^0-9A-Za-z_]*([0-9a-f]{7,64})(?:[^0-9A-Za-z_]*(?:\\s|$))")))
(def (link-to address class nodes) (element "a" (cons (cons "href" address) (if class [(cons "class" class)] [])) nodes))
(def (short-id s) (if (> (string-length s) 10) (substring s 0 10) s))

;; An address written out, of an issue, a commit or a comparison, here or elsewhere, in short: #12, owner/repo#12, owner/repo@1a2b3c4d5e/file (L3).
;; => its link, or #f: it is shown as it is
(def (slug-of base) (let (m (and base (rx-find "[^/]+/[^/]+$" base))) (and m (car m))))
(def (whole-address h names)
  (let ((here (slug-of (or (names-commits names) (names-base names)))) (site (app-url)))
    (def (placed slug text)                 ; with the repository's name when it is another's, and the server's when that is
      (let* ((at (let find ((i (- (string-length h) (string-length slug)))) (cond ((< i 0) #f) ((string=? slug (substring h i (+ i (string-length slug)))) i) (else (find (- i 1)))))) (there (substring h 0 (or at 0))))
        (cond ((not (string=? there site)) (string-append (rx-replace "^https?://" there "") slug "@" text)) ((equal? slug here) text) (else (string-append slug "@" text)))))
    (def (code-link class text)
      (let (text (let (u (without-escapes text)) (or u text)))
        (element "a" (cons (cons "href" h) (if class [(cons "class" class)] [])) [(element "code" [["class" . "nohighlight"]] [(XMLText text)])])))
    (cond
     ((> (string-length h) 2000) #f)
     ((rx-find "^https?://[^\\s/]+/(?:\\S+/)?([^\\s/]+/[^\\s/]+)/pulls/(\\d+)/commits/([0-9a-f]{7,64})(#[-+~_%.a-zA-Z0-9]+)?$" h)
      => (lambda (m) (link-to h "commit" [(XMLText (placed (cadr m) (string-append "!" (caddr m) " (commit "))) (element "code" [["class" . "nohighlight"]] [(XMLText (short-id (cadddr m)))]) (XMLText ")")])))
     ((and (string-prefix? site h) (rx-find "^([\\w.-]+/[\\w.-]+)/(?:issues|pulls)/((?:\\w{1,10}-)?[1-9][0-9]*)(/[\\w.-]+)?(#(?:issue|issuecomment)-\\d+|[?#]\\S*)?$" (substring h (string-length site) (string-length h))))
      => (lambda (m)
           (with ([_ slug number sub rest] m)
             (link-to h "ref-issue" [(XMLText (string-append (if (equal? slug here) "" slug) "#" number (or sub "") (if (and rest (rx-find "^#(?:issue|issuecomment)-[0-9]+$" rest)) " (comment)" "")))]))))
     ((rx-find "^https?://[^\\s/]+/(?:\\S+/)?([^\\s/]+/[^\\s/]+)/compare/([0-9a-f]{7,64})(\\.\\.\\.?)([0-9a-f]{7,64})(\\?[-+~_%.a-zA-Z0-9=&/]+)?(#[-+~_%.a-zA-Z0-9]+)?$" h)
      => (lambda (m)
           (with ([_ slug a dots b query hash] m)
             (let* ((files (and query (rx-find "[?&]files=([^&]+)" query))) (extra (string-append (if files (or (without-escapes (cadr files)) "") "") (if (and files hash) "#" "") (if hash (substring hash 1 (string-length hash)) ""))))
               (code-link "compare" (string-append (placed slug (string-append (short-id a) dots (short-id b))) (if (string=? extra "") "" (string-append " (" extra ")"))))))))
     ((rx-find "^https?://[^\\s/]+/(\\S+)/(commit|tree|blob)/([0-9a-f]{7,64})(/[-+~_%.a-zA-Z0-9/]+)?(\\?[-+~_%.a-zA-Z0-9=&]+)?(#[-+~_%.a-zA-Z0-9]+)?$" h)
      => (lambda (m)
           (with ([_ path route id file query hash] m)
             (let* ((parts (append (string-split path #\/) [route])) (n (length parts)) (at (if (> n 3) (- n 3) 0)) (at (if (and (> at 0) (string=? route "commit") (member (list-ref parts (- n 2)) '("src" "commits"))) (- at 1) at)))
               (and (> n 2)
                    (let (hash (and hash (let (s (substring hash 1 (string-length hash))) (if (and (> (string-length s) 15) (string-prefix? "diff-" s)) (substring s 0 15) s))))
                      (code-link #f (string-append (placed (string-append (list-ref parts at) "/" (list-ref parts (+ at 1))) (short-id id)) (or file "") (if hash (string-append " (" hash ")") "")))))))))
     (else #f))))
(def (without-escapes s) (with-catch false (lambda () (let (s (uri-decode (text-subst s "+" " "))) (and (not (string-index s #\nul)) s)))))
;; An address of the web written in a text, from a character on => (from . to) or #f. A bracket belongs to it when it began in it, signs at its end don't.
;; One that is left open ends nothing: else what follows would be looked through again for each
(def (find-url s sub at)
  (let (n (string-length s))
    (let next ((at at))
      (let (m (and (< at n) (rx-positions "(?i:https?)://" sub at)))
        (and m
          (let* ((from (caar m)) (start (cdar m))
                 (to (let loop ((i start) (end start) (round 0) (square 0))
                       (if (= i n) end
                         (let (c (string-ref s i))
                           (cond ((or (space? c) (memv c '(#\" #\< #\> #\`))) end)
                                 ((char=? c #\() (loop (+ i 1) end (+ round 1) square)) ((char=? c #\[) (loop (+ i 1) end round (+ square 1)))
                                 ((char=? c #\)) (if (= round 0) end (loop (+ i 1) (+ i 1) (- round 1) square))) ((char=? c #\]) (if (= square 0) end (loop (+ i 1) (+ i 1) round (- square 1))))
                                 ((memv c '(#\. #\, #\; #\: #\! #\? #\')) (loop (+ i 1) end round square))
                                 (else (loop (+ i 1) (+ i 1) round square))))))))
            (if (> to start) (cons from to) (next start))))))))
(def url-pattern (cons 'url find-url))
;; A mail address, as emailRegex in html.go has it, but by hand: from each @ to both sides. No part of a name or a domain is an @, so nothing is
;; looked through more than twice, whatever the text. !a@b.org is a handle of the fediverse
(def (find-mail s sub at)
  (let (n (string-length s))
    (def (name? c) (or (word-char? c) (memv c '(#\. #\! #\# #\$ #\% #\& #\' #\* #\+ #\/ #\= #\? #\^ #\` #\{ #\| #\} #\~ #\-))))
    (def (sign? c) (and (word-char? c) (not (char=? c #\_))))
    (def (ends? i) (or (= i n) (space? (string-ref s i))))
    ;; one part of the domain: the first is 63 long at most, those behind a point begin with two letters or digits, and 62 may follow the first run of them
    (def (part? a b first?)
      (and (< a b) (sign? (string-ref s a)) (sign? (string-ref s (- b 1)))
           (if first? (<= (- b a) 63) (let (k (let loop ((i a)) (if (and (< i b) (sign? (string-ref s i))) (loop (+ i 1)) i))) (and (>= (- k a) 2) (<= (- b k) 62))))))
    (def (domain? a b)
      (let loop ((a a) (i a) (first? #t))
        (cond ((= i b) (and (not first?) (part? a b #f))) ((char=? (string-ref s i) #\.) (and (part? a i first?) (loop (+ i 1) (+ i 1) #f))) (else (loop a (+ i 1) first?)))))
    (let next ((from at))
      (let (i (and (< from n) (string-index s #\@ from)))
        (and i
          (let* ((a (let loop ((k i)) (if (and (> k from) (name? (string-ref s (- k 1)))) (loop (- k 1)) k)))
                 (b (let loop ((k (+ i 1))) (if (and (< k n) (let (c (string-ref s k)) (or (sign? c) (char=? c #\-) (char=? c #\.)))) (loop (+ k 1)) k)))
                 (point? (char=? (string-ref s (- b 1)) #\.)) (to (if point? (- b 1) b)))
            (if (and (< a i) (not (char=? (string-ref s a) #\!)) (or (= a at) (space? (string-ref s (- a 1))) (memv (string-ref s (- a 1)) '(#\( #\[)))
                     (if point? (ends? b) (or (ends? b) (memv (string-ref s b) '(#\) #\] #\; #\, #\? #\!)))) (domain? (+ i 1) to))
              (cons a to) (next (+ i 1)))))))))
(def mail-pattern (cons 'mail find-mail))
(def text-patterns (cons* url-pattern mail-pattern link-patterns))
(def only-words (make-parameter #f))        ; when it is asked what a text says: addresses stay in it
(def (with-references s names (all text-patterns))
 (let (patterns (cond ((only-words) []) (names all) (else (filter (lambda (p) (memq (car p) '(url mail))) all)))) ; these need no repository
  (if (or (null? patterns) (> (string-length s) 100000)) (with-emoji s)
    (let* ((n (string-length s)) (sub (rx-text s)) (known (or (asked) (new-asked)))
           ;; for each pattern (or procedure) what it finds next, so that nothing is looked through twice: kind, pattern, (where the match begins from . to), #f
           ;; when there is no more; and of that the link, once made
           (slots (map (lambda (p) (vector (car p) (cdr p) 'unsought #f #f)) patterns)))
      (def (link kind a b)                  ; => a node, or #f: it is only text
        (let* ((word (substring s a b)) (i (and (eq? kind 'other) (or (string-index word #\#) (string-index word #\!)))) (number (lambda (i) (string-append (if (char=? (string-ref word i) #\!) "/pulls/" "/issues/") (substring word (+ i 1) (string-length word))))))
          (case kind
            ((mail) (link-to (string-append "mailto:" word) "mailto" [(XMLText word)]))
            ((url) (or (and names (not (eq? names nobody)) (whole-address word names)) (link-to word "link" [(XMLText word)])))
            ((issue) (and (names-base names) (link-to (string-append (names-base names) (number 0)) "ref-issue" [(XMLText word)])))
            ((other) (link-to (string-append (names-site names) (substring word 0 i) (number i)) "ref-issue" [(XMLText word)]))
            ((user) (let (n (substring word 1 (string-length word))) (and (ask-once (car known) most-people (names-user? names) n) (link-to (string-append (names-site names) n) "mention" [(XMLText word)]))))
            (else (and (rx-find "[0-9]" word) (ask-once (cdr known) (most-commits) (names-commit? names) word) (link-to (string-append (names-commits names) "/commit/" word) #f [(element "code" [["class" . "nohighlight"]] [(XMLText (short-id word))])]))))))
      ;; the pattern's next match from a place on => (begin from . to) or #f. What it found before still holds, but if it begins earlier
      (def (match-of slot at)
        (let (m (vector-ref slot 2))
          (if (and m (or (eq? m 'unsought) (< (car m) at)))
            (let* ((p (vector-ref slot 1)) (m (and (<= at n) (if (procedure? p) (p s sub at) (rx-positions p sub at)))) (m (and m (if (procedure? p) (cons (car m) m) (cons (caar m) (cadr m)))))) (vector-set! slot 2 m) (vector-set! slot 3 #f) m)
            m)))
      ;; ^ is also where the last link ended: only a commit's id can be behind one with nothing but signs between them
      (def (commit-at at)
        (let* ((a (let loop ((i at)) (if (and (< i n) (not (word-char? (string-ref s i)))) (loop (+ i 1)) i))) (b (let loop ((i a)) (if (and (< i n) (<= (- i a) 64) (hex? (string-ref s i))) (loop (+ i 1)) i))))
          (and (<= 7 (- b a) 64) (or (= b n) (not (word-char? (string-ref s b))))
               (let loop ((i b)) (or (= i n) (let (c (string-ref s i)) (cond ((space? c) #t) ((word-char? c) #f) (else (loop (+ i 1)))))))
               (cons at (cons a b)))))
      (def (first-of from)                  ; the first thing that is a link => (start end node)
        (foldl (lambda (slot best)
                 (let look ((at from))
                   (let* ((here (and (> at 0) (eq? (vector-ref slot 0) 'commit) (commit-at at))) (m (or here (match-of slot at))))
                     (if (or (not m) (and best (>= (cadr m) (car best)))) best
                       (let ((a (cadr m)) (b (cddr m)))
                         (let (node (if here (link 'commit a b) (or (vector-ref slot 3) (let (node (link (vector-ref slot 0) a b)) (vector-set! slot 3 node) node))))
                           (if node [a b node] (look b))))))))
               #f slots))
     (let next ((from 0) (out []))
      (still-time!)
      (let (f (and (< from (string-length s)) (first-of from)))
        (if (not f) (append-reverse* out (with-emoji (substring s from (string-length s))))
          (let* ((before (substring s from (car f))) (word (and (equal? (attribute (caddr f) "class") "ref-issue") (rx-positions (force either-word) before)))
                 (nodes (if word (append (with-emoji (substring before 0 (caadr word))) [(element "span" [["class" . "issue-keyword"]] [(XMLText (substring before (caadr word) (cdadr word)))])] (with-emoji (substring before (cdadr word) (string-length before)))) (with-emoji before))))
            (next (cadr f) (cons (caddr f) (append-reverse* nodes out)))))))))))
(def (word-char? c) (or (char<=? #\0 c #\9) (char<=? #\A c #\Z) (char<=? #\a c #\z) (char=? c #\_)))
(def (hex? c) (or (char<=? #\0 c #\9) (char<=? #\a c #\f)))
(def (space? c) (and (memv c '(#\space #\tab #\newline #\return #\page)) #t))

;; the words of Markdown, without what is code or a link already; (plain . s) is s itself
(def (words-of s)
  (if (pair? s) (cdr s)
    (or (and (readings) (hash-get (readings) s))
        (parameterize ((most-seconds (if (in-one?) 2 (most-seconds)))) (read-words s))))) ; everybody waits for a transaction
;; Reading a text takes a while, so it is done before the transaction that asks what is in it
(def readings (make-parameter #f))
(def (reading texts thunk)
  (let (t (make-hash-table-string)) (for-each (lambda (s) (when (string? s) (hash-put! t s (words-of s)))) texts) (parameterize ((readings t)) (thunk))))
;; the same with a box of seconds for all of them
(def (reading-within left texts thunk) (parameterize ((for-page left)) (reading texts thunk)))
(def (read-words s)
  (let (h (parameterize ((only-words #t)) (markdown->html s (make-links "" "" "" #f))))
    (if (not h) ""
      (call-with-output-string
       (lambda (out)
         (let walk ((l (parse-html (go-text h) #f)))
           (for-each (lambda (n) (cond ((XMLText? n) (display (XMLText-data n) out))
                                       ((XMLElement? n) (unless (ormap (cut element? n <>) '("code" "pre" "a")) (walk (XMLElement-children n))) (unless (ormap (cut element? n <>) '("em" "strong" "del" "span" "sub" "sup")) (newline out)))))
                     l)))))))
(def (each-match pattern s take)            ; what take makes of the first group's place, each time the pattern is found
  (let loop ((at 0) (out []) (sub (rx-text s)))
    (let (m (and (<= at (string-length s)) (rx-positions pattern sub at)))
      (if (not m) (reverse out) (loop (cdadr m) (cons (take (caadr m) (cdadr m)) out) sub)))))
(def (keywords name default) (filter (lambda (w) (andmap char-alphabetic? (string->list w))) (map string-downcase (words-setting (string-append "repository.pull-request." name) default))))
(def close-words (delay (keywords "CLOSE_KEYWORDS" "close,closes,closed,fix,fixes,fixed,resolve,resolves,resolved")))
(def reopen-words (delay (keywords "REOPEN_KEYWORDS" "reopen,reopens,reopened")))
(def (word-pattern before words) (if (null? words) "$x" (string-append before "(?i:(" (joined words "|") ")):? $"))) ; none: matches nothing
(def closing-word (delay (word-pattern "(?:\\s|^|\\(|\\[)" (force close-words))))
(def reopening-word (delay (word-pattern "(?:\\s|^|\\(|\\[)" (force reopen-words))))
;; no longer than what is before a number has to be looked at
(def before-number (delay (+ 4 (foldl (lambda (w n) (max n (string-length w))) 0 (append (force close-words) (force reopen-words))))))
(def either-word (delay (word-pattern "(?:^|\\s|\\()" (append (force close-words) (force reopen-words)))))
;; => ("owner/name" or #f, number, 0 | 1 when it closes that one | 2 when it reopens it), of issues that may not exist
(def (references-in s)
  (let* ((s (words-of s)) (one (lambda (a b) (let* ((word (substring s a b)) (i (or (string-index word #\#) (string-index word #\!))) (before (substring s (max 0 (- a (force before-number))) a)))
                                               [(and (> i 0) (substring word 0 i)) (string->number (substring word (+ i 1) (string-length word)))
                                                (cond ((rx-find (force closing-word) before) 1) ((rx-find (force reopening-word) before) 2) (else 0))]))))
    (append (each-match (cdr (assq 'issue link-patterns)) s one) (each-match (cdr (assq 'other link-patterns)) s one))))
(def (mentions-in s) (let (s (words-of s)) (each-match (cdr (assq 'user link-patterns)) s (lambda (a b) (substring s (+ a 1) b)))))

;;; A commit's message: its links, and the rest as a link to the commit (modules/templates/util_render.go)

(def (metas-names metas) (and (hash-table? metas) (hash-get metas 'names)))
;; Whoever pushes writes them, as long as they like, and a list shows fifty: only so much of each is shown, and what is longer than anybody writes, or takes
;; too long, comes without links
(def longest-subject 2000) (def longest-body 65536) (def longest-linked 20000) ; characters
(def (cut-off s most) (if (> (string-length s) most) (string-append (substring s 0 most) "…") s))
(def (message-html s names link)
  (def (plain) (html->string [(if link (link-to link "default-link muted" [(XMLText s)]) (XMLText s))]))
  (if (> (string-length s) longest-linked) (plain)
    (with-catch (lambda (_) (plain)) (lambda () (parameterize ((most-seconds (if (in-one?) 1 2)) (most-commits 20)) (in-time (lambda () (linked-message s names link))))))))
(def (linked-message s names link)
  (let ((nodes (with-references s names (if link (cons url-pattern link-patterns) text-patterns)))
        (linked (lambda (n) (cond ((XMLText? n) (link-to link "default-link muted" [n])) ((equal? (and (element? n "span") (attribute n "class")) "issue-keyword") (element "span" (attributes n) [(link-to link "default-link muted" (XMLElement-children n))])) (else n)))))
    (html->string (if link (map linked nodes) nodes))))
(def (with-code s) (html (rx-replace* "`([^`]+)`" s "<code class=\"inline-code-block\">\\1</code>")))
(def (head-of s) (let (i (string-index s #\newline)) (if i (substring s 0 i) s)))
(define-helper! "RenderCommitMessage" (lambda (ctx message (metas #f)) (with-code (message-html (cut-off (head-of (string-trim (go-text message))) longest-subject) (metas-names metas) #f))))
(define-helper! "RenderCommitMessageLinkSubject" (lambda (ctx message link (metas #f)) (with-code (message-html (cut-off (string-trim (head-of (string-trim (go-text message)))) longest-subject) (metas-names metas) (go-text link)))))
(define-helper! "RenderCommitBody"
  (lambda (ctx message (metas #f))
    (let* ((s (string-trim (go-text message))) (i (string-index s #\newline))) (html (if i (message-html (string-trim-left* (cut-off (substring s i (string-length s)) longest-body)) (metas-names metas) #f) "")))))
(def (string-trim-left* s) (rx-replace "^\\s+" s ""))

;;; Titles and names: text with emoji, and `code`

(def (emoji-html s) (html (html->string (with-emoji s))))
(def title-patterns (filter (lambda (p) (not (eq? (car p) 'user))) link-patterns)) ; no @name is a link there
(def (title-html s names)
  (let loop ((s s) (out []))
    (let (m (rx-positions "`([^`]+)`" s))
      (if (not m) (html (html->string (append-reverse* out (with-references s names title-patterns))))
        (loop (substring s (cdar m) (string-length s))
              (cons (element "code" [["class" . "inline-code-block"]] [(XMLText (substring s (caadr m) (cdadr m)))]) (append (reverse (with-references (substring s 0 (caar m)) names title-patterns)) out)))))))
;; a repository's description: a few tags, emoji, addresses as links
(def nobody (make-names "/" #f false false #f false))
(def (description-html s) (with-catch (lambda (e) (html (escape-text s))) (lambda () (described s))))
(def (described s)
  (let escaped ((s s) (out ""))
    (let (m (rx-positions "`[^`]+`" s))
      (if m (escaped (substring s (cdar m) (string-length s)) (string-append out (substring s 0 (caar m)) (escape-text (substring s (caar m) (cdar m)))))
        (html (sanitize-description (let dressed ((l (parse-html (string-append out s))) (in-link? #f))
                                      (gather (lambda (n)
                                                (cond ((XMLText? n) (if in-link? (with-emoji (XMLText-data n)) (map (lambda (n) (if (element? n "a") (element "a" [(cons "href" (attribute n "href")) ["target" . "_blank"] ["rel" . "noopener noreferrer"]] (XMLElement-children n)) n)) (with-references (XMLText-data n) nobody [url-pattern]))))
                                                      ((XMLElement? n) [(element (local-name n) (attributes n) (dressed (XMLElement-children n) (or in-link? (element? n "a"))))])
                                                      (else [])))
                                              l))))))))
(vector-set! describe 0 description-html)
(def (append-reverse* a b) (if (null? a) b (append-reverse* (cdr a) (cons (car a) b))))
;; :name: => the character itself
(def (with-aliases s)
  (let (names (cdr (force emoji)))
    (let loop ((s s) (out ""))
      (let (m (rx-positions ":([A-Za-z0-9_+-]+):" s))
        (if (not m) (string-append out s)
          (let (e (hash-get names (substring s (caadr m) (cdadr m))))
            (if e (loop (substring s (cdar m) (string-length s)) (string-append out (substring s 0 (caar m)) (car e)))
              (loop (substring s (- (cdar m) 1) (string-length s)) (string-append out (substring s 0 (- (cdar m) 1)))))))))))
(def (emoji-of name) (let (e (hash-get (cdr (force emoji)) name)) (if e (car e) (string-append "<img alt=\":" (escape-text name) ":\" src=\"/assets/img/emoji/" (path-escape name) ".png\"></img>"))))
