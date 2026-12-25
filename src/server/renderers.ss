;;; renderers.ss: files that are shown as more than their text: Markdown, Org, tables and recorded terminals (modules/markup).
(import :std/string/misc "../template/value" "helpers" "git" "markup" "csv")
(export file->html shown-as previewable)

(def endings '((".md" . "markdown") (".markdown" . "markdown") (".mdown" . "markdown") (".mkd" . "markdown") (".livemd" . "markdown") (".org" . "orgmode") (".csv" . "csv") (".tsv" . "csv") (".cast" . "asciicast")))
(def (shown-as name) (let (name (string-downcase name)) (cond ((find (lambda (p) (string-suffix? (car p) name)) endings) => cdr) (else ""))))
(def previewable (string-join (map car endings) ","))
(def largest 1048576)
;; safe HTML, or #f when there is no such page of it. l: links; raw: the file's own address; cast: the same with every / of its path escaped
(def (file->html name bytes l raw cast (names #f))
  (let ((type (shown-as name)) (small? (< (u8vector-length bytes) largest)))
    (cond
     ((string=? type "markdown") (and small? (markdown->html (text-of bytes) l names)))
     ((string=? type "orgmode") (and small? (org-text->html (text-of bytes) l names)))
     ((string=? type "csv") (html (csv-table name bytes raw)))
     ((string=? type "asciicast") (html (string-append "<div class=\"asciinema-player-container\" data-asciinema-player-src=\"" (html-text cast) "\"></div>")))
     (else #f))))
