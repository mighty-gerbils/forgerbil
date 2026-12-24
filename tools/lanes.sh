#!/bin/bash
# lanes.sh: every test on the image (tools/image.sh first), in lanes at once, each with its own servers (37N8, 37N9, SSH at 38N8, 38N9), containers
# and copies of one snapshot of the reference. About two minutes. What each test said stays in ~/.cache/forgerbil-scratch/lane-out.
# Expected: markdown 26 of 40, diffs 142 of 148, organisations 481 of 492, own-orgs 466 of 476, settings 92 of 96, repo-settings 424 of 425 (the known differences in AGENTS.md); everything else without a difference.
# "no answer from … 37N9" is Forgejo closing a connection, not the port: run that test again. A lane's api-pull-writes, protection-writes or release-writes may differ under load
# (Forgejo doesn't rebase a branch that moved a moment before; downloads counted twice): run it alone on a fresh port, then nothing may differ.
# HOOKS=1 (set here): the writing tests also compare what webhooks are told (test/pages/hooked.py); `HOOKS= tools/lanes.sh` leaves that out.
# `tools/lanes.sh pg`: the same with both servers on PostgreSQL (tools/pg.sh); the port is compared with a Forgejo on PostgreSQL then.
# Expected there besides: writes 4 and api-notify-writes 3 (Forgejo's own order isn't fixed), api-code-writes 1 or 2 (/attachments/x is a 500 in Forgejo; the feed's order within a second), release-writes up to 5 the same way; repo-writes up to 6 (the order of forks and of repositories with the same name, open in Forgejo too), factor-writes 12 (the order of security keys, which Forgejo leaves open); repo-settings-writes up to 8 (the order of collaborators and of topics used equally often, open in Forgejo; numbers of keys: Forgejo uses some up on refused ones); api-write-refusals takes minutes there (it reads all tables after each check); the dashboard's activity map when a run crosses a quarter of an hour. Seven to ten minutes.
[ "$1" = pg ] && { "$(dirname "$0")/pg.sh" make; export FORGERBIL_PG=1 PATH="$(cd "$(dirname "$0")" && pwd)/pg:$PATH"; }
export HOOKS=${HOOKS-1}
S=~/.cache/forgerbil-scratch; R=$(cd "$(dirname "$0")/.." && pwd)
podman unshare rm -rf $S/snap; mkdir -p $S/snap/data; podman unshare cp -a $S/ref/data/. $S/snap/data/
up() { # lane kind(port|both)
  # not started means no tests: another program may answer at that port
  (cd $S/lane-$1; w=; [ $2 = both ] && { tools/ref-copy.sh >/dev/null & w=$!; }; tools/serve.sh image >/dev/null; a=$?; [ -z "$w" ] || wait $w || a=1; exit $a) || { echo "FAILED lane $1: a server didn't start"; return 1; }
  for p in 37${1}8 $([ $2 = both ] && echo 37${1}9); do for i in $(seq 100); do curl -m 2 -sf -o /dev/null localhost:$p/api/healthz && continue 2; sleep .3; done; echo "FAILED lane $1: $p doesn't start"; return 1; done; }
t() { # lane kind name command…
  local l=$1 k=$2 n=$3; shift 3; [ $k = same ] || up $l $k || { echo "== $n: exit 1, not run"; return 1; }; local a=$SECONDS o=$S/lane-out/$n; (cd $S/lane-$l; timeout 900 "$@" > $o 2>&1); local r=$?
  echo "== $n: exit $r, $((SECONDS-a)) s: $(tail -1 $o | cut -c1-200)"; grep -hE '^(DIFF|FAILED)' $o | head -8 | cut -c1-250
  podman logs forgerbil-dev-$l 2>&1 | grep -A3 '^error' | cut -c1-300 | awk '!s[$0]++' | head -8; }
rm -rf $S/lane-out; mkdir -p $S/lane-out
for l in 1 2 3 4 5; do rm -rf $S/lane-$l; mkdir -p $S/lane-$l; cp -r $R/test $R/tools $R/src $S/lane-$l/
  find $S/lane-$l -type f \( -name '*.sh' -o -name '*.py' \) -print0 | xargs -0 sed -i -E "s/\b3018\b/37${l}8/g; s/\b3019\b/37${l}9/g; s/\b3028\b/38${l}8/g; s/\b3029\b/38${l}9/g; s/forgerbil-dev/&-$l/g; s/forgerbil-ref-copy/&-$l/g; s#scratch/ref/data#scratch/snap/data#g; s#/ref-copy\b([^.])#/ref-copy$l\1#g; s#/copy\b#/copy$l#g; s#\"(ref-)?copy\"#\"\1copy$l\"#g"; done
P="python3 -I test/pages"
# a list whose order nothing says comes otherwise from PostgreSQL: there the reference for pages and API is a Forgejo on PostgreSQL too
[ -n "$FORGERBIL_PG" ] && { K=both; find $S/lane-5 -type f \( -name '*.sh' -o -name '*.py' \) -print0 | xargs -0 sed -i 's/\b3017\b/3759/g'; } || K=port
(t 1 both review-writes $P/review-writes.py; t 1 both api-code-writes $P/api-code-writes.py; t 1 port refusals bash test/pages/refusals.sh; t 1 both settings-writes $P/settings-writes.py; t 1 port protection-refusals $P/protection-refusals.py; t 1 both repo-settings-writes $P/repo-settings-writes.py) > $S/lane-out/L1 &
(t 2 both pull-writes $P/pull-writes.py; t 2 port tokens sh test/git/tokens.sh; t 2 port ssh bash test/git/ssh.sh; t 2 port release-refusals $P/release-refusals.py; t 2 port api-org-refusals $P/api-org-refusals.py; t 2 both repo-writes $P/repo-writes.py; t 2 same repo-refusals $P/repo-refusals.py image; t 2 same repo-settings-refusals $P/repo-settings-refusals.py image) > $S/lane-out/L2 &
(t 3 both writes $P/writes.py; t 3 port api-write-refusals $P/api-write-refusals.py; t 3 both release-writes $P/release-writes.py; t 3 both api-org-writes $P/api-org-writes.py; t 3 both org-writes $P/org-writes.py; t 3 same org-refusals $P/org-refusals.py image; FORGERBIL_INI=test/pages/hooks.ini t 3 both hook-writes $P/hook-writes.py; t 3 same hook-refusals $P/hook-refusals.py image; t 3 same signup-refusals $P/signup-refusals.py image; t 3 same outside python3 -I test/mail/outside.py image) > $S/lane-out/L3 &
(t 4 both api-writes $P/api-writes.py; t 4 both api-pull-writes $P/api-pull-writes.py; t 4 both api-notify-writes $P/api-notify-writes.py; t 4 port settings-refusals $P/settings-refusals.py; t 4 both protection-writes $P/protection-writes.py; FORGERBIL_INI=test/mail/confirm.ini t 4 both signup-writes $P/signup-writes.py; FORGERBIL_INI=test/mail/confirm.ini t 4 both factor-writes $P/factor-writes.py; t 4 same factor-refusals $P/factor-refusals.py image) > $S/lane-out/L4 &
(up 5 $K || exit 1; for x in "pages" "markdown -m" "diffs -d" "releases -r"; do set -- $x; t 5 same compare-$1 $P/compare.py -q $2 & done; t 5 same injection $P/injection.py & wait
 t 5 same compare-issues $P/compare.py -q -i; t 5 same compare-orgs $P/compare.py -q -v -u -o; t 5 same compare-own-orgs $P/compare.py -q -v -u -g; t 5 same compare-settings $P/compare.py -q -v -u -s; t 5 same compare-repo-settings $P/compare.py -q -v -u -e; t 5 same http bash test/git/http.sh; podman unshare cp -a $S/ref/data/. $S/snap/data/; t 5 $K api $P/api.py; t 5 same api-orgs $P/api.py -o; t 5 same api-settings $P/api.py -s; t 5 same api-refusals $P/api-refusals.py; t 5 both pull-writes-ssh $P/pull-writes.py -s) > $S/lane-out/L5 &
{ [ -n "$FORGERBIL_PG" ] || { o=$S/lane-out/long-texts; bash $R/test/db/long-texts.sh > $o 2>&1; echo "== long-texts: exit $?: $(tail -2 $o | tr '\n' ' ')"; }; o=$S/lane-out/versions; PATH=${PATH#$R/tools/pg:} bash $R/test/db/versions.sh > $o 2>&1; echo "== versions: $(grep -c '^ok' $o) of 5 ok"; grep FAILED $o | cut -c1-300; } > $S/lane-out/L6 &
wait; cat $S/lane-out/L[1-6] 2>/dev/null; echo "all lanes finished in $SECONDS s"
for l in 1 2 3 4 5; do podman rm -f -t 2 forgerbil-dev-$l forgerbil-ref-copy-$l >/dev/null 2>&1; podman unshare rm -rf $S/lane-$l $S/copy$l $S/ref-copy$l; done; podman unshare rm -rf $S/snap
