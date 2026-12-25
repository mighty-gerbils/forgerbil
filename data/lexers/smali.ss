;; Smali, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("access-modifier"
  ("(public|private|protected|static|final|synchronized|bridge|varargs|native|abstract|strictfp|synthetic|constructor|declared-synchronized|interface|enum|annotation|volatile|transient)" "k"))
 ("class"
  ("(L)((?:[\\w$]+/)*)([\\w$]+)(;)" (groups "kt" "" "nc" "")))
 ("comment"
  ("#.*?\\n" "c"))
 ("directive"
  ("^([ \\t]*)(\\.(?:class|super|implements|field|subannotation|annotation|enum|method|registers|locals|array-data|packed-switch|sparse-switch|catchall|catch|line|parameter|local|prologue|epilogue|source))" (groups "w" "k"))
  ("^([ \\t]*)(\\.end)( )(field|subannotation|annotation|method|array-data|packed-switch|sparse-switch|parameter|local)" (groups "w" "k" "w" "k"))
  ("^([ \\t]*)(\\.restart)( )(local)" (groups "w" "k" "w" "k")))
 ("field"
  ("(\\$?\\b)([\\w$]*)(:)" (groups "p" "nv" "p")))
 ("instruction"
  ("\\b[vp]\\d+\\b" "nb")
  ("(\\b[a-z][A-Za-z0-9/-]+)(\\s+)" (groups "" "w")))
 ("label"
  (":\\w+" "nl"))
 ("literal"
  ("\".*\"" "s")
  ("0x[0-9A-Fa-f]+t?" "mh")
  ("[0-9]*\\.[0-9]+([eE][0-9]+)?[fd]?" "mf")
  ("[0-9]+L?" "mi"))
 ("method"
  ("<(?:cl)?init>" "nf")
  ("(\\$?\\b)([\\w$]*)(\\()" (groups "p" "nf" "p")))
 ("punctuation"
  ("->" "p")
  ("[{},():=.-]" "p"))
 ("root"
  ("" #f (include "comment"))
  ("" #f (include "label"))
  ("" #f (include "field"))
  ("" #f (include "method"))
  ("" #f (include "class"))
  ("" #f (include "directive"))
  ("" #f (include "access-modifier"))
  ("" #f (include "instruction"))
  ("" #f (include "literal"))
  ("" #f (include "punctuation"))
  ("" #f (include "type"))
  ("" #f (include "whitespace")))
 ("type"
  ("[ZBSCIJFDV\\[]+" "kt"))
 ("whitespace"
  ("\\n" "w")
  ("\\s+" "w")))
