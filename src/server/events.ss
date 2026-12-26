;;; events.ss: what has happened, told to whoever listens (webhooks.ss does): services/notify of Forgejo. What changes something
;;; says so here, inside its transaction, so that what is made of it stays or goes with the change.
(export tell! listen! post! on-post! foretell! on-foretell!)

(def listeners [])
(def (listen! f) (set! listeners (append listeners [f])))

;; (tell! u repo 'issue i "closed" option: value …)    an issue or pull request, its row. Options: from: (title|body|ref . old), commit:, reviewer:, review: (type . text)
;; (tell! u repo 'comment i c "created" [old text])
;; (tell! u repo 'create ref id), 'delete ref, 'push ref old new commits head compare (ids or #f; commits as git has them)
;; (tell! u repo 'repository "created"), 'fork new-repo, 'release row "published", 'wiki "created" page message
(def (tell! u repo kind . more) (for-each (cut <> u repo kind more) listeners))

;; Something will be told in a moment: what git has to say for it is asked now, before the transaction, during which nobody else gets an answer.
;; what: commits' ids, and (from . to) for all between two
(def readiers [])
(def (on-foretell! f) (set! readiers (append readiers [f])))
(def (foretell! repo what) (for-each (cut <> repo what) readiers))

;; What people get mails about (letters.ss), told apart from the above, for Forgejo's mails follow rules of their own. what: an issue's row,
;; with kind new, comment, close, reopen, merge, review, dismissed, ready, push, assigned, asked or mentioned; a release's (release), or a user's (offer, collaborator)
;; named: ids of who is mentioned, or whom it is for; commit: what closed it, in: the repository that has it
(def posters [])
(def (on-post! f) (set! posters (append posters [f])))
(def (post! u repo what kind (comment 0) (named []) commit: (commit "") in: (where #f)) (for-each (cut <> u repo what kind comment named commit where) posters))
