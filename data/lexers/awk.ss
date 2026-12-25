;; Awk, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("badregex"
  ("\\n" "" (pop 1)))
 ("commentsandwhitespace"
  ("\\s+" "")
  ("#.*$" "c1"))
 ("root"
  ("^(?=\\s|/)" "" (push "slashstartsregex"))
  ("" #f (include "commentsandwhitespace"))
  ("\\+\\+|--|\\|\\||&&|in\\b|\\$|!?~|\\|&|(\\*\\*|[-<>+*%\\^/!=|])=?" "o" (push "slashstartsregex"))
  ("[{(\\[;,]" "p" (push "slashstartsregex"))
  ("[})\\].]" "p")
  ("(break|continue|do|while|exit|for|if|else|return|switch|case|default)\\b" "k" (push "slashstartsregex"))
  ("function\\b" "kd" (push "slashstartsregex"))
  ("(atan2|cos|exp|int|log|rand|sin|sqrt|srand|gensub|gsub|index|length|match|split|patsplit|sprintf|sub|substr|tolower|toupper|close|fflush|getline|next(file)|print|printf|strftime|systime|mktime|delete|system|strtonum|and|compl|lshift|or|rshift|asorti?|isarray|bindtextdomain|dcn?gettext|@(include|load|namespace))\\b" "kr")
  ("(ARGC|ARGIND|ARGV|BEGIN(FILE)?|BINMODE|CONVFMT|ENVIRON|END(FILE)?|ERRNO|FIELDWIDTHS|FILENAME|FNR|FPAT|FS|IGNORECASE|LINT|NF|NR|OFMT|OFS|ORS|PROCINFO|RLENGTH|RS|RSTART|RT|SUBSEP|TEXTDOMAIN)\\b" "nb")
  ("[@$a-zA-Z_]\\w*" "nx")
  ("[0-9][0-9]*\\.[0-9]+([eE][0-9]+)?[fd]?" "mf")
  ("0x[0-9a-fA-F]+" "mh")
  ("[0-9]+" "mi")
  ("\"(\\\\\\\\|\\\\\"|[^\"])*\"" "s2")
  ("'(\\\\\\\\|\\\\'|[^'])*'" "s1"))
 ("slashstartsregex"
  ("" #f (include "commentsandwhitespace"))
  ("/(\\\\.|[^[/\\\\\\n]|\\[(\\\\.|[^\\]\\\\\\n])*])+/\\B" "sr" (pop 1))
  ("(?=/)" "" (push "#pop" "badregex"))
  ("" #f (pop 1))))
