;;; code-search.ss: searching the code of many repositories, or of one by the index: /explore/code, /<name>/-/code, /<owner>/<name>/search
;;; (routers/web/{explore,user,repo}/…). A SECURITY BOUNDARY: only the files of repositories are opened that somebody may see (`readable-condition`),
;;; and what is found in one counts only if they may read its code now (`can?`), before anything is counted, named or shown. The text comes from git.
(import "../text/lists" :std/net/uri :std/string/misc "../template/value" "settings" "helpers" "db" "git" "model" "web" "page" (only-in "language" color) (only-in "colours" search-lines)
        "code-index" (only-in "commits" number-of first-of) (only-in "issue-forms" yes?) (only-in "issue-write" id-of) (only-in "issues" data))
(export code-found! code-found-here! code-search-off?)

(def most 1000)                             ; files found, for one question
(def seconds 3)                             ; it may take
(def together 4)                            ; questions at the same time: more are told to come back

(def (code-search-off?) (or (not (index-on?)) (and (memv 1 ((vector-ref switched-off 0))) #t)))

;; what is asked, put where the pages look for it. here?: in one repository, whose form offers patterns when there is no index
(def (asked! rq here?)
  (let* ((mode (string-trim (query rq "mode"))) (any? (or (member mode (if here? '("union" "fuzzy" "regexp") '("union" "fuzzy"))) (and (not here?) (yes? (query rq "fuzzy"))))))
    (put! rq 'Keyword (string-trim (query rq "q")) 'Language (string-trim (query rq "l")) 'CodeSearchPath (string-trim (query rq "path")) 'CodeSearchMode (if any? "union" "exact") 'CodeSearchOptions ["exact" "union"] 'CodeIndexerUnavailable (not (index-ready?)))
    (phrases-of (string-trim (query rq "q")) any?)))

;; in all repositories of which where is true: a condition for SQL, and its values
(def (code-found! rq where . given)
  (let ((phrases (asked! rq #f)) (me (rq-user rq)))
    (unless (string=? (data rq 'Keyword) "")
      (let-values (((seen values*) (readable-condition me)))
        (show-found! rq phrases
          (if (or (null? phrases) (not (index-ready?))) []
            (apply rows (string-append "SELECT id, created_unix FROM repository WHERE (" seen ") AND (" where ") AND id IN (SELECT repo_id FROM repo_unit WHERE type = 1) ORDER BY updated_unix DESC, id DESC LIMIT 10000") (append values* given)))
          (let (known (make-hash-table-eqv)) (lambda (id) (kept*! known id (lambda () (let (r (repo-by-id id)) (and r (can? (mode-of me id) r 1 1)))))))))
      (put! rq 'RepoMaps (let (t (make-hash-table)) (for-each (lambda (x) (let (id (field x 'RepoID [])) (unless (hash-get t id) (let (r (repo-by-id id)) (when r (hash-put! t id (repo-object r (user-by-id (hash-ref r 'owner_id)) (repo-units r)))))))) (data rq 'SearchResults)) t)))))
;; in one, whose code they may read: `repo-page` has asked
(def (code-found-here! rq repo)
  (let (phrases (asked! rq #t))
    (put! rq 'PageIsViewCode #t 'CodeIndexerDisabled #f)
    (unless (string=? (data rq 'Keyword) "")
      (put! rq 'Repo (data rq 'Repository) 'SourcePath (repo-link repo))
      (show-found! rq phrases (if (or (null? phrases) (not (index-ready?))) [] [repo]) (lambda (_) #t)))))
(def (kept*! table key make) (let (v (hash-ref table key 'new)) (if (eq? v 'new) (let (v (make)) (hash-put! table key v) v) v)))

;; => ((repository commit path language blob when) …), those of the repository changed last first
(def (gather repos match path language may? until)
  (let loop ((l repos) (left most) (out []))
    (if (or (null? l) (<= left 0) (> (time->seconds (current-time)) until)) (append-all (reverse out))
      (let* ((id (id-of (car l))) (found (index-hits id (hash-ref (car l) 'created_unix) match path language left)))
        (if (or (not found) (null? (cdr found)) (not (may? id))) (loop (cdr l) left out)
          (loop (cdr l) (- left (length (cdr found))) (cons (map (lambda (h) (cons* id (car found) (vector->list h))) (cdr found)) out)))))))
(def (languages-in hits)                    ; the ten most frequent
  (let (t (make-hash-table-string))
    (for-each (lambda (h) (let (l (cadddr h)) (unless (string=? l "") (hash-put! t l (+ 1 (hash-ref t l 0)))))) hits)
    (map (lambda (p) (new-object 'SearchResultLanguages 'Language (car p) 'Color (color (car p)) 'Count (cdr p)))
         (first-of (list-sort (lambda (a b) (or (> (cdr a) (cdr b)) (and (= (cdr a) (cdr b)) (string<? (car a) (car b))))) (hash->list t)) 10))))

(def going 0)
(def gate (make-mutex 'code-searches))
(def (show-found! rq phrases repos may?)
  (let* ((path (without-slashes-around (data rq 'CodeSearchPath))) (language (data rq 'Language)) (size (max 1 (min 100 (or (string->number (setting "ui.REPO_SEARCH_PAGING_NUM" "20")) 20)))) (at (max 1 (number-of rq "page")))
         (params (string-join (filter-map (lambda (p) (and (not (string=? (cdr p) "")) (string-append (car p) "=" (query-escape (cdr p))))) [(cons "q" (data rq 'Keyword)) (cons "l" language) (cons "mode" (data rq 'CodeSearchMode)) (cons "path" (data rq 'CodeSearchPath))]) "&")))
    (def (put-found! total results languages) (put! rq 'SearchResults results 'SearchResultLanguages languages 'Page (pagination total size at 5 params)))
    (cond
     ((null? repos) (put-found! 0 [] []))
     ((with-lock gate (lambda () (and (< going together) (begin (set! going (+ going 1)) #t))))
      (unwind-protect
       (let* ((until (+ seconds (time->seconds (current-time)))) (match (match-of phrases)) (all (gather repos match path "" may? until)) (hits (if (string=? language "") all (gather repos match path language may? until))) (total (length hits)))
         (put-found! total (filter-map (cut result-of <> phrases) (first-of (let loop ((l hits) (n (* size (- at 1)))) (if (or (null? l) (<= n 0)) l (loop (cdr l) (- n 1)))) size)) (languages-in all)))
       (with-lock gate (lambda () (set! going (- going 1))))))
     (else (put! rq 'CodeIndexerUnavailable #t) (put-found! 0 [] [])))))
(def (without-slashes-around s)
  (let* ((n (string-length s)) (from (let loop ((i 0)) (if (and (< i n) (char=? (string-ref s i) #\/)) (loop (+ i 1)) i))) (to (let loop ((i n)) (if (and (> i from) (char=? (string-ref s (- i 1)) #\/)) (loop (- i 1)) i)))) (substring s from to)))

;; a file found, with the first place that fits: as the page wants it, or #f when git hasn't got it any more
(def (result-of hit phrases)
  (with ([id commit path language blob at] hit)
    (let* ((repo (repo-by-id id)) (bytes (and repo (git-bytes (repo-path repo) "cat-file" "blob" blob))))
      (and bytes
           (let (lines (lines-around (text-of bytes) phrases))
             (new-object 'Result 'RepoID id 'Filename path 'CommitID commit 'Language language 'Color (if (string=? language "") "" (color language)) 'UpdatedUnix at
               'Lines (map (lambda (l h) (new-object 'ResultLine 'Num (car l) 'FormattedContent (html h))) lines (search-lines path (map cdr lines)))))))))
;; the lines of it, one before and one after => ((number text . #f or [from to] in bytes) …). At most twenty, and of a very long one a piece
(def (lines-around s phrases)
  (let* ((n (string-length s)) (found (or (first-match s phrases) (cons 0 0)))
         (start-of (lambda (i) (let loop ((i i)) (if (or (<= i 0) (char=? (string-ref s (- i 1)) #\newline)) (max i 0) (loop (- i 1))))))
         (end-of (lambda (i) (let loop ((i i)) (if (or (>= i n) (char=? (string-ref s i) #\newline)) (min i n) (loop (+ i 1))))))
         (first (start-of (- (start-of (car found)) 1))) (last (end-of (cdr found))) (last (if (< (+ last 1) n) (end-of (+ last 1)) last)))
    (let loop ((from first) (number (let count ((i 0) (k 1)) (if (>= i first) k (count (+ i 1) (if (char=? (string-ref s i) #\newline) (+ k 1) k))))) (left 20) (out []))
      (if (or (> from last) (zero? left)) (reverse out)
        (let* ((end (end-of from)) (stop (if (and (> end from) (char=? (string-ref s (- end 1)) #\return)) (- end 1) end)) (a (max from (car found))) (b (min stop (cdr found))) (here? (< a b))
               (start (if (> (- stop from) 2000) (max from (- (if here? a from) 200)) from)) (stop (min stop (+ start 2000))) (b (min b stop)))
          (loop (+ end 1) (+ number 1) (- left 1)
                (cons (cons* number (substring s start stop) (and here? [(bytes-of s start a) (bytes-of s start b)])) out)))))))
(def (bytes-of s from to) (u8vector-length (string->utf8 (substring s from to))))
