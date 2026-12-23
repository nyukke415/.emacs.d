;;; ai-chat-hook.el --- Review AI edits through the agents' own hooks -*- lexical-binding: t; -*-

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

;; Claude Code and GitHub Copilot CLI run a hook before and after each
;; tool call, and the one before may change the call's arguments.
;; ai-chat points those hooks at bin/ai-chat-hook, which hands each file
;; edit to Emacs.  There are two ways to review, as
;; `ai-chat-hook-review-style' says:
;;
;; - `batch' (as in VS Code): an edit goes through at once.  Emacs keeps
;;   the text the file had before the agent first touched it and shows,
;;   with `ai-chat-diff-review', everything the agent changed since; a
;;   further edit of the same file updates that review
;;   (`ai-chat-diff-update').  The agent never waits.  What the user
;;   finally leaves out is written back, and the agent is told with the
;;   next message (`ai-chat-hook-take-notes').
;; - `each': every edit waits for its review; what the user accepts goes
;;   back to the agent as the new arguments of the call, so the agent
;;   writes exactly the accepted text and knows it did.
;;
;; The files that go with this one: ai-chat-hook-adapters.el reads each
;; agent's tool calls and writes the answers it expects (Claude Code and
;; Copilot CLI), and ai-chat-hook-shell.el deals with shell commands that
;; write files and keeps track of the commands under way.

;;; Code:

(require 'subr-x)
(require 'map)
(require 'seq)
(require 'server)
(require 'ai-chat-diff)
(require 'ai-chat-hook-adapters)
(require 'ai-chat-hook-shell)

(defgroup ai-chat-hook nil
  "Review AI edits through the agents' own hooks."
  :group 'ai-chat
  :prefix "ai-chat-hook-")

;;;; Options

(defcustom ai-chat-hook-review-style 'batch
  "When the agent's file edits are reviewed.
The value `batch' makes edits at once and has them come up for review
as they are made; review them whenever you like, as in VS Code.  The
value `each' has every edit wait until you have reviewed it.
`ai-chat-review-style' switches it."
  :type '(choice (const :tag "All at once, the agent goes on" batch)
                 (const :tag "Each edit, the agent waits" each))
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-call-timeout 60
  "Seconds an edit call may run before it is taken as interrupted.
A call the user interrupts never says it is done; once this long has
passed the file can settle again."
  :type 'natnum
  :group 'ai-chat-hook)

;;;; Messages

;; Text the agent or the user reads.  A backslash-bracket command name stands
;; for the key of that command, as `substitute-command-keys' shows it.

(defcustom ai-chat-hook-unsaved-reason
  "%s has unsaved changes in the user's editor, so it cannot be changed now. \
Tell the user, and try again once they have saved it."
  "What the agent is told when it edits a file whose buffer has unsaved changes.
%s stands for the file."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-reviewing-reason
  "The user is still reviewing your previous change to %s. Try this change \
again after that review."
  "What the agent is told when it edits a file under review in the `each' style.
%s stands for the file."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-review-note
  "The user reviewed your changes to %s in Emacs and did not keep all of \
them. This diff turns what you wrote into what the file holds now. Base \
further work on the file as it is now, and do not redo what the user left \
out unless asked to.\n%s"
  "What the agent is told about a file the user did not keep whole.
That is a file reviewed in the `batch' style; the agent is told with its
next message.  The first %s stands for the file, the second for the
diff."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-restored-note
  "The user reviewed your deletion of %s in Emacs and rejected it: the \
file is back, with the text it had before you first changed it. Do not \
delete it again unless asked to."
  "What the agent is told about a file it deleted and the user put back whole.
%s stands for the file."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-partial-note
  "The user reviewed this edit in Emacs and accepted only part of it. \
%s now holds exactly what this edit wrote; every other line kept its \
original text. Base further work on the file as it is now, and do not \
redo the parts the user left out unless asked to."
  "What the agent is told after an edit the user accepted only in part.
%s stands for the file."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-busy-reason
  "%s is still writing %s; try again in a moment."
  "What the user is told when a review cannot end as its file is being written.
The first %s stands for the change, the second for the file."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-server-name-format "%s-ai-chat-%d"
  "Name of this Emacs's server when another Emacs owns `server-name'.
The first %s stands for `server-name', %d for the process id of Emacs."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-no-server-message
  "ai-chat: could not start the Emacs server, which the review hook needs"
  "What the user is told when the Emacs server cannot be started."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-server-changed-message
  "The Emacs server changed since the agent started, so its edits are not \
reviewed; start the chat again (\\[ai-chat-new-conversation])"
  "What the user is told when running agents can no longer reach this Emacs."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-changed-reason
  "%s changed on disk; the review shows that now"
  "Why a review cannot end: the file changed on disk, which it now shows.
%s stands for the file."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-empty-file-messages
  '((created . "ai-chat: %s made the empty file %s (nothing to review)")
    (deleted . "ai-chat: %s deleted the empty file %s (nothing to review)"))
  "What the user is told when an agent makes or deletes an empty file.
Such a change has no lines to review.  Each is a format with %s for the
agent and for the file; nil for no message."
  :type '(alist :key-type (choice (const created) (const deleted))
                :value-type (choice string (const :tag "No message" nil)))
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-waiting-message
  "ai-chat: the change to %s waits for review: \\[ai-chat-review-changes]"
  "What the user is told when a change comes up for review without being shown.
%s stands for the file; \\=\\[COMMAND] for the key of COMMAND, as in
`substitute-command-keys'."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-quit-question "%d changes by the AI are not reviewed yet; quit anyway? "
  "Question asked when Emacs is killed with changes not reviewed.
%d stands for their number."
  :type 'string
  :group 'ai-chat-hook)

(defcustom ai-chat-hook-error-message "ai-chat: could not show the change: %s"
  "What the user is told when a hook request fails.
%s stands for the error."
  :type 'string
  :group 'ai-chat-hook)

;;;; State

(defvar ai-chat-hook--given-address nil
  "The server address last given to an agent: (VARIABLE . VALUE).")

(defvar ai-chat-hook--batches (make-hash-table :test 'equal)
  "Table of the changes in the `batch' style, from the first edit on.
A file's entry stays until its review ends.  It is a plist with the
keys :agent-text (what the agent last wrote), :baseline (the text
before the agent's first edit), :created (non-nil when the agent made
the file), :coding and :modes (of the file before that edit), :title
and :agent.")

(defvar ai-chat-hook--in-flight (make-hash-table :test 'equal)
  "File -> plist of the edit calls let through and not done yet.
Keys: :before (the snapshot of the file before the first of them, see
`ai-chat-hook--file-snapshot'), :calls (how many) and :time (when the
last one started).")

(defvar ai-chat-hook--review-notes nil
  "Notes for the agents about batches reviewed, newest first.
Each is a plist: :file, :agent (the name of the adapter of the agent
that made the change, which the note is for) and :text.")

(defvar ai-chat-hook--notes (make-hash-table :test 'equal)
  "Tool call id -> note for the agent once the call is done.")

;;;; Connecting to Emacs

(defun ai-chat-hook--emacsclient ()
  "The emacsclient that belongs to this Emacs."
  (seq-find #'file-executable-p
            (list (expand-file-name "emacsclient" invocation-directory)
                  (expand-file-name "bin/emacsclient" invocation-directory)
                  (or (executable-find "emacsclient") "emacsclient"))))

(defun ai-chat-hook--own-server-p ()
  "Return non-nil if this Emacs has a server of its own running.
`server-running-p' is not enough: it also holds when another Emacs owns
the server of `server-name'."
  (and (bound-and-true-p server-process) (process-live-p server-process)))

(defun ai-chat-hook--free-server-name ()
  "Return a server name that no other Emacs owns.
That is `server-name', or one of this Emacs's own when it is taken."
  (if (server-running-p server-name)
      (format ai-chat-hook-server-name-format server-name (emacs-pid))
    server-name))

(defun ai-chat-hook--start-server ()
  "Start the server of this Emacs, under a name no other Emacs owns."
  (let ((server-name (ai-chat-hook--free-server-name)))
    (server-start))
  (unless (ai-chat-hook--own-server-p)
    (error "%s" ai-chat-hook-no-server-message)))

(defun ai-chat-hook--server-address ()
  "Return (VARIABLE . VALUE) that lead the hook script to this Emacs's server.
A local server is found by its socket, a TCP one by its server file."
  (cons (if (stringp (process-contact server-process :local))
            "AI_CHAT_SOCKET"
          "AI_CHAT_SERVER_FILE")
        (process-get server-process :server-file)))

(defun ai-chat-hook-environment ()
  "Return environment variables (\"NAME=VALUE\") to reach this Emacs.
Start the server of this Emacs when it is not running."
  (unless (ai-chat-hook--own-server-p)
    (ai-chat-hook--start-server))
  (let ((address (ai-chat-hook--server-address)))
    (setq ai-chat-hook--given-address address)
    (list (concat (car address) "=" (cdr address))
          (concat "AI_CHAT_EMACSCLIENT=" (ai-chat-hook--emacsclient)))))

(defun ai-chat-hook-server-problem ()
  "Return why running agents may not reach this Emacs, or nil.
The server they were told of stops when `server-start' is called again,
for instance to restart it under another name."
  (when (and ai-chat-hook--given-address
             (not (and (ai-chat-hook--own-server-p)
                       (equal (ai-chat-hook--server-address) ai-chat-hook--given-address))))
    ai-chat-hook-server-changed-message))

(defun ai-chat-hook--respond (directory output)
  "Hand OUTPUT (an alist, or nil for no decision) to the hook waiting in DIRECTORY."
  (let ((file (expand-file-name "response.json" directory)))
    (when (file-directory-p directory)
      (let ((temporary (concat file ".tmp"))
            (coding-system-for-write 'utf-8-unix))
        (with-temp-file temporary
          (when output (insert (json-serialize output))))
        (rename-file temporary file t)))))

(defun ai-chat-hook--read-request (directory)
  "The hook input left in DIRECTORY."
  (json-parse-string (ai-chat-hook-file-text (expand-file-name "request.json" directory) 'utf-8)
                     :object-type 'alist :false-object :false :null-object :null))

(defun ai-chat-hook--remember-partial (adapter input change final)
  "Remember to tell the agent when FINAL is only part of CHANGE.
ADAPTER and INPUT identify the tool call."
  (when-let* (((not (string= final (plist-get change :proposed))))
              (id (funcall (plist-get adapter :call-id) input)))
    (puthash id (format ai-chat-hook-partial-note (plist-get change :file))
             ai-chat-hook--notes)))

(defun ai-chat-hook--refresh-buffers ()
  "Revert the buffers whose files differ on disk and that have no unsaved edits.
An agent may change a file without a review (by a command, say); the
buffer then shows the new text at once rather than when auto-revert
gets to it.  A batch review takes the new text in."
  (dolist (buffer (buffer-list))
    (when-let* ((file (buffer-file-name buffer)))
      (cond ((ai-chat-hook--review-buffer file) (ai-chat-hook--catch-up file))
            ((or (not (file-exists-p file)) (verify-visited-file-modtime buffer)
                 (buffer-modified-p buffer) (ai-chat-diff-review-p buffer)))
            (t (with-current-buffer buffer (revert-buffer t t t)))))))

(defun ai-chat-hook--unavailable-reason (file)
  "Why the agent may not edit FILE now, or nil when it may.
The user may be editing it, or reviewing an edit that waits for them."
  (when-let* ((buffer (find-buffer-visiting file)))
    (cond ((ai-chat-diff-review-p buffer)
           ;; Only a review in the `batch' style takes further edits in.
           (and (or (eq ai-chat-hook-review-style 'each)
                    (not (gethash file ai-chat-hook--batches)))
                (format ai-chat-hook-reviewing-reason file)))
          ((buffer-modified-p buffer)
           (format ai-chat-hook-unsaved-reason file)))))

;;;; Reviewing each edit

(defun ai-chat-hook--review-each (adapter input change directory)
  "Show CHANGE, the tool call INPUT of ADAPTER, for review; answer in DIRECTORY."
  (unless (ai-chat-diff-review
           (plist-get change :file) (plist-get change :proposed)
           :title (ai-chat-hook--title adapter)
           :on-accept (lambda (final)
                        (ai-chat-hook--remember-partial adapter input change final)
                        (ai-chat-hook--respond
                         directory (funcall (plist-get adapter :allow) change final)))
           :on-reject (lambda ()
                        (ai-chat-hook--respond
                         directory (funcall (plist-get adapter :deny) change))))
    ;; Nothing to review here (a new file, say): the agent asks as usual.
    (ai-chat-hook--respond directory nil)))

(defun ai-chat-hook--title (adapter)
  "How a change by the agent of ADAPTER is named in messages."
  (format "%s's change" (capitalize (symbol-name (plist-get adapter :name)))))

;;;; Reviewing in batches

;; A snapshot is what a review needs to know of a file before a tool
;; call: a plist with the keys :text, :existed, :coding and :modes.

(defun ai-chat-hook--file-snapshot (file)
  "The snapshot of FILE as it is on disk."
  (let ((existed (file-exists-p file)))
    (list :text (ai-chat-hook-file-text file)
          :existed existed
          ;; Reading the text has just set this.
          :coding (and existed last-coding-system-used)
          :modes (file-modes file))))

(defun ai-chat-hook--buffer-snapshot (buffer modes)
  "The snapshot of the file of BUFFER, which is gone and had MODES."
  (with-current-buffer buffer
    (list :text (ai-chat-diff-buffer-text)
          :existed t
          :coding buffer-file-coding-system
          :modes modes)))

(defun ai-chat-hook--flight (file)
  "Return the plist of the unfinished edits of FILE, or nil.
See `ai-chat-hook--in-flight'.  An edit older than
`ai-chat-hook-call-timeout' is forgotten."
  (when-let* ((flight (gethash file ai-chat-hook--in-flight)))
    (if (< (- (float-time) (plist-get flight :time)) ai-chat-hook-call-timeout)
        flight
      (remhash file ai-chat-hook--in-flight)
      nil)))

(defun ai-chat-hook--start-call (file)
  "Note that an edit call of FILE begins; keep its snapshot for the review."
  (let ((flight (ai-chat-hook--flight file)))
    (puthash file
             (if flight
                 (plist-put (plist-put flight :calls (1+ (plist-get flight :calls)))
                            :time (float-time))
               (list :before (ai-chat-hook--file-snapshot file) :calls 1 :time (float-time)))
             ai-chat-hook--in-flight)))

(defun ai-chat-hook--let-through (adapter files directory)
  "Let the edit call of the agent of ADAPTER, which edits FILES, go through.
Answer in DIRECTORY.  What each file is before it is kept for the review
that follows."
  (mapc #'ai-chat-hook--start-call files)
  (ai-chat-hook--respond directory (funcall (plist-get adapter :allow) nil nil)))

(defun ai-chat-hook--call-done (file)
  "Note that an edit call of FILE is done; return what was in flight before."
  (when-let* ((flight (ai-chat-hook--flight file)))
    (if (> (plist-get flight :calls) 1)
        (puthash file (plist-put (copy-sequence flight) :calls (1- (plist-get flight :calls)))
                 ai-chat-hook--in-flight)
      (remhash file ai-chat-hook--in-flight))
    flight))

(defun ai-chat-hook--review-buffer (file)
  "The buffer showing the batch review of FILE, or nil."
  (when-let* (((gethash file ai-chat-hook--batches))
              (buffer (find-buffer-visiting file)))
    (and (ai-chat-diff-review-p buffer) buffer)))

(defun ai-chat-hook--know-disk (buffer)
  "Make BUFFER take its file as it is on disk now as known, gone or not."
  (with-current-buffer buffer
    (set-visited-file-modtime (unless (file-exists-p buffer-file-name) -1))))

(defun ai-chat-hook--know-coding (buffer entry)
  "Give BUFFER the coding in ENTRY when its file is gone.
A buffer made since then cannot detect it."
  (when-let* ((coding (plist-get entry :coding))
              ((not (file-exists-p (buffer-file-name buffer)))))
    (with-current-buffer buffer (setq buffer-file-coding-system coding))))

(defun ai-chat-hook--catch-up (file)
  "Show in the batch review of FILE what changed on disk since, if anything.
A file deleted counts as empty.  Return non-nil when the review changed."
  (when-let* ((buffer (ai-chat-hook--review-buffer file))
              (entry (gethash file ai-chat-hook--batches))
              (now (ai-chat-hook-file-text file (buffer-local-value 'buffer-file-coding-system buffer)))
              (base (plist-get entry :agent-text))
              ;; The buffer knows the file as it is now, so editing it
              ;; asks nothing, even when only its time changed.
              ((progn (ai-chat-hook--know-disk buffer) t))
              ((not (string= base now))))
    (puthash file (plist-put entry :agent-text now) ai-chat-hook--batches)
    (ai-chat-diff-update buffer base now)
    (when (ai-chat-diff-review-p buffer)
      (ai-chat-hook--present file buffer))
    t))

(defun ai-chat-hook--tell-waiting (file)
  "Tell the user that the change to FILE waits for review."
  (message "%s" (format (substitute-command-keys ai-chat-hook-waiting-message)
                        (file-name-nondirectory file))))

(defun ai-chat-hook--present (file buffer)
  "Bring the review of FILE in BUFFER to the user's eyes while the agent works.
It is shown where `ai-chat-diff-window-function' allows; else a
message says that it waits."
  (unless (ai-chat-diff-display buffer)
    (ai-chat-hook--tell-waiting file)))

(defun ai-chat-hook--edited (adapter file flight reviewing)
  "Show what the agent of ADAPTER changed in FILE.
FLIGHT is what `ai-chat-hook--call-done' gave for the call, or nil.
REVIEWING is non-nil when FILE was under review as the call ended: the
review takes the change in, and if that ends it, nothing more is shown."
  (let ((entry (gethash file ai-chat-hook--batches))
        (before (plist-get flight :before)))
    (cond
     (reviewing (ai-chat-hook--catch-up file))
     ;; A waiting change the call left as it was stays waiting.
     ((and entry (string= (ai-chat-hook-file-text file) (plist-get entry :agent-text))))
     ;; A file the agent deleted is reviewed too: keeping it writes it back.
     ((and flight (or (file-exists-p file) (plist-get before :existed)))
      (ai-chat-hook--start-review adapter file before)))))

(defun ai-chat-hook--start-review (adapter file before)
  "Review what the agent of ADAPTER changed in FILE since the snapshot BEFORE.
A change of FILE that waits already goes on from its own baseline, and
stays that of the agent that began it."
  (let ((entry (or (copy-sequence (gethash file ai-chat-hook--batches))
                   (list :baseline (plist-get before :text)
                         :created (not (plist-get before :existed))
                         :coding (plist-get before :coding)
                         :modes (plist-get before :modes)
                         :title (ai-chat-hook--title adapter)
                         :agent (plist-get adapter :name)))))
    (puthash file (plist-put entry :agent-text (ai-chat-hook-file-text file))
             ai-chat-hook--batches)
    (ai-chat-hook--show-batch file)))

(defun ai-chat-hook--settle-blocker (file)
  "Why the batch review of FILE cannot end now, or nil.
The agent may be writing FILE, or FILE changed on disk: the review then
shows that first."
  (cond ((ai-chat-hook--flight file)
         (format ai-chat-hook-busy-reason
                 (plist-get (gethash file ai-chat-hook--batches) :title)
                 (file-name-nondirectory file)))
        ;; Written again with the same text, it has nothing new to show.
        ((and (ai-chat-hook--stale-p file) (ai-chat-hook--catch-up file))
         (format ai-chat-hook-changed-reason (file-name-nondirectory file)))))

(defun ai-chat-hook--stale-p (file)
  "Non-nil when FILE changed on disk since its review buffer last knew it.
That includes FILE being deleted; saving the buffer is not a change."
  (when-let* ((buffer (ai-chat-hook--review-buffer file)))
    (not (verify-visited-file-modtime buffer))))

(defun ai-chat-hook--tell-empty-file (file entry)
  "Tell the user that the agent of ENTRY made or deleted FILE, being empty.
Nothing is said when FILE is there as before."
  (when-let* ((kind (cond ((and (plist-get entry :created) (file-exists-p file)) 'created)
                          ((and (not (plist-get entry :created)) (not (file-exists-p file))) 'deleted)))
              (template (alist-get kind ai-chat-hook-empty-file-messages)))
    (message template (plist-get entry :title) (file-name-nondirectory file))))

(defun ai-chat-hook--show-batch (file &optional quiet)
  "Show the change of FILE kept in `ai-chat-hook--batches' for review.
It is the change from its baseline to what FILE holds now (nothing,
when the file is gone).  Return its buffer, or nil when it cannot be
shown now (the user is editing the file, say); the change then waits.
When QUIET, the review is not brought to the user's eyes."
  (let* ((entry (gethash file ai-chat-hook--batches))
         (now (ai-chat-hook-file-text file)))
    (cond
     ;; Nothing to show: making or deleting an empty file is no change
     ;; of its text.
     ((string= now (plist-get entry :baseline))
      (remhash file ai-chat-hook--batches)
      (ai-chat-hook--tell-empty-file file entry)
      nil)
     ((ai-chat-diff-review
       file now
       :title (plist-get entry :title)
       :original (plist-get entry :baseline)
       :restore 'result
       :on-accept (lambda (final) (ai-chat-hook--settle file final))
       :on-reject (lambda ()
                    (ai-chat-hook--settle
                     file (with-current-buffer (find-buffer-visiting file) (ai-chat-diff-buffer-text))))
       :on-abandon (lambda () (ai-chat-hook--tell-waiting file))
       :on-revert (lambda () (ai-chat-hook--show-batch file))
       :can-end (lambda () (ai-chat-hook--settle-blocker file))
       :hidden quiet)
      (let ((buffer (find-buffer-visiting file)))
        ;; The review shows FILE as it is now, gone or not.
        (ai-chat-hook--know-disk buffer)
        (ai-chat-hook--know-coding buffer entry)
        (unless quiet (ai-chat-hook--present file buffer))
        buffer))
     (t (ai-chat-hook--tell-waiting file)
        nil))))

(defun ai-chat-hook--write-buffer (buffer modes)
  "Write the text of BUFFER to its file without saving it as a command does.
Nothing asks, and no save hook changes the text.  A file that is gone
gets MODES, when non-nil."
  (with-current-buffer buffer
    (let ((text (ai-chat-diff-buffer-text))
          (file buffer-file-name)
          (gone (not (file-exists-p buffer-file-name)))
          (coding-system-for-write buffer-file-coding-system))
      ;; The buffer must not count as out of date, or writing asks
      ;; whether to edit it anyway.
      (set-visited-file-modtime)
      (make-directory (file-name-directory file) t)
      (with-temp-buffer
        (insert text)
        (write-region nil nil file nil 'silent))
      (when (and gone modes) (set-file-modes file modes))
      (set-visited-file-modtime)
      (set-buffer-modified-p nil))))

(defun ai-chat-hook--settled-note (file entry deleted final)
  "The note for the agent of ENTRY on its change of FILE, or nil for none.
The user decided that FILE should hold FINAL; DELETED is non-nil when
the agent had deleted it."
  (let ((agent-text (plist-get entry :agent-text)))
    (cond ((or (null agent-text) (string= final agent-text)) nil)
          ((and deleted (string= final (plist-get entry :baseline)))
           (format ai-chat-hook-restored-note file))
          (t (format ai-chat-hook-review-note file
                     (ai-chat-diff-unified agent-text final (file-name-nondirectory file)))))))

(defun ai-chat-hook--settle (file final)
  "End the batch of FILE, which the user decided should hold FINAL.
FILE's buffer holds FINAL already."
  (let* ((entry (gethash file ai-chat-hook--batches))
         (buffer (find-buffer-visiting file))
         (deleted (and (not (plist-get entry :created)) (not (file-exists-p file))))
         (note (ai-chat-hook--settled-note file entry deleted final)))
    (remhash file ai-chat-hook--batches)
    ;; An empty result of a file the agent made or deleted is no file.
    (cond ((and (string-empty-p final)
                (or (plist-get entry :created) (not (file-exists-p file))))
           (when (file-exists-p file) (delete-file file))
           (when buffer
             (with-current-buffer buffer (set-buffer-modified-p nil))
             ;; Not from inside the command that ended the review.
             (run-at-time 0 nil (lambda ()
                                  (when (and (buffer-live-p buffer) (not (buffer-modified-p buffer)))
                                    (kill-buffer buffer))))))
          (buffer (ai-chat-hook--write-buffer buffer (plist-get entry :modes))))
    (when note
      (push (list :file file :agent (plist-get entry :agent) :text note)
            ai-chat-hook--review-notes))))

(defun ai-chat-hook--in-directory-p (file directory)
  "Non-nil when FILE, existing or not, is in DIRECTORY or below it.
Only the names are compared: `file-in-directory-p' also compares the
attributes of the directory, and fails when a file is made in it meanwhile."
  (string-prefix-p (file-name-as-directory (file-truename directory)) (file-truename file)))

(defun ai-chat-hook-take-notes (agent directory)
  "Take the notes for AGENT (an adapter name) about reviewed files in DIRECTORY.
Return their texts, oldest first; they are not given again."
  (let ((taken (seq-filter (lambda (note)
                             (and (eq (plist-get note :agent) agent)
                                  (ai-chat-hook--in-directory-p (plist-get note :file) directory)))
                           ai-chat-hook--review-notes)))
    (setq ai-chat-hook--review-notes (seq-difference ai-chat-hook--review-notes taken #'eq))
    (nreverse (mapcar (lambda (note) (plist-get note :text)) taken))))

(defun ai-chat-hook-pending-files ()
  "Files with an edit in the `batch' style that waits for a review."
  (hash-table-keys ai-chat-hook--batches))

(defun ai-chat-hook-open-review (file)
  "Return the buffer of the review of FILE, starting it if FILE only waits.
A review started here is not displayed.  Return nil when FILE has no
change in the `batch' style or it cannot be shown now."
  (or (ai-chat-hook--review-buffer file)
      (and (gethash file ai-chat-hook--batches)
           (ai-chat-hook--show-batch file t))))

(defun ai-chat-hook-waiting-title (file)
  "Title of the agent whose change of FILE waits for review, or nil."
  (plist-get (gethash file ai-chat-hook--batches) :title))

(defun ai-chat-hook-waiting-hunks (file)
  "How many hunks the change of FILE that waits for review has.
0 when FILE has no such change."
  (if-let* ((entry (gethash file ai-chat-hook--batches)))
      (length (seq-uniq (mapcar (lambda (unit) (plist-get unit :hunk))
                                (ai-chat-diff-units-of
                                 (ai-chat-diff-lines (plist-get entry :baseline)
                                                     (plist-get entry :agent-text))))))
    0))

(defun ai-chat-hook-show-waiting ()
  "Show the edits that wait for review with no buffer showing them.
Return the buffers now showing them."
  (delq nil (mapcar (lambda (file)
                      (unless (ai-chat-hook--review-buffer file)
                        (ai-chat-hook--show-batch file)))
                    (ai-chat-hook-pending-files))))

(defun ai-chat-hook-unreviewed-count ()
  "Return how many files are under review or wait for a review."
  (length (seq-uniq (append (mapcar (lambda (buffer) (buffer-local-value 'buffer-file-name buffer))
                                    (ai-chat-diff-review-buffers))
                            (ai-chat-hook-pending-files)))))

(defun ai-chat-hook--confirm-quit ()
  "Ask before Emacs is killed with edits not reviewed.
For `kill-emacs-query-functions'."
  (let ((count (ai-chat-hook-unreviewed-count)))
    (or (zerop count) (yes-or-no-p (format ai-chat-hook-quit-question count)))))

(add-hook 'kill-emacs-query-functions #'ai-chat-hook--confirm-quit)

;;;; Files deleted by shell commands

;; A shell command such as rm or mv does not say which files it deletes.
;; So the open files are noted as it begins (see ai-chat-hook-shell.el).
;; The buffer of one that is gone afterwards still holds its text, and
;; the deletion comes up for review as when an editing tool deletes it.

(defun ai-chat-hook--newly-gone-p (buffer)
  "Non-nil when the file of BUFFER is gone and BUFFER does not know it yet.
It is nil for a buffer with unsaved changes or under review."
  (when-let* (((buffer-live-p buffer))
              (file (buffer-file-name buffer)))
    (and (not (file-exists-p file))
         (not (verify-visited-file-modtime buffer))
         (ai-chat-diff-reviewable-p file t))))

(defun ai-chat-hook--deletions (call)
  "The files noted as the shell CALL began that are gone now.
Each is (BUFFER . MODES), as in the :files of CALL."
  (seq-filter (lambda (noted) (ai-chat-hook--newly-gone-p (car noted)))
              (plist-get call :files)))

(defun ai-chat-hook--review-deletion (adapter buffer modes)
  "Review the deletion by the agent of ADAPTER of BUFFER's file, which had MODES."
  (ai-chat-hook--start-review adapter (buffer-file-name buffer)
                              (ai-chat-hook--buffer-snapshot buffer modes))
  ;; An empty file has no review, but is not to be told of again.
  (when (buffer-live-p buffer) (ai-chat-hook--know-disk buffer)))

;;;; Answering the hooks

(defun ai-chat-hook--post-note (adapter input)
  "The note for the agent of ADAPTER after the tool call INPUT, or nil.
That is the note about the call itself and the notes about files
reviewed in its directory."
  (let* ((id (funcall (plist-get adapter :call-id) input))
         (note (and id (gethash id ai-chat-hook--notes)))
         (directory (let ((cwd (map-elt input 'cwd))) (and (stringp cwd) cwd)))
         (texts (append (and note (list note))
                        (and directory
                             (ai-chat-hook-take-notes (plist-get adapter :name) directory)))))
    (when note (remhash id ai-chat-hook--notes))
    (and texts (string-join texts "\n\n"))))

(defun ai-chat-hook--drop-call-note (adapter input)
  "Drop the note about the tool call INPUT of ADAPTER, which failed; return nil.
It tells what the call wrote, and it wrote nothing."
  (remhash (funcall (plist-get adapter :call-id) input) ai-chat-hook--notes)
  nil)

(defun ai-chat-hook--after (agent directory &optional failed)
  "Answer the after-tool hook of AGENT in DIRECTORY with the notes for it.
Also show in Emacs whatever the call changed on disk.  When FAILED, the
call did not succeed, though it may have changed files before that; the
notes about reviewed files then wait for the next call."
  (let* ((adapter (ai-chat-hook-adapter agent))
         (input (ai-chat-hook--read-request directory))
         (edits (mapcar (lambda (file)
                          (list file (ai-chat-hook--call-done file)
                                (and (ai-chat-hook--review-buffer file) t)))
                        (funcall (plist-get adapter :files) input)))
         ;; Found before the reviews in progress take in what changed.
         (deletions (ai-chat-hook--deletions (ai-chat-hook-shell-call-ended adapter input)))
         (note (if failed
                   (ai-chat-hook--drop-call-note adapter input)
                 (ai-chat-hook--post-note adapter input))))
    ;; First the buffers show what is on disk now, so nothing asks
    ;; whether to read a changed file again.
    (ai-chat-hook--refresh-buffers)
    (pcase-dolist (`(,file ,flight ,reviewing) edits)
      (ai-chat-hook--edited adapter file flight reviewing))
    (pcase-dolist (`(,buffer . ,modes) deletions)
      (ai-chat-hook--review-deletion adapter buffer modes))
    (ai-chat-hook--respond directory (and note (funcall (plist-get adapter :note) note)))))

(defun ai-chat-hook--files-for (adapter input each)
  "Return (CHANGE . FILES) for the tool call INPUT of ADAPTER.
FILES are the files the call edits.  When EACH, the call is read as a
change to review, and its file is the only one; else (a batch needs
only the files) CHANGE is nil."
  (if each
      (let ((change (funcall (plist-get adapter :read) input)))
        (cons change (and change (list (plist-get change :file)))))
    (cons nil (funcall (plist-get adapter :files) input))))

(defun ai-chat-hook--answer-shell-call (adapter input verdict directory)
  "Answer in DIRECTORY for the shell call INPUT of ADAPTER's agent.
VERDICT on it is that of `ai-chat-hook-shell-verdict'."
  (unless (eq verdict 'refuse)
    (ai-chat-hook-shell-call-began adapter input))
  (ai-chat-hook--respond directory (ai-chat-hook-shell-output adapter verdict)))

(defun ai-chat-hook--answer-edit (adapter input directory)
  "Answer in DIRECTORY for the tool call INPUT of ADAPTER's agent.
A file edit is reviewed as `ai-chat-hook-review-style' says."
  (let* ((each (eq ai-chat-hook-review-style 'each))
         (plan (ai-chat-hook--files-for adapter input each))
         (change (car plan))
         (files (cdr plan))
         (unavailable (seq-some #'ai-chat-hook--unavailable-reason files)))
    (cond
     ;; Not a file edit (or one `each' cannot show): the agent goes on as
     ;; it usually does.
     ((null files) (ai-chat-hook--respond directory nil))
     (unavailable
      (ai-chat-hook--respond directory (funcall (plist-get adapter :deny) change unavailable)))
     (each (ai-chat-hook--review-each adapter input change directory))
     (t (ai-chat-hook--let-through adapter files directory)))))

(defun ai-chat-hook--review (agent directory)
  "Answer the before-tool hook of AGENT in DIRECTORY."
  (let* ((adapter (ai-chat-hook-adapter agent))
         (input (ai-chat-hook--read-request directory))
         (verdict (ai-chat-hook-shell-verdict adapter input)))
    (if verdict
        (ai-chat-hook--answer-shell-call adapter input verdict directory)
      (ai-chat-hook--answer-edit adapter input directory))))

;;;###autoload
(defun ai-chat-hook-request (agent directory &optional event)
  "Entry point for bin/ai-chat-hook: answer the hook of AGENT in DIRECTORY.
AGENT is the adapter name as a string.  EVENT is \"post\" after a tool
call and \"failed\" after one that failed; otherwise the call is about to
run and is reviewed.  Returns at once; the answer is written to
DIRECTORY when it is ready."
  (run-at-time 0 nil
               (lambda ()
                 (condition-case err
                     (pcase event
                       ("post" (ai-chat-hook--after (intern agent) directory))
                       ("failed" (ai-chat-hook--after (intern agent) directory t))
                       (_ (ai-chat-hook--review (intern agent) directory)))
                   (error
                    (message ai-chat-hook-error-message (error-message-string err))
                    (ai-chat-hook--respond directory nil)))))
  t)

(provide 'ai-chat-hook)
;;; ai-chat-hook.el ends here
