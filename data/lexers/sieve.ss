;; Sieve, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("\\s+" "")
  ("[();,{}\\[\\]]" "p")
  ("(?i)require" "kn")
  ("(?i)(:)(addresses|all|contains|content|create|copy|comparator|count|days|detail|domain|fcc|flags|from|handle|importance|is|localpart|length|lowerfirst|lower|matches|message|mime|options|over|percent|quotewildcard|raw|regex|specialuse|subject|text|under|upperfirst|upper|value)" (groups "nt" "nt"))
  ("(?i)(address|addflag|allof|anyof|body|discard|elsif|else|envelope|ereject|exists|false|fileinto|if|hasflag|header|keep|notify_method_capability|notify|not|redirect|reject|removeflag|setflag|size|spamtest|stop|string|true|vacation|virustest)" "nb")
  ("(?i)set" "kd")
  ("([0-9.]+)([kmgKMG])?" (groups "m" "m"))
  ("#.*$" "c1")
  ("/\\*.*\\*/" "cm")
  ("\"[^\"]*?\"" "s")
  ("text:" "nt" (push "text")))
 ("text"
  ("[^.].*?\\n" "s")
  ("^\\." "p" (pop 1))))
