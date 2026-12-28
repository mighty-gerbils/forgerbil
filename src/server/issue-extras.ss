;;; issue-extras.ss: what the pages' scripts ask about issues and pull requests, as JSON: who wrote some, which one is meant by "#…", the
;;; card shown over a link, how a text was changed, a pull request's commits; and what happens in one as a feed
;;; (routers/web/repo/issue_content_history.go, issue_suggestions.go, issue.go, pull.go, routers/web/feed/issue.go).
(import :std/net/http/server :std/string/misc :std/text/diff (only-in "../text/lists" append-all) "../text/patterns"
        "../template/value" "settings" "locale" "helpers" "db" "model" "git" "web" "issues" (only-in "commits" number-of flag-of)
        (only-in "issue-write" blocked-here? set-ref! id-of pull? delete-issue! pinned after-pin! pending-comment?) (only-in "issue-forms" write? mine? shut-out? forbidden json-answer form-value whole define-action! define-batch! after-delete)
        (only-in "issue-view" issue-by-id define-one-issue-page!) (only-in "pulls" pull-page assign-pull! found-commits) (only-in "reviews" last-review)
        (only-in "api" make-call) (only-in "api-objects" issue-json) (only-in "people-pages" feed-item feeds?) (only-in "release-pages" feed-answer))
(export #t)

(def (answer v) (json-answer 200 v))

;;; Who wrote issues here, for the list's filter: oneself first

(define-issue-page! "posters"
  (lambda (rq repo o mode directory refs pull? rest)
    (let* ((q (string-trim (query rq "q"))) (u (rq-user rq)) (some? (not (string=? q ""))) (word (like q))
           (l (begin
                      (apply rows (string-append "SELECT * FROM user WHERE id IN (SELECT poster_id FROM issue WHERE repo_id = ? AND is_pull = " (if pull? "1" "0") ")"
                                                 (if some? " AND (lower_name LIKE ? ESCAPE '\\' OR lower(full_name) LIKE ? ESCAPE '\\')" "") " ORDER BY name LIMIT 30")
                             (id-of repo) (if some? [(substring word 1 (string-length word)) word] []))))
           (me? (lambda (p) (and u (eqv? (id-of p) (id-of u))))))
      (cond
       ((pair? rest) (not-found rq))
       (else
        (answer (vector "results" (map (lambda (p) (vector "user_id" (id-of p) "username" (hash-ref p 'name) "avatar_link" (whole-link (avatar-link p 0)) "full_name" (if (setting-on? "ui.DEFAULT_SHOW_FULL_NAME" #f) (text (hash-ref p 'full_name)) "")))
                                       (if (or (ormap me? l) (and u (not some?))) (cons u (filter (lambda (p) (not (me? p))) l)) l)))))))))
(def (whole-link s) (if (string-prefix? "/" s) (string-append (app-url) (substring s 1 (string-length s))) s))

;;; What "#…" may mean while somebody writes: the number itself first, then what has the words in its title

(def (suggestions rq repo mode)
  (let* ((q (query rq "q")) (asked (query rq "pull")) (only (and (not (string=? asked "")) (if (flag-of rq "pull") 'pulls 'issues))) (issues? (can? mode repo 2 1)) (pulls? (can? mode repo 3 1))
         (issues? (and issues? (not (eq? only 'pulls)))) (pulls? (and pulls? (not (eq? only 'issues)))) (kinds (cond ((and issues? pulls?) "") (pulls? " AND is_pull = 1") (else " AND is_pull = 0")))
         (n (let (m (rx-find "^[0-9]{1,9}$" q)) (and m (string->number q)))) (exact (and n (row (string-append "SELECT * FROM issue WHERE repo_id = ? AND \"index\" = ?" kinds) (id-of repo) n)))
         (others (if (string=? q "") (rows (string-append "SELECT * FROM issue WHERE repo_id = ?" kinds " ORDER BY updated_unix DESC, id LIMIT 5") (id-of repo))
                   (rows (string-append "SELECT * FROM issue WHERE repo_id = ? AND id <> ? AND name LIKE ? ESCAPE '\\'" kinds " ORDER BY updated_unix DESC, \"index\" DESC LIMIT " (if exact "4" "5")) (id-of repo) (if exact (id-of exact) 0) (like q)))))
    (if (not (or issues? pulls?)) (not-found rq)
      (answer (map (lambda (i)
                     (let (title (text (hash-ref i 'name)))
                       (vector "number" (hash-ref i 'index) "state" (if (on? (hash-ref i 'is_closed)) "closed" "open") "title" title "is_pr" (pull? i)
                               "merged" (and (pull? i) (on? (value "SELECT has_merged FROM pull_request WHERE issue_id = ?" (id-of i)))) "draft" (and (pull? i) (work-in-progress title) #t))))
                   (if exact (cons exact others) others))))))
(issue-suggestions suggestions)

;;; The card over a link to one: what the API says of it, to who sees it here

(def (issue-card rq repo mode i) (answer (issue-json (make-call #f (rq-user rq) #f 'all 'password (user-by-id (hash-ref repo 'owner_id)) repo mode []) i repo)))

;;; How a text was changed. comment: its number, 0 for the issue's own text. A remark that isn't sent yet is its writer's alone.

(def (comment-shown i id u)                 ; => a row, 'none for the issue itself, or #f
  (if (zero? id) 'none
    (let (c (row "SELECT * FROM comment WHERE id = ? AND issue_id = ?" id (id-of i))) (and c (or (not (pending-comment? c)) (and u (eqv? (id-of u) (hash-ref c 'poster_id)))) c))))
(def (versions-by-comment i u)
  (filter (lambda (r) (comment-shown i (hash-ref r 'comment_id) u)) (rows "SELECT comment_id, count(*) AS n FROM issue_content_history WHERE issue_id = ? GROUP BY comment_id HAVING count(*) > 1 ORDER BY comment_id" (id-of i))))
(def (may-drop? u repo mode i c version)
  (or (at-least? mode 4) (can? mode repo (if (pull? i) 3 2) 2)
      (and u (or (eqv? (id-of u) (hash-ref (if (eq? c 'none) i c) 'poster_id)) (eqv? (id-of u) (hash-ref version 'poster_id))))))
(def (version-line r)
  (let* ((deleted? (on? (hash-ref r 'is_deleted))) (name (text (hash-ref r 'user_name))) (full (string-trim (text (hash-ref r 'full_name)))) (shown (if (and (setting-on? "ui.DEFAULT_SHOW_FULL_NAME" #f) (not (string=? full ""))) full name))
         (did (tr-text (if (on? (hash-ref r 'is_first_created)) "repo.issues.content_history.created" "repo.issues.content_history.edited")))
         (line (string-append (go-text (avatar-html (html-text (if (string=? name "") "/assets/img/avatar_default.png" (string-append "/user/avatar/" (path-escape name) "/0"))) 28 "ui avatar tw-align-middle tw-mr-2" shown))
                              "<strong>" (html-text shown) "</strong> " (if deleted? (string-append "<span data-history-is-deleted='1'>" did "</span>") did) " " (go-text (time-since (hash-ref r 'edited_unix))))))
    (vector "name" (if deleted? (string-append "<s>" line "</s>") line) "value" (hash-ref r 'id))))
(def (changes-shown before after)
  (string-append "<pre class='chroma'>"
    (string-concatenate (map (lambda (d) (let (s (html-text (cdr d))) (case (car d) ((insert) (string-append "<span class='gi'>" s "</span>")) ((delete) (string-append "<span class='gd'>" s "</span>")) (else s))))
                             (diff-cleanup-efficiency (diff-cleanup-semantic (string-diff before after timeout: 1)))))
    "</pre>"))
(def (history-page rq repo mode i rest)
  (let ((u (rq-user rq)) (what (if (= (length rest) 1) (car rest) "")))
    (cond
     ((string=? what "overview")
      (answer (vector "i18n" (vector "textEdited" (tr-text "repo.issues.content_history.edited") "textDeleteFromHistory" (tr-text "repo.issues.content_history.delete_from_history") "textDeleteFromHistoryConfirm" (tr-text "repo.issues.content_history.delete_from_history_confirm") "textOptions" (tr-text "repo.issues.content_history.options"))
                      "editedHistoryCountMap" (list->vector (append-all (map (lambda (r) [(number->string (hash-ref r 'comment_id)) (hash-ref r 'n)]) (versions-by-comment i u)))))))
     ((string=? what "list")
      (let (id (number-of rq "comment_id"))
        (answer (vector "results" (if (comment-shown i id u)
                                    (map version-line (rows "SELECT h.id, h.edited_unix, h.is_first_created, h.is_deleted, u.name AS user_name, u.full_name FROM issue_content_history h LEFT JOIN user u ON u.id = h.poster_id WHERE h.issue_id = ? AND h.comment_id = ? ORDER BY h.edited_unix DESC, h.id DESC" (id-of i) id))
                                    [])))))
     ((string=? what "detail")
      (let* ((id (number-of rq "history_id")) (h (row "SELECT * FROM issue_content_history WHERE id = ? AND issue_id = ?" id (id-of i))) (c (and h (comment-shown i (hash-ref h 'comment_id) u))))
        (if (not c) (json-answer 404 (vector "message" "Can not find the content history"))
          (let (before (row "SELECT * FROM issue_content_history WHERE issue_id = ? AND comment_id = ? AND is_deleted = 0 AND (edited_unix < ? OR (edited_unix = ? AND id < ?)) ORDER BY edited_unix DESC, id DESC LIMIT 1" (id-of i) (hash-ref h 'comment_id) (hash-ref h 'edited_unix) (hash-ref h 'edited_unix) id))
            (answer (vector "canSoftDelete" (and (may-drop? u repo mode i c h) #t) "historyId" id "prevHistoryId" (if before (id-of before) 0) "diffHtml" (changes-shown (if before (text (hash-ref before 'content_text)) "") (text (hash-ref h 'content_text)))))))))
     (else (not-found rq)))))
(issue-parts (lambda (rq repo mode i rest) (if (string=? (car rest) "info") (if (null? (cdr rest)) (issue-card rq repo mode i) (not-found rq)) (history-page rq repo mode i (cdr rest)))))
(define-action! "content-history"
  (lambda (rq u repo o mode directory i form rest)
    (let* ((id (whole (form-value form "comment_id"))) (h (row "SELECT * FROM issue_content_history WHERE id = ? AND issue_id = ? AND comment_id = ?" (whole (form-value form "history_id")) (id-of i) id)) (c (and h (comment-shown i id u))))
      (cond
       ((not (and (equal? rest '("soft-delete")) c)) (not-found rq))
       ((not (may-drop? u repo mode i c h)) (json-answer 403 (vector "message" "Can not delete the content history")))
       (else (run! "UPDATE issue_content_history SET is_deleted = 1, content_text = '' WHERE id = ?" (id-of h)) (answer (vector "ok" #t)))))))

;;; A pull request's commits, to choose some of

(define-one-issue-page! "commits-list"
  (pull-page
   (lambda (rq repo o mode directory refs i issue rest)
     (let (f (assign-pull! rq repo o mode directory refs i issue))
       (if (not f) (not-found rq)
         (let ((ids (found-commits f)) (last (and (rq-user rq) (last-review i (id-of (rq-user rq)) "1, 2, 3"))))
           (answer (vector "commits" (filter-map (lambda (id c) (and c (vector "summary" (let (s (string-trim (commit-message c))) (substring s 0 (or (string-index s #\newline) (string-length s)))) "committer_or_author_name" (commit-author-name c) "id" id "short_sha" (substring id 0 10) "time" (rfc3339 (make-moment (commit-author-time c) (commit-author-zone c)))))) ids (read-commits directory ids))
                           "last_review_commit_sha" (if last (text (hash-ref last 'commit_id)) "")
                           "locale" (vector "lang" (language) "select_commit_hold_shift_for_range" (tr-text "repo.pulls.select_commit_hold_shift_for_range") "show_all_commits" (tr-text "repo.pulls.show_all_commits") "show_changes_since_your_last_review" (tr-text "repo.pulls.show_changes_since_your_last_review")
                                             "stats_num_commits" (go-text (field (locale) 'TrN [(length ids) "repo.activity.git_stats_commit_1" "repo.activity.git_stats_commit_n" (length ids)])))))))))))

;;; The branch or tag an issue is about, chosen beside it: one that is there, or none

(define-action! "ref"
  (lambda (rq u repo o mode directory i form rest)
    (let ((ref (string-trim (form-value form "ref"))) (old (text (hash-ref i 'ref))))
      (cond
       ((pair? rest) (not-found rq))
       ((or (pull? i) (not (or (mine? u i) (write? mode repo i))) (shut-out? mode repo i) (blocked-here? u repo i)) (forbidden))
       ((string=? ref old) (answer (vector "ref" ref)))
       ((not (or (string=? ref "") (and (can? mode repo 1 1) (assoc ref (all-refs directory))))) (json-answer 422 (vector "message" "There is no such branch or tag.")))
       (else (set-ref! u repo i ref) (answer (vector "ref" ref)))))))

;;; Several at once, by the list: administrators here only

(define-batch! "delete"
  (lambda (rq u repo o mode directory issues form)
    (if (not (at-least? mode 3)) (not-found rq)
      (begin
        (for-each (lambda (i) (let (i (issue-by-id (id-of i))) (when i (when (> (pinned i) 0) (after-pin! i "- 1" (pinned i))) (delete-issue! i) ((after-delete) directory i)))) issues)
        (answer (vector "ok" #t))))))

;;; What happens in one, for a feed reader

(def (issue-feed rq repo i atom?)
  (let* ((u (rq-user rq)) (n (number->string (hash-ref i 'index))) (name (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name) (if (pull? i) "!" "#") n)) (poster (user-by-id (hash-ref i 'poster_id)))
         (l (rows "SELECT * FROM action WHERE repo_id = ? AND user_id = act_user_id AND (content LIKE ? OR content LIKE ?) ORDER BY created_unix DESC, id DESC LIMIT 30" (id-of repo) (string-append "[\"" n "\"%") (string-append n "|%"))))
    (if (not (feeds?)) (not-found rq)
      (feed-answer note?: #t (tr-text (if (pull? i) "repo.rss.pull_feed_title" "repo.rss.issue_feed_title") name (text (hash-ref i 'name))) (string-append (app-url) (let (s (issue-link repo (hash-ref i 'index) (pull? i))) (substring s 1 (string-length s))))
        (tr-text (if (pull? i) "repo.rss.updates_on_pull" "repo.rss.updates_on_issue") name (let (full (string-trim (text (hash-get (or poster ghost-row) 'full_name)))) (if (string=? full "") (display-name (or poster ghost-row)) full)))
        (filter-map (cut feed-item <> u) l) atom?))))
(issue-feeds issue-feed)
