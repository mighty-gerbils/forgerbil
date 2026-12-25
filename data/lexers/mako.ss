;; Mako, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("attr"
  ("\".*?\"" "s" (pop 1))
  ("'.*?'" "s" (pop 1))
  ("[^\\s>]+" "s" (pop 1)))
 ("ondeftags"
  ("<%" "cp")
  ("(?<=<%)(include|inherit|namespace|page)" "nb")
  ("" #f (include "tag")))
 ("root"
  ("(\\s*)(%)(\\s*end(?:\\w+))(\\n|\\Z)" (groups "" "cp" "k" "x"))
  ("(\\s*)(%)([^\\n]*)(\\n|\\Z)" (groups "" "cp" (using "Python") "x"))
  ("(\\s*)(##[^\\n]*)(\\n|\\Z)" (groups "" "cp" "x"))
  ("(?s)<%doc>.*?</%doc>" "cp")
  ("(<%)([\\w.:]+)" (groups "cp" "nb") (push "tag"))
  ("(</%)([\\w.:]+)(>)" (groups "cp" "nb" "cp"))
  ("<%(?=([\\w.:]+))" "cp" (push "ondeftags"))
  ("(<%(?:!?))(.*?)(%>)(?s)" (groups "cp" (using "Python") "cp"))
  ("(\\$\\{)(.*?)(\\})" (groups "cp" (using "Python") "cp"))
  ("(?sx)\n                (.+?)                # anything, followed by:\n                (?:\n                 (?<=\\n)(?=%|\\#\\#) | # an eval or comment line\n                 (?=\\#\\*) |          # multiline comment\n                 (?=</?%) |          # a python block\n                                     # call start or end\n                 (?=\\$\\{) |          # a substitution\n                 (?<=\\n)(?=\\s*%) |\n                                     # - don't consume\n                 (\\\\\\n) |            # an escaped newline\n                 \\Z                  # end of string\n                )\n            " (groups "x" "o"))
  ("\\s+" ""))
 ("tag"
  ("((?:\\w+)\\s*=)(\\s*)(\".*?\")" (groups "na" "" "s"))
  ("/?\\s*>" "cp" (pop 1))
  ("\\s+" "")))
