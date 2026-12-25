;; Thrift, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("class"
  ("[a-zA-Z_]\\w*" "nc" (pop 1))
  ("" #f (pop 1)))
 ("comments"
  ("#.*$" "c")
  ("//.*?\\n" "c")
  ("/\\*[\\w\\W]*?\\*/" "cm"))
 ("dqs"
  ("\"" "s2" (pop 1))
  ("[^\\\\\"\\n]+" "s2"))
 ("keywords"
  ("(async|oneway|extends|throws|required|optional)\\b" "k")
  ("(true|false)\\b" "kc")
  ("(const|typedef)\\b" "kd")
  ("(smalltalk_category|smalltalk_prefix|delphi_namespace|csharp_namespace|ruby_namespace|xsd_namespace|cpp_namespace|php_namespace|xsd_nillable|xsd_optional|java_package|cocoa_prefix|perl_package|cpp_include|py_module|xsd_attrs|cpp_type|xsd_all|include)\\b" "kn")
  ("(double|binary|string|slist|senum|bool|void|byte|list|i64|map|set|i32|i16)\\b" "kt")
  ("\\b(__NAMESPACE__|synchronized|__FUNCTION__|__METHOD__|endforeach|implements|enddeclare|instanceof|transient|endswitch|protected|interface|__CLASS__|continue|__FILE__|abstract|function|endwhile|unsigned|register|volatile|__LINE__|declare|foreach|default|__DIR__|private|finally|dynamic|virtual|lambda|elseif|inline|switch|unless|endfor|delete|import|return|module|ensure|native|rescue|assert|sizeof|static|global|except|public|float|BEGIN|super|endif|yield|elsif|throw|clone|class|catch|until|break|retry|begin|raise|alias|while|print|undef|exec|with|when|case|redo|args|elif|this|then|self|goto|else|pass|next|var|for|xor|END|not|try|del|and|def|new|use|nil|end|if|do|is|or|in|as)\\b" "kr"))
 ("namespace"
  ("[a-z*](\\.\\w|\\w)*" "nn" (pop 1))
  ("" #f (pop 1)))
 ("numbers"
  ("[+-]?(\\d+\\.\\d+([eE][+-]?\\d+)?|\\.?\\d+[eE][+-]?\\d+)" "mf")
  ("[+-]?0x[0-9A-Fa-f]+" "mh")
  ("[+-]?[0-9]+" "mi"))
 ("root"
  ("" #f (include "whitespace"))
  ("" #f (include "comments"))
  ("\"" "s2" (combined "stringescape" "dqs"))
  ("\\'" "s1" (combined "stringescape" "sqs"))
  ("(namespace)(\\s+)" (groups "kn" "w") (push "namespace"))
  ("(enum|union|struct|service|exception)(\\s+)" (groups "kd" "w") (push "class"))
  ("((?:(?:[^\\W\\d]|\\$)[\\w.\\[\\]$<>]*\\s+)+?)((?:[^\\W\\d]|\\$)[\\w$]*)(\\s*)(\\()" (groups (self "root") "nf" "" "o"))
  ("" #f (include "keywords"))
  ("" #f (include "numbers"))
  ("[&=]" "o")
  ("[:;,{}()<>\\[\\]]" "p")
  ("[a-zA-Z_](\\.\\w|\\w)*" "n"))
 ("sqs"
  ("'" "s1" (pop 1))
  ("[^\\\\\\'\\n]+" "s1"))
 ("stringescape"
  ("\\\\([\\\\nrt\"\\'])" "se"))
 ("whitespace"
  ("\\n" "w")
  ("\\s+" "w")))
