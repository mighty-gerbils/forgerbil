;; ArmAsm, from Chroma (MIT, Alec Thomas and others)
(rules "m" #t
 ("commentsandwhitespace"
  ("\\s+" "")
  ("[@;].*?\\n" "c1")
  ("/\\*.*?\\*/" "cm"))
 ("literal"
  ("0b[01]+" "mb" (pop 1))
  ("0x\\w{1,8}" "mh" (pop 1))
  ("0\\d+" "mo" (pop 1))
  ("\\d+?\\.\\d+?" "mf" (pop 1))
  ("\\d+" "mi" (pop 1))
  ("(\")(.+)(\")" (groups "p" "s2" "p") (pop 1))
  ("(')(.{1}|\\\\.{1})(')" (groups "p" "sc" "p") (pop 1)))
 ("opcode"
  ("\\n" "" (pop 1))
  ("(@|;).*\\n" "c1" (pop 1))
  ("(\\s+|,)" "")
  ("[rapcfxwbhsdqv]\\d{1,2}" "nc")
  ("(=)(0x\\w+)" (groups "" "nl"))
  ("(=)(\\w+)" (groups "" "nl"))
  ("#" "" (push "literal")))
 ("root"
  ("" #f (include "commentsandwhitespace"))
  ("(\\.\\w+)([ \\t]+\\w+\\s+?)?" (groups "kn" "nl"))
  ("(\\w+)(:)(\\s+\\.\\w+\\s+)" (groups "nl" "p" "kn") (push "literal"))
  ("(\\w+)(:)" (groups "nl" "p"))
  ("svc\\s+\\w+" "nn")
  ("[a-zA-Z]+" "" (push "opcode"))))
