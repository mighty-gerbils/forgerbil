;; QBasic, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("declarations"
  ("\\b(DATA|LET)(?=\\(|\\b)" "kd"))
 ("functions"
  ("\\b(ABS|ASC|ATN|CDBL|CHR\\$|CINT|CLNG|COMMAND\\$|COS|CSNG|CSRLIN|CVD|CVDMBF|CVI|CVL|CVS|CVSMBF|DATE\\$|ENVIRON\\$|EOF|ERDEV|ERDEV\\$|ERL|ERR|EXP|FILEATTR|FIX|FRE|FREEFILE|HEX\\$|INKEY\\$|INP|INPUT\\$|INSTR|INT|IOCTL\\$|LBOUND|LCASE\\$|LEFT\\$|LEN|LOC|LOF|LOG|LPOS|LTRIM\\$|MID\\$|MKD\\$|MKDMBF\\$|MKI\\$|MKL\\$|MKS\\$|MKSMBF\\$|OCT\\$|PEEK|PEN|PLAY|PMAP|POINT|POS|RIGHT\\$|RND|RTRIM\\$|SADD|SCREEN|SEEK|SETMEM|SGN|SIN|SPACE\\$|SPC|SQR|STICK|STR\\$|STRIG|STRING\\$|TAB|TAN|TIME\\$|TIMER|UBOUND|UCASE\\$|VAL|VARPTR|VARPTR\\$|VARSEG)(?=\\(|\\b)" "kr"))
 ("keywords"
  ("\\b(ACCESS|ALIAS|ANY|APPEND|AS|BASE|BINARY|BYVAL|CASE|CDECL|DOUBLE|ELSE|ELSEIF|ENDIF|INTEGER|IS|LIST|LOCAL|LONG|LOOP|MOD|NEXT|OFF|ON|OUTPUT|RANDOM|SIGNAL|SINGLE|STEP|STRING|THEN|TO|UNTIL|USING|WEND)\\b" "k"))
 ("metacommands"
  ("\\b(\\$DYNAMIC|\\$INCLUDE|\\$STATIC)(?=\\(|\\b)" "kc"))
 ("operators"
  ("\\b(AND|EQV|IMP|NOT|OR|XOR)(?=\\(|\\b)" "ow"))
 ("root"
  ("\\n+" "")
  ("\\s+" "w")
  ("^(\\s*)(\\d*)(\\s*)(REM .*)$" (groups "w" "nl" "w" "c1"))
  ("^(\\s*)(\\d+)(\\s*)" (groups "w" "nl" "w"))
  ("(?=[\\s]*)(\\w+)(?=[\\s]*=)" "vg")
  ("(?=[^\"]*)\\'.*$" "c1")
  ("\"[^\\n\"]*\"" "s2")
  ("(END)(\\s+)(FUNCTION|IF|SELECT|SUB)" (groups "kr" "w" "kr"))
  ("(DECLARE)(\\s+)([A-Z]+)(\\s+)(\\S+)" (groups "kd" "w" "nv" "w" "n"))
  ("(DIM)(\\s+)(SHARED)(\\s+)([^\\s(]+)" (groups "kd" "w" "nv" "w" "vg"))
  ("(DIM)(\\s+)([^\\s(]+)" (groups "kd" "w" "vg"))
  ("^(\\s*)([a-zA-Z_]+)(\\s*)(\\=)" (groups "w" "vg" "w" "o"))
  ("(GOTO|GOSUB)(\\s+)(\\w+\\:?)" (groups "kr" "w" "nl"))
  ("(SUB)(\\s+)(\\w+\\:?)" (groups "kr" "w" "nl"))
  ("" #f (include "declarations"))
  ("" #f (include "functions"))
  ("" #f (include "metacommands"))
  ("" #f (include "operators"))
  ("" #f (include "statements"))
  ("" #f (include "keywords"))
  ("[a-zA-Z_]\\w*[$@#&!]" "vg")
  ("[a-zA-Z_]\\w*\\:" "nl")
  ("\\-?\\d*\\.\\d+[@|#]?" "mf")
  ("\\-?\\d+[@|#]" "mf")
  ("\\-?\\d+#?" "il")
  ("\\-?\\d+#?" "mi")
  ("!=|==|:=|\\.=|<<|>>|[-~+/\\\\*%=<>&^|?:!.]" "o")
  ("[\\[\\]{}(),;]" "p")
  ("[\\w]+" "vg"))
 ("statements"
  ("\\b(BEEP|BLOAD|BSAVE|CALL|CALL\\ ABSOLUTE|CALL\\ INTERRUPT|CALLS|CHAIN|CHDIR|CIRCLE|CLEAR|CLOSE|CLS|COLOR|COM|COMMON|CONST|DATA|DATE\\$|DECLARE|DEF\\ FN|DEF\\ SEG|DEFDBL|DEFINT|DEFLNG|DEFSNG|DEFSTR|DEF|DIM|DO|LOOP|DRAW|END|ENVIRON|ERASE|ERROR|EXIT|FIELD|FILES|FOR|NEXT|FUNCTION|GET|GOSUB|GOTO|IF|THEN|INPUT|INPUT\\ \\#|IOCTL|KEY|KEY|KILL|LET|LINE|LINE\\ INPUT|LINE\\ INPUT\\ \\#|LOCATE|LOCK|UNLOCK|LPRINT|LSET|MID\\$|MKDIR|NAME|ON\\ COM|ON\\ ERROR|ON\\ KEY|ON\\ PEN|ON\\ PLAY|ON\\ STRIG|ON\\ TIMER|ON\\ UEVENT|ON|OPEN|OPEN\\ COM|OPTION\\ BASE|OUT|PAINT|PALETTE|PCOPY|PEN|PLAY|POKE|PRESET|PRINT|PRINT\\ \\#|PRINT\\ USING|PSET|PUT|PUT|RANDOMIZE|READ|REDIM|REM|RESET|RESTORE|RESUME|RETURN|RMDIR|RSET|RUN|SCREEN|SEEK|SELECT\\ CASE|SHARED|SHELL|SLEEP|SOUND|STATIC|STOP|STRIG|SUB|SWAP|SYSTEM|TIME\\$|TIMER|TROFF|TRON|TYPE|UEVENT|UNLOCK|VIEW|WAIT|WHILE|WEND|WIDTH|WINDOW|WRITE)\\b" "kr")))
