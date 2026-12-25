;; Genshi HTML, from Chroma (MIT, Alec Thomas and others)
(rules "s" #f
 ("attr"
  ("\"" "s" (push "attr-dstring"))
  ("'" "s" (push "attr-sstring"))
  ("[^\\s>]*" "s" (pop 1)))
 ("attr-dstring"
  ("\"" "s" (pop 1))
  ("" #f (include "strings"))
  ("'" "s"))
 ("attr-sstring"
  ("'" "s" (pop 1))
  ("" #f (include "strings"))
  ("'" "s"))
 ("pyattr"
  ("(\")(.*?)(\")" (groups "s" (using "Python") "s") (pop 1))
  ("(')(.*?)(')" (groups "s" (using "Python") "s") (pop 1))
  ("[^\\s>]+" "s" (pop 1)))
 ("pytag"
  ("\\s+" "")
  ("[\\w:-]+\\s*=" "na" (push "pyattr"))
  ("/?\\s*>" "nt" (pop 1)))
 ("root"
  ("[^<$]+" "x")
  ("(<\\?python)(.*?)(\\?>)" (groups "cp" (using "Python") "cp"))
  ("<\\s*(script|style)\\s*.*?>.*?<\\s*/\\1\\s*>" "x")
  ("<\\s*py:[a-zA-Z0-9]+" "nt" (push "pytag"))
  ("<\\s*[a-zA-Z0-9:.]+" "nt" (push "tag"))
  ("" #f (include "variable"))
  ("[<$]" "x"))
 ("strings"
  ("[^\"'$]+" "s")
  ("" #f (include "variable")))
 ("tag"
  ("\\s+" "")
  ("py:[\\w-]+\\s*=" "na" (push "pyattr"))
  ("[\\w:-]+\\s*=" "na" (push "attr"))
  ("/?\\s*>" "nt" (pop 1)))
 ("variable"
  ("(?<!\\$)(\\$\\{)(.+?)(\\})" (groups "cp" (using "Python") "cp"))
  ("(?<!\\$)(\\$)([a-zA-Z_][\\w\\.]*)" "nv")))
