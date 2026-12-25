;; Myghty, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("\\s+" "")
  ("(<%(?:def|method))(\\s*)(.*?)(>)(.*?)(</%\\2\\s*>)(?s)" (groups "nt" "" "nf" "nt" (self "root") "nt"))
  ("(<%\\w+)(.*?)(>)(.*?)(</%\\2\\s*>)(?s)" (groups "nt" "nf" "nt" (using "Python2") "nt"))
  ("(<&[^|])(.*?)(,.*?)?(&>)" (groups "nt" "nf" (using "Python2") "nt"))
  ("(<&\\|)(.*?)(,.*?)?(&>)(?s)" (groups "nt" "nf" (using "Python2") "nt"))
  ("</&>" "nt")
  ("(<%!?)(.*?)(%>)(?s)" (groups "nt" (using "Python2") "nt"))
  ("(?<=^)#[^\\n]*(\\n|\\Z)" "c")
  ("(?<=^)(%)([^\\n]*)(\\n|\\Z)" (groups "nt" (using "Python2") "x"))
  ("(?sx)\n                 (.+?)               # anything, followed by:\n                 (?:\n                  (?<=\\n)(?=[%#]) |  # an eval or comment line\n                  (?=</?[%&]) |      # a substitution or block or\n                                     # call start or end\n                                     # - don't consume\n                  (\\\\\\n) |           # an escaped newline\n                  \\Z                 # end of string\n                 )" (groups "x" "o"))))
