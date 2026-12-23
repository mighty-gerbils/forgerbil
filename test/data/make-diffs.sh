#!/bin/sh
# make-diffs.sh: makes the repository drew/diffs on the reference Forgejo (localhost:3017): every kind of change a commit can hold.
# Text files are .txt, which Forgejo leaves uncoloured, so pages can be compared to the letter.
set -e
url=http://drew:reference-Pass1@localhost:3017
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT; cd "$d"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git init -q -b main .
n=0
as() { export GIT_AUTHOR_NAME="$1" GIT_AUTHOR_EMAIL="$2" GIT_COMMITTER_NAME="${3-$1}" GIT_COMMITTER_EMAIL="${4-$2}"; }
save() { n=$((n + 1)); t="$((1760000000 + n * 3600)) +0200"; git add -A; GIT_AUTHOR_DATE="$t" GIT_COMMITTER_DATE="$t" git commit -q --allow-empty -m "$1"; }
as Drew drew@example.invalid
seq 1 80 | sed 's/^/line number /' > numbers.txt
printf 'The quick brown fox jumps over the lazy dog.\nA <b>tag</b> & "quotes" stay as they are.\n\tindented with a tab\nlast line' > words.txt
printf 'old\n' > 'a name with spaces.txt'; printf 'x\n' > 'quote"and\back.txt'; printf 'y\n' > 'größe ☃.txt'
mkdir -p docs/deep vendor/lib; echo one > docs/deep/one.txt; echo v > vendor/lib/v.txt; echo '{}' > package-lock.json; printf '#!/bin/sh\necho hi\n' > run.txt
save 'Start with some files'
sed -i 's/^line number 5$/line number five/; s/^line number 40$/line number forty and a bit more/; /^line number 60$/d' numbers.txt; echo 'line number 81' >> numbers.txt
save 'Change numbers in the middle

With a second paragraph: <i>not</i> markup & more.
- and a list'
printf 'The quick red fox jumped over the very lazy dog!\nA <i>tag</i> & "quotes" stay as they were.\n    indented with a tab\nlast line, with an end\n' > words.txt
save 'Change words, and end the file with a newline'
git mv numbers.txt docs/digits.txt; git mv 'a name with spaces.txt' 'another name.txt'; sed -i 's/^line number 7$/line seven/' docs/digits.txt
save 'Rename two files, one of them changed'
chmod +x run.txt; save 'Make a file executable'
echo changed >> run.txt; chmod -x run.txt; echo new >> 'quote"and\back.txt'; echo neu >> 'größe ☃.txt'; save 'A mode and text together, and odd names'
head -c 3000 /dev/zero | tr '\0' '\001' > data.bin; printf '\0\1\2' >> data.bin; save 'Add a binary file'
printf '\0more' >> data.bin; save 'Change the binary file'
printf '\211PNG\r\n\032\n\0\0\0\rIHDR\0\0\0\1\0\0\0\1\10\6\0\0\0\037\25\304\211\0\0\0\rIDATx\234c\370\377\377?\0\5\376\2\376\247\065\201\204\0\0\0\0IEND\256B`\202' > dot.png
echo '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><rect width="8" height="8"/></svg>' > box.svg; save 'Add pictures'
printf 'extra' >> dot.png; save 'Change a picture'
git rm -q docs/deep/one.txt data.bin dot.png; save 'Delete files'
printf 'plain a\ncyrillic \320\260bc here\nzero\342\200\213width\nright \342\200\256to left\n' > odd.txt; save 'Characters that hide'
printf 'plain a\ncyrillic abc here\nzerowidth\nright to left\nbroken \377\376 bytes\n' > odd.txt; save 'And plain ones instead'
seq 1 1500 | sed 's/^/many /' > many.txt; head -c 6000 /dev/zero | tr '\0' 'w' > wide.txt; echo >> wide.txt; save 'A long file and a long line'
sed -i 's/^many \([0-9]*\)5$/much \15/' many.txt; echo z >> vendor/lib/v.txt; echo '{"a":1}' > package-lock.json; save 'Many changes, a vendored file and a generated one'
echo '*.gen.txt linguist-generated' > .gitattributes; echo g > a.gen.txt; ln -s words.txt link.txt; save 'Attributes and a link'
mkdir -p twenty; for i in $(seq -w 1 45); do echo "file $i" > twenty/$i.txt; done; save 'Forty-five files at once'
as 'Someone Else' someone@else.invalid Drew drew@example.invalid; echo else >> words.txt; save 'By another hand'
as Drew drew@example.invalid; git checkout -q -b side HEAD~2; echo side > side.txt; save 'On the side'
git checkout -q main; GIT_AUTHOR_DATE='1760200000 +0200' GIT_COMMITTER_DATE='1760200000 +0200' git merge -q --no-ff -m 'Merge the side' side
for i in $(seq 1 45); do echo "$i" >> log.txt; save "Log entry $i"; done
printf 'alpha beta gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega and then the whole alphabet again\nif (a < b && c > d) { return "x"; }\nsame\nsame\n' > code.txt; save 'Lines to compare word by word'
printf 'alpha beta gamma DELTA epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon phi chi psi omega and now the whole alphabet once again\nif (a <= b || c > d) { return "xy"; }\nsame\nsome\n' > code.txt; save 'Words changed here and there'
git tag v1; GIT_COMMITTER_DATE='1760600000 +0200' git tag -a -m 'Two' v2
git notes add -m 'A note: <b>x</b> & more' HEAD~1
curl -s -o /dev/null -X POST -H 'Content-Type: application/json' -d '{"name":"diffs","private":false,"default_branch":"main"}' "$url/api/v1/user/repos"
git push -q -f "$url/drew/diffs.git" main side v1 v2 refs/notes/commits
git log --format='%H %s' | grep -v 'Log entry'
