;;; small-pages.ss: small addresses for programs and browsers: robots.txt, the icons, manifest.json, security.txt, go-get, the API's description
;;; as a page and as JSON, numbers for Prometheus, and /user/events, by which open pages hear of new notifications
;;; (routers/web/misc, goget.go, metrics.go, events/events.go, modules/eventsource). Files in custom/public come before ours.
(import :std/error :std/io :std/net/http/server :std/net/uri :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "model" "web" (only-in "api" api-for-page) (only-in "git" ref-name?))
(export file-age small-page go-get landing-page events-page own-public)

(def types '(("txt" . "text/plain; charset=utf-8") ("json" . "application/json") ("xml" . "text/xml; charset=utf-8") ("html" . "text/html; charset=utf-8") ("asc" . "text/plain; charset=utf-8")))
(def (regular? path) (and (file-exists? path) (eq? (file-type path) 'regular)))
(def (safe-names? names) (andmap (lambda (n) (and (not (member n '("" "." ".."))) (not (string-index n (lambda (c) (memv c '(#\nul #\/))))))) names))
;; the path of a file that who runs this server put into custom/public, or #f
(def (own-public names) (and (pair? names) (safe-names? names) (let (path (string-append (custom-path) "/public/" (string-join names "/"))) (and (regular? path) path))))
;; how long a browser may keep a file that seldom changes; 0s: it asks each time
(def (file-age) (let (n (quotient (milliseconds-setting "server.STATIC_CACHE_TIME" "6h") 1000)) (cons "Cache-Control" (if (> n 0) (string-append "private, max-age=" (number->string n)) "max-age=0, private, must-revalidate"))))
(def (sent-file path (type #f))
  (let (dot (rx-find "\\.([a-z0-9]+)$" path))
    (make-answer 200 (list (cons "Content-Type" (or type (let (t (and dot (assoc (cadr dot) types))) (if t (cdr t) "text/plain; charset=utf-8")))) (file-age) '("X-Content-Type-Options" . "nosniff")) (read-file-bytes path))))
(def (own-or-usual names usual) (let (own (own-public names)) (sent-file (or own (string-append (assets) "/data/" usual)))))
(def (json-text v) (make-answer 200 '(("Content-Type" . "application/json;charset=utf-8") ("X-Content-Type-Options" . "nosniff")) (string->utf8 (go-json v))))
(def (moved to) (make-answer 301 (list (cons "Location" to)) (u8vector)))

;; what a visitor sees at /, or #f: the usual page
(def (landing-page)
  (let (s (setting "server.LANDING_PAGE" "home"))
    (cond ((string=? s "home") #f) ((string=? s "explore") "/explore") ((string=? s "organizations") "/explore/organizations") ((string=? s "login") "/user/login") (else s))))

;; => an answer, or #f: not one of these. Nobody has to be signed in for them
(def (small-page rq names)
  (let ((swagger? (setting-on? "api.ENABLE_SWAGGER" #t)))
    (match names
      (["robots.txt"] (own-or-usual names "robots.txt"))
      (["favicon.ico"] (moved "/assets/img/favicon.png"))
      ([(or "apple-touch-icon.png" "apple-touch-icon-precomposed.png")] (moved "/assets/img/apple-touch-icon.png"))
      (["ssh_info"] (make-answer 200 '(("Content-Type" . "text/json;charset=UTF-8")) (string->utf8 "{\"type\":\"agit\",\"version\":1}")))
      (["manifest.json"]
       (let (own (own-public names))
         (if own (sent-file own "application/manifest+json;charset=UTF-8")
           (let (icon (lambda (name type) (vector "src" (string-append (app-url) "assets/img/" name) "type" type "sizes" "512x512")))
             (make-answer 200 (list '("Content-Type" . "application/manifest+json;charset=UTF-8") (file-age))
               (string->utf8 (go-json (list->vector (append ["name" (app-name) "short_name" (app-name) "start_url" (app-url) "icons" [(icon "logo.png" "image/png") (icon "logo.svg" "image/svg+xml")]] (if (setting-on? "pwa.STANDALONE" #f) ["display" "standalone"] []))))))))))
      ([".well-known" "change-password"] (redirect "/user/settings/account"))
      ([".well-known" "security.txt"] (own-or-usual names "security.txt"))
      ([".well-known" . rest] (let (own (own-public names)) (and own (sent-file own))))
      (["swagger.v1.json"]
       (and swagger?
            (let (s (or (own-template "swagger/v1_json") ""))
              (make-answer 200 '(("Content-Type" . "application/json")) (string->utf8 (text-subst (text-subst s "{{AppVer | JSEscape}}" version) "{{AppSubUrl | JSEscape}}" ""))))))
      (["api" "swagger"] (and swagger? (begin (put! rq 'APIJSONVersion "v1") (page rq 200 "swagger/ui"))))
      (["api" "forgejo" "swagger"] (and swagger? (begin (put! rq 'APIVersion "v1") (page rq 200 "swagger/forgejo-ui"))))
      (["api" "forgejo" "v1"] (make-answer 204 '(("Link" . "</assets/forgejo/api.v1.yml>; rel=\"service-desc\"")) (u8vector)))
      (["api" "forgejo" "v1" "version"] (json-text (vector "version" version)))
      (["metrics"] (and (setting-on? "metrics.ENABLED" #f) (metrics rq)))
      (else #f))))

;;; For the go command: where an import path's repository is. It asks without saying who it is, so it is told the same of every path, and
;;; the name of a branch only when everybody may see it

(def (go-get rq names)                      ; => an answer, or #f
  (and (equal? (rq-method rq) "GET") (string=? (query rq "go-get") "1") (pair? names) (pair? (cdr names))
       (let* ((owner (car names)) (given (cadr names)) (name (if (string-suffix? ".git" given) (substring given 0 (- (string-length given) 4)) given)))
         (if (or (string=? owner "") (string=? name ""))
           (make-answer 400 '(("Content-Type" . "text/html")) (string->utf8 "<!doctype html>\n<html>\n\t<body>\n\t\tinvalid import path\n\t</body>\n</html>\n"))
           (let* ((u (user-by-name owner)) (repo (and u (repo-by-name u name))) (open? (and repo (at-least? (access-mode #f u repo) 1))) (branch (let (b (if open? (text (hash-ref repo 'default_branch)) "")) (if (string=? b "") (setting "repository.DEFAULT_BRANCH" "main") b)))
                  (url (app-url)) (host (substring url (+ 3 (text-at url "://")) (- (string-length url) 1))) (path (string-append (path-escape owner) "/" (path-escape name))) (import (string-append host "/" path))
                  (clone (if (string=? (setting "repository.GO_GET_CLONE_URL_PROTOCOL" "https") "ssh") (ssh-link (hash-of 'owner_name owner 'name name 'lower_name (string-downcase name))) (string-append url path ".git")))
                  (source (string-append url (path-escape owner) "/" (path-escape given) "/src/branch/" (path-escape-segments branch) "{/dir}")))
             (make-answer 200 '(("Content-Type" . "text/html"))
               (string->utf8
                (string-append "<!doctype html>\n<html>\n\t<head>\n\t\t<meta name=\"go-import\" content=\"" (html-text (string-append import " git " clone)) "\">\n\t\t<meta name=\"go-source\" content=\""
                               (html-text (string-append import " _ " source " " source "/{file}#L{line}")) "\">\n\t</head>\n\t<body>\n\t\tgo get " (if (https?) "" "--insecure ") (html-text import) "\n\t</body>\n</html>"))))))))
(def (hash-of . l) (let (t (make-hash-table)) (let loop ((l l)) (unless (null? l) (hash-put! t (car l) (cadr l)) (loop (cddr l)))) t))

;;; Numbers for Prometheus: [metrics] ENABLED, TOKEN

(def counted
  '(("accesses" "Number of Accesses" "access") ("attachments" "Number of Attachments" "attachment") ("comments" "Number of Comments" "comment") ("follows" "Number of Follows" "follow") ("hooktasks" "Number of HookTasks" "hook_task")
    ("issues" "Number of Issues" "issue") ("issues_closed" "Number of closed Issues" "issue WHERE is_closed = 1") ("issues_open" "Number of open Issues" "issue WHERE is_closed = 0") ("labels" "Number of Labels" "label") ("loginsources" "Number of LoginSources" "login_source")
    ("milestones" "Number of Milestones" "milestone") ("mirrors" "Number of Mirrors" "mirror") ("oauths" "Number of Oauths" #f) ("organizations" "Number of Organizations" "user WHERE type = 1") ("projects" "Number of projects" "project")
    ("projects_boards" "Number of project columns" "project_board") ("publickeys" "Number of PublicKeys" "public_key") ("releases" "Number of Releases" "release") ("repositories" "Number of Repositories" "repository") ("stars" "Number of Stars" "star")
    ("teams" "Number of Teams" "team") ("updatetasks" "Number of UpdateTasks" #f) ("users" "Number of Users" "user WHERE type = 0") ("watches" "Number of Watches" "watch") ("webhooks" "Number of Webhooks" "webhook")))
(def (same-text? a b)                       ; takes as long wherever they differ
  (let ((a (string->utf8 a)) (b (string->utf8 b)))
    (and (= (u8vector-length a) (u8vector-length b)) (let loop ((i 0) (d 0)) (if (= i (u8vector-length a)) (zero? d) (loop (+ i 1) (bitwise-ior d (bitwise-xor (u8vector-ref a i) (u8vector-ref b i)))))))))
(def (metrics rq)
  (let ((token (setting "metrics.TOKEN" "")) (given (or (header rq "Authorization") "")))
    (if (not (or (string=? token "") (same-text? given (string-append "Bearer " token)))) (plain 401 "\n")
      (let ((one (lambda (name about lines) (string-append "# HELP gitea_" name " " about "\n# TYPE gitea_" name " gauge\n" (string-concatenate (map (lambda (l) (string-append "gitea_" name (car l) " " (number->string (cdr l)) "\n")) lines)))))
            (said (lambda (s) (text-subst (text-subst (text-subst s "\\" "\\\\") "\"" "\\\"") "\n" "\\n"))))
        (make-answer 200 '(("Content-Type" . "text/plain; version=0.0.4; charset=utf-8"))
          (string->utf8
           (string-concatenate
            (append
             (map (lambda (c) (one (car c) (cadr c) (list (cons "" (if (caddr c) (value (string-append "SELECT count(*) FROM " (caddr c))) 0))))) counted)
             [(one "build_info" "Build information" (list (cons (string-append "{goarch=\"\",goos=\"linux\",goversion=\"\",version=\"" version "\"}") 1)))]
             (if (setting-on? "metrics.ENABLED_ISSUE_BY_LABEL" #f)
               [(one "issues_by_label" "Number of Issues" (map (lambda (r) (cons (string-append "{label=\"" (said (text (hash-ref r 'name))) "\"}") (hash-ref r 'n))) (rows "SELECT label.name, count(*) AS n FROM issue_label JOIN label ON label.id = issue_label.label_id GROUP BY label.name ORDER BY label.name")))] [])
             (if (setting-on? "metrics.ENABLED_ISSUE_BY_REPOSITORY" #f)
               [(one "issues_by_repository" "Number of Issues" (map (lambda (r) (cons (string-append "{repository=\"" (said (string-append (hash-ref r 'owner_name) "/" (hash-ref r 'name))) "\"}") (hash-ref r 'n))) (rows "SELECT r.owner_name, r.name, count(*) AS n FROM issue JOIN repository r ON r.id = issue.repo_id GROUP BY r.owner_name, r.name ORDER BY r.owner_name, r.name")))] [])))))))))

;;; What an open page hears while it is open: how many notifications wait, stopwatches that run, and that somebody signed out here. Every
;;; second it is looked whether the session is still there (in memory), the database is asked as often as app.ini says.

(def (event name data) (string-append "event: " name "\n" (if data (string-append "data: " (text-subst data "\n" "\ndata: ") "\n") "") "\n"))
(def (events-page rq)
  (let* ((u (rq-user rq)) (token (rq-session rq)) (every (max 1 (quotient (milliseconds-setting "ui.notification.EVENT_SOURCE_UPDATE_TIME" "10s") 1000))) (headers '(("Content-Type" . "text/event-stream") ("Cache-Control" . "no-cache") ("X-Accel-Buffering" . "no"))))
    (make-answer 200 headers
      (lambda (req (res : ResponseHandler))
        (using (writer (res.begin! (status-code->status 200) headers) : BufferedWriter)
          (def (say s) (let (b (string->utf8 s)) (writer.write b 0 (u8vector-length b)) (writer.flush)))
          (with-catch
           (lambda (_) (using (connection (res.proxy!) : RequestContext) (connection.sock.close))) ; whoever listened is gone
           (lambda ()
             (if (not u) (begin (say (event "close" "unauthorized")) (writer.close))
               (begin
                 (say "\n")
                 (let loop ((n 1) (since (- (current-seconds) 2)) (ran? #f))
                   (thread-sleep! 1)
                   (cond
                    ((not (session-there? token (hash-ref u 'id))) (say (event "logout" "here")) (writer.close))
                    ((zero? (modulo n every))
                     (let* ((now (- (current-seconds) 2)) (id (hash-ref u 'id)) (running (if (setting-on? "service.ENABLE_TIMETRACKING" #t) (stopwatches rq) #f)) (any? (and running (not (string=? (string-trim running) "[]")))))
                       (when (value "SELECT id FROM notification WHERE user_id = ? AND updated_unix >= ? AND updated_unix < ? LIMIT 1" id since now)
                         (say (event "notification-count" (go-json (vector "UserID" id "Count" (value "SELECT count(*) FROM notification WHERE user_id = ? AND status = 1" id))))))
                       (when (or any? ran?) (say (event "stopwatches" running)))
                       (when (zero? (modulo n (* every (max 1 (quotient 30 every))))) (say (event "ping" #f)))
                       (loop (+ n 1) now any?)))
                    (else (loop (+ n 1) since ran?)))))))))))))
(def (stopwatches rq) (let (a (api-for-page rq '("user" "stopwatches"))) (utf8->string (answer-body a))))
