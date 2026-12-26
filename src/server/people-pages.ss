;;; people-pages.ss: people's own pages, /<name> with its tabs, <name>.rss, .atom, .keys, .gpg and .png, following and blocking there, and
;;; what everybody may look through: /explore/repos, users, organizations and topics (routers/web/user/profile.go, routers/web/explore,
;;; routers/web/feed/profile.go). Whom somebody may see is asked of sees-owner?, a hidden one is a 404 like one that isn't there.
(import :std/net/http/server :std/string/misc "../text/patterns"
        (only-in "issues" data) "../template/value" "settings" "locale" "helpers" "db" "model" (only-in "gpg-keys" exported-keys) "web" "page" "sanitize" "markup" "repo" "activity" "org-pages" "orgs" (only-in "code-index" index-on?) "code-search"
        (only-in "issues" set-field! like ghost-row actions-row) (only-in "issue-write" id-of) (only-in "issue-forms" sign-in-first json-answer yes?) (only-in "accounts" keys-of) (only-in "release-pages" feed-answer))
(export name-page name-form explore-page avatar-by-name avatar-by-hash whole-sitemap person-object feed-item feeds? from-follow with-person counts! assign-card! owner-code)

(def (admin? u) (and u (on? (hash-ref u 'is_admin))))
(def (same? a b) (and a b (eqv? (id-of a) (id-of b))))
(def (person-object u)
  (let ((x (user-object u)) (of (cut hash-ref u <>)))
    (for-each (lambda (k name) (set-field! x k (text (of name)))) '(Website Location Description) '(website location description))
    (for-each (lambda (k v) (set-field! x k v)) '(CreatedUnix UpdatedUnix KeepActivityPrivate NumStars GetPronouns HasMemberWithUserID)
              [(of 'created_unix) (of 'updated_unix) (on? (of 'keep_activity_private)) (or (of 'num_stars) 0) (lambda (signed?) (if (and (on? (of 'keep_pronouns_private)) (not signed?)) "" (text (of 'pronouns)))) (lambda (_ id) (and (member-of? id (of 'id)) #t))])
    x))
;; who is called that and may be seen, or went by that name: body gets the row
(def (with-person rq name rest body)
  (let ((u (user-by-name name)) (me (rq-user rq)))
    (cond ((and u (sees-owner? me u)) (body u))
          (u (not-found rq))
          ((value "SELECT redirect_user_id FROM user_redirect WHERE lower_name = ?" (string-downcase name))
           => (lambda (id) (let (now (user-by-id id)) (if (and now (sees-owner? me now)) (make-answer 307 (list (cons "Location" (string-append "/" (path-escape (hash-ref now 'name)) rest)) '("X-Frame-Options" . "SAMEORIGIN")) (u8vector)) (not-found rq)))))
          (else (not-found rq)))))

(def endings '(".png" ".keys" ".gpg" ".rss" ".atom"))
(def (name-page rq name)
  (let ((end (find (cut string-suffix? <> name) endings)) (accept (or (header rq "Accept") "")))
    (cond
     (end
      (let (kind (string->symbol (substring end 1 (string-length end))))
        (if (and (memq kind '(rss atom)) (not (feeds?))) (not-found rq)
          (with-person rq (substring name 0 (- (string-length name) (string-length end))) end
            (lambda (u) (case kind ((png) (redirect (avatar-link u 0))) ((keys) (keys-page u)) ((gpg) (gpg-page u)) (else (person-feed rq u (eq? kind 'atom)))))))))
     (else
      (with-person rq name ""
        (lambda (u)
          (cond ((and (feeds?) (text-at accept "application/rss+xml")) (person-feed rq u #f)) ((and (feeds?) (text-at accept "application/atom+xml")) (person-feed rq u #t))
                ((organization? u) (org-home rq name)) (else (profile rq u)))))))))
(def (feeds?) (setting-on? "other.ENABLE_FEED" #t))
;; /avatar/<md5 of an address>, which pages with federated pictures name
(def (avatar-by-hash rq hash)
  (let* ((size (let (s (query rq "size")) (if (rx-find "^[0-9]{1,4}$" s) (min 2048 (string->number s)) 0))) (email (value "SELECT email FROM email_hash WHERE hash = ?" (string-downcase hash))) (u (and email (owner-of-address email))))
    (redirect (or (hash-picture (string-downcase hash) size) (if (and u (sees-owner? (rq-user rq) u)) (avatar-link u size) default-picture)))))
(def (avatar-by-name rq name size) (with-person rq name "" (lambda (u) (redirect (avatar-link u (min 2048 (or (and (rx-find "^[0-9]{1,5}$" size) (string->number size)) 0)))))))

;;; Keys, as other machines ask for them

(def (keys-page u)                          ; without what is written behind them: often an e-mail address
  (let (l (filter-map (lambda (k) (let (m (rx-find "^\\s*(\\S+ \\S+)" (text (hash-ref k 'content)))) (and m (cadr m)))) (keys-of u)))
    (plain 200 (if (null? l) "# Note: This user hasn't uploaded any SSH keys.\n" (joined (append l [""]) "\n")))))
(def (gpg-page u) (plain 200 (exported-keys (id-of u))))

;;; The card with their picture

(def (blocked-by? me u) (and me (value "SELECT id FROM forgejo_blocked_user WHERE user_id = ? AND block_id = ?" (id-of me) (id-of u)) #t))
;; people as viewer may see them, whose accounts these are: in a list of followers say
(def (visible-to viewer)
  (cond ((not viewer) ["user.visibility = 0"]) ((admin? viewer) ["1 = 1"]) ((on? (hash-ref viewer 'is_restricted)) ["user.visibility = 0"])
        (else (let (id (id-of viewer)) ["(user.visibility <> 2 OR user.id = ? OR user.id IN (SELECT user_id FROM follow WHERE follow_id = ?) OR user.id IN (SELECT uid FROM team_user WHERE org_id IN (SELECT org_id FROM team_user WHERE uid = ?)) OR user.id IN (SELECT org_id FROM team_user WHERE uid = ?))" id id id id]))))
(def (from-follow u viewer followers?)      ; => (sql value …)
  (let (seen (visible-to viewer))
    (cons* (string-append " FROM user JOIN follow ON user.id = follow." (if followers? "user_id WHERE follow.follow_id" "follow_id WHERE follow.user_id") " = ? AND user.type " (if followers? "= 0" "IN (0, 1)") " AND " (car seen)) (id-of u) (cdr seen))))
(def (count-of-follow q) (apply value (string-append "SELECT count(*)" (car q)) (cdr q)))
(def (counts! rq u me)                      ; how much somebody has, for the head of their pages
  (let (id (id-of u))
    (put! rq 'RepoCount (let-values (((seen values*) (readable-condition me))) (apply value (string-append "SELECT count(*) FROM repository WHERE owner_id = ? AND (" seen ")") id values*))
      'ProjectCount (value "SELECT count(*) FROM project WHERE owner_id = ? AND type = 1 AND is_closed = 0" id) 'PackageCount (value "SELECT count(*) FROM package WHERE owner_id = ? AND is_internal = 0 AND id IN (SELECT package_id FROM package_version WHERE is_internal = 0)" id))))
(def (assign-card! rq u)
  (let* ((me (rq-user rq)) (all? (and me (or (admin? me) (same? me u)))) (x (person-object u))
         (orgs (rows (string-append "SELECT * FROM user WHERE type = 1 AND id IN (SELECT org_id FROM org_user WHERE uid = ?" (if all? "" " AND is_public = 1") ")" (cond (all? "") (me " AND visibility IN (0, 1)") (else " AND visibility = 0")) " ORDER BY lower_name") (id-of u))) (about (text (hash-ref u 'description))) (map-url (setting "service.USER_LOCATION_MAP_URL" "https://www.openstreetmap.org/search?query=")))
    (put! rq 'ContextUser x 'IsPackageEnabled (setting-on? "packages.ENABLED" #t) 'IsRepoIndexerEnabled (index-on?) 'EnableFeed (feeds?) 'FeedURL (field x 'HomeLink []) 'IsModerationEnabled (setting-on? "moderation.ENABLED" #f)
      'IsBlocked (blocked-by? me u) 'IsFollowing (following? me u) 'ShowUserEmail (and me (setting-on? "ui.SHOW_USER_EMAIL" #t) (not (string=? (text (hash-ref u 'email)) "")) (not (on? (hash-ref u 'keep_email_private))))
      'OpenIDs (map (lambda (r) (new-object 'UserOpenID 'URI (hash-ref r 'uri) 'Show (on? (hash-ref r 'show)))) (rows "SELECT uri, \"show\" FROM user_open_id WHERE uid = ? ORDER BY id" (id-of u)))
      'Orgs (map person-object orgs) 'HasOrgsVisible (and (ormap (cut sees-owner? me <>) orgs) #t)
      'Badges (map (lambda (b) (new-object 'Badge 'ImageURL (text (hash-ref b 'image_url)) 'Description (text (hash-ref b 'description)))) (rows "SELECT badge.* FROM badge JOIN user_badge ON user_badge.badge_id = badge.id WHERE user_badge.user_id = ? ORDER BY user_badge.id" (id-of u)))
      'NumFollowers (count-of-follow (from-follow u me #t)) 'NumFollowing (count-of-follow (from-follow u me #f)))
    (unless (string=? map-url "") (put! rq 'ContextUserLocationMapURL (string-append map-url (query-escape (text (hash-ref u 'location))))))
    (unless (string=? about "") (put! rq 'RenderedDescription (marked-text about)))
    x))

;;; The page: ?tab=overview, repositories, stars, watching, followers, following, activity

(def (profile rq u)
  (let* ((me (rq-user rq)) (x (assign-card! rq u)) (mine? (same? me u)) (tab (begin (show-profile! rq u me) (let ((s (query rq "tab")) (readme? (hash-get (rq-data rq) 'ProfileReadme))) (if (member s '("" "overview")) (if readme? "overview" "repositories") s))))
         (sort (order-asked rq (usual-order))) (at (page-number rq)) (size (size-of "ui.user.REPO_PAGING_NUM" "15")) (id (id-of u)))
    (let-values (((q language set) (filters! rq sort)))
      (def (listed! wanted) (repos-found! rq me wanted sort q language set size at (yes? (query rq "topic"))))
      (def (cards! followers? titles none)
        (let* ((l (from-follow u me followers?)) (total (count-of-follow l)))
          (put! rq 'CardsTitle (tr-text (if (= total 1) (car titles) (cadr titles))) 'CardsNoneMsg none
            'Cards (map person-object (apply rows (string-append "SELECT user.*" (car l) " ORDER BY follow.id LIMIT ? OFFSET ?") (append (cdr l) [size (* size (- at 1))]))))
          total))
      (let* ((feed-size (size-of "ui.FEED_PAGING_NUM" "20")) (date (query rq "date"))
             (total (cond
                     ((string=? tab "followers") (cards! #t '("user.followers.title.one" "user.followers.title.few") (tr-text (if mine? "followers.incoming.list.self.none" "followers.incoming.list.none"))))
                     ((string=? tab "following") (cards! #f '("user.following.title.one" "user.following.title.few") (if mine? (tr-text "followers.outgoing.list.self.none") (tr-text "followers.outgoing.list.none" (hash-ref u 'name)))))
                     ((string=? tab "activity") (activity! rq u me date feed-size at))
                     ((string=? tab "stars") (put! rq 'PageIsProfileStarList #t) (listed! [["id IN (SELECT repo_id FROM star WHERE uid = ?)" id]]))
                     ((string=? tab "watching") (listed! [["id IN (SELECT repo_id FROM watch WHERE user_id = ? AND (watch_selection_issues OR watch_selection_pull_requests OR watch_selection_releases))" id]]))
                     ((string=? tab "overview") 0)
                     (else (listed! [["owner_id = ?" id]])))))
        (counts! rq u me)
        (put! rq 'Title (field x 'DisplayName []) 'PageIsUserProfile #t 'OpenGraphTitle (field x 'DisplayName []) 'OpenGraphType "profile" 'OpenGraphImageURL (field x 'AvatarLink [(void)]) 'OpenGraphURL (field x 'HTMLURL []) 'OpenGraphDescription (text (hash-ref u 'description))
          'TabName tab 'HasProfileReadme (and (hash-get (rq-data rq) 'ProfileReadme) #t) 'Total total
          'Page (pagination total (if (string=? tab "activity") feed-size size) at 5
                  (list-params sort q (append [(string-append "tab=" (query-escape tab))] (cond ((member tab '("followers" "following" "projects")) []) ((string=? tab "activity") [(string-append "date=" (query-escape date))]) (else [(string-append "language=" (query-escape language))]))) set)))
        (page rq 200 "user/profile")))))
(def (activity! rq u me date size at)
  (let* ((all? (and me (or (admin? me) (same? me u)))) (day (and (rx-find "^\\d{4}-\\d{2}-\\d{2}$" date) (day-start date))))
    (put! rq 'Date date)
    (when (setting-on? "service.ENABLE_USER_HEATMAP" #t)
      (if (or all? (not (on? (hash-ref u 'keep_activity_private)))) (let-values (((from given) (feed-by u me " AND action.created_unix >= ?" (- (current-seconds) 32054400)))) (show-heatmap! rq from given)) (put! rq 'HeatmapData [] 'HeatmapTotalContributions 0)))
    (let-values (((from given) (apply feed-by u me (string-append (if all? "" " AND action.is_private = 0") (if day " AND action.created_unix >= ? AND action.created_unix <= ?" "")) (if day [day (+ day 86399)] []))))
      (show-feed! rq me from given size at))))

;; POST /<name>?action=follow, unfollow, block, unblock: the card again
(def (name-form rq name)
  (let (me (rq-user rq))
    (if (not me) (sign-in-first rq)
      (with-person rq name ""
        (lambda (u)
          (let ((action (let (s (query rq "action")) (if (string=? s "") (form-value (form rq) "action") s))) (id (id-of u)) (mine (id-of me)))
            (cond
             ((organization? u) (if (member action '("block" "unblock")) (json-answer 400 (go-map 'errorMessage (string-append "Action \"" action "\" failed") 'renderFormat "text")) (org-follow rq name)))
             ((or (not (member action '("follow" "unfollow" "block" "unblock"))) (and (string=? action "block") (same? me u))) (plain 400 (string-append "Action \"" action "\" failed\n")))
             (else
              (let (kept-out? (and (string=? action "follow") (value "SELECT id FROM forgejo_blocked_user WHERE (user_id = ? AND block_id = ?) OR (user_id = ? AND block_id = ?)" id mine mine id)))
                (unless kept-out?
                  (in-transaction (lambda () (case (string->symbol action) ((follow) (follow! mine id)) ((unfollow) (unfollow! mine id)) ((block) (block! me id)) (else (unblock! me id))))))
                (assign-card! rq (user-by-id id)) (put! rq 'IsHTMX #t)
                (when kept-out? (put! rq 'Flash (new-object 'Flash 'ErrorMsg (tr-text "user.follow_blocked_user"))))
                (page rq 200 "shared/user/profile_big_avatar"))))))))))

;;; What they did, for a feed reader

(def (without-tags s)                       ; html as plain text, links as their words
  (let (s (rx-replace* "<[^>]*>" s ""))
    (string-trim (rx-replace* "\\s+" (foldl (lambda (p s) (text-subst s (car p) (cdr p))) s '(("&lt;" . "<") ("&gt;" . ">") ("&#34;" . "\"") ("&quot;" . "\"") ("&#39;" . "'") ("&amp;" . "&"))) " "))))
(def (person-feed rq u atom?)
  (let* ((me (rq-user rq)) (all? (and me (or (admin? me) (same? me u)))) (date (query rq "date")) (day (and (rx-find "^\\d{4}-\\d{2}-\\d{2}$" date) (day-start date))) (about (text (hash-ref u 'description))))
    (let-values (((from given) (apply feed-by u me (string-append (if all? "" " AND action.is_private = 0") (if day " AND action.created_unix >= ? AND action.created_unix <= ?" "")) (if day [day (+ day 86399)] []))))
      (feed-answer note?: #t (tr-text "home.feed_of" (let (full (string-trim (text (hash-ref u 'full_name)))) (if (string=? full "") (hash-ref u 'name) full))) (string-append (app-url) (path-escape (hash-ref u 'name))) (if (string=? about "") "" (go-text (marked-text about)))
        (filter-map (cut feed-item <> me) (apply rows (string-append "SELECT action.*" from " ORDER BY action.created_unix DESC, action.id DESC LIMIT ?") (append given [30]))) atom?))))
(def (after s p) (if (string-prefix? p s) (substring s (string-length p) (string-length s)) s))
(def (feed-item a me)
  (let* ((of (cut hash-ref a <>)) (u (or (user-by-id (of 'act_user_id)) (if (eqv? (of 'act_user_id) -2) actions-row ghost-row))) (repo (repo-by-id (of 'repo_id))) (base (string-append (app-url) (after (repo-link repo) "/"))) (short (string-append (ellipsis (hash-ref repo 'owner_name) 20) "/" (ellipsis (hash-ref repo 'name) 33)))
         (content (text (of 'content))) (ref (text (of 'ref_name))) (branch (after ref "refs/heads/")) (tag (after ref "refs/tags/")) (info (infos content)) (nth (lambda (n) (if (> (length info) n) (list-ref info n) ""))) (k (kind (of 'op_type)))
         (issue (string-append base "/issues/" (path-escape (nth 0)))) (pull (string-append base "/pulls/" (path-escape (nth 0)))) (comment (and (on? (of 'comment_id)) (row "SELECT c.*, i.\"index\" AS number, i.is_pull AS pull FROM comment c JOIN issue i ON i.id = c.issue_id WHERE c.id = ?" (of 'comment_id))))
         (at-comment (and comment (string-append base (if (on? (hash-ref comment 'pull)) "/pulls/" "/issues/") (number->string (hash-ref comment 'number)) "#issuecomment-" (number->string (id-of comment)))))
         (words (lambda (key . args) (go-text (apply tr key args)))) (name-of (lambda _ (text (value "SELECT name FROM issue WHERE repo_id = ? AND \"index\" = ?" (id-of repo) (or (string->number (nth 0)) 0)))))
         (rendered (lambda (s) (go-text (let (h (markdown->html s (make-links (repo-link repo) "" "" #f) (reference-names repo me (repo-path repo) #f) comment?: #t)) (or h (html-text s)))))))
    (def (item link extra desc (html #f) (id #f))
      (vector (without-tags (string-append (html-text (display-name u)) "  " extra)) link desc (string-append (number->string (of 'id)) ": " link) (of 'created_unix) (display-name u) (cdr (mail-name u)) (if (and html (not (string=? html ""))) html (sanitize desc))))
    (def (about-issue key link desc) (item (or at-comment link) (words key link (nth 0) short) desc))
    (def (said) (let (s (let (s (nth 1)) (if (and (string-suffix? "…" s) comment) (text (hash-ref comment 'content)) s))) (if (string=? s "") (name-of) (string-append (name-of) "\n\n" (rendered s)))))
    (case (string->symbol k)
      ((create_repo) (item base (words "action.create_repo" base short) "")) ((rename_repo) (item base (words "action.rename_repo" content base short) "")) ((transfer_repo) (item base (words "action.transfer_repo" content base short) ""))
      ((commit_repo mirror_sync_push)
       (let* ((mirror? (string=? k "mirror_sync_push")) (link (string-append base (if mirror? "/src/" "/src/branch/") (path-escape-segments branch))) (p (pushed content)) (l (field p 'Commits [])) (n (field p 'Len []))
              (to (cond ((and (number? n) (> n 1)) (string-append (app-url) (field p 'CompareURL []))) ((and (pair? l) (eqv? n 1)) (string-append base "/commit/" (field (car l) 'Sha1 []))) (else link))))
         (item to (cond (mirror? (words "action.mirror_sync_push" base link branch short)) ((string=? content "") (words "action.create_branch" base link branch short)) (else (words "action.commit_repo" base link branch short)))
               (joined (map (lambda (c) (string-append "<a href=\"" (html-text (string-append base "/commit/" (field c 'Sha1 []))) "\">" (field c 'Sha1 []) "</a>\n" (html-text (first-line (field c 'Message []))))) l) "\n\n"))))
      ((create_issue) (item issue (words "action.create_issue" issue (nth 0) short) (joined (append info (make-list (max 0 (- 3 (length info))) "")) "#") (rendered (text (value "SELECT content FROM issue WHERE repo_id = ? AND \"index\" = ?" (id-of repo) (or (string->number (nth 0)) 0))))))
      ((create_pull_request) (item pull (words "action.create_pull_request" pull (nth 0) short) (joined (append info (make-list (max 0 (- 3 (length info))) "")) "#") (rendered (text (value "SELECT content FROM issue WHERE repo_id = ? AND \"index\" = ?" (id-of repo) (or (string->number (nth 0)) 0))))))
      ((push_tag) (let (link (string-append base "/src/tag/" (path-escape-segments tag))) (item link (words "action.push_tag" base link tag short) "")))
      ((comment_issue) (about-issue "action.comment_issue" issue (said))) ((comment_pull) (item (or at-comment pull) (words "action.comment_pull" pull (nth 0) short) (said)))
      ((merge_pull_request auto_merge_pull_request) (item (or at-comment pull) (words (string-append "action." k) pull (nth 0) short) (nth 1)))
      ((close_issue reopen_issue) (about-issue (string-append "action." k) issue (name-of))) ((close_pull_request reopen_pull_request) (about-issue (string-append "action." k) pull (name-of)))
      ((delete_tag) (item base (words "action.delete_tag" base tag short) "")) ((delete_branch) (item base (words "action.delete_branch" base branch short) ""))
      ((mirror_sync_create) (let (link (string-append base "/src/" (path-escape-segments branch))) (item link (words "action.mirror_sync_create" base link branch short) ""))) ((mirror_sync_delete) (item base (words "action.mirror_sync_delete" base branch short) ""))
      ((approve_pull_request) (about-issue "action.approve_pull_request" pull (said))) ((reject_pull_request) (about-issue "action.reject_pull_request" pull (said)))
      ((publish_release) (let (link (string-append base "/releases/tag/" (path-escape-segments branch))) (item link (words "action.publish_release" base link short content) "")))
      ((pull_review_dismissed) (item (or at-comment pull) (words "action.review_dismissed" pull (nth 0) short (nth 1)) (string-append (tr-text "action.review_dismissed_reason") "\n\n" (nth 2))))
      (else #f))))
(def (mail-name u) (cons (display-name u) (if (on? (hash-ref u 'keep_email_private)) (string-append (hash-ref u 'lower_name) "@" (setting "service.NO_REPLY_ADDRESS" (string-append "noreply." (setting "server.DOMAIN" "localhost")))) (text (hash-ref u 'email)))))

;;; /explore

(def (off? what) (setting-on? (string-append "service.explore." what) #f))
(def (explore-page rq rest)
  (cond
   ((and (not (rq-user rq)) (off? "REQUIRE_SIGNIN_VIEW")) (sign-in-first rq))
   ((null? rest) (redirect "/explore/repos"))
   (else
    (put! rq 'Title (tr-text "explore") 'PageIsExplore #t 'UsersPageIsDisabled (off? "DISABLE_USERS_PAGE") 'OrganizationsPageIsDisabled (off? "DISABLE_ORGANIZATIONS_PAGE") 'CodePageIsDisabled (or (code-search-off?) (off? "DISABLE_CODE_PAGE")) 'IsRepoIndexerEnabled (index-on?))
    (match rest
      (["repos"] (explore-repos rq)) (["users"] (if (off? "DISABLE_USERS_PAGE") (redirect "/explore") (explore-people rq #f))) (["organizations"] (if (off? "DISABLE_ORGANIZATIONS_PAGE") (redirect "/explore") (explore-people rq #t)))
      (["code"] (if (or (code-search-off?) (off? "DISABLE_CODE_PAGE")) (redirect "/explore") (explore-code rq))) (["topics" "search"] (topics-found rq))
      (["repos" (? (cut string-prefix? "sitemap-" <>) s)] (sitemap rq s #f)) (["users" (? (cut string-prefix? "sitemap-" <>) s)] (if (off? "DISABLE_USERS_PAGE") (not-found rq) (sitemap rq s #t)))
      (else (not-found rq))))))
(def (explore-code rq) (put! rq 'PageIsExploreCode #t 'PageIsViewCode #t) (code-found! rq "1 = 1") (page rq 200 "explore/code"))
;; /<name>/-/code: in the repositories of one person or organisation
(def (owner-code rq name)
  (with-person rq name "/-/code"
    (lambda (u)
      (let (me (rq-user rq))
        (if (code-search-off?) (redirect (string-append "/" (path-escape (hash-ref u 'name))))
          (begin
            (if (organization? u) (assign-org! rq (the-org rq name)) (begin (assign-card! rq u) (show-profile! rq u me) (counts! rq u me)))
            (if (not (or (not (organization? u)) (admin? me) (hash-get (rq-data rq) 'CanReadCode))) (not-found rq)
              (begin (put! rq 'IsCodePage #t 'Title (tr-text "explore.code")) (code-found! rq "owner_id = ?" (id-of u)) (page rq 200 "user/code")))))))))
(def (explore-repos rq)
  (let* ((s (query rq "sort")) (sort (cond ((string=? s "") (usual-order)) ((assoc s orders) s) (else "recentupdate"))) (relevant? (if (assoc "only_show_relevant" (rq-query rq)) (yes? (query rq "only_show_relevant")) (setting-on? "ui.ONLY_SHOW_RELEVANT_REPOS" #f))) (topic? (yes? (query rq "topic"))) (size (size-of "ui.EXPLORE_PAGING_NUM" "20")) (at (page-number rq)))
    (let*-values (((q language set) (filters! rq sort))
                  ((total) (repos-found! rq (rq-user rq)
                             (append (if relevant? [["((coalesce(CAST(topics AS TEXT), 'null') NOT IN ('null', '[]') OR description <> '' OR avatar <> '') AND is_empty = 0)"]] []) (if (and relevant? (not (assoc "fork" set))) [["is_fork = 0"]] []) [["1 = 1"]])
                             sort q language set size at topic?)))
      (put! rq 'PageIsExploreRepositories #t 'OnlyShowRelevant relevant? 'TopicOnly topic?
        'Page (pagination total size at 5 (list-params sort q [(string-append "topic=" (if topic? "true" "false")) (string-append "language=" (query-escape language)) (string-append "only_show_relevant=" (if relevant? "true" "false"))] set)))
      (page rq 200 "explore/repos"))))

(def people-orders '(("newest" . "user.created_unix DESC") ("oldest" . "user.created_unix") ("alphabetically" . "user.name") ("reversealphabetically" . "user.name DESC")))
;; who may be found by viewer => (sql value …)
(def (findable orgs? viewer)
  (cond ((not viewer) [(string-append "user.type " (if orgs? "= 1" "IN (0, 5) AND user.is_active = 1") " AND user.visibility = 0")])
        (else (cons (string-append "user.type " (if orgs? "= 1" "IN (0, 5) AND user.is_active = 1") (if (admin? viewer) "" (string-append " AND (user.id = ? OR user.id IN (SELECT org_id FROM org_user WHERE uid = ?)" (if (on? (hash-ref viewer 'is_restricted)) "" " OR user.visibility IN (0, 1)") ")")))
                    (if (admin? viewer) [] [(id-of viewer) (id-of viewer)])))))
(def (explore-people rq orgs?)
  (let* ((s (query rq "sort")) (sort (if (string=? s "") (if (assoc (usual-order) people-orders) (usual-order) "newest") s)) (order (assoc sort people-orders)) (q (string-trim (query rq "q"))) (size (size-of "ui.EXPLORE_PAGING_NUM" "20")) (at (page-number rq)) (who (findable orgs? (rq-user rq)))
         (from (string-append " FROM user WHERE " (car who) (if (string=? q "") "" " AND (user.lower_name LIKE ? ESCAPE '\\' OR lower(user.full_name) LIKE ? ESCAPE '\\')"))) (given (append (cdr who) (if (string=? q "") [] (let (l (like (string-downcase q))) [l l])))))
    (if (not order) (not-found rq)
      (let (total (apply value (string-append "SELECT count(*)" from) given))
        (put! rq (if orgs? 'PageIsExploreOrganizations 'PageIsExploreUsers) #t 'SortType sort 'Keyword q 'Total total 'ShowUserEmail (setting-on? "ui.SHOW_USER_EMAIL" #t)
          'Users (map person-object (apply rows (string-append "SELECT user.*" from " ORDER BY " (cdr order) (if (string-suffix? "DESC" (cdr order)) ", user.id DESC" ", user.id") " LIMIT ? OFFSET ?") (append given [size (* size (- at 1))]))) 'Page (pagination total size at 5 (list-params sort q [] [])))
        (page rq 200 "explore/users")))))
(def (topics-found rq)                      ; what the box for topics offers
  (let* ((l (like (string-downcase (query rq "q")))) (n (string->number (let (s (query rq "limit")) (if (rx-find "^[0-9]{1,4}$" s) s "0")))) (most (or (string->number (setting "api.MAX_RESPONSE_ITEMS" "50")) 50)) (size (if (zero? n) (min most (or (string->number (setting "api.DEFAULT_PAGING_NUM" "30")) 30)) (min n most))))
    (json-answer 200 (go-map 'topics (map (lambda (t) (vector "id" (id-of t) "topic_name" (hash-ref t 'name) "repo_count" (or (hash-ref t 'repo_count) 0) "created" (rfc3339 (hash-ref t 'created_unix)) "updated" (rfc3339 (hash-ref t 'updated_unix))))
                                          (rows "SELECT * FROM topic WHERE name LIKE ? ESCAPE '\\' ORDER BY repo_count DESC, id LIMIT ? OFFSET ?" l size (* size (- (page-number rq) 1))))))))
;; sitemap-<n>.xml: for search engines, what a visitor sees
(def (whole-sitemap rq)
  (if (not (setting-on? "other.ENABLE_SITEMAP" #t)) (not-found rq)
    (let-values (((seen given) (readable-condition (rq-user rq))) ((size) (size-of "ui.SITEMAP_PAGING_NUM" "20")) ((who) (findable #f #f)))
      (let (parts (lambda (what total) (let loop ((at 0) (n 1)) (if (>= at total) [] (cons (string-append "<sitemap><loc>" (html-text (string-append (app-url) "explore/" what "/sitemap-" (number->string n) ".xml")) "</loc></sitemap>") (loop (+ at size) (+ n 1)))))))
        (make-answer 200 '(("Content-Type" . "text/xml") ("X-Content-Type-Options" . "nosniff"))
          (string->utf8 (string-append "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<sitemapindex xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">"
                          (joined (append (if (off? "DISABLE_USERS_PAGE") [] (parts "users" (apply value (string-append "SELECT count(*) FROM user WHERE " (car who)) (cdr who)))) (parts "repos" (apply value (string-append "SELECT count(*) FROM repository WHERE " seen) given))) "")
                          "</sitemapindex>\n")))))))
(def (sitemap rq s people?)
  (let (m (rx-find "^sitemap-([0-9]{1,6})\\.xml$" s))
    (if (not (and m (setting-on? "other.ENABLE_SITEMAP" #t))) (not-found rq)
      (let ((size (size-of "ui.SITEMAP_PAGING_NUM" "20")) (at (max 1 (string->number (cadr m)))))
        (let-values (((seen given) (readable-condition (rq-user rq))))
          (let* ((who (findable #f (rq-user rq)))
                 (l (if people? (map (lambda (u) (cons (path-escape (hash-ref u 'name)) (hash-ref u 'updated_unix))) (apply rows (string-append "SELECT name, updated_unix FROM user WHERE " (car who) " ORDER BY created_unix DESC, id DESC LIMIT ? OFFSET ?") (append (cdr who) [size (* size (- at 1))])))
                      (map (lambda (r) (cons (after (repo-link r) "/") (hash-ref r 'updated_unix))) (apply rows (string-append "SELECT * FROM repository WHERE " seen " ORDER BY updated_unix DESC, id DESC LIMIT ? OFFSET ?") (append given [size (* size (- at 1))]))))))
            (make-answer 200 '(("Content-Type" . "text/xml") ("X-Content-Type-Options" . "nosniff"))
              (string->utf8 (string-append "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">"
                              (string-concatenate (map (lambda (p) (string-append "<url><loc>" (html-text (string-append (app-url) (car p))) "</loc><lastmod>" (rfc3339 (cdr p)) "</lastmod></url>")) l)) "</urlset>\n")))))))))
