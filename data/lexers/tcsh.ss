;; Tcsh, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("backticks"
  ("`" "sb" (pop 1))
  ("" #f (include "root")))
 ("basic"
  ("\\b(if|endif|else|while|then|foreach|case|default|continue|goto|breaksw|end|switch|endsw)\\s*\\b" "k")
  ("\\b(alias|alloc|bg|bindkey|break|builtins|bye|caller|cd|chdir|complete|dirs|echo|echotc|eval|exec|exit|fg|filetest|getxvers|glob|getspath|hashstat|history|hup|inlib|jobs|kill|limit|log|login|logout|ls-F|migrate|newgrp|nice|nohup|notify|onintr|popd|printenv|pushd|rehash|repeat|rootnode|popd|pushd|set|shift|sched|setenv|setpath|settc|setty|setxvers|shift|source|stop|suspend|source|suspend|telltc|time|umask|unalias|uncomplete|unhash|universe|unlimit|unset|unsetenv|ver|wait|warp|watchlog|where|which)\\s*\\b" "nb")
  ("#.*" "c")
  ("\\\\[\\w\\W]" "se")
  ("(\\b\\w+)(\\s*)(=)" (groups "nv" "" "o"))
  ("[\\[\\]{}()=]+" "o")
  ("<<\\s*(\\'?)\\\\?(\\w+)[\\w\\W]+?\\2" "s")
  (";" "p"))
 ("curly"
  ("\\}" "k" (pop 1))
  (":-" "k")
  ("\\w+" "nv")
  ("[^}:\"\\'`$]+" "p")
  (":" "p")
  ("" #f (include "root")))
 ("data"
  ("(?s)\"(\\\\\\\\|\\\\[0-7]+|\\\\.|[^\"\\\\])*\"" "s2")
  ("(?s)'(\\\\\\\\|\\\\[0-7]+|\\\\.|[^'\\\\])*'" "s1")
  ("\\s+" "")
  ("[^=\\s\\[\\]{}()$\"\\'`\\\\;#]+" "")
  ("\\d+(?= |\\Z)" "m")
  ("\\$#?(\\w+|.)" "nv"))
 ("paren"
  ("\\)" "k" (pop 1))
  ("" #f (include "root")))
 ("root"
  ("" #f (include "basic"))
  ("\\$\\(" "k" (push "paren"))
  ("\\$\\{#?" "k" (push "curly"))
  ("`" "sb" (push "backticks"))
  ("" #f (include "data"))))
