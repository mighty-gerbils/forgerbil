;; FortranFixed, from Chroma (MIT, Alec Thomas and others)
(rules "i" #f
 ("code"
  ("(.{66})(.*)(\\n)" (groups (using "Fortran") "c" "w") (push "root"))
  ("(.*)(!.*)(\\n)" (groups (using "Fortran") "c" "w") (push "root"))
  ("(.*)(\\n)" (groups (using "Fortran") "w") (push "root"))
  ("" #f (push "root")))
 ("cont-char"
  (" " "w" (push "code"))
  ("." "gs" (push "code")))
 ("root"
  ("[C*].*\\n" "c")
  ("#.*\\n" "cp")
  (" {0,4}!.*\\n" "c")
  ("(.{5})" "nl" (push "cont-char"))
  (".*\\n" (using "Fortran"))))
