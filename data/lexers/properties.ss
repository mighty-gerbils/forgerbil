;; properties, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("^([ \\t\\f]*)([#!].*)" (groups "" "c1"))
  ("^([ \\t\\f]*)(\\S+?)([ \\t\\f]*)([=:])([ \\t\\f]*)(.*(?:(?<=\\\\)\\n.*)*)" (groups "" "na" "" "o" "" "s"))
  ("^([ \\t\\f]*)(\\S+)([ \\t\\f]+)(.*(?:(?<=\\\\)\\n.*)*)" (groups "" "na" "" "s"))
  ("^([ \\t\\f]*)(\\w+)$" (groups "" "na"))
  ("\\n" "")))
