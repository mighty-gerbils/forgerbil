;;; png.ss: a picture of at most 256 colours as PNG.
(import "../text/lists" :std/encoding/zlib)
(export png)

;; colours: lists of red, green, blue. rows: each with a 0 before it, then the number of a colour for each point.
;; see-through?: the first colour is
(def (png width height colours rows see-through?: (see-through? #f))
  (let (part (lambda (name data) (let (named (u8vector-append (string->utf8 name) data)) (u8vector-append (four (u8vector-length data)) named (four (crc named))))))
    (u8vector-append '#u8(137 80 78 71 13 10 26 10) (part "IHDR" (u8vector-append (four width) (four height) '#u8(8 3 0 0 0))) (part "PLTE" (list->u8vector (append-all colours)))
                     (if see-through? (part "tRNS" '#u8(0)) (u8vector)) (part "IDAT" (compress rows)) (part "IEND" '#u8()))))
(def (four n) (u8vector (bitwise-and (arithmetic-shift n -24) 255) (bitwise-and (arithmetic-shift n -16) 255) (bitwise-and (arithmetic-shift n -8) 255) (bitwise-and n 255)))
(def crcs (list->vector (map (lambda (n) (let loop ((c n) (k 8)) (if (zero? k) c (loop (if (odd? c) (bitwise-xor #xEDB88320 (arithmetic-shift c -1)) (arithmetic-shift c -1)) (- k 1))))) (iota 256))))
(def (crc bytes)
  (let loop ((i 0) (c #xFFFFFFFF)) (if (= i (u8vector-length bytes)) (bitwise-xor c #xFFFFFFFF) (loop (+ i 1) (bitwise-xor (vector-ref crcs (bitwise-and (bitwise-xor c (u8vector-ref bytes i)) 255)) (arithmetic-shift c -8))))))
