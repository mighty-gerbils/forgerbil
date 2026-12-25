;; PRQL, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("bytesescape"
  ("\\\\([\\\\bfnrt\"\\']|\\n|x[a-fA-F0-9]{2}|[0-7]{1,3})" "se"))
 ("comment"
  ("-(?!\\})" "cm")
  ("\\{-" "cm" (push "comment"))
  ("[^-}]" "cm")
  ("-\\}" "cm" (pop 1)))
 ("dqf"
  ("\"" "s2" (pop 1))
  ("\\\\\\\\|\\\\\"|\\\\\\n" "se")
  ("" #f (include "fstrings-double")))
 ("dqs"
  ("\"" "s2" (pop 1))
  ("\\\\\\\\|\\\\\"|\\\\\\n" "se")
  ("" #f (include "strings-double")))
 ("expr"
  ("(f)(\"\"\")" (groups "sa" "s2") (combined "fstringescape" "tdqf"))
  ("(f)(''')" (groups "sa" "s1") (combined "fstringescape" "tsqf"))
  ("(f)(\")" (groups "sa" "s2") (combined "fstringescape" "dqf"))
  ("(f)(')" (groups "sa" "s1") (combined "fstringescape" "sqf"))
  ("(s)(\"\"\")" (groups "sa" "s2") (combined "stringescape" "tdqf"))
  ("(s)(''')" (groups "sa" "s1") (combined "stringescape" "tsqf"))
  ("(s)(\")" (groups "sa" "s2") (combined "stringescape" "dqf"))
  ("(s)(')" (groups "sa" "s1") (combined "stringescape" "sqf"))
  ("(?i)(r)(\"\"\")" (groups "sa" "s2") (push "tdqs"))
  ("(?i)(r)(''')" (groups "sa" "s1") (push "tsqs"))
  ("(?i)(r)(\")" (groups "sa" "s2") (push "dqs"))
  ("(?i)(r)(')" (groups "sa" "s1") (push "sqs"))
  ("\"\"\"" "s2" (combined "stringescape" "tdqs"))
  ("'''" "s1" (combined "stringescape" "tsqs"))
  ("\"" "s2" (combined "stringescape" "dqs"))
  ("'" "s1" (combined "stringescape" "sqs"))
  ("@\\d{4}-\\d{2}-\\d{2}T\\d{2}(:\\d{2})?(:\\d{2})?(\\.\\d{1,6})?(Z|[+-]\\d{1,2}(:\\d{1,2})?)?" "ld")
  ("@\\d{4}-\\d{2}-\\d{2}" "ld")
  ("@\\d{2}(:\\d{2})?(:\\d{2})?(\\.\\d{1,6})?(Z|[+-]\\d{1,2}(:\\d{1,2})?)?" "ld")
  ("[^\\S\\n]+" "")
  ("" #f (include "numbers"))
  ("->|=>|==|!=|>=|<=|~=|&&|\\|\\||\\?\\?|\\/\\/" "o")
  ("[-~+/*%=<>&^|.@]" "o")
  ("[]{}:(),;[]" "p")
  ("" #f (include "functions"))
  ("[A-Za-z_][a-zA-Z0-9_]*" "nv"))
 ("expr-inside-fstring"
  ("[{([]" "p" (push "expr-inside-fstring-inner"))
  ("(=\\s*)?\\}" "si" (pop 1))
  ("(=\\s*)?:" "si" (pop 1))
  ("\\s+" "w")
  ("" #f (include "expr")))
 ("expr-inside-fstring-inner"
  ("[{([]" "p" (push "expr-inside-fstring-inner"))
  ("[])}]" "p" (pop 1))
  ("\\s+" "w")
  ("" #f (include "expr")))
 ("fstringescape"
  ("" #f (include "stringescape")))
 ("fstrings-double"
  ("\\}" "si")
  ("\\{" "si" (push "expr-inside-fstring"))
  ("[^\\\\\\'\"{}\\n]+" "s2")
  ("[\\'\"\\\\]" "s2"))
 ("fstrings-single"
  ("\\}" "si")
  ("\\{" "si" (push "expr-inside-fstring"))
  ("[^\\\\\\'\"{}\\n]+" "s1")
  ("[\\'\"\\\\]" "s1"))
 ("functions"
  ("(min|max|sum|average|stddev|every|any|concat_array|count|lag|lead|first|last|rank|rank_dense|row_number|round|as|in|tuple_every|tuple_map|tuple_zip|_eq|_is_null|from_text|lower|upper|read_parquet|read_csv)\\b" "nf"))
 ("imports"
  ("\\w+(\\.\\w+)*" "nc" (pop 1)))
 ("keywords"
  ("(into|case|type|module|internal)\\b" "k")
  ("(true|false|null)\\b" "kc"))
 ("numbers"
  ("(\\d(?:_?\\d)*\\.(?:\\d(?:_?\\d)*)?|(?:\\d(?:_?\\d)*)?\\.\\d(?:_?\\d)*)([eE][+-]?\\d(?:_?\\d)*)?" "mf")
  ("\\d(?:_?\\d)*[eE][+-]?\\d(?:_?\\d)*j?" "mf")
  ("0[oO](?:_?[0-7])+" "mo")
  ("0[bB](?:_?[01])+" "mb")
  ("0[xX](?:_?[a-fA-F0-9])+" "mh")
  ("\\d(?:_?\\d)*" "mi"))
 ("root"
  ("#!.*" "sd")
  ("#.*" "c1")
  ("\\s+" "w")
  ("^(\\s*)(module)(\\s*)" (groups "w" "kn" "w") (push "imports"))
  ("(bool|int|int8|int16|int32|int64|int128|float|text|set)\\b" "kt")
  ("^prql " "kr")
  ("let" "kd")
  ("" #f (include "keywords"))
  ("" #f (include "expr"))
  ("^[A-Za-z_][a-zA-Z0-9_]*" "k"))
 ("sqf"
  ("'" "s1" (pop 1))
  ("\\\\\\\\|\\\\'|\\\\\\n" "se")
  ("" #f (include "fstrings-single")))
 ("sqs"
  ("'" "s1" (pop 1))
  ("\\\\\\\\|\\\\'|\\\\\\n" "se")
  ("" #f (include "strings-single")))
 ("stringescape"
  ("\\\\(N\\{.*?\\}|u\\{[a-fA-F0-9]{1,6}\\})" "se")
  ("" #f (include "bytesescape")))
 ("strings-double"
  ("\\{((\\w+)((\\.\\w+)|(\\[[^\\]]+\\]))*)?(\\:(.?[<>=\\^])?[-+ ]?#?0?(\\d+)?,?(\\.\\d+)?[E-GXb-gnosx%]?)?\\}" "si")
  ("[^\\\\\\'\"%{\\n]+" "s2")
  ("[\\'\"\\\\]" "s2")
  ("%|(\\{{1,2})" "s2"))
 ("strings-single"
  ("\\{((\\w+)((\\.\\w+)|(\\[[^\\]]+\\]))*)?(\\:(.?[<>=\\^])?[-+ ]?#?0?(\\d+)?,?(\\.\\d+)?[E-GXb-gnosx%]?)?\\}" "si")
  ("[^\\\\\\'\"%{\\n]+" "s1")
  ("[\\'\"\\\\]" "s1")
  ("%|(\\{{1,2})" "s1"))
 ("tdqf"
  ("\"\"\"" "s2" (pop 1))
  ("" #f (include "fstrings-double"))
  ("\\n" "s2"))
 ("tdqs"
  ("\"\"\"" "s2" (pop 1))
  ("" #f (include "strings-double"))
  ("\\n" "s2"))
 ("tsqf"
  ("'''" "s1" (pop 1))
  ("" #f (include "fstrings-single"))
  ("\\n" "s1"))
 ("tsqs"
  ("'''" "s1" (pop 1))
  ("" #f (include "strings-single"))
  ("\\n" "s1")))
