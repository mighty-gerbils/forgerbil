;; WebVTT, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("comment"
  ("^NOTE( |\\t|\\r?\\n)((?!-->)[\\s\\S])*?(?:(\\r?\\n){2}|\\Z)" "c"))
 ("cue-payload"
  ("(\\r?\\n){2,}" "" (pop 2))
  ("[^<&]+?" "")
  ("&(#\\d+|#x[0-9A-Fa-f]+|[a-zA-Z0-9]+);" "")
  ("(?=<)" "" (push "cue-span-tag")))
 ("cue-settings-list"
  ("[ \\t]+" "")
  ("(vertical)(:)?(rl|lr)?" (groups "k" "p" "kc"))
  ("(line)(:)?(?:(?:((?:[1-9]?\\d|100)(?:\\.\\d+)?)(%)|(-?\\d+))(?:(,)(start|center|end))?)?" (groups "k" "p" "l" "kt" "l" "p" "kc"))
  ("(position)(:)?(?:(?:((?:[1-9]?\\d|100)(?:\\.\\d+)?)(%)|(-?\\d+))(?:(,)(line-left|center|line-right))?)?" (groups "k" "p" "l" "kt" "l" "p" "kc"))
  ("(size)(:)?(?:((?:[1-9]?\\d|100)(?:\\.\\d+)?)(%))?" (groups "k" "p" "l" "kt"))
  ("(align)(:)?(start|center|end|left|right)?" (groups "k" "p" "kc"))
  ("(region)(:)?((?![^\\r\\n]*-->(?=[ \\t]+?))[^ \\t\\r\\n]+)?" (groups "k" "p" "l"))
  ("(?=\\r?\\n)" #f (push "cue-payload")))
 ("cue-span-classes"
  ("(\\.)([^ \\t\\n\\r&<>\\.]+)" (groups "p" "nt")))
 ("cue-span-classes-with-annotations"
  ("" #f (include "cue-span-classes"))
  ("(?=[ \\t])" #f (push "cue-span-start-tag-annotations")))
 ("cue-span-classes-without-annotations"
  ("" #f (include "cue-span-classes"))
  ("(?=>)" #f (pop 2)))
 ("cue-span-start-tag-annotations"
  ("[ \\t](?:[^\\n\\r&>]|&(?:#\\d+|#x[0-9A-Fa-f]+|[a-zA-Z0-9]+);)+" "")
  ("(?=>)" "" (pop 3)))
 ("cue-span-start-tag-name"
  ("(c|i|b|u|ruby|rt)|((?:\\d{2}:)?(?:[0-5][0-9]):(?:[0-5][0-9])\\.\\d{3})" (groups "nt" "ld") (push "cue-span-classes-without-annotations"))
  ("v|lang" "nt" (push "cue-span-classes-with-annotations")))
 ("cue-span-tag"
  ("<(?=c|i|b|u|ruby|rt|v|lang|(?:\\d{2}:)?(?:[0-5][0-9]):(?:[0-5][0-9])\\.\\d{3})" "p" (push "cue-span-start-tag-name"))
  ("(</)(c|i|b|u|ruby|rt|v|lang)" (groups "p" "nt"))
  (">" "p" (pop 1)))
 ("cues"
  ("(?:((?!-->)[^\\r\\n]+)?(\\r?\\n))?((?:\\d{2}:)?(?:[0-5][0-9]):(?:[0-5][0-9])\\.\\d{3})([ \\t]+)(-->)([ \\t]+)((?:\\d{2}:)?(?:[0-5][0-9]):(?:[0-5][0-9])\\.\\d{3})([ \\t]*)" (groups "n" "" "ld" "" "o" "" "ld" "") (push "cue-settings-list"))
  ("" #f (include "comment")))
 ("region-settings-list"
  ("(?: |\\t|\\r?\\n(?!\\r?\\n))+" "")
  ("(?:\\r?\\n){2}" "" (pop 1))
  ("(id)(:)(?!-->)(\\S+)" (groups "k" "p" "l"))
  ("(width)(:)((?:[1-9]?\\d|100)(?:\\.\\d+)?)(%)" (groups "k" "p" "l" "kt"))
  ("(lines)(:)(\\d+)" (groups "k" "p" "l"))
  ("(regionanchor|viewportanchor)(:)((?:[1-9]?\\d|100)(?:\\.\\d+)?)(%)(,)((?:[1-9]?\\d|100)(?:\\.\\d+)?)(%)" (groups "k" "p" "l" "kt" "p" "l" "kt"))
  ("(scroll)(:)(up)" (groups "k" "p" "kc")))
 ("root"
  ("(\\AWEBVTT)((?:[ \\t][^\\r\\n]*)?(?:\\r?\\n){2,})" (groups "k" ""))
  ("(^REGION)([ \\t]*$)" (groups "k" "") (push "region-settings-list"))
  ("(^STYLE)([ \\t]*$)((?:(?!-->)[\\s\\S])*?)((?:\\r?\\n){2})" (groups "k" "" (using "CSS") ""))
  ("" #f (include "comment"))
  ("(?=((?![^\\r\\n]*-->)[^\\r\\n]*\\r?\\n)?(\\d{2}:)?(?:[0-5][0-9]):(?:[0-5][0-9])\\.\\d{3}[ \\t]+-->[ \\t]+(\\d{2}:)?(?:[0-5][0-9]):(?:[0-5][0-9])\\.\\d{3})" #f (push "cues"))))
