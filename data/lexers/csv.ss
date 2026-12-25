;; CSV, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("escaped"
  ("\"\"" "se")
  ("\"" "s2" (pop 1))
  ("[^\"]+" "s2"))
 ("root"
  ("\\r?\\n" "p")
  ("," "p")
  ("\"" "s2" (push "escaped"))
  ("[^\\r\\n,]+" "s")))
