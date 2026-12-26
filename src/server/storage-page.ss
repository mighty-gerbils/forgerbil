;;; storage-page.ss: "Storage overview" in the settings of somebody or an organisation (routers/web/shared/storage_overview.go)
(import (only-in "../text/patterns" text-subst) :std/string/misc "../template/value" "locale" "helpers" "web" "page" "quota")
(export storage-overview!)

(def (as-seen r)                            ; a rule, for the templates; the number a subject is by, as Forgejo's
  (new-object 'Rule 'Name (quota-rule-name r) 'Limit (quota-rule-limit r) 'Subjects (quota-rule-subjects r)
              'Acceptable (lambda (used) (rule-fits? r (field used 'numbers []))) 'Sum (lambda (used) (rule-sum r (field used 'numbers [])))))
(def (pretty n) (if (= n 13) (tr "quota.sizes.wiki") (tr (let (s (subject-name n)) (string-append "quota.sizes." (text-subst (if (string-prefix? "size:" s) (substring s 5 (string-length s)) s) ":" "."))))))
(def (storage-overview! rq id)              ; what the page needs
  (let* ((groups (groups-for id)) (groups (if (null? groups) [(make-quota-group "Global quota" [(make-quota-rule "Default" (usual-limit) [1])])] groups)) (used (used-by id)))
    (put! rq 'Title (tr-text "settings.storage_overview") 'PageIsStorageOverview #t 'Color (make-func (lambda (n) (* n 137.50776405003785))) 'PrettySubject (make-func pretty)
          'SizeUsed (new-object 'Used 'numbers used 'CalculateFor (lambda (n) (vector-ref used n)))
          'QuotaGroups (map (lambda (g) (new-object 'Group 'Name (quota-group-name g) 'Rules (map as-seen (quota-group-rules g)))) groups))))
