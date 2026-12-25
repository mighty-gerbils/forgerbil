// gen.go: what Forgejo itself says in each language: every word, every plural form for many numbers, numbers and sizes, and which language it
// takes for an Accept-Language header. Run with Go inside Forgejo's sources (a folder of its own there), the first argument is options/:
//   go run ./x /path/to/options > cases.txt        then: check.ss cases.txt
package main

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"forgejo.org/modules/translation"
	"forgejo.org/modules/translation/i18n"
	"forgejo.org/modules/translation/localeiter"

	"golang.org/x/text/language"
	"golang.org/x/text/message"
	"golang.org/x/text/number"
)

var names = strings.Fields("en-US zh-CN zh-HK zh-TW da de-DE nds fr-FR nl-NL lv-LV ru-RU uk-UA ja-JP es-ES pt-BR pt-PT pl-PL bg it-IT fi-FI fil eo tr-TR cs-CZ sl sv-SE ko-KR el-GR fa-IR hu-HU id-ID")

func q(s string) string { return "\"" + strings.NewReplacer("\\", "\\\\", "\"", "\\\"").Replace(s) + "\"" }
func must(err error) {
	if err != nil {
		panic(err)
	}
}

func main() {
	store := i18n.NewLocaleStore()
	keys := map[string]bool{}
	plural := map[string]bool{}
	for _, l := range names {
		ini, err := os.ReadFile(filepath.Join(os.Args[1], "locale", "locale_"+l+".ini"))
		must(err)
		r := translation.GetPluralRuleImpl(l)
		must(store.AddLocaleByIni(l, l, translation.PluralRules[r], translation.UsedPluralForms[r], nil, ini))
		must(localeiter.IterateMessagesContent(ini, func(k, _ string) error { keys[k] = true; return nil }))
		js, err := os.ReadFile(filepath.Join(os.Args[1], "locale_next", "locale_"+l+".json"))
		must(err)
		must(store.AddToLocaleFromJSON(l, js))
		must(localeiter.IterateMessagesNextContent(js, func(k, form, _ string) error {
			keys[k] = true
			if form != "" {
				plural[k] = true
			}
			return nil
		}))
	}
	store.SetDefaultLang("en-US")
	sorted := func(m map[string]bool) (l []string) {
		for k := range m {
			l = append(l, k)
		}
		sort.Strings(l)
		return
	}
	words, forms := sorted(keys), sorted(plural)
	for _, l := range names {
		loc, _ := store.Locale(l)
		for _, k := range words {
			fmt.Println("word", q(l), q(k), q(loc.TrString(k)))
		}
		for _, n := range []int64{0, 1, 2, 3, 4, 5, 9, 10, 11, 12, 14, 19, 20, 21, 22, 25, 100, 101, 102, 103, 111, 112, 121, 1000, 1000000, 2000000} {
			for i, k := range forms {
				if n < 6 || i%7 == int(n%7) {
					fmt.Println("plural", q(l), n, q(k), q(string(loc.TrPluralString(n, k))))
				}
			}
		}
		p := message.NewPrinter(language.MustParse(l))
		for _, v := range []any{int64(0), int64(999), int64(1234), int64(12345), int64(1234567), int64(1234567890), int64(-1234), 2.9, 1023.5, -7.25, 0.1239} {
			fmt.Println("number", q(l), v, q(p.Sprintf("%v", number.Decimal(v))))
		}
	}
	tags := make([]language.Tag, len(names))
	for i, l := range names {
		tags[i] = language.Raw.Make(l)
	}
	m := language.NewMatcher(tags)
	many := strings.Fields("ab af ar av ay az ba be bg bh bi bm bn bo br bs ca ce co cs cu cv cy da de dz el en eo es et eu fa ff fi fj fo fr fy ga gd gl gn gu gv ha he hi hr ht hu hy ia id ig ii is it iu ja jv ka kg kk kl km kn ko ks ku kw ky la lb lg ln lo lt lv mg mi mk ml mn mr ms mt my nb ne nl nn no om or os pa pl ps pt qu rm ro ru rw sa sc sd si sk sl sm so sq sr st su sv sw ta te tg th ti tk tl to tr tt ug uk ur uz vi wo xh yo zh zu fil nds yue gsw ast fur sah ckb")
	headers := []string{"", "*", "de-AT", "de-CH,en;q=0.5", "zh-Hant", "zh-TW", "zh-HK", "zh-MO", "zh-SG", "zh-Hans-CN", "zh-Hant-HK", "zh-MY", "pt-AO", "pt-BR", "pt-PT", "pt-US", "es-MX", "es-419", "fr-CA,fr;q=0.8,en;q=0.6", "ja;q=0.1,ko;q=0.9", "en-GB,en;q=0.9,de;q=0.8", "sk,cs;q=0.5", "de;q=0", "hu,ro", "nb,de;q=0.5", "be,uk;q=0.3", "gl,pt-PT;q=0.4", "zh-HK,zh-CN;q=0.4", "zh-TW,zh;q=0.9", "sr-Latn", "DE-de", "de_DE", "de; q=0.5, fr", "en-US,de", "en-US;q=0.1,de"}
	for _, h := range many {
		headers = append(headers, h, h+",en;q=0.5", "en,"+h+";q=0.5")
	}
	for _, h := range headers {
		t, _, _ := language.ParseAcceptLanguage(h)
		_, i, _ := m.Match(t...)
		fmt.Println("browser", q(h), q(names[i]))
	}
}
