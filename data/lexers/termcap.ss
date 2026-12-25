;; Termcap, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("data"
  ("\\\\072" "l")
  (":" "p" (pop 1))
  ("[^:\\\\]+" "l")
  ("." "l"))
 ("defs"
  ("\\\\\\n[ \\t]*" "")
  ("\\n[ \\t]*" "" (pop 2))
  ("(#)([0-9]+)" (groups "o" "m"))
  ("=" "o" (push "data"))
  (":" "p")
  ("[^\\s:=#]+" "nc"))
 ("names"
  ("\\n" "" (pop 1))
  (":" "p" (push "defs"))
  ("\\|" "p")
  ("[^:|]+" "na"))
 ("root"
  ("^#.*$" "c")
  ("^[^\\s#:|]+" "nt" (push "names"))))
