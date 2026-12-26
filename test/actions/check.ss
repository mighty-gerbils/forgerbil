;;; check.ss: workflows and what is in them, without a server: gxi test/actions/check.ss (in the build container: tools/run.sh). YAML and expressions
;;; read as before, places of mistakes too; what would fill the memory or take for ever is refused, and quickly; what a file may not say of itself.
(import (only-in :std/encoding/zlib compress-gz) :std/string/misc
        :forgerbil/src/text/gunzip (except-in :forgerbil/src/actions/yaml-tree between) :forgerbil/src/actions/expressions (except-in :forgerbil/src/actions/jobs true?))

(def tried 0) (def failed 0)
(def (is what want got) (set! tried (+ tried 1)) (unless (equal? want got) (set! failed (+ failed 1)) (displayln "FAILED " what ": " (let (s (call-with-output-string (cut write got <>))) (if (> (string-length s) 300) (substring s 0 300) s)) ", not " want)))
(def (said thunk) (with-catch (lambda (e) (cond ((yaml-error? e) (yaml-error-words e)) ((expression-error? e) (if (too-much? e) 'too-much (expression-error-words e))) (else (list 'raised (call-with-output-string (cut display-exception e <>)))))) thunk))
(def (quick what seconds thunk) (let* ((from (time->seconds (current-time))) (v (said thunk)) (took (- (time->seconds (current-time)) from))) (is (string-append what ", quickly") #t (or (< took seconds) took)) v))
(def (times n s) (string-concatenate (let loop ((n n) (l [])) (if (zero? n) l (loop (- n 1) (cons s l))))))
(def (yaml s) (said (lambda () (node->text (parse-tree s)))))
(def (value s) (said (lambda () (evaluate s (new-world github: (make-context '(("actor" . "drew") ("event" . "push"))))))))

;; YAML
(for-each (lambda (p) (is (car p) (cadr p) (yaml (car p))))
  '(("a: one\n  two\n\n  three\nb: 1\n" "{\"a\": \"one two\\nthree\", \"b\": 1}") ("a: \"x  \n  y\\t\n\n  z\"\n" "{\"a\": \"x y\\nz\"}") ("a: 'it''s \n   so'\n" "{\"a\": \"it's so\"}") ("a: \"x \\\n   y\"\n" "{\"a\": \"x y\"}")
    ("a: |\n  one\n   two\n\n  three\nb: >-\n  c\n  d\n\n  e\n" "{\"a\": \"one\\n two\\n\\nthree\\n\", \"b\": \"c d\\ne\"}") ("- [a, {b: c}, 'd']\n-\t- x\n" "[[a, {\"b\": c}, \"d\"], [x]]") ("a: [x,\n y]\nb: {c: d,\n e: f}\n" "{\"a\": [x, y], \"b\": {\"c\": d, \"e\": f}}") ("a: [x,\n\ty]\n" "yaml: line 2: found character that cannot start any token")
    ("a: &x [1, 2]\nb: *x\n" "{\"a\": [1, 2], \"b\": [1, 2]}") ("a: b # c\n#d\ne:\n  - f\n  - g\n" "{\"a\": b, \"e\": [f, g]}") ("a: 1\nb: 2\n  c: 3\n" "yaml: line 3: mapping values are not allowed in this context") ("a: 1\n\nb\n" "yaml: line 3: could not find expected ':'") ("x: 1\na: [1,\n  2\nb: 3\n" "yaml: line 1: did not find expected ',' or ']'")))
(def many 60000)
(is "words over many lines" many (length (string-split (node-text (node-at (quick "words over many lines" 5 (lambda () (parse-tree (string-append "a: x\n" (times (- many 1) "  x\n"))))) "a")) #\space)))
(is "a text in quotes over many lines" (- (* 2 many) 1) (string-length (node-text (node-at (quick "a text in quotes over many lines" 5 (lambda () (parse-tree (string-append "a: \"x\n" (times (- many 2) " x\n") " x\"\n")))) "a"))))
(is "many lists on one line" many (length (node-items (quick "many lists on one line" 5 (lambda () (parse-tree (string-append "[" (times many "[x],\t") "]")))))))
(is "many lines of lists" many (length (node-items (quick "many lines of lists" 5 (lambda () (parse-tree (times many "- [x]\n")))))))
(is "a deep text" 10 (string-length (node-text (node-at (quick "a deep text" 5 (lambda () (parse-tree (string-append "a: |\n" (make-string 900000 #\space) "123456789\n")))) "a"))))
(is "a long text, named often" "document contains excessive aliasing" (quick "a long text, named often" 5 (lambda () (parse-tree (string-append "a: &a " (make-string 500000 #\x) "\nb: [" (times 1000 "*a, ") "]\n")))))

;; expressions
(for-each (lambda (p) (is (car p) (cadr p) (value (car p))))
  '(("format('{0} and {{{1}}}', github.actor, 2)" "drew and {2}") ("join(fromJSON('[\"a\", \"b\"]'), '-')" "a-b") ("toJSON(fromJSON('{\"a\": [1]}'))" "{\n  \"a\": [\n    1\n  ]\n}") ("contains('Hello', 'ELL') && 'yes' || 'no'" "yes") ("fromJSON('[1, 2, 3]')[2]" 3.) ("fromJSON('{\"A\": 5}').a" 5.) ("startsWith('abc', 'AB')" #t)
    ("format('{3}', 1)" "The following format string references more arguments than were supplied: '{3}'")))
(is "one too far" (void) (value "fromJSON('[1]')[1]"))
(is "written again" "${{ (a || b) && !c.d[x('it''s', 1)] == at.e }}" (rewrite-variable "${{ (a || b) && !c.d[x('it''s', 1)] == needs.e }}" "needs" (lambda (_) '(dot (var "at") "e"))))
(is "written with places" "format('a {0} b {1} {{c}}', x, y)" (one-expression "a ${{ x }} b ${{ y }} {c}"))
(def (nested n) (let loop ((n n) (s "'0123456789'")) (if (zero? n) s (loop (- n 1) (string-append "format('{0}{0}{0}{0}{0}{0}{0}{0}', " s ")")))))
(is "a little of it" (* 10 (expt 8 3)) (string-length (value (nested 3))))
(for-each (lambda (p) (is (car p) 'too-much (quick (car p) 10 (lambda () (evaluate (cadr p) (new-world))))))
  (list (list "format in format" (nested 12)) (list "join" (string-append "join(fromJSON('[" (times 99999 "1,") "1]'), '" (make-string 10000 #\x) "')")) (list "lists in lists as JSON" (string-append "toJSON(fromJSON('" (make-string 50000 #\[) (make-string 50000 #\]) "'))"))
        (list "JSON of JSON" (let loop ((n 40) (s "'\"\\\\'")) (if (zero? n) s (loop (- n 1) (string-append "toJSON(" s ")")))))))
(is "too much isn't passed over in a text" 'too-much (said (lambda () (interpolated (string-append "a ${{ " (nested 12) " }}") (new-world))))) (is "what isn't there makes nothing of it" "" (interpolated "a ${{ nowhere.x }}" (new-world)))
(is "one purse for all of it" 'too-much (quick "one purse for all of it" 60 (lambda () (with-purse 100000 (lambda () (let loop () (evaluate (nested 3) (new-world)) (loop)))))))

;; jobs
(def (jobs s . more) (said (lambda () (apply parse-jobs s (new-around) more))))
(def forged "on: push\n__metadata: {workflow_call_parent: abc, workflow_call_id: def, namespace: ghi}\njobs: {a: {runs-on: x, steps: [{run: ls}]}}\n")
(let ((theirs (car (jobs forged))) (ours (car (jobs forged ours?: #t)))) (is "a file doesn't say who called it" '(#f #f "") (list (piece-inner? theirs) (piece-outer? theirs) (piece-namespace theirs))) (is "what we wrote does" '(#t "ghi") (list (piece-inner? ours) (piece-namespace ours))))
(def (matrix s) (string-append "on: push\njobs: {a: {runs-on: x, strategy: {matrix: {" s "}}, steps: [{run: ls}]}}\n"))
(is "a big matrix" 1000 (length (quick "a big matrix" 20 (lambda () (parse-jobs (matrix "a: [0,1,2,3,4,5,6,7,8,9], b: [0,1,2,3,4,5,6,7,8,9], c: [0,1,2,3,4,5,6,7,8,9]") (new-around))))))
(is "a bigger one" "the matrix makes too many jobs" (jobs (matrix "a: [0,1,2,3,4,5,6,7,8,9], b: [0,1,2,3,4,5,6,7,8,9], c: [0,1,2,3,4,5,6,7,8,9], d: [1, 2]")))
(is "many dimensions" "the matrix has too many dimensions" (quick "many dimensions" 10 (lambda () (parse-jobs (matrix (string-join (let loop ((i 0)) (if (= i 20000) [] (cons (string-append "k" (number->string i) ": [1]") (loop (+ i 1))))) ", ")) (new-around)))))
(is "secrets asked for" '("A" "B_C" "all of them") (secrets-named "{\"run\": \"x ${{ secrets.a }} ${{ secrets.GITHUB_TOKEN }} ${{Secrets.b_c}}\", \"y\": \"${{ toJSON(secrets) }}\"}"))
(is "or none" [] (secrets-named "{\"run\": \"keep secrets, always\"}")) (is "or all" '("all of them") (secrets-named "{\"uses\": \"x\", \"secrets\": inherit}"))

;; gzip
(let (b (compress-gz (make-u8vector 1000000 7))) (is "unpacked" 1000000 (u8vector-length (gunzip b 1000000))) (is "not more than wanted" #f (gunzip b 999999)) (is "cut off" 'raised (with-catch (lambda (_) 'raised) (lambda () (gunzip (subu8vector b 0 200) 9999999)))) (is "no gzip" 'raised (with-catch (lambda (_) 'raised) (lambda () (gunzip (u8vector 1 2 3 4) 100)))))

(displayln tried " tried, " failed " failed") (exit (if (zero? failed) 0 1))
