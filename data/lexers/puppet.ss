;; Puppet, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("comments"
  ("\\s*#.*$" "c")
  ("/(\\\\\\n)?[*](.|\\n)*?[*](\\\\\\n)?/" "cm"))
 ("keywords"
  ("(?i)(nagios_servicedependency|nagios_serviceescalation|nagios_hostdependency|nagios_hostescalation|nagios_serviceextinfo|nagios_contactgroup|nagios_servicegroup|ssh_authorized_key|nagios_hostextinfo|nagios_timeperiod|nagios_hostgroup|macauthorization|create_resources|inline_template|scheduled_task|nagios_contact|nagios_command|nagios_service|nagios_host|configured|versioncmp|selboolean|filebucket|shellquote|selmodule|extlookup|unmounted|interface|contained|resources|fqdn_rand|installed|mailalias|directory|subscribe|loglevel|computer|maillist|schedule|generate|template|regsubst|inherits|present|sprintf|service|stopped|running|package|realize|defined|mounted|warning|yumrepo|k5login|include|default|notice|purged|latest|router|search|sshkey|define|notify|absent|before|augeas|import|tagged|split|undef|mount|check|alert|class|audit|debug|alias|stage|elsif|false|zpool|emerg|noop|sha1|vlan|exec|fail|file|else|host|info|cron|role|link|zone|tidy|true|node|case|user|crit|err|mcx|zfs|md5|tag|if)\\b" "k"))
 ("names"
  ("[a-zA-Z_]\\w*" "na")
  ("(\\$\\S+)(\\[)(\\S+)(\\])" (groups "nv" "p" "s" "p"))
  ("\\$\\S+" "nv"))
 ("numbers"
  ("(\\d+\\.\\d*|\\d*\\.\\d+)([eE][+-]?[0-9]+)?j?" "mf")
  ("\\d+[eE][+-]?[0-9]+j?" "mf")
  ("0[0-7]+j?" "mo")
  ("0[xX][a-fA-F0-9]+" "mh")
  ("\\d+L" "il")
  ("\\d+j?" "mi"))
 ("operators"
  ("(=>|\\?|<|>|=|\\+|-|/|\\*|~|!|\\|)" "o")
  ("(in|and|or|not)\\b" "ow"))
 ("root"
  ("" #f (include "comments"))
  ("" #f (include "keywords"))
  ("" #f (include "names"))
  ("" #f (include "numbers"))
  ("" #f (include "operators"))
  ("" #f (include "strings"))
  ("[]{}:(),;[]" "p")
  ("[^\\S\\n]+" ""))
 ("strings"
  ("\"([^\"])*\"" "s")
  ("'(\\\\'|[^'])*'" "s")))
