;; Docker, from Chroma (MIT, Alec Thomas and others)
(rules "mi" #f
 ("root"
  ("#.*" "c")
  ("(ONBUILD)((?:\\s*\\\\?\\s*))" (groups "k" (using "Bash")))
  ("(HEALTHCHECK)((?:(?:\\s*\\\\?\\s*)--\\w+=\\w+(?:\\s*\\\\?\\s*))*)" (groups "k" (using "Bash")))
  ("(VOLUME|ENTRYPOINT|CMD|SHELL)((?:\\s*\\\\?\\s*))(\\[.*?\\])" (groups "k" (using "Bash") (using "JSON")))
  ("(LABEL|ENV|ARG)((?:(?:\\s*\\\\?\\s*)\\w+=\\w+(?:\\s*\\\\?\\s*))*)" (groups "k" (using "Bash")))
  ("((?:FROM|MAINTAINER|EXPOSE|WORKDIR|USER|STOPSIGNAL)|VOLUME)\\b(\\s)([\\S]*)\\b(?:(\\s)(AS)\\b(\\s)([\\S]*))?\\b" (groups "k" "w" "s" "w" "k" "w" "s"))
  ("((?:RUN|CMD|ENTRYPOINT|ENV|ARG|LABEL|ADD|COPY))" "k")
  ("(.*\\\\\\n)*.+" (using "Bash"))))
