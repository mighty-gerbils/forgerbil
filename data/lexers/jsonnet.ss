;; Jsonnet, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("_comments"
  ("(//|#).*\\n" "c1")
  ("/\\*\\*([^/]|/(?!\\*))*\\*/" "sd")
  ("/\\*([^/]|/(?!\\*))*\\*/" "c"))
 ("array"
  ("," "p")
  ("\\]" "p" (pop 1))
  ("" #f (include "root")))
 ("assert"
  (":" "p")
  (";" "p" (pop 1))
  ("" #f (include "root")))
 ("double_field_name"
  ("([^\"\\\\]|\\\\.)*\"" "nv" (push "field_separator")))
 ("doublestring"
  ("[^\"\\\\]" "s")
  ("\\\\." "se")
  ("\"" "s" (pop 1)))
 ("field_name"
  ("[^\\W\\d]\\w*(?=\\()" "nf" (push "field_separator" "function_params"))
  ("[^\\W\\d]\\w*" "nv" (push "field_separator")))
 ("field_name_expr"
  ("\\]" "o" (push "field_separator"))
  ("" #f (include "root")))
 ("field_separator"
  ("\\s+" "w")
  ("\\+?::?:?" "p" (push "#pop" "#pop" "field_value"))
  ("" #f (include "_comments")))
 ("field_value"
  ("," "p" (pop 1))
  ("\\}" "p" (pop 2))
  ("" #f (include "root")))
 ("function_args"
  ("\\(" "p")
  ("\\)" "p" (pop 1))
  ("," "p")
  ("\\s+" "w")
  ("" #f (include "root")))
 ("function_param_default"
  ("(?=[,\\)])" "w" (pop 1))
  ("" #f (include "root")))
 ("function_params"
  ("[^\\W\\d]\\w*" "nv")
  ("\\(" "p")
  ("\\)" "p" (pop 1))
  ("," "p")
  ("\\s+" "w")
  ("=" "o" (push "function_param_default")))
 ("local_name"
  ("[^\\W\\d]\\w*(?=\\()" "nf" (push "function_params"))
  ("[^\\W\\d]\\w*" "nv")
  ("\\s+" "w")
  ("(?==)" "w" (push "#pop" "local_value")))
 ("local_value"
  ("=" "o")
  (";" "p" (pop 1))
  ("" #f (include "root")))
 ("object"
  ("\\s+" "w")
  ("local\\b" "k" (push "object_local_name"))
  ("assert\\b" "k" (push "object_assert"))
  ("\\[" "o" (push "field_name_expr"))
  ("(?=[^\\W\\d]\\w*)" "" (push "field_name"))
  ("\\}" "p" (pop 1))
  ("\"" "nv" (push "double_field_name"))
  ("'" "nv" (push "single_field_name"))
  ("" #f (include "_comments")))
 ("object_assert"
  (":" "p")
  ("," "p" (pop 1))
  ("" #f (include "root")))
 ("object_local_name"
  ("[^\\W\\d]\\w*" "nv" (push "#pop" "object_local_value"))
  ("\\s+" "w"))
 ("object_local_value"
  ("=" "o")
  ("," "p" (pop 1))
  ("\\}" "p" (pop 2))
  ("" #f (include "root")))
 ("root"
  ("" #f (include "_comments"))
  ("@'.*'" "s")
  ("@\".*\"" "s")
  ("'" "s" (push "singlestring"))
  ("\"" "s" (push "doublestring"))
  ("\\|\\|\\|(.|\\n)*\\|\\|\\|" "s")
  ("[+-]?[0-9]+(.[0-9])?" "mf")
  ("[!$~+\\-&|^=<>*/%]" "o")
  ("\\{" "p" (push "object"))
  ("\\[" "p" (push "array"))
  ("local\\b" "k" (push "local_name"))
  ("assert\\b" "k" (push "assert"))
  ("(assert|else|error|false|for|if|import|importstr|in|null|tailstrict|then|self|super|true)\\b" "k")
  ("\\s+" "w")
  ("function(?=\\()" "k" (push "function_params"))
  ("std\\.[^\\W\\d]\\w*(?=\\()" "nb" (push "function_args"))
  ("[^\\W\\d]\\w*(?=\\()" "nf" (push "function_args"))
  ("[^\\W\\d]\\w*" "nv")
  ("[\\.()]" "p"))
 ("single_field_name"
  ("([^'\\\\]|\\\\.)*'" "nv" (push "field_separator")))
 ("singlestring"
  ("[^'\\\\]" "s")
  ("\\\\." "se")
  ("'" "s" (pop 1))))
