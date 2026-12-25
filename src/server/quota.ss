;;; quota.ss: how much somebody's things may take up (models/quota): what is used, the rules, groups of them, and whether there is room for more.
;;; [quota] ENABLED switches it on. What stores something asks `enough-room!` before it does; main.ss and api.ss answer what that raises.
(import "../text/lists" :std/string/misc "../text/patterns" :std/encoding/json "../template/value" "settings" "helpers" "db" (only-in "model" text))
(export #t)

(defstruct over-quota (id name))            ; whose room is used up
(def (quota-on?) (setting-on? "quota.ENABLED" #f))
(def (bytes-setting s)                      ; "500 MiB", "10 MB" or a number; -1: none
  (let (m (rx-find "^\\s*([0-9]+(?:\\.[0-9]+)?)\\s*([kmgtKMGT]?)(i?)[bB]?\\s*$" s))
    (if (not m) -1 (let* ((n (string->number (cadr m))) (unit (string-downcase (caddr m))) (step (if (string=? (cadddr m) "i") 1024 1000)) (power (cdr (assoc unit '(("" . 0) ("k" . 1) ("m" . 2) ("g" . 3) ("t" . 4)))))) (inexact->exact (floor (* n (expt step power))))))))

;; what a rule can be about: by the number Forgejo keeps, and what it is a part of
(def subjects '#("none" "size:all" "size:repos:all" "size:repos:public" "size:repos:private" "size:git:all" "size:git:lfs" "size:assets:all" "size:assets:attachments:all" "size:assets:attachments:issues"
                 "size:assets:attachments:releases" "size:assets:artifacts" "size:assets:packages:all" "size:assets:wiki"))
(def parents '#(0 0 5 2 2 1 5 1 7 8 8 7 7 7))
(def (subject-number name) (let loop ((i 0)) (cond ((= i (vector-length subjects)) #f) ((equal? name (vector-ref subjects i)) i) (else (loop (+ i 1))))))
(def (subject-name n) (if (and (exact-integer? n) (< -1 n (vector-length subjects))) (vector-ref subjects n) "<unknown>"))

(def (total sql . args) (or (apply value sql args) 0))
;; => a vector: what is used of each subject, by its number
(def (used-by id)
  (let* ((repos (lambda (private?) (total (string-append "SELECT sum(git_size) FROM repository WHERE owner_id = ? AND is_private = " (if private? "1" "0")) id)))
         (kept (lambda (which) (total (string-append "SELECT sum(attachment.size) FROM attachment JOIN repository ON attachment.repo_id = repository.id WHERE repository.owner_id = ? AND attachment.release_id " which " 0") id)))
         (public (repos #f)) (private (repos #t)) (large (total "SELECT sum(lfs_size) FROM repository WHERE owner_id = ?" id)) (at-releases (kept "<>")) (at-issues (kept "="))
         (artifacts (total "SELECT sum(file_compressed_size) FROM action_artifact JOIN repository ON action_artifact.repo_id = repository.id WHERE repository.owner_id = ? AND action_artifact.status NOT IN (4, 5, 6)" id))
         (packages (total (string-append "SELECT sum(package_blob.size) FROM package_blob WHERE id IN (SELECT package_file.blob_id FROM package_file JOIN package_version ON package_file.version_id = package_version.id JOIN package ON package_version.package_id = package.id "
                                         "LEFT JOIN repository ON package.repo_id = repository.id WHERE repository.owner_id = ? OR (package.repo_id = 0 AND package.owner_id = ?))") id id))
         (code (+ public private)) (git (+ code large)) (files (+ at-issues at-releases)) (assets (+ files artifacts packages)))
    (vector 0 (+ git assets) code public private git large assets files at-issues at-releases artifacts packages 0)))

(defstruct quota-rule (name limit subjects)) (defstruct quota-group (name rules))
(def (as-rule r)
  (make-quota-rule (hash-ref r 'name) (hash-ref r 'limit)
                   (let (l (with-catch (lambda (_) []) (lambda () (string->json (text (hash-ref r 'subjects)))))) (filter (lambda (n) (and (exact-integer? n) (< -1 n (vector-length subjects)))) (cond ((vector? l) (vector->list l)) ((list? l) l) (else []))))))
(def (all-rules) (map as-rule (rows "SELECT * FROM quota_rule ORDER BY name")))
(def (rule-named name) (let (r (row "SELECT * FROM quota_rule WHERE name = ?" name)) (and r (as-rule r))))
(def (with-rules name) (make-quota-group name (map as-rule (rows "SELECT quota_rule.* FROM quota_rule JOIN quota_group_rule_mapping ON quota_group_rule_mapping.rule_name = quota_rule.name WHERE quota_group_rule_mapping.group_name = ? ORDER BY quota_group_rule_mapping.id" name))))
(def (all-groups) (map (lambda (r) (with-rules (hash-ref r 'name))) (rows "SELECT name FROM quota_group ORDER BY name")))
(def (group-named name) (and (row "SELECT name FROM quota_group WHERE name = ?" name) (with-rules name)))
(def (groups-for id)
  (let (own (rows "SELECT name FROM quota_group WHERE name IN (SELECT group_name FROM quota_group_mapping WHERE kind = 0 AND mapped_id = ?) ORDER BY name" id))
    (if (pair? own) (map (lambda (r) (with-rules (hash-ref r 'name))) own)
      (filter values (map (lambda (s) (group-named (string-trim s))) (string-split (setting "quota.DEFAULT_GROUPS" "") #\,))))))
(def (usual-limit) (bytes-setting (setting "quota.default.TOTAL" "-1")))

(def (rule-sum r used) (sum-of (map (lambda (n) (vector-ref used n)) (quota-rule-subjects r))))
(def (rule-fits? r used) (or (= (quota-rule-limit r) -1) (<= (rule-sum r used) (quota-rule-limit r))))
;; => none (the rule isn't about it), yes or no: a rule about the whole is one about its parts
(def (rule-says r used n)
  (cond ((memv n (quota-rule-subjects r)) (if (or (= (quota-rule-limit r) -1) (< (rule-sum r used) (quota-rule-limit r))) 'yes 'no))
        ((zero? (vector-ref parents n)) 'none) (else (rule-says r used (vector-ref parents n)))))
(def (group-allows? g used n) (let (l (map (lambda (r) (rule-says r used n)) (quota-group-rules g))) (and (memq 'yes l) (not (memq 'no l)))))
(def (room-for? id subject)                 ; one group that allows it is enough
  (or (not (quota-on?))
      (let* ((n (or (subject-number subject) 1)) (groups (groups-for id)) (groups (if (null? groups) [(make-quota-group "" [(make-quota-rule "" (usual-limit) [1])])] groups)) (used (used-by id)))
        (and (ormap (lambda (g) (group-allows? g used n)) groups) #t))))
;; owner: the row of an account. Within a transaction too
(def (enough-room! owner subject) (unless (room-for? (hash-ref owner 'id) subject) (raise (make-over-quota (hash-ref owner 'id) (hash-ref owner 'name)))))
(def (enough-room-at! repo subject) (when (quota-on?) (enough-room! (hash (id (hash-ref repo 'owner_id)) (name (hash-ref repo 'owner_name))) subject)))

;; what an address below a repository takes room for, or #f: that of a page's form, and the pattern of an API's change
(def (form-takes rest)
  (match rest
    ([(? (cut member <> '("_new" "_edit" "_delete" "_upload" "_diffpatch" "_cherrypick" "upload-file" "branches"))) . more] (and (not (member more '(("delete")))) "size:repos:all"))
    (["releases" "attachments" . more] (and (null? more) "size:assets:attachments:releases")) (["releases" (? (cut member <> '("new" "edit"))) . _] "size:repos:all")
    ([(? (cut member <> '("issues" "pulls"))) "attachments"] "size:assets:attachments:issues") (["pulls" _ (? (cut member <> '("merge" "update")))] "size:git:all") (["wiki" . more] (and (not (member "_delete" more)) "size:assets:wiki")) (else #f)))
(def (change-takes method pattern)
  (let (is? (cut string=? <> pattern))
    (cond ((string=? method "POST")
           (cond ((or (is? "branches") (is? "tags") (is? "releases") (is? "diffpatch") (is? "contents")) "size:repos:all") ((is? "releases/:/assets") "size:assets:attachments:releases")
                 ((or (is? "issues/:/assets") (is? "issues/comments/:/assets")) "size:assets:attachments:issues") ((or (is? "pulls/:/merge") (is? "pulls/:/update") (is? "mirror-sync")) "size:git:all") ((is? "wiki/new") "size:assets:wiki")
                 ((string-prefix? "contents/" pattern) "size:repos:all") (else #f)))
          ((string-prefix? "contents/" pattern) "size:repos:all") ((and (string=? method "PATCH") (is? "releases/:")) "size:repos:all") ((and (string=? method "PATCH") (string-prefix? "wiki/page/" pattern)) "size:assets:wiki") (else #f))))
