;; TeX, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("command"
  ("\\[.*?\\]" "na")
  ("\\*" "k")
  ("" #f (pop 1)))
 ("displaymath"
  ("\\\\\\]" "s" (pop 1))
  ("\\$\\$" "s" (pop 1))
  ("\\$" "nb")
  ("" #f (include "math")))
 ("general"
  ("%.*?\\n" "c")
  ("[{}]" "nb")
  ("[&_^]" "nb"))
 ("inlinemath"
  ("\\\\\\)" "s" (pop 1))
  ("\\$" "s" (pop 1))
  ("" #f (include "math")))
 ("math"
  ("\\\\([a-zA-Z]+|.)" "nv")
  ("" #f (include "general"))
  ("[0-9]+" "m")
  ("[-=!+*/()\\[\\]]" "o")
  ("[^=!+*/()\\[\\]\\\\$%&_^{}0-9-]+" "nb"))
 ("root"
  ("\\\\\\[" "sb" (push "displaymath"))
  ("\\\\\\(" "s" (push "inlinemath"))
  ("\\$\\$" "sb" (push "displaymath"))
  ("\\$" "s" (push "inlinemath"))
  ("\\\\([a-zA-Z]+|.)" "k" (push "command"))
  ("\\\\$" "k")
  ("" #f (include "general"))
  ("[^\\\\$%&_^{}]+" "")))
