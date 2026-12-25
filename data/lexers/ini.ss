;; INI, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("\\s+" "")
  ("[;#].*" "c1")
  ("\\[.*?\\]$" "k")
  ("(.*?)([ \\t]*)(=)([ \\t]*)(.*(?:\\n[ \\t].+)*)" (groups "na" "" "o" "" "s"))
  ("(.+?)$" "na")))
