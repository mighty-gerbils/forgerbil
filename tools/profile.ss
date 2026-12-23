;;; profile.ss: the server for so many seconds, then an end, for gxprof. See profile.sh.
(import :forgerbil/src/server/main)
(export (rename: run main))
(def (run seconds)
  (spawn main)
  (thread-sleep! (string->number seconds)))
