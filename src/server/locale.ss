;;; locale.ss: Forgejo's translations: options/locale/*.ini, and the newer options/locale_next/*.json before them.
(import :std/encoding/json "../template/value" "settings")
(export size-text load-locale! all-languages locale tr tr-text tr-plural)

;; English only for now: another language needs its plural rule too
(def old (make-hash-table-string))
(def new (make-hash-table-string))

(def (load-locale!)
  (set! old (parse-ini (read-text (string-append (assets) "/options/locale/locale_en-US.ini"))))
  (hash-for-each
   (lambda (key v)
     (if (hash-table? v) (hash-for-each (lambda (form text) (hash-put! new (string-append key " " form) text)) v)
       (hash-put! new key v)))
   (u8vector->json (read-file-bytes (string-append (assets) "/options/locale_next/locale_en-US.json")) (JSONReadOptions object-as-hash: #t))))

(def (message key) (or (hash-get new key) (hash-get old key)))
(def (has-key? key) (and (message key) #t))

(def (for-html v)
  (cond ((or (safe? v) (number? v) (boolean? v) (void? v)) v)
        (else (html-text (go-text v)))))
(def (html-text s)                          ; template.HTMLEscapeString: + stays
  (call-with-output-string
   (lambda (out)
     (string-for-each
      (lambda (c) (case c ((#\&) (display "&amp;" out)) ((#\<) (display "&lt;" out)) ((#\>) (display "&gt;" out)) ((#\") (display "&#34;" out)) ((#\') (display "&#39;" out)) ((#\nul) (display "\xFFFD;" out)) (else (write-char c out))))
      s))))

(def (tr key . args) (html (apply formatted (message key) key (map for-html args))))
(def (tr-text key . args) (apply formatted (message key) key args))
(def (formatted text key . args) (if (null? args) (or text key) (apply go-printf (or text key) args)))
(def (plural-form count) (if (eqv? count 1) "one" "other"))
(def (plural-text key form) (or (hash-get new (string-append key " " form)) ""))
(def (tr-plural count key . args) (html (apply formatted (plural-text key (plural-form count)) key (map for-html args))))

;; 1,234,567
(def (pretty n)
  (let* ((s (number->string (abs n))))
    (let loop ((s s) (tail ""))
      (let (len (string-length s))
        (if (> len 3) (loop (substring s 0 (- len 3)) (string-append "," (substring s (- len 3) len) tail))
          (string-append (if (< n 0) "-" "") s tail))))))

;; a size as Forgejo says it: 2.9 KiB (go-humanize's rounding, then a number and a unit in the reader's language)
(def (size-of n)
  (let-values (((v unit)
                (let loop ((v (abs n)) (units '("b" "kib" "mib" "gib" "tib" "pib" "eib")))
                  (if (and (>= v 1024) (pair? (cdr units))) (loop (/ v 1024) (cdr units)) (values v (car units))))))
    (let* ((tenths (floor (+ (* v 10) 1/2))) (number (if (< tenths 100) (fixed-1 tenths) (pretty (round (/ tenths 10))))) (number (if (< n 0) (string-append "-" number) number))
           (unit (tr-text (string-append "munits.data." unit))))
      (new-object 'ReadableSize 'PrettyNumber number 'TranslatedUnit unit 'String (string-append number " " unit)))))
(def (size-text n) (let (o (size-of n)) (string-append (field o 'PrettyNumber []) " " (field o 'TranslatedUnit []))))
(def (fixed-1 tenths) (string-append (number->string (quotient tenths 10)) (if (zero? (remainder tenths 10)) "" (string-append "." (number->string (remainder tenths 10))))))

(def locale
  (new-object 'Locale 'Lang "en-US" 'LangName "English" 'Language (lambda () "en-US")
    'Tr tr 'TrString tr-text 'TrHTML tr 'HasKey has-key?
    'TrN (lambda (count one many . args) (apply tr (if (eqv? count 1) one many) args))
    'TrPluralString tr-plural
    'TrSize size-of
    'PrettyNumber (lambda (n) (if (number? n) (pretty n) (go-text n)))
    'TrPluralStringAllForms (lambda (key) [(plural-text key "one") (plural-text key "other")])))

(def languages
  '(("en-US" . "English") ("zh-CN" . "简体中文") ("zh-HK" . "繁體中文（香港）") ("zh-TW" . "繁體中文（台灣）") ("da" . "Dansk") ("de-DE" . "Deutsch") ("nds" . "Plattdüütsch")
    ("fr-FR" . "Français") ("nl-NL" . "Nederlands") ("lv-LV" . "Latviešu") ("ru-RU" . "Русский") ("uk-UA" . "Українська") ("ja-JP" . "日本語") ("es-ES" . "Español")
    ("pt-BR" . "Português do Brasil") ("pt-PT" . "Português de Portugal") ("pl-PL" . "Polski") ("bg" . "Български") ("it-IT" . "Italiano") ("fi-FI" . "Suomi")
    ("fil" . "Filipino") ("eo" . "Esperanto") ("tr-TR" . "Türkçe") ("cs-CZ" . "Čeština") ("sl" . "Slovenščina") ("sv-SE" . "Svenska") ("ko-KR" . "한국어")
    ("el-GR" . "Ελληνικά") ("fa-IR" . "فارسی") ("hu-HU" . "Magyar nyelv") ("id-ID" . "Bahasa Indonesia")))
(def all-languages
  (map (lambda (l) (new-object 'LangType 'Lang (car l) 'Name (cdr l)))
       (list-sort (lambda (a b) (string<? (string-downcase (cdr a)) (string-downcase (cdr b)))) languages)))
