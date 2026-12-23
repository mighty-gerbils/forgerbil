// Real Go's answer to each case of test/template/make-cases.py: an array of [ok, output].
package main

import (
	"bytes"
	"encoding/json"
	"html/template"
	"os"
)

type tc struct {
	Name      string
	Templates map[string]string
	Data      any
}

func ints(v any) any {
	switch t := v.(type) {
	case json.Number:
		if i, err := t.Int64(); err == nil {
			return int(i)
		}
		f, _ := t.Float64()
		return f
	case []any:
		for i := range t {
			t[i] = ints(t[i])
		}
	case map[string]any:
		for k := range t {
			t[k] = ints(t[k])
		}
	}
	return v
}

func main() {
	var cases []tc
	d := json.NewDecoder(os.Stdin)
	d.UseNumber()
	if err := d.Decode(&cases); err != nil {
		panic(err)
	}
	funcs := template.FuncMap{
		"H": func(s string) template.HTML { return template.HTML(s) }, "U": func(s string) template.URL { return template.URL(s) },
		"J": func(s string) template.JS { return template.JS(s) }, "S": func(s string) template.JSStr { return template.JSStr(s) },
		"C": func(s string) template.CSS { return template.CSS(s) }, "A": func(s string) template.HTMLAttr { return template.HTMLAttr(s) },
	}
	out := [][]any{}
	for _, c := range cases {
		t := template.New("").Funcs(funcs)
		var err error
		for n, s := range c.Templates {
			if _, err = t.New(n).Parse(s); err != nil {
				break
			}
		}
		var b bytes.Buffer
		if err == nil {
			err = t.ExecuteTemplate(&b, "main", ints(c.Data))
		}
		if err != nil {
			out = append(out, []any{false, err.Error()})
		} else {
			out = append(out, []any{true, b.String()})
		}
	}
	e := json.NewEncoder(os.Stdout)
	e.SetEscapeHTML(false)
	e.Encode(out)
}
