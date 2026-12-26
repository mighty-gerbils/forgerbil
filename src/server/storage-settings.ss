;;; storage-settings.ss: where app.ini wants each kind of file kept: in a folder, or in a bucket of a server that speaks S3
;;; (modules/setting/storage.go and those that call it). Only words here: nothing is opened or asked.
(import :std/error :std/string/misc "../text/patterns" "settings")
(export #t)

;; bucket: or #f, then the files lie in folder. base: what stands before each name in the bucket, "attachments/"
(defstruct kept-in (name folder bucket base direct?) final: #t transparent: #t)
;; id "": the environment says who we are
(defstruct bucket-setting (endpoint id secret bucket lookup region tls? unchecked? md5?) final: #t transparent: #t)

(def areas '("attachments" "lfs" "avatars" "repo-avatars" "repo-archive" "packages" "actions_log" "actions_artifacts"))

;; own: of this section only; inherited: or of the one above. "" is as good as nothing
(def (own section key) (or (and section (hash-get ini (string-append section "." key))) ""))
(def (inherited section key) (or (ini-get ini (string-append section "." key)) ""))
(def (section? s) (let (start (string-append s ".")) (and (find (lambda (k) (and (string-prefix? start k) (not (string-index (substring k (string-length start) (string-length k)) #\.)))) (hash-keys ini)) #t)))
(def (either a b) (if (string=? a "") b a))
(def (wrong . words) (error (string-concatenate words)))
(def (type? s) (and (member s '("local" "minio")) #t))
(def (absolute? s) (string-prefix? "/" s))
(def (beside folder s) (cond ((string=? s "") folder) ((absolute? s) s) (else (string-append folder (if (string-suffix? "/" folder) "" "/") s))))
(def (without-end s) (if (and (> (string-length s) 1) (string-suffix? "/" s)) (without-end (substring s 0 (- (string-length s) 1))) s))

;; what the one who asks for an area has: its section, a type said elsewhere, a path said elsewhere
(def (asked-by name)
  (def (section s) (and (section? s) s))
  (cond
   ((string=? name "attachments") (values (section "attachment") "" ""))
   ((string=? name "lfs") (let (old (setting "server.LFS_CONTENT_PATH" "")) (values (if (string=? old "") (section "lfs") "lfs") "" old)))
   ((string=? name "avatars") (values "avatar" (setting "picture.AVATAR_STORAGE_TYPE" "") (setting "picture.AVATAR_UPLOAD_PATH" "")))
   ((string=? name "repo-avatars") (values "repo-avatar" (setting "picture.REPOSITORY_AVATAR_STORAGE_TYPE" "") (setting "picture.REPOSITORY_AVATAR_UPLOAD_PATH" "")))
   ((string=? name "repo-archive") (values (section "repo-archive") "" ""))
   ((string=? name "packages") (values (section "packages") "" ""))
   ((string=? name "actions_artifacts") (values (section "actions.artifacts") "" ""))
   (else (values #f "" ""))))

;; the section that says how: => (values its name what its type), or #f. what: how it was found: type, named, own or default
(def (by-type type)                         ; [storage.<type>], or #f: there is none, and the type is one by itself
  (let (section (string-append "storage." type))
    (if (not (section? section)) (if (type? type) #f (wrong "there is no [" section "], and \"" type "\" is no kind of storage"))
      (let (t (either (inherited section "STORAGE_TYPE") type)) (if (type? t) (cons section t) (wrong "[" section "] STORAGE_TYPE = " t ": this is no kind of storage"))))))
(def (target name type section)
  (def (default) (values "storage" 'default (either (own "storage" "STORAGE_TYPE") "local")))
  (let* ((of-section (if (and section (string=? type "")) (inherited section "STORAGE_TYPE") "")) (type (either type of-section)))
    (if (and (type? of-section) (not (section? (string-append "storage." of-section)))) (values section 'own of-section)
      (let (found (and (not (string=? type "")) (by-type type)))
        (if found (values (car found) 'type (cdr found))
          (let (named (string-append "storage." name))
            (if (not (section? named)) (default)
              (let (t (inherited named "STORAGE_TYPE"))
                (if (string=? t "") (if (string=? (inherited named "PATH") "") (default) (values named 'named "local"))
                  (let (found (by-type t)) (if found (values (car found) 'type (cdr found)) (values named 'named t))))))))))))

(def (kept-where name)
  (let*-values (((section type path) (asked-by name)) ((from how kind) (target name type section)))
    (let (over (cond ((eq? how 'own) #f) (section section) ((and (not (eq? how 'named)) (section? (string-append "storage." name))) (string-append "storage." name)) (else #f)))
      (def (over-path) (if (and section (equal? over section)) (either (own section "PATH") path) (own over "PATH")))
      (def (on? s default) (let (s (string-downcase s)) (cond ((member s '("1" "t" "true" "y" "yes" "on")) #t) ((member s '("0" "f" "false" "n" "no" "off")) #f) (else default))))
      (cond
       ((string=? kind "local")
        (let* ((there (if (and (eq? how 'own) (equal? from section)) (either (own from "PATH") path) (own from "PATH")))
               (usual (cond ((string=? there "") (beside (data-path) name)) ((eq? how 'default) (beside (beside (data-path) there) name)) (else (beside (data-path) there)))) (mine (over-path)))
          (make-kept-in name (without-end (cond ((string=? mine "") usual) ((absolute? mine) mine) (else (beside (beside (data-path) there) mine)))) #f "" #f)))
       ((string=? kind "minio")
        (let* ((of (lambda (key default) (either (inherited from (string-append "MINIO_" key)) default))) (base (of "BASE_PATH" "")) (sum (of "CHECKSUM_ALGORITHM" "default")) (lookup (of "BUCKET_LOOKUP" "auto"))
               (base (cond ((string=? base "") (string-append name "/")) ((eq? how 'default) (string-append (without-end base) "/" name "/")) (else base))))
          (unless (member sum '("default" "md5")) (wrong "MINIO_CHECKSUM_ALGORITHM = " sum ": only default and md5 are known"))
          (unless (member lookup '("auto" "dns" "path")) (wrong "MINIO_BUCKET_LOOKUP = " lookup ": only auto, dns and path are known"))
          (make-kept-in name "" (make-bucket-setting (of "ENDPOINT" "localhost:9000") (of "ACCESS_KEY_ID" "") (of "SECRET_ACCESS_KEY" "") (either (own over "MINIO_BUCKET") (of "BUCKET" "gitea")) lookup
                                  (of "LOCATION" "") (on? (of "USE_SSL" "") #f) (on? (of "INSECURE_SKIP_VERIFY" "") #f) (string=? sum "md5"))
            (clean-base (either (own over "MINIO_BASE_PATH") base)) (on? (own over "SERVE_DIRECT") (on? (inherited from "SERVE_DIRECT") #f)))))
       (else (wrong "STORAGE_TYPE = " kind ": this is no kind of storage"))))))
;; as Go joins a path: no "/" at the beginning, none twice, nothing leads up; with one at its end unless it is empty
(def (clean-base s)
  (let loop ((l (string-split s #\/)) (out []))
    (cond ((null? l) (string-concatenate (map (cut string-append <> "/") (reverse out)))) ((member (car l) '("" ".")) (loop (cdr l) out)) ((string=? (car l) "..") (loop (cdr l) (if (pair? out) (cdr out) out))) (else (loop (cdr l) (cons (car l) out))))))

;; what is wrong with what app.ini says of storage: a sentence for each area
(def (storage-faults)
  (filter-map
   (lambda (name)
     (with-catch (lambda (e) (string-append "files of " name ": " (if (Error? e) (Error-message e) "their storage can't be read")))
       (lambda () (let* ((k (kept-where name)) (b (kept-in-bucket k))) (and b (string=? (bucket-setting-id b) "") (not (key-of-environment)) (string-append "files of " name ": there is no MINIO_ACCESS_KEY_ID, neither here nor in the environment"))))))
   areas))
;; => [id secret session's token], or #f
(def (key-of-environment)
  (let (env (lambda names (or (ormap (lambda (n) (let (v (getenv n #f)) (and v (not (string=? v "")) v))) names) "")))
    (let ((pair (lambda (id secret token) (and (not (string=? id "")) (not (string=? secret "")) [id secret token]))))
      (or (pair (env "MINIO_ROOT_USER" "MINIO_ACCESS_KEY") (env "MINIO_ROOT_PASSWORD" "MINIO_SECRET_KEY") "") (pair (env "AWS_ACCESS_KEY_ID" "AWS_ACCESS_KEY") (env "AWS_SECRET_ACCESS_KEY" "AWS_SECRET_KEY") (env "AWS_SESSION_TOKEN"))))))
