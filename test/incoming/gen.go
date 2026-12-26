// gen.go: what Forgejo's libraries make of mails, for check.ss: answers without what they quote, pages of HTML as text, parts, tokens.
// Run in a folder of its own beside a go.mod that names code.forgejo.org/forgejo/reply v1.0.2, github.com/jhillyerd/enmime/v2 v2.2.0 and
// github.com/inbucket/html2text v1.0.0, with the folders of their test data: go run . <reply>/testdata/emails <enmime>/testdata/mail > cases.json
package main

import (
	"bytes"
	"encoding/base32"
	"encoding/base64"
	"encoding/gob"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"

	"code.forgejo.org/forgejo/reply"
	"github.com/inbucket/html2text"
	"github.com/jhillyerd/enmime/v2"
)

type T = map[string]any

func pack(l ...any) []byte {
	var b bytes.Buffer
	e := gob.NewEncoder(&b)
	for _, x := range l {
		e.Encode(x)
	}
	return b.Bytes()
}

func names(l []*enmime.Part) []string {
	out := []string{}
	for _, p := range l {
		out = append(out, fmt.Sprintf("%s %s %d", p.ContentType, p.FileName, len(p.Content)))
	}
	return out
}

func main() {
	out := []T{}
	files, _ := filepath.Glob(os.Args[1] + "/*.txt")
	for _, f := range files {
		b, _ := os.ReadFile(f)
		out = append(out, T{"kind": "reply", "name": filepath.Base(f), "in": string(b), "want": reply.FromText(string(b))})
	}
	for i, s := range []string{"Hi\n\nOn Wed, Sep 25, 2013, at 03:57 PM, x wrote:\n> a\n> b\n", "a\n--\nsig", "a\r\n> q\r\nb\r\n", "> only\n> quotes", "", "  \n", "text\n\nSent from my iPhone", "one\n\nFrom: a\nTo: b\nSubject: c\nmore", "a | b\n| c", "On\nOn\nOn it wrote\n", "Am 1.1.2020 schrieb x <a@b.c>:\n> hallo\n\nantwort", "a\n____\nb", "x\nx> quoted\n>> more", "- a\n- b\n\n1. c", "```\ncode > 1\n```\nend", "-- \nonly a signature"} {
		out = append(out, T{"kind": "reply", "name": fmt.Sprint("own ", i), "in": s, "want": reply.FromText(s)})
	}
	for i, s := range []string{"<p>Hi <b>there</b>,</p><p>two  words<br>next</p>", "<div>a</div><div>b<div>c</div></div>", "<ul><li>one</li><li>two</li></ul>", "<h1>Big</h1>text<h3>Less</h3>", "x<blockquote>quoted <blockquote>more</blockquote> back</blockquote>y", "<a href='https://x.test/a'>link</a> <a href='https://x.test/'>https://x.test/</a> <a href='mailto:a@b.c'>me</a>", "<style>p{}</style><script>x()</script><p>only</p>", "<pre>a\n  b</pre>c", "<table><tr><td>1</td><td>2</td></tr></table>", "<p>a . b</p>.c", "&lt;b&gt; &amp; &nbsp;x", "<a href='x'><img alt='pic'></a>", "<html><head><title>T</title></head><body>B</body></html>", "<strong> a </strong>b"} {
		t, _ := html2text.FromString(s)
		out = append(out, T{"kind": "html", "name": fmt.Sprint(i), "in": s, "want": t})
	}
	files, _ = filepath.Glob(os.Args[2] + "/*")
	for _, f := range files {
		b, err := os.ReadFile(f)
		if err != nil {
			continue
		}
		e, err := enmime.ReadEnvelope(bytes.NewReader(b))
		if err != nil {
			continue
		}
		to := []string{}
		if l, err := e.AddressList("To"); err == nil {
			for _, a := range l {
				to = append(to, a.Address)
			}
		}
		out = append(out, T{"kind": "mail", "name": filepath.Base(f), "in": base64.StdEncoding.EncodeToString(b), "want": e.Text, "subject": e.GetHeader("Subject"), "to": strings.Join(to, " "), "files": append(append(names(e.Attachments), names(e.Inlines)...), names(e.OtherParts)...)})
	}
	for _, n := range []int64{0, 1, 63, 64, 127, 128, 255, 256, 65535, 70000, 1 << 40, -1, -300} {
		out = append(out, T{"kind": "gob", "name": fmt.Sprint(n), "n": n, "want": base32.StdEncoding.EncodeToString(pack(n, byte(2), []byte(strings.Repeat("x", int(n&255)))))})
	}
	b, _ := json.Marshal(out)
	os.Stdout.Write(b)
}
