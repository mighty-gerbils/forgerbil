;; Terminfo, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("data"
  ("\\\\[,\\\\]" "l")
  ("(,)([ \\t]*)" (groups "p" "") (pop 1))
  ("[^\\\\,]+" "l")
  ("." "l"))
 ("defs"
  ("\\n[ \\t]+" "")
  ("\\n" "" (pop 2))
  ("(#)([0-9]+)" (groups "o" "m"))
  ("=" "o" (push "data"))
  ("(,)([ \\t]*)" (groups "p" ""))
  ("[^\\s,=#]+" "nc"))
 ("names"
  ("\\n" "" (pop 1))
  ("(,)([ \\t]*)" (groups "p" "") (push "defs"))
  ("\\|" "p")
  ("[^,|]+" "na"))
 ("root"
  ("^#.*$" "c")
  ("^[^\\s#,|]+" "nt" (push "names"))))
