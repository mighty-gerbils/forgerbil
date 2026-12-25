;; Elm, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("comment"
  ("-(?!\\})" "cm")
  ("\\{-" "cm" (push "comment"))
  ("[^-}]" "cm")
  ("-\\}" "cm" (pop 1)))
 ("doublequote"
  ("\\\\u[0-9a-fA-F]{4}" "se")
  ("\\\\[nrfvb\\\\\"]" "se")
  ("[^\"]" "s")
  ("\"" "s" (pop 1)))
 ("imports"
  ("\\w+(\\.\\w+)*" "nc" (pop 1)))
 ("numbers"
  ("_?\\d+\\.(?=\\d+)" "mf")
  ("_?\\d+" "mi"))
 ("root"
  ("\\{-" "cm" (push "comment"))
  ("--.*" "c1")
  ("\\s+" "")
  ("\"" "s" (push "doublequote"))
  ("^\\s*module\\s*" "kn" (push "imports"))
  ("^\\s*import\\s*" "kn" (push "imports"))
  ("\\[glsl\\|.*" "ni" (push "shader"))
  ("(import|module|alias|where|port|else|type|case|then|let|as|of|if|in)\\b" "kr")
  ("[A-Z]\\w*" "kt")
  ("^main " "kr")
  ("\\((<-|\\|\\||\\|>|&&|\\+\\+|->|\\.\\.|//|>>|>=|/=|==|::|<~|<\\||<=|<<|~|<|=|:|>|'|/|\\\\|\\.|\\^|-|`|\\+|\\*|\\||%)\\)" "nf")
  ("(<-|\\|\\||\\|>|&&|\\+\\+|->|\\.\\.|//|>>|>=|/=|==|::|<~|<\\||<=|<<|~|<|=|:|>|'|/|\\\\|\\.|\\^|-|`|\\+|\\*|\\||%)" "nf")
  ("" #f (include "numbers"))
  ("[a-z_][a-zA-Z_\\']*" "nv")
  ("[,()\\[\\]{}]" "p"))
 ("shader"
  ("\\|(?!\\])" "ni")
  ("\\|\\]" "ni" (pop 1))
  (".*\\n" "ni")))
