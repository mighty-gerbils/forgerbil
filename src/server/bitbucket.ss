;;; bitbucket.ss: what a Bitbucket Data Center (or Server) says of a repository (services/migrations/bitbucketdc.go), for forges.ss, whose rules hold:
;;; all of it is a stranger's. It has pull requests only. What was said in one, and who approved, is read from the list of all that happened there.
(import "../text/lists" "../text/patterns" "../template/value" "settings" "helpers" "mirror-rows" "remotes"
        (only-in "forges" dialects folders-in origin basic own-person get at word yes? many count* sha-in ref-in cut-at forge-base forge-path under? path-of a-repository a-pull a-comment a-review with-more))
(export bitbucket)

(def (place r)                              ; https://host[/folder]/scm/project/name.git
  (let loop ((l (folders-in r)) (before []))
    (cond
     ((null? l) (no-address! 'url (remote->url r #f)))
     ((not (string=? (car l) "scm")) (loop (cdr l) (cons (path-escape (car l)) before)))
     ((not (= (length l) 3)) (no-address! 'url (remote->url r #f)))
     (else
      (let (base (joined (cons (origin r) (reverse before)) "/"))
        [base (string-append base "/rest/api/1.0/") (string-append "projects/" (path-escape (cadr l)) "/repos/" (path-escape (caddr l)))])))))
(def (keys r token) (if (string=? token "") (basic r) [(cons "Authorization" (string-append "Bearer " token))]))
;; a person's token goes with their name, a project's or a repository's with this one
(def (person r token) (if (string=? token "") (own-person r token) [(let (s (or (remote-user r) "")) (if (string=? s "") "x-token-auth" s)) token]))
(def (here f . parts) (string-append (forge-path f) (apply path-of parts)))
(def (moment j key) (let (n (quotient (count* j key) 1000)) (and (< 0 n 253402300800) n)))
(def (who-in j . keys) (let (p (apply at j keys)) (cons (count* p "id") (cut-at (word p "name") 255))))
;; each answer says where the next begins
(def (by-start f path most use . query)
  (let loop ((start 0) (n 1))
    (let* ((j (apply get f path (append query ["start" start "limit" 100]))) (next (count* j "nextPageStart")))
      (use (many (at j "values")))
      (when (and (not (yes? j "isLastPage")) (> next start) (< n most)) (loop next (+ n 1))))))

(def (info f)
  (let* ((j (get f (forge-path f))) (link (find (lambda (l) (member (word l "name") '("http" "https"))) (many (at j "links" "clone")))) (url (word link "href")) (known (a-repository f [] (word j "description") [])))
    (with-more known 'clone (and (under? url (forge-base f)) (parse-remote url)))))

(def (pulls f use) (by-start f (here f "/pull-requests") 100000 (lambda (l) (use (filter-map pull l))) "state" "ALL"))
(def (pull j)
  (let ((n (count* j "id")) (state (word j "state")) (of (lambda (side) [(word j side "repository" "project" "key") (word j side "repository" "slug")])))
    (and (> n 0)
         (let* ((closed? (not (string=? state "OPEN"))) (merged? (string=? state "MERGED")) (end (and closed? (or (moment j "closedDate") (moment j "updatedDate")))))
           (a-pull n n 'title (word j "title") 'content (word j "description") 'closed? closed? 'closed end 'merged? merged? 'merged-at (and merged? end) 'merged-as (sha-in j "properties" "mergeCommit" "id") 'draft? (yes? j "draft") 'locked? (yes? j "locked")
             'created (moment j "createdDate") 'updated (moment j "updatedDate") 'person (who-in j "author" "user") 'fork? (not (equal? (of "fromRef") (of "toRef"))) 'head-owner (rx-replace* "~" (car (of "fromRef")) "_") ; a person's own project is called ~name
             'head (ref-in j "fromRef" "displayId") 'head-id (sha-in j "fromRef" "latestCommit") 'base (ref-in j "toRef" "displayId") 'base-id (sha-in j "toRef" "latestCommit"))))))

;; a comment and the answers below it: ((comment . the number of the one it answers, or #f) …)
(def (thread c) (let loop ((c c) (to #f)) (cons (cons c to) (append-all (map (cut loop <> (count* c "id")) (many (at c "comments")))))))
;; => (comments . reviews), read once for each request: the latest comes first there, here the oldest
(def (talk f i)
  (or (hash-ref i 'talk #f)
      (let ((n (hash-ref i 'number)) (acts []) (seen (make-hash-table)) (comments []) (reviews []))
        ;; a comment can come by itself and below the one it answers
        (def (new-ones c) (filter (lambda (x) (let (id (count* (car x) "id")) (and (not (hash-ref seen id #f)) (begin (hash-put! seen id #t) #t)))) (thread c)))
        (def (review! kind who when* remarks) (set! reviews (cons (a-review n kind who "" when* remarks) reviews)))
        (by-start f (here f "/pull-requests/" (hash-ref i 'there) "/activities") 1000 (lambda (l) (set! acts (append (reverse l) acts))))
        (for-each
         (lambda (a)
           (let ((action (word a "action")) (who (who-in a "user")) (when* (moment a "createdDate")) (c (at a "comment")) (anchor (at a "commentAnchor")))
             (cond
              ((string=? action "APPROVED") (review! 1 who when* []))
              ((string=? action "REVIEWED") (review! 3 who when* [])) ; "needs work"
              ((string=? action "UNAPPROVED")
               (let (taken (find (lambda (r) (and (equal? who (hash-ref r 'person)) (memv (hash-ref r 'kind) '(1 3)))) reviews)) (set! reviews (filter (lambda (r) (not (eq? r taken))) reviews))))
              ((not (and (string=? action "COMMENTED") (string=? (word a "commentAction") "ADDED") (hash-table? c))) (void))
              ((hash-table? anchor)
               (let (l (new-ones c)) (unless (null? l) (review! 2 (who-in c "author") (moment c "createdDate") (map (lambda (x) (remark (car x) anchor)) l)))))
              (else
               (for-each
                (lambda (x) (let (c (car x)) (set! comments (cons (with-more (a-comment n (who-in c "author") (word c "text") (moment c "createdDate") (moment c "updatedDate")) 'id (count* c "id") 'answers (cdr x)) comments))))
                (new-ones c))))))
         acts)
        (let (all (cons (reverse comments) (reverse reviews))) (hash-put! i 'talk all) all))))
;; what is said of several lines is at the last of them there, at the first here
(def (remark c anchor)
  (let* ((line (count* anchor "line")) (first (count* anchor "multilineMarker" "startLine")) (first (if (<= 1 first line) first line)))
    (hash (path (word anchor "path")) (hunk "none is given") (line (if (string=? (word anchor "fileType") "FROM") (- first) first)) (extra (- line first)) (commit (sha-in anchor "toHash")) (content (word c "text"))
          (created (moment c "createdDate")) (updated (moment c "updatedDate")) (person (who-in c "author")))))

(def bitbucket (hash (place place) (keys keys) (person person) (info info) (pulls pulls) (comments (lambda (f i) (car (talk f i)))) (reviews (lambda (f i) (cdr (talk f i))))))
(hash-put! dialects 11 bitbucket)
