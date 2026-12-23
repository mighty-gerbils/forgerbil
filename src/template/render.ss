;;; render.ss: templates made into procedures, each when it is first asked for, once for every context it is used in.
;;;   (def set (make-template-set (lambda (name) text-or-#f) functions))
;;;   (render set "repo/home" data ctx) => the page; render-bytes: in UTF-8
(import :std/error "parse" "value" "escape")
(export make-template-set render render-bytes check-template define-function!)

;; find: a template's name => its text; functions: name => procedure; ctx is what {{ctx}} gives
(defstruct template-set (find functions trees outs compiled ready lock) final: #t constructor: :init!)
(defmethod {:init! template-set}
  (lambda (self find functions)
    (struct-instance-init! self find functions (make-hash-table-string) (make-hash-table) (make-hash-table) (make-hash-table-string) (make-mutex 'templates))))

(def (define-function! set name procedure) (hash-put! (template-set-functions set) name procedure))

;; the parsed template, those a file defines included
(def (tree-of set name)
  (def trees (template-set-trees set))
  (or (hash-get trees name)
      (let (text ((template-set-find set) name))
        (unless text (error (string-append "no such template: " name)))
        (let-values (((nodes defined) (parse-template text name)))
          (for-each (lambda (d) (hash-put! trees (car d) (cdr d))) defined)
          (hash-put! trees name nodes)
          nodes))))

(def (key name c) (cons name (context-key c)))

;; the context after a template that starts in c; one that calls itself is taken to end as it starts, and that is checked
(def (context-after set name c)
  (def outs (template-set-outs set))
  (def k (key name c))
  (cond
   ((hash-get outs k) => car)
   (else
    (let try ((guess c) (tries 2))
      (hash-put! outs k (list guess #f))
      (let-values (((after nodes) (escape-tree c (tree-of set name) (lambda (name c) (context-after set name c)))))
        (cond
         ((or (equal? (context-key after) (context-key guess)) (not (cadr (hash-ref outs k))) )
          (hash-put! outs k (list after nodes)) after)
         ((zero? tries) (error (string-append "can't work out the context after " name)))
         (else (try after (- tries 1)))))))))

(def (escaped-nodes set name c)
  (context-after set name c)
  (cadr (hash-ref (template-set-outs set) (key name c))))

;;; Where a page is written: bytes, and how many of them are used

(defstruct sink ((bytes : :u8vector) (used : :fixnum)) final: #t)
(def (new-sink) (make-sink (make-u8vector 65536) 0))
(def (room! (out : sink) (more : :fixnum))
  => :void
  (let (size (u8vector-length out.bytes))
    (when (> (+ out.used more) size)
      (let (bigger (make-u8vector (max (* 2 size) (+ out.used more))))
        (subu8vector-move! out.bytes 0 out.used bigger 0)
        (set! out.bytes bigger)))))
(def (put-bytes! (out : sink) (b : :u8vector))
  => :void
  (let (n (u8vector-length b))
    (room! out n)
    (subu8vector-move! b 0 n out.bytes out.used)
    (set! out.used (: (+ out.used n) :fixnum))))
(def (put-string! (out : sink) (s : :string))
  => :void
  (let (n (string-length s))
    (room! out n)
    (let ((bytes out.bytes) (start out.used))
      (let loop ((i 0))
        (let (code (if (< i n) (char->integer (string-ref s i)) 128))
          (cond ((< code 128) (u8vector-set! bytes (+ start i) code) (loop (+ i 1)))
                (else (set! out.used (: (+ start i) :fixnum))
                      (when (< i n) (put-bytes! out (string->utf8 (if (zero? i) s (substring s i n)))))))))))) 
(def (sink-content (out : sink)) (subu8vector out.bytes 0 out.used))

;;; Compiling. A node becomes (lambda (run dot vars out) …); vars holds the template's variables, by number.
;;; run: (set . ctx)

(def (compiled set name c)
  (def table (template-set-compiled set))
  (def k (key name c))
  (or (hash-get table k)
      (let* ((count 1)
             (new-variable! (lambda () (let (n count) (set! count (+ n 1)) n)))
             (body (compile-list set (escaped-nodes set name c) '(("" . 0)) new-variable!))
             (procedure (lambda (run data out)
                          (let (vars (make-vector count (void)))
                            (vector-set! vars 0 data)
                            (body run data vars out)))))
        (hash-put! table k procedure)
        procedure)))

(def (compile-list set nodes scope new-variable!)
  (let loop ((nodes nodes) (scope scope) (steps []))
    (if (null? nodes) (in-order (reverse steps))
      (let-values (((step scope) (compile-node set (car nodes) scope new-variable!)))
        (loop (cdr nodes) scope (if step (cons step steps) steps))))))

(def (in-order steps)
  (case (length steps)
    ((0) (lambda (run dot vars out) (void)))
    ((1) (car steps))
    ((2) (with ([a b] steps) (lambda (run dot vars out) (a run dot vars out) (b run dot vars out))))
    ((3) (with ([a b c] steps) (lambda (run dot vars out) (a run dot vars out) (b run dot vars out) (c run dot vars out))))
    (else (let ((a (car steps)) (b (cadr steps)) (c (caddr steps)) (rest (in-order (cdddr steps))))
            (lambda (run dot vars out) (a run dot vars out) (b run dot vars out) (c run dot vars out) (rest run dot vars out))))))

(def (compile-node set node scope new-variable!)
  (case (car node)
    ((text) (let (b (string->utf8 (cadr node))) (values (and (> (u8vector-length b) 0) (lambda (run dot vars out) (put-bytes! out b))) scope)))
    ((action)
     (let-values (((value scope) (compile-pipe set (cadr node) scope new-variable!)))
       (if (caddr (cadr node)) (values (lambda (run dot vars out) (value run dot vars)) scope)
         (let (escapers (map escaper-named (caddr node)))
           (values
            (match escapers
              ([] (lambda (run dot vars out) (put-string! out (printed (value run dot vars)))))
              ([one] (lambda (run dot vars out) (put-string! out (one (value run dot vars)))))
              (else (lambda (run dot vars out) (put-string! out (printed (foldl (lambda (e v) (e v)) (value run dot vars) escapers))))))
            scope)))))
    ((if with)
     (let*-values (((value inner) (compile-pipe set (cadr node) scope new-variable!))
                   ((then) (compile-list set (caddr node) inner new-variable!))
                   ((other) (compile-list set (cadddr node) inner new-variable!)))
       (values
        (if (eq? (car node) 'if)
          (lambda (run dot vars out) (if (true? (value run dot vars)) (then run dot vars out) (other run dot vars out)))
          (lambda (run dot vars out) (let (v (value run dot vars)) (if (true? v) (then run v vars out) (other run dot vars out)))))
        scope)))
    ((range) (values (compile-range set node scope new-variable!) scope))
    ((template)
     (let-values (((value _) (if (caddr node) (compile-pipe set (caddr node) scope new-variable!) (values (lambda (run dot vars) (void)) scope))))
       (let ((name (cadr node)) (c (cadddr node)) (body #f))
         (values (lambda (run dot vars out)
                   (unless body (set! body (compiled set name c)))
                   (body run (value run dot vars) out))
                 scope))))
    ((break) (values (lambda (run dot vars out) (raise 'break)) scope))
    ((continue) (values (lambda (run dot vars out) (raise 'continue)) scope))
    (else (error "no such node" node))))

(def (printed v) (cond ((string? v) v) ((void? v) "") (else (go-text v))))

(def (leaves? nodes)                        ; a break or a continue of this loop inside
  (ormap (lambda (n) (case (car n) ((break continue) #t) ((if with) (or (leaves? (caddr n)) (leaves? (cadddr n)))) (else #f))) nodes))

(def (compile-range set node scope new-variable!)
  (with ([_ pipe body other] node)
    (with ([_ names kind commands] pipe)
      (let*-values (((value _) (compile-pipe set `(pipe () #f ,commands) scope new-variable!))
                    ((slots) (map (lambda (name) (if (eq? kind 'set) (cdr (assoc name scope)) (new-variable!))) names))
                    ((inner) (append (map cons names slots) scope))
                    ((body-run) (compile-list set body inner new-variable!))
                    ((other-run) (compile-list set other scope new-variable!)))
        (let* ((key-slot (and (= (length slots) 2) (car slots))) (item-slot (and (pair? slots) (last slots)))
               (each (lambda (run k v vars out)
                       (when key-slot (vector-set! vars key-slot k))
                       (when item-slot (vector-set! vars item-slot v))
                       (body-run run v vars out)))
               (each (if (leaves? body)
                       (lambda (run k v vars out)            ; #f: a break
                         (with-catch (lambda (e) (case e ((break) #f) ((continue) #t) (else (raise e))))
                                     (lambda () (each run k v vars out) #t)))
                       (lambda (run k v vars out) (each run k v vars out) #t))))
          (lambda (run dot vars out)
            (let (v (value run dot vars))
              (cond
               ((not (true? v)) (other-run run dot vars out))
               ((list? v) (let loop ((l v) (i 0)) (when (and (pair? l) (each run i (car l) vars out)) (loop (cdr l) (+ i 1)))))
               ((hash-table? v)
                (let loop ((ks (sorted-keys v))) (when (and (pair? ks) (each run (key->go (car ks)) (hash-ref v (car ks)) vars out)) (loop (cdr ks)))))
               ((exact-integer? v) (let loop ((i 0)) (when (and (< i v) (each run i i vars out)) (loop (+ i 1)))))
               ((func? v)                    ; an iterator: the procedure gets each item's (key value)
                (let/cc done ((func-procedure v) (lambda (k v) (unless (each run k v vars out) (done (void)))))))
               (else (error "range over this value" v))))))))))

;; => (lambda (run dot vars) value) and the scope with the variables it declares
(def (compile-pipe set pipe scope new-variable!)
  (with ([_ names kind commands] pipe)
    (let* ((first (compile-command set (car commands) scope new-variable! #f))
           (value (let loop ((value first) (rest (cdr commands)))
                    (if (null? rest) value (loop (compile-command set (car rest) scope new-variable! value) (cdr rest)))))
           (slots (map (lambda (name)
                         (if (eq? kind 'set)
                           (cond ((assoc name scope) => cdr) (else (error (string-append "undefined variable $" name))))
                           (new-variable!)))
                       names)))
      (if (null? names) (values value scope)
        (let (slot (car slots))
          (values (lambda (run dot vars) (let (v (value run dot vars)) (vector-set! vars slot v) v))
                  (if (eq? kind 'define) (append (map cons names slots) scope) scope)))))))

;; piped: the command before, whose value is the last argument
(def (compile-command set command scope new-variable! piped)
  (let* ((head (car command))
         (args (map (cut compile-operand set <> scope new-variable!) (cdr command)))
         (args (if piped (append args [piped]) args)))
    (match head
      (['fn name] (compile-call set name args))
      (['chain base names]
       (let (target (compile-operand set base scope new-variable!))
         (compile-chain target names args)))
      (else (if (null? args) (compile-operand set head scope new-variable!) (error "arguments given to something that is no function" command))))))

(def (compile-operand set operand scope new-variable!)
  (match operand
    (['lit v] (lambda (run dot vars) v))
    (['nil] (lambda (run dot vars) (void)))
    (['dot] (lambda (run dot vars) dot))
    (['var name] (let (slot (cond ((assoc name scope) => cdr) (else (error (string-append "undefined variable $" name)))))
                   (lambda (run dot vars) (vector-ref vars slot))))
    (['fn name] (compile-call set name []))
    (['chain base names] (compile-chain (compile-operand set base scope new-variable!) names []))
    (['pipe . _] (let-values (((value _) (compile-pipe set operand scope new-variable!))) value))))

;; the arguments go to the last name
(def (compile-chain target names args)
  (let (name (car names))
    (cond
     ((pair? (cdr names)) (compile-chain (lambda (run dot vars) (field (target run dot vars) name [])) (cdr names) args))
     ((null? args) (lambda (run dot vars) (field (target run dot vars) name [])))
     (else (lambda (run dot vars) (let (v (target run dot vars)) (field v name (map (lambda (a) (a run dot vars)) args))))))))

(def (compile-call set name args)
  (case (string->symbol name)
    ((ctx) (lambda (run dot vars) (cdr run)))
    ((and) (lambda (run dot vars)
             (let loop ((args args)) (let (v ((car args) run dot vars)) (if (or (null? (cdr args)) (not (true? v))) v (loop (cdr args)))))))
    ((or) (lambda (run dot vars)
            (let loop ((args args)) (let (v ((car args) run dot vars)) (if (or (null? (cdr args)) (true? v)) v (loop (cdr args)))))))
    (else
     (let (procedure (or (hash-get builtins name) (hash-get (template-set-functions set) name)
                         (error (string-append "function not defined: " name))))
       (match args
         ([] (lambda (run dot vars) (procedure)))
         ([a] (lambda (run dot vars) (procedure (a run dot vars))))
         ([a b] (lambda (run dot vars) (let* ((x (a run dot vars)) (y (b run dot vars))) (procedure x y))))
         (else (lambda (run dot vars) (apply procedure (map (lambda (a) (a run dot vars)) args)))))))))

(def builtins
  (hash ("not" (lambda (v) (not (true? v))))
        ("eq" (lambda (a . bs) (ormap (cut go-equal? a <>) bs)))
        ("ne" (lambda (a b) (not (go-equal? a b))))
        ("lt" go-less?) ("gt" (lambda (a b) (go-less? b a)))
        ("le" (lambda (a b) (not (go-less? b a)))) ("ge" (lambda (a b) (not (go-less? a b))))
        ("len" go-length) ("index" go-index) ("slice" go-slice)
        ("print" go-print) ("println" (lambda vs (string-append (joined (map go-text vs) " ") "\n"))) ("printf" (lambda (f . vs) (apply go-printf (go-text f) vs)))
        ("call" (lambda (f . vs) (apply (func-procedure f) vs)))
        ("html" (escaper-named 'html)) ("urlquery" query-escape) ("js" (escaper-named 'js-string))))

;; a whole page has to end where it started, in the page's text
(def (whole set name)
  (with-lock (template-set-lock set)
    (lambda ()
      (or (hash-get (template-set-ready set) name) (let (p (make-whole set name)) (hash-put! (template-set-ready set) name p) p)))))
(def (make-whole set name)
  (let (end (context-state (context-after set name start-context)))
    (unless (eq? end 'text) (error (string-append name " ends in a " (symbol->string end) ", not in the text"))))
  (compiled set name start-context))

(def (render-bytes set name data ctx)
  (let ((body (whole set name)) (out (new-sink)))
    (body (cons set ctx) data out)
    (sink-content out)))
(def (render set name data ctx) (utf8->string (render-bytes set name data ctx)))

;; parses, escapes and compiles a template without running it: raises what is wrong
(def (check-template set name) (whole set name) (void))
