;; Turtle, from Chroma (MIT, Alec Thomas and others)
(rules "i" #f
 ("end-of-string"
  ("(@)([a-z]+(:?-[a-z0-9]+)*)" (groups "o" "ge" "ge") (pop 2))
  ("(\\^\\^)(<[^<>\"{}|^`\\\\\\x00-\\x20]*>)" (groups "o" "ge") (pop 2))
  ("(\\^\\^)((?:[a-z][\\w-]*)?\\:)([a-z][\\w-]*)" (groups "o" "ge" "ge") (pop 2))
  ("" #f (pop 2)))
 ("root"
  ("\\s+" "w")
  ("(@base|BASE)(\\s+)(<[^<>\"{}|^`\\\\\\x00-\\x20]*>)(\\s*)(\\.?)" (groups "k" "w" "nv" "w" "p"))
  ("(@prefix|PREFIX)(\\s+)((?:[a-z][\\w-]*)?\\:)(\\s+)(<[^<>\"{}|^`\\\\\\x00-\\x20]*>)(\\s*)(\\.?)" (groups "k" "w" "nn" "w" "nv" "w" "p"))
  ("(?<=\\s)a(?=\\s)" "kt")
  ("(<[^<>\"{}|^`\\\\\\x00-\\x20]*>)" "nv")
  ("((?:[a-z][\\w-]*)?\\:)([a-z][\\w-]*)" (groups "nn" "nt"))
  ("#[^\\n]+" "c")
  ("\\b(true|false)\\b" "l")
  ("[+\\-]?\\d*\\.\\d+" "mf")
  ("[+\\-]?\\d*(:?\\.\\d+)?E[+\\-]?\\d+" "mf")
  ("[+\\-]?\\d+" "mi")
  ("[\\[\\](){}.;,:^]" "p")
  ("\"\"\"" "s" (push "triple-double-quoted-string"))
  ("\"" "s" (push "single-double-quoted-string"))
  ("'''" "s" (push "triple-single-quoted-string"))
  ("'" "s" (push "single-single-quoted-string")))
 ("single-double-quoted-string"
  ("\"" "s" (push "end-of-string"))
  ("[^\"\\\\\\n]+" "s")
  ("\\\\" "s" (push "string-escape")))
 ("single-single-quoted-string"
  ("'" "s" (push "end-of-string"))
  ("[^'\\\\\\n]+" "s")
  ("\\\\" "s" (push "string-escape")))
 ("string-escape"
  ("." "s" (pop 1)))
 ("triple-double-quoted-string"
  ("\"\"\"" "s" (push "end-of-string"))
  ("[^\\\\]+" "s")
  ("\\\\" "s" (push "string-escape")))
 ("triple-single-quoted-string"
  ("'''" "s" (push "end-of-string"))
  ("[^\\\\]+" "s")
  ("\\\\" "s" (push "string-escape"))))
