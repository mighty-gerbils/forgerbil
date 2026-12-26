;;; codebase.ss: what Codebase says of a repository and its project's tickets (services/migrations/codebase.go), in XML, for forges.ss, whose rules hold:
;;; all of it is a stranger's. Its API is on a host of its own; name and password go there only when Codebase itself was named, never from
;;; another address (Forgejo sends them there whatever was typed): another server is asked itself. Who wrote something is known by name only.
(import :std/string/misc :std/text/markup/xml/node :std/text/markup/xml/reader "../text/lists" "../text/patterns" "../template/value" "settings" "helpers" "mirror-rows" "remotes"
        (only-in "forges" dialects folders-in origin basic own-person ask-forge address-of whole-answer clean time-said good-name? cut-at forge-path fault-of-forge? fault-of-forge-status make-fault-of-forge once if-it-can last-number note-number! path-of a-repository with-more a-milestone a-label an-issue a-pull a-comment))
(export codebase)

(def (place r)                              ; https://account.codebasehq.com/project/name.git
  (let (parts (folders-in r))
    (unless (= (length parts) 2) (no-address! 'url (remote->url r #f)))
    [(origin r) (if (rx-find "(^|\\.)codebasehq\\.com$" (remote-host r)) "https://api3.codebasehq.com/" (string-append (origin r) "/")) (joined (map path-escape parts) "/")]))
(def (of-project f . parts) (string-append (car (string-split (forge-path f) #\/)) (apply path-of parts)))
(def (of-repository f . parts) (string-append (forge-path f) (apply path-of parts)))

;;; XML

;; every element is several objects in memory: a million are enough
(def (too-many? (b : :u8vector))
  (let (end (u8vector-length b)) (let loop ((i 0) (n 0)) (cond ((> n 2000000) #t) ((>= i end) #f) (else (loop (+ i 1) (if (= (u8vector-ref b i) 60) (+ n 1) n)))))))
(def (fetch f path . query)                 ; => the outermost element
  (let-values (((_ b) (ask-forge f (apply address-of f path query) whole-answer "application/xml")))
    (when (too-many? b) (raise (make-fault-of-forge 0 "The other server's answer is too large")))
    (with-catch (lambda (_) (raise (make-fault-of-forge 0 "The other server's answer can't be read"))) (lambda () (XMLDocument-root (read-xml b))))))
(def (inside e name) (if e (filter (lambda (c) (and (XMLElement? c) (string=? (XMLName-local (XMLElement-name c)) name))) (XMLElement-children e)) []))
(def (below e . names) (let loop ((e e) (names names)) (if (or (not e) (null? names)) e (loop (let (l (inside e (car names))) (and (pair? l) (car l))) (cdr names)))))
(def (said e . names)
  (let (e (apply below e names)) (if e (clean (string-concatenate (map (lambda (c) (cond ((XMLText? c) (XMLText-data c)) ((XMLCData? c) (XMLCData-data c)) (else ""))) (XMLElement-children e)))) "")))
(def (number-in e . names) (let (s (string-trim (apply said e names))) (if (rx-find "^[0-9]{1,18}$" s) (string->number s) 0)))
(def (moment e . names) (time-said (string-trim (apply said e names))))

;;; What there is

(def (info f) (with-more (a-repository f [] (said (fetch f (forge-path f)) "description") []) 'clone #f)) ; the address that was given is the one for git
(def (user f id)                            ; => (0 . name)
  (let (known (once f 'users (lambda () (let (t (make-hash-table)) (for-each (lambda (u) (hash-put! t (number-in u "id") (said u "username"))) (inside (if-it-can f (lambda () (fetch f "users"))) "user")) t))))
    (cons 0 (cut-at (let (s (hash-ref known id "")) (if (string=? s "") (string-append "User " (number->string id)) s)) 255))))
(def (milestones f)
  (map (lambda (m) (a-milestone (cut-at (said m "name") 255) (said m "description") (not (string=? (string-trim (said m "status")) "active")) (day-seconds (string-trim (said m "deadline"))))) (inside (fetch f (of-project f "/milestones")) "ticketing-milestone")))
(def (labels f) (map (lambda (l) (a-label (said l "name") "ffffff" "" #f)) (inside (fetch f (of-project f "/tickets/types")) "ticketing-type")))
;; the first with a text is what the ticket or request itself says. => its text, and a list of comments
(def (talk f n l updated)
  (let (l (filter (lambda (c) (not (string=? (said c "content") ""))) l))
    (if (null? l) (values "" [])
      (values (said (car l) "content") (map (lambda (c) (let (made (moment c "created-at")) (a-comment n (user f (number-in c "user-id")) (said c "content") made (or (and updated (moment c updated)) made)))) (cdr l))))))
(def (comments f i) (hash-ref i 'said))

;; page by page, until none come or the same again. After the last some say 404
(def (issues f use)
  (let loop ((page 1) (before 'none))
    (let* ((e (if (= page 1) (fetch f (of-project f "/tickets")) (with-catch (lambda (e) (if (and (fault-of-forge? e) (eqv? 404 (fault-of-forge-status e))) #f (raise e))) (lambda () (fetch f (of-project f "/tickets") "page" page)))))
           (l (inside e "ticket")) (first (and (pair? l) (number-in (car l) "ticket-id"))))
      (when (and (pair? l) (not (equal? first before)) (< page 100000)) (use (filter-map (cut issue f <>) l)) (loop (+ page 1) first)))))
(def (issue f e)
  (let (n (number-in e "ticket-id"))
    (and (> n 0)
         (let-values (((text more) (talk f n (inside (fetch f (of-project f "/tickets/" n "/notes")) "ticket-note") "updated-at")))
           (note-number! f n)
           (an-issue n n 'title (said e "summary") 'content text 'said more 'milestone (cut-at (said e "milestone" "name") 255) 'labels [(cut-at (said e "type" "name") 255)] 'closed? (string=? "true" (string-trim (said e "status" "treat-as-closed")))
             'created (moment e "created-at") 'updated (moment e "updated-at") 'person (user f (number-in e "reporter-id")))))))

;; its merge requests have large numbers of their own: here they are counted on from the last ticket
(def (pulls f use)
  (let loop ((l (inside (fetch f (of-repository f "/merge_requests") "query" (string-append "\"Target Project\" is \"" (cadr (string-split (forge-path f) #\/)) "\"") "offset" 0 "count" 100) "merge-request")) (n (+ 1 (last-number f))) (left 10000))
    (when (and (pair? l) (> left 0)) (let (id (number-in (car l) "id")) (when (> id 0) (use [(pull f id n)]))) (loop (cdr l) (+ n 1) (- left 1)))))
(def (pull f id n)
  (let* ((e (fetch f (of-repository f "/merge_requests/" id))) (all (inside (below e "comments") "comment")) (merging (find (lambda (c) (and (string=? (said c "content") "") (string=? (said c "action") "merging"))) all))
         (closed? (not (string=? (string-trim (said e "status")) "new"))) (updated (moment e "updated-at")) (from (ref-of e "source-ref")) (to (ref-of e "target-ref")) (who (user f (number-in e "user-id"))))
    (let-values (((text more) (talk f n all #f)))
      (a-pull n id 'title (said e "subject") 'content text 'said more 'closed? closed? 'closed (and closed? updated) 'merged? (and merging #t) 'merged-at (and merging (moment merging "created-at")) 'created (moment e "created-at") 'updated updated 'person who
        'head-owner (cdr who) 'head from 'head-id (end-of f from) 'base to 'base-id (end-of f to)))))
(def (ref-of e name) (let (s (string-trim (said e name))) (if (good-name? s) s "")))
(def (end-of f branch)                      ; => its last commit, or ""
  (if (string=? branch "") ""
    (once f (cons 'end branch) (lambda () (let (s (string-trim (said (if-it-can f (lambda () (fetch f (of-repository f "/commits/" (joined (map path-escape (string-split branch #\/)) "/"))))) "commit" "ref"))) (if (rx-find "^[0-9a-f]{40}$" s) s ""))))))

(def codebase (hash (place place) (keys (lambda (r token) (basic r))) (person own-person) (info info) (milestones milestones) (labels labels) (issues issues) (comments comments) (pulls pulls)))
(hash-put! dialects 8 codebase)
