;;; linguist.ss: which language a file is in, by its name and what it holds, as go-enry has it (data/linguist.ss, made by tools/linguist).
;;; Left out: its last step, a guess by how often words occur; where the rules leave several, the first is taken.
(import (only-in "../text/patterns" text-subst) "../text/lists" :std/string/misc "regex")
(export linguist-file code-language language-kind language-group vendored? documentation? configuration? dot-file? generated?)

(def (last l) (if (null? (cdr l)) (car l) (last (cdr l))))
(def linguist-file (let (at "data/linguist.ss") (case-lambda (() at) ((new) (set! at new))))) ; no parameter: one that is set is so in its own thread only
(def (table-of l) (let (t (make-hash-table-string)) (for-each (lambda (p) (hash-put! t (car p) (cdr p))) l) t))
(def tables
  (delay (let ((d (call-with-input-file (linguist-file) read)) (t (make-hash-table-eq)))
           (for-each (lambda (part) (hash-put! t (car part) (if (memq (car part) '(vendor documentation)) (map regex (cdr part)) (table-of (cdr part))))) d) t)))
(def (table name) (hash-ref (force tables) name))

(def (found rx text (from 0))               ; anywhere => where, as regex-match has it
  (let (n (string-length text))
    (let loop ((i from)) (and (<= i n) (or (and (regex-may-start? rx (and (< i n) (string-ref text i))) (regex-match rx text i)) (loop (+ i 1)))))))
(def (all-found rx text) (let loop ((i 0) (out [])) (let (m (and (<= i (string-length text)) (found rx text i))) (if m (loop (if (= (vector-ref m 1) (vector-ref m 0)) (+ 1 (vector-ref m 1)) (vector-ref m 1)) (cons m out)) (reverse out)))))
(def (group text m n) (let ((a (vector-ref m (* 2 n))) (b (vector-ref m (+ 1 (* 2 n))))) (and a b (substring text a b))))
(def kept (make-hash-table-string))
(def (rx pattern) (or (hash-get kept pattern) (let (r (regex pattern)) (hash-put! kept pattern r) r)))
(def (matches? pattern text) (and (found (rx pattern) text) #t))

(def (base-name s) (let (cut (string-rindex s #\/)) (if cut (substring s (+ cut 1) (string-length s)) s)))
(def (ending name) (let* ((b (base-name name)) (dot (string-rindex b #\.))) (if dot (string-downcase (substring b dot (string-length b))) "")))
(def (one l) (and (pair? l) (null? (cdr l)) (car l)))
(def (by-ending name)
  (let* ((name (string-downcase name)) (n (string-length name)) (t (table 'extension)))
    (let loop ((dot (string-index name #\.))) (if dot (or (hash-get t (substring name dot n)) (loop (string-index name #\. (+ dot 1)))) []))))
(def (by-name name) (hash-ref (table 'filename) (base-name name) []))
(def (by-alias a) (hash-get (table 'alias) (text-subst (string-downcase (let (c (string-index a #\,)) (if c (substring a 0 c) a))) " " "_")))

;; the first n lines (all when there are fewer), and the last five
(def (head text n) (let loop ((i 0) (n n)) (let (e (string-index text #\newline i)) (cond ((not e) text) ((= n 1) (substring text 0 e)) (else (loop (+ e 1) (- n 1)))))))
(def (tail text n) (let loop ((i (string-length text)) (n n)) (let (e (and (> i 0) (string-rindex text #\newline (- i 1)))) (cond ((not e) text) ((= n 1) (substring text (+ e 1) (string-length text))) (else (loop e (- n 1)))))))
(def (lines-of text n) (let (l (string-split text #\newline)) (take* l n)))
(def (take* l n) (if (or (zero? n) (null? l)) [] (cons (car l) (take* (cdr l) (- n 1)))))

;; what stands between the last two -*- of a line
(def (between-marks line)
  (let loop ((i 0) (before #f) (at #f))
    (let (next (string-contains line "-*-" i))
      (if next (loop (+ next 3) at next)
        (and before at (let (s (string-trim-both* (substring line (+ before 3) at))) (and (> (string-length s) 0) s)))))))
(def (string-trim-both* s)
  (let loop ((a 0) (b (string-length s)))
    (cond ((and (< a b) (char-whitespace? (string-ref s a))) (loop (+ a 1) b)) ((and (< a b) (char-whitespace? (string-ref s (- b 1)))) (loop a (- b 1))) (else (substring s a b)))))
(def (by-modeline text)
  (let* ((lines (string-split text #\newline)) (ends (if (< (length lines) 11) text (string-append (head text 5) "\n" (tail text 5)))) (last-of (lambda (p) (let (l (all-found (rx p) ends)) (and (pair? l) (group ends (last l) 1)))))
         (emacs (let (l (filter-map between-marks (string-split ends #\newline))) (and (pair? l) (last l)))) (vim (last-of "(?:(?m:\\s|^)vi(?:m[<=>]?\\d+|m)?|[\\t\\x20]*ex)\\s*[:]\\s*([^\\n]*)(?m:$)"))
         (known (lambda (a) (let (l (by-alias a)) (if l [l] [])))))
    (let (l (if emacs (let (m (found (rx "(?i:mode)\\s*:\\s*([^\\s;]+)") emacs)) (known (if m (group emacs m 1) emacs))) []))
      (if (or (pair? l) (not vim)) l
        (let (names (map (lambda (m) (group vim m 1)) (all-found (rx "(?i:filetype|ft|syntax)\\s*=(\\w+)(?:\\s|:|$)") vim)))
          (if (and (pair? names) (andmap (cut string=? <> (car names)) names)) (known (car names)) []))))))

(def (by-shebang text)
  (let (line (head text 1))
    (if (not (string-prefix? "#!" line)) []
      (let* ((words (filter (lambda (w) (> (string-length w) 0)) (string-split (list->string (map (lambda (c) (if (char-whitespace? c) #\space c)) (string->list (substring line 2 (string-length line))))) #\space)))
             (first (if (pair? words) (base-name (car words)) ""))
             (name (cond ((not (string=? first "env")) first) ((null? (cdr words)) "")
                         (else (let loop ((l (cdr words))) (if (and (pair? (cdr l)) (matches? "-[i0uCSv]*|--\\S+|\\S+=\\S+" (car l))) (loop (cdr l)) (base-name (car l)))))))
             (name (if (string=? name "sh") (or (ormap (lambda (l) (let (m (found (rx "exec (\\w+).+\\$0.+\\$@") l)) (and m (group l m 1)))) (lines-of text 5)) "sh") name))
             (name (if (matches? "python\\d\\.\\d+" name) (substring name 0 (string-index name #\.)) name)))
        (if (and (string=? name "osascript") (string-index line #\-) (matches? "-l" line)) [] (hash-ref (table 'interpreter) name []))))))

(def (by-content name text)
  (def (fits? r)
    (cond
      ((not r) #f) ((string? r) (matches? r text))
      (else
       (let (parts (cddr r))
         (case (car r)
           ((always) #t) ((or) (fits? (car parts)))
           ((and) (andmap (lambda (p) (or (not p) (fits? p))) parts))
           ((not) (not (ormap (lambda (p) (and p (fits? p))) parts))) (else #f))))))
  (let loop ((l (hash-ref (table 'content) (ending name) []))) (cond ((null? l) []) ((fits? (car l)) (filter-map by-alias (cadar l))) (else (loop (cdr l))))))

;; "" when nobody knows
(def (code-language name (content ""))
  (or (one (by-ending name)) (one (by-name name))
      (if (or (string=? content "") (string-index content #\nul)) ""
        (let* ((name (base-name name)) (text (if (> (string-length content) 65536) (substring content 0 65536) content)))
          (let loop ((ways [(lambda (l) (by-modeline text)) (lambda (l) (by-name name)) (lambda (l) (by-shebang text)) (lambda (l) (by-ending name)) (lambda (l) (if (pair? l) l (if (matches? "<?xml version=" (head text 2)) ["XML"] [])))
                            (lambda (l) (if (matches? "\\.(?:[1-9](?:[a-z_]+[a-z_0-9]*)?|0p|n|man|mdoc)(?:\\.in)?$" (string-downcase name)) ["Roff" "Roff Manpage"] [])) (lambda (l) (by-content name text))]) (languages []))
            (if (null? ways) (if (pair? languages) (car languages) "")
              (let (l ((car ways) languages)) (cond ((null? l) (loop (cdr ways) languages)) ((null? (cdr l)) (car l)) (else (loop (cdr ways) l))))))))))

(def (language-kind l) (hash-ref (table 'type) l 'unknown))
(def (language-group l) (hash-ref (table 'groups) l ""))
(def (vendored? path) (and (ormap (cut found <> path) (table 'vendor)) #t))
(def (documentation? path) (and (ormap (cut found <> path) (table 'documentation)) #t))
(def (configuration? path) (let (l (by-ending path)) (and (pair? l) (member (car l) '("XML" "JSON" "TOML" "YAML" "MiniYAML" "INI" "SQL")) #t)))
(def (dot-file? path) (string-prefix? "." (base-name path)))

;;; Written by a program? (data/generated.go)

(def names-of-generated
  '("(?:^|\\/)\\.idea\\/" "(^Pods|\\/Pods)\\/" "(^|\\/)Carthage\\/Build\\/" "(?i)\\.designer\\.(cs|vb)$" "(?i)\\.feature\\.cs$" "node_modules/" "vendor\\/([-0-9A-Za-z]+\\.)+(com|edu|gov|in|me|net|org|fm|io)"
    "(Gopkg|glide|poetry|pdm|uv|deno|composer|Cargo|Pipfile)\\.lock$" "(^|\\/)(\\w+\\.)?esy.lock$" "(npm-shrinkwrap|package-lock)\\.json$" "pnpm-lock\\.yaml$" "(^|\\/)\\.pnp\\..*$" "Godeps/" ".\\.zep\\.(?:c|h|php)$" "Cargo\\.toml\\.orig$"
    "(^|\\/)flake\\.lock$" "(^|\\/)MODULE\\.bazel\\.lock$" "(?:^|\\/)\\.terraform\\.lock\\.hcl$" "__generated__/" "(?i)_tlb\\.pas$" "(?:^|\\/)htmlcov\\/" "(?:^|.*\\/)\\.sqlx\\/query-.+\\.json$"))
(def (all-lines text) (let (l (string-split text #\newline)) (if (and (pair? l) (string=? (last l) "")) (reverse (cdr (reverse l))) l)))
(def (holds? line what) (and line (string-contains line what) #t))
;; what one of the first n lines holds, or the line of a number (from 0) out of at least so many
(def in-first
  '(((".go") 40 "Code generated by") ((".proto") 20 "This file was autogenerated by go-to-protobuf") ((".py" ".java" ".h" ".cc" ".cpp" ".m" ".rb" ".php") 3 "Generated by the protocol buffer compiler.  DO NOT EDIT!")
    ((".rb" ".py" ".go" ".js" ".m" ".java" ".h" ".cc" ".cpp" ".php") 6 "Autogenerated by Thrift Compiler") ((".c" ".cpp") 1 "Generated by Cython") ((".mod") 1 "PCBNEW-LibModule-V") ((".mod") 1 "GFORTRAN module version '") ((".meta") 1 "fileFormatVersion: ")
    ((".java") 1 "/* The following code was generated by JFlex ") ((".java") 1 "// This is a generated file. Not intended for manual editing.") ((".rd") 1 "% Generated by roxygen2: do not edit by hand") ((".js") 1 "/* parser generated by jison ") ((".js") 1 "/* generated by jison-lex ")
    ((".cpp" ".hpp" ".h" ".cc") 1 "// Generated by the gRPC") ((".dsp") 3 "# Microsoft Developer Studio Generated Build File") ((".js" ".py" ".lua" ".cpp" ".h" ".java" ".cs" ".php") 3 "Generated by Haxe") ((".html" ".htm" ".xhtml") 2 "<!-- Generated by pkgdown: do not edit by hand -->")
    ((".html" ".htm" ".xhtml") 3 "<!-- This is an automatically generated file.") ((".java") 2 "This file is generated by jOOQ.")))
(def (generated? path content)
  (let* ((ext (ending path)) (lines (delay (all-lines content))) (nth (lambda (n) (let loop ((l (force lines)) (n n)) (and (pair? l) (if (zero? n) (car l) (loop (cdr l) (- n 1)))))))
         (is? (lambda l (and (member ext l) #t))) (first (lambda (n) (take* (force lines) n))) (matches (lambda (p l) (and l (matches? p l)))))
    (or (is? ".nib" ".xcworkspacedata" ".xcuserstate") (ormap (cut matches? <> path) names-of-generated)
        (and (not (string=? content ""))
             (or (and (is? ".js" ".css")
                      (or (> (quotient (sum-of (map string-length (force lines))) (max 1 (length (force lines)))) 110)
                          (ormap (cut matches? "^\\/[*\\/][\\#@] source(?:Mapping)?URL|sourceURL=" <>) (take* (reverse (force lines)) 2))))
                 (ormap (cut string-suffix? <> (string-downcase path)) '(".js.map" ".css.map")) (matches "^{\"version\":\\d+,|^\\/\\*\\* Begin line maps\\. \\*\\*\\/{" (nth 0))
                 (ormap (lambda (r) (with ([exts n words] r) (and (member ext exts) (ormap (cut holds? <> words) (first n))))) in-first)
                 (and (is? ".js") (or (holds? (nth 5) "GENERATED CODE -- DO NOT EDIT!") (matches? "\\/\\*(?:[^\\*]|\\*[^\\/])*Generated by PEG.js" (string-concatenate (first 5)))
                                      (and (equal? (nth 0) "(function() {") (holds? (last (force lines)) "}).call(this);") (matches? "var .*(_fn|_i|_len|_ref|_results|__bind|__extends|__hasProp)" content))))
                 (and (is? ".xml") (holds? (nth 1) "<doc>") (holds? (nth 2) "<assembly>") (holds? (last (force lines)) "</doc>"))
                 (and (is? ".ps" ".eps" ".pfa") (or (matches? "\\n\\s*(?:currentfile eexec\\s+|\\/sfnts\\s+\\[)" content)
                                                    (matches (string-append "^%%Creator: .*([0-9]|draw|mpage|ImageMagick|inkscape|MATLAB|PCBNEW|pnmtops|\\(Unknown\\)|Serif Affinity|Filterimage -tops)") (find (cut string-prefix? "%%Creator: " <>) (first 10)))))
                 (and (is? ".h") (holds? (nth 0) "/* DO NOT EDIT THIS FILE - it is machine generated */") (holds? (nth 1) "#include <jni.h>"))
                 (and (is? ".yml") (ormap (cut holds? <> "recorded_with: VCR") (take* (reverse (force lines)) 2)))
                 (and (is? ".rb") (holds? (nth 2) "# This file is automatically generated by Racc"))
                 (and (is? ".dart") (matches "(?i)generated code\\W{2,3}do not modify" (nth 0)))
                 (and (string-suffix? "ppport.h" (string-downcase path)) (holds? (nth 8) "Automatically created by Devel::PPPort"))
                 (and (is? ".yy" ".yyp") (or (matches "\"modelName\"\\:\\s*\"GM" (nth 2)) (matches "^\\d\\.\\d\\.\\d.+\\|\\{" (nth 0))))
                 (and (is? ".c" ".h") (matches "\\/\\* GIMP [a-zA-Z0-9\\- ]+ C\\-Source image dump \\(.+?\\.c\\) \\*\\/|\\/\\*  GIMP header image file format \\([a-zA-Z0-9\\- ]+\\)\\: .+?\\.h  \\*\\/" (nth 0)))
                 (and (is? ".html" ".htm" ".xhtml")
                      (or (ormap (cut matches? "<!--\\s+Generated by Doxygen\\s+[.0-9]+\\s*-->" <>) (first 30))
                          (matches? "<meta\\s+(?=[^>]*name\\s*=\\s*[\"']?generator)[^>]*(latex2html|groff|makeinfo|texi2html|ronn|org\\s+mode)" (string-downcase (string-concatenate (map (cut string-append <> " ") (first 30)))))))))
        #f)))
