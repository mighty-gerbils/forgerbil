;; TableGen, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("keyword"
  ("(multiclass|foreach|string|class|field|defm|bits|code|list|def|int|let|dag|bit|in)\\b" "k"))
 ("macro"
  ("(#include\\s+)(\"[^\"]*\")" (groups "cp" "s"))
  ("^\\s*#(ifdef|ifndef)\\s+[_\\w][_\\w\\d]*" "cp")
  ("^\\s*#define\\s+[_\\w][_\\w\\d]*" "cp")
  ("^\\s*#endif" "cp"))
 ("root"
  ("" #f (include "macro"))
  ("" #f (include "whitespace"))
  ("c?\"[^\"]*?\"" "s")
  ("" #f (include "keyword"))
  ("\\$[_a-zA-Z][_\\w]*" "nv")
  ("\\d*[_a-zA-Z][_\\w]*" "nv")
  ("\\[\\{[\\w\\W]*?\\}\\]" "s")
  ("[+-]?\\d+|0x[\\da-fA-F]+|0b[01]+" "m")
  ("[=<>{}\\[\\]()*.,!:;]" "p"))
 ("whitespace"
  ("(\\n|\\s)+" "")
  ("//.*?\\n" "c")))
