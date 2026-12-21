;;; ai-chat-hook-shell.el --- Spot shell commands that write files -*- lexical-binding: t; -*-

;; Copyright (C) 2026 nyukke415

;; Author: nyukke415
;; Version: 0.1.0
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

;; A shell command can change a file without the review the file editing
;; tools get.  This file tells such commands from harmless ones (a
;; redirection into a file, `sed -i', `tee', ...) and says what to do
;; about them: refuse, ask, or let them through
;; (`ai-chat-hook-shell-writes').

;;; Code:

(require 'subr-x)
(require 'seq)

(defcustom ai-chat-hook-shell-writes 'refuse
  "What to do with a shell command that writes files.
Such a command changes a file without a review.
  `refuse': stop it and tell the agent to use its file editing tool,
           so the change comes up for review (the default);
  `ask':    ask the user in the chat, as a permission prompt;
  nil:      let the agent's own mode and permissions decide.
See `ai-chat-hook-file-writing-command-p'.  `ai-chat-shell-writes'
switches it."
  :type '(choice (const :tag "Refuse" refuse) (const :tag "Ask" ask)
                 (const :tag "Let through" nil))
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-shell-ask-reason
  "This shell command writes files, so the change will not be reviewed in \
the editor."
  "What the user is told when asked about a shell command that writes files."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-shell-write-reason
  "Do not change files with shell commands: the user reviews every file \
change in the editor. Use your file editing tool (Edit, Write or \
apply_patch) for this change instead."
  "What the agent is told when a shell command that writes files is stopped."
  :type 'string
  :group 'ai-chat-hook)

;;;; Shell commands that write files

(defcustom ai-chat-hook-file-writing-patterns
  '("\\_<sed\\_>[^|;&\n]*[ \t]-[a-zA-Z]*i"        ; sed -i, sed -ni, sed -i.bak
    "\\_<perl\\_>[^|;&\n]*[ \t]-[a-zA-Z]*i"       ; perl -i, perl -pi
    "\\_<tee\\_>"
    "\\_<\\(truncate\\|install\\)\\_>"
    "\\bopen([^)]*,[ \t]*['\"][wax]")             ; open(path, 'w') in a script
  "Regexps for shell commands that write files (besides redirections).
See `ai-chat-hook-file-writing-command-p'."
  :type '(repeat regexp)
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-harmless-write-targets
  (list "/dev/" "/tmp/" (file-name-as-directory temporary-file-directory))
  "Where a redirection may write without a review: these and anything under them."
  :type '(repeat string)
  :group 'ai-chat-hook)

(defun ai-chat-hook--harmless-target-p (target)
  "Non-nil when writing to TARGET needs no review."
  (seq-some (lambda (prefix)
              (or (string= target (directory-file-name prefix))
                  (string-prefix-p prefix target)))
            ai-chat-hook-harmless-write-targets))

(defun ai-chat-hook--redirect-targets (command)
  "Files COMMAND redirects output into (> FILE, >> FILE, &> FILE)."
  (let ((start 0) targets)
    ;; A digit or & right before > redirects a stream: 2>&1 writes no file.
    (while (string-match "\\(?:^\\|[^>&0-9]\\|[ \t][0-9]\\|&\\)>>?[ \t]*\\([^ \t&>|;()]+\\)" command start)
      ;; Take both before `string-trim', which changes the match data.
      (let ((target (match-string 1 command)))
        (setq start (match-end 0))
        (unless (string-prefix-p "&" target)
          (push (string-trim target "['\"]" "['\"]") targets))))
    (nreverse targets)))

(defun ai-chat-hook-file-writing-command-p (command)
  "Non-nil when the shell COMMAND seems to write a file.
That is a redirection into a file, or a command that
`ai-chat-hook-file-writing-patterns' names.  Quoted text is not told
apart, so a `>' inside a string counts too."
  (or (seq-remove #'ai-chat-hook--harmless-target-p (ai-chat-hook--redirect-targets command))
      (seq-some (lambda (re) (string-match-p re command))
                ai-chat-hook-file-writing-patterns)))

(defun ai-chat-hook-shell-refusal (adapter input)
  "Return the hook output for the shell tool call INPUT when it writes files.
ADAPTER is that of the agent.  Return nil for any other call.  The
output refuses or asks, as `ai-chat-hook-shell-writes' says."
  (when-let* ((policy ai-chat-hook-shell-writes)
              (shell (plist-get adapter :shell-command))
              (command (funcall shell input))
              ((stringp command))
              ((ai-chat-hook-file-writing-command-p command)))
    (pcase policy
      ('ask (funcall (plist-get adapter :ask) ai-chat-hook-shell-ask-reason))
      (_ (funcall (plist-get adapter :deny) nil ai-chat-hook-shell-write-reason)))))

(provide 'ai-chat-hook-shell)
;;; ai-chat-hook-shell.el ends here
