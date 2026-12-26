// gen.go <texts.json>: what the library Forgejo uses makes of texts.py's: cases for check.ss.
package main

import (
	"encoding/json"
	"os"
	"strings"

	trend "github.com/buildkite/terminal-to-html/v3"
)

func main() {
	var in []string
	b, _ := os.ReadFile(os.Args[1])
	if err := json.Unmarshal(b, &in); err != nil { panic(err) }
	var out []map[string]string
	for _, s := range in {
		screen, err := trend.NewScreen()
		if err != nil { panic(err) }
		_, _ = screen.Write([]byte(s))
		out = append(out, map[string]string{"in": s, "out": strings.ReplaceAll(screen.AsHTML(), "\n", "<br>")})
	}
	_ = json.NewEncoder(os.Stdout).Encode(out)
}
