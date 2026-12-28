;;; forges.ss: what other forges say of a repository by their APIs: GitHub (and GitBucket, which speaks the same), GitLab, Gitea and Forgejo, Gogs
;;; (services/migrations/github.go, gitbucket.go, gitlab.go, gitea_downloader.go, gogs.go). Each answer becomes the same few tables, whoever gave it.
;;; OneDev, Codebase, Pagure and Bitbucket have modules of their own, which ask by what is here (see "Dialects").
;;; A SECURITY BOUNDARY: the address is one that somebody here named, so remotes.ss is asked again for every question and every redirect; name, password
;;; and token go to that host only; answers are limited in size and depth, and nothing in them is trusted: numbers, names of branches and commits
;;; are looked at here, texts lose their NULs. brought.ss writes the rows.
(import "../text/lists" :std/error :std/io :std/string/misc :std/encoding/base64 (only-in :std/net/ssl default-client-ssl-context insecure-client-ssl-context) (only-in :std/encoding/json string->json JSONReadOptions)
        "../text/patterns" "../template/value" "settings" "helpers" "git" (only-in "web" log-line) (only-in "api" time-from) (only-in "hook-sender" why ask-by make-rules header-in read-by-parts parts-of) "mirror-rows" "remotes")
(export #t)

;; id: the number tables have for it; words: what the page writes before the token
(def kinds* '((2 . "GitHub") (4 . "GitLab") (9 . "Forgejo") (3 . "Gitea") (5 . "Gogs") (6 . "OneDev") (7 . "GitBucket") (8 . "Codebase") (10 . "Pagure") (11 . "BitbucketDC")))
(def (kind-by-name s) (let (k (find (lambda (k) (string=? (string-downcase (cdr k)) s)) kinds*)) (and k (car k))))
(def (kind-word n) (string-downcase (cond ((assv n kinds*) => cdr) (else "Git"))))
(def (takes-token? n) (and (memv n '(2 3 4 9 11)) #t))

;; base: "https://host/folder", api: where its API begins, path: "owner/name". keys: ways to say who asks, each a list of headers; left: for each how many
;; questions it has, and until when, or #f. until: (lambda () …): stop? project: GitLab's number for it; a dialect's: a table of what it has to remember
(defstruct forge (kind base api path keys left doer until project) final: #t)
(defstruct fault-of-forge (status words) final: #t)

;;; What an answer has

(def (nothing? v) (or (eq? v (void)) (eq? v 'null)))
(def (at j . keys) (let loop ((j j) (keys keys)) (cond ((nothing? j) #f) ((null? keys) j) ((hash-table? j) (loop (hash-get j (car keys)) (cdr keys))) (else #f))))
(def (clean s) (if (string-index s #\nul) (text-subst s "\x0;" "") s))
(def (word j . keys) (let (v (apply at j keys)) (if (string? v) (clean v) "")))
(def (cut-at s n) (if (> (string-length s) n) (substring s 0 n) s))
(def (brief j . keys) (cut-at (apply word j keys) 255)) ; no name in the tables is longer
(def (count* j . keys) (let (v (apply at j keys)) (if (and (exact-integer? v) (<= 0 v 4000000000000000000)) v 0)))
(def (yes? j . keys) (eq? #t (apply at j keys)))
(def (many v) (if (list? v) (filter hash-table? v) []))
;; => seconds, or #f; Go's empty time is none
(def (time-in j . keys) (time-said (apply word j keys)))
(def (time-said s) (let* ((s (if (rx-find "[+-][0-9]{4}$" s) (string-append (substring s 0 (- (string-length s) 2)) ":" (substring s (- (string-length s) 2) (string-length s))) s)) (t (time-from s))) (and t (> (car t) 0) (car t))))
(def (sha-in j . keys) (let (s (apply word j keys)) (if (rx-find "^([0-9a-f]{40}|[0-9a-f]{64})$" s) s "")))
;; a name git takes, and no more than one: else ""
(def (ref-in j . keys) (let (s (apply word j keys)) (if (good-name? s) s "")))
(def (good-name? s) (and (< 0 (string-length s) 256) (not (rx-find "[\\x00-\\x20\\x7f\\\\~^:?*\\[]|^[/.-]|/\\.|\\.lock$|\\.lock/|\\.\\.|//|@\\{|[/.]$|^@$" s))))

;;; Asking

(def most-of-a-page 33554432)
(def (seconds-to-ask) 60)
(def (tls) (if (setting-on? "migrations.SKIP_TLS_VERIFY" #f) (insecure-client-ssl-context) (default-client-ssl-context)))
(def (whole-setting key usual) (let (n (string->number (setting key ""))) (if (and (fixnum? n) (>= n 0)) n usual)))
(def ((where-allowed doer) url)
  (let ((where (or (parts-of url) (no-address! 'url url))) (scheme (string-downcase (car (string-split url #\:)))))
    (allowed-remote! (make-remote scheme #f #f (if (string-index (car where) #\:) (string-append "[" (car where) "]") (car where)) (cdr where) "/") doer #f)))
;; reading JSON needs a stack as deep as it is nested, and "{}," a hundred times the room it takes here
(def (too-deep? (b : :u8vector))
  (let (end (u8vector-length b))
    (let loop ((i 0) (depth 0) (in-text? #f) (parts 0))
      (if (or (>= i end) (> parts 1000000)) (< i end)
        (let (c (u8vector-ref b i))
          (cond (in-text? (cond ((= c 92) (loop (+ i 2) depth #t parts)) ((= c 34) (loop (+ i 1) depth #f parts)) (else (loop (+ i 1) depth #t parts))))
                ((= c 34) (loop (+ i 1) depth #t parts)) ((or (= c 91) (= c 123)) (or (> depth 60) (loop (+ i 1) (+ depth 1) #f (+ parts 1)))) ((or (= c 93) (= c 125)) (loop (+ i 1) (- depth 1) #f parts)) (else (loop (+ i 1) depth #f (if (= c 44) (+ parts 1) parts)))))))))
(def (whole-answer status reader length)
  (let (parts [])
    (read-by-parts reader length most-of-a-page (lambda (b start end) (set! parts (cons (subu8vector b start end) parts))))
    (u8vector-concatenate (reverse parts))))
(def (parsed-answer b)
  (if (too-deep? b) (raise (make-fault-of-forge 0 "The other server's answer is nested too deep, or has too many parts"))
    (with-catch (lambda (_) (raise (make-fault-of-forge 0 "The other server's answer can't be read"))) (lambda () (string->json (text-of b) (JSONReadOptions object-as-hash: #t))))))
(def (address-of f path . query)
  (string-append (forge-api f) path (let loop ((l query) (sep "?")) (if (null? l) "" (string-append sep (car l) "=" (query-escape (if (number? (cadr l)) (number->string (cadr l)) (cadr l))) (loop (cddr l) "&"))))))
(def (pause! f seconds) (let loop ((n seconds)) (cond (((forge-until f)) (error "canceled")) ((> n 0) (thread-sleep! (min n 2)) (loop (- n 2))))))
;; the token with the most questions left; waits when all are used up. => its number
(def (ready-key! f)
  (let* ((left (forge-left f)) (now (current-seconds)) (of (lambda (i) (let (l (vector-ref left i)) (if (or (not l) (> now (cdr l))) 1000000000 (car l))))))
    (let (best (let loop ((i 1) (best 0)) (if (< i (vector-length left)) (loop (+ i 1) (if (> (of i) (of best)) i best)) best)))
      (if (> (of best) 0) best
        (let (soonest (least-of (map cdr (filter identity (vector->list left)))))
          (when (> (- soonest now) 7500) (raise (make-fault-of-forge 429 "The other server takes no more questions for hours: its limit is reached")))
          (pause! f (+ 1 (max 0 (- soonest now)))) (ready-key! f))))))
(def (keep-left! f i headers)
  (let ((n (string->number (or (header-in headers "X-RateLimit-Remaining") ""))) (until (string->number (or (header-in headers "X-RateLimit-Reset") ""))))
    (vector-set! (forge-left f) i (and (exact-integer? n) (exact-integer? until) (< until 100000000000) (cons n until)))))
;; asks as often as [migrations] MAX_ATTEMPTS says. rules: what to do with the answer. => its headers and what was made of it
(def (ask-forge f url take accept (seconds (seconds-to-ask)))
  (let ((rules (make-rules (where-allowed (forge-doer f)) take (tls))) (most (max 1 (whole-setting "migrations.MAX_ATTEMPTS" 3))) (between (whole-setting "migrations.RETRY_BACKOFF" 3)))
    (let loop ((n 1) (waits 0))
      (when ((forge-until f)) (error "canceled"))
      (let* ((i (ready-key! f))
             (r (with-catch (lambda (e) (when (fault-of-address? e) (raise e)) (when (or (>= n most) ((forge-until f))) (raise (make-fault-of-forge 0 (string-append "GET " (bare-url url) ": " (why e))))) #f)
                  (lambda () (let-values (((status headers made) (ask-by rules url (cons* '("User-Agent" . "Forgerbil") (cons "Accept" accept) (vector-ref (forge-keys f) i)) seconds (forge-until f)))) [status headers made])))))
        (cond
         ((not r) (pause! f between) (loop (+ n 1) waits))
         (else
          (with ([status headers made] r)
            (keep-left! f i headers)
            (let (later (string->number (or (header-in headers "Retry-After") "")))
              (cond
               ((<= 200 status 299) (values headers made))
               ;; its limit is reached: not a failure, only later
               ((and (memv status '(403 429)) (< waits 20) (or (let (l (vector-ref (forge-left f) i)) (and l (zero? (car l)))) (and (exact-integer? later) (<= 0 later 7500)))) (when (exact-integer? later) (pause! f (min 7500 (+ later 1)))) (loop n (+ waits 1)))
               ((and (or (>= status 500) (eqv? status 429)) (< n most)) (pause! f between) (loop (+ n 1) waits))
               (else (raise (make-fault-of-forge status (failure-words url status made)))))))))))))
(def (bare-url url) (car (string-split (string-append (without-persons url) "?") #\?)))
(def (failure-words url status made)
  (let* ((j (and (u8vector? made) (with-catch false (lambda () (parsed-answer made))))) (says (if (hash-table? j) (let (m (word j "message")) (if (string=? m "") (word j "error") m)) "")))
    (string-append (if (eqv? status 401) "Authentication failed: " "") "GET " (bare-url url) ": " (number->string status) (if (string=? says "") "" (string-append " " (ellipsis says 300))))))
(def list-so-far (make-parameter #f))       ; a vector with the bytes read for the list that is being kept whole, or #f
(def (get* f url)
  (let-values (((headers b) (ask-forge f url whole-answer "application/json")))
    (let (so-far (list-so-far)) (when so-far (vector-set! so-far 0 (+ (vector-ref so-far 0) (u8vector-length b))) (when (> (vector-ref so-far 0) 67108864) (too-long! url))))
    (values headers (parsed-answer b))))
(def (too-long! url) (raise (make-fault-of-forge 0 (string-append "The other server's list is too long: " (bare-url url)))))
(def (get f path . query) (let-values (((_ j) (get* f (apply address-of f path query)))) j))
;; the same, but #f when there is no such thing there
(def (get? f path . query) (with-catch (lambda (e) (if (and (fault-of-forge? e) (memv (fault-of-forge-status e) '(403 404 405 410 501))) #f (raise e))) (lambda () (apply get f path query))))

;; page by page until none is left; use gets a list of each. How a service tells that there are more differs: GitHub by the header Link, GitLab by
;; X-Next-Page, the others not at all: a page that isn't full is the last. A page that begins as the one before means: it has no pages
(def (each-page f size use path . query)
  (let loop ((page 1) (more []) (before #f))
    (let-values (((headers j) (get* f (apply address-of f path (append query (if (null? more) ["page" page] more))))))
      (let* ((l (many j)) (first (and (pair? l) (or (at (car l) "id") (at (car l) "number")))) (again? (and first (equal? first before))) (link (header-in headers "Link")) (next (header-in headers "X-Next-Page")))
        (unless again?
          (use l)
          (cond
           ((> page 20000) (too-long! (address-of f path)))
           ((and link (rx-find "[?&](page|after)=([^&>;]+)[^>;]*>; *rel=\"next\"" link)) => (lambda (m) (loop (+ page 1) (if (string=? (cadr m) "page") [] ["after" (decoded (caddr m))]) first)))
           (next (unless (string=? (string-trim next) "") (loop (+ page 1) [] first)))
           (link (void)) ; Forgejo and GitHub leave it out only when there is one page
           ((>= (length l) size) (loop (+ page 1) [] first))
           (else (void))))))))
;; the whole list at once: 64 MB and 200,000 things at most
(def (all-pages f size path . query)
  (let ((out []) (n 0))
    (parameterize ((list-so-far (vector 0))) (apply each-page f size (lambda (l) (set! out (cons l out)) (set! n (+ n (length l))) (when (> n 200000) (too-long! (address-of f path)))) path query))
    (append-all (reverse out))))

;; a file that belongs to a release, written where take-part! puts it. fill: (lambda (reader length) …)
(def (get-file f url fill) (let-values (((_ made) (ask-forge f url (lambda (status reader length) (if (= status 200) (fill reader length) (whole-answer status reader length))) "application/octet-stream" (max 600 (seconds-for "MIGRATE" 600))))) made))
(def (get-picture f url) (let-values (((_ made) (ask-forge f url whole-answer "image/*"))) made))

;;; Opening one. r: the address of the repository, its name and password in it

(def (split-path p) (filter (lambda (s) (not (string=? s ""))) (string-split p #\/)))
;; the folders of an address that can be a repository's; else raises
(def (address-parts r (kind #f))
  (cond ((dialect-for kind) => (lambda (d) ((hash-ref d 'place) r)))
        (else (let (parts (folders-in r)) (when (< (length parts) 2) (no-address! 'url (remote->url r #f))) parts))))
(def (folders-in r)
  (unless (member (remote-scheme r) '("http" "https")) (no-address! 'protocol (remote-host r)))
  (let (parts (split-path (rx-replace "\\.git/?$" (car (string-split (string-append (remote-path r) "?") #\?)) "")))
    (when (or (null? parts) (ormap (lambda (p) (rx-find "%|^\\.\\.?$" p)) parts)) (no-address! 'url (remote->url r #f)))
    parts))
(def (origin r) (string-append (remote-scheme r) "://" (remote-host r) (if (remote-port r) (string-append ":" (number->string (remote-port r))) "")))
(def (basic r) (let (user (or (remote-user r) "")) (if (string=? user "") [] [(cons "Authorization" (string-append "Basic " (base64-encode (string->utf8 (string-append user ":" (or (remote-password r) ""))))))])))
(def (no-breaks! keys start) (when (ormap (lambda (l) (ormap (lambda (h) (rx-find "[[:cntrl:]]" (cdr h))) l)) keys) (no-address! 'url start)))
(def (open-forge kind r token doer until) (if (dialect-for kind) (open-dialect kind r token doer until) (open-usual kind r token doer until)))
(def (open-usual kind r token doer until)
  (using (r :- remote)
    (let* ((parts (address-parts r)) (host (if (string=? r.host "www.github.com") "github.com" r.host)) (n (length parts)))
      (let* ((start (string-append r.scheme "://" host (if r.port (string-append ":" (number->string r.port)) ""))) (folder (list-head* parts (- n 2))) (folder (if (and (eqv? kind 7) (pair? folder) (string=? (last folder) "git")) (list-head* folder (- (length folder) 1)) folder))
             (path (joined (map path-escape (list-tail parts (- n 2))) "/")) (base (if (eqv? kind 4) start (string-append start (string-concatenate (map (lambda (p) (string-append "/" (path-escape p))) folder)))))
             (tokens (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split token #\,)))) (keys (cond ((null? tokens) [(basic r)]) ((memv kind '(2 7)) (map (lambda (t) [(cons "Authorization" (string-append "Bearer " t))]) tokens)) ((eqv? kind 4) [[(cons "Authorization" (string-append "Bearer " (string-trim token)))]]) (else [[(cons "Authorization" (string-append "token " (string-trim token)))]])))
             (api (case kind ((2) (if (string=? base "https://github.com") "https://api.github.com/" (string-append base "/api/v3/"))) ((7) (string-append base "/api/v3/")) ((4) (string-append base "/api/v4/")) (else (string-append base "/api/v1/"))))
             (f (make-forge kind base api path (list->vector keys) (make-vector (length keys) #f) doer until #f)))
        (no-breaks! keys start)
        (if (eqv? kind 4) (open-gitlab f start parts r (null? tokens)) f)))))
(def (list-head* l n) (if (<= n 0) [] (cons (car l) (list-head* (cdr l) (- n 1)))))
;; its own folder and a project's groups look alike: the first address with an API is it
(def (open-gitlab f start parts r password?)
  (let loop ((base start) (parts parts))
    (when (< (length parts) 2) (raise (make-fault-of-forge 404 (string-append "There is no GitLab at " start))))
    (let ((g (make-forge 4 base (string-append base "/api/v4/") (joined parts "/") (forge-keys f) (forge-left f) (forge-doer f) (forge-until f) #f)) (deeper (lambda () (loop (string-append base "/" (path-escape (car parts))) (cdr parts)))))
      (if (with-catch (lambda (e) (cond ((and (fault-of-forge? e) (eqv? 401 (fault-of-forge-status e))) #t) ((fault-of-forge? e) #f) ((fault-of-address? e) (raise e)) ((< (length parts) 3) (raise e)) (else #f)))
            (lambda () (hash-table? (get g "version"))))
        (begin
          (when (and password? (remote-password r) (not (string=? (remote-password r) ""))) (vector-set! (forge-keys g) 0 (gitlab-session g r)))
          (let (p (get g (string-append "projects/" (query-escape (joined parts "/"))))) (set! (forge-project g) (count* p "id")) g))
        (deeper)))))
;; GitLab's API takes no password: one gets a token for it
(def (gitlab-session f r)
  (let-values (((status _ b) (ask-by (make-rules (where-allowed (forge-doer f)) whole-answer (tls)) (string-append (forge-base f) "/oauth/token") '(("Content-Type" . "application/x-www-form-urlencoded") ("User-Agent" . "Forgerbil") ("Accept" . "application/json")) (seconds-to-ask) (forge-until f)
                                "POST" (string->utf8 (string-append "grant_type=password&username=" (query-escape (remote-user r)) "&password=" (query-escape (remote-password r)))))))
    (let (t (if (= status 200) (word (parsed-answer b) "access_token") ""))
      (when (or (string=? t "") (rx-find "[[:cntrl:]]" t)) (raise (make-fault-of-forge 401 "Authentication failed: GitLab doesn't take this name and password; use a token.")))
      [(cons "Authorization" (string-append "Bearer " t))])))

(def (under? url base) (string-prefix? (string-append base "/") url))
(def (repos f . more) (string-append "repos/" (forge-path f) (string-concatenate (map (lambda (m) (if (number? m) (number->string m) m)) more))))
(def (project f . more) (string-append "projects/" (number->string (forge-project f)) (string-concatenate (map (lambda (m) (if (number? m) (number->string m) m)) more))))
(def (github? f) (and (memv (forge-kind f) '(2 7)) #t)) (def (gitlab? f) (eqv? 4 (forge-kind f))) (def (gitea? f) (and (memv (forge-kind f) '(3 9)) #t)) (def (gogs? f) (eqv? 5 (forge-kind f)))
;; how many at a time
(def page-sizes (make-hash-table))
(def (size-of f)
  (case (forge-kind f) ((2 4) 100) ((7) 10) ((5) 10)
    (else (or (hash-ref page-sizes (forge-api f) #f)
              (let (n (let (j (get? f "settings/api")) (count* (or j (hash)) "max_response_items"))) (let (n (if (<= 1 n 1000) n 10)) (when (> (hash-length page-sizes) 1000) (hash-clear! page-sizes)) (hash-put! page-sizes (forge-api f) n) n))))))
(def (per f) (if (or (github? f) (gitlab? f)) "per_page" "limit"))

;;; The repository

;; => a table: clone (where git finds it, or #f: at the address given) description website topics picture
(def (forge-info f) (if (dialect-of f) (told-by f 'info) (usual-info f)))
(def (usual-info f)
  (let* ((j (if (gitlab? f) (get f (project f)) (get f (repos f)))) (clone (word j (if (gitlab? f) "http_url_to_repo" "clone_url"))))
    (hash (clone (and (under? clone (forge-base f)) (parse-remote clone))) (description (word j "description")) (website (word j (if (github? f) "homepage" "website")))
          (topics (cond ((or (github? f) (gitlab? f)) (let (l (at j "topics")) (if (list? l) (map clean (filter string? l)) []))) ((gitea? f) (let* ((t (get? f (repos f "/topics"))) (l (and t (at t "topics")))) (if (list? l) (map clean (filter string? l)) []))) (else [])))
          (picture (cond ((gogs? f) (string-append (forge-base f) "/repo-avatars/" (number->string (count* j "id")))) ((github? f) "") (else (word j "avatar_url")))))))

(def (forge-milestones f) (if (dialect-of f) (told-by f 'milestones) (usual-milestones f)))
(def (usual-milestones f)
  (map (lambda (m)
         (let* ((closed (or (time-in m "closed_at") (and (gitlab? f) (string=? (word m "state") "closed") (time-in m "updated_at")))) (created (time-in m "created_at")) (updated (time-in m "updated_at")))
           (hash (title (brief m "title")) (content (word m "description")) (closed? (string=? (word m "state") "closed")) (closed closed) (created (or created (and (gitea? f) closed))) (updated (or updated (and (gitea? f) closed)))
                 (deadline (if (gitlab? f) (day-seconds (word m "due_date")) (time-in m "due_on"))))))
       (cond ((gitlab? f) (all-pages f 100 (project f "/milestones") "state" "all" "per_page" 100)) ((gogs? f) (many (get f (repos f "/milestones")))) (else (all-pages f (size-of f) (repos f "/milestones") "state" "all" (per f) (size-of f))))))
(def (scoped s) (let (i (text-at s "::")) (if i (string-append (substring s 0 i) "/" (substring s (+ i 2) (string-length s))) s))) ; GitLab's "group::name"
(def (forge-labels f) (if (dialect-of f) (told-by f 'labels) (usual-labels f)))
(def (usual-labels f)
  (map (lambda (l) (let (name (brief l "name")) (hash (name (if (gitlab? f) (scoped name) name)) (colour (word l "color")) (description (brief l "description")) (exclusive? (if (gitlab? f) (and (text-at name "::") #t) (yes? l "exclusive"))))))
       (cond ((gitlab? f) (all-pages f 100 (project f "/labels") "per_page" 100)) ((gogs? f) (many (get f (repos f "/labels")))) (else (all-pages f (size-of f) (repos f "/labels") (per f) (size-of f))))))
(def (label-names f i) (let (l (at i "labels")) (cond ((not (list? l)) []) ((gitlab? f) (map (lambda (s) (cut-at (scoped (clean s)) 255)) (filter string? l))) (else (map (cut brief <> "name") (many l))))))

;; files: tables with name count created url, and own?: is it there, or somewhere else, so that only its address is kept
(def (forge-releases f)
  (cond
   ((or (gogs? f) (dialect-of f)) [])
   ((gitlab? f)
    (map (lambda (r) (hash (tag (ref-in r "tag_name")) (target (sha-in r "commit" "id")) (title (brief r "name")) (content (word r "description")) (draft? #f) (early? #f) (no-archives? #f) (created (time-in r "created_at")) (person (person-in r "author"))
                           (files (map (lambda (a) (let (url (word a "url")) (hash (name (brief a "name")) (count 0) (size #f) (created #f) (url url) (own? (under? url (forge-base f)))))) (many (at r "assets" "links"))))))
         (all-pages f 100 (project f "/releases") "per_page" 100)))
   (else
    (map (lambda (r)
           (let (target (word r "target_commitish"))
             (hash (tag (ref-in r "tag_name")) (target (let (t (if (string-prefix? "refs/heads/" target) (substring target 11 (string-length target)) target)) (if (good-name? t) t ""))) (title (brief r "name")) (content (word r "body")) (draft? (yes? r "draft")) (early? (yes? r "prerelease")) (no-archives? (yes? r "hide_archive_links"))
                   (created (or (time-in r "created_at") (time-in r "published_at"))) (person (person-in r "author"))
                   (files (map (lambda (a)
                                 (let* ((there (word a "browser_download_url")) (own? (or (github? f) (under? there (forge-base f)))))
                                   (hash (name (brief a "name")) (count (count* a "download_count")) (size (let (n (at a "size")) (and (exact-integer? n) (>= n 0) n))) (created (or (time-in a "created_at") (time-in a "updated_at"))) (own? own?)
                                         (url (if (github? f) (address-of f (repos f "/releases/assets/" (count* a "id"))) there)))))
                               (many (at r "assets")))))))
         (all-pages f (size-of f) (repos f "/releases") (per f) (size-of f))))))

;;; Who: (id . name)

(def (person-in j key)
  (let (p (at j key)) (if (hash-table? p) (cons (count* p "id") (cut-at (let (n (word p "login")) (if (string=? n "") (word p "username") n)) 255)) (cons 0 ""))))
(def (reactions-at f path)                  ; => ((name id . who) …), each once
  (let* ((l (if (gitlab? f) (all-pages f 100 path "per_page" 100) (if (gitea? f) (many (or (get? f path) [])) (all-pages f 100 path "per_page" 100)))) (seen (make-hash-table)))
    (filter-map (lambda (r) (let (x (cons (brief r (if (gitlab? f) "name" "content")) (person-in r "user"))) (and (not (string=? (car x) "")) (not (hash-ref seen (cons (car x) (cadr* x)) #f)) (begin (hash-put! seen (cons (car x) (cadr* x)) #t) x)))) l)))
(def (cadr* x) (car (cdr x)))
(def (reactions-of f j path)
  (cond ((memv (forge-kind f) '(5 7)) []) ((eqv? 2 (forge-kind f)) (if (eqv? 0 (at j "reactions" "total_count")) [] (reactions-at f path))) (else (with-catch (lambda (e) (if (fault-of-forge? e) (begin (log-line "error: what people think of something can't be read: " (fault-of-forge-words e)) []) (raise e))) (lambda () (reactions-at f path))))))

;;; Issues

;; a table for each: number there content title … there: its number in the other forge, pull?: is it one of the merge requests, which GitLab counts by themselves
(def (forge-issue f j number there pull? path)
  (hash (number number) (there there) (pull? pull?) (title (word j "title")) (content (word j (if (gitlab? f) "description" "body"))) (milestone (brief j "milestone" "title")) (labels (label-names f j))
        (closed? (string=? (word j "state") "closed")) (locked? (if (gitlab? f) (yes? j "discussion_locked") (or (yes? j "locked") (yes? j "is_locked")))) (created (time-in j "created_at")) (updated (time-in j "updated_at"))
        (closed (or (time-in j "closed_at") (and (gogs? f) (string=? (word j "state") "closed") (time-in j "updated_at")))) (person (person-in j (if (gitlab? f) "author" "user"))) (reactions (reactions-of f j path))))
(def (forge-issues f use)
  (cond
   ((dialect-of f) (told-by f 'issues use))
   ((gitlab? f)
    (each-page f 100 (lambda (l) (use (filter-map (lambda (j) (and (not (yes? j "confidential")) (> (count* j "iid") 0) (shifted f (forge-issue f j (count* j "iid") (count* j "iid") #f (project f "/issues/" (count* j "iid") "/award_emoji"))))) l)))
               (project f "/issues") "state" "all" "sort" "desc" "order_by" "created_at" "per_page" 100))
   ((gogs? f)
    (for-each
     (lambda (state) (let loop ((page 1) (before #f)) (let* ((l (many (get f (repos f "/issues") "state" state "page" page))) (first (and (pair? l) (count* (car l) "id")))) (when (and first (not (equal? first before))) (use (plain-issues f l)) (loop (+ page 1) first)))))
     '("open" "closed")))
   ((github? f) (each-page f (size-of f) (lambda (l) (use (plain-issues f l))) (repos f "/issues") "sort" "created" "direction" "asc" "state" "all" "per_page" (size-of f)))
   (else (each-page f (size-of f) (lambda (l) (use (plain-issues f l))) (repos f "/issues") "state" "all" "type" "issues" "limit" (size-of f)))))
(def (plain-issues f l) (filter-map (lambda (j) (let (n (count* j "number")) (and (> n 0) (not (at j "pull_request")) (forge-issue f j n n #f (repos f "/issues/" n "/reactions"))))) l))

;; GitLab counts issues and merge requests each by themselves: requests come after the last issue
(def (last-issue f) (let (l (many (get f (project f "/issues") "state" "all" "sort" "desc" "order_by" "created_at" "per_page" 1))) (if (pair? l) (count* (car l) "iid") 0)))
(def shifts (make-parameter 0))             ; set for the time one repository is brought
(def (shifted f i) (hash-put! i 'content (new-numbers (hash-ref i 'content))) i)
(def (new-numbers s) (if (zero? (shifts)) s (rx-replace** "!([0-9]{1,15})" s (lambda (m) (string-append "!" (number->string (+ (shifts) (string->number (cadr m)))))))))
(def (rx-replace** p s make)
  (let loop ((from 0) (out []))
    (let (m (rx-positions p s from))
      (if (not m) (string-concatenate (reverse (cons (substring s from (string-length s)) out)))
        (loop (cdar m) (cons* (make (map (lambda (r) (and r (substring s (car r) (cdr r)))) m)) (substring s from (caar m)) out))))))

;;; Comments. kind: what sort it is in the table comment

(def (comment-in f j number path)
  (hash (issue number) (kind 0) (content (word j "body")) (created (time-in j "created_at")) (updated (time-in j "updated_at")) (person (person-in j "user")) (from "") (to "") (reactions (if path (reactions-of f j path) []))))
(def (all-at-once? f) (eqv? 2 (forge-kind f))) ; GitHub gives all comments of a repository, page by page
(def (forge-all-comments f use issues? pulls?)
  (each-page f 100
    (lambda (l)
      (use (filter-map (lambda (j) (let* ((there (word j "html_url")) (m (rx-find "/([0-9]{1,15})$" (word j "issue_url")))) (and m (or issues? (text-at there "/pull/")) (or pulls? (not (text-at there "/pull/"))) (comment-in f j (string->number (cadr m)) (repos f "/issues/comments/" (count* j "id") "/reactions"))))) l)))
    (repos f "/issues/comments") "sort" "created" "direction" "asc" "per_page" 100))
(def (forge-comments f i)
  (let ((there (hash-ref i 'there)) (number (hash-ref i 'number)))
    (cond
     ((dialect-of f) (told-by f 'comments i))
     ((gitlab? f)
      (let (path (project f (if (hash-ref i 'pull?) "/merge_requests/" "/issues/") there))
        (append (append-all (map (lambda (d) (filter-map (cut note-in f <> number) (many (at d "notes")))) (all-pages f 100 (string-append path "/discussions") "per_page" 100)))
                (filter-map (cut event-in <> number) (all-pages f 100 (string-append path "/resource_state_events") "per_page" 100)))))
     ((gogs? f) (map (cut comment-in f <> number #f) (filter (lambda (j) (and (not (string=? (word j "body") "")) (at j "user"))) (many (get f (repos f "/issues/" there "/comments"))))))
     (else (map (lambda (j) (comment-in f j number (repos f "/issues/comments/" (count* j "id") "/reactions"))) (all-pages f (size-of f) (repos f "/issues/" there "/comments") (per f) (size-of f)))))))
(def (note-in f j number)
  (and (not (yes? j "internal")) (not (yes? j "confidential"))
       (let* ((c (hash (issue number) (kind 0) (content (new-numbers (word j "body"))) (created (time-in j "created_at")) (updated #f) (person (person-in j "author")) (from "") (to "") (reactions []))) (body (word j "body")))
         (when (yes? j "system")
           (cond ((rx-find "^changed target branch from `([^`]*)` to `([^`]*)`$" body) => (lambda (m) (hash-put! c 'kind 25) (hash-put! c 'content "") (hash-put! c 'from (cut-at (cadr m) 255)) (hash-put! c 'to (cut-at (caddr m) 255))))
                 ((string-prefix? "enabled an automatic merge" body) (hash-put! c 'kind 34) (hash-put! c 'content "")) ((string=? "canceled the automatic merge" body) (hash-put! c 'kind 35) (hash-put! c 'content ""))))
         c)))
(def (event-in j number)
  (let (kind (assoc (word j "state") '(("closed" . 2) ("merged" . 28) ("reopened" . 1))))
    (and kind (hash (issue number) (kind (cdr kind)) (content "") (created (time-in j "created_at")) (updated #f) (person (let (p (person-in j "user")) (if (string=? (cdr p) "") (cons -1 "Ghost") p))) (from "") (to "") (reactions [])))))

;;; Pull requests: an issue's table with more

(def (with-more i . more) (let loop ((l more)) (if (null? l) i (begin (hash-put! i (car l) (cadr l)) (loop (cddr l))))))
(def (forge-pulls f use)
  (cond
   ((gogs? f) (void))
   ((dialect-of f) (told-by f 'pulls use))
   ((gitlab? f)
    (each-page f 100
      (lambda (l) (use (filter-map (lambda (short) (let (there (count* short "iid")) (and (> there 0) (request-in f (get f (project f "/merge_requests/" there)) there)))) l)))
      (project f "/merge_requests") "state" "all" "view" "simple" "per_page" 100))
   (else
    (apply each-page f (size-of f) (lambda (l) (use (filter-map (lambda (j) (let (n (count* j "number")) (and (> n 0) (pull-in f j n)))) l))) (repos f "/pulls") "state" "all" (per f) (size-of f) (if (github? f) ["sort" "created" "direction" "asc"] [])))))
(def (pull-in f j n)
  (let* ((i (forge-issue f j n n #t (repos f "/issues/" n "/reactions"))) (merged-at (time-in j "merged_at")) (merged? (if (github? f) (and merged-at #t) (yes? j "merged"))) (own (lambda (k) (cons (count* j k "repo" "id") (word j k "repo" "full_name")))) (head (own "head")))
    (with-more i 'closed (or (hash-ref i 'closed) (and merged? merged-at)) 'draft? (and (github? f) (yes? j "draft")) 'merged? merged? 'merged-at merged-at 'merged-as (sha-in j "merge_commit_sha") 'locked? (or (hash-ref i 'locked?) (string? (at j "active_lock_reason")))
      'fork? (not (equal? head (own "base"))) 'head-owner (let (o (word j "head" "repo" "owner" "login")) (if (string=? o "") (word j "head" "user" "login") o)) 'head (ref-in j "head" "ref") 'head-id (sha-in j "head" "sha") 'base (ref-in j "base" "ref") 'base-id (sha-in j "base" "sha") 'flow (if (eqv? 1 (at j "flow")) 1 0))))
(def (request-in f j there)
  (let* ((n (+ (shifts) there)) (i (shifted f (forge-issue f j n there #t (project f "/merge_requests/" there "/award_emoji")))) (merged? (string=? (word j "state") "merged")) (updated (time-in j "updated_at")) (id (sha-in j "merge_commit_sha")))
    (with-more i 'closed? (or merged? (hash-ref i 'closed?)) 'closed (or (hash-ref i 'closed) (and merged? updated)) 'locked? (or (hash-ref i 'locked?) (string=? (word j "state") "locked")) 'draft? (yes? j "draft") 'merged? merged? 'merged-at (or (time-in j "merged_at") (and merged? updated))
      'merged-as (if (string=? id "") (sha-in j "squash_commit_sha") id) 'fork? (not (equal? (at j "source_project_id") (at j "target_project_id"))) 'head-owner (cdr (hash-ref i 'person)) 'head (ref-in j "source_branch") 'head-id (sha-in j "sha") 'base (ref-in j "target_branch") 'base-id (sha-in j "diff_refs" "base_sha") 'flow 0)))

;;; Reviews. kind: 1 approved, 2 only said something, 3 wants changes, 4 was asked for one. remarks: tables with path hunk line commit content created updated person

(def (forge-reviews f i)
  (let ((there (hash-ref i 'there)) (number (hash-ref i 'number)))
    (def (review kind person content created official? remarks) (hash (issue number) (kind kind) (person person) (content content) (created created) (official? official?) (remarks remarks)))
    (case (forge-kind f)
      ((2)
       (let* ((remarks (many (all-pages f 100 (repos f "/pulls/" there "/comments") "per_page" 100))) (of (lambda (id) (map (cut remark-in f <> #f) (filter (lambda (r) (equal? id (at r "pull_request_review_id"))) remarks)))))
         (append (filter-map (lambda (r) (let (kind (review-kind (word r "state"))) (and kind (review kind (person-in r "user") (word r "body") (time-in r "submitted_at") #f (of (at r "id")))))) (all-pages f 100 (repos f "/pulls/" there "/reviews") "per_page" 100))
                 (map (lambda (u) (review 4 (cons (count* u "id") (brief u "login")) "" #f #f [])) (many (at (get f (repos f "/pulls/" there "/requested_reviewers")) "users"))))))
      ((3 9)
       (filter-map
        (lambda (r)
          (let (kind (review-kind (word r "state")))
            (and kind (at r "user")   ; none: a team was asked, and which one here would it be
                 (review kind (person-in r "user") (word r "body") (time-in r "submitted_at") (yes? r "official") (if (eqv? 0 (at r "comments_count")) [] (map (cut remark-in f <> #t) (many (or (get? f (repos f "/pulls/" there "/reviews/" (count* r "id") "/comments")) []))))))))
        (all-pages f (size-of f) (repos f "/pulls/" there "/reviews") "limit" (size-of f))))
      ((4)
       (let (j (get? f (project f "/merge_requests/" there "/approvals")))
         (if (not j) [] (map (lambda (a) (review 1 (person-in a "user") "" (or (time-in a "approved_at") (time-in j "created_at") (time-in j "updated_at")) #f [])) (many (at j "approved_by"))))))
      (else (if (dialect-of f) (told-by f 'reviews i) [])))))
(def (review-kind s) (cond ((assoc (string-upcase s) '(("APPROVED" . 1) ("COMMENTED" . 2) ("COMMENT" . 2) ("CHANGES_REQUESTED" . 3) ("REQUEST_CHANGES" . 3) ("REQUEST_REVIEW" . 4) ("DISMISSED" . 2))) => cdr) (else #f))) ; one still being written is its writer's
(def (remark-in f j lines?)
  (let ((hunk (word j "diff_hunk")) (new (count* j "position")) (old (count* j "original_position")))
    (hash (path (word j "path")) (hunk hunk) (line (cond ((not lines?) (last-line hunk)) ((> old 0) (- old)) (else new))) (commit (sha-in j "commit_id")) (content (word j "body")) (created (time-in j "created_at")) (updated (time-in j "updated_at")) (person (person-in j "user")))))
;; GitHub cuts the hunk off at the line that is meant. => its number, below 0 on the old side, 0: it can't be told
(def (last-line hunk)
  (let* ((lines (string-split hunk #\newline)) (m (and (pair? lines) (rx-find "^@@ -([0-9]{1,9})(?:,[0-9]+)? \\+([0-9]{1,9})(?:,[0-9]+)? @@" (car lines)))))
    (if (not m) 0
      (let loop ((l (cdr lines)) (old (string->number (cadr m))) (new (string->number (caddr m))) (at 0))
        (if (null? l) at
          (let (c (if (string=? (car l) "") #\space (string-ref (car l) 0)))
            (case c ((#\-) (loop (cdr l) (+ old 1) new (- old))) ((#\+) (loop (cdr l) old (+ new 1) new)) ((#\\) (loop (cdr l) old new at)) (else (loop (cdr l) (+ old 1) (+ new 1) new)))))))))

;;; Dialects: forges with a module of their own. Each is a table of procedures, by name; what isn't in it that forge hasn't got.
;;;   place: a remote => [base api path], raises when that can't be a repository's address there     keys: remote token => the headers that say who asks
;;;   person: remote token => [name password] for git     info milestones labels: f => tables, as above     issues pulls: f use     comments reviews: f issue
;;; Nobody these name is ever an account here (account-of in brought.ss).

(def dialects (make-hash-table))
(def (dialect-for kind) (hash-ref dialects kind #f))
(def (dialect-of f) (dialect-for (forge-kind f)))
(def (told-by f what . args) (let (p (hash-ref (dialect-of f) what #f)) (if p (apply p f args) [])))
(def (open-dialect kind r token doer until)
  (let* ((d (dialect-for kind)) (keys [((hash-ref d 'keys) r (string-trim token))]))
    (no-breaks! keys (origin r))
    (with ([base api path] ((hash-ref d 'place) r)) (make-forge kind base api path (list->vector keys) (vector #f) doer until (make-hash-table)))))
(def (git-person kind r token) ((hash-ref (dialect-for kind) 'person) r (string-trim token)))
(def (own-person r token) [(remote-user r) (remote-password r)])

;; asked for once, then remembered
(def (once f key make) (let (known (forge-project f)) (car (or (hash-ref known key #f) (let (v [(make)]) (hash-put! known key v) v)))))
(def (path-of . parts) (string-concatenate (map (lambda (p) (if (number? p) (number->string p) p)) parts)))
;; what can be done without: => #f when it can't be had. A server that fails again and again isn't asked for such things any more
(def (if-it-can f thunk)
  (let* ((known (forge-project f)) (failed (hash-ref known 'failed 0)))
    (and (< failed 50) (with-catch (lambda (e) (if (fault-of-forge? e) (begin (hash-put! known 'failed (+ failed 1)) #f) (raise e))) thunk))))
;; the numbers of issues and pull requests are counted each by themselves in some: requests come after the last issue that was brought
(def (last-number f) (hash-ref (forge-project f) 'last 0))
(def (note-number! f n) (hash-put! (forge-project f) 'last (max n (last-number f))))

(def (a-repository f folders description topics) ; folders: where git finds it below base
  (hash (clone (and (not (ormap (cut member <> '("" "." "..")) folders)) (parse-remote (string-append (forge-base f) "/" (joined (map path-escape folders) "/"))))) (description description) (website "") (topics topics) (picture "")))
(def (a-milestone title content closed? deadline) (hash (title title) (content content) (closed? closed?) (closed (and closed? deadline)) (created #f) (updated #f) (deadline deadline)))
(def (a-label name colour description exclusive?) (hash (name (cut-at name 255)) (colour colour) (description (cut-at description 255)) (exclusive? exclusive?)))
(def (an-issue number there . more)
  (apply with-more (hash (number number) (there there) (pull? #f) (title "") (content "") (milestone "") (labels []) (closed? #f) (locked? #f) (created #f) (updated #f) (closed #f) (person '(0 . "")) (reactions [])) more))
(def (a-pull number there . more)
  (apply with-more (an-issue number there) 'pull? #t 'draft? #f 'merged? #f 'merged-at #f 'merged-as "" 'fork? #f 'head-owner "" 'head "" 'head-id "" 'base "" 'base-id "" 'flow 0 more))
(def (a-comment number person content created updated) (hash (issue number) (kind 0) (content content) (created created) (updated updated) (person person) (from "") (to "") (reactions [])))
(def (a-review number kind person content created remarks) (hash (issue number) (kind kind) (person person) (content content) (created created) (official? #f) (remarks remarks)))
