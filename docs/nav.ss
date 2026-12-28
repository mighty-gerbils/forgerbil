;; The manual's pages, in their order: what `make doc` writes and what a server shows at /-/help (src/text/manual.ss).
;; "x" is docs/x.md; ("x" file) another file; ("x" file part) the part of it below that heading.
("Forgerbil"
 ("Start"
  ("index" "docs/README.md")
  ("installing" "README.md" "Installing it")
  "first-steps")
 ("Using it"
  "repositories" "git" "issues" "pull-requests" "releases" "wikis" "projects" "organisations" "actions" "packages" "large-files" "mirrors" "webhooks" "account" "tokens" "api" "private-reports")
 ("Running it"
  "settings"
  ("command-line" "README.md" "The command line")
  "service" "proxy" "ssh" "postgresql" "mail" "storage" "sign-in-services" "sign-in-provider" "runners" "limits"
  "backup" "upgrading"
  ("replacing-a-forgejo" "README.md" "Replacing a Forgejo")
  "security")
 ("What differs"
  "differences"
  ("all-differences" "AGENTS.md" "Not there yet, and what differs")))
