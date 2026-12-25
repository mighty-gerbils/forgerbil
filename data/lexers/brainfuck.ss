;; Brainfuck, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("common"
  ("[.,]+" "nt")
  ("[+-]+" "nb")
  ("[<>]+" "nv")
  ("[^.,+\\-<>\\[\\]]+" "c"))
 ("loop"
  ("\\[" "k" (push))
  ("\\]" "k" (pop 1))
  ("" #f (include "common")))
 ("root"
  ("\\[" "k" (push "loop"))
  ("\\]" "err")
  ("" #f (include "common"))))
