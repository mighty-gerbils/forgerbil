;;; unserved.ss: what an app.ini may ask for that isn't there: said at the start, one line each. Files kept in S3 stop it: a server
;;; that found none of them, and wrote new ones elsewhere, would do harm.
(import "../text/patterns" "settings")
(export unserved-stops unserved-words)

(def (all-settings) (settings-under ""))
(def (unserved-stops)
  (filter-map (lambda (p) (and (rx-find "(^|\\.)STORAGE_TYPE$" (car p)) (not (member (string-downcase (cdr p)) '("" "local"))) (string-append (car p) " = " (cdr p) ": files are kept in folders only")))
              (all-settings)))
(def switched                               ; settings that are off when they aren't there
  '(("proxy.PROXY_ENABLED" . "other servers are asked directly")
    ("indexer.REPO_INDEXER_ENABLED" . "code is searched in one repository at a time, without an index")
    ("federation.ENABLED" . "there is no federation") ("server.LFS_ALLOW_PURE_SSH" . "LFS goes over HTTP")
    ("server.ENABLE_ACME" . "certificates are the proxy's work") ("server.USE_PROXY_PROTOCOL" . "only plain HTTP is understood")))
(def (unserved-words)
  (append
   (filter-map (lambda (p) (and (setting-on? (car p) #f) (string-append (car p) ": " (cdr p)))) switched)
   (let (v (setting "server.PROTOCOL" "http")) (if (member (string-downcase v) '("http" "")) [] [(string-append "server.PROTOCOL = " v ": this server speaks plain HTTP, TLS is the proxy's work")]))
   (let (v (setting "webhook.PROXY_URL" "")) (if (string=? v "") [] ["webhook.PROXY_URL: webhooks are sent directly"]))))
