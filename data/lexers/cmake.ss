;; CMake, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("args"
  ("\\(" "p" (push))
  ("\\)" "p" (pop 1))
  ("(\\$\\{)(.+?)(\\})" (groups "o" "nv" "o"))
  ("(\\$ENV\\{)(.+?)(\\})" (groups "o" "nv" "o"))
  ("(\\$<)(.+?)(>)" (groups "o" "nv" "o"))
  ("(?s)\".*?\"" "s2")
  ("\\\\\\S+" "s")
  ("[^)$\"# \\t\\n]+" "s")
  ("\\n" "")
  ("" #f (include "keywords"))
  ("" #f (include "ws")))
 ("keywords"
  ("\\b(WIN32|UNIX|APPLE|CYGWIN|BORLAND|MINGW|MSVC|MSVC_IDE|MSVC60|MSVC70|MSVC71|MSVC80|MSVC90)\\b" "k"))
 ("root"
  ("\\b(\\w+)([ \\t]*)(\\()" (groups "nb" "" "p") (push "args"))
  ("" #f (include "keywords"))
  ("" #f (include "ws")))
 ("string")
 ("ws"
  ("[ \\t]+" "")
  ("#.*\\n" "c")))
