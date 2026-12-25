;; NDISASM, from Chroma (MIT, Alec Thomas and others)
(rules "mi" #f
 ("assembly"
  ("" #f (include "whitespace"))
  ("[a-z$._?][\\w$.?#@~]*:" "nl")
  ("([a-z$._?][\\w$.?#@~]*)(\\s+)(equ)" (groups "no" "kd" "kd") (push "instruction-args"))
  ("BITS|USE16|USE32|SECTION|SEGMENT|ABSOLUTE|EXTERN|GLOBAL|ORG|ALIGN|STRUC|ENDSTRUC|COMMON|CPU|GROUP|UPPERCASE|IMPORT|EXPORT|LIBRARY|MODULE" "k" (push "instruction-args"))
  ("(?:res|d)[bwdqt]|times" "kd" (push "instruction-args"))
  ("[a-z$._?][\\w$.?#@~]*" "nf" (push "instruction-args"))
  ("[\\r\\n]+" "" (pop 2)))
 ("instruction-args"
  ("\"(\\\\\"|[^\"\\n])*\"|'(\\\\'|[^'\\n])*'|`(\\\\`|[^`\\n])*`" "s")
  ("(?:0x[0-9a-f]+|$0[0-9a-f]*|[0-9]+[0-9a-f]*h)" "mh")
  ("[0-7]+q" "mo")
  ("[01]+b" "mb")
  ("[0-9]+\\.e?[0-9]+" "mf")
  ("[0-9]+" "mi")
  ("" #f (include "punctuation"))
  ("r[0-9][0-5]?[bwd]|[a-d][lh]|[er]?[a-d]x|[er]?[sb]p|[er]?[sd]i|[c-gs]s|st[0-7]|mm[0-7]|cr[0-4]|dr[0-367]|tr[3-7]" "nb")
  ("[a-z$._?][\\w$.?#@~]*" "nv")
  ("[\\r\\n]+" "" (pop 3))
  ("" #f (include "whitespace")))
 ("offset"
  ("[0-9A-Za-z]+" "cs" (push "assembly"))
  ("" #f (include "whitespace")))
 ("punctuation"
  ("[,():\\[\\]]+" "p")
  ("[&|^<>+*/%~-]+" "o")
  ("[$]+" "kc")
  ("seg|wrt|strict" "ow")
  ("byte|[dq]?word" "kt"))
 ("root"
  ("^[0-9A-Za-z]+" "cs" (push "offset")))
 ("whitespace"
  ("\\n" "" (pop 2))
  ("[ \\t]+" "")
  (";.*" "c1")))
