;;; terminal.ss: what a program wrote to a terminal, colours and moves of the cursor with it, as HTML (modules/markup/console, which has
;;; github.com/buildkite/terminal-to-html do it; screen.go, parser.go, style.go and output.go are followed here). It is somebody else's text: all of it
;;; is escaped, a link leads to a web or mail address or nowhere, and a text that would need too much room isn't shown so. Pictures in it are left out.
(import :std/string/misc "../template/value" (only-in "helpers" html-text))
(export terminal->html)

(def wide 160) (def high 100)
(def most-cells 2000000)                    ; cells and lines a screen may have: a few bytes can ask for a whole line of blanks

;; a style is a number, laid out as in style.go: 24 bits of a colour, 24 of the one behind it, two bits each for their kinds, flags
(def bold (expt 2 52)) (def faint (expt 2 53)) (def italic (expt 2 54)) (def underline (expt 2 55)) (def strike (expt 2 56)) (def blink (expt 2 57)) (def element (expt 2 58)) (def linked (expt 2 59))
(def looks (- (expt 2 58) 1))               ; all but those last two
(def fore-bits (+ #xffffff (* 3 (expt 2 48)))) (def back-bits (+ (* #xffffff (expt 2 24)) (* 3 (expt 2 50))))
(def (without s bits) (bitwise-and s (bitwise-not bits)))
(def (fore s kind v) (bitwise-ior (without s fore-bits) v (* kind (expt 2 48))))
(def (back s kind v) (bitwise-ior (without s back-bits) (* v (expt 2 24)) (* kind (expt 2 50))))
(def (classes s)
  (let* ((n (lambda (from bits) (bitwise-and (arithmetic-shift s (- from)) (- (expt 2 bits) 1)))) (f (n 0 24)) (b (n 24 24)) (named (lambda (name v) [(string-append name (number->string v))])))
    (string-join
     (append (case (n 48 2) ((1) (cond ((< 29 f 38) (named "term-fg" f)) ((< 89 f 98) (named "term-fgi" f)) (else []))) ((2) (named "term-fgx" f)) (else []))
             (case (n 50 2) ((1) (cond ((< 39 b 48) (named "term-bg" b)) ((< 99 b 108) (named "term-bgi" b)) (else []))) ((2) (named "term-bgx" b)) (else []))
             (filter-map (lambda (p) (and (not (zero? (bitwise-and s (car p)))) (cdr p)))
                         [(cons bold "term-fg1") (cons faint "term-fg2") (cons italic "term-fg3") (cons underline "term-fg4") (cons blink "term-fg5") (cons strike "term-fg9")]))
     " ")))
(def (small-number s) (and (<= 1 (string-length s) 20) (andmap char-numeric? (string->list s)) (let (n (string->number s)) (and n (< n 256) n))))
(def (recoloured s codes)
  (if (or (null? codes) (and (null? (cdr codes)) (string=? (car codes) "0"))) (without s looks)
    (let loop ((l (filter-map small-number codes)) (s s) (mode 'normal) (rgb []))
      (if (null? l) s
        (let ((c (car l)) (next (lambda (s (mode 'normal) (rgb [])) (loop (cdr l) s mode rgb))))
          (case mode
            ((38 48) (next s (case c ((5) (if (eqv? mode 38) 'fore-8 'back-8)) ((2) (if (eqv? mode 38) 'fore-24 'back-24)) (else 'normal))))
            ((fore-8) (next (fore s 2 c))) ((back-8) (next (back s 2 c)))
            ((fore-24 back-24)
             (let (rgb (cons c rgb))
               (if (< (length rgb) 3) (next s mode rgb)
                 (next ((if (eq? mode 'fore-24) fore back) s 3 (+ (* 65536 (caddr rgb)) (* 256 (cadr rgb)) (car rgb)))))))
            (else
             (case c
               ((0) (next (without s looks))) ((1) (next (bitwise-ior (without s faint) bold))) ((2) (next (bitwise-ior (without s bold) faint))) ((3) (next (bitwise-ior s italic))) ((4) (next (bitwise-ior s underline)))
               ((5 6) (next (bitwise-ior s blink))) ((9) (next (bitwise-ior s strike))) ((21 22) (next (without s (+ bold faint)))) ((23) (next (without s italic))) ((24) (next (without s underline))) ((25) (next (without s blink)))
               ((29) (next (without s strike))) ((38 48) (next s c)) ((39) (next (without s fore-bits))) ((49) (next (without s back-bits)))
               (else (cond ((or (<= 30 c 37) (<= 90 c 97)) (next (fore s 1 c))) ((or (<= 40 c 47) (<= 100 c 107)) (next (back s 1 c))) (else (next s))))))))))))

;; a line: size cells of chars and styles; ends?: is there a new line after it, or does it go on in the next; links: place => address; elements: links with their own words
(defstruct line (size chars styles ends? links elements) final: #t)
(def (line-room! l n)
  (let (had (string-length (line-chars l)))
    (when (> n had)
      (let* ((new (min wide (max n 16 (* 2 had)))) (chars (make-string new #\space)) (styles (make-vector new 0)))
        (string-copy! chars 0 (line-chars l) 0 (line-size l)) (subvector-move! (line-styles l) 0 (line-size l) styles 0)
        (set! (line-chars l) chars) (set! (line-styles l) styles)))))
(def (clear! l from to)                     ; both included; l: #f where there is no line yet
  (when (and l (<= from to) (< from (line-size l)))
    (if (>= to (- (line-size l) 1)) (set! (line-size l) from)
      (let loop ((i from)) (when (<= i to) (string-set! (line-chars l) i #\space) (vector-set! (line-styles l) i 0) (loop (+ i 1)))))))
(def (clear-all! l) (when l (set! (line-size l) 0) (set! (line-ends? l) #t)))

(def (terminal->html text)                  ; => HTML, or #f when it is too much
  (let/cc return
    (def screen (make-vector 64 #f)) (def lines 0) (def cells 0) (def x 0) (def y 0) (def style 0) (def address "") (def saved '(0 . 0))
    (def (count! n) (set! cells (+ cells n)) (when (> cells most-cells) (return #f)))
    (def (top) (max 0 (- lines high)))
    (def (here) (let (i (+ (top) y)) (and (< i lines) (vector-ref screen i))))
    (def (to-write)                         ; the line the cursor is on, made when there is none
      (when (= x wide) (set! x 0) (let (l (here)) (when l (set! (line-ends? l) #f))) (set! y (+ y 1)))
      (let loop ()
        (or (here)
            (begin
              (count! 1)
              (when (= lines (vector-length screen)) (let (new (make-vector (* 2 lines) #f)) (subvector-move! screen 0 lines new 0) (set! screen new)))
              (vector-set! screen lines (make-line 0 "" (vector) #t #f [])) (set! lines (+ lines 1))
              (when (>= y high) (set! y (- y 1)))
              (loop)))))
    (def (put! c s)
      (let* ((l (to-write)) (size (line-size l)))
        (when (>= x size)
          (count! (- (+ x 1) size)) (line-room! l (+ x 1))
          (let loop ((i size)) (when (< i x) (string-set! (line-chars l) i #\space) (vector-set! (line-styles l) i 0) (loop (+ i 1))))
          (set! (line-size l) (+ x 1)))
        (string-set! (line-chars l) x c) (vector-set! (line-styles l) x s)
        (unless (zero? (bitwise-and s linked)) (unless (line-links l) (set! (line-links l) (make-hash-table-eqv))) (hash-put! (line-links l) x address))
        (set! x (+ x 1))))
    (def (new-line!) (set! x 0) (let (l (here)) (when l (set! (line-ends? l) #t))) (set! y (+ y 1)))
    (def (number s) (let (n (and (<= 1 (string-length s) 19) (string->number s))) (if (and n (exact-integer? n)) n 1)))
    (def (up! n) (set! y (max 0 (- y n))) (set! x (min x (- wide 1))))
    (def (down! n) (set! y (+ y n)) (when (>= y high) (set! y (- high 1))) (set! x (min x (- wide 1))))
    (def (column! s) (set! x (min (max (- (number s) 1) 0) (- wide 1))))
    (def (apply-code! c codes)
      (let ((first (if (pair? codes) (car codes) "")) (second (if (and (pair? codes) (pair? (cdr codes))) (cadr codes) "")))
        (unless (string-prefix? "?" first)
          (case c
            ((#\A) (up! (number first))) ((#\B) (down! (number first))) ((#\C) (set! x (+ x (number first))) (when (>= x wide) (set! x (- wide 1)))) ((#\D) (set! x (max 0 (- x (number first)))))
            ((#\E) (set! x 0) (down! (number first))) ((#\F) (set! x 0) (up! (number first))) ((#\G) (column! first))
            ((#\H) (let (l (here)) (when (and l (> (line-size l) 0)) (set! y (+ y 1)))) (column! second)) ; as the library: which line that is can't be known, so a new one
            ((#\J)
             (cond ((member first '("" "0")) (clear! (here) x wide) (let loop ((i (+ (top) y 1))) (when (< i lines) (clear-all! (vector-ref screen i)) (loop (+ i 1)))))
                   ((string=? first "1") (clear! (here) 0 x) (let (end (min (+ (top) y) lines)) (let loop ((i (top))) (when (< i end) (clear-all! (vector-ref screen i)) (loop (+ i 1))))))
                   ((member first '("2" "3")) (when (string=? first "3") (count! lines)) (let loop ((i (if (string=? first "2") (top) 0))) (when (< i lines) (clear-all! (vector-ref screen i)) (loop (+ i 1)))))))
            ((#\K) (cond ((member first '("" "0")) (clear! (here) x wide)) ((string=? first "1") (clear! (here) 0 x)) ((string=? first "2") (clear-all! (here)))))
            ((#\M) (set! style (recoloured style codes)))))))
    (def (command! s)                       ; between ESC ] and its end: links; anything else, such as a window's title, says nothing here
      (cond
       ((string-prefix? "8;" s) (let* ((r (substring s 2 (string-length s))) (at (string-index r #\;))) (when (and at (not (string-index r #\; (+ at 1)))) (set! address (substring r (+ at 1) (string-length r))) (set! style (if (string=? address "") (without style linked) (bitwise-ior style linked))))))
       ((string-prefix? "1339;" s)
        (let* ((l (map (lambda (t) (let (i (string-index t #\=)) (if i (cons (string-downcase (substring t 0 i)) (substring t (+ i 1) (string-length t))) '("" . "")))) (tokens (substring s 5 (string-length s))))) (of (lambda (k) (let loop ((l l) (found "")) (cond ((null? l) found) ((string=? (caar l) k) (loop (cdr l) (cdar l))) (else (loop (cdr l) found)))))) (url (of "url")))
          (unless (string=? url "")
            (let (l (to-write))
              (count! 1) (set! (line-elements l) (append (line-elements l) [(cons url (if (string=? (of "content") "") url (of "content")))]))
              (put! (integer->char (- (length (line-elements l)) 1)) (bitwise-ior (without style linked) element))))))))
    ;; ESC [ at `began`, its codes from `from` on
    (def end (string-length text))
    (def (bytes c) (let (n (char->integer c)) (cond ((< n #x80) 1) ((< n #x800) 2) ((< n #x10000) 3) (else 4))))
    (def (abort began i)                    ; not a code after all: goes on as many bytes after the ESC as this character has, as the library does
      (let ((n (bytes (string-ref text i))) (before (- i began)))
        (if (>= before n) (+ began n)
          (begin (let loop ((k (if (= before n) 0 before))) (when (> k 0) (put! #\xfffd style) (loop (- k 1)))) (+ i 1)))))
    (def (until-bell i)                     ; => where it ends and where the text goes on, or #f and the end
      (let loop ((i i))
        (cond ((>= i end) (values #f end)) ((char=? (string-ref text i) #\x07) (values i (+ i 1)))
              ((and (char=? (string-ref text i) #\x1b) (< (+ i 1) end)) (if (char=? (string-ref text (+ i 1)) #\\) (values i (+ i 2)) (loop (+ i 2)))) (else (loop (+ i 1))))))
    (def (control began)
      (let loop ((i (+ began 2)) (from (+ began 2)) (codes []))
        (if (>= i end) end
          (let* ((c (string-ref text i)) (c (if (char<? c #\x80) (char-upcase c) c)) (all (lambda () (if (= from i) codes (cons (substring text from i) codes)))))
            (cond ((or (char=? c #\?) (char<=? #\0 c #\9)) (loop (+ i 1) from codes)) ((char=? c #\;) (loop (+ i 1) (+ i 1) (all)))
                  ((memv c '(#\A #\B #\C #\D #\E #\F #\G #\H #\J #\K #\M #\Q)) (apply-code! c (reverse (all))) (+ i 1)) ((memv c '(#\I #\L #\N)) (+ i 1)) (else (abort began i)))))))
    (let loop ((i 0))
      (when (< i end)
        (let (c (string-ref text i))
          (case c
            ((#\newline) (new-line!) (loop (+ i 1))) ((#\return) (set! x 0) (loop (+ i 1))) ((#\backspace) (when (> x 0) (set! x (- x 1))) (loop (+ i 1)))
            ((#\x1b)
             (when (< (+ i 1) end)
               (case (string-ref text (+ i 1))
                 ((#\[) (loop (control i))) ((#\]) (let-values (((stop next) (until-bell (+ i 2)))) (when stop (command! (substring text (+ i 2) stop))) (loop next))) ((#\_) (let-values (((_ next) (until-bell (+ i 2)))) (loop next)))
                 ((#\( #\)) (loop (+ i 3))) ((#\M) (when (> y 0) (set! y (- y 1))) (loop (+ i 2))) ((#\7) (set! saved (cons x y)) (loop (+ i 2))) ((#\8) (set! x (car saved)) (set! y (cdr saved)) (loop (+ i 2)))
                 ((#\= #\>) (loop (+ i 2))) (else (loop (abort i (+ i 1)))))))
            (else (put! c style) (loop (+ i 1)))))))
    (written screen lines)))

(def (tokens s)                             ; parts between ; with quotes and \ taken away
  (let loop ((l (string->list s)) (now []) (out []) (quoted #f))
    (cond ((null? l) (reverse (cons (list->string (reverse now)) out)))
          ((and (char=? (car l) #\\) (pair? (cdr l))) (loop (cddr l) (cons (cadr l) now) out quoted))
          ((and (memv (car l) '(#\' #\")) (or (not quoted) (char=? quoted (car l)))) (loop (cdr l) now out (if quoted #f (car l))))
          ((and (char=? (car l) #\;) (not quoted)) (loop (cdr l) [] (cons (list->string (reverse now)) out) #f)) (else (loop (cdr l) (cons (car l) now) out quoted)))))
(def (safe-address s) (let (low (string-downcase (string-trim s))) (and (ormap (cut string-prefix? <> low) '("http://" "https://" "mailto:")) (not (ormap (lambda (c) (char<? c #\!)) (string->list s))) s)))

;; lines that go on in the next are one. A tag stays open as long as nothing about it changes
(def (written screen lines)
  (let (out (open-output-string))
    (let loop ((i 0))
      (when (< i lines)
        (let find ((j i))
          (if (and (not (line-ends? (vector-ref screen j))) (< (+ j 1) lines)) (find (+ j 1))
            (begin (unless (zero? i) (write-string "<br>" out)) (write-whole (map (cut vector-ref screen <>) (iota (- (+ j 1) i) i)) out) (loop (+ j 1)))))))
    (get-output-string out)))
(def (write-whole parts out)
  (let ((open []) (before 0) (blanks []) (any? #f)) ; open: tags, the last first; blanks: spaces and tabs held back, as those at the end of a line go
    (def (say s) (for-each (cut write-char <> out) (reverse blanks)) (set! blanks []) (set! any? #t) (write-string s out))
    (def (close-from! tag)                  ; it and all opened after it
      (when (memq tag open) (let loop () (let (t (car open)) (set! open (cdr open)) (say (if (eq? t 'link) "</a>" "</span>")) (unless (eq? t tag) (loop))))))
    (for-each
     (lambda (l)
       (let ((links (line-links l)))
         (def (link-at x) (if links (hash-ref links x "") ""))
         (let loop ((x 0))
           (when (< x (line-size l))
             (let* ((s (vector-ref (line-styles l) x)) (c (string-ref (line-chars l) x)) (link? (not (zero? (bitwise-and s linked)))) (link-changed? (or (not (eq? link? (not (zero? (bitwise-and before linked))))) (and link? (not (string=? (link-at (- x 1)) (link-at x))))))
                    (look-changed? (not (= (bitwise-and s looks) (bitwise-and before looks)))))
               ;; the one opened first is closed with all that is in it
               (let (first (find (lambda (t) (if (eq? t 'link) link-changed? look-changed?)) (reverse open))) (when first (close-from! first)))
               (when (and link? (not (memq 'link open)))
                 (let (a (safe-address (link-at x))) (say (if a (string-append "<a href=\"" (html-text a) "\" rel=\"nofollow\">") "<a>"))) (set! open (cons 'link open)))
               (when (and (not (zero? (bitwise-and s looks))) (not (memq 'look open))) (say (string-append "<span class=\"" (classes s) "\">")) (set! open (cons 'look open)))
               (cond ((not (zero? (bitwise-and s element)))
                      (let* ((e (list-ref (line-elements l) (char->integer c))) (a (safe-address (car e)))) (say (string-append (if a (string-append "<a href=\"" (html-text a) "\" rel=\"nofollow\">") "<a>") (html-text (cdr e)) "</a>"))))
                     ((memv c '(#\space #\tab)) (set! blanks (cons c blanks)))
                     ((memv c '(#\& #\' #\< #\> #\")) (say (html-text (string c)))) ((char=? c #\nul) (say "\xfffd;")) (else (say (string c))))
               (set! before s) (loop (+ x 1)))))))
     parts)
    (when (pair? open) (close-from! (last open)))
    (unless any? (write-string "&nbsp;" out))))
