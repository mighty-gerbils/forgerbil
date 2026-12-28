#!/bin/sh
# names.sh DIR WORDS: in the pages and words taken out of Forgejo's image (DIR/templates, DIR/options, DIR/public) this program is called Forgerbil. For the image. WORDS: data/words-en-US.ini.
# Forgejo stays where it means Forgejo: its runner, a server somebody comes from or sends to, its versions. So do names that others read: keys, addresses, headers, .forgejo/.
set -e
words=$(realpath "$2")
cd "$1"
say='s/Forgejo([ -]?[Rr]unner)/For@gejo\1/g; s/([Rr]unner[a-z]* (de |pro )?)Forgejo/\1For@gejo/g; s/Forgejo/Forgerbil/g; s/For@gejo/Forgejo/g'
stay='migrate\.forgejo\.|web_hook_name_forgejo|config\.app_ver|new_(major|minor)_version_hint|update_checker_error|enable_update_checker_helper'
find options/locale options/locale_next -type f \( -name '*.ini' -o -name '*.json' \) -exec sed -i -E "/^[[:space:]\"]*[a-z0-9_.]*($stay)/!{/report_message/s/Codeberg/git.cons.io/g; $say;}" {} +
# words of ours, behind Forgejo's; other languages say them in English until somebody translates them
cat "$words" >> options/locale/locale_en-US.ini
cd templates
# the tab "Security" in a repository's head, before those an administrator adds. If Forgejo changes that place there is no image
grep -q '{{template "custom/extra_tabs" \.}}' repo/header.tmpl || { echo "names.sh: repo/header.tmpl has no place for the tab Security" >&2; exit 1; }
sed -i 's#{{template "custom/extra_tabs" \.}}#{{template "repo/security/tab" .}}&#' repo/header.tmpl
sed -i 's#<title>Forgejo API#<title>Forgerbil API#' swagger/ui.tmpl swagger/forgejo-ui.tmpl
sed -i 's/Forgejo/Forgerbil/g' admin/auth/edit.tmpl admin/auth/source/ldap.tmpl admin/auth/source/oauth.tmpl repo/settings/options.tmpl repo/settings/push_mirror_sync_modal.tmpl webhook/new/discord.tmpl webhook/new/packagist.tmpl webhook/new/slack.tmpl
sed -i 's/forgejo/forgerbil/g' package/content/cargo.tmpl package/content/conan.tmpl package/content/cran.tmpl package/content/debian.tmpl
sed -i 's/next\.forgejo\.org/git.example.com/g' install.tmpl
sed -i 's#https://forgejo\.org/releases/#https://git.cons.io/mighty-gerbils/forgerbil/releases#' admin/dashboard.tmpl
# "Help" leads to our manual in this server (src/server/help.ss), as all other links to Forgejo's do (docs-link in helpers.ss)
sed -i 's#{{AppDocsURL "/"}}#{{AppSubUrl}}/-/help#' base/head_navbar.tmpl
# the page to install is there before the manual is
sed -i 's#(AppDocsURL "admin/installation/docker/")#"https://git.cons.io/mighty-gerbils/forgerbil\#a-container"#' install.tmpl
sed -i 's#https://codeberg\.org/forgejo/forgejo/issues#https://git.cons.io/mighty-gerbils/forgerbil/issues#' status/500.tmpl
sed -i -E 's/the Forgejo (API|application)/the Forgerbil \1/g; s/"Forgejo API"/"Forgerbil API"/g' swagger/v1_json.tmpl
sed -i 's#{{svg "gitea-forgejo" 32}}#<img width="32" height="32" src="{{AssetUrlPrefix}}/img/logo.svg" alt="">#' user/settings/authorized_integrations.tmpl
sed -i -E 's/Forgejo (REST API|API)/Forgerbil \1/; s/more about Forgejo/more about Forgerbil/; s#email: contact@forgejo\.org#url: https://git.cons.io/mighty-gerbils/forgerbil#' ../public/assets/forgejo/api.v1.yml
