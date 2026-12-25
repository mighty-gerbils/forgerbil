;;; openpgp.ss: enough of OpenPGP (RFC 9580, 4880) to read public keys and to check signatures by them, and OpenSSH's signatures (PROTOCOL.sshsig).
;;; Everything read here comes from somebody else. A SECURITY BOUNDARY: what isn't understood isn't a signature; a name or a subkey counts only
;;; when the key itself has signed it. OpenSSL does the arithmetic (sealed.ss).
(import :std/string/misc :std/encoding/base64 :std/encoding/hex :std/crypto/digest (only-in "sealed" signature-right? der der-number public-key ec rsa))
(export armoured read-signature signature-kind signature-issuer signature-made signed-by-key? read-keys (struct-out pgp-key) (struct-out key-ring) packet-text packet-key ssh-signature-right? key-packets armour key-can-sign? packets packed packet-tag packet-body mpi bytes-of)

;;; Bytes. Whatever reads past the end, or can't be, raises 'odd

(def (odd!) (raise 'odd))
(def (or-false read) (with-catch (lambda (e) (if (eq? e 'odd) #f (raise e))) read))
(def (byte b i) (if (< -1 i (u8vector-length b)) (u8vector-ref b i) (odd!)))
(def (piece b from n) (if (and (>= n 0) (<= 0 from (+ from n) (u8vector-length b))) (subu8vector b from (+ from n)) (odd!)))
(def (rest-of b from) (piece b from (- (u8vector-length b) from)))
(def (number b i n) (let loop ((k 0) (v 0)) (if (= k n) v (loop (+ k 1) (+ (* 256 v) (byte b (+ i k)))))))
(def (bytes-of v n) (list->u8vector (map (lambda (k) (bitwise-and (arithmetic-shift v (* -8 (- n k 1))) 255)) (iota n))))
(def (mpi b i) (let (n (quotient (+ (number b i 2) 7) 8)) (values (piece b (+ i 2) n) (+ i 2 n)))) ; a large number, and where it ends
(def (padded b n) (let (k (u8vector-length b)) (cond ((= k n) b) ((< k n) (u8vector-append (make-u8vector (- n k) 0) b)) (else (let (extra (- k n)) (if (let loop ((i 0)) (or (= i extra) (and (zero? (u8vector-ref b i)) (loop (+ i 1))))) (rest-of b extra) (odd!)))))))
(def (hashed kind . parts)
  (let (d (case kind ((sha1) (Digest::sha1)) ((224) (Digest::sha224)) ((256) (Digest::sha256)) ((384) (Digest::sha384)) ((512) (Digest::sha512)) (else (odd!)))) (for-each (lambda (b) (digest-update! d b 0 (u8vector-length b))) parts) (digest-final! d)))

;; "-----BEGIN <kind>-----", lines in base64, "-----END …" => its bytes, or #f
(def (armoured text kind)
  (let* ((l (map string-trim (string-split text #\newline))) (from (member (string-append "-----BEGIN " kind "-----") l)))
    (and from
         (let loop ((l (cdr from)) (out []) (head? (string-prefix? "PGP" kind)))
           (cond
            ((or (null? l) (> (length out) 20000)) #f)
            ((string-prefix? "-----" (car l)) (and (string=? (car l) (string-append "-----END " kind "-----")) (with-catch (lambda (_) #f) (lambda () (base64-decode (string-concatenate (reverse out)))))))
            ((and head? (string=? (car l) "")) (loop (cdr l) out #f))
            ((and head? (string-contains (car l) ": ")) (loop (cdr l) out #t)) ((and head? (string-contains (car l) ":")) (loop (cdr l) out #t))
            ((and (string-prefix? "PGP" kind) (string-prefix? "=" (car l))) (loop (cdr l) out #f)) ; a checksum, which says nothing about who wrote it
            (else (loop (cdr l) (cons (car l) out) #f)))))))

;;; Packets

(defstruct packet (tag body) final: #t)
(def (packets b)
  (let ((n (u8vector-length b)))
    (let loop ((i 0) (out []))
      (cond
       ((= i n) (reverse out)) ((> (length out) 2000) (odd!))
       (else
        (let* ((first (byte b i)) (_ (unless (>= first 128) (odd!))) (new? (>= first 192)) (tag (if new? (- first 192) (quotient (- first 128) 4))))
          (let-values (((size at)
                        (if new?
                          (let (a (byte b (+ i 1))) (cond ((< a 192) (values a (+ i 2))) ((< a 224) (values (+ (* 256 (- a 192)) (byte b (+ i 2)) 192) (+ i 3))) ((= a 255) (values (number b (+ i 2) 4) (+ i 6))) (else (odd!))))
                          (let (k (modulo first 4)) (if (= k 3) (values (- n i 1) (+ i 1)) (let (w (arithmetic-shift 1 k)) (values (number b (+ i 1) w) (+ i 1 w))))))))
            (loop (+ at size) (cons (make-packet tag (piece b at size)) out)))))))))
(def (packed tag body)                      ; as Go writes one
  (let (n (u8vector-length body)) (u8vector-append (u8vector (+ 192 tag)) (cond ((< n 192) (u8vector n)) ((< n 8384) (u8vector (+ 192 (quotient (- n 192) 256)) (modulo (- n 192) 256))) (else (u8vector-append (u8vector 255) (bytes-of n 4)))) body)))

;;; Keys

(defstruct pgp-key (version made algorithm body fingerprint id usable) final: #t) ; usable: how to check: (kind spki), or #f
(def curves ; OpenPGP's and ours are the same names: bytes of a coordinate
  '((#u8(42 134 72 206 61 3 1 7) . 32) (#u8(43 129 4 0 34) . 48) (#u8(43 129 4 0 35) . 66)))
(def ed25519-old '#u8(43 6 1 4 1 218 71 15 1)) (def ed25519 '#u8(6 3 43 101 112))
(def (key-of body)
  (let* ((version (byte body 0)) (_ (unless (memv version '(4 6)) (odd!))) (made (number body 1 4)) (algorithm (byte body 5)) (at (if (= version 6) 10 6)) (size (bytes-of (u8vector-length body) (if (= version 6) 4 2)))
         (mark (if (= version 6) (hashed 256 (u8vector #x9b) size body) (hashed 'sha1 (u8vector #x99) size body)))
         (usable
          (case algorithm
            ((1 2 3) (let*-values (((n at) (mpi body at)) ((e at) (mpi body at))) (and (<= 128 (u8vector-length n) 2048) (<= (u8vector-length e) 8) ['rsa (public-key rsa (der 48 (der-number n) (der-number e))) (u8vector-length n)])))
            ((19) (let* ((n (byte body at)) (name (piece body (+ at 1) n)) (size (assoc name curves))) (let-values (((point _) (mpi body (+ at 1 n)))) (and size (= (u8vector-length point) (+ 1 (* 2 (cdr size)))) (= 4 (byte point 0)) ['ecdsa (public-key (u8vector-append ec (der 6 name)) point)]))))
            ((22) (let* ((n (byte body at)) (name (piece body (+ at 1) n))) (let-values (((point _) (mpi body (+ at 1 n)))) (and (equal? name ed25519-old) (= (u8vector-length point) 33) (= 64 (byte point 0)) ['ed25519 (public-key ed25519 (rest-of point 1))]))))
            ((27) ['ed25519 (public-key ed25519 (piece body at 32))])
            (else #f))))
    (make-pgp-key version made algorithm body mark (string-upcase (hex-encode (if (= version 6) (subu8vector mark 0 8) (subu8vector mark 12 20)))) usable)))
(def (key-can-sign? k) (and (memv (pgp-key-algorithm k) '(1 3 17 19 22 27 28)) #t))
(def (packet-text k subkey?) (base64-encode (packed (if subkey? 14 6) (pgp-key-body k)))) ; as the tables hold one
(def (packet-key text) (or-false (lambda () (let (l (packets (with-catch (lambda (_) (odd!)) (lambda () (base64-decode text))))) (and (pair? l) (memv (packet-tag (car l)) '(6 14)) (key-of (packet-body (car l))))))))

;;; Signatures

(defstruct signature (version kind algorithm hash hashed salt parts made issuer extra left) final: #t) ; hashed: what of it is signed itself; extra: its subpackets, the signed ones only
(def (subpackets b)                         ; => ((type . body) …)
  (let (n (u8vector-length b))
    (let loop ((i 0) (out []))
      (if (= i n) (reverse out)
        (let (a (byte b i))
          (let-values (((size at) (cond ((< a 192) (values a (+ i 1))) ((< a 255) (values (+ (* 256 (- a 192)) (byte b (+ i 1)) 192) (+ i 2))) (else (values (number b (+ i 1) 4) (+ i 5))))))
            (when (< size 1) (odd!)) (loop (+ at size) (cons (cons (byte b at) (piece b (+ at 1) (- size 1))) out))))))))
(def (signature-of b)
  (let* ((version (byte b 0)) (_ (unless (memv version '(4 6)) (odd!))) (w (if (= version 6) 4 2)) (kind (byte b 1)) (algorithm (byte b 2)) (hash (byte b 3)) (n (number b 4 w)) (at (+ 4 w)) (inner (map (lambda (p) (cons (modulo (car p) 128) (cdr p))) (subpackets (piece b at n)))) (at (+ at n)) (m (number b at w))
         (outer (map (lambda (p) (cons (modulo (car p) 128) (cdr p))) (subpackets (piece b (+ at w) m)))) (end (+ at w m)) (left (piece b end 2)) (salt-size (if (= version 6) (byte b (+ end 2)) 0)) (salt (if (= version 6) (piece b (+ end 3) salt-size) (u8vector))) (from (if (= version 6) (+ end 3 salt-size) (+ end 2)))
         (made (assv 2 inner)) (of (lambda (k) (let (p (or (assv k inner) (assv k outer))) (and p (cdr p))))) (issuer (of 16)) (mark (of 33)))
    (make-signature version kind algorithm (case hash ((2) 1) ((8) 256) ((9) 384) ((10) 512) ((11) 224) (else (odd!))) (subu8vector b 0 (+ 4 w n)) salt (rest-of b from) (if (and made (= 4 (u8vector-length (cdr made)))) (number (cdr made) 0 4) 0)
                    (cond ((and issuer (= 8 (u8vector-length issuer)) (not (equal? issuer (make-u8vector 8 0)))) (string-upcase (hex-encode issuer)))
                          ((and mark (memv (u8vector-length mark) '(21 33))) (string-upcase (hex-encode (if (= 6 (byte mark 0)) (piece mark 1 8) (piece mark 13 8))))) (else "")) (append inner outer) left)))
;; is it one of these bytes, by this key? weak?: SHA-1 counts too, as on keys made long ago, for what somebody says of their own key
(def (signed-by-key? s key data weak?: (weak? #f))
  (let ((how (pgp-key-usable key)) (hash (signature-hash s)) (parts (signature-parts s)))
    (and how (= (signature-algorithm s) (let (a (pgp-key-algorithm key)) (if (eqv? a 3) 1 a))) (or weak? (memv hash '(256 384 512)))
         (= (signature-version s) (pgp-key-version key))
         (or-false
          (lambda ()
            (let* ((n (u8vector-length (signature-hashed s))) (whole (u8vector-append (signature-salt s) data (signature-hashed s) (u8vector (signature-version s) 255) (bytes-of n 4))))
              (case (car how)
                ((rsa) (let-values (((v _) (mpi parts 0))) (signature-right? (cadr how) hash whole (padded v (caddr how)))))
                ((ecdsa) (let*-values (((r at) (mpi parts 0)) ((v _) (mpi parts at))) (signature-right? (cadr how) hash whole (der 48 (der-number (nothing-less r)) (der-number (nothing-less v))))))
                ((ed25519) (let (sig (if (eqv? 27 (signature-algorithm s)) (piece parts 0 64) (let*-values (((r at) (mpi parts 0)) ((v _) (mpi parts at))) (u8vector-append (padded r 32) (padded v 32)))))
                             (signature-right? (cadr how) 0 (hashed (if (eqv? hash 1) 'sha1 hash) whole) sig)))
                (else #f))))))))
(def (nothing-less b) (if (zero? (u8vector-length b)) (odd!) b))
(def (read-signature text)                  ; an armoured one of a file => it, or #f
  (let (b (armoured text "PGP SIGNATURE")) (and b (or-false (lambda () (let (l (packets b)) (and (pair? l) (eqv? 2 (packet-tag (car l))) (signature-of (packet-body (car l))))))))))

;;; A key with its names and subkeys, as somebody exports it

(defstruct key-ring (key names expires subkeys) final: #t) ; names: ((text . revoked?) …), signed by the key; expires: seconds after 1970, or 0: never; subkeys: ((key . expires) …)
(def (key-bytes k) (let (b (pgp-key-body k)) (if (= 6 (pgp-key-version k)) (u8vector-append (u8vector #x9b) (bytes-of (u8vector-length b) 4) b) (u8vector-append (u8vector #x99) (bytes-of (u8vector-length b) 2) b))))
(def (inner s type) (let (p (assv type (signature-extra s))) (and p (cdr p))))
(def (ends key s) (let (p (inner s 9)) (if (and p (= 4 (u8vector-length p)) (> (number p 0 4) 0)) (+ (pgp-key-made key) (number p 0 4)) 0)))
(def (read-keys text)                       ; => key-rings, or #f: it isn't one
  (let (b (armoured text "PGP PUBLIC KEY BLOCK"))
    (and b
         (or-false
          (lambda ()
            (let loop ((l (packets b)) (out []))
              (if (null? l) (and (pair? out) (reverse out))
                (if (not (eqv? 6 (packet-tag (car l)))) (odd!)
                  (let-values (((mine others) (until-key (cdr l)))) (loop others (cons (ring-of (key-of (packet-body (car l))) mine) out)))))))))))
(def (until-key l) (let loop ((l l) (mine [])) (if (or (null? l) (eqv? 6 (packet-tag (car l)))) (values (reverse mine) l) (loop (cdr l) (cons (car l) mine)))))
(def (ring-of key l)
  (let ((names []) (subkeys []) (expires 0) (first-named #f) (gone? #f))
    (def (signed? s . parts) (and s (or (string=? (signature-issuer s) "") (string=? (signature-issuer s) (pgp-key-id key))) (signed-by-key? s key (u8vector-concatenate (cons* (key-bytes key) parts)) weak?: #t)))
    (def (read-one b) (or-false (lambda () (signature-of b)))) ; one of a kind that isn't known is somebody else's word
    (let loop ((l l) (about #f))            ; about: what the signatures that follow are of: #f the key, a name's bytes, a subkey, or 'other
      (when (pair? l)
        (let* ((tag (packet-tag (car l))) (body (packet-body (car l))))
          (cond
           ((eqv? tag 13) (loop (cdr l) body)) ((eqv? tag 14) (loop (cdr l) (or (or-false (lambda () (key-of body))) 'other)))
           ((not (eqv? tag 2)) (loop (cdr l) 'other))
           (else
            (let* ((s (read-one body)) (kind (and s (signature-kind s))))
              (cond
               ((or (not s) (eq? about 'other)) #!void)
               ((not about) (when (and (memv kind '(31 32)) (signed? s)) (if (eqv? kind 32) (set! gone? #t) (when (> (ends key s) 0) (set! expires (ends key s))))))
               ((u8vector? about)
                (let ((name (with-catch (lambda (_) #f) (lambda () (utf8->string about)))) (data (u8vector-append (u8vector #xb4) (bytes-of (u8vector-length about) 4) about)))
                  (when (and name (memv kind '(16 17 18 19 48)) (signed? s data))
                    (if (eqv? kind 48) (set! names (map (lambda (n) (if (string=? (car n) name) (cons name #t) n)) (if (assoc name names) names (cons (cons name #t) names))))
                      (begin (unless (assoc name names) (set! names (cons (cons name #f) names)))
                             (when (or (not first-named) (let (p (inner s 25)) (and p (= 1 (u8vector-length p)) (= 1 (u8vector-ref p 0))))) (set! first-named #t) (set! expires (ends key s))))))))
               ((and (memv kind '(24 40)) (signed? s (key-bytes about)))
                (if (eqv? kind 40) (set! subkeys (filter (lambda (p) (not (equal? (pgp-key-fingerprint (car p)) (pgp-key-fingerprint about)))) subkeys))
                  (let* ((flags (inner s 27)) (signs? (and flags (> (u8vector-length flags) 0) (bit-set? 1 (u8vector-ref flags 0)))) (back (inner s 32)) (back (and back (read-one back))))
                    ;; a subkey that signs has to say itself that it belongs here: else anybody could claim what another's key has signed
                    (when (or (not (key-can-sign? about)) (and back (eqv? 25 (signature-kind back)) (signed-by-key? back about (u8vector-append (key-bytes key) (key-bytes about)) weak?: #t)))
                      (set! subkeys (append (filter (lambda (p) (not (equal? (pgp-key-fingerprint (car p)) (pgp-key-fingerprint about)))) subkeys) [(cons about (ends about s))])))
                    signs?))))
              (loop (cdr l) about)))))))
    (when (or gone? (null? names)) (odd!))
    (make-key-ring key (reverse names) expires subkeys)))

;; as another program reads it: the packets of the key with this id out of what was pasted once, or no bytes; and bytes as text
(def (key-packets text id)
  (let (b (armoured text "PGP PUBLIC KEY BLOCK"))
    (or (and b
             (or-false
              (lambda ()
                (let loop ((l (packets b)) (mine? #f) (out []))
                  (if (null? l) (u8vector-concatenate (reverse out))
                    (let* ((p (car l)) (mine? (if (eqv? 6 (packet-tag p)) (string=? id (pgp-key-id (key-of (packet-body p)))) mine?))) (loop (cdr l) mine? (if mine? (cons (packed (packet-tag p) (packet-body p)) out) out))))))))
        (u8vector))))
(def (armour kind note b)                   ; note: a line's text, or #f
  (let* ((s (base64-encode b)) (n (string-length s)) (sum (checksum b)))
    (string-append "-----BEGIN " kind "-----\n" (if note (string-append "Note: " note "\n") "") "\n"
                   (let loop ((i 0) (out [])) (if (>= i n) (string-concatenate (reverse out)) (loop (+ i 64) (cons "\n" (cons (substring s i (min n (+ i 64))) out)))))
                   (if (zero? n) "\n" "") "=" (base64-encode (bytes-of sum 3)) "\n-----END " kind "-----")))
(def (checksum b)                           ; CRC-24
  (let loop ((i 0) (crc #xb704ce))
    (if (= i (u8vector-length b)) crc
      (loop (+ i 1) (let turn ((k 0) (c (bitwise-xor crc (* 65536 (u8vector-ref b i))))) (if (= k 8) c (turn (+ k 1) (let (c (* 2 c)) (if (>= c #x1000000) (bitwise-xor c #x1864cfb) c)))))))))

;;; OpenSSH

(def (field-reader b) (let (at 0) (lambda ((n #f)) (if n (let (p (piece b at n)) (set! at (+ at n)) p) (let* ((size (number b at 4)) (p (piece b (+ at 4) size))) (set! at (+ at 4 size)) p)))))
(def (ssh-field b) (u8vector-append (bytes-of (u8vector-length b) 4) b))
(def (word b) (with-catch (lambda (_) (odd!)) (lambda () (utf8->string b))))
;; line: a public key as authorized_keys has it; space: what the signature is for ("git"). data: bytes
(def (ssh-signature-right? line text space data)
  (or-false
   (lambda ()
     (let* ((l (string-split line #\space)) (key (if (>= (length l) 2) (with-catch (lambda (_) (odd!)) (lambda () (base64-decode (cadr l)))) (odd!))) (b (or (armoured text "SSH SIGNATURE") (odd!))) (next (field-reader b)))
       (and (equal? (next 6) (string->utf8 "SSHSIG")) (= 1 (number (next 4) 0 4)) (equal? (next) key)
            (let* ((for (next)) (reserved (next)) (hash (next)) (sig (field-reader (next))) (size (cond ((equal? (word hash) "sha256") 256) ((equal? (word hash) "sha512") 512) (else (odd!)))))
              (and (equal? for (string->utf8 space))
                   (ssh-signed? key sig (u8vector-append (string->utf8 "SSHSIG") (ssh-field for) (ssh-field reserved) (ssh-field hash) (ssh-field (hashed size data)))))))))))
(def (ssh-signed? key sig data)
  (let* ((next (field-reader key)) (kind (word (next))) (as (word (sig))) (s (sig)))
    (def (two s) (let* ((f (field-reader s)) (r (f)) (v (f))) (der 48 (der-number (nothing-less r)) (der-number (nothing-less v)))))
    (def (by-token data) (let* ((app (next)) (flags (sig 1)) (count (sig 4))) (unless (bit-set? 0 (u8vector-ref flags 0)) (odd!)) (u8vector-append (hashed 256 app) flags count (hashed 256 data)))) ; somebody has to have touched it
    (def (curve name size) (let (point (begin (next) (next))) (unless (and (= (u8vector-length point) (+ 1 (* 2 size))) (= 4 (byte point 0))) (odd!)) (public-key (u8vector-append ec (der 6 name)) point)))
    (cond
     ((string=? kind "ssh-rsa") (let* ((e (next)) (n (next))) (and (member as '("rsa-sha2-256" "rsa-sha2-512")) (<= 128 (u8vector-length n) 2049) (signature-right? (public-key rsa (der 48 (der-number n) (der-number e))) (if (string=? as "rsa-sha2-256") 256 512) data s))))
     ((not (string=? kind as)) #f)
     ((string=? kind "ssh-ed25519") (signature-right? (public-key ed25519 (let (p (next)) (if (= 32 (u8vector-length p)) p (odd!)))) 0 data s))
     ((string=? kind "ecdsa-sha2-nistp256") (signature-right? (curve (car (car curves)) 32) 256 data (two s))) ((string=? kind "ecdsa-sha2-nistp384") (signature-right? (curve (car (cadr curves)) 48) 384 data (two s))) ((string=? kind "ecdsa-sha2-nistp521") (signature-right? (curve (car (caddr curves)) 66) 512 data (two s)))
     ((string=? kind "sk-ssh-ed25519@openssh.com") (let* ((p (next)) (whole (by-token data))) (and (= 32 (u8vector-length p)) (signature-right? (public-key ed25519 p) 0 whole s))))
     ((string=? kind "sk-ecdsa-sha2-nistp256@openssh.com") (let* ((k (curve (car (car curves)) 32)) (whole (by-token data))) (signature-right? k 256 whole (two s))))
     (else #f))))
