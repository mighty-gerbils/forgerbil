;;; sanitize.ss: HTML someone else wrote, as Forgejo lets it onto a page (modules/markup/sanitizer.go and bluemonday's UGCPolicy).
;;; The text is parsed as a browser parses it. Only elements and attributes named here are written again, all text escaped:
;;; nothing of the original markup is ever copied.
(import :std/text/markup/xml :std/text/markup/html "../text/patterns" "../text/bounded" :std/string/misc)
(export set-through! as-written? set-schemes! set-more-rules! rules-besides sanitize sanitize-nodes sanitize-description parse-html plain-element? local-name escape-text)

;; raises an error when it would become too large or take too long. checked?: #f for what only a program of ours has written
(def (parse-html text (checked? #t)) (when checked? (check-html! text)) (apart (string-length text) (lambda () (read-html-fragment text scripting?: #t))))
(def (sanitize text) (sanitize-nodes (parse-html text)))
(def (sanitize-nodes nodes) (call-with-output-string (lambda (out) (for-each (cut write-node <> out) nodes))))

(def (set-of . names) (let (t (make-hash-table-string)) (for-each (lambda (n) (hash-put! t n #t)) names) t))
(def (words s) (string-split s #\space))
(def (has? t k) (hash-get t k))

(def elements
  (apply set-of (words "a abbr acronym article aside b bdi bdo blockquote br button caption center-is-not cite code col colgroup dd del details dfn div dl dt em figcaption figure h1 h2 h3 h4 h5 h6 h7 h8 hgroup hr i img input ins kbd label li mark meter ol p pre progress q rp rt ruby s samp section small span strike strong sub summary sup table tbody td tfoot th thead time tr tt u ul var video wbr svg path")))
(def dropped (apply set-of (words "script style iframe object embed noscript noembed noframes frame frameset template applet"))) ; with what's in them
(def childless (apply set-of (words "br hr img input wbr col")))
(def needs-attributes (set-of "a" "img" "input"))

;; for these elements, these attributes, whatever they say
(def general-elements
  (apply set-of (words "h1 h2 h3 h4 h5 h6 h7 h8 br b i strong em a pre code img tt div ins del sup sub p ol ul table thead tbody tfoot blockquote label dl dt dd kbd q samp var hr ruby rt rp li tr td th s strike summary details caption figure figcaption abbr bdo cite dfn mark small span time video wbr")))
(def general-attributes
  (apply set-of (words "abbr accept accept-charset accesskey align alt aria-describedby aria-hidden aria-label aria-labelledby axis border cellpadding cellspacing char charoff charset checked clear cols colspan color compact coords datetime dir disabled enctype for frame headers height hreflang hspace ismap label lang maxlength media method multiple name nohref noshade nowrap open prompt readonly rel rev rows rowspan rules scope selected shape size span start summary tabindex target title type usemap valign value vspace width itemprop")))

;; element, attribute, what the value has to be
(def (rule element attribute pattern) (cons (string-append element " " attribute) (rx-compile pattern)))
(def rules
  (let (t (make-hash-table-string))
    (for-each
     (lambda (r) (hash-update! t (car r) (cut cons (cdr r) <>) []))
     (list
      (rule "pre" "class" "^code-block( is-loading)?$") (rule "p" "class" "^attention-title$") (rule "blockquote" "class" "^attention-header attention-\\w+$") (rule "strong" "class" "^attention-\\w+$")
      (rule "svg" "class" "^svg octicon-[\\w-]+$") (rule "svg" "viewbox" "^[0-9 .]+$") (rule "svg" "width" "^\\d+$") (rule "svg" "height" "^\\d+$") (rule "svg" "aria-hidden" "^true$") (rule "path" "d" "^[-0-9A-Za-z., ]+$") (rule "path" "fill-rule" "^\\w+$")
      (rule "code" "class" "^(chroma )?language-[\\w-]+( display)?( is-loading)?$") (rule "code" "class" "^code-inner$")
      (rule "input" "type" "^checkbox$") (rule "input" "checked" "^(checked)?$") (rule "input" "disabled" "^(disabled)?$") (rule "input" "data-source-position" "^\\d+$") (rule "button" "type" "^button$") (rule "button" "title" "") (rule "button" "class" "^toggle-escape-button btn interact-bg$") (rule "td" "class" "^(lines-num|lines-code chroma|lines-escape)$") (rule "div" "class" "^(file-preview-box|ui table|header|ui warning message tw-text-left)$") (rule "table" "class" "^file-preview$")
      (rule "a" "class" "^(ref-issue( ref-external-issue)?|mention|muted|text black)$") (rule "li" "class" "^(task-list-item|unchecked|checked|indeterminate)$") (rule "i" "class" "^icon(\\s+[A-Za-z0-9_-]+)+$") (rule "img" "class" "^emoji$") (rule "img" "loading" "^lazy$")
      (rule "span" "class" "^(icon(\\s+[A-Za-z0-9_-]+)+|emoji|language-math display|language-math inline|[a-z][a-z0-9]{0,2}|color-preview|text grey|ambiguous-code-point|issue-keyword)$") (rule "span" "data-alias" "^[a-zA-Z0-9_+-]+$") (rule "span" "data-tooltip-content" "") (rule "span" "data-line-number" "^[0-9]+$")
      (rule "video" "autoplay" "") (rule "video" "controls" "") (rule "div" "itemscope" "") (rule "div" "itemtype" "")))
    t))
;; what app.ini allows besides ([markup.sanitizer.…]), for all, or for what one program makes: each is (element attribute . pattern or #f), or pictures: those that an address holds whole
(def more-rules []) (def rules-besides (make-parameter [])) (def (set-more-rules! l) (set! more-rules l)) (def (all-more) (append (rules-besides) more-rules))
(def (more? element attribute value) (ormap (lambda (r) (and (pair? r) (string=? (car r) element) (string=? (cadr r) attribute) (or (not (cddr r)) (rx-find (cddr r) value)) #t)) (all-more)))
(def by-way identity) (def (set-through! f) (set! by-way f)) ; where a picture is loaded from instead (edges.ss: camo)
(def as-written? (make-parameter #f)) (def (through url) (if (as-written?) url (by-way url))) ; #t: for others than a browser that shows our page
(def (matches-rule? element attribute value) (or (ormap (lambda (p) (rx-find p value)) (hash-ref rules (string-append element " " attribute) [])) (more? element attribute value)))

;; an address: any scheme but the three that run or carry something themselves; with [markdown] CUSTOM_URL_SCHEMES only those and the web's and mail's
(def schemes []) (def (set-schemes! l) (set! schemes (if (null? l) l (append '("http" "https" "mailto") (map string-downcase l)))))
(def (safe-address v)
  (let (v (string-trim v))
    (and (not (string=? v "")) (andmap (lambda (c) (and (char>? c #\space) (not (char=? c #\delete)))) (string->list (rx-replace* " " v "")))
         (let (m (rx-find "^([^/?#]*?):" v))
           (or (not m) (and (rx-find "^[A-Za-z][A-Za-z0-9+.-]*$" (cadr m)) (not (member (string-downcase (cadr m)) '("javascript" "vbscript" "data"))) (or (null? schemes) (member (string-downcase (cadr m)) schemes)))))
         (rx-replace* " " v "%20"))))

;; of a style, a plain colour
(def (safe-style v)
  (let (kept (filter given (map (lambda (part) (let (m (rx-find "^\\s*(color|background-color)\\s*:\\s*(#[0-9A-Fa-f]{3,8}|[A-Za-z]{1,30}|(?:rgb|rgba|hsl|hsla)\\([0-9., %]{1,60}\\))\\s*$" part)) (and m (string-append (cadr m) ": " (caddr m))))) (string-split v #\;))))
    (and (pair? kept) (let loop ((l (cdr kept)) (s (car kept))) (if (null? l) s (loop (cdr l) (string-append s "; " (car l))))))))
(def (given v) v)

(def (kept-value element name value)
  (cond
   ((member name '("href" "src" "cite"))
    (and (member (string-append element " " name) '("a href" "img src" "video src" "blockquote cite" "q cite" "del cite" "ins cite")) (let (v (safe-address value)) (cond ((not (string=? element "img")) v) (v (through v)) (else (and (memq 'pictures (all-more)) (rx-find "^data:image/(gif|jpeg|png|webp);base64,[A-Za-z0-9+/=]+$" value) value))))))
   ((and (string=? name "src") (more? element name value)) (safe-address value))
   ((string=? name "id") (and (not (member element '("svg" "path" "input"))) (rx-find "^[^\\s\"'<>`&]+$" value) value))
   ((string=? name "style") (and (member element '("span" "p" "th" "td")) (safe-style value)))
   ((and (has? general-attributes name) (has? general-elements element)) value)
   ((matches-rule? element name value) value)
   (else #f)))

(def (plain-element? n) (XMLElement? n))
(def (local-name n) (XMLName-local (XMLElement-name n)))
(def (space n) (XMLName-uri (XMLElement-name n)))
(def html-space "http://www.w3.org/1999/xhtml")

(def (write-node n out)
  (cond
   ((XMLText? n) (escape-text (XMLText-data n) out))
   ((XMLElement? n)
    (let* ((name (string-downcase (local-name n))) (foreign? (not (member (space n) (list "" html-space)))))
      (cond
       ((has? dropped name) #!void)
       ((or (not (or (has? elements name) (ormap (lambda (r) (and (pair? r) (string=? (car r) name))) (all-more)))) (and foreign? (not (member name '("svg" "path")))) (and (not foreign?) (member name '("svg" "path")))) (write-children n out))
       (else
        (let* ((attributes (kept-attributes n name)))
          (if (and (null? attributes) (has? needs-attributes name)) (write-children n out)
            (begin
              (write-char #\< out) (display name out)
              (for-each (lambda (a) (write-char #\space out) (display (car a) out) (display "=\"" out) (escape-text (cdr a) out) (write-char #\" out)) attributes)
              (write-char #\> out)
              (unless (has? childless name)
                (when (and (string=? name "pre") (pair? (XMLElement-children n)) (XMLText? (car (XMLElement-children n))) (string-prefix? "\n" (XMLText-data (car (XMLElement-children n))))) (newline out))
                (write-children n out)
                (display "</" out) (display name out) (write-char #\> out)))))))))
   (else #!void)))                          ; comments and the rest
(def (write-children n out) (for-each (cut write-node <> out) (XMLElement-children n)))

(def (kept-attributes n element)
  (let* ((l (filter given (map (lambda (a) (let* ((name (string-downcase (XMLName-local (XMLAttribute-name a)))) (v (and (string=? (XMLName-uri (XMLAttribute-name a)) "") (kept-value element name (XMLAttribute-value a))))) (and v (cons name v)))) (XMLElement-attributes n)))))
    (if (and (string=? element "a") (assoc "href" l))
      (append (filter (lambda (a) (not (string=? (car a) "rel"))) l)
              (list (cons "rel" (if (assoc "target" l) "nofollow noopener" "nofollow"))))
      (if (string=? element "button") (append (filter (lambda (a) (not (string=? (car a) "type"))) l) '(("type" . "button"))) l))))

(def (escape-text s (out #f))
  (if out
    (string-for-each (lambda (c) (case c ((#\&) (display "&amp;" out)) ((#\<) (display "&lt;" out)) ((#\>) (display "&gt;" out)) ((#\") (display "&#34;" out)) ((#\') (display "&#39;" out)) ((#\nul) #!void) (else (write-char c out)))) s)
    (call-with-output-string (cut escape-text s <>))))

;;; A repository's description (createRepoDescriptionPolicy): these few, and nothing else

(def simple-elements (set-of "i" "b" "em" "strong" "code"))
(def (sanitize-description nodes) (call-with-output-string (lambda (out) (for-each (cut write-simple <> out) nodes))))
(def (write-simple n out)
  (cond
   ((XMLText? n) (escape-text (XMLText-data n) out))
   ((XMLElement? n)
    (let* ((name (string-downcase (local-name n))) (own? (member (space n) (list "" html-space))) (all (lambda () (for-each (cut write-simple <> out) (XMLElement-children n))))
           (of (lambda (k) (let (a (find (lambda (a) (string=? (string-downcase (XMLName-local (XMLAttribute-name a))) k)) (XMLElement-attributes n))) (and a (XMLAttribute-value a)))))
           (attributes (cond ((not own?) []) ((string=? name "a") (link-attributes (of "href") (of "target") (of "rel"))) ((member name '("span" "img")) (filter cdr (list (cons "class" (and (equal? (of "class") "emoji") "emoji")) (cons "aria-label" (and (string=? name "span") (of "aria-label")))))) (else []))))
      (cond
       ((has? dropped name) #!void)
       ((not (or (and own? (has? simple-elements name)) (pair? attributes))) (all))
       (else
        (write-char #\< out) (display name out)
        (for-each (lambda (a) (write-char #\space out) (display (car a) out) (display "=\"" out) (escape-text (cdr a) out) (write-char #\" out)) attributes)
        (write-char #\> out)
        (unless (string=? name "img") (all) (display "</" out) (display name out) (write-char #\> out))))))
   (else #!void)))
(def (link-attributes href target rel)
  (let (address (and href (safe-address href)))
    (if (not (and address (rx-find "^(?i:https?://|mailto:)" address))) []
      (filter cdr (list (cons "href" address) (cons "target" target) (cons "rel" (cond ((or (not rel) (string=? rel "")) (if target "nofollow noopener" "nofollow")) ((member "nofollow" (words rel)) rel) (else (string-append rel " nofollow")))))))))
