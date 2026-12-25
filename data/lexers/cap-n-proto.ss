;; Cap'n Proto, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("annexp"
  ("[^][;()]+" "na")
  ("[[(]" "na" (push))
  ("[])]" "na" (pop 1))
  ("" #f (pop 1)))
 ("annotation"
  ("[^][;,(){}=:]+" "na")
  ("[[(]" "na" (push "annexp"))
  ("" #f (pop 1)))
 ("expression"
  ("[^][;,(){}$]+" "l")
  ("[[(]" "l" (push "parenexp"))
  ("" #f (pop 1)))
 ("parenexp"
  ("[^][;()]+" "l")
  ("[[(]" "l" (push))
  ("[])]" "l" (pop 1))
  ("" #f (pop 1)))
 ("parentype"
  ("[^][;()]+" "nc")
  ("[[(]" "nc" (push))
  ("[])]" "nc" (pop 1))
  ("" #f (pop 1)))
 ("root"
  ("#.*?$" "c1")
  ("@[0-9a-zA-Z]*" "nd")
  ("=" "l" (push "expression"))
  (":" "nc" (push "type"))
  ("\\$" "na" (push "annotation"))
  ("(struct|enum|interface|union|import|using|const|annotation|extends|in|of|on|as|with|from|fixed)\\b" "k")
  ("[\\w.]+" "n")
  ("[^#@=:$\\w]+" ""))
 ("type"
  ("[^][=;,(){}$]+" "nc")
  ("[[(]" "nc" (push "parentype"))
  ("" #f (pop 1))))
