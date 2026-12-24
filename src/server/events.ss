;;; events.ss: what has happened, told to whoever listens (webhooks.ss does): services/notify of Forgejo. What changes something
;;; says so here, inside its transaction, so that what is made of it stays or goes with the change.
(export tell! listen!)

(def listener #f)
(def (listen! f) (set! listener f))

;; (tell! u repo 'issue i "closed" option: value …)    an issue or pull request, its row. Options: from: (title|body|ref . old), commit:, reviewer:, review: (type . text)
;; (tell! u repo 'comment i c "created" [old text])
;; (tell! u repo 'create ref id), 'delete ref, 'push ref old new commits head compare (ids or #f; commits as git has them)
;; (tell! u repo 'repository "created"), 'fork new-repo, 'release row "published"
(def (tell! u repo kind . more) (when listener (listener u repo kind more)))
