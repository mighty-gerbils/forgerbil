// gen.go: cases for check.ss, made by the libraries Forgejo itself uses: secrets as modules/keying encrypts them, one-time codes, signatures of
// every kind a security key may have, QR codes.
package main

import (
	"crypto"
	"crypto/ecdsa"
	"crypto/ed25519"
	"crypto/elliptic"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/rsa"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"math/big"
	"os"
	"strings"
	"time"

	"github.com/boombuler/barcode/qr"
	"github.com/fxamacker/cbor/v2"
	"github.com/pquerna/otp/totp"
	"golang.org/x/crypto/chacha20poly1305"
)

type M = map[string]any

func must[T any](v T, err error) T {
	if err != nil {
		panic(err)
	}
	return v
}

func main() {
	x := hex.EncodeToString
	out := M{}
	var sealed, codes, sigs, qrs []M
	for i, text := range []string{"", "A", "JBSWY3DPEHPK3PXP", strings.Repeat("ABCDEFGH", 8), strings.Repeat("é", 200)} {
		secret := []string{"short", "!#@FDEWREWR&*(", strings.Repeat("k", 100)}[i%3]
		id := []int64{1, 2, 300, 1 << 40, 7}[i]
		key := must(hkdf.Expand(sha256.New, must(hkdf.Extract(sha256.New, []byte(secret), nil)), "totp", 32))
		nonce := make([]byte, 24)
		rand.Read(nonce)
		aad := binary.BigEndian.AppendUint64([]byte("secret:"), uint64(id))
		sealed = append(sealed, M{"key": secret, "id": id, "text": text, "bytes": x(must(chacha20poly1305.NewX(key)).Seal(nonce, nonce, []byte(text), aad))})
	}
	for _, s := range []string{"GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", "JBSWY3DPEHPK3PXP", "MFRGG", strings.Repeat("ABCDEFGH", 8)} {
		for _, t := range []int64{59, 1111111109, 1234567890, 2000000000, 20000000000} {
			codes = append(codes, M{"secret": s, "step": t / 30, "code": must(totp.GenerateCode(s, time.Unix(t, 0)))})
		}
	}
	data := []byte("what is signed")
	enc := must(cbor.CTAP2EncOptions().EncMode())
	add := func(alg int, key any, sig []byte) { sigs = append(sigs, M{"alg": alg, "key": x(must(enc.Marshal(key))), "data": x(data), "sig": x(sig)}) }
	sum := func(h crypto.Hash) []byte { w := h.New(); w.Write(data); return w.Sum(nil) }
	for _, c := range []struct {
		alg, crv int
		c        elliptic.Curve
		h        crypto.Hash
	}{{-7, 1, elliptic.P256(), crypto.SHA256}, {-35, 2, elliptic.P384(), crypto.SHA384}, {-36, 3, elliptic.P521(), crypto.SHA512}} {
		for range 5 {
			k := must(ecdsa.GenerateKey(c.c, rand.Reader))
			n := (c.c.Params().BitSize + 7) / 8
			add(c.alg, map[int]any{1: 2, 3: c.alg, -1: c.crv, -2: k.X.FillBytes(make([]byte, n)), -3: k.Y.FillBytes(make([]byte, n))}, must(ecdsa.SignASN1(rand.Reader, k, sum(c.h))))
		}
	}
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	add(-8, map[int]any{1: 1, 3: -8, -1: 6, -2: []byte(pub)}, ed25519.Sign(priv, data))
	for i, h := range []crypto.Hash{crypto.SHA256, crypto.SHA384, crypto.SHA512} {
		k := must(rsa.GenerateKey(rand.Reader, 2048))
		of := func(alg int) any { return map[int]any{1: 3, 3: alg, -1: k.N.Bytes(), -2: big.NewInt(int64(k.E)).Bytes()} }
		add(-257-i, of(-257-i), must(rsa.SignPKCS1v15(rand.Reader, k, h, sum(h))))
		add(-37-i, of(-37-i), must(rsa.SignPSS(rand.Reader, k, h, sum(h), nil)))
	}
	for i, l := range []qr.ErrorCorrectionLevel{qr.L, qr.M, qr.Q, qr.H} {
		for n := 1; n < 1270; n = n*5/4 + 1 {
			text := strings.Repeat("otpauth://totp/a b?c=ü&", n/23+1)[:n]
			if n > 23 && text[n-1] == 0xc3 {
				text = text[:n-1] + "x"
			}
			b := must(qr.Encode(text, l, qr.Unicode))
			size := b.Bounds().Dx()
			cells := make([]byte, 0, size*size)
			for y := range size {
				for x := range size {
					r, _, _, _ := b.At(x, y).RGBA()
					cells = append(cells, map[bool]byte{true: '1', false: '0'}[r == 0])
				}
			}
			qrs = append(qrs, M{"level": "LMQH"[i : i+1], "text": x([]byte(text)), "size": size, "cells": string(cells)})
		}
	}
	out["sealed"], out["codes"], out["signatures"], out["qr"] = sealed, codes, sigs, qrs
	json.NewEncoder(os.Stdout).Encode(out)
}
