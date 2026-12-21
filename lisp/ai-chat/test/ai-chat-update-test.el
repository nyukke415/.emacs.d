;;; ai-chat-update-test.el --- Further edits during a review (TEST-PLAN part 2) -*- lexical-binding: t; -*-

;;; Commentary:

;; SPEC 3.4: when the agent changes F from A to A' while it is
;; Reviewing, O' = R and P' = merge (A, text of B, A').  Every pair of
;; a state of the review (S: all undecided, some decided, all decided,
;; each with or without text typed by the user) and a place of the
;; further edit (P) is one test.  The expected texts come from a
;; model written here, apart from the engine: the texts have one
;; character per line and the edits replace lines, so the merge of
;; SPEC 3.4 is "the agent's line wins where it changed one, else the
;; user's".  Insertions and removals have their own cases.

;;; Code:

(require 'ai-chat-test-helpers)
(defvar ai-chat-backend)

(defconst ai-chat-update-test-base '("a" "b" "c" "d" "e" "f" "g" "h" "i" "j")
  "The lines of the file before the agent's first edit (O).")

(defconst ai-chat-update-test-first '(("c" . "C") ("g" . "G"))
  "The agent's first edit: the lines it changes, giving the units X and Y.")

(defconst ai-chat-update-test-watched "i"
  "The line the window's point stays on; no edit touches it.")

(defun ai-chat-update-test--text (lines)
  "LINES as the text of a file."
  (mapconcat (lambda (line) (concat line "\n")) lines ""))

(defun ai-chat-update-test--lines (text)
  "The lines of TEXT, without their newlines."
  (split-string text "\n" t))

(defun ai-chat-update-test--substitute (lines changes)
  "LINES with each (OLD . NEW) of CHANGES replacing its first line OLD."
  (let ((lines (copy-sequence lines)))
    (pcase-dolist (`(,old . ,new) changes)
      (setcar (member old lines) new))
    lines))

(defconst ai-chat-update-test-first-lines
  (ai-chat-update-test--substitute ai-chat-update-test-base ai-chat-update-test-first)
  "The lines of A, what the agent wrote first.")

;;;; States S

(defun ai-chat-update-test--decide (state)
  "Bring the review in this buffer into STATE: U, M (X taken) or D (X taken, Y
  kept)."
  (pcase state
    ('u nil)
    ('m (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept))
    ('d (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
        (ai-chat-test-decide-unit 1 #'ai-chat-diff-keep))))

(defun ai-chat-update-test--type (typing)
  "Type as the user does: TYPING is nil, `outside' (line e) or `in-unit' (line C)."
  (pcase typing
    ('outside (ai-chat-test-goto "e") (end-of-line) (ai-chat-test-type "!"))
    ('in-unit (ai-chat-test-goto "C") (end-of-line) (ai-chat-test-type "!"))))

(defun ai-chat-update-test--ours (buffer)
  "The lines of BUFFER."
  (with-current-buffer buffer (ai-chat-update-test--lines (ai-chat-test-text))))

;;;; Places P: the lines of A'

(defconst ai-chat-update-test-places
  `((far "three or more lines from any change" (("j" . "J")))
    (above "right above a hunk" (("b" . "B")))
    (below "right below a hunk" (("d" . "D")))
    (on-x "on the line of the first unit" (("C" . "C2")))
    (on-y "on the line of the second unit" (("G" . "G2")))
    (on-line-e "on a line the user may have typed in" (("e" . "E")))
    (whole "every line" ,(mapcar (lambda (l) (cons l (upcase l))) ai-chat-update-test-first-lines))
    (baseline "back to the baseline" (("C" . "c") ("G" . "g")))
    (part "back to part of it" (("C" . "c"))))
  "Places of the further edit: (NAME DOCUMENTATION CHANGES).
CHANGES replace lines of A, giving A'.")

(defun ai-chat-update-test--model (ours theirs-lines)
  "P' by the rule of SPEC 3.4 for edits that replace lines, one by one.
OURS are the lines of B, THEIRS-LINES those of A'."
  (cl-mapcar (lambda (mine theirs base) (if (equal theirs base) mine theirs))
             ours theirs-lines ai-chat-update-test-first-lines))

;;;; The test

(defun ai-chat-update-test--line-at-window-point (window)
  "The text of the line WINDOW's point is on."
  (with-current-buffer (window-buffer window)
    (save-excursion (goto-char (window-point window))
                    (buffer-substring-no-properties (line-beginning-position) (line-end-position)))))

(defun ai-chat-update-test--run (state typing place &optional theirs-lines expected)
  "Play the first edit, the decisions and typing of STATE and TYPING, then
the further edit PLACE; check the update.
THEIRS-LINES (default: from PLACE) are A'; EXPECTED is P' when not the model's."
  (ai-chat-test-with-layout (ai-chat-update-test--text ai-chat-update-test-base)
    (ai-chat-test-write file (ai-chat-update-test--text ai-chat-update-test-first-lines))
    (ai-chat-test-in-review file
      (ai-chat-update-test--decide state)
      (ai-chat-test-check)
      (ai-chat-update-test--type typing)
      (ai-chat-test-check)
      (ai-chat-test-goto ai-chat-update-test-watched)
      (set-window-point left (point)))
    (let* ((theirs (or theirs-lines
                       (ai-chat-update-test--substitute
                        ai-chat-update-test-first-lines
                        (nth 2 (assq place ai-chat-update-test-places)))))
           (ours (ai-chat-update-test--ours buffer))
           (before-r (with-current-buffer buffer (ai-chat-diff--final-text)))
           (p-new (or expected (ai-chat-update-test--model ours theirs))))
      (ai-chat-test-write file (ai-chat-update-test--text theirs))
      ;; 3.4.1: O' = R; 3.4.2: P' = merge.
      (if (equal (ai-chat-update-test--text p-new) before-r)
          ;; 3.4.3: O' = P' ends the review as C-c C-c does.
          (with-current-buffer buffer
            (ai-chat-test-check)
            (should-not ai-chat-diff--state)
            (should (equal (ai-chat-test-text) before-r))
            ;; K1: it settled, so F holds R.
            (should (equal (ai-chat-test-disk file) before-r)))
        (ai-chat-test-in-review file
          (should (equal (ai-chat-test-disk file) (ai-chat-update-test--text theirs)))
          (should (equal (ai-chat-test-text) (ai-chat-update-test--text p-new)))
          (should (equal (ai-chat-diff--final-text) before-r))
          (should (equal (ai-chat-test-states) (make-list (length (ai-chat-test-units)) 'undecided)))
          ;; Point and windows stay on their lines (not for a whole-file change).
          (unless (eq place 'whole)
            (should (equal (ai-chat-update-test--line-at-window-point left)
                           ai-chat-update-test-watched)))
          ;; Undo starts again.
          (should-error (ai-chat-test-undo) :type 'user-error)
          (should (eq (selected-window) right))
          (should (eq (window-buffer right) chat))))
      (ai-chat-update-test--finish-matches-r file before-r p-new))))

(defun ai-chat-update-test--finish-matches-r (file before-r p-new)
  "Finish the review of FILE untouched: it settles with R, which is O' = BEFORE-R
unless P' equals it (then the review has ended already with that text)."
  (let ((buffer (find-buffer-visiting file)))
    (when (buffer-local-value 'ai-chat-diff--state buffer)
      (with-current-buffer buffer (ai-chat-diff-finish))
      (should (equal (ai-chat-test-disk file) before-r))))
  (ignore p-new))

(defmacro ai-chat-update-test-define-pairs ()
  "Define one test for each state S, typing H and place P."
  `(progn
     ,@(cl-loop
        for state in '(u m d)
        append
        (cl-loop
         for typing in '(nil outside in-unit)
         append
         (cl-loop
          for place in (mapcar #'car ai-chat-update-test-places)
          collect
          `(ert-deftest ,(intern (format "ai-chat-update-test-%s-%s-%s" state (or typing 'plain) place)) ()
             ,(format "E2 update, 3.4, V1-V4, T1: state %s (%s), typing %s, the agent changes %s."
                      state (pcase state ('u "all undecided") ('m "first taken") ('d "first taken, second kept"))
                      (or typing "none") (nth 1 (assq place ai-chat-update-test-places)))
             (ai-chat-update-test--run ',state ',typing ',place)))))))

(ai-chat-update-test-define-pairs)

;;;; Consequences listed in 3.4

(ert-deftest ai-chat-update-test-kept-and-untouched-is-not-proposed-again ()
  "3.4: a unit kept and not touched by A' is not proposed again."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-test-write file "A\nB\n")
    (ai-chat-test-in-review file (ai-chat-test-decide-unit 0 #'ai-chat-diff-keep))
    (ai-chat-test-edit file "B\n" "BB\n")
    (ai-chat-test-in-review file
      (should (equal (ai-chat-test-unit-texts) '((undecided "b\n" "BB\n")))))))

(ert-deftest ai-chat-update-test-kept-and-changed-again-gets-the-new-text ()
  "3.4: a unit kept and changed again by A' is proposed with the A' text."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-test-write file "a\nB\n")
    (ai-chat-test-in-review file (ai-chat-test-decide-all #'ai-chat-diff-keep))
    (ai-chat-test-edit file "B\n" "B2\n")
    (ai-chat-test-in-review file
      (should (equal (ai-chat-test-unit-texts) '((undecided "b\n" "B2\n")))))))

(ert-deftest ai-chat-update-test-taken-and-changed-again-shows-the-taken-text ()
  "3.4: taken and changed again shows the change from the taken text."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-test-write file "a\nB\n")
    (ai-chat-test-in-review file (ai-chat-test-decide-all #'ai-chat-diff-accept))
    (ai-chat-test-edit file "B\n" "B2\n")
    (ai-chat-test-in-review file
      (should (equal (ai-chat-test-unit-texts) '((undecided "B\n" "B2\n"))))
      (ai-chat-diff-quit))
    (should (equal (ai-chat-test-disk file) "a\nB\n"))))

(ert-deftest ai-chat-update-test-typed-text-survives ()
  "3.4: typed text survives unless A' changes the same lines."
  (ai-chat-test-with-layout "a\nb\nc\n"
    (ai-chat-test-write file "A\nb\nc\n")
    (ai-chat-test-in-review file
      (ai-chat-test-goto "b") (end-of-line) (ai-chat-test-type "!"))
    (ai-chat-test-edit file "c\n" "C\n")
    (ai-chat-test-in-review file
      (should (equal (ai-chat-test-text) "A\nb!\nC\n")))
    (ai-chat-test-edit file "b\n" "B\n")
    (ai-chat-test-in-review file
      (should (equal (ai-chat-test-text) "A\nB\nC\n")))))

;;;; Insertions, removals, nothing left to decide

(ert-deftest ai-chat-update-test-insertion-at-the-place-of-an-added-line ()
  "3.4.2: changes that insert at the same place form a group in which A' wins."
  (dolist (state '(u m d))
    (dolist (typing '(nil in-unit))
      (ert-info ((format "%s %s" state typing))
        (let* ((theirs (append (seq-take ai-chat-update-test-first-lines 2) '("N")
                               (nthcdr 2 ai-chat-update-test-first-lines)))
               (ours-fn (lambda (ours)
                          (append (seq-take ours 2) '("N") (list (nth 2 ai-chat-update-test-first-lines))
                                  (nthcdr 3 ours)))))
          (ai-chat-test-with-layout (ai-chat-update-test--text ai-chat-update-test-base)
            (ai-chat-test-write file (ai-chat-update-test--text ai-chat-update-test-first-lines))
            (ai-chat-test-in-review file
              (ai-chat-update-test--decide state)
              (ai-chat-update-test--type typing))
            (let ((ours (ai-chat-update-test--ours buffer)))
              (ai-chat-test-write file (ai-chat-update-test--text theirs))
              (ai-chat-test-in-review file
                (should (equal (ai-chat-test-text)
                               (ai-chat-update-test--text (funcall ours-fn ours))))))))))))

(ert-deftest ai-chat-update-test-agent-removes-and-adds-lines ()
  "3.4: an A' that deletes a line, or adds lines at the end, is merged line by line."
  (ai-chat-test-with-layout "a\nb\nc\nd\ne\n"
    (ai-chat-test-write file "a\nB\nc\nd\ne\n")
    (ai-chat-test-in-review file (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept))
    (ai-chat-test-write file "a\nB\nc\ne\nf\n")
    (ai-chat-test-in-review file
      (should (equal (ai-chat-test-text) "a\nB\nc\ne\nf\n"))
      (should (equal (ai-chat-diff--final-text) "a\nB\nc\nd\ne\n")))))

(ert-deftest ai-chat-update-test-nothing-left-ends-the-review ()
  "3.4.3: when O' = P' the review ends as C-c C-c does (here the agent undoes its change)."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-test-edit file "b\n" "B\n")
    (ai-chat-test-edit file "B\n" "b\n")
    (with-current-buffer buffer
      (ai-chat-test-check)
      (should-not ai-chat-diff--state)
      (should (equal (ai-chat-test-text) "a\nb\n"))
      (should-not (buffer-modified-p)))
    (should-not (ai-chat-hook-pending-files))
    (should-not ai-chat-hook--review-notes)))

(ert-deftest ai-chat-update-test-agent-undoes-a-change-the-user-kept ()
  "3.4.3: kept by the user, then put back by the agent: the review ends there."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-test-edit file "b\n" "B\n")
    (ai-chat-test-in-review file (ai-chat-test-decide-all #'ai-chat-diff-keep))
    (ai-chat-test-edit file "B\n" "b\n")
    (with-current-buffer buffer (should-not ai-chat-diff--state))
    (should (equal (ai-chat-test-disk file) "a\nb\n"))
    (should-not ai-chat-hook--review-notes)))

(ert-deftest ai-chat-update-test-two-updates-in-a-row ()
  "3.4: updates follow each other; decisions between them hold."
  (ai-chat-test-with-layout "a\nb\nc\nd\ne\n"
    (ai-chat-test-edit file "a\n" "A\n")
    (ai-chat-test-in-review file (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept))
    (ai-chat-test-edit file "c\n" "C\n")
    (ai-chat-test-in-review file (ai-chat-test-decide-unit 0 #'ai-chat-diff-keep))
    (ai-chat-test-edit file "e\n" "E\n")
    (ai-chat-test-in-review file
      (should (equal (ai-chat-test-text) "A\nb\nc\nd\nE\n"))
      (should (equal (ai-chat-diff--final-text) "A\nb\nc\nd\ne\n"))
      (ai-chat-test-decide-all #'ai-chat-diff-accept)
      (ai-chat-diff-finish))
    (should (equal (ai-chat-test-disk file) "A\nb\nc\nd\nE\n"))
    (should (string-match-p "-C\n\\+c" (car (ai-chat-test-note-texts))))))

(provide 'ai-chat-update-test)
;;; ai-chat-update-test.el ends here
