;; Nginx configuration file, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("base"
  ("#.*\\n" "c1")
  ("on|off" "no")
  ("\\$[^\\s;#()]+" "nv")
  ("(\\b\\d{1,3}\\.\\d{1,3}\\.\\d{1,3}\\.\\d{1,3}\\b)" "n")
  ("([a-z0-9.-]+)(:)([0-9]+)" (groups "n" "p" "mi"))
  ("[a-z-]+/[a-z-+]+" "s")
  ("[0-9]+[km]?\\b" "mi")
  ("(~)(\\s*)([^\\s{]+)" (groups "p" "" "sr"))
  ("[:=~]" "p")
  ("[^\\s;#{}$]+" "s")
  ("/[^\\s;#]*" "n")
  ("\\s+" "")
  ("[$;]" ""))
 ("block"
  ("\\}" "p" (pop 2))
  ("[^\\s;#]+" "kn" (push "stmt"))
  ("" #f (include "base")))
 ("root"
  ("(include)(\\s+)([^\\s;]+)" (groups "k" "" "n"))
  ("[^\\s;#]+" "k" (push "stmt"))
  ("" #f (include "base")))
 ("stmt"
  ("\\{" "p" (push "block"))
  (";" "p" (pop 1))
  ("" #f (include "base"))))
