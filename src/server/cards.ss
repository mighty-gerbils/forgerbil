;;; cards.ss: the picture other sites show with a link to a repository, an issue, a pull request or a release (routers/web/repo/card.go).
;;; Who sees one is decided before, as for the page itself. It is drawn anew when anything on it is another: what is kept is found by all it shows.
;;; Pictures of people and repositories are drawn when they are PNG; in the place of others nothing is.
(import "../text/lists" "../text/patterns" "../template/value" "../draw/font" "../draw/canvas" "settings" "locale" "helpers" "db" "model" (only-in "storage" kept-again kept-in-blocks) "web" "repo" "issues"
        (only-in "language" language-stats) (only-in "issue-view" define-one-issue-page!) (only-in "issue-write" id-of) (only-in "releases" release-of-tag) (only-in "release-pages" set-release-card!))
(export card-of-repo card-of-issue card-of-release)

(def go-font (delay (read-font (string-append (assets) "/data/fonts/Go-Regular.ttf"))))
(def black 0) (def grey 128)

;;; Boxes: (x0 y0 x1 y1), split like Forgejo's: the first part has so many of a hundred

(def (within box by) (with ([a b c d] box) [(+ a by) (+ b by) (- c by) (- d by)]))
(def (above box part) (with ([a b c d] box) (let (m (+ b (quotient (* (- d b) part) 100))) (values [a b c m] [a m c d]))))
(def (beside box part) (with ([a b c d] box) (let (m (+ a (quotient (* (- c a) part) 100))) (values [a b m d] [m b c d]))))
(def (write-in! c box margin s grey size (at 'top)) ; words in lines; what is beyond the box isn't shown
  (with ([x0 y0 x1 y1] (within box margin))
    (let* ((s (if (> (string-length s) 2000) (substring s 0 2000) s)) (lines (wrapped-lines (force go-font) size s (- x1 x0) 20)) (high (* size (length lines))) (room (- y1 y0)))
      (let loop ((l lines) (y (+ y0 size (case at ((top) 0) ((middle) (quotient (- room high) 2)) (else (- room high))))))
        (when (pair? l) (draw-line! c (force go-font) size (car l) x0 y grey box) (loop (cdr l) (+ y size)))))))
(def (picture-in! c box margin file) (let (p (and file (read-png (kept-again (car file) (cdr file))))) (when p (apply draw-picture-in! c (append (within box margin) [p])))))

;;; Which picture: a file of ours, (area . name), or #f

(def (file-of area name) (let (kept (and (rx-find "^[0-9a-f-]+$" name) (kept-in-blocks area name))) (and kept (< (car kept) 4194304) (cons area name))))
(def (person-file u) (let (m (and u (rx-find "^/avatars/([0-9a-f-]+)$" (kept-picture u 256)))) (and m (file-of "avatars" (cadr m)))))
(def (repo-file repo) (or (file-of "repo-avatars" (text (hash-ref repo 'avatar))) (person-file (user-by-id (hash-ref repo 'owner_id)))))

;;; Drawing: one at a time, and the last hundred are kept

(def kept []) (def lock (make-mutex 'cards))
(def (card-answer key draw)
  (let (png (with-lock lock
              (lambda ()
                (let (had (assoc key kept))
                  (if had (cdr had)
                    (let* ((c (new-canvas 1200 600)) (b (begin (draw c) (canvas->png c)))) (set! kept (cons (cons key b) (if (>= (length kept) 100) (first-of kept 50) kept))) b))))))
    (make-answer 200 '(("Content-Type" . "image/png") ("X-Content-Type-Options" . "nosniff")) png)))
(def (first-of l n) (if (or (zero? n) (null? l)) [] (cons (car l) (first-of (cdr l) (- n 1)))))
(def all '(0 0 1200 600))
(def (counted count one many) (go-text (field (locale) 'TrN [count one many count])))
(def (plural count key) (go-text (field (locale) 'TrPluralString [count key (number->string count)])))
(def (day s) (date-text s))
(def (number r k) (or (hash-get r k) 0))
(def (full-name repo) (string-append (hash-ref repo 'owner_name) "/" (hash-ref repo 'name)))

(def (card-of-repo repo mode)
  (let* ((drafts? (can? mode repo 4 2)) (id (id-of repo)) (file (repo-file repo)) (about (rx-replace* "\r\n|\r|\n" (text (hash-ref repo 'description)) " "))
         (counts (string-append (plural (number repo 'num_stars) "stars.n_stars") " • " (plural (number repo 'num_forks) "fork.n_forks") " • "
                                (counted (value "SELECT count(*) FROM release WHERE repo_id = ? AND is_tag = 0 AND (is_draft = 0 OR ? = 1)" id (if drafts? 1 0)) "repo.activity.title.releases_1" "repo.activity.title.releases_n")))
         (open (lambda (all closed one many) (counted (- (number repo all) (number repo closed)) one many)))
         (work (string-append (open 'num_issues 'num_closed_issues "repo.activity.title.issues_1" "repo.activity.title.issues_n") " • " (open 'num_pulls 'num_closed_pulls "repo.activity.title.prs_1" "repo.activity.title.prs_n")))
         (languages (map (lambda (l) (cons (field l 'Percentage []) (field l 'Color []))) (language-stats id))))
    (card-answer ['repo (full-name repo) about file counts work languages]
      (lambda (c)
        (let*-values (((content bar) (above all 90)) ((top bottom) (above (within content 60) 75)) ((said icon) (beside top 80)) ((name description) (above said 30)) ((one two) (above bottom 50)))
          (write-in! c name 10 (full-name repo) black 56) (write-in! c description 10 about grey 36) (picture-in! c icon 10 file) (write-in! c one 10 counts grey 36) (write-in! c two 10 work grey 36)
          (with ([_ y0 _ y1] bar)
            (let loop ((l languages) (x 0) (colour '(255 255 255)))
              (if (null? l) (rectangle! c x y0 1200 y1 colour)
                (let ((to (+ x (inexact->exact (floor (* 12. (caar l)))))) (colour (colour-of (cdar l)))) (rectangle! c x y0 to y1 colour) (loop (cdr l) to colour))))))))))
(def (colour-of s) (let (m (rx-find "^#([0-9a-fA-F]{2})([0-9a-fA-F]{2})([0-9a-fA-F]{2})$" s)) (if m (map (lambda (h) (string->number h 16)) (cdr m)) '(204 204 204))))

(def (card-of-issue repo i)
  (let* ((pull? (on? (hash-ref i 'is_pull))) (pr (and pull? (row "SELECT * FROM pull_request WHERE issue_id = ?" (id-of i)))) (file (repo-file repo)) (poster (user-by-id (hash-ref i 'poster_id)))
         (state (string-downcase (tr-text (cond ((and pr (on? (hash-ref pr 'has_merged))) (if (eqv? (hash-ref pr 'status) 3) "repo.pulls.manually_merged" "repo.pulls.merged")) ((on? (hash-ref i 'is_closed)) "repo.issues.closed_title")
                                                ((and pull? (work-in-progress (text (hash-ref i 'name)))) "repo.issues.draft_title") (else "repo.issues.open_title")))))
         (place (string-append (full-name repo) " - #" (number->string (hash-ref i 'index)))) (title (text (hash-ref i 'name)))
         (reviews (if pull? (value "SELECT count(DISTINCT review.id) FROM comment JOIN review ON review.id = comment.review_id WHERE comment.issue_id = ? AND review.type <> 0" (id-of i)) 0))
         (stats (string-append (counted (number i 'num_comments) "repo.issues.num_comments_1" "repo.issues.num_comments") ", " (if pull? (string-append (counted reviews "repo.issues.num_reviews_one" "repo.issues.num_reviews_few") ", ") "") state))
         (by (string-append (if poster (hash-ref poster 'name) "Ghost") " - " (day (hash-ref i 'created_unix)))) (face (person-file poster)))
    (card-answer ['issue place title file stats by face]
      (lambda (c)
        (let*-values (((top bottom) (above (within all 60) 75)) ((said icon) (beside top 80)) ((where description) (above said 15)) ((one two) (above bottom 50)) ((who words) (beside two 8)))
          (write-in! c where 10 place grey 36) (write-in! c description 10 title black 56) (picture-in! c icon 10 file) (write-in! c one 10 stats grey 36) (write-in! c words 5 by grey 36 'middle) (picture-in! c who 0 face))))))

(def (card-of-release repo r)
  (let* ((file (repo-file repo)) (title (let (t (text (hash-ref r 'title))) (if (string=? t "") (hash-ref r 'tag_name) t))) (loads (plural (value "SELECT COALESCE(sum(download_count), 0) FROM attachment WHERE release_id = ?" (id-of r)) "release.n_downloads")) (made (day (hash-ref r 'created_unix))))
    (card-answer ['release (full-name repo) title file loads made]
      (lambda (c)
        (let*-values (((top bottom) (above (within all 60) 75)) ((said icon) (beside top 80)) ((name description) (above said 15)) ((one two) (beside bottom 75)))
          (write-in! c name 10 (full-name repo) grey 36) (write-in! c description 10 title black 56) (picture-in! c icon 10 file) (write-in! c one 0 loads grey 36 'bottom) (write-in! c two 0 made grey 36 'bottom))))))

;;; Where they are asked for

(define-repo-page! "-" (lambda (rq repo o mode directory refs home rest) (if (equal? rest '("summary-card")) (card-of-repo repo mode) (no-such-page rq))))
(define-one-issue-page! "summary-card" (lambda (rq repo o mode directory refs i rest) (if (null? rest) (card-of-issue repo i) (no-such-page rq))))
(set-release-card!
  (lambda (rq repo mode tag)
    (let (r (release-of-tag repo tag)) (if (and r (or (not (on? (hash-ref r 'is_draft))) (can? mode repo 4 2))) (card-of-release repo r) (not-found rq)))))
