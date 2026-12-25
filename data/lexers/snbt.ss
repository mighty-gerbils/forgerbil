;; SNBT, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("compound"
  ("[A-Z_a-z]+" "na")
  ("" #f (include "operators"))
  ("" #f (include "whitespace"))
  ("" #f (include "literals"))
  ("\\{" "p" (push))
  ("\\[" "p" (push "list"))
  ("\\}" "p" (pop 1)))
 ("list"
  ("[A-Z_a-z]+" "na")
  ("" #f (include "literals"))
  ("" #f (include "operators"))
  ("" #f (include "whitespace"))
  ("\\[" "p" (push))
  ("\\{" "p" (push "compound"))
  ("\\]" "p" (pop 1)))
 ("literals"
  ("(true|false)" "kc")
  ("-?\\d+[eE]-?\\d+" "mf")
  ("-?\\d*\\.\\d+[fFdD]?" "mf")
  ("-?\\d+[bBsSlLfFdD]?" "mi")
  ("\"" "s2" (push "literals.string_double"))
  ("'" "s1" (push "literals.string_single")))
 ("literals.string_double"
  ("\\\\." "se")
  ("[^\\\\\"\\n]+" "s2")
  ("\"" "s2" (pop 1)))
 ("literals.string_single"
  ("\\\\." "se")
  ("[^\\\\'\\n]+" "s1")
  ("'" "s1" (pop 1)))
 ("operators"
  ("[,:;]" "p"))
 ("root"
  ("\\{" "p" (push "compound"))
  ("[^\\{]+" ""))
 ("whitespace"
  ("\\s+" "w")))
