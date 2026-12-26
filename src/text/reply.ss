;;; reply.ss: what somebody wrote in an answer to a mail, without what it quotes, how it was sent and other mails in it. After Forgejo's
;;; `reply` (code.forgejo.org/forgejo/reply 1.0.2, MIT, itself after Discourse's email_reply_trimmer), whose patterns these are. Each line
;;; gets a letter for what it is, and what goes is decided by the letters.
(import (only-in "patterns" text-subst) "bounded" :std/string/misc "../highlight/regex")
(export mail-reply)

;; the classes as Go's regexp2 reads them
(def (p text (flags ""))
  (regex (foldl (lambda (r s) (text-subst s (car r) (cdr r))) text '(("[:blank:]" . " \\t") ("[:space:]" . "\\s") ("[:alpha:]" . "A-Za-z") ("[:word:]" . "0-9A-Za-z_"))) flags))
(def (find-at r s (from 0))                 ; => the first match at or after from, as regex-match gives it
  (let (n (string-length s)) (let loop ((i from)) (and (<= i n) (or (and (regex-may-start? r (and (< i n) (string-ref s i))) (begin (still-time!) (regex-match r s i))) (loop (+ i 1)))))))
(def (matches? l s) (ormap (lambda (r) (and (find-at r s) #t)) l))
(def (group m s k) (let (a (vector-ref m (* 2 k))) (if a (substring s a (vector-ref m (+ 1 (* 2 k)))) "")))
(def (replace-all r s make)                 ; make: match => what stands there instead
  (let loop ((i 0) (from 0) (out []))
    (let (m (and (<= i (string-length s)) (find-at r s i)))
      (if (not m) (string-concatenate (reverse (cons (substring s from (string-length s)) out)))
        (let ((a (vector-ref m 0)) (b (vector-ref m 1)))
          (loop (if (= a b) (+ b 1) b) b (cons (make m) (cons (substring s from a) out))))))))
(def (drop-all r s) (replace-all r s (lambda (_) "")))

;;; What there is to find

(def on-date-someone-wrote                  ; On Wed, Sep 25, 2013, at 03:57 PM, somebody wrote:
  (map (lambda (t) (p t "ism"))
       '("^[[:blank:]<>-]*在 (?:(?!\\b(?>在|写道)\\b).)+?写道[[:blank:].:>-]*$"
         "^[[:blank:]<>-]*Op (?:(?!\\b(?>Op|het\\svolgende\\sgeschreven|schreef)\\b).)+?(het\\svolgende\\sgeschreven|schreef[^:]+)[[:blank:].:>-]*$"
         "^[[:blank:]<>-]*In message (?:(?!\\b(?>In message|writes)\\b).)+?writes[[:blank:].:>-]*$"
         "^[[:blank:]<>-]*(On|At) (?:(?!\\b(?>On|wrote|writes|says|said)\\b).)+?(wrote|writes|says|said)[[:blank:].:>-]*$"
         "^[[:blank:]<>-]*Le (?:(?!\\b(?>Le|nous\\sa\\sdit|a\\s+écrit)\\b).)+?(nous\\sa\\sdit|a\\s+écrit)[[:blank:].:> -]*$"
         "^[[:blank:]<>-]*Am (?:(?!\\b(?>Am|schrieben\\sSie)\\b).)+?schrieben\\sSie[[:blank:].:>-]*$"
         "^[[:blank:]<>-]*Am (?:(?!\\b(?>Am|geschrieben)\\b).)+?(geschrieben|schrieb[^:]+)[[:blank:].:>-]*$"
         "^[[:blank:]<>-]*Il (?:(?!\\b(?>Il|ha\\sscritto)\\b).)+?ha\\sscritto[[:blank:].:>-]*$"
         "^[[:blank:]<>-]*(Dnia|Dňa) (?:(?!\\b(?>Dnia|Dňa|napisał)\\b).)+?napisał(\\(a\\))?[[:blank:].:>-]*$"
         "^[[:blank:]<>-]*Em (?:(?!\\b(?>Em|escreveu)\\b).)+?escreveu[[:blank:].:>-]*$"
         "^[[:blank:]<>-]*El (?:(?!\\b(?>El|escribió)\\b).)+?escribió[[:blank:].:>-]*$")))
(def on-date-wrote-someone (map (lambda (m) (p (string-append "^[[:blank:]>]*" (car m) "\\s.+\\s" (cdr m) "\\s[^:]+:"))) '(("Op" . "schreef") ("Am" . "schrieb") ("Den" . "skrev") ("søn\\." . "skrev"))))
(def date-someone-wrote (map p '("\\d{4}.{1,80}пользователь.{0,80}\\n?.{0,80}?написал:" "\\d{4}.{1,80}\\n?.{0,80}?napisał\\(a\\):" "\\d{4}.{1,80}\\n?.{0,80}?пише:")))
(def date-someone-email [(p "\\d{4}.{1,80}\\s?<[^@<>]+@[^@<>.]+\\.[^@<>]+>:?$" "m")])
(def someone-wrote-on-date (map (lambda (t) (p t "m")) '("^.+\\bwrote\\b[[:space:]]+\\bon\\b.+[^:]+:" "^.+\\bschrieb\\b[[:space:]]+\\bam\\b.+[^:]+:")))
(def embedded
  (append on-date-someone-wrote on-date-wrote-someone date-someone-wrote date-someone-email someone-wrote-on-date
          (map p '("^[[:blank:]>]*20\\d\\d-\\d\\d-\\d\\d \\d\\d:\\d\\d GMT\\+\\d\\d:\\d\\d [\\w[:blank:]]+$" "^.+ via .+ wrote:?[[:blank:]]*$" "^.+ via .+ schrieb:?[[:blank:]]*$" "^.+\\b[\\w.+-]+@[\\w.-]+\\.\\w{2,}\\b.+wrote:?$"))
          (map (lambda (t) (p t "i"))
               '("^[[:blank:]>]*Posted by .+ on \\d{2}\\/\\d{2}\\/\\d{4}$" "^[[:blank:]>]*Begin forwarded message:" "^[[:blank:]>*]*-{2,}[[:blank:]]*(Forwarded|Original|Reply) Message[[:blank:]]*-{2,}"
                 "^[[:blank:]>]*Début du message transféré :" "^[[:blank:]>*]*-{2,}[[:blank:]]*Message transféré[[:blank:]]*-{2,}" "^[[:blank:]>*]*-{2,}[[:blank:]]*Ursprüngliche Nachricht[[:blank:]]*-{2,}"
                 "^[[:blank:]>*]*-{2,}[[:blank:]]*Mensaje original[[:blank:]]*-{2,}" "^[[:blank:]>*]*-{2,}[[:blank:]]*Mensagem original[[:blank:]]*-{2,}" "^[[:blank:]>*]*-{2,}[[:blank:]]*原始邮件[[:blank:]]*-{2,}"))))
(def over-lines (append on-date-someone-wrote someone-wrote-on-date date-someone-wrote date-someone-email)) ; may go over several lines
(def headers
  (append (map (lambda (t) (p (string-append "^[[:blank:]*]*(?:" t ")[[:blank:]*]*:.*\\d+") "m")) '("Sendt" "Sent|Date" "Date|Le" "Gesendet" "Enviada em" "Enviado" "Fecha" "Data" "Datum" "Skickat" "发送时间"))
          (map (lambda (t) (p (string-append "^[[:blank:]*]*(?:" t ")[[:blank:]*]*:.*[[:word:]]+") "im"))
               '("Fra|Til|Emne" "From|To|Cc|Reply-To|Subject" "De|Expéditeur|À|Destinataire|Répondre à|Objet" "Von|An|Betreff" "De|Para|Assunto" "De|Para|Asunto" "Da|Risposta|A|Oggetto" "Van|Beantwoorden - Aan|Aan|Onderwerp" "Från|Till|Ämne" "发件人|收件人|主题"))))
(def signatures
  (map (lambda (t) (p (string-append "^[[:blank:]]*" t) "i"))
       '("從我的 iPhone 傳送" "[[:word:]]+ from mobile" "[(<]*Sent (from|via|with|by) .+[)>]*" "From my .{1,20}" "Get Outlook for " "Envoyé depuis (mon|Yahoo Mail)" "Von meinem .+ gesendet" "Diese Nachricht wurde von .+ gesendet"
         "Inviato da " "Sendt fra min " "Enviado do meu " "Enviado desde mi " "Verzonden met " "Verstuurd vanaf mijn " "från min ")))
(def empty-line (p "^[[:blank:]]*$")) (def quoted-line (p "^[[:blank:]]*>")) (def delimiter (p "^[[:blank:]]*([_,=+~#*ᐧ—]+|[\\-]{4,}|[\\-]+[[:blank:]])[[:blank:]]*$")) (def a-link (p "\\[([^\\]]+)\\]\\([^\\)]+\\)"))
;; their patterns for a PGP signature's end and for ">>> somebody >>>" can never match, as Go reads them: they aren't here
(def starts (list (p "\\A-----BEGIN PGP SIGNED MESSAGE-----\\n(?:Hash: \\w+)?\\s+" "i") (p "\\AUnsubscribe: .+@.+(\\n.+http:.+)?\\s*\\z" "i") (p "\\A.*>{5} \"[^\"\\n]+\" == .+ writes:")))
(def enclosed (p "^>{4,}[[:blank:]]*$\\n([\\s\\S]+?)\\n^<{4,}[[:blank:]]*$" "m")) (def quote-marks (p "^((?:[[:blank:]]*[[:alpha:]]*[>|])+)" "m")) (def odd-mark (p "([[:alpha:]]+>|\\|)")) (def line-ends (p "\\n+[[:space:]]*"))

;;; The letters: d delimiter, b another mail begins, e empty, h a mail's header, q quoted, s signature, t text

(def (letter-of line)
  (cond ((find-at empty-line line) #\e) ((find-at delimiter line) #\d) ((matches? signatures (replace-all a-link line (lambda (m) (group m line 1)))) #\s) ((matches? embedded line) #\b) ((matches? headers line) #\h) ((find-at quoted-line line) #\q) (else #\t)))
(def (clean s)
  (let* ((s (text-subst (text-subst s "\r\n" "\n") "\r" "\n")) (s (foldl drop-all s starts))
         (s (replace-all enclosed s (lambda (m) (string-append "> " (group m s 1))))) (s (replace-all quote-marks s (lambda (m) (let (g (group m s 1)) (replace-all odd-mark g (lambda (_) ">")))))))
    (string-trim (foldl (lambda (r s) (replace-all r s (lambda (m) (let (g (group m s 0)) (if (> (length (string-split g #\newline)) 5) g (replace-all line-ends g (lambda (_) " "))))))) s over-lines))))

(def rules-huge (regex "te*b[eqbh]*([te]*)$")) (def at-the-end (regex "^(b[^t]+)*b[bqeh]+t[et]*$")) (def last-text (regex "t[et]*$")) (def marker (regex "te*b[^q]*$")) (def text-then-quote (regex "te*[qbe]+$"))
(def broken-headers (regex "h+[hte]+h+e")) (def three-headers (regex "t[eq]*h{3,}")) (def quotes-last (regex "[eq]+$"))
;; text: lines longer than a few thousand letters are taken as text, whatever they say; and of more than most-lines the first count
(def most-lines 5000)
;; the patterns look at every line of the whole: a mail of megabytes would keep them busy for days, so it is cut before
(def most-letters 262144)
(def (beginning s)
  (let loop ((i 0) (lines 0)) (cond ((= i (string-length s)) s) ((or (= i most-letters) (= lines (* 2 most-lines))) (substring s 0 i)) (else (loop (+ i 1) (if (char=? (string-ref s i) #\newline) (+ lines 1) lines))))))
(def (mail-reply whole)
  (def text (beginning whole)) (with-catch (lambda (e) text) (lambda () (in-time (lambda () (reply-in text)))))) ; all of it when finding that would take too long
(def (reply-in text)
  (if (string=? (string-trim text) "") text
    (let* ((all (string-split (clean text) #\newline)) (lines (list->vector (if (> (length all) most-lines) (take all most-lines) all))) (letters (list->string (map (lambda (l) (if (> (string-length l) 4000) #\t (letter-of l))) (vector->list lines)))))
      (def (first-lines! n) (let (n (max 0 (min n (string-length letters)))) (set! letters (substring letters 0 n)) (set! lines (subvector lines 0 n))))
      (def (without! c)
        (let (l (let loop ((i (- (string-length letters) 1)) (out [])) (if (< i 0) out (loop (- i 1) (if (char=? (string-ref letters i) c) out (cons i out))))))
          (set! lines (list->vector (map (cut vector-ref lines <>) l))) (set! letters (list->string (map (cut string-ref letters <>) l)))))
      (def (at r) (let (m (find-at r letters)) (and m (vector-ref m 0))))
      (cond ((string-index letters #\d) => first-lines!))
      (without! #\s)
      (when (at at-the-end) (let (i (at last-text)) (set! lines (subvector lines i (vector-length lines))) (set! letters "")))
      (cond ((at marker) => (lambda (i) (first-lines! (+ i 1)))))
      (let (m (find-at rules-huge letters)) (when (and m (< (length (filter (cut char=? <> #\t) (string->list (group m letters 1)))) 7)) (first-lines! (+ (vector-ref m 0) 1))))
      (cond ((at text-then-quote) => (lambda (i) (first-lines! (+ i 1)))))
      (unless (string=? letters "") (without! #\b))
      (let (m (find-at broken-headers letters)) (when m (set! letters (string-append (substring letters 0 (vector-ref m 0)) (make-string (- (vector-ref m 1) (vector-ref m 0)) #\h) (substring letters (vector-ref m 1) (string-length letters))))))
      (cond ((at three-headers) => (lambda (i) (first-lines! (+ i 1)))))
      (unless (string=? letters "") (without! #\h))
      (when (string-index letters #\t) (cond ((at quotes-last) => first-lines!)))
      (string-join (vector->list lines) "\n"))))
(def (take l n) (if (or (= n 0) (null? l)) [] (cons (car l) (take (cdr l) (- n 1)))))
