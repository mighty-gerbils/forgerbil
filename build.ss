#!/usr/bin/env gxi
;;; build.ss compile. With FORGERBIL_STATIC=1 a program that needs no library of the system's. With FORGERBIL_FIRST=20 the first twenty modules: a build that fails keeps nothing, so a long one goes in steps. With FORGERBIL_MODULES=1 only the modules, not the program: half a minute less.
(import :std/build-script)
(def static? (getenv "FORGERBIL_STATIC" #f))
(def zstd (if static? "-lzstd" "-l:libzstd.so.1"))
(def modules
  `("src/text/lists" "src/text/patterns" "src/text/submodules" "src/text/gunzip" "src/template/value" "src/template/parse" "src/template/escape" "src/template/render" "src/server/glob" "src/server/places" "src/server/settings" "src/server/way-out" "src/server/storage-settings" "src/server/unserved"
    "src/server/locale" "src/server/postgres" "src/server/db" "src/server/events" "src/server/git-hooks" "src/server/git" "src/server/holding" "src/server/editorconfig"
    "src/server/graph" (gxc: "src/server/password" "-ld-options" "-lcrypto -lcrypt") (gxc: "src/server/sealed" "-ld-options" "-lcrypto") "src/server/cbor" "src/server/qr" "src/server/png"
    "src/server/identicon" "src/server/helpers" "src/server/choices" "src/server/model" "src/actions/yaml-tree" "src/server/funding" "src/server/reports" "src/server/openpgp" "src/server/own-key" "src/server/signatures" "src/server/quota"
    "src/server/odd" "src/highlight/regex" "src/highlight/lexer" "src/highlight/linguist" "src/text/manual" "src/server/colours" "src/server/diff" "src/server/csv"
    "src/server/protection" "src/server/multipart" "src/server/web" "src/server/vulnerabilities" "src/server/will-sign" "src/server/upgrade" "src/server/tasks" "src/server/s3" "src/server/storage" "src/server/files" "src/server/smtp"
    "src/server/outside" "src/server/captcha" "src/server/mail" "src/server/page" "src/server/storage-page" "src/server/language" "src/server/code-index"
    "src/text/bounded" "src/server/sanitize" "src/server/org-entities" "src/server/org" "src/text/reply" "src/text/html-text" "src/text/mime" "src/server/markup" "src/server/terminal" "src/server/renderers" "src/server/webauthn" "src/server/factors" "src/server/mirror-rows" (gxc: "src/server/jwt" "-ld-options" "-lcrypto") "src/server/pgp-sign"
    "src/server/lfs" "src/server/oauth" "src/server/api" "src/server/repo" "src/server/activity" "src/server/yaml"
    "src/server/templates" "src/server/commits" "src/server/projects" "src/server/issues" "src/server/issue-view" "src/server/pulls"
    "src/server/issue-write" "src/server/issue-forms" "src/server/issue-work" "src/server/issue-sets" "src/server/pushes" "src/server/merges" "src/server/agit"
    "src/server/reviews" "src/server/code-owners" "src/server/api-objects" "src/server/api-read" "src/server/api-write" "src/server/api-pulls" "src/server/code-write"
    "src/server/releases" "src/server/api-code" "src/server/archives" "src/server/api-releases" "src/server/api-files" "src/server/webhooks"
    "src/server/sourcehut" "src/server/hook-formats" "src/server/hook-sender" "src/server/api-notify" "src/server/orgs" "src/server/accounts" "src/server/invitations" "src/server/expand" "src/server/repositories"
    "src/server/api-orgs" "src/server/api-repos" "src/server/packages" "src/server/registry" "src/server/big-json" "src/server/npm" "src/server/container"
    (gxc: "src/server/zstd" "-ld-options" ,zstd) (gxc: "src/server/gzip-part" "-ld-options" "-lz") "src/server/unpack" "src/server/registries" "src/server/package-rules" "src/server/cargo" "src/server/more-registries" "src/server/nuget" "src/server/rpm" "src/server/signed-registries" "src/server/conan" "src/server/repo-changes"
    "src/server/people-changes" "src/server/proxied" "src/server/pictures" "src/server/ldap" "src/server/sources" "src/server/providers" "src/server/gpg-keys" "src/server/settings-pages" "src/server/hook-pages" "src/server/oauth-pages"
    "src/server/create-pages" "src/server/api-git" "src/actions/expressions" "src/actions/jobs" "src/server/action-values"
    "src/server/action-runs" "src/actions/protobuf" "src/server/action-logs" "src/server/action-tasks" "src/server/runner-api" "src/server/integrations" "src/server/integration-pages"
    "src/server/action-settings" "src/server/org-pages" "src/server/openid" "src/server/security-pages" "src/server/signing" "src/server/source-pages" "src/server/provider-pages" "src/server/openid-pages" "src/server/api-keys" "src/server/release-pages"
    "src/server/imap" "src/server/incoming" "src/server/letters" "src/server/code-search" "src/server/people-pages" "src/server/issue-extras" "src/server/small-pages" "src/server/help" "src/server/project-pages" "src/server/package-pages" "src/server/api-packages" "src/server/own-pages"
    "src/server/protection-pages" "src/server/keeping" "src/server/remotes" "src/server/forges" "src/server/onedev" "src/server/codebase" "src/server/pagure" "src/server/bitbucket" "src/server/brought" "src/server/lfs-away" "src/server/mirrors" "src/server/adopt" "src/server/migrate-pages" "src/server/lfs-pages" "src/server/repo-settings"
    "src/server/api-repo-settings" "src/server/report-pages" "src/server/vulnerability-pages" "src/server/programs" "src/server/admin-pages" "src/server/api-people" "src/server/api-admin" "src/server/api-quota" "src/server/api-pictures"
    "src/server/api-protection" "src/server/api-hooks" "src/server/flags" "src/server/editor-pages" "src/server/api-issue-work" "src/server/code-pages" "src/server/wiki"
    "src/server/api-wiki" "src/server/ssh" "src/server/api-mirrors" "src/actions/matching" "src/actions/zones" "src/actions/cron"
    "src/server/action-events" "src/server/action-pages" "src/server/api-actions" "src/server/action-told" "src/draw/font" "src/draw/canvas" "src/server/cards" "src/server/fresh" "src/server/archive-write" "src/server/dump-sql" "src/server/command-line" "src/server/dump" "src/server/doctor" "src/server/source-commands" "src/server/stopping" "src/server/manage" "src/server/other-commands" "src/server/commands" "src/server/edges" "src/server/main"))
(def (up-to n l) (if (or (zero? n) (null? l)) [] (cons (car l) (up-to (- n 1) (cdr l)))))
(defbuild-script
  (cond
    ((getenv "FORGERBIL_FIRST" #f) => (lambda (n) (up-to (string->number n) modules)))
    ((getenv "FORGERBIL_MODULES" #f) modules)
    (else
    (append (reverse (cdr (reverse modules))) `((,(if static? static-exe: exe:) "src/server/main" bin: "forgerbil" "-ld-options" ,zstd))))))
