;; HCL, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("basic"
  ("\\b(false|true)\\b" "kt")
  ("\\s*/\\*" "cm" (push "comment"))
  ("\\s*#.*\\n" "c1")
  ("(.*?)(\\s*)(=)" (groups "n" "" "o"))
  ("\\d+" "m")
  ("\\b\\w+\\b" "k")
  ("\\$\\{" "si" (push "var_builtin")))
 ("comment"
  ("[^*/]" "cm")
  ("/\\*" "cm" (push))
  ("\\*/" "cm" (pop 1))
  ("[*/]" "cm"))
 ("curly"
  ("\\{" "")
  ("\\}" ""))
 ("function"
  ("(\\s+)(\".*\")(\\s+)" (groups "" "s" ""))
  ("" #f (include "punctuation"))
  ("" #f (include "curly")))
 ("punctuation"
  ("[\\[\\](),.]" "p"))
 ("root"
  ("" #f (include "string"))
  ("" #f (include "punctuation"))
  ("" #f (include "curly"))
  ("" #f (include "basic"))
  ("" #f (include "whitespace"))
  ("[0-9]+" "m"))
 ("string"
  ("(\".*\")" (groups "s2")))
 ("var_builtin"
  ("\\$\\{" "si" (push))
  ("\\b(element|concat|lookup|file|join)\\b" "nb")
  ("" #f (include "string"))
  ("" #f (include "punctuation"))
  ("\\s+" "")
  ("\\}" "si" (pop 1)))
 ("whitespace"
  ("\\n" "")
  ("\\s+" "")
  ("\\\\\\n" "")))
