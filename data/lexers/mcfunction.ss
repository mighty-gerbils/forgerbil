;; MCFunction, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("comments"
  ("^\\s*(#[>!])" "cm" (push "comments.block" "comments.block.emphasized"))
  ("#.*$" "c1"))
 ("comments.block"
  ("^\\s*#[>!]" "cm" (push "comments.block.emphasized"))
  ("^\\s*#" "cm" (push "comments.block.normal"))
  ("" #f (pop 1)))
 ("comments.block.emphasized"
  ("" #f (include "comments.block.special"))
  ("\\S+" "sd")
  ("\\n" "" (pop 1))
  ("" #f (include "whitespace")))
 ("comments.block.normal"
  ("" #f (include "comments.block.special"))
  ("\\S+" "cm")
  ("\\n" "" (pop 1))
  ("" #f (include "whitespace")))
 ("comments.block.special"
  ("@\\S+" "nd")
  ("" #f (include "resource-name"))
  ("[#%$][\\w.#%$]+" "vm"))
 ("literals"
  ("\\.\\." "l")
  ("(true|false)" "kp")
  ("[A-Za-z_]+" "vc")
  ("[0-7]b" "m")
  ("[+-]?\\d*\\.?\\d+([eE]?[+-]?\\d+)?[df]?\\b" "mf")
  ("[+-]?\\d+\\b" "mi")
  ("\"" "s2" (push "literals.string-double"))
  ("'" "s1" (push "literals.string-single")))
 ("literals.string-double"
  ("\\\\." "se")
  ("[^\\\\\"\\n]+" "s2")
  ("\"" "s2" (pop 1)))
 ("literals.string-single"
  ("\\\\." "se")
  ("[^\\\\'\\n]+" "s1")
  ("'" "s1" (pop 1)))
 ("names"
  ("^(\\s*)([a-z_]+)" (groups "w" "nb"))
  ("(?<=run)\\s+[a-z_]+" "nb")
  ("\\b[0-9a-fA-F]+(?:-[0-9a-fA-F]+){4}\\b" "nv")
  ("" #f (include "resource-name"))
  ("[A-Za-z_][\\w.#%$]+" "kc")
  ("[#%$][\\w.#%$]+" "vm"))
 ("operators"
  ("[\\-~%^?!+*<>\\\\/|&=.]" "o"))
 ("property"
  ("\\{" "p" (push "property.curly" "property.key"))
  ("\\[" "p" (push "property.square" "property.key")))
 ("property.curly"
  ("" #f (include "whitespace"))
  ("" #f (include "property"))
  ("\\}" "p" (pop 1)))
 ("property.delimiter"
  ("" #f (include "whitespace"))
  ("[:=]!?" "p" (push "property.value"))
  ("," "p")
  ("" #f (pop 1)))
 ("property.key"
  ("" #f (include "whitespace"))
  ("#?[a-z_][a-z_\\.\\-]*\\:[a-z0-9_\\.\\-/]+(?=\\s*\\=)" "na" (push "property.delimiter"))
  ("#?[a-z_][a-z0-9_\\.\\-/]+" "na" (push "property.delimiter"))
  ("[A-Za-z_\\-\\+]+" "na" (push "property.delimiter"))
  ("\"" "na" (push "property.delimiter"))
  ("'" "na" (push "property.delimiter"))
  ("-?\\d+" "mi" (push "property.delimiter"))
  ("" #f (pop 1)))
 ("property.key.string-double"
  ("\\\\." "se")
  ("[^\\\\\"\\n]+" "na")
  ("\"" "na" (pop 1)))
 ("property.key.string-single"
  ("\\\\." "se")
  ("[^\\\\'\\n]+" "na")
  ("'" "na" (pop 1)))
 ("property.square"
  ("" #f (include "whitespace"))
  ("" #f (include "property"))
  ("\\]" "p" (pop 1))
  ("," "p"))
 ("property.value"
  ("" #f (include "whitespace"))
  ("#?[a-z_][a-z_\\.\\-]*\\:[a-z0-9_\\.\\-/]+" "nt")
  ("#?[a-z_][a-z0-9_\\.\\-/]+" "nt")
  ("" #f (include "literals"))
  ("" #f (include "property"))
  ("" #f (pop 1)))
 ("resource-name"
  ("#?[a-z_][a-z_.-]*:[a-z0-9_./-]+" "nf")
  ("#?[a-z0-9_\\.\\-]+\\/[a-z0-9_\\.\\-\\/]+" "nf"))
 ("root"
  ("" #f (include "names"))
  ("" #f (include "comments"))
  ("" #f (include "literals"))
  ("" #f (include "whitespace"))
  ("" #f (include "property"))
  ("" #f (include "operators"))
  ("" #f (include "selectors")))
 ("selectors"
  ("@[a-z]" "nv"))
 ("whitespace"
  ("\\s+" "w")))
