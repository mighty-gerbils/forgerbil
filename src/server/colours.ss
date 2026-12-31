;;; colours.ss: code with colours for the pages (modules/highlight, services/gitdiff/highlightdiff.go, modules/indexer/code/internal/highlight.go):
;;; which lexer a file gets, and the pieces it makes of the text as HTML, with characters marked that can hide something (odd.ss).
(import :std/string/misc "../template/value" "settings" "odd" "../highlight/regex" "../highlight/lexer" "../highlight/linguist")
(export file-colours line-tokens tokens->html diff-text recovered search-lines block-tokens file-language put-data-folders! too-large?)

;; where the tables lie; once, at the start
(def (put-data-folders!) (lexers-folder (string-append (assets) "/data/lexers")) (linguist-file (string-append (assets) "/data/linguist.ss")))
(def folders (delay (put-data-folders!)))
(def most 1048576)                          ; longer code stays without colours
(def (too-large? n) (> n most))
(def (mapped name)                          ; [highlight.mapping]: .ending = lexer
  (let* ((b (let (cut (string-rindex name #\/)) (if cut (substring name (+ cut 1) (string-length name)) name))) (dot (string-rindex b #\.)) (l (and dot (setting (string-append "highlight.mapping." (substring b dot (string-length b))) #f))))
    (and l (not (string=? l "")) (lexer-named l))))
(def (shown-name e) (let (n (lexer-name e)) (cond ((string=? n "Bash") "Shell") ((member n '("fallback" "plaintext")) "Text") (else (titled n)))))
(def (titled s)                             ; each word with a large letter first; "-", "/" and blanks part words
  (let (out (string-copy s)) (let loop ((i 0) (first? #t)) (if (= i (string-length out)) out (let (c (string-ref out i)) (when first? (string-set! out i (char-upcase c))) (loop (+ i 1) (not (or (char-alphabetic? c) (char-numeric? c) (memv c '(#\_ #\. #\' #\:))))))))))
(def (file-language name text) (force folders) (code-language name text))
(def (lexer-of-file name language text)
  (or (and language (not (string=? language "")) (lexer-named language)) (mapped name)
      (let* ((l (code-language name text)) (l (cond ((string=? l "F#") "FSharp") ((string=? l "Gradle Kotlin DSL") "Kotlin") (else l)))) (or (and (not (string=? l "")) (lexer-named l)) (lexer-for-file name)))))
;; asked line by line for a whole file (blame, diffs): the last one is kept
(def (lexer-of-line name language)
  (let (k last-asked)
    (if (and k (eq? (vector-ref k 0) name) (equal? (vector-ref k 1) language)) (vector-ref k 2)
      (let (e (find-lexer-of-line name language)) (set! last-asked (vector name language e (and e (shown-name e)))) e))))
(def last-asked #f)
(def (find-lexer-of-line name language) (or (and language (not (string=? language "")) (or (lexer-named language) (let (q (string-index language #\?)) (and q (> q 0) (lexer-named (substring language 0 q)))))) (mapped name) (lexer-for-file name)))

;;; Pieces: (class . text) …; what odd.ss finds in them is collected

(def (tokens->html tokens)                  ; => HTML, and what odd characters were in it
  (let (found [])
    (let (s (call-with-output-string
              (lambda (out)
                (for-each (lambda (t)
                            (let-values (((h f) (mark-odd (cdr t))))
                              (for-each (lambda (k) (unless (memq k found) (set! found (cons k found)))) f)
                              (if (string=? (car t) "") (write-string h out) (begin (write-string "<span class=\"" out) (write-string (car t) out) (write-string "\">" out) (write-string h out) (write-string "</span>" out)))))
                          tokens))))
      (values s found))))
;; a file, line by line => ((HTML . odd characters) …) and the lexer's name; #f and "" when it is too long
(def (file-colours name language text)
  (force folders)
  (if (too-large? (string-length text)) (values #f "")
    (let (e (lexer-of-file name language text))
      (values (map (lambda (l) (let-values (((h f) (tokens->html l))) (cons h f))) (tokens->lines (code->tokens e text))) (shown-name e)))))
;; one line, or a few, by themselves => pieces and the lexer's name. A newline at the end goes, unless it is part of a coloured piece
(def (line-tokens name language code)
  (force folders)
  (cond
   ((or (string=? code "") (string=? code "\n")) (values [(cons "" "\n")] "")) ((too-large? (string-length code)) (values [(cons "" code)] ""))
   (else (let (e (lexer-of-line name language)) (values (without-last-newline (code->tokens e code)) (let (k last-asked) (if (and k (eq? (vector-ref k 2) e) (vector-ref k 3)) (vector-ref k 3) (shown-name e))))))))
(def (without-last-newline tokens)
  (let (l (reverse (filter (lambda (t) (not (string=? (cdr t) ""))) tokens)))
    (if (and (pair? l) (string=? (caar l) "") (string-suffix? "\n" (cdar l))) (reverse (cons (cons "" (substring (cdar l) 0 (- (string-length (cdar l)) 1))) (cdr l))) (reverse l))))
;; a block of Markdown: its pieces, or #f when there is no such lexer
(def (block-tokens language code)
  (force folders)
  (let (e (and (not (too-large? (string-length code))) (lexer-named language))) (and e (one-of-a-kind (code->tokens e code)))))
(def (one-of-a-kind tokens)                 ; neighbours of the same class become one
  (let loop ((l tokens) (out []))
    (cond ((null? l) (reverse out))
          ((string=? (cdar l) "") (loop (cdr l) out))
          (else (let run ((rest (cdr l)) (texts [(cdar l)]))
                  (if (and (pair? rest) (string=? (caar rest) (caar l))) (run (cdr rest) (cons (cdar rest) texts))
                    (loop rest (cons (cons (caar l) (string-concatenate (reverse texts))) out))))))))

;;; Pieces as one text in which a character of its own stands for where a class begins and where it ends, so that texts can be compared or
;;; marked with their colours: classes is a table for both directions, shared by all that belong together

(def base #x100000)
(def (private? c) (and (char>=? c #\x100000) (< (char->integer c) (+ base 64000))))
(def (diff-text tokens classes)
  (call-with-output-string
    (lambda (out)
      (for-each (lambda (t)
                  (let* ((s (cdr t)) (class (car t)) (safe (if (string-any* private? s) (list->string (map (lambda (c) (if (private? c) #\xfffd c)) (string->list s))) s)))
                    (if (string=? class "") (write-string safe out)
                      (let (n (or (hash-get classes class) (let (n (quotient (hash-length classes) 2)) (hash-put! classes class n) (hash-put! classes n class) n)))
                        (write-char (integer->char (+ base (* 2 n))) out) (write-string safe out) (write-char (integer->char (+ base (* 2 n) 1)) out)))))
                tokens))))
(def (string-any* pred s) (let (n (string-length s)) (let loop ((i 0)) (and (< i n) (or (pred (string-ref s i)) (loop (+ i 1)))))))
;; a part of such a text as HTML that stands for itself: what was begun before it isn't ended, what isn't ended in it is. => HTML, odd characters
(def (recovered s classes)
  (let ((n (string-length s)) (found []) (open 0))
    (let (h (call-with-output-string
              (lambda (out)
                (def (text! a b) (when (< a b) (let-values (((h f) (mark-odd (substring s a b) "diff"))) (for-each (lambda (k) (unless (memq k found) (set! found (cons k found)))) f) (write-string h out))))
                (let loop ((i 0) (from 0))
                  (cond
                   ((= i n) (text! from n))
                   ((private? (string-ref s i))
                    (text! from i)
                    (let (k (- (char->integer (string-ref s i)) base))
                      (cond ((= k 63998) (write-string "<span class=\"search-highlight\">" out)) ((= k 63999) (write-string "</span>" out))
                            ((even? k) (set! open (+ open 1)) (write-string "<span class=\"" out) (write-string (hash-ref classes (quotient k 2)) out) (write-string "\">" out))
                            ((> open 0) (set! open (- open 1)) (write-string "</span>" out))))
                    (loop (+ i 1) (+ i 1)))
                   (else (loop (+ i 1) from))))
                (let loop () (when (> open 0) (write-string "</span>" out) (set! open (- open 1)) (loop))))))
      (values h found))))

;; lines of a search with what was found: ((text . #f or [from to], in bytes) …) => HTML of each
(def (search-lines name lines)
  (let* ((classes (make-hash-table)) (whole (let-values (((tokens _) (line-tokens name #f (joined (map car lines) "\n")))) (string-split (diff-text tokens classes) #\newline))))
    (let loop ((l lines) (w whole) (out []))
      (if (null? l) (reverse out)
        (let-values (((h _) (recovered (let ((s (if (pair? w) (car w) "")) (range (cdar l))) (if range (highlighted s (car range) (cadr range)) s)) classes)))
          (loop (cdr l) (if (pair? w) (cdr w) []) (cons h out)))))))
(def begins (integer->char (+ base 63998))) (def ends (integer->char (+ base 63999)))
(def (bytes-in c) (let (n (char->integer c)) (cond ((< n 128) 1) ((memv c '(#\" #\& #\' #\< #\>)) 1) ((< n #x800) 2) ((< n #x10000) 3) (else 4))))
(def (highlighted s from to)
  (let (n (string-length s))
    (if (= n 0) s
      (call-with-output-string
        (lambda (out)
          (let loop ((i 0) (count -1) (open? #f))
            (if (= i n) (when open? (write-char ends out))
              (let (c (string-ref s i))
                (if (private? c)
                  (cond ((not open?) (write-char c out) (loop (+ i 1) count #f))
                        ((< count to) (write-char ends out) (write-char c out) (write-char begins out) (loop (+ i 1) count #t))
                        (else (write-char ends out) (write-char c out) (loop (+ i 1) count #f)))
                  (let* ((count (+ count (bytes-in c))) (now? (cond ((>= count to) #f) ((>= count from) #t) (else open?))))
                    (cond ((and open? (not now?)) (write-char ends out)) ((and now? (not open?)) (write-char begins out)))
                    (write-char c out) (loop (+ i 1) count now?)))))))))))
