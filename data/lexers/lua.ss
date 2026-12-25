;; Lua, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("base"
  ("" #f (include "ws"))
  ("(?i)0x[\\da-f]*(\\.[\\da-f]*)?(p[+-]?\\d+)?" "mh")
  ("(?i)(\\d*\\.\\d+|\\d+\\.\\d*)(e[+-]?\\d+)?" "mf")
  ("(?i)\\d+e[+-]?\\d+" "mf")
  ("\\d+" "mi")
  ("(?s)\\[(=*)\\[.*?\\]\\1\\]" "s")
  ("::" "p" (push "label"))
  ("\\.{3}" "p")
  ("[=<>|~&+\\-*/%#^]+|\\.\\." "o")
  ("[\\[\\]{}().,:;]" "p")
  ("(and|or|not)\\b" "ow")
  ("(break|do|else|elseif|end|for|if|in|repeat|return|then|until|while)\\b" "kr")
  ("goto\\b" "kr" (push "goto"))
  ("(local)\\b" "kd")
  ("(true|false|nil)\\b" "kc")
  ("(function)\\b" "kr" (push "funcname"))
  ("[A-Za-z_]\\w*(\\.[A-Za-z_]\\w*)?" "n")
  ("'" "s1" (combined "stringescape" "sqs"))
  ("\"" "s2" (combined "stringescape" "dqs")))
 ("dqs"
  ("\"" "s2" (pop 1))
  ("[^\\\\\"]+" "s2"))
 ("funcname"
  ("" #f (include "ws"))
  ("[.:]" "p")
  ("(?:[^\\W\\d]\\w*)(?=(?:(?:--\\[(=*)\\[[\\w\\W]*?\\](\\2)\\])|(?:--.*$)|(?:\\s+))*[.:])" "nc")
  ("(?:[^\\W\\d]\\w*)" "nf" (pop 1))
  ("\\(" "p" (pop 1)))
 ("goto"
  ("" #f (include "ws"))
  ("(?:[^\\W\\d]\\w*)" "nl" (pop 1)))
 ("label"
  ("" #f (include "ws"))
  ("::" "p" (pop 1))
  ("(?:[^\\W\\d]\\w*)" "nl"))
 ("root"
  ("#!.*" "cp")
  ("" #f (push "base")))
 ("sqs"
  ("'" "s1" (pop 1))
  ("[^\\\\']+" "s1"))
 ("stringescape"
  ("\\\\([abfnrtv\\\\\"\\']|[\\r\\n]{1,2}|z\\s*|x[0-9a-fA-F]{2}|\\d{1,3}|u\\{[0-9a-fA-F]+\\})" "se"))
 ("ws"
  ("(?:--\\[(=*)\\[[\\w\\W]*?\\](\\1)\\])" "cm")
  ("(?:--.*$)" "c1")
  ("(?:\\s+)" "")))
