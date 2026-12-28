;;; vulnerabilities.ss: private reports of holes in what a repository holds, and what is published of them: rows, and who may see them. A SECURITY
;;; BOUNDARY: `seen-at` and `reports-for` are the only ways to a report; both ask `sees-private?`. Forgejo has nothing like it, so the tables are
;;; our own (data/own-*.sql) and Forgejo passes them over. Nothing of a report goes anywhere else: no feed, search, webhook, API or reference.
(import :std/string/misc (only-in :std/crypto/random random-bytes) "settings" (only-in "helpers" current-seconds) "db" "git" "model" (only-in "funding" entry-folded))
(export own-tables-there? look-for-own-tables! takes-reports? take-reports! policy-of security-tab? sees-private? seen-at reports-for count-reports advisories count-advisories
        comments-of administrators open-report! report-changed! comment-on! comment-changed! set-state! save-advisory! publish! withdraw! forget-reports-of! forget-comments-by! forget-reports-by!
        open-state accepted-state published-state closed-state most-comments)

(def open-state 1) (def accepted-state 2) (def published-state 3) (def closed-state 4) ; in the order of a list
(def (key r) (hash-ref r 'id))

;; They are made when the server starts (fresh.ss). Without them, after AUTO_MIGRATION = false say, or for a command on an older database, there are no reports
(def there 'unknown)
(def (own-tables-there?) (when (eq? there 'unknown) (look-for-own-tables!)) there)
(def (look-for-own-tables!)
  (set! there (eqv? 1 (value (if (member (string-downcase (setting "database.DB_TYPE" "sqlite3")) '("sqlite3" "sqlite")) "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'forgerbil_vulnerability'"
                                 "SELECT count(*) FROM information_schema.tables WHERE table_schema = current_schema() AND table_name = 'forgerbil_vulnerability'")))))

;;; What a repository has

(def (takes-reports? repo) (and (value "SELECT id FROM forgerbil_vulnerability_repo WHERE repo_id = ?" (key repo)) #t))
(def (take-reports! repo on?)
  (in-transaction
   (lambda ()
     (cond ((not on?) (run! "DELETE FROM forgerbil_vulnerability_repo WHERE repo_id = ?" (key repo)))
           ((and (repo-by-id (key repo)) (not (takes-reports? repo))) (run! "INSERT INTO forgerbil_vulnerability_repo (repo_id, created_unix) VALUES (?, ?)" (key repo) (current-seconds)))))))

;; its SECURITY.md on the default branch => (path . entry), or #f. For who may read the code: the caller asks
(def places '("security.md" "docs/security.md" ".forgejo/security.md" ".gitea/security.md" ".github/security.md"))
(def (policy-of repo)
  (let (branch (and (not (on? (hash-ref repo 'is_empty))) (row "SELECT commit_id FROM branch WHERE repo_id = ? AND name = ? AND is_deleted = 0" (key repo) (text (hash-ref repo 'default_branch)))))
    (and branch
      (let* ((directory (repo-path repo)) (id (hash-ref branch 'commit_id))
             (here (remembered [directory 'policy id] (lambda () (or (ormap (lambda (place) (let (p (entry-folded directory id place)) (and p (not (equal? (entry-mode (cdr p)) "120000")) p))) places) 'none)))))
        (and (pair? here) here)))))

;; is there a "Security" beside "Issues" for u
(def (security-tab? u repo mode)
  (and (own-tables-there?)
    (or (at-least? mode 3)
        (let (r (row "SELECT (SELECT count(*) FROM forgerbil_vulnerability_repo WHERE repo_id = ?) AS taking, (SELECT count(*) FROM forgerbil_vulnerability WHERE repo_id = ? AND state = 3) AS published, (SELECT count(*) FROM forgerbil_vulnerability WHERE repo_id = ? AND reporter_id = ?) AS mine" (key repo) (key repo) (key repo) (if u (key u) 0)))
          (> (+ (hash-ref r 'taking) (hash-ref r 'published) (hash-ref r 'mine)) 0))
        (and (can? mode repo 1 1) (policy-of repo) #t))))

;;; Who may see

;; The one question, asked anew each time: the repository's administrators, whatever units they have, and who wrote it as long as they may read the
;; repository. mode: what u may do there now (access-mode); a token's isn't one: no address of the API leads here
(def (sees-private? u mode v)
  (and u (at-least? mode 1) (or (at-least? mode 3) (eqv? (hash-ref v 'reporter_id) (key u)))))
;; what everybody who reads the repository gets of a published one, and nothing besides: a table of its own, so that no page can show more
(def (public-part v)
  (let (p (make-hash-table))
    (for-each (lambda (k) (hash-put! p k (hash-ref v k))) '(number public_title public_severity public_affected public_fixed public_cve public_content published_unix corrected_unix))
    (hash-put! p 'reporter_id (if (on? (hash-ref v 'public_names)) (hash-ref v 'reporter_id) #f)) p))
;; => (private . its row), (public . its public part) or #f, for who may not see it as for one that isn't there
(def (seen-at u repo mode number)
  (let (v (row "SELECT * FROM forgerbil_vulnerability WHERE repo_id = ? AND number = ?" (key repo) number))
    (cond ((not v) #f) ((sees-private? u mode v) (cons 'private v)) ((and (at-least? mode 1) (eqv? (hash-ref v 'state) published-state)) (cons 'public (public-part v))) (else #f))))

(def (reports-for u repo mode size at)      ; the page at of those u may see
  (cond ((not (and u (at-least? mode 1))) [])
        ((at-least? mode 3) (rows "SELECT * FROM forgerbil_vulnerability WHERE repo_id = ? ORDER BY state, updated_unix DESC, id LIMIT ? OFFSET ?" (key repo) size (* size (- at 1))))
        (else (filter (cut sees-private? u mode <>) (rows "SELECT * FROM forgerbil_vulnerability WHERE repo_id = ? AND reporter_id = ? ORDER BY state, updated_unix DESC, id LIMIT ? OFFSET ?" (key repo) (key u) size (* size (- at 1)))))))
(def (count-reports u repo mode)
  (cond ((not (and u (at-least? mode 1))) 0) ((at-least? mode 3) (value "SELECT count(*) FROM forgerbil_vulnerability WHERE repo_id = ?" (key repo)))
        (else (value "SELECT count(*) FROM forgerbil_vulnerability WHERE repo_id = ? AND reporter_id = ?" (key repo) (key u)))))
(def (advisories repo size at) (map public-part (rows "SELECT * FROM forgerbil_vulnerability WHERE repo_id = ? AND state = 3 ORDER BY published_unix DESC, id DESC LIMIT ? OFFSET ?" (key repo) size (* size (- at 1)))))
(def (count-advisories repo) (value "SELECT count(*) FROM forgerbil_vulnerability WHERE repo_id = ? AND state = 3" (key repo)))
(def (comments-of v) (rows "SELECT * FROM forgerbil_vulnerability_comment WHERE vulnerability_id = ? ORDER BY id" (key v))) ; v: a whole row, so somebody's who sees it

;; the people who administer it, for a letter or a notification; each is asked for as at a page. No word of the site's administrators, who may see it all
(def (administrators repo)
  (let ((id (key repo)) (owner (user-by-id (hash-ref repo 'owner_id))) (seen (make-hash-table)))
    (filter-map
     (lambda (r)
       (let* ((uid (hash-ref r 'uid)) (u (and (not (hash-get seen uid)) (user-by-id uid))))
         (hash-put! seen uid #t)
         (and u owner (eqv? (hash-ref u 'type) 0) (on? (hash-ref u 'is_active)) (not (on? (hash-ref u 'prohibit_login))) (at-least? (access-mode u owner repo) 3) u)))
     (append [(hash (uid (hash-ref repo 'owner_id)))] (rows "SELECT user_id AS uid FROM access WHERE repo_id = ? AND mode >= 3 ORDER BY user_id LIMIT 200" id)
             (rows "SELECT DISTINCT tu.uid FROM team_user tu JOIN team t ON t.id = tu.team_id JOIN team_repo tr ON tr.team_id = t.id WHERE tr.repo_id = ? AND t.authorize >= 3 ORDER BY tu.uid LIMIT 200" id)))))

;;; Changes. Callers ask who may; each is a transaction, and gives #f when the report is gone

(def reports-a-day 10) (def reports-here-a-day 50) (def comments-a-day 100) (def most-comments 1000) ; the first three count who isn't an administrator there
(def (since-yesterday) (- (current-seconds) 86400))
;; a report's number tells nothing of how many there are: one published would say so
(def (new-number repo)
  (let* ((b (random-bytes 4)) (n (+ 100000 (modulo (+ (* 16777216 (u8vector-ref b 0)) (* 65536 (u8vector-ref b 1)) (* 256 (u8vector-ref b 2)) (u8vector-ref b 3)) 900000))))
    (if (value "SELECT id FROM forgerbil_vulnerability WHERE repo_id = ? AND number = ?" (key repo) n) (new-number repo) n)))
;; => its number, `many` or #f
(def (open-report! u repo admin? title severity affected content)
  (in-transaction
   (lambda ()
     (cond
      ((not (repo-by-id (key repo))) #f)
      ((and (not admin?) (or (>= (value "SELECT count(*) FROM forgerbil_vulnerability WHERE reporter_id = ? AND created_unix > ?" (key u) (since-yesterday)) reports-a-day)
                             (>= (value "SELECT count(*) FROM forgerbil_vulnerability WHERE repo_id = ? AND created_unix > ?" (key repo) (since-yesterday)) reports-here-a-day))) 'many)
      (else
       (let ((n (new-number repo)) (now (current-seconds)))
         (run! "INSERT INTO forgerbil_vulnerability (repo_id, number, reporter_id, state, title, severity, affected, content, created_unix, updated_unix, public_title, public_severity, public_affected, public_fixed, public_cve, public_content, public_names, published_unix, corrected_unix) VALUES (?, ?, ?, 1, ?, ?, ?, ?, ?, ?, '', 0, '', '', '', '', 0, 0, 0)"
               (key repo) n (key u) title severity affected content now now)
         n))))))
(def (touch! v) (run! "UPDATE forgerbil_vulnerability SET updated_unix = ? WHERE id = ?" (current-seconds) (key v)))
(def (still-there? v) (and (value "SELECT id FROM forgerbil_vulnerability WHERE id = ?" (key v)) #t))
(def (changing v thunk) (in-transaction (lambda () (and (still-there? v) (let (r (thunk)) (when r (touch! v)) r)))))
(def (report-changed! v title severity affected content) ; content: #f leaves it: only who wrote it changes that
  (changing v (lambda ()
    (run! "UPDATE forgerbil_vulnerability SET title = ?, severity = ?, affected = ? WHERE id = ?" title severity affected (key v))
    (when content (run! "UPDATE forgerbil_vulnerability SET content = ? WHERE id = ?" content (key v))) #t)))
(def (comment-on! u v admin? content)       ; => its id, `many` or #f
  (in-transaction
   (lambda ()
     (cond ((not (still-there? v)) #f)
           ((or (>= (value "SELECT count(*) FROM forgerbil_vulnerability_comment WHERE vulnerability_id = ?" (key v)) most-comments)
                (and (not admin?) (>= (value "SELECT count(*) FROM forgerbil_vulnerability_comment WHERE poster_id = ? AND created_unix > ?" (key u) (since-yesterday)) comments-a-day))) 'many)
           (else (let (now (current-seconds)) (run! "INSERT INTO forgerbil_vulnerability_comment (repo_id, vulnerability_id, poster_id, content, created_unix, updated_unix) VALUES (?, ?, ?, ?, ?, ?)" (hash-ref v 'repo_id) (key v) (key u) content now now))
                 (let (id (last-id)) (touch! v) id))))))
(def (comment-changed! u v id content)      ; their own, in this report
  (changing v (lambda ()
    (and (value "SELECT id FROM forgerbil_vulnerability_comment WHERE id = ? AND vulnerability_id = ? AND poster_id = ?" id (key v) (key u))
         (begin (run! "UPDATE forgerbil_vulnerability_comment SET content = ?, updated_unix = ? WHERE id = ?" content (current-seconds) id) #t)))))
(def (set-state! v state)                   ; one that is published is withdrawn first
  (changing v (lambda () (run! "UPDATE forgerbil_vulnerability SET state = ? WHERE id = ? AND state <> 3" state (key v)) #t)))
(def (save-advisory! v title severity affected fixed cve content names?)
  (changing v (lambda ()
    (run! "UPDATE forgerbil_vulnerability SET public_title = ?, public_severity = ?, public_affected = ?, public_fixed = ?, public_cve = ?, public_content = ?, public_names = ?, corrected_unix = ? WHERE id = ?" title severity affected fixed cve content (if names? 1 0) (current-seconds) (key v)) #t)))
(def (publish! v)                           ; with what was saved before, in the same transaction
  (changing v (lambda () (let (now (current-seconds)) (run! "UPDATE forgerbil_vulnerability SET published_unix = ?, corrected_unix = ? WHERE id = ? AND state <> 3" now now (key v))) (run! "UPDATE forgerbil_vulnerability SET state = 3 WHERE id = ?" (key v)) #t)))
(def (withdraw! v) (changing v (lambda () (run! "UPDATE forgerbil_vulnerability SET state = 2 WHERE id = ? AND state = 3" (key v)) #t)))

;;; When what they belong to goes; in the transaction that does it

(def (forget-reports-of! repo-id)
  (when (own-tables-there?)
    (run! "DELETE FROM forgerbil_vulnerability_comment WHERE repo_id = ?" repo-id) (run! "DELETE FROM forgerbil_vulnerability WHERE repo_id = ?" repo-id) (run! "DELETE FROM forgerbil_vulnerability_repo WHERE repo_id = ?" repo-id)))
;; an account deleted with all it wrote. What was published stays, without a word of theirs: administrators wrote that
(def (forget-comments-by! uid) (when (own-tables-there?) (run! "DELETE FROM forgerbil_vulnerability_comment WHERE poster_id = ?" uid)))
(def (forget-reports-by! uid)
  (when (own-tables-there?)
    (forget-comments-by! uid)
    (run! "DELETE FROM forgerbil_vulnerability_comment WHERE vulnerability_id IN (SELECT id FROM forgerbil_vulnerability WHERE reporter_id = ? AND state <> 3)" uid)
    (run! "DELETE FROM forgerbil_vulnerability WHERE reporter_id = ? AND state <> 3" uid)
    (run! "UPDATE forgerbil_vulnerability SET reporter_id = -1, title = public_title, affected = public_affected, content = '', public_names = 0 WHERE reporter_id = ?" uid)))
