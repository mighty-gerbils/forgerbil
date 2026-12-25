;;; templates.ss: what a repository gives as a start for issues and pull requests: Markdown with YAML at the top, or forms written in YAML,
;;; and .forgejo/ISSUE_TEMPLATE/config.yaml (services/issue/template.go, modules/issue/template). They come from the default branch, so
;;; from whoever may write there: what is wrong with one is said, never raised.
(import "../text/lists" :std/string/misc "../text/patterns" :std/net/uri
        "../template/value" "settings" "helpers" "db" "git" "model" "web" "yaml" (only-in "locale" tr tr-text))
(export config-fault templates-of template-config template-here form->markdown template-problems template-json template-choices? use-template! issue-places pull-places kind-of-file)

(def (places name) (append-map (lambda (prefix) (append-map (lambda (n) (map (cut string-append prefix n <>) '(".md" ".yaml" ".yml"))) [name (string-downcase name)])) '("" ".forgejo/" ".gitea/" ".github/" "docs/")))
(def (append-map f l) (append-all (map f l)))
(def issue-places (places "ISSUE_TEMPLATE"))
(def pull-places (places "PULL_REQUEST_TEMPLATE"))
(def folders (append-map (lambda (n) (map (cut string-append n <>) '("/ISSUE_TEMPLATE" "/issue_template"))) '(".forgejo" ".gitea" ".github" ".gitlab" "docs")))
(def bare-folders '("ISSUE_TEMPLATE" "issue_template"))
(def config-places (append-map (lambda (n) (append-map (lambda (d) (map (cut string-append n d <>) '(".yaml" ".yml"))) '("/ISSUE_TEMPLATE/config" "/issue_template/config"))) '(".forgejo" ".gitea" ".github" "docs")))

(def (kind-of-file name) (let (base (last (string-split name #\/))) (cond ((member base '("config.yaml" "config.yml")) #f) ((string-suffix? ".md" base) 'markdown) ((or (string-suffix? ".yaml" base) (string-suffix? ".yml" base)) 'yaml) (else #f))))
(def (get t k) (let (v (hash-get t k)) (if (void? v) #f v)))
(def (words t k) (let (v (get t k)) (cond ((string? v) v) ((number? v) (number->string v)) ((eq? v #t) "true") ((not v) "") (else (raise (string-append "yaml unmarshal: " (symbol->string k) " has to be a text"))))))

;;; One template: its text => an object, or raises what is wrong as a text

(def (labels-said v)
  (cond ((or (not v) (void? v)) []) ((string? v) (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split v #\,)))) ((and (list? v) (andmap string? v)) v) (else (raise "yaml unmarshal: labels have to be texts"))))
(def (parse-template name s)
  (let (kind (kind-of-file name))
    (if (eq? kind 'markdown) (markdown-template name s)
      (let* ((t (parse-yaml s)) (t (if (hash-table? t) t (raise "yaml unmarshal: this is no map"))) (about (words t 'about)))
        (checked (made name (words t 'name) (words t 'title) (if (string=? about "") (words t 'description) about) (labels-said (get t 'labels)) (words t 'ref) "" (fields-said (get t 'body))))))))
(def (markdown-template name s)
  (let* ((m (rx-find "^[ \t]*-{3,}[ \t]*\r?\n((?:.*\r?\n)*?)[ \t]*-{3,}[ \t]*(?:\r?\n|$)" s)) (t (and m (with-catch (lambda (_) #f) (lambda () (parse-yaml (cadr m)))))) (t (and (hash-table? t) t)))
    (checked
     (or (and t (with-catch (lambda (_) #f)
                  (lambda () (let (about (words t 'about)) (made name (words t 'name) (words t 'title) (if (string=? about "") (words t 'description) about) (labels-said (get t 'labels)) (words t 'ref) (substring s (string-length (car m)) (string-length s)) [])))))
         (made name (last (string-split name #\/)) "" (first-bytes s 80) [] "" s [])))))
(def (first-bytes s n)
  (if (<= (u8vector-length (string->utf8 s)) n) s
    (let loop ((l (string->list s)) (used 0) (out []))
      (let (size (if (null? l) 0 (u8vector-length (string->utf8 (string (car l)))))) (if (or (null? l) (> (+ used size) (- n 3))) (string-append (list->string (reverse out)) "…") (loop (cdr l) (+ used size) (cons (car l) out)))))))
(def (made file name title about labels ref content fields) (new-object 'IssueTemplate 'FileName file 'Name name 'Title title 'About about 'Labels labels 'Ref ref 'Content content 'Fields fields))
(def (map-said v what) (cond ((hash-table? v) v) ((or (not v) (void? v)) (make-hash-table)) (else (raise (string-append "yaml unmarshal: " what " has to be a map")))))
(def (fields-said l)
  (unless (or (not l) (list? l)) (raise "yaml unmarshal: body has to be a list"))
  (let loop ((l (or l [])) (i 0) (out []))
    (if (null? l) (reverse out)
      (let* ((t (map-said (car l) "a field")) (type (words t 'type)) (id (words t 'id)) (visible (get t 'visible)))
        (when (and visible (not (and (list? visible) (andmap string? visible)))) (raise "yaml unmarshal: visible has to be a list"))
        (loop (cdr l) (+ i 1) (cons (field-object type (if (string=? id "") (number->string i) id) (map-said (get t 'attributes) "attributes") (map-said (get t 'validations) "validations") (or visible (if (string=? type "markdown") '("form") '("form" "content")))) out))))))
(def (field-object type id attributes validations visible)
  (new-object 'IssueFormField 'Type type 'ID id 'Attributes attributes 'Validations validations 'Visible visible 'VisibleOnForm (or (null? visible) (and (member "form" visible) #t)) 'VisibleInContent (if (null? visible) (not (string=? type "markdown")) (and (member "content" visible) #t))))

;;; What a template has to have (template.go: Validate), in Forgejo's words

(def (checked t)
  (when (string=? (string-trim (field t 'Name [])) "") (raise "'name' is required"))
  (when (string=? (string-trim (field t 'About [])) "") (raise "'about' is required"))
  (when (eq? (kind-of-file (field t 'FileName [])) 'yaml)
    (when (null? (field t 'Fields [])) (raise "'body' is required"))
    (let loop ((l (field t 'Fields [])) (i 0) (ids [])) (when (pair? l) (check-field (car l) i ids) (loop (cdr l) (+ i 1) (if (string=? (field (car l) 'Type []) "markdown") ids (cons (field (car l) 'ID []) ids))))))
  t)
(def (check-field f i ids)
  (let* ((type (field f 'Type [])) (id (field f 'ID [])) (a (field f 'Attributes [])) (v (field f 'Validations [])) (at (string-append "body[" (number->string i) "](" type ")")))
    (def (wrong s) (raise (string-append at ": " s)))
    ;; Forgejo stops at the first that isn't there
    (def (strings t needed? . names)
      (let loop ((l names)) (when (pair? l) (let ((k (car l)) (there? (hash-key? t (car l)))) (cond ((not there?) (when needed? (wrong (string-append "'" (symbol->string k) "' is required")))) ((not (string? (hash-ref t k))) (wrong (string-append "'" (symbol->string k) "' should be a string"))) ((and needed? (string=? (string-trim (hash-ref t k)) "")) (wrong (string-append "'" (symbol->string k) "' is required"))) (else (loop (cdr l))))))))
    (def (yes-or-no t . names) (let loop ((l names)) (when (and (pair? l) (hash-key? t (car l))) (unless (boolean? (hash-ref t (car l))) (wrong (string-append "'" (symbol->string (car l)) "' should be a bool"))) (loop (cdr l)))))
    (unless (string=? type "markdown")
      (unless (rx-find "^[a-zA-Z0-9_-]+$" id) (wrong "'id' should contain only alphanumeric, '-' and '_'")) (when (member id ids) (wrong "'id' should be unique"))
      (strings a #t 'label))
    (case (string->symbol type)
      ((markdown) (strings a #t 'value)) ((textarea) (strings a #f 'description 'placeholder 'value 'render))
      ((input) (strings a #f 'description 'placeholder 'value) (yes-or-no v 'is_number) (strings v #f 'regex))
      ((dropdown) (strings a #f 'description) (yes-or-no a 'multiple) (yes-or-no a 'list) (check-options a at type)
       (when (hash-key? a 'default) (let (d (hash-ref a 'default)) (unless (integer? d) (wrong "'default' should be an int")) (unless (< -1 d (length (hash-ref a 'options))) (wrong "the value of 'default' is out of range")))))
      ((checkboxes) (strings a #f 'description) (check-options a at type)) (else (wrong "unknown type")))
    (unless (member type '("markdown" "checkboxes")) (yes-or-no v 'required) (when (and (eq? (get v 'required) #t) (not (field f 'VisibleOnForm []))) (wrong "can not require a hidden field")))))
(def (check-options a at type)
  (let (l (hash-get a 'options))
    (unless (and (list? l) (pair? l)) (raise (string-append at ": 'options' is required and should be a array")))
    (let loop ((l l) (i 0))
      (when (pair? l)
        (let ((o (car l)) (wrong (lambda (s) (raise (string-append at ", option[" (number->string i) "]: " s)))))
          (if (string=? type "dropdown") (unless (string? o) (wrong "should be a string"))
            (let* ((_ (unless (hash-table? o) (wrong "should be a dictionary"))) (label (hash-get o 'label)) (visible (hash-get o 'visible)))
              (unless (and (string? label) (not (string=? label ""))) (wrong "'label' is required and should be a string"))
              (when (hash-key? o 'visible) (unless (list? visible) (wrong "'visible' should be list")) (unless (andmap (cut member <> '("form" "content")) visible) (wrong "'visible' list can only contain strings of 'form' and 'content'")))
              (when (hash-key? o 'required) (unless (boolean? (hash-ref o 'required)) (wrong "'required' should be a bool")) (when (and (hash-key? o 'visible) (not (member "form" visible))) (wrong "can not require a hidden checkbox")))))
          (loop (cdr l) (+ i 1)))))))

;;; Those of a repository's default branch

(def (default-commit repo) (and (not (on? (hash-ref repo 'is_empty))) (branch-commit (repo-path repo) (text (hash-ref repo 'default_branch)))))
(def (most-bytes) (or (string->number (setting "ui.MAX_DISPLAY_FILE_SIZE" "8388608")) 8388608))
(def (read-entry directory e name)          ; => a template, or what is wrong with it as a text
  (remembered [directory 'template (entry-id e) name]
    (lambda ()
      (with-catch (lambda (e) (if (string? e) e "it can't be read"))
        (lambda ()
          (when (> (or (entry-size e) 0) (min (most-bytes) 1048576)) (raise (string-append "too large: " (number->string (entry-size e)) " > MaxDisplayFileSize")))
          (let (b (blob directory e)) (unless b (raise "it can't be read")) (let (s (text-of b)) (unless (no-nul? s) (raise "it has a character that isn't text")) (parse-template name s))))))))
(def (blob-at directory id name) (let (e (and id (entry-at directory id (string-split name #\/)))) (and e (equal? (entry-type e) "blob") e)))
(def (templates-of repo)                    ; => (values templates (file . what is wrong) …)
  (let* ((directory (repo-path repo)) (id (default-commit repo))
         (found (if (not id) []
                  (append-map (lambda (d)
                                (let (e (entry-at directory id (string-split d #\/)))
                                  (if (not (and e (equal? (entry-type e) "tree"))) []
                                    (filter-map (lambda (x) (and (equal? (entry-type x) "blob") (kind-of-file (entry-name x)) (let (name (string-append d "/" (entry-name x))) (cons name (read-entry directory x name))))) (list-tree directory (entry-id e))))))
                              (append bare-folders folders)))))
    (values (map (lambda (p) (with-ref (cdr p))) (filter (lambda (p) (not (string? (cdr p)))) found)) (filter (lambda (p) (string? (cdr p))) found))))
(def (with-ref t) (let (ref (field t 'Ref [])) (if (string-prefix? "refs/" ref) t (changed t 'Ref (string-append "refs/heads/" ref)))))
(def (changed o k v) (let (all (hash-copy (object-fields o))) (hash-put! all k v) (make-object (object-type o) all)))
(def no-config (cons (new-object 'IssueConfig 'BlankIssuesEnabled #t 'ContactLinks []) #f))
(def (template-config repo)                 ; => (its object . what is wrong, or #f)
  (let* ((directory (repo-path repo)) (id (default-commit repo)) (e (and id (ormap (cut blob-at directory id <>) config-places))))
    (if (not e) no-config
      (remembered [directory 'template-config (entry-id e)] (lambda () (let (b (and (< (or (entry-size e) 0) 262144) (blob directory e))) (read-config (and b (text-of b)))))))))
(def (config-fault path s) (and (member path config-places) (cdr (read-config s)))) ; what is wrong with one, or #f
(def (read-config s)
  (with-catch (lambda (e) (cons (car no-config) (if (string? e) e "it can't be read")))
    (lambda ()
      (let* ((t (parse-yaml (or s (raise "it is too large")))) (t (map-said t "this")) (blank (get t 'blank_issues_enabled)) (links (or (get t 'contact_links) [])))
        (unless (list? links) (raise "yaml unmarshal: contact_links has to be a list"))
        (cons (new-object 'IssueConfig 'BlankIssuesEnabled (if (hash-key? t 'blank_issues_enabled) (if (boolean? blank) blank (raise "yaml unmarshal: blank_issues_enabled has to be true or false")) #t)
                'ContactLinks (let loop ((l links) (n 1) (out []))
                                (if (null? l) (reverse out)
                                  (let* ((x (map-said (car l) "a link")) (need (lambda (k) (let (s (words x k)) (when (string=? s "") (raise (string-append "contact_link at position " (number->string n) " is missing " (symbol->string k) " key"))) s))) (name (need 'name)) (url (need 'url)) (about (need 'about)))
                                    (unless (and (rx-find "^(/|[a-zA-Z][a-zA-Z0-9+.-]*:)" url) (andmap (lambda (ch) (char>? ch #\space)) (string->list url))) (raise (string-append url " is not a valid URL")))
                                    (loop (cdr l) (+ n 1) (cons (new-object 'IssueConfigContactLink 'Name name 'URL url 'About about) out))))))
              #f)))))
(def (template-choices? repo) (let-values (((l bad) (templates-of repo))) (or (pair? l) (pair? (field (car (template-config repo)) 'ContactLinks [])))))
(def (template-problems problems)           ; as what a page says above everything
  (let (l (list-sort (lambda (a b) (string<? (car a) (car b))) problems))
    (string-append (safe-text (tr "repo.issues.choose.ignore_invalid_templates")) "<details><summary>" (safe-text (tr "repo.issues.choose.invalid_templates" (length l))) "</summary><code>" (joined (map (lambda (p) (html-text (string-append (car p) ": " (cdr p)))) l) "<br>") "</code></details>")))
;; the first of these files that is one => it, or #f; and what is wrong with those before it
(def (template-here repo names)
  (let* ((directory (repo-path repo)) (id (default-commit repo)))
    (let loop ((l (if id names [])) (bad []))
      (if (null? l) (values #f (reverse bad))
        (let* ((e (and (kind-of-file (car l)) (andmap (lambda (n) (not (member n '("" "." "..")))) (string-split (car l) #\/)) (blob-at directory id (car l)))) (t (and e (read-entry directory e (car l)))))
          (cond ((not t) (loop (cdr l) bad)) ((string? t) (loop (cdr l) (cons (cons (car l) t) bad))) (else (values t (reverse bad)))))))))

;; its title, text, fields, labels and branch for a page. places: files to look for besides what `template=` asks. labels: (id . name) of the
;; repository, #f: who asks can't set any. value-of: a field's id => what the address says it should hold, or "". => was there one, and what is wrong
(def (use-template! rq repo places key labels value-of)
  (let (asked (query rq "template"))
    (let-values (((t bad) (template-here repo (if (string=? asked "") places (cons asked places)))))
      (when t
        (let* ((fields (map (lambda (f) (let (v (value-of (field f 'ID []))) (if (string=? v "") f (let (a (hash-copy (field f 'Attributes []))) (hash-put! a 'value v) (changed f 'Attributes a))))) (field t 'Fields []))) (ref (field t 'Ref []))
               (chosen (if labels (filter-map (lambda (n) (let (l (find (lambda (l) (string-ci=? (cdr l) n)) labels)) (and l (car l)))) (field t 'Labels [])) [])) (whole-ref (cond ((string=? ref "") "") ((string-prefix? "refs/" ref) ref) (else (string-append "refs/heads/" ref)))))
          (put! rq 'IssueTemplateTitle (field t 'Title []) key (field t 'Content []) 'HasSelectedLabel (pair? chosen) 'label_ids (joined (map number->string chosen) ",") 'Reference whole-ref 'RefEndName (rx-replace "^refs/(?:heads|tags)/" whole-ref ""))
          (when (pair? fields) (put! rq 'Fields fields 'TemplateFile (field t 'FileName [])))))
      (values (and t #t) bad))))

;;; What was filled in, as Markdown. value-of: a name of the form => its text

(def (form->markdown t value-of)
  (apply string-append
    (map
     (lambda (f)
       (if (not (field f 'VisibleInContent [])) ""
         (let* ((type (field f 'Type [])) (id (field f 'ID [])) (a (field f 'Attributes [])) (sent (string-trim (value-of (string-append "form-field-" id)))) (nothing "_No response_\n") (options (let (l (hash-get a 'options)) (if (list? l) l []))))
           (string-append
            (if (or (string=? type "markdown") (eq? (get a 'hide_label) #t)) "" (string-append "### " (words a 'label) "\n\n"))
            (case (string->symbol type)
              ((checkboxes)
               (let loop ((l options) (i 0) (out ""))
                 (if (null? l) out
                   (loop (cdr l) (+ i 1) (let (visible (hash-get (car l) 'visible)) (if (and (list? visible) (not (member "content" visible))) out (string-append out "- [" (if (string=? (value-of (string-append "form-field-" id "-" (number->string i))) "on") "x" " ") "] " (words (car l) 'label) "\n")))))))
              ((dropdown)
               (let* ((on (string-split (value-of (string-append "form-field-" id)) #\,)) (l (let loop ((l options) (i 0) (out [])) (if (null? l) (reverse out) (loop (cdr l) (+ i 1) (if (member (number->string i) on) (cons (car l) out) out))))))
                 (cond ((null? l) nothing) ((eq? (get a 'list) #t) (string-concatenate (map (cut string-append "- " <> "\n") l))) (else (string-append (joined l ", ") "\n")))))
              ((input) (if (string=? sent "") nothing (string-append sent "\n")))
              ((textarea) (let (render (words a 'render)) (cond ((string=? sent "") nothing) ((string=? render "") (string-append sent "\n")) (else (let (q (fence sent)) (string-append q render "\n" sent "\n" q "\n"))))))
              ((markdown) (string-append (words a 'value) "\n")) (else ""))
            "\n"))))
     (field t 'Fields []))))
(def (fence s)
  (let loop ((l (string-split s #\newline)) (most "```"))
    (if (null? l) most (let (m (rx-find "^`{3,}" (car l))) (loop (cdr l) (if (and m (>= (string-length (car m)) (string-length most))) (string-append (car m) "`") most))))))

(def (or-null l) (if (null? l) (void) l))
(def (template-json t)
  (let (of (lambda (k) (field t k [])))
    (vector "name" (of 'Name) "title" (of 'Title) "about" (of 'About) "labels" (or-null (of 'Labels)) "ref" (of 'Ref) "content" (of 'Content)
      "body" (or-null (map (lambda (f) (let ((a (field f 'Attributes [])) (v (field f 'Validations []))) (vector "type" (field f 'Type []) "id" (field f 'ID []) "attributes" (if (zero? (hash-length a)) (void) a) "validations" (if (zero? (hash-length v)) (void) v) "visible" (field f 'Visible [])))) (of 'Fields)))
      "file_name" (of 'FileName))))
