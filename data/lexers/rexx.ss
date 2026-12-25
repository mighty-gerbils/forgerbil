;; Rexx, from Chroma (MIT, Alec Thomas and others)
(rules "i" #f
 ("comment"
  ("[^*]+" "cm")
  ("\\*/" "cm" (pop 1))
  ("\\*" "cm"))
 ("function"
  ("(sourceline|wordlength|errortext|translate|wordindex|condition|datatype|subword|lineout|lastpos|delword|address|charout|wordpos|compare|overlay|reverse|symbol|stream|charin|center|delstr|verify|digits|abbrev|bitxor|format|random|insert|bitand|queued|length|linein|substr|copies|xrange|space|words|lines|bitor|trunc|strip|right|value|chars|trace|sign|form|fuzz|word|left|time|date|c2d|d2c|d2x|c2x|pos|b2x|arg|abs|min|x2b|x2c|x2d|max)(\\s*)(\\()" (groups "nb" "w" "o")))
 ("keyword"
  ("(address|arg|by|call|do|drop|else|end|exit|for|forever|if|interpret|iterate|leave|nop|numeric|off|on|options|parse|pull|push|queue|return|say|select|signal|to|then|trace|until|while)\\b" "kr"))
 ("operator"
  ("(-|//|/|\\(|\\)|\\*\\*|\\*|\\\\<<|\\\\<|\\\\==|\\\\=|\\\\>>|\\\\>|\\\\|\\|\\||\\||&&|&|%|\\+|<<=|<<|<=|<>|<|==|=|><|>=|>>=|>>|>|\xac;<<|\xac;<|\xac;==|\xac;=|\xac;>>|\xac;>|\xac;|\\.|,)" "o"))
 ("root"
  ("\\s" "w")
  ("/\\*" "cm" (push "comment"))
  ("\"" "s" (push "string_double"))
  ("'" "s" (push "string_single"))
  ("[0-9]+(\\.[0-9]+)?(e[+-]?[0-9])?" "m")
  ("([a-z_]\\w*)(\\s*)(:)(\\s*)(procedure)\\b" (groups "nf" "w" "o" "w" "kd"))
  ("([a-z_]\\w*)(\\s*)(:)" (groups "nl" "w" "o"))
  ("" #f (include "function"))
  ("" #f (include "keyword"))
  ("" #f (include "operator"))
  ("[a-z_]\\w*" ""))
 ("string_double"
  ("[^\"\\n]+" "s")
  ("\"\"" "s")
  ("\"" "s" (pop 1))
  ("\\n" "" (pop 1)))
 ("string_single"
  ("[^\\'\\n]" "s")
  ("\\'\\'" "s")
  ("\\'" "s" (pop 1))
  ("\\n" "" (pop 1))))
