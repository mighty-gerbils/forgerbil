;; Bash Session, from Chroma (MIT, Alec Thomas and others)
(rules "m" #t
 ("root"
  ("^((?:\\[[^]]+@[^]]+\\]\\s?)?[#$%>])(\\s*)(.*\\n?)" (groups "gp" "" (using "bash")))
  ("^.+\\n?" "go")))
