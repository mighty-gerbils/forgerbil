;;; api-keys.ss: the API's addresses for one's own SSH keys (routers/api/v1/user/key.go). A key opens more than a token may: only who
;;; sends their password can add one.
(import :std/string/misc "../text/patterns" "../template/value" "settings" "helpers" "db" "model" "web" "api" "api-objects" "accounts" (only-in "api-read" ok id-of row-id listed! user-named) (only-in "orgs" refusal? refusal-words))
(export #t)

(def (key-json c k)
  (let* ((me (call-user c)) (own? (and me (or (site-admin? c) (eqv? (row-id me) (hash-ref k 'owner_id))))))
    (list->vector
     (append ["id" (row-id k) "key" (hash-ref k 'content) "url" (string-append (app-url) "api/v1/user/keys/" (number->string (row-id k))) "title" (hash-ref k 'name) "fingerprint" (hash-ref k 'fingerprint) "created_at" (time-of (hash-ref k 'created_unix))]
             (if own? ["user" (user-for c (user-by-id (hash-ref k 'owner_id)))] []) (if (and own? (eqv? (hash-ref k 'mode) 1)) ["read_only" #t] []) (if own? ["key_type" "user"] [])
             ["updated_at" (time-of (hash-ref k 'updated_unix)) "verified" (and (on? (hash-ref k 'verified)) #t)]))))
(def (keys-listed c u)
  (let (mark (asked c "fingerprint"))
    (let-values (((l total) (found-page c "public_key" (string-append "public_key.owner_id = ? AND public_key.type = 1" (if (string=? mark "") "" " AND public_key.fingerprint = ?")) (cons (row-id u) (if (string=? mark "") [] [mark])) "public_key.id")))
      (paged! c total #f) (ok (map (cut key-json c <>) l)))))
(def (mine c id) (or (own-key (call-user c) (id-of id)) (missing)))
(def (may-change! c) (signed! c) (when (feature-off? (call-user c) "manage_ssh_keys") (missing)))
(define-api! "GET" "users/:/keys" ["user"] (lambda (c name) (signed! c) (keys-listed c (user-named c name))))
(define-api! "GET" "user/keys" ["user"] (lambda (c) (signed! c) (keys-listed c (call-user c))))
(define-api! "GET" "user/keys/:" ["user"] (lambda (c id) (signed! c) (ok (key-json c (mine c id)))))
(def (key-added c u)                        ; u's; who may has been asked
  (let* ((given (body c '(("title" text #t) ("key" text #t) ("read_only" yes)))) (title (given "title")))
    (when (> (string-length title) 50) (stop 422 "[title]: MaxSize"))
    (let (r (with-catch (lambda (e) (if (refusal? e) e (raise e))) (lambda () (in-transaction (lambda () (add-key! u title (given "key")))))))
      (if (not (refusal? r)) (json 201 (key-json c r))
        (stop 422 (case (refusal-words r) ((used) "Key content has been used as non-deploy key") ((named) "Key title has been used") (else (string-append "Invalid key content: " (rx-replace* "<[^>]*>" (refusal-words r) "")))))))))
(define-api! "POST" "user/keys" ["user"]
  (lambda (c) (signed! c) (unless (eq? (call-how c) 'password) (stop 401 "auth required")) (may-change! c) (key-added c (call-user c))))
(define-api! "DELETE" "user/keys/:" ["user"]
  (lambda (c id)
    (may-change! c) (private-too! c)
    (let (k (mine c id)) (when (kept-elsewhere? k) (stop 403 "SSH Key is externally managed for this user")) (delete-key! k) (make-answer 204 (cdr api-headers) (u8vector)))))
