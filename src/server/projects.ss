;;; projects.ss: projects, boards with columns that issues lie in, as rows (models/project, models/issues/issue_project.go). One belongs to
;;; a repository, a person or an organisation. Callers ask who may, and hold the transaction.
(import :std/string/misc "../template/value" "settings" "locale" "helpers" "db" "model")
(export #t)

(def of-person 1) (def of-repo 2) (def of-org 3)       ; project.type
(def (owner-type u) (if (eqv? (hash-ref u 'type) 1) of-org of-person))
(def (project-by-id id) (and id (> id 0) (row "SELECT * FROM project WHERE id = ?" id)))
(def (project-link p)
  (let ((id (number->string (hash-ref p 'id))) (owner (or (hash-ref p 'owner_id) 0)))
    (if (eqv? (hash-ref p 'type) of-repo) (let (r (repo-by-id (hash-ref p 'repo_id))) (if r (string-append (repo-link r) "/projects/" id) ""))
        (let (u (user-by-id owner)) (if u (string-append "/" (path-escape (hash-ref u 'name)) "/-/projects/" id) "")))))
(def (project-object p)
  (let (link (delay (project-link p)))
    (new-object 'Project 'ID (hash-ref p 'id) 'Title (hash-ref p 'title) 'Description (text (hash-ref p 'description)) 'IsClosed (on? (hash-ref p 'is_closed)) 'CardType (or (hash-ref p 'card_type) 0) 'Type (hash-ref p 'type) 'IsGhost #f
      'IconName (if (eqv? (hash-ref p 'type) of-repo) "octicon-project" "octicon-project-symlink") 'RenderedContent (html "") 'Link (lambda _ (force link)))))
(def (project-of-issue id) (row "SELECT project.* FROM project JOIN project_issue ON project_issue.project_id = project.id WHERE project_issue.issue_id = ? LIMIT 1" id))
(def (deleted-project id) (new-object 'Project 'ID -1 'IsGhost #t 'Title (tr-text "repo.issues.deleted_project") 'Type of-repo 'Link (lambda _ "")))

;;; Who may. What an organisation's teams say of a unit; with none of them: whether everybody may read there

(def (org-unit-mode u org unit)
  (let (teams (if u (rows "SELECT team.id AS id, team.authorize AS authorize FROM team JOIN team_user ON team_user.team_id = team.id WHERE team.org_id = ? AND team_user.uid = ?" (hash-ref org 'id) (hash-ref u 'id)) []))
    (cond ((and u (on? (hash-ref u 'is_admin))) 4)
          ((pair? teams) (foldl max 0 (map (lambda (t) (if (>= (hash-ref t 'authorize) 3) 4 (or (value "SELECT max(access_mode) FROM team_unit WHERE team_id = ? AND type = ?" (hash-ref t 'id) unit) 0))) teams)))
          (else (if (sees-owner? u org) 1 0)))))
;; the projects somebody has for themselves, or an organisation's
(def (owner-projects-mode u owner)
  (cond ((not (sees-owner? u owner)) 0) ((eqv? (hash-ref owner 'type) 1) (org-unit-mode u owner 8)) ((and u (eqv? (hash-ref u 'id) (hash-ref owner 'id))) 4) (else 1)))
;; may an issue of this repository be put into it? => #f: yes; 'gone: it isn't one of theirs, 'forbidden
(def (why-not-into u repo mode p)
  (let (owner (user-by-id (hash-ref repo 'owner_id)))
    (cond
     ((not p) 'gone)
     ((eqv? (hash-ref p 'type) of-repo) (cond ((not (and (eqv? (hash-ref p 'repo_id) (hash-ref repo 'id)) (can? mode repo 8 1))) 'gone) ((not (or (can? mode repo 2 2) (can? mode repo 3 2))) 'forbidden) (else #f)))
     ((not (and (eqv? (hash-ref p 'owner_id) (hash-ref owner 'id)) (> (owner-projects-mode u owner) 0))) 'gone)
     ((not (or (can? mode repo 2 2) (can? mode repo 3 2))) 'forbidden)
     (else #f))))
;; those a repository's issues can go into: its own, then its owner's; => rows
(def (projects-for u repo mode closed?)
  (let ((owner (user-by-id (hash-ref repo 'owner_id))) (closed (if closed? 1 0)))
    (append (if (can? mode repo 8 1) (rows "SELECT * FROM project WHERE repo_id = ? AND type = 2 AND is_closed = ? ORDER BY id" (hash-ref repo 'id) closed) [])
            (if (> (owner-projects-mode u owner) 0) (rows "SELECT * FROM project WHERE owner_id = ? AND type = ? AND is_closed = ? ORDER BY id" (hash-ref owner 'id) (owner-type owner) closed) []))))

;;; Changing one

(def (project-now) (current-seconds))
(def (columns-of id) (rows "SELECT * FROM project_board WHERE project_id = ? ORDER BY sorting, id" id))
(def (column-of p id) (and id (> id 0) (row "SELECT * FROM project_board WHERE id = ? AND project_id = ?" id (hash-ref p 'id))))
(def (names-set name default) (filter (lambda (s) (not (string=? s ""))) (map string-trim (string-split (setting name default) #\,))))
(def templates-known '(("none" . 0) ("basic_kanban" . 1) ("bug_triage" . 2)))
(def cards-known '(("text_only" . 0) ("images_and_text" . 1)))
(def (add-column! p title color default? sorting (by (hash-ref p 'creator_id)))
  (let (at (project-now)) (run! "INSERT INTO project_board (title, \"default\", sorting, color, project_id, creator_id, created_unix, updated_unix) VALUES (?, ?, ?, ?, ?, ?, ?, ?)" title (if default? 1 0) sorting color (hash-ref p 'id) by at at)))
;; owner: a user's row, or #f when it is a repository's. => its row. Like Forgejo's, it doesn't say who made it.
(def (new-project! owner repo title description template card)
  (let (at (project-now))
    (run! "INSERT INTO project (title, description, owner_id, repo_id, creator_id, is_closed, board_type, card_type, type, created_unix, updated_unix, closed_date_unix) VALUES (?, ?, ?, ?, 0, FALSE, ?, ?, ?, ?, ?, 0)" title description (if repo 0 (hash-ref owner 'id)) (if repo (hash-ref repo 'id) 0) template card (if repo of-repo (owner-type owner)) at at)
    (let (p (row "SELECT * FROM project WHERE id = (SELECT max(id) FROM project WHERE title = ? AND created_unix = ?)" title at))
      (when repo (count-projects! (hash-ref repo 'id)))
      (unless (zero? template)
        (add-column! p "Backlog" "" #t 0)
        (let loop ((l (if (eqv? template 2) (names-set "project.PROJECT_BOARD_BUG_TRIAGE_TYPE" "Needs triage, High priority, Low priority, Closed") (names-set "project.PROJECT_BOARD_BASIC_KANBAN_TYPE" "To do, In progress, Done"))) (n 1)) (when (pair? l) (add-column! p (car l) "" #f n) (loop (cdr l) (+ n 1)))))
      p)))
(def (count-projects! repo-id)
  (when (and repo-id (> repo-id 0))
    (run! "UPDATE repository SET num_projects = (SELECT count(*) FROM project WHERE repo_id = ? AND type = 2), num_closed_projects = (SELECT count(*) FROM project WHERE repo_id = ? AND type = 2 AND is_closed = 1) WHERE id = ?" repo-id repo-id repo-id)))
(def (change-project! p title description card) (run! "UPDATE project SET title = ?, description = ?, card_type = ?, updated_unix = ? WHERE id = ?" title description card (project-now) (hash-ref p 'id)))
(def (close-project! p close?)
  (unless (eq? close? (on? (hash-ref p 'is_closed)))
    (let (at (project-now)) (run! "UPDATE project SET is_closed = ?, closed_date_unix = ?, updated_unix = ? WHERE id = ?" (if close? 1 0) at at (hash-ref p 'id))) (count-projects! (hash-ref p 'repo_id))))
(def (delete-project! p)
  (let (id (hash-ref p 'id)) (run! "DELETE FROM project_issue WHERE project_id = ?" id) (run! "DELETE FROM project_board WHERE project_id = ?" id) (run! "DELETE FROM project WHERE id = ?" id) (count-projects! (hash-ref p 'repo_id))))
(def (delete-projects-of! owner-id) (for-each delete-project! (rows "SELECT * FROM project WHERE owner_id = ? AND type <> 2" owner-id))) ; with its owner

;;; Columns

(def most-columns 20)
(def (next-place sql . given) (let (n (apply value sql given)) (if n (+ n 1) 0)))
(def (new-column! p title color by)         ; by: who's id => #f: there are too many
  (let ((n (value "SELECT count(*) FROM project_board WHERE project_id = ?" (hash-ref p 'id))) (at (next-place "SELECT max(sorting) FROM project_board WHERE project_id = ?" (hash-ref p 'id))))
    (and (< n most-columns) (<= at 127) (begin (add-column! p title color (zero? n) at by) #t))))
(def (change-column! c title color) (run! "UPDATE project_board SET title = ?, color = ?, updated_unix = ? WHERE id = ?" (if (string=? title "") (text (hash-ref c 'title)) title) color (project-now) (hash-ref c 'id)))
(def (default-column! p)                    ; where issues come in; made if there is none
  (let (find (lambda () (row "SELECT * FROM project_board WHERE project_id = ? AND \"default\" = 1 ORDER BY id DESC LIMIT 1" (hash-ref p 'id))))
    (or (find) (begin (add-column! p "Uncategorized" "" #t (next-place "SELECT max(sorting) FROM project_board WHERE project_id = ?" (hash-ref p 'id))) (find)))))
(def (make-default! p c) (run! "UPDATE project_board SET \"default\" = 0, updated_unix = ? WHERE project_id = ? AND \"default\" = 1" (project-now) (hash-ref p 'id)) (run! "UPDATE project_board SET \"default\" = 1, updated_unix = ? WHERE id = ?" (project-now) (hash-ref c 'id)))
(def (delete-column! p c)                   ; not the default one; its issues go there
  (let* ((to (hash-ref (default-column! p) 'id)) (from (next-place "SELECT max(sorting) FROM project_issue WHERE project_id = ? AND project_board_id = ?" (hash-ref p 'id) to)))
    (let loop ((l (rows "SELECT id FROM project_issue WHERE project_board_id = ? ORDER BY sorting, id" (hash-ref c 'id))) (n from)) (when (pair? l) (run! "UPDATE project_issue SET project_board_id = ?, sorting = ? WHERE id = ?" to n (hash-ref (car l) 'id)) (loop (cdr l) (+ n 1))))
    (run! "DELETE FROM project_board WHERE id = ?" (hash-ref c 'id))))
;; places: ((id . place) …), all of them and each once; => #f if it isn't so. Two can't have one place, not even for a moment
(def (each-once? l) (let loop ((l l)) (or (null? l) (and (not (member (car l) (cdr l))) (loop (cdr l))))))
(def (move-columns! p places)
  (let (ids (map (cut hash-ref <> 'id) (columns-of (hash-ref p 'id))))
    (and (= (length ids) (length places)) (each-once? (map car places)) (each-once? (map cdr places)) (andmap (lambda (x) (and (memv (car x) ids) (<= 0 (cdr x) 127))) places)
         (begin (for-each (lambda (x) (run! "UPDATE project_board SET sorting = ? WHERE id = ?" (- -1 (cdr x)) (car x))) places) (for-each (lambda (x) (run! "UPDATE project_board SET sorting = ? WHERE id = ?" (cdr x) (car x))) places) #t))))

;;; Issues in columns

(def (into-project! issue-id p (c #f))      ; at the end of the column; p #f: out of any
  (run! "DELETE FROM project_issue WHERE issue_id = ?" issue-id)
  (when p
    (let (c (hash-ref (or c (default-column! p)) 'id))
      (run! "INSERT INTO project_issue (issue_id, project_id, project_board_id, sorting) VALUES (?, ?, ?, ?)" issue-id (hash-ref p 'id) c (next-place "SELECT max(sorting) FROM project_issue WHERE project_id = ? AND project_board_id = ?" (hash-ref p 'id) c)))))
;; issues of the project go into this column, to those places; what else lies there comes after them. => #f if one isn't in the project
(def (move-issues! p c places)
  (let ((column (hash-ref c 'id)) (id (hash-ref p 'id)))
    (and (each-once? (map car places)) (each-once? (map cdr places)) (andmap (lambda (x) (<= 0 (cdr x) 1000000)) places)
         (andmap (lambda (x) (value "SELECT id FROM project_issue WHERE project_id = ? AND issue_id = ?" id (car x))) places)
         (begin
           (run! "UPDATE project_issue SET sorting = -(sorting + 1) WHERE project_board_id = ? AND sorting >= 0" column)
           (for-each (lambda (x) (run! "UPDATE project_issue SET project_board_id = ?, sorting = ? WHERE project_id = ? AND issue_id = ?" column (cdr x) id (car x))) places)
           (let loop ((l (rows "SELECT id FROM project_issue WHERE project_board_id = ? AND sorting < 0 ORDER BY sorting DESC" column)) (n (+ 1 (foldl max 0 (map cdr places)))))
             (when (pair? l) (run! "UPDATE project_issue SET sorting = ? WHERE id = ?" n (hash-ref (car l) 'id)) (loop (cdr l) (+ n 1))))
           #t))))
