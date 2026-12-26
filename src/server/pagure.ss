;;; pagure.ss: what a Pagure says of a project (services/migrations/pagure.go), for forges.ss, whose rules hold: all of it is a stranger's.
;;; Whoever gives a token wants the private issues, and only these, in a repository of their own: so its page says. Without one none is taken.
(import :std/string/misc "../text/patterns" "../template/value" "settings" "helpers" "mirror-rows" "remotes"
        (only-in "forges" dialects folders-in origin own-person get get? at word brief yes? many count* sha-in ref-in cut-at clean list-head* forge-keys forge-path forge-project split-path path-of a-repository a-milestone a-label an-issue a-pull a-comment))
(export pagure)

(def (place r)                              ; https://host/name or https://host/namespace/name
  (let (parts (folders-in r))
    (when (> (length parts) 2) (no-address! 'url (remote->url r #f)))
    [(origin r) (string-append (origin r) "/api/0/") (joined (map path-escape parts) "/")]))
(def (keys r token) (if (string=? token "") [] [(cons "Authorization" (string-append "token " token))]))
(def (person r token) (if (string=? token "") (own-person r token) ["oauth2" token]))
(def (private-only? f) (pair? (vector-ref (forge-keys f) 0)))
(def (about f) (hash-ref (forge-project f) 'about #f))
(def (here f . parts) (string-append (forge-path f) (apply path-of parts)))
;; a time: seconds as a text, or a day
(def (moment j . keys)
  (let* ((s (apply word j keys)) (n (if (rx-find "^[0-9]{1,12}$" s) (string->number s) (day-seconds s)))) (and n (< 0 n 253402300800) n)))
(def (who-in j . keys) (cons -1 (cut-at (apply word j (append keys ["name"])) 255)))
(def (texts l) (if (list? l) (filter (lambda (s) (not (string=? s ""))) (map clean (filter string? l))) []))
;; page by page. No such list (404, 403): its issues or requests are switched off
(def (by-page f path key use)
  (let loop ((page 1) (before 'none))
    (let* ((j (get? f path "page" page "per_page" 100 "status" "all")) (l (many (at j key))) (first (and (pair? l) (at (car l) "id"))))
      (when (and (pair? l) (not (equal? first before)) (< page 100000)) (use l) (when (at j "pagination" "next") (loop (+ page 1) first))))))

(def (info f)
  (let* ((j (get f (forge-path f))) (parts (split-path (word j "fullname"))) (end (reverse parts)))
    (hash-put! (forge-project f) 'about j)
    (a-repository f (if (null? parts) [] (reverse (cons (string-append (car end) ".git") (cdr end)))) (word j "description") (texts (at j "tags")))))
(def (sorted-names t) (if (hash-table? t) (list-sort string<? (hash-keys t)) []))
(def (milestones f)
  (let (t (at (about f) "milestones")) (map (lambda (k) (let (m (hash-ref t k)) (a-milestone (cut-at (clean k) 255) "" (not (yes? m "active")) (moment m "date")))) (sorted-names t))))
(def (closed-as s) (cut-at (string-append "Closed As/" s) 255))
(def (priority-named s) (cut-at (string-append "Priority/" s) 255))
;; each label is a question of its own, so no more than a thousand
(def (labels f)
  (let* ((names (texts (at (get? f (here f "/tags/")) "tags"))) (names (if (> (length names) 1000) (list-head* names 1000) names)) (t (at (about f) "priorities")))
    (append (map (lambda (s) (let (j (and (not (member s '("." ".."))) (get? f (here f "/tag/" (path-escape s))))) (a-label s (word j "tag_color") (word j "tag_description") #f))) names)
            (map (lambda (s) (a-label (closed-as s) "FF0000" (string-append "Closed with the reason of " s) #t)) (texts (at (about f) "close_status")))
            (filter-map (lambda (k) (let (s (word t k)) (and (not (string=? s "")) (a-label (priority-named s) "FF00FF" (string-append "Priority of " s) #t)))) (sorted-names t)))))

(def (issues f use) (by-page f (here f "/issues") "issues" (lambda (l) (use (filter-map (cut issue f <>) l)))))
(def (issue f j)
  (let ((n (count* j "id")) (closed? (string-ci=? (word j "status") "closed")) (reason (word j "close_status")) (priority (at j "priority")))
    (and (> n 0) (eq? (yes? j "private") (private-only? f))
         (an-issue n n 'title (word j "title") 'content (word j "content") 'milestone (brief j "milestone") 'closed? closed? 'closed (and closed? (moment j "closed_at")) 'created (moment j "date_created") 'updated (moment j "last_updated") 'person (who-in j "user")
           'labels (append (map (cut cut-at <> 255) (texts (at j "tags"))) (if (string=? reason "") [] [(closed-as reason)])
                           (let (s (if (and (exact-integer? priority) (not (zero? priority))) (word (about f) "priorities" (number->string priority)) "")) (if (string=? s "") [] [(priority-named s)])))))))
(def (comments f i)
  (filter-map (lambda (j) (let ((s (word j "comment")) (made (moment j "date_created"))) (and (not (string=? s "")) (a-comment (hash-ref i 'number) (who-in j "user") s made made))))
              (many (at (get f (here f (if (hash-ref i 'pull?) "/pull-request/" "/issue/") (hash-ref i 'there))) "comments"))))

(def (pulls f use) (unless (private-only? f) (by-page f (here f "/pull-requests") "requests" (lambda (l) (use (filter-map (cut pull f <>) l))))))
(def (pull f j)
  (let ((n (count* j "id")) (status (string-downcase (word j "status"))) (first (sha-in j "commit_start")) (fork? (not (equal? (word j "repo_from" "fullname") (word (about f) "fullname")))))
    (and (> n 0)
         (let* ((closed? (not (string=? status "open"))) (merged? (string=? status "merged")) (end (and closed? (or (moment j "closed_at") (moment j "last_updated")))) (owner (word j "repo_from" "user" "name"))
                (before (let (l (and (not (string=? first "")) (at (get? f (here f "/c/" first "/info")) "parent_ids"))) (if (and (pair? l) (string? (car l)) (rx-find "^([0-9a-f]{40}|[0-9a-f]{64})$" (car l))) (car l) "")))) ; where the branch begins
           (a-pull n n 'title (word j "title") 'content (word j "initial_comment") 'labels (map (cut cut-at <> 255) (texts (at j "tags"))) 'closed? closed? 'closed end 'merged? merged? 'merged-at (and merged? end) 'created (moment j "date_created") 'updated (moment j "last_updated")
             'person (who-in j "user") 'fork? fork? 'head-owner (if (string=? owner "") (word j "user" "name") owner) 'head (ref-in j "branch_from") 'head-id (sha-in j "commit_stop") 'base (ref-in j "branch") 'base-id before)))))

(def pagure (hash (place place) (keys keys) (person person) (info info) (milestones milestones) (labels labels) (issues issues) (comments comments) (pulls pulls)))
(hash-put! dialects 10 pagure)
