;; BibTeX, from Chroma (MIT, Alec Thomas and others)
(rules "i" #f
 ("="
  ("" #f (include "whitespace"))
  ("=" "p" (pop 1)))
 ("braced-string"
  ("\\{" "s" (push))
  ("\\}" "s" (pop 1))
  ("[^\\{\\}]+" "s"))
 ("closing-brace"
  ("" #f (include "whitespace"))
  ("[})]" "p" (pop 1)))
 ("command-body"
  ("" #f (include "whitespace"))
  ("[^\\s\\,\\}]+" "nl" (push "#pop" "fields")))
 ("field"
  ("" #f (include "whitespace"))
  ("[a-z_@!$&*+\\-./:;<>?\\[\\\\\\]^`|~][\\w@!$&*+\\-./:;<>?\\[\\\\\\]^`|~]*" "na" (push "value" "="))
  ("" #f (pop 1)))
 ("fields"
  ("" #f (include "whitespace"))
  ("," "p" (push "field"))
  ("" #f (pop 1)))
 ("opening-brace"
  ("" #f (include "whitespace"))
  ("[{(]" "p" (pop 1)))
 ("quoted-string"
  ("\\{" "s" (push "braced-string"))
  ("\"" "s" (pop 1))
  ("[^\\{\\\"]+" "s"))
 ("root"
  ("" #f (include "whitespace"))
  ("@comment" "c")
  ("@preamble" "nc" (push "closing-brace" "value" "opening-brace"))
  ("@string" "nc" (push "closing-brace" "field" "opening-brace"))
  ("@[a-z_@!$&*+\\-./:;<>?\\[\\\\\\]^`|~][\\w@!$&*+\\-./:;<>?\\[\\\\\\]^`|~]*" "nc" (push "closing-brace" "command-body" "opening-brace"))
  (".+" "c"))
 ("value"
  ("" #f (include "whitespace"))
  ("[a-z_@!$&*+\\-./:;<>?\\[\\\\\\]^`|~][\\w@!$&*+\\-./:;<>?\\[\\\\\\]^`|~]*" "nv")
  ("\"" "s" (push "quoted-string"))
  ("\\{" "s" (push "braced-string"))
  ("[\\d]+" "m")
  ("#" "p")
  ("" #f (pop 1)))
 ("whitespace"
  ("\\s+" "")))
