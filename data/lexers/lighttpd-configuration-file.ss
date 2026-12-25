;; Lighttpd configuration file, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("#.*\\n" "c1")
  ("/\\S*" "n")
  ("[a-zA-Z._-]+" "k")
  ("\\d+\\.\\d+\\.\\d+\\.\\d+(?:/\\d+)?" "m")
  ("[0-9]+" "m")
  ("=>|=~|\\+=|==|=|\\+" "o")
  ("\\$[A-Z]+" "nb")
  ("[(){}\\[\\],]" "p")
  ("\"([^\"\\\\]*(?:\\\\.[^\"\\\\]*)*)\"" "s2")
  ("\\s+" "")))
