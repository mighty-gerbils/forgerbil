;; Python, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("builtins"
  ("(?<!\\.)(staticmethod|classmethod|memoryview|__import__|issubclass|isinstance|frozenset|bytearray|enumerate|reversed|property|compile|complex|delattr|hasattr|setattr|globals|getattr|divmod|filter|locals|format|object|sorted|slice|print|bytes|range|input|tuple|round|super|float|eval|list|dict|repr|type|vars|hash|next|bool|open|iter|oct|pow|min|zip|max|map|bin|len|set|any|dir|all|abs|str|sum|chr|int|hex|ord|id)\\b" "nb")
  ("(?<!\\.)(self|Ellipsis|NotImplemented|cls)\\b" "bp")
  ("(?<!\\.)(PendingDeprecationWarning|ConnectionAbortedError|ConnectionRefusedError|UnicodeTranslateError|ConnectionResetError|ModuleNotFoundError|NotImplementedError|FloatingPointError|StopAsyncIteration|UnicodeDecodeError|DeprecationWarning|UnicodeEncodeError|NotADirectoryError|ProcessLookupError|ZeroDivisionError|IsADirectoryError|FileNotFoundError|UnboundLocalError|KeyboardInterrupt|ChildProcessError|EnvironmentError|IndentationError|InterruptedError|BlockingIOError|ArithmeticError|ConnectionError|BrokenPipeError|FileExistsError|ResourceWarning|PermissionError|RuntimeWarning|ReferenceError|AttributeError|AssertionError|UnicodeWarning|RecursionError|StopIteration|BaseException|OverflowError|SyntaxWarning|FutureWarning|GeneratorExit|ImportWarning|UnicodeError|TimeoutError|WindowsError|RuntimeError|BytesWarning|SystemError|UserWarning|MemoryError|ImportError|LookupError|BufferError|SyntaxError|SystemExit|ValueError|IndexError|NameError|Exception|TypeError|TabError|EOFError|KeyError|VMSError|Warning|OSError|IOError)\\b" "ne"))
 ("classname"
  ("[_\\p{L}][_\\p{L}\\p{N}]*" "nc" (pop 1)))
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
  ("([uUbB]?)(\"\"\")" (groups "sa" "s2") (combined "stringescape" "tdqs"))
  ("([uUbB]?)(''')" (groups "sa" "s1") (combined "stringescape" "tsqs"))
  ("([uUbB]?)(\")" (groups "sa" "s2") (combined "stringescape" "dqs"))
  ("([uUbB]?)(')" (groups "sa" "s1") (combined "stringescape" "sqs"))
  ("[^\\S\\n]+" "")
  ("" #f (include "numbers"))
  ("!=|==|<<|>>|:=|[-~+/*%=<>&^|.]" "o")
  ("[]{}:(),;[]" "p")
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
  ("\\s+" "")
  ("" #f (include "expr")))
 ("expr-inside-fstring-inner"
  ("[{([]" "p" (push "expr-inside-fstring-inner"))
  ("[])}]" "p" (pop 1))
  ("\\s+" "")
  ("" #f (include "expr")))
 ("expr-keywords"
  ("(yield from|async for|lambda|yield|await|else|for|if)\\b" "k")
  ("(False|True|None)\\b" "kc"))
 ("fromimport"
  ("(\\s+)(import)\\b" (groups "" "kn") (pop 1))
  ("\\." "nn")
  ("None\\b" "bp" (pop 1))
  ("[_\\p{L}][_\\p{L}\\p{N}]*" "nn")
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
  ("[_\\p{L}][_\\p{L}\\p{N}]*" "nf" (pop 1))
  ("" #f (pop 1)))
 ("import"
  ("(\\s+)(as)(\\s+)" (groups "" "k" ""))
  ("\\." "nn")
  ("[_\\p{L}][_\\p{L}\\p{N}]*" "nn")
  ("(\\s*)(,)(\\s*)" (groups "" "o" ""))
  ("" #f (pop 1)))
 ("keywords"
  ("(yield from|nonlocal|continue|finally|except|lambda|assert|global|return|raise|yield|while|break|await|async|pass|else|elif|with|try|for|del|as|if|match|case)\\b" "k")
  ("(False|True|None)\\b" "kc"))
 ("magicfuncs"
  ("(__instancecheck__|__subclasscheck__|__getattribute__|__length_hint__|__rfloordiv__|__ifloordiv__|__itruediv__|__contains__|__floordiv__|__rtruediv__|__reversed__|__setitem__|__complex__|__rdivmod__|__delattr__|__rmatmul__|__ilshift__|__prepare__|__delitem__|__rrshift__|__imatmul__|__rlshift__|__setattr__|__truediv__|__getitem__|__missing__|__getattr__|__irshift__|__rshift__|__format__|__invert__|__matmul__|__divmod__|__delete__|__aenter__|__lshift__|__await__|__bytes__|__anext__|__aiter__|__aexit__|__round__|__float__|__enter__|__index__|__iadd__|__ipow__|__rpow__|__iter__|__init__|__ixor__|__rmul__|__rmod__|__imul__|__imod__|__iand__|__hash__|__rsub__|__exit__|__rxor__|__bool__|__call__|__rand__|__next__|__radd__|__isub__|__repr__|__set__|__add__|__new__|__neg__|__xor__|__and__|__mul__|__mod__|__sub__|__len__|__str__|__ror__|__ior__|__pos__|__del__|__get__|__dir__|__abs__|__int__|__pow__|__eq__|__gt__|__le__|__lt__|__ne__|__or__|__ge__)\\b" "fm"))
 ("magicvars"
  ("(__annotations__|__kwdefaults__|__qualname__|__objclass__|__defaults__|__closure__|__globals__|__weakref__|__module__|__class__|__bases__|__slots__|__file__|__code__|__name__|__func__|__dict__|__self__|__mro__|__doc__)\\b" "vm"))
 ("name"
  ("@[_\\p{L}][_\\p{L}\\p{N}]*(\\s*\\.\\s*[_\\p{L}][_\\p{L}\\p{N}]*)*" "nd")
  ("@" "o")
  ("[_\\p{L}][_\\p{L}\\p{N}]*" "n"))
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
  ("\\n" "")
  ("^(\\s*)([rRuUbB]{,2})(\"\"\"(?:.|\\n)*?\"\"\")" (groups "" "sa" "sd"))
  ("^(\\s*)([rRuUbB]{,2})('''(?:.|\\n)*?''')" (groups "" "sa" "sd"))
  ("\\A#!.+$" "ch")
  ("#.*$" "c1")
  ("\\\\\\n" "")
  ("\\\\" "")
  ("" #f (include "keywords"))
  ("(def)((?:\\s|\\\\\\s)+)" (groups "k" "") (push "funcname"))
  ("(class)((?:\\s|\\\\\\s)+)" (groups "k" "") (push "classname"))
  ("(from)((?:\\s|\\\\\\s)+)" (groups "kn" "") (push "fromimport"))
  ("(import)((?:\\s|\\\\\\s)+)" (groups "kn" "") (push "import"))
  ("" #f (include "expr")))
 ("sqf"
  ("'" "s1" (pop 1))
  ("\\\\\\\\|\\\\'|\\\\\\n" "se")
  ("" #f (include "fstrings-single")))
 ("sqs"
  ("'" "s1" (pop 1))
  ("\\\\\\\\|\\\\'|\\\\\\n" "se")
  ("" #f (include "strings-single")))
 ("stringescape"
  ("\\\\([\\\\abfnrtv\"\\']|\\n|N\\{.*?\\}|u[a-fA-F0-9]{4}|U[a-fA-F0-9]{8}|x[a-fA-F0-9]{2}|[0-7]{1,3})" "se"))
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
