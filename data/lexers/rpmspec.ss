;; RPMSpec, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("basic"
  ("" #f (include "macro"))
  ("(?i)^(Name|Version|Release|Epoch|Summary|Group|License|Packager|Vendor|Icon|URL|Distribution|Prefix|Patch[0-9]*|Source[0-9]*|Requires\\(?[a-z]*\\)?|[a-z]+Req|Obsoletes|Suggests|Provides|Conflicts|Build[a-z]+|[a-z]+Arch|Auto[a-z]+)(:)(.*)$" (groups "gh" "p" (self "root")))
  ("^%description" "nd" (push "description"))
  ("^%changelog" "nd" (push "changelog"))
  ("^(%(?:package|prep|build|install|clean|check|pre[a-z]*|post[a-z]*|trigger[a-z]*|files))(.*)$" (groups "nd" ""))
  ("%(attr|defattr|dir|doc(?:dir)?|setup|config(?:ure)?|make(?:install)|ghost|patch[0-9]+|find_lang|exclude|verify)" "k")
  ("" #f (include "interpol"))
  ("'.*?'" "s1")
  ("\"" "s2" (push "string"))
  ("\\s+" "w")
  ("." ""))
 ("changelog"
  ("\\*.*$" "gu")
  ("^(%(?:package|prep|build|install|clean|check|pre[a-z]*|post[a-z]*|trigger[a-z]*|files))(.*)$" (groups "nd" "") (pop 1))
  ("\\s+" "w")
  ("." ""))
 ("description"
  ("^(%(?:package|prep|build|install|clean|check|pre[a-z]*|post[a-z]*|trigger[a-z]*|files))(.*)$" (groups "nd" "") (pop 1))
  ("\\s+" "w")
  ("." ""))
 ("interpol"
  ("%\\{?__[a-z_]+\\}?" "nf")
  ("%\\{?_([a-z_]+dir|[a-z_]+path|prefix)\\}?" "kp")
  ("%\\{\\?\\w+\\}" "nv")
  ("\\$\\{?RPM_[A-Z0-9_]+\\}?" "vg")
  ("%\\{[a-zA-Z]\\w+\\}" "kc"))
 ("macro"
  ("%define.*$" "cp")
  ("%\\{\\!\\?.*%define.*\\}" "cp")
  ("(%(?:if(?:n?arch)?|else(?:if)?|endif))(.*)$" (groups "cp" "")))
 ("root"
  ("#.*$" "c")
  ("" #f (include "basic")))
 ("string"
  ("\"" "s2" (pop 1))
  ("\\\\([\\\\abfnrtv\"\\']|x[a-fA-F0-9]{2,4}|[0-7]{1,3})" "se")
  ("" #f (include "interpol"))
  ("." "s2")))
