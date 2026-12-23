;;; ai-chat-event-test.el --- State x event tests (TEST-PLAN part 1) -*- lexical-binding: t; -*-

;;; Commentary:

;; Every reachable cell of SPEC 5.1 (agent events, `batch') and 5.2
;; (user events), plus the `each' column.  The layout is the one ai-chat
;; is used in: the file on the left, the chat on the right, selected.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)

(defconst ai-chat-event-test-text "a\nb\nc\nd\n" "The text most tests start from.")

;;;; Setting up a state of F (SPEC 3.1)

(defun ai-chat-event-test--review-of (file)
  "The review plist in the buffer of FILE, or nil."
  (when-let* ((buffer (find-buffer-visiting file)))
    (buffer-local-value 'ai-chat-diff--state buffer)))

(defun ai-chat-event-test--original (file)
  "The original O of the review of FILE."
  (plist-get (ai-chat-event-test--review-of file) :original))

(defun ai-chat-event-test--units (file)
  "The units of the review of FILE as (STATE OLD NEW)."
  (with-current-buffer (find-buffer-visiting file) (ai-chat-test-unit-texts)))

(defun ai-chat-event-test--buffer-text (file)
  "The text of the buffer of FILE."
  (with-current-buffer (find-buffer-visiting file) (ai-chat-test-text)))

(defun ai-chat-event-test--leave-for-later (file)
  "Kill the buffer of FILE, which makes its batch change Pending."
  (with-current-buffer (find-buffer-visiting file)
    (let ((kill-buffer-query-functions nil)) (kill-buffer))))

(defun ai-chat-event-test--type-unsaved (file)
  "Visit FILE and type something, leaving the buffer with unsaved changes."
  (with-current-buffer (find-file-noselect file)
    (goto-char (point-max))
    (insert "mine\n")))

(defun ai-chat-event-test--prepare (state file buffer)
  "Bring FILE (visited by BUFFER) into STATE of the `batch' style."
  (pcase state
    ('idle-clean nil)
    ('idle-none (kill-buffer buffer))
    ('idle-unsaved (ai-chat-event-test--type-unsaved file))
    ('reviewing (ai-chat-test-edit file "a\n" "A\n"))
    ('pending-none (ai-chat-test-edit file "a\n" "A\n")
                   (ai-chat-event-test--leave-for-later file))
    ('pending-clean (ai-chat-test-edit file "a\n" "A\n")
                    (ai-chat-event-test--leave-for-later file)
                    (find-file-noselect file))
    ('pending-unsaved (ai-chat-test-edit file "a\n" "A\n")
                      (ai-chat-event-test--leave-for-later file)
                      (ai-chat-event-test--type-unsaved file))))

(defun ai-chat-event-test--forget (file)
  "Clean up after tests that leave unsaved buffers of FILE."
  (when-let* ((buffer (find-buffer-visiting file)))
    (with-current-buffer buffer (setq ai-chat-diff--state nil) (set-buffer-modified-p nil))))

;;;; E1: the edit call (pre hook)

(defun ai-chat-event-test--pre (file &optional id)
  "The answer to Claude's pre hook for an edit of FILE's line b."
  (ai-chat-test-hook 'claude (ai-chat-test-claude-input
                              "Edit" `((file_path . ,file) (old_string . "b\n") (new_string . "B\n"))
                              (or id (ai-chat-test--next-id)))))

(ert-deftest ai-chat-event-test-e1-allow ()
  "E1, A1, A3: an edit of an Idle, Reviewing or Pending file with no unsaved buffer is
allowed at once, without changed arguments."
  (dolist (state '(idle-none idle-clean reviewing pending-none pending-clean))
    (ert-info ((symbol-name state))
      (ai-chat-test-with-layout ai-chat-event-test-text
        (ai-chat-event-test--prepare state file buffer)
        (let ((answer (ai-chat-event-test--pre file)))
          (should (equal (ai-chat-test-decision answer) "allow"))
          (should-not (map-nested-elt answer '(hookSpecificOutput updatedInput))))))))

(ert-deftest ai-chat-event-test-e1-deny-unsaved ()
  "E1, A1: an edit of a file whose buffer has unsaved changes is denied with the reason."
  (dolist (state '(idle-unsaved pending-unsaved))
    (ert-info ((symbol-name state))
      (ai-chat-test-with-layout ai-chat-event-test-text
        (ai-chat-event-test--prepare state file buffer)
        (let ((answer (ai-chat-event-test--pre file)))
          (should (equal (ai-chat-test-decision answer) "deny"))
          (should (string-match-p "unsaved changes" (ai-chat-test-answer-text answer))))
        (ai-chat-event-test--forget file)))))

(ert-deftest ai-chat-event-test-e1-each-waiting-denies ()
  "E1: in the `each' style a second edit of a file being reviewed is denied; it waits."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (let* ((ai-chat-hook-review-style 'each)
          (directory (ai-chat-test-open-call
                      'claude (ai-chat-test-claude-input
                               "Edit" `((file_path . ,file) (old_string . "a\n") (new_string . "A\n"))
                               "first"))))
      (unwind-protect
          (progn
            (should-not (ai-chat-test-response directory)) ; A1: the first one waits
            (let ((answer (ai-chat-event-test--pre file)))
              (should (equal (ai-chat-test-decision answer) "deny"))
              (should (string-match-p "still reviewing" (ai-chat-test-answer-text answer))))
            (with-current-buffer (find-buffer-visiting file) (ai-chat-diff-quit))
            (should (equal (ai-chat-test-decision (ai-chat-test-response directory)) "deny")))
        (delete-directory directory t)))))

;;;; E2: the call is done

(ert-deftest ai-chat-event-test-e2-first-edit ()
  "E2, W2: Idle (B none or clean): Reviewing with O = D before the call, P = D;
the chat stays selected and the file comes up in the work window."
  (dolist (state '(idle-none idle-clean))
    (ert-info ((symbol-name state))
      (ai-chat-test-with-layout ai-chat-event-test-text
        (ai-chat-event-test--prepare state file buffer)
        (should (equal (ai-chat-test-edit file "b\n" "B\n") "allow"))
        (should (equal (ai-chat-event-test--original file) ai-chat-event-test-text))
        (should (equal (ai-chat-event-test--buffer-text file) "a\nB\nc\nd\n"))
        (should (equal (ai-chat-event-test--units file) '((undecided "b\n" "B\n"))))
        (ai-chat-test-in-review file)
        (should (eq (selected-window) right))
        (should (eq (window-buffer right) chat))
        (should (eq (window-buffer left) (find-buffer-visiting file)))
        (should (equal (ai-chat-test-disk file) "a\nB\nc\nd\n"))))))

(ert-deftest ai-chat-event-test-e2-after-pending ()
  "E2: Pending (B none or clean): Reviewing with O = baseline, P = D."
  (dolist (state '(pending-none pending-clean))
    (ert-info ((symbol-name state))
      (ai-chat-test-with-layout ai-chat-event-test-text
        (ai-chat-event-test--prepare state file buffer)
        (ai-chat-test-edit file "b\n" "B\n")
        (should (equal (ai-chat-event-test--original file) ai-chat-event-test-text))
        (should (equal (ai-chat-event-test--buffer-text file) "A\nB\nc\nd\n"))
        (ai-chat-test-in-review file)))))

(ert-deftest ai-chat-event-test-e2-unchanged ()
  "E2': a call that leaves D unchanged does nothing: no review, no batch."
  (dolist (state '(idle-none idle-clean reviewing pending-none))
    (ert-info ((symbol-name state))
      (ai-chat-test-with-layout ai-chat-event-test-text
        (ai-chat-event-test--prepare state file buffer)
        (let* ((review-before (and (find-buffer-visiting file) (ai-chat-event-test--review-of file)))
              (disk (ai-chat-test-disk file))
              (units-before (and review-before (ai-chat-event-test--units file))))
          (ai-chat-test-write file disk)
          (should (equal (ai-chat-test-disk file) disk))
          (if review-before
              (progn (should (eq (ai-chat-event-test--review-of file) review-before))
                     (should (equal (ai-chat-event-test--units file) units-before)))
            (should-not (and (find-buffer-visiting file) (ai-chat-event-test--review-of file))))
          (should (eq (and (gethash file ai-chat-hook--batches) t)
                      (and (memq state '(reviewing pending-none)) t))))))))

;;;; E3, E4, E5: calls that fail, have no id, overlap

(ert-deftest ai-chat-event-test-e3-failed-call-is-forgotten-after-the-timeout ()
  "E3, U19: a call whose post hook never comes blocks finishing until
`ai-chat-hook-call-timeout' has passed, and changes nothing."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (ai-chat-test-edit file "a\n" "A\n")
    (let ((ai-chat-hook-call-timeout 0.3))
      (should (equal (ai-chat-test-decision (ai-chat-event-test--pre file)) "allow"))
      (should (gethash file ai-chat-hook--in-flight))
      (with-current-buffer (find-buffer-visiting file)
        (ai-chat-test-check)
        (should-error (ai-chat-diff-finish) :type 'user-error)
        (should ai-chat-diff--state)
        (sleep-for 0.5)
        (ai-chat-diff-finish))
      (should-not (gethash file ai-chat-hook--in-flight))
      ;; Nothing was decided: finishing is a rejection, F gets O.
      (should (equal (ai-chat-test-disk file) ai-chat-event-test-text)))))

(ert-deftest ai-chat-event-test-e3-failed-call-when-idle ()
  "E3: Idle or Pending: a call with no post hook shows nothing, and is forgotten."
  (dolist (state '(idle-clean pending-none))
    (ai-chat-test-with-layout ai-chat-event-test-text
      (ai-chat-event-test--prepare state file buffer)
      (let ((ai-chat-hook-call-timeout 0.2)
            (reviewing-before (and (find-buffer-visiting file) (ai-chat-event-test--review-of file))))
        (ai-chat-event-test--pre file)
        (should-not (and (find-buffer-visiting file) (ai-chat-event-test--review-of file)))
        (should-not reviewing-before)
        (sleep-for 0.4)
        (should-not (ai-chat-hook--flight file))))))

(ert-deftest ai-chat-event-test-e4-call-without-an-id ()
  "E4: calls with no id are told apart by file: E1 and E2 work as with an id."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (should (equal (ai-chat-test-edit file "a\n" "A\n" :id 'none) "allow"))
    (should (equal (ai-chat-event-test--units file) '((undecided "a\n" "A\n"))))
    (should (equal (ai-chat-test-edit file "c\n" "C\n" :id 'none) "allow"))
    (should (equal (ai-chat-event-test--units file)
                   '((undecided "a\n" "A\n") (undecided "c\n" "C\n"))))
    (ai-chat-test-in-review file)
    (should-not (ai-chat-hook--flight file))))

(ert-deftest ai-chat-event-test-e5-two-calls-before-either-is-done ()
  "E5: two calls on F before either post hook: one edit, O = D before the
first, P = D after the last."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (let ((input1 (ai-chat-test-claude-input "Edit" `((file_path . ,file) (old_string . "a\n") (new_string . "A\n")) "one"))
          (input2 (ai-chat-test-claude-input "Edit" `((file_path . ,file) (old_string . "c\n") (new_string . "C\n")) "two")))
      (should (equal (ai-chat-test-decision (ai-chat-test-hook 'claude input1)) "allow"))
      (ai-chat-test-write-outside file "A\nb\nc\nd\n")
      (should (equal (ai-chat-test-decision (ai-chat-test-hook 'claude input2)) "allow"))
      (ai-chat-test-write-outside file "A\nb\nC\nd\n")
      (ai-chat-test-hook 'claude input1 "post")
      (should (equal (ai-chat-event-test--original file) ai-chat-event-test-text))
      (should (equal (ai-chat-event-test--buffer-text file) "A\nb\nC\nd\n"))
      (ai-chat-test-in-review file)
      (ai-chat-test-hook 'claude input2 "post")
      (should (equal (ai-chat-event-test--units file)
                     '((undecided "a\n" "A\n") (undecided "c\n" "C\n"))))
      (ai-chat-test-in-review file)
      (should-not (ai-chat-hook--flight file)))))

;;;; E6: shell commands

(ert-deftest ai-chat-event-test-e6-shell-writes-by-policy ()
  "E6: a shell command that writes is refused, asked about or let through by the policy."
  (let ((input (ai-chat-test-claude-input "Bash" '((command . "sed -i s/a/b/ f.txt")) "sh")))
    (dolist (case '((refuse . "deny") (ask . "ask") (nil . nil)))
      (let ((ai-chat-hook-shell-writes (car case)))
        (should (equal (ai-chat-test-decision (ai-chat-test-hook 'claude input)) (cdr case)))))))

;;;; E6: files deleted by a shell command

(defun ai-chat-event-test--shell (command id &optional event agent)
  "Run the hook for EVENT of the shell call ID of COMMAND by AGENT."
  (if (eq agent 'copilot)
      (ai-chat-test-hook 'copilot `((toolName . "bash") (toolCallId . ,id)
                                    (toolArgs . ((command . ,command))))
                         event)
    (ai-chat-test-hook 'claude (ai-chat-test-claude-input "Bash" `((command . ,command)) id) event)))

(ert-deftest ai-chat-event-test-e6-deleted-file-is-reviewed ()
  "E6: an open file that a command deletes comes up as a deletion, for either agent;
keeping it writes it back, taking it leaves it deleted."
  (dolist (agent '(claude copilot))
    (dolist (how '(take keep))
      (ert-info ((format "%s %s" agent how))
        (ai-chat-test-with-layout ai-chat-event-test-text
          (ai-chat-event-test--shell "rm f" "sh" nil agent)
          (delete-file file)
          (ai-chat-event-test--shell "rm f" "sh" "post" agent)
          (should (equal (ai-chat-event-test--original file) ai-chat-event-test-text))
          (should (equal (ai-chat-event-test--buffer-text file) ""))
          (should (equal (ai-chat-hook-pending-files) (list file)))
          (ai-chat-diff-end how buffer)
          (should (equal (ai-chat-hook-pending-files) nil))
          (let ((notes (ai-chat-hook-take-notes agent (file-name-directory file))))
            (if (eq how 'keep)
                (progn
                  (should (equal (ai-chat-test-disk file) ai-chat-event-test-text))
                  (should (equal notes (list (format ai-chat-hook-restored-note file)))))
              (should-not (file-exists-p file))
              (should-not notes))))))))

(ert-deftest ai-chat-event-test-e6-deleted-by-a-failed-command ()
  "E6: a command that fails after deleting comes up too; the notes wait."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (ai-chat-event-test--shell "rm f && false" "failed")
    (delete-file file)
    (push (list :file file :agent 'claude :text "waiting") ai-chat-hook--review-notes)
    (should (eq (ai-chat-event-test--shell "rm f && false" "failed" "failed") 'none))
    (should (equal (ai-chat-test-note-texts) '("waiting")))
    (should (equal (ai-chat-event-test--original file) ai-chat-event-test-text))
    (ai-chat-diff-end 'keep buffer)))

(ert-deftest ai-chat-event-test-e3-failed-edit-is-over-at-once ()
  "E3: an edit that failed leaves nothing in flight and nothing to review."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (let ((input (ai-chat-test-claude-input
                  "Edit" `((file_path . ,file) (old_string . "a\n") (new_string . "A\n")) "e")))
      (should (equal (ai-chat-test-decision (ai-chat-test-hook 'claude input)) "allow"))
      (should (ai-chat-hook--flight file))
      (ai-chat-test-hook 'claude input "failed")
      (should-not (ai-chat-hook--flight file))
      (should-not (ai-chat-hook-pending-files)))))

(ert-deftest ai-chat-event-test-e6-deleted-before-the-command ()
  "E6: a file gone before the command began is not the agent's doing."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (delete-file file)
    (ai-chat-event-test--shell "ls" "sh")
    (ai-chat-event-test--shell "ls" "sh" "post")
    (should-not (ai-chat-hook-pending-files))
    (should-not (ai-chat-diff-review-p buffer))))

(ert-deftest ai-chat-event-test-e6-deleted-with-unsaved-changes ()
  "E6: a buffer the user typed in is left alone when its file is deleted."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (ai-chat-event-test--shell "rm f" "sh")
    (ai-chat-event-test--type-unsaved file)
    (delete-file file)
    (ai-chat-event-test--shell "rm f" "sh" "post")
    (should-not (ai-chat-hook-pending-files))
    (should (equal (ai-chat-event-test--buffer-text file)
                   (concat ai-chat-event-test-text "mine\n")))
    (ai-chat-event-test--forget file)))

(ert-deftest ai-chat-event-test-e6-deleted-during-a-review ()
  "E6: under review or waiting, the deletion joins the change, from its baseline."
  (dolist (state '(reviewing pending-clean))
    (ert-info ((symbol-name state))
      (ai-chat-test-with-layout ai-chat-event-test-text
        (ai-chat-event-test--prepare state file buffer)
        (ai-chat-event-test--shell "rm f" "sh")
        (delete-file file)
        (ai-chat-event-test--shell "rm f" "sh" "post")
        (should (equal (ai-chat-event-test--original file) ai-chat-event-test-text))
        (should (equal (ai-chat-event-test--buffer-text file) ""))
        (ai-chat-diff-end 'keep (find-buffer-visiting file))
        (should (equal (ai-chat-test-disk file) ai-chat-event-test-text))))))

(ert-deftest ai-chat-event-test-e6-shell-calls-are-forgotten ()
  "E6: a call that is done is not looked at again."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (let (ai-chat-hook--shell-calls)
      (ai-chat-event-test--shell "ls" "sh")
      (should (= (length ai-chat-hook--shell-calls) 1))
      (ai-chat-event-test--shell "ls" "sh" "post")
      (should-not ai-chat-hook--shell-calls)
      ;; What the user deletes later is not the agent's doing.
      (delete-file file)
      (ai-chat-event-test--shell "ls" "other" "post")
      (should-not (ai-chat-hook-pending-files)))))

;;;; E7: F changed by something else

(ert-deftest ai-chat-event-test-e7-idle-buffer-is-reverted-at-the-next-hook ()
  "E7: Idle, B clean: the buffer is reverted by the next hook of any call."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (sleep-for 1.1)
    (ai-chat-test-write-outside file "outside\n")
    (ai-chat-test-hook 'claude (ai-chat-test-claude-input "Bash" '((command . "ls")) "x") "post")
    (with-current-buffer buffer
      (should (equal (ai-chat-test-text) "outside\n"))
      (should-not (buffer-modified-p))
      (should-not ai-chat-diff--state))))

(ert-deftest ai-chat-event-test-e7-reviewing-takes-the-change-in ()
  "E7: Reviewing: a change by something else updates the review at the next hook."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (ai-chat-test-edit file "a\n" "A\n")
    (sleep-for 1.1)
    (ai-chat-test-write-outside file "A\nb\nc\nD\n")
    (ai-chat-test-hook 'claude (ai-chat-test-claude-input "Bash" '((command . "ls")) "x") "post")
    (should (equal (ai-chat-event-test--units file) '((undecided "a\n" "A\n") (undecided "d\n" "D\n"))))
    (ai-chat-test-in-review file)))

(ert-deftest ai-chat-event-test-e7-reviewing-at-finish ()
  "E7: Reviewing: finishing after an outside change shows that first (it does not settle)."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (ai-chat-test-edit file "a\n" "A\n")
    (sleep-for 1.1)
    (ai-chat-test-write-outside file "A\nb\nc\nD\n")
    (with-current-buffer (find-buffer-visiting file)
      (should-error (ai-chat-diff-finish) :type 'user-error)
      (should ai-chat-diff--state)
      (ai-chat-test-check)
      (should (equal (ai-chat-test-unit-texts) '((undecided "a\n" "A\n") (undecided "d\n" "D\n")))))))

(ert-deftest ai-chat-event-test-e7-pending-when-shown ()
  "E7: Pending: a change by something else shows as P = D when it is shown."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (ai-chat-test-edit file "a\n" "A\n")
    (ai-chat-event-test--leave-for-later file)
    (ai-chat-test-write-outside file "A\nb\nc\nD\n")
    (select-window right)
    (ai-chat-review-changes)
    (should (equal (ai-chat-event-test--original file) ai-chat-event-test-text))
    (should (equal (ai-chat-event-test--units file) '((undecided "a\n" "A\n") (undecided "d\n" "D\n"))))
    (ai-chat-test-in-review file)))

(ert-deftest ai-chat-event-test-e7-each-review-unaffected ()
  "E7: Waiting (each): an outside change leaves the review as it is."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (let* ((ai-chat-hook-review-style 'each)
          (directory (ai-chat-test-open-call
                      'claude (ai-chat-test-claude-input
                               "Edit" `((file_path . ,file) (old_string . "a\n") (new_string . "A\n")) "w"))))
      (unwind-protect
          (progn
            (sleep-for 1.1)
            (ai-chat-test-write-outside file "outside\n")
            (ai-chat-test-hook 'claude (ai-chat-test-claude-input "Bash" '((command . "ls")) "x") "post")
            (ai-chat-test-in-review file
              (should (equal (ai-chat-test-unit-texts) '((undecided "a\n" "A\n"))))
              (should (equal (ai-chat-test-text) "A\nb\nc\nd\n"))))
        (ai-chat-event-test--forget file)
        (delete-directory directory t)))))

;;;; E8: F deleted by something else

(defconst ai-chat-event-test-deletion
  '((undecided "a\nb\nc\nd\n" ""))
  "The unit of a file shown as deleted when nothing was decided (5.4).")

(ert-deftest ai-chat-event-test-e8-deleted-while-reviewing ()
  "E8, 5.4: Reviewing: a deletion by something else updates the review as E2
\(P is empty); taking it leaves the file deleted and kills B."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (ai-chat-test-edit file "a\n" "A\n")
    (delete-file file)
    (with-current-buffer (find-buffer-visiting file)
      (should-error (ai-chat-diff-finish) :type 'user-error)) ; the review shows the deletion first
    (should (equal (ai-chat-event-test--units file) ai-chat-event-test-deletion))
    (should (equal (ai-chat-event-test--buffer-text file) ""))
    (ai-chat-test-in-review file
      (ai-chat-test-decide-all #'ai-chat-diff-accept)
      (ai-chat-diff-finish))
    (sleep-for 0.1)
    (should-not (file-exists-p file))
    (should-not (find-buffer-visiting file))))

(ert-deftest ai-chat-event-test-e8-deleted-keep-writes-the-file-back ()
  "5.4: keeping a deleted file writes it back."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (ai-chat-test-edit file "a\n" "A\n")
    (delete-file file)
    (with-current-buffer (find-buffer-visiting file)
      (should-error (ai-chat-diff-finish) :type 'user-error)
      (ai-chat-test-check)
      (ai-chat-test-decide-all #'ai-chat-diff-keep)
      (ai-chat-diff-finish))
    (should (equal (ai-chat-test-disk file) ai-chat-event-test-text))
    (with-current-buffer (find-buffer-visiting file)
      (ai-chat-test-check)
      (should-not (buffer-modified-p)))))

(ert-deftest ai-chat-event-test-e8-deleted-while-pending ()
  "E8, 5.4: Pending: shown as a deletion when shown."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (ai-chat-test-edit file "a\n" "A\n")
    (ai-chat-event-test--leave-for-later file)
    (delete-file file)
    (select-window right)
    (ai-chat-review-changes)
    (should (equal (ai-chat-event-test--original file) ai-chat-event-test-text))
    (should (equal (ai-chat-event-test--units file) ai-chat-event-test-deletion))
    (ai-chat-test-in-review file)))

(ert-deftest ai-chat-event-test-e8-deleted-while-waiting ()
  "E8: Waiting (each): finishing still answers the agent."
  (ai-chat-test-with-layout ai-chat-event-test-text
    (let* ((ai-chat-hook-review-style 'each)
           (directory (ai-chat-test-open-call
                       'claude (ai-chat-test-claude-input
                                "Edit" `((file_path . ,file) (old_string . "a\n") (new_string . "A\n")) "w"))))
      (unwind-protect
          (progn
            (delete-file file)
            (with-current-buffer (find-buffer-visiting file)
              (ai-chat-test-decide-all #'ai-chat-diff-accept)
              (ai-chat-diff-finish))
            (should (equal (ai-chat-test-decision (ai-chat-test-response directory)) "allow")))
        (delete-directory directory t)))))

;;;; U1, U2, U9, U10: deciding, moving, finishing in the `batch' style

(ert-deftest ai-chat-event-test-u9-finish-batch-settles-with-r ()
  "U9, K1, 3.5: finishing settles: F gets R, B shows R unmodified without marks,
and the agent is told the diff A -> R once."
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (ai-chat-test-write file "A\nb\nC\nd\n")
    (ai-chat-test-in-review file
      (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
      (ai-chat-test-decide-unit 1 #'ai-chat-diff-keep)
      (ai-chat-diff-finish))
    (with-current-buffer buffer
      (ai-chat-test-check)
      (should (equal (ai-chat-test-text) "A\nb\nc\nd\n"))
      (should-not (buffer-modified-p)))
    (should (equal (ai-chat-test-disk file) "A\nb\nc\nd\n"))
    (should-not (ai-chat-hook-pending-files))
    (should (= (length ai-chat-hook--review-notes) 1))
    (should (string-match-p "-C\n\\+c" (car (ai-chat-test-note-texts))))))

(ert-deftest ai-chat-event-test-u9-r-equals-a-tells-nothing ()
  "U9, 3.5: R = A: no note."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-test-write file "A\nb\n")
    (ai-chat-test-in-review file (ai-chat-test-decide-all #'ai-chat-diff-accept) (ai-chat-diff-finish))
    (should-not ai-chat-hook--review-notes)
    (should (equal (ai-chat-test-disk file) "A\nb\n"))))

(ert-deftest ai-chat-event-test-u10-reject-all-batch ()
  "U10, K1: rejecting settles with O; the agent is told."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-test-write file "A\nb\n")
    (ai-chat-test-in-review file (ai-chat-diff-quit))
    (with-current-buffer buffer
      (ai-chat-test-check)
      (should (equal (ai-chat-test-text) "a\nb\n"))
      (should-not (buffer-modified-p)))
    (should (equal (ai-chat-test-disk file) "a\nb\n"))
    (should (string-match-p "-A\n\\+a" (car (ai-chat-test-note-texts))))))

(ert-deftest ai-chat-event-test-k1-new-file-rejected-is-deleted ()
  "K1: a file the agent made is deleted when R is empty; otherwise kept."
  (ai-chat-test-with-layout "x\n"
    (let ((new (expand-file-name "ai-chat-event-new.txt" (file-name-directory file))))
      (unwind-protect
          (progn
            (should (equal (ai-chat-test-write new "one\ntwo\n") "allow"))
            (ai-chat-test-in-review new
              (should (equal (ai-chat-test-unit-texts) '((undecided "" "one\n") (undecided "" "two\n"))))
              (ai-chat-diff-quit))
            (should-not (file-exists-p new)))
        (ai-chat-test-forget-file new)))))

;;;; U11: kill, U12: revert

(ert-deftest ai-chat-event-test-u11-kill-batch-leaves-pending ()
  "U11: killing a batch review leaves the change Pending, decisions lost; the agent's text stays."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-test-write file "A\nB\n")
    (ai-chat-test-in-review file (ai-chat-test-decide-unit 0 #'ai-chat-diff-keep))
    (ai-chat-event-test--leave-for-later file)
    (should (equal (ai-chat-hook-pending-files) (list file)))
    (should (equal (ai-chat-test-disk file) "A\nB\n"))
    (select-window right)
    (ai-chat-review-changes)
    (should (equal (ai-chat-event-test--original file) "a\nb\n"))
    (should (equal (ai-chat-event-test--units file) '((undecided "a\n" "A\n") (undecided "b\n" "B\n"))))
    (ai-chat-test-in-review file)))

(ert-deftest ai-chat-event-test-u11-kill-each-denies ()
  "U11: killing an `each' review denies the call."
  (ai-chat-test-with-layout "a\nb\n"
    (let* ((ai-chat-hook-review-style 'each)
          (directory (ai-chat-test-open-call
                      'claude (ai-chat-test-claude-input
                               "Edit" `((file_path . ,file) (old_string . "a\n") (new_string . "A\n")) "w"))))
      (unwind-protect
          (progn
            (ai-chat-event-test--leave-for-later file)
            (should (equal (ai-chat-test-decision (ai-chat-test-response directory)) "deny")))
        (delete-directory directory t)))))

(ert-deftest ai-chat-event-test-u12-revert-restarts-the-review-batch ()
  "U12: reverting restarts the review from D: O = baseline, P = D, all undecided;
the chat keeps its window."
  (ai-chat-test-with-layout "a\nb\nc\n"
    (ai-chat-test-write file "A\nB\nc\n")
    (ai-chat-test-in-review file (ai-chat-test-decide-unit 0 #'ai-chat-diff-keep))
    (with-current-buffer (find-buffer-visiting file) (revert-buffer t t))
    (should (equal (ai-chat-event-test--original file) "a\nb\nc\n"))
    (should (equal (ai-chat-event-test--buffer-text file) "A\nB\nc\n"))
    (should (equal (ai-chat-event-test--units file) '((undecided "a\n" "A\n") (undecided "b\n" "B\n"))))
    (ai-chat-test-in-review file)
    (should (eq (window-buffer right) chat))
    (should (eq (selected-window) right))))

(ert-deftest ai-chat-event-test-u12-revert-restarts-the-review-each ()
  "U12: reverting an `each' review restarts it from D with the same P."
  (ai-chat-test-with-layout "a\nb\nc\n"
    (let* ((ai-chat-hook-review-style 'each)
          (directory (ai-chat-test-open-call
                      'claude (ai-chat-test-claude-input
                               "Edit" `((file_path . ,file) (old_string . "b\n") (new_string . "B\n")) "w"))))
      (unwind-protect
          (progn
            (ai-chat-test-in-review file (ai-chat-test-decide-unit 0 #'ai-chat-diff-keep))
            (with-current-buffer (find-buffer-visiting file) (revert-buffer t t))
            (should-not (ai-chat-test-response directory))
            (should (equal (ai-chat-event-test--units file) '((undecided "b\n" "B\n"))))
            (ai-chat-test-in-review file)
            (should (eq (window-buffer right) chat))
            (with-current-buffer (find-buffer-visiting file)
              (ai-chat-test-decide-all #'ai-chat-diff-accept) (ai-chat-diff-finish))
            (should (equal (ai-chat-test-decision (ai-chat-test-response directory)) "allow")))
        (delete-directory directory t)))))

;;;; U13: save

(ert-deftest ai-chat-event-test-u13-save-batch-writes-and-goes-on ()
  "U13, T2, T3, K3: saving a batch review writes the text of B; the review goes on."
  (ai-chat-test-with-layout "a\nb\nc\n"
    (ai-chat-test-write file "A\nB\nc\n")
    (ai-chat-test-in-review file
      (ai-chat-test-decide-unit 0 #'ai-chat-diff-keep)
      (save-buffer)
      (should (equal (ai-chat-test-disk file) "a\nB\nc\n"))
      (should-not (buffer-modified-p))
      (should (equal (ai-chat-test-states) '(keep undecided))))
    (ai-chat-test-in-review file
      (ai-chat-diff-accept)
      ;; T3: taking leaves the text as saved.
      (should-not (buffer-modified-p))
      (ai-chat-diff-finish))
    (should (equal (ai-chat-test-disk file) "a\nB\nc\n"))
    (with-current-buffer buffer
      (ai-chat-test-check)
      (should-not (buffer-modified-p)))))

(ert-deftest ai-chat-event-test-u13-save-each-and-save-some-buffers ()
  "U13, T2, K2: in the `each' style nothing is written; `save-some-buffers' does not fail."
  (ai-chat-test-with-layout "a\nb\nc\n"
    (let* ((ai-chat-hook-review-style 'each)
          (directory (ai-chat-test-open-call
                      'claude (ai-chat-test-claude-input
                               "Edit" `((file_path . ,file) (old_string . "b\n") (new_string . "B\n")) "w"))))
      (unwind-protect
          (ai-chat-test-in-review file
            (save-buffer)
            (save-some-buffers t)
            (basic-save-buffer)
            (should (equal (ai-chat-test-disk file) "a\nb\nc\n"))
            (should (buffer-modified-p))
            (should-not (ai-chat-test-response directory)))
        (ai-chat-event-test--forget file)
        (delete-directory directory t)))))

;;;; U14: the major mode

(ert-deftest ai-chat-event-test-u14-major-mode-change ()
  "U14: changing the major mode keeps the review, its keys and the protection."
  (ai-chat-test-with-layout "a\nb\nc\n"
    (let* ((ai-chat-hook-review-style 'each)
          (directory (ai-chat-test-open-call
                      'claude (ai-chat-test-claude-input
                               "Edit" `((file_path . ,file) (old_string . "b\n") (new_string . "B\n")) "w"))))
      (unwind-protect
          (ai-chat-test-in-review file
            (text-mode)
            (ai-chat-test-check)
            (should ai-chat-diff-mode)
            (should (eq (key-binding (kbd "C-c C-c")) 'ai-chat-diff-finish))
            (save-buffer)
            (should (equal (ai-chat-test-disk file) "a\nb\nc\n"))
            (ai-chat-test-decide-all #'ai-chat-diff-accept)
            (ai-chat-diff-finish)
            (should (equal (ai-chat-test-decision (ai-chat-test-response directory)) "allow")))
        (delete-directory directory t)))))

(ert-deftest ai-chat-event-test-u14-major-mode-change-batch ()
  "U14: in the `batch' style too."
  (ai-chat-test-with-layout "a\nb\nc\n"
    (ai-chat-test-write file "a\nB\nc\n")
    (ai-chat-test-in-review file
      (text-mode)
      (ai-chat-test-check)
      (should (eq (key-binding (kbd "C-c C-c")) 'ai-chat-diff-finish))
      (ai-chat-test-decide-all #'ai-chat-diff-accept)
      (ai-chat-diff-finish))
    (should (equal (ai-chat-test-disk file) "a\nB\nc\n"))))

;;;; U15: C-z C-v

(ert-deftest ai-chat-event-test-u15-review-changes ()
  "U15, W3: `ai-chat-review-changes' shows Pending changes, goes to the next
undecided unit here, else the next file; with none a message."
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (let (shown)
      (cl-letf (((symbol-function 'message)
                 (lambda (fmt &rest args) (setq shown (apply #'format fmt args)))))
        (ai-chat-review-changes)
        (should (equal shown "No changes wait for review"))
        (ai-chat-test-write file "A\nb\nC\nd\n")
        (ai-chat-event-test--leave-for-later file)
        (select-window right)
        (ai-chat-review-changes)
        (should (eq (window-buffer left) (find-buffer-visiting file)))
        (with-current-buffer (find-buffer-visiting file)
          (select-window (get-buffer-window (current-buffer)))
          (goto-char (point-min))
          (ai-chat-review-changes)
          (should (looking-at "C$"))      ; the next hunk after the one at point
          (ai-chat-review-changes)
          (should (looking-at "A$"))      ; wraps round
          (ai-chat-test-decide-all #'ai-chat-diff-accept)
          (ai-chat-review-changes)
          (should (string-match-p "decided" shown)))))))

;;;; U15: the order of C-z C-v

(defun ai-chat-event-test--messages (function)
  "Call FUNCTION; return the last message it gave, or nil."
  (let (shown)
    (cl-letf (((symbol-function 'message)
               (lambda (format-string &rest args)
                 (when format-string (setq shown (apply #'format-message format-string args))))))
      (funcall function))
    shown))

(defun ai-chat-event-test--at-line-p (file line)
  "Non-nil when the current buffer visits FILE and point is on LINE."
  (and (eq (current-buffer) (find-buffer-visiting file))
       (looking-at (concat (regexp-quote line) "$"))))

(ert-deftest ai-chat-event-test-u15-order-next-hunk-then-next-file-then-first-here ()
  "U15: the next undecided hunk after point in this buffer; when none, the first
undecided unit of the next file under review; when no other file, back to the
first undecided unit here."
  (ai-chat-test-with-file "a\nb\nc\nd\ne\nf\ng\n"
    (let ((one file))
      (ai-chat-test-with-file "p\nq\nr\ns\nt\n"
        (let ((two file))
          (save-window-excursion
            (should (ai-chat-test-start-review one "A\nb\nc\nd\nE\nf\nG\n"))
            (should (ai-chat-test-start-review two "P\nq\nr\nS\nt\n"))
            (set-buffer (find-buffer-visiting one))
            (switch-to-buffer (current-buffer))
            (goto-char (point-min))
            ;; Next hunk after point, in this buffer.
            (ai-chat-review-changes)
            (should (ai-chat-event-test--at-line-p one "E"))
            (ai-chat-review-changes)
            (should (ai-chat-event-test--at-line-p one "G"))
            ;; None after point: the first undecided unit of the other file.
            (ai-chat-review-changes)
            (should (ai-chat-event-test--at-line-p two "P"))
            (ai-chat-review-changes)
            (should (ai-chat-event-test--at-line-p two "S"))
            ;; None after point and one file left: it goes back to the other one,
            ;; at its first undecided unit.
            (ai-chat-review-changes)
            (should (ai-chat-event-test--at-line-p one "A"))
            ;; Only one file left under review: back to the first unit here.
            (with-current-buffer (find-buffer-visiting two)
              (ai-chat-diff-quit))
            (with-current-buffer (find-buffer-visiting one)
              (goto-char (point-max))
              (forward-line -1)
              (should (looking-at "G"))
              (ai-chat-review-changes)
              (should (ai-chat-event-test--at-line-p one "A"))
              (should-not (ai-chat-event-test--messages #'ai-chat-review-changes))
              (should (ai-chat-event-test--at-line-p one "E")))))))))

(ert-deftest ai-chat-event-test-u15-order-skips-decided-units ()
  "U15: decided units are skipped; with every unit decided a message says so and
point stays; with no review at all another says nothing waits."
  (ai-chat-test-with-file "a\nb\nc\nd\ne\n"
    (save-window-excursion
      (should (ai-chat-test-start-review file "A\nb\nC\nd\nE\n"))
      (set-buffer (find-buffer-visiting file))
      (switch-to-buffer (current-buffer))
      (ai-chat-test-goto-unit 1)
      (ai-chat-diff-accept)               ; the middle hunk is decided
      (goto-char (point-min))
      (ai-chat-review-changes)
      (should (ai-chat-event-test--at-line-p file "E"))
      (ai-chat-review-changes)            ; wraps to the first undecided
      (should (ai-chat-event-test--at-line-p file "A"))
      (ai-chat-test-decide-all #'ai-chat-diff-accept)
      (goto-char (point-min))
      (let ((point (point))
            (message (ai-chat-event-test--messages #'ai-chat-review-changes)))
        (should (string-match-p "decided" message))
        (should (= (point) point)))
      (ai-chat-test-check)
      (ai-chat-diff-finish)
      (with-temp-buffer
        (should (equal (ai-chat-event-test--messages #'ai-chat-review-changes)
                       "No changes wait for review"))))))

;;;; U16: switching the style

(ert-deftest ai-chat-event-test-u16-switch-style-affects-the-next-call-only ()
  "U16: switching the style while a batch review is shown affects the next edit call only."
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (ai-chat-test-edit file "a\n" "A\n")
    (ai-chat-review-style 'each)
    (ai-chat-test-in-review file (should (equal (ai-chat-test-states) '(undecided))))
    ;; The next edit call meets a review, which in `each' denies.
    (should (equal (ai-chat-test-decision (ai-chat-event-test--pre file)) "deny"))
    (ai-chat-review-style 'batch)
    (should (equal (ai-chat-test-decision (ai-chat-event-test--pre file)) "allow"))))

;;;; U17: a prompt takes the notes

(ert-deftest ai-chat-event-test-u17-prompt-carries-the-notes-once ()
  "U17, 3.5: the notes of a settled review go with the next prompt of a chat whose
directory holds F, once."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-test-write file "A\nb\n")
    (ai-chat-test-in-review file (ai-chat-diff-quit))
    (with-current-buffer chat
      (let ((default-directory (file-name-directory file))
            (ai-chat-attach-context nil)
            (request '((:method . "session/prompt") (:params . ((prompt . [((type . "text") (text . "hi"))]))))))
        (let ((first (ai-chat--attach-context `((:acp-request . ,request)))))
          (should (= (length (map-nested-elt first '(:params prompt))) 2))
          (should (string-match-p "-A\n\\+a" (map-elt (aref (map-nested-elt first '(:params prompt)) 0) 'text))))
        (let ((second (ai-chat--attach-context `((:acp-request . ,request)))))
          (should (= (length (map-nested-elt second '(:params prompt))) 1)))))))

;;;; U18: quitting Emacs

(ert-deftest ai-chat-event-test-u18-quit-asks-once ()
  "U18: with changes under review or Pending, quitting asks once with their number."
  (ai-chat-test-with-layout "a\nb\n"
    (let (asked)
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (q) (push q asked) t)))
        (should (ai-chat-hook--confirm-quit))
        (should-not asked)
        (ai-chat-test-write file "A\nb\n")
        (should (ai-chat-hook--confirm-quit))
        (should (equal asked '("1 changes by the AI are not reviewed yet; quit anyway? ")))
        (ai-chat-event-test--leave-for-later file)
        (setq asked nil)
        (should (ai-chat-hook--confirm-quit))
        (should (= (length asked) 1)))
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) nil)))
        (should-not (ai-chat-hook--confirm-quit)))
      (should (equal (ai-chat-test-disk file) "A\nb\n")))))

;;;; U19: busy

(ert-deftest ai-chat-event-test-u19-busy-refuses-finish-and-reject ()
  "U19: finishing or rejecting while the agent's call on F runs is refused with a message."
  (ai-chat-test-with-layout "a\nb\nc\n"
    (ai-chat-test-edit file "a\n" "A\n")
    (should (equal (ai-chat-test-decision (ai-chat-event-test--pre file)) "allow"))
    (with-current-buffer (find-buffer-visiting file)
      (let ((err (should-error (ai-chat-diff-finish) :type 'user-error)))
        (should (string-match-p "still writing" (cadr err))))
      (should-error (ai-chat-diff-quit) :type 'user-error)
      (ai-chat-test-check)
      (should ai-chat-diff--state))
    ;; Once the call is done, it works.
    (ai-chat-test-hook 'claude (ai-chat-test-claude-input
                                "Edit" `((file_path . ,file) (old_string . "b\n") (new_string . "B\n")) "x")
                       "post")
    (with-current-buffer (find-buffer-visiting file) (ai-chat-diff-finish))))

(provide 'ai-chat-event-test)
;;; ai-chat-event-test.el ends here
