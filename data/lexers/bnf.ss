;; BNF, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("(<)([ -;=?-~]+)(>)" (groups "p" "nc" "p"))
  ("::=" "o")
  ("[^<>:]+" "")
  ("." "")))
