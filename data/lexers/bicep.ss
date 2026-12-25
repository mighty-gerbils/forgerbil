;; Bicep, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("commentsandwhitespace"
  ("//[^\\n\\r]+" "c1")
  ("/\\*.*?\\*/" "cm")
  ("\\s+" "w"))
 ("interp"
  ("'" "s" (pop 1))
  ("\\\\." "s")
  ("\\$\\{" "si" (push "interp-inside"))
  ("\\$" "s")
  ("[^'\\\\$]+" "s"))
 ("interp-inside"
  ("\\}" "si" (pop 1))
  ("" #f (include "root")))
 ("root"
  ("" #f (include "commentsandwhitespace"))
  ("'''.*?'''" "s")
  ("'" "s" (push "interp"))
  ("#[\\w-]+\\b" "cp")
  ("[\\w_]+(?=\\()" "nf")
  ("\\b(metadata|targetScope|resource|module|param|var|output|for|in|if|existing|import|as|type|with|using|func|assert)\\b" "kd")
  ("\\b(true|false|null)\\b" "kc")
  ("(>=|>|<=|<|==|!=|=~|!~|::|&&|\\?\\?|!|-|%|\\*|\\/|\\+)" "o")
  ("(\\(|\\)|\\[|\\]|\\.|:|\\?|{|}|@|,|\\||=>|=)" "p")
  ("[\\w_]+" "nv")
  ("[0-9]+" "mi")))
