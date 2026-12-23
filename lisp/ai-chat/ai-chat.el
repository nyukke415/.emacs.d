;;; ai-chat.el --- One chat for Claude and Copilot, with edits reviewed in place -*- lexical-binding: t; -*-

;; Copyright (C) 2026 nyukke415

;; Author: nyukke415
;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1") (agent-shell "20261214"))
;; Keywords: tools, convenience
;; URL: https://github.com/nyukke415/.emacs.d

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; ai-chat lets you work with Claude Code and GitHub Copilot CLI the same
;; way, in the spirit of an editor's AI chat panel:
;;
;; - `ai-chat' opens a chat with the agent you pick, beside your code.
;;   The chat itself is an agent-shell buffer, so it is a plain Emacs
;;   buffer: search, copy and type in it as anywhere else.
;; - Commands send the region, the error at point or a question to the
;;   chat of the current project, whichever agent it is.
;; - Every file edit the agent proposes is shown in the file's own
;;   buffer (see ai-chat-diff.el).  Accept or keep it line by line or
;;   hunk by hunk; the agent then writes exactly what you accepted (see
;;   ai-chat-hook.el).
;; - `ai-chat-review-list' lists the files whose changes wait for
;;   review, and ends their reviews one by one or all at once (see
;;   ai-chat-review-list.el).
;;
;; Requirements: agent-shell; for Claude, claude-agent-acp and Claude
;; Code; for Copilot, Copilot CLI.  Both agents are defined in
;; `ai-chat-backends'; `ai-chat-define-backend' adds others.
;;
;; Suggested setup:
;;
;;   (require 'ai-chat)
;;   (global-set-key (kbd "<f6>") #'ai-chat-toggle)
;;   (global-set-key (kbd "C-c a") ai-chat-command-map)

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'seq)
(require 'map)
(require 'project)
(require 'agent-shell)
(require 'ai-chat-diff)
(require 'ai-chat-hook-adapters)
(require 'ai-chat-hook)
(require 'ai-chat-review-list)

(declare-function agent-shell-anthropic-make-claude-code-config "agent-shell-anthropic")
(declare-function agent-shell-github-make-copilot-config "agent-shell-github")
(declare-function flymake-diagnostics "flymake")
(declare-function flymake-diagnostic-text "flymake")
(declare-function flycheck-overlay-errors-at "flycheck")
(declare-function flycheck-error-message "flycheck")
(defvar flycheck-mode)
(defvar flymake-mode)
(defvar compilation-arguments)
(declare-function dired-get-filename "dired")
(declare-function dired-get-marked-files "dired")

(defgroup ai-chat nil
  "One chat for Claude and Copilot, with edits reviewed in place."
  :group 'tools
  :prefix "ai-chat-")

;;;; Options

(defcustom ai-chat-default-backend 'claude
  "Agent that `ai-chat-toggle' starts when the project has no chat yet."
  :type 'symbol
  :group 'ai-chat)

(defcustom ai-chat-display-action
  '((display-buffer-reuse-window display-buffer-in-direction)
    (direction . rightmost)
    (window-width . 0.4))
  "How to show a chat.  See `display-buffer'."
  :type 'sexp
  :group 'ai-chat)

(defcustom ai-chat-session-strategy 'new
  "What a new chat does about earlier sessions.
See `agent-shell-session-strategy'."
  :type '(choice (const new) (const latest) (const prompt))
  :group 'ai-chat)

(defcustom ai-chat-system-prompt
  "The user reviews every file change in their editor. Change files with \
your file editing tools (such as Edit, Write or apply_patch). When the \
user accepts only part of a change, keep what they kept."
  "Added to the agent's instructions in every ai-chat chat, or nil.
It asks the agent to make file changes through the tools ai-chat can
show for review.  `ai-chat-shell-write-prompts' adds what to do about
shell commands that write files.  Agents that take no extra
instructions ignore both."
  :type '(choice string (const :tag "None" nil))
  :group 'ai-chat)

(defcustom ai-chat-shell-write-prompts
  '((refuse . "Never change files with shell commands that write files \
(such as sed -i, perl -i, tee, or redirecting output into a file).")
    (ask . "When the user asks for a shell command that writes files (such \
as sed -i), run it: they are asked to allow it first.")
    (nil . "When the user asks for a shell command that writes files (such \
as sed -i), you may run it."))
  "What `ai-chat-system-prompt' is followed by, for each shell write policy.
The keys are the values of `ai-chat-hook-shell-writes'.  The agent gets
the one in force when its chat starts, and none when
`ai-chat-system-prompt' is nil."
  :type '(alist :key-type (choice (const refuse) (const ask) (const :tag "Let through" nil))
                :value-type (choice string (const :tag "None" nil)))
  :group 'ai-chat)

(defcustom ai-chat-mode-hook nil
  "Hook run in a chat buffer once ai-chat has set it up."
  :type 'hook
  :group 'ai-chat)

(defcustom ai-chat-attach-context t
  "Whether a message sent from the chat carries the file you are working on.
That file is the one shown in the window you used last before the chat.
When its region is active, the message carries the region, quoted as
by `ai-chat-send-region', and the region is deactivated; otherwise it
carries the file name, as `ai-chat-current-file-format' says.  Only the
agent sees what is attached; the chat shows what you typed."
  :type 'boolean
  :group 'ai-chat)

(defcustom ai-chat-region-format "%s, lines %d-%d:\n%s"
  "How `ai-chat-send-region' quotes code.
Arguments: the file, the first and last line, and the code block."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-current-file-format "Current file: %s"
  "How a message names the file you are working on, or nil not to.
See `ai-chat-attach-context'."
  :type '(choice string (const :tag "Do not name the file" nil))
  :group 'ai-chat)

(defcustom ai-chat-fix-error-format "Fix this error in %s, line %d:\n%s\n%s"
  "How `ai-chat-fix-error' asks for a fix.
Arguments: the file, the line, the error messages (one per line) and
the code block of the line."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-context-lighter-format " [%s]"
  "How the chat's mode line shows what the next message carries.
%s stands for the file, with the lines of the region when there is one.
See `ai-chat-attach-context'."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-review-count-format " [review: %d]"
  "Mode line text that counts the changes by the AI waiting for review.
%d stands for their number.  Nothing shows when there are none."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-compilation-max-lines 200
  "Most lines of a compilation buffer `ai-chat-send-compilation' quotes.
The last lines are quoted when there are more."
  :type 'natnum
  :group 'ai-chat)

(defcustom ai-chat-compilation-format "Output of %s (%s):\n%s\n"
  "How `ai-chat-send-compilation' quotes compilation output.
The %s stand for the command, the buffer name and the output, which is
in a Markdown code block."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-compilation-omitted-format "[%d lines before]\n"
  "What stands before the quoted output for the lines left out of it.
%d stands for their number."
  :type 'string
  :group 'ai-chat)

;;;; Options: quoting changes not committed

(defcustom ai-chat-changes-command '("git" "--no-pager" "diff" "HEAD")
  "Command whose output `ai-chat-send-changes' quotes, as a list of words.
It runs in the root of the project and should print the changes not
committed yet as a diff."
  :type '(repeat string)
  :group 'ai-chat)

(defcustom ai-chat-changes-max-lines 500
  "Most lines of changes `ai-chat-send-changes' quotes.
The first lines are quoted when there are more."
  :type 'natnum
  :group 'ai-chat)

(defcustom ai-chat-changes-format "Changes not committed in %s:\n%s\n"
  "How `ai-chat-send-changes' quotes the changes.
The %s stand for the project and the changes, which are in a Markdown
code block."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-changes-omitted-format "\n[%d lines after]"
  "What stands after the quoted changes for the lines left out of them.
%d stands for their number."
  :type 'string
  :group 'ai-chat)

;;;; Messages

(defcustom ai-chat-turn-done-message "ai-chat: %s has answered in %s"
  "What the user is told when an agent ends its turn out of sight, or nil.
It is told when the chat is not in the selected window.  The %s stand
for the agent and the project."
  :type '(choice string (const :tag "Nothing" nil))
  :group 'ai-chat)

(defcustom ai-chat-remote-warning
  "%s is remote: ai-chat cannot review the agent's edits there, so they go straight into the files"
  "Warning when a chat starts in a remote directory, which edit review misses.
%s stands for the directory."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-no-changes-message "No changes to quote"
  "What the user is told when the project has no changes not committed."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-changes-failed-message "%s failed: %s"
  "What the user is told when `ai-chat-changes-command' fails.
The %s stand for the command and its output."
  :type 'string
  :group 'ai-chat)

;; Prompts and messages the user reads.  Where a %s or %d appears, the
;; docstring says what stands for it.

(defcustom ai-chat-ask-prompt
  "Ask: "
  "Prompt of `ai-chat-ask'."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-attach-prompt
  "Attach files (separate with ,)"
  "Prompt of `ai-chat-add-files'; the file offered by default follows it."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-backend-prompt
  "Chat with"
  "Prompt that asks which agent `ai-chat' talks to."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-new-conversation-prompt
  "New conversation with"
  "Prompt that asks which agent `ai-chat-new-conversation' talks to."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-resume-prompt
  "Continue a conversation with"
  "Prompt that asks which agent `ai-chat-resume' talks to."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-review-style-prompt
  "Review the agents' edits"
  "Prompt of `ai-chat-review-style'."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-shell-writes-prompt
  "Shell commands that write files"
  "Prompt of `ai-chat-shell-writes'."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-quit-question
  "End the chat with %s? "
  "Question asked before `ai-chat-quit' ends a chat.
%s stands for the name of the agent."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-restart-question
  "End the current chat with %s? "
  "Question asked before a new conversation replaces the chat.
%s stands for the name of the agent."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-kept-chat-message
  "Kept the current chat"
  "What the user is told when they keep the chat a new conversation would end."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-sent-message
  "ai-chat: sent with %s"
  "What the user is told when a message carries the file they work on.
%s stands for the file, with the lines of the region when there is one."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-review-style-message
  "Review the agents' edits: %s"
  "What the user is told after `ai-chat-review-style' sets the style.
%s stands for the style."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-shell-writes-message
  "Shell commands that write files: %s"
  "What the user is told after `ai-chat-shell-writes' sets the policy.
%s stands for the policy."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-nothing-to-ask-message
  "Nothing to ask"
  "What the user is told when they send an empty question."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-no-chat-message
  "No chat in this project"
  "What the user is told when the project has no chat."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-no-error-message
  "No error on this line"
  "What the user is told when `ai-chat-fix-error' finds no error."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-no-files-message
  "No files to attach"
  "What the user is told when `ai-chat-add-files' gets no files."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-bad-file-name-message
  "Cannot attach %s: its name has a double quote"
  "What the user is told when a file cannot be mentioned.
%s stands for the file name."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-no-compilation-message
  "No compilation output"
  "What the user is told when there is no compilation buffer to quote."
  :type 'string
  :group 'ai-chat)

(defcustom ai-chat-unknown-backend-message
  "Unknown ai-chat backend: %s"
  "What the user is told when a backend name is not defined.
%s stands for the name."
  :type 'string
  :group 'ai-chat)

;;;; Appearance

(defface ai-chat-context '((t :inherit region))
  "Face of the region the next message carries, while you are in the chat."
  :group 'ai-chat)

;;;; Constants

(defconst ai-chat--review-count-construct '(:eval (ai-chat--review-count-lighter))
  "Mode line construct of `ai-chat--review-count-lighter'.")

(defconst ai-chat--review-style-choices
  '(("batch: edits go through, review them all whenever you like" . batch)
    ("each: every edit waits for its review" . each))
  "Choices for `ai-chat-review-style'.")

(defconst ai-chat--shell-write-choices
  '(("refuse: stop them and have the agent use its editing tool" . refuse)
    ("ask: ask me in the chat each time" . ask)
    ("let through: as the agent's mode allows" . nil))
  "Choices for `ai-chat-shell-writes'.")

;;;; Backends

(defvar ai-chat-backends nil
  "Alist of (NAME . PLIST) as given to `ai-chat-define-backend'.")

(cl-defun ai-chat-define-backend (name &key label make-config environment-variable hook prepare)
  "Define the agent NAME (a symbol) that ai-chat can talk to.
LABEL is its name for people.  MAKE-CONFIG returns its `agent-shell'
configuration.  ENVIRONMENT-VARIABLE is the agent-shell variable that
holds the environment of its process; ai-chat adds what the review hook
needs.  HOOK names its adapter in ai-chat-hook.el.  PREPARE, when
given, is called with the configuration before the agent starts and
returns the configuration to use (for example to switch the hook on)."
  (setf (alist-get name ai-chat-backends)
        (list :label label :make-config make-config
              :environment-variable environment-variable
              :hook hook :prepare prepare)))

(defun ai-chat--backend (name)
  "The backend called NAME, or a user error."
  (or (alist-get name ai-chat-backends)
      (user-error ai-chat-unknown-backend-message name)))

(defun ai-chat--label (name)
  "Label of the backend NAME."
  (plist-get (ai-chat--backend name) :label))

(defun ai-chat--alist-put-in (alist keys value)
  "Copy of the nested ALIST with the entry at KEYS set to VALUE."
  (if (null keys)
      value
    (cons (cons (car keys)
                (ai-chat--alist-put-in (alist-get (car keys) alist) (cdr keys) value))
          (assq-delete-all (car keys) (copy-sequence alist)))))

(defun ai-chat--claude-prepare (config)
  "CONFIG with Claude Code told to run the review hook.
The hook goes in through the settings of this session only, so other
Claude Code sessions are left alone."
  (map-insert config :session-meta
              (ai-chat--alist-put-in (map-elt config :session-meta)
                                     '(claudeCode options extraArgs settings)
                                     (ai-chat-hook-claude-settings))))

(defun ai-chat--copilot-prepare (config)
  "CONFIG, after making sure Copilot CLI has the review hook.
Copilot CLI reads hooks from files only; the hook does nothing unless
ai-chat started Copilot."
  (ai-chat-hook-install-copilot-hook)
  config)

(ai-chat-define-backend 'claude
  :label "Claude"
  :make-config (lambda ()
                 (require 'agent-shell-anthropic)
                 (agent-shell-anthropic-make-claude-code-config))
  :environment-variable 'agent-shell-anthropic-claude-environment
  :hook 'claude
  :prepare #'ai-chat--claude-prepare)

(ai-chat-define-backend 'copilot
  :label "Copilot"
  :make-config (lambda ()
                 (require 'agent-shell-github)
                 (agent-shell-github-make-copilot-config))
  :environment-variable 'agent-shell-github-environment
  :hook 'copilot
  :prepare #'ai-chat--copilot-prepare)

(defun ai-chat--instructions ()
  "The instructions a chat started now gives its agent, or nil for none."
  (when ai-chat-system-prompt
    (string-join (delq nil (list ai-chat-system-prompt
                                 (alist-get ai-chat-hook-shell-writes
                                            ai-chat-shell-write-prompts)))
                 " ")))

(defun ai-chat--config (name)
  "Return the `agent-shell' configuration to start the backend NAME for ai-chat."
  (let* ((backend (ai-chat--backend name))
         (config (funcall (plist-get backend :make-config)))
         (make-client (map-elt config :client-maker))
         (variable (plist-get backend :environment-variable))
         (prepare (or (plist-get backend :prepare) #'identity)))
    (when-let* ((instructions (ai-chat--instructions)))
      (setq config (map-insert config :system-prompt
                               (string-join (delq nil (list (map-elt config :system-prompt)
                                                            instructions))
                                            "\n\n"))))
    (funcall prepare
             (map-insert config :client-maker
                         (lambda (buffer)
                           ;; The review hook finds this Emacs through these.
                           (cl-progv (list variable)
                               (list (append (ai-chat-hook-environment) (symbol-value variable)))
                             (funcall make-client buffer)))))))

;;;; Chats

(defvar-local ai-chat-backend nil
  "Backend of the chat in this buffer, or nil when it is not an ai-chat chat.")
(put 'ai-chat-backend 'permanent-local t)

(defvar-local ai-chat--quoted nil
  "Non-nil when the next message already quotes code ai-chat put in.
The next message then carries nothing more (see `ai-chat-attach-context').")

(defun ai-chat--project-root ()
  "Root of the current project, or `default-directory' outside one."
  (expand-file-name (if-let* ((project (project-current)))
                        (project-root project)
                      default-directory)))

(defun ai-chat--same-directory-p (a b)
  "Non-nil when A and B name the same directory, existing or not."
  (or (string= (file-name-as-directory (expand-file-name a))
               (file-name-as-directory (expand-file-name b)))
      (file-equal-p a b)))

(defun ai-chat--chats (&optional root backend)
  "Live chats, most recently used first.
Only those of the project at ROOT and of BACKEND, when given."
  (seq-filter (lambda (buffer)
                (let ((chat-backend (buffer-local-value 'ai-chat-backend buffer)))
                  (and chat-backend
                       (or (null backend) (eq chat-backend backend))
                       (or (null root)
                           (ai-chat--same-directory-p
                            (buffer-local-value 'default-directory buffer) root)))))
              (buffer-list)))

(defun ai-chat--chat (&optional backend)
  "The chat of the current project (of BACKEND when given), or nil."
  (car (ai-chat--chats (ai-chat--project-root) backend)))

(defun ai-chat--display (buffer)
  "Show the chat BUFFER and select its window."
  (select-window (display-buffer buffer ai-chat-display-action)))

(defun ai-chat--setup (buffer backend)
  "Make BUFFER the ai-chat chat of BACKEND."
  (with-current-buffer buffer
    (setq ai-chat-backend backend)
    ;; Japanese and Chinese text has no spaces: let lines break between
    ;; its characters instead of only at spaces.
    (setq-local word-wrap-by-category t)
    (add-hook 'agent-shell-outgoing-request-decorator-functions
              #'ai-chat--attach-context nil t)
    (ai-chat-context-mode 1)
    (run-hooks 'ai-chat-mode-hook))
  ;; From the first chat on, the mode line counts the changes to review.
  (unless (listp global-mode-string)
    (setq global-mode-string (list global-mode-string)))
  (unless (member ai-chat--review-count-construct global-mode-string)
    (setq global-mode-string (append global-mode-string (list ai-chat--review-count-construct)))))

(defun ai-chat--project-name (buffer)
  "Name of the project of the chat BUFFER."
  (file-name-nondirectory (directory-file-name (buffer-local-value 'default-directory buffer))))

(defun ai-chat--tell-turn-done (buffer)
  "Tell the user that the agent of the chat BUFFER answered, if out of sight.
See `ai-chat-turn-done-message'."
  (when (and ai-chat-turn-done-message (buffer-live-p buffer)
             (not (eq (window-buffer (selected-window)) buffer)))
    (message ai-chat-turn-done-message
             (ai-chat--label (buffer-local-value 'ai-chat-backend buffer))
             (ai-chat--project-name buffer))))

(defun ai-chat--watch-turns (buffer)
  "Tell the user whenever the agent of the chat BUFFER ends a turn out of sight."
  (agent-shell-subscribe-to :shell-buffer buffer :event 'turn-complete
                            :on-event (lambda (_event) (ai-chat--tell-turn-done buffer))))

(defun ai-chat--warn-if-remote (directory)
  "Warn that edits are not reviewed when DIRECTORY is remote."
  (when (file-remote-p directory)
    (display-warning 'ai-chat (format ai-chat-remote-warning directory))))

(defun ai-chat--start (backend &optional strategy)
  "Start a chat with BACKEND in the current project and return its buffer.
STRATEGY says what to do about earlier conversations, as
`agent-shell-session-strategy' does; `ai-chat-session-strategy' by default."
  (let ((buffer (ai-chat--start-agent-shell
                 (ai-chat--project-root) (ai-chat--config backend)
                 (or strategy ai-chat-session-strategy))))
    (ai-chat--setup buffer backend)
    (ai-chat--watch-turns buffer)
    buffer))

(defun ai-chat--start-agent-shell (directory config strategy)
  "Start `agent-shell' with CONFIG in DIRECTORY and STRATEGY; return its buffer.
It starts from a temporary buffer: a chat keeps its own local value of
`agent-shell-session-strategy', so binding it from within a chat would
not reach the new one."
  (ai-chat--warn-if-remote directory)
  (with-temp-buffer
    (let ((default-directory directory)
          (agent-shell-display-action ai-chat-display-action)
          (agent-shell-session-strategy strategy))
      (agent-shell-start :config config))))

(defun ai-chat--read-backend (prompt)
  "Read a backend name with PROMPT, offering the last one used first."
  (let* ((names (mapcar #'car ai-chat-backends))
         (last (buffer-local-value 'ai-chat-backend (or (ai-chat--chat) (current-buffer))))
         (default (or last ai-chat-default-backend)))
    (intern (completing-read (format-prompt prompt (ai-chat--label default))
                             (mapcar #'symbol-name names) nil t nil nil
                             (symbol-name default)))))

;;;###autoload
(defun ai-chat (backend)
  "Show the chat of the current project with BACKEND, starting it if needed.
Interactively, ask which agent to use."
  (interactive (list (ai-chat--read-backend ai-chat-backend-prompt)))
  (ai-chat--display (or (ai-chat--chat backend) (ai-chat--start backend))))

;;;; Conversations

(defun ai-chat--restart (backend strategy)
  "Start the chat of the current project with BACKEND again, per STRATEGY.
The chat it has now, if any, ends once the new one has started, after
asking first; if starting fails or is cancelled, it stays."
  (let ((chat (ai-chat--chat backend)))
    (when (and chat (not (yes-or-no-p (format ai-chat-restart-question
                                              (ai-chat--label backend)))))
      (user-error "%s" ai-chat-kept-chat-message))
    (let ((new (ai-chat--start backend strategy)))
      (when (and chat (buffer-live-p chat) (not (eq chat new)))
        (kill-buffer chat))
      (ai-chat--display new))))

;;;###autoload
(defun ai-chat-new-conversation (backend)
  "Start a new conversation with BACKEND in the current project.
The project's chat with BACKEND, if any, ends first."
  (interactive (list (ai-chat--read-backend ai-chat-new-conversation-prompt)))
  (ai-chat--restart backend 'new))

;;;###autoload
(defun ai-chat-resume (backend)
  "Continue an earlier conversation with BACKEND in the current project.
The agent lists its conversations of the project to choose from (or to
start a new one).  The project's chat with BACKEND, if any, ends first."
  (interactive (list (ai-chat--read-backend ai-chat-resume-prompt)))
  (ai-chat--restart backend 'prompt))

;;;###autoload
(defun ai-chat-toggle ()
  "Hide the chat when it is shown; otherwise show the project's chat.
With no chat in the project yet, start one with `ai-chat-default-backend'."
  (interactive)
  (if-let* ((window (seq-find (lambda (window)
                                (buffer-local-value 'ai-chat-backend (window-buffer window)))
                              (window-list))))
      (if (one-window-p) (bury-buffer) (delete-window window))
    (ai-chat (or (buffer-local-value 'ai-chat-backend (or (ai-chat--chat) (current-buffer)))
                 ai-chat-default-backend))))

(defun ai-chat--current-chat ()
  "The chat to talk to from here: this buffer if it is one, else the project's."
  (cond (ai-chat-backend (current-buffer))
        ((ai-chat--chat))
        (t (ai-chat--start ai-chat-default-backend))))

;;;; Talking

(defun ai-chat--send (text &optional submit quoted)
  "Put TEXT into the chat of the current project; send it when SUBMIT.
QUOTED non-nil means TEXT already quotes the code, so the message
carries nothing more."
  (let ((chat (ai-chat--current-chat)))
    (when-let* ((problem (ai-chat-hook-server-problem)))
      (display-warning 'ai-chat (substitute-command-keys problem)))
    (with-current-buffer chat
      (setq ai-chat--quoted quoted))
    (agent-shell-insert :text text :submit submit :shell-buffer chat)
    (ai-chat--display chat)))

;;;; Attaching the file you work on

(defun ai-chat--work-window ()
  "The window of the file you work on: the last used one that is not a chat."
  (seq-find (lambda (window)
              (let ((buffer (window-buffer window)))
                (not (or (buffer-local-value 'ai-chat-backend buffer)
                         (minibufferp buffer)))))
            (sort (window-list nil 'never)
                  (lambda (a b) (> (window-use-time a) (window-use-time b))))))

(defun ai-chat--review-window (force)
  "The window a review is shown in when its file is not shown yet, or nil.
It is the work window, never a chat, and only while you are in a chat
\(so that an agent's edit never changes what you are looking at while
you work), or when FORCE.  See `ai-chat-diff-window-function'."
  (when (or force (buffer-local-value 'ai-chat-backend (window-buffer)))
    (ai-chat--work-window)))

(defun ai-chat--review-count-lighter ()
  "Return the mode line text that counts the edits waiting for review."
  (let ((count (ai-chat-hook-unreviewed-count)))
    (if (zerop count) "" (format ai-chat-review-count-format count))))

(defun ai-chat--window-region (window)
  "The active region (BEG . END) of WINDOW's buffer, or nil."
  (with-current-buffer (window-buffer window)
    (let ((point (window-point window))
          (mark (mark t)))
      (and mark-active mark (/= point mark)
           (cons (min point mark) (max point mark))))))

(defun ai-chat--region-lines (beg end)
  "The first and last line, as (FIRST . LAST), of the text from BEG to END.
A region that ends at the start of a line does not reach that line."
  (cons (line-number-at-pos beg) (line-number-at-pos (max beg (1- end)))))

(defun ai-chat--work-target ()
  "What the next message carries, as a plist, or nil when nothing.
Keys: :window, :region (BEG . END, or nil for just the file name),
:file (as `ai-chat--file-reference' names it) and :lines (FIRST . LAST)."
  (when-let* ((window (ai-chat--work-window)))
    (let ((region (ai-chat--window-region window)))
      (with-current-buffer (window-buffer window)
        (when (or region (and ai-chat-current-file-format buffer-file-name))
          (list :window window :region region :file (ai-chat--file-reference)
                :lines (and region (ai-chat--region-lines (car region) (cdr region)))))))))

(defun ai-chat--describe-target (target)
  "Short name of TARGET, as from `ai-chat--work-target': FILE or FILE:FIRST-LAST."
  (if-let* ((lines (plist-get target :lines)))
      (format "%s:%d-%d" (plist-get target :file) (car lines) (cdr lines))
    (plist-get target :file)))

(defun ai-chat--work-context ()
  "What a message carries about the file you work on, or nil.
Return (TEXT . DESCRIPTION).  A region it quotes is deactivated."
  (when-let* ((target (ai-chat--work-target)))
    (let ((region (plist-get target :region))
          (file (plist-get target :file)))
      (with-current-buffer (window-buffer (plist-get target :window))
        (cons (if region
                  (prog1 (ai-chat--quote-region (car region) (cdr region) file)
                    (deactivate-mark))
                (format ai-chat-current-file-format file))
              (ai-chat--describe-target target))))))

;;;; Showing what the next message carries

(defvar ai-chat--context-overlay nil
  "Overlay on the region the next message carries, while the chat is selected.")

(defun ai-chat--pending-target ()
  "What the next message from the selected chat carries, or nil."
  (when (and ai-chat-attach-context ai-chat-backend (not ai-chat--quoted))
    (ai-chat--work-target)))

(defun ai-chat--context-lighter ()
  "Mode line text of the chat: what the next message carries."
  (if-let* ((target (ai-chat--pending-target)))
      (format ai-chat-context-lighter-format (ai-chat--describe-target target))
    ""))

(defun ai-chat--update-context-highlight (&rest _)
  "Keep the region the next message carries highlighted while in the chat.
Emacs does not show the region of a window that is not selected."
  (let* ((window (selected-window))
         (target (with-current-buffer (window-buffer window) (ai-chat--pending-target)))
         (region (plist-get target :region)))
    (if (not region)
        (when ai-chat--context-overlay (delete-overlay ai-chat--context-overlay))
      (let ((work (plist-get target :window)))
        (unless ai-chat--context-overlay
          (setq ai-chat--context-overlay (make-overlay 1 1))
          (overlay-put ai-chat--context-overlay 'face 'ai-chat-context)
          (overlay-put ai-chat--context-overlay 'priority 100))
        (move-overlay ai-chat--context-overlay (car region) (cdr region) (window-buffer work))
        (overlay-put ai-chat--context-overlay 'window work)))))

(defun ai-chat--context-release ()
  "Let go of what the context mode of this buffer shares with the others.
The highlight goes, and so do the global hooks that keep it up to date
when no other buffer has the mode."
  (when ai-chat--context-overlay (delete-overlay ai-chat--context-overlay))
  (unless (seq-some (lambda (buffer)
                      (and (not (eq buffer (current-buffer)))
                           (buffer-local-value 'ai-chat-context-mode buffer)))
                    (buffer-list))
    (remove-hook 'post-command-hook #'ai-chat--update-context-highlight)
    (remove-hook 'window-selection-change-functions #'ai-chat--update-context-highlight)))

(define-minor-mode ai-chat-context-mode
  "Show in a chat what its next message carries about the file you work on.
The mode line names it, and the region it quotes stays highlighted."
  :lighter (:eval (ai-chat--context-lighter))
  (if ai-chat-context-mode
      (progn
        (add-hook 'post-command-hook #'ai-chat--update-context-highlight)
        (add-hook 'window-selection-change-functions #'ai-chat--update-context-highlight)
        (add-hook 'kill-buffer-hook #'ai-chat--context-release nil t))
    (remove-hook 'kill-buffer-hook #'ai-chat--context-release t)
    (ai-chat--context-release)))

(defun ai-chat--attach-context (args)
  "Add what the agent should know to the prompt request in ARGS.
That is what the user left out of the agent's changes to this
project's files (see `ai-chat-hook-take-notes') and the file you work
on (see `ai-chat-attach-context').  The chat shows neither.
For `agent-shell-outgoing-request-decorator-functions'."
  (let ((request (map-elt args :acp-request)))
    (if (not (equal (map-elt request :method) "session/prompt"))
        request
      (let ((texts (append (ai-chat--review-notes) (ai-chat--context-texts))))
        (if (null texts)
            request
          (let ((params (map-elt request :params)))
            (map-insert request :params
                        (map-insert params 'prompt
                                    (vconcat (mapcar (lambda (text) `((type . "text") (text . ,text)))
                                                     texts)
                                             (map-elt params 'prompt))))))))))

(defun ai-chat--review-notes ()
  "Notes for this chat's agent about its reviewed edits in its directory."
  (ai-chat-hook-take-notes ai-chat-backend default-directory))

(defun ai-chat--context-texts ()
  "The text about the file you work on to send with the next message, as a list.
Nothing right after a quote (`ai-chat-send-region', `ai-chat-fix-error')."
  (cond ((not ai-chat-attach-context) nil)
        (ai-chat--quoted (setq ai-chat--quoted nil) nil)
        ((when-let* ((context (ai-chat--work-context)))
           (message ai-chat-sent-message (cdr context))
           (list (car context))))))

(defun ai-chat--file-reference ()
  "How to refer to the current file in a message."
  (if buffer-file-name
      (file-relative-name buffer-file-name (ai-chat--project-root))
    (buffer-name)))

(defun ai-chat--quote-region (beg end &optional file)
  "Quote the text from BEG to END of this buffer by `ai-chat-region-format'.
FILE names the buffer's file; by default, `ai-chat--file-reference' does."
  (let ((lines (ai-chat--region-lines beg end)))
    (format ai-chat-region-format (or file (ai-chat--file-reference))
            (car lines) (cdr lines) (ai-chat--code-block beg end))))

(defun ai-chat--code-block (beg end)
  "The text between BEG and END as a fenced code block in its language."
  (concat (ai-chat--fenced (string-trim-right (buffer-substring-no-properties beg end))
                           (replace-regexp-in-string "\\(-ts\\)?-mode\\'" ""
                                                     (symbol-name major-mode)))
          "\n"))

;;;###autoload
(defun ai-chat-send-region (beg end)
  "Quote the region from BEG to END in the chat, ready for a question."
  (interactive "r")
  (let ((quote (ai-chat--quote-region beg end)))
    (deactivate-mark)
    (ai-chat--send quote nil t)))

(defun ai-chat--errors-at-point ()
  "Messages of the errors on the current line (Flymake and Flycheck)."
  (append
   (when (bound-and-true-p flymake-mode)
     (mapcar #'flymake-diagnostic-text
             (flymake-diagnostics (line-beginning-position) (line-end-position))))
   (when (bound-and-true-p flycheck-mode)
     (mapcar #'flycheck-error-message (flycheck-overlay-errors-at (point))))))

;;;###autoload
(defun ai-chat-fix-error ()
  "Ask the chat to fix the error on the current line."
  (interactive)
  (let ((errors (or (ai-chat--errors-at-point) (user-error "%s" ai-chat-no-error-message))))
    (ai-chat--send (format ai-chat-fix-error-format
                           (ai-chat--file-reference) (line-number-at-pos)
                           (mapconcat (lambda (error) (concat "- " error)) errors "\n")
                           (ai-chat--code-block (line-beginning-position) (line-end-position)))
                   t t)))

;;;; Attaching files and command output

(defun ai-chat--mention (file)
  "How the chat names FILE so that its contents go to the agent with the message.
That is an @ mention, which `agent-shell' sends as the file's contents.
A name with a double quote cannot be written as one: signal a user error."
  (let ((name (file-relative-name file (ai-chat--project-root))))
    (cond ((string-search "\"" name)
           (user-error ai-chat-bad-file-name-message name))
          ((string-match-p "[[:space:]]" name) (format "@\"%s\"" name))
          (t (concat "@" name)))))

(defun ai-chat--files-to-attach ()
  "Return the files to attach from here.
In Dired, those marked (or in the region); else files read from the
minibuffer, the current one offered first."
  (or (and (derived-mode-p 'dired-mode)
           (if (use-region-p)
               (save-excursion
                 (let ((end (region-end)) files)
                   (goto-char (region-beginning))
                   (while (< (point) end)
                     (when-let* ((file (dired-get-filename nil t)))
                       (push file files))
                     (forward-line 1))
                   (nreverse files)))
             (dired-get-marked-files)))
      (let* ((root (ai-chat--project-root))
             (default (and buffer-file-name (file-relative-name buffer-file-name root)))
             (files (completing-read-multiple
                     (format-prompt ai-chat-attach-prompt default)
                     (when-let* ((project (project-current)))
                       (mapcar (lambda (file) (file-relative-name file root))
                               (project-files project)))
                     nil nil nil nil default)))
        (mapcar (lambda (file) (expand-file-name file root)) files))))

;;;###autoload
(defun ai-chat-add-files (files)
  "Attach FILES to the message being written in the chat.
Their contents go to the agent with it.  Interactively, the files marked
in Dired, or files read from the minibuffer (several, separated with
commas)."
  (interactive (list (ai-chat--files-to-attach)))
  (unless files (user-error "%s" ai-chat-no-files-message))
  (let ((mentions (mapconcat #'ai-chat--mention files " ")))
    (deactivate-mark)
    (ai-chat--send (concat mentions " ") nil t)))

(defun ai-chat--compilation-buffer ()
  "The compilation buffer to quote: this one if it is one, else the last used."
  (or (and (derived-mode-p 'compilation-mode) (current-buffer))
      (seq-find (lambda (buffer)
                  (with-current-buffer buffer (derived-mode-p 'compilation-mode)))
                (buffer-list))
      (user-error "%s" ai-chat-no-compilation-message)))

(defun ai-chat--last-lines (text count)
  "The last COUNT lines of TEXT, saying how many were left out before them.
See `ai-chat-compilation-omitted-format'."
  (let ((lines (split-string (string-trim-right text) "\n")))
    (if (<= (length lines) count)
        (string-join lines "\n")
      (concat (format ai-chat-compilation-omitted-format (- (length lines) count))
              (string-join (last lines count) "\n")))))

(defun ai-chat--fenced (text &optional language)
  "TEXT as a Markdown code block in LANGUAGE, whose fence no line of TEXT can end."
  (let ((fence "```"))
    ;; A fence closes on a line of at least as many backticks after
    ;; up to three spaces (CommonMark).
    (while (string-match-p (concat "^ \\{0,3\\}" (regexp-quote fence)) text)
      (setq fence (concat fence "`")))
    (format "%s%s\n%s\n%s" fence (or language "") text fence)))

(defun ai-chat--first-lines (text count)
  "The first COUNT lines of TEXT, saying how many were left out after them.
See `ai-chat-changes-omitted-format'."
  (let ((lines (split-string (string-trim-right text) "\n")))
    (if (<= (length lines) count)
        (string-join lines "\n")
      (concat (string-join (seq-take lines count) "\n")
              (format ai-chat-changes-omitted-format (- (length lines) count))))))

(defun ai-chat--changes ()
  "The output of `ai-chat-changes-command' in the project root.
Signal a user error when it fails or prints nothing."
  (let ((default-directory (ai-chat--project-root)))
    (with-temp-buffer
      (let ((status (apply #'process-file (car ai-chat-changes-command) nil t nil
                           (cdr ai-chat-changes-command)))
            (output (buffer-string)))
        (cond ((not (eql status 0))
               (user-error ai-chat-changes-failed-message
                           (string-join ai-chat-changes-command " ") (string-trim output)))
              ((string-blank-p output)
               (user-error "%s" ai-chat-no-changes-message))
              (t output))))))

;;;###autoload
(defun ai-chat-send-changes ()
  "Quote in the chat what the project has not committed yet.
They are the output of `ai-chat-changes-command' (by default the git
diff from the last commit), at most `ai-chat-changes-max-lines' lines,
the first ones.  Nothing is sent: ask for a review or a commit message
after them."
  (interactive)
  (ai-chat--send (format ai-chat-changes-format
                         (file-name-nondirectory (directory-file-name (ai-chat--project-root)))
                         (ai-chat--fenced (ai-chat--first-lines (ai-chat--changes) ai-chat-changes-max-lines)
                                          "diff"))
                 nil t))

;;;###autoload
(defun ai-chat-send-compilation (buffer)
  "Quote the output in the compilation BUFFER in the chat, ready for a question.
Interactively, this buffer if it shows compilation output (also grep,
tests and the like), else the last one used.  At most
`ai-chat-compilation-max-lines' lines, the last ones, are quoted."
  (interactive (list (ai-chat--compilation-buffer)))
  (let ((command (or (buffer-local-value 'compilation-arguments buffer) '("compilation"))))
    (ai-chat--send (format ai-chat-compilation-format
                           (car command) (buffer-name buffer)
                           (ai-chat--fenced
                            (ai-chat--last-lines (with-current-buffer buffer
                                                   (buffer-substring-no-properties (point-min) (point-max)))
                                                 ai-chat-compilation-max-lines)))
                   nil t)))

;;;###autoload
(defun ai-chat-ask (question)
  "Send QUESTION to the chat of the current project."
  (interactive (list (read-string ai-chat-ask-prompt)))
  (when (string-blank-p question)
    (user-error "%s" ai-chat-nothing-to-ask-message))
  (ai-chat--send question t))

;;;###autoload
(defun ai-chat-switch-to-chat ()
  "Go to the chat of the current project."
  (interactive)
  (ai-chat--display (or (ai-chat--chat) (user-error "%s" ai-chat-no-chat-message))))

;;;###autoload
(defun ai-chat-quit ()
  "End the chat of the current project."
  (interactive)
  (let ((chat (or (if ai-chat-backend (current-buffer) (ai-chat--chat))
                  (user-error "%s" ai-chat-no-chat-message))))
    (when (yes-or-no-p (format ai-chat-quit-question
                               (ai-chat--label (buffer-local-value 'ai-chat-backend chat))))
      (kill-buffer chat))))

(defun ai-chat--read-choice (prompt choices current)
  "Read one of CHOICES, an alist of (LABEL . VALUE), with PROMPT.
The value CURRENT is the default, which an empty answer keeps."
  (let ((default (car (rassq current choices))))
    (cdr (assoc (completing-read (format-prompt prompt default) choices nil t nil nil default)
                choices))))

;;;###autoload
(defun ai-chat-review-style (style)
  "Set when the agents' file edits are reviewed to STYLE.
See `ai-chat-hook-review-style'.  Interactively, choose batch or each."
  (interactive (list (ai-chat--read-choice ai-chat-review-style-prompt
                                            ai-chat--review-style-choices
                                            ai-chat-hook-review-style)))
  (setq ai-chat-hook-review-style style)
  (message ai-chat-review-style-message (car (rassq style ai-chat--review-style-choices))))

;;;###autoload
(defun ai-chat-review-changes (&optional list)
  "Show the next change of an agent that waits for your review.
That is the next undecided hunk after point, else the first in the
next file under review, else the first here.  Changes left for later
\(by killing or reverting their buffer) come up again too.  With LIST
\(\[universal-argument]), list the files to review instead, as
`ai-chat-review-list' does."
  (interactive "P")
  (if list
      (ai-chat-review-list)
    (ai-chat-hook-show-waiting)
    (ai-chat-diff-goto-next-change)))

;;;###autoload
(defun ai-chat-shell-writes (policy)
  "Set what happens to shell commands that write files to POLICY.
See `ai-chat-hook-shell-writes'.  Interactively, choose among refuse,
ask and let through.  The instructions of a chat already started stay
as they were (see `ai-chat-shell-write-prompts')."
  (interactive (list (ai-chat--read-choice ai-chat-shell-writes-prompt
                                            ai-chat--shell-write-choices
                                            ai-chat-hook-shell-writes)))
  (setq ai-chat-hook-shell-writes policy)
  (message ai-chat-shell-writes-message
           (car (rassq policy ai-chat--shell-write-choices))))

;; A function of the user's own is kept.
(unless ai-chat-diff-window-function
  (setq ai-chat-diff-window-function #'ai-chat--review-window))

;;;###autoload
(defvar ai-chat-command-map
  (let ((map (make-sparse-keymap)))
    ;; Each command also has a control key, which works while an input
    ;; method is on.
    (pcase-dolist (`(,key . ,command)
                   '(("c" . ai-chat) ("a" . ai-chat) ("t" . ai-chat-toggle)
                     ("r" . ai-chat-send-region) ("e" . ai-chat-fix-error)
                     ("s" . ai-chat-ask) ("b" . ai-chat-switch-to-chat)
                     ("q" . ai-chat-quit) ("w" . ai-chat-shell-writes)
                     ("v" . ai-chat-review-changes) ("n" . ai-chat-new-conversation)
                     ("p" . ai-chat-resume) ("f" . ai-chat-add-files)
                     ("o" . ai-chat-send-compilation) ("d" . ai-chat-send-changes)
                     ("l" . ai-chat-review-list)))
      (define-key map key command)
      (define-key map (kbd (concat "C-" key)) command))
    map)
  "Keymap of ai-chat commands, to bind to a prefix key.")
;;;###autoload
(fset 'ai-chat-command-map ai-chat-command-map)

(provide 'ai-chat)
;;; ai-chat.el ends here
