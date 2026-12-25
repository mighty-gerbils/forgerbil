;; reg, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("Windows Registry Editor.*" "")
  ("\\s+" "")
  ("[;#].*" "c1")
  ("(\\[)(-?)(HKEY_[A-Z_]+)(.*?\\])$" (groups "k" "o" "nb" "k"))
  ("(\"(?:\\\\\"|\\\\\\\\|[^\"])+\")([ \\t]*)(=)([ \\t]*)" (groups "na" "" "o" "") (push "value"))
  ("(.*?)([ \\t]*)(=)([ \\t]*)" (groups "na" "" "o" "") (push "value")))
 ("value"
  ("-" "o" (pop 1))
  ("(dword|hex(?:\\([0-9a-fA-F]\\))?)(:)([0-9a-fA-F,]+)" (groups "nv" "p" "m") (pop 1))
  (".+" "s" (pop 1))
  ("" #f (pop 1))))
