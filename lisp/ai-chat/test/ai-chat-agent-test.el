;;; ai-chat-agent-test.el --- Agents and tools (TEST-PLAN part 5) -*- lexical-binding: t; -*-

;;; Commentary:

;; Every tool of both agents (SPEC 6) in the `batch' and `each' styles,
;; the notes the post hook carries (3.5), calls with several files (E9)
;; and files made or deleted (5.4).  The agent is played from outside
;; Emacs with the helpers of `ai-chat-test-helpers'.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)

;;;; Tools

(defconst ai-chat-agent-test-text "a\nb\nc\nd\n" "The text most tests start from.")

(defconst ai-chat-agent-test-tools
  '(claude-edit claude-edit-all claude-write claude-multi
    copilot-patch copilot-edit copilot-str-replace copilot-create copilot-write)
  "Every tool that changes an existing file, each as the agent calls it.")

(defconst ai-chat-agent-test-new-file-tools
  '(claude-write copilot-patch copilot-create copilot-write)
  "The tools that make a file.")

(defun ai-chat-agent-test--agent (tool)
  "The agent that owns TOOL."
  (if (string-prefix-p "claude" (symbol-name tool)) 'claude 'copilot))

(defmacro ai-chat-agent-test-each-tool (var tools &rest body)
  "Run BODY with VAR bound to each of TOOLS, saying which one in a failure."
  (declare (indent 2) (debug t))
  `(dolist (,var ,tools)
     (ert-info ((symbol-name ,var)) ,@body)))

(defun ai-chat-agent-test--lines (prefix text)
  "The lines of TEXT, each with PREFIX in front, as a patch has them."
  (if (string-empty-p text) ""
    (mapconcat (lambda (line) (concat prefix line "\n"))
               (split-string (string-remove-suffix "\n" text) "\n") "")))

(defun ai-chat-agent-test--input (tool file current old new id &optional cwd)
  "Hook input of TOOL that turns OLD into NEW in FILE, which holds CURRENT."
  (let ((after (string-replace old new current)))
    (pcase tool
      ('claude-edit
       (ai-chat-test-claude-input "Edit" `((file_path . ,file) (old_string . ,old) (new_string . ,new))
                                  id cwd))
      ('claude-edit-all
       (ai-chat-test-claude-input "Edit" `((file_path . ,file) (old_string . ,old) (new_string . ,new)
                                           (replace_all . t))
                                  id cwd))
      ('claude-write
       (ai-chat-test-claude-input "Write" `((file_path . ,file) (content . ,after)) id cwd))
      ('claude-multi
       (ai-chat-test-claude-input
        "MultiEdit" `((file_path . ,file)
                      (edits . ,(vector `((old_string . ,old) (new_string . ,new)))))
        id cwd))
      ('copilot-patch
       (ai-chat-test-copilot-input
        "apply_patch" (ai-chat-test-update-patch file (concat (ai-chat-agent-test--lines "-" old)
                                                              (ai-chat-agent-test--lines "+" new)))
        id cwd))
      ('copilot-edit
       (ai-chat-test-copilot-input "edit" `((path . ,file) (old_str . ,old) (new_str . ,new)) id cwd))
      ('copilot-str-replace
       (ai-chat-test-copilot-input "str_replace" `((path . ,file) (old_str . ,old) (new_str . ,new))
                                   id cwd))
      ('copilot-create
       (ai-chat-test-copilot-input "create" `((path . ,file) (file_text . ,after)) id cwd))
      ('copilot-write
       (ai-chat-test-copilot-input "write" `((path . ,file) (content . ,after)) id cwd)))))

(defun ai-chat-agent-test--new-input (tool file text id)
  "Hook input of TOOL that makes FILE, which does not exist, holding TEXT."
  (pcase tool
    ('claude-write (ai-chat-test-claude-input "Write" `((file_path . ,file) (content . ,text)) id))
    ('copilot-patch
     (ai-chat-test-copilot-input
      "apply_patch" (concat "*** Begin Patch\n*** Add File: " file "\n"
                            (ai-chat-agent-test--lines "+" text) "*** End Patch")
      id))
    ('copilot-create (ai-chat-test-copilot-input "create" `((path . ,file) (file_text . ,text)) id))
    ('copilot-write (ai-chat-test-copilot-input "write" `((path . ,file) (content . ,text)) id))))

(defun ai-chat-agent-test--updated (agent answer)
  "The changed arguments in the pre hook ANSWER of AGENT, or nil."
  (and (consp answer)
       (pcase agent
         ('claude (map-nested-elt answer '(hookSpecificOutput updatedInput)))
         ('copilot (map-elt answer 'modifiedArgs)))))

(defun ai-chat-agent-test--note (agent answer)
  "The note in the post hook ANSWER of AGENT at the place that agent reads it,
  or nil."
  (and (consp answer)
       (pcase agent
         ('claude (map-nested-elt answer '(hookSpecificOutput additionalContext)))
         ('copilot (map-elt answer 'additionalContext)))))

(defun ai-chat-agent-test--apply (tool args original)
  "What TOOL makes of ORIGINAL when it is called with ARGS (the changed ones)."
  (pcase tool
    ((or 'claude-edit 'claude-edit-all)
     (ai-chat-hook-replace-text original (map-elt args 'old_string) (map-elt args 'new_string)
                            (eq (map-elt args 'replace_all) t)))
    ('claude-write (map-elt args 'content))
    ('claude-multi
     (seq-reduce (lambda (text edit)
                   (and text (ai-chat-hook-replace-text text (map-elt edit 'old_string)
                                                    (map-elt edit 'new_string))))
                 (map-elt args 'edits) original))
    ('copilot-patch
     (pcase-let ((`(,_ ,_ ,hunks) (ai-chat-hook--parse-patch (if (stringp args) args (map-elt args 'patch)))))
       (ai-chat-hook--apply-hunks original hunks)))
    ((or 'copilot-edit 'copilot-str-replace)
     (ai-chat-hook-replace-text original (map-elt args 'old_str) (map-elt args 'new_str)))
    ('copilot-create (map-elt args 'file_text))
    ('copilot-write (map-elt args 'content))))

;;;; Playing the agent

(defvar ai-chat-agent-test-post-answer nil "The answer of the post hook of the last call played.")

(defun ai-chat-agent-test--run (agent input effect)
  "Play a call of AGENT: the pre hook, EFFECT (the call's change of the disk),
  the post hook. The pre hook answers at once and lets the call through as it is
  (A1, A3); so does the post hook (A2), its answer is
  `ai-chat-agent-test-post-answer'."
  (let ((answer (ai-chat-test-hook agent input)))
    (should answer)
    (should (equal (ai-chat-test-decision answer) "allow"))
    (should-not (ai-chat-agent-test--updated agent answer)))
  (funcall effect)
  (setq ai-chat-agent-test-post-answer (ai-chat-test-hook agent input "post"))
  (should ai-chat-agent-test-post-answer))

(defun ai-chat-agent-test--play (tool file old new &optional cwd)
  "Play the call of TOOL that turns OLD into NEW in FILE. Return the text it
  makes."
  (let* ((current (ai-chat-hook-file-text file))
         (after (string-replace old new current))
         (input (ai-chat-agent-test--input tool file current old new (ai-chat-test--next-id) cwd)))
    (ai-chat-agent-test--run (ai-chat-agent-test--agent tool) input
                             (lambda () (ai-chat-test-write-outside file after)))
    after))

(defun ai-chat-agent-test--play-new (tool file text)
  "Play the call of TOOL that makes FILE holding TEXT."
  (ai-chat-agent-test--run (ai-chat-agent-test--agent tool)
                           (ai-chat-agent-test--new-input tool file text (ai-chat-test--next-id))
                           (lambda () (ai-chat-test-write-outside file text))))

(defun ai-chat-agent-test--play-patch (patch cwd effect)
  "Play Copilot's apply_patch of PATCH (run in CWD); EFFECT does what it does on
  disk."
  (ai-chat-agent-test--run 'copilot
                           (ai-chat-test-copilot-input "apply_patch" patch (ai-chat-test--next-id) cwd)
                           effect))

(defun ai-chat-agent-test--sibling (file contents)
  "A name beside FILE; the file holds CONTENTS, or does not exist when that is nil."
  (let ((name (expand-file-name (make-temp-name "ai-chat-agent-") (file-name-directory file))))
    (when contents (ai-chat-test-write-outside name contents))
    name))

(defmacro ai-chat-agent-test-with-siblings (specs &rest body)
  "Run BODY with each (VAR CONTENTS) of SPECS bound to a file beside `file'."
  (declare (indent 1) (debug t))
  `(let* ,(mapcar (lambda (spec) `(,(car spec) (ai-chat-agent-test--sibling file ,(cadr spec)))) specs)
     (unwind-protect (progn ,@body)
       (mapc #'ai-chat-test-forget-file (list ,@(mapcar #'car specs))))))

;;;; Looking at the review

(defun ai-chat-agent-test--should-review (file original shown units)
  "Check that FILE is under review from ORIGINAL, showing SHOWN, as UNITS (STATE
  OLD NEW)."
  (ai-chat-test-in-review file
    (should (equal (plist-get ai-chat-diff--state :original) original))
    (should (equal (ai-chat-test-text) shown))
    (should (equal (ai-chat-test-unit-texts) units))))

(defun ai-chat-agent-test--killed-p (file)
  "Wait for the timers, then non-nil when no buffer visits FILE any more."
  (sleep-for 0.1)
  (null (find-buffer-visiting file)))

;;;; Batch: Claude and Copilot, tool by tool

(ert-deftest ai-chat-agent-test-batch-first-edit ()
  "G, H, E2, A1, A2, A3, 6: every tool, first edit of an Idle file: the call is let through
as it is, then F is Reviewing with O = D before the call and P = D after."
  (ai-chat-agent-test-each-tool tool ai-chat-agent-test-tools
    (ai-chat-test-with-layout ai-chat-agent-test-text
      (let ((after (ai-chat-agent-test--play tool file "b\n" "B\n")))
        (should-not (gethash file ai-chat-hook--in-flight))
        (ai-chat-agent-test--should-review file ai-chat-agent-test-text after
                                           '((undecided "b\n" "B\n")))
        (should (equal (ai-chat-test-disk file) after))
        (should (eq (selected-window) right))))))

(ert-deftest ai-chat-agent-test-batch-further-edit ()
  "G, H, E2, 3.4: every tool, a further edit of a Reviewing file updates the review:
O' = R, so a kept change is not proposed again and a taken one is the new original."
  (ai-chat-agent-test-each-tool tool ai-chat-agent-test-tools
    (dolist (decision '(keep take))
      (ert-info ((symbol-name decision))
        (ai-chat-test-with-layout ai-chat-agent-test-text
          (ai-chat-agent-test--play tool file "b\n" "B\n")
          (ai-chat-test-in-review file
            (ai-chat-test-decide-unit 0 (if (eq decision 'keep) #'ai-chat-diff-keep #'ai-chat-diff-accept)))
          (let ((after (ai-chat-agent-test--play tool file "d\n" "D\n"))
                (reviewed (if (eq decision 'keep) ai-chat-agent-test-text "a\nB\nc\nd\n")))
            (ai-chat-agent-test--should-review
             file reviewed (string-replace "d\n" "D\n" (if (eq decision 'keep) ai-chat-agent-test-text "a\nB\nc\nd\n"))
             '((undecided "d\n" "D\n")))
            (should (equal (ai-chat-test-disk file) after))))))))

(ert-deftest ai-chat-agent-test-batch-finish-tells-diff ()
  "G, H, E2, U9, 3.5: every tool, an edit, a further edit, then finish with R != A: F gets R
and one note with the diff A -> R is queued."
  (ai-chat-agent-test-each-tool tool ai-chat-agent-test-tools
    (ai-chat-test-with-layout ai-chat-agent-test-text
      (ai-chat-agent-test--play tool file "b\n" "B\n")
      (ai-chat-agent-test--play tool file "d\n" "D\n")
      (ai-chat-agent-test--should-review file ai-chat-agent-test-text "a\nB\nc\nD\n"
                                         '((undecided "b\n" "B\n") (undecided "d\n" "D\n")))
      (ai-chat-test-in-review file
        (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
        (ai-chat-test-decide-unit 1 #'ai-chat-diff-keep)
        (ai-chat-diff-finish))
      (with-current-buffer buffer
        (ai-chat-test-check)
        (should (equal (ai-chat-test-text) "a\nB\nc\nd\n"))
        (should-not (buffer-modified-p)))
      (should (equal (ai-chat-test-disk file) "a\nB\nc\nd\n"))
      (should (= (length (ai-chat-test-note-texts)) 1))
      (should (string-match-p "-D\n\\+d" (car (ai-chat-test-note-texts))))
      (should (string-match-p (regexp-quote (file-name-nondirectory file))
                              (car (ai-chat-test-note-texts)))))))

(ert-deftest ai-chat-agent-test-batch-claude-replace-all ()
  "G, 6, E2: Claude's Edit with replace_all: every occurrence changes, each its own unit."
  (ai-chat-test-with-layout "x\nb\nx\nd\n"
    (let ((after (ai-chat-agent-test--play 'claude-edit-all file "x\n" "X\n")))
      (should (equal after "X\nb\nX\nd\n"))
      (ai-chat-agent-test--should-review file "x\nb\nx\nd\n" after
                                         '((undecided "x\n" "X\n") (undecided "x\n" "X\n"))))))

(ert-deftest ai-chat-agent-test-batch-claude-write-existing ()
  "G, 6, E2: Claude's Write of an existing file with new content is read as P = content."
  (ai-chat-test-with-layout ai-chat-agent-test-text
    (let ((input (ai-chat-test-claude-input "Write" `((file_path . ,file) (content . "a\nB\nc\nd\ne\n"))
                                            (ai-chat-test--next-id))))
      (ai-chat-agent-test--run 'claude input
                               (lambda () (ai-chat-test-write-outside file "a\nB\nc\nd\ne\n")))
      (ai-chat-agent-test--should-review file ai-chat-agent-test-text "a\nB\nc\nd\ne\n"
                                         '((undecided "b\n" "B\n") (undecided "" "e\n"))))))

(ert-deftest ai-chat-agent-test-batch-claude-multiedit ()
  "G, 6, E2: MultiEdit with several edits, the second one on the text the first made."
  (ai-chat-test-with-layout "a\nb\nc\nd\ne\n"
    (let* ((edits '(("b\n" . "B\n") ("d\n" . "D\n") ("B\n" . "BB\n")))
           (input (ai-chat-test-claude-input
                   "MultiEdit"
                   `((file_path . ,file)
                     (edits . ,(vconcat (mapcar (lambda (e) `((old_string . ,(car e)) (new_string . ,(cdr e))))
                                                edits))))
                   (ai-chat-test--next-id))))
      (ai-chat-agent-test--run 'claude input
                               (lambda () (ai-chat-test-write-outside file "a\nBB\nc\nD\ne\n")))
      (ai-chat-agent-test--should-review file "a\nb\nc\nd\ne\n" "a\nBB\nc\nD\ne\n"
                                         '((undecided "b\n" "BB\n") (undecided "d\n" "D\n"))))))

(ert-deftest ai-chat-agent-test-multiedit-helper-batch ()
  "G, 6, E2: the helper `ai-chat-test-multi-edit' makes the same review."
  (ai-chat-test-with-layout "a\nb\nc\nd\ne\n"
    (should (equal (ai-chat-test-multi-edit file '(("b\n" . "B\n") ("d\n" . "D\n"))) "allow"))
    (ai-chat-agent-test--should-review file "a\nb\nc\nd\ne\n" "a\nB\nc\nD\ne\n"
                                       '((undecided "b\n" "B\n") (undecided "d\n" "D\n")))))

(ert-deftest ai-chat-agent-test-not-read-means-not-reviewed ()
  "G, H, 6, E3: an edit that does not match, matches twice, or a patch that does not fit is
not read (the adapter's :read says nil): the agent's own error follows.  In the `each' style
the answer is empty and nothing comes up for review."
  (let ((cases
         (lambda (file)
           (list
            (cons 'claude (ai-chat-test-claude-input
                           "Edit" `((file_path . ,file) (old_string . "zzz\n") (new_string . "Z\n")) "n1"))
            (cons 'claude (ai-chat-test-claude-input
                           "Edit" `((file_path . ,file) (old_string . "") (new_string . "Z\n")) "n2"))
            (cons 'claude (ai-chat-test-claude-input
                           "Edit" `((file_path . ,file) (old_string . "x\n") (new_string . "X\n")) "n3"))
            (cons 'claude (ai-chat-test-claude-input
                           "MultiEdit" `((file_path . ,file)
                                         (edits . ,(vector '((old_string . "b\n") (new_string . "B\n"))
                                                           '((old_string . "zzz\n") (new_string . "Z\n")))))
                           "n4"))
            (cons 'copilot (ai-chat-test-copilot-input
                            "apply_patch" (ai-chat-test-update-patch file "-zzz\n+Z\n") "n5"))
            (cons 'copilot (ai-chat-test-copilot-input
                            "str_replace" `((path . ,file) (old_str . "zzz\n") (new_str . "Z\n")) "n6"))
            (cons 'copilot (ai-chat-test-copilot-input
                            "edit" `((path . ,file) (old_str . "x\n") (new_str . "X\n")) "n7"))))))
    (ai-chat-test-with-layout "x\nb\nx\nd\n"
      (let ((ai-chat-hook-review-style 'each) (n 0))
        (dolist (case (funcall cases file))
          (ert-info ((format "case %d" (cl-incf n)))
            (let ((adapter (alist-get (car case) ai-chat-hook--adapters)))
              (should-not (funcall (plist-get adapter :read) (cdr case))))
            (should (eq (ai-chat-test-hook (car case) (cdr case)) 'none))
            (should-not (buffer-local-value 'ai-chat-diff--state buffer))
            (should (equal (ai-chat-test-disk file) "x\nb\nx\nd\n"))))))))

;;;; Batch: Copilot's patches

(defun ai-chat-agent-test--patch-review (original patch after units)
  "Play Copilot's PATCH of the file holding ORIGINAL; it makes AFTER, shown as
  UNITS."
  (ai-chat-test-with-layout original
    (ai-chat-agent-test--play-patch (concat "*** Begin Patch\n*** Update File: " file "\n" patch
                                            "*** End Patch")
                                    (file-name-directory file)
                                    (lambda () (ai-chat-test-write-outside file after)))
    (ai-chat-agent-test--should-review file original after units)))

(ert-deftest ai-chat-agent-test-batch-patch-anchor ()
  "H, 6, E2: an `@@' anchor picks the second of two equal places."
  (ai-chat-agent-test--patch-review
   "def f():\n  x = 1\n  y = 2\ndef g():\n  x = 1\n  y = 2\n"
   "@@ def g():\n   x = 1\n-  y = 2\n+  y = 3\n"
   "def f():\n  x = 1\n  y = 2\ndef g():\n  x = 1\n  y = 3\n"
   '((undecided "  y = 2\n" "  y = 3\n"))))

(ert-deftest ai-chat-agent-test-batch-patch-empty-context-lines ()
  "H, 6, E2: an empty line in a hunk is an empty context line."
  (ai-chat-agent-test--patch-review
   "a\n\nb\n\nc\n"
   "@@\n a\n\n-b\n+B\n\n c\n"
   "a\n\nB\n\nc\n"
   '((undecided "b\n" "B\n"))))

(ert-deftest ai-chat-agent-test-batch-patch-several-hunks ()
  "H, 6, E2: a patch with several hunks."
  (ai-chat-agent-test--patch-review
   "a\nb\nc\nd\ne\nf\n"
   "@@\n-b\n+B\n@@\n-e\n+E\n"
   "a\nB\nc\nd\nE\nf\n"
   '((undecided "b\n" "B\n") (undecided "e\n" "E\n"))))

(ert-deftest ai-chat-agent-test-batch-patch-no-final-newline ()
  "H, 2.2, V5, E2: a patch at the end of a file with no final newline keeps it missing."
  (ai-chat-agent-test--patch-review
   "a\nb" "@@\n a\n-b\n+B\n*** End of File\n" "a\nB"
   '((undecided "b" "B"))))

(ert-deftest ai-chat-agent-test-batch-patch-add ()
  "H, 5.4, E2: apply_patch Add makes a file: every line a unit with an empty original."
  (ai-chat-test-with-layout "x\n"
    (ai-chat-agent-test-with-siblings ((new nil))
      (ai-chat-agent-test--play-new 'copilot-patch new "n1\nn2\n")
      (ai-chat-agent-test--should-review new "" "n1\nn2\n"
                                         '((undecided "" "n1\n") (undecided "" "n2\n"))))))

(ert-deftest ai-chat-agent-test-batch-new-file-by-every-tool ()
  "G, H, 5.4, E2, K1: Write, apply_patch Add, create and write of a missing file: every line
a green unit with an empty original and nothing above."
  (ai-chat-agent-test-each-tool tool ai-chat-agent-test-new-file-tools
    (ai-chat-test-with-layout "x\n"
      (ai-chat-agent-test-with-siblings ((new nil))
        (ai-chat-agent-test--play-new tool new "one\ntwo\n")
        (ai-chat-agent-test--should-review new "" "one\ntwo\n"
                                           '((undecided "" "one\n") (undecided "" "two\n")))
        (should (equal (ai-chat-test-disk new) "one\ntwo\n"))))))

;;;; Batch: the notes in the post hook (3.5)

(defun ai-chat-agent-test--read-input (agent file cwd)
  "Hook input of AGENT's call that reads FILE (a call that changes nothing) in CWD."
  (pcase agent
    ('claude (ai-chat-test-claude-input "Read" `((file_path . ,file)) (ai-chat-test--next-id) cwd))
    ('copilot (ai-chat-test-copilot-input "view" `((path . ,file)) (ai-chat-test--next-id) cwd))))

(ert-deftest ai-chat-agent-test-note-after-next-call-in-same-directory ()
  "3.5, A2: the note of a settled review (R != A) comes in the answer of the next post hook of
a call whose cwd holds F (a parent counts), exactly once; a call elsewhere gets none and leaves it."
  (dolist (spec '((claude-write . exact) (copilot-patch . parent)))
    (ert-info ((symbol-name (car spec)))
      (ai-chat-test-with-layout ai-chat-agent-test-text
        (let* ((tool (car spec))
               (agent (ai-chat-agent-test--agent tool))
               (directory (file-name-directory file))
               (inside (if (eq (cdr spec) 'parent)
                           (file-name-directory (directory-file-name directory))
                         directory))
               (elsewhere (make-temp-file "ai-chat-agent-elsewhere" t)))
          (unwind-protect
              (progn
                (ai-chat-agent-test--play tool file "b\n" "B\n" directory)
                (ai-chat-test-in-review file (ai-chat-diff-quit)) ; R = O, A differs
                (should (= (length (ai-chat-test-note-texts)) 1))
                ;; elsewhere: nothing, the note waits
                (should (eq (ai-chat-test-hook agent (ai-chat-agent-test--read-input agent file elsewhere)
                                               "post")
                            'none))
                (should (= (length (ai-chat-test-note-texts)) 1))
                ;; in the directory: once
                (let ((answer (ai-chat-test-hook agent (ai-chat-agent-test--read-input agent file inside)
                                                 "post")))
                  (should (string-match-p "-B\n\\+b" (or (ai-chat-agent-test--note agent answer) "")))
                  (should (string-match-p "-B\n\\+b" (ai-chat-test-answer-text answer))))
                (should-not (ai-chat-test-note-texts))
                (should (eq (ai-chat-test-hook agent (ai-chat-agent-test--read-input agent file inside)
                                               "post")
                            'none)))
            (delete-directory elsewhere t)))))))

(ert-deftest ai-chat-agent-test-note-none-when-r-equals-a ()
  "3.5, U9: R = A: no note, in no answer."
  (dolist (tool '(claude-write copilot-patch))
    (ert-info ((symbol-name tool))
      (ai-chat-test-with-layout ai-chat-agent-test-text
        (let ((agent (ai-chat-agent-test--agent tool)) (directory (file-name-directory file)))
          (ai-chat-agent-test--play tool file "b\n" "B\n" directory)
          (ai-chat-test-in-review file (ai-chat-test-decide-all #'ai-chat-diff-accept) (ai-chat-diff-finish))
          (should-not (ai-chat-test-note-texts))
          (should (eq (ai-chat-test-hook agent (ai-chat-agent-test--read-input agent file directory) "post")
                      'none)))))))

(ert-deftest ai-chat-agent-test-note-needs-cwd ()
  "3.5: a post hook input without cwd carries no review note (the next prompt does)."
  (ai-chat-test-with-layout ai-chat-agent-test-text
    (ai-chat-agent-test--play 'claude-write file "b\n" "B\n")
    (ai-chat-test-in-review file (ai-chat-diff-quit))
    (should (eq (ai-chat-test-hook 'claude (ai-chat-agent-test--read-input 'claude file nil) "post") 'none))
    (should (= (length (ai-chat-test-note-texts)) 1))))

;;;; The `each' style

(defun ai-chat-agent-test--each-call (tool decide check)
  "In the `each' style, play TOOL's call that changes lines a and c, wait for
  its review. DECIDE runs in the review buffer; CHECK gets the agent, the input,
  F and the answer."
  (ai-chat-test-with-layout ai-chat-agent-test-text
    (let* ((ai-chat-hook-review-style 'each)
           (agent (ai-chat-agent-test--agent tool))
           (input (ai-chat-agent-test--input tool file ai-chat-agent-test-text
                                             "a\nb\nc\n" "A\nb\nC\n" (ai-chat-test--next-id)))
           (directory (ai-chat-test-open-call agent input)))
      (unwind-protect
          (progn
            (should-not (ai-chat-test-response directory)) ; A1: it waits
            (should (equal (ai-chat-test-disk file) ai-chat-agent-test-text)) ; K2
            (ai-chat-agent-test--should-review
             file ai-chat-agent-test-text "A\nb\nC\nd\n"
             '((undecided "a\n" "A\n") (undecided "c\n" "C\n")))
            (ai-chat-test-in-review file (funcall decide))
            (funcall check agent input file (ai-chat-test-response directory)))
        (delete-directory directory t)))))

(ert-deftest ai-chat-agent-test-each-allow-all ()
  "G, H, 3.5, A1, A2, U9: every tool, `each', all taken: allow with NO updatedInput or
modifiedArgs, and no note after the call."
  (ai-chat-agent-test-each-tool tool ai-chat-agent-test-tools
    (ai-chat-agent-test--each-call
     tool
     (lambda () (ai-chat-test-decide-all #'ai-chat-diff-accept) (ai-chat-diff-finish))
     (lambda (agent input file answer)
       (should answer)
       (should (equal (ai-chat-test-decision answer) "allow"))
       (should-not (ai-chat-agent-test--updated agent answer))
       (ai-chat-test-write-outside file "A\nb\nC\nd\n")
       (should (eq (ai-chat-test-post-call agent input) 'none))))))

(ert-deftest ai-chat-agent-test-each-partial ()
  "G, H, 3.5, A1, A2, U9: every tool, `each', one change taken, one kept: allow with
updatedInput (Claude) or modifiedArgs (Copilot) that turn O into the accepted text; after the
call the partial note arrives once."
  (ai-chat-agent-test-each-tool tool ai-chat-agent-test-tools
    (ai-chat-agent-test--each-call
     tool
     (lambda ()
       (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
       (ai-chat-test-decide-unit 1 #'ai-chat-diff-keep)
       (ai-chat-diff-finish))
     (lambda (agent input file answer)
       (should (equal (ai-chat-test-decision answer) "allow"))
       (let ((updated (ai-chat-agent-test--updated agent answer))
             (accepted "A\nb\nc\nd\n"))
         (should updated)
         (should (equal (ai-chat-agent-test--apply tool updated ai-chat-agent-test-text) accepted))
         (ai-chat-test-write-outside file accepted))
       (let ((note (ai-chat-test-post-call agent input)))
         (should (equal (ai-chat-agent-test--note agent note) (format ai-chat-hook-partial-note file))))
       (should (eq (ai-chat-test-post-call agent input) 'none))))))

(ert-deftest ai-chat-agent-test-each-reject ()
  "G, H, 3.5, A1, U10: every tool, `each', rejected: deny with `ai-chat-hook-rejection-reason'."
  (ai-chat-agent-test-each-tool tool ai-chat-agent-test-tools
    (ai-chat-agent-test--each-call
     tool
     #'ai-chat-diff-quit
     (lambda (agent _input file answer)
       (should (equal (ai-chat-test-decision answer) "deny"))
       (should (equal (ai-chat-test-answer-text answer) ai-chat-hook-rejection-reason))
       (should-not (ai-chat-agent-test--updated agent answer))
       (should (equal (ai-chat-test-disk file) ai-chat-agent-test-text))
       (with-current-buffer (find-buffer-visiting file)
         (ai-chat-test-check)
         (should (equal (ai-chat-test-text) ai-chat-agent-test-text))
         (should-not (buffer-modified-p)))))))

(ert-deftest ai-chat-agent-test-each-new-file-not-reviewed ()
  "G, H, 5.4, A1: `each': a new file is not reviewed; the answer is empty and the agent asks as usual."
  (ai-chat-agent-test-each-tool tool ai-chat-agent-test-new-file-tools
    (ai-chat-test-with-layout "x\n"
      (ai-chat-agent-test-with-siblings ((new nil))
        (let* ((ai-chat-hook-review-style 'each)
               (input (ai-chat-agent-test--new-input tool new "one\ntwo\n" (ai-chat-test--next-id))))
          (should (eq (ai-chat-test-hook (ai-chat-agent-test--agent tool) input) 'none))
          (should-not (find-buffer-visiting new))
          (should-not (file-exists-p new)))))))

;;;; E9: one call, several files

(defconst ai-chat-agent-test-e9-gone "gone1\ngone2\n" "What the deleted file held.")

(defun ai-chat-agent-test--e9-patch (update add delete move-from move-to)
  "A patch that updates UPDATE, adds ADD, deletes DELETE, and moves MOVE-FROM to
  MOVE-TO."
  (concat "*** Begin Patch\n"
          "*** Update File: " update "\n@@\n-a\n+A\n"
          "*** Add File: " add "\n+new1\n+new2\n"
          "*** Delete File: " delete "\n"
          "*** Update File: " move-from "\n*** Move to: " move-to "\n@@\n-x\n+X\n"
          "*** End Patch"))

(defmacro ai-chat-agent-test-with-e9 (&rest body)
  "Run BODY with the files of a call of E9 and `patch' naming them.
`file' (text \"a\\nb\\n\") is updated, `added' is made, `deleted' goes,
  `from' is moved to `to'."
  (declare (indent 0) (debug t))
  `(ai-chat-test-with-layout "a\nb\n"
     (ai-chat-agent-test-with-siblings ((added nil) (deleted ai-chat-agent-test-e9-gone)
                                        (from "x\ny\n") (to nil))
       (let ((patch (ai-chat-agent-test--e9-patch file added deleted from to))
             (directory (file-name-directory file)))
         (ignore patch directory)
         ,@body))))

(defun ai-chat-agent-test--e9-effect (file added deleted from to)
  "What the patch of E9 does on disk."
  (lambda ()
    (ai-chat-test-write-outside file "A\nb\n")
    (ai-chat-test-write-outside added "new1\nnew2\n")
    (delete-file deleted)
    (ai-chat-test-write-outside to "X\ny\n")
    (delete-file from)))

(ert-deftest ai-chat-agent-test-e9-batch-allow-and-review-each-file ()
  "E9, E1, E2, 5.4, A1, A2: the pre hook allows a call with several files when all may be
edited; after the post hook each file is reviewed on its own, in the order of the patch."
  (ai-chat-agent-test-with-e9
    ;; Clean buffers of files that exist are no obstacle.
    (find-file-noselect deleted)
    (find-file-noselect from)
    (let ((order nil)
          (review (symbol-function 'ai-chat-diff-review)))
      (cl-letf (((symbol-function 'ai-chat-diff-review)
                 (lambda (reviewed &rest args) (push reviewed order) (apply review reviewed args))))
        (ai-chat-agent-test--play-patch patch directory
                                        (ai-chat-agent-test--e9-effect file added deleted from to)))
      (should (equal (nreverse order) (list file added deleted from to))))
    (ai-chat-agent-test--should-review file "a\nb\n" "A\nb\n" '((undecided "a\n" "A\n")))
    (ai-chat-agent-test--should-review added "" "new1\nnew2\n"
                                       '((undecided "" "new1\n") (undecided "" "new2\n")))
    (ai-chat-agent-test--should-review deleted ai-chat-agent-test-e9-gone ""
                                       `((undecided ,ai-chat-agent-test-e9-gone "")))
    (ai-chat-agent-test--should-review from "x\ny\n" "" '((undecided "x\ny\n" "")))
    (ai-chat-agent-test--should-review to "" "X\ny\n"
                                       '((undecided "" "X\n") (undecided "" "y\n")))
    (should-not (ai-chat-test-note-texts))
    (should (equal (sort (copy-sequence (ai-chat-hook-pending-files)) #'string<)
                   (sort (list file added deleted from to) #'string<)))))

(ert-deftest ai-chat-agent-test-e9-batch-deny-first-unavailable ()
  "E9, E1, A1: when a file of the call has unsaved changes the pre hook denies, with the
reason of the first such file in the patch."
  (ai-chat-agent-test-with-e9
    (dolist (unsaved (list added from))
      (with-current-buffer (find-file-noselect unsaved) (insert "mine")))
    (let* ((input (ai-chat-test-copilot-input "apply_patch" patch (ai-chat-test--next-id) directory))
           (answer (ai-chat-test-hook 'copilot input)))
      (should (equal (ai-chat-test-decision answer) "deny"))
      (should (equal (ai-chat-test-answer-text answer) (format ai-chat-hook-unsaved-reason added))))))

(ert-deftest ai-chat-agent-test-e9-each-not-reviewed ()
  "E9, A1: in the `each' style a call with several files is not reviewed: the answer is empty."
  (ai-chat-agent-test-with-e9
    (let ((ai-chat-hook-review-style 'each))
      (should (eq (ai-chat-test-hook 'copilot (ai-chat-test-copilot-input
                                               "apply_patch" patch (ai-chat-test--next-id) directory))
                  'none))
      (should-not (buffer-local-value 'ai-chat-diff--state buffer))
      (should-not (find-buffer-visiting added)))))

;;;; 5.4: files made or deleted

(defun ai-chat-agent-test--new-file-review (tool new)
  "Play TOOL making NEW with two lines; return nothing, the review is under way."
  (ai-chat-agent-test--play-new tool new "one\ntwo\n"))

(ert-deftest ai-chat-agent-test-new-file-keep-all-deletes-it ()
  "5.4, K1, U9: keeping every line of a new file deletes the file and kills its buffer; the
agent is told."
  (ai-chat-agent-test-each-tool tool '(claude-write copilot-patch)
    (ai-chat-test-with-layout "x\n"
      (ai-chat-agent-test-with-siblings ((new nil))
        (ai-chat-agent-test--new-file-review tool new)
        (ai-chat-test-in-review new
          (ai-chat-test-decide-all #'ai-chat-diff-keep)
          (ai-chat-diff-finish))
        (should (ai-chat-agent-test--killed-p new))
        (should-not (file-exists-p new))
        (should (= (length (ai-chat-test-note-texts)) 1))))))

(ert-deftest ai-chat-agent-test-new-file-take-all-keeps-it ()
  "5.4, K1, U9: taking every line of a new file keeps it; R = A, no note."
  (ai-chat-agent-test-each-tool tool '(claude-write copilot-patch)
    (ai-chat-test-with-layout "x\n"
      (ai-chat-agent-test-with-siblings ((new nil))
        (ai-chat-agent-test--new-file-review tool new)
        (ai-chat-test-in-review new
          (ai-chat-test-decide-all #'ai-chat-diff-accept)
          (ai-chat-diff-finish))
        (should (equal (ai-chat-test-disk new) "one\ntwo\n"))
        (should (find-buffer-visiting new))
        (should-not (ai-chat-test-note-texts))))))

(ert-deftest ai-chat-agent-test-new-file-reject-deletes-it ()
  "5.4, K1, U10: rejecting a new file deletes it again and kills its buffer."
  (ai-chat-test-with-layout "x\n"
    (ai-chat-agent-test-with-siblings ((new nil))
      (ai-chat-agent-test--new-file-review 'claude-write new)
      (ai-chat-test-in-review new (ai-chat-diff-quit))
      (should (ai-chat-agent-test--killed-p new))
      (should-not (file-exists-p new)))))

(defun ai-chat-agent-test--delete-patch (path)
  "A patch of Copilot that deletes PATH."
  (concat "*** Begin Patch\n*** Delete File: " path "\n*** End Patch"))

(defun ai-chat-agent-test--play-delete (path)
  "Play Copilot's apply_patch that deletes PATH."
  (ai-chat-agent-test--play-patch (ai-chat-agent-test--delete-patch path)
                                  (file-name-directory path)
                                  (lambda () (delete-file path))))

(ert-deftest ai-chat-agent-test-deleted-file-shown-as-one-red-unit ()
  "5.4, E2, E8, V2: after apply_patch Delete, B shows an empty file whose one unit holds every
original line, red, with nothing above it."
  (ai-chat-test-with-layout "x\n"
    (ai-chat-agent-test-with-siblings ((gone "l1\nl2\nl3\n"))
      (ai-chat-agent-test--play-delete gone)
      (ai-chat-agent-test--should-review gone "l1\nl2\nl3\n" "" '((undecided "l1\nl2\nl3\n" "")))
      (ai-chat-test-in-review gone
        (should (= (point-min) (point-max)))
        (should (= (overlay-start (ai-chat-test-unit 0)) (point-min)))))))

(ert-deftest ai-chat-agent-test-deleted-file-take-keeps-it-deleted ()
  "5.4, K1, U9: taking the deletion leaves the file deleted and kills B."
  (ai-chat-test-with-layout "x\n"
    (ai-chat-agent-test-with-siblings ((gone "l1\nl2\n"))
      (ai-chat-agent-test--play-delete gone)
      (ai-chat-test-in-review gone
        (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
        (ai-chat-diff-finish))
      (should (ai-chat-agent-test--killed-p gone))
      (should-not (file-exists-p gone)))))

(ert-deftest ai-chat-agent-test-deleted-file-keep-writes-it-back ()
  "5.4, K1, U9: keeping the original writes the file back."
  (ai-chat-test-with-layout "x\n"
    (ai-chat-agent-test-with-siblings ((gone "l1\nl2\n"))
      (ai-chat-agent-test--play-delete gone)
      (ai-chat-test-in-review gone
        (ai-chat-test-decide-unit 0 #'ai-chat-diff-keep)
        (ai-chat-diff-finish))
      (should (equal (ai-chat-test-disk gone) "l1\nl2\n"))
      (with-current-buffer (find-buffer-visiting gone)
        (ai-chat-test-check)
        (should (equal (ai-chat-test-text) "l1\nl2\n"))
        (should-not (buffer-modified-p))))))

(ert-deftest ai-chat-agent-test-deleted-file-reject-writes-it-back ()
  "5.4, K1, U10: rejecting all brings the deleted file back."
  (ai-chat-test-with-layout "x\n"
    (ai-chat-agent-test-with-siblings ((gone "l1\nl2\n"))
      (ai-chat-agent-test--play-delete gone)
      (ai-chat-test-in-review gone (ai-chat-diff-quit))
      (should (equal (ai-chat-test-disk gone) "l1\nl2\n")))))

(ert-deftest ai-chat-agent-test-move-is-two-reviews ()
  "5.4, E9: a Move is a deletion of the old name and a new file under the new name, reviewed
apart: deciding one does not touch the other."
  (ai-chat-test-with-layout "x\n"
    (ai-chat-agent-test-with-siblings ((from "x\ny\n") (to nil))
      (ai-chat-agent-test--play-patch
       (concat "*** Begin Patch\n*** Update File: " from "\n*** Move to: " to "\n*** End Patch")
       (file-name-directory from)
       (lambda () (ai-chat-test-write-outside to "x\ny\n") (delete-file from)))
      (ai-chat-agent-test--should-review from "x\ny\n" "" '((undecided "x\ny\n" "")))
      (ai-chat-agent-test--should-review to "" "x\ny\n" '((undecided "" "x\n") (undecided "" "y\n")))
      (ai-chat-test-in-review from
        (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept))
      (ai-chat-agent-test--should-review to "" "x\ny\n" '((undecided "" "x\n") (undecided "" "y\n")))
      (should (equal (ai-chat-test-disk to) "x\ny\n")))))

;;;; 5.4: a file whose buffer is open, deleted during a call

(ert-deftest ai-chat-agent-test-deleted-open-buffer-is-reviewed ()
  "5.4, E2, V2: a file whose buffer is open and unmodified, deleted by the agent
during a call (pre hook, delete-file, post hook): B shows an empty file and one
unit holds every original line."
  (ai-chat-test-with-layout "l1\nl2\nl3\n"
    (should-not (buffer-modified-p buffer))
    (ai-chat-agent-test--play-delete file)
    (should-not (file-exists-p file))
    (should (eq (find-buffer-visiting file) buffer))
    (ai-chat-agent-test--should-review file "l1\nl2\nl3\n" "" '((undecided "l1\nl2\nl3\n" "")))
    (ai-chat-test-in-review file
      (should (= (point-min) (point-max))))
    (should (equal (ai-chat-hook-pending-files) (list file)))))

(ert-deftest ai-chat-agent-test-deleted-open-buffer-take-kills-it ()
  "5.4, K1, U9: taking the deletion of a file whose buffer was open leaves it
deleted, and B is killed after a timer tick; finishing asks no \"changed on disk\"."
  (ai-chat-test-with-layout "l1\nl2\nl3\n"
    (ai-chat-agent-test--play-delete file)
    (ai-chat-test-in-review file
      (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
      (ai-chat-diff-finish))
    (should (ai-chat-agent-test--killed-p file))
    (should-not (file-exists-p file))
    (should-not (ai-chat-hook-pending-files))))

(ert-deftest ai-chat-agent-test-deleted-open-buffer-keep-writes-it-back ()
  "5.4, K1, U9: keeping the original of a file whose buffer was open writes the
file back; B shows it unmodified; finishing asks no \"changed on disk\"."
  (ai-chat-test-with-layout "l1\nl2\nl3\n"
    (ai-chat-agent-test--play-delete file)
    (ai-chat-test-in-review file
      (ai-chat-test-decide-unit 0 #'ai-chat-diff-keep)
      (ai-chat-diff-finish))
    (should (equal (ai-chat-test-disk file) "l1\nl2\nl3\n"))
    (should (eq (find-buffer-visiting file) buffer))
    (with-current-buffer buffer
      (ai-chat-test-check)
      (should-not ai-chat-diff--state)
      (should (equal (ai-chat-test-text) "l1\nl2\nl3\n"))
      (should-not (buffer-modified-p)))))

(ert-deftest ai-chat-agent-test-deleted-open-buffer-reject-writes-it-back ()
  "5.4, K1, U10: rejecting the deletion of a file whose buffer was open writes
the file back with B unmodified."
  (ai-chat-test-with-layout "l1\nl2\n"
    (ai-chat-agent-test--play-delete file)
    (ai-chat-test-in-review file (ai-chat-diff-quit))
    (should (equal (ai-chat-test-disk file) "l1\nl2\n"))
    (with-current-buffer buffer
      (should-not (buffer-modified-p))
      (should (equal (ai-chat-test-text) "l1\nl2\n")))))

;;;; 5.4: an empty file made or deleted is not reviewed

(ert-deftest ai-chat-agent-test-deleted-empty-file-not-reviewed ()
  "5.4: deleting an empty file is not reviewed: no review buffer, nothing pending,
the file stays deleted."
  (ai-chat-test-with-layout "x\n"
    (ai-chat-agent-test-with-siblings ((gone ""))
      (ai-chat-agent-test--play-delete gone)
      (should-not (file-exists-p gone))
      (should-not (seq-some (lambda (b) (buffer-local-value 'ai-chat-diff--state b)) (buffer-list)))
      (should-not (ai-chat-diff-review-buffers))
      (should-not (ai-chat-hook-pending-files))
      (should-not (ai-chat-test-note-texts)))))

(ert-deftest ai-chat-agent-test-deleted-empty-open-buffer-not-reviewed ()
  "5.4: deleting an empty file whose buffer is open is not reviewed either."
  (ai-chat-test-with-layout ""
    (ai-chat-agent-test--play-delete file)
    (should-not (file-exists-p file))
    (should-not (ai-chat-diff-review-buffers))
    (should-not (ai-chat-hook-pending-files))))

(ert-deftest ai-chat-agent-test-new-empty-file-not-reviewed ()
  "5.4: making an empty file is not reviewed: no review buffer, nothing pending,
the file stays as the agent left it."
  (ai-chat-agent-test-each-tool tool '(claude-write copilot-create copilot-write)
    (ai-chat-test-with-layout "x\n"
      (ai-chat-agent-test-with-siblings ((new nil))
        (ai-chat-agent-test--play-new tool new "")
        (should (equal (ai-chat-test-disk new) ""))
        (should-not (ai-chat-diff-review-buffers))
        (should-not (ai-chat-hook-pending-files))
        (should-not (ai-chat-test-note-texts))))))

(provide 'ai-chat-agent-test)
;;; ai-chat-agent-test.el ends here
