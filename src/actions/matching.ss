;;; matching.ss: which event starts which workflow (modules/actions/workflows.go and act's workflowpattern).
;;; hook: the event as Forgejo's webhooks name it, a text ("pull_request_sync"); payload: what is told of it, a table by texts;
;;; changed: (lambda (from to) …) => the names of the files that differ, or #f when git can't say; from may be #f: what the commit `to` itself changed.
(import :std/string/misc :std/text/rx "../server/glob" "jobs")
(export starts? default-branch-event? hook->event compile-patterns none-wanted? all-ignored? at-key)

;;; Patterns of branches, tags and paths: * not over a /, ** over them, ? and + after what may be there or be there more often, [a-z], ! for not

(defstruct pattern (rx not?) final: #t)
(def (compile-patterns l) (let (l (map compile-pattern l)) (and (andmap itself l) l))) ; #f when one of them isn't a pattern
(def (itself x) x)
(def (compile-pattern s)
  (let* ((not? (string-prefix? "!" s)) (rx (pattern->rx (if not? (substring s 1 (string-length s)) s))) (rx (and rx (with-catch false (lambda () (compile-rx rx))))))
    (and rx (make-pattern rx not?))))
(def (exactly c) (string-append "\\x{" (number->string (char->integer c) 16) "}"))
(def (pattern->rx s)                        ; or #f
  (let ((n (string-length s)) (out (open-output-string)))
    (def (at i) (and (< i n) (string-ref s i)))
    (def (put . l) (for-each (cut display <> out) l))
    (def (in-class? c) (or (char<=? #\A c #\z) (char<=? #\0 c #\9)))
    (def (class i start)                    ; => where it ends, or #f
      (let (c (at i))
        (cond ((not c) #f) ((eqv? c #\]) (put "]") (+ i 1))
              ((eqv? c #\-)
               (let ((a (and (> i start) (at (- i 1)))) (b (at (+ i 1))))
                 (and a b (char<=? a b) (or (and (char<=? #\A a #\z) (char<=? #\A b #\z)) (and (char<=? #\0 a #\9) (char<=? #\0 b #\9)))
                      (begin (for-each (lambda (k) (put (exactly (integer->char k)))) (iota (+ 1 (- (char->integer b) (char->integer a))) (char->integer a))) (class (+ i 2) start)))))
              ((in-class? c) (put (exactly c)) (class (+ i 1) start))
              (else #f))))
    ;; often: how often what was before may be there is said already: 0 not, 1 yes, 2 yes, and that as few as possible are meant
    (let loop ((i 0) (often 0))
      (let (c (at i))
        (cond ((not c) (string-append "^(?s:" (get-output-string out) ")$"))
              ((eqv? c #\*)
               (cond ((not (eqv? (at (+ i 1)) #\*)) (put "[^/]*") (loop (+ i 1) 1)) ((eqv? (at (+ i 2)) #\/) (put "(?:.+/)?") (loop (+ i 3) 1)) (else (put ".*") (loop (+ i 2) 1))))
              ((and (> i 0) (memv c '(#\+ #\?)))
               (cond ((= often 0) (put c) (loop (+ i 1) 1)) ((and (= often 1) (eqv? c #\?)) (loop (+ i 1) 2)) (else #f)))
              ((eqv? c #\[) (and (not (eqv? (at (+ i 1)) #\])) (begin (put "[") (let (end (class (+ i 1) (+ i 1))) (and end (loop end 0))))))
              ((eqv? c #\\) (and (at (+ i 1)) (begin (put (exactly (at (+ i 1)))) (loop (+ i 2) 0))))
              (else (put (exactly c)) (loop (+ i 1) 0)))))))
(def (fits? p name) (rx-match? (pattern-rx p) name))
(def (none-wanted? patterns names)          ; the last pattern that fits a name decides
  (and (pair? patterns) (not (ormap (lambda (name) (let loop ((l patterns) (in? #f)) (if (null? l) in? (loop (cdr l) (if (fits? (car l) name) (not (pattern-not? (car l))) in?))))) names))))
(def (all-ignored? patterns names)
  (and (pair? patterns) (andmap (lambda (name) (ormap (lambda (p) (eq? (and (fits? p name) #t) (not (pattern-not? p)))) patterns)) names)))

;;; Events

(def issue-hooks '("issues" "issue_assign" "issue_label" "issue_milestone"))
(def pull-hooks '("pull_request" "pull_request_sync" "pull_request_assign" "pull_request_label" "pull_request_review_request" "pull_request_milestone"))
(def comment-hooks '("issue_comment" "pull_request_comment"))
(def review-hooks '("pull_request_review_approved" "pull_request_review_comment" "pull_request_review_rejected"))
(def (default-branch-event? hook) (and (member hook (append ["delete" "fork" "wiki" "schedule" "workflow_dispatch"] comment-hooks issue-hooks)) #t)) ; those read the workflows of the default branch
(def (hook->event hook)                     ; as an `on:` would name it
  (cond ((member hook issue-hooks) "issues") ((member hook pull-hooks) "pull_request") ((member hook comment-hooks) "issue_comment") ((assoc hook '(("pull_request_review_approved" . "pull_request_approved") ("pull_request_review_rejected" . "pull_request_rejected") ("pull_request_review_comment" . "pull_request_comment"))) => cdr)
        (else hook)))
(def (names-it? name hook)
  (cond ((string=? name "registry_package") (string=? hook "package")) ((string=? name "gollum") (string=? hook "wiki")) ((string=? name "issues") (member hook issue-hooks))
        ((member name '("pull_request" "pull_request_target")) (member hook pull-hooks)) ((string=? name "pull_request_review") (member hook review-hooks)) ((string=? name "issue_comment") (member hook comment-hooks))
        (else (string=? name hook))))

(def (at-key v . path) (let loop ((v v) (path path)) (cond ((null? path) v) ((hash-table? v) (loop (hash-get v (car path)) (cdr path))) (else #f))))
(def (starts? ev hook payload changed)      ; schedules start by the clock, so not here
  (let ((acts (event-acts ev)) (action (or (at-key payload "action") "")))
    (def (typed names) (andmap (lambda (p) (and (string=? (car p) "types") (some-type? (cdr p) names))) (hash->list acts)))
    (and (names-it? (event-name ev) hook) (not (string=? hook "schedule"))
         (cond ((member hook '("workflow_dispatch" "create" "delete" "fork" "wiki")) #t)
               ((string=? hook "push") (push-wanted? acts payload changed))
               ((member hook pull-hooks) (pull-wanted? ev acts action payload changed))
               ((member hook issue-hooks) (typed (list (label-action action))))
               ((member hook comment-hooks) (typed (list action)))
               ((string=? hook "pull_request_review_comment") (typed (if (string=? action "reviewed") '("created" "edited") [])))
               ((member hook review-hooks) (typed (if (string=? action "reviewed") '("submitted" "edited") [])))
               ((string=? hook "release") (typed (list (if (string=? action "updated") "edited" action))))
               ((string=? hook "package") (typed (list (if (string=? action "created") "published" action))))
               (else #f))
         #t)))
(def (label-action a) (cond ((string=? a "label_updated") "labeled") ((string=? a "label_cleared") "unlabeled") ((string=? a "synchronized") "synchronize") (else a)))
(def (some-type? patterns names) (ormap (lambda (p) (let (m (glob p "/")) (and m (ormap m names)))) patterns))

(def (wanted-of? vals names) (let (p (compile-patterns vals)) (and p (not (none-wanted? p names)))))
(def (spared? vals names) (let (p (compile-patterns vals)) (and p (not (all-ignored? p names)))))
(def (branch-of ref) (and (string-prefix? "refs/heads/" ref) (substring ref 11 (string-length ref))))
(def (tag-of ref) (and (string-prefix? "refs/tags/" ref) (substring ref 10 (string-length ref))))
(def (push-wanted? acts payload changed)
  (let* ((ref (or (at-key payload "ref") "")) (branch (branch-of ref)) (tag (tag-of ref)) (before (at-key payload "before")) (after (or (at-key payload "head_commit" "id") (at-key payload "after")))
         (files (let (l 'unasked) (lambda () (when (eq? l 'unasked) (set! l (changed (and before (not (zeros? before)) before) after))) l))) (has? (lambda (k) (hash-key? acts k)))
         (both? (and (or (has? "branches") (has? "branches-ignore")) (or (has? "tags") (has? "tags-ignore"))))
         (fits (length (filter itself
                (map (lambda (p)
                       (let ((k (car p)) (vals (cdr p)))
                         (cond ((string=? k "branches") (and branch (wanted-of? vals [branch]))) ((string=? k "branches-ignore") (and branch (spared? vals [branch])))
                               ((string=? k "tags") (and tag (wanted-of? vals [tag]))) ((string=? k "tags-ignore") (and tag (spared? vals [tag])))
                               ((string=? k "paths") (or tag (let (l (files)) (and l (wanted-of? vals l))))) ((string=? k "paths-ignore") (or tag (let (l (files)) (and l (spared? vals l)))))
                               (else #f))))
                     (hash->list acts))))))
    ;; filters for both branches and tags: one of them has to fit
    (or (zero? (hash-length acts)) (= (hash-length acts) (if both? (+ fits 1) fits)))))
(def (zeros? s) (let loop ((i 0)) (or (= i (string-length s)) (and (eqv? (string-ref s i) #\0) (loop (+ i 1))))))
(def (short-ref ref) (or (branch-of ref) (tag-of ref) ref))
(def (pull-wanted? ev acts action payload changed)
  (let* ((base (short-ref (or (at-key payload "pull_request" "base" "ref") ""))) (files (let (l 'unasked) (lambda () (when (eq? l 'unasked) (set! l (changed (at-key payload "pull_request" "merge_base") (at-key payload "pull_request" "head" "sha")))) l))))
    (and (if (hash-key? acts "types") #t (member action '("synchronized" "opened" "reopened")))
         (andmap (lambda (p)
                   (let ((k (car p)) (vals (cdr p)))
                     (cond ((string=? k "types") (some-type? vals (list (label-action action)))) ((string=? k "branches") (wanted-of? vals [base])) ((string=? k "branches-ignore") (spared? vals [base]))
                           ((string=? k "paths") (let (l (files)) (and l (wanted-of? vals l)))) ((string=? k "paths-ignore") (let (l (files)) (and l (spared? vals l)))) (else #f))))
                 (hash->list acts)))))
