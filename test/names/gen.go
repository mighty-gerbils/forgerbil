// gen.go: names in the forms a template can ask for ($REPO_NAME_SNAKE …), by the library Forgejo uses: go run . > cases.txt, for check.ss
package main

import (
	"fmt"
	"math/rand"
	"strconv"
	"strings"

	"github.com/huandu/xstrings"
	"golang.org/x/text/cases"
	"golang.org/x/text/language"
)

func main() {
	r := rand.New(rand.NewSource(7))
	pieces := []string{"a", "b", "A", "B", "Z", "1", "23", "-", "_", ".", "HTTP", "Server", "x", "--", "__", "..", "Go", "9A", "of"} // what a repository's or an account's name can have
	names := []string{"", "Made-All.of_it", "HTTPServer", "HTTP20xOK", "_camel_case_", "someValue2Go", "a", "A", "-", "--", "UTF8String", "2FA-login", "ab__cd"}
	for i := 0; i < 4000; i++ {
		s := ""
		for j := r.Intn(8) + 1; j > 0; j-- {
			s += pieces[r.Intn(len(pieces))]
		}
		names = append(names, s)
	}
	for _, n := range names {
		l := []string{n, xstrings.ToSnakeCase(n), xstrings.ToKebabCase(n), xstrings.ToCamelCase(n), xstrings.ToPascalCase(n), strings.ToLower(n), strings.ToUpper(n), cases.Title(language.English).String(n)}
		for i, s := range l {
			l[i] = strconv.QuoteToGraphic(s)
		}
		fmt.Println(strings.Join(l, " "))
	}
}
