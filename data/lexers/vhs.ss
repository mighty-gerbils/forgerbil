;; VHS, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("root"
  ("(Output)(\\s+)(.*)(\\s+)" (groups "k" "w" "s" "w"))
  ("\\b(Set|Type|Left|Right|Up|Down|Backspace|Enter|Tab|Space|Ctrl|Sleep|Hide|Show|Escape)\\b" "k")
  ("\\b(FontFamily|FontSize|Framerate|Height|Width|Theme|Padding|TypingSpeed|PlaybackSpeed|LineHeight|Framerate|LetterSpacing)\\b" "nb")
  ("#.*(\\S|$)" "c")
  ("(?s)\".*\"" "s2")
  ("(?s)'.*'" "s1")
  ("(@|\\+)" "p")
  ("\\d+" "m")
  ("\\s+" "w")
  ("(ms|s)" "")))
