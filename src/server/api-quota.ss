;;; api-quota.ss: the API's addresses for quota (routers/api/v1/{admin,user,org,shared}/quota*.go): what is used, rules, groups of them, who is in one.
;;; None of them is there unless [quota] ENABLED is. A security boundary: `admin!`, `signed!` and `owner!` decide.
(import "../text/lists" (only-in "issue-view" comment-link) (only-in "issue-write" insert!) :std/string/misc "../template/value" "settings" "helpers" "db" "model" "web" "api" "api-objects" "quota" "packages" (only-in "package-rules" version-link) (only-in "api-read" ok row-id listed!) (only-in "api-write" nothing) (only-in "api-orgs" define-org! owner!) (only-in "api-admin" admin!) (only-in "issues" append-map*))
(export)

(def (there!) (unless (quota-on?) (missing)))
(def (define-quota-api! method pattern handler) (define-api! method (string-append "admin/quota/" pattern) ["admin"] (lambda (c . rest) (there!) (admin! c) (apply handler c rest))))

;;; As JSON

(def (rule-json r name?) (list->vector (append (if name? (list "name" (quota-rule-name r)) []) (list "limit" (quota-rule-limit r)) (if (null? (quota-rule-subjects r)) [] (list "subjects" (map subject-name (quota-rule-subjects r)))))))
(def (group-json g names?) (list->vector (append (if names? (list "name" (quota-group-name g)) []) (list "rules" (map (cut rule-json <> names?) (quota-group-rules g))))))
(def (quota-json id names?)
  (let* ((u (used-by id)) (of (lambda (name) (vector-ref u (subject-number name)))))
    (vector "used" (vector "size" (vector "repos" (vector "public" (of "size:repos:public") "private" (of "size:repos:private")) "git" (vector "LFS" (of "size:git:lfs"))
                                          "assets" (vector "attachments" (vector "issues" (of "size:assets:attachments:issues") "releases" (of "size:assets:attachments:releases")) "artifacts" (of "size:assets:artifacts") "packages" (vector "all" (of "size:assets:packages:all")))))
            "groups" (map (cut group-json <> names?) (groups-for id)))))

;;; Somebody's own, and an organisation's for its owners

(def (check-json c id)
  (let* ((name (string-trim (asked c "subject")))) (unless (subject-number name) (stop 422 (string-append "unrecognized quota limit subject: [subject: " name "]"))) (ok (room-for? id name))))
(def (part c id sql order)                  ; a page of the rows, and how many there are
  (let ((n (page-size c)) (args (if (string-contains sql "package") [id id] [id])))
    (values (apply rows (string-append "SELECT " sql " ORDER BY " order " LIMIT " (number->string n) " OFFSET " (number->string (* n (- (page-at c) 1)))) args)
            (apply value (string-append "SELECT count(*) " (let (i (string-contains sql "FROM")) (substring sql i (string-length sql)))) args))))
(def (files-json c id)
  (let-values (((l total) (part c id "attachment.* FROM attachment JOIN repository ON attachment.repo_id = repository.id WHERE repository.owner_id = ?" "attachment.size DESC, attachment.id")))
    (listed! c
      (map (lambda (a)
             (let*-values (((of) (values (lambda (k) (or (hash-ref a k) 0)))) ((repo) (repo-by-id (of 'repo_id))) ((issue) (and (> (of 'issue_id) 0) (row "SELECT * FROM issue WHERE id = ?" (of 'issue_id))))
                           ((release) (and (> (of 'release_id) 0) (row "SELECT * FROM release WHERE id = ?" (of 'release_id))))
                           ((api html) (cond (release (values (string-append (repo-api-url repo) "/releases/" (number->string (row-id release))) (string-append (repo-page-url repo) "/releases/tag/" (path-escape-segments (text (hash-ref release 'tag_name))))))
                                             ((and issue (> (of 'comment_id) 0)) (values (string-append (repo-api-url repo) "/issues/comments/" (number->string (of 'comment_id))) (comment-link (issue-url repo issue) (of 'comment_id))))
                                             (issue (values (issue-api-url repo issue) (issue-url repo issue))) (else (values "" "")))))
               (vector "name" (text (hash-ref a 'name)) "size" (of 'size) "api_url" (string-append api "/assets/" (number->string (row-id a))) "contained_in" (vector "api_url" api "html_url" html))))
           l) total)))
(def (packages-json c id)
  (let-values (((l total) (part c id (string-append "package_version.* FROM package_version JOIN package_file ON package_file.version_id = package_version.id JOIN package_blob ON package_file.blob_id = package_blob.id JOIN package ON package_version.package_id = package.id "
                                                    "LEFT JOIN repository ON package.repo_id = repository.id WHERE (repository.owner_id = ? OR (package.repo_id = 0 AND package.owner_id = ?))") "package_blob.size DESC, package_file.id")))
    (listed! c
      (map (lambda (v)
             (let* ((p (package-by-id (hash-ref v 'package_id))) (owner (user-by-id (hash-ref p 'owner_id))) (type (assoc (hash-ref p 'type) package-types)))
               (vector "name" (hash-ref p 'name) "type" (type-title (hash-ref p 'type)) "version" (hash-ref v 'version) "size" (sum-of (map (lambda (f) (hash-ref (blob-by-id (hash-ref f 'blob_id)) 'size)) (files-of v))) "html_url" (outer (version-link owner p v)))))
           l) total)))
(def (artifacts-json c id)
  (let-values (((l total) (part c id "action_artifact.* FROM action_artifact JOIN repository ON action_artifact.repo_id = repository.id WHERE repository.owner_id = ? AND action_artifact.status NOT IN (4, 5, 6)" "action_artifact.file_compressed_size DESC, action_artifact.id")))
    (listed! c
      (map (lambda (a) (let ((repo (repo-by-id (hash-ref a 'repo_id))) (n (value "SELECT \"index\" FROM action_run WHERE id = ?" (hash-ref a 'run_id))))
                         (vector "name" (text (hash-ref a 'artifact_name)) "size" (or (hash-ref a 'file_compressed_size) 0) "html_url" (string-append (repo-page-url repo) "/actions/runs/" (number->string (or n 0))))))
           l) total)))
(def own-addresses (list (cons "" (lambda (c id) (ok (quota-json id #f)))) (cons "/check" check-json) (cons "/attachments" files-json) (cons "/packages" packages-json) (cons "/artifacts" artifacts-json)))
(def (lists! c a) (when (member (car a) '("/attachments" "/packages" "/artifacts")) (private-too! c))) ; they name what is in private repositories
(for-each (lambda (a)
            (define-api! "GET" (string-append "user/quota" (car a)) ["user"] (lambda (c) (there!) (signed! c) (lists! c a) ((cdr a) c (row-id (call-user c)))))
            (define-org! "GET" (string-append "/quota" (car a)) (lambda (c org) (there!) (owner! c org) (lists! c a) ((cdr a) c (row-id org)))))
          own-addresses)

;;; For administrators

(def (account name) (or (user-by-name name) (missing)))
(define-api! "GET" "admin/users/:/quota" ["admin"] (lambda (c name) (there!) (admin! c) (ok (quota-json (row-id (account name)) #t))))
(define-api! "POST" "admin/users/:/quota/groups" ["admin"]
  (lambda (c name)
    (there!) (admin! c)
    (let* ((u (account name)) (given (body c '(("groups" texts)))) (names (or (given "groups") [])))
      (for-each (lambda (n) (unless (group-named n) (stop 422 (string-append "Group not found: [name: " n "]")))) names)
      (when (different-only? names) (stop 422 "A group is named twice."))
      (in-transaction (lambda () (run! "DELETE FROM quota_group_mapping WHERE kind = 0 AND mapped_id = ?" (row-id u)) (for-each (cut into-group! (row-id u) <>) names)))
      (nothing 204))))
(def (different-only? l) (and (pair? l) (or (member (car l) (cdr l)) (different-only? (cdr l))) #t))
(def (into-group! id name) (insert! "quota_group_mapping" 'kind 0 'mapped_id id 'group_name name))

(def (subjects! names) (map (lambda (n) (or (subject-number n) (stop 422 (string-append "unrecognized quota limit subject: [subject: " n "]")))) names))
(def (keep-rule! name limit numbers) (run! "INSERT INTO quota_rule (name, \"limit\", subjects) VALUES (?, ?, ?)" name limit (string-append "[" (joined (map number->string numbers) ",") "]")))
(def (name! s) (when (> (string-length s) 255) (stop 422 "[name]: MaxSize")) s)
(define-quota-api! "GET" "rules" (lambda (c) (ok (map (cut rule-json <> #t) (all-rules)))))
(define-quota-api! "POST" "rules"
  (lambda (c)
    (let* ((given (body c '(("name" text #t) ("limit" number) ("subjects" texts)))) (name (name! (given "name"))) (limit (or (given "limit") (stop 422 "[Limit]: Required"))) (numbers (subjects! (or (given "subjects") []))))
      (in-transaction (lambda () (when (rule-named name) (stop 409 (string-append "rule already exists: [name: " name "]"))) (keep-rule! name limit numbers)))
      (json 201 (rule-json (rule-named name) #t)))))
(def (rule! name) (or (rule-named name) (missing))) (def (group! name) (or (group-named name) (missing)))
(define-quota-api! "GET" "rules/:" (lambda (c name) (ok (rule-json (rule! name) #t))))
(define-quota-api! "PATCH" "rules/:"
  (lambda (c name)
    (let* ((r (rule! name)) (given (body c '(("limit" number) ("subjects" texts)))) (numbers (and (given "subjects") (subjects! (given "subjects")))))
      (in-transaction
       (lambda ()
         (when (given "limit") (run! "UPDATE quota_rule SET \"limit\" = ? WHERE name = ?" (given "limit") name))
         (when numbers (run! "UPDATE quota_rule SET subjects = ? WHERE name = ?" (string-append "[" (joined (map number->string numbers) ",") "]") name))))
      (ok (rule-json (rule! name) #t)))))
(define-quota-api! "DELETE" "rules/:" (lambda (c name) (rule! name) (in-transaction (lambda () (run! "DELETE FROM quota_group_rule_mapping WHERE rule_name = ?" name) (run! "DELETE FROM quota_rule WHERE name = ?" name))) (nothing 204)))

(define-quota-api! "GET" "groups" (lambda (c) (ok (map (cut group-json <> #t) (all-groups)))))
(define-quota-api! "POST" "groups"
  (lambda (c)
    (let* ((given (body c '(("name" text #t) ("rules" (("name" text #t) ("limit" number) ("subjects" texts)))))) (name (name! (given "name"))))
      (in-transaction
       (lambda ()
         (when (group-named name) (stop 409 (string-append "group already exists: [name: " name "]")))
         (run! "INSERT INTO quota_group (name) VALUES (?)" name)
         (for-each (lambda (r) (let (rule (name! (r "name"))) (unless (rule-named rule) (keep-rule! rule (or (r "limit") 0) (subjects! (or (r "subjects") [])))) (rule-into-group! name rule))) (or (given "rules") []))))
      (json 201 (group-json (group-named name) #t)))))
(def (rule-into-group! group rule)
  (when (row "SELECT id FROM quota_group_rule_mapping WHERE group_name = ? AND rule_name = ?" group rule) (stop 409 (string-append "group already contains rule: [group_name: " group ", rule_name: " rule "]")))
  (insert! "quota_group_rule_mapping" 'group_name group 'rule_name rule))
(define-quota-api! "GET" "groups/:" (lambda (c name) (ok (group-json (group! name) #t))))
(define-quota-api! "DELETE" "groups/:"
  (lambda (c name) (group! name)
    (in-transaction (lambda () (run! "DELETE FROM quota_group_mapping WHERE group_name = ?" name) (run! "DELETE FROM quota_group_rule_mapping WHERE group_name = ?" name) (run! "DELETE FROM quota_group WHERE name = ?" name))) (nothing 204)))
(define-quota-api! "PUT" "groups/:/rules/:" (lambda (c group rule) (group! group) (rule! rule) (in-transaction (lambda () (rule-into-group! group rule))) (nothing 204)))
(define-quota-api! "DELETE" "groups/:/rules/:"
  (lambda (c group rule) (group! group) (rule! rule)
    (let (m (row "SELECT id FROM quota_group_rule_mapping WHERE group_name = ? AND rule_name = ?" group rule)) (unless m (missing)) (run! "DELETE FROM quota_group_rule_mapping WHERE id = ?" (row-id m)) (nothing 204))))
(define-quota-api! "GET" "groups/:/users"
  (lambda (c group) (group! group) (ok (map (cut user-for c <>) (rows "SELECT user.* FROM user JOIN quota_group_mapping ON quota_group_mapping.mapped_id = user.id WHERE quota_group_mapping.kind = 0 AND quota_group_mapping.group_name = ? ORDER BY quota_group_mapping.id" group)))))
(def (membership group u) (row "SELECT id FROM quota_group_mapping WHERE kind = 0 AND mapped_id = ? AND group_name = ?" (row-id u) group))
(define-quota-api! "PUT" "groups/:/users/:"
  (lambda (c group name) (group! group)
    (let (u (account name)) (in-transaction (lambda () (when (membership group u) (stop 409 (string-append "user already in group: [group_name: " group ", user_id: " (number->string (row-id u)) "]"))) (into-group! (row-id u) group))) (nothing 204))))
(define-quota-api! "DELETE" "groups/:/users/:" (lambda (c group name) (group! group) (let (m (membership group (account name))) (unless m (missing)) (run! "DELETE FROM quota_group_mapping WHERE id = ?" (row-id m)) (nothing 204))))
