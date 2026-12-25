;;; pictures.ss: pictures of people, organisations and repositories (services/user/avatar.go, services/repository/avatar.go, modules/avatar).
;;; They are kept as they were sent, under a name made of what they hold and whose they are. Forgejo makes larger ones than
;;; AVATAR_MAX_ORIGIN_SIZE smaller; here nothing decodes them, only their first bytes are looked at.
(import :std/string/misc "../text/patterns" :std/encoding/hex (only-in :std/crypto/digest sha256) (only-in :std/crypto/random random-bytes) :std/encoding/base64
        "../template/value" "settings" "locale" "db" "model" (only-in "orgs" draw-picture!) (only-in "files" make-folders!) (only-in "issue-write" id-of now))
(export picture-fault give-picture! drop-picture! picture-form! picture-size)

;;; What a picture is: (kind width height), or #f: none that is taken

(def (picture-size b)
  (let (n (u8vector-length b))
    (def (at i) (if (< i n) (u8vector-ref b i) 0))
    (def (is? i s) (let loop ((j 0)) (or (= j (string-length s)) (and (= (at (+ i j)) (char->integer (string-ref s j))) (loop (+ j 1))))))
    (def (big i k) (let loop ((j 0) (v 0)) (if (= j k) v (loop (+ j 1) (+ (* 256 v) (at (+ i j)))))))
    (def (little i k) (let loop ((j (- k 1)) (v 0)) (if (< j 0) v (loop (- j 1) (+ (* 256 v) (at (+ i j)))))))
    (cond
     ((< n 26) #f)
     ((and (= (at 0) 137) (is? 1 "PNG") (is? 12 "IHDR")) ['png (big 16 4) (big 20 4)])
     ((or (is? 0 "GIF87a") (is? 0 "GIF89a")) ['gif (little 6 2) (little 8 2)])
     ((and (= (at 0) 255) (= (at 1) 216))
      (let loop ((i 2))
        (cond ((or (>= (+ i 9) n) (not (= (at i) 255))) #f) ((= (at (+ i 1)) 255) (loop (+ i 1)))
              ((and (<= 192 (at (+ i 1)) 207) (not (memv (at (+ i 1)) '(196 200 204)))) ['jpeg (big (+ i 7) 2) (big (+ i 5) 2)])
              (else (let (size (big (+ i 2) 2)) (and (>= size 2) (loop (+ i 2 size))))))))
     ((and (is? 0 "RIFF") (is? 8 "WEBP"))
      (cond ((is? 12 "VP8X") ['webp (+ 1 (little 24 3)) (+ 1 (little 27 3))]) ((and (is? 12 "VP8 ") (= (big 23 3) #x9d012a)) ['webp (modulo (little 26 2) 16384) (modulo (little 28 2) 16384)])
            ((and (is? 12 "VP8L") (= (at 20) 47)) (let (v (little 21 4)) ['webp (+ 1 (modulo v 16384)) (+ 1 (modulo (quotient v 16384) 16384))])) (else #f)))
     (else #f))))
(def (number name default) (or (string->number (setting (string-append "picture." name) default)) (string->number default)))
(def (picture-fault b)                      ; what a page says of one that isn't taken, or #f
  (let ((size (u8vector-length b)) (most (number "AVATAR_MAX_FILE_SIZE" "1048576")) (what (picture-size b)))
    (cond ((> size most) (tr "settings.uploaded_avatar_is_too_big" (quotient size 1024) (quotient most 1024))) ((or (not what) (zero? (cadr what)) (zero? (caddr what))) (tr "settings.uploaded_avatar_not_a_image"))
          ((> (cadr what) (number "AVATAR_MAX_WIDTH" "4096")) (string-append "image width is too large: " (number->string (cadr what)) " > " (number->string (number "AVATAR_MAX_WIDTH" "4096"))))
          ((> (caddr what) (number "AVATAR_MAX_HEIGHT" "4096")) (string-append "image height is too large: " (number->string (caddr what)) " > " (number->string (number "AVATAR_MAX_HEIGHT" "4096")))) (else #f))))

;;; Where they lie. kind: user (organisations too) or repository; x: its row. Not in a transaction: the file comes first, the old one goes last

(def (folder-of kind) (string-append (data-path) (if (eq? kind 'user) "/avatars" "/repo-avatars")))
(def (give-picture! kind x bytes)
  (let* ((name (hex-encode (sha256 (u8vector-append (string->utf8 (string-append (number->string (id-of x)) "-")) bytes)))) (path (string-append (folder-of kind) "/" name)))
    (make-folders! (folder-of kind))
    (unless (file-exists? path) (let (aside (string-append path "." (hex-encode (random-bytes 8)))) (call-with-output-file aside (lambda (o) (write-u8vector bytes o))) (rename-file aside path)))
    (now-has! kind x name 1)))
(def (drop-picture! kind x)                 ; somebody without one gets the one drawn for them
  (now-has! kind x (if (and (eq? kind 'user) (not (eqv? (hash-ref x 'type) 1))) (let (email (text (hash-ref x 'email))) (draw-picture! (if (string=? email "") (hash-ref x 'name) email))) "") 0))
(def (now-has! kind x name own)
  (let (old (text (hash-ref x 'avatar)))
    (if (eq? kind 'user) (run! "UPDATE user SET avatar = ?, use_custom_avatar = ?, updated_unix = ? WHERE id = ?" name own (now) (id-of x)) (run! "UPDATE repository SET avatar = ? WHERE id = ?" name (id-of x)))
    (when (and (rx-find "^[0-9a-f-]{1,100}$" old) (not (string=? old name)) (not (value (if (eq? kind 'user) "SELECT id FROM user WHERE avatar = ? LIMIT 1" "SELECT id FROM repository WHERE avatar = ? LIMIT 1") old)))
      (for-each (lambda (end) (with-catch void (lambda () (let (p (string-append (folder-of kind) end old)) (when (file-exists? p) (delete-file p)))))) '("/" "/resized/64/" "/resized/128/")))))

(set-drawer!
 (lambda (u)
   (with-catch (lambda (_) "")
     (lambda ()
       (let* ((email (text (hash-ref u 'email))) (name (draw-picture! (if (string=? email "") (hash-ref u 'name) email))))
         (run! "UPDATE user SET avatar = ? WHERE id = ? AND avatar = ''" name (id-of u)) (hash-put! u 'avatar name) name)))))

;; a form with a picture, or that turns to one looked up by its address. sent: a field's value. => #f, or what is wrong
(def (picture-form! kind x sent)
  (let* ((file (sent "avatar")) (file (and (u8vector? file) (> (u8vector-length file) 0) file)) (address (sent "gravatar")) (why (and file (picture-fault file))))
    (cond
     (why why)
     ((eq? kind 'repository) (when file (give-picture! kind x file)) #f)
     (file (give-picture! kind x file) #f)
     (else
      (when (and (string? address) (not (string=? address ""))) (run! "UPDATE user SET avatar_email = ?, updated_unix = ? WHERE id = ?" address (now) (id-of x)))
      (let (own? (equal? (sent "source") "local"))
        (if (and own? (string=? (text (hash-ref x 'avatar)) "")) (now-has! kind x (draw-picture! (if (string=? (text (hash-ref x 'email)) "") (hash-ref x 'name) (hash-ref x 'email))) 1) (run! "UPDATE user SET use_custom_avatar = ?, updated_unix = ? WHERE id = ?" (if own? 1 0) (now) (id-of x))))
      #f))))
