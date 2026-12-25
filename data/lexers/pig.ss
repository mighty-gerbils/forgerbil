;; Pig, from Chroma (MIT, Alec Thomas and others)
(rules "mi" #f
 ("builtins"
  ("(AVG|BinStorage|cogroup|CONCAT|copyFromLocal|copyToLocal|COUNT|cross|DIFF|MAX|MIN|PigDump|PigStorage|SIZE|SUM|TextLoader|TOKENIZE)\\b" "nb"))
 ("keywords"
  ("(assert|and|any|all|arrange|as|asc|bag|by|cache|CASE|cat|cd|cp|%declare|%default|define|dense|desc|describe|distinct|du|dump|eval|exex|explain|filter|flatten|foreach|full|generate|group|help|if|illustrate|import|inner|input|into|is|join|kill|left|limit|load|ls|map|matches|mkdir|mv|not|null|onschema|or|order|outer|output|parallel|pig|pwd|quit|register|returns|right|rm|rmf|rollup|run|sample|set|ship|split|stderr|stdin|stdout|store|stream|through|union|using|void)\\b" "k"))
 ("operators"
  ("[#=,./%+\\-?]" "o")
  ("(eq|gt|lt|gte|lte|neq|matches)\\b" "o")
  ("(==|<=|<|>=|>|!=)" "o"))
 ("punct"
  ("[;(){}\\[\\]]" "p"))
 ("root"
  ("\\s+" "")
  ("--.*" "c")
  ("/\\*[\\w\\W]*?\\*/" "cm")
  ("\\\\\\n" "")
  ("\\\\" "")
  ("\\'(?:\\\\[ntbrf\\\\\\']|\\\\u[0-9a-f]{4}|[^\\'\\\\\\n\\r])*\\'" "s")
  ("" #f (include "keywords"))
  ("" #f (include "types"))
  ("" #f (include "builtins"))
  ("" #f (include "punct"))
  ("" #f (include "operators"))
  ("[0-9]*\\.[0-9]+(e[0-9]+)?[fd]?" "mf")
  ("0x[0-9a-f]+" "mh")
  ("[0-9]+L?" "mi")
  ("\\n" "")
  ("([a-z_]\\w*)(\\s*)(\\()" (groups "nf" "" "p"))
  ("[()#:]" "")
  ("[^(:#\\'\")\\s]+" "")
  ("\\S+\\s+" ""))
 ("types"
  ("(bytearray|BIGINTEGER|BIGDECIMAL|chararray|datetime|double|float|int|long|tuple)\\b" "kt")))
