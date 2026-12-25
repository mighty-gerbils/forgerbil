;; MLIR, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("keyword"
  ("(constant|return)" "kt")
  ("(memref|tensor|vector|func|loc)" "kt")
  ("bf16|f16|f32|f64|index" "k")
  ("i[1-9]\\d*" "k"))
 ("root"
  ("" #f (include "whitespace"))
  ("c?\"[^\"]*?\"" "s")
  ("\\^([-a-zA-Z$._][\\w\\-$.0-9]*)\\s*" "nl")
  ("([\\w\\d_$.]+)\\s*=" "nl")
  ("" #f (include "keyword"))
  ("->" "p")
  ("@([\\w_][\\w\\d_$.]*)" "nf")
  ("[%#][\\w\\d_$.]+" "nv")
  ("([1-9?][\\d?]*\\s*x)+" "m")
  ("0[xX][a-fA-F0-9]+" "m")
  ("-?\\d+(?:[.]\\d+)?(?:[eE][-+]?\\d+(?:[.]\\d+)?)?" "m")
  ("[=<>{}\\[\\]()*.,!:]|x\\b" "p")
  ("[\\w\\d]+" ""))
 ("whitespace"
  ("(\\n|\\s)+" "")
  ("//.*?\\n" "c")))
