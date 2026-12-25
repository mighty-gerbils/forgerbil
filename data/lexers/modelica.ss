;; Modelica, from Chroma (MIT, Alec Thomas and others)
(rules "ms" #t
 ("function"
  ("[A-Za-z_]\\w*" "nf" (pop 1))
  ("" #f (pop 1)))
 ("record"
  ("[A-Za-z_]\\w*" "nc" (pop 1))
  ("" #f (pop 1)))
 ("root"
  ("//[^\\n\\r]*" "c1")
  ("/[*].*?[*]/" "cm")
  ("\\s+" "")
  ("\\n" "")
  ("\\b(model|equation|end|extends|function|type|record|connector|parameter|constant|if|then|else|for|in|when|assert|outer|algorithm|flow|discrete|input|output|loop|elseif|return|public|protected|external|real|integer|boolean|string|array|complex|union|tuple|class|der|time|tstart|tstop)\\b" "k")
  ("\\b(boolean|integer|real|string|array|record|complex|union|tuple)\\b" "kt")
  ("#[ \\t]*(if|else|endif|define|include|error)\\b" "cp")
  ("\\\\\"[^\"\\n]*\\\\\"" "s")
  ("'[^'\\n]'" "sc")
  ("\\d+(\\.\\d+)?([eE][+-]?\\d+)?" "m")
  ("@[A-Za-z_]\\w*" "n")
  ("[A-Za-z_]\\w*" "n")
  ("[{}(),;=.+\\-*/&|!<>^%]" "p")
  ("(\\+|\\-|\\*|\\/|\\^|\\&|\\||\\<|\\>|\\%|\\=|\\!=|\\<\\=|\\>\\=)" "o"))
 ("type"
  ("[A-Za-z_]\\w*" "nc" (pop 1))
  ("" #f (pop 1))))
