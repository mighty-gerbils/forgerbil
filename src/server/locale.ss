;;; locale.ss: Forgejo's translations: options/locale/*.ini, and the newer options/locale_next/*.json before them. Which language is
;;; spoken is a parameter: a request's (its address, cookie or browser says so) or, in mails, the reader's.
(import :std/encoding/json :std/string/misc "../text/patterns" "../template/value" "settings")
(export size-text load-locale! all-languages known-language? language language-for spoken-in locale times-said plural-rule usual-rule tr tr-text tr-plural)

(defstruct tongue (name title new old rule numbers locale words)) ; words: what the pages' scripts say times with
(def tongues (make-hash-table-string))      ; those that somebody has asked for; one takes about a tenth of a second
(def tongue-lock (make-mutex 'tongues))
(def spoken (make-parameter #f))
(def usual #f)                              ; the first of LANGS: what is spoken when nothing says otherwise, and what another lacks is said in it
(def (now-spoken) (or (spoken) usual))

(def (load-locale!)
  (let ((langs (names-of "i18n.LANGS")) (titles (names-of "i18n.NAMES")))
    (when (pair? langs)
      (set! languages (let loop ((l langs) (t titles)) (if (null? l) [] (cons (cons (car l) (if (pair? t) (car t) (cond ((assoc (car l) languages) => cdr) (else (car l))))) (loop (cdr l) (if (pair? t) (cdr t) []))))))))
  (set! usual (load-tongue (caar languages)))
  (hash-put! tongues (tongue-name usual) usual))
(def (names-of key) (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split (setting key "") #\,))))

(def (load-tongue name)
  (let* ((old (words-of name)) (new (make-hash-table-string)) (file (string-append (assets) "/options/locale_next/locale_" name ".json")))
    (when (and (string=? name (caar languages)) (not (string=? name "en-US"))) (let (english (words-of "en-US")) (hash-for-each (lambda (k v) (unless (hash-key? old k) (hash-put! old k v))) english)))
    (when (file-exists? file)
      (let walk ((j (u8vector->json (read-file-bytes file) (JSONReadOptions object-as-hash: #t))) (at ""))
        (hash-for-each
         (lambda (k v)
           (let (whole (if (string=? at "") k (string-append at "." k)))
             (cond ((hash-table? v) (walk v whole)) ((not (string? v)) (void)) ((member k '("zero" "one" "two" "few" "many")) (hash-put! new (string-append at " " k) v)) ((string=? k "other") (hash-put! new at v)) (else (hash-put! new whole v)))))
         j)))
    (let (t (make-tongue name (cond ((assoc name languages) => cdr) (else name)) new old (plural-rule-of name) (numbers-of name) #f #f)) (set! (tongue-locale t) (locale-of t)) t)))
(def (words-of name) (let ((file (string-append (assets) "/options/locale/locale_" name ".ini")) (own (string-append (custom-path) "/options/locale/locale_" name ".ini"))) (if (or (file-exists? file) (file-exists? own)) (let (words (if (file-exists? file) (parse-ini (read-text file)) (make-hash-table-string))) (when (file-exists? own) (hash-for-each (lambda (k v) (hash-put! words k v)) (parse-ini (read-text own)))) (for-each (lambda (p) (let (s (unmarked (cdr p))) (unless (eq? s (cdr p)) (hash-put! words (car p) s)))) (hash->list words)) words) (make-hash-table-string))))
;; "\;" is a semicolon; some translators forgot the ` at a text's end (Forgejo takes the next line in as well then)
(def (unmarked s)
  (let (s (if (text-at s "\\;") (rx-replace* "\\\\;" s ";") s)) (if (and (string-prefix? "`" s) (not (string-index s #\` 1))) (substring s 1 (string-length s)) s)))
(def (known-language? name) (and (assoc name languages) #t))
(def (tongue-by name)
  (if (known-language? name) (with-lock tongue-lock (lambda () (or (hash-get tongues name) (let (t (load-tongue name)) (hash-put! tongues name t) t)))) usual))
;; what thunk says, it says in this language; one that isn't known, or none ("", #f), is the usual one
(def (spoken-in name thunk) (parameterize ((spoken (tongue-by (or name "")))) (thunk)))
(def (language) (tongue-name (now-spoken)))
(def (locale) (tongue-locale (now-spoken)))

(def (not-empty s) (and s (not (string=? s "")) s))
(def (message key) (let (t (now-spoken)) (or (not-empty (hash-get (tongue-new t) key)) (hash-get (tongue-old t) key) (and (not (eq? t usual)) (or (not-empty (hash-get (tongue-new usual) key)) (hash-get (tongue-old usual) key))))))
(def (has-key? key) (let (t (now-spoken)) (or (hash-key? (tongue-new t) key) (hash-key? (tongue-old t) key))))

;;; Which of a word's forms goes with a number: the rules' numbers are the ones the pages' scripts know them by

(def (plural-rule-of name)
  (cond ((string=? name "pt-BR") 10) ((string=? name "pt-PT") 11)
        (else (let (base (language-base name))
                (or (ormap (lambda (r) (and (member base (cdr r)) (car r)))
                      '((1 "ach" "ady" "ak" "am" "arn" "as" "bh" "bho" "bn" "csw" "doi" "fa" "ff" "frc" "frp" "gu" "gug" "gun" "guw" "hi" "hy" "kab" "kn" "ln" "mfe" "mg" "mi" "mia" "nso" "oc" "pa" "pcm" "pt" "qdt" "qtp" "si" "tg" "ti" "wa" "zu")
                        (2 "is") (3 "fil")
                        (4 "ace" "ay" "bm" "bo" "cdo" "cpx" "crh" "dz" "gan" "hak" "hnj" "hsn" "id" "ig" "ii" "ja" "jbo" "jv" "kde" "kea" "km" "ko" "kos" "lkt" "lo" "lzh" "ms" "my" "nan" "nqo" "osa" "sah" "ses" "sg" "son" "su" "th" "tlh" "to" "tok" "tpi" "tt" "vi" "wo" "wuu" "yo" "yue" "zh")
                        (5 "cpp" "cs" "sk") (6 "be" "bs" "cnr" "hr" "ru" "sr" "uk" "wen") (7 "csb" "pl" "szl") (8 "lv" "prg") (9 "lt") (10 "fr") (11 "ca" "es" "it") (12 "sl") (13 "ar")))
                    0)))))
(def (language-base name) (car (string-split (car (string-split (string-append name "-") #\-)) #\_)))
;; "other" is the word itself, without a form behind it
(def (plural-form rule n)
  (let ((ten (remainder n 10)) (hundred (remainder n 100)))
    (case rule
      ((1) (if (> n 1) "other" "one")) ((2) (if (or (not (= ten 1)) (= hundred 11)) "other" "one")) ((3) (if (and (not (memv n '(1 2 3))) (memv ten '(4 6 9))) "other" "one")) ((4) "other")
      ((5) (cond ((= n 1) "one") ((<= 2 n 4) "few") (else "other")))
      ((6) (cond ((and (= ten 1) (not (= hundred 11))) "one") ((and (<= 2 ten 4) (or (< hundred 10) (>= hundred 20))) "few") (else "many")))
      ((7) (cond ((= n 1) "one") ((and (<= 2 ten 4) (or (< hundred 10) (>= hundred 20))) "few") (else "many")))
      ((8) (cond ((or (= ten 0) (<= 11 hundred 19)) "zero") ((and (= ten 1) (not (= hundred 11))) "one") (else "other")))
      ((9) (let (teens? (<= 11 hundred 19)) (cond ((and (= ten 1) (not teens?)) "one") ((and (<= 2 ten 9) (not teens?)) "few") (else "many"))))
      ((10) (cond ((or (= n 0) (= n 1)) "one") ((= 0 (remainder n 1000000)) "many") (else "other")))
      ((11) (cond ((= n 1) "one") ((and (not (= n 0)) (= 0 (remainder n 1000000))) "many") (else "other")))
      ((12) (cond ((= hundred 1) "one") ((= hundred 2) "two") ((memv hundred '(3 4)) "few") (else "other")))
      ((13) (cond ((= n 0) "zero") ((= n 1) "one") ((= n 2) "two") ((<= 3 hundred 10) "few") ((>= hundred 11) "many") (else "other")))
      (else (if (= n 1) "one" "other")))))
(def forms-used
  '#(("one" "other") ("one" "other") ("one" "other") ("one" "other") ("other") ("one" "few" "other") ("one" "few" "many") ("one" "few" "other") ("zero" "one" "other") ("one" "few" "many")
     ("one" "many" "other") ("one" "many" "other") ("one" "two" "few" "other") ("zero" "one" "two" "few" "many" "other")))
(def (plural-text t key form) (or (hash-get (tongue-new t) (if (string=? form "other") key (string-append key " " form))) ""))
(def (plural-rule) (tongue-rule (now-spoken)))
(def (usual-rule) (tongue-rule usual))
;; all forms of a word, for the pages' scripts; and the usual language's, or #f when none is lacking
(def (all-forms key)
  (let* ((of (lambda (t) (map (lambda (f) (plural-text t key f)) (vector-ref forms-used (tongue-rule t))))) (l (of (now-spoken))))
    (values l (and (member "" l) (of usual)))))
;; what the pages' scripts say times with, once for each language: (values forms, those of the usual one that are lacking, single words)
(def (times-said)
  (let (t (now-spoken))
    (unless (tongue-words t)
      (let ((dates (go-map 'FUTURE (tr-text "relativetime.future") 'NOW (tr-text "relativetime.now"))) (own (go-map)) (lacking (go-map)))
        (for-each (lambda (k) (let-values (((l usual) (all-forms k))) (hash-put! own (string->symbol k) l) (when usual (hash-put! lacking (string->symbol k) usual))))
                  '("relativetime.mins" "relativetime.hours" "relativetime.days" "relativetime.weeks" "relativetime.months" "relativetime.years" "relativetime.duration.secs" "relativetime.duration.mins"
                    "relativetime.duration.hours" "relativetime.duration.days" "relativetime.duration.weeks" "relativetime.duration.months" "relativetime.duration.years"))
        (for-each (lambda (k) (when (has-key? k) (hash-put! dates (string->symbol k) (tr-text k)))) '("relativetime.1day" "relativetime.1week" "relativetime.1month" "relativetime.1year"))
        (set! (tongue-words t) [own lacking dates])))
    (apply values (tongue-words t))))
;; the older way: a word for one and another for all else
(def (one-of-two? name count)
  (cond ((member name '("lv-LV" "ru-RU")) (and (= 1 (remainder count 10)) (not (= 11 (remainder count 100))))) ((member name '("zh-CN" "zh-HK" "zh-TW")) #t) ((string=? name "fr-FR") (< -2 count 2)) (else (= count 1))))

(def (for-html v)
  (cond ((or (safe? v) (number? v) (boolean? v) (void? v)) v)
        (else (html-text (go-text v)))))
(def (html-text s)                          ; template.HTMLEscapeString: + stays
  (replaced s (lambda (c) (case c ((#\&) "&amp;") ((#\<) "&lt;") ((#\>) "&gt;") ((#\") "&#34;") ((#\') "&#39;") ((#\nul) "\xFFFD;") (else #f)))))

(def (tr key . args) (html (apply formatted (message key) key (map for-html args))))
(def (tr-text key . args) (apply formatted (message key) key args))
(def (formatted text key . args) (if (null? args) (or text key) (apply go-printf (or text key) args)))
(def (tr-plural count key . args)
  (let (of (lambda (t) (if (exact-integer? count) (not-empty (plural-text t key (plural-form (tongue-rule t) count))) #f)))
    (html (apply formatted (or (of (now-spoken)) (of usual)) key (map for-html args)))))

;; 1,234,567.8 as each language writes it: what is between thousands, before the tenths, and the minus
(def (numbers-of name)
  (let (base (language-base name))
    (cons* (cond ((string=? name "pt-PT") "\xa0;") ((member base '("fr" "lv" "ru" "uk" "pl" "bg" "fi" "eo" "cs" "sk" "sv" "hu" "nb" "be" "lt" "et")) "\xa0;") ((member base '("da" "de" "nds" "nl" "es" "pt" "it" "tr" "sl" "el" "id" "ro" "hr" "sr" "is" "vi" "ca" "eu" "gl")) ".") (else ","))
           (if (member base '("fr" "lv" "ru" "uk" "pl" "bg" "fi" "eo" "cs" "sk" "sv" "hu" "nb" "be" "lt" "et" "da" "de" "nds" "nl" "es" "pt" "it" "tr" "sl" "el" "id" "ro" "hr" "sr" "is" "vi" "ca" "eu" "gl")) "," ".")
           (cond ((member base '("fi" "eo" "sl" "sv" "nb" "et" "lt" "hr" "eu")) "\x2212;") ((string=? base "fa") "\x200e;\x2212;") (else "-")))))
(def (written-number s)                     ; "-1234.5"
  (let* ((m (rx-find "^(-?)([0-9]+)(?:\\.([0-9]+))?$" s)))
    (if (not m) s
      (with ([between point . minus] (tongue-numbers (now-spoken)))
        (let loop ((s (caddr m)) (tail ""))
          (let (len (string-length s))
            (if (> len 3) (loop (substring s 0 (- len 3)) (string-append between (substring s (- len 3) len) tail))
              (string-append (if (string=? (cadr m) "") "" minus) s tail (if (cadddr m) (string-append point (cadddr m)) "")))))))))
(def (pretty n) (written-number (cond ((exact-integer? n) (number->string n)) ((real? n) (thousandths n)) (else (go-text n)))))
(def (thousandths n)                        ; three places at most, none that are nothing
  (let* ((k (inexact->exact (round (* (abs n) 1000)))) (rest (remainder k 1000)) (tail (rx-replace "0+$" (substring (number->string (+ 1000 rest)) 1 4) "")))
    (string-append (if (and (< n 0) (> k 0)) "-" "") (number->string (quotient k 1000)) (if (string=? tail "") "" (string-append "." tail)))))

;; a size as Forgejo says it: 2.9 KiB (go-humanize's rounding, then a number and a unit in the reader's language)
(def (size-of n)
  (let-values (((v unit)
                (let loop ((v (abs n)) (units '("b" "kib" "mib" "gib" "tib" "pib" "eib")))
                  (if (and (>= v 1024) (pair? (cdr units))) (loop (/ v 1024) (cdr units)) (values v (car units))))))
    (let* ((tenths (floor (+ (* v 10) 1/2))) (number (if (< tenths 100) (fixed-1 tenths) (number->string (round (/ tenths 10))))) (number (written-number (if (< n 0) (string-append "-" number) number)))
           (unit (tr-text (string-append "munits.data." unit))))
      (new-object 'ReadableSize 'PrettyNumber number 'TranslatedUnit unit 'String (string-append number " " unit)))))
(def (size-text n) (let (o (size-of n)) (string-append (field o 'PrettyNumber []) " " (field o 'TranslatedUnit []))))
(def (fixed-1 tenths) (string-append (number->string (quotient tenths 10)) (if (zero? (remainder tenths 10)) "" (string-append "." (number->string (remainder tenths 10))))))

(def (locale-of t)
  (new-object 'Locale 'Lang (tongue-name t) 'LangName (tongue-title t) 'Language (lambda () (tongue-name t))
    'Tr tr 'TrString tr-text 'TrHTML tr 'HasKey has-key?
    'TrN (lambda (count one many . args) (apply tr (if (and (exact-integer? count) (one-of-two? (tongue-name t) count)) one many) args))
    'TrPluralString tr-plural
    'TrSize size-of
    'PrettyNumber (lambda (n) (if (number? n) (pretty n) (written-number (go-text n))))))

(def languages
  '(("en-US" . "English") ("zh-CN" . "简体中文") ("zh-HK" . "繁體中文（香港）") ("zh-TW" . "繁體中文（台灣）") ("da" . "Dansk") ("de-DE" . "Deutsch") ("nds" . "Plattdüütsch")
    ("fr-FR" . "Français") ("nl-NL" . "Nederlands") ("lv-LV" . "Latviešu") ("ru-RU" . "Русский") ("uk-UA" . "Українська") ("ja-JP" . "日本語") ("es-ES" . "Español")
    ("pt-BR" . "Português do Brasil") ("pt-PT" . "Português de Portugal") ("pl-PL" . "Polski") ("bg" . "Български") ("it-IT" . "Italiano") ("fi-FI" . "Suomi")
    ("fil" . "Filipino") ("eo" . "Esperanto") ("tr-TR" . "Türkçe") ("cs-CZ" . "Čeština") ("sl" . "Slovenščina") ("sv-SE" . "Svenska") ("ko-KR" . "한국어")
    ("el-GR" . "Ελληνικά") ("fa-IR" . "فارسی") ("hu-HU" . "Magyar nyelv") ("id-ID" . "Bahasa Indonesia")))
(def (all-languages)
  (map (lambda (l) (new-object 'LangType 'Lang (car l) 'Name (cdr l)))
       (list-sort (lambda (a b) (string<? (string-downcase (cdr a)) (string-downcase (cdr b)))) languages)))

;;; Which one a request is answered in: ?lang=, the cookie, or what the browser asks for (golang.org/x/text/language, near enough): the first
;;; one wanted that there is, else the first that who speaks it is likely to understand

(def near                                   ; what is spoken by many who speak those
  '(("ru" "ab" "av" "az" "ba" "be" "ce" "cu" "cv" "hy" "kk" "kv" "ky" "mn" "os" "sr" "tg" "tk" "tt" "uz" "sah") ("nl" "af" "fy") ("fa" "ar" "ks" "ug" "ckb") ("es" "ay" "eu" "gl" "gn" "qu") ("fr" "br" "co" "ht" "kg" "ln" "mg" "oc" "rw" "wo")
    ("fi" "et") ("da" "fo" "nb" "no") ("id" "jv" "ms" "su") ("tr" "ku") ("it" "la") ("de" "lb" "rm" "gsw") ("bg" "mk") ("zh-HK" "yue")))
(def (language-for asked cookie header)     ; each a text or #f. => a language's name
  (cond ((and asked (known-language? asked)) asked) ((and cookie (known-language? cookie)) cookie)
        (else (let (wanted (wanted-languages (or header ""))) (or (ormap spoken-as wanted) (ormap (lambda (w) (let (n (find (lambda (r) (member (car w) (cdr r))) near)) (and n (not (member "latn" w)) (spoken-as (string-split (string-downcase (car n)) #\-))))) wanted) (caar languages))))))
;; "de-CH, en;q=0.5" => ((de ch) (en)), the most wanted first
(def (wanted-languages s)
  (let* ((one (lambda (p) (let (m (rx-find "^\\s*([A-Za-z]{2,8}(?:[-_][A-Za-z0-9]{1,8}){0,5})\\s*(?:;\\s*q=([01](?:\\.[0-9]{0,3})?)\\s*)?$" p)) (and m (cons (if (caddr m) (string->number (string-append (caddr m) (if (string-index (caddr m) #\.) "0" ""))) 1) (string-split (rx-replace* "_" (string-downcase (cadr m)) "-") #\-))))))
         (l (filter (lambda (x) (and x (> (car x) 0))) (map one (let (l (string-split (if (> (string-length s) 1000) (substring s 0 1000) s) #\,)) l)))))
    (map cdr (list-sort (lambda (a b) (> (car a) (car b))) l))))
(def (spoken-as wanted)                     ; (de ch) => "de-DE", or #f
  (let* ((base (if (string=? (car wanted) "tl") "fil" (car wanted))) (there (filter (lambda (l) (string=? (string-downcase (language-base l)) base)) (map car languages))) (named (lambda (name) (and (member name there) name))))
    (and (pair? there)
         (or (find (lambda (l) (string-ci=? l (joined-with wanted "-"))) there)
             (cond ((string=? base "zh")
                    (cond ((member "hans" wanted) (named "zh-CN")) ((or (member "hk" wanted) (member "mo" wanted)) (named "zh-HK")) ((or (member "hant" wanted) (member "tw" wanted) (member "my" wanted)) (named "zh-TW")) (else (named "zh-CN"))))
                   ((string=? base "pt") (if (or (null? (cdr wanted)) (member "us" wanted)) (named "pt-BR") (named "pt-PT"))) (else #f))
             (car there)))))
(def (joined-with l between) (if (null? l) "" (string-concatenate (cons* (car l) (map (cut string-append between <>) (cdr l))))))
