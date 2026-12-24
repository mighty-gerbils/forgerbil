;;; captcha.ss: is it a person: a picture with six digits (code.forgejo.org/go-chi/captcha, by Dmitry Chestnykh, MIT), or one of four services
;;; elsewhere that app.ini names (services/context/captcha.go). A captcha counts once, right or wrong, and for ten minutes.
(import :std/string/misc :std/encoding/json :std/encoding/zlib (only-in :std/crypto/random random-bytes) :std/crypto/hmac
        "../template/value" "settings" "helpers" "outside" "web")
(export captcha-on? captcha-data! captcha-right? captcha-page captcha-digits new-captcha)

;;; Which digits: id => (since . digits). Two tables: when the newer is full or ten minutes old, it takes the place of the older

(def letters "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
(def newer (make-hash-table-string)) (def older (make-hash-table-string)) (def turned 0) (def lock (make-mutex 'captchas))
(def (random-below n count)                 ; count numbers, each as likely as another
  (let (most (- 256 (modulo 256 n)))
    (let loop ((left count) (out []))
      (if (zero? left) (list->u8vector out) (let (b (u8vector-ref (random-bytes 1) 0)) (if (< b most) (loop (- left 1) (cons (modulo b n) out)) (loop left out)))))))
(def (keep! id digits)
  (with-lock lock
    (lambda ()
      (when (or (> (- (current-seconds) turned) 600) (> (hash-length newer) 20000)) (set! older newer) (set! newer (make-hash-table-string)) (set! turned (current-seconds)))
      (hash-put! newer id (cons (current-seconds) digits)))))
(def (kept id) (let (p (or (hash-get newer id) (hash-get older id))) (and p (< (- (current-seconds) (car p)) 600) (cdr p))))
(def (new-captcha) (let (id (list->string (map (cut string-ref letters <>) (u8vector->list (random-below 62 20))))) (keep! id (random-below 10 6)) id))
(def (captcha-digits id) (with-lock lock (lambda () (kept id))))
(def (take! id) (with-lock lock (lambda () (let (d (kept id)) (hash-remove! newer id) (hash-remove! older id) d))))

;;; The question on a page, and the answer in its form

(def (captcha-on?) (setting-on? "service.ENABLE_CAPTCHA" #f))
(def (of name (default "")) (setting (string-append "service." name) default))
(def (kind) (string-downcase (of "CAPTCHA_TYPE" "image")))
(def (captcha-data! rq)
  (when (captcha-on?)
    (put! rq 'EnableCaptcha #t 'CaptchaType (kind) 'Captcha (if (string=? (kind) "image") (new-captcha) "") 'RecaptchaURL (of "RECAPTCHA_URL" "https://www.google.com/recaptcha/") 'RecaptchaSitekey (of "RECAPTCHA_SITEKEY") 'HcaptchaSitekey (of "HCAPTCHA_SITEKEY")
      'McaptchaSitekey (of "MCAPTCHA_SITEKEY") 'McaptchaURL (of "MCAPTCHA_URL" "https://demo.mcaptcha.org/") 'CfTurnstileSitekey (of "CF_TURNSTILE_SITEKEY"))))
(def (captcha-right? form)                  ; what can't be asked isn't right
  (let ((said (cut form-value form <>)) (yes (lambda (answer key) (and (eqv? (car answer) 200) (let (t (string->json (cdr answer) (JSONReadOptions object-as-hash: #t))) (and (hash-table? t) (eq? #t (or (hash-get t key) (hash-get t (string->symbol key))))))))))
    (def (ask url field secret . more)
      (let (token (said field))
        (and (not (string=? token "")) (not (string=? secret ""))
             (yes (ask-outside url headers: '(("Content-Type" . "application/x-www-form-urlencoded")) body: (string-append "secret=" (query-escape secret) "&response=" (query-escape token) (apply string-append more))) "success"))))
    (def (under base path) (string-append base (if (string-suffix? "/" base) "" "/") path))
    (with-catch
     (lambda (e) (log-line "error: a captcha can't be checked: " (call-with-output-string (cut display-exception e <>))) #f)
     (lambda ()
       (case (string->symbol (kind))
         ((image) (right-digits? (said "img-captcha-id") (said "img-captcha-response")))
         ((recaptcha) (ask (under (of "RECAPTCHA_URL" "https://www.google.com/recaptcha/") "api/siteverify") "g-recaptcha-response" (of "RECAPTCHA_SECRET")))
         ((hcaptcha) (ask "https://hcaptcha.com/siteverify" "h-captcha-response" (of "HCAPTCHA_SECRET") "&sitekey=" (query-escape (of "HCAPTCHA_SITEKEY"))))
         ((cfturnstile) (ask "https://challenges.cloudflare.com/turnstile/v0/siteverify" "cf-turnstile-response" (of "CF_TURNSTILE_SECRET")))
         ((mcaptcha)
          (let (token (said "m-captcha-response"))
            (and (not (string=? token "")) (not (string=? (of "MCAPTCHA_SECRET") ""))
                 (yes (ask-outside (under (of "MCAPTCHA_URL" "https://demo.mcaptcha.org/") "api/v1/pow/siteverify") headers: '(("Content-Type" . "application/json")) body: (go-json (go-map 'token token 'key (of "MCAPTCHA_SITEKEY") 'secret (of "MCAPTCHA_SECRET")))) "valid"))))
         (else (error "app.ini names a CAPTCHA_TYPE that isn't known" (kind))))))))
(def (right-digits? id said)
  (let ((l (filter (lambda (c) (not (memv c '(#\space #\,)))) (string->list said))) (digits (take! id)))
    (and digits (pair? l) (andmap (lambda (c) (char<=? #\0 c #\9)) l) (equal? (map (lambda (c) (- (char->integer c) 48)) l) (u8vector->list digits)))))

;; /captcha/<id>.png; with ?reload=… other digits first
(def (captcha-page rq name)
  (let* ((id (and (string-suffix? ".png" name) (substring name 0 (- (string-length name) 4)))) (digits (and (captcha-on?) id (captcha-digits id))))
    (cond ((not digits) (not-found rq))
          (else
           (let (digits (if (string=? (query rq "reload") "") digits (let (new (random-below 10 6)) (keep! id new) new)))
             (make-answer 200 '(("Content-Type" . "image/png") ("Cache-Control" . "no-cache, no-store, must-revalidate") ("Pragma" . "no-cache") ("Expires" . "0") ("X-Content-Type-Options" . "nosniff")) (picture id digits)))))))

;;; The picture: the same for the same digits, so that many of one can't be laid over each other

(def width 240) (def height 80)
(def seed (random-bytes 32))
;; => (lambda () a number from 0 up to 1), as id and digits have it
(def (numbers id digits)
  (let ((key (hmac-sha256 seed (u8vector-append (string->utf8 id) '#u8(0) digits))) (n 0) (block (u8vector)) (at 0))
    (lambda ()
      (when (= at (u8vector-length block)) (set! n (+ n 1)) (set! at 0) (set! block (hmac-sha256 key (string->utf8 (number->string n)))))
      (let (b (lambda (i) (u8vector-ref block (+ at i))))
        (let (x (/ (+ (* 16777216 (b 0)) (* 65536 (b 1)) (* 256 (b 2)) (b 3)) 4294967296.)) (set! at (+ at 4)) x)))))
(def (picture id digits)
  (let* ((next (numbers id digits)) (int (lambda (from to) (+ from (inexact->exact (floor (* (next) (+ 1 (- to from)))))))) (real (lambda (from to) (+ from (* (next) (- to from))))) (whole (lambda (x) (inexact->exact (truncate x))))
         (pixels (make-u8vector (* width height) 0)) (first (list (int 0 128) (int 0 128) (int 0 128))) (least (apply min first)) (most (apply max first))
         (colours (cons* '(255 255 255) first (map (lambda (_) (let (n (- (int 0 (- 254 most)) least)) (map (cut + <> n) first))) (iota 19))))
         (count (u8vector-length digits)) ; a digit is 11 dots wide and 18 high; the room for all is 200 by 40
         (high (min 40. (* (/ 200. count) (/ 18. 12.)))) (dot (max 1 (whole (/ high 18.)))) (wide (- (whole (* (/ 12. 18.) high)) dot)) (high (whole high)))
    (def (put x y colour) (when (and (< -1 x width) (< -1 y height)) (u8vector-set! pixels (+ x (* y width)) colour)))
    (def (line from to y colour) (let loop ((x from)) (when (<= x to) (put x y colour) (loop (+ x 1)))))
    (def (circle x y radius colour)
      (put x (+ y radius) colour) (put x (- y radius) colour) (line (- x radius) (+ x radius) y colour)
      (let loop ((f (- 1 radius)) (dfx 1) (dfy (* -2 radius)) (xo 0) (yo radius))
        (when (< xo yo)
          (let*-values (((yo dfy f) (if (>= f 0) (values (- yo 1) (+ dfy 2) (+ f dfy 2)) (values yo dfy f))) ((xo dfx) (values (+ xo 1) (+ dfx 2))) ((f) (values (+ f dfx))))
            (line (- x xo) (+ x xo) (+ y yo) colour) (line (- x xo) (+ x xo) (- y yo) colour) (line (- x yo) (+ x yo) (+ y xo) colour) (line (- x yo) (+ x yo) (- y xo) colour)
            (loop f dfx dfy xo yo)))))
    (def (digit rows x y)
      (let* ((skew (real -.7 .7)) (r (quotient dot 2)) (y (+ y (int (- r) r))))
        (let loop ((row 0) (at (exact->inexact x)))
          (when (< row 18)
            (for-each (lambda (col) (when (bit-set? (- 10 col) (vector-ref rows row)) (circle (+ (whole at) (* col dot)) (+ y (* row dot)) r 1))) (iota 11))
            (loop (+ row 1) (+ at skew))))))
    (let ((x (int 16 (max 16 (- width (* (+ wide dot) count) dot 16)))) (y (int 16 (max 16 (- height high (* 2 dot) 16)))))
      (for-each (lambda (d i) (digit (list-ref font d) (+ x (* i (+ wide dot))) y)) (u8vector->list digits) (iota count)))
    ;; a wave through it
    (let* ((y (int (quotient height 3) (- height (quotient height 3)))) (size (real 5. 20.)) (step (/ 6.283185307179586 (real 80. 180.))) (xo (whole (* size (cos (* y step))))))
      (for-each (lambda (x) (let (yo (whole (* size (sin (* x step))))) (for-each (lambda (n) (circle (+ x xo) (+ y yo (* n dot)) (quotient (int 0 dot) 2) 1)) (iota dot)))) (iota width)))
    ;; bent, sprinkled, and the other way round: the page turns it back
    (let* ((size (real 5. 10.)) (step (/ 6.283185307179586 (real 100. 200.))) (old (u8vector-copy pixels)))
      (for-each (lambda (x)
                  (let (yo (whole (* size (cos (* x step)))))
                    (for-each (lambda (y) (let ((a (+ x (whole (* size (sin (* y step)))))) (b (+ y yo))) (u8vector-set! pixels (+ x (* y width)) (if (and (< -1 a width) (< -1 b height)) (u8vector-ref old (+ a (* b width))) 0)))) (iota height))))
                (iota width)))
    (for-each (lambda (_) (let* ((colour (int 1 19)) (r (int 1 dot))) (let* ((x (int r (- width r))) (y (int r (- height r)))) (circle x y r colour)))) (iota 20))
    (let (rows (make-u8vector (* height (+ width 1)) 0))
      (for-each (lambda (y) (for-each (lambda (x) (u8vector-set! rows (+ (* y (+ width 1)) 1 x) (u8vector-ref pixels (+ (* y width) (- width x 1))))) (iota width))) (iota height))
      (png width height colours rows))))

;; colours: lists of red, green, blue; the first is see-through. rows: each with a 0 before it, then the number of a colour for each point
(def (png width height colours rows)
  (let (part (lambda (name data) (let (named (u8vector-append (string->utf8 name) data)) (u8vector-append (four (u8vector-length data)) named (four (crc named))))))
    (u8vector-append '#u8(137 80 78 71 13 10 26 10) (part "IHDR" (u8vector-append (four width) (four height) '#u8(8 3 0 0 0))) (part "PLTE" (list->u8vector (apply append colours))) (part "tRNS" '#u8(0)) (part "IDAT" (compress rows)) (part "IEND" '#u8()))))
(def (four n) (u8vector (bitwise-and (arithmetic-shift n -24) 255) (bitwise-and (arithmetic-shift n -16) 255) (bitwise-and (arithmetic-shift n -8) 255) (bitwise-and n 255)))
(def crcs (list->vector (map (lambda (n) (let loop ((c n) (k 8)) (if (zero? k) c (loop (if (odd? c) (bitwise-xor #xEDB88320 (arithmetic-shift c -1)) (arithmetic-shift c -1)) (- k 1))))) (iota 256))))
(def (crc bytes)
  (let loop ((i 0) (c #xFFFFFFFF)) (if (= i (u8vector-length bytes)) (bitwise-xor c #xFFFFFFFF) (loop (+ i 1) (bitwise-xor (vector-ref crcs (bitwise-and (bitwise-xor c (u8vector-ref bytes i)) 255)) (arithmetic-shift c -8))))))

;; the digits 0 to 9: 18 rows of 11 dots each, as the bits of a number
(def font
  '(
    #(248 508 910 774 1798 1539 1539 1539 1539 1539 1539 1539 1539 1543 774 910 508 248)
    #(48 112 240 496 432 304 48 48 48 48 48 48 48 48 48 48 1023 1023)
    #(240 1020 1806 518 6 6 6 12 12 24 48 112 224 448 896 768 2047 2047)
    #(504 2044 1550 6 6 6 28 496 508 14 7 3 3 3 7 1038 2044 1016)
    #(12 28 60 44 108 204 204 396 780 780 1548 1036 2047 2047 12 12 12 12)
    #(1022 1022 768 768 768 768 1016 1020 14 7 3 3 3 3 7 1550 2044 504)
    #(62 254 448 768 768 512 1656 1790 1926 1799 1539 1539 1539 1539 775 910 508 248)
    #(2047 2047 1795 1542 6 14 12 12 24 24 56 48 112 96 96 224 192 448)
    #(248 510 903 771 771 771 390 508 120 476 910 1799 1539 1539 1539 1798 1022 248)
    #(248 1020 782 1542 1539 1539 1539 1543 783 1019 243 3 6 6 14 28 1016 992))
)
