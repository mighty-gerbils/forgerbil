;;; jobs.ss: a workflow's text into its jobs (act's jobparser): matrices spread out, reusable workflows (`uses:`) put in place, and each job as a workflow of
;;; its own, which is what a runner is given. What can't be known before other jobs are done is marked, and read again then.
;;; Each reusable workflow has a namespace: a job of another one is written `__namespace.<namespace>.<job>`.
(import "../text/lists" :std/string/misc "../text/patterns" (only-in :std/crypto/digest sha256) (only-in :std/encoding/hex hex-encode) "yaml-tree" "expressions")
(export #t)

(def (not-a-workflow . words) (raise (make-yaml-error (string-concatenate words))))
(def (table-of . l) (let (t (make-hash-table-string)) (let loop ((l l)) (when (pair? l) (hash-put! t (car l) (cadr l)) (loop (cddr l)))) t))
(def (node->table n) (if (map? n) (node->value n) (make-hash-table-string)))
(def (text-table n)                         ; a map of texts
  (let (t (make-hash-table-string)) (when (map? n) (for-each (lambda (p) (hash-put! t (node-value (car p)) (node-text (cdr p)))) (node-value n))) t))

;;; What surrounds the reading of a workflow. outputs: by job a table of texts, or #f: then what isn't known yet is an error. needs: a list, instead of each
;;; job's own, or #f. local, instance: (lambda (job path) …), (lambda (job org repo file ref) …) => the text of a workflow, or #f: left to the runner
(defstruct around (github vars inputs results outputs needs local instance depth parent) final: #t)
(def (new-around github: (github (make-context [])) vars: (vars #f) inputs: (inputs #f) results: (results #f) outputs: (outputs #f) needs: (needs #f) local: (local #f) instance: (instance #f))
  (make-around github vars inputs (or results (make-hash-table-string)) outputs needs local instance 0 ""))
(def (around-with a . changes)
  (let (v (vector (around-github a) (around-vars a) (around-inputs a) (around-results a) (around-outputs a) (around-needs a) (around-local a) (around-instance a) (around-depth a) (around-parent a)))
    (let loop ((l changes)) (when (pair? l) (vector-set! v (list-index (cut eq? (car l) <>) '(github: vars: inputs: results: outputs: needs: local: instance: depth: parent:)) (cadr l)) (loop (cddr l))))
    (apply make-around (vector->list v))))
(def (list-index ok? l) (let loop ((l l) (i 0)) (cond ((null? l) (error "no such field")) ((ok? (car l)) i) (else (loop (cdr l) (+ i 1))))))

;;; One job as a workflow of its own

(defstruct piece (tree around))
(def (piece-job-id p) (let (l (keys-of (node-at (piece-tree p) "jobs"))) (and (pair? l) (car l))))
(def (piece-job p) (let (id (piece-job-id p)) (and id (node-at (node-at (piece-tree p) "jobs") id))))
(def (piece-text p) (node->text (piece-tree p)))
(def (text->piece text) (make-piece (parse-tree (if (u8vector? text) (utf8->string text) text)) #f))
(def (piece-with-job p id job) (make-piece (node-with (piece-tree p) "jobs" (omap (list (cons (scalar id) job)))) (piece-around p)))
(def (piece-without-needs p) (piece-with-job p (piece-job-id p) (node-with (piece-job p) "needs" #f)))
(def (piece-meta p key) (node-text (node-at (node-at (piece-tree p) "__metadata") key)))
(def (piece-namespace p) (piece-meta p "namespace"))
(def (piece-outer? p) (not (string=? (piece-meta p "workflow_call_id") ""))) (def (piece-inner? p) (not (string=? (piece-meta p "workflow_call_parent") "")))
(def (piece-tokens? p) (true? (node-at (piece-tree p) "enable-openid-connect")))
(def (piece-permissions? p) (and (or (node-at (piece-tree p) "permissions") (node-at (piece-job p) "permissions")) #t))
(def (true? n) (and n (eq? (node->value n) #t)))
;; what is missing: #f, or (needs job output), (matrix dimension), (unknown)
(def (piece-lacks p what)                   ; "matrix", "runs_on", "with"
  (let* ((t (piece-tree p)) (key (string-append "incomplete_" what)) (needs (node-at t (string-append key "_needs"))) (matrix (node-at t (string-append key "_matrix"))))
    (cond ((not (true? (node-at t key))) #f) (matrix (list 'matrix (node-text (node-at matrix "dimension")))) (needs (list 'needs (node-text (node-at needs "job")) (node-text (node-at needs "output")))) (else (list 'unknown)))))
(def (piece-incomplete? p) (or (piece-lacks p "matrix") (piece-lacks p "runs_on") (piece-lacks p "with")))

(def (job-needs job) (let (n (node-at job "needs")) (texts-of n)))
(def (texts-of n) (cond ((scalar? n) (list (node-text n))) ((and (seq? n) (andmap scalar? (node-value n))) (map node-text (node-value n))) (else [])))
(def (job-labels job) (labels-of (node-at job "runs-on")))
(def (labels-of n)
  (if (map? n) (let* ((group (node-text (or (node-at n "group") (node-at n "Group")))) (l (texts-of (or (node-at n "labels") (node-at n "Labels"))))) (if (string=? group "") l (append l (list group))))
      (texts-of n)))
(def (inherits-secrets? job) (equal? (node-string (node-at job "secrets")) "inherit"))
(def (outer-namespace id job) (string-append "__namespace." id "." job))

;;; A tree with its expressions worked out in a world

(def (worked-out n w)
  (case (node-kind n)
    ((scalar) (let (s (node-value n)) (if (expression-in? s) (let (v (plain (evaluate (one-expression s) w) w)) (value->node (if (or (context? v) (need? v) (need-outputs? v)) (from-json (json-text v)) v))) n)))
    ((seq) (seq (append-map (lambda (x) (let (new (worked-out x w)) (if (and (seq? new) (not (seq? x))) (node-value new) (list new)))) (node-value n))))
    (else
     (omap (append-map (lambda (p)
                         (let (v (worked-out (cdr p) w))
                           (cond ((and (scalar? (car p)) (rx-find "\\$\\{\\{\\s*insert\\s*\\}\\}" (node-value (car p)))) (if (map? v) (node-value v) []))
                                 (else (let (k (worked-out (car p) w)) (list (cons (if (scalar? k) k (not-a-workflow "a key of a map has to be a text")) v)))))))
                       (node-value n))))))

;;; Reading

(def job-keys '("name" "needs" "runs-on" "env" "if" "steps" "timeout-minutes" "services" "strategy" "container" "defaults" "outputs" "uses" "with" "secrets" "concurrency" "permissions"))
(def most-jobs 1000) (def most-dimensions 100) (def most-in-names (* 16 1024 1024)) ; letters, of the names of all jobs of a matrix
(def (read-workflow text)                   ; => its tree, looked at as far as the rest of this file relies on it
  (let (t (parse-tree text))
    (unless (map? t) (not-a-workflow "the workflow has to be a map"))
    (def (sure n ok? . words) (when (and n (not (null?* n)) (not (ok? n))) (apply not-a-workflow words)))
    (for-each (lambda (k) (sure (node-at t k) scalar? "`" k "` has to be a text")) '("name" "run-name"))
    (def (env n where) (sure n map? "`env` of " where " has to be a map") (when (map? n) (for-each (lambda (p) (sure (cdr p) scalar? "the value of `" (node-value (car p)) "` in `env` of " where " has to be a text")) (node-value n))))
    (env (node-at t "env") "the workflow")
    (sure (node-at t "jobs") map? "`jobs` has to be a map")
    (when (map? (node-at t "jobs"))
      (when (> (length (node-value (node-at t "jobs"))) most-jobs) (not-a-workflow "too many jobs"))
      (for-each
       (lambda (p)
         (unless (scalar? (car p)) (not-a-workflow "a job's name has to be a text"))
         (let ((id (node-value (car p))) (job (cdr p)))
           (when (or (> (string-length id) 255) (string-index id #\nul)) (not-a-workflow "a job's name can't be longer than 255 letters nor have a NUL in it"))
           (unless (map? job) (not-a-workflow "job `" id "` has to be a map"))
           (for-each (lambda (k) (sure (node-at job k) scalar? "`" k "` of job `" id "` has to be a text")) '("name" "uses" "timeout-minutes"))
           (sure (node-at job "steps") seq? "`steps` of job `" id "` has to be a list")
           (for-each (lambda (s) (sure s map? "each step of job `" id "` has to be a map")) (node-items (node-at job "steps")))
           (for-each (lambda (k) (sure (node-at job k) map? "`" k "` of job `" id "` has to be a map")) '("strategy" "with" "services" "outputs" "defaults"))))
       (node-value (node-at t "jobs"))))
    t))

;; a job on its way. raw: with its matrix worked out, as it was otherwise; job: as it will be given out; matrix: a table; lacks: what kept `with` from being known
(defstruct going (id space around needs matrix raw job on env tokens inputs call parent lacks before))

;; ours?: the text is a job as `finished` wrote it, whose __metadata says where it belongs. In a file of a repository nobody may say that: a job
;; could name any other as the one that called it, and get what that one was given
(def (parse-jobs text a ours?: (ours? #f))  ; => pieces
  (with-one-purse (lambda () (jobs-in (let (t (read-workflow text)) (if ours? t (node-with t "__metadata" #f))) a))))
(def (jobs-in t a)
  (let* ((meta (node-at t "__metadata")) (depth (node-text (node-at meta "incomplete_recursion_depth"))) (call (node-text (node-at meta "workflow_call_id"))))
    (when (> (around-depth a) 5) (not-a-workflow "failed to parse workflow due to exceeding the workflow recursion limit (5)"))
    (let* ((a (if (string->number depth) (around-with a depth: (string->number depth)) a)) (a (if (string=? call "") a (around-with a parent: call)))
           (parent (node-text (node-at meta "workflow_call_parent"))) (a (if (string=? parent "") a (around-with a inputs: (call-defaults t))))
           (jobs (node-at t "jobs")) (jobs (if (map? jobs) (node-value jobs) (not-a-workflow "invalid jobs: input node is not a mapping node"))) (states (states-of jobs a)))
      ;; matrices first, all of them
      (let* ((missing (make-hash-table-string))
             (raws (map (lambda (p) (cons (node-value (car p)) (with-matrix (node-value (car p)) (cdr p) a states missing))) jobs))
             (space (node-text (node-at meta "namespace"))) (tokens (node-at t "enable-openid-connect"))
             (spread (append-map (lambda (p) (spread-out (car p) (cdr p) space (node-at t "env") tokens a states (hash-get missing (car p)))) raws))
             (_ (when (> (length spread) most-jobs) (not-a-workflow "too many jobs")))
             (inner (if (or (around-local a) (around-instance a)) (append-map (lambda (g) (if (hash-get missing (going-id g)) [] (put-in-place g a states))) spread) []))
             (all (append spread inner)))
        (when (> (length all) most-jobs) (not-a-workflow "too many jobs"))
        (let loop ((l (filter (lambda (g) (not (string=? (going-call g) ""))) all)) (seen []))
          (when (pair? l) (when (member (going-call (car l)) seen) (not-a-workflow "attempted to emit multiple jobs with workflowCallID = \"" (going-call (car l)) "\"")) (loop (cdr l) (cons (going-call (car l)) seen))))
        (map (lambda (g) (finished g t a states (hash-get missing (going-id g)) parent)) all)))))

(def (states-of jobs a)                     ; by job: (needs result outputs)
  (let (t (make-hash-table-string))
    (def (state id needs) (hash-put! t id (list needs (hash-ref (around-results a) id "") (and (around-outputs a) (hash-get (around-outputs a) id)))))
    (for-each (lambda (p) (state (node-value (car p)) (job-needs (cdr p)))) jobs)
    (for-each (cut state <> []) (or (around-needs a) []))
    t))
(def (needs-table states needs)
  (let (t (make-hash-table-string)) (for-each (lambda (id) (let (s (hash-get states id)) (when s (hash-put! t id (make-need id (cadr s) (caddr s)))))) needs) t))

(def (job-world id raw matrix a states needs blocked (secrets #f))
  (def (all-needed)                         ; of the job, and of those it needs
    (def known (make-hash-table-string))
    (let loop ((l (cond ((hash-get states id) => car) (else []))) (seen []))
      (cond ((null? l) seen) ((hash-get known (car l)) (loop (cdr l) seen))
            (else (hash-put! known (car l) #t) (let (more (cond ((hash-get states (car l)) => car) (else []))) (spend! (+ 1 (length more))) (loop (append more (cdr l)) (cons (car l) seen)))))))
  (def (result id) (cond ((hash-get states id) => cadr) (else "")))
  (let (strategy (node-at raw "strategy"))
    (new-world github: (around-github a) vars: (around-vars a) inputs: (around-inputs a) matrix: matrix needs: (needs-table states needs) secrets: secrets blocked: blocked
               strategy: (and (map? strategy)
                              (table-of "fail-fast" (not (member (node-text (node-at strategy "fail-fast")) '("false" "False" "FALSE" "0" "f" "F")))
                                        "max-parallel" (let (n (node-at strategy "max-parallel")) (if (or (not n) (null?* n)) 4 (let (k (string->number (node-text n))) (if (exact-integer? k) k 0))))))
               success: (lambda () (andmap (lambda (id) (string=? (result id) "success")) (all-needed))) failure: (lambda () (ormap (lambda (id) (string=? (result id) "failure")) (all-needed)))
               cancelled: (lambda () #f))))
(def (own-needs job a) (or (around-needs a) (job-needs job)))

(def (lacking e)                            ; what an error says is missing, or #f
  (and (expression-error? e) (case (expression-error-what e) ((job-output) (list 'needs (expression-error-key e) (expression-error-more e))) ((matrix) (list 'matrix (expression-error-key e))) (else #f))))
(def (words-of e) (cond ((expression-error? e) (expression-error-words e)) ((yaml-error? e) (yaml-error-words e)) (else (raise e))))
(def (or-lacking thunk) (with-catch (lambda (e) (or (lacking e) (raise e))) thunk))

(def (with-matrix id job a states missing)
  (let* ((strategy (node-at job "strategy")) (m (node-at strategy "matrix")))
    (if (not m) job
        (let (new (with-catch
                   (lambda (e) (let (what (lacking e)) (if (and what (eq? (car what) 'needs) (around-outputs a)) (begin (hash-put! missing id what) m)
                                                           (not-a-workflow "failure to evaluate strategy.matrix on job " (node-text (node-at job "name")) ": " (words-of e)))))
                   (lambda () (worked-out m (job-world id job #f a states (own-needs job a) '(job-output))))))
          (node-with job "strategy" (node-with strategy "matrix" new))))))

(def (matrices raw)                         ; => tables, one for each job to be made, by their names
  (let* ((n (node-at (node-at raw "strategy") "matrix")) (m (if (and (map? n) (andmap (lambda (p) (or (seq? (cdr p)) (null?* (cdr p)))) (node-value n))) (node->table n) #f)))
    (if (not m) (list (make-hash-table-string))
        (let* ((lists (lambda (k) (let (v (hash-get m k)) (if (pair? v) v []))))
               (sure (lambda (what l) (for-each (lambda (x) (unless (hash-table? x) (not-a-workflow "each `" what "` of a matrix has to be a map"))) l) l))
               (included (sure "include" (append-map (lambda (x) (if (or (pair? x) (null? x)) x (list x))) (lists "include")))) (excluded (sure "exclude" (lists "exclude"))) (all-keys (hash-keys m))
               (keys (filter (lambda (k) (not (member k '("include" "exclude")))) (list-sort string<? all-keys))) (known? (lambda (t) (ormap (lambda (k) (and (member k all-keys) #t)) (hash-keys t))))
               (_ (when (> (length keys) most-dimensions) (not-a-workflow "the matrix has too many dimensions")))
               (size (foldl (lambda (k n) (* n (length (lists k)))) 1 keys)))
          (when (or (> (+ size (length included)) most-jobs) (> (length excluded) most-jobs)) (not-a-workflow "the matrix makes too many jobs"))
          (for-each (lambda (e) (for-each (lambda (k) (unless (member k (cons "exclude" keys)) (not-a-workflow "GetMatrixes: the workflow is not valid, matrix exclude key \"" k "\" does not match any key within the matrix"))) (hash-keys e))) excluded)
          (let* ((made (if (or (null? keys) (zero? size)) []
                           (let loop ((l keys)) (if (null? l) (list (make-hash-table-string)) (let (rest (loop (cdr l))) (append-map (lambda (v) (map (lambda (t) (let (t (hash-copy t)) (hash-put! t (car l) v) t)) rest)) (lists (car l))))))))
                 (agree? (lambda (t with ok?) (andmap (lambda (k) (or (not (ok? k)) (not (hash-key? with k)) (same-value? (hash-ref t k) (hash-ref with k)))) (hash-keys t))))
                 (made (filter (lambda (t) (not (ormap (lambda (e) (and (pair? (hash-keys e)) (agree? t e true))) excluded))) made))
                 (extra (filter (lambda (i) (not (known? i))) included))
                 (unmatched (filter (lambda (i) (and (known? i) (let (l (filter (cut agree? <> i (cut member <> keys)) made)) (for-each (lambda (t) (for-each (lambda (k) (hash-put! t k (hash-ref i k))) (hash-keys i))) l) (null? l)))) included)))
            (map cdr (list-sort (lambda (x y) (string<? (car x) (car y)))
                                (let loop ((l (append made extra unmatched)) (left most-in-names) (out []))
                                  (if (null? l) (reverse out)
                                      (let* ((name (matrix-name (car l))) (left (- left (string-length name)))) (when (< left 0) (not-a-workflow "the values of the matrix are too long")) (loop (cdr l) left (cons (cons name (car l)) out))))))))))))
(def (true _) #t)
(def (append-map proc l) (append-all (map proc l)))
(def (same-value? a b)
  (cond ((and (hash-table? a) (hash-table? b)) (and (= (hash-length a) (hash-length b)) (andmap (lambda (k) (and (hash-key? b k) (same-value? (hash-ref a k) (hash-ref b k)))) (hash-keys a))))
        ((and (pair? a) (pair? b)) (and (same-value? (car a) (car b)) (same-value? (cdr a) (cdr b)))) (else (equal? a b))))
(def (matrix-name t) (string-append "(" (string-join (map (lambda (k) (go-words (hash-ref t k))) (list-sort string<? (hash-keys t))) ", ") ")"))
(def (go-words v)                           ; as fmt.Sprint
  (cond ((string? v) v) ((void? v) "<nil>") ((boolean? v) (if v "true" "false")) ((exact-integer? v) (number->string v))
        ((flonum? v) (cond ((nan? v) "NaN") ((infinite? v) (if (> v 0) "+Inf" "-Inf")) ((and (< 0 (abs v)) (< (abs v) 1e-4)) (let (s (json-float v)) (if (string-index s #\e) (with-two-digits s) (small-float v)))) (else (with-two-digits (json-float v)))))
        ((or (pair? v) (null? v)) (string-append "[" (string-join (map go-words v) " ") "]"))
        ((hash-table? v) (string-append "map[" (string-join (map (lambda (k) (string-append k ":" (go-words (hash-ref v k)))) (list-sort string<? (hash-keys v))) " ") "]")) (else "")))
(def (with-two-digits s) (let (m (rx-find "^(.*e[-+])([0-9])$" s)) (if m (string-append (cadr m) "0" (caddr m)) s)))
(def (small-float v)                        ; 0.00002 as 2e-05
  (let-values (((digits e) (parts-of (number->string (abs v))))) (string-append (if (< v 0) "-" "") (substring digits 0 1) (if (> (string-length digits) 1) (string-append "." (substring digits 1 (string-length digits))) "") "e-0" (number->string (- e)))))
(def (named name t) (if (zero? (hash-length t)) name (string-append name " " (matrix-name t))))

(def later-mark " (incomplete matrix)")
(def (spread-out id raw space env tokens a states missing)
  (let ((needs (own-needs raw a)) (name (node-text (node-at raw "name"))) (strategy (node-at raw "strategy")))
    (map (lambda (matrix)
           (let* ((w (job-world id raw matrix a states needs [])) (mark (string-suffix? later-mark name))
                  (new (cond (missing (string-append (if (string=? name "") id name) later-mark))
                             ((string=? name "") (named id matrix))
                             (mark (named (interpolated (substring name 0 (- (string-length name) (string-length later-mark))) w) matrix)) (else (interpolated name w))))
                  (job (node-with raw "name" (scalar new)))
                  (job (cond (missing job) ((not (map? strategy)) job)
                             (else (let (s (node-with strategy "matrix" (and (positive? (hash-length matrix)) (let (t (make-hash-table-string)) (hash-for-each (lambda (k v) (hash-put! t k (list v))) matrix) (value->node t)))))
                                     (node-with job "strategy" (and (pair? (node-value s)) s)))))))
             (make-going id space a needs matrix raw job #f env (or (node-at raw "enable-openid-connect") tokens) #f "" "" #f #f)))
         (if missing (list (make-hash-table-string)) (matrices raw)))))

;;; `uses:` of another workflow

(def (put-in-place g a states)              ; => the jobs of it; the one that calls stays, does nothing, and needs them all
  (let (text (called-workflow g a))
    (if (not text) []
        (let (call (call-id (around-parent a) (going-id g) (going-matrix g)))
          (set! (going-call g) call)
          (let (got (with-catch (lambda (e) (or (lacking e) (not-a-workflow "error expanding reusable workflow \"" (node-text (node-at (going-raw g) "uses")) "\": " (words-of e)))) (lambda () (list 'jobs (inner-jobs text g a states)))))
            (cond ((eq? (car got) 'jobs)
                   (let* ((job (going-job g)) (needs (append (job-needs job) (map (lambda (n) (outer-namespace (going-space n) (going-id n))) (cadr got)))) (job (node-with job "needs" (and (pair? needs) (seq (map scalar needs)))))
                          (job (node-with (node-with (node-with job "if" (scalar "false" #t)) "uses" #f) "with" #f)))
                     (set! (going-job g) job) (cadr got)))
                  (else (set! (going-lacks g) got) [])))))))

(def (called-workflow g a)
  (let (uses (node-text (node-at (going-raw g) "uses")))
    (def (local?) (string-prefix? "./" uses))
    (cond ((string=? uses "") #f)
          ((not (and (rx-find "\\.(ya?ml)($|@)" uses) (or (local?) (rx-find "^[^.](.+?/){2,}.+\\.ya?ml@" uses))))
           (not-a-workflow "`uses` key references invalid workflow path '" uses "'. Must start with './' if it's a local workflow, or must start with '<org>/<repo>/' and include an '@' if it's a remote workflow"))
          ((local?) (and (around-local a) (with-catch (lambda (e) (not-a-workflow "unable to read local workflow \"" uses "\": " (words-of e))) (lambda () ((around-local a) (going-job g) uses)))))
          ((rx-find "^[A-Za-z][A-Za-z0-9+.-]*://" uses) #f) ; of another server: the runner's work
          ((rx-find "^([^/]+)/([^/]+)/(\\.[^/]+/workflows/[^@]+)@(.*)$" uses)
           => (lambda (m) (and (around-instance a) (with-catch (lambda (e) (not-a-workflow "unable to read instance workflow \"" uses "\": " (words-of e))) (lambda () (apply (around-instance a) (going-job g) (cdr m)))))))
          (else (not-a-workflow "unable to parse `uses: \"" uses "\"` as a valid reusable workflow: expected format {owner}/{repo}/.{git_platform}/workflows/{filename}@{ref}. Actual '" uses "' Input string was not in a correct format")))))
(def (call-id parent id matrix)
  (hex-encode (sha256 (string->utf8 (string-append parent "\x0;" id "\x0;" (string-join (map (lambda (k) (string-append k "\x0;" (node->text (value->node (hash-ref matrix k))) "\n\x0;")) (list-sort string<? (hash-keys matrix))) ""))))))

(def (inner-jobs text g a states)
  (let* ((t (read-workflow text)) (call (going-call g)))
    (let-values (((inputs on) (inputs-of-call t g a states)))
      (set! (going-inputs g) inputs)
      (let* ((outputs (outputs-of-call t call)) (job (going-job g)) (needs (job-needs job)) (if* (node-value-text (node-at (going-raw g) "if"))))
        (when (pair? outputs)
          (set! (going-job g) (node-with job "outputs" (let loop ((l outputs) (n (or (node-at job "outputs") (omap [])))) (if (null? l) n (loop (cdr l) (node-with n (caar l) (scalar (cdar l)))))))))
        (map
         (lambda (p)
           (let* ((id (piece-job-id p)) (job (piece-job p)) (own-parent (piece-meta p "workflow_call_parent")) (parent (if (string=? own-parent "") call own-parent))
                  (needs (append (job-needs job) (map (cut outer-namespace (around-parent a) <>) needs)))
                  (job (if (pair? needs) (node-with job "needs" (seq (map scalar needs))) job)) (own-if (node-value-text (node-at job "if")))
                  (job (if (string=? if* "") job
                           (let (outer (qualified-if (node-at (going-raw g) "if") (going-space g)))
                             (node-with job "if" (if (string=? own-if "") outer (scalar (both-of (node-value outer) own-if)))))))
                  (inputs (node-at (node-at (piece-tree p) "__metadata") "workflow_call_inputs")))
             (make-going id parent (piece-around p) [] (make-hash-table-string) job job (if (string=? own-parent "") on (node-at (piece-tree p) "on")) (node-at t "env")
                         (or (node-at (piece-tree p) "enable-openid-connect") (and (not (string=? own-parent "")) (node-at t "enable-openid-connect")) (scalar "false" #t)) (and inputs (node->table inputs)) (piece-meta p "workflow_call_id") parent #f p)))
         (parse-jobs text (around-with a depth: (+ (around-depth a) 1) parent: call inputs: inputs)))))))
(def (node-value-text n) (if (scalar? n) (node-value n) ""))

(def (call-config t what) (let* ((on (node-at t "on")) (n (node-at (node-at on "workflow_call") what))) (if (map? n) (node-value n) [])))
(def (inputs-of-call t g a states)          ; => a table, and an `on` with them as its defaults, for the runner
  (let* ((raw (going-raw g)) (given (node-at raw "with")) (blocked '(job-output matrix))
         (outside (job-world (going-id g) raw (going-matrix g) a states (own-needs (going-job g) a) blocked))
         (inside (new-world github: (around-github a) vars: (around-vars a) blocked: blocked success: (lambda () #t) failure: (lambda () #f) cancelled: (lambda () #f)))
         (inputs (make-hash-table-string)))
    (def (work n w what name)
      (with-catch (lambda (e) (if (lacking e) (raise e) (not-a-workflow "unable to evaluate expression for " what " \"" name "\": " (words-of e)))) (lambda () (worked-out n w))))
    (for-each
     (lambda (p)
       (let* ((name (node-value (car p))) (n (node-at given name)) (v (if (and n (not (null?* n))) (work n outside "input" name) #f)))
         (hash-put! inputs name (if (and v (not (null?* v))) (node->value v) (let (d (node-at (cdr p) "default")) (if d (node->value (work d inside "default value of input" name)) (void)))))))
     (call-config t "inputs"))
    (values inputs
            (and (positive? (hash-length inputs))
                 (value->node (table-of "workflow_call" (table-of "inputs" (let (all (make-hash-table-string))
                                                                             (for-each (lambda (p) (let (name (node-value (car p))) (hash-put! all name (table-of "type" (node-text (node-at (cdr p) "type")) "default" (hash-ref inputs name))))) (call-config t "inputs")) all))))))))
(def (call-defaults t)                      ; what a job of a called workflow has for `inputs` when it is read again
  (let (inputs (make-hash-table-string))
    (for-each (lambda (p) (let* ((d (node-at (cdr p) "default")) (v (if d (node->value d) (void)))) (hash-put! inputs (node-value (car p)) (if (string=? (node-text (node-at (cdr p) "type")) "boolean") (and (member v '(#t "true")) #t) v)))) (call-config t "inputs"))
    inputs))
(def (outputs-of-call t call)               ; `jobs.x…` in them is a job of the namespace
  (map (lambda (p)
         (cons (node-value (car p))
               (with-catch (lambda (e) (not-a-workflow "failure to mutate output value: failed to parse: " (words-of e)))
                           (lambda () (rewrite-variable (node-text (node-at (cdr p) "value")) "jobs" (lambda (name) (list 'at '(var "needs") (list 'call "format" '(const "__namespace.{0}.{1}") (list 'const call) name))))))))
       (call-config t "outputs")))
(def (qualified-if n space)                 ; an `if` of the calling job, for the jobs of the called one: `needs.x` there is a job outside
  (if (not (and (scalar? n) (string? (node->value n)))) n
      (let* ((s (node-value n)) (s (if (expression-in? s) s (string-append "${{ " s " }}"))))
        (scalar (with-catch (lambda (e) (not-a-workflow "unable to rewrite namespace qualified if: failed to parse: " (words-of e)))
                            (lambda ()
                              (rewrite-variable s "needs"
                                                (lambda (name) (list 'at '(var "needs") (list 'call "case" (list 'call "startsWith" name '(const "__namespace.")) name (list 'call "format" '(const "__namespace.{0}.{1}") (list 'const space) name)))))))))))
(def (both-of a b)
  (def (inside s) (let* ((s (without-start s)) (s (if (string-suffix? "}}" s) (substring s 0 (- (string-length s) 2)) s))) (trimmed s)))
  (string-append "${{ (" (inside a) ") && (" (inside b) ") }}"))

;;; A job as it is given out

(def (finished g t a states missing parent)
  (let* ((job (going-job g)) (raw (going-raw g)) (before (going-before g)) (runs-on (node-at raw "runs-on"))
         (w (job-world (going-id g) raw (going-matrix g) a states (going-needs g) '(job-output matrix)))
         (got (if runs-on (with-catch (lambda (e) (or (lacking e) (if (too-much? e) (raise e) (begin (words-of e) (list 'node runs-on))))) (lambda () (list 'node (worked-out runs-on w)))) (list 'node #f)))
         (labels (labels-of (if (eq? (car got) 'node) (cadr got) runs-on)))
         (labels (if (eq? (car got) 'node) (if (= (length labels) 1) (scalar (car labels)) (seq (map scalar labels))) runs-on))
         (lacks (lambda (own what) (or own (and before (piece-lacks before what)))))
         (matrix (lacks missing "matrix")) (on (lacks (and (not (eq? (car got) 'node)) got) "runs_on")) (given (lacks (going-lacks g) "with")) (any? (or matrix on given))
         (job (node-with job "runs-on" labels))
         (job (omap (filter-map (lambda (k) (let (n (node-at job k)) (and n (not (null?* n)) (not (and (string=? k "name") (string=? (node-text n) ""))) (cons (scalar k) (if (string=? k "steps") (seq (filter (lambda (s) (not (null?* s))) (node-items n))) n))))) job-keys)))
         (depth (if any? (let (d (and before (piece-meta before "incomplete_recursion_depth"))) (if (and d (string->number d)) (string->number d) (if before 0 (around-depth a)))) 0))
         (parent (if (string=? (going-parent g) "") parent (going-parent g)))
         (meta (filter cdr (list (cons "incomplete_recursion_depth" (and (positive? depth) (value->node depth)))
                                 (cons "workflow_call_inputs" (let (i (going-inputs g)) (and i (positive? (hash-length i)) (value->node i))))
                                 (cons "workflow_call_id" (some-text (going-call g))) (cons "workflow_call_parent" (some-text parent)) (cons "namespace" (some-text (going-space g))))))
         (yes (scalar "true" #t)))
    (def (missing-fields what l)
      (let (key (string-append "incomplete_" what))
        (if (not l) []
            (list (cons key yes)
                  (case (car l) ((needs) (cons (string-append key "_needs") (omap (filter cdr* (list (cons (scalar "job") (some-text (cadr l))) (cons (scalar "output") (some-text (caddr l)))))))) ((matrix) (cons (string-append key "_matrix") (omap (filter cdr* (list (cons (scalar "dimension") (some-text (cadr l)))))))) (else (cons key yes)))))))
    (def (own k) (let (n (node-at t k)) (cons k (and n (not (null?* n)) n))))
    (make-piece
     (omap (map (lambda (p) (cons (scalar (car p)) (cdr p)))
                (filter cdr
                        (append (list (own "name") (own "run-name") (cons "on" (or (going-on g) (cdr (own "on")))) (cons "env" (let (n (going-env g)) (and (map? n) n))) (cons "jobs" (omap (list (cons (scalar (going-id g)) job))))
                                      (own "defaults") (cons "enable-openid-connect" (and (true? (going-tokens g)) yes)) (own "permissions"))
                                (missing-fields "matrix" matrix) (missing-fields "runs_on" on) (missing-fields "with" given)
                                (list (cons "__metadata" (and (pair? meta) (omap (map (lambda (p) (cons (scalar (car p)) (cdr p))) meta)))))))))
     (going-around g))))
(def (cdr* p) (cdr p))
(def (some-text s) (and s (not (string=? s "")) (scalar s)))

;;; What a server asks of a job or workflow

;; does the job's `if` hold? #t, #f, or 'unknown: only a runner can say (secrets, env, or a mistake)
(def (piece-goes? p)
  (let* ((a (piece-around p)) (job (piece-job p)) (needs (own-needs job a)))
    (let* ((state (lambda (id) (hash-ref (around-results a) id ""))) (well? (andmap (lambda (id) (string=? (state id) "success")) needs)) (t (make-hash-table-string)))
      (for-each (lambda (id) (hash-put! t id (make-need id (state id) (and (around-outputs a) (hash-get (around-outputs a) id))))) needs)
      (with-catch (lambda (e) (words-of e) 'unknown)
                  (lambda () (truthy? (plain* (evaluate (node-value-text (node-at job "if"))
                                                        (new-world github: (around-github a) vars: (around-vars a) inputs: (around-inputs a) needs: t blocked: '(env secrets)
                                                                   success: (lambda () well?) failure: (lambda () (not well?)) cancelled: (lambda () #f)) "always"))))))))
(def (plain* v) (if (symbol? v) #f v))

(def (workflow-world a) (new-world github: (around-github a) vars: (around-vars a) inputs: (around-inputs a)))
(def (piece-run-name p) (interpolated (node-text (node-at (piece-tree p) "run-name")) (workflow-world (piece-around p))))
;; the group, "" if there is none, and whether to cancel what runs in it: #t, #f, or 'unsaid
(def (concurrency-of t a)
  (let (n (node-at t "concurrency"))
    (if (or (not n) (null?* n)) (values "" 'unsaid)
        (let (n (with-one-purse (lambda () (worked-out n (workflow-world a)))))
          (cond ((scalar? n) (values (node-text n) 'unsaid)) ((not (map? n)) (not-a-workflow "`concurrency` has to be a text or a map"))
                (else (let (c (node-text (node-at n "cancel-in-progress"))) (values (node-text (node-at n "group")) (if (string=? c "") 'unsaid (string=? c "true"))))))))))

;; the outputs of a job that called a workflow, once its jobs are done, and the secrets for them. results, outputs: tables by the names of needs
(def (needed-by results outputs) (let (t (make-hash-table-string)) (hash-for-each (lambda (id r) (hash-put! t id (make-need id r (hash-get outputs id)))) results) t))
(def (call-outputs p a)
  (let* ((inputs (node-at (node-at (piece-tree p) "__metadata") "workflow_call_inputs")) (w (new-world github: (around-github a) vars: (around-vars a) needs: (needed-by (around-results a) (around-outputs a)) inputs: (and inputs (node->table inputs)))))
    (with-one-purse (lambda () (map (lambda (o) (cons (node-value (car o)) (interpolated (node-text (cdr o)) w))) (let (n (node-at (piece-job p) "outputs")) (if (map? n) (node-value n) [])))))))
(def (call-secrets p a secrets) (with-one-purse (lambda () (secrets-given p a secrets)))) ; => a table, names in capitals
(def (secrets-given p a secrets)
  (let* ((job (piece-job p)) (states (make-hash-table-string)) (given (node-at job "secrets")) (all (make-hash-table-string)))
    (hash-for-each (lambda (id r) (hash-put! states id (list [] r (hash-get (around-outputs a) id)))) (around-results a))
    (let* ((m (matrices job)) (w (job-world (piece-job-id p) job (and (= (length m) 1) (car m)) a states (hash-keys (around-results a)) [] secrets)))
      (when (map? given) (for-each (lambda (s) (hash-put! all (string-upcase (node-value (car s))) (interpolated (node-text (cdr s)) w))) (node-value given)))
      all)))

;; the secrets a job's text asks for, in capitals, for somebody to read; "all of them" where a name isn't said. Not the token, which every job has
(def (secrets-named text)
  (def low (string-downcase text))
  (let loop ((l (rx-all "secrets(?:\\.([a-z_][a-z0-9_-]*)|\\.\\*|\\[|\\)|\": inherit|\": \"inherit)" low)) (out []))
    (if (null? l) (list-sort string<? out)
        (let* ((at (cadr (car l))) (name (if at (string-upcase (substring low (car at) (cdr at))) "all of them"))) (loop (cdr l) (if (or (member name out) (member name '("GITHUB_TOKEN" "GITEA_TOKEN" "FORGEJO_TOKEN"))) out (cons name out)))))))

;;; What a workflow waits for

(defstruct event (name acts schedules))     ; acts: a table of lists of texts; schedules: a list of (cron . timezone), or #f
(def (workflow-events t check-cron)         ; check-cron: (lambda (text) …) => #f, or what is wrong with it
  (let (on (node-at t "on"))
    (def (kind n) (cond ((map? n) "map") ((seq? n) "list") (else (let (v (node->value n)) (cond ((string? v) "string") ((boolean? v) "bool") ((number? v) (if (exact? v) "int" "float64")) (else "<nil>"))))))
    (cond ((not on) (not-a-workflow "unexpected yaml node in `on`: 0"))
          ((scalar? on) (list (make-event (node-text on) (make-hash-table-string) #f)))
          ((seq? on) (let loop ((l (node-value on)) (i 0)) (if (null? l) [] (if (string? (and (scalar? (car l)) (node->value (car l)))) (cons (make-event (node-value (car l)) (make-hash-table-string) #f) (loop (cdr l) (+ i 1)))
                                                                                (not-a-workflow "value at index " (number->string i) " was unexpected type " (kind (car l)) "; must be a string")))))
          (else
           (map
            (lambda (p)
              (let ((k (node-value (car p))) (v (cdr p)))
                (cond ((null?* v) (make-event k (make-hash-table-string) #f))
                      ((map? v)
                       (let (acts (make-hash-table-string))
                         (for-each
                          (lambda (p)
                            (let ((act (node-value (car p))) (n (cdr p)))
                              (cond ((node-string n) => (lambda (s) (hash-put! acts act (list s))))
                                    ((seq? n) (hash-put! acts act (let loop ((l (node-value n)) (i 0)) (if (null? l) [] (let (s (node-string (car l))) (if s (cons s (loop (cdr l) (+ i 1))) (not-a-workflow "key \"" k "\".\"" act "\" index " (number->string i) " had unexpected type " (kind (car l)) "; a string was expected")))))))
                                    ((map? n) (unless (or (and (string=? k "workflow_dispatch") (string=? act "inputs")) (and (string=? k "workflow_call") (member act '("inputs" "outputs"))))
                                                (not-a-workflow "invalid value on key \"" k "\": " (cond ((string=? k "workflow_dispatch") (string-append "workflow_dispatch only supports key \"inputs\", but key \"" act "\" was found"))
                                                                                                         ((string=? k "workflow_call") (string-append "workflow_call only supports keys \"inputs\" and \"outputs\", but key \"" act "\" was found")) (else (string-append "unexpected key \"" k "\".\"" act "\""))))))
                                    (else (not-a-workflow "key \"" k "\".\"" act "\" had unexpected type " (kind n))))))
                          (node-value v))
                         (make-event k (if (member k '("workflow_dispatch" "workflow_call")) (make-hash-table-string) acts) #f)))
                      ((and (seq? v) (string=? k "schedule"))
                       (make-event k (make-hash-table-string)
                                   (let loop ((l (node-value v)) (i 0))
                                     (if (null? l) []
                                         (let (n (car l))
                                           (def (at . rest) (string-concatenate (cons* "key \"" k "\"[" (number->string i) "]" rest)))
                                           (unless (map? n) (not-a-workflow (at " had unexpected type " (kind n) "; a map with a key \"cron\" was expected")))
                                           (for-each (lambda (p) (let ((kk (node-value (car p))) (s (node-string (cdr p))))
                                                                   (unless (member kk '("cron" "timezone")) (not-a-workflow (at " had unexpected key \"" kk "\"; one of [\"cron\" \"timezone\"] was expected")))
                                                                   (unless s (not-a-workflow (at ".\"" kk "\" had unexpected type " (kind (cdr p)) "; a string was expected")))
                                                                   (when (string=? kk "cron") (let (e (check-cron s)) (when e (not-a-workflow "invalid cron expression \"" s "\" in " (at ".\"cron\": ") e))))))
                                                     (node-value n))
                                           (cons (cons (node-text (node-at n "cron")) (node-text (node-at n "timezone"))) (loop (cdr l) (+ i 1))))))))
                      ((seq? v) (not-a-workflow "key \"" k "\" had an type []interface {}; only the 'schedule' key is expected with this type"))
                      (else (not-a-workflow "key \"" k "\" had unexpected type " (kind v) "; expected a map or array")))))
            (node-value on))))))
