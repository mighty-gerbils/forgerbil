// gen.go: the points of the pictures Forgejo draws, for check.ss: copy Forgejo's modules/avatar/identicon beside it, then go run . > cases.txt
package main

import (
	"crypto/sha256"
	"fmt"
	"image/color"

	"pictures/identicon"
)

func main() {
	for i := 0; i < 600; i++ {
		text := fmt.Sprintf("name-%d@example.test", i)
		size := []int{16, 48, 64, 97, 128, 256}[i%6]
		if i == 0 {
			size = 512
		}
		maker, err := identicon.New(size, color.White, identicon.DarkColors...)
		if err != nil {
			panic(err)
		}
		picture := maker.Make([]byte(text))
		points := make([]byte, 0, size*size*3)
		for y := 0; y < size; y++ {
			for x := 0; x < size; x++ {
				r, g, b, _ := picture.At(x, y).RGBA()
				points = append(points, byte(r>>8), byte(g>>8), byte(b>>8))
			}
		}
		fmt.Printf("%q %d \"%x\"\n", text, size, sha256.Sum256(points))
	}
}
