;; Meson, from Chroma (MIT, Alec Thomas and others)
(rules "m" #f
 ("builtins"
  ("(?<!\\.)(add_project_link_arguments|add_global_link_arguments|add_project_arguments|add_global_arguments|include_directories|configuration_data|declare_dependency|install_headers|both_libraries|install_subdir|add_test_setup|configure_file|static_library|shared_library|custom_target|add_languages|shared_module|set_variable|get_variable|find_library|find_program|build_target|install_data|environment|is_disabler|run_command|subdir_done|install_man|is_variable|subproject|dependency|join_paths|get_option|executable|generator|benchmark|disabler|project|message|library|summary|vcs_tag|warning|assert|subdir|range|files|error|test|jar)\\b" "nb")
  ("(?<!\\.)import\\b" "nn"))
 ("expr"
  ("(in|and|or|not)\\b" "ow")
  ("(\\*=|/=|%=|\\+]=|-=|==|!=|\\+|-|=)" "o")
  ("[\\[\\]{}:().,?]" "p")
  ("(false|true)\\b" "kc")
  ("" #f (include "builtins"))
  ("(target_machine|build_machine|host_machine|meson)\\b" "vm"))
 ("keywords"
  ("(endforeach|continue|foreach|break|endif|else|elif|if)\\b" "k"))
 ("root"
  ("#.*?$" "c")
  ("'''.*'''" "s1")
  ("[1-9][0-9]*" "mi")
  ("0o[0-7]+" "mo")
  ("0x[a-fA-F0-9]+" "mh")
  ("" #f (include "string"))
  ("" #f (include "keywords"))
  ("" #f (include "expr"))
  ("[a-zA-Z_][a-zA-Z_0-9]*" "n")
  ("\\s+" "w"))
 ("string"
  ("[']{3}([']{0,2}([^\\\\']|\\\\(.|\\n)))*[']{3}" "s")
  ("'.*?(?<!\\\\)(\\\\\\\\)*?'" "s")))
