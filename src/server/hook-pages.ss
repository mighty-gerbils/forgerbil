;;; hook-pages.ss: webhooks in the settings of a repository, an organisation or one's own account (routers/web/repo/setting/webhook.go and
;;; the forms of services/webhook). Whoever calls hooks-page has asked who it is. Git's own hooks are in git-hooks.ss.
(import "../text/lists" :std/net/http/server :std/string/misc "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "git" "model" "glob" "web" "page" (only-in "issue-write" id-of) (only-in "issue-forms" whole yes? longer?) (only-in "settings-pages" told sent-on wrong! define-pages-below!) (only-in "pulls" branch-commit)
        "webhooks" (only-in "sourcehut" manifest-path?) (only-in "hook-sender" web-address?))
(export hook-shown handler-object hooks-page make-hooked check-hook-types slack-channel? meta-of types)

;; type, its icon, what it is told by: 'any (address, method and kind chosen), 'post (POST), 'chat (an address only), or a form of its own
(def types
  '(("forgejo" svg "gitea-forgejo" any) ("gitea" svg "gitea-gitea" any) ("gogs" img "gogs.ico" post) ("slack" img "slack.png" slack) ("discord" img "discord.png" discord) ("dingtalk" img "dingtalk.ico" chat) ("telegram" img "telegram.png" telegram)
    ("msteams" img "msteams.png" chat) ("feishu" img "feishu.png" chat) ("matrix" svg "gitea-matrix" matrix) ("wechatwork" img "wechatwork.png" chat) ("packagist" img "packagist.png" packagist) ("sourcehut_builds" img "sourcehut.svg" sourcehut)))
(def (check-hook-types type) (and (assoc type types) #t))
(def (handler-object t)
  (new-object 'Handler 'Type (car t)
    'Icon (lambda (size) (if (eq? (cadr t) 'svg) (svg (caddr t) size "img") (let (n (number->string size)) (html (string-append "<img width=\"" n "\" height=\"" n "\" src=\"" (static-url) "/assets/img/" (caddr t) "\">")))))))
(def (static-url) (let (s (setting "server.STATIC_URL_PREFIX" "")) (if (string-suffix? "/" s) (html-text (substring s 0 (- (string-length s) 1))) (html-text s))))

;; where: whose hooks (as webhooks.ss has it), the link to their list, the two templates, the title and the words above the list,
;; the repository or #f; start!: puts what all pages of these settings have
(defstruct hooked (whose link list-page one-page title description repo start!) final: #t)

(def meta-fields                            ; as the JSON has them, and the templates
  '((slack ("channel" . Channel) ("username" . Username) ("icon_url" . IconURL) ("color" . Color)) (discord ("username" . Username) ("icon_url" . IconURL)) (telegram ("bot_token" . BotToken) ("chat_id" . ChatID) ("thread_id" . ThreadID))
    (matrix ("homeserver_url" . HomeserverURL) ("room_id" . Room) ("message_type" . MessageType)) (packagist ("username" . Username) ("api_token" . APIToken) ("package_url" . PackageURL)) (sourcehut ("manifest_path" . ManifestPath) ("visibility" . Visibility) ("secrets" . Secrets))))
;; the values in the same order => what is kept; "" for a kind without any
(def (meta-of kind values*) (let (f (assq kind meta-fields)) (if f (go-json (list->vector (append-all (map (lambda (p v) [(car p) v]) (cdr f) values*)))) "")))
(def (meta-object type meta)
  (let* ((t (assoc type types)) (f (and t (assq (cadddr t) meta-fields))) (m (parsed meta)))
    (if f (apply new-object 'Metadata (append-all (map (lambda (p) [(cdr p) (let (v (hash-get m (string->symbol (car p)))) (if (or (string? v) (number? v) (boolean? v)) v ""))]) (cdr f)))) (void))))

(def (hook-object id url method content secret events active? type status header)
  (using (events : chosen-events)
    (apply new-object 'Webhook 'ID id 'URL url 'HTTPMethod method 'ContentType content 'Secret secret 'PushOnly (eq? events.how 'push_only) 'SendEverything (eq? events.how 'send_everything) 'ChooseEvents (eq? events.how 'choose_events)
           'BranchFilter events.filter 'IsActive active? 'Type type 'LastStatus status 'HeaderAuthorization header
           'HeaderAuthorizationTrimPrefix (lambda (start) (if (string-prefix? start header) (substring header (string-length start) (string-length header)) header))
           (append-all (map (lambda (p) [(cdr p) (and (memq (car p) events.chosen) #t)]) flags)))))
(def no-events (make-chosen-events #f "" []))
(def new-hook (hook-object 0 "" "" 0 "" no-events #f "" 0 ""))
(def (hook-shown h) (let (of (lambda (k) (text (hash-ref h k)))) (hook-object (id-of h) (of 'url) (of 'http_method) (or (hash-ref h 'content_type) 0) (of 'secret) (events-of h) (and (on? (hash-ref h 'is_active)) #t) (of 'type) (or (hash-ref h 'last_status) 0) (or (header-of h) ""))))
(def (info-object s fields) (if (string=? (text s) "") (void) (let (t (parsed s)) (apply new-object 'Info (append-all (map (lambda (p) (let (v (hash-get t (car p))) [(cdr p) (cond ((or (void? v) (not v)) (if (eq? (car p) 'headers) (hash) "")) (else v))])) fields))))))
(def (task-object t)
  (let (asked? (not (string=? (text (hash-ref t 'request_content)) "")))
    (new-object 'HookTask 'ID (id-of t) 'UUID (text (hash-ref t 'uuid)) 'IsSucceed (and (on? (hash-ref t 'is_succeed)) #t) 'IsDelivered (and (on? (hash-ref t 'is_delivered)) #t) 'Delivered (quotient (or (hash-ref t 'delivered) 0) 1000000000) 'PayloadContent (text (hash-ref t 'payload_content))
      'RequestInfo (info-object (hash-ref t 'request_content) '((url . URL) (http_method . HTTPMethod) (headers . Headers) (body . Body))) 'ResponseInfo (if asked? (info-object (hash-ref t 'response_content) '((status . Status) (headers . Headers) (body . Body))) (void)))))

(def (hooks-page rq place rest form)        ; form: #f for a page
  (using (p place : hooked)
    (def (gone) (unless p.repo (p.start!) (put! rq 'EnableFeed #f)) (not-found rq)) ; its title names the organisation
    (def for-new (if (string=? p.link "/admin/hooks") (string-append "/admin/" (symbol->string (car p.whose)) "-hooks") p.link))
    (def (start! title) (p.start!) (put! rq 'Title title 'PageIsSettingsHooks #t 'BaseLink (if (member "new" rest) for-new p.link) 'BaseLinkNew for-new 'WebhookList (map handler-object types)))
    (def (one! t title mark object meta) (start! (tr-text title)) (unless p.repo (put! rq 'EnableFeed #f 'RepoCount "" 'ProjectCount "" 'PackageCount "")) (put! rq mark #t 'HookType (car t) 'WebhookHandler (handler-object t) 'Webhook object 'HookMetadata meta))
    (def (the id) (let (h (hook-by p.whose (whole id))) h))
    (def (history! h) (put! rq 'History (map task-object (recent-tasks h))))
    (def (again given fault meta) (apply wrong! rq fault) (page rq 422 p.one-page))
    (match (cons (if form 'post 'get) rest)
      ((? (lambda _ (webhooks-off?))) (plain 403 "Webhooks are switched off on this server.\n"))
      (['get] (start! p.title) (put! rq 'Description p.description 'Webhooks (map hook-shown (hooks-of p.whose))) (page rq 200 p.list-page))
      (['post "delete"]
       (let (h (the (form-value form "id"))) (if h (begin (delete-hook! h) (sent-on rq p.link "success" (tr-text "repo.settings.webhook_deletion_success"))) (sent-on rq p.link "error" "There is no such webhook."))))
      ([_ type "new"]
       (let (t (assoc type types))
         (cond ((not t) (gone)) ((not form) (one! t "repo.settings.add_webhook" 'PageIsSettingsHooksNew new-hook (void)) (page rq 200 p.one-page))
               (else (let-values (((given fault) (read-form t form)))
                       (if (not fault) (begin (add-hook! p.whose given) (told rq p.link "success" (tr-text "repo.settings.add_hook_success")))
                         (begin (one! t "repo.settings.add_webhook" 'PageIsSettingsHooksNew (given-object 0 0 given) (meta-object type (hash-ref given 'meta))) (again given fault #f))))))))
      ([_ id . more]
       (let* ((h (the id)) (t (and h (assoc (text (hash-ref h 'type)) types))) (here (and h (string-append p.link "/" (number->string (id-of h))))))
         (cond
          ((not h) (gone))
          ((and form (equal? more '("test")) p.repo)
           (let* ((directory (repo-path p.repo)) (home (text (hash-ref p.repo 'default_branch))) (id (branch-commit directory home)))
             (in-transaction (lambda () (try-hook! h (rq-user rq) p.repo (string-append "refs/heads/" home) (or id (nothing-there p.repo)) (short-commit p.repo id))))
             (flash! rq "info" (tr-text "repo.settings.webhook.delivery.success")) (make-answer 200 [] (u8vector))))
          ((and form (= (length more) 2) (string=? (car more) "replay")) (if (replay! h (cadr more)) (told rq here "success" (tr-text "repo.settings.webhook.delivery.success")) (gone)))
          ((pair? more) (gone))
          ((not t) (told rq p.link "error" "This kind of webhook can't be changed on this server yet."))
          ((not form) (one! t "repo.settings.update_webhook" 'PageIsSettingsHooksEdit (hook-shown h) (meta-object (car t) (text (hash-ref h 'meta)))) (history! h) (page rq 200 p.one-page))
          (else
           (let-values (((given fault) (read-form t form)))
             (if (not fault) (begin (in-transaction (lambda () (change-hook! h given))) (told rq here "success" (tr-text "repo.settings.update_hook_success")))
               (begin (one! t "repo.settings.update_webhook" 'PageIsSettingsHooksEdit (given-object (id-of h) (or (hash-ref h 'last_status) 0) given) (meta-object (car t) (hash-ref given 'meta))) (history! h) (again given fault #f))))))))
      (else (gone)))))
(def (given-object id status given) (let (of (cut hash-ref given <>)) (hook-object id (of 'url) (of 'http_method) (of 'content_type) (of 'secret) (of 'events) (of 'is_active) (of 'type) status (of 'header))))

;;; What was typed: => what is kept, and #f or (words mark)

(def (slack-channel? s) (and (rx-find "^#?[a-z0-9_-]{1,80}$" s) #t))
(def (read-form t form)
  (let* ((of (cut form-value form <>)) (kind (cadddr t)) (filter* (of "branch_filter")) (header (if (memq kind '(matrix sourcehut)) (string-append "Bearer " (string-trim (of "access_token"))) (of "authorization_header"))) (fault #f)
         (fault! (lambda (name words) (unless fault (set! fault [(string-append (tr-text (string-append "form." (symbol->string name))) words) (string->symbol (string-append "Err_" (symbol->string name)))]))))
         (needed (lambda (field name) (when (string=? (of field) "") (fault! name (tr-text "form.require_error"))))) (address (lambda (field name) (unless (or (string=? (of field) "") (web-address? (of field))) (fault! name (tr-text "form.url_error" "Url")))))
         (content (lambda () (let (n (whole (of "content_type"))) (when (= n 0) (fault! 'ContentType (tr-text "form.require_error"))) (if (= n 2) 2 1)))) (number (lambda (s) (if (rx-find "^[0-9]{1,9}$" s) (string->number s) 0))))
    (def (kept url method content secret meta)
      (values (hash (url url) (http_method method) (content_type content) (secret secret) (is_active (yes? (of "active"))) (type (car t)) (meta meta) (header header)
                    (events (make-chosen-events (let (e (of "events")) (find (lambda (k) (string=? e (symbol->string k))) '(push_only send_everything choose_events))) filter*
                                                (filter-map (lambda (p) (let (s (symbol->string (car p))) (and (yes? (of (cond ((string=? s "action_run_failure") "action_failure") ((string=? s "action_run_success") "action_success") (else s)))) (car p)))) flags))))
              fault))
    (unless (or (string=? filter* "") (glob filter*)) (fault! 'BranchFilter (tr-text "form.glob_pattern_error" "it can't be read")))
    (when (rx-find "[[:cntrl:]]" header) (fault! 'AuthorizationHeader ": a header has one line only."))
    (unless (memq kind '(telegram matrix packagist)) (needed "payload_url" 'PayloadURL) (address "payload_url" 'PayloadURL))
    (case kind
      ((any) (let (method (of "http_method")) (needed "http_method" 'HTTPMethod) (unless (member method '("" "POST" "GET")) (fault! 'HTTPMethod ": In")) (let (c (content)) (kept (of "payload_url") method c (of "secret") ""))))
      ((post) (let (c (content)) (kept (of "payload_url") "POST" c (of "secret") "")))
      ((chat) (kept (of "payload_url") "POST" 1 "" ""))
      ((slack)
       (let (channel (string-trim (of "channel")))
         (needed "channel" 'Channel) (unless (or fault (slack-channel? channel)) (set! fault [(tr-text "repo.settings.add_webhook.invalid_channel_name") 'Err_Channel]))
         (kept (of "payload_url") "POST" 1 "" (meta-of 'slack [channel (of "username") (of "icon_url") (of "color")]))))
      ((discord)
       (needed "username" 'Username) (when (longer? (of "username") 80) (fault! 'Username (tr-text "form.max_size_error" "80"))) (address "icon_url" 'IconURL) (when (longer? (of "icon_url") 2048) (unless fault (set! fault [(tr-text "repo.settings.discord_icon_url.exceeds_max_length") 'Err_IconURL])))
       (kept (of "payload_url") "POST" 1 "" (meta-of 'discord [(of "username") (of "icon_url")])))
      ((telegram)
       (needed "bot_token" 'BotToken) (needed "chat_id" 'ChatID)
       (kept (string-append "https://api.telegram.org/bot" (path-escape (of "bot_token")) "/sendMessage?chat_id=" (query-escape (of "chat_id")) "&message_thread_id=" (query-escape (of "thread_id"))) "POST" 1 "" (meta-of 'telegram [(of "bot_token") (of "chat_id") (of "thread_id")])))
      ((matrix)
       (needed "homeserver_url" 'HomeserverURL) (address "homeserver_url" 'HomeserverURL) (needed "room_id" 'RoomID) (needed "access_token" 'AccessToken)
       (kept (string-append (of "homeserver_url") "/_matrix/client/v3/rooms/" (path-escape (of "room_id")) "/send/m.room.message") "PUT" 1 "" (meta-of 'matrix [(of "homeserver_url") (of "room_id") (number (of "message_type"))])))
      ((sourcehut)
       (needed "manifest_path" 'ManifestPath) (unless (or fault (manifest-path? (of "manifest_path"))) (set! fault [(tr-text "repo.settings.add_webhook.invalid_path") 'Err_ManifestPath]))
       (needed "visibility" 'Visibility) (unless (member (of "visibility") '("" "PUBLIC" "UNLISTED" "PRIVATE")) (fault! 'Visibility (tr-text "form.in_error" "PUBLIC,UNLISTED,PRIVATE"))) (needed "access_token" 'AccessToken)
       (kept (of "payload_url") "POST" 1 "" (meta-of 'sourcehut [(of "manifest_path") (of "visibility") (yes? (of "secrets"))])))
      ((packagist)
       (needed "username" 'Username) (needed "api_token" 'APIToken) (needed "package_url" 'PackageURL) (address "package_url" 'PackageURL)
       (kept (string-append "https://packagist.org/api/update-package?username=" (query-escape (of "username")) "&apiToken=" (query-escape (of "api_token"))) "POST" 1 "" (meta-of 'packagist [(of "username") (of "api_token") (of "package_url")]))))))

;; one's own: told of all repositories one owns
(define-pages-below! "hooks"
  (lambda (rq u rest form)
    (hooks-page rq (make-hooked (cons 'owner (id-of u)) "/user/settings/hooks" "user/settings/hooks" "user/settings/hook_new" (tr-text "settings") (tr "settings.hooks.desc") #f void) rest form)))
