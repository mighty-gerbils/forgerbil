;; Python 2, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("backtick"
  ("`.*?`" "sb"))
 ("builtins"
  ("(?<!\\.)(staticmethod|classmethod|__import__|isinstance|basestring|issubclass|frozenset|raw_input|bytearray|enumerate|property|callable|reversed|execfile|hasattr|setattr|compile|complex|delattr|unicode|globals|getattr|unichr|reduce|xrange|buffer|intern|filter|locals|divmod|coerce|sorted|reload|object|slice|round|float|super|input|bytes|apply|tuple|range|iter|dict|long|type|hash|vars|next|file|exit|open|repr|eval|bool|list|bin|pow|zip|ord|oct|min|set|any|max|map|all|len|sum|int|dir|hex|chr|abs|cmp|str|id)\\b" "nb")
  ("(?<!\\.)(self|None|Ellipsis|NotImplemented|False|True|cls)\\b" "bp")
  ("(?<!\\.)(PendingDeprecationWarning|UnicodeTranslateError|NotImplementedError|UnicodeDecodeError|DeprecationWarning|UnicodeEncodeError|FloatingPointError|ZeroDivisionError|UnboundLocalError|KeyboardInterrupt|EnvironmentError|IndentationError|OverflowWarning|ArithmeticError|ReferenceError|AttributeError|AssertionError|RuntimeWarning|UnicodeWarning|GeneratorExit|SyntaxWarning|StandardError|BaseException|OverflowError|FutureWarning|ImportWarning|StopIteration|UnicodeError|WindowsError|RuntimeError|ImportError|UserWarning|LookupError|SyntaxError|SystemError|MemoryError|SystemExit|ValueError|IndexError|NameError|Exception|TypeError|EOFError|KeyError|VMSError|TabError|IOError|Warning|OSError)\\b" "ne"))
 ("classname"
  ("[a-zA-Z_]\\w*" "nc" (pop 1)))
 ("dqs"
  ("\"" "s2" (pop 1))
  ("\\\\\\\\|\\\\\"|\\\\\\n" "se")
  ("" #f (include "strings-double")))
 ("fromimport"
  ("(?:[ \\t]|\\\\\\n)+" "")
  ("import\\b" "kn" (pop 1))
  ("None\\b" "bp" (pop 1))
  ("[a-zA-Z_.][\\w.]*" "nn")
  ("" #f (pop 1)))
 ("funcname"
  ("" #f (include "magicfuncs"))
  ("[a-zA-Z_]\\w*" "nf" (pop 1))
  ("" #f (pop 1)))
 ("import"
  ("(?:[ \\t]|\\\\\\n)+" "")
  ("as\\b" "kn")
  ("," "o")
  ("[a-zA-Z_][\\w.]*" "nn")
  ("" #f (pop 1)))
 ("keywords"
  ("(yield from|continue|finally|lambda|assert|global|except|return|print|yield|while|break|raise|elif|pass|exec|else|with|try|for|del|as|if)\\b" "k"))
 ("magicfuncs"
  ("(__instancecheck__|__subclasscheck__|__getattribute__|__rfloordiv__|__ifloordiv__|__setslice__|__getslice__|__contains__|__reversed__|__floordiv__|__rtruediv__|__itruediv__|__delslice__|__rlshift__|__rrshift__|__delitem__|__rdivmod__|__nonzero__|__missing__|__delattr__|__setattr__|__irshift__|__complex__|__setitem__|__getitem__|__truediv__|__unicode__|__ilshift__|__getattr__|__delete__|__coerce__|__invert__|__lshift__|__divmod__|__rshift__|__enter__|__index__|__float__|__iadd__|__rsub__|__init__|__imul__|__rpow__|__repr__|__rmul__|__isub__|__iter__|__rmod__|__ixor__|__call__|__imod__|__long__|__hash__|__rxor__|__idiv__|__iand__|__rdiv__|__ipow__|__rcmp__|__rand__|__exit__|__radd__|__str__|__cmp__|__pos__|__pow__|__oct__|__new__|__neg__|__mul__|__mod__|__set__|__xor__|__sub__|__len__|__and__|__get__|__rop__|__add__|__ior__|__div__|__iop__|__int__|__abs__|__hex__|__ror__|__del__|__eq__|__or__|__ne__|__lt__|__le__|__ge__|__gt__|__op__)\\b" "fm"))
 ("magicvars"
  ("(__metaclass__|__defaults__|__globals__|__closure__|__weakref__|__module__|__slots__|__class__|__bases__|__file__|__func__|__dict__|__name__|__self__|__code__|__mro__|__doc__)\\b" "vm"))
 ("name"
  ("@[\\w.]+" "nd")
  ("[a-zA-Z_]\\w*" "n"))
 ("numbers"
  ("(\\d+\\.\\d*|\\d*\\.\\d+)([eE][+-]?[0-9]+)?j?" "mf")
  ("\\d+[eE][+-]?[0-9]+j?" "mf")
  ("0[0-7]+j?" "mo")
  ("0[bB][01]+" "mb")
  ("0[xX][a-fA-F0-9]+" "mh")
  ("\\d+L" "il")
  ("\\d+j?" "mi"))
 ("root"
  ("\\n" "")
  ("^(\\s*)([rRuUbB]{,2})(\"\"\"(?:.|\\n)*?\"\"\")" (groups "" "sa" "sd"))
  ("^(\\s*)([rRuUbB]{,2})('''(?:.|\\n)*?''')" (groups "" "sa" "sd"))
  ("[^\\S\\n]+" "")
  ("\\A#!.+$" "ch")
  ("#.*$" "c1")
  ("[]{}:(),;[]" "p")
  ("\\\\\\n" "")
  ("\\\\" "")
  ("(in|is|and|or|not)\\b" "ow")
  ("!=|==|<<|>>|[-~+/*%=<>&^|.]" "o")
  ("" #f (include "keywords"))
  ("(def)((?:\\s|\\\\\\s)+)" (groups "k" "") (push "funcname"))
  ("(class)((?:\\s|\\\\\\s)+)" (groups "k" "") (push "classname"))
  ("(from)((?:\\s|\\\\\\s)+)" (groups "kn" "") (push "fromimport"))
  ("(import)((?:\\s|\\\\\\s)+)" (groups "kn" "") (push "import"))
  ("" #f (include "builtins"))
  ("" #f (include "magicfuncs"))
  ("" #f (include "magicvars"))
  ("" #f (include "backtick"))
  ("([rR]|[uUbB][rR]|[rR][uUbB])(\"\"\")" (groups "sa" "s2") (push "tdqs"))
  ("([rR]|[uUbB][rR]|[rR][uUbB])(''')" (groups "sa" "s1") (push "tsqs"))
  ("([rR]|[uUbB][rR]|[rR][uUbB])(\")" (groups "sa" "s2") (push "dqs"))
  ("([rR]|[uUbB][rR]|[rR][uUbB])(')" (groups "sa" "s1") (push "sqs"))
  ("([uUbB]?)(\"\"\")" (groups "sa" "s2") (combined "stringescape" "tdqs"))
  ("([uUbB]?)(''')" (groups "sa" "s1") (combined "stringescape" "tsqs"))
  ("([uUbB]?)(\")" (groups "sa" "s2") (combined "stringescape" "dqs"))
  ("([uUbB]?)(')" (groups "sa" "s1") (combined "stringescape" "sqs"))
  ("" #f (include "name"))
  ("" #f (include "numbers")))
 ("sqs"
  ("'" "s1" (pop 1))
  ("\\\\\\\\|\\\\'|\\\\\\n" "se")
  ("" #f (include "strings-single")))
 ("stringescape"
  ("\\\\([\\\\abfnrtv\"\\']|\\n|N\\{.*?\\}|u[a-fA-F0-9]{4}|U[a-fA-F0-9]{8}|x[a-fA-F0-9]{2}|[0-7]{1,3})" "se"))
 ("strings-double"
  ("%(\\(\\w+\\))?[-#0 +]*([0-9]+|[*])?(\\.([0-9]+|[*]))?[hlL]?[E-GXc-giorsux%]" "si")
  ("[^\\\\\\'\"%\\n]+" "s2")
  ("[\\'\"\\\\]" "s2")
  ("%" "s2"))
 ("strings-single"
  ("%(\\(\\w+\\))?[-#0 +]*([0-9]+|[*])?(\\.([0-9]+|[*]))?[hlL]?[E-GXc-giorsux%]" "si")
  ("[^\\\\\\'\"%\\n]+" "s1")
  ("[\\'\"\\\\]" "s1")
  ("%" "s1"))
 ("tdqs"
  ("\"\"\"" "s2" (pop 1))
  ("" #f (include "strings-double"))
  ("\\n" "s2"))
 ("tsqs"
  ("'''" "s1" (pop 1))
  ("" #f (include "strings-single"))
  ("\\n" "s1")))
