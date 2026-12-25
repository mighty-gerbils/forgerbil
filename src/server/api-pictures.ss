;;; api-pictures.ss: the API's `avatar`: one's own, an organisation's, a repository's (routers/api/v1/{user,org,repo}/avatar.go).
(import "../template/value" "locale" "db" "model" "web" "pictures" "api" (only-in "api-write" nothing) (only-in "api-code" content-of) (only-in "api-orgs" define-org! owner!) (only-in "api-repo-settings" define-admin!))
(export #t)

(def (given-picture c) (let (b (content-of ((body c '(("image" text))) "image" ""))) (let (why (picture-fault b)) (when why (stop 422 (go-text why)))) b))
(def (whole-account! c) (unless (symbol? (call-only c)) (stop 403 "This token is for some repositories only.")))
(define-api! "POST" "user/avatar" ["user"] (lambda (c) (signed! c) (whole-account! c) (let (b (given-picture c)) (give-picture! 'user (call-user c) b) (nothing 204))))
(define-api! "DELETE" "user/avatar" ["user"] (lambda (c) (signed! c) (whole-account! c) (drop-picture! 'user (call-user c)) (nothing 204)))
(define-org! "POST" "/avatar" (lambda (c org) (owner! c org) (let (b (given-picture c)) (give-picture! 'user org b) (nothing 204))))
(define-org! "DELETE" "/avatar" (lambda (c org) (owner! c org) (drop-picture! 'user org) (nothing 204)))
(define-admin! "POST" "avatar" (lambda (c repo) (let (b (given-picture c)) (give-picture! 'repository repo b) (nothing 204))))
(define-admin! "DELETE" "avatar" (lambda (c repo) (drop-picture! 'repository repo) (nothing 204)))
