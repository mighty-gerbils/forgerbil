#!/bin/sh
# names.sh DIR: in the pages and words taken out of Forgejo's image (DIR/templates, DIR/options, DIR/public) this program is called Forgerbil. For the image.
# Forgejo stays where it means Forgejo: its runner, a server somebody comes from or sends to, its versions. So do names that others read: keys, addresses, headers, .forgejo/.
set -e
cd "$1"
say='s/Forgejo([ -]?[Rr]unner)/For@gejo\1/g; s/([Rr]unner[a-z]* (de |pro )?)Forgejo/\1For@gejo/g; s/Forgejo/Forgerbil/g; s/For@gejo/Forgejo/g'
stay='migrate\.forgejo\.|web_hook_name_forgejo|config\.app_ver|new_(major|minor)_version_hint|update_checker_error|enable_update_checker_helper|license_desc'
find options/locale options/locale_next -type f \( -name '*.ini' -o -name '*.json' \) -exec sed -i -E "/^[[:space:]\"]*[a-z0-9_.]*($stay)/!{/report_message/s/Codeberg/git.cons.io/g; $say;}" {} +
cd templates
sed -i 's#<title>Forgejo API#<title>Forgerbil API#' swagger/ui.tmpl swagger/forgejo-ui.tmpl
sed -i 's/Forgejo/Forgerbil/g' admin/auth/edit.tmpl admin/auth/source/ldap.tmpl admin/auth/source/oauth.tmpl repo/settings/options.tmpl repo/settings/push_mirror_sync_modal.tmpl webhook/new/discord.tmpl webhook/new/packagist.tmpl webhook/new/slack.tmpl
sed -i 's/forgejo/forgerbil/g' package/content/cargo.tmpl package/content/conan.tmpl package/content/cran.tmpl package/content/debian.tmpl
sed -i 's/next\.forgejo\.org/git.example.com/g' install.tmpl
sed -i 's#https://codeberg\.org/forgejo/forgejo/issues#https://git.cons.io/mighty-gerbils/forgerbil/issues#' status/500.tmpl
sed -i -E 's/the Forgejo (API|application)/the Forgerbil \1/g; s/"Forgejo API"/"Forgerbil API"/g' swagger/v1_json.tmpl
sed -i 's#{{svg "gitea-forgejo" 32}}#<img width="32" height="32" src="{{AssetUrlPrefix}}/img/logo.svg" alt="">#' user/settings/authorized_integrations.tmpl
sed -i -E 's/Forgejo (REST API|API)/Forgerbil \1/; s/more about Forgejo/more about Forgerbil/; s#email: contact@forgejo\.org#url: https://git.cons.io/mighty-gerbils/forgerbil#' ../public/assets/forgejo/api.v1.yml
