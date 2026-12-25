;; Ragel, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("comments"
  ("\\#.*$" "c"))
 ("host"
  ("([^{}\\'\"/#]+|[^\\\\]\\\\[{}]|\"(\\\\\\\\|\\\\\"|[^\"])*\"|'(\\\\\\\\|\\\\'|[^'])*'|//.*$\\n?|/\\*(.|\\n)*?\\*/|\\#.*$\\n?|/(?!\\*)(\\\\\\\\|\\\\/|[^/])*/|/)+" "x")
  ("\\{" "p" (push))
  ("\\}" "p" (pop 1)))
 ("identifiers"
  ("[a-zA-Z_]\\w*" "nv"))
 ("keywords"
  ("(access|action|alphtype)\\b" "k")
  ("(getkey|write|machine|include)\\b" "k")
  ("(any|ascii|extend|alpha|digit|alnum|lower|upper)\\b" "k")
  ("(xdigit|cntrl|graph|print|punct|space|zlen|empty)\\b" "k"))
 ("literals"
  ("\"(\\\\\\\\|\\\\\"|[^\"])*\"" "s")
  ("'(\\\\\\\\|\\\\'|[^'])*'" "s")
  ("\\[(\\\\\\\\|\\\\\\]|[^\\]])*\\]" "s")
  ("/(?!\\*)(\\\\\\\\|\\\\/|[^/])*/" "sr"))
 ("numbers"
  ("0x[0-9A-Fa-f]+" "mh")
  ("[+-]?[0-9]+" "mi"))
 ("operators"
  ("," "o")
  ("\\||&|--?" "o")
  ("\\.|<:|:>>?" "o")
  (":" "o")
  ("->" "o")
  ("(>|\\$|%|<|@|<>)(/|eof\\b)" "o")
  ("(>|\\$|%|<|@|<>)(!|err\\b)" "o")
  ("(>|\\$|%|<|@|<>)(\\^|lerr\\b)" "o")
  ("(>|\\$|%|<|@|<>)(~|to\\b)" "o")
  ("(>|\\$|%|<|@|<>)(\\*|from\\b)" "o")
  (">|@|\\$|%" "o")
  ("\\*|\\?|\\+|\\{[0-9]*,[0-9]*\\}" "o")
  ("!|\\^" "o")
  ("\\(|\\)" "o"))
 ("root"
  ("" #f (include "literals"))
  ("" #f (include "whitespace"))
  ("" #f (include "comments"))
  ("" #f (include "keywords"))
  ("" #f (include "numbers"))
  ("" #f (include "identifiers"))
  ("" #f (include "operators"))
  ("\\{" "p" (push "host"))
  ("=" "o")
  (";" "p"))
 ("whitespace"
  ("\\s+" "w")))
