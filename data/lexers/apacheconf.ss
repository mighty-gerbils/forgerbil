;; ApacheConf, from Chroma (MIT, Alec Thomas and others)
(rules "mi" #f
 ("root"
  ("\\s+" "")
  ("(#.*?)$" "c")
  ("(<[^\\s>]+)(?:(\\s+)(.*?))?(>)" (groups "nt" "" "s" "nt"))
  ("([a-z]\\w*)(\\s+)" (groups "nb" "") (push "value"))
  ("\\.+" ""))
 ("value"
  ("\\\\\\n" "")
  ("$" "" (pop 1))
  ("\\\\" "")
  ("[^\\S\\n]+" "")
  ("\\d+\\.\\d+\\.\\d+\\.\\d+(?:/\\d+)?" "m")
  ("\\d+" "m")
  ("/([a-z0-9][\\w./-]+)" "sx")
  ("(on|off|none|any|all|double|email|dns|min|minimal|os|productonly|full|emerg|alert|crit|error|warn|notice|info|debug|registry|script|inetd|standalone|user|group)\\b" "k")
  ("\"([^\"\\\\]*(?:\\\\.[^\"\\\\]*)*)\"" "s2")
  ("[^\\s\"\\\\]+" "")))
