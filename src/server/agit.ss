;;; agit.ss: pull requests made and changed by pushing to refs/for/<branch>/<topic> or refs/pull/N/head, without a fork (services/agit/
;;; agit.go, cmd/hook.go). git's proc-receive hook, tools/hooks/proc-receive, sends what is to move here with the push's own name, after
;;; protection.ss has let the push in; it is asked again for each. A SECURITY BOUNDARY: whoever reads a repository gets this far.
;;; Stricter than Forgejo: a pull request that is closed or merged isn't changed any more.
(import :std/string/misc "../text/patterns" :std/encoding/base64 "../template/value" "settings" "helpers" "db" "events" "git" "model" "protection" "web" (only-in "issues" issue-link) "issue-view" "issue-write" "pulls" "pushes" "merges" "holding")
(export receive-answer)

;;; What the hook sends: the push's name in a line, then two lists of git's packets as they were: "old new ref", and the push's options

(def (packets bytes from)                   ; => (values their texts, where the next list begins)
  (let ((end (u8vector-length bytes)) (broken (lambda () (raise (plain 400 "These packets can't be read.\n")))))
    (let loop ((at from) (out []))
      (let* ((size (and (<= (+ at 4) end) (string->number (text-of (subu8vector bytes at (+ at 4))) 16))))
        (cond ((not (and size (exact-integer? size))) (broken)) ((zero? size) (values (reverse out) (+ at 4))) ((or (<= size 4) (> (+ at size) end)) (broken))
              (else (loop (+ at size) (cons (rx-replace "\n$" (text-of (subu8vector bytes (+ at 4) (+ at size))) "") out))))))))
;; an option of the push, or #f; one sent as {base64}… may have several lines
(def (option options name)
  (let (s (find (lambda (s) (or (string=? s name) (string-prefix? (string-append name "=") s))) (reverse options)))
    (and s
         (let (v (if (string=? s name) "" (substring s (+ 1 (string-length name)) (string-length s))))
           (if (string-prefix? "{base64}" v) (with-catch (lambda (_) v) (lambda () (utf8->string (base64-decode (substring v 8 (string-length v)))))) v)))))

(def (receive-answer bytes)                 ; => what the hook hands on to git: packets, and lines that begin with # for whoever pushes
  (let* ((n (let loop ((i 0)) (cond ((>= i (min 200 (u8vector-length bytes))) 0) ((eqv? (u8vector-ref bytes i) 10) i) (else (loop (+ i 1)))))) (p (push-named (text-of (subu8vector bytes 0 n)))))
    (if (not (and p (push-asked? p))) (raise (not-this-push))
      (let*-values (((commands at) (packets bytes (+ n 1))) ((options _) (packets bytes at)))
        (apply string-append
          (map (lambda (command)
                 (let (m (rx-find "^([0-9a-f]{40,64}) ([0-9a-f]{40,64}) (refs/.+)$" command))
                   (unless m (raise (plain 400 "This command can't be read.\n")))
                   (holding [(repo-path (push-repo p))] (lambda () (received! p (cadddr m) (none-as-false (cadr m)) (none-as-false (caddr m)) (cadr m) options)))))
               commands))))))
(def (not-this-push) (plain 404 "Not found.\n"))
(def (packet . words) (let (s (string-append (string-concatenate words) "\n")) (string-append (hex4 (+ 4 (u8vector-length (string->utf8 s)))) s)))
(def (hex4 n) (let (s (number->string n 16)) (string-append (make-string (- 4 (string-length s)) #\0) s)))
(def (refused ref why) (packet "ng " ref " " (text-subst why "\n" " ")))
(def (accepted ref to old new forced?) (string-append (packet "ok " ref) (packet "option refname " to) (packet "option old-oid " old) (packet "option new-oid " new) (if forced? (packet "option forced-update") "")))

;;; One of them. old, new: commits, or #f for none; none: as git writes that

(def (received! p ref old new old-word options)
  (let* ((repo (repo-by-id (hash-ref (push-repo p) 'id))) (u (pusher p)) (repo (if (and repo (wiki? (push-repo p))) (as-wiki repo) repo)) (directory (and repo (repo-path repo))) (none (make-string (string-length old-word) #\0)))
    (cond
     ((not (and repo u)) (refused ref "This repository is gone."))
     ((ref-refusal u repo directory (push-key? p) ref old new) => (cut refused ref <>))
     ((string-prefix? "refs/for/" ref) (proposed! u repo directory ref (agit-target directory (substring ref 9 (string-length ref))) new none options))
     (else
      (let (found (pull-of-ref repo ref))
        (cond
         ((and (not new) found) (accepted ref "(Forgerbil ignored PR deletion attempt)" old-word old-word #f))
         ((not new) (when old (git-text directory "update-ref" "-d" ref old)) (packet "ok " ref)) ; a mirror's, of no pull request here
         (else (moved! u repo directory ref (car found) new old-word #t))))))))

(def (proposed! u repo directory ref target new none options)
  (let* ((branch (car target)) (own (string-append (hash-ref u 'lower_name) "/")) (topic (or (cdr target) (option options "topic") "")) (head (if (string-prefix? own topic) topic (string-append own topic)))
         (pr (row "SELECT p.* FROM pull_request p JOIN issue i ON i.id = p.issue_id WHERE p.base_repo_id = ? AND p.head_repo_id = ? AND p.base_branch = ? AND p.head_branch = ? AND p.flow = 1 AND p.has_merged = 0 AND i.is_closed = 0 LIMIT 1" (id-of repo) (id-of repo) branch head)))
    (cond
     ((string=? topic "") (refused ref "The topic-branch option is not set")) ((or (> (string-length head) 200) (not (ref-name? head))) (refused ref "The topic can't be the name of a branch"))
     ((not (commit-id directory new)) (refused ref "This is not a commit"))
     (pr (moved! u repo directory ref pr new none (let (force (option options "force-push")) (and force (not (member (string-downcase force) '("false" "0" "f")))))))
     (else
      (let (base (branch-commit directory branch))
        (if (equal? (merge-base directory base new) new) (refused ref "The target branch already contains this commit")
          (let* ((said (commit-message (read-commit directory new))) (first (string-trim (first-of-lines said))) (given (lambda (name default) (let (s (option options name)) (if (or (not s) (string=? s "")) default s))))
                 (title (string-trim (text-subst (given "title" first) "\n" " "))) (title (if (string=? title "") head title)) (words (given "description" (let (m (text-at said "\n\n")) (if m (substring said (+ m 2) (string-length said)) ""))))
                 (i (open-pull! u repo (make-compared branch head #f #t repo base new 'branch 'commit #f) (if (> (string-length title) 255) (substring title 0 255) title) words [] [] 0 #f agit?: #t)))
            (string-append (told repo i) (accepted ref (string-append "refs/pull/" (number->string (hash-ref i 'index)) "/head") none new #f)))))))))
(def (first-of-lines s) (let (n (string-index s #\newline)) (if n (substring s 0 n) s)))
;; a pull request was made or changed: the repository's time moves; what is said to who pushed (Forgejo says "existing" of a new one too)
(def (told repo i)
  (run! "UPDATE repository SET updated_unix = ? WHERE id = ?" (current-seconds) (id-of repo))
  (string-append "#\n#Visit the existing pull request:\n#  " (app-url) (substring (issue-link repo (hash-ref i 'index) #t) 1 (string-length (issue-link repo (hash-ref i 'index) #t))) "\n#\n"))

(def (moved! u repo directory ref pr new old-word force?)
  (let* ((to (head-ref pr)) (now (commit-id directory to)) (ahead? (and now (not (equal? (merge-base directory now new) now)))))
    (cond
     ((not (commit-id directory new)) (refused ref "This is not a commit")) ((equal? now new) (refused ref "The new commit is the same as the old commit"))
     ((and ahead? (not force?)) (refused ref "Updates were rejected because the tip of your current branch is behind its remote counterpart. If this is intentional, set the `force-push` option by adding `-o force-push=true` to your `git push` command."))
     ((not (move-head! u pr new)) (refused ref "The pull request changed meanwhile"))
     (else
      (later (lambda () (look-at-pull! (pull-row (id-of pr))) (tell! u repo 'issue (issue-by-id (hash-ref pr 'issue_id)) "synchronized")))
      (string-append (told repo (issue-by-id (hash-ref pr 'issue_id))) (accepted ref to (or now old-word) new ahead?))))))
