;; SYSTEMD, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("continuation"
  ("(.*?)(\\\\\\n)" (groups "s" ""))
  ("(.*)" "s" (pop 1)))
 ("root"
  ("\\s+" "")
  ("[;#].*" "c")
  ("\\[.*?\\]$" "k")
  ("(.*?)(=)(.*)(\\\\\\n)" (groups "na" "o" "s" "") (push "continuation"))
  ("(.*?)(=)(.*)" (groups "na" "o" "s"))))
