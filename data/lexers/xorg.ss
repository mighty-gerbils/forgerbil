;; Xorg, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("\\s+" "w")
  ("#.*$" "c")
  ("((|Sub)Section)(\\s+)(\"\\w+\")" (groups "kn" "se" "w" "se"))
  ("(End(|Sub)Section)" "kn")
  ("(\\w+)(\\s+)([^\\n#]+)" (groups "n" "w" "s"))))
