;;; storage.ss: files kept beside the database (modules/storage): attachments, LFS, pictures, packages, what jobs leave. Each kind is an area,
;;; which lies in a folder or, when app.ini says so, in a bucket of S3 (s3.ss), under the names Forgejo gives. Everything that keeps, reads or
;;; throws away such a file does it here. A file is written aside first and takes its place when it is all there. S3 is another server:
;;; never ask it within a transaction, which would stop everybody; what is thrown away there goes when the transaction is over.
(import :std/error :std/io :std/string/misc :std/encoding/hex (only-in :std/crypto/random random-bytes) "settings" "storage-settings" "s3" (only-in "db" in-one? after-commit!) (only-in "web" make-answer rq-method log-line plain stream!))
(export start-storage! away? store-of store-folder trouble-words area-folder kept-names make-folders! path-directory* named aside-for aside-in forget-aside! put-away! keep-whole! forget-kept! forget-now! forget-below!
        young-again! hold! let-go! held? with-held kept-size kept-path kept-pieces kept-part kept-whole with-kept-file kept-in-blocks kept-again kept-link sent-on kept-answer)

(defstruct store (area folder s3 base direct? md5?) final: #t) ; s3: or #f, then they lie in folder

;;; Which it is, by app.ini as it was read last

(def stores []) (def stores-from #f) (def stores-lock (make-mutex 'stores))
(def clients [])                            ; (bucket-setting . s3): areas in one bucket share what was found out about it
(def (store-of area)
  (with-lock stores-lock
    (lambda ()
      (unless (eq? stores-from ini) (set! stores []) (set! clients []) (set! stores-from ini))
      (let (there (assoc area stores))
        (if there (cdr there)
          (let* ((k (kept-where area)) (b (kept-in-bucket k)) (s (make-store area (kept-in-folder k) (and b (client-of b)) (kept-in-base k) (kept-in-direct? k) (and b (bucket-setting-md5? b))))) (set! stores (cons (cons area s) stores)) s))))))
(def (client-of b)
  (let (same (cons (bucket-setting-bucket b) (map (lambda (of) (of b)) (list bucket-setting-endpoint bucket-setting-id bucket-setting-secret bucket-setting-lookup bucket-setting-region bucket-setting-tls? bucket-setting-unchecked?))))
    (cond
     ((assoc same clients) => cdr)
     (else
      (with ([id secret token] (if (string=? (bucket-setting-id b) "") (or (key-of-environment) (error "there is no key for S3, neither in app.ini nor in the environment")) [(bucket-setting-id b) (bucket-setting-secret b) ""]))
        (let (s (new-s3 (bucket-setting-endpoint b) (bucket-setting-bucket b) id secret token: token region: (bucket-setting-region b) lookup: (bucket-setting-lookup b) tls?: (bucket-setting-tls? b) unchecked?: (bucket-setting-unchecked? b)))
          (set! clients (cons (cons same s) clients)) s))))))
(def (away? area) (and (store-s3 (store-of area)) #t))
(def (area-folder area) (let (st (store-of area)) (and (not (store-s3 st)) (store-folder st)))) ; or #f: it is in S3
;; the names of all there is in an area that is in S3
(def (kept-names area) (let* ((st (store-of area)) (base (store-base st)) (n (string-length base))) (filter-map (lambda (k) (and (> (string-length k) n) (not (string-suffix? "/" k)) (substring k n (string-length k)))) (s3-names (store-s3 st) base))))
;; at the start: the buckets answer, and nothing is left of files that were on their way. Raises what is wrong
(def (start-storage!)
  (with-catch void (lambda () (let (folder (spare-folder)) (when (file-exists? folder) (for-each (lambda (n) (delete-file (string-append folder "/" n))) (directory-files folder))))))
  (let loop ((l areas) (seen []))
    (when (pair? l)
      (let (s (store-s3 (store-of (car l))))
        (when (and s (not (memq s seen)))
          (let again ((left 5)) (with-catch (lambda (e) (if (and (> left 1) (s3-fault? e) (= 0 (s3-fault-status e))) (begin (log-line "forgerbil: " (trouble-words e) "; once more") (thread-sleep! 3) (again (- left 1))) (error (trouble-words e)))) (lambda () (s3-ready! s)))) ; it may start beside us
          (log-line "forgerbil: files are kept in " (s3-place s)))
        (loop (cdr l) (if s (cons s seen) seen))))))
(def (trouble-words e) (cond ((s3-fault? e) (s3-fault-words e)) ((Error? e) (Error-message e)) (else (call-with-output-string (cut display-exception e <>)))))

;;; Names and folders

(def (named name) (when (or (string=? name "") (string-prefix? "/" name) (string-index name #\nul) (member ".." (string-split name #\/))) (error "not a file's name" name)) name)
(def (make-folders! path) (unless (file-exists? path) (make-folders! (path-directory* path)) (with-catch (lambda (e) (unless (file-exists? path) (raise e))) (lambda () (create-directory path)))))
(def (path-directory* p) (let (i (string-rindex p #\/)) (if (and i (> i 0)) (substring p 0 i) "/")))
(def (path-in st name) (string-append (store-folder st) "/" (named name)))
;; pictures lay in the data folder whatever [picture] said, before this server read it: those are found there still
(def (there-in st name)                     ; => its path, or #f
  (let (path (path-in st name))
    (cond ((file-exists? path) path) ((member (store-area st) '("avatars" "repo-avatars")) (let (old (string-append (data-path) "/" (store-area st) "/" name)) (and (file-exists? old) old))) (else #f))))
(def (key-in st name)
  (when (in-one?) (log-line "error: S3 is asked within a transaction: " (store-area st) "/" name))
  (string-append (store-base st) (named name)))
(def (spare-folder) (string-append (data-path) "/tmp/forgerbil-s3"))
(def (some-name) (hex-encode (random-bytes 16)))
;; where to write what shall be called name: beside its place, or in a folder of ours when it goes to S3
(def (aside-for area name) (let* ((st (store-of area)) (path (if (store-s3 st) (string-append (spare-folder) "/" (some-name)) (string-append (path-in st name) "." (some-name))))) (make-folders! (path-directory* path)) path))
;; the same for who doesn't know its name yet: in the area's own folder tmp
(def (aside-in area) (let* ((st (store-of area)) (folder (if (store-s3 st) (spare-folder) (path-in st "tmp")))) (make-folders! folder) (string-append folder "/" (some-name))))
(def (forget-aside! path) (when (file-exists? path) (delete-file path)))

;;; Keeping

;; a file written aside takes its place; when that fails it is still there, for its writer to throw away. sha: its sha256, when it is known
(def (put-away! area name path (sha #f))
  (let* ((st (store-of area)) (s (store-s3 st)))
    (if (not s) (let (to (path-in st name)) (make-folders! (path-directory* to)) (rename-file path to))
      (begin (s3-put! s (key-in st name) path sha: sha md5?: (store-md5? st)) (forget-blocks! area name) (forget-aside! path)))))
(def (keep-whole! area name bytes)
  (let (path (aside-for area name))
    (unwind-protect (begin (using (w (open-file-writer path) : Writer) (unwind-protect (w.write bytes 0 (u8vector-length bytes)) (w.close))) (put-away! area name path)) (forget-aside! path))))
;; within a transaction: when it is over. What can't be thrown away is said in the log and stays
(def (forget-kept! area name) (after-commit! (lambda () (with-catch (lambda (e) (log-line "error: could not be removed: " area "/" name ": " (trouble-words e))) (lambda () (forget-now! area name))))))
(def (forget-now! area name)                ; raises what fails
  (let* ((st (store-of area)) (s (store-s3 st)))
    (if s (begin (s3-delete! s (key-in st name)) (forget-blocks! area name)) (let (path (there-in st name)) (when path (delete-file path))))))
(def (forget-below! area folder)            ; all in a folder, and it
  (after-commit!
   (lambda ()
     (with-catch (lambda (e) (log-line "error: could not be removed: " area "/" folder ": " (trouble-words e)))
       (lambda ()
         (let* ((st (store-of area)) (s (store-s3 st)))
           (if s (for-each (cut s3-delete! s <>) (s3-names s (string-append (key-in st folder) "/")))
             (let gone ((path (path-in st folder))) (when (file-exists? path) (if (eq? 'directory (file-info-type (file-info path #f))) (begin (for-each (lambda (n) (gone (string-append path "/" n))) (directory-files [path: path ignore-hidden: 'dot-and-dot-dot])) (delete-directory path)) (delete-file path)))))))))))

;; A file that is there already and that somebody is about to need: it counts as new from now on. `doctor --fix`, a process of its own, sees neither
;; the row that is still to come nor who holds what, only that a file is old. So: first this, then look whether it is there. Nothing for S3
(def (young-again! area name)
  (let* ((st (store-of area)) (path (and (not (store-s3 st)) (there-in st name)))) (when path (with-catch void (lambda () (file-last-access-and-modification-times-set! path)))))) ; without more: now

;; Files with names made of what they hold belong to several rows: one goes with the last of them. While somebody is keeping one it is held,
;; so that it doesn't go between being seen there and getting its row. lock: what is held while such rows and files come or go; not held by who calls with-held
(def holds (make-hash-table))
(def (hold! area name (n 1))                ; with the lock, as the two that follow
  (let* ((key (string-append area "/" name)) (now (+ n (or (hash-get holds key) 0)))) (if (> now 0) (hash-put! holds key now) (hash-remove! holds key))))
(def (let-go! area name) (hold! area name -1))
(def (held? area name) (and (hash-get holds (string-append area "/" name)) #t))
(def (with-held lock area name use) (with-lock lock (lambda () (hold! area name))) (unwind-protect (use) (with-lock lock (lambda () (let-go! area name)))))

;;; Reading

(def (kept-size area name)                  ; => how many bytes, or #f: it isn't there
  (let* ((st (store-of area)) (s (store-s3 st))) (if s (s3-size s (key-in st name)) (let (path (there-in st name)) (and path (file-info-size (file-info path)))))))
(def (kept-path area name) (let (st (store-of area)) (and (not (store-s3 st)) (or (there-in st name) (path-in st name))))) ; or #f: it is in no folder
;; take: (lambda (buffer how-many) …). Raises when it isn't there or ends before
(def (kept-pieces area name from count take)
  (let* ((st (store-of area)) (s (store-s3 st)))
    (when (> count 0)
      (if s (pieces-from s (key-in st name) from count take)
        (call-with-input-file (or (there-in st name) (error "this file is missing" area name))
          (lambda (port)
            (unless (zero? from) (input-port-byte-position port from))
            (let (b (make-u8vector 65536)) (let loop ((left count)) (when (> left 0) (let (n (read-subu8vector b 0 (min left 65536) port)) (if (zero? n) (error "a file ended early" area name) (begin (take b n) (loop (- left n))))))))))))))
;; a connection that breaks off is made again from where it was
(def (pieces-from s key from count take)
  (let ((at from) (end (+ from count)) (final? #f) (b (make-u8vector 65536)))
    (let loop ((tries 0))
      (when (< at end)
        (let (before at)
          (with-catch
           (lambda (e) (when (or final? (s3-fault? e) (and (= at before) (>= tries 3))) (raise e)))
           (lambda ()
             (unless (s3-get s key at (- end at)
                       (lambda (_ reader)
                         (unless reader (error "an object is empty" key))
                         (using (r reader : Reader)
                           (let more () (when (< at end) (let (n (r.read b 0 (min 65536 (- end at)) 0)) (when (zero? n) (error "an object ended early" key)) (set! final? #t) (take b n) (set! final? #f) (set! at (+ at n)) (more))))) #t))
               (set! final? #t) (error "this file is missing in S3" key))))
          (loop (if (= at before) (+ tries 1) 0)))))))
;; a small part of an object in one request => (size-of-all . bytes), or #f: it isn't there. Beyond its end there are no bytes
(def (part-of s key from count)
  (def (part)
    (s3-get s key from count
      (lambda (total reader)
        (let* ((want (max 0 (min count (- total from)))) (b (make-u8vector want)))
          (when (and reader (> want 0)) (using (r reader : Reader) (unless (= want (r.read b 0 want want)) (error "an object ended early" key))))
          (cons total b)))))
  (or (let again ((left 2)) (with-catch (lambda (e) (if (or (zero? left) (s3-fault? e)) (raise e) (again (- left 1)))) part))
      (let (size (s3-size s key)) (and size (cons size (u8vector))))))
;; => so many bytes, or fewer when it ends before; #f: it isn't there
(def (kept-part area name from count)
  (let* ((st (store-of area)) (s (store-s3 st)))
    (if (and s (> count 0)) (let (p (part-of s (key-in st name) from count)) (and p (cdr p)))
      (let (size (kept-size area name)) (and size (bytes-between area name from (min count (max 0 (- size from)))))))))
(def (kept-whole area name) (let (size (kept-size area name)) (and size (bytes-between area name 0 size))))
(def (bytes-between area name from count) (let (out (open-output-u8vector)) (kept-pieces area name from count (lambda (b n) (write-subu8vector b 0 n out))) (get-output-u8vector out)))
;; use is given the path of a file: its own, or one made of what S3 has
(def (with-kept-file area name use)
  (or (let (path (kept-path area name)) (and path (use path)))
      (let ((path (aside-for area name)) (size (or (kept-size area name) (error "this file is missing" area name))))
        (unwind-protect (begin (using (w (open-file-writer path) : Writer) (unwind-protect (kept-pieces area name 0 size (lambda (b n) (w.write b 0 n))) (w.close))) (use path)) (forget-aside! path)))))

;; What is read again and again in small pieces (logs, pictures) and never changes under its name: of S3's the last blocks are remembered
(def block-size 262144) (def most-blocks 64)
(def blocks []) (def blocks-lock (make-mutex 'blocks)) ; ((area/name . number) size-of-all . bytes) …, the last one used first
(def (forget-blocks! area name) (let (key (string-append area "/" name)) (with-lock blocks-lock (lambda () (set! blocks (filter (lambda (b) (not (string=? (caar b) key))) blocks))))))
(def (block-of st name i)                   ; => (size-of-all . bytes), or #f: it isn't there
  (let* ((key (cons (string-append (store-area st) "/" name) i)) (first! (lambda (b) (set! blocks (cons b (let up-to ((l (filter (lambda (o) (not (equal? (car o) key))) blocks)) (n (- most-blocks 1))) (if (or (null? l) (zero? n)) [] (cons (car l) (up-to (cdr l) (- n 1))))))) (cdr b))))
    (or (with-lock blocks-lock (lambda () (let (b (assoc key blocks)) (and b (first! b)))))
        (let* ((s (store-s3 st)) (k (key-in st name))
               (b (part-of s k (* i block-size) block-size)))
          (and b (with-lock blocks-lock (lambda () (first! (cons key b)))))))))
;; => (size . at), at: (lambda (from count) …) gives just these bytes; or #f: it isn't there
(def (kept-in-blocks area name)
  (let (st (store-of area))
    (if (not (store-s3 st)) (let (size (kept-size area name)) (and size (cons size (lambda (from count) (bytes-between area name from count)))))
      (let (first (block-of st name 0))
        (and first
             (cons (car first)
               (lambda (from count)
                 (let ((out (make-u8vector count)) (end (+ from count)))
                   (when (> end (car first)) (error "a file is shorter than it says" area name))
                   (let loop ((at from))
                     (when (< at end)
                       (let* ((i (quotient at block-size)) (b (cdr (or (block-of st name i) (error "this file is missing" area name)))) (inside (- at (* i block-size))) (n (min (- end at) (- (u8vector-length b) inside))))
                         (unless (> n 0) (error "a file is shorter than it says" area name))
                         (subu8vector-move! b inside (+ inside n) out (- at from)) (loop (+ at n)))))
                   out))))))))
(def (kept-again area name) (let (p (kept-in-blocks area name)) (and p ((cdr p) 0 (car p))))) ; whole, for small ones

;;; As an answer

;; SERVE_DIRECT: => an address at S3 that is good for five minutes, or #f. shown: the name it gets where it is loaded to
(def (kept-link area name shown (kind #f))
  (let (st (store-of area))
    (and (store-s3 st) (store-direct? st)
         (s3-link (store-s3 st) (string-append (store-base st) (named name)) 300
           (append [(cons "response-content-disposition" (string-append "attachment; filename=\"" (string-concatenate (map (lambda (c) (cond ((memv c '(#\" #\\)) (string #\\ c)) ((char<? c #\space) "_") (else (string c)))) (string->list shown))) "\""))]
                   (if kind [(cons "response-content-type" kind)] []))))))
(def (sent-on rq area name shown (kind #f) (status 303)) ; => an answer that leads there, or #f. HEAD is answered here: the address is for GET only
  (let (to (and (not (equal? (rq-method rq) "HEAD")) (kept-link area name shown kind))) (and to (make-answer status (list (cons "Location" to) '("Cache-Control" . "max-age=0, private, must-revalidate")) (u8vector)))))
;; a file, or so many bytes of it; never whole in memory unless it is small
(def (kept-answer rq status area name from count headers)
  (let ((head? (equal? (rq-method rq) "HEAD")) (missing (lambda () (log-line "error: a file is missing: " area "/" name) (plain 404 "Not found.\n"))))
    (cond
     (head? (make-answer status headers (u8vector)))
     ((<= count 65536) (let (b (if (zero? count) (u8vector) (kept-part area name from count))) (if (and b (= count (u8vector-length b))) (make-answer status headers b) (missing))))
     (else (make-answer status headers (lambda (req res) (stream! rq res headers (lambda (take) (kept-pieces area name from count take)) status)))))))
