;; Mason, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("\\s+" "")
  ("(<%doc>)(.*?)(</%doc>)(?s)" (groups "nt" "cm" "nt"))
  ("(<%(?:def|method))(\\s*)(.*?)(>)(.*?)(</%\\2\\s*>)(?s)" (groups "nt" "" "nf" "nt" (self "root") "nt"))
  ("(<%\\w+)(.*?)(>)(.*?)(</%\\2\\s*>)(?s)" (groups "nt" "nf" "nt" (using "Perl") "nt"))
  ("(<&[^|])(.*?)(,.*?)?(&>)(?s)" (groups "nt" "nf" (using "Perl") "nt"))
  ("(<&\\|)(.*?)(,.*?)?(&>)(?s)" (groups "nt" "nf" (using "Perl") "nt"))
  ("</&>" "nt")
  ("(<%!?)(.*?)(%>)(?s)" (groups "nt" (using "Perl") "nt"))
  ("(?<=^)#[^\\n]*(\\n|\\Z)" "c")
  ("(?<=^)(%)([^\\n]*)(\\n|\\Z)" (groups "nt" (using "Perl") "x"))
  ("(?sx)\n                 (.+?)               # anything, followed by:\n                 (?:\n                  (?<=\\n)(?=[%#]) |  # an eval or comment line\n                  (?=</?[%&]) |      # a substitution or block or\n                                     # call start or end\n                                     # - don't consume\n                  (\\\\\\n) |           # an escaped newline\n                  \\Z                 # end of string\n                 )" (groups (using "HTML") "o"))))
