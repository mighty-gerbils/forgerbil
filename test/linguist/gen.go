// gen.go <folder …>: each file beneath, with what go-enry says of it: name, then what it holds as hex (64 KB at most).
package main

import (
	"encoding/hex"
	"fmt"
	"os"
	"path/filepath"

	"github.com/go-enry/go-enry/v2"
)

func code(name string, c []byte) string {
	if l, ok := enry.GetLanguageByExtension(name); ok {
		return l
	}
	if l, ok := enry.GetLanguageByFilename(name); ok {
		return l
	}
	if len(c) == 0 {
		return ""
	}
	return enry.GetLanguage(filepath.Base(name), c)
}
func main() {
	for _, root := range os.Args[1:] {
		filepath.Walk(root, func(p string, i os.FileInfo, err error) error {
			if err != nil || i.IsDir() || i.Size() > 60000 {
				return nil
			}
			c, err := os.ReadFile(p)
			if err != nil {
				return nil
			}
			n, _ := filepath.Rel(root, p)
			fmt.Printf("%q %q %t %t %t %t %t %q\n", n, code(n, c), enry.IsVendor(n), enry.IsDocumentation(n), enry.IsConfiguration(n), enry.IsDotFile(n), enry.IsGenerated(n, c), hex.EncodeToString(c))
			return nil
		})
	}
}
