;; Gemtext, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("^(#[^#].+\\r?\\n)" (groups "gh"))
  ("^(#{2,3}.+\\r?\\n)" (groups "gu"))
  ("^(\\* )(.+\\r?\\n)" (groups "k" ""))
  ("^(>)(.+\\r?\\n)" (groups "k" "ge"))
  ("^(```\\r?\\n)([\\w\\W]*?)(^```)(.+\\r?\\n)?" (groups "s" "" "s" "c"))
  ("^(```)(\\w+)(\\r?\\n)([\\w\\W]*?)(^```)(.+\\r?\\n)?" (named 2 4 "s" "s" "s" "" "s" "c"))
  ("^(```)(.+\\r?\\n)([\\w\\W]*?)(^```)(.+\\r?\\n)?" (groups "s" "s" "" "s" "c"))
  ("^(=>)(\\s*)([^\\s]+)(\\s*)$" (groups "k" "" "na" ""))
  ("^(=>)(\\s*)([^\\s]+)(\\s+)(.+)$" (groups "k" "" "na" "" "nt"))
  ("(.|(?:\\r?\\n))" (groups ""))))
