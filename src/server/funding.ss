;;; funding.ss: where one can give money for a repository: FUNDING.yml read, for the button beside its name (services/funding). It says where a
;;; link leads: only to the schemes [service].VALID_SITE_URL_SCHEMES names.
(import "../text/lists" :std/string/misc (except-in "../actions/yaml-tree" between) "../text/patterns" "../template/value" "settings" "locale" "helpers" "db" "git" "model")
(export entry-folded put-funding! funding-path? funding-faults)

(def places '(".forgejo/funding.yaml" ".forgejo/funding.yml" ".github/funding.yaml" ".github/funding.yml" "funding.yaml" "funding.yml"))
(def (funding-path? path) (and (member (string-downcase path) places) #t))
;; the entry at one of these paths in whatever case => its path as it is, and the entry; or #f
(def (entry-folded directory id place)
  (let loop ((tree id) (names (string-split place #\/)) (path ""))
    (let* ((e (find (lambda (e) (string=? (string-downcase (entry-name e)) (car names))) (list-tree directory tree))) (path (and e (string-append path (entry-name e)))))
      (cond ((not e) #f) ((null? (cdr names)) (and (equal? (entry-type e) "blob") (cons path e))) ((equal? (entry-type e) "tree") (loop (entry-id e) (cdr names) (string-append path "/"))) (else #f)))))

;;; Who takes money: (name title address pattern); %[1]s is what the file says

(def one "^[^/]+$")
(def built-in
  (append (map (lambda (p) [(car p) (string-append (cadr p) "/%[1]s") (string-append "https://" (cadr p) "/%[1]s") one])
               '(("community_bridge" "crowdfunding.linuxfoundation.org/initiatives") ("github" "github.com/sponsors") ("issuehunt" "issuehunt.io/r") ("ko_fi" "ko-fi.com") ("liberapay" "liberapay.com")
                 ("open_collective" "opencollective.com") ("patreon" "patreon.com") ("buy_me_a_coffee" "buymeacoffee.com")))
          '(("tidelift" "tidelift.com/funding/github/%[1]s" "https://tidelift.com/funding/github/%[1]s" "^[^/]+/[^/]+$") ("thanks_dev" "thanks.dev/%[1]s" "https://thanks.dev/%[1]s" "^[^/]+/[^/]+/[^/]+$") ("custom" "%[1]s" "%[1]s" ".+"))))
;; %s and %[1]s are the place, %% a percent sign, any other % is itself
(def (filled template s)
  (call-with-output-string
   (lambda (out)
     (let ((n (string-length template)) (at? (lambda (i w) (string-prefix? w (substring template i (string-length template))))))
       (let loop ((i 0))
         (when (< i n)
           (cond ((at? i "%%") (write-char #\% out) (loop (+ i 2))) ((at? i "%s") (display s out) (loop (+ i 2))) ((at? i "%[1]s") (display s out) (loop (+ i 5)))
                 (else (write-char (string-ref template i) out) (loop (+ i 1))))))))))
(def (provider name)
  (or (assoc name built-in)
      (let* ((of (lambda (k d) (setting (string-append "funding." name "." k) d))) (template (of "TEMPLATE" "")) (title (of "TITLE" "")) (pattern (of "INPUT_PATTERN" one)))
        (and (rx-find "^[A-Za-z0-9_-]+$" name) (rx-find "%s|%\\[1\\]s" template)
             [name (if (string=? title "") (rx-replace "^.*?://" template "") title) template (if (with-catch false (lambda () (rx-find pattern "") #t)) pattern one)]))))
(def (most) (max 0 (min 20 (or (string->number (setting "funding.MAX_FUNDING_ENTRIES_PER_CONFIG" "15")) 15))))

;;; An address as it is written out: its host in ASCII, what isn't allowed escaped

(def (ascii-label s)                        ; RFC 3492
  (if (all-ascii? s) (string-downcase s)
    (let* ((base 36) (l (map char->integer (string->list s))) (plain (filter (lambda (c) (< c 128)) l)) (b (length plain)) (digit (lambda (d) (integer->char (if (< d 26) (+ d 97) (+ d 22))))))
      (def (adapt delta points first?)
        (let loop ((d (let (d (quotient delta (if first? 700 2))) (+ d (quotient d points)))) (k 0)) (if (> d 455) (loop (quotient d 35) (+ k base)) (+ k (quotient (* 36 d) (+ d 38))))))
      (let next ((n 128) (delta 0) (bias 72) (h b) (out (reverse (append (map integer->char plain) (if (> b 0) [#\-] [])))))
        (if (= h (length l)) (string-append "xn--" (string-downcase (list->string (reverse out))))
          (let* ((m (least-of (filter (lambda (c) (>= c n)) l))) (delta (+ delta (* (- m n) (+ h 1)))))
            (let each ((l* l) (delta delta) (bias bias) (h h) (out out))
              (cond
               ((null? l*) (next (+ m 1) (+ delta 1) bias h out))
               ((< (car l*) m) (each (cdr l*) (+ delta 1) bias h out))
               ((> (car l*) m) (each (cdr l*) delta bias h out))
               (else
                (let write ((q delta) (k base) (out out))
                  (let (t (cond ((<= k bias) 1) ((>= k (+ bias 26)) 26) (else (- k bias))))
                    (if (< q t) (each (cdr l*) 0 (adapt delta (+ h 1) (= h b)) (+ h 1) (cons (digit q) out))
                      (write (quotient (- q t) (- base t)) (+ k base) (cons (digit (+ t (remainder (- q t) (- base t)))) out))))))))))))))
(def (all-ascii? s) (andmap (lambda (c) (char<? c #\x80)) (string->list s)))
(def (schemes) (filter (lambda (s) (not (string=? s ""))) (map (lambda (s) (string-downcase (string-trim s))) (string-split (setting "service.VALID_SITE_URL_SCHEMES" "http,https") #\,))))
;; => the address, or raises a text that says what is wrong with it
(def (written s)
  (let (m (rx-find "^([A-Za-z][A-Za-z0-9+.-]*)://([^/?#]*)([^?#]*)(.*)$" s))
    (def (wrong why) (raise (string-append "parse \"" s "\": " why)))
    (when (rx-find "[\\x00-\\x1f\\x7f]" s) (wrong "net/url: invalid control character in URL"))
    (unless m (wrong "first path segment in URL cannot contain colon"))
    (with ([_ scheme place path rest] m)
      (let* ((scheme (string-downcase scheme)) (h (rx-find "^((?:[^@]*@)?)(\\[[0-9A-Fa-f:.]+\\]|[^:\\s\\[\\]\\\\^`{|}%]*)((?::[0-9]*)?)$" place)) (odd (rx-find "[\\s\\\\^`{|}]" place)))
        (unless h (wrong (if odd (string-append "invalid character \"" (car odd) "\" in host name") "invalid character in host name")))
        (when (rx-find "%(?:[^0-9A-Fa-f]|[0-9A-Fa-f][^0-9A-Fa-f]|[0-9A-Fa-f]?$)" path) (wrong "invalid URL escape"))
        (unless (member scheme (schemes)) (raise (string-append "invalid scheme \"" scheme "\", expected one of: " (joined (schemes) ", "))))
        (string-append scheme "://" (cadr h) (joined (map ascii-label (string-split (caddr h) #\.)) ".") (if (string=? (cadddr h) ":") "" (cadddr h))
          (escaped path) (escaped rest))))))
(def (escaped s)
  (call-with-output-string
   (lambda (out) (for-each (lambda (c) (if (or (char-alphabetic-ascii? c) (memv c kept)) (write-char c out) (let (b (string->utf8 (string c))) (let loop ((i 0)) (when (< i (u8vector-length b)) (display "%" out) (when (< (u8vector-ref b i) 16) (display "0" out)) (display (string-upcase (number->string (u8vector-ref b i) 16)) out) (loop (+ i 1)))))))
                           (string->list s)))))
(def kept (string->list "-_.~!$&'()*+,;=:@/?#%"))
(def (char-alphabetic-ascii? c) (or (char<=? #\a c #\z) (char<=? #\A c #\Z) (char<=? #\0 c #\9)))

;;; The file: what it offers, ((name title address) …), and what is wrong with it, (word . what belongs to it) …

(def (read-funding s)
  (with-catch
   (lambda (e)
     (if (not (yaml-error? e)) (raise e)
       (let* ((words (yaml-error-words e)) (m (rx-find "mapping key \"(.*)\" already defined" words))) (values [] [(if m ["duplicate_yaml_key" (cadr m)] ["unknown" (string-trim words)])]))))
   (lambda ()
     (let (tree (parse-tree s))
       (cond
        ((string=? (string-trim (rx-replace* "(?m)^\\s*#.*$" s "")) "") (values [] []))
        ((not (map? tree)) (values [] [["not_yaml_mapping" (if (seq? tree) "seq" (let (v (node->value tree)) (cond ((string? v) "str") ((number? v) (if (exact-integer? v) "int" "float")) ((boolean? v) "bool") (else "null"))))]]))
        (else
         (let loop ((l (append-map* (lambda (p) (let ((name (if (scalar? (car p)) (node-value (car p)) "")) (v (cdr p))) (if (and (seq? v) (provider name)) (map (lambda (v) (cons name v)) (node-value v)) [(cons name v)]))) (node-value tree))) (found []) (faults []))
           (let (fault (lambda (f) (loop (cdr l) found (cons f faults))))
             (cond
              ((null? l) (values (reverse found) (reverse faults)))
              ((>= (length found) (most)) (values (reverse found) (reverse (cons ["n_too_many_providers" (most)] faults))))
              ((not (provider (caar l))) (fault ["unknown_provider" (caar l)]))
              ((not (node-string (cdar l))) (fault ["invalid_yaml_type" (caar l)]))
              (else
               (with ([name title template pattern] (provider (caar l)))
                 (let (said (string-trim (node-string (cdar l))))
                   (if (not (rx-find pattern said)) (fault ["bad_input" name pattern])
                     (let (address (with-catch (lambda (e) (if (string? e) [e] (raise e))) (lambda () (let (a (filled template said)) (written (if (text-at a "://") a (string-append "https://" a)))))))
                       (cond ((pair? address) (fault ["parse_url" name (car address)])) ((find (lambda (f) (string=? (caddr f) address)) found) (fault ["duplicate_entry" name address]))
                             (else (loop (cdr l) (cons [name (if (string=? name "custom") address (filled title said)) address] found) faults)))))))))))))))))
(def (append-map* f l) (append-all (map f l)))

;; what is wrong, for the page of the file itself => a sentence and more of them, or #f
(def (funding-faults s)
  (let-values (((_ faults) (read-funding s)))
    (let (l (map (lambda (f) (if (string=? (car f) "n_too_many_providers") (tr-plural (cadr f) "funding.yaml_error.n_too_many_providers" (cadr f)) (apply tr (string-append "funding.yaml_error." (car f)) (cdr f)))) faults))
      (cond ((null? l) #f) ((null? (cdr l)) (cons (tr "funding.yaml_error.heading_one" (car l)) [])) (else (cons (tr "funding.yaml_error.heading_few") l))))))
;; the button beside a repository's or its owner's name. put: takes keys and values; whose: for whom it is
(def (put-funding! put repo whose)
  (let (branch (and (not (on? (hash-ref repo 'is_empty))) (row "SELECT commit_id FROM branch WHERE repo_id = ? AND name = ? AND is_deleted = 0" (hash-ref repo 'id) (text (hash-ref repo 'default_branch)))))
    (when branch
      (let* ((directory (repo-path repo)) (id (hash-ref branch 'commit_id))
             (here (remembered [directory 'funding id] (lambda () (or (ormap (cut entry-folded directory id <>) places) 'none)))))
        (when (pair? here)
          (let (bytes (and (< (or (entry-size (cdr here)) 0) 262144) (blob directory (cdr here))))
            (let-values (((found faults) (if bytes (read-funding (text-of bytes)) (values [] []))))
              (when (pair? found)
                (put 'Funding (map (lambda (f) (new-object 'RepoFundingEntry 'ProviderName (car f) 'Title (cadr f) 'Value (caddr f))) found) 'FundingHasErrors (pair? faults) 'FundingTarget whose
                  'FundingConfig (string-append (repo-link repo) "/src/branch/" (path-escape-segments (text (hash-ref repo 'default_branch))) "/" (car here)))))))))))
