;; stas, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("(\\n|\\s)+" "")
  ("(?<!\\S)(fn|argc|argv|swap|dup|over|over2|rot|rot4|drop|w8|w16|w32|w64|r8|r16|r32|r64|syscall0|syscall1|syscall2|syscall3|syscall4|syscall5|syscall6|_breakpoint|assert|const|auto|reserve|pop|include|addr|if|else|elif|while|break|continue|ret)(?!\\S)" "k")
  ("(?<!\\S)(\\+|\\-|\\*|\\/|\\%|\\%\\%|\\+\\+|\\-\\-|>>|<<)(?!\\S)" "o")
  ("(?<!\\S)(\\=|\\!\\=|>|<|>\\=|<\\=|>s|<s|>\\=s|<\\=s)(?!\\S)" "o")
  ("(?<!\\S)(\\&|\\||\\^|\\~|\\!|-\\>)(?!\\S)" "o")
  ("(?<!\\S)\\-?(\\d+)(?!\\S)" "m")
  ("(?<!\\S);.*(\\S|\\n)" "c")
  ("'" "s" (push "string-single-quoted"))
  ("\"" "s" (push "string-double-quoted"))
  ("`" "sc" (push "string-char-literal"))
  ("(?<!\\S)[{}](?!\\S)" "p")
  ("(?<!\\S)[^\\s]+(?!\\S)" "n"))
 ("string-char-literal"
  ("\\\\." "se")
  ("[^\\\\`]+" "s")
  ("`" "sc" (pop 1)))
 ("string-double-quoted"
  ("\\\\." "se")
  ("[^\\\\\"]+" "s")
  ("\"" "s" (pop 1)))
 ("string-single-quoted"
  ("\\\\." "se")
  ("[^\\\\']+" "s")
  ("'" "s" (pop 1))))
