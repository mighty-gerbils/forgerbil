;;; webhooks.ss: webhooks as rows, which of them want what has happened, and what they are told (models/webhook, services/webhook/notifier.go).
;;; It hears of everything through events.ss, inside the transaction of the change: what is to be sent is written there as rows of hook_task,
;;; so it stays or goes with the change. A fault here never harms the change (attempt). hook-sender.ss sends, afterwards.
(import "../text/lists"  :std/string/misc :std/encoding/json
        "../template/value" "settings" "helpers" "db" "events" "git" "model" "glob" "sealed" (only-in "factors" secret-key) (only-in "web" log-line) (only-in "issue-view" issue-by-id unit-config config-on?) (only-in "issue-write" insert! id-of now)
        (only-in "pulls" text-of-config) (only-in "git" branch-commit) (only-in "files" new-uuid) (only-in "api" make-call call-repo call-owner call-mode call-user) "api-objects" (only-in "api-releases" release-json))
(export #t)

(def (webhooks-off?) (setting-on? "security.DISABLE_WEBHOOKS" #f))

;;; The rows

;; what one may be told of, in the order of its JSON, and the same names as Go's fields for the templates
(def flags
  '((create . Create) (delete . Delete) (fork . Fork) (issues . Issues) (issue_assign . IssueAssign) (issue_label . IssueLabel) (issue_milestone . IssueMilestone) (issue_comment . IssueComment) (push . Push) (pull_request . PullRequest)
    (pull_request_assign . PullRequestAssign) (pull_request_label . PullRequestLabel) (pull_request_milestone . PullRequestMilestone) (pull_request_comment . PullRequestComment) (pull_request_review . PullRequestReview) (pull_request_sync . PullRequestSync)
    (pull_request_review_request . PullRequestReviewRequest) (wiki . Wiki) (repository . Repository) (release . Release) (package . Package) (action_run_failure . ActionRunFailure) (action_run_success . ActionRunSuccess)
    (workflow_run_blocked . WorkflowRunBlocked) (workflow_run_cancelled . WorkflowRunCancelled) (workflow_run_failure . WorkflowRunFailure) (workflow_run_running . WorkflowRunRunning) (workflow_run_skipped . WorkflowRunSkipped)
    (workflow_run_success . WorkflowRunSuccess) (workflow_run_waiting . WorkflowRunWaiting) (workflow_job_blocked . WorkflowJobBlocked) (workflow_job_cancelled . WorkflowJobCancelled) (workflow_job_failure . WorkflowJobFailure)
    (workflow_job_running . WorkflowJobRunning) (workflow_job_skipped . WorkflowJobSkipped) (workflow_job_success . WorkflowJobSuccess) (workflow_job_waiting . WorkflowJobWaiting)))
;; the kinds of events, in the order the API lists them, and the flag that lets each through
(def kinds
  (append '((create . create) (delete . delete) (fork . fork) (push . push) (issues . issues) (issue_assign . issue_assign) (issue_label . issue_label) (issue_milestone . issue_milestone) (issue_comment . issue_comment) (pull_request . pull_request)
            (pull_request_assign . pull_request_assign) (pull_request_label . pull_request_label) (pull_request_milestone . pull_request_milestone) (pull_request_comment . pull_request_comment) (pull_request_review_approved . pull_request_review)
            (pull_request_review_rejected . pull_request_review) (pull_request_review_comment . pull_request_comment) (pull_request_sync . pull_request_sync) (wiki . wiki) (repository . repository) (release . release) (package . package)
            (pull_request_review_request . pull_request_review_request))
          (filter-map (lambda (p) (and (let (s (symbol->string (car p))) (or (string-prefix? "action_" s) (string-prefix? "workflow_" s))) (cons (car p) (car p)))) flags)))

;; how: push_only, send_everything or choose_events, or #f; chosen: the flags that are on
(defstruct chosen-events (how filter chosen) final: #t)
(def (parsed s) (let (t (with-catch false (lambda () (string->json s (JSONReadOptions key-as-symbol: #t object-as-hash: #t))))) (if (hash-table? t) t (hash))))
(def (events-of h)
  (let* ((t (parsed (text (hash-ref h 'events)))) (e (hash-get t 'events)) (e (if (hash-table? e) e (hash))))
    (make-chosen-events (find (lambda (k) (eq? (hash-get t k) #t)) '(send_everything choose_events push_only)) (let (f (hash-get t 'branch_filter)) (if (string? f) f "")) (filter-map (lambda (p) (and (eq? (hash-get e (car p)) #t) (car p))) flags))))
(def (events-text e)
  (using (e : chosen-events)
    (go-json (vector "push_only" (eq? e.how 'push_only) "send_everything" (eq? e.how 'send_everything) "choose_events" (eq? e.how 'choose_events) "branch_filter" e.filter
                     "events" (list->vector (append-all (map (lambda (p) [(symbol->string (car p)) (and (memq (car p) e.chosen) #t)]) flags)))))))
(def (wants? e kind)
  (using (e : chosen-events) (or (eq? e.how 'send_everything) (and (eq? e.how 'choose_events) (memq (cdr (assq kind kinds)) e.chosen) #t) (and (eq? e.how 'push_only) (eq? kind 'push)))))
(def (kinds-wanted e) (filter-map (lambda (p) (and (wants? e (car p)) (symbol->string (car p)))) kinds))

(def (seal-header id header) (and (not (string=? header "")) (seal (secret-key) "webhook" "header_authorization_encrypted" id header)))
;; the header Authorization that is sent along, "" when there is none; #f: it was sealed with another SECRET_KEY
(def (header-of h) (let (s (hash-ref h 'header_authorization_encrypted)) (if (and (u8vector? s) (> (u8vector-length s) 0)) (unseal (secret-key) "webhook" "header_authorization_encrypted" (id-of h) s) "")))
;; whose: (repo . id), (owner . id), (default): all that are nobody's, (default only): those that are copied into new repositories, or (system). => a condition, its values
(def (whose-condition whose)
  (case (car whose) ((repo) ["repo_id = ?" (cdr whose)]) ((owner) ["owner_id = ? AND repo_id = 0" (cdr whose)]) ((system) ["repo_id = 0 AND owner_id = 0 AND is_system_webhook = 1"]) (else [(if (pair? (cdr whose)) "repo_id = 0 AND owner_id = 0 AND is_system_webhook = 0" "repo_id = 0 AND owner_id = 0")])))
(def (hooks-of whose) (let (c (whose-condition whose)) (apply rows (string-append "SELECT * FROM webhook WHERE " (car c) " ORDER BY id") (cdr c))))
(def (hook-by whose id) (let (c (whose-condition whose)) (apply row (string-append "SELECT * FROM webhook WHERE " (car c) " AND id = ?") (append (cdr c) [id]))))
;; given: a hash of columns: url http_method content_type secret events is_active type meta, and header
(def (add-hook! whose given)
  (in-transaction
   (lambda ()
     (let* ((of (cut hash-ref given <>)) (at (now))
            (id (insert! "webhook" 'repo_id (if (eq? (car whose) 'repo) (cdr whose) 0) 'owner_id (if (eq? (car whose) 'owner) (cdr whose) 0) 'is_system_webhook (if (eq? (car whose) 'system) 1 0) 'url (of 'url) 'http_method (of 'http_method) 'content_type (of 'content_type)
                         'secret (of 'secret) 'events (events-text (of 'events)) 'is_active (if (of 'is_active) 1 0) 'type (of 'type) 'meta (of 'meta) 'last_status 0 'header_authorization_encrypted #f 'created_unix at 'updated_unix at)))
       (unless (string=? (of 'header) "") (run! "UPDATE webhook SET header_authorization_encrypted = ? WHERE id = ?" (seal-header id (of 'header)) id))
       (row "SELECT * FROM webhook WHERE id = ?" id)))))
(def (change-hook! h given)
  (let (of (cut hash-ref given <>))
    (run! "UPDATE webhook SET url = ?, http_method = ?, content_type = ?, secret = ?, events = ?, is_active = ?, meta = ?, header_authorization_encrypted = ?, updated_unix = ? WHERE id = ?"
          (of 'url) (of 'http_method) (of 'content_type) (of 'secret) (events-text (of 'events)) (if (of 'is_active) 1 0) (of 'meta) (seal-header (id-of h) (of 'header)) (now) (id-of h))
    (row "SELECT * FROM webhook WHERE id = ?" (id-of h))))
(def (delete-hook! h) (in-transaction (lambda () (run! "DELETE FROM webhook WHERE id = ?" (id-of h)) (run! "DELETE FROM hook_task WHERE hook_id = ?" (id-of h)))))

;;; What is to be sent

(def wake! void)                            ; hook-sender.ss: (wake! hook-id task-id)
(def (on-task! f) (set! wake! f))
(def (nanoseconds) (inexact->exact (floor (* 1000 (floor (* 1000000 (time->seconds (current-time))))))))
(def (add-task! hook-id kind payload)
  (let (id (insert! "hook_task" 'hook_id hook-id 'uuid (new-uuid) 'payload_content payload 'payload_version 2 'event_type (if (symbol? kind) (symbol->string kind) kind) 'is_delivered 0 'delivered (nanoseconds) 'is_succeed 0 'request_content "" 'response_content ""))
    (after-commit! (lambda () (wake! hook-id id))) id))
(def (replay! h uuid)                       ; the same once more. => #f when this hook has no such one
  (in-transaction (lambda () (let (t (row "SELECT * FROM hook_task WHERE hook_id = ? AND uuid = ?" (id-of h) uuid)) (and t (add-task! (id-of h) (hash-ref t 'event_type) (hash-ref t 'payload_content)))))))
(def (recent-tasks h) (rows "SELECT * FROM hook_task WHERE hook_id = ? ORDER BY id DESC LIMIT ?" (id-of h) (let (n (string->number (setting "webhook.PAGING_NUM" "10"))) (if (and (exact-integer? n) (> n 0)) (min n 100) 10))))

(def (listening repo)                       ; the repository's, its owner's, then those for everybody
  (let (id (hash-ref repo 'id))
    (list-sort (lambda (a b) (let ((x (place-of a id)) (y (place-of b id))) (or (< x y) (and (= x y) (< (id-of a) (id-of b))))))
               (rows "SELECT * FROM webhook WHERE is_active = 1 AND (repo_id = ? OR (repo_id = 0 AND owner_id = ?) OR (repo_id = 0 AND owner_id = 0 AND is_system_webhook = 1))" id (hash-ref repo 'owner_id)))))
(def (place-of h repo-id) (cond ((eqv? (hash-ref h 'repo_id) repo-id) 0) ((on? (hash-ref h 'owner_id)) 1) (else 2)))
(def (fits-branch? pattern branch) (or (not branch) (member pattern '("" "*")) (let (m (glob pattern)) (and m (m branch) #t))))

(def (hear! u repo kind more)
  (unless (or (eq? kind 'default-branch) (webhooks-off?))
    (attempt
     (lambda ()
       (let (hooks (listening repo))
         (when (pair? hooks)
           (let* ((event (event-of kind more)) (ref (and (memq kind '(create delete push)) (car more))) (branch (and ref (string-prefix? "refs/heads/" ref) (substring ref 11 (string-length ref))))
                  (nothing? (and (eq? kind 'push) (null? (list-ref more 3)))) ; a push without commits is only told to programs, not to people
                  (hooks (filter (lambda (h) (let (e (events-of h)) (and (wants? e event) (fits-branch? (chosen-events-filter e) branch) (or (not nothing?) (member (hash-ref h 'type) '("forgejo" "gitea" "gogs")))))) hooks)))
             (when (pair? hooks)
               (let (payload (indented-json (payload-of u repo kind more) (if (eq? kind 'repository) 1 2)))
                 (for-each (lambda (h) (add-task! (id-of h) event payload)) hooks)))))))
     (lambda (e) (log-line "error: webhooks weren't told of " kind " in repository " (hash-ref repo 'id) ": " (call-with-output-string (cut display-exception e <>)))))))
(listen! hear!)
;; what git has to say for it, before the transaction in which it is told
(on-foretell! (lambda (repo what)
  (unless (webhooks-off?)
    (with-catch
     (lambda (e) (log-line "error: webhooks can't be made ready: " (call-with-output-string (cut display-exception e <>))))
     (lambda ()
       (when (pair? (listening repo))
         (let (directory (repo-path repo))
           (for-each (lambda (x) (if (pair? x) (short-stat directory (car x) (cdr x)) (commit-told repo x)))
                     (let ((commits (filter string? what)) (pairs (filter pair? what))) (append pairs (at-most commits (+ 1 (most-commits)))))))))))))

(def (option more name default) (let (l (memq name more)) (if l (cadr l) default)))
(def (event-of kind more)
  (case kind
    ((issue)
     (let* ((pull? (on? (hash-ref (car more) 'is_pull))) (either (lambda (a b) (if pull? b a))))
       (case (string->symbol (cadr more))
         ((label_updated label_cleared) (either 'issue_label 'pull_request_label)) ((milestoned demilestoned) (either 'issue_milestone 'pull_request_milestone)) ((assigned unassigned) (either 'issue_assign 'pull_request_assign))
         ((reviewed) (review-kind (car (option more review: #f)))) ((synchronized) 'pull_request_sync) ((review_requested review_request_removed) 'pull_request_review_request) (else (either 'issues 'pull_request)))))
    ((comment) (if (on? (hash-ref (car more) 'is_pull)) 'pull_request_comment 'issue_comment))
    (else kind)))
(def (review-kind type) (case type ((1) 'pull_request_review_approved) ((3) 'pull_request_review_rejected) (else 'pull_request_review_comment)))

;;; What it says (modules/structs/hook.go). It leaves the server: see `outward` in api-objects.ss

(def (payload-of u repo kind more)
  (let* ((owner (user-by-id (hash-ref repo 'owner_id))) (c (make-call #f u #f 'all 'password owner repo (if (eqv? (id-of repo) -1) 0 (access-mode u owner repo)) [])) (in (lambda (mode) (repo-json c repo mode))) (sender (plain-user u)))
    (parameterize ((outward owner))
      (case kind
        ((issue) (apply issue-payload c more))
        ((comment)
         (let* ((i (issue-by-id (id-of (car more)))) (pr (pull-of i)))
           (list->vector (append ["action" (caddr more) "issue" (issue-json c i repo)] (if pr ["pull_request" (pull-json c pr i repo)] []) ["comment" (comment-json (cadr more) i repo)] (if (pair? (cdddr more)) (changed "body" (cadddr more)) [])
                                 ["repository" (in (call-mode* c)) "sender" sender "is_pull" (and pr #t)]))))
        ((create) (vector "sha" (cadr more) "ref" (car more) "ref_type" (ref-type (car more)) "repository" (in 0) "sender" sender))
        ((delete) (vector "ref" (car more) "ref_type" (ref-type (car more)) "pusher_type" "user" "repository" (in 4) "sender" sender))
        ((push) (apply (lambda (ref old new ids head compare) (push-payload repo ref old new ids head compare (in 4) sender)) more))
        ((fork) (let (to (car more)) (vector "forkee" (in (call-mode* c)) "repository" (repo-json c to (access-mode u (user-by-id (hash-ref to 'owner_id)) to)) "sender" sender)))
        ((repository) (vector "action" (car more) "repository" (in 4) "organization" (plain-user owner) "sender" sender))
        ((release) (vector "action" (cadr more) "release" (release-json c (car more) #f) "repository" (in (call-mode* c)) "sender" sender))
        ((package) (vector "action" (car more) "repository" (void) "package" (package-json c (cadr more) (caddr more)) "organization" (void) "sender" sender))
        ((wiki) (vector "action" (car more) "repository" (in 4) "sender" sender "page" (cadr more) "comment" (caddr more)))
        (else (error "no payload for this" kind))))))
(def (call-mode* c) (call-mode c))
(def (pull-of i) (and (on? (hash-ref i 'is_pull)) (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))))
(def (changed what old) ["changes" (vector what (vector "from" old))])
(def (ref-type ref) (cond ((string-prefix? "refs/heads/" ref) "branch") ((string-prefix? "refs/tags/" ref) "tag") (else "")))

(def (issue-payload c i action . more)
  (let* ((repo (call-repo c)) (owner (call-owner c)) (i (issue-by-id (id-of i))) (pr (pull-of i)) (merged? (and pr (string=? action "closed") (on? (hash-ref pr 'has_merged)))) (poster (user-by-id (hash-ref i 'poster_id)))
         ;; whose rights the repository is shown with: Forgejo is of different minds
         (mode (cond ((or (string=? action "synchronized") (and pr (string=? action "label_updated"))) 4)
                     ((or merged? (member action '("assigned" "unassigned" "milestoned" "demilestoned" "review_requested" "review_request_removed"))) (call-mode c)) (else (access-mode poster owner repo))))
         (from (option more from: #f)) (reviewer (option more reviewer: #f)) (review (option more review: #f)))
    (list->vector
     (append ["action" action "number" (hash-ref i 'index)] (if from (changed (car from) (cdr from)) []) (if pr ["pull_request" (pull-json c pr i repo) "requested_reviewer" (if reviewer (plain-user reviewer) null)] ["issue" (issue-json c i repo)])
             ["repository" (repo-json c repo mode) "sender" (plain-user (call-user c)) "commit_id" (option more commit: "")]
             (if pr ["review" (if review (vector "type" (symbol->string (review-kind (car review))) "content" (cdr review)) null)] [])))))

(def (most-commits) (let (n (string->number (setting "webhook.PAYLOAD_COMMIT_LIMIT" "15"))) (if (and (exact-integer? n) (>= n 0)) (min n 100) 15)))
(def (at-most l n) (if (or (null? l) (<= n 0)) [] (cons (car l) (at-most (cdr l) (- n 1)))))
(def (nothing-there repo) (make-string (if (equal? (hash-ref repo 'object_format_name) "sha256") 64 40) #\0))
(def (push-payload repo ref old new ids head compare repo* sender)
  (vector "ref" ref "before" (or old (nothing-there repo)) "after" (or new (nothing-there repo)) "compare_url" (string-append (app-url) compare) "commits" (map (cut commit-told repo <>) (at-most ids (most-commits))) "total_commits" (length ids)
    "head_commit" (if head (commit-told repo head) null) "repository" repo* "pusher" sender "sender" sender))
;; a commit with the names of the files it changed; signatures aren't spoken of
(def (commit-told repo id)
  (let* ((v (payload-commit repo id)) (files (at-most (affected (repo-path repo) id) 10000)) (of (lambda (how) (filter-map (lambda (p) (and (string=? (cdr p) how) (car p))) files))))
    (replaced-fields v [["verification" null] ["added" (of "added")] ["removed" (of "removed")] ["modified" (of "modified")]])))
(def (replaced-fields v new)
  (list->vector (let loop ((l (vector->list v))) (if (null? l) [] (let (p (assoc (car l) new)) (cons (car l) (cons (if p (cadr p) (cadr l)) (loop (cddr l)))))))))

;; a push that says nothing new, to try a hook with. commit: as JSON; id: its own, or the empty one
(def (try-hook! h u repo ref id commit)
  (let* ((owner (user-by-id (hash-ref repo 'owner_id))) (c (make-call #f u #f 'all 'password owner repo 0 [])) (sender (plain-user u))
         (compare (string-append (path-escape (hash-ref repo 'owner_name)) "/" (path-escape (hash-ref repo 'name)) "/compare/" id "..." id)))
    (add-task! (id-of h) 'push
      (indented-json (vector "ref" ref "before" id "after" id "compare_url" (string-append (app-url) compare) "commits" [commit] "total_commits" 1 "head_commit" commit
                             "repository" (parameterize ((outward owner)) (repo-json c repo 0)) "pusher" sender "sender" sender)
                     2))))
;; the commit as the button's test tells it: with little in it. An empty repository gets one that is made up
(def (short-commit repo id)
  (let* ((found (and id (raw-of (raw-commit (repo-path repo) id)))) (id (or id (nothing-there repo))) (person (lambda (name email) (vector "name" name "email" email "username" ""))))
    (vector "id" id "message" (if found (commit-message found) "This is a fake commit") "url" (string-append (repo-page-url repo) "/commit/" id)
      "author" (if found (person (commit-author-name found) (commit-author-email found)) (person "Ghost" "")) "committer" (if found (person (commit-committer-name found) (commit-committer-email found)) (person "Ghost" ""))
      "verification" null "timestamp" never "added" null "removed" null "modified" null)))
