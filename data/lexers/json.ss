;; JSON, from Chroma (MIT, Alec Thomas and others)
(rules "s" #f
 ("arrayvalue"
  ("" #f (include "whitespace"))
  ("" #f (include "value"))
  ("" #f (include "comment"))
  ("," "p")
  ("\\]" "p" (pop 1)))
 ("comment"
  ("//.*?\\n" "c1"))
 ("objectattribute"
  ("" #f (include "value"))
  (":" "p")
  ("," "p" (pop 1))
  ("\\}" "p" (pop 2)))
 ("objectvalue"
  ("" #f (include "whitespace"))
  ("" #f (include "comment"))
  ("\"(\\\\\\\\|\\\\\"|[^\"])*\"" "nt" (push "objectattribute"))
  ("\\}" "p" (pop 1)))
 ("root"
  ("" #f (include "value")))
 ("simplevalue"
  ("(true|false|null)\\b" "kc")
  ("-?(0|[1-9]\\d*)(\\.\\d+[eE](\\+|-)?\\d+|[eE](\\+|-)?\\d+|\\.\\d+)" "mf")
  ("-?(0|[1-9]\\d*)" "mi")
  ("\"(\\\\\\\\|\\\\\"|[^\"])*\"" "s2"))
 ("value"
  ("" #f (include "whitespace"))
  ("" #f (include "simplevalue"))
  ("" #f (include "comment"))
  ("\\{" "p" (push "objectvalue"))
  ("\\[" "p" (push "arrayvalue")))
 ("whitespace"
  ("\\s+" "")))
