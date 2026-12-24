#!/usr/bin/env gxi
;;; build.ss compile. With FORGERBIL_MODULES=1 only the modules, not the program: half a minute less.
(import :std/build-script)
(def modules
  '("src/template/value" "src/template/parse" "src/template/escape" "src/template/render"
    "src/server/glob" "src/server/settings" "src/server/locale" "src/server/postgres" "src/server/db" "src/server/git" (gxc: "src/server/password" "-ld-options" "-lcrypto") "src/server/helpers" "src/server/model" "src/server/protection" "src/server/multipart" "src/server/web" "src/server/smtp" "src/server/outside" "src/server/captcha" "src/server/mail" "src/server/api" "src/server/page" "src/server/activity" "src/server/language" "src/server/odd" "src/server/sanitize" "src/server/markup" "src/server/repo" "src/server/diff" "src/server/commits" "src/server/issues" "src/server/issue-view" "src/server/pulls" "src/server/issue-write" "src/server/issue-forms" "src/server/issue-sets" "src/server/pushes" "src/server/merges" "src/server/reviews" "src/server/api-objects" "src/server/api-read" "src/server/api-write" "src/server/api-pulls" "src/server/code-write" "src/server/releases" "src/server/api-code" "src/server/archives" "src/server/api-releases" "src/server/api-notify" "src/server/orgs" "src/server/api-orgs" "src/server/accounts" "src/server/settings-pages" "src/server/signing" "src/server/api-keys" "src/server/release-pages" "src/server/protection-pages" "src/server/api-protection" "src/server/ssh" "src/server/main"))
(defbuild-script
  (if (getenv "FORGERBIL_MODULES" #f) modules
    (append (reverse (cdr (reverse modules))) '((exe: "src/server/main" bin: "forgerbil")))))
