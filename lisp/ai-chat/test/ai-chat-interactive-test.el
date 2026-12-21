;;; ai-chat-interactive-test.el --- Interactive forms with minibuffer semantics -*- lexical-binding: t; -*-

;;; Commentary:

;; Every command that reads input, called with `call-interactively'
;; while the minibuffer's reading functions answer as a user would:
;; RET (an empty answer, which `completing-read' turns into its default),
;; a valid choice, and C-g (`quit').  A test that calls the command with
;; its argument skips the interactive form, where the bugs of an empty
;; answer live.
;;
;; The functions that read are replaced as the commands reach them:
;; `read-from-minibuffer' (what `completing-read' ends in), `read-string',
;; `yes-or-no-p' and `y-or-n-p'.  `yes-or-no-p' and `y-or-n-p' do not
;; take an empty answer (the minibuffer asks again), so the tests answer
;; them yes, no or quit.
;;
;; Commands that read input (`(interactive' with a form or a string):
;;   ai-chat.el   ai-chat, ai-chat-new-conversation, ai-chat-resume (backend),
;;                ai-chat-add-files (files), ai-chat-ask (read-string),
;;                ai-chat-review-style, ai-chat-shell-writes (choice),
;;                ai-chat-quit (yes-or-no-p), ai-chat-send-region ("r"),
;;                ai-chat-send-compilation (a buffer, no minibuffer)
;;   ai-chat-diff.el  accept, keep, undecide ("P": the prefix argument)
;;   ai-chat-hook.el  the quit question of `kill-emacs-query-functions'

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)
(require 'ai-chat-command-test)

;;;; Answering as a user does

(defvar ai-chat-interactive-test--asked nil
  "The prompts the user was asked, newest first.")

(defun ai-chat-interactive-test--next (answers prompt)
  "Take the next of the ANSWERS cell for PROMPT: a string, or `quit' to signal it."
  (push prompt ai-chat-interactive-test--asked)
  (let ((answer (if (car answers) (pop (car answers)) (error "Asked more than expected: %s" prompt))))
    (if (eq answer 'quit) (signal 'quit nil) answer)))

(defmacro ai-chat-interactive-test-answering (answers &rest body)
  "Run BODY with the user answering the prompts in order with ANSWERS.
Each is a string (\"\" is RET) or `quit' (C-g).  For `yes-or-no-p' and
`y-or-n-p' \"yes\" and \"no\" stand for t and nil.  Asking more than
ANSWERS has is an error; `ai-chat-interactive-test--asked' lists the
prompts afterwards."
  (declare (indent 1) (debug t))
  `(let ((cell (list ,answers)))
     (setq ai-chat-interactive-test--asked nil)
     (cl-letf (((symbol-function 'read-from-minibuffer)
                (lambda (prompt &rest _) (ai-chat-interactive-test--next cell prompt)))
               ((symbol-function 'read-string)
                (lambda (prompt &optional _initial _history default &rest _)
                  (let ((answer (ai-chat-interactive-test--next cell prompt)))
                    (if (and (string-empty-p answer) default) default answer))))
               ((symbol-function 'yes-or-no-p)
                (lambda (prompt) (equal (ai-chat-interactive-test--next cell prompt) "yes")))
               ((symbol-function 'y-or-n-p)
                (lambda (prompt) (equal (ai-chat-interactive-test--next cell prompt) "yes"))))
       ,@body)))

(defmacro ai-chat-interactive-test-quitting (&rest body)
  "Check that BODY is stopped by C-g (`quit')."
  (declare (indent 0) (debug t))
  ;; `should-error' does not catch `quit': it is no `error'.
  `(should (condition-case nil (progn ,@body nil) (quit t))))

;;;; Choosing the settings: RET keeps the value, C-g changes nothing

(defconst ai-chat-interactive-test-settings
  `((ai-chat-review-style ai-chat-hook-review-style ,ai-chat--review-style-choices)
    (ai-chat-shell-writes ai-chat-hook-shell-writes ,ai-chat--shell-write-choices))
  "Each command that sets a variable from a list of labelled choices:
\(COMMAND VARIABLE CHOICES).")

(ert-deftest ai-chat-interactive-test-settings-ret-keeps-the-value ()
  "RET at the prompt of a setting keeps the value it has, whichever it is (the
value `nil' of `ai-chat-shell-writes', `let through', included)."
  (pcase-dolist (`(,command ,variable ,choices) ai-chat-interactive-test-settings)
    (pcase-dolist (`(,label . ,current) choices)
      (ert-info ((format "%s, now %s" command label))
        (let ((value current))
          (cl-progv (list variable) (list value)
            (ai-chat-interactive-test-answering '("")
              (call-interactively command))
            (should (eq (symbol-value variable) current))
            (should (= (length ai-chat-interactive-test--asked) 1))
            ;; The default is offered in the prompt, as the user sees it.
            (should (string-match-p (regexp-quote label) (car ai-chat-interactive-test--asked)))))))))

(ert-deftest ai-chat-interactive-test-settings-a-choice-sets-it ()
  "Choosing a label sets the variable to its value, from every value it may have."
  (pcase-dolist (`(,command ,variable ,choices) ai-chat-interactive-test-settings)
    (pcase-dolist (`(,_ . ,before) choices)
      (pcase-dolist (`(,label . ,chosen) choices)
        (ert-info ((format "%s: %S -> %s" command before label))
          (cl-progv (list variable) (list before)
            (ai-chat-interactive-test-answering (list label)
              (call-interactively command))
            (should (eq (symbol-value variable) chosen))))))))

(ert-deftest ai-chat-interactive-test-settings-quit-changes-nothing ()
  "C-g at the prompt of a setting leaves the variable as it is."
  (pcase-dolist (`(,command ,variable ,choices) ai-chat-interactive-test-settings)
    (pcase-dolist (`(,label . ,current) choices)
      (ert-info ((format "%s, now %s" command label))
        (cl-progv (list variable) (list current)
          (ai-chat-interactive-test-answering '(quit)
            (ai-chat-interactive-test-quitting (call-interactively command)))
          (should (eq (symbol-value variable) current)))))))

;;;; Choosing the agent: ai-chat, ai-chat-new-conversation, ai-chat-resume

(defconst ai-chat-interactive-test-backend-commands
  '((ai-chat . nil) (ai-chat-new-conversation . new) (ai-chat-resume . prompt))
  "The commands that read a backend, with the strategy each starts it with.")

(ert-deftest ai-chat-interactive-test-backend-ret-takes-the-default ()
  "RET at \"Chat with\" takes the agent the prompt offers: the last one used in
the project, else `ai-chat-default-backend'."
  (pcase-dolist (`(,command . ,strategy) ai-chat-interactive-test-backend-commands)
    (dolist (default '(claude copilot))
      (ert-info ((format "%s, default %s" command default))
        (ai-chat-command-test-with-stubs
          (let ((ai-chat-default-backend default))
            (ai-chat-interactive-test-answering '("")
              (call-interactively command))
            (should (equal started `((,default ,strategy))))
            (should (string-match-p (regexp-quote (ai-chat--label default))
                                    (car ai-chat-interactive-test--asked)))))))))

(ert-deftest ai-chat-interactive-test-backend-ret-takes-the-last-used ()
  "RET offers the agent of the project's chat in the buffer, not the default."
  (pcase-dolist (`(,command . ,strategy) ai-chat-interactive-test-backend-commands)
    (ert-info ((symbol-name command))
      (ai-chat-command-test-with-stubs
        (let ((ai-chat-default-backend 'claude)
              (chat (ai-chat-command-test--chat root 'copilot)))
          (ai-chat-interactive-test-answering (if strategy '("" "yes") '(""))
            (call-interactively command))
          ;; `ai-chat' only shows the chat it has; the others start it again.
          (should (equal started (and strategy `((copilot ,strategy)))))
          (should (= (length shown) 1))
          (should (eq (buffer-live-p chat) (not strategy))))))))

(ert-deftest ai-chat-interactive-test-backend-a-choice ()
  "Typing the name of an agent starts that one, whatever the default."
  (pcase-dolist (`(,command . ,strategy) ai-chat-interactive-test-backend-commands)
    (pcase-dolist (`(,name . ,_) ai-chat-backends)
      (ert-info ((format "%s %s" command name))
        (ai-chat-command-test-with-stubs
          (ai-chat-interactive-test-answering (list (symbol-name name))
            (call-interactively command))
          (should (equal started `((,name ,strategy)))))))))

(ert-deftest ai-chat-interactive-test-backend-quit-starts-nothing ()
  "C-g at any of the questions starts nothing, shows nothing and keeps the chat."
  (pcase-dolist (`(,command . ,strategy) ai-chat-interactive-test-backend-commands)
    (ert-info ((symbol-name command))
      (ai-chat-command-test-with-stubs
        ;; At the question of the agent.
        (ai-chat-interactive-test-answering '(quit)
          (ai-chat-interactive-test-quitting (call-interactively command)))
        (should-not started)
        (should-not shown)
        ;; At "End the current chat?".
        (when strategy
          (let ((chat (ai-chat-command-test--chat root 'claude)))
            (ai-chat-interactive-test-answering '("claude" quit)
              (ai-chat-interactive-test-quitting (call-interactively command)))
            (should (buffer-live-p chat))
            (should-not started)
            (should-not shown)))))))

(ert-deftest ai-chat-interactive-test-restart-no-keeps-the-chat ()
  "No at \"End the current chat?\" is a user error and the chat stays."
  (dolist (command '(ai-chat-new-conversation ai-chat-resume))
    (ert-info ((symbol-name command))
      (ai-chat-command-test-with-stubs
        (let ((chat (ai-chat-command-test--chat root 'claude)))
          (ai-chat-interactive-test-answering '("" "no")
            (should-error (call-interactively command) :type 'user-error))
          (should (buffer-live-p chat))
          (should-not started))))))

;;;; ai-chat-ask

(ert-deftest ai-chat-interactive-test-ask ()
  "The question typed is sent and submitted; C-g sends nothing; an empty answer
\(RET) does not send an empty message to the agent."
  (ai-chat-command-test-with-stubs
    (ai-chat-interactive-test-answering '("what is this?")
      (call-interactively #'ai-chat-ask))
    (should (equal sent '(("what is this?" t nil))))
    (setq sent nil)
    (ai-chat-interactive-test-answering '(quit)
      (ai-chat-interactive-test-quitting (call-interactively #'ai-chat-ask)))
    (should-not sent)
    (ai-chat-interactive-test-answering '("")
      (ignore-errors (call-interactively #'ai-chat-ask)))
    (should-not (seq-some (lambda (call) (string-empty-p (string-trim (car call)))) sent))))

;;;; ai-chat-add-files

(ert-deftest ai-chat-interactive-test-add-files-ret-takes-the-current-file ()
  "RET at \"Attach files\" attaches the file the prompt offers (the current one)."
  (ai-chat-command-test-with-stubs
    (let ((file (expand-file-name "x.txt" root)))
      (with-temp-buffer
        (setq buffer-file-name file)
        (unwind-protect
            (ai-chat-interactive-test-answering '("")
              (call-interactively #'ai-chat-add-files)
              (should (string-match-p "x\\.txt" (car ai-chat-interactive-test--asked))))
          (setq buffer-file-name nil)))
      (should (equal sent '(("@x.txt " nil t)))))))

(ert-deftest ai-chat-interactive-test-add-files-ret-with-nothing-offered ()
  "RET with no current file offered attaches nothing (a user error), never the
project directory."
  (ai-chat-command-test-with-stubs
    (with-temp-buffer
      (ai-chat-interactive-test-answering '("")
        (should-error (call-interactively #'ai-chat-add-files) :type 'user-error)))
    (should-not sent)))

(ert-deftest ai-chat-interactive-test-add-files-choices ()
  "Files typed, separated by commas, are mentioned each, a name with a space quoted."
  (ai-chat-command-test-with-stubs
    (with-temp-buffer
      (ai-chat-interactive-test-answering '("a.txt,b c.txt,dir/d.el")
        (call-interactively #'ai-chat-add-files)))
    (should (equal sent '(("@a.txt @\"b c.txt\" @dir/d.el " nil t))))))

(ert-deftest ai-chat-interactive-test-add-files-quit-sends-nothing ()
  "C-g at \"Attach files\" puts nothing in the chat."
  (ai-chat-command-test-with-stubs
    (with-temp-buffer
      (ai-chat-interactive-test-answering '(quit)
        (ai-chat-interactive-test-quitting (call-interactively #'ai-chat-add-files))))
    (should-not sent)))

;;;; Questions with yes or no

(ert-deftest ai-chat-interactive-test-quit-the-chat ()
  "ai-chat-quit: yes ends the chat; no and C-g keep it."
  (dolist (case '(("yes" . nil) ("no" . t) (quit . t)))
    (ert-info ((format "%S" (car case)))
      (ai-chat-command-test-with-stubs
        (let ((chat (ai-chat-command-test--chat root 'claude)))
          (with-current-buffer chat
            (ai-chat-interactive-test-answering (list (car case))
              (if (eq (car case) 'quit)
                  (ai-chat-interactive-test-quitting (call-interactively #'ai-chat-quit))
                (call-interactively #'ai-chat-quit))))
          (should (eq (buffer-live-p chat) (and (cdr case) t))))))))

(ert-deftest ai-chat-interactive-test-quit-emacs-question ()
  "Quitting Emacs with changes not reviewed asks once; yes goes on, no stays, C-g
stays too; with nothing to review nothing is asked."
  (ai-chat-test-reset)
  (unwind-protect
      (progn
        (ai-chat-interactive-test-answering nil
          (should (ai-chat-hook--confirm-quit))
          (should-not ai-chat-interactive-test--asked))
        (puthash "/tmp/ai-chat-interactive-pending.txt" (list :agent-text "x" :baseline "y")
                 ai-chat-hook--batches)
        (ai-chat-interactive-test-answering '("yes")
          (should (ai-chat-hook--confirm-quit))
          (should (= (length ai-chat-interactive-test--asked) 1))
          (should (string-match-p "1 changes" (car ai-chat-interactive-test--asked))))
        (ai-chat-interactive-test-answering '("no")
          (should-not (ai-chat-hook--confirm-quit)))
        (ai-chat-interactive-test-answering '(quit)
          (ai-chat-interactive-test-quitting (ai-chat-hook--confirm-quit)))
        ;; Pending changes stay pending whatever was answered.
        (should (equal (ai-chat-hook-pending-files) '("/tmp/ai-chat-interactive-pending.txt"))))
    (ai-chat-test-reset)))

;;;; Region and compilation: the other forms of `interactive'

(ert-deftest ai-chat-interactive-test-send-region-takes-the-region ()
  "`ai-chat-send-region' (\"r\") quotes the lines of the region when called as a
user does; with no mark it is Emacs's own error, and nothing is sent."
  (ai-chat-command-test-with-stubs
    (with-temp-buffer
      (insert "one\ntwo\nthree\n")
      (setq buffer-file-name (expand-file-name "r.txt" root))
      (unwind-protect
          (progn
            (set-mark (point-min))
            (goto-char (point-max))
            (call-interactively #'ai-chat-send-region)
            (should (= (length sent) 1))
            (should (string-search "one\ntwo\nthree" (car (car sent))))
            (setq sent nil)
            (deactivate-mark)
            (set-marker (mark-marker) nil)
            (should-error (call-interactively #'ai-chat-send-region))
            (should-not sent))
        (set-buffer-modified-p nil)
        (setq buffer-file-name nil)))))

(ert-deftest ai-chat-interactive-test-send-compilation-takes-this-buffer ()
  "`ai-chat-send-compilation' called as a user does quotes the compilation buffer
it is in; with none at all it is a user error and nothing is sent."
  (ai-chat-command-test-with-stubs
    (should-error (call-interactively #'ai-chat-send-compilation) :type 'user-error)
    (should-not sent)
    (let ((compilation (ai-chat-command-test--compilation "alpha\nbravo\n")))
      (with-current-buffer compilation
        (call-interactively #'ai-chat-send-compilation))
      (should (= (length sent) 1))
      (should (string-search "bravo" (car (car sent)))))))

;;;; The prefix argument of the decision commands ("P")

(ert-deftest ai-chat-interactive-test-decision-commands-prefix ()
  "Called as a user does, with the prefix argument or without: C-u decides the unit
at point, no prefix the hunk, as when called with the argument."
  (dolist (command '(ai-chat-diff-accept ai-chat-diff-keep))
    (dolist (case '((nil . (decided decided)) ((4) . (decided undecided))))
      (ert-info ((format "%s, prefix %S" command (car case)))
        (ai-chat-test-review "a\nb\nc\n" "a\nB\nC\n"
          (goto-char (point-min))
          (forward-line 1)
          (let ((current-prefix-arg (car case)))
            (call-interactively command))
          (ai-chat-test-check)
          (should (equal (mapcar (lambda (state) (if (eq state 'undecided) 'undecided 'decided))
                                 (ai-chat-test-states))
                         (cdr case))))))))

(provide 'ai-chat-interactive-test)
;;; ai-chat-interactive-test.el ends here
