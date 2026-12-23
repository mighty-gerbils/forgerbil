package main

import (
	"encoding/json"
	"fmt"
	"math/rand"
	"os"

	"github.com/gobwas/glob"
)

type C struct{ P, S string; Ok bool; M map[string]bool }

func try(g glob.Glob, t string, m map[string]bool) { defer func() { recover() }(); m[t] = g.Match(t) }

func main() {
	r := rand.New(rand.NewSource(7))
	pat := []string{"a", "b", "c", "/", ".", "*", "**", "?", "[ab]", "[!a]", "[a-c]", "[!b-c]", "{", "}", ",", "\\*", "\\", "[", "]", "-", "!", "é", "[é/]", "*a", "a*"}
	txt := []string{"a", "b", "c", "/", ".", "*", "?", "é", ",", "{", "-", "!", "]", "\\"}
	var out []C
	hand := []string{"release/*", "release/**", "v[0-9]*", "{main,master}", "feature-?", "docs/**", "*.md", "**.md", "/vendor/**", "{a,b}/{c,}", "", "*", "**", "a{b,{c,/}}*", "[]", "[a", "{a", "a}", "[z-a]", "a\\", "[a-]", "[a-c]b", "[\\]]", "v*", "ci/*", "{,a}b"}
	gen := func(l []string, n int) string { s := ""; for i := 0; i < n; i++ { s += l[r.Intn(len(l))] }; return s }
	for i := 0; i < 6000; i++ {
		p := ""
		if i < len(hand)*3 { p = hand[i/3] } else { p = gen(pat, 1+r.Intn(6)) }
		sep := []string{"", "/", "./"}[i%3]
		g, err := glob.Compile(p, []rune(sep)...)
		c := C{P: p, S: sep, Ok: err == nil, M: map[string]bool{}}
		if err == nil {
			for _, t := range []string{"", "main", "release/1", "release/1/2", "v1.0", "docs/a/b.md", "readme.md", "ab", "a/c"} { try(g, t, c.M) }
			for j := 0; j < 12; j++ { t := gen(txt, r.Intn(6)); try(g, t, c.M) }
		}
		out = append(out, c)
	}
	b, _ := json.Marshal(out)
	os.Stdout.Write(b)
	fmt.Fprintln(os.Stderr, len(out))
}
