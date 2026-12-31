;;; onedev.ss: what a OneDev says of a project (services/migrations/onedev.go), for forges.ss, whose rules hold: all of it is a stranger's.
;;; Its requests are counted by themselves, so they come after the last issue. Who wrote an issue is known by name only, as in Forgejo.
(import "../template/value" "settings" "mirror-rows" "remotes"
        (only-in "forges" dialects folders-in origin basic own-person get get? at word brief yes? many count* time-in sha-in ref-in cut-at forge-base forge-path forge-project make-fault-of-forge once if-it-can last-number note-number! path-of a-repository a-milestone a-label an-issue a-pull a-comment a-review))
(export onedev)

(def (place r)                              ; https://host/projects/name or https://host/name
  (let (name (match (folders-in r) (["projects" name] name) ([name] name) (else (no-address! 'url (remote->url r #f)))))
    (when (string-index name #\") (no-address! 'url (remote->url r #f))) ; it is put into a query
    [(origin r) (string-append (origin r) "/api/") name]))
(def (is f what) (string-append "\"" what "\" is \"" (forge-path f) "\""))
(def (project-id f) (hash-ref (forge-project f) 'id 0))
;; some at a time; it says nowhere whether there are more, so until none come. use gets a list of each
(def (by-offset f path use . query)
  (let loop ((offset 0) (before 'none) (n 0))
    (let* ((l (many (apply get f path (append query ["offset" offset "count" 100])))) (first (and (pair? l) (at (car l) "id"))))
      (when (and (pair? l) (not (equal? first before)) (< n 100000)) (use l) (loop (+ offset (length l)) first (+ n 1))))))
(def (user f id)                            ; => (id . name)
  (once f (cons 'user id) (lambda () (let* ((j (if-it-can f (lambda () (get f (path-of "users/" id))))) (name (brief j "name"))) (if (string=? name "") (cons 0 (string-append "User " (number->string id))) (cons (count* j "id") name))))))

(def (info f)
  (let (l (many (get f "projects" "query" (is f "Name") "offset" 0 "count" 1)))
    (when (null? l) (raise (make-fault-of-forge 404 (string-append "There is no project " (forge-path f) " at " (forge-base f)))))
    (let (name (word (car l) "name"))
      (hash-put! (forge-project f) 'id (count* (car l) "id"))
      (a-repository f [(if (string-ci=? name (forge-path f)) name (forge-path f))] (word (car l) "description") []))))
(def (milestones f)
  (let (out [])
    (by-offset f (path-of "projects/" (project-id f) "/milestones") (lambda (l) (for-each (lambda (m) (set! out (cons (a-milestone (brief m "name") (word m "description") (yes? m "closed") (time-in m "dueDate")) out))) l)))
    (reverse out)))
;; it has none, but its issues are of a type
(def (labels f)
  (map (lambda (l) (a-label (car l) (cdr l) "" #f)) '(("Bug" . "f64e60") ("Build Failure" . "f64e60") ("Discussion" . "8950fc") ("Improvement" . "1bc5bd") ("New Feature" . "1bc5bd") ("Support Request" . "8950fc"))))

(def (issues f use) (by-offset f "issues" (lambda (l) (use (filter-map (cut issue f <>) l))) "query" (is f "Project")))
(def (issue f j)
  (let ((id (count* j "id")) (n (count* j "number")))
    (and (> id 0) (> n 0)
         (let ((type (find (lambda (x) (string=? (word x "name") "Type")) (many (get? f (path-of "issues/" id "/fields"))))) (stones (many (get? f (path-of "issues/" id "/milestones")))) (made (time-in j "submitDate")))
           (note-number! f n)
           (an-issue n id 'title (word j "title") 'content (word j "description") 'milestone (if (null? stones) "" (brief (car stones) "name")) 'labels (if type [(brief type "value")] [])
             'closed? (and (member (string-downcase (word j "state")) '("closed" "released")) #t) 'created made 'updated made 'person (cons 0 (cdr (user f (count* j "submitterId")))))))))
;; what was said, then what was said with a change
(def (comments f i)
  (let* ((n (hash-ref i 'number)) (path (path-of (if (hash-ref i 'pull?) "pull-requests/" "issues/") (hash-ref i 'there)))
         (said (lambda (j text) (and (not (string=? text "")) (let (when* (time-in j "date")) (a-comment n (user f (count* j "userId")) text when* when*))))))
    (append (filter-map (lambda (j) (said j (word j "content"))) (many (get f (string-append path "/comments"))))
            (filter-map (lambda (j) (said j (let (s (word j "data" "content")) (if (string=? s "") (word j "data" "comment") s)))) (many (get f (string-append path "/changes")))))))

(def (pulls f use) (by-offset f "pull-requests" (lambda (l) (use (filter-map (cut pull f <>) l))) "query" (is f "Target Project")))
(def (pull f j)
  (let ((id (count* j "id")) (n (count* j "number")))
    (and (> id 0) (> n 0)
         (let* ((seen (get? f (path-of "pull-requests/" id "/merge-preview"))) (closed? (hash-table? (at j "closeInfo"))) (end (time-in j "closeInfo" "date")) (merged? (string=? (word j "closeInfo" "status") "MERGED")) (made (time-in j "submitDate")) (who (user f (count* j "submitterId"))))
           (a-pull (+ (last-number f) n) id 'title (word j "title") 'content (word j "description") 'closed? closed? 'closed end 'merged? merged? 'merged-at (and merged? end) 'created made 'updated made 'person who
             ;; unless the two are named and the same, it is a fork's
             'fork? (let ((from (at j "sourceProjectId")) (to (at j "targetProjectId"))) (not (and (exact-integer? from) (equal? from to))))
             'head-owner (cdr who) 'head (ref-in j "sourceBranch") 'head-id (sha-in seen "headCommitHash") 'base (ref-in j "targetBranch") 'base-id (sha-in seen "targetHeadCommitHash"))))))
;; one without a result was only asked for: nobody has said anything yet
(def (reviews f i)
  (filter-map
   (lambda (j)
     (let* ((yes (yes? j "result" "approved")) (text (word j "result" "comment")))
       (and (or yes (not (string=? text ""))) (a-review (hash-ref i 'number) (if yes 1 2) (user f (count* j "userId")) text #f []))))
   (many (get f (path-of "pull-requests/" (hash-ref i 'there) "/reviews")))))

(def onedev (hash (place place) (keys (lambda (r token) (basic r))) (person own-person) (info info) (milestones milestones) (labels labels) (issues issues) (comments comments) (pulls pulls) (reviews reviews)))
(hash-put! dialects 6 onedev)
