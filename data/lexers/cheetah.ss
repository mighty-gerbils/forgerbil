;; Cheetah, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("(##[^\\n]*)$" (groups "c"))
  ("#[*](.|\\n)*?[*]#" "c")
  ("#end[^#\\n]*(?:#|$)" "cp")
  ("#slurp$" "cp")
  ("(#[a-zA-Z]+)([^#\\n]*)(#|$)" (groups "cp" (using "Python") "cp"))
  ("(\\$)([a-zA-Z_][\\w.]*\\w)" (groups "cp" (using "Python")))
  ("(\\$\\{!?)(.*?)(\\})(?s)" (groups "cp" (using "Python") "cp"))
  ("(?sx)\n                (.+?)               # anything, followed by:\n                (?:\n                 (?=\\#[#a-zA-Z]*) | # an eval comment\n                 (?=\\$[a-zA-Z_{]) | # a substitution\n                 \\Z                 # end of string\n                )\n            " "x")
  ("\\s+" "")))
