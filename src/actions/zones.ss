;;; zones.ss: time zones by name ("Europe/Berlin"), out of the system's zoneinfo files (RFC 9636): how far local time is from UTC, at any moment.
;;; A name may come from a repository: it has to be one, never a path.
(import :std/string/misc "../text/patterns")
(export zone zone-offset utc civil day-of-date)

(def folders '("/usr/share/zoneinfo" "/usr/lib/zoneinfo" "/usr/share/lib/zoneinfo"))
(defstruct tz (times offsets first rule))   ; when it changes (sorted) and to what; before the first; and by which rule after the last, or #f
(def utc (make-tz (vector) (vector) 0 #f))
(def known (make-hash-table-string)) (def known-lock (make-mutex 'zones))
(def (zone name)                            ; => #f when there is none
  (cond ((member name '("" "UTC" "Local")) utc)
        ((not (and (< (string-length name) 100) (rx-find "^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$" name))) #f)
        ((with-lock known-lock (lambda () (hash-get known name))) => values)
        (else (let (z (ormap (lambda (folder) (let (file (string-append folder "/" name)) (and (file-exists? file) (eq? (file-type file) 'regular) (with-catch false (lambda () (read-zone file)))))) folders))
                (when z (with-lock known-lock (lambda () (hash-put! known name z)))) z))))

(def (read-zone file)
  (let* ((size (file-size file)) (b (call-with-input-file file (lambda (p) (let* ((b (make-u8vector (min size 200000))) (n (read-subu8vector b 0 (u8vector-length b) p))) (subu8vector b 0 n))))))
    (def (number at bytes) (let loop ((i 1) (n (let (x (u8vector-ref b at)) (if (> x 127) (- x 256) x)))) (if (= i bytes) n (loop (+ i 1) (+ (* 256 n) (u8vector-ref b (+ at i)))))))
    (def (counts at) (map (lambda (i) (number (+ at 20 (* 4 i)) 4)) (iota 6))) ; isut, isstd, leap, time, type, char
    (def (block at wide)                    ; => the zone, and where the block ends
      (let* ((c (counts at)) (isut (car c)) (isstd (cadr c)) (leap (caddr c)) (times (list-ref c 3)) (types (list-ref c 4)) (chars (list-ref c 5)) (t (+ at 44)) (i (+ t (* times wide))) (y (+ i times)) (end (+ y (* 6 types) chars (* leap (+ wide 4)) isstd isut))
             (offset (lambda (k) (number (+ y (* 6 k)) 4))) (first (let loop ((k 0)) (cond ((= k types) (offset 0)) ((zero? (u8vector-ref b (+ y (* 6 k) 4))) (offset k)) (else (loop (+ k 1)))))))
        (values (list->vector (map (lambda (k) (number (+ t (* k wide)) wide)) (iota times))) (list->vector (map (lambda (k) (offset (u8vector-ref b (+ i k)))) (iota times))) first end)))
    (unless (equal? (subu8vector b 0 4) #u8(84 90 105 102)) (error "no zone file"))
    (let-values (((times offsets first end) (block 0 4)))
      (if (= (u8vector-ref b 4) 0) (make-tz times offsets first #f)
          (let-values (((times offsets first end) (block end 8)))
            (let (text (utf8->string (subu8vector b (+ end 1) (- (u8vector-length b) 1)))) (make-tz times offsets first (read-rule text))))))))

;;; "CET-1CEST,M3.5.0,M10.5.0/3" => (offset) or (offset summer-offset from to); from, to: (kind numbers … seconds of the day)
(def (read-rule s)
  (def name "(?:[A-Za-z]{3,}|<[A-Za-z0-9+-]+>)") (def time "([+-]?[0-9]{1,3}(?::[0-9]{1,2}(?::[0-9]{1,2})?)?)")
  (def (seconds s) (let* ((minus? (string-prefix? "-" s)) (l (map string->number (string-split (if (memv (string-ref s 0) '(#\- #\+)) (substring s 1 (string-length s)) s) #\:))) (n (+ (* 3600 (car l)) (if (pair? (cdr l)) (* 60 (cadr l)) 0) (if (and (pair? (cdr l)) (pair? (cddr l))) (caddr l) 0)))) (if minus? (- n) n)))
  (def (when-is s)
    (let (m (rx-find "^(M|J)?([0-9]+)(?:\\.([0-9])\\.([0-9]))?(?:/(.*))?$" s))
      (list (or (cadr m) "") (string->number (list-ref m 2)) (string->number (or (list-ref m 3) "0")) (string->number (or (list-ref m 4) "0")) (if (list-ref m 5) (seconds (list-ref m 5)) 7200))))
  (let (m (rx-find (string-append "^" name time "(?:" name time "?(?:,([^,]+),([^,]+))?)?$") s))
    (and m (let (offset (- (seconds (cadr m))))
             (if (list-ref m 3) (list offset (if (caddr m) (- (seconds (caddr m))) (+ offset 3600)) (when-is (list-ref m 3)) (when-is (list-ref m 4))) (list offset))))))
(def (rule-day r year)                      ; days since 1970
  (let ((kind (car r)) (a (cadr r)) (b (caddr r)) (c (cadddr r)) (leap? (= 366 (- (day-of-date (+ year 1) 1 1) (day-of-date year 1 1)))))
    (cond ((string=? kind "M") (let* ((first (day-of-date year a 1)) (next (if (= a 12) (day-of-date (+ year 1) 1 1) (day-of-date year (+ a 1) 1))) (day (+ first (modulo (- c (modulo (+ first 4) 7)) 7) (* 7 (- b 1))))) (if (>= day next) (- day 7) day)))
          ((string=? kind "J") (+ (day-of-date year 1 1) (- a 1) (if (and leap? (>= a 60)) 1 0)))
          (else (+ (day-of-date year 1 1) a)))))
(def (rule-offset rule at)
  (if (null? (cdr rule)) (car rule)
      (let*-values (((standard) (car rule)) ((summer) (cadr rule)) ((year month day) (civil (floor-quotient (+ at standard) 86400)))
                    ((from) (- (+ (* 86400 (rule-day (caddr rule) year)) (list-ref (caddr rule) 4)) standard)) ((to) (- (+ (* 86400 (rule-day (cadddr rule) year)) (list-ref (cadddr rule) 4)) summer)))
        (if (if (< from to) (and (>= at from) (< at to)) (or (>= at from) (< at to))) summer standard))))

(def (zone-offset z at)                     ; seconds east of UTC
  (let* ((times (tz-times z)) (n (vector-length times)))
    (cond ((or (zero? n) (< at (vector-ref times 0))) (if (and (zero? n) (tz-rule z)) (rule-offset (tz-rule z) at) (tz-first z)))
          ((and (tz-rule z) (>= at (vector-ref times (- n 1)))) (rule-offset (tz-rule z) at))
          (else (let loop ((low 0) (high n)) (if (= (+ low 1) high) (vector-ref (tz-offsets z) low) (let (mid (quotient (+ low high) 2)) (if (< at (vector-ref times mid)) (loop low mid) (loop mid high)))))))))

(def (floor-quotient a b) (let (q (quotient a b)) (if (and (negative? a) (not (= a (* q b)))) (- q 1) q)))
(def (day-of-date year month day)           ; since 1970-01-01
  (let* ((y (if (<= month 2) (- year 1) year)) (era (floor-quotient y 400)) (yoe (- y (* era 400))) (doy (+ (quotient (+ (* 153 (+ month (if (> month 2) -3 9))) 2) 5) (- day 1))) (doe (+ (* yoe 365) (quotient yoe 4) (- (quotient yoe 100)) doy)))
    (+ (* era 146097) doe -719468)))
(def (civil day)                            ; => year, month, day
  (let* ((z (+ day 719468)) (era (floor-quotient z 146097)) (doe (- z (* era 146097))) (yoe (quotient (- doe (quotient doe 1460) (- (quotient doe 36524)) (quotient doe 146096)) 365)) (doy (- doe (- (+ (* 365 yoe) (quotient yoe 4)) (quotient yoe 100)))) (mp (quotient (+ (* 5 doy) 2) 153)) (month (if (< mp 10) (+ mp 3) (- mp 9))))
    (values (+ yoe (* era 400) (if (<= month 2) 1 0)) month (+ 1 (- doy (quotient (+ (* 153 mp) 2) 5))))))
