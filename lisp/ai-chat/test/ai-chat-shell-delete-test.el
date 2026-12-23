;;; ai-chat-shell-delete-test.el --- Files deleted by shell commands (TEST-PLAN part 12) -*- lexical-binding: t; -*-

;;; Commentary:

;; SPEC E6' and 5.4: a file open in a buffer that an agent's shell
;; command deletes comes up for review as a deletion.  The commands are
;; real ones, run between the pre and the post hook.  Also the
;; instructions an agent gets when a chat starts.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)
(require 'tar-mode)

(defconst ai-chat-sd-test-text "a\nb\nc\n" "The text most tests start from.")

;;;; A project with open files

(defvar ai-chat-sd-test-dir nil "The project directory of the running test.")

(defun ai-chat-sd-test--file (name)
  "The absolute name of NAME in the project."
  (expand-file-name name ai-chat-sd-test-dir))

(defun ai-chat-sd-test--write (name text &optional coding)
  "Write TEXT to NAME in the project, encoded as CODING (default UTF-8)."
  (let ((file (ai-chat-sd-test--file name))
        (coding-system-for-write (or coding 'utf-8-unix)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file (insert text))
    file))

(defun ai-chat-sd-test--bytes (name)
  "The bytes of NAME, or nil when it does not exist."
  (let ((file (ai-chat-sd-test--file name)))
    (and (file-exists-p file)
         (with-temp-buffer
           (set-buffer-multibyte nil)
           (insert-file-contents-literally file)
           (buffer-string)))))

(defun ai-chat-sd-test--open (name &optional text coding)
  "Visit NAME, written with TEXT and CODING first when TEXT is given."
  (when text (ai-chat-sd-test--write name text coding))
  (find-file-noselect (ai-chat-sd-test--file name)))

(defun ai-chat-sd-test--cleanup (dir)
  "Kill the buffers of files under DIR without asking, and delete DIR."
  (dolist (buffer (buffer-list))
    (when-let* ((file (buffer-file-name buffer))
                ((string-prefix-p dir file)))
      (with-current-buffer buffer
        (setq ai-chat-diff--state nil)
        (set-buffer-modified-p nil))
      (let (kill-buffer-query-functions) (kill-buffer buffer))))
  (when-let* ((list (get-buffer ai-chat-review-list-buffer-name)))
    (kill-buffer list))
  (delete-directory dir t))

(defun ai-chat-sd-test--errors (from)
  "The lines of *Messages* after position FROM that tell of an error."
  (with-current-buffer (messages-buffer)
    (seq-filter (lambda (line) (string-match-p "could not\\|[Ee]rror" line))
                (split-string (buffer-substring-no-properties (min from (point-max)) (point-max))
                              "\n" t))))

(defmacro ai-chat-sd-test-with-project (&rest body)
  "Run BODY in an empty project, the chat selected on the right.
The chat must still be selected afterwards, with no error logged."
  (declare (indent 0) (debug t))
  `(let* ((ai-chat-sd-test-dir (file-truename (file-name-as-directory
                                               (make-temp-file "ai-chat-sd" t))))
          (ai-chat-hook-review-style 'batch)
          (ai-chat-hook-call-timeout 60)
          (ai-chat-hook-shell-writes 'refuse)
          (chat (generate-new-buffer "chat"))
          (start (with-current-buffer (messages-buffer) (point-max))))
     (ai-chat-test-reset)
     (unwind-protect
         (progn
           (delete-other-windows)
           (let ((right (split-window-right)))
             (set-window-buffer right chat)
             (select-window right)
             ,@body
             (sleep-for 0.01)           ; buffers killed from a timer
             (ai-chat-test-check-windows right chat)
             (should (eq (selected-window) right)))
           (should-not (ai-chat-sd-test--errors start)))
       (kill-buffer chat)
       (ai-chat-sd-test--cleanup ai-chat-sd-test-dir)
       (ai-chat-test-reset))))

;;;; Shell calls

(cl-defun ai-chat-sd-test--hook (command &key (agent 'claude) (id "sh") event)
  "Run the hook for EVENT of the shell call ID (nil: none) of COMMAND by AGENT."
  (ai-chat-test-hook
   agent
   (if (eq agent 'claude)
       (ai-chat-test-claude-input "Bash" `((command . ,command)) id ai-chat-sd-test-dir)
     (ai-chat-test-copilot-input "bash" `((command . ,command)) id ai-chat-sd-test-dir))
   event))

(defun ai-chat-sd-test--exec (command)
  "Run COMMAND in the project; return non-nil when it succeeds."
  (let ((default-directory ai-chat-sd-test-dir))
    (zerop (call-process "sh" nil nil nil "-c" command))))

(cl-defun ai-chat-sd-test--shell (command &key (agent 'claude) (id "sh"))
  "Play the shell call ID of COMMAND by AGENT, from hook to hook."
  (should-not (equal (ai-chat-test-decision (ai-chat-sd-test--hook command :agent agent :id id))
                     "deny"))
  (ai-chat-sd-test--hook command :agent agent :id id
                         :event (if (ai-chat-sd-test--exec command) "post" "failed")))

;;;; Looking at the result

(defun ai-chat-sd-test--review (name)
  "The buffer reviewing NAME, or nil."
  (when-let* ((buffer (find-buffer-visiting (ai-chat-sd-test--file name))))
    (and (ai-chat-diff-review-p buffer) buffer)))

(defun ai-chat-sd-test--pending ()
  "The names of the files that wait for a review, in order."
  (sort (mapcar (lambda (file) (file-relative-name file ai-chat-sd-test-dir))
                (ai-chat-hook-pending-files))
        #'string<))

(defun ai-chat-sd-test--end (how name)
  "End the review of NAME in the way HOW."
  (let ((buffer (ai-chat-sd-test--review name)))
    (should buffer)
    (with-current-buffer buffer (ai-chat-test-check))
    (ai-chat-diff-end how buffer)))

(defun ai-chat-sd-test--check-deletion (name original)
  "NAME is under review as deleted, its original being ORIGINAL."
  (let ((buffer (ai-chat-sd-test--review name)))
    (should buffer)
    (with-current-buffer buffer
      (ai-chat-test-check)
      (should (equal (ai-chat-test-text) ""))
      (should (equal (plist-get ai-chat-diff--state :original) original)))))

(defun ai-chat-sd-test--notes (&optional agent)
  "Take the notes for AGENT (default Claude)."
  (ai-chat-hook-take-notes (or agent 'claude) ai-chat-sd-test-dir))

(defun ai-chat-sd-test--restored (name)
  "The note that NAME was put back."
  (format ai-chat-hook-restored-note (ai-chat-sd-test--file name)))

;;;; SD1-SD9: commands and calls

(ert-deftest ai-chat-sd-test-sd1-several-files-at-once ()
  (ai-chat-sd-test-with-project
    (dolist (name '("a" "b" "c")) (ai-chat-sd-test--open name ai-chat-sd-test-text))
    (ai-chat-sd-test--shell "rm a b c")
    (should (equal (ai-chat-sd-test--pending) '("a" "b" "c")))
    (dolist (name '("a" "b" "c")) (ai-chat-sd-test--check-deletion name ai-chat-sd-test-text))
    (ai-chat-sd-test--end 'take "a")
    (ai-chat-sd-test--end 'keep "b")
    (ai-chat-sd-test--end 'finish "c")   ; nothing decided: rejected
    (sleep-for 0.01)
    (should-not (ai-chat-sd-test--bytes "a"))
    (should-not (find-buffer-visiting (ai-chat-sd-test--file "a")))
    (should (equal (ai-chat-sd-test--bytes "b") ai-chat-sd-test-text))
    (should (equal (ai-chat-sd-test--bytes "c") ai-chat-sd-test-text))
    (should (equal (ai-chat-sd-test--notes)
                   (list (ai-chat-sd-test--restored "b") (ai-chat-sd-test--restored "c"))))
    (should-not (ai-chat-sd-test--pending))))

(ert-deftest ai-chat-sd-test-sd2-move-then-new-file ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
    (let (ai-chat-hook-shell-writes) (ai-chat-sd-test--shell "mv a b && echo new > c"))
    (should (equal (ai-chat-sd-test--pending) '("a")))
    (should-not (find-buffer-visiting (ai-chat-sd-test--file "b")))
    (ai-chat-sd-test--end 'keep "a")
    (should (equal (ai-chat-sd-test--bytes "a") ai-chat-sd-test-text))
    (should (equal (ai-chat-sd-test--bytes "b") ai-chat-sd-test-text))))

(ert-deftest ai-chat-sd-test-sd3-deleted-and-recreated ()
  (ai-chat-sd-test-with-project
    (let ((buffer (ai-chat-sd-test--open "a" ai-chat-sd-test-text)))
      (let (ai-chat-hook-shell-writes) (ai-chat-sd-test--shell "rm a && echo new > a"))
      (should-not (ai-chat-sd-test--pending))
      (should (equal (with-current-buffer buffer (buffer-string)) "new\n")))))

(ert-deftest ai-chat-sd-test-sd4-move-over-an-open-file ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--open "a" "from\n")
    (let ((target (ai-chat-sd-test--open "b" "to\n")))
      (ai-chat-sd-test--shell "mv a b")
      (should (equal (ai-chat-sd-test--pending) '("a")))
      (ai-chat-sd-test--check-deletion "a" "from\n")
      (should (equal (with-current-buffer target (buffer-string)) "from\n"))
      (ai-chat-sd-test--end 'take "a"))))

(ert-deftest ai-chat-sd-test-sd5-removed-directory ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--open "d/a" "one\n")
    (ai-chat-sd-test--open "d/e/b" "two\n")
    (ai-chat-sd-test--open "d/c" "three\n")
    (ai-chat-sd-test--shell "rm -r d")
    (should (equal (ai-chat-sd-test--pending) '("d/a" "d/c" "d/e/b")))
    (ai-chat-sd-test--end 'keep "d/e/b")
    (should (equal (ai-chat-sd-test--bytes "d/e/b") "two\n"))
    (ai-chat-sd-test--end 'take "d/a")
    (ai-chat-sd-test--end 'keep "d/c")
    (should (equal (ai-chat-sd-test--bytes "d/c") "three\n"))
    (should-not (ai-chat-sd-test--bytes "d/a"))))

(ert-deftest ai-chat-sd-test-sd6-failed-command ()
  (dolist (agent '(claude copilot))
    (ai-chat-sd-test-with-project
      (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
      (ai-chat-sd-test--shell "rm a missing" :agent agent)
      (ai-chat-sd-test--check-deletion "a" ai-chat-sd-test-text)
      (ai-chat-sd-test--end 'keep "a"))))

(ert-deftest ai-chat-sd-test-sd6-user-deletes-after-the-call ()
  "Once a call is over, or was interrupted, what the user deletes is their own."
  (dolist (event '("post" "failed" nil))
    (ai-chat-sd-test-with-project
      (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
      (ai-chat-sd-test--hook "ls" :id nil)
      (when event (ai-chat-sd-test--hook "ls" :id nil :event event))
      (delete-file (ai-chat-sd-test--file "a"))
      (ai-chat-sd-test--shell "pwd" :id "next")
      (should-not (ai-chat-sd-test--pending)))))

(ert-deftest ai-chat-sd-test-sd7-overlapping-calls ()
  (dolist (order '(("first" "second") ("second" "first")))
    (ert-info ((format "done in the order %s" order))
      (ai-chat-sd-test-with-project
        (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
        (ai-chat-sd-test--hook "rm a" :id "first")
        (ai-chat-sd-test--hook "ls" :id "second")
        (ai-chat-sd-test--exec "rm a")
        (dolist (id order)
          (ai-chat-sd-test--hook (if (equal id "first") "rm a" "ls") :id id :event "post")
          (ai-chat-sd-test--check-deletion "a" ai-chat-sd-test-text))
        (should (equal (ai-chat-sd-test--pending) '("a")))
        (ai-chat-sd-test--end 'keep "a")
        (should (equal (ai-chat-sd-test--notes) (list (ai-chat-sd-test--restored "a"))))
        (should-not ai-chat-hook--shell-calls)))))

(ert-deftest ai-chat-sd-test-sd8-calls-without-an-id ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
    (ai-chat-sd-test--shell "rm a" :id nil)
    (ai-chat-sd-test--check-deletion "a" ai-chat-sd-test-text)
    (ai-chat-sd-test--end 'keep "a")
    (should (equal (ai-chat-sd-test--bytes "a") ai-chat-sd-test-text))))

(defun ai-chat-sd-test--told-empty (overlapping)
  "How often the deletion of an empty file is told, with OVERLAPPING calls."
  (let ((told 0))
    (ai-chat-sd-test-with-project
      (ai-chat-sd-test--open "a" "")
      ;; Counted here: *Messages* folds repeats into one line.
      (cl-letf (((symbol-function 'message)
                 (lambda (format-string &rest args)
                   (when (and format-string
                              (string-match-p "deleted the empty file a"
                                              (apply #'format-message format-string args)))
                     (cl-incf told)))))
        (when overlapping (ai-chat-sd-test--hook "ls" :id "other"))
        (ai-chat-sd-test--shell "rm a")
        (when overlapping (ai-chat-sd-test--hook "ls" :id "other" :event "post")))
      (should-not (ai-chat-sd-test--pending))
      (should-not (ai-chat-sd-test--review "a")))
    told))

(ert-deftest ai-chat-sd-test-sd9-empty-file ()
  (should (= (ai-chat-sd-test--told-empty nil) 1)))

(ert-deftest ai-chat-sd-test-sd9-empty-file-overlapping-calls ()
  (should (= (ai-chat-sd-test--told-empty t) 1)))

;;;; SD10-SD18: what the buffer holds

(defconst ai-chat-sd-test-codings
  '((non-ascii "日本語 é\n二行目\n" utf-8-unix)
    (crlf "one\ntwo\n" utf-8-dos)
    (euc-jp "これは日本語の文章です。\n二行目もあります。\n" euc-jp-unix)
    (shift-jis "これは日本語の文章です。\r\n二行目もあります。\r\n" shift_jis-unix)
    (bom "bom\n" utf-8-with-signature-unix)
    (utf-16 "wide 日本\n" utf-16le-with-signature-unix)
    (no-final-newline "one\ntwo" utf-8-unix)
    (no-final-newline-crlf "one\ntwo" utf-8-dos))
  "(NAME TEXT CODING) of files that must come back byte for byte.")

(defun ai-chat-sd-test--round-trip (leave)
  "Delete each of `ai-chat-sd-test-codings', call LEAVE on its name, keep it.
Every file must come back with the same bytes."
  (let (wrong)
    (pcase-dolist (`(,name ,text ,coding) ai-chat-sd-test-codings)
      (ai-chat-sd-test-with-project
        (let ((file (symbol-name name)))
          (ai-chat-sd-test--open file text coding)
          (let ((bytes (ai-chat-sd-test--bytes file)))
            (ai-chat-sd-test--shell (concat "rm " file))
            (funcall leave file)
            (ai-chat-sd-test--end 'keep file)
            (unless (equal (ai-chat-sd-test--bytes file) bytes)
              (push name wrong))))))
    (should-not (reverse wrong))))

(ert-deftest ai-chat-sd-test-sd10-keep-restores-the-bytes ()
  (ai-chat-sd-test--round-trip #'ignore))

(defun ai-chat-sd-test--kill-and-reopen (name)
  "Kill the buffer reviewing NAME, then open the review that waits."
  (with-current-buffer (ai-chat-sd-test--review name)
    (let (kill-buffer-query-functions) (kill-buffer)))
  (should (ai-chat-hook-open-review (ai-chat-sd-test--file name))))

(ert-deftest ai-chat-sd-test-sd11-keep-restores-the-bytes-after-reopening ()
  (ai-chat-sd-test--round-trip #'ai-chat-sd-test--kill-and-reopen))

(ert-deftest ai-chat-sd-test-sd12-keep-restores-the-file-mode ()
  (ai-chat-sd-test-with-project
    (set-file-modes (ai-chat-sd-test--write "run.sh" "#!/bin/sh\n") #o755)
    (ai-chat-sd-test--open "run.sh")
    (ai-chat-sd-test--shell "rm run.sh")
    (ai-chat-sd-test--end 'keep "run.sh")
    (should (= (file-modes (ai-chat-sd-test--file "run.sh")) #o755))))

(ert-deftest ai-chat-sd-test-sd13-narrowed-buffer ()
  (ai-chat-sd-test-with-project
    (with-current-buffer (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
      (narrow-to-region 3 5))
    (ai-chat-sd-test--shell "rm a")
    (let ((buffer (ai-chat-sd-test--review "a")))
      (should buffer)
      (with-current-buffer buffer
        (should (equal (plist-get ai-chat-diff--state :original) ai-chat-sd-test-text))))
    (ai-chat-sd-test--end 'keep "a")
    (should (equal (ai-chat-sd-test--bytes "a") ai-chat-sd-test-text))))

(ert-deftest ai-chat-sd-test-sd14-read-only-buffer ()
  (ai-chat-sd-test-with-project
    (let ((buffer (ai-chat-sd-test--open "a" ai-chat-sd-test-text)))
      (with-current-buffer buffer (read-only-mode 1))
      (ai-chat-sd-test--shell "rm a")
      (ai-chat-sd-test--check-deletion "a" ai-chat-sd-test-text)
      (ai-chat-sd-test--end 'keep "a")
      (should (equal (ai-chat-sd-test--bytes "a") ai-chat-sd-test-text))
      (should (buffer-local-value 'buffer-read-only buffer)))))

(ert-deftest ai-chat-sd-test-sd15-unibyte-buffer ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--write "a" "\0\1\2\n" 'no-conversion)
    (find-file-noselect (ai-chat-sd-test--file "a") nil t) ; literally
    (ai-chat-sd-test--shell "rm a")
    (should-not (ai-chat-sd-test--pending))))

(ert-deftest ai-chat-sd-test-sd16-archive-buffer ()
  "The buffer of an archive holds a listing, not the text of the file."
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--write "m" "member\n")
    (should (ai-chat-sd-test--exec "tar cf a.tar m"))
    (let ((bytes (ai-chat-sd-test--bytes "a.tar")))
      (ai-chat-sd-test--open "a.tar")
      (ai-chat-sd-test--shell "rm a.tar")
      (when (ai-chat-sd-test--review "a.tar")
        (ai-chat-diff-end 'keep (ai-chat-sd-test--review "a.tar"))
        (should (equal (ai-chat-sd-test--bytes "a.tar") bytes))))))

(ert-deftest ai-chat-sd-test-sd17-symlinks ()
  (dolist (command '("rm link" "rm real"))
    (ert-info (command)
      (ai-chat-sd-test-with-project
        (ai-chat-sd-test--write "real" ai-chat-sd-test-text)
        (make-symbolic-link "real" (ai-chat-sd-test--file "link"))
        (ai-chat-sd-test--open "link")
        (ai-chat-sd-test--shell command)
        (ai-chat-sd-test--check-deletion "link" ai-chat-sd-test-text)
        (ai-chat-sd-test--end 'keep "link")
        (should (equal (ai-chat-sd-test--bytes "link") ai-chat-sd-test-text))))))

(ert-deftest ai-chat-sd-test-sd18-indirect-buffer ()
  (ai-chat-sd-test-with-project
    (let* ((base (ai-chat-sd-test--open "a" ai-chat-sd-test-text))
           (indirect (make-indirect-buffer base "a-indirect" t)))
      (unwind-protect
          (progn
            (ai-chat-sd-test--shell "rm a")
            (should (equal (ai-chat-sd-test--pending) '("a")))
            (ai-chat-sd-test--end 'keep "a")
            (should (equal (ai-chat-sd-test--bytes "a") ai-chat-sd-test-text))
            (should (equal (with-current-buffer indirect (buffer-string)) ai-chat-sd-test-text)))
        (kill-buffer indirect)))))

;;;; SD19-SD26: what happens to the buffer and the review

(ert-deftest ai-chat-sd-test-sd19-buffer-changes-during-the-call ()
  (pcase-dolist (`(,change ,expected)
                 `((,#'kill-buffer nil)
                   (,(lambda (buffer) (with-current-buffer buffer (rename-buffer "other-name"))) ("a"))
                   (,(lambda (buffer)
                       (with-current-buffer buffer
                         (set-visited-file-name (ai-chat-sd-test--file "unsaved-name") t)))
                    nil)))
    (ai-chat-sd-test-with-project
      (let ((buffer (ai-chat-sd-test--open "a" ai-chat-sd-test-text)))
        (ai-chat-sd-test--hook "rm a")
        (ai-chat-sd-test--exec "rm a")
        (funcall change buffer)
        (ai-chat-sd-test--hook "rm a" :event "post")
        (should (equal (ai-chat-sd-test--pending) expected))))))

(ert-deftest ai-chat-sd-test-sd20-revert-during-the-review ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
    (ai-chat-sd-test--shell "rm a")
    (with-current-buffer (ai-chat-sd-test--review "a") (revert-buffer t t))
    (ai-chat-sd-test--check-deletion "a" ai-chat-sd-test-text)
    (ai-chat-sd-test--end 'keep "a")
    (should (equal (ai-chat-sd-test--bytes "a") ai-chat-sd-test-text))))

(ert-deftest ai-chat-sd-test-sd21-kill-during-the-review ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--open "d/a" ai-chat-sd-test-text)
    (ai-chat-sd-test--shell "rm -r d")
    (with-current-buffer (ai-chat-sd-test--review "d/a")
      (let (kill-buffer-query-functions) (kill-buffer)))
    (should (equal (ai-chat-review-list-files) (list (ai-chat-sd-test--file "d/a"))))
    (should-not (ai-chat-sd-test--bytes "d/a"))
    (should (ai-chat-hook-open-review (ai-chat-sd-test--file "d/a")))
    (ai-chat-sd-test--check-deletion "d/a" ai-chat-sd-test-text)
    (ai-chat-sd-test--end 'keep "d/a")
    (should (equal (ai-chat-sd-test--bytes "d/a") ai-chat-sd-test-text))))

(ert-deftest ai-chat-sd-test-sd22-each-style ()
  (ai-chat-sd-test-with-project
    (let ((ai-chat-hook-review-style 'each))
      (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
      (ai-chat-sd-test--shell "rm a")
      (ai-chat-sd-test--check-deletion "a" ai-chat-sd-test-text)
      (should (equal (ai-chat-test-decision
                      (ai-chat-test-hook
                       'claude (ai-chat-test-claude-input
                                "Write" `((file_path . ,(ai-chat-sd-test--file "a")) (content . "x\n"))
                                "w" ai-chat-sd-test-dir)))
                     "deny"))
      (ai-chat-sd-test--end 'keep "a")
      (should (equal (ai-chat-sd-test--bytes "a") ai-chat-sd-test-text)))))

(ert-deftest ai-chat-sd-test-sd23-review-list ()
  (ai-chat-sd-test-with-project
    (dolist (name '("a" "b" "c" "d")) (ai-chat-sd-test--open name ai-chat-sd-test-text))
    (ai-chat-sd-test--shell "rm a b c d")
    (save-window-excursion
      (ai-chat-review-list)
      (should (equal (mapcar (lambda (entry) (list (file-relative-name (car entry) ai-chat-sd-test-dir)
                                                   (aref (cadr entry) 0) (aref (cadr entry) 1)))
                             tabulated-list-entries)
                     (mapcar (lambda (name) (list name "Claude's change" "1/1")) '("a" "b" "c" "d"))))
      (goto-char (point-min))
      (ai-chat-review-list-take)
      (goto-char (point-min))
      (ai-chat-review-list-keep)
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) t)))
        (ai-chat-review-list-keep-all))
      (should-not tabulated-list-entries))
    (should-not (ai-chat-sd-test--bytes "a"))
    (dolist (name '("b" "c" "d"))
      (should (equal (ai-chat-sd-test--bytes name) ai-chat-sd-test-text)))))

(ert-deftest ai-chat-sd-test-sd24-partly-restored ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
    (ai-chat-sd-test--shell "rm a")
    (with-current-buffer (ai-chat-sd-test--review "a")
      (goto-char (point-min))
      (ai-chat-diff-keep)
      (ai-chat-test-goto "b")
      (delete-region (point) (line-beginning-position 2))
      (ai-chat-test-check))
    (ai-chat-sd-test--end 'finish "a")
    (should (equal (ai-chat-sd-test--bytes "a") "a\nc\n"))
    (let ((notes (ai-chat-sd-test--notes)))
      (should (= (length notes) 1))
      (should-not (equal (car notes) (ai-chat-sd-test--restored "a")))
      (should (string-match-p "\\+a\n\\+c" (car notes))))))

(ert-deftest ai-chat-sd-test-sd25-deleted-while-partly-decided ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--open "a" "a\nb\nc\nd\ne\n")
    (ai-chat-test-write (ai-chat-sd-test--file "a") "A\nb\nc\nd\nE\n")
    (with-current-buffer (ai-chat-sd-test--review "a")
      (ai-chat-test-goto-unit 0)
      (ai-chat-diff-accept))
    (ai-chat-sd-test--shell "rm a")
    (should (equal (ai-chat-sd-test--pending) '("a")))
    (ai-chat-sd-test--end 'keep "a")
    ;; The first hunk was taken, the second was still undecided.
    (should (member (ai-chat-sd-test--bytes "a") '("A\nb\nc\nd\ne\n" "A\nb\nc\nd\nE\n")))))

(ert-deftest ai-chat-sd-test-sd26-agent-writes-the-file-again ()
  (dolist (case `(("new\n" nil) (,ai-chat-sd-test-text t)))
    (pcase-let ((`(,text ,ends) case))
      (ai-chat-sd-test-with-project
        (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
        (ai-chat-sd-test--shell "rm a")
        (should (equal (ai-chat-test-write (ai-chat-sd-test--file "a") text
                                           :cwd ai-chat-sd-test-dir)
                       "allow"))
        (if ends
            (progn (should-not (ai-chat-sd-test--review "a"))
                   (should-not (ai-chat-sd-test--pending))
                   (should-not (ai-chat-sd-test--notes)))
          (with-current-buffer (ai-chat-sd-test--review "a")
            (ai-chat-test-check)
            (should (equal (ai-chat-test-text) text))
            (should (equal (plist-get ai-chat-diff--state :original) ai-chat-sd-test-text)))
          (ai-chat-sd-test--end 'keep "a"))
        (should (equal (ai-chat-sd-test--bytes "a") ai-chat-sd-test-text))))))

;;;; SD27-SD30: policy and agents

(ert-deftest ai-chat-sd-test-sd27-allowed-writing-command ()
  (dolist (policy '(ask nil))
    (ai-chat-sd-test-with-project
      (let ((ai-chat-hook-shell-writes policy))
        (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
        (should (equal (ai-chat-test-decision (ai-chat-sd-test--hook "cat a > b && rm a"))
                       (and policy "ask")))
        (ai-chat-sd-test--exec "cat a > b && rm a")
        (ai-chat-sd-test--hook "cat a > b && rm a" :event "post")
        (ai-chat-sd-test--check-deletion "a" ai-chat-sd-test-text)
        (ai-chat-sd-test--end 'keep "a")))))

(ert-deftest ai-chat-sd-test-sd28-refused-command-did-not-run ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
    (should (equal (ai-chat-test-decision (ai-chat-sd-test--hook "cat a > b && rm a" :id "no")) "deny"))
    (delete-file (ai-chat-sd-test--file "a")) ; the user's own doing
    (ai-chat-sd-test--shell "ls" :id "next")
    (should-not (ai-chat-sd-test--pending))))

(ert-deftest ai-chat-sd-test-sd29-two-agents-in-turn ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--open "a" "a\n")
    (ai-chat-sd-test--open "b" "b\n")
    (ai-chat-sd-test--shell "rm a" :id "c1")
    (ai-chat-sd-test--shell "rm b" :agent 'copilot :id "p1")
    (should (equal (ai-chat-hook-waiting-title (ai-chat-sd-test--file "a")) "Claude's change"))
    (should (equal (ai-chat-hook-waiting-title (ai-chat-sd-test--file "b")) "Copilot's change"))
    (ai-chat-sd-test--end 'keep "a")
    (ai-chat-sd-test--end 'keep "b")
    (should (equal (ai-chat-sd-test--notes) (list (ai-chat-sd-test--restored "a"))))
    (should (equal (ai-chat-sd-test--notes 'copilot) (list (ai-chat-sd-test--restored "b"))))))

(ert-deftest ai-chat-sd-test-sd30-after-the-other-agents-interrupted-call ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--open "a" ai-chat-sd-test-text)
    (ai-chat-sd-test--hook "rm a" :id "c1") ; interrupted: no hook follows
    (ai-chat-sd-test--shell "rm a" :agent 'copilot :id "p1")
    (should (equal (ai-chat-hook-waiting-title (ai-chat-sd-test--file "a")) "Copilot's change"))))

(ert-deftest ai-chat-sd-test-sd31-made-and-deleted-by-the-agent ()
  "A file under review as new, then deleted: over, and not told of as empty."
  (ai-chat-sd-test-with-project
    (ai-chat-test-write (ai-chat-sd-test--file "new") "one\n")
    (should (ai-chat-sd-test--review "new"))
    (cl-letf (((symbol-function 'ai-chat-hook--tell-empty-file)
               (lambda (&rest _) (ert-fail "Told of an empty file"))))
      (ai-chat-sd-test--shell "rm new"))
    (should-not (ai-chat-sd-test--pending))))

(ert-deftest ai-chat-sd-test-sd32-old-calls-are-forgotten ()
  (ai-chat-sd-test-with-project
    (ai-chat-sd-test--hook "interrupted" :id "old")
    (plist-put (car ai-chat-hook--shell-calls) :time
               (- (float-time) ai-chat-hook--shell-call-lifetime 1))
    (ai-chat-sd-test--shell "ls" :id "new")
    (should-not ai-chat-hook--shell-calls)))

;;;; INS: instructions at chat start

(defun ai-chat-sd-test--instructions-of (backend)
  "The :system-prompt of the configuration started for BACKEND."
  (let ((ai-chat-hook-copilot-file (make-temp-file "ai-chat-sd-hooks" nil ".json")))
    (unwind-protect (map-elt (ai-chat--config backend) :system-prompt)
      (delete-file ai-chat-hook-copilot-file))))

(defun ai-chat-sd-test--own-prompt (backend)
  "The system prompt `agent-shell' itself configures for BACKEND, or nil."
  (map-elt (funcall (plist-get (ai-chat--backend backend) :make-config)) :system-prompt))

(ert-deftest ai-chat-sd-test-ins1-ins2-configuration-of-each-backend ()
  (let ((ai-chat-hook-shell-writes 'ask))
    (dolist (backend '(claude copilot))
      (ert-info ((symbol-name backend))
        (should (equal (ai-chat-sd-test--instructions-of backend)
                       (string-join (delq nil (list (ai-chat-sd-test--own-prompt backend)
                                                    (ai-chat--instructions)))
                                    "\n\n")))))))

(ert-deftest ai-chat-sd-test-ins2-after-the-agents-own-prompt ()
  (cl-letf* ((backend (ai-chat--backend 'claude))
             ((symbol-function 'ai-chat--backend)
              (lambda (_) (plist-put (copy-sequence backend) :make-config
                                     (lambda () (list (cons :system-prompt "Own.")))))))
    (let ((ai-chat-hook-shell-writes 'refuse))
      (should (equal (map-elt (ai-chat--config 'claude) :system-prompt)
                     (concat "Own.\n\n" (ai-chat--instructions)))))))

(ert-deftest ai-chat-sd-test-ins3-fixed-at-the-start ()
  (let* ((config (let ((ai-chat-hook-shell-writes 'refuse)) (ai-chat--config 'claude)))
         (ai-chat-hook-shell-writes nil))
    (should (string-match-p "Never change files" (map-elt config :system-prompt)))
    (should-not (string-match-p "you may run it" (map-elt config :system-prompt)))))

(ert-deftest ai-chat-sd-test-ins4-policy-with-no-entry ()
  (let ((ai-chat-shell-write-prompts '((refuse . "R.")))
        (ai-chat-hook-shell-writes 'ask))
    (should (equal (ai-chat--instructions) ai-chat-system-prompt))))

(provide 'ai-chat-shell-delete-test)
;;; ai-chat-shell-delete-test.el ends here
