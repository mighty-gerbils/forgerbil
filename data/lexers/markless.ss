;; Markless, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("align"
  ("(\\|\\|)|(\\|<)|(\\|>)|(><)" "k"))
 ("block"
  ("" #f (include "header"))
  ("" #f (include "ordered-list"))
  ("" #f (include "unordered-list"))
  ("" #f (include "code-block"))
  ("" #f (include "blockquote"))
  ("" #f (include "blockquote-header"))
  ("" #f (include "align"))
  ("" #f (include "comment"))
  ("" #f (include "instruction"))
  ("" #f (include "embed"))
  ("" #f (include "footnote"))
  ("" #f (include "horizontal-rule"))
  ("" #f (include "paragraph")))
 ("blockquote"
  ("(\\| )(.*)$" (groups "k" "gi")))
 ("blockquote-header"
  ("(~ )([^|\\n]+)(\\| )(.*?\\n)" (groups "k" "ni" "k" "gi") (push "inline-blockquote"))
  ("(~ )(.*)$" (groups "k" "ni")))
 ("bold"
  ("(\\*\\*)(.*?)(\\1)" (groups "k" "gs" "k")))
 ("code"
  ("(``+)(.*?)(\\1)" (groups "k" "sb" "k")))
 ("code-block"
  ("(::+)( *)(\\w*)([^\\n]*)(\\n)([\\w\\W]*?)(^\\1$)" (named 3 6 "k" "w" "nf" "s" "w" "" "k")))
 ("comment"
  ("(;[; ]).*?$" "c1"))
 ("compound"
  ("(''+)(.*?)(''\\()" (groups "k" (self "inline") "k") (push "compound-options")))
 ("compound-options"
  ("\\\\." "")
  ("," "p")
  ("\\)" "k" (pop 1))
  (" *#[0-9A-Fa-f]{3,6} *" "mh")
  (" *(indian-red|light-coral|salmon|dark-salmon|light-salmon|crimson|red|firebrick|dark-red|pink|light-pink|hot-pink|deep-pink|medium-violet-red|pale-violet-red|coral|tomato|orange-red|dark-orange|orange|gold|yellow|light-yellow|lemon-chiffon|light-goldenrod-yellow|papayawhip|moccasin|peachpuff|pale-goldenrod|khaki|dark-khaki|lavender|thistle|plum|violet|orchid|fuchsia|magenta|medium-orchid|medium-purple|rebecca-purple|blue-violet|dark-violet|dark-orchid|dark-magenta|purple|indigo|slate-blue|dark-slate-blue|medium-slate-blue|green-yellow|chartreuse|lawn-green|lime|lime-green|pale-green|light-green|medium-spring-green|spring-green|medium-sea-green|sea-green|forest-green|green|dark-green|yellow-green|olive-drab|olive|dark-olive-green|medium-aquamarine|dark-sea-green|light-sea-green|dark-cyan|teal|aqua|cyan|light-cyan|pale-turquoise|aquamarine|turquoise|medium-turquoise|dark-turquoise|cadet-blue|steel-blue|light-steel-blue|powder-blue|light-blue|sky-blue|light-sky-blue|deep-sky-blue|dodger-blue|cornflower-blue|royal-blue|blue|medium-blue|dark-blue|navy|midnight-blue|cornsilk|blanched-almond|bisque|navajo-white|wheat|burlywood|tan|rosy-brown|sandy-brown|goldenrod|dark-goldenrod|peru|chocolate|saddle-brown|sienna|brown|maroon|white|snow|honeydew|mintcream|azure|alice-blue|ghost-white|white-smoke|seashell|beige|oldlace|floral-white|ivory|antique-white|linen|lavenderblush|mistyrose|gainsboro|light-gray|silver|dark-gray|gray|dim-gray|light-slate-gray|slate-gray|dark-slate-gray) *" "l")
  (" *(microscopic|tiny|small|normal|big|large|huge|gigantic) *" "nt")
  (" *(bold|italic|underline|strikethrough|subtext|supertext|spoiler) *" "nb")
  (" *\\w[-\\w+.]*://[\\w$\\-_.+!*'(&/:;=?@z%#\\\\]+ *" "s")
  ("( *)([^, )]+)( [^,)]+)?" (groups "w" "nf" "s"))
  ("." ""))
 ("dashes"
  ("-{2,3}" ""))
 ("embed"
  ("(\\[ )([^ ]+)( )([^,]+)" (groups "k" "nf" "w" "s") (push "embed-options")))
 ("embed-options"
  ("\\\\." "")
  ("," "p")
  ("\\]?$" "k" (pop 1))
  ("( *)([^, \\]]+)([^,\\]]+)?" (groups "w" "nf" "s"))
  ("." ""))
 ("escapes"
  ("\\\\." ""))
 ("footnote"
  ("(\\[)([0-9]+)(\\])" (groups "k" "nv" "k") (push "inline")))
 ("footnote-reference"
  ("(\\[)([0-9]+)(\\])" (groups "k" "nv" "k")))
 ("header"
  ("(# )(.*)$" (groups "k" "gh") (push "inline"))
  ("(##+)(.*)$" (groups "k" "gu") (push "inline")))
 ("horizontal-rule"
  ("(==+)$" "l"))
 ("inline"
  ("" #f (include "escapes"))
  ("" #f (include "dashes"))
  ("" #f (include "newline"))
  ("" #f (include "italic"))
  ("" #f (include "underline"))
  ("" #f (include "bold"))
  ("" #f (include "strikethrough"))
  ("" #f (include "code"))
  ("" #f (include "compound"))
  ("" #f (include "footnote-reference"))
  ("" #f (include "subtext"))
  ("" #f (include "subtext"))
  ("" #f (include "url"))
  ("." "")
  ("\\n" "w" (pop 1)))
 ("inline-blockquote"
  ("^(   +)(\\| )(.*$)" (groups "w" "k" "gi"))
  ("" #f (pop 1)))
 ("instruction"
  ("(! )([^ ]+)(.+?)$" (groups "k" "nf" "nv")))
 ("italic"
  ("(//)(.*?)(\\1)" (groups "k" "ge" "k")))
 ("newline"
  ("-/-" "w"))
 ("ordered-list"
  ("([0-9]+\\.)" "k"))
 ("paragraph"
  (" *" "w" (push "inline")))
 ("root"
  ("" #f (include "block")))
 ("strikethrough"
  ("(<-)(.*?)(->)" (groups "k" "gd" "k")))
 ("subtext"
  ("(v\\()(.*?)(\\))" (groups "k" (self "inline") "k")))
 ("supertext"
  ("(\\^\\()(.*?)(\\))" (groups "k" (self "inline") "k")))
 ("underline"
  ("(__)(.*?)(\\1)" (groups "k" "gl" "k")))
 ("unordered-list"
  ("(- )" "k"))
 ("url"
  ("\\w[-\\w+.]*://[\\w\\$\\-_.+!*'()&,/:;=?@z%#\\\\]+" "s")))
