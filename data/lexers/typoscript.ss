;; TypoScript, from Chroma (MIT, Alec Thomas and others)
(rules "ms" #f
 ("comment"
  ("(?<!(#|\\'|\"))(?:#(?!(?:[a-fA-F0-9]{6}|[a-fA-F0-9]{3}))[^\\n#]+|//[^\\n]*)" "c")
  ("/\\*(?:(?!\\*/).)*\\*/" "c")
  ("(\\s*#\\s*\\n)" "c"))
 ("constant"
  ("(\\{)(\\$)((?:[\\w\\-]+\\.)*)([\\w\\-]+)(\\})" (groups "ss" "o" "no" "no" "ss"))
  ("(\\{)([\\w\\-]+)(\\s*:\\s*)([\\w\\-]+)(\\})" (groups "ss" "no" "o" "no" "ss"))
  ("(#[a-fA-F0-9]{6}\\b|#[a-fA-F0-9]{3}\\b)" "sc"))
 ("html"
  ("<\\S[^\\n>]*>" (using "TypoScriptHTMLData"))
  ("&[^;\\n]*;" "s")
  ("(_CSS_DEFAULT_STYLE)(\\s*)(\\()(?s)(.*(?=\\n\\)))" (groups "nc" "" "ss" (using "TypoScriptCSSData"))))
 ("keywords"
  ("(\\[)(?i)(browser|compatVersion|dayofmonth|dayofweek|dayofyear|device|ELSE|END|GLOBAL|globalString|globalVar|hostname|hour|IP|language|loginUser|loginuser|minute|month|page|PIDinRootline|PIDupinRootline|system|treeLevel|useragent|userFunc|usergroup|version)([^\\]]*)(\\])" (groups "ss" "no" "" "ss"))
  ("(?=[\\w\\-])(HTMLparser|HTMLparser_tags|addParams|cache|encapsLines|filelink|if|imageLinkWrap|imgResource|makelinks|numRows|numberFormat|parseFunc|replacement|round|select|split|stdWrap|strPad|tableStyle|tags|textStyle|typolink)(?![\\w\\-])" "nf")
  ("(?:(=?\\s*<?\\s+|^\\s*))(cObj|field|config|content|constants|FEData|file|frameset|includeLibs|lib|page|plugin|register|resources|sitemap|sitetitle|styles|temp|tt_[^:.\\s]*|types|xmlnews|INCLUDE_TYPOSCRIPT|_CSS_DEFAULT_STYLE|_DEFAULT_PI_VARS|_LOCAL_LANG)(?![\\w\\-])" (groups "o" "nb"))
  ("(?=[\\w\\-])(CASE|CLEARGIF|COA|COA_INT|COBJ_ARRAY|COLUMNS|CONTENT|CTABLE|EDITPANEL|FILE|FILES|FLUIDTEMPLATE|FORM|HMENU|HRULER|HTML|IMAGE|IMGTEXT|IMG_RESOURCE|LOAD_REGISTER|MEDIA|MULTIMEDIA|OTABLE|PAGE|QTOBJECT|RECORDS|RESTORE_REGISTER|SEARCHRESULT|SVG|SWFOBJECT|TEMPLATE|TEXT|USER|USER_INT)(?![\\w\\-])" "nc")
  ("(?=[\\w\\-])(ACTIFSUBRO|ACTIFSUB|ACTRO|ACT|CURIFSUBRO|CURIFSUB|CURRO|CUR|IFSUBRO|IFSUB|NO|SPC|USERDEF1RO|USERDEF1|USERDEF2RO|USERDEF2|USRRO|USR)" "nc")
  ("(?=[\\w\\-])(GMENU_FOLDOUT|GMENU_LAYERS|GMENU|IMGMENUITEM|IMGMENU|JSMENUITEM|JSMENU|TMENUITEM|TMENU_LAYERS|TMENU)" "nc")
  ("(?=[\\w\\-])(PHP_SCRIPT(_EXT|_INT)?)" "nc")
  ("(?=[\\w\\-])(userFunc)(?![\\w\\-])" "nf"))
 ("label"
  ("(EXT|FILE|LLL):[^}\\n\"]*" "s")
  ("(?![^\\w\\-])([\\w\\-]+(?:/[\\w\\-]+)+/?)(\\S*\\n)" (groups "s" "s")))
 ("literal"
  ("0x[0-9A-Fa-f]+t?" "mh")
  ("[0-9]+" "mi")
  ("(###\\w+###)" "no"))
 ("operator"
  ("[<>,:=.*%+|]" "o"))
 ("other"
  ("[\\w\"\\-!/&;]+" ""))
 ("punctuation"
  ("[,.]" "p"))
 ("root"
  ("" #f (include "comment"))
  ("" #f (include "constant"))
  ("" #f (include "html"))
  ("" #f (include "label"))
  ("" #f (include "whitespace"))
  ("" #f (include "keywords"))
  ("" #f (include "punctuation"))
  ("" #f (include "operator"))
  ("" #f (include "structure"))
  ("" #f (include "literal"))
  ("" #f (include "other")))
 ("structure"
  ("[{}()\\[\\]\\\\]" "ss"))
 ("whitespace"
  ("\\s+" "")))
