;;; files.ss: files sent along with releases, issues and comments: where they lie and what they belong to (models/repo/attachment.go,
;;; services/attachment). They lie in the storage's area "attachments" at a/b/ab…: the first letters of their names, which are uuids.
(import :std/io :std/string/misc "../text/patterns" :std/encoding/hex (only-in :std/crypto/random random-bytes)
        (only-in "model" text) "../template/value" "settings" "helpers" "db" "storage" "web")
(export #t)

(def (attachments-on?) (setting-on? "attachment.ENABLED" #t))
(def (uuid? s) (and (string? s) (rx-find "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$" s) #t))
(def (new-uuid)
  (let (b (random-bytes 16))
    (u8vector-set! b 6 (bitwise-ior 64 (bitwise-and 15 (u8vector-ref b 6)))) (u8vector-set! b 8 (bitwise-ior 128 (bitwise-and 63 (u8vector-ref b 8))))
    (let (s (hex-encode b)) (joined (map (lambda (p) (substring s (car p) (cdr p))) '((0 . 8) (8 . 12) (12 . 16) (16 . 20) (20 . 32))) "-"))))
(def (place-of-file uuid) (unless (uuid? uuid) (error "not an attachment's name" uuid)) (string-append (substring uuid 0 1) "/" (substring uuid 1 2) "/" uuid))
(def (forget-file! uuid) (forget-kept! "attachments" (place-of-file uuid)))
(def (drop-file! a) (when (string=? (text (hash-ref a 'external_url)) "") (forget-file! (hash-ref a 'uuid))))
;; a limit in MB, as app.ini says it: 0 or less is none, as in Forgejo
(def (megabytes key usual) (let (n (string->number (setting key (number->string usual)))) (if (exact-integer? n) (max n 0) usual)))
(def (limit-in-bytes megabytes) (if (zero? megabytes) (expt 2 60) (* 1048576 megabytes)))
(def (shown-limit megabytes) (if (zero? megabytes) "" megabytes)) ; for the pages: their script takes "0" for "nothing fits", and "" for no limit
(def (largest-file) (limit-in-bytes (megabytes "attachment.MAX_SIZE" 2048)))
(def (largest-brought) (let (n (megabytes "attachment.MAX_SIZE" 2048)) (limit-in-bytes (if (zero? n) 2048 n)))) ; from another server: never without a limit

;; Keeps what fill writes. fill: (lambda (take) …), take: (lambda (buffer start end) …). => (uuid . size), or #f: too large. Nothing stays of what fails.
(def (keep-file! fill)
  (let* ((uuid (new-uuid)) (path (aside-for "attachments" (place-of-file uuid))) (size 0) (most (largest-file)) (whole? #f))
    (unwind-protect
      (begin
        (using (writer (open-file-writer path) : Writer)
          (unwind-protect
            (let/cc stop (fill (lambda (b start end) (set! size (+ size (- end start))) (when (> size most) (stop #f)) (writer.write b start end))) (set! whole? #t))
            (writer.close)))
        (and whole? (begin (put-away! "attachments" (place-of-file uuid) path) (cons uuid size))))
      (forget-aside! path))))
;; after a change that failed: what was kept for it goes, unless a row has it all the same (the connection to the database was lost at its very end)
(def (drop-kept! uuid)
  (with-catch (lambda (e) (log-line "error: a file was left that may belong to nothing: attachments/" (place-of-file uuid) ": " (trouble-words e)))
    (lambda () (unless (value "SELECT id FROM attachment WHERE uuid = ? LIMIT 1" uuid) (forget-now! "attachments" (place-of-file uuid))))))
(def (first-bytes-of uuid most) (or (kept-part "attachments" (place-of-file uuid) 0 most) (error "an attachment is missing" uuid)))

;;; What they belong to. An upload waits, belonging to nothing, until a form of its uploader's names it.

(def (uploads-in form name)                 ; the files a form names: a field for each, or a list in JSON
  (let loop ((l form) (out []))
    (cond ((null? l) (reverse (filter uuid? out))) ((not (equal? (caar l) name)) (loop (cdr l) out))
          ((list? (cdar l)) (loop (cdr l) (append (reverse (cdar l)) out))) (else (loop (cdr l) (cons (cdar l) out))))))
;; only one's own uploads into this repository that belong to nothing yet: whoever knows the name of another's file must not get it so
(def (take-files! user-id repo-id issue-id comment-id uuids)
  (for-each (lambda (uuid) (run! "UPDATE attachment SET issue_id = ?, comment_id = ? WHERE uuid = ? AND uploader_id = ? AND repo_id = ? AND coalesce(issue_id, 0) = 0 AND coalesce(release_id, 0) = 0 AND coalesce(comment_id, 0) = 0" issue-id comment-id uuid user-id repo-id)) uuids))
(def (files-with issue-id comment-id) (rows "SELECT * FROM attachment WHERE issue_id = ? AND coalesce(comment_id, 0) = ? ORDER BY id" issue-id comment-id))
;; rows and files; the files when the change is certain
(def (drop-files! l)
  (for-each (lambda (a) (run! "DELETE FROM attachment WHERE id = ?" (hash-ref a 'id))) l)
  (for-each drop-file! l))
;; after a text was changed: files it no longer has go, new ones come
(def (keep-only! user-id repo-id issue-id comment-id uuids)
  (drop-files! (filter (lambda (a) (not (member (hash-ref a 'uuid) uuids))) (files-with issue-id comment-id)))
  (take-files! user-id repo-id issue-id comment-id uuids))

;;; Which may be sent: by the end of the name or by what they begin with, as [attachment] ALLOWED_TYPES says

(def usual-types ".avif,.cpuprofile,.csv,.dmp,.docx,.fodg,.fodp,.fods,.fodt,.gif,.gz,.jpeg,.jpg,.json,.jsonc,.log,.md,.mov,.mp4,.odf,.odg,.odp,.ods,.odt,.patch,.pdf,.png,.pptx,.svg,.tgz,.txt,.webm,.webp,.xls,.xlsx,.zip")
(def (types-for-issues) (setting "attachment.ALLOWED_TYPES" usual-types))
(def (types-for-releases) (setting "repository.release.ALLOWED_TYPES" ""))
(def (file-allowed? types name uuid) (allowed-bytes? types name (and uuid (lambda () (first-bytes-of uuid 1024))))) ; uuid: the kept file's, or #f: only the name counts
(def (allowed-bytes? types name bytes)      ; bytes: how it begins, or who tells that, or #f
  (let* ((l (filter (lambda (s) (not (string=? s ""))) (map (lambda (s) (string-downcase (string-trim s))) (string-split (rx-replace* "\\|" types ",") #\,)))) (name (let (i (string-rindex name #\/)) (if i (substring name (+ i 1) (string-length name)) name))) (dot (string-rindex name #\.)))
    (or (null? l) (and (member "*/*" l) #t) (and dot (member (string-downcase (substring name dot (string-length name))) l) #t)
        (and bytes (let (kind (detected-type (if (procedure? bytes) (bytes) bytes))) (ormap (lambda (t) (or (string=? t kind) (and (rx-find "^[a-z]+/\\*$" t) (string-prefix? (substring t 0 (- (string-length t) 1)) kind)))) l))))))

;; Go's http.DetectContentType, without "; charset=…"
(def tags '("<!DOCTYPE HTML" "<HTML" "<HEAD" "<SCRIPT" "<IFRAME" "<H1" "<DIV" "<FONT" "<TABLE" "<A" "<STYLE" "<TITLE" "<B" "<BODY" "<BR" "<P" "<!--"))
(def beginnings
  (map (lambda (p) (cons (if (string? (car p)) (map char->integer (string->list (car p))) (car p)) (cdr p)))
       '(("%PDF-" . "application/pdf") ("%!PS-Adobe-" . "application/postscript") ((254 255 #f #f) . "text/plain") ((255 254 #f #f) . "text/plain") ((239 187 191 #f) . "text/plain")
         ((0 0 1 0) . "image/x-icon") ((0 0 2 0) . "image/x-icon") ("BM" . "image/bmp") ("GIF87a" . "image/gif") ("GIF89a" . "image/gif")
         ((82 73 70 70 #f #f #f #f 87 69 66 80 86 80) . "image/webp") ((137 80 78 71 13 10 26 10) . "image/png") ((255 216 255) . "image/jpeg")
         ((70 79 82 77 #f #f #f #f 65 73 70 70) . "audio/aiff") ("ID3" . "audio/mpeg") ((79 103 103 83 0) . "application/ogg") ((77 84 104 100 0 0 0 6) . "audio/midi")
         ((82 73 70 70 #f #f #f #f 65 86 73 32) . "video/avi") ((82 73 70 70 #f #f #f #f 87 65 86 69) . "audio/wave") (mp4 . "video/mp4") ((26 69 223 163) . "video/webm")
         (eot . "application/vnd.ms-fontobject") ((0 1 0 0) . "font/ttf") ("OTTO" . "font/otf") ("ttcf" . "font/collection") ("wOFF" . "font/woff") ("wOF2" . "font/woff2")
         ((31 139 8) . "application/x-gzip") ((80 75 3 4) . "application/zip") ((82 97 114 33 26 7 0) . "application/x-rar-compressed") ((82 97 114 33 26 7 1 0) . "application/x-rar-compressed") ((0 97 115 109) . "application/wasm"))))
(def (detected-type bytes)
  (let* ((n (min 512 (u8vector-length bytes))) (at (lambda (i) (and (< i n) (u8vector-ref bytes i)))) (first (let loop ((i 0)) (if (memv (at i) '(9 10 12 13 32)) (loop (+ i 1)) i)))
         (begins? (lambda (l) (let loop ((l l) (i 0)) (or (null? l) (and (at i) (or (not (car l)) (eqv? (car l) (at i))) (loop (cdr l) (+ i 1)))))))
         (tag? (lambda (s) (let (m (string-length s)) (and (let loop ((k 0)) (or (= k m) (let ((b (at (+ first k))) (c (char->integer (string-ref s k)))) (and b (eqv? c (if (and (<= 97 b 122) (<= 65 c 90)) (- b 32) b)) (loop (+ k 1)))))) (memv (at (+ first m)) '(32 62))))))
         (mp4? (lambda ()
                 (and (>= n 12) (let (box (+ (* 16777216 (at 0)) (* 65536 (at 1)) (* 256 (at 2)) (at 3))) (and (>= n box) (zero? (modulo box 4)) (eqv? (at 4) 102) (eqv? (at 5) 116) (eqv? (at 6) 121) (eqv? (at 7) 112)
                   (let loop ((i 8)) (and (< i box) (or (and (not (= i 12)) (eqv? (at i) 109) (eqv? (at (+ i 1)) 112) (eqv? (at (+ i 2)) 52)) (loop (+ i 4)))))))))))
    (cond
     ((ormap tag? tags) "text/html") ((let loop ((k 0) (l '(60 63 120 109 108))) (or (null? l) (and (eqv? (at (+ first k)) (car l)) (loop (+ k 1) (cdr l))))) "text/xml")
     ((find (lambda (p) (case (car p) ((mp4) (mp4?)) ((eot) (and (eqv? (at 34) 76) (eqv? (at 35) 80))) (else (begins? (car p))))) beginnings) => cdr)
     ((let loop ((i first)) (or (>= i n) (let (b (at i)) (and (not (or (<= b 8) (= b 11) (<= 14 b 26) (<= 28 b 31))) (loop (+ i 1)))))) "text/plain")
     (else "application/octet-stream"))))
