;; TypoScriptHtmlData, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("(INCLUDE_TYPOSCRIPT)" "nc")
  ("(EXT|FILE|LLL):[^}\\n\"]*" "s")
  ("(.*)(###\\w+###)(.*)" (groups "s" "no" "s"))
  ("(\\{)(\\$)((?:[\\w\\-]+\\.)*)([\\w\\-]+)(\\})" (groups "ss" "o" "no" "no" "ss"))
  ("(.*)(\\{)([\\w\\-]+)(\\s*:\\s*)([\\w\\-]+)(\\})(.*)" (groups "s" "ss" "no" "o" "no" "ss" "s"))
  ("\\s+" "")
  ("[<>,:=.*%+|]" "s")
  ("[\\w\"\\-!/&;(){}#]+" "s")))
