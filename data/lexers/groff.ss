;; Groff, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("escapes"
  ("\\\\\"[^\\n]*" "c")
  ("\\\\[fn]\\w" "se")
  ("\\\\\\(.{2}" "se")
  ("\\\\.\\[.*\\]" "se")
  ("\\\\." "se")
  ("\\\\\\n" "" (push "request")))
 ("request"
  ("\\n" "" (pop 1))
  ("" #f (include "escapes"))
  ("\"[^\\n\"]+\"" "s2")
  ("\\d+" "m")
  ("\\S+" "s")
  ("\\s+" ""))
 ("root"
  ("(\\.)(\\w+)" (groups "" "k") (push "request"))
  ("\\." "p" (push "request"))
  ("[^\\\\\\n]+" "" (push "textline"))
  ("" #f (push "textline")))
 ("textline"
  ("" #f (include "escapes"))
  ("[^\\\\\\n]+" "")
  ("\\n" "" (pop 1))))
