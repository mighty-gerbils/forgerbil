;; EBNF, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("comment"
  ("[^*)]" "cm")
  ("" #f (include "comment_start"))
  ("\\*\\)" "cm" (pop 1))
  ("[*)]" "cm"))
 ("comment_start"
  ("\\(\\*" "cm" (push "comment")))
 ("identifier"
  ("([a-zA-Z][\\w \\-]*)" "k"))
 ("production"
  ("" #f (include "whitespace"))
  ("" #f (include "comment_start"))
  ("" #f (include "identifier"))
  ("\"[^\"]*\"" "s2")
  ("'[^']*'" "s1")
  ("(\\?[^?]*\\?)" "ni")
  ("[\\[\\]{}(),|]" "p")
  ("-" "o")
  (";" "p" (pop 1))
  ("\\." "p" (pop 1)))
 ("root"
  ("" #f (include "whitespace"))
  ("" #f (include "comment_start"))
  ("" #f (include "identifier"))
  ("=" "o" (push "production")))
 ("whitespace"
  ("\\s+" "")))
