;;; main.ss: Forgerbil's server. FORGERBIL_LISTEN (inet4:127.0.0.1:3000), FORGERBIL_CONFIG (Forgejo's app.ini), FORGERBIL_ASSETS.
(import (only-in "../text/bounded" for-page) (only-in "odd" marks-left) (only-in "stopping" counted stop-on-signals! when-stopping!) (prefix-in "action-told" told/) (prefix-in "api-actions" acts/) (only-in "runner-api" runner-call artifacts-call artifact-service-call oidc-call) (prefix-in "action-pages" acts-pages/) (prefix-in "action-settings" acts-set/) (only-in "registry" registry-call) (only-in "container" images-call) "npm" "registries" "cargo" "more-registries" "nuget" "signed-registries" "conan" (only-in "package-pages" owner-packages owner-packages-form) "api-packages" (only-in "project-pages" owner-projects owner-projects-form) (only-in "lfs-pages" lfs-call) :std/error :std/interface :std/io :std/log :std/net/http/server :std/net/uri :std/string/misc "../text/patterns" :std/time/timeout
        "unserved" (only-in "storage" start-storage! kept-again trouble-words) "fresh" "commands" (only-in "command-line" without-globals) (only-in "manage" manager-call mail-call) "edges" (only-in "incoming" start-incoming!) (only-in "code-index" index-on? start-index!) (only-in "identicon" identicon) (only-in "proxied" proxied!) "small-pages" (only-in "help" help-page) (only-in "issue-extras" issue-feed) (only-in "cards" card-of-repo) (only-in "integration-pages" seen-name) (only-in "openid-pages" openid-names openid-page) (only-in "provider-pages" linking-names linking-page to-service from-service) (only-in "oauth" start-oauth!) (only-in "oauth-pages" oauth-page oauth-call well-known) "../template/value" (only-in "colours" put-data-folders!) "settings" "locale" "helpers" "db" "upgrade" (only-in "quota" over-quota?) "api-quota" "model" "web" "repo" "commits" "issues" "issue-view" "pulls" "issue-forms" "issue-sets" "pushes" "merges" (only-in "agit" receive-answer) (only-in "code-owners" owners-in) "reviews" "activity" (only-in "api" api api-for-page as-caller!) (only-in "ssh" start-ssh! ssh-call) (only-in "protection" start-hooks! push-answer pushing-told hooks) (only-in "release-pages" archive-page) (only-in "admin-pages" admin-page) (only-in "report-pages" report-page) (only-in "vulnerability-pages" security-link) (only-in "invitations" invitation-page) (only-in "tasks" start-tasks!) (prefix-in "keeping" keeping/) (prefix-in "api-admin" admin/) (prefix-in "api-people" people/) (prefix-in "api-read" read/) (prefix-in "api-write" write/) (prefix-in "api-pulls" pulls/) (prefix-in "api-code" code/) (prefix-in "api-releases" releases/) (prefix-in "api-files" files/) (prefix-in "api-notify" notify/) (prefix-in "api-orgs" orgs/) (prefix-in "api-keys" keys/) (prefix-in "api-protection" rules/) (prefix-in "api-repo-settings" set/) (prefix-in "api-wiki" wikis/) (prefix-in "api-pictures" pictures/) (prefix-in "api-hooks" hooks/) (prefix-in "flags" flags/) (prefix-in "api-git" git/) (prefix-in "editor-pages" editor/) (prefix-in "api-issue-work" work/) (prefix-in "code-pages" more/) (only-in "accounts" session-again! service-remembered) (only-in "hook-sender" start-sending!) (only-in "protection-pages" save-rule!) (only-in "repo-settings" candidates) "create-pages" (only-in "org-pages" org-page create-org-page) (only-in "own-pages" overview-page org-overview notifications-page notifications-form) (only-in "letters" start-letters!) (only-in "people-pages" name-page name-form explore-page avatar-by-name avatar-by-hash whole-sitemap owner-code) (only-in "migrate-pages" migrate-page task-status) (only-in "mirrors" start-mirrors!) "api-mirrors" (only-in "api-repos" taken) (only-in "settings-pages" settings-page) (only-in "releases" attachment-page) (only-in "mail" start-mail!) (only-in "captcha" captcha-page) "signing")
(export main)

(def (home rq)
  (cond
   ((rq-user rq) (dashboard rq))
   ((landing-page) => redirect)
   (else (put! rq 'PageIsHome #t 'IsRepoIndexerEnabled (index-on?) 'OpenGraphDescription (meta-text)) (page rq 200 "home"))))
(def (meta-text) (setting "ui.meta.DESCRIPTION" "Forgerbil is a self-hosted lightweight software forge. Easy to install and low maintenance, it just does the job."))
;;; Files

(def types '(("avif" . "image/avif") ("jpeg" . "image/jpeg") ("jpg" . "image/jpeg") ("mjs" . "text/javascript; charset=utf-8") ("pdf" . "application/pdf") ("xml" . "text/xml; charset=utf-8") ("glb" . "model/gltf-binary") ("gltf" . "model/gltf+json") ("obj" . "model/obj") ("stl" . "model/stl") ("3mf" . "model/3mf") ("html" . "text/html; charset=utf-8") ("htm" . "text/html; charset=utf-8") ("js" . "text/javascript; charset=utf-8") ("css" . "text/css; charset=utf-8") ("svg" . "image/svg+xml") ("png" . "image/png") ("woff2" . "font/woff2") ("woff" . "font/woff") ("txt" . "text/plain; charset=utf-8") ("json" . "application/json") ("map" . "application/json") ("ttf" . "font/ttf") ("wasm" . "application/wasm") ("ico" . "image/x-icon") ("gif" . "image/gif") ("webp" . "image/webp")))
(def (regular? path) (and (file-exists? path) (eq? (file-type path) 'regular)))
(def (safe-names? names) (andmap (lambda (n) (and (not (member n '("" "." ".."))) (not (string-index n #\nul)) (not (string-index n #\/)))) names))
(def (asset rq names)
  (let (path (or (own-public (cons "assets" names)) (string-append (assets) "/public/assets/" (joined names "/"))))
    (if (and (safe-names? names) (regular? path))
      (let* ((dot (rx-find "\\.([a-z0-9]+)$" path)) (type (and dot (assoc (cadr dot) types))))
        (make-answer 200 (list (cons "Content-Type" (if type (cdr type) "application/octet-stream")) (file-age) '("X-Content-Type-Options" . "nosniff")) (read-file-bytes path)))
      (not-found rq))))
(def (avatar rq kind name)
  (let (b (and (rx-find "^[0-9a-f-]+$" name) (kept-again kind name)))
    (if b
      (let* ((n (u8vector-length b)) (type (cond ((and (> n 3) (= (u8vector-ref b 0) 137)) "image/png") ((and (> n 3) (= (u8vector-ref b 0) 255)) "image/jpeg") ((and (> n 3) (= (u8vector-ref b 0) 71)) "image/gif") ((and (> n 3) (= (u8vector-ref b 0) 82)) "image/webp") (else "application/octet-stream"))))
        (make-answer 200 (list (cons "Content-Type" type) (file-age) '("X-Content-Type-Options" . "nosniff")) b))
      (if (and (string=? kind "repo-avatars") (rx-find "^[1-9][0-9]{0,17}$" name) (string=? (setting "picture.REPOSITORY_AVATAR_FALLBACK" "none") "random")) ; whether there is such a repository or not
        (make-answer 200 (list '("Content-Type" . "image/png") (file-age) '("X-Content-Type-Options" . "nosniff")) (identicon name 290))
        (not-found rq)))))

;;; Where a request goes

(def (for-everybody? names) (and (pair? names) (or (member (car names) '("assets" "avatars" "repo-avatars" "captcha")) (equal? names '("user" "logout")) (equal? names '("api" "healthz")))))
(def (loads-files? rest) (and (pair? rest) (or (member (car rest) '("raw" "media")) (and (string=? (car rest) "releases") (pair? (cdr rest)) (string=? (cadr rest) "download")))))

;; service.REQUIRE_SIGNIN_VIEW: nothing for visitors but signing in; git asks for itself, in `git-request`
(def (walled? rq names)
  (and (setting-on? "service.REQUIRE_SIGNIN_VIEW" #f) (not (rq-user rq)) (not (for-everybody? names)) (not (equal? names '(".well-known" "openid-configuration")))
       (not (match names (["user" . rest] (or (member (joined rest "/") signing-names) (member (joined rest "/") linking-names) (member (joined rest "/") openid-names) (equal? (car rest) "oauth2"))) ([_ _ "info" (or "refs" "lfs") . _] #t) ([_ _ (? (cut member <> '("git-upload-pack" "git-receive-pack")))] #t) (else #f)))))
(def (route rq)
  (let (names (rq-path rq))
    (match names
      ([owner repo . rest] (when (and (pair? rest) (or (string=? (car rest) "archive") (and (member (rq-method rq) '("GET" "HEAD")) (loads-files? rest)))) (as-caller! rq owner repo)))
      (else #!void))
    (cond ((small-page rq names)) ((go-get rq names)) ((and (equal? names '("user" "events")) (equal? (rq-method rq) "GET")) (events-page rq))
          ((walled? rq names) (sign-in-first rq)) (else (route-in rq)))))
(def (route-in rq)
  (let ((names (rq-path rq)) (get? (member (rq-method rq) '("GET" "HEAD"))) (post? (equal? (rq-method rq) "POST")))
    (match names
      ([] (if get? (home rq) (not-found rq)))
      (["user" (? (cut member <> signing-names) name)] (signing-page rq name))
      (["user" (? (cut member <> '("login" "openid")) name) more] (let (name (string-append name "/" more)) (if (member name openid-names) (openid-page rq name) (not-found rq))))
      (["user" (? (cut member <> '("two_factor" "webauthn")) name) more] (let (name (string-append name "/" more)) (if (member name signing-names) (signing-page rq name) (not-found rq))))
      (["user" "oauth2" name] (if get? (to-service rq name) (not-found rq))) (["user" "oauth2" name "callback"] (if get? (from-service rq name) (not-found rq)))
      (["user" (? (cut member <> linking-names) name)] (linking-page rq name))
      (["user" "search_candidates"] (if get? (candidates rq) (not-found rq)))
      (["user" "settings" "change_password"] (redirect "/")) ; only for who must, who doesn't get this far
      (["captcha" name] (if get? (captcha-page rq name) (not-found rq)))
      (["user" "settings" . rest] (if (or get? post?) (settings-page rq rest) (not-found rq)))
      (["login" "oauth" what] (oauth-page rq what)) ([".well-known" "openid-configuration"] (if get? (well-known rq) (not-found rq)))
      (["admin" . rest] (if (or get? post?) (admin-page rq rest) (not-found rq)))
      ;; the pages' scripts lead on by a form of their own: after `go-to` the browser comes here (routers/common/redirect.go)
      (["-" "help" . rest] (if get? (help-page rq rest) (not-found rq))) ; the manual
      (["-" "fetch-redirect"] (if post? (let (to (form-value (form rq) "redirect")) (if (and (string? to) (or (own-path? to) (and (string-prefix? (app-url) to) (own-path? (substring to (- (string-length (app-url)) 1) (string-length to)))))) (redirect-to to) (plain 400 ""))) (not-found rq)))
      (["report_abuse"] (if (or get? post?) (report-page rq) (not-found rq)))
      (["org" "create"] (if (or get? post?) (create-org-page rq) (not-found rq)))
      (["org" "invite" token . rest] (if (or get? post?) (invitation-page rq token rest) (not-found rq)))
      (["org" name (? (cut member <> '("issues" "pulls" "milestones")) kind) . rest] (if get? (org-overview rq name kind rest) (not-found rq)))
      (["org" name . rest] (org-page rq name rest))
      ([(? (cut member <> '("issues" "pulls" "milestones")) kind)] (if get? (overview-page rq kind) (not-found rq)))
      (["issues" "search"] (if get? (api-for-page rq '("repos" "issues" "search")) (not-found rq)))
      (["user" "stopwatches"] (cond ((not get?) (not-found rq)) ((rq-user rq) (api-for-page rq names)) (else (sign-in-first rq))))
      (["notifications" . rest] (cond (get? (notifications-page rq rest)) (post? (notifications-form rq rest)) (else (not-found rq))))
      (["explore" . rest] (if get? (explore-page rq rest) (not-found rq)))
      (["user" "avatar" name size] (if get? (avatar-by-name rq name size) (not-found rq)))
      (["avatar" hash] (if get? (avatar-by-hash rq hash) (not-found rq)))
      (["sitemap.xml"] (if get? (whole-sitemap rq) (not-found rq)))
      ([name] (cond (get? (name-page rq name)) (post? (name-form rq name)) (else (not-found rq))))
      (["api" "healthz"] (plain 200 "ok\n"))
      (["assets" . rest] (asset rq rest))
      ([(? (cut member <> '("avatars" "repo-avatars")) kind) name] (avatar rq kind name))
      (["repo" "create"] (if (or get? post?) (create-page rq) (not-found rq)))
      (["repo" "migrate"] (if (or get? post?) (migrate-page rq) (not-found rq)))
      (["user" "task" id] (if get? (task-status rq id) (not-found rq)))
      (["repo" "search"] (if get? (repo-search-page rq) (not-found rq)))
      (["repo" "fork" id] (if get? (fork-by-id rq id) (not-found rq)))
      ([owner repo "fork"] (if (or get? post?) (fork-page rq owner repo) (not-found rq))) ; of an archived one too
      ([owner repo "forks"] (if get? (forks-page rq owner repo) (not-found rq)))
      (["attachments" id] (if get? (attachment-page rq id) (not-found rq)))
      ([_ _ "attachments" id] (if get? (attachment-page rq id) (not-found rq))) ; as old texts have it; who may have it is asked there
      ([owner repo "issues" "search"] (if get? (api-for-page rq ["repos" owner repo "issues"]) (not-found rq)))
      ([owner repo "info" "refs"] (git-request rq owner repo "info/refs"))
      ([owner repo "info" "lfs" . rest] (lfs-call rq owner repo rest))
      ([owner repo (? (cut member <> '("git-upload-pack" "git-receive-pack")) action)] (git-request rq owner repo action))
      ([owner repo "archive" . rest] (if (or get? post?) (archive-page rq owner repo rest) (not-found rq)))
      ([owner (? (lambda (n) (string-suffix? ".wiki" n)) name) . rest] (if get? (redirect (string-append "/" (path-escape owner) "/" (path-escape (substring name 0 (- (string-length name) 5))) "/wiki" (string-concatenate (map (lambda (n) (string-append "/" (path-escape n))) rest)))) (not-found rq)))
      ([owner (? (lambda (n) (or (string-suffix? ".rss" n) (string-suffix? ".atom" n))) name)]
       (let* ((atom? (string-suffix? ".atom" name)) (name (substring name 0 (- (string-length name) (if atom? 5 4))))) (if get? (more/repo-feed rq owner name atom?) (not-found rq))))
      ([owner "-" "packages" . rest] (let (rest (if (and (pair? rest) (equal? (last rest) "")) (take-off-last rest) rest)) (cond (get? (owner-packages rq owner rest)) (post? (owner-packages-form rq owner rest)) (else (not-found rq)))))
      ([owner "-" "code"] (if get? (owner-code rq owner) (not-found rq)))
      ([owner "-" "projects" . rest] (cond (get? (owner-projects rq owner (if (and (pair? rest) (equal? (last rest) "")) (take-off-last rest) rest))) ((member (rq-method rq) '("POST" "PUT" "DELETE")) (owner-projects-form rq owner rest)) (else (not-found rq))))
      ([owner repo . rest] (if get? (settings-or-page rq owner repo (if (and (pair? rest) (equal? (last rest) "")) (take-off-last rest) rest)) (if (or post? (equal? (rq-method rq) "DELETE") (and (equal? (rq-method rq) "PUT") (pair? rest) (string=? (car rest) "projects"))) (repo-form rq owner repo rest) (not-found rq))))
      (else (not-found rq)))))
(def (settings-or-page rq owner repo rest)   ; whoever isn't signed in is asked to, whether there is such a repository or not
  (if (and (not (rq-user rq)) (pair? rest) (string=? (car rest) "settings") (or (null? (cdr rest)) (member (cadr rest) '("units" "collaboration" "keys" "branches" "tags" "hooks" "lfs" "actions")))) (sign-in-first rq) (repo-page rq owner repo rest)))
(def (take-off-last l) (if (null? (cdr l)) [] (cons (car l) (take-off-last (cdr l)))))

(def (path-names path)                      ; several slashes together count as one, as in Forgejo
  (let loop ((i 1) (start 1) (out []))
    (cond ((>= i (string-length path)) (let (names (reverse (if (< start (string-length path)) (cons (substring path start (string-length path)) out) out))) (map (lambda (n) (with-catch (lambda (_) n) (lambda () (uri-decode n)))) names)))
          ((char=? (string-ref path i) #\/) (loop (+ i 1) (+ i 1) (if (= start i) out (cons (substring path start i) out))))
          (else (loop (+ i 1) start out)))))

;; Closing on who still sends loses the answer: what nobody read of a request is read and dropped first, up to 32 MB or for half a minute.
(def (drop-rest (req : Request))
  (let ((chunk (make-u8vector 65536)) (end (+ (milliseconds) 30000)))
    (with-catch void
      (lambda () (let loop ((left 33554432)) (let (n (req.body.read chunk 0 65536 0)) (when (and (< 0 n left) (< (milliseconds) end)) (loop (- left n)))))))))

;; ?lang= is remembered for as long as the browser does
(def (spoken-to! rq)
  (let* ((asked (query rq "lang")) (name (language-for (and (string? asked) asked) (cookie rq "lang") (header rq "Accept-Language")))) (when (equal? asked name) (set-cookie! rq "lang" name 2147483647)) name))
(def (handle (req : Request) (res : ResponseHandler))
  (counted req.method (path-names req.url.path)
    (lambda (refused) (if refused (begin (drop-rest req) (res.write! (status-code->status (car refused)) '(("Content-Type" . "text/plain; charset=utf-8") ("Retry-After" . "30")) (string->utf8 (cdr refused)))) (answer! req res)))))
(def (answer! (req : Request) (res : ResponseHandler)) (parameterize ((for-page (box 20)) (marks-left (box 50000))) (answer-it! req res))) ; seconds for all texts of a page
(def (answer-it! (req : Request) (res : ResponseHandler))
  (let* ((start (milliseconds)) (token #f) (rq (make-rq req req.method (path-names req.url.path) (decoded-query req.url.query) req.headers #f #f (make-hash-table) #f [])))
   (spoken-in (spoken-to! rq) (lambda ()
    (let* ((a (with-catch
             (lambda (e) (cond ((answer? e) e) ((over-quota? e) (if (string-contains (or (header rq "Accept") "") "text/html") (begin (put! rq 'Title "Quota Exceeded") (page rq 413 "status/413")) (plain 413 "Quota exceeded.\n"))) (else (log-line "error: " req.method " " req.url.path ": " (call-with-output-string (cut display-exception e <>))) (plain 500 "Internal server error\n"))))
             (lambda ()
              (or (cors! rq) (and (equal? (rq-method rq) "OPTIONS") (plain 405 ""))
               (match (rq-path rq)
                 (["api" "internal" "ssh" what] (ssh-call rq what)) ; tools/forgerbil-ssh, with its secret
                 (["api" "internal" "manager" . rest] (manager-call rq rest)) (["api" "internal" "mail" "send"] (mail-call rq)) ; `forgerbil manager`, `admin sendmail`, with INTERNAL_TOKEN
                 (["api" "internal" "push"] (if (equal? (rq-method rq) "POST") (plain 200 (string-append (push-answer (let (b (read-body rq 16777216)) (with-catch (lambda (_) "") (lambda () (utf8->string b))))) "\n")) (not-found rq))) ; tools/hooks/pre-receive
                 (["api" "internal" "pushing"] (if (equal? (rq-method rq) "POST") (plain 200 (pushing-told (let (b (read-body rq 1024)) (with-catch (lambda (_) "") (lambda () (utf8->string b)))))) (not-found rq))) ; tools/hooks/own
                 (["api" "internal" "receive"] (if (equal? (rq-method rq) "POST") (plain 200 (receive-answer (read-body rq 16777216))) (not-found rq))) ; tools/hooks/proc-receive
                 (["api" "v1" "swagger"] (redirect "/api/swagger"))
                 (["api" "v1" . names] (api rq names))   ; no session: a page of another site can't use someone's
                 ((? (lambda (names) (not (and (no-nul-in? names) (no-nul-in? (rq-query rq)))))) (plain 404 "Not found.\n"))
                 (["login" "oauth" (? (cut member <> '("access_token" "introspect" "keys" "userinfo")) what)] (oauth-call rq what))   ; programs, never by a cookie
                 (["api" "packages" owner type . rest] (registry-call rq owner type rest))   ; package managers, never by a cookie
                 (["v2" . rest] (images-call rq rest))
                 (["api" "actions" (? (cut member <> '("runner.v1.RunnerService" "ping.v1.PingService")) service) . more] (runner-call rq (cons service more))) ; runners and their jobs, never by a cookie
                 (["api" "actions" . more] (oidc-call rq more)) (["api" "actions_pipeline" . more] (artifacts-call rq more)) (["twirp" "github.actions.results.api.v1.ArtifactService" . more] (artifact-service-call rq more))
                 (else
                  (let (token (proxied! rq (cookie rq (session-cookie))))
                    (set! (rq-session rq) token)
                    (let*-values (((u why) (session-holder token)) ((again) (and (not u) (not why) (not (for-everybody? (rq-path rq))) (not (from-elsewhere? rq)) (session-again! rq))) ((u why) (if again (begin (set! (rq-session rq) again) (session-holder again)) (values u why))))
                      (set! (rq-user rq) (and (not why) u)) (prepare! rq)
                      (cond ((from-elsewhere? rq) (plain 403 "This request came from another site.\n")) ((and why (not (for-everybody? (rq-path rq)))) (waiting-page rq u why))
                            ((and (not u) (equal? (rq-method rq) "GET") (not (for-everybody? (rq-path rq))) (not (and (pair? (rq-path rq)) (string=? (car (rq-path rq)) "user"))) (service-remembered rq)) (set-cookie! rq "redirect_to" (uri-encode (current-url rq)) #f) (redirect "/user/login"))
                            (else (route rq))))))))))))
    (unless (string-prefix? "/api/internal/" req.url.path) (log-line req.method " " req.url.path " " (answer-status a) " " (- (milliseconds) start) "ms"))
    (if (procedure? (answer-body a)) ((answer-body a) req res)
      (begin
        (drop-rest req)
        (res.write! (status-code->status (answer-status a)) (append (rq-cookies rq) (framed (answer-headers a))) (if (equal? req.method "HEAD") (u8vector) (answer-body a))))))))))

(defstruct one-handler ((it :- RequestHandler)) final: #t)
(implement ServerMux one-handler (request-handler (lambda (self req) self.it)))

(def hour (IOTimeout 3600))
;; Since Forgejo 14 the two numbers stay as they are, and what was changed is written down by name. What a Forgejo from 14.0.2 on lacks is
;; done here (upgrade.ss), as Forgejo 17 would; any other database is refused, and stays as it was. file: SQLite's, or #f
(def (check-version! file)
  (def (stop why) (error (string-append "This database isn't one of Forgejo 14.0.2 to 17.0 (" why "): start Forgejo 17.0.4 on it once, then Forgerbil. Nothing was changed")))
  (let ((gitea (value "SELECT version FROM version")) (forgejo (value "SELECT version FROM forgejo_version")))
    (unless (and (eqv? gitea 305) (eqv? forgejo 44)) (stop (string-append "its versions are " (object->string gitea) " and " (object->string forgejo) ", not 305 and 44"))))
  (let* ((known (known-changes)) (done (map (lambda (r) (hash-ref r 'id)) (rows "SELECT id FROM forgejo_migration")))
         (lacking (filter (lambda (n) (not (member n done))) known)) (strange (filter (lambda (n) (not (member n known))) done)) (beyond (filter (lambda (n) (not (assoc n (upgrades)))) lacking)))
    (when (pair? strange) (error (string-append "This database is of a newer Forgejo than 17.0.4 (" (car strange) "): Forgerbil can't use it. Nothing was changed")))
    (when (pair? beyond) (stop (string-append "it lacks " (number->string (length beyond)) " older changes of the tables, first " (car beyond))))
    (when (pair? lacking)
      (unless (setting-on? "database.AUTO_MIGRATION" #t) (stop (string-append "it lacks " (number->string (length lacking)) " changes of the tables, and app.ini says AUTO_MIGRATION = false")))
      (upgrade! lacking file))))
;; forgerbil [--config app.ini] [command …]: without one it serves (commands.ss has the others)
(def (main . args)
  (let*-values (((path args) (without-globals args (or (getenv "FORGERBIL_CONFIG" #f) (getenv "GITEA_APP_INI" #f)))) ((path) (or path (usual-config))))
    (cond ((and (pair? args) (string=? (car args) "help")) (display (help-for (cdr args))))
          ((and (pair? args) (member (last args) '("--help" "-h"))) (display (help-for args)))
          ((member args '(("--version") ("-v"))) (displayln "Forgerbil, as Forgejo " version))
          ((member args '(() ("web"))) (start path))
          ((equal? args '("check")) (load-settings! path) (exit (if (all-there? #t) 0 1)))
          (else (with-catch (lambda (e) (let (words (if (Error? e) (Error-message e) (call-with-output-string (cut display-exception e <>)))) (display (string-append "Command error: " words "\n") (current-error-port)) (force-output (current-error-port)) (exit 1)))
                  (lambda () (put-data-folders!) (command args path) (force-output) (exit 0)))))))
;; where app.ini is when nobody says: below the folder for the work (--work-path is the first of the three, see without-globals), in /etc as for
;; Forgejo, where a package's service keeps it (only its user and root can see that), else in one's own home: a program that was only unpacked
(def (usual-config)
  (let ((work (or (getenv "FORGEJO__DEFAULT__WORK_PATH" #f) (getenv "GITEA_WORK_DIR" #f) (getenv "FORGEJO_WORK_DIR" #f))) (etc "/etc/gitea/app.ini") (package "/var/lib/forgerbil/custom/conf/app.ini") (below "/custom/conf/app.ini"))
    (cond (work (string-append work below)) ((file-exists? etc) etc) ((file-exists? package) package) ((getenv "HOME" #f) => (lambda (home) (string-append home "/.local/share/forgerbil" below))) (else etc))))
(def (command args path)
  (def (settings!) (if (file-exists? path) (load-settings! path) (error (string-append "there is no " path))) (load-locale!))
  (if (equal? args '("migrate")) (begin (settings!) (open-the-database! make?: #t) (let (new? (no-tables?)) (lasting-secrets! path new?) (when new? (new-database!)) (check-version! (and (sqlite?) (setting "database.PATH" (string-append (data-path) "/forgejo.db")))) (own-tables! #t)) (log-line "forgerbil: the database is Forgejo 17.0.4's"))
    (command! args path settings! (lambda () (settings!) (open-the-database! tries: 1)))))
(def (all-there? (say-so? #f))              ; app.ini asks for nothing that would stop this server; what is missing is said
  (let ((stops (unserved-stops)) (say (lambda (kind l) (for-each (lambda (s) (log-line kind ": app.ini asks for what isn't there: " s)) l))))
    (say "warning" (unserved-words)) (say "error" stops)
    (when (and say-so? (null? stops) (null? (unserved-words))) (log-line "forgerbil: all that app.ini asks for is there"))
    (null? stops)))
(def (start path)
  (put-data-folders!) (new-settings! path) (load-settings! path)
  (unless (all-there?) (exit 1))
  (load-locale!)
  (unless (setting-on? "security.INSTALL_LOCK" #f) (install! path (listening-at) asset) (close-database!) (load-settings! path))
  (start-edges! (lambda (s) (log-line "warning: " s)))
  (let (may? (setting-on? "database.AUTO_MIGRATION" #t))
    (open-the-database! make?: may?)
    (let (new? (and may? (no-tables?))) (lasting-secrets! path new?) (when new? (new-database!)))) ; first the key, then what it may seal
  (for-each create-directory* [(data-path) (repositories)])
  (with-catch (lambda (e) (log-line "error: the files' storage: " (trouble-words e)) (exit 1)) start-storage!)
  (check-version! (and (sqlite?) (setting "database.PATH" (string-append (data-path) "/forgejo.db"))))
  (own-tables! (setting-on? "database.AUTO_MIGRATION" #t))
  (keeping/look-for-leftovers!)
  (let ((address (listening-at)) (log (console-log-sink)))
    (using (log : LogSink) (log.set-level! WARN))
    (using (server (new-http-server (ServerConfig listen: [address] backlog: 1024 log: log max-request-line: 16384 max-headers: 65536
                                                      request-timeout: hour response-timeout: hour idle-timeout: (IOTimeout 60)  ; for a whole request and a whole answer: a big push or clone over a slow line takes long. Who sends slowly on purpose is the proxy's to stop
                                                      mux: (ServerMux (make-one-handler (new-closure-handler handle))))) : Server)
      (look-again!) (keep-sessions!) (start-sending!) (start-mail!) (start-letters!) (start-oauth!) (start-incoming!) ; before the first request can want them
      (when-stopping! (lambda () (server.stop!))) (stop-on-signals!)
      (unless (start-hooks!) (log-line "error: nobody can push: there is no hook that can be run at " hooks)) ; before the first push can come
      (server.start!)
      (log-line "forgerbil: listening on " address)
      (start-ssh!) (start-mirrors!) (start-index!) (start-tasks!)
      (thread-sleep! +inf.0))))
