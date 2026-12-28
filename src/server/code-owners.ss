;;; code-owners.ss: a CODEOWNERS file on the default branch says who is asked to review what (models/issues/pull.go, services/issue/pull.go):
;;; each line a regular expression, for the whole path of a file, and then users and @organisation/team. The file comes from whoever may
;;; push. Stricter than Forgejo: only teams that see the repository are asked, and only so many lines and files are looked at.
(import "../text/lists" :std/string/misc "../text/patterns" "../template/value" "helpers" "db" "git" "model" "protection" "web" (only-in "repo" file-warnings) "issues" "issue-write" "pulls" "merges" "reviews")
(export owners-in)

(defstruct owned (rx not? users teams) final: #t)
(def (tokens line)                          ; \ keeps the next character, # begins a remark
  (let loop ((l (string->list (string-trim line))) (word []) (out []))
    (let (done (lambda () (if (null? word) out (cons (list->string (reverse word)) out))))
      (cond ((or (null? l) (char=? (car l) #\#)) (reverse (done))) ((char=? (car l) #\\) (if (null? (cdr l)) (reverse (done)) (loop (cddr l) (cons (cadr l) word) out)))
            ((memv (car l) '(#\space #\tab)) (loop (cdr l) [] (done))) (else (loop (cdr l) (cons (car l) word) out))))))
;; of a repository of `owner`, an id. Only its own teams are ever asked, so of any other organisation the same is said, whether it is there or not
;; 2,000 lines, 5,000 names and three seconds at most, and no pattern that says a thousand times a thousand: it is read at each look at the file too
(def (owners-in s owner)                    ; => (values rules, what is wrong with it)
 (let ((end (+ (time->seconds (current-time)) 3)) (named 0) (weighed 0))
  (let loop ((l (string-split (text-subst s "\r\n" "\n") #\newline)) (n 1) (rules []) (wrong []))
    (def (says . words) (string-append "Line: " (number->string n) ": " (string-concatenate words)))
    (if (or (null? l) (> n 2000) (> named 5000) (> weighed 2000000) (> (time->seconds (current-time)) end)) (values (reverse rules) (reverse (if (null? l) wrong (cons (string-append "File too big: truncated while on line " (number->string n)) wrong))))
      (let* ((words (tokens (car l))) (words (begin (set! named (+ named (length words))) (if (> named 5000) [] words))))
        (cond
         ((null? words) (loop (cdr l) (+ n 1) rules wrong)) ((null? (cdr words)) (loop (cdr l) (+ n 1) rules (cons (says "incorrect format") wrong)))
         (else
          (let* ((not? (string-prefix? "!" (car words))) (pattern (rx-replace "^!" (car words) "")) (weight (rx-weight pattern)) (_ (set! weighed (+ weighed weight))) (rx (and (< (string-length pattern) 1000) (<= weight 50000) (with-catch false (lambda () (rx-compile (string-append "^" pattern "$")))))))
            (if (not rx) (loop (cdr l) (+ n 1) rules (cons (says "incorrect codeowner regexp: " pattern) wrong))
              (let next ((names (cdr words)) (users []) (teams []) (wrong wrong))
                (if (null? names)
                  (if (and (null? users) (null? teams)) (loop (cdr l) (+ n 1) rules (cons (says "no users/groups matched") wrong)) (loop (cdr l) (+ n 1) (cons (make-owned rx not? (reverse users) (reverse teams)) rules) wrong))
                  (let* ((name (rx-replace "^@" (car names) "")) (parts (string-split name #\/)) (bad (lambda (what) (next (cdr names) users teams (cons (says what name) wrong)))))
                    (cond
                     ((not (string-index name #\/)) (let (u (user-by-name name)) (if (and u (memv (hash-ref u 'type) '(0 1))) (next (cdr names) (cons u users) teams wrong) (bad "incorrect codeowner user: "))))
                     ((not (= (length parts) 2)) (bad "incorrect codeowner group: "))
                     (else
                      (let (org (user-by-name (car parts)))
                        (if (not (and org (eqv? (hash-ref org 'type) 1) (eqv? (id-of org) owner))) (bad "incorrect codeowner organization: ")
                          (let (t (row "SELECT * FROM team WHERE org_id = ? AND name = ?" (id-of org) (cadr parts))) (next (cdr names) users (if t (cons t teams) teams) wrong))))))))))))))))))

(def places '("CODEOWNERS" "docs/CODEOWNERS" ".gitea/CODEOWNERS" ".forgejo/CODEOWNERS"))
(def (file-of directory commit)
  (ormap (lambda (path) (let (e (entry-at directory commit (string-split path #\/))) (and e (equal? (entry-type e) "blob") (<= (or (entry-size e) 0) 1048576) (blob directory e)))) places))

;; => a procedure that asks them, in whose name who opened it
(who-owns
 (lambda (repo i)
   (let* ((pr (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i))) (directory (repo-path repo)) (home (branch-commit directory (text (hash-ref repo 'default_branch)))) (poster (user-by-id (hash-ref i 'poster_id)))
          (bytes (and pr home poster (not (on? (hash-ref repo 'is_fork))) (not (work-in-progress (text (hash-ref i 'name)))) (file-of directory home))) (head (and bytes (commit-id directory (head-ref pr)))) (base (and head (branch-commit directory (text (hash-ref pr 'base_branch))))) (from (and base (merge-base directory base head))))
     (if (not from) void
       (let*-values (((rules _) (owners-in (text-of bytes) (hash-ref repo 'owner_id))) ((files) (let cut ((l (files-changed directory from head)) (n 0) (out [])) (if (or (null? l) (= n 3000)) (reverse out) (cut (cdr l) (+ n 1) (cons (car l) out))))) ((end) (+ (time->seconds (current-time)) 3))
                     ((meant) (filter (lambda (r) (and (< (time->seconds (current-time)) end) (ormap (lambda (f) (let (fits? (and (rx-find (owned-rx r) f) #t)) (if (owned-not? r) (not fits?) fits?))) files))) rules))
                     ((unique) (lambda (l) (let loop ((l l) (seen []) (out [])) (cond ((null? l) (reverse out)) ((memv (id-of (car l)) seen) (loop (cdr l) seen out)) (else (loop (cdr l) (cons (id-of (car l)) seen) (cons (car l) out)))))))
                     ((users) (filter (lambda (u) (and (eqv? (hash-ref u 'type) 0) (not (eqv? (id-of u) (id-of poster))) (can? (mode-of u (id-of repo)) repo 3 1))) (unique (append-all (map owned-users meant)))))
                     ((teams) (filter (lambda (t) (and (eqv? (hash-ref t 'org_id) (hash-ref repo 'owner_id)) (value "SELECT id FROM team_repo WHERE team_id = ? AND repo_id = ?" (id-of t) (id-of repo)))) (unique (append-all (map owned-teams meant))))))
         (lambda () (for-each (lambda (u) (ask! poster repo i u)) users) (for-each (lambda (t) (ask-team! poster repo i t)) teams)))))))
(draft-no-more (lambda (repo i) (((who-owns) repo i))))
(file-warnings (cons (lambda (path s repo-id) (and (member path places) (let-values (((_ wrong) (owners-in s (value "SELECT owner_id FROM repository WHERE id = ?" repo-id)))) (and (pair? wrong) (joined wrong "\n"))))) (file-warnings)))
