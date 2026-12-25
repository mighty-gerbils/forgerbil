;; Tcl, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("basic"
  ("\\(" "k" (push "paren"))
  ("\\[" "k" (push "bracket"))
  ("\\{" "k" (push "brace"))
  ("\"" "s2" (push "string"))
  ("(eq|ne|in|ni)\\b" "ow")
  ("!=|==|<<|>>|<=|>=|&&|\\|\\||\\*\\*|[-+~!*/%<>&^|?:]" "o"))
 ("brace"
  ("\\}" "k" (pop 1))
  ("" #f (include "command-in-brace"))
  ("" #f (include "basic"))
  ("" #f (include "data")))
 ("bracket"
  ("\\]" "k" (pop 1))
  ("" #f (include "command-in-bracket"))
  ("" #f (include "basic"))
  ("" #f (include "data")))
 ("command"
  ("\\b(namespace|continue|variable|uplevel|foreach|return|update|elseif|global|rename|switch|upvar|error|vwait|catch|break|unset|array|apply|trace|after|while|then|else|expr|eval|proc|for|set|if)\\b" "k" (push "params"))
  ("\\b(platform::shell|pkg::create|pkg_mkIndex|fconfigure|re_syntax|fileevent|platform|fblocked|lreverse|mathfunc|encoding|registry|lreplace|history|bgerror|llength|lsearch|linsert|lassign|lappend|refchan|unknown|package|lrepeat|msgcat|mathop|format|interp|lrange|string|source|lindex|socket|concat|regsub|regexp|loadTk|memory|binary|append|unload|subst|split|lsort|clock|close|flush|fcopy|chan|glob|time|gets|http|dict|file|puts|tell|join|read|exit|exec|open|list|scan|seek|incr|info|lset|load|dde|pwd|pid|eof|tm|cd)\\b" "nb" (push "params"))
  ("([\\w.-]+)" "nv" (push "params"))
  ("#" "c" (push "comment")))
 ("command-in-brace"
  ("\\b(namespace|continue|variable|uplevel|foreach|return|update|elseif|global|rename|switch|upvar|error|vwait|catch|break|unset|array|apply|trace|after|while|then|else|expr|eval|proc|for|set|if)\\b" "k" (push "params-in-brace"))
  ("\\b(platform::shell|pkg::create|pkg_mkIndex|fconfigure|re_syntax|fileevent|platform|fblocked|lreverse|mathfunc|encoding|registry|lreplace|history|bgerror|llength|lsearch|linsert|lassign|lappend|refchan|unknown|package|lrepeat|msgcat|mathop|format|interp|lrange|string|source|lindex|socket|concat|regsub|regexp|loadTk|memory|binary|append|unload|subst|split|lsort|clock|close|flush|fcopy|chan|glob|time|gets|http|dict|file|puts|tell|join|read|exit|exec|open|list|scan|seek|incr|info|lset|load|dde|pwd|pid|eof|tm|cd)\\b" "nb" (push "params-in-brace"))
  ("([\\w.-]+)" "nv" (push "params-in-brace"))
  ("#" "c" (push "comment")))
 ("command-in-bracket"
  ("\\b(namespace|continue|variable|uplevel|foreach|return|update|elseif|global|rename|switch|upvar|error|vwait|catch|break|unset|array|apply|trace|after|while|then|else|expr|eval|proc|for|set|if)\\b" "k" (push "params-in-bracket"))
  ("\\b(platform::shell|pkg::create|pkg_mkIndex|fconfigure|re_syntax|fileevent|platform|fblocked|lreverse|mathfunc|encoding|registry|lreplace|history|bgerror|llength|lsearch|linsert|lassign|lappend|refchan|unknown|package|lrepeat|msgcat|mathop|format|interp|lrange|string|source|lindex|socket|concat|regsub|regexp|loadTk|memory|binary|append|unload|subst|split|lsort|clock|close|flush|fcopy|chan|glob|time|gets|http|dict|file|puts|tell|join|read|exit|exec|open|list|scan|seek|incr|info|lset|load|dde|pwd|pid|eof|tm|cd)\\b" "nb" (push "params-in-bracket"))
  ("([\\w.-]+)" "nv" (push "params-in-bracket"))
  ("#" "c" (push "comment")))
 ("command-in-paren"
  ("\\b(namespace|continue|variable|uplevel|foreach|return|update|elseif|global|rename|switch|upvar|error|vwait|catch|break|unset|array|apply|trace|after|while|then|else|expr|eval|proc|for|set|if)\\b" "k" (push "params-in-paren"))
  ("\\b(platform::shell|pkg::create|pkg_mkIndex|fconfigure|re_syntax|fileevent|platform|fblocked|lreverse|mathfunc|encoding|registry|lreplace|history|bgerror|llength|lsearch|linsert|lassign|lappend|refchan|unknown|package|lrepeat|msgcat|mathop|format|interp|lrange|string|source|lindex|socket|concat|regsub|regexp|loadTk|memory|binary|append|unload|subst|split|lsort|clock|close|flush|fcopy|chan|glob|time|gets|http|dict|file|puts|tell|join|read|exit|exec|open|list|scan|seek|incr|info|lset|load|dde|pwd|pid|eof|tm|cd)\\b" "nb" (push "params-in-paren"))
  ("([\\w.-]+)" "nv" (push "params-in-paren"))
  ("#" "c" (push "comment")))
 ("comment"
  (".*[^\\\\]\\n" "c" (pop 1))
  (".*\\\\\\n" "c"))
 ("data"
  ("\\s+" "")
  ("0x[a-fA-F0-9]+" "mh")
  ("0[0-7]+" "mo")
  ("\\d+\\.\\d+" "mf")
  ("\\d+" "mi")
  ("\\$([\\w.:-]+)" "nv")
  ("([\\w.:-]+)" ""))
 ("params"
  (";" "k" (pop 1))
  ("\\n" "" (pop 1))
  ("(else|elseif|then)\\b" "k")
  ("" #f (include "basic"))
  ("" #f (include "data")))
 ("params-in-brace"
  ("\\}" "k" (push "#pop" "#pop"))
  ("" #f (include "params")))
 ("params-in-bracket"
  ("\\]" "k" (push "#pop" "#pop"))
  ("" #f (include "params")))
 ("params-in-paren"
  ("\\)" "k" (push "#pop" "#pop"))
  ("" #f (include "params")))
 ("paren"
  ("\\)" "k" (pop 1))
  ("" #f (include "command-in-paren"))
  ("" #f (include "basic"))
  ("" #f (include "data")))
 ("root"
  ("" #f (include "command"))
  ("" #f (include "basic"))
  ("" #f (include "data"))
  ("\\}" "k"))
 ("string"
  ("\\[" "s2" (push "string-square"))
  ("(?s)(\\\\\\\\|\\\\[0-7]+|\\\\.|[^\"\\\\])" "s2")
  ("\"" "s2" (pop 1)))
 ("string-square"
  ("\\[" "s2" (push "string-square"))
  ("(?s)(\\\\\\\\|\\\\[0-7]+|\\\\.|\\\\\\n|[^\\]\\\\])" "s2")
  ("\\]" "s2" (pop 1))))
