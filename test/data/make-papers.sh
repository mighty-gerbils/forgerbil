#!/bin/sh
# make-papers.sh: makes drew/papers (Org, tables of comma separated values, a recorded terminal) and drew/nooks (its README is in docs/, others are
# links) on the reference Forgejo (localhost:3017). For compare.py -f.
set -e
url=http://drew:reference-Pass1@localhost:3017
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT; cd "$d"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_AUTHOR_NAME=Drew GIT_AUTHOR_EMAIL=drew@example.invalid GIT_COMMITTER_NAME=Drew GIT_COMMITTER_EMAIL=drew@example.invalid
n=0
save() { n=$((n + 1)); t="$((1760000000 + n * 3600)) +0200"; git add -A; GIT_AUTHOR_DATE="$t" GIT_COMMITTER_DATE="$t" git commit -q -m "$1"; }
make() { curl -s -o /dev/null -w "$1 %{http_code}\n" -H 'Content-Type: application/json' -d "{\"name\":\"$1\",\"description\":\"$2\"}" "$url/api/v1/user/repos"; git push -q -f "$url/drew/$1.git" main; }
mkdir papers; cd papers; git init -q -b main .; mkdir -p notes pictures
cat > README.org <<'END'
#+TITLE: Papers & /things/
#+AUTHOR: Drew
#+TODO: TODO WAIT(w) | DONE

Some words: *bold*, /italic/, _underlined_, =verbatim=, ~code~ and +gone+. Not * bold *, nor snake_case_name, nor 2*3*4.
A second line, with H_{2}O and x^{2}; an arrow \to, \alpha{}s, a dash -- and --- and dots...

* First things                                                     :one:two:
:PROPERTIES:
:CUSTOM_ID: first
:END:
See [[#first][this very heading]], [[https://example.org/][a site]], https://example.org/a?b=c, [[./notes/more.org][more]], [[file:notes/more.org]],
[[/notes/more.org]], [[notes/more.org::12][line 12]], [[mailto:a@example.org][mail]], [[javascript:alert(1)][no]], [[pictures/dot.svg]] and [[https://example.org/][file:pictures/dot.svg]].
Fixes #1, by @robin.
** TODO [#A] Something to do [1/3]
- [X] done
- [ ] not done
  + deeper
    more of it
- [-] half
1. one
2. two
   #+BEGIN_SRC sh
   echo "hello <world>"   # a remark
   #+END_SRC
3. [@7] seven
- term :: what it means
- other :: and *that*
** DONE Second
** COMMENT hidden
** secret                                                          :noexport:
* Blocks
#+BEGIN_SRC scheme :results output
(define (f x) (* x 2)) ; twice
#+END_SRC

#+RESULTS:
: 42
: more <b>

#+BEGIN_EXAMPLE
an example
  ,* with a star
#+END_EXAMPLE

#+begin_quote
Quoted /words/.

Twice.
#+end_quote

#+BEGIN_CENTER
in the middle
#+END_CENTER

#+BEGIN_note
A note
#+END_note

#+BEGIN_EXPORT html
<b>raw</b><script>alert(1)</script><img src=x onerror=alert(1)>
#+END_EXPORT
#+HTML: <i onclick="alert(1)">inline</i>

#+BEGIN_SRC unended
what is this
* Tables
| Name  | How many | When             |
|-------+----------+------------------|
| apple |        1 | <2024-02-29 Thu> |
| pear  |       22 | <2024-02-30>     |
|-------+----------+------------------|
| all   |       23 |                  |

#+CAPTION: A picture of a dot
#+ATTR_HTML: :width 20 :title a dot
[[file:pictures/dot.svg]]

-----
A footnote[fn:1], another[fn:: written here] and one that isn't[fn:nowhere].

[fn:1] The text of it.

:LOGBOOK:
In a drawer
:END:
# a remark that isn't shown
Math: \(a + b\), $c$ and $$d$$.
A break \\
here. @@html:<u>u</u>@@ src_python{print(1)} {{{hi(you)}}}
END
printf '* More\n#+OPTIONS: toc:nil\n[[file:../pictures/dot.svg]] and [[more.org][here]], [[/README.org][the top]]\n** a\n' > notes/more.org
echo '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><circle cx="4" cy="4" r="4"/></svg>' > pictures/dot.svg
printf 'name,number,when\napple,1,today\npear,2,tomorrow\nplum,3,never\n"with, comma",4,"two\nlines"\n<b>tag</b>,5,"a ""quote"""\n' > fruit.csv
printf 'a;b;c\n1;2;3\n4;5;6\n' > semi.csv; printf 'a\tb\tc\n1\t\t3\n 4\t5\t6\n' > tabs.tsv; printf 'one|two\n"3"|4\n' > bars.csv
printf 'a,b\n1,2\n3\n4,5"6\n"x"y,7\n8,9\n\n10, 11\n"open,12\n' > wrong.csv; : > nothing.csv; printf 'just words\nand more\n' > words.csv
seq 1 2600 | sed 's/$/,x/' > many.csv
printf '{"version": 2, "width": 80, "height": 24}\n[0.5, "o", "hello"]\n' > show.cast
save 'Papers'
printf 'name,colour,number,when\napple,red,1,today\npear,green,2,yesterday\n"with, comma",none,4,"two\nlines"\n<b>tag</b>,blue,5,"a ""quote"""\nfig,brown,6,soon\n' > fruit.csv; printf 'c;a\n3;1\n6;4\n' > semi.csv; save 'Columns come, go and move'
git rm -q bars.csv words.csv; printf 'x,y\n1,2\n' > new.csv; printf 'a,b\n1,2\n3,4\n' > wrong.csv; sed -i 's/^5,x$/5,y/; s/^1300,x$/1300,z/; s/^2599,x$//' many.csv; git mv tabs.tsv tables.tsv; printf 'a\tb\tc\n1\t2\t3\n 4\t5\t6\n' > tables.tsv; save 'Rows change, files come and go'
make papers 'Org & CSV'; cd ..
mkdir nooks; cd nooks; git init -q -b main .; mkdir -p docs .github both links away
echo '# In docs, [here](more.md) and ![p](p.png)' > docs/README.md; echo '# Not this one' > .github/README.md; echo 'plain' > both/README; echo '* Org' > both/readme.org; echo '# *Markdown*' > both/ReadMe.md; echo '# English' > both/README.en.md
echo '# Elsewhere [x](y.md)' > away/text.md; ln -s ../away/text.md links/README.md; ln -s nowhere links/README.txt; mkdir other; echo 'odd ending' > other/README.rst; mkdir broken; ln -s ../../outside broken/README.md
save 'Nooks'; sleep 2; make nooks 'READMEs in odd places'
