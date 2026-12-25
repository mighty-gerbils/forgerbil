;; Nix, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("builtins"
  ("throw(?![a-zA-Z0-9_'-])" "ne")
  ("(dependencyClosure|fetchTarball|filterSource|currentTime|removeAttrs|baseNameOf|derivation|toString|builtins|getAttr|hasAttr|getEnv|isNull|abort|dirOf|toXML|map)(?![a-zA-Z0-9_'-])" "nb"))
 ("comment"
  ("\\*/" "cm" (pop 1))
  (".|\\n" "cm"))
 ("float"
  ("-?(([1-9][0-9]*\\.[0-9]*)|(0?\\.[0-9]+))([Ee][+-]?[0-9]+)?(?![a-zA-Z0-9_'-])" "mf"))
 ("id"
  ("[a-zA-Z_][a-zA-Z0-9_'-]*" "n"))
 ("int"
  ("-?[0-9]+(?![a-zA-Z0-9_'-])" "mi"))
 ("interpol"
  ("}" "si" (pop 1))
  ("" #f (include "root")))
 ("istring"
  ("''\\$" "se")
  ("'''" "se")
  ("''\\\\." "se")
  ("''" "s1" (pop 1))
  ("\\${" "si" (push "interpol"))
  ("\\$." "s1")
  (".|\\n" "s1"))
 ("keywords"
  ("import(?![a-zA-Z0-9_'-])" "kn")
  ("(inherit|assert|with|then|else|rec|if)(?![a-zA-Z0-9_'-])" "k"))
 ("list"
  ("\\]" "p" (pop 1))
  ("" #f (include "root")))
 ("literals"
  ("(false|true|null)(?![a-zA-Z0-9_'-])" "no")
  ("" #f (include "uri"))
  ("" #f (include "path"))
  ("" #f (include "int"))
  ("" #f (include "float")))
 ("operators"
  (" [/-] " "o")
  ("(\\.)(\\${)" (groups "o" "si") (push "interpol"))
  ("(\\?)(\\s*)(\\${)" (groups "o" "" "si") (push "interpol"))
  ("(&&|>=|<=|\\+\\+|->|!=|=|\\|\\||//|==|@|!|\\+|\\?|<|\\.|>|\\*)" "o")
  ("[;:]" "p"))
 ("paren"
  ("\\)" "p" (pop 1))
  ("" #f (include "root")))
 ("path"
  ("[a-zA-Z0-9._+-]*(/[a-zA-Z0-9._+-]+)+" "sr")
  ("~(/[a-zA-Z0-9._+-]+)+/?" "sr")
  ("<[a-zA-Z0-9._+-]+(/[a-zA-Z0-9._+-]+)*>" "sr"))
 ("qstring"
  ("\"" "s2" (pop 1))
  ("\\${" "si" (push "interpol"))
  ("\\\\." "se")
  (".|\\n" "s2"))
 ("root"
  ("" #f (include "keywords"))
  ("" #f (include "builtins"))
  ("" #f (include "literals"))
  ("" #f (include "operators"))
  ("#.*$" "c1")
  ("/\\*" "cm" (push "comment"))
  ("\\(" "p" (push "paren"))
  ("\\[" "p" (push "list"))
  ("\"" "s2" (push "qstring"))
  ("''" "s1" (push "istring"))
  ("{" "p" (push "scope"))
  ("let(?![a-zA-Z0-9_'-])" "k" (push "scope"))
  ("" #f (include "id"))
  ("" #f (include "space")))
 ("scope"
  ("}:" "p" (pop 1))
  ("}" "p" (pop 1))
  ("in(?![a-zA-Z0-9_'-])" "k" (pop 1))
  ("\\${" "si" (push "interpol"))
  ("" #f (include "root"))
  ("(=|\\?|,)" "o"))
 ("space"
  ("[ \\t\\r\\n]+" ""))
 ("uri"
  ("[a-zA-Z][a-zA-Z0-9+.-]*:[a-zA-Z0-9%/?:@&=+$,_.!~*'-]+" "sd")))
