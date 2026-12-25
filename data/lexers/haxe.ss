;; Haxe, from Chroma (MIT, Alec Thomas and others)
(rules "ms" #f
 ("abstract"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "abstract-body") (push "abstract-relation") (push "abstract-opaque") (push "type-param-constraint") (push "type-name")))
 ("abstract-body"
  ("" #f (include "spaces"))
  ("\\{" "p" (push "#pop" "class-body")))
 ("abstract-opaque"
  ("" #f (include "spaces"))
  ("\\(" "p" (push "#pop" "parenthesis-close" "type"))
  ("" #f (pop 1)))
 ("abstract-relation"
  ("" #f (include "spaces"))
  ("(?:to|from)" "kd" (push "type"))
  ("," "p")
  ("" #f (pop 1)))
 ("array-access"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "array-access-close") (push "expr")))
 ("array-access-close"
  ("" #f (include "spaces"))
  ("\\]" "p" (pop 1)))
 ("array-decl"
  ("" #f (include "spaces"))
  ("\\]" "p" (pop 1))
  ("" #f (pop 1) (push "array-decl-sep") (push "expr")))
 ("array-decl-sep"
  ("" #f (include "spaces"))
  ("\\]" "p" (pop 1))
  ("," "p" (push "#pop" "array-decl")))
 ("assign"
  ("" #f (include "spaces"))
  ("=" "o" (push "#pop" "expr"))
  ("" #f (pop 1)))
 ("block"
  ("" #f (include "spaces"))
  ("\\}" "p" (pop 1))
  ("" #f (push "expr-statement")))
 ("bracket"
  ("" #f (include "spaces"))
  ("(?!(?:\\$\\s*[a-z]\\b|\\$(?!(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+))))(?!(?:function|class|static|var|if|else|while|do|for|break|return|continue|extends|implements|import|switch|case|default|public|private|try|untyped|catch|new|this|throw|extern|enum|in|interface|cast|override|dynamic|typedef|package|inline|using|null|true|false|abstract)\\b)(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "n" (push "#pop" "bracket-check"))
  ("'" "s1" (push "#pop" "bracket-check" "string-single"))
  ("\"" "s2" (push "#pop" "bracket-check" "string-double"))
  ("" #f (pop 1) (push "block")))
 ("bracket-check"
  ("" #f (include "spaces"))
  (":" "p" (push "#pop" "object-sep" "expr"))
  ("" #f (pop 1) (push "block") (push "optional-semicolon") (push "expr-chain")))
 ("bracket-close"
  ("" #f (include "spaces"))
  ("\\}" "p" (pop 1)))
 ("bracket-open"
  ("" #f (include "spaces"))
  ("\\{" "p" (pop 1)))
 ("call"
  ("" #f (include "spaces"))
  ("\\)" "p" (pop 1))
  ("" #f (pop 1) (push "call-sep") (push "expr")))
 ("call-sep"
  ("" #f (include "spaces"))
  ("\\)" "p" (pop 1))
  ("," "p" (push "#pop" "call")))
 ("case"
  ("" #f (include "spaces"))
  (":" "p" (pop 1))
  ("" #f (pop 1) (push "case-sep") (push "case-guard") (push "expr")))
 ("case-block"
  ("" #f (include "spaces"))
  ("(?!(?:case|default)\\b|\\})" "k" (push "expr-statement"))
  ("" #f (pop 1)))
 ("case-guard"
  ("" #f (include "spaces"))
  ("(?:if)\\b" "k" (push "#pop" "parenthesis" "parenthesis-open"))
  ("" #f (pop 1)))
 ("case-sep"
  ("" #f (include "spaces"))
  (":" "p" (pop 1))
  ("," "p" (push "#pop" "case")))
 ("cast"
  ("" #f (include "spaces"))
  ("\\(" "p" (push "#pop" "parenthesis-close" "cast-type" "expr"))
  ("" #f (pop 1) (push "expr")))
 ("cast-type"
  ("" #f (include "spaces"))
  ("," "p" (push "#pop" "type"))
  ("" #f (pop 1)))
 ("catch"
  ("" #f (include "spaces"))
  ("(?:catch)\\b" "k" (push "expr" "function-param" "parenthesis-open"))
  ("" #f (pop 1)))
 ("class"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "class-body") (push "bracket-open") (push "extends") (push "type-param-constraint") (push "type-name")))
 ("class-body"
  ("" #f (include "spaces"))
  ("" #f (include "meta"))
  ("\\}" "p" (pop 1))
  ("(?:static|public|private|override|dynamic|inline|macro)\\b" "kd")
  ("" #f (push "class-member")))
 ("class-member"
  ("" #f (include "spaces"))
  ("(var)\\b" "kd" (push "#pop" "optional-semicolon" "var"))
  ("(function)\\b" "kd" (push "#pop" "optional-semicolon" "class-method")))
 ("class-method"
  ("" #f (include "spaces"))
  ("(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "nf" (push "#pop" "optional-expr" "flag" "function-param" "parenthesis-open" "type-param-constraint")))
 ("colon"
  ("" #f (include "spaces"))
  (":" "p" (pop 1)))
 ("comma"
  ("" #f (include "spaces"))
  ("," "p" (pop 1)))
 ("do"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "do-while") (push "expr")))
 ("do-while"
  ("" #f (include "spaces"))
  ("(?:while)\\b" "k" (push "#pop" "parenthesis" "parenthesis-open")))
 ("dollar"
  ("" #f (include "spaces"))
  ("\\{" "p" (push "#pop" "expr-chain" "bracket-close" "expr"))
  ("" #f (pop 1) (push "expr-chain")))
 ("else"
  ("" #f (include "spaces"))
  ("(?:else)\\b" "k" (push "#pop" "expr"))
  ("" #f (pop 1)))
 ("enum"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "enum-body") (push "bracket-open") (push "type-param-constraint") (push "type-name")))
 ("enum-body"
  ("" #f (include "spaces"))
  ("" #f (include "meta"))
  ("\\}" "p" (pop 1))
  ("(?!(?:function|class|static|var|if|else|while|do|for|break|return|continue|extends|implements|import|switch|case|default|public|private|try|untyped|catch|new|this|throw|extern|enum|in|interface|cast|override|dynamic|typedef|package|inline|using|null|true|false|abstract)\\b)(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "n" (push "enum-member" "type-param-constraint")))
 ("enum-member"
  ("" #f (include "spaces"))
  ("\\(" "p" (push "#pop" "semicolon" "flag" "function-param"))
  ("" #f (pop 1) (push "semicolon") (push "flag")))
 ("expr"
  ("" #f (include "spaces"))
  ("@" "nd" (push "#pop" "optional-expr" "meta-body" "meta-ident" "meta-colon"))
  ("(?:\\+\\+|\\-\\-|~(?!/)|!|\\-)" "o")
  ("\\(" "p" (push "#pop" "expr-chain" "parenthesis"))
  ("(?:static|public|private|override|dynamic|inline)\\b" "kd")
  ("(?:function)\\b" "kd" (push "#pop" "expr-chain" "function-local"))
  ("\\{" "p" (push "#pop" "expr-chain" "bracket"))
  ("(?:true|false|null)\\b" "kc" (push "#pop" "expr-chain"))
  ("(?:this)\\b" "k" (push "#pop" "expr-chain"))
  ("(?:cast)\\b" "k" (push "#pop" "expr-chain" "cast"))
  ("(?:try)\\b" "k" (push "#pop" "catch" "expr"))
  ("(?:var)\\b" "kd" (push "#pop" "var"))
  ("(?:new)\\b" "k" (push "#pop" "expr-chain" "new"))
  ("(?:switch)\\b" "k" (push "#pop" "switch"))
  ("(?:if)\\b" "k" (push "#pop" "if"))
  ("(?:do)\\b" "k" (push "#pop" "do"))
  ("(?:while)\\b" "k" (push "#pop" "while"))
  ("(?:for)\\b" "k" (push "#pop" "for"))
  ("(?:untyped|throw)\\b" "k")
  ("(?:return)\\b" "k" (push "#pop" "optional-expr"))
  ("(?:macro)\\b" "k" (push "#pop" "macro"))
  ("(?:continue|break)\\b" "k" (pop 1))
  ("(?:\\$\\s*[a-z]\\b|\\$(?!(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)))" "n" (push "#pop" "dollar"))
  ("(?!(?:function|class|static|var|if|else|while|do|for|break|return|continue|extends|implements|import|switch|case|default|public|private|try|untyped|catch|new|this|throw|extern|enum|in|interface|cast|override|dynamic|typedef|package|inline|using|null|true|false|abstract)\\b)(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "n" (push "#pop" "expr-chain"))
  ("\\.[0-9]+" "mf" (push "#pop" "expr-chain"))
  ("[0-9]+[eE][+\\-]?[0-9]+" "mf" (push "#pop" "expr-chain"))
  ("[0-9]+\\.[0-9]*[eE][+\\-]?[0-9]+" "mf" (push "#pop" "expr-chain"))
  ("[0-9]+\\.[0-9]+" "mf" (push "#pop" "expr-chain"))
  ("[0-9]+\\.(?!(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)|\\.\\.)" "mf" (push "#pop" "expr-chain"))
  ("0x[0-9a-fA-F]+" "mh" (push "#pop" "expr-chain"))
  ("[0-9]+" "mi" (push "#pop" "expr-chain"))
  ("'" "s1" (push "#pop" "expr-chain" "string-single-interpol"))
  ("\"" "s2" (push "#pop" "expr-chain" "string-double"))
  ("~/(\\\\\\\\|\\\\/|[^/\\n])*/[gimsu]*" "sr" (push "#pop" "expr-chain"))
  ("\\[" "p" (push "#pop" "expr-chain" "array-decl")))
 ("expr-chain"
  ("" #f (include "spaces"))
  ("(?:\\+\\+|\\-\\-)" "o")
  ("(?:%=|&=|\\|=|\\^=|\\+=|\\-=|\\*=|/=|<<=|>\\s*>\\s*=|>\\s*>\\s*>\\s*=|==|!=|<=|>\\s*=|&&|\\|\\||<<|>>>|>\\s*>|\\.\\.\\.|<|>|%|&|\\||\\^|\\+|\\*|/|\\-|=>|=)" "o" (push "#pop" "expr"))
  ("(?:in)\\b" "k" (push "#pop" "expr"))
  ("\\?" "o" (push "#pop" "expr" "ternary" "expr"))
  ("(\\.)((?!(?:function|class|static|var|if|else|while|do|for|break|return|continue|extends|implements|import|switch|case|default|public|private|try|untyped|catch|new|this|throw|extern|enum|in|interface|cast|override|dynamic|typedef|package|inline|using|null|true|false|abstract)\\b)(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+))" (groups "p" "n"))
  ("\\[" "p" (push "array-access"))
  ("\\(" "p" (push "call"))
  ("" #f (pop 1)))
 ("expr-statement"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "optional-semicolon") (push "expr")))
 ("extends"
  ("" #f (include "spaces"))
  ("(?:extends|implements)\\b" "kd" (push "type"))
  ("," "p")
  ("" #f (pop 1)))
 ("flag"
  ("" #f (include "spaces"))
  (":" "p" (push "#pop" "type"))
  ("" #f (pop 1)))
 ("for"
  ("" #f (include "spaces"))
  ("\\(" "p" (push "#pop" "expr" "parenthesis")))
 ("function-local"
  ("" #f (include "spaces"))
  ("(?!(?:function|class|static|var|if|else|while|do|for|break|return|continue|extends|implements|import|switch|case|default|public|private|try|untyped|catch|new|this|throw|extern|enum|in|interface|cast|override|dynamic|typedef|package|inline|using|null|true|false|abstract)\\b)(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "nf" (push "#pop" "optional-expr" "flag" "function-param" "parenthesis-open" "type-param-constraint"))
  ("" #f (pop 1) (push "optional-expr") (push "flag") (push "function-param") (push "parenthesis-open") (push "type-param-constraint")))
 ("function-param"
  ("" #f (include "spaces"))
  ("\\)" "p" (pop 1))
  ("\\?" "p")
  ("(?!(?:function|class|static|var|if|else|while|do|for|break|return|continue|extends|implements|import|switch|case|default|public|private|try|untyped|catch|new|this|throw|extern|enum|in|interface|cast|override|dynamic|typedef|package|inline|using|null|true|false|abstract)\\b)(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "n" (push "#pop" "function-param-sep" "assign" "flag")))
 ("function-param-sep"
  ("" #f (include "spaces"))
  ("\\)" "p" (pop 1))
  ("," "p" (push "#pop" "function-param")))
 ("ident"
  ("" #f (include "spaces"))
  ("(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "n" (pop 1)))
 ("ident-or-string"
  ("" #f (include "spaces"))
  ("(?!(?:function|class|static|var|if|else|while|do|for|break|return|continue|extends|implements|import|switch|case|default|public|private|try|untyped|catch|new|this|throw|extern|enum|in|interface|cast|override|dynamic|typedef|package|inline|using|null|true|false|abstract)\\b)(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "n" (pop 1))
  ("'" "s1" (push "#pop" "string-single"))
  ("\"" "s2" (push "#pop" "string-double")))
 ("if"
  ("" #f (include "spaces"))
  ("\\(" "p" (push "#pop" "else" "optional-semicolon" "expr" "parenthesis")))
 ("import"
  ("" #f (include "spaces"))
  ("(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "nn")
  ("\\*" "k")
  ("\\." "p" (push "import-ident"))
  ("in" "kn" (push "ident"))
  ("" #f (pop 1)))
 ("import-ident"
  ("" #f (include "spaces"))
  ("\\*" "k" (pop 1))
  ("(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "nn" (pop 1)))
 ("macro"
  ("" #f (include "spaces"))
  ("" #f (include "meta"))
  (":" "p" (push "#pop" "type"))
  ("(?:extern|private)\\b" "kd")
  ("(?:abstract)\\b" "kd" (push "#pop" "optional-semicolon" "abstract"))
  ("(?:class|interface)\\b" "kd" (push "#pop" "optional-semicolon" "macro-class"))
  ("(?:enum)\\b" "kd" (push "#pop" "optional-semicolon" "enum"))
  ("(?:typedef)\\b" "kd" (push "#pop" "optional-semicolon" "typedef"))
  ("" #f (pop 1) (push "expr")))
 ("macro-class"
  ("\\{" "p" (push "#pop" "class-body"))
  ("" #f (include "class")))
 ("meta"
  ("" #f (include "spaces"))
  ("@" "nd" (push "meta-body" "meta-ident" "meta-colon")))
 ("meta-body"
  ("" #f (include "spaces"))
  ("\\(" "nd" (push "#pop" "meta-call"))
  ("" #f (pop 1)))
 ("meta-call"
  ("" #f (include "spaces"))
  ("\\)" "nd" (pop 1))
  ("" #f (pop 1) (push "meta-call-sep") (push "expr")))
 ("meta-call-sep"
  ("" #f (include "spaces"))
  ("\\)" "nd" (pop 1))
  ("," "p" (push "#pop" "meta-call")))
 ("meta-colon"
  ("" #f (include "spaces"))
  (":" "nd" (pop 1))
  ("" #f (pop 1)))
 ("meta-ident"
  ("" #f (include "spaces"))
  ("(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "nd" (pop 1)))
 ("new"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "call") (push "parenthesis-open") (push "type")))
 ("object"
  ("" #f (include "spaces"))
  ("\\}" "p" (pop 1))
  ("" #f (pop 1) (push "object-sep") (push "expr") (push "colon") (push "ident-or-string")))
 ("object-sep"
  ("" #f (include "spaces"))
  ("\\}" "p" (pop 1))
  ("," "p" (push "#pop" "object")))
 ("optional-expr"
  ("" #f (include "spaces"))
  ("" #f (include "expr"))
  ("" #f (pop 1)))
 ("optional-semicolon"
  ("" #f (include "spaces"))
  (";" "p" (pop 1))
  ("" #f (pop 1)))
 ("package"
  ("" #f (include "spaces"))
  ("(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "nn")
  ("\\." "p" (push "import-ident"))
  ("" #f (pop 1)))
 ("parenthesis"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "parenthesis-close") (push "flag") (push "expr")))
 ("parenthesis-close"
  ("" #f (include "spaces"))
  ("\\)" "p" (pop 1)))
 ("parenthesis-open"
  ("" #f (include "spaces"))
  ("\\(" "p" (pop 1)))
 ("preproc-error"
  ("\\s+" "cp")
  ("'" "s1" (push "#pop" "string-single"))
  ("\"" "s2" (push "#pop" "string-double"))
  ("" #f (pop 1)))
 ("preproc-expr"
  ("\\s+" "cp")
  ("\\!" "cp")
  ("\\(" "cp" (push "#pop" "preproc-parenthesis"))
  ("(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "cp" (pop 1))
  ("\\.[0-9]+" "mf")
  ("[0-9]+[eE][+\\-]?[0-9]+" "mf")
  ("[0-9]+\\.[0-9]*[eE][+\\-]?[0-9]+" "mf")
  ("[0-9]+\\.[0-9]+" "mf")
  ("[0-9]+\\.(?!(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)|\\.\\.)" "mf")
  ("0x[0-9a-fA-F]+" "mh")
  ("[0-9]+" "mi")
  ("'" "s1" (push "#pop" "string-single"))
  ("\"" "s2" (push "#pop" "string-double")))
 ("preproc-expr-chain"
  ("\\s+" "cp")
  ("(?:%=|&=|\\|=|\\^=|\\+=|\\-=|\\*=|/=|<<=|>\\s*>\\s*=|>\\s*>\\s*>\\s*=|==|!=|<=|>\\s*=|&&|\\|\\||<<|>>>|>\\s*>|\\.\\.\\.|<|>|%|&|\\||\\^|\\+|\\*|/|\\-|=>|=)" "cp" (push "#pop" "preproc-expr-in-parenthesis"))
  ("" #f (pop 1)))
 ("preproc-expr-in-parenthesis"
  ("\\s+" "cp")
  ("\\!" "cp")
  ("\\(" "cp" (push "#pop" "preproc-expr-chain" "preproc-parenthesis"))
  ("(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "cp" (push "#pop" "preproc-expr-chain"))
  ("\\.[0-9]+" "mf" (push "#pop" "preproc-expr-chain"))
  ("[0-9]+[eE][+\\-]?[0-9]+" "mf" (push "#pop" "preproc-expr-chain"))
  ("[0-9]+\\.[0-9]*[eE][+\\-]?[0-9]+" "mf" (push "#pop" "preproc-expr-chain"))
  ("[0-9]+\\.[0-9]+" "mf" (push "#pop" "preproc-expr-chain"))
  ("[0-9]+\\.(?!(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)|\\.\\.)" "mf" (push "#pop" "preproc-expr-chain"))
  ("0x[0-9a-fA-F]+" "mh" (push "#pop" "preproc-expr-chain"))
  ("[0-9]+" "mi" (push "#pop" "preproc-expr-chain"))
  ("'" "s1" (push "#pop" "preproc-expr-chain" "string-single"))
  ("\"" "s2" (push "#pop" "preproc-expr-chain" "string-double")))
 ("preproc-parenthesis"
  ("\\s+" "cp")
  ("\\)" "cp" (pop 1))
  ("" #f (push "preproc-expr-in-parenthesis")))
 ("prop-get-set"
  ("" #f (include "spaces"))
  ("\\(" "p" (push "#pop" "parenthesis-close" "prop-get-set-opt" "comma" "prop-get-set-opt"))
  ("" #f (pop 1)))
 ("prop-get-set-opt"
  ("" #f (include "spaces"))
  ("(?:default|null|never|dynamic|get|set)\\b" "k" (pop 1))
  ("(?!(?:function|class|static|var|if|else|while|do|for|break|return|continue|extends|implements|import|switch|case|default|public|private|try|untyped|catch|new|this|throw|extern|enum|in|interface|cast|override|dynamic|typedef|package|inline|using|null|true|false|abstract)\\b)(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "" (pop 1)))
 ("root"
  ("" #f (include "spaces"))
  ("" #f (include "meta"))
  ("(?:package)\\b" "kn" (push "semicolon" "package"))
  ("(?:import)\\b" "kn" (push "semicolon" "import"))
  ("(?:using)\\b" "kn" (push "semicolon" "using"))
  ("(?:extern|private)\\b" "kd")
  ("(?:abstract)\\b" "kd" (push "abstract"))
  ("(?:class|interface)\\b" "kd" (push "class"))
  ("(?:enum)\\b" "kd" (push "enum"))
  ("(?:typedef)\\b" "kd" (push "typedef"))
  ("(?=.)" "" (push "expr-statement")))
 ("semicolon"
  ("" #f (include "spaces"))
  (";" "p" (pop 1)))
 ("spaces"
  ("\\s+" "")
  ("//[^\\n\\r]*" "c1")
  ("/\\*.*?\\*/" "cm")
  ("(#)(if|elseif|else|end|error)\\b" "cp"))
 ("string-double"
  ("\"" "s2" (pop 1))
  ("\\\\." "se")
  ("." "s2"))
 ("string-interpol-close"
  ("\\$(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "si")
  ("\\}" "si" (pop 1)))
 ("string-single"
  ("'" "s1" (pop 1))
  ("\\\\." "se")
  ("." "s1"))
 ("string-single-interpol"
  ("\\$\\{" "si" (push "string-interpol-close" "expr"))
  ("\\$\\$" "se")
  ("\\$(?=(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+))" "si" (push "ident"))
  ("" #f (include "string-single")))
 ("switch"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "switch-body") (push "bracket-open") (push "expr")))
 ("switch-body"
  ("" #f (include "spaces"))
  ("(?:case|default)\\b" "k" (push "case-block" "case"))
  ("\\}" "p" (pop 1)))
 ("ternary"
  ("" #f (include "spaces"))
  (":" "o" (pop 1)))
 ("type"
  ("" #f (include "spaces"))
  ("\\?" "p")
  ("(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "n" (push "#pop" "type-check" "type-full-name"))
  ("\\{" "p" (push "#pop" "type-check" "type-struct"))
  ("\\(" "p" (push "#pop" "type-check" "type-parenthesis")))
 ("type-check"
  ("" #f (include "spaces"))
  ("->" "p" (push "#pop" "type"))
  ("<(?!=)" "p" (push "type-param"))
  ("" #f (pop 1)))
 ("type-full-name"
  ("" #f (include "spaces"))
  ("\\." "p" (push "ident"))
  ("" #f (pop 1)))
 ("type-name"
  ("" #f (include "spaces"))
  ("_*[A-Z]\\w*" "n" (pop 1)))
 ("type-param"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "type-param-sep") (push "type-param-type")))
 ("type-param-constraint"
  ("" #f (include "spaces"))
  ("<(?!=)" "p" (push "#pop" "type-param-constraint-sep" "type-param-constraint-flag" "type-name"))
  ("" #f (pop 1)))
 ("type-param-constraint-flag"
  ("" #f (include "spaces"))
  (":" "p" (push "#pop" "type-param-constraint-flag-type"))
  ("" #f (pop 1)))
 ("type-param-constraint-flag-type"
  ("" #f (include "spaces"))
  ("\\(" "p" (push "#pop" "type-param-constraint-flag-type-sep" "type"))
  ("" #f (pop 1) (push "type")))
 ("type-param-constraint-flag-type-sep"
  ("" #f (include "spaces"))
  ("\\)" "p" (pop 1))
  ("," "p" (push "type")))
 ("type-param-constraint-sep"
  ("" #f (include "spaces"))
  (">" "p" (pop 1))
  ("," "p" (push "#pop" "type-param-constraint-sep" "type-param-constraint-flag" "type-name")))
 ("type-param-sep"
  ("" #f (include "spaces"))
  (">" "p" (pop 1))
  ("," "p" (push "#pop" "type-param")))
 ("type-param-type"
  ("\\.[0-9]+" "mf" (pop 1))
  ("[0-9]+[eE][+\\-]?[0-9]+" "mf" (pop 1))
  ("[0-9]+\\.[0-9]*[eE][+\\-]?[0-9]+" "mf" (pop 1))
  ("[0-9]+\\.[0-9]+" "mf" (pop 1))
  ("[0-9]+\\.(?!(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)|\\.\\.)" "mf" (pop 1))
  ("0x[0-9a-fA-F]+" "mh" (pop 1))
  ("[0-9]+" "mi" (pop 1))
  ("'" "s1" (push "#pop" "string-single"))
  ("\"" "s2" (push "#pop" "string-double"))
  ("~/(\\\\\\\\|\\\\/|[^/\\n])*/[gim]*" "sr" (pop 1))
  ("\\[" "o" (push "#pop" "array-decl"))
  ("" #f (include "type")))
 ("type-parenthesis"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "parenthesis-close") (push "type")))
 ("type-struct"
  ("" #f (include "spaces"))
  ("\\}" "p" (pop 1))
  ("\\?" "p")
  (">" "p" (push "comma" "type"))
  ("(?!(?:function|class|static|var|if|else|while|do|for|break|return|continue|extends|implements|import|switch|case|default|public|private|try|untyped|catch|new|this|throw|extern|enum|in|interface|cast|override|dynamic|typedef|package|inline|using|null|true|false|abstract)\\b)(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "n" (push "#pop" "type-struct-sep" "type" "colon"))
  ("" #f (include "class-body")))
 ("type-struct-sep"
  ("" #f (include "spaces"))
  ("\\}" "p" (pop 1))
  ("," "p" (push "#pop" "type-struct")))
 ("typedef"
  ("" #f (include "spaces"))
  ("" #f (pop 1) (push "typedef-body") (push "type-param-constraint") (push "type-name")))
 ("typedef-body"
  ("" #f (include "spaces"))
  ("=" "o" (push "#pop" "optional-semicolon" "type")))
 ("using"
  ("" #f (include "spaces"))
  ("(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "nn")
  ("\\." "p" (push "import-ident"))
  ("" #f (pop 1)))
 ("var"
  ("" #f (include "spaces"))
  ("(?!(?:function|class|static|var|if|else|while|do|for|break|return|continue|extends|implements|import|switch|case|default|public|private|try|untyped|catch|new|this|throw|extern|enum|in|interface|cast|override|dynamic|typedef|package|inline|using|null|true|false|abstract)\\b)(?:_*[a-z]\\w*|_+[0-9]\\w*|_*[A-Z]\\w*|_+|\\$\\w+)" "" (push "#pop" "var-sep" "assign" "flag" "prop-get-set")))
 ("var-sep"
  ("" #f (include "spaces"))
  ("," "p" (push "#pop" "var"))
  ("" #f (pop 1)))
 ("while"
  ("" #f (include "spaces"))
  ("\\(" "p" (push "#pop" "expr" "parenthesis"))))
