;;; markup.ss: Markdown as Forgejo shows it (modules/markup/markdown and html.go).
;;; Not yet: colours in code, and links for @names, #numbers and commit ids.
(import :std/text/markup/md :std/text/markup/xml :std/text/markup/html :std/text/pregexp :std/string/misc
        "../template/value" "settings" "locale" "helpers" "sanitize")
(export markdown->html markup-type (struct-out links) emoji-html title-html with-aliases emoji-of references-in mentions-in (struct-out names))

;; base: /owner/repo; branch: "branch/main" or ""; folder: where the file is; file?: a file of the repository
(defstruct links (base branch folder file?) final: #t)

(def (markup-type name) (if (pregexp-match "\\.(?i:md|markdown|mdown|mkd|livemd)$" name) "markdown" ""))

;;; Addresses

(def (absolute? s) (or (pregexp-match "^[A-Za-z][A-Za-z0-9-]*://" s) (string-prefix? "//" s)))
(def (scheme? s) (pregexp-match "^[A-Za-z][A-Za-z0-9+.-]*:" s))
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
(def (url-join base rel)
  (cond
   ((scheme? rel) rel)
   (else
    (let* ((m (pregexp-match "^([^?#]*)(.*)$" rel)) (path (cadr m)) (path (if (and (string-suffix? "/" path) (not (string=? path "/"))) (substring path 0 (- (string-length path) 1)) path)))
      (string-append "/" (encoded (folded (if (string-prefix? "/" path) path (string-append base "/" path)))) (encoded (caddr m)))))))
(def (place l kind root?)
  (if (string=? (links-branch l) "") (links-base l)
    (string-append (links-base l) "/" kind "/" (links-branch l) (if (or root? (string=? (links-folder l) "")) "" (string-append "/" (path-escape-segments (links-folder l)))))))
(def (without-slashes s) (if (string-prefix? "/" s) (without-slashes (substring s 1 (string-length s))) s))
(def (link-address l s)
  (cond ((string=? s "") s) ((char=? (string-ref s 0) #\#) (string-append "#user-content-" (substring s 1 (string-length s)))) ((or (absolute? s) (string-prefix? "mailto:" s)) s)
        (else (let (root? (and (string-prefix? "/" s) (links-file? l))) (url-join (place l "src" root?) (if root? (without-slashes s) s))))))
(def (image-address l s)
  (if (or (string=? s "") (absolute? s)) s
    (let (root? (and (string-prefix? "/" s) (links-file? l))) (url-join (place l "media" root?) (without-slashes s)))))

;; the ids of the headings so far, in the text being made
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
    (let try ((id base) (n 1))
      (if (hash-get (ids) id) (try (string-append base "-" (number->string n)) (+ n 1)) (begin (hash-put! (ids) id #t) id)))))

;;; What the renderer made, in Forgejo's dress. HTML of the text itself is still raw here and passes as it is.

(def (element name attributes children) (make-html-element name (map (lambda (a) (make-html-attribute (car a) (cdr a))) attributes) children))
(def (attributes n) (map (lambda (a) (cons (XMLName-local (XMLAttribute-name a)) (XMLAttribute-value a))) (XMLElement-attributes n)))
(def (attribute n k) (let (a (assoc k (attributes n))) (and a (cdr a))))
(def (but l . names) (filter (lambda (a) (not (member (car a) names))) l))
(def (element? n name) (and (XMLElement? n) (string=? (local-name n) name)))
(def (children-text n) (cond ((XMLText? n) (XMLText-data n)) ((XMLElement? n) (apply string-append (map children-text (XMLElement-children n)))) (else "")))
(def (gather f l) (apply append (map f l)))

(def (dress n l in-link?)                   ; => nodes
  (if (not (XMLElement? n)) [n]
    (let* ((name (local-name n)) (a (attributes n)) (inside (lambda () (gather (cut dress <> l in-link?) (XMLElement-children n)))) (auto (lambda (a) (append a '(("dir" . "auto"))))))
      (cond
       ((member name '("h1" "h2" "h3" "h4" "h5" "h6")) [(element name [(cons "id" (heading-id (children-text n))) '("dir" . "auto")] (inside))])
       ((string=? name "p") [(element name (auto a) (inside))])
       ((member name '("ul" "ol")) [(element name (auto (but a "class")) (inside))])
       ((string=? name "li") [(task-item n a (inside))])
       ((string=? name "blockquote") [(callout n l)])
       ((string=? name "pre") (code-block n))
       ((string=? name "code") [(let (c (string-downcase (children-text n))) (if (colour? c) (element "code" a (append (inside) [(element "span" [["class" . "color-preview"] (cons "style" (string-append "background-color: " c))] [])])) n))])
       ((and (string=? name "span") (pregexp-match "^math (inline|display)$" (or (attribute n "class") "")))
        => (lambda (m) [(element "code" [(cons "class" (if (equal? (cadr m) "display") "language-math display is-loading" "language-math is-loading"))] [(XMLText (let (t (children-text n)) (string-trim (substring t 2 (- (string-length t) 2)))))])]))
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
  (let* ((l (without-ends inside)) (deep? (and (pair? l) (element? (car l) "p"))) (first (if deep? (XMLElement-children (car l)) l)) (m (and (pair? first) (XMLText? (car first)) (pregexp-match "^\\[([ xX])\\]\\s" (XMLText-data (car first))))))
    (if (not m) (element "li" a inside)
      (let* ((text (XMLText-data (car first))) (rest (cons (XMLText (substring text 4 (string-length text))) (cdr first))))
        (element "li" [["class" . "task-list-item"]]
                 (cons (element "input" (append '(("type" . "checkbox") ("disabled" . "")) (if (string=? (cadr m) " ") [] '(("checked" . "")))) [])
                       (if deep? (cons (element "p" (attributes (car l)) rest) (cdr l)) rest)))))))
(def (blank? n) (and (XMLText? n) (string=? (string-trim (XMLText-data n)) "")))
(def (without-ends l)                       ; without the line breaks around what is in it
  (let* ((first (lambda (l) (cond ((null? l) l) ((blank? (car l)) (cdr l)) ((XMLText? (car l)) (cons (XMLText (pregexp-replace "^\\n+" (XMLText-data (car l)) "")) (cdr l))) (else l))))
         (last (lambda (l) (reverse (let (l (reverse l)) (cond ((null? l) l) ((blank? (car l)) (cdr l)) ((XMLText? (car l)) (cons (XMLText (pregexp-replace "\\n+$" (XMLText-data (car l)) "")) (cdr l))) (else l)))))))
    (last (first l))))

;; the first row is the head; where a column stands is said with align
(def (table n l)
  (let* ((rows (filter (cut element? <> "tr") (XMLElement-children n))) (line (XMLText "\n"))
         (cell (lambda (c) (let (m (pregexp-match "text-align: *(left|center|right)" (or (attribute c "style") ""))) (element (local-name c) (if m [(cons "align" (cadr m))] []) (gather (cut dress <> l #f) (XMLElement-children c))))))
         (row (lambda (r) [(element "tr" [] (cons line (gather (lambda (c) (if (XMLElement? c) [(cell c) line] [])) (XMLElement-children r)))) line])))
    (element "table" []
      (append [line] (if (null? rows) [] [(element "thead" [] (cons line (row (car rows)))) line]) (if (or (null? rows) (null? (cdr rows))) [] [(element "tbody" [] (cons line (gather row (cdr rows)))) line])))))

(def (note-name address) (let (m (pregexp-match "^#?fn(?:ref)?(.*)$" (or address ""))) (string-append "user-content-" (if m (cadr m) ""))))
(def (dress-note n l)
  (cond
   ((not (XMLElement? n)) [n])
   ((string=? (local-name n) "li") [(element "li" [(cons "id" (string-append "fn:" (note-name (attribute n "id"))))] (gather (cut dress-note <> l) (XMLElement-children n)))])
   ((equal? (attribute n "role") "doc-backlink") [(XMLText " ") (element "a" [(cons "href" (string-append "#fnref:" (note-name (attribute n "href"))))] (XMLElement-children n))])
   ((member (local-name n) '("ol" "p")) [(element (local-name n) (if (string=? (local-name n) "p") '(("dir" . "auto")) []) (gather (cut dress-note <> l) (XMLElement-children n)))])
   (else (dress n l #f))))

;; ```scheme … ```
(def (code-block n)
  (let* ((c (find (lambda (c) (element? c "code")) (XMLElement-children n))) (class (or (and c (attribute c "class")) "")) (m (pregexp-match "^language-([\\w+#.-]+)" class)))
    (if (not m) [(element "pre" '(("class" . "code-block")) [(element "code" '(("class" . "chroma language-text display")) (if c (XMLElement-children c) (XMLElement-children n)))])]
      (let (language (string-downcase (cadr m)))
        [(element "pre" [(cons "class" (if (member language '("math" "mermaid")) "code-block is-loading" "code-block"))] [(element "code" [(cons "class" (string-append "chroma language-" language " display"))] (XMLElement-children c))])]))))

;; > [!NOTE]
(def callouts '(("note" "octicon-info" "Note") ("tip" "octicon-light-bulb" "Tip") ("important" "octicon-report" "Important") ("warning" "octicon-alert" "Warning") ("caution" "octicon-stop" "Caution")))
(def (callout n l)
  (let* ((inside (filter (lambda (c) (not (and (XMLText? c) (string=? (string-trim (XMLText-data c)) "")))) (XMLElement-children n))) (first (and (pair? inside) (element? (car inside) "p") (car inside)))
         (m (and first (pregexp-match "^\\s*\\[!([A-Za-z]+)\\][ \\t]*(\\n|$)" (children-text first)))) (kind (and m (assoc (string-downcase (cadr m)) callouts))) (dressed (lambda (nodes) (gather (cut dress <> l #f) nodes))))
    (if (not kind) (element "blockquote" (attributes n) (dressed (XMLElement-children n)))
      (let (rest (after-marker (XMLElement-children first) (string-length (car m))))
        (element "blockquote" [(cons "class" (string-append "attention-header attention-" (car kind)))]
          (append [(element "p" '(("class" . "attention-title") ("dir" . "auto")) [(make-html-raw (safe-text (svg (cadr kind)))) (element "strong" [(cons "class" (string-append "attention-" (car kind)))] [(XMLText (caddr kind))])])]
                  (if (null? rest) [] [(element "p" '(("dir" . "auto")) (dressed rest))]) (dressed (cdr inside))))))))
(def (after-marker nodes n)                 ; without the first n characters of text
  (cond ((or (null? nodes) (zero? n)) nodes)
        (else (let* ((t (children-text (car nodes))) (k (string-length t))) (if (<= k n) (after-marker (cdr nodes) (- n k)) (cons (XMLText (substring t n k)) (cdr nodes)))))))

(def (colour? s)
  (or (pregexp-match "^#([0-9a-f]{3,4}|[0-9a-f]{6}|[0-9a-f]{8})$" s) (pregexp-match "^hsla?\\( *\\d{1,3}, *\\d{1,3}%, *\\d{1,3}%(, *(1|1\\.0|0|0\\.\\d+))?\\)$" s) (pregexp-match "^rgba?\\(( *\\d{1,3}%?,){2} *\\d{1,3}%?(, *(1(\\.0)?|0|0\\.\\d+))?\\)$" s)))

;;; What is done to all of it once it is parsed: ids of its own, images' addresses, emoji

(def (own s) (if (or (string-prefix? "user-content-" s) (pregexp-match "^fn(ref)?:" s)) s (string-append "user-content-" s)))
(def (finish n l in-link? plain?)
  (cond
   ((XMLText? n) (cond (plain? [n]) (in-link? (with-emoji (XMLText-data n))) (else (with-references (XMLText-data n) (current-names)))))
   ((not (XMLElement? n)) [])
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
        (if (and (string=? name "i") (pregexp-match "\\bicon\\b" (or (attribute n "class") ""))) []
          (gather (cut finish <> l (or in-link? (string=? name "a")) (or plain? (and (member name '("code" "pre" "svg")) #t))) (XMLElement-children n)))
        namespace: (XMLName-uri (XMLElement-name n)))]))))

(def emoji                                  ; first letter => (code description alias), the longest first; and by alias
  (delay
    (let ((codes (make-hash-table)) (names (make-hash-table-string)))
      (for-each
       (lambda (line)
         (let (p (pregexp-match "^([^\t]+)\t([^\t]*)\t(.*)$" line))
           (when p
             (let* ((aliases (string-split (cadddr p) #\space)) (e [(cadr p) (caddr p) (car aliases)]))
               (hash-update! codes (string-ref (cadr p) 0) (cut cons e <>) [])
               (for-each (lambda (a) (hash-put! names a e)) aliases)))))
       (string-split (read-text (string-append (assets) "/data/emoji.tsv")) #\newline))
      (hash-for-each (lambda (k l) (hash-put! codes k (list-sort (lambda (a b) (> (string-length (car a)) (string-length (car b)))) l))) (hash-copy codes))
      (cons codes names))))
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
           ((and (char>? c #\delete) (find (lambda (e) (let (k (string-length (car e))) (and (<= (+ i k) n) (string=? (substring s i (+ i k)) (car e))))) (hash-ref codes c [])))
            => (lambda (e) (let (j (+ i (string-length (car e)))) (loop j j (cons (emoji-node e) (text from i out))))))
           (else (loop (+ i 1) from out))))))))

(def dialect (new-md-dialect base: gfm heading-ids: #f task-lists?: #f front-matter?: #t))
;; a footnote's text right below another's: the library takes it for more of the first
(def (apart-notes text)
  (if (not (text-at text "\n[^")) text
    (let loop ((lines (string-split text #\newline)) (note? #f) (out []))
      (if (null? lines) (join-lines (reverse out))
        (let (this? (and (pregexp-match "^\\[\\^[^\\]\\s]+\\]:" (car lines)) #t))
          (loop (cdr lines) this? (cons (car lines) (if (and this? note?) (cons "" out) out))))))))
(def (join-lines l) (call-with-output-string (lambda (out) (for-each (lambda (x) (display x out) (newline out)) l))))

;; the YAML at the top, as a table of its names when it is that simple, else as it is
(def (front-matter yaml)
  (if (or (not yaml) (string=? (string-trim yaml) "")) []
    (let* ((lines (filter (lambda (s) (not (string=? (string-trim s) ""))) (string-split yaml #\newline))) (pairs (map (lambda (s) (pregexp-match "^([\\w-]+):[ \t]+([^\\[\\{|>&*!].*)$" s)) lines)))
      [(element "details" []
         [(element "summary" [] [(element "i" '(("class" . "icon table")) [])])
          (if (andmap values* pairs)
            (element "table" [] [(element "thead" [] [(element "tr" [] (map (lambda (p) (element "th" [] [(XMLText (cadr p))])) pairs))]) (element "tbody" [] [(element "tr" [] (map (lambda (p) (element "td" [] [(XMLText (unquoted (string-trim (caddr p))))])) pairs))])])
            (element "pre" [] [(element "code" [] [(XMLText yaml)])]))])])))
(def (values* x) x)

;; safe HTML, or #f when it can't be made (nested too deep)
(def (markdown->html text l (names #f))
  (with-catch
   (lambda (e) #f)
   (lambda ()
    (parameterize ((ids (make-hash-table-string)) (current-names names))
     (let* ((nodes (let (document (string->md (apart-notes text) dialect: dialect)) (append (front-matter (md-document-front-matter document)) (gather (cut dress <> l #f) (md->html-fragment document))))) (parsed (parse-html (html->string nodes))))
       (let (safe (sanitize-nodes (gather (cut finish <> l #f #f) parsed))) (html (with-positions safe text))))))))

;; where in the text each box to tick is, for the page's script to change it: "[ ]" counted from the text's start, in
;; bytes. None when the text has more or fewer of them than the page.
(def box "<input type=\"checkbox\" disabled=\"\"")
(def (box-places text)
  (let loop ((lines (string-split text #\newline)) (at 0) (fence #f) (out []))
    (if (null? lines) (reverse out)
      (let* ((s (car lines)) (next (+ at 1 (u8vector-length (string->utf8 s)))) (f (pregexp-match "^[ \t>]*(```|~~~)" s)) (m (and (not fence) (not f) (pregexp-match-positions "^[ \t>]*(?:(?:[-*+]|[0-9]{1,9}[.)])[ \t]+)+\\[[ xX]\\]\\s" s))))
        (loop (cdr lines) next (cond ((not f) fence) ((not fence) (cadr f)) ((string=? fence (cadr f)) #f) (else fence))
              (if m (cons (+ at (u8vector-length (string->utf8 (substring s 0 (string-index s #\[))))) out) out))))))
(def (with-positions s text)
  (if (not (text-at s box)) s
    (let ((parts (let loop ((s s) (out [])) (let (i (text-at s box)) (if i (loop (substring s (+ i (string-length box)) (string-length s)) (cons (substring s 0 i) out)) (reverse (cons s out)))))) (places (box-places text)))
      (if (not (= (length parts) (+ 1 (length places)))) s
        (apply string-append (car parts) (append-map* (lambda (part at) [box " data-source-position=\"" (number->string at) "\"" (let (end (string-index part #\>)) (if (and end (not (string-prefix? "/" (substring part (max 0 (- end 1)) end)))) (string-append (substring part 0 end) "/" (substring part end (string-length part))) part))]) (cdr parts) places))))))
(def (append-map* f a b) (apply append (map f a b)))

;; the notes above a page: words of the locale, with names in them
(define-helper! "SanitizeHTML" (lambda (s) (html (sanitize (go-text s)))))

;;; What a text points at: #12, !12, owner/repo#12, @name and a commit's id (modules/references). user? and commit?
;;; say whether there is one; base: the address of the repository, site: that of the server, with a / at the end.

(defstruct names (site base user? commit?) final: #t)
(def current-names (make-parameter #f))
(def link-patterns
  (list (cons 'issue "(?:\\s|^|\\(|\\[|'|\")([#!][0-9]+)(?=\\s|$|\\)|\\]|'|\"|[:;,.?!]\\s|[:;,.?!]$)")
        (cons 'other "(?:\\s|^|\\(|\\[)([0-9a-zA-Z_.-]+/[0-9a-zA-Z_.-]+[#!][0-9]+)(?=\\s|$|\\)|\\]|[:;,.?!]\\s|[:;,.?!]$)")
        (cons 'user "(?:\\s|^|\\(|\\[)(@[0-9a-zA-Z_](?:[0-9a-zA-Z_.-]*[0-9a-zA-Z_-])?)(?='|\\s|[:,;.?!]\\s|[:,;.?!]?$|\\)|\\])")
        (cons 'commit "(?:^|\\s)[^0-9A-Za-z_]*([0-9a-f]{7,64})(?=[^0-9A-Za-z_]*(?:\\s|$))")))
(def (link-to address class nodes) (element "a" [(cons "href" address) (cons "class" class)] nodes))
(def (short-id s) (if (> (string-length s) 10) (substring s 0 10) s))
(def url-pattern (cons 'url "(https?://[^\\s\"'<>`]*[^\\s\"'<>`.,;:!?)\\]])"))
(def (with-references s names (patterns link-patterns))
  (if (or (not names) (> (string-length s) 100000)) (with-emoji s)
    (let next ((from 0) (out []))
      (def (link kind a b)                  ; => a node, or #f: it is only text
        (let* ((word (substring s a b)) (i (and (eq? kind 'other) (or (string-index word #\#) (string-index word #\!)))) (number (lambda (i) (string-append (if (char=? (string-ref word i) #\!) "/pulls/" "/issues/") (substring word (+ i 1) (string-length word))))))
          (case kind
            ((url) (link-to word "link" [(XMLText word)]))
            ((issue) (and (names-base names) (link-to (string-append (names-base names) (number 0)) "ref-issue" [(XMLText word)])))
            ((other) (link-to (string-append (names-site names) (substring word 0 i) (number i)) "ref-issue" [(XMLText word)]))
            ((user) (let (n (substring word 1 (string-length word))) (and ((names-user? names) n) (link-to (string-append (names-site names) n) "mention" [(XMLText word)]))))
            (else (and (pregexp-match "[0-9]" word) ((names-commit? names) word) (link-to (string-append (names-base names) "/commit/" word) "commit" [(element "code" [] [(XMLText (short-id word))])]))))))
      (def (first-of from)                  ; the first thing that is a link => (start end node)
        (foldl (lambda (p best)
                 (let look ((at from))
                   (let (m (and (<= at (string-length s)) (pregexp-match-positions (cdr p) s at)))
                     (if (or (not m) (and best (>= (caadr m) (car best)))) best
                       (let (node (link (car p) (caadr m) (cdadr m))) (if node [(caadr m) (cdadr m) node] (look (cdadr m))))))))
               #f patterns))
      (let (f (and (< from (string-length s)) (first-of from)))
        (if (not f) (append-reverse* out (with-emoji (substring s from (string-length s))))
          (let* ((before (substring s from (car f))) (word (and (equal? (attribute (caddr f) "class") "ref-issue") (pregexp-match-positions "(?:^|\\s|\\()(?i:(close[sd]?|fix(?:e[sd])?|resolve[sd]?|reopen(?:s|ed)?)):? $" before)))
                 (nodes (if word (append (with-emoji (substring before 0 (caadr word))) [(element "span" [["class" . "issue-keyword"]] [(XMLText (substring before (caadr word) (cdadr word)))])] (with-emoji (substring before (cdadr word) (string-length before)))) (with-emoji before))))
            (next (cadr f) (cons (caddr f) (append-reverse* nodes out)))))))))

;; the words of Markdown, without what is code or a link already; (plain . s) is s itself
(def (words-of s)
  (if (pair? s) (cdr s)
    (let (h (markdown->html s (make-links "" "" "" #f)))
      (if (not h) ""
        (call-with-output-string
         (lambda (out)
           (let walk ((l (parse-html (go-text h))))
             (for-each (lambda (n) (cond ((XMLText? n) (display (XMLText-data n) out))
                                         ((XMLElement? n) (unless (ormap (cut element? n <>) '("code" "pre" "a")) (walk (XMLElement-children n))) (unless (ormap (cut element? n <>) '("em" "strong" "del" "span" "sub" "sup")) (newline out)))))
                       l))))))))
(def (each-match pattern s take)            ; what take makes of the first group's place, each time the pattern is found
  (let loop ((at 0) (out []))
    (let (m (and (<= at (string-length s)) (pregexp-match-positions pattern s at)))
      (if (not m) (reverse out) (loop (cdadr m) (cons (take (caadr m) (cdadr m)) out))))))
;; => ("owner/name" or #f, number, 0 | 1 when it closes that one | 2 when it reopens it), of issues that may not exist
(def (references-in s)
  (let* ((s (words-of s)) (one (lambda (a b) (let* ((word (substring s a b)) (i (or (string-index word #\#) (string-index word #\!))) (before (substring s 0 a)))
                                               [(and (> i 0) (substring word 0 i)) (string->number (substring word (+ i 1) (string-length word)))
                                                (cond ((pregexp-match "(?:\\s|^|\\(|\\[)(?i:close[sd]?|fix(?:e[sd])?|resolve[sd]?):? $" before) 1) ((pregexp-match "(?:\\s|^|\\(|\\[)(?i:reopen(?:s|ed)?):? $" before) 2) (else 0))]))))
    (append (each-match (cdr (assq 'issue link-patterns)) s one) (each-match (cdr (assq 'other link-patterns)) s one))))
(def (mentions-in s) (let (s (words-of s)) (each-match (cdr (assq 'user link-patterns)) s (lambda (a b) (substring s (+ a 1) b)))))

;;; A commit's message: its links, and the rest as a link to the commit (modules/templates/util_render.go)

(def (metas-names metas) (and (hash-table? metas) (hash-get metas 'names)))
(def (message-html s names link)
  (let ((nodes (with-references s names (cons url-pattern link-patterns)))
        (linked (lambda (n) (cond ((XMLText? n) (link-to link "default-link muted" [n])) ((equal? (and (element? n "span") (attribute n "class")) "issue-keyword") (element "span" (attributes n) [(link-to link "default-link muted" (XMLElement-children n))])) (else n)))))
    (html->string (if link (map linked nodes) nodes))))
(def (with-code s) (html (pregexp-replace* "`([^`]+)`" s "<code class=\"inline-code-block\">\\1</code>")))
(def (head-of s) (let (i (string-index s #\newline)) (if i (substring s 0 i) s)))
(define-helper! "RenderCommitMessage" (lambda (ctx message (metas #f)) (with-code (message-html (head-of (string-trim (go-text message))) (metas-names metas) #f))))
(define-helper! "RenderCommitMessageLinkSubject" (lambda (ctx message link (metas #f)) (with-code (message-html (string-trim (head-of (string-trim (go-text message)))) (metas-names metas) (go-text link)))))
(define-helper! "RenderCommitBody"
  (lambda (ctx message (metas #f))
    (let* ((s (string-trim (go-text message))) (i (string-index s #\newline))) (html (if i (message-html (string-trim-left* (substring s i (string-length s))) (metas-names metas) #f) "")))))
(def (string-trim-left* s) (pregexp-replace "^\\s+" s ""))

;;; Titles and names: text with emoji, and `code`

(def (emoji-html s) (html (html->string (with-emoji s))))
(def title-patterns (filter (lambda (p) (not (eq? (car p) 'user))) link-patterns)) ; no @name is a link there
(def (title-html s names)
  (let loop ((s s) (out []))
    (let (m (pregexp-match-positions "`([^`]+)`" s))
      (if (not m) (html (html->string (append-reverse* out (with-references s names title-patterns))))
        (loop (substring s (cdar m) (string-length s))
              (cons (element "code" [["class" . "inline-code-block"]] [(XMLText (substring s (caadr m) (cdadr m)))]) (append (reverse (with-references (substring s 0 (caar m)) names title-patterns)) out)))))))
;; a repository's description: a few tags, emoji, addresses as links
(def nobody (make-names "/" #f (lambda (_) #f) (lambda (_) #f)))
(def (description-html s)
  (let escaped ((s s) (out ""))
    (let (m (pregexp-match-positions "`[^`]+`" s))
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
      (let (m (pregexp-match-positions ":([A-Za-z0-9_+-]+):" s))
        (if (not m) (string-append out s)
          (let (e (hash-get names (substring s (caadr m) (cdadr m))))
            (if e (loop (substring s (cdar m) (string-length s)) (string-append out (substring s 0 (caar m)) (car e)))
              (loop (substring s (- (cdar m) 1) (string-length s)) (string-append out (substring s 0 (- (cdar m) 1)))))))))))
(def (emoji-of name) (let (e (hash-get (cdr (force emoji)) name)) (if e (car e) (string-append "<img alt=\":" (escape-text name) ":\" src=\"/assets/img/emoji/" (path-escape name) ".png\"></img>"))))
