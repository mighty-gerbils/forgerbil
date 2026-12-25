;; Genshi Text, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("directive"
  ("\\n" "" (pop 1))
  ("(?:def|for|if)\\s+.*" (using "Python") (pop 1))
  ("(choose|when|with)([^\\S\\n]+)(.*)" (groups "k" "" (using "Python")) (pop 1))
  ("(choose|otherwise)\\b" "k" (pop 1))
  ("(end\\w*)([^\\S\\n]*)(.*)" (groups "k" "" "c") (pop 1)))
 ("root"
  ("[^#$\\s]+" "x")
  ("^(\\s*)(##.*)$" (groups "" "c"))
  ("^(\\s*)(#)" (groups "" "cp") (push "directive"))
  ("" #f (include "variable"))
  ("[#$\\s]" "x"))
 ("variable"
  ("(?<!\\$)(\\$\\{)(.+?)(\\})" (groups "cp" (using "Python") "cp"))
  ("(?<!\\$)(\\$)([a-zA-Z_][\\w.]*)" "nv")))
