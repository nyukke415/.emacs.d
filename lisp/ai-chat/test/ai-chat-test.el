;;; ai-chat-test.el --- Tests for the ai-chat chat -*- lexical-binding: t; -*-

;;; Commentary:

;; What a message from the chat carries about the file you work on.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)

;;;; Attaching the file you work on

(defmacro ai-chat-test-with-attach-layout (&rest body)
  "Run BODY with a file on the left, a chat on the right, the chat selected.
Binds `file-buffer' and `chat'."
  (declare (indent 0))
  `(let ((file-buffer (generate-new-buffer "calc.py"))
         (chat (generate-new-buffer "chat"))
         (transient-mark-mode t))
     (unwind-protect
         (progn
           (with-current-buffer file-buffer
             (insert "def add(a, b):\n    return a + b\n")
             (setq buffer-file-name (expand-file-name "calc.py" default-directory)))
           (with-current-buffer chat (setq ai-chat-backend 'claude))
           (delete-other-windows)
           (switch-to-buffer file-buffer)
           (let ((right (split-window-right)))
             (set-window-buffer right chat)
             (select-window right))
           (with-current-buffer chat ,@body))
       (with-current-buffer file-buffer (set-buffer-modified-p nil) (setq buffer-file-name nil))
       (kill-buffer file-buffer)
       (kill-buffer chat))))

(defun ai-chat-test-prompt-request (text)
  "A session/prompt request carrying TEXT."
  `((:method . "session/prompt")
    (:params . ((sessionId . "s") (prompt . [((type . "text") (text . ,text))])))))

(defun ai-chat-test-sent-texts (request)
  "The texts of the prompt blocks of REQUEST."
  (mapcar (lambda (block) (map-elt block 'text))
          (map-elt (map-elt request :params) 'prompt)))

(ert-deftest ai-chat-test-attach-region-once ()
  "A region on the left goes with the next message, then only the file name."
  (ai-chat-test-with-attach-layout
    (with-current-buffer file-buffer
      (goto-char (point-min))
      (forward-line 1)
      (set-mark (point))
      (goto-char (point-max))
      (activate-mark))
    (let ((texts (ai-chat-test-sent-texts
                  (ai-chat--attach-context `((:acp-request . ,(ai-chat-test-prompt-request "整形して")))))))
      (should (= (length texts) 2))
      (should (string-match-p "calc.py, lines 2-2" (car texts)))
      (should (string-match-p "return a \\+ b" (car texts)))
      (should (equal (cadr texts) "整形して")))
    (should-not (buffer-local-value 'mark-active file-buffer))
    (should (string-match-p "\\`Current file: \\(.*/\\)?calc\\.py\\'"
                            (car (ai-chat-test-sent-texts
                                  (ai-chat--attach-context
                                   `((:acp-request . ,(ai-chat-test-prompt-request "次"))))))))))

(ert-deftest ai-chat-test-show-pending-context ()
  "The chat names what its next message carries and keeps the region lit."
  (ai-chat-test-with-attach-layout
    (ai-chat-context-mode 1)
    (should (string-match-p "\\`ai-chat-test\\|calc\\.py\\]\\'" (ai-chat--context-lighter)))
    (with-current-buffer file-buffer
      (goto-char (point-min))
      (set-mark (point))
      (goto-char (point-max))
      (activate-mark))
    (should (string-match-p "calc\\.py:1-2\\]\\'" (ai-chat--context-lighter)))
    (ai-chat--update-context-highlight)
    (should (eq (overlay-buffer ai-chat--context-overlay) file-buffer))
    ;; Once the region went with a message, nothing is lit any more.
    (ai-chat--work-context)
    (ai-chat--update-context-highlight)
    (should-not (overlay-buffer ai-chat--context-overlay))
    (setq ai-chat--quoted t)
    (should (equal (ai-chat--context-lighter) ""))
    (ai-chat-context-mode -1)))

(ert-deftest ai-chat-test-context-mode-leaves-no-global-hook ()
  "The global hooks of `ai-chat-context-mode' stay while a chat has the mode
and are gone once the last one is killed."
  (let ((hooks '((post-command-hook . ai-chat--update-context-highlight)
                 (window-selection-change-functions . ai-chat--update-context-highlight)))
        (first (generate-new-buffer " *ai-chat-test-chat-1*"))
        (second (generate-new-buffer " *ai-chat-test-chat-2*")))
    (dolist (buffer (buffer-list))
      (when (buffer-local-value 'ai-chat-context-mode buffer)
        (kill-buffer buffer)))
    (unwind-protect
        (progn
          (dolist (buffer (list first second))
            (with-current-buffer buffer (ai-chat-context-mode 1)))
          (pcase-dolist (`(,hook . ,function) hooks)
            (should (memq function (default-value hook))))
          (kill-buffer first)
          (pcase-dolist (`(,hook . ,function) hooks)
            (should (memq function (default-value hook))))
          (with-current-buffer second (ai-chat-context-mode -1))
          (pcase-dolist (`(,hook . ,function) hooks)
            (should-not (memq function (default-value hook))))
          (with-current-buffer second (ai-chat-context-mode 1))
          (kill-buffer second)
          (pcase-dolist (`(,hook . ,function) hooks)
            (should-not (memq function (default-value hook)))))
      (mapc #'kill-buffer (seq-filter #'buffer-live-p (list first second))))))

(ert-deftest ai-chat-test-attach-nothing-after-quote ()
  "A message that already quotes code carries nothing more."
  (ai-chat-test-with-attach-layout
    (setq ai-chat--quoted t)
    (should (equal (ai-chat-test-sent-texts
                    (ai-chat--attach-context `((:acp-request . ,(ai-chat-test-prompt-request "q")))))
                   '("q")))
    (should-not ai-chat--quoted)))

(ert-deftest ai-chat-test-attach-only-prompts ()
  "Requests other than prompts are left alone."
  (ai-chat-test-with-attach-layout
    (let ((request '((:method . "session/new") (:params . ((cwd . "/"))))))
      (should (eq (ai-chat--attach-context `((:acp-request . ,request))) request)))))

;;;; K. Keys, configuration and helpers

(ert-deftest ai-chat-test-command-keys-with-and-without-control ()
  (dolist (key '("c" "a" "t" "r" "e" "s" "b" "q" "w"))
    (let ((plain (lookup-key ai-chat-command-map (kbd key)))
          (control (lookup-key ai-chat-command-map (kbd (concat "C-" key)))))
      (should (commandp plain))
      (should (eq plain control)))))

(ert-deftest ai-chat-test-review-keys-all-have-control ()
  "Every key of a review has a control modifier, so input methods do not catch it."
  (map-keymap (lambda (event _binding)
                (should (memq 'control (event-modifiers event))))
              (lookup-key ai-chat-diff-mode-map (kbd "C-c")))
  (dolist (key '("C-c C-a" "C-c C-o" "C-c C-u" "C-c C-n" "C-c C-p" "C-c C-c" "C-c C-k"))
    (should (commandp (lookup-key ai-chat-diff-mode-map (kbd key))))))

(ert-deftest ai-chat-test-alist-put-in ()
  (should (equal (ai-chat--alist-put-in nil '(a b) 1) '((a (b . 1)))))
  (let* ((original '((claudeCode (options (thinking (type . "adaptive"))))))
         (updated (ai-chat--alist-put-in original '(claudeCode options extraArgs settings) "{}")))
    (should (equal (map-nested-elt updated '(claudeCode options thinking type)) "adaptive"))
    (should (equal (map-nested-elt updated '(claudeCode options extraArgs settings)) "{}"))
    ;; The original is left alone.
    (should-not (map-nested-elt original '(claudeCode options extraArgs)))))

(ert-deftest ai-chat-test-config-for-each-backend ()
  "Each agent's configuration carries the instructions, the hook and the environment."
  (let ((ai-chat-hook-copilot-file (make-temp-file "ai-chat-copilot-hooks" nil ".json"))
        (server-name (format "ai-chat-config-test-%d" (emacs-pid))))
    (unwind-protect
        (dolist (backend '(claude copilot))
          (let* ((config (ai-chat--config backend))
                 (variable (plist-get (ai-chat--backend backend) :environment-variable))
                 seen)
            (should (string-match-p "file editing tools" (map-elt config :system-prompt)))
            ;; The client maker sees the variables that let the hook reach this Emacs.
            (cl-letf (((symbol-function (if (eq backend 'claude)
                                            'agent-shell-anthropic-make-claude-client
                                          'agent-shell-github-make-client))
                       (lambda (&rest _) (setq seen (symbol-value variable)))))
              (funcall (map-elt config :client-maker) (current-buffer)))
            (should (seq-some (lambda (entry) (string-prefix-p "AI_CHAT_SOCKET=" entry)) seen))
            (if (eq backend 'claude)
                (should (string-match-p "PreToolUse"
                                        (map-nested-elt (map-elt config :session-meta)
                                                        '(claudeCode options extraArgs settings))))
              (should (string-match-p "preToolUse" (ai-chat-hook-file-text ai-chat-hook-copilot-file))))))
      (when (server-running-p) (server-force-delete))
      (delete-file ai-chat-hook-copilot-file))))

(ert-deftest ai-chat-test-instructions-follow-the-shell-write-policy ()
  "Only the policy `refuse' forbids shell commands that write files."
  (dolist (case '((refuse . "Never change files with shell") (ask . "asked to allow it")
                  (nil . "you may run it")))
    (let ((ai-chat-hook-shell-writes (car case)))
      (should (string-match-p "file editing tools" (ai-chat--instructions)))
      (should (string-match-p (cdr case) (ai-chat--instructions)))
      (should (eq (and (string-match-p "Never" (ai-chat--instructions)) t)
                  (eq (car case) 'refuse)))))
  (let ((ai-chat-shell-write-prompts nil))
    (should (equal (ai-chat--instructions) ai-chat-system-prompt)))
  (let ((ai-chat-system-prompt nil))
    (should-not (ai-chat--instructions))))

(ert-deftest ai-chat-test-no-system-prompt ()
  (let ((ai-chat-system-prompt nil)
        (ai-chat-hook-copilot-file (make-temp-file "ai-chat-copilot-hooks" nil ".json")))
    (unwind-protect
        (should-not (map-elt (ai-chat--config 'copilot) :system-prompt))
      (delete-file ai-chat-hook-copilot-file))))

(ert-deftest ai-chat-test-attach-nothing-without-a-file ()
  "A buffer without a file, or no other window, gives nothing to attach."
  (ai-chat-test-with-attach-layout
    (with-current-buffer file-buffer (setq buffer-file-name nil))
    (should-not (ai-chat--work-context))
    (should (equal (ai-chat--context-lighter) "")))
  (ai-chat-test-with-attach-layout
    (delete-other-windows)
    (should-not (ai-chat--work-context))))

(ert-deftest ai-chat-test-message-formats ()
  (ai-chat-test-with-attach-layout
    (let ((ai-chat-current-file-format "今開いているファイル: %s"))
      (should (string-match-p "\\`今開いているファイル: .*calc\\.py\\'" (car (ai-chat--work-context))))
      ;; By default just the file name, in brackets.
      (should (string-match-p "\\` \\[[^ ]*calc\\.py\\]\\'" (ai-chat--context-lighter))))
    (let ((ai-chat-current-file-format nil))
      (should-not (ai-chat--work-context)))
    (let ((ai-chat-attach-context nil))
      (should (equal (ai-chat--context-lighter) "")))))

;;;; K. What the commands send

(defmacro ai-chat-test-capturing-sends (&rest body)
  "Run BODY with the chat replaced by a recorder; return the sends as (TEXT
  SUBMIT QUOTED)."
  (declare (indent 0) (debug t))
  `(let ((chat (generate-new-buffer "fake chat"))
         sends)
     (unwind-protect
         (progn
           (with-current-buffer chat (setq ai-chat-backend 'claude))
           (cl-letf (((symbol-function 'ai-chat--current-chat) (lambda () chat))
                     ((symbol-function 'ai-chat--display) #'ignore)
                     ((symbol-function 'agent-shell-insert)
                      (cl-function
                       (lambda (&key text submit &allow-other-keys)
                         (push (list text submit (buffer-local-value 'ai-chat--quoted chat)) sends)))))
             ,@body)
           (nreverse sends))
       (kill-buffer chat))))

(ert-deftest ai-chat-test-send-region-boundaries ()
  (with-temp-buffer
    (insert "one\ntwo\nthree\n")
    (python-mode)
    (cl-flet ((quote-of (beg end)
                (car (car (ai-chat-test-capturing-sends (ai-chat-send-region beg end))))))
      ;; One line.
      (should (string-match-p "lines 1-1:\n```python\none\n```" (quote-of 1 4)))
      ;; Several lines.
      (should (string-match-p "lines 1-3:\n```python\none\ntwo\nthree\n```" (quote-of 1 15)))
      ;; A region ending at the start of the next line stops at the line before.
      (should (string-match-p "lines 2-2:\n```python\ntwo\n```" (quote-of 5 9))))
    ;; The quote is not sent yet, and the next message carries nothing more.
    (let ((send (car (ai-chat-test-capturing-sends (ai-chat-send-region 1 4)))))
      (should-not (nth 1 send))
      (should (nth 2 send)))))

(ert-deftest ai-chat-test-code-block-language ()
  (dolist (mode '(python-mode emacs-lisp-mode fundamental-mode))
    (with-temp-buffer
      (insert "x")
      (funcall mode)
      (should (string-prefix-p
               (concat "```" (replace-regexp-in-string "-mode\\'" "" (symbol-name mode)) "\n")
               (ai-chat--code-block 1 2)))))
  (should (equal (with-temp-buffer
                   (setq major-mode 'python-ts-mode)
                   (insert "x")
                   (ai-chat--code-block 1 2))
                 "```python\nx\n```\n")))

(ert-deftest ai-chat-test-file-reference ()
  (with-temp-buffer
    (rename-buffer "no file here" t)
    (should (string-prefix-p "no file here" (ai-chat--file-reference))))
  (ai-chat-test-with-file "x\n"
    (with-current-buffer (find-file-noselect file)
      (let ((default-directory (file-name-directory file)))
        (cl-letf (((symbol-function 'project-current) (lambda (&rest _) nil)))
          (should (equal (ai-chat--file-reference) (file-name-nondirectory file))))))))

(ert-deftest ai-chat-test-fix-error ()
  (with-temp-buffer
    (insert "x = 1\n")
    (goto-char (point-min))
    (should-error (ai-chat-fix-error) :type 'user-error)
    (cl-letf (((symbol-function 'ai-chat--errors-at-point) (lambda () '("bad thing" "worse"))))
      (let ((send (car (ai-chat-test-capturing-sends (ai-chat-fix-error)))))
        (should (string-match-p "line 1:\n- bad thing\n- worse\n```" (nth 0 send)))
        (should (nth 1 send))
        (should (nth 2 send))))))

(ert-deftest ai-chat-test-ask-attaches-later ()
  (let ((send (car (ai-chat-test-capturing-sends (ai-chat-ask "why?")))))
    (should (equal (nth 0 send) "why?"))
    (should (nth 1 send))
    (should-not (nth 2 send))))

;;;; K. Which chat

(defmacro ai-chat-test-with-chats (specs &rest body)
  "Run BODY with fake chats made from SPECS, a list of (NAME BACKEND DIRECTORY)."
  (declare (indent 1) (debug t))
  `(let ((buffers (mapcar (lambda (spec)
                            (with-current-buffer (generate-new-buffer (nth 0 spec))
                              (setq ai-chat-backend (nth 1 spec)
                                    default-directory (nth 2 spec))
                              (current-buffer)))
                          ,specs)))
     (unwind-protect (progn ,@body)
       (mapc #'kill-buffer buffers))))

(ert-deftest ai-chat-test-chats-by-project-and-backend ()
  (ai-chat-test-with-chats '(("c1" claude "/tmp/p1/") ("k1" copilot "/tmp/p1/") ("c2" claude "/tmp/p2/"))
    (should (= (length (ai-chat--chats "/tmp/p1/")) 2))
    (should (equal (mapcar #'buffer-name (ai-chat--chats "/tmp/p1/" 'copilot)) '("k1")))
    (should (equal (mapcar #'buffer-name (ai-chat--chats "/tmp/p2/")) '("c2")))
    (should-not (ai-chat--chats "/tmp/p3/"))
    ;; The most recently used comes first.
    (bury-buffer (get-buffer "c1"))
    (should (equal (buffer-name (car (ai-chat--chats "/tmp/p1/"))) "k1"))))

(ert-deftest ai-chat-test-toggle-hides-a-shown-chat ()
  (ai-chat-test-with-chats '(("shown chat" claude "/tmp/"))
    (delete-other-windows)
    (switch-to-buffer "*scratch*")
    (let ((window (split-window-right)))
      (set-window-buffer window (get-buffer "shown chat"))
      (ai-chat-toggle)
      (should-not (window-live-p window)))))

;;;; Hook files and settings

(ert-deftest ai-chat-test-copilot-hook-file-written-once ()
  (let ((ai-chat-hook-copilot-file (expand-file-name "hooks/ai-chat.json"
                                                     (make-temp-file "ai-chat-copilot-home" t))))
    (unwind-protect
        (progn
          (ai-chat-hook-install-copilot-hook)
          (let ((written (file-attribute-modification-time (file-attributes ai-chat-hook-copilot-file))))
            (sleep-for 1.1)
            (ai-chat-hook-install-copilot-hook)
            (should (equal written (file-attribute-modification-time
                                    (file-attributes ai-chat-hook-copilot-file))))
            (should (json-parse-string (ai-chat-hook-file-text ai-chat-hook-copilot-file)))))
      (delete-directory (file-name-directory (directory-file-name
                                              (file-name-directory ai-chat-hook-copilot-file)))
                        t))))

(ert-deftest ai-chat-test-hook-environment ()
  (let ((server-name (format "ai-chat-env-test-%d" (emacs-pid))))
    (unwind-protect
        (let ((environment (ai-chat-hook-environment)))
          (should (server-running-p))
          (should (member (concat "AI_CHAT_SOCKET=" (expand-file-name server-name server-socket-dir))
                          environment))
          (should (seq-some (lambda (entry) (string-prefix-p "AI_CHAT_EMACSCLIENT=" entry)) environment)))
      (server-force-delete))))

(ert-deftest ai-chat-test-hook-environment-reaches-this-emacs ()
  "When another Emacs owns `server-name', the hook still reaches this one."
  (let* ((server-name (format "ai-chat-other-test-%d" (emacs-pid)))
         (taken server-name)
         (running (symbol-function 'server-running-p)))
    (unwind-protect
        ;; Another Emacs owns the default name only.
        (cl-letf (((symbol-function 'server-running-p)
                   (lambda (&optional name)
                     (or (equal (or name server-name) taken) (funcall running name)))))
          (let* ((environment (ai-chat-hook-environment))
                 (socket (substring (seq-find (lambda (entry) (string-prefix-p "AI_CHAT_SOCKET=" entry))
                                              environment)
                                    (length "AI_CHAT_SOCKET="))))
            (should (process-live-p server-process))
            (should-not (equal socket (expand-file-name server-name server-socket-dir)))
            (should (equal socket (process-contact server-process :local)))
            (should (file-exists-p socket))
            ;; Asked again, it keeps the server it has.
            (should (member (concat "AI_CHAT_SOCKET=" socket) (ai-chat-hook-environment)))))
      (when (ai-chat-hook--own-server-p)
        (server-force-delete (file-name-nondirectory (process-contact server-process :local)))))))

(ert-deftest ai-chat-test-switch-shell-writes ()
  (let ((ai-chat-hook-shell-writes 'refuse))
    (ai-chat-shell-writes 'ask)
    (should (eq ai-chat-hook-shell-writes 'ask))
    (ai-chat-shell-writes nil)
    (should (null ai-chat-hook-shell-writes))
    ;; Interactively, by name.
    (cl-letf (((symbol-function 'completing-read)
               (lambda (&rest _) "refuse: stop them and have the agent use its editing tool")))
      (call-interactively #'ai-chat-shell-writes))
    (should (eq ai-chat-hook-shell-writes 'refuse))))

;;;; Where a review is shown

(defmacro ai-chat-test-with-review-layout (left-shows-file &rest body)
  "Run BODY with a temporary `file', a window `left' and a chat window `right'.
The left window shows the file when LEFT-SHOWS-FILE, else another buffer.
The chat is selected."
  (declare (indent 1))
  `(ai-chat-test-with-file "a\nb\n"
     (let ((chat (generate-new-buffer "chat"))
           (other (generate-new-buffer "other")))
       (unwind-protect
           (progn
             (with-current-buffer chat (setq ai-chat-backend 'claude))
             (delete-other-windows)
             (let* ((left (selected-window))
                    (right (split-window-right)))
               (set-window-buffer left (if ,left-shows-file (find-file-noselect file) other))
               (set-window-buffer right chat)
               (select-window left)
               (select-window right)
               ,@body))
         (kill-buffer chat)
         (kill-buffer other)))))

(defun ai-chat-test-show-review (file)
  "Start a review of FILE that makes its second line B."
  (ai-chat-diff-review file "a\nB\n" :on-reject #'ignore :on-accept #'ignore))

;; The windows of agent events are tested in ai-chat-layout-test.el; these
;; check `ai-chat--review-window' and `ai-chat-diff-window-function' alone.

(ert-deftest ai-chat-test-review-in-the-window-showing-the-file ()
  "W2: shown on the left while the chat is selected: nothing moves, the chat stays selected."
  (ai-chat-test-with-review-layout t
    (let ((buffer (ai-chat-test-show-review file)))
      (should (eq (window-buffer left) buffer))
      (should (eq (window-buffer right) chat))
      (should (eq (selected-window) right)))))

(ert-deftest ai-chat-test-review-in-the-selected-window ()
  "W2: working on the left: the review stays there, the chat stays on the right."
  (ai-chat-test-with-review-layout t
    (select-window left)
    (let ((buffer (ai-chat-test-show-review file)))
      (should (eq (window-buffer left) buffer))
      (should (eq (window-buffer right) chat))
      (should (eq (selected-window) left)))))

(ert-deftest ai-chat-test-review-in-the-work-window ()
  "W2: a file not shown yet goes to the window last worked in, not the chat,
while the chat is selected; the selected window does not change."
  (ai-chat-test-with-review-layout nil
    (let ((buffer (ai-chat-test-show-review file)))
      (should (eq (window-buffer left) buffer))
      (should (eq (window-buffer right) chat))
      (should (eq (selected-window) right)))))

(ert-deftest ai-chat-test-review-not-shown-while-working-elsewhere ()
  "W2: with the work window selected and B not shown, nothing is shown."
  (ai-chat-test-with-review-layout nil
    (select-window left)
    (let ((buffer (ai-chat-test-show-review file)))
      (should-not (get-buffer-window buffer))
      (should (eq (window-buffer left) other))
      (should (eq (selected-window) left)))))

(ert-deftest ai-chat-test-review-with-only-the-chat-shown ()
  "W1, W2: with the chat alone on the frame nothing replaces it."
  (ai-chat-test-with-review-layout nil
    (delete-window left)
    (let ((buffer (ai-chat-test-show-review file)))
      (should (eq (window-buffer right) chat))
      (should (eq (selected-window) right))
      (should (= (length (window-list)) 1))
      (should-not (get-buffer-window buffer)))))

(ert-deftest ai-chat-test-revert-restarts-and-the-chat-keeps-its-window ()
  "U12, W1: revert on the left restarts the review from the file; the chat stays."
  (ai-chat-test-with-review-layout t
    (select-window left)
    (let ((buffer (ai-chat-test-show-review file)))
      (with-current-buffer buffer (revert-buffer t t))
      (with-current-buffer buffer
        (ai-chat-test-check)
        (should ai-chat-diff--state)
        (should (equal (ai-chat-test-text) "a\nB\n")))
      (should (eq (window-buffer left) buffer))
      (should (eq (window-buffer right) chat)))))

(ert-deftest ai-chat-test-review-window-without-ai-chat ()
  "Used on its own, ai-chat-diff shows the file in another window."
  (ai-chat-test-with-review-layout nil
    (let ((ai-chat-diff-window-function nil))
      (select-window left)
      (let ((buffer (ai-chat-test-show-review file)))
        (should (eq (window-buffer right) buffer))
        (should (eq (selected-window) left))))))

(ert-deftest ai-chat-test-review-window-function-gives-a-dead-window ()
  "A window function that gives a dead window leaves the review unshown."
  (ai-chat-test-with-review-layout nil
    (let* ((dead (split-window left))
           (ai-chat-diff-window-function (lambda (_force) dead)))
      (delete-window dead)
      (let ((buffer (ai-chat-test-show-review file)))
        (should-not (get-buffer-window buffer))
        (should (eq (window-buffer right) chat))))))

(provide 'ai-chat-test)
;;; ai-chat-test.el ends here
