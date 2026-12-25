;; microcad, from Chroma (MIT, Alec Thomas and others)
(rules "m" #t
 ("brace"
  ("\\}" "p" (pop 0))
  ("" #f (include "root")))
 ("comment"
  ("\\*/" "cm" (pop 0)))
 ("paren"
  ("\\)" "p" (pop 0))
  ("" #f (include "root")))
 ("root"
  ("\\n" "w")
  ("\\s+" "w")
  ("///.*" "sd")
  ("//.*" "c1")
  ("/\\*.*" "cm" (push "comment"))
  ("\\b(pub|sketch|part|op|mod|use|fn|const|prop|init|return|if|else|mat|__builtin|or|and|not|as)\\b" "k")
  ("\\b(Integer|Scalar|String|Color|Length|Area|Volume|Angle|Weight|Density|Bool|Matrix[0-9])\\b" "kt")
  ("\\b([a-z_][a-zA-Z0-9_]*)\\s*(?=\\()" "nf")
  ("[+\\-*/%&|<>^!@=]" "o")
  ("\\b(([0-9]+(\\.[0-9]+)?)(%|m\xb2;|cm\xb2;|mm\xb2;|\xb5;m\xb2;|in\xb2;|ft\xb2;|yd\xb2;|m\xb3;|cm\xb3;|mm\xb3;|\xb5;m\xb3;|in\xb3;|ft\xb3;|yd\xb3;|ml|cl|l|\xb5;l|cm|mm|m|\xb5;m|in|ft|yd|deg|\xb0;|grad|turn|rad|g|kg|lb|oz)?)|true|false\\b" "m")
  ("([a-z_][a-z0-9_]*)(::)" (groups "nn" "o"))
  ("\\b([A-Z_][A-Z0-9_]*)\\b" "no")
  ("\\b([A-Z_][a-zA-Z0-9_]*)\\b" "nc")
  ("\\b([a-z_][a-zA-Z0-9_]*)\\b" "n")
  ("\"[^\"]*\"" "s")
  ("[{}()\\[\\],.;:]" "p")
  ("\\{" "p" (push "brace"))
  ("[\\}\\)]" "p")))
