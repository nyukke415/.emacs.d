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
;; (`ai-chat-hook-shell-writes').  It also keeps track of the commands
;; under way, so that ai-chat-hook.el can tell which open files one
;; deleted.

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

(defun ai-chat-hook-shell-command (adapter input)
  "The command line of the tool call INPUT of ADAPTER's agent, or nil.
It is nil for a call that is not a shell command."
  (when-let* ((shell (plist-get adapter :shell-command))
              (command (funcall shell input))
              ((stringp command)))
    command))

(defun ai-chat-hook-shell-verdict (adapter input)
  "What becomes of the shell tool call INPUT of ADAPTER's agent.
It is `run', or `ask' or `refuse' for a command that writes files, as
`ai-chat-hook-shell-writes' says; nil for a call that is no shell command."
  (when-let* ((command (ai-chat-hook-shell-command adapter input)))
    (cond ((not (and ai-chat-hook-shell-writes
                     (ai-chat-hook-file-writing-command-p command)))
           'run)
          ((eq ai-chat-hook-shell-writes 'ask) 'ask)
          (t 'refuse))))

(defun ai-chat-hook-shell-refusal (adapter input)
  "Return the hook output that stops the shell tool call INPUT, or nil.
ADAPTER is that of the agent.  The output refuses the call or has the
user asked, as `ai-chat-hook-shell-verdict' says."
  (pcase (ai-chat-hook-shell-verdict adapter input)
    ('ask (funcall (plist-get adapter :ask) ai-chat-hook-shell-ask-reason))
    ('refuse (funcall (plist-get adapter :deny) nil ai-chat-hook-shell-write-reason))))

;;;; Shell calls under way

;; Which files a command deletes is known only by comparing: the files
;; open in buffers are noted as it begins and looked at once it is done.

(defcustom ai-chat-hook-no-text-modes '(archive-mode tar-mode hexl-mode)
  "Major modes whose buffers do not hold the text of their file.
A file shown in one is not reviewed when a shell command deletes it."
  :type '(repeat function)
  :group 'ai-chat-hook)

(defconst ai-chat-hook--shell-call-lifetime (* 24 60 60)
  "Seconds after which a shell call never said to be done is forgotten.
That is one the user interrupted or did not allow.")

(defvar ai-chat-hook--shell-calls nil
  "Shell calls that began and are not known to be done, newest first.
Each is a plist: :agent (an adapter name), :id (the tool call id, or
nil), :command, :time (when it began) and :files (what
`ai-chat-hook--open-files' returned then).")

(defun ai-chat-hook--holds-file-p (buffer)
  "Non-nil when the text of BUFFER is that of a local file as it is on disk."
  (when-let* ((file (buffer-file-name buffer)))
    (and (not (file-remote-p file))
         (not (buffer-modified-p buffer))
         ;; Bytes (an image, a PDF) have no lines to review.
         (buffer-local-value 'enable-multibyte-characters buffer)
         (not (with-current-buffer buffer (apply #'derived-mode-p ai-chat-hook-no-text-modes)))
         (file-exists-p file)
         (verify-visited-file-modtime buffer))))

(defun ai-chat-hook--open-files ()
  "The files open in buffers, as a list of (BUFFER . FILE-MODES)."
  (mapcar (lambda (buffer) (cons buffer (file-modes (buffer-file-name buffer))))
          (seq-filter #'ai-chat-hook--holds-file-p (buffer-list))))

(defun ai-chat-hook-shell-call-began (adapter input)
  "Note the open files as the tool call INPUT of ADAPTER's agent begins.
Only for a shell command that runs, or may once the user allows it."
  (when (memq (ai-chat-hook-shell-verdict adapter input) '(run ask))
    (push (list :agent (plist-get adapter :name)
                :id (funcall (plist-get adapter :call-id) input)
                :command (ai-chat-hook-shell-command adapter input)
                :time (float-time)
                :files (ai-chat-hook--open-files))
          ai-chat-hook--shell-calls)))

(defun ai-chat-hook--find-shell-call (agent id command)
  "Find the shell call of AGENT under way with ID, or with COMMAND if ID is nil."
  (seq-find (lambda (call)
              (and (eq (plist-get call :agent) agent)
                   (equal (plist-get call :id) id)
                   (or id (equal (plist-get call :command) command))))
            ai-chat-hook--shell-calls))

(defun ai-chat-hook--forget-shell-call (call)
  "Forget CALL, along with any too old to be under way still."
  (let ((oldest (- (float-time) ai-chat-hook--shell-call-lifetime)))
    (setq ai-chat-hook--shell-calls
          (seq-remove (lambda (other) (or (eq other call) (< (plist-get other :time) oldest)))
                      ai-chat-hook--shell-calls))))

(defun ai-chat-hook-shell-call-ended (adapter input)
  "Return the noted shell call that ended, and forget it.
INPUT is the hook input of ADAPTER's agent after the call.  Return nil
for a call that was not noted."
  (when-let* ((command (ai-chat-hook-shell-command adapter input))
              (call (ai-chat-hook--find-shell-call
                     (plist-get adapter :name)
                     (funcall (plist-get adapter :call-id) input) command)))
    (ai-chat-hook--forget-shell-call call)
    call))

(provide 'ai-chat-hook-shell)
;;; ai-chat-hook-shell.el ends here
