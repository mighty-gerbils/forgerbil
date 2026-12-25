;; Mojo, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("builtins"
  ("(?<!\\.)(__import__|abs|aiter|all|any|bin|bool|bytearray|breakpoint|bytes|callable|chr|classmethod|compile|complex|delattr|dict|dir|divmod|enumerate|eval|filter|float|format|frozenset|getattr|globals|hasattr|hash|hex|id|input|int|isinstance|issubclass|iter|len|list|locals|map|max|memoryview|min|next|object|oct|open|ord|pow|print|property|range|repr|reversed|round|set|setattr|slice|sorted|staticmethod|str|sum|super|tuple|type|vars|zip|AnyType|Coroutine|DType|Error|Int|List|ListLiteral|Scalar|Int8|UInt8|Int16|UInt16|Int32|UInt32|Int64|UInt64|BFloat16|Float16|Float32|Float64|SIMD|String|Tensor|Tuple|Movable|Copyable|CollectionElement)\\b" "nb")
  ("(?<!\\.)(self|Ellipsis|NotImplemented|cls)\\b" "bp")
  ("(?<!\\.)(Error)\\b" "ne"))
 ("bytesescape"
  ("\\\\([\\\\abfnrtv\"\\']|\\n|x[a-fA-F0-9]{2}|[0-7]{1,3})" "se"))
 ("classname"
  ("[_\\p{L}][_\\p{L}\\p{N}]*(\\s*\\.\\s*[_\\p{L}][_\\p{L}\\p{N}]*)*" "nc" (pop 1)))
 ("dqf"
  ("\"" "s2" (pop 1))
  ("\\\\\\\\|\\\\\"|\\\\\\n" "se")
  ("" #f (include "fstrings-double")))
 ("dqs"
  ("\"" "s2" (pop 1))
  ("\\\\\\\\|\\\\\"|\\\\\\n" "se")
  ("" #f (include "strings-double")))
 ("expr"
  ("(?i)(rf|fr)(\"\"\")" (groups "sa" "s2") (combined "rfstringescape" "tdqf"))
  ("(?i)(rf|fr)(''')" (groups "sa" "s1") (combined "rfstringescape" "tsqf"))
  ("(?i)(rf|fr)(\")" (groups "sa" "s2") (combined "rfstringescape" "dqf"))
  ("(?i)(rf|fr)(')" (groups "sa" "s1") (combined "rfstringescape" "sqf"))
  ("([fF])(\"\"\")" (groups "sa" "s2") (combined "fstringescape" "tdqf"))
  ("([fF])(''')" (groups "sa" "s1") (combined "fstringescape" "tsqf"))
  ("([fF])(\")" (groups "sa" "s2") (combined "fstringescape" "dqf"))
  ("([fF])(')" (groups "sa" "s1") (combined "fstringescape" "sqf"))
  ("(?i)(rb|br|r)(\"\"\")" (groups "sa" "s2") (push "tdqs"))
  ("(?i)(rb|br|r)(''')" (groups "sa" "s1") (push "tsqs"))
  ("(?i)(rb|br|r)(\")" (groups "sa" "s2") (push "dqs"))
  ("(?i)(rb|br|r)(')" (groups "sa" "s1") (push "sqs"))
  ("([uU]?)(\"\"\")" (groups "sa" "s2") (combined "stringescape" "tdqs"))
  ("([uU]?)(''')" (groups "sa" "s1") (combined "stringescape" "tsqs"))
  ("([uU]?)(\")" (groups "sa" "s2") (combined "stringescape" "dqs"))
  ("([uU]?)(')" (groups "sa" "s1") (combined "stringescape" "sqs"))
  ("([bB])(\"\"\")" (groups "sa" "s2") (combined "bytesescape" "tdqs"))
  ("([bB])(''')" (groups "sa" "s1") (combined "bytesescape" "tsqs"))
  ("([bB])(\")" (groups "sa" "s2") (combined "bytesescape" "dqs"))
  ("([bB])(')" (groups "sa" "s1") (combined "bytesescape" "sqs"))
  ("[^\\S\\n]+" "")
  ("" #f (include "numbers"))
  ("!=|==|<<|>>|:=|[-~+/*%=<>&^|.]" "o")
  ("([]{}:\\(\\),;[])+" "p")
  ("(in|is|and|or|not)\\b" "ow")
  ("" #f (include "expr-keywords"))
  ("" #f (include "builtins"))
  ("" #f (include "magicfuncs"))
  ("" #f (include "magicvars"))
  ("" #f (include "name")))
 ("expr-inside-fstring"
  ("[{([]" "p" (push "expr-inside-fstring-inner"))
  ("(=\\s*)?(\\![sraf])?\\}" "si" (pop 1))
  ("(=\\s*)?(\\![sraf])?:" "si" (pop 1))
  ("\\s+" "w")
  ("" #f (include "expr")))
 ("expr-inside-fstring-inner"
  ("[{([]" "p" (push "expr-inside-fstring-inner"))
  ("[])}]" "p" (pop 1))
  ("\\s+" "w")
  ("" #f (include "expr")))
 ("expr-keywords"
  ("(async\\ for|async\\ with|await|else|for|if|lambda|yield|yield\\ from)\\b" "k")
  ("(True|False|None)\\b" "kc"))
 ("fromimport"
  ("(\\s+)(import)\\b" (groups "w" "kn") (pop 1))
  ("\\." "nn")
  ("None\\b" "kc" (pop 1))
  ("[_\\p{L}][_\\p{L}\\p{N}]*(\\s*\\.\\s*[_\\p{L}][_\\p{L}\\p{N}]*)*" "nn")
  ("" #f (pop 1)))
 ("fstringescape"
  ("" #f (include "rfstringescape"))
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
 ("funcname"
  ("" #f (include "magicfuncs"))
  ("[_\\p{L}][_\\p{L}\\p{N}]*(\\s*\\.\\s*[_\\p{L}][_\\p{L}\\p{N}]*)*" "nf" (pop 1))
  ("" #f (pop 1)))
 ("import"
  ("(\\s+)(as)(\\s+)" (groups "w" "k" "w"))
  ("\\." "nn")
  ("[_\\p{L}][_\\p{L}\\p{N}]*(\\s*\\.\\s*[_\\p{L}][_\\p{L}\\p{N}]*)*" "nn")
  ("(\\s*)(,)(\\s*)" (groups "w" "o" "w"))
  ("" #f (pop 1)))
 ("keywords"
  ("(assert|async|await|borrowed|break|continue|del|elif|else|except|finally|for|global|if|lambda|pass|raise|nonlocal|return|try|while|yield|yield\\ from|as|with)\\b" "k")
  ("(True|False|None)\\b" "kc"))
 ("magicfuncs"
  ("(__abs__|__add__|__aenter__|__aexit__|__aiter__|__and__|__anext__|__await__|__bool__|__bytes__|__call__|__complex__|__contains__|__del__|__delattr__|__delete__|__delitem__|__dir__|__divmod__|__enter__|__eq__|__exit__|__float__|__floordiv__|__format__|__ge__|__get__|__getattr__|__getattribute__|__getitem__|__gt__|__hash__|__iadd__|__iand__|__ifloordiv__|__ilshift__|__imatmul__|__imod__|__imul__|__index__|__init__|__instancecheck__|__int__|__invert__|__ior__|__ipow__|__irshift__|__isub__|__iter__|__itruediv__|__ixor__|__le__|__len__|__length_hint__|__lshift__|__lt__|__matmul__|__missing__|__mod__|__mul__|__ne__|__neg__|__new__|__next__|__or__|__pos__|__pow__|__prepare__|__radd__|__rand__|__rdivmod__|__repr__|__reversed__|__rfloordiv__|__rlshift__|__rmatmul__|__rmod__|__rmul__|__ror__|__round__|__rpow__|__rrshift__|__rshift__|__rsub__|__rtruediv__|__rxor__|__set__|__setattr__|__setitem__|__str__|__sub__|__subclasscheck__|__truediv__|__xor__)\\b" "fm"))
 ("magicvars"
  ("(__annotations__|__bases__|__class__|__closure__|__code__|__defaults__|__dict__|__doc__|__file__|__func__|__globals__|__kwdefaults__|__module__|__mro__|__name__|__objclass__|__qualname__|__self__|__slots__|__weakref__)\\b" "vm"))
 ("name"
  ("@[_\\p{L}][_\\p{L}\\p{N}]*(\\s*\\.\\s*[_\\p{L}][_\\p{L}\\p{N}]*)*" "nd")
  ("@" "o")
  ("[_\\p{L}][_\\p{L}\\p{N}]*(\\s*\\.\\s*[_\\p{L}][_\\p{L}\\p{N}]*)*" "n"))
 ("numbers"
  ("(\\d(?:_?\\d)*\\.(?:\\d(?:_?\\d)*)?|(?:\\d(?:_?\\d)*)?\\.\\d(?:_?\\d)*)([eE][+-]?\\d(?:_?\\d)*)?" "mf")
  ("\\d(?:_?\\d)*[eE][+-]?\\d(?:_?\\d)*j?" "mf")
  ("0[oO](?:_?[0-7])+" "mo")
  ("0[bB](?:_?[01])+" "mb")
  ("0[xX](?:_?[a-fA-F0-9])+" "mh")
  ("\\d(?:_?\\d)*" "mi"))
 ("rfstringescape"
  ("\\{\\{" "se")
  ("\\}\\}" "se"))
 ("root"
  ("\\s+" "w")
  ("^(\\s*)([rRuUbB]{,2})(\"\"\"(?:.|\\n)*?\"\"\")" (groups "w" "sa" "sd"))
  ("^(\\s*)([rRuUbB]{,2})('''(?:.|\\n)*?''')" (groups "w" "sa" "sd"))
  ("\\A#!.+$" "ch")
  ("#.*$" "c1")
  ("\\\\\\n" "w")
  ("\\\\" "w")
  ("" #f (include "keywords"))
  ("" #f (include "soft-keywords"))
  ("(alias)(\\s+)" (groups "k" "w") (push "varname"))
  ("(var)(\\s+)" (groups "k" "w") (push "varname"))
  ("(def)(\\s+)" (groups "k" "w") (push "funcname"))
  ("(fn)(\\s+)" (groups "k" "w") (push "funcname"))
  ("(class)(\\s+)" (groups "k" "w") (push "classname"))
  ("(struct)(\\s+)" (groups "k" "w") (push "structname"))
  ("(trait)(\\s+)" (groups "k" "w") (push "structname"))
  ("(from)(\\s+)" (groups "kn" "w") (push "fromimport"))
  ("(import)(\\s+)" (groups "kn" "w") (push "import"))
  ("" #f (include "expr")))
 ("soft-keywords"
  ("(^[ \\t]*)(match|case)\\b(?![ \\t]*(?:[:,;=^&|@~)\\]}]|(?:and|as|assert|async|await|break|class|continue|def|del|elif|else|except|finally|for|from|global|if|import|in|is|lambda|nonlocal|not|or|pass|raise|return|try|while|with|yield)\\b))" (groups "w" "k") (push "soft-keywords-inner")))
 ("soft-keywords-inner"
  ("(\\s+)([^\\n_]*)(_\\b)" (groups "w" (self "root") "k"))
  ("" #f (pop 1)))
 ("sqf"
  ("'" "s1" (pop 1))
  ("\\\\\\\\|\\\\'|\\\\\\n" "se")
  ("" #f (include "fstrings-single")))
 ("sqs"
  ("'" "s1" (pop 1))
  ("\\\\\\\\|\\\\'|\\\\\\n" "se")
  ("" #f (include "strings-single")))
 ("stringescape"
  ("\\\\(N\\{.*?\\}|u[a-fA-F0-9]{4}|U[a-fA-F0-9]{8})" "se")
  ("" #f (include "bytesescape")))
 ("strings-double"
  ("%(\\(\\w+\\))?[-#0 +]*([0-9]+|[*])?(\\.([0-9]+|[*]))?[hlL]?[E-GXc-giorsaux%]" "si")
  ("\\{((\\w+)((\\.\\w+)|(\\[[^\\]]+\\]))*)?(\\![sra])?(\\:(.?[<>=\\^])?[-+ ]?#?0?(\\d+)?,?(\\.\\d+)?[E-GXb-gnosx%]?)?\\}" "si")
  ("[^\\\\\\'\"%{\\n]+" "s2")
  ("[\\'\"\\\\]" "s2")
  ("%|(\\{{1,2})" "s2"))
 ("strings-single"
  ("%(\\(\\w+\\))?[-#0 +]*([0-9]+|[*])?(\\.([0-9]+|[*]))?[hlL]?[E-GXc-giorsaux%]" "si")
  ("\\{((\\w+)((\\.\\w+)|(\\[[^\\]]+\\]))*)?(\\![sra])?(\\:(.?[<>=\\^])?[-+ ]?#?0?(\\d+)?,?(\\.\\d+)?[E-GXb-gnosx%]?)?\\}" "si")
  ("[^\\\\\\'\"%{\\n]+" "s1")
  ("[\\'\"\\\\]" "s1")
  ("%|(\\{{1,2})" "s1"))
 ("structname"
  ("[_\\p{L}][_\\p{L}\\p{N}]*(\\s*\\.\\s*[_\\p{L}][_\\p{L}\\p{N}]*)*" "nc" (pop 1)))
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
  ("\\n" "s1"))
 ("varname"
  ("[_\\p{L}][_\\p{L}\\p{N}]*(\\s*\\.\\s*[_\\p{L}][_\\p{L}\\p{N}]*)*" "nv" (pop 1))))
