;; R, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("builtin_symbols"
  ("(NULL|NA(_(integer|real|complex|character)_)?|letters|LETTERS|Inf|TRUE|FALSE|NaN|pi|\\.\\.(\\.|[0-9]+))(?![\\w.])" "kc")
  ("(T|F)\\b" "bp"))
 ("comments"
  ("#.*$" "c1"))
 ("keywords"
  ("(if|else|for|while|repeat|in|next|break|return|switch|function)(?![\\w.])" "kr"))
 ("numbers"
  ("0[xX][a-fA-F0-9]+([pP][0-9]+)?[Li]?" "mh")
  ("[+-]?([0-9]+(\\.[0-9]+)?|\\.[0-9]+|\\.)([eE][+-]?[0-9]+)?[Li]?" "m"))
 ("operators"
  ("<<?-|->>?|-|==|<=|>=|<|>|&&?|!=|\\|\\|?|\\?" "o")
  ("\\*|\\+|\\^|/|!|%[^%]*%|=|~|\\$|@|:{1,3}" "o"))
 ("punctuation"
  ("\\[{1,2}|\\]{1,2}|\\(|\\)|;|," "p"))
 ("root"
  ("" #f (include "keywords"))
  ("((?:`[^`\\\\]*(?:\\\\.[^`\\\\]*)*`)|(?:(?:[a-zA-z]|[_.][^0-9])[\\w_.]*))\\s*(?=\\()" "nf")
  ("" #f (include "statements"))
  ("\\{|\\}" "p")
  ("." ""))
 ("statements"
  ("" #f (include "comments"))
  ("\\s+" "")
  ("\\'" "s" (push "string_squote"))
  ("\\\"" "s" (push "string_dquote"))
  ("" #f (include "builtin_symbols"))
  ("" #f (include "valid_name"))
  ("" #f (include "numbers"))
  ("" #f (include "punctuation"))
  ("" #f (include "operators")))
 ("string_dquote"
  ("([^\"\\\\]|\\\\.)*\"" "s" (pop 1)))
 ("string_squote"
  ("([^\\'\\\\]|\\\\.)*\\'" "s" (pop 1)))
 ("valid_name"
  ("(?:`[^`\\\\]*(?:\\\\.[^`\\\\]*)*`)|(?:(?:[a-zA-z]|[_.][^0-9])[\\w_.]*)" "n")))
