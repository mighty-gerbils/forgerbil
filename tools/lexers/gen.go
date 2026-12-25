// gen.go: writes data/lexers: the languages Forgejo colours, out of Chroma's own definitions, for src/highlight/lexer.ss.
// By hand, when Forgejo takes a newer Chroma: go mod init gen && go get github.com/alecthomas/chroma/v2@<its version> && go run . <folder>
package main

import (
	"fmt"
	"os"
	"reflect"
	"regexp"
	"sort"
	"strings"
	"unsafe"

	"github.com/alecthomas/chroma/v2"
	"github.com/alecthomas/chroma/v2/lexers"
)

func open(v reflect.Value, name string) any {
	f := v.Elem().FieldByName(name)
	return reflect.NewAt(f.Type(), unsafe.Pointer(f.UnsafeAddr())).Elem().Interface()
}

func text(s string) string {
	var b strings.Builder
	b.WriteByte('"')
	for _, r := range s {
		switch {
		case r == '"' || r == '\\':
			b.WriteByte('\\')
			b.WriteRune(r)
		case r == '\n':
			b.WriteString("\\n")
		case r < 32 || r > 126:
			fmt.Fprintf(&b, "\\x%x;", r)
		default:
			b.WriteRune(r)
		}
	}
	b.WriteByte('"')
	return b.String()
}
func texts(l []string) string {
	out := make([]string, len(l))
	for i, s := range l {
		out[i] = text(s)
	}
	return "(" + strings.Join(out, " ") + ")"
}

// the class a kind of token has on the page
func class(t chroma.TokenType) string {
	if t == chroma.Ignore {
		return "ignore"
	}
	for t != 0 {
		if c, ok := chroma.StandardTypes[t]; ok {
			return text(c)
		}
		t = t.Parent()
	}
	return text(chroma.StandardTypes[t])
}

var missing = map[string]bool{}

func emitters(l []chroma.Emitter, n string, rule chroma.Rule) string {
	out := make([]string, len(l))
	for i, e := range l {
		out[i] = emitter(e, n, rule)
	}
	return strings.Join(out, " ")
}
func emitter(e chroma.Emitter, n string, rule chroma.Rule) string {
	if e == nil {
		return "#f"
	}
	if t, ok := e.(chroma.TokenType); ok {
		return class(t)
	}
	v := reflect.ValueOf(e)
	switch v.Type().String() {
	case "*chroma.byGroupsEmitter":
		return "(groups " + emitters(open(v, "Emitters").(chroma.Emitters), n, rule) + ")"
	case "*chroma.usingSelfEmitter":
		return "(self " + text(v.Elem().FieldByName("State").String()) + ")"
	case "*chroma.usingEmitter":
		return "(using " + text(v.Elem().FieldByName("Lexer").String()) + ")"
	case "*chroma.usingByGroup":
		return fmt.Sprintf("(named %d %d %s)", v.Elem().FieldByName("SublexerNameGroup").Int(), v.Elem().FieldByName("CodeGroup").Int(), emitters(open(v, "Emitters").(chroma.Emitters), n, rule))
	}
	// what is written in Go
	switch {
	case n == "Go":
		return `(template "s")`
	case n == "HTTP" && strings.HasPrefix(rule.Pattern, "([^"):
		return `(groups "n" "" "o" "" "l" "")`
	case n == "HTTP" && strings.HasPrefix(rule.Pattern, "([\\t"):
		return `(groups "" "l" "")`
	case n == "HTTP":
		return `"g"`
	case n == "reStructuredText":
		return `(code 6 8 "p" "" "ow" "p" "" "k" "")`
	}
	missing[n+": "+rule.Pattern] = true
	return `""`
}
func mutator(m chroma.Mutator, n string) string {
	if m == nil {
		return ""
	}
	v := reflect.ValueOf(m)
	switch v.Type().String() {
	case "*chroma.multiMutator":
		out := []string{}
		for _, m := range v.Elem().FieldByName("Mutators").Interface().([]chroma.Mutator) {
			out = append(out, mutator(m, n))
		}
		return strings.Join(out, "")
	case "*chroma.includeMutator":
		return " (include " + text(v.Elem().FieldByName("State").String()) + ")"
	case "*chroma.combinedMutator":
		return " (combined " + strings.Trim(texts(v.Elem().FieldByName("States").Interface().([]string)), "()") + ")"
	case "*chroma.pushMutator":
		l := v.Elem().FieldByName("States").Interface().([]string)
		if len(l) == 0 {
			return " (push)"
		}
		return " (push " + strings.TrimSuffix(strings.TrimPrefix(texts(l), "("), ")") + ")"
	case "*chroma.popMutator":
		return fmt.Sprintf(" (pop %d)", v.Elem().FieldByName("Depth").Int())
	}
	missing[n+": a mutator"] = true
	return ""
}

var words []string

func lexer(l chroma.Lexer, from string) string {
	n := l.Config().Name
	switch t := l.(type) {
	case *chroma.RegexLexer:
		c := t.Config()
		flags := ""
		if !c.NotMultiline {
			flags += "m"
		}
		if c.CaseInsensitive {
			flags += "i"
		}
		if c.DotAll {
			flags += "s"
		}
		var b strings.Builder
		fmt.Fprintf(&b, "(rules %s %s", text(flags), map[bool]string{true: "#t", false: "#f"}[c.EnsureNL])
		rules := t.MustRules()
		names := []string{}
		for k := range rules {
			names = append(names, k)
		}
		sort.Strings(names)
		for _, k := range names {
			fmt.Fprintf(&b, "\n (%s", text(k))
			for _, r := range rules[k] {
				fmt.Fprintf(&b, "\n  (%s %s%s)", text(r.Pattern), emitter(r.Type, n, r), mutator(r.Mutator, n))
			}
			b.WriteString(")")
		}
		return b.String() + ")"
	}
	v := reflect.ValueOf(l)
	switch v.Type().String() {
	case "*chroma.delegatingLexer":
		root := open(v, "root").(chroma.Lexer)
		return "(within " + text(root.Config().Name) + "\n" + lexer(open(v, "language").(chroma.Lexer), n) + ")"
	case "*chroma.remappingLexer":
		m := open(v, "mapper").(func(chroma.Token) []chroma.Token)
		out := []string{}
		for _, w := range words {
			for _, from := range []chroma.TokenType{chroma.NameVariable, chroma.NameFunction, chroma.Name} {
				if r := m(chroma.Token{Type: from, Value: w}); len(r) == 1 && r[0].Type != from {
					out = append(out, fmt.Sprintf("(%s %s %s)", class(from), text(w), class(r[0].Type)))
				}
			}
		}
		return "(renamed (" + strings.Join(out, " ") + ")\n" + lexer(open(v, "lexer").(chroma.Lexer), n) + ")"
	}
	return lexer(v.Elem().FieldByName("Lexer").Interface().(chroma.Lexer), n)
}

func main() {
	b, _ := os.ReadFile("words") // every word between quotes in Chroma's cl.go and emacs.go
	words = strings.Split(strings.TrimSpace(string(b)), "\n")
	odd := regexp.MustCompile("[^a-z0-9]+")
	index := []string{}
	all := append(chroma.Lexers{}, lexers.GlobalLexerRegistry.Lexers...)
	for _, l := range all {
		c := l.Config()
		if c.Name == "Raku" { // written in Go for the most part
			continue
		}
		file := strings.Trim(odd.ReplaceAllString(strings.ReplaceAll(strings.ReplaceAll(strings.ToLower(c.Name), "+", "p"), "#", "sharp"), "-"), "-")
		if err := os.WriteFile(os.Args[1]+"/"+file+".ss", []byte(";; "+c.Name+", from Chroma (MIT, Alec Thomas and others)\n"+lexer(l, c.Name)+"\n"), 0o644); err != nil {
			panic(err)
		}
		index = append(index, fmt.Sprintf("(%s %s %v %s %s %s)", text(c.Name), text(file), c.Priority, texts(c.Aliases), texts(c.Filenames), texts(c.AliasFilenames)))
	}
	os.WriteFile(os.Args[1]+"/index.ss", []byte(";; name, file, priority, other names, files, files too\n("+strings.Join(index, "\n ")+")\n"), 0o644)
	for k := range missing {
		fmt.Println("left out:", k)
	}
}
