;;; unserved.ss: what an app.ini may ask for that isn't there: said at the start, one line each. A storage for files that can't be made out
;;; stops it: a server that found none of them, and wrote new ones elsewhere, would do harm.
(import "../text/lists" "../text/patterns" "settings" (only-in "way-out" proxy-words) (only-in "storage-settings" storage-faults))
(export unserved-stops unserved-words)

(def (unserved-stops) (storage-faults))
(def switched                               ; settings that are off when they aren't there
  '(("indexer.REPO_INDEXER_FUZZY_ENABLED" . "code is searched for words as they are written")
    ("federation.ENABLED" . "there is no federation") ("server.LFS_ALLOW_PURE_SSH" . "LFS goes over HTTP")
    ("server.ENABLE_ACME" . "certificates are the proxy's work") ("server.ENABLE_LETSENCRYPT" . "certificates are the proxy's work") ("server.REDIRECT_OTHER_PORT" . "only one port is listened on")
    ("server.ENABLE_GZIP" . "answers aren't compressed, a proxy can do it") ("server.ENABLE_PPROF" . "there are no profiles of a Go program")
    ("mailer.USE_CLIENT_CERT" . "mail servers aren't shown a certificate: no mail is sent") ("mailer.USE_CERTIFICATE" . "mail servers aren't shown a certificate")
    ("service.EMAIL_DOMAIN_BLOCK_DISPOSABLE" . "throw-away addresses aren't known: name their domains in EMAIL_DOMAIN_BLOCKLIST")
    ("git.DISABLE_DIFF_HIGHLIGHT" . "words that were changed are marked") ("log.ENABLE_ACCESS_LOG" . "each request is one line of the log, there is no other") ("server.USE_PROXY_PROTOCOL" . "only plain HTTP is understood")))
;; those that say more than yes or no
(def named
  '(("server.SSH_TRUSTED_USER_CA_KEYS" . "certificates let nobody in by SSH, only the keys of accounts") ("server.STATIC_ROOT_PATH" . "templates and styles are those of the image; your own go into custom/")
    ("database.HOST_REPLICA" . "everything is asked of the primary") ("log.LOGGER_ACCESS_MODE" . "each request is one line of the log, there is no other")
    ("oauth2.JWT_KEYS_ACCEPTED" . "only what the key in use has signed counts") ("server.LFS_JWT_KEYS_ACCEPTED" . "only what the key in use has signed counts") ("actions.ID_TOKEN_KEYS_ACCEPTED" . "only the key in use is made known")))
(def (unserved-words)
  (append
   (filter-map (lambda (p) (and (not (string=? (setting (car p) "") "")) (string-append (car p) ": " (cdr p)))) named)
   (filter-map (lambda (s) (and (not (member (string-downcase s) '("console" ""))) (string-append "log.MODE = " s ": the log goes to the standard output only"))) (words-setting "log.MODE" ""))
   (filter-map (lambda (p) (and (setting-on? (car p) #f) (string-append (car p) ": " (cdr p)))) switched)
   (let (v (setting "server.PROTOCOL" "http")) (if (member (string-downcase v) '("http" "")) [] [(string-append "server.PROTOCOL = " v ": this server speaks plain HTTP, TLS is the proxy's work")]))
   (if (setting-on? "openid.ENABLE_OPENID_SIGNIN" #f)
     (append-all (map (lambda (name) (filter-map (lambda (p) (and (not (string=? p "")) (with-catch (lambda (_) (string-append name ": the pattern " p " can't be read, nobody gets past it")) (lambda () (rx-compile p) #f)))) (string-split (setting name "") #\space))) '("openid.WHITELISTED_URIS" "openid.BLACKLISTED_URIS"))) [])
   (let (v (setting "indexer.REPO_INDEXER_TYPE" "bleve")) (if (or (string=? v "bleve") (not (setting-on? "indexer.REPO_INDEXER_ENABLED" #f))) [] [(string-append "indexer.REPO_INDEXER_TYPE = " v ": the index of code is this server's own")]))
   (proxy-words)))
