;; PkgConfig, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("curly"
  ("\\}" "si" (pop 1))
  ("\\w+" "na"))
 ("interp"
  ("\\$\\$" "")
  ("\\$\\{" "si" (push "curly")))
 ("root"
  ("#.*$" "c1")
  ("^(\\w+)(=)" (groups "na" "o"))
  ("^([\\w.]+)(:)" (groups "nt" "p") (push "spvalue"))
  ("" #f (include "interp"))
  ("[^${}#=:\\n.]+" "")
  ("." ""))
 ("spvalue"
  ("" #f (include "interp"))
  ("#.*$" "c1" (pop 1))
  ("\\n" "" (pop 1))
  ("[^${}#\\n]+" "")
  ("." "")))
