;; XML, from Chroma (MIT, Alec Thomas and others)
(rules "ms" #f
 ("attr"
  ("\\s+" "")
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
  ("<\\s*[\\w:.-]+" "nt" (push "tag"))
  ("<\\s*/\\s*[\\w:.-]+\\s*>" "nt"))
 ("tag"
  ("\\s+" "")
  ("[\\w.:-]+\\s*=" "na" (push "attr"))
  ("/?\\s*>" "nt" (pop 1))))
