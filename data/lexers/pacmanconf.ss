;; PacmanConf, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("#.*$" "c1")
  ("^\\s*\\[.*?\\]\\s*$" "k")
  ("(\\w+)(\\s*)(=)" (groups "na" "" "o"))
  ("^(\\s*)(\\w+)(\\s*)$" (groups "" "na" ""))
  ("(\\$repo|\\$arch|%o|%u)\\b" "nv")
  ("." "")))
