;;; helpers.ss: the functions Forgejo's templates call (modules/templates/helper.go). One that isn't here yet raises
;;; "not ported" when a page calls it.
(import :std/error :std/string/misc "../text/patterns" "../template/value" "../template/render" "settings" "locale" "db")
(export docs-link describe (rename: functions helper-functions) rfc3339 day-seconds ellipsis unported! define-helper! milliseconds since templates svg html-text path-escape path-escape-segments time-html moment-parts date-of no-time? split-all (struct-out moment) avatar-html time-since own-template current-seconds)

(def (html-text s) (safe-text ((lambda (v) (tr-html v)) s)))
(def (tr-html s)
  (html (replaced s (lambda (c) (case c ((#\&) "&amp;") ((#\<) "&lt;") ((#\>) "&gt;") ((#\") "&#34;") ((#\') "&#39;") (else #f))))))

(def (current-seconds) (inexact->exact (floor (time->seconds (current-time)))))

;; url.PathEscape
(def (path-escape v)
  (let (bytes (string->utf8 (go-text v)))
    (call-with-output-string
     (lambda (out)
       (for-each (lambda (b) (if (or (<= 48 b 57) (<= 65 b 90) (<= 97 b 122) (memv b (map char->integer (string->list "-_.~$&+=:@")))) (write-char (integer->char b) out)
                                 (begin (write-char #\% out) (display (string-upcase (pad (number->string b 16) 2 #f #t)) out))))
                 (u8vector->list bytes))))))
(def (path-escape-segments v)
  (let (s (go-text v))
    (joined (map path-escape (let loop ((i 0) (start 0) (out [])) (cond ((= i (string-length s)) (reverse (cons (substring s start i) out))) ((char=? (string-ref s i) #\/) (loop (+ i 1) (+ i 1) (cons (substring s start i) out))) (else (loop (+ i 1) start out))))) "/")))

;;; Icons

(def icons (make-hash-table-string))
(def (icon name)
  (or (hash-get icons name)
      (let* ((path (string-append (assets) "/public/assets/img/svg/" name ".svg"))
             (s (if (and (rx-find "^[A-Za-z0-9_-]+$" name) (file-exists? path)) (normal-icon (read-text path)) "")))
        (hash-put! icons name s) s)))
(def (normal-icon s)
  (let* ((s (string-trim (rx-replace* "<!--.*?-->" (rx-replace "<[?]xml.*?>" s "") ""))) (end (string-index s #\>)) (tag (substring s 0 end))
         (tag (rx-replace* "\\s+(width|height)\\s*=\\s*\"[^\"]+\"" (rx-replace* "\\s+xmlns\\s*=\\s*\"[^\"]*\"" tag "") ""))
         (tag (string-append (string-trim (rx-replace "\\s+class\\s*=\\s*\"" tag " class=\"")) " width=\"16\" height=\"16\"")))
    (string-append (if (text-at tag " class=\"") tag (string-append tag " class=\"svg\"")) (substring s end (string-length s)))))
(def (replace-first s from to) (let (i (text-at s from)) (if i (string-append (substring s 0 i) to (substring s (+ i (string-length from)) (string-length s))) s)))
(def (size-and-class size class others)
  (values (if (and (pair? others) (number? (car others)) (not (zero? (car others)))) (car others) size)
          (if (and (pair? others) (pair? (cdr others)) (not (string=? (go-text (cadr others)) ""))) (string-append (go-text (cadr others)) " " class) class)))
(def drawn (make-hash-table))                ; (name size class) => its HTML; the newest thousand or so
(def (svg name . others)
  (let (key (cons name others))
    (or (hash-get drawn key)
        (let (s (apply svg* name others)) (when (> (hash-length drawn) 1000) (set! drawn (make-hash-table))) (hash-put! drawn key s) s))))
(def (svg* name . others)
  (let-values (((size class) (size-and-class 16 "" others)))
    (let* ((s (icon (go-text name))) (n (number->string size)) (class (string-trim class))
           (s (if (= size 16) s (replace-first (replace-first s "width=\"16\"" (string-append "width=\"" n "\"")) "height=\"16\"" (string-append "height=\"" n "\"")))))
      (html (if (string=? class "") s (replace-first s "class=\"" (string-append "class=\"" class " ")))))))

(def (avatar-html src size class name)
  (html (string-append "<img loading=\"lazy\" alt=\"\" class=\"" class "\" src=\"" src "\" title=\"" (html-text (if (string=? name "") "avatar" name)) "\" width=\"" (number->string size) "\" height=\"" (number->string size) "\"/>")))

;;; Times: seconds since 1970, or a moment with its own zone (a commit's)

(defstruct moment (seconds zone) final: #t)
;; "2027-03-01" => its first second, or #f: there is no such day
(def (day-seconds s)
  (let (m (rx-find "^([0-9]{4})-([0-9]{2})-([0-9]{2})$" s))
    (and m
         (let* ((n (map string->number (cdr m))) (y (car n)) (month (cadr n)) (d (caddr n)))
           (and (<= 1 month 12) (<= 1 d 31)
                (let* ((y* (if (<= month 2) (- y 1) y)) (era (floor (/ y* 400))) (yoe (- y* (* era 400))) (doy (+ (quotient (+ (* 153 (+ month (if (> month 2) -3 9))) 2) 5) (- d 1))) (doe (+ (* yoe 365) (quotient yoe 4) (- (quotient yoe 100)) doy)) (day (+ (* era 146097) doe -719468)))
                  (let-values (((_ mm dd) (days->date day))) (and (= mm month) (= dd d) (* 86400 day)))))))))
(def (days->date z)                         ; the civil date of a day since 1970
  (let* ((z (+ z 719468)) (era (floor (/ z 146097))) (doe (- z (* era 146097)))
         (yoe (quotient (- doe (quotient doe 1460) (- (quotient doe 36524)) (quotient doe 146096)) 365)) (doy (- doe (- (+ (* 365 yoe) (quotient yoe 4)) (quotient yoe 100))))
         (mp (quotient (+ (* 5 doy) 2) 153)) (m (if (< mp 10) (+ mp 3) (- mp 9))))
    (values (+ yoe (* era 400) (if (<= m 2) 1 0)) m (+ 1 (- doy (quotient (+ (* 153 mp) 2) 5))))))
(define-number-method! 'Year (lambda (v) (let-values (((y _ __) (days->date (floor (/ (if (moment? v) (moment-seconds v) v) 86400))))) y)))
(def (two n) (pad (number->string n) 2 #f #t))
(def (moment-parts v)
  (let* ((zone (if (moment? v) (moment-zone v) "+0000")) (minutes (+ (* 60 (string->number (substring zone 1 3))) (string->number (substring zone 3 5))))
         (offset (* 60 (if (char=? (string-ref zone 0) #\-) (- minutes) minutes))) (s (+ offset (if (moment? v) (moment-seconds v) v))) (day (floor (/ s 86400))) (r (- s (* day 86400))))
    (let-values (((y m d) (days->date day)))
      (values (string-append (pad (number->string y) 4 #f #t) "-" (two m) "-" (two d)) (string-append (two (quotient r 3600)) ":" (two (quotient (remainder r 3600) 60)) ":" (two (remainder r 60)))
              (string-append (substring zone 0 3) ":" (substring zone 3 5))))))
(def (no-time? v) (or (not v) (void? v) (eqv? v 0)))
(def (rfc3339 v) (let-values (((day time zone) (moment-parts v))) (string-append day "T" time (if (string=? zone "+00:00") "Z" zone))))
(def (full-text v) (let-values (((day time zone) (moment-parts v))) (string-append day " " time " " zone)))
(def (time-since v)
  (if (no-time? v) (html "-")
    (html (string-append "<relative-time prefix=\"\" tense=\"" (if (< (current-seconds) (if (moment? v) (moment-seconds v) v)) "future" "past") "\" datetime=\"" (html-text (rfc3339 v))
                         "\" data-tooltip-content data-tooltip-interactive=\"true\">" (html-text (full-text v)) "</relative-time>"))))
(def (time-html format v)
  (if (no-time? v) (html "-")
    (let-values (((day time zone) (moment-parts v)))
      (html
       (if (equal? format "full")
         (string-append "<relative-time weekday=\"\" year=\"numeric\" format=\"datetime\" month=\"short\" day=\"numeric\" hour=\"numeric\" minute=\"numeric\" second=\"numeric\" data-tooltip-content data-tooltip-interactive=\"true\" datetime=\"" (html-text (rfc3339 v)) "\">" (html-text (full-text v)) "</relative-time>")
         (string-append "<absolute-date weekday=\"" (if (equal? format "short-with-day") "short" "") "\" year=\"numeric\" month=\"" (if (equal? format "long") "long" "short") "\" day=\"numeric\" date=\"" (html-text (rfc3339 v)) "\">" day "</absolute-date>"))))))

;; "2026-12-22" (or with a time in it) => seconds since 1970, 0 when it isn't a date
(def (date-of s)
  (let (m (rx-find "^(\\d{4})-(\\d{2})-(\\d{2})(?:T(\\d{2}):(\\d{2}):(\\d{2})Z)?$" (go-text s)))
    (if (not m) 0
      (let* ((n (map (lambda (x) (if x (string->number x) 0)) (cdr m))) (y (car n)) (mo (cadr n)) (d (caddr n)) (y (if (<= mo 2) (- y 1) y)) (era (quotient y 400)) (yoe (- y (* era 400)))
             (doy (+ (quotient (+ (* 153 (+ mo (if (> mo 2) -3 9))) 2) 5) (- d 1))) (days (+ (* era 146097) (* yoe 365) (quotient yoe 4) (- (quotient yoe 100)) doy -719468)))
        (+ (* days 86400) (* 3600 (cadddr n)) (* 60 (list-ref n 4)) (list-ref n 5))))))

;;; The utilities that are objects

(def (split-all s sep)
  (let ((n (string-length sep)))
    (let loop ((s s) (out [])) (let (i (text-at s sep)) (if i (loop (substring s (+ i n) (string-length s)) (cons (substring s 0 i) out)) (reverse (cons s out)))))))
(def (ellipsis s n) (cond ((<= n 3) "...") ((<= (string-length s) n) s) (else (string-append (substring s 0 (- n 3)) "..."))))
(def string-utils
  (new-object 'StringUtils
    'Make list 'HasPrefix (lambda (s p) (and (or (string? s) (safe? s)) (string-prefix? p (go-text s)))) 'ToString go-text
    'Contains (lambda (s p) (and (text-at s p) #t)) 'Split split-all 'Join (lambda (l sep) (if (void? l) "" (joined l sep)))
    'Cut (lambda (s sep) (let (i (text-at s sep)) (if i [(substring s 0 i) (substring s (+ i (string-length sep)) (string-length s)) #t] [s "" #f])))
    'EllipsisString ellipsis 'ToUpper string-upcase
    'RemoveAll (lambda (s . words) (joined (filter (lambda (w) (not (or (string=? w "") (member w words)))) (string-split s #\space)) " "))
    'RemoveAllPrefix (lambda (s . prefixes) (joined (filter (lambda (w) (not (or (string=? w "") (ormap (cut string-prefix? <> w) prefixes)))) (string-split s #\space)) " "))))
(def slice-utils (new-object 'SliceUtils 'Contains (lambda (l v) (and (list? l) (ormap (cut go-equal? v <>) l)))))
(def json-utils (new-object 'JsonUtils 'EncodeToString go-json))
(def date-utils
  (new-object 'DateUtils 'TimeSince time-since 'AbsoluteShort (cut time-html "short" <>) 'AbsoluteShortWithDay (cut time-html "short-with-day" <>)
    'ParseLegacy date-of 'AbsoluteLong (cut time-html "long" <>) 'FullTime (cut time-html "full" <>)))

(def (dict . pairs)
  (let (table (make-hash-table))
    (let loop ((p pairs))
      (unless (null? p)
        (if (equal? (car p) ".") (when (hash-table? (cadr p)) (hash-for-each (lambda (k v) (hash-put! table k v)) (cadr p)))
          (hash-put! table (string->symbol (car p)) (cadr p)))
        (loop (cddr p))))
    table))

;; Eval 1 "+" 2 …: * and / before + and -, those before comparisons
(def (evaluate . tokens)
  (def (level tokens operators next)
    (let-values (((v rest) (next tokens)))
      (let loop ((v v) (rest rest))
        (if (and (pair? rest) (assoc (car rest) operators)) (let-values (((w after) (next (cdr rest)))) (loop ((cdr (assoc (car rest) operators)) v w) after)) (values v rest)))))
  (def (number tokens)
    (let (t (car tokens))
      (if (equal? t "(") (let-values (((v rest) (whole (cdr tokens)))) (values v (cdr rest)))
        (values (if (string? t) (string->number t) t) (cdr tokens)))))
  (def (truth p) (lambda (a b) (if (p a b) 1 0)))
  (def (times t) (level t (list (cons "*" (lambda (a b) (if (and (exact? a) (exact? b)) (* a b) (* (exact->inexact a) (exact->inexact b))))) (cons "/" (lambda (a b) (if (and (exact-integer? a) (exact-integer? b)) (quotient a b) (if (zero? b) (if (zero? a) +nan.0 +inf.0) (/ (exact->inexact a) b)))))) number))
  (def (plus t) (level t (list (cons "+" +) (cons "-" -)) times))
  (def (whole tokens) (level tokens (list (cons "==" (truth =)) (cons "<" (truth <)) (cons "<=" (truth <=)) (cons ">" (truth >)) (cons ">=" (truth >=))) plus))
  (let-values (((v _) (whole tokens))) v))

(def (milliseconds) (inexact->exact (round (* 1000 (time->seconds (current-time))))))
(def (since start) (string-append (number->string (- (milliseconds) start)) "ms"))
(def (constant v) (lambda _ v))
;; where our manual (docs/, src/server/help.ss) has what Forgejo's pages look for in theirs: the longest beginning that fits. tools/doc/check.py looks whether each is there
(def docs-places
  '(("user/packages/" . "packages#others") ("user/packages/generic" . "packages#generic") ("user/packages/container" . "packages#container") ("user/packages/npm" . "packages#npm") ("user/packages/pypi" . "packages#pypi")
    ("user/packages/cargo" . "packages#cargo") ("user/packages/go/" . "packages#go") ("user/packages/maven" . "packages#maven") ("user/packages/composer" . "packages#composer") ("user/packages/helm" . "packages#helm") ("user/packages/nuget" . "packages#nuget")
    ("user/packages/rubygems" . "packages#rubygems") ("user/packages/debian" . "packages#debian") ("user/packages/rpm" . "packages#rpm") ("user/packages/alpine" . "packages#alpine") ("user/packages/arch" . "packages#arch")
    ("user/actions" . "actions") ("user/actions/security-pull-request" . "actions#pull-requests-from-strangers") ("admin/actions" . "runners") ("user/git-cli/agit" . "pull-requests#without-a-fork") ("user/api" . "api")
    ("user/repo-mirror" . "mirrors") ("user/repo-mirror/#pushing" . "mirrors#pushing-to-another-server") ("user/repo-mirror/#branch" . "mirrors#pushing-to-another-server") ("user/repo-mirror/#pulling" . "mirrors#pulling-from-another-server")
    ("user/protection" . "repositories#protecting-branches-and-tags") ("user/repository/funding" . "repositories#funding") ("user/repository/webhooks" . "webhooks") ("user/search/issue" . "issues#finding")
    ("user/authentication/token-scope" . "tokens#scopes") ("user/authentication/oauth2-provider" . "sign-in-provider") ("user/collaboration/profile" . "account#who-sees-you") ("user/repo-permissions" . "account#who-sees-you")))
(def (docs-link path)
  (let* ((path (if (string-prefix? "/" path) (substring path 1 (string-length path)) path))
         (best (foldl (lambda (p best) (if (and (string-prefix? (car p) path) (or (not best) (> (string-length (car p)) (string-length (car best))))) p best)) #f docs-places)))
    (if (or (string=? path "user/packages/") (not best)) (if best "/-/help/packages" "/-/help") (string-append "/-/help/" (cdr best)))))
(def functions
  (hash
   ("dict" dict) ("Eval" evaluate) ("svg" svg) ("StringUtils" (constant string-utils)) ("SliceUtils" (constant slice-utils)) ("JsonUtils" (constant json-utils)) ("DateUtils" (constant date-utils))
   ("TrustHTML" (lambda (s) (html (go-text s)))) ("HTMLEscape" (lambda (s) (if (safe? s) s (tr-html s)))) ("HTMLFormat" (lambda (f . args) (html (apply go-printf f (map (lambda (a) (if (string? a) (tr-html a) a)) args)))))
   ("PathEscape" path-escape) ("PathEscapeSegments" path-escape-segments) ("QueryEscape" (lambda (s) (make-safe 'url (query-escape s)))) ("DotEscape" (lambda (s) (joined (split-all s ".") "\x200d;.\x200d;")))
   ("URLJoin" (lambda (base . parts) (joined (cons (if (string-suffix? "/" base) (substring base 0 (- (string-length base) 1)) base) parts) "/")))
   ("EntryIcon" (lambda (e) (let ((mode (field e 'ModeName []))) (cond ((equal? mode "symlink") "file-symlink-file") ((equal? mode "tree") "file-directory-fill") ((equal? mode "commit") "file-submodule") (else "file")))))
   ("FileSize" (lambda (n) (if (number? n) (size-text n) "-"))) ("CountFmt" (lambda (n) (cond ((< n 1000) (number->string n)) ((< n 1000000) (string-append (fixed (/ n 1000) 1) "k")) (else (string-append (fixed (/ n 1000000) 1) "M")))))
   ("ShortSha" (lambda (s) (if (< (string-length s) 10) s (substring s 0 10))))
   ("AppName" app-name) ("AppSlogan" (lambda () (setting "APP_SLOGAN" ""))) ("AppDisplayName" app-display-name) ("AppSubUrl" (constant "")) ("AssetUrlPrefix" (constant "/assets")) ("AppUrl" app-url)
   ("AppVer" (constant version)) ("AppVerNoMetadata" (constant "17.0.4")) ("AssetVersion" (constant asset-version)) ("AppDomain" (lambda () (setting "server.DOMAIN" "localhost")))
   ("AppDocsURL" docs-link)
   ("AppNextDocsURL" (lambda (path) (string-append "https://forgejo.org/docs/next" (if (string-prefix? "/" path) "" "/") path)))
   ("RepoFlagsEnabled" (lambda () (setting-on? "repository.ENABLE_FLAGS" #f))) ("DefaultShowFullName" (lambda () (setting-on? "ui.DEFAULT_SHOW_FULL_NAME" #f)))
   ("ShowFooterTemplateLoadTime" (lambda () (setting-on? "other.SHOW_FOOTER_TEMPLATE_LOAD_TIME" #t))) ("LoadTimes" since) ("ShowFooterPoweredBy" (lambda () (setting-on? "other.SHOW_FOOTER_POWERED_BY" #t)))
   ("AllowedReactions" (lambda () (words-setting "ui.REACTIONS" "+1,-1,laugh,hooray,confused,heart,rocket,eyes"))) ("CustomEmojis" (lambda () (words-setting "ui.CUSTOM_EMOJIS" "git,gitea,codeberg,gitlab,github,gogs,forgejo")))
   ("MetaAuthor" (lambda () (setting "ui.meta.AUTHOR" "Forgerbil: A forge in Gerbil Scheme"))) ("MetaDescription" meta-description) ("MetaKeywords" (lambda () (setting "ui.meta.KEYWORDS" "git,forge,forgerbil")))
   ("EnableTimetracking" (lambda () (setting-on? "service.ENABLE_TIMETRACKING" #t))) ("DisableGitHooks" (lambda () (setting-on? "security.DISABLE_GIT_HOOKS" #t))) ("DisableWebhooks" (lambda () (setting-on? "security.DISABLE_WEBHOOKS" #f))) ("DisableImportLocal" (constant #t))
   ("ThemeName" (lambda (user) (let (t (field user 'Theme [])) (if (and (string? t) (not (string=? t ""))) t (setting "ui.DEFAULT_THEME" "forgejo-auto")))))
   ("NotificationSettings" (lambda () (let (n (lambda (name default) (milliseconds-setting (string-append "ui.notification." name) default))) (go-map 'MinTimeout (n "MIN_TIMEOUT" "10s") 'TimeoutStep (n "TIMEOUT_STEP" "10s") 'MaxTimeout (n "MAX_TIMEOUT" "60s") 'EventSourceUpdateTime (n "EVENT_SOURCE_UPDATE_TIME" "10s")))))
   ("MermaidMaxSourceCharacters" (lambda () (or (string->number (setting "markup.MERMAID_MAX_SOURCE_CHARACTERS" "50000")) 50000))) ("FederationEnabled" (constant #f))
   ;; the subject shown whole and escaped; no links to issues yet
   ("RenderCommitMessage" (lambda (ctx message . _) (tr-html (first-line message)))) ("RenderCommitMessageLinkSubject" commit-subject) ("RenderCommitBody" commit-body)
   ("IsMultilineCommitMessage" (lambda (m) (> (length (filter (lambda (l) (not (string=? (string-trim l) ""))) (string-split (string-trim m) #\newline))) 1)))
   ("RenderCodeBlock" (lambda (s) (html (rx-replace* "`([^`]+)`" (go-text s) "<code class=\"inline-code-block\">\\1</code>")))) ("RenderEmoji" (lambda (ctx s) (tr-html s)))
   ("SortArrow" (lambda (up down now default?) (cond ((or (string=? up "") (string=? now "")) "") ((string=? now up) (svg "octicon-triangle-up" 16)) ((string=? now down) (svg "octicon-triangle-down" 16)) (else ""))))
   ("TabSizeClass" (lambda (ec name) (let (n (and (object? ec) (field ec 'TabWidth [name]))) (if (and (fixnum? n) (<= 1 n 16)) (string-append "tab-size-" (number->string n)) "tab-size-4"))))))
(def (meta-description) (setting "ui.meta.DESCRIPTION" "Forgerbil is a self-hosted lightweight software forge. Easy to install and low maintenance, it just does the job."))
(def (first-line m) (let (i (string-index m #\newline)) (if i (substring m 0 i) m)))
(def (commit-subject ctx message link . _) (html (string-append "<a href=\"" (html-text link) "\" class=\"default-link muted\">" (html-text (first-line message)) "</a>")))
(def (commit-body ctx message . _) (let (i (string-index message #\newline)) (html (if i (html-text (string-trim (substring message i (string-length message)))) ""))))

(def (js-text s)                          ; Go's JSEscapeString
  (html (call-with-output-string
         (lambda (out)
           (string-for-each
            (lambda (c)
              (cond ((memv c '(#\\ #\' #\")) (write-char #\\ out) (write-char c out))
                    ((or (char<? c #\space) (memv c '(#\< #\> #\& #\=)) (memv (char->integer c) '(127 173 8232 8233 65279)))
                     (let (h (string-upcase (number->string (char->integer c) 16))) (display "\\u" out) (display (make-string (max 0 (- 4 (string-length h))) #\0) out) (display h out)))
                    (else (write-char c out))))
            (go-text s))))))
(hash-put! functions "JSEscape" js-text)
(hash-put! functions "MigrationIcon" (lambda (host) (if (equal? (go-text host) "github.com") "octicon-mark-github" "gitea-git")))
(def unported
  '("ExecuteTemplate" "DumpVar" "SanitizeHTML" "SanitizeHTMLStrict" "ActionIcon" "ContrastColor" "Sec2Time" "TimeSince" "TimeSinceUnix" "DateTime"
    "RenderIssueTitle" "RenderRefIssueTitle" "ReactionToEmoji" "RenderMarkdownToHtml" "RenderLabel" "RenderLabels" "RenderUser" "RenderReviewRequest" "ActionContent2Commits" "CommentMustAsDiff" "MirrorRemoteAddress" "FilenameIsImage"))
(for-each (lambda (name) (hash-put! functions name (lambda _ (error (string-append name " is not ported yet"))))) unported)

;; a module that knows more gives its own
(def (define-helper! name procedure) (hash-put! functions name procedure))
(def (unported! . names) (for-each (lambda (name) (hash-put! functions name (lambda _ (error (string-append name " is not ported yet"))))) names))

;; one's own in custom/templates/ comes before Forgejo's
(def (own-template name) (ormap (lambda (folder) (let (path (string-append folder "/templates/" name ".tmpl")) (and (file-exists? path) (read-text path)))) (list (custom-path) (assets))))
(def templates
  (make-template-set
   (lambda (name) (own-template name))
   functions))

;; how a repository's description becomes HTML: markup.ss puts it here, model.ss, which it needs, asks for it
(def describe (vector (lambda (s) (html (html-text s)))))
