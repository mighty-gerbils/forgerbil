;;; will-sign.ss: which commits this server signs: the rules of [repository.signing] in app.ini (services/asymkey/sign.go). Each answers #t or, as Forgejo
;;; names it, the first reason why not: nokey never pubkey twofa parentsigned basesigned headsigned commitssigned approved.
(import :std/string/misc "settings" "helpers" "db" "git" "model" "own-key" "signatures" "protection" "web")
(export signs-first? signs-change? signs-wiki? signs-merge? signed-as)

(def (rules-of name default)
  (let (l (filter (cut member <> '("never" "always" "pubkey" "twofa" "parentsigned" "basesigned" "headsigned" "commitssigned" "approved")) (map (lambda (s) (string-downcase (string-trim s))) (string-split (setting (string-append "repository.signing." name) default) #\,))))
    (if (null? l) '("never") l)))
(def (has-keys? u) (let (id (hash-ref u 'id)) (and (or (value "SELECT id FROM gpg_key WHERE owner_id = ? LIMIT 1" id) (value "SELECT id FROM public_key WHERE owner_id = ? AND type = 1 LIMIT 1" id)) #t)))
(def (by-rules u name default met?)         ; met?: (met? rule) for those that aren't about u
  (if (not (own-key)) 'nokey
    (let loop ((l (rules-of name default)))
      (cond ((null? l) #t) ((string=? (car l) "never") 'never) ((string=? (car l) "always") #t)
            ((cond ((string=? (car l) "pubkey") (has-keys? u)) ((string=? (car l) "twofa") (second-factor? u)) (else (met? (car l)))) (loop (cdr l)))
            (else (string->symbol (car l)))))))
(def (right? directory id) (and id (let (c (with-catch false (lambda () (read-commit directory id)))) (and c (verdict-verified (check-commit directory c))))))
;; a rule that isn't about such a commit is passed over, as in Forgejo
(def (signs-first? u) (by-rules u "INITIAL_COMMIT" "always" (lambda (_) #t)))
(def (signs-change? u directory parent) (if parent (by-rules u "CRUD_ACTIONS" "pubkey, twofa, parentsigned" (lambda (r) (or (not (string=? r "parentsigned")) (right? directory parent)))) (signs-first? u)))
(def (signs-wiki? u directory head) (by-rules u "WIKI" "never" (lambda (r) (or (not (string=? r "parentsigned")) (right? directory head)))))
(def (signs-merge? u directory rule issue-id base head)
  (by-rules u "MERGES" "pubkey, twofa, basesigned, commitssigned"
    (lambda (r)
      (cond ((string=? r "approved") (and rule (>= (granted-approvals rule issue-id) 1))) ((string=? r "basesigned") (right? directory base)) ((string=? r "headsigned") (right? directory head))
            ((string=? r "commitssigned") (and base (right? directory head) (not (unverified directory [head (string-append "^" base) "--"])))) (else #t)))))
;; work is handed the committer: the server itself where a repository trusts nobody but the committer; what it makes with new-commit! is signed if will? is #t
(def (signed-as will? model committer work)
  (if (not (eq? will? #t)) (work committer)
    (let (k (own-key)) (parameterize ((signing-with k)) (work (if (memv model '(1 3)) (cons (own-name k) (own-email k)) committer))))))
