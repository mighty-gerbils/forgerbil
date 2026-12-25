;; Svelte, from Chroma (MIT, Alec Thomas and others)
(within "HTML"
(rules "ms" #f
 ("comment"
  ("-->" "x" (pop 1))
  (".+?" "x"))
 ("root"
  ("<!--" "x" (push "comment"))
  ("(<\\s*(?:script|style).*?lang\\s*=\\s*['\"])(.+?)(['\"].*?>)(.+?)(<\\s*/\\s*(?:script|style)\\s*>)" (named 2 4 "x" "x" "x" "x" "x"))
  ("(?<!<\\s*(?:script|style)(?:(?!(?:script|style)\\s*>).)*?){(?!(?:(?!<\\s*(?:script|style)).)*?(?:script|style)\\s*>)" "p" (push "templates"))
  ("(?<=\\s+on:\\w+(?:\\|\\w+)*)\\|(?=\\w+)" "o")
  (".+?" "x"))
 ("templates"
  ("}" "p" (pop 1))
  ("(?<!(?<!\\\\)\\\\)(['\"`]).*?(?<!(?<!\\\\)\\\\)\\1" (using "TypeScript"))
  ("{" "p" (push "templates"))
  ("@(debug|html)\\b" "k")
  ("(#await)(\\s+)(\\w+)(\\s+)(then|catch)(\\s+)(\\w+)" (groups "k" "" (using "TypeScript") "" "k" "" (using "TypeScript")))
  ("(#|/)(await|each|if|key)\\b" "k")
  ("(:else)(\\s+)(if)?\\b" (groups "k" "" "k"))
  (":(catch|then)\\b" "k")
  ("[^{}]+" (using "TypeScript")))))
