;; Desktop file, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("^[ \\t]*\\n" "w")
  ("^(#.*)(\\n)" (groups "c1" "w"))
  ("(\\[[^\\]\\n]+\\])(\\n)" (groups "k" "w"))
  ("([-A-Za-z0-9]+)(\\[[^\\] \\t=]+\\])?([ \\t]*)(=)([ \\t]*)([^\\n]*)([ \\t\\n]*\\n)" (groups "na" "nn" "w" "o" "w" "s" "w"))))
