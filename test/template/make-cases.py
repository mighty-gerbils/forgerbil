#!/usr/bin/env python3
"""Writes cases.json: templates and data, for real Go (tools/oracle) and for ours. Contexts x hostile values, and the language."""
import json, sys
contexts = {
 'text': '<p>{{X}}</p>', 'title': '<title>a {{X}}</title>', 'textarea': '<textarea>{{X}}</textarea>', 'attr': '<a title="x {{X}}">', 'attr-sq': "<a title='{{X}}'>",
 'attr-bare': '<a title={{X}}>', 'class': '<i class="a {{X}} b">', 'href': '<a href="{{X}}">', 'href-sq': "<a href='{{X}}'>", 'href-bare': '<a href={{X}}>',
 'href-path': '<a href="/a/{{X}}/b">', 'href-query': '<a href="/a?q={{X}}&b=1">', 'href-frag': '<a href="#{{X}}">', 'href-amp': '<a href="?a=1&amp;b={{X}}">',
 'src': '<img src="{{X}}">', 'data-url': '<i data-url="{{X}}">', 'data-x': '<i data-content="{{X}}">', 'data-href': '<i data-href="{{X}}/x">', 'hx-get': '<i hx-get="{{X}}">',
 'srcset': '<img srcset="{{X}}">', 'style': '<i style="color: {{X}}">', 'style-url': '<i style="background: url({{X}})">', 'style-url-q': "<i style=\"background: url('{{X}}')\">",
 'style-str': "<i style=\"font: '{{X}}'\">", 'css': '<style>a { width: {{X}}; }</style>', 'css-str': '<style>a::before { content: "{{X}}" }</style>',
 'js': '<script>var a = {{X}};</script>', 'js-dq': '<script>var a = "{{X}}";</script>', 'js-sq': "<script>var a = '{{X}}';</script>", 'js-tpl': '<script>var a = `b {{X}}`;</script>',
 'js-tpl-in': '<script>var a = `b ${ {{X}} } c`;</script>', 'js-re': '<script>var a = /x{{X}}y/g;</script>', 'js-div': '<script>var a = 4 / {{X}} / 2;</script>',
 'js-obj': '<script>window.c = { a: {{X}}, b: {c: {{X}}} }; f("x", {{X}})</script>', 'js-module': '<script type="module">let a = {{X}};</script>',
 'json': '<script type="application/json">{{X}}</script>', 'other-script': '<script type="text/x-template"><b>{{X}}</b></script>',
 'onclick': '<a onclick="f({{X}})">', 'onclick-str': "<a onclick=\"f('{{X}}')\">", 'comment': '<!-- {{X}} -->b', 'js-comment': '<script>// {{X}}\nvar a; /* {{X}} */ b</script>',
 'name': '<input {{X}}>', 'name-value': '<input {{X}}="b">', 'meta': '<meta name="a" content="{{X}}">', 'meta-refresh': '<meta http-equiv="refresh" content="3; url={{X}}">',
 'form': '<form action="{{X}}/x" method="post">', 'value': '<input value="{{X}}">', 'nested': '{{if .T}}<a href="{{X}}">{{else}}<a href="/">{{end}}x</a>',
}
strings = ['', 'plain', 'a b', '<b>"x"</b> & \'y\' + `z`', 'javascript:alert(1)', 'JaVaScript:alert(1)', 'http://a.b/c?d=e&f=g#h', 'mailto:a@b.c', '/a:b', 'é ü 漢字 😀', '100% %41 %zz',
 'a\nb\tc\rd', '</script><script>alert(1)', '<!-- x -->', '-->', "'); alert('1", '\\', '${a}', 'expression(1)', 'red', '1px', '*/ x', '\u2028\u2029', 'a, b 2x', 'checked', 'onclick', '[]{}()^$.*?|/-', '\x00\x01\x7f']
others = [None, True, False, 0, -5, 42, 1.5, [], [1, 'a<b', None], {'b': '<', 'a': [True, 2]}]
typed = [('H', '<b title="1>2">x &amp; "y"</b> z'), ('H', 'no tags & "q"'), ('H', '<script>a</script>b<!-- c -->d'), ('U', 'javascript:ok("a b")&c'), ('U', '/a?b=c&d=é'), ('J', 'f("<x>")'), ('S', 'a\\"b<'), ('C', 'expression(1); a: "b"'), ('A', 'data-x="1"')]
cases = []
def add(name, tmpl, data, **more): cases.append(dict(name=name, templates={'main': tmpl, **more}, data=data))
for cn, c in contexts.items():
    for i, v in enumerate(strings + others): add(f'{cn}/{i}', c.replace('{{X}}', '{{.V}}'), {'V': v, 'T': True})
    for i, (k, v) in enumerate(typed): add(f'{cn}/{k}{i}', c.replace('{{X}}', '{{%s .V}}' % k), {'V': v, 'T': True})
D = {'A': 1, 'B': 'two', 'L': ['x', 'y', 'z'], 'E': [], 'M': {'k2': 'v2', 'k1': 'v1'}, 'N': {'O': {'P': 'deep'}}, 'F': False, 'S': 'häl<lo', 'Z': None, 'I': [3, 1, 2]}
lang = '''{{.A}} {{ .B }}
a  {{- .A -}}  b
a {{- /* c */ -}} b
{{/* only a comment */}}x
{{if .A}}y{{else}}n{{end}}{{if .F}}y{{else if .B}}elif{{else}}n{{end}}{{if .E}}y{{end}}{{if .Z}}y{{else}}nil{{end}}
{{with .N}}{{.O.P}}{{end}}{{with .Z}}a{{else}}b{{end}}{{with $x := .B}}{{$x}}{{.}}{{end}}
{{range .L}}[{{.}}]{{end}}{{range .E}}a{{else}}empty{{end}}{{range $i, $v := .L}}{{$i}}={{$v}},{{end}}{{range $v := .L}}{{$v}}{{end}}
{{range $k, $v := .M}}{{$k}}:{{$v}} {{end}}{{range .M}}{{.}}{{end}}
{{range .L}}{{if eq . "y"}}{{continue}}{{end}}{{.}}{{end}} {{range .L}}{{if eq . "y"}}{{break}}{{end}}{{.}}{{end}}
{{$x := 1}}{{if .A}}{{$x = 2}}{{end}}{{$x}} {{$x := 5}}{{$x}} {{range .L}}{{$.B}}{{end}}
{{$x := 1}}{{if .A}}{{$x := 2}}{{$x}}{{end}}{{$x}}
{{and .A .B}} {{and .F .B}} {{or .F .B}} {{or .F .E .Z}} {{not .A}} {{and .Z .N.O.Q}}
{{eq .A 1}} {{eq .B "one" "two"}} {{ne .A 2}} {{lt 1 2}} {{le 2 2}} {{gt "b" "a"}} {{ge 1 2}}
{{len .L}} {{len .S}} {{len .M}} {{index .L 1}} {{index .M "k1"}} {{index .N "O" "P"}} {{index .M "nope"}}
{{slice .B 1}} {{slice .B 0 2}} {{range slice .L 1 3}}{{.}}{{end}}
{{printf "%s-%d-%v-%05d-%-5s|%5s|%q|%t|%%|%x|%.2f|%[1]s" .B 7 .A 42 "ab" "cd" "q\\"r" true 255 3.14159}}
{{print 1 2 "a" "b" 3}} {{print "a" 1 "b"}} {{println "x" 1}}
{{.B | printf "%s!" | printf "%s-%s" "a"}} {{"lit" | len}} {{(index .L 0)}} {{(.N.O).P}} {{`raw "x"`}} {{'a'}} {{1.50}} {{-3}}
{{.L}} {{.M}} {{.F}} {{.S}} {{.Z}} {{.Nope}}
{{html .S}} {{.S | html}} {{.S | urlquery}} <a href="/x?{{.S | urlquery}}" title="{{.S | html}}">
{{define "in"}}<{{.}}>{{end}}{{template "in" .B}}{{template "in"}}{{block "bl" .A}}[{{.}}]{{end}}
a < b {{.A}} <3 <!DOCTYPE html><!-- gone -->c<b
<a {{if .A}}checked{{end}} {{if .F}}x{{end}} class="{{if .A}}on{{else}}off{{end}} y" {{if .A}}href="{{.S}}"{{end}}>
<a href="{{if .A}}/x{{end}}/{{.S}}">{{if .A}}<b>{{else}}<i>{{end}}
<a href="/x{{if .A}}?a={{.S}}{{end}}">
<script>var a = {{.L}}, b = {{.M}}; /* gone */ var c = 1 // gone
var d = {{.S}}{{if .A}}, e = {{.N}}{{end}};</script>
<style>a { /* gone */ b: c } // gone
</style>x
{{range .I}}{{if gt . 1}}<li class="a{{.}}">{{end}}{{end}}
{{$a := 1}}{{range $i, $e := .I}}{{$a = $e}}{{end}}{{$a}}
{{if and .A (eq .B "two") (not .F)}}yes{{end}} {{if or (eq .A 2) (ne .B "x")}}yes{{end}}
{{template "other" .N}}{{template "other" .N}}
<a href="{{template "attr" .}}">{{template "attr" .}}</a><script>f("{{template "attr" .}}")</script>
{{range $i, $_ := .L}}{{if $i}}, {{end}}{{$i}}{{end}} {{range 3}}{{.}}{{end}}
{{if not (len .E)}}none{{end}}{{len (print .A .A)}}{{true}}{{false}}{{"é"}}'''.split('\n')
# the two that hold a line break
joined, i = [], 0
while i < len(lang):
    l = lang[i]
    if l.startswith('<script>var a') or l.startswith('<style>'): l += '\n' + lang[i+1]; i += 1
    joined.append(l); i += 1
for i, l in enumerate(joined): add(f'lang/{i}', l, D, other='<{{.O.P}}>{{with .O}}{{template "leaf" .}}{{end}}', leaf='{{.P}}', attr='{{.S}} {{.B}}')
add('recursive', '{{template "tree" .}}', {'V': 'a<', 'K': [{'V': 'b', 'K': []}, {'V': 'c', 'K': [{'V': 'd', 'K': []}]}]}, tree='<li title="{{.V}}">{{.V}}{{range .K}}{{template "tree" .}}{{end}}</li>')
json.dump(cases, open(sys.argv[1], 'w'), ensure_ascii=True)
print(len(cases), 'cases')
