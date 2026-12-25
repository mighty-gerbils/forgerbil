;; HTML, from Chroma (MIT, Alec Thomas and others)
(rules "is" #f
 ("attr"
  ("\".*?\"" "s" (pop 1))
  ("'.*?'" "s" (pop 1))
  ("[^\\s>]+" "s" (pop 1)))
 ("comment"
  ("[^-]+" "c")
  ("-->" "c" (pop 1))
  ("-" "c"))
 ("root"
  ("[^<&]+" "")
  ("&\\S*?;" "ni")
  ("\\<\\!\\[CDATA\\[.*?\\]\\]\\>" "cp")
  ("<!--" "c" (push "comment"))
  ("<\\?.*?\\?>" "cp")
  ("<![^>]*>" "cp")
  ("(<)(\\s*)(script)(\\s*)" (groups "p" "" "nt" "") (push "script-content" "tag"))
  ("(<)(\\s*)(style)(\\s*)" (groups "p" "" "nt" "") (push "style-content" "tag"))
  ("(<)(\\s*)([\\w:.-]+)" (groups "p" "" "nt") (push "tag"))
  ("(<)(\\s*)(/)(\\s*)([\\w:.-]+)(\\s*)(>)" (groups "p" "" "p" "" "nt" "" "p")))
 ("script-content"
  ("(<)(\\s*)(/)(\\s*)(script)(\\s*)(>)" (groups "p" "" "p" "" "nt" "" "p") (pop 1))
  (".+?(?=<\\s*/\\s*script\\s*>)" (using "Javascript")))
 ("style-content"
  ("(<)(\\s*)(/)(\\s*)(style)(\\s*)(>)" (groups "p" "" "p" "" "nt" "" "p") (pop 1))
  (".+?(?=<\\s*/\\s*style\\s*>)" (using "CSS")))
 ("tag"
  ("\\s+" "")
  ("([\\w:-]+\\s*)(=)(\\s*)" (groups "na" "o" "") (push "attr"))
  ("[\\w:-]+" "na")
  ("(/?)(\\s*)(>)" (groups "p" "" "p") (pop 1))))
