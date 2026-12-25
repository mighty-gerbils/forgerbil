;; HTTP, from Chroma (MIT, Alec Thomas and others)
(rules "s" #f
 ("content"
  (".+" "g"))
 ("headers"
  ("([^\\s:]+)( *)(:)( *)([^\\r\\n]+)(\\r?\\n|\\Z)" (groups "n" "" "o" "" "l" ""))
  ("([\\t ]+)([^\\r\\n]+)(\\r?\\n|\\Z)" (groups "" "l" ""))
  ("\\r?\\n" "" (push "content")))
 ("root"
  ("(GET|POST|PUT|DELETE|HEAD|OPTIONS|TRACE|PATCH|CONNECT)( +)([^ ]+)( +)(HTTP)(/)([123](?:\\.[01])?)(\\r?\\n|\\Z)" (groups "nf" "" "nn" "" "kr" "o" "m" "") (push "headers"))
  ("(HTTP)(/)([123](?:\\.[01])?)( +)(\\d{3})( *)([^\\r\\n]*)(\\r?\\n|\\Z)" (groups "kr" "o" "m" "" "m" "" "ne" "") (push "headers"))))
