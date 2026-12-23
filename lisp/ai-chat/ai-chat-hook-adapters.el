;;; ai-chat-hook-adapters.el --- How each agent's hooks are read and answered -*- lexical-binding: t; -*-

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

;; Each agent spells its hook input and output its own way.  An adapter
;; (`ai-chat-hook-define-adapter') reads one agent's tool call into the
;; file and the text it proposes, and writes the answer the agent
;; expects.  This file defines the adapters for Claude Code (`claude')
;; and Copilot CLI (`copilot'), the apply_patch format Copilot CLI uses,
;; and the hook settings that make each agent run bin/ai-chat-hook.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'map)
(require 'seq)

;;;; Options

(defconst ai-chat-hook--directory
  (file-name-directory (or load-file-name buffer-file-name))
  "Directory of this file.")

(defconst ai-chat-hook--claude-edit-tools '("Edit" "Write" "MultiEdit")
  "Names of the Claude Code tools that edit a file.")

(defconst ai-chat-hook--copilot-edit-tools '("edit" "str_replace" "create" "write")
  "Names of the Copilot CLI tools that edit a file with path arguments.
File edits made with `apply_patch' are told apart by their patch text.")

(defcustom ai-chat-hook-script
  (expand-file-name "bin/ai-chat-hook" ai-chat-hook--directory)
  "Program the agents run as their pre-tool-use hook."
  :type 'file
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-timeout (* 24 60 60)
  "Seconds an agent waits for a review before it gives up.
Copilot CLI runs the tool anyway when a hook times out, so keep this long."
  :type 'natnum
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-rejection-reason "The user rejected this change in Emacs."
  "What the agent is told when the user rejects a change."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-copilot-file
  (expand-file-name "hooks/ai-chat.json"
                    (or (getenv "COPILOT_HOME") (expand-file-name "~/.copilot")))
  "Copilot CLI hook file that runs the review hook.
Copilot CLI reads every hook file in this directory.  The hook does
nothing unless ai-chat started Copilot."
  :type 'file
  :group 'ai-chat-hook)

;;;; Adapters

(defvar ai-chat-hook--adapters nil
  "Alist of (NAME . PLIST) as given to `ai-chat-hook-define-adapter'.")

(cl-defun ai-chat-hook-define-adapter (name &key read files allow deny ask call-id note
                                           shell-command)
  "Define how to talk to the hooks of the agent NAME (a symbol).
Before a tool call: READ is called with the hook input (an alist) and
returns a plist (:file FILE :proposed TEXT ...) for a file edit to
review, or nil to let the agent go on as usual.  ALLOW is called with
that plist and the accepted text, DENY with the plist; each returns the
hook output (an alist to encode as JSON).  ALLOW with nil for both lets
the call go through as it is.  FILES returns the files a tool call
edits (creates, deletes, moves), from the hook input before or after
the call; nil for other tools.
DENY may get a second argument, the reason to give the agent.  ASK
is called with a reason and returns the output that has the agent ask
the user.
After a tool call: CALL-ID returns the id of the call from the hook
input, and NOTE returns the hook output that adds a text to what the
agent sees of the call's result.
SHELL-COMMAND returns the command line of a shell tool call, or nil."
  (setf (alist-get name ai-chat-hook--adapters)
        (list :name name :read read :files files :allow allow :deny deny :ask ask
              :call-id call-id :note note :shell-command shell-command)))

(defun ai-chat-hook-adapter (name)
  "The adapter called NAME, or an error."
  (or (alist-get name ai-chat-hook--adapters)
      (error "No ai-chat hook adapter for %s" name)))

;;;; Shared helpers

(defun ai-chat-hook-file-text (file &optional coding)
  "Current text of FILE, or the empty string when it does not exist.
It is decoded as CODING, or as Emacs detects (as when visiting FILE)."
  (if (file-exists-p file)
      (with-temp-buffer
        (let ((coding-system-for-read coding))
          (insert-file-contents file))
        (buffer-string))
    ""))

(defun ai-chat-hook-replace-text (text old new &optional all)
  "TEXT with OLD replaced by NEW (every OLD when ALL).
Return nil when OLD is not found, or is found more than once and ALL is
nil.  Occurrences are counted without overlapping, as the agents do."
  (let ((start (string-search old text)))
    (cond ((or (null start) (string-empty-p old)) nil)
          (all (string-replace old new text))
          ((string-search old text (+ start (length old))) nil)
          (t (concat (substring text 0 start) new (substring text (+ start (length old))))))))

;;;; Claude Code

;; Hook input: tool_name and tool_input.  Edit has file_path, old_string,
;; new_string and replace_all; Write has file_path and content; MultiEdit
;; has file_path and a list of edits.  The answer allows the call with an
;; updatedInput that turns the original text into the accepted one.

(defun ai-chat-hook--replace-all-p (edit)
  "Non-nil when EDIT, a tool argument alist, asks to replace every occurrence."
  (eq (map-elt edit 'replace_all) t))

(defun ai-chat-hook--claude-read (input)
  "Read the Claude Code hook INPUT into a change to review."
  (let* ((tool (map-elt input 'tool_name))
         (args (map-elt input 'tool_input))
         (file (car (ai-chat-hook--claude-files input)))
         (original (and file (ai-chat-hook-file-text file)))
         (proposed
          (pcase tool
            ("Write" (map-elt args 'content))
            ("Edit" (ai-chat-hook-replace-text original (map-elt args 'old_string)
                                           (map-elt args 'new_string)
                                           (ai-chat-hook--replace-all-p args)))
            ("MultiEdit"
             (seq-reduce (lambda (text edit)
                           (and text (ai-chat-hook-replace-text
                                      text (map-elt edit 'old_string) (map-elt edit 'new_string)
                                      (ai-chat-hook--replace-all-p edit))))
                         (map-elt args 'edits) original)))))
    (when proposed
      (list :file file :original original :proposed proposed :tool tool :args args))))

(defun ai-chat-hook--claude-output (decision &optional reason updated-input)
  "Claude Code hook output with DECISION, REASON and UPDATED-INPUT."
  `((hookSpecificOutput
     . ((hookEventName . "PreToolUse")
        (permissionDecision . ,decision)
        ,@(when reason `((permissionDecisionReason . ,reason)))
        ,@(when updated-input `((updatedInput . ,updated-input)))))))

(defun ai-chat-hook--claude-allow (change final)
  "Let Claude Code make CHANGE, writing FINAL."
  (let ((args (plist-get change :args))
        (original (plist-get change :original)))
    (ai-chat-hook--claude-output
     "allow" nil
     (unless (or (null final) (string= final (plist-get change :proposed)))
       (pcase (plist-get change :tool)
         ("Write" (map-insert args 'content final))
         ("Edit" `((file_path . ,(plist-get change :file))
                   (old_string . ,original) (new_string . ,final) (replace_all . :false)))
         ("MultiEdit" `((file_path . ,(plist-get change :file))
                        (edits . [((old_string . ,original) (new_string . ,final))]))))))))

(defun ai-chat-hook--claude-deny (_change &optional reason)
  "Stop Claude Code from making the change, telling it REASON."
  (ai-chat-hook--claude-output "deny" (or reason ai-chat-hook-rejection-reason)))

(defun ai-chat-hook--claude-files (input)
  "The files the Claude Code tool call INPUT edits."
  (when (member (map-elt input 'tool_name) ai-chat-hook--claude-edit-tools)
    (when-let* ((path (map-elt (map-elt input 'tool_input) 'file_path)))
      (list (expand-file-name path (or (map-elt input 'cwd) default-directory))))))

(ai-chat-hook-define-adapter 'claude
  :read #'ai-chat-hook--claude-read
  :files #'ai-chat-hook--claude-files
  :allow #'ai-chat-hook--claude-allow
  :deny #'ai-chat-hook--claude-deny
  :ask (lambda (reason) (ai-chat-hook--claude-output "ask" reason))
  :shell-command (lambda (input)
                   (and (equal (map-elt input 'tool_name) "Bash")
                        (map-elt (map-elt input 'tool_input) 'command)))
  :call-id (lambda (input) (map-elt input 'tool_use_id))
  :note (lambda (text)
          `((hookSpecificOutput . ((hookEventName . "PostToolUse")
                                   (additionalContext . ,text))))))

(defun ai-chat-hook--command (agent &optional event)
  "Return the shell command to run the hook script for AGENT (and EVENT)."
  (mapconcat #'identity
             (delq nil (list (shell-quote-argument ai-chat-hook-script) agent event))
             " "))

(defun ai-chat-hook-claude-settings ()
  "Claude Code settings, as a JSON string, that run the review hooks."
  (let ((matcher (string-join (append ai-chat-hook--claude-edit-tools '("Bash")) "|")))
    (json-serialize
     `((hooks
        . ((PreToolUse
            . [((matcher . ,matcher)
                (hooks . [((type . "command")
                           (command . ,(ai-chat-hook--command "claude"))
                           (timeout . ,ai-chat-hook-timeout))]))])
           (PostToolUse
            . [((matcher . "*")
                (hooks . [((type . "command")
                           (command . ,(ai-chat-hook--command "claude" "post")))]))])
           (PostToolUseFailure
            . [((matcher . "*")
                (hooks . [((type . "command")
                           (command . ,(ai-chat-hook--command "claude" "failed")))]))])))))))

;;;; Copilot CLI

;; Hook input: toolName and toolArgs.  File edits come as apply_patch,
;; whose argument is a patch text:
;;
;;   *** Begin Patch
;;   *** Update File: path            (or *** Add File: path)
;;   @@ optional context line
;;    context line
;;   -removed line
;;   +added line
;;   *** End Patch
;;
;; or as edit / create calls with path, old_str, new_str / file_text.
;; The answer allows the call with modifiedArgs that turn the original
;; text into the accepted one.

(defun ai-chat-hook--copilot-args (input)
  "The tool arguments of the Copilot hook INPUT, decoded when given as JSON."
  (let ((args (map-elt input 'toolArgs)))
    (if (stringp args)
        (condition-case nil
            (json-parse-string args :object-type 'alist :false-object :false :null-object :null)
          (error args))
      args)))

(defun ai-chat-hook--parse-patch (patch)
  "Read PATCH (apply_patch format), which edits a single file.
Return (ACTION PATH HUNKS), ACTION being `update' or `add' and each hunk
\(ANCHOR OLD-LINES NEW-LINES), or nil for anything else."
  (let ((lines (split-string patch "\n")) action path hunks hunk ended)
    (cl-flet ((close-hunk ()
                (when hunk
                  (push (list (car hunk) (reverse (cadr hunk)) (reverse (caddr hunk))) hunks)
                  (setq hunk nil))))
      (catch 'unsupported
        (dolist (line lines)
          (cond
           ((equal line "*** End Patch") (setq ended t))
           ((or ended (member line '("*** Begin Patch" "*** End of File"))))
           ;; An empty line inside a hunk is an empty context line.
           ((string-empty-p line)
            (when hunk (push "" (cadr hunk)) (push "" (caddr hunk))))
           ((string-match "\\`\\*\\*\\* \\(Update\\|Add\\) File: \\(.+\\)\\'" line)
            (when path (throw 'unsupported nil)) ; more than one file
            (setq action (if (equal (match-string 1 line) "Add") 'add 'update)
                  path (match-string 2 line)))
           ((string-prefix-p "***" line) (throw 'unsupported nil)) ; delete, move, ...
           ((string-prefix-p "@@" line)
            (close-hunk)
            (setq hunk (list (string-trim (substring line 2)) nil nil)))
           (t
            (unless hunk (setq hunk (list "" nil nil)))
            (let ((body (substring line 1)))
              (pcase (aref line 0)
                (?\s (push body (cadr hunk)) (push body (caddr hunk)))
                (?- (push body (cadr hunk)))
                (?+ (push body (caddr hunk)))
                (_ (throw 'unsupported nil)))))))
        (close-hunk)
        (and path (list action path (nreverse hunks)))))))

(defun ai-chat-hook--apply-hunks (text hunks)
  "TEXT with the patch HUNKS applied, or nil when one does not fit."
  (let* ((final-newline (string-suffix-p "\n" text))
         (lines (split-string (if final-newline (substring text 0 -1) text) "\n"))
         (position 0))
    (catch 'no-fit
      (pcase-dolist (`(,anchor ,old ,new) hunks)
        (unless (string-empty-p anchor)
          (when-let* ((at (seq-position (nthcdr position lines) anchor
                                        (lambda (line anchor) (string= (string-trim line) anchor)))))
            (setq position (+ position at 1))))
        (let ((at (cl-loop for i from position to (- (length lines) (length old))
                           when (equal (seq-subseq lines i (+ i (length old))) old)
                           return i)))
          (unless at (throw 'no-fit nil))
          (setq lines (append (seq-take lines at) new (nthcdr (+ at (length old)) lines))
                position (+ at (length new)))))
      (if lines
          (concat (string-join lines "\n") (if final-newline "\n" ""))
        ""))))

(defun ai-chat-hook--make-patch (action path original final)
  "Return a patch (apply_patch format) from ORIGINAL to FINAL in PATH.
ACTION is `add' for a new file, `update' otherwise.  The patch replaces
the whole file, so it applies whatever the agent's diff looked like."
  (let ((lines (lambda (text prefix)
                 (if (string-empty-p text)
                     ""
                   (mapconcat (lambda (line) (concat prefix line "\n"))
                              (split-string (string-remove-suffix "\n" text) "\n")
                              "")))))
    (concat "*** Begin Patch\n"
            (if (eq action 'add)
                (concat "*** Add File: " path "\n" (funcall lines final "+"))
              (concat "*** Update File: " path "\n@@\n"
                      (funcall lines original "-") (funcall lines final "+")))
            "*** End Patch")))

(defun ai-chat-hook--copilot-patch-text (args)
  "The patch text in the `apply_patch' tool arguments ARGS, or nil.
ARGS is the patch itself, or an alist that holds it."
  (let ((patch (if (stringp args) args
                 (or (map-elt args 'patch) (map-elt args 'input)))))
    (and (stringp patch) patch)))

(defun ai-chat-hook--copilot-edit-path (args)
  "The file path in the arguments ARGS of an edit or create tool call, or nil."
  (or (map-elt args 'path) (map-elt args 'file_path)))

(defun ai-chat-hook--copilot-read-patch (tool args cwd)
  "Read the `apply_patch' call of TOOL with ARGS in directory CWD, or nil."
  (pcase-let* ((patch (ai-chat-hook--copilot-patch-text args))
               (`(,action ,path ,hunks) (and patch (ai-chat-hook--parse-patch patch)))
               (file (and path (expand-file-name path cwd)))
               (original (and file (ai-chat-hook-file-text file)))
               (proposed (pcase action
                           ('add (concat (string-join (apply #'append (mapcar #'caddr hunks)) "\n") "\n"))
                           ('update (ai-chat-hook--apply-hunks original hunks)))))
    (when proposed
      (list :file file :original original :proposed proposed
            :tool tool :args args :action action :path path))))

(defun ai-chat-hook--copilot-read-edit (tool args cwd)
  "Read the edit or create call of TOOL with ARGS in directory CWD, or nil."
  (let* ((path (ai-chat-hook--copilot-edit-path args))
         (file (and path (expand-file-name path cwd)))
         (original (and file (ai-chat-hook-file-text file)))
         (proposed (or (map-elt args 'file_text) (map-elt args 'content)
                       (ai-chat-hook-replace-text original (or (map-elt args 'old_str) "")
                                              (or (map-elt args 'new_str) "")))))
    (when proposed
      (list :file file :original original :proposed proposed :tool tool :args args))))

(defun ai-chat-hook--copilot-read (input)
  "Read the Copilot CLI hook INPUT into a change to review."
  (let ((tool (map-elt input 'toolName))
        (args (ai-chat-hook--copilot-args input))
        (cwd (or (map-elt input 'cwd) default-directory)))
    (cond ((equal tool "apply_patch") (ai-chat-hook--copilot-read-patch tool args cwd))
          ((member tool ai-chat-hook--copilot-edit-tools)
           (ai-chat-hook--copilot-read-edit tool args cwd)))))

(defun ai-chat-hook--copilot-allow (change final)
  "Let Copilot CLI make CHANGE, writing FINAL."
  `((permissionDecision . "allow")
    ,@(unless (or (null final) (string= final (plist-get change :proposed)))
        (let ((args (plist-get change :args))
              (original (plist-get change :original)))
          `((modifiedArgs
             . ,(pcase (plist-get change :tool)
                  ("apply_patch"
                   (let ((patch (ai-chat-hook--make-patch (plist-get change :action)
                                                          (plist-get change :path) original final)))
                     (if (stringp args) patch (map-insert args 'patch patch))))
                  ((or "create" "write")
                   (map-insert args (if (map-contains-key args 'file_text) 'file_text 'content) final))
                  (_ (map-insert (map-insert args 'old_str original) 'new_str final)))))))))

(defun ai-chat-hook--copilot-deny (_change &optional reason)
  "Stop Copilot CLI from making the change, telling it REASON."
  `((permissionDecision . "deny")
    (permissionDecisionReason . ,(or reason ai-chat-hook-rejection-reason))))

(defun ai-chat-hook--copilot-shell-command (input)
  "The command line of the Copilot CLI shell tool call INPUT, or nil."
  (when (string-match-p "\\`\\(bash\\|shell\\|powershell\\|run_in_terminal\\)\\'"
                        (or (map-elt input 'toolName) ""))
    (let ((args (ai-chat-hook--copilot-args input)))
      (cond ((stringp args) args)
            ((listp args) (map-elt args 'command))))))

(defun ai-chat-hook--patch-files (patch)
  "Return the paths that PATCH (apply_patch format) touches, in order.
It adds, updates, deletes or moves to them."
  (let ((start 0) paths)
    (while (string-match "^\\*\\*\\* \\(?:\\(?:Add\\|Update\\|Delete\\) File\\|Move to\\): \\(.+\\)$"
                         patch start)
      (push (match-string 1 patch) paths)
      (setq start (match-end 0)))
    (nreverse paths)))

(defun ai-chat-hook--copilot-files (input)
  "The files the Copilot CLI tool call INPUT edits."
  (let ((args (ai-chat-hook--copilot-args input))
        (cwd (or (map-elt input 'cwd) default-directory)))
    (mapcar (lambda (path) (expand-file-name path cwd))
            (let ((tool (map-elt input 'toolName)))
              (cond ((equal tool "apply_patch")
                     (when-let* ((patch (ai-chat-hook--copilot-patch-text args)))
                       (ai-chat-hook--patch-files patch)))
                    ((member tool ai-chat-hook--copilot-edit-tools)
                     (when-let* (((listp args))
                                 (path (ai-chat-hook--copilot-edit-path args)))
                       (list path))))))))

(ai-chat-hook-define-adapter 'copilot
  :read #'ai-chat-hook--copilot-read
  :files #'ai-chat-hook--copilot-files
  :allow #'ai-chat-hook--copilot-allow
  :deny #'ai-chat-hook--copilot-deny
  :ask (lambda (reason) `((permissionDecision . "ask") (permissionDecisionReason . ,reason)))
  :shell-command #'ai-chat-hook--copilot-shell-command
  :call-id (lambda (input) (map-elt input 'toolCallId))
  :note (lambda (text) `((additionalContext . ,text))))

(defun ai-chat-hook-copilot-hooks ()
  "Contents of `ai-chat-hook-copilot-file', as a JSON string.
The hook runs for every tool; Emacs lets the ones that are not file
edits go on at once."
  (json-serialize
   `((version . 1)
     (hooks
      . ((preToolUse
          . [((type . "command")
              (bash . ,(ai-chat-hook--command "copilot"))
              (timeoutSec . ,ai-chat-hook-timeout))])
         (postToolUse
          . [((type . "command")
              (bash . ,(ai-chat-hook--command "copilot" "post")))])
         (postToolUseFailure
          . [((type . "command")
              (bash . ,(ai-chat-hook--command "copilot" "failed")))]))))))

(defun ai-chat-hook-install-copilot-hook ()
  "Write `ai-chat-hook-copilot-file' unless it already has the right contents."
  (let ((contents (ai-chat-hook-copilot-hooks)))
    (unless (and (file-exists-p ai-chat-hook-copilot-file)
                 (string= contents (ai-chat-hook-file-text ai-chat-hook-copilot-file)))
      (make-directory (file-name-directory ai-chat-hook-copilot-file) t)
      (with-temp-file ai-chat-hook-copilot-file
        (insert contents)))))

(provide 'ai-chat-hook-adapters)
;;; ai-chat-hook-adapters.el ends here
