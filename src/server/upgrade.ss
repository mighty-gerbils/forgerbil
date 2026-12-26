;;; upgrade.ss: the database of a Forgejo from 14.0.2 on made into that of 17.0.4, once, before the server starts (models/forgejo_migrations).
;;; What has to change is in data/upgrades.txt, by the names Forgejo writes down of what is done. All of it is one transaction: it is there
;;; afterwards, or nothing has changed. Of a file (SQLite) a copy is kept beside it.
(import :std/string/misc :std/encoding/json :std/encoding/hex :std/encoding/base64 :std/crypto/digest "settings" "db" "sealed" "helpers" (only-in "web" log-line))
(export upgrades upgrade! known-changes)

(def (known-changes) (filter (lambda (l) (not (string=? l ""))) (string-split (read-text (string-append (assets) "/data/migrations.txt")) #\newline)))
(def (upgrades)                             ; => ((name . what to do) …), in the order of their names, as Forgejo goes
  (let loop ((l (string-split (read-text (string-append (assets) "/data/upgrades.txt")) #\newline)) (out []))
    (cond ((null? l) (list-sort (lambda (a b) (string<? (car a) (car b))) (map (lambda (p) (cons (car p) (reverse (cdr p)))) out)))
          ((or (string=? (car l) "") (string-prefix? "#" (car l))) (loop (cdr l) out))
          ((string-prefix? "-- " (car l)) (loop (cdr l) (cons [(substring (car l) 3 (string-length (car l)))] out)))
          (else (loop (cdr l) (cons (cons* (caar out) (car l) (cdar out)) (cdr out)))))))

;; file: where the database is, for SQLite, or #f
(def (upgrade! names file)
  (let ((at (time->seconds (current-time))) (all (upgrades)))
    (when file
      (let (copy (string-append file ".before-17.0.4-" (number->string (current-seconds))))
        (log-line "forgerbil: this database is of an older Forgejo. Keeping it as " copy)
        (run! "VACUUM INTO ?" copy)))
    (patiently 7200 (lambda () (in-transaction ; one statement may change every row of a table
     (lambda ()
       (for-each
        (lambda (p)
          (when (member (car p) names)
            (log-line "forgerbil: changing the tables: " (car p))
            (for-each (cut do! <> file) (cdr p))
            (run! "INSERT INTO forgejo_migration (id, created_unix) VALUES (?, ?)" (car p) (current-seconds))))
        all)
       (run! "UPDATE forgejo_sem_ver SET version = ?" "17.0.4+gitea-1.22.0")))))
    (look-at-tables-again!)
    (log-line "forgerbil: the database is Forgejo 17.0.4's now, " (length names) " changes in " (inexact->exact (ceiling (- (time->seconds (current-time)) at))) " s")))
(def (do! line file)
  (let ((kind (string-ref line 0)) (rest (substring line 2 (string-length line))))
    (case kind
      ((#\b) (run! rest)) ((#\s) (when file (run! rest))) ((#\p) (unless file (run! rest)))
      ((#\!) (cond ((string=? rest "webhook-headers") (webhook-headers!)) ((string=? rest "subject-format") (subject-format!)) ((string=? rest "last-downloads") (run! "UPDATE package_version SET last_download_unix = ? WHERE download_count > 0" (current-seconds)))
                   (else (error "upgrades.txt asks for something unknown" rest))))
      (else (error "upgrades.txt can't be read" line)))))

;; headers were sealed with SECRET_KEY by AES, and are now as everything else. One that can't be read is dropped (Forgejo drops its whole webhook)
(def (webhook-headers!)
  (for-each
   (lambda (h)
     (let* ((id (hash-ref h 'id)) (held (hash-ref h 'header_authorization_encrypted)) (held (cond ((u8vector? held) (with-catch false (lambda () (utf8->string held)))) ((string? held) held) (else ""))))
       (unless (equal? held "")
         (let (header (and held (unsealed-before held)))
           (unless header (log-line "error: the authorization header of webhook " id " can't be read with this SECRET_KEY: it is gone, set it again"))
           (run! "UPDATE webhook SET header_authorization_encrypted = ? WHERE id = ?" (and header (seal (secret-key) "webhook" "header_authorization_encrypted" id header)) id)))))
   (rows "SELECT id, header_authorization_encrypted FROM webhook WHERE header_authorization_encrypted IS NOT NULL")))
(def (secret-key) (let (s (secret-setting "security.SECRET_KEY")) (if (string=? s "") "!#@FDEWREWR&*(" s)))
(def (unsealed-before s)                    ; modules/secret: hex of AES-256-CFB of base64
  (with-catch false
    (lambda ()
      (let (b (hex-decode s))
        (and (>= (u8vector-length b) 16) (utf8->string (base64-decode (utf8->string (aes-cfb-decrypt (sha256 (string->utf8 (secret-key))) (subu8vector b 0 16) (subu8vector b 16 (u8vector-length b)))))))))))

(def (subject-format!)                      ; repositories with Actions keep the subjects of their tokens as they were
  (for-each
   (lambda (r)
     (let* ((s (hash-ref r 'config)) (s (cond ((u8vector? s) (utf8->string s)) ((and (string? s) (not (string=? s ""))) s) (else "{}"))) (o (with-catch (lambda (_) #f) (lambda () (string->json s)))) (o (if (hash-table? o) o (make-hash-table))))
       (hash-put! o (if (find string? (hash-keys o)) "OIDCSubjectFormat" 'OIDCSubjectFormat) "legacy-forgejo-v15")
       (run! "UPDATE repo_unit SET config = ? WHERE id = ?" (json->string o) (hash-ref r 'id))))
   (rows "SELECT id, config FROM repo_unit WHERE type = 10")))
