// gen.go: password hashes for check.ss, made by the libraries Forgejo itself uses (modules/auth/password/hash).
package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"strings"

	"golang.org/x/crypto/argon2"
	"golang.org/x/crypto/bcrypt"
	"golang.org/x/crypto/pbkdf2"
	"golang.org/x/crypto/scrypt"
)

type M = map[string]any

func main() {
	var out []M
	for _, p := range []string{"reference-Pass1", "x", "Grüße, 世界 🌍", strings.Repeat("long ", 14), strings.Repeat("ü", 100)} {
		for _, salt := range []string{"0123456789abcdef0123456789abcdef", "AbCdEfGhIj"} {
			raw := []byte(salt)
			if len(salt) != 10 {
				raw, _ = hex.DecodeString(salt)
			}
			add := func(spec string, b []byte) { out = append(out, M{"password": p, "algorithm": spec, "salt": salt, "hash": hex.EncodeToString(b)}) }
			a := argon2.IDKey([]byte(p), raw, 2, 65536, 8, 50)
			add("argon2$2$65536$8$50", a)
			add("argon2", a)
			add("argon2$3$19456$1$32", argon2.IDKey([]byte(p), raw, 3, 19456, 1, 32))
			s, _ := scrypt.Key([]byte(p), raw, 65536, 16, 2, 50)
			add("scrypt$65536$16$2$50", s)
			add("scrypt", s)
			add("pbkdf2", pbkdf2.Key([]byte(p), raw, 10000, 50, sha256.New))
			add("", pbkdf2.Key([]byte(p), raw, 10000, 50, sha256.New))
			add("pbkdf2$50000$50", pbkdf2.Key([]byte(p), raw, 50000, 50, sha256.New))
		}
		if h, err := bcrypt.GenerateFromPassword([]byte(p), 10); err == nil {
			out = append(out, M{"password": p, "algorithm": "bcrypt", "salt": "0123456789abcdef0123456789abcdef", "hash": string(h)}, M{"password": p, "algorithm": "bcrypt$10", "salt": "AbCdEfGhIj", "hash": string(h)})
		}
	}
	// what the port wrote (check.ss with a second name): does Go take it?
	if len(os.Args) > 1 {
		var l []M
		b, _ := os.ReadFile(os.Args[1])
		if err := json.Unmarshal(b, &l); err != nil { panic(err) }
		bad := 0
		for _, c := range l { if bcrypt.CompareHashAndPassword([]byte(c["hash"].(string)), []byte(c["password"].(string))) != nil { bad++ } }
		println(len(l), "of the port's bcrypt,", bad, "refused")
		return
	}
	_ = json.NewEncoder(os.Stdout).Encode(out)
}
