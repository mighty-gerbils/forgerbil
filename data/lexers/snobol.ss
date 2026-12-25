;; Snobol, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("goto"
  ("\\s*\\n" "" (pop 2))
  ("\\s+" "")
  ("F|S" "k")
  ("(\\()([A-Za-z][\\w.]*)(\\))" (groups "p" "nl" "p")))
 ("heredoc"
  (".*\\n" "sh"))
 ("root"
  ("\\*.*\\n" "c")
  ("[+.] " "p" (push "statement"))
  ("-.*\\n" "c")
  ("END\\s*\\n" "nl" (push "heredoc"))
  ("[A-Za-z$][\\w$]*" "nl" (push "statement"))
  ("\\s+" "" (push "statement")))
 ("statement"
  ("\\s*\\n" "" (pop 1))
  ("\\s+" "")
  ("(?<=[^\\w.])(LT|LE|EQ|NE|GE|GT|INTEGER|IDENT|DIFFER|LGT|SIZE|REPLACE|TRIM|DUPL|REMDR|DATE|TIME|EVAL|APPLY|OPSYN|LOAD|UNLOAD|LEN|SPAN|BREAK|ANY|NOTANY|TAB|RTAB|REM|POS|RPOS|FAIL|FENCE|ABORT|ARB|ARBNO|BAL|SUCCEED|INPUT|OUTPUT|TERMINAL)(?=[^\\w.])" "nb")
  ("[A-Za-z][\\w.]*" "n")
  ("\\*\\*|[?$.!%*/#+\\-@|&\\\\=]" "o")
  ("\"[^\"]*\"" "s")
  ("'[^']*'" "s")
  ("[0-9]+(?=[^.EeDd])" "mi")
  ("[0-9]+(\\.[0-9]*)?([EDed][-+]?[0-9]+)?" "mf")
  (":" "p" (push "goto"))
  ("[()<>,;]" "p")))
