// gen.go: what Chroma makes of its own samples, for check.ss: copy its lexers/testdata beside it, then go run . > cases.txt
package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"github.com/alecthomas/chroma/v2"
	"github.com/alecthomas/chroma/v2/formatters/html"
	"github.com/alecthomas/chroma/v2/lexers"
	"github.com/alecthomas/chroma/v2/styles"
)

func main() {
	files, _ := filepath.Glob("testdata/*.actual")
	more, _ := filepath.Glob("testdata/*/*.actual")
	f := html.New(html.WithClasses(true), html.WithLineNumbers(false), html.PreventSurroundingPre(true))
	for _, p := range append(files, more...) {
		name := strings.TrimSuffix(filepath.Base(p), ".actual")
		l := lexers.Get(name)
		if d := filepath.Base(filepath.Dir(p)); l == nil && d != "testdata" {
			l = lexers.Get(d)
		}
		if l == nil {
			continue
		}
		b, _ := os.ReadFile(p)
		it, err := l.Tokenise(nil, string(b))
		if err != nil {
			continue
		}
		lines := []string{}
		for _, tokens := range chroma.SplitTokensIntoLines(it.Tokens()) {
			var out bytes.Buffer
			f.Format(&out, styles.Get("github"), chroma.Literator(tokens...))
			lines = append(lines, out.String())
		}
		j, _ := json.Marshal(map[string]any{"file": p, "name": l.Config().Name, "text": string(b), "lines": lines})
		fmt.Println(string(j))
	}
}
