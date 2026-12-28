;;; odd.ss: text with the characters marked that can hide what it says: invisible ones, those that turn the direction, and
;;; those that look like another (modules/charset/escape_stream.go; data/odd-characters.tsv).
(import (only-in "../text/patterns" text-subst) :std/string/misc "../template/value" "settings" "locale" "helpers")
(export marks-left mark-odd mark-odd-html escape-status)

;; where the text is shown: "file-view", "diff" or "wiki"; [ui].SKIP_ESCAPE_CONTEXTS leaves some of them alone
(def (looked-at? where) (and (setting-on? "ui.AMBIGUOUS_UNICODE_DETECTION" #t) (not (member where (map string-trim (string-split (setting "ui.SKIP_ESCAPE_CONTEXTS" "") #\,))))))
;; within a page made of somebody's words a space that doesn't break is no trick
(def rendered? (make-parameter #f))

(def odd                                    ; "" => what is odd in every language, "de" => what is besides in that one: character => what it looks like, or 'hidden
  (delay (let ((all (make-hash-table)) (t (make-hash-table-eqv)))
           (hash-put! all "" t)
           (for-each (lambda (l)
                       (let ((n (string-length l)) (i (string-index l #\tab)))
                         (cond (i (hash-put! t (integer->char (string->number (substring l 0 i))) (let (v (substring l (+ i 1) n)) (if (string=? v "-") 'hidden (integer->char (string->number v))))))
                               ((and (> n 2) (char=? (string-ref l 0) #\[)) (set! t (make-hash-table-eqv)) (hash-put! all (substring l 1 (- n 1)) t)))))
                     (string-split (read-text (string-append (assets) "/data/odd-characters.tsv")) #\newline))
           all)))
;; a Cyrillic letter is nothing odd to who reads Russian
(def (odd-in all language)
  (or (let cut ((key language))
        (and (> (string-length key) 0)
             (or (hash-get all key) (let (i (string-rindex key #\-)) (and i (cut (substring key 0 i)))))))
      (hash-get all (cond ((string=? language "zh-CN") "zh-hans") ((string-prefix? "zh" language) "zh-hant") (else "_default")))))
(def (oddity c) (let (all (force odd)) (or (hash-get (odd-in all (language)) c) (hash-get (hash-ref all "") c))))
(def (plain? c) (or (char<=? #\space c #\~) (char=? c #\tab) (char=? c #\newline)))
(def (kind c)
  (cond ((plain? c) 'basic) ((char=? c #\xfffd) 'broken) ((and (char=? c #\xa0) (rendered?)) 'other)
        (else (let ((k (oddity c)) (n (char->integer c))) (cond ((eq? k 'hidden) k) ((or (< n 32) (<= 127 n 159)) 'hidden) (k k) (else 'other))))))
(def between (string->list "`~!@#$%^&*()-=+[{]}\\|;:'\",.<>/? \t\r\f"))
(def (between-words? c) (or (memv c between) (char<=? c #\x1f)))

;; A mark is a hundred times as long as what it marks, so only so many are made in one page: a box, or #f. The page still says that there is something odd
(def marks-left (make-parameter #f))
(def most-marks 50000)
;; => HTML, and which kinds were in it. Letters that look like others are marked only in a word that has plain letters too.
(def (mark-odd s (where "file-view"))
  (if (or (all-plain? s) (not (looked-at? where))) (values (html-text s) [])
    (let ((found []) (n (string-length s)) (left (or (marks-left) (box most-marks))))
      (def (spent?) (or (<= (unbox left) 0) (begin (set-box! left (- (unbox left) 1)) #f)))
      (def (note! k) (unless (memq k found) (set! found (cons k found))))
      (def (mark c out)
        (let (k (kind c))
          (cond
           ((memq k '(basic other)) (display (html-text (string c)) out))
           ((eq? k 'broken) (note! 'broken) (display (if (spent?) (html-text (string c)) "<span class=\"broken-code-point\">&lt;EFBFBD&gt;</span>") out))
           ((eq? k 'hidden) (note! 'hidden) (display (if (spent?) (html-text (string c)) (string-append "<span class=\"escaped-code-point\" data-escaped=\"[U+" (string-upcase (pad (number->string (char->integer c) 16) 4 #f #t)) "]\"><span class=\"char\">" (html-text (string c)) "</span></span>")) out))
           (else (note! 'alike) (display (if (spent?) (html-text (string c)) (string-append "<span class=\"ambiguous-code-point\" data-tooltip-content=\"" (html-text (alike-text c k)) "\"><span class=\"char\">" (html-text (string c)) "</span></span>")) out)))))
      (let (text
            (call-with-output-string
             (lambda (out)
               (let loop ((i 0))
                 (when (< i n)
                   (cond
                    ((<= (unbox left) 0) (display (html-text (substring s i n)) out))
                    ((between-words? (string-ref s i)) (begin (mark (string-ref s i) out) (loop (+ i 1))))
                    (else
                     (let* ((end (let scan ((j i)) (if (or (= j n) (between-words? (string-ref s j))) j (scan (+ j 1))))) (word (string->list (substring s i end))) (kinds (map kind word)))
                       (if (or (memq 'broken kinds) (and (or (memq 'basic kinds) (not (memq 'other kinds))) (ormap (lambda (k) (or (eq? k 'hidden) (char? k))) kinds)))
                         (for-each (cut mark <> out) word) (display (html-text (list->string word)) out))
                       (loop end)))))))))
        (values text found)))))
;; the same for the words of HTML that the sanitizer wrote: every > within a tag stands for its end, every & begins one of these
(def (all-plain? s) (let loop ((i 0)) (or (= i (string-length s)) (and (plain? (string-ref s i)) (loop (+ i 1))))))
(def (words-in s)
  (if (not (string-index s #\&)) s
    (let loop ((l '(("&lt;" . "<") ("&gt;" . ">") ("&#34;" . "\"") ("&#39;" . "'") ("&amp;" . "&"))) (s s)) (if (null? l) s (loop (cdr l) (text-subst s (caar l) (cdar l)))))))
(def (mark-odd-html s (where "file-view"))
  (if (or (all-plain? s) (not (looked-at? where))) (values s [])
    (let ((found []) (n (string-length s)))
      (let (out (call-with-output-string
                 (lambda (out)
                   (let loop ((i 0))
                     (when (< i n)
                       (if (char=? (string-ref s i) #\<)
                         (let (end (+ 1 (or (string-index s #\> i) (- n 1)))) (write-string (substring s i end) out) (loop end))
                         (let* ((end (or (string-index s #\< i) n)) (part (substring s i end)))
                           (if (all-plain? part) (write-string part out)
                             (let-values (((h f) (parameterize ((rendered? #t)) (mark-odd (words-in part) where))))
                               (for-each (lambda (k) (unless (memq k found) (set! found (cons k found)))) f) (write-string h out)))
                           (loop end))))))))
        (values out found)))))
(def (alike-text c like) (tr-text "repo.ambiguous_character" (char->integer c) (char->integer like)))

(def (escape-status found)
  (new-object 'EscapeStatus 'Escaped (pair? found) 'HasAmbiguous (and (memq 'alike found) #t) 'HasInvisible (and (memq 'hidden found) #t) 'HasBadRunes (and (memq 'broken found) #t) 'HasError #f))
