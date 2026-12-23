;;; ai-chat-hook-test.el --- Tests for the agents' hooks -*- lexical-binding: t; -*-

;;; Commentary:

;; Reading Claude Code and Copilot CLI tool calls, answering them, and
;; the way from bin/ai-chat-hook to a review in Emacs and back.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat-hook)
(require 'ai-chat)

;;;; Claude Code

(ert-deftest ai-chat-test-claude-edit ()
  (ai-chat-test-with-file "a = 1\nb = 2\n"
    (let* ((input `((tool_name . "Edit")
                    (tool_input . ((file_path . ,file) (old_string . "b = 2")
                                   (new_string . "b = 3") (replace_all . :false)))))
           (change (ai-chat-hook--claude-read input)))
      (should (equal (plist-get change :proposed) "a = 1\nb = 3\n"))
      ;; Accepting all of it lets the call through unchanged.
      (should-not (map-nested-elt (ai-chat-hook--claude-allow change "a = 1\nb = 3\n")
                                  '(hookSpecificOutput updatedInput)))
      ;; Accepting part of it rewrites the whole file to that part.
      (let ((updated (map-nested-elt (ai-chat-hook--claude-allow change "a = 9\nb = 2\n")
                                     '(hookSpecificOutput updatedInput))))
        (should (equal (map-elt updated 'old_string) "a = 1\nb = 2\n"))
        (should (equal (map-elt updated 'new_string) "a = 9\nb = 2\n")))
      (should (equal (map-nested-elt (ai-chat-hook--claude-deny change)
                                     '(hookSpecificOutput permissionDecision))
                     "deny")))))

(ert-deftest ai-chat-test-claude-edit-not-found ()
  (ai-chat-test-with-file "a = 1\n"
    (should-not (ai-chat-hook--claude-read
                 `((tool_name . "Edit")
                   (tool_input . ((file_path . ,file) (old_string . "zzz") (new_string . "y"))))))))

(ert-deftest ai-chat-test-claude-settings ()
  (let ((settings (json-parse-string (ai-chat-hook-claude-settings) :object-type 'alist)))
    (should (string-match-p "ai-chat-hook' claude\\'\\|ai-chat-hook claude\\'"
                            (map-nested-elt (aref (map-nested-elt
                                                   (aref (map-nested-elt settings '(hooks PreToolUse)) 0)
                                                   '(hooks))
                                                  0)
                                            '(command))))))

;;;; Copilot CLI

(defconst ai-chat-test-patch
  "*** Begin Patch
*** Update File: calc.py
@@
-def add(a, b):
-    return a + b
+def add(a, b):
+    return a + b + 0
*** End Patch")

(ert-deftest ai-chat-test-parse-patch ()
  (should (equal (ai-chat-hook--parse-patch ai-chat-test-patch)
                 '(update "calc.py" (("" ("def add(a, b):" "    return a + b")
                                         ("def add(a, b):" "    return a + b + 0"))))))
  (should-not (ai-chat-hook--parse-patch "*** Begin Patch\n*** Delete File: x\n*** End Patch")))

(ert-deftest ai-chat-test-patch-with-empty-lines ()
  "Empty lines inside a hunk are empty context lines, as when appending a section."
  (let* ((original "# A\n\ntext a\n\n## B\n\ntext b\n")
         (patch "*** Begin Patch\n*** Update File: f.md\n@@\n ## B\n\n text b\n+\n+## C\n+\n+text c\n*** End Patch\n")
         (parsed (ai-chat-hook--parse-patch patch)))
    (should parsed)
    (should (equal (ai-chat-hook--apply-hunks original (nth 2 parsed))
                   "# A\n\ntext a\n\n## B\n\ntext b\n\n## C\n\ntext c\n"))))

(ert-deftest ai-chat-test-apply-hunks ()
  (should (equal (ai-chat-hook--apply-hunks "x\ny\nz\n" '(("" ("y") ("Y"))))
                 "x\nY\nz\n"))
  (should-not (ai-chat-hook--apply-hunks "x\n" '(("" ("missing") ("y"))))))

(ert-deftest ai-chat-test-make-patch-round-trip ()
  "The patch made for the accepted text turns the original into it."
  (let* ((original "a\nb\nc\n") (final "a\nB\nc\n")
         (parsed (ai-chat-hook--parse-patch
                  (ai-chat-hook--make-patch 'update "f" original final))))
    (should (equal (ai-chat-hook--apply-hunks original (nth 2 parsed)) final))))

(ert-deftest ai-chat-test-copilot-apply-patch ()
  (ai-chat-test-with-file "def add(a, b):\n    return a + b\n"
    (let* ((patch (replace-regexp-in-string "calc\\.py" (file-name-nondirectory file)
                                            ai-chat-test-patch))
           (input `((toolName . "apply_patch") (toolArgs . ,patch)
                    (cwd . ,(file-name-directory file))))
           (change (ai-chat-hook--copilot-read input)))
      (should (equal (plist-get change :proposed) "def add(a, b):\n    return a + b + 0\n"))
      (should (equal (ai-chat-hook--copilot-allow change (plist-get change :proposed))
                     '((permissionDecision . "allow"))))
      (let ((modified (map-elt (ai-chat-hook--copilot-allow change "def add(a, b):\n    return 0\n")
                               'modifiedArgs)))
        (should (stringp modified))
        (should (equal (ai-chat-hook--apply-hunks
                        "def add(a, b):\n    return a + b\n"
                        (nth 2 (ai-chat-hook--parse-patch modified)))
                       "def add(a, b):\n    return 0\n"))))))

(ert-deftest ai-chat-test-copilot-edit ()
  (ai-chat-test-with-file "x = 1\n"
    (let* ((input `((toolName . "edit")
                    (toolArgs . ,(json-serialize `((path . ,file) (old_str . "x = 1") (new_str . "x = 2"))))))
           (change (ai-chat-hook--copilot-read input)))
      (should (equal (plist-get change :proposed) "x = 2\n"))
      (should (equal (map-elt (map-elt (ai-chat-hook--copilot-allow change "x = 3\n") 'modifiedArgs)
                              'new_str)
                     "x = 3\n")))))

;;;; After the call

(ert-deftest ai-chat-test-refresh-changed-buffer ()
  "A buffer whose file an agent changed without a review shows the new text."
  (ai-chat-test-with-file "x = 1\n"
    (let ((buffer (find-file-noselect file)))
      (sleep-for 1.1)                   ; a later modification time
      (with-temp-file file (insert "x = 2\n"))
      (ai-chat-hook--refresh-buffers)
      (should (equal (with-current-buffer buffer (buffer-string)) "x = 2\n")))))

(ert-deftest ai-chat-test-note-after-partial-acceptance ()
  "Only an edit accepted in part gets a note, and only once."
  (let ((directory (make-temp-file "ai-chat-test" t))
        (adapter (ai-chat-hook-adapter 'copilot))
        (input '((toolCallId . "call-1")))
        (change '(:file "/p/calc.py" :proposed "x = 2\n")))
    (unwind-protect
        (cl-flet ((after ()
                    (let ((coding-system-for-write 'utf-8-unix))
             (with-temp-file (expand-file-name "request.json" directory)
                      (insert (json-serialize input))))
                    (ai-chat-hook--after 'copilot directory)
                    (prog1 (ai-chat-hook-file-text (expand-file-name "response.json" directory))
                      (delete-file (expand-file-name "response.json" directory)))))
          (ai-chat-hook--remember-partial adapter input change "x = 2\n")
          (should (equal (after) ""))
          (ai-chat-hook--remember-partial adapter input change "x = 1\n")
          (should (string-match-p "accepted only part of it"
                                  (map-elt (json-parse-string (after) :object-type 'alist)
                                           'additionalContext)))
          (should (equal (after) "")))
      (delete-directory directory t))))

;;;; More Claude Code tool calls

(defun ai-chat-hook-test-claude (tool args)
  "A Claude Code hook input for TOOL with ARGS."
  `((hook_event_name . "PreToolUse") (tool_name . ,tool) (tool_input . ,args)
    (tool_use_id . "toolu_1")))

(ert-deftest ai-chat-hook-test-claude-write ()
  (ai-chat-test-with-file "old\n"
    (let ((change (ai-chat-hook--claude-read
                   (ai-chat-hook-test-claude "Write" `((file_path . ,file) (content . "new\n"))))))
      (should (equal (plist-get change :original) "old\n"))
      (should (equal (plist-get change :proposed) "new\n"))
      (should (equal (map-nested-elt (ai-chat-hook--claude-allow change "partly\n")
                                     '(hookSpecificOutput updatedInput content))
                     "partly\n")))))

(ert-deftest ai-chat-hook-test-claude-multi-edit ()
  (ai-chat-test-with-file "a\nb\nc\n"
    (let ((change (ai-chat-hook--claude-read
                   (ai-chat-hook-test-claude
                    "MultiEdit" `((file_path . ,file)
                                  (edits . [((old_string . "a") (new_string . "A"))
                                            ((old_string . "c") (new_string . "C"))]))))))
      (should (equal (plist-get change :proposed) "A\nb\nC\n"))
      (let ((edits (map-nested-elt (ai-chat-hook--claude-allow change "A\nb\nc\n")
                                   '(hookSpecificOutput updatedInput edits))))
        (should (= (length edits) 1))
        (should (equal (map-elt (aref edits 0) 'old_string) "a\nb\nc\n"))
        (should (equal (map-elt (aref edits 0) 'new_string) "A\nb\nc\n"))))))

(ert-deftest ai-chat-hook-test-claude-edit-variants ()
  (ai-chat-test-with-file "x x\n"
    ;; replace_all
    (should (equal (plist-get (ai-chat-hook--claude-read
                               (ai-chat-hook-test-claude
                                "Edit" `((file_path . ,file) (old_string . "x") (new_string . "y")
                                         (replace_all . t))))
                              :proposed)
                   "y y\n"))
    ;; Not unique without replace_all: nothing to review.
    (should-not (ai-chat-hook--claude-read
                 (ai-chat-hook-test-claude
                  "Edit" `((file_path . ,file) (old_string . "x") (new_string . "y")))))
    ;; Not an edit.
    (should-not (ai-chat-hook--claude-read
                 (ai-chat-hook-test-claude "Bash" '((command . "ls")))))))

;;;; More Copilot CLI tool calls

(defun ai-chat-hook-test-copilot (tool args &optional cwd)
  "A Copilot CLI hook input for TOOL with ARGS in CWD."
  `((toolName . ,tool) (toolArgs . ,args) (toolCallId . "call_1")
    (cwd . ,(or cwd default-directory))))

(ert-deftest ai-chat-hook-test-patch-several-hunks-with-anchors ()
  (let* ((original "def a():\n    return 1\n\n\ndef b():\n    return 1\n")
         (patch (concat "*** Begin Patch\n*** Update File: f.py\n"
                        "@@ def a():\n-    return 1\n+    return 2\n"
                        "@@ def b():\n-    return 1\n+    return 3\n*** End Patch"))
         (parsed (ai-chat-hook--parse-patch patch)))
    (should (equal (ai-chat-hook--apply-hunks original (nth 2 parsed))
                   "def a():\n    return 2\n\n\ndef b():\n    return 3\n"))))

(ert-deftest ai-chat-hook-test-patch-unsupported ()
  (should-not (ai-chat-hook--parse-patch
               "*** Begin Patch\n*** Update File: a\n@@\n-x\n+y\n*** Update File: b\n@@\n-x\n+y\n*** End Patch"))
  (should-not (ai-chat-hook--parse-patch "*** Begin Patch\n*** Delete File: a\n*** End Patch"))
  (should-not (ai-chat-hook--parse-patch
               "*** Begin Patch\n*** Update File: a\n*** Move to: b\n@@\n-x\n+y\n*** End Patch"))
  (should-not (ai-chat-hook--parse-patch "not a patch")))

(ert-deftest ai-chat-hook-test-apply-hunks-edges ()
  ;; At the end of a file without a final newline.
  (should (equal (ai-chat-hook--apply-hunks "a\nb" '(("" ("b") ("B")))) "a\nB"))
  ;; A hunk that removes every line leaves an empty file.
  (should (equal (ai-chat-hook--apply-hunks "a\n" '(("" ("a") ()))) ""))
  (should (equal (ai-chat-hook--apply-hunks "a\nb" '(("" ("a" "b") ()))) ""))
  ;; Hunks apply in order, after one another.
  (should (equal (ai-chat-hook--apply-hunks "x\ny\nx\n" '(("" ("x") ("1")) ("" ("x") ("2"))))
                 "1\ny\n2\n")))

(ert-deftest ai-chat-hook-test-make-patch-add ()
  (let ((parsed (ai-chat-hook--parse-patch (ai-chat-hook--make-patch 'add "n.txt" "" "a\nb\n"))))
    (should (eq (car parsed) 'add))
    (should (equal (nth 2 (car (nth 2 parsed))) '("a" "b")))))

(ert-deftest ai-chat-hook-test-copilot-tools ()
  (ai-chat-test-with-file "x = 1\n"
    (let ((cwd (file-name-directory file))
          (name (file-name-nondirectory file)))
      ;; A relative path in a patch is read from the working directory.
      (should (equal (plist-get (ai-chat-hook--copilot-read
                                 (ai-chat-hook-test-copilot
                                  "apply_patch"
                                  (format "*** Begin Patch\n*** Update File: %s\n@@\n-x = 1\n+x = 2\n*** End Patch" name)
                                  cwd))
                                :proposed)
                     "x = 2\n"))
      ;; Arguments given as an object holding the patch.
      (should (plist-get (ai-chat-hook--copilot-read
                          (ai-chat-hook-test-copilot
                           "apply_patch"
                           `((patch . ,(format "*** Begin Patch\n*** Update File: %s\n@@\n-x = 1\n+x = 2\n*** End Patch" file)))))
                         :proposed))
      ;; create
      (let ((change (ai-chat-hook--copilot-read
                     (ai-chat-hook-test-copilot "create" (json-serialize `((path . ,file) (file_text . "y\n")))))))
        (should (equal (plist-get change :proposed) "y\n"))
        (should (equal (map-nested-elt (ai-chat-hook--copilot-allow change "z\n") '(modifiedArgs file_text))
                       "z\n")))
      ;; A patch that does not fit the file, and tools that do not edit.
      (should-not (ai-chat-hook--copilot-read
                   (ai-chat-hook-test-copilot
                    "apply_patch" (format "*** Begin Patch\n*** Update File: %s\n@@\n-nope\n+x\n*** End Patch" file))))
      (should-not (ai-chat-hook--copilot-read (ai-chat-hook-test-copilot "bash" "ls")))
      (should-not (ai-chat-hook--copilot-read (ai-chat-hook-test-copilot "view" (json-serialize `((path . ,file)))))))))

;;;; Answering through Emacs

(defmacro ai-chat-hook-test-with-request--agent (agent input &rest body)
  "Like `ai-chat-hook-test-with-request', with AGENT evaluated."
  (declare (indent 2) (debug t))
  `(let ((directory (make-temp-file "ai-chat-hook-test" t)))
     (unwind-protect
         (cl-flet ((response ()
                     (let ((file (expand-file-name "response.json" directory)))
                       (and (file-exists-p file) (ai-chat-hook-file-text file)))))
           (let ((coding-system-for-write 'utf-8-unix))
             (with-temp-file (expand-file-name "request.json" directory)
             (insert (json-serialize ,input))))
           (let ((ai-chat-hook-review-style 'each)) (ai-chat-hook--review ,agent directory))
           ,@body)
       (delete-directory directory t))))

(defmacro ai-chat-hook-test-with-request (agent input &rest body)
  "Hand INPUT to the hook adapter AGENT as bin/ai-chat-hook would, then run BODY.
In BODY, `directory' is the exchange directory and (response) reads the answer."
  (declare (indent 2) (debug t))
  `(let ((directory (make-temp-file "ai-chat-hook-test" t)))
     (unwind-protect
         (cl-flet ((response ()
                     (let ((file (expand-file-name "response.json" directory)))
                       (and (file-exists-p file) (ai-chat-hook-file-text file)))))
           (let ((coding-system-for-write 'utf-8-unix))
             (with-temp-file (expand-file-name "request.json" directory)
             (insert (json-serialize ,input))))
           (let ((ai-chat-hook-review-style 'each)) (ai-chat-hook--review ',agent directory))
           ,@body)
       (delete-directory directory t))))

(ert-deftest ai-chat-hook-test-review-claude-take-all ()
  (ai-chat-test-with-file "a\nb\n"
    (ai-chat-hook-test-with-request claude
        (ai-chat-hook-test-claude "Edit" `((file_path . ,file) (old_string . "b") (new_string . "B")))
      (should-not (response))
      (with-current-buffer (find-buffer-visiting file)
        (should ai-chat-diff-mode)
        (ai-chat-diff-accept)
        (ai-chat-diff-finish))
      (let ((answer (json-parse-string (response) :object-type 'alist)))
        (should (equal (map-nested-elt answer '(hookSpecificOutput permissionDecision)) "allow"))
        (should-not (map-nested-elt answer '(hookSpecificOutput updatedInput)))))))

(ert-deftest ai-chat-hook-test-review-claude-partial-then-note ()
  (ai-chat-test-with-file "a\nb\n"
    (ai-chat-hook-test-with-request claude
        (ai-chat-hook-test-claude "Write" `((file_path . ,file) (content . "A\nB\n")))
      (with-current-buffer (find-buffer-visiting file)
        (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
        (ai-chat-test-decide-unit 1 #'ai-chat-diff-keep)
        (ai-chat-diff-finish))
      (should (equal (map-nested-elt (json-parse-string (response) :object-type 'alist)
                                     '(hookSpecificOutput updatedInput content))
                     "A\nb\n")))
    ;; After the call, the agent is told it got only part of its edit.
    (ai-chat-hook-test-with-request claude '((tool_use_id . "toolu_1"))
      (delete-file (expand-file-name "response.json" directory))
      (ai-chat-hook--after 'claude directory)
      (should (string-match-p "accepted only part"
                              (map-nested-elt (json-parse-string (response) :object-type 'alist)
                                              '(hookSpecificOutput additionalContext)))))))

(ert-deftest ai-chat-hook-test-review-copilot-reject ()
  (ai-chat-test-with-file "x\n"
    (ai-chat-hook-test-with-request copilot
        (ai-chat-hook-test-copilot "create" (json-serialize `((path . ,file) (file_text . "y\n"))))
      (with-current-buffer (find-buffer-visiting file)
        (ai-chat-diff-quit))
      (let ((answer (json-parse-string (response) :object-type 'alist)))
        (should (equal (map-elt answer 'permissionDecision) "deny"))
        (should (map-elt answer 'permissionDecisionReason))))))

(ert-deftest ai-chat-hook-test-review-passes-what-it-cannot-show ()
  "A call that is not a file edit gets no decision; an edit of a file with
unsaved changes is refused, with the reason."
  (ai-chat-hook-test-with-request claude (ai-chat-hook-test-claude "Bash" '((command . "ls")))
    (should (equal (response) "")))
  (ai-chat-test-with-file "x\n"
    (with-current-buffer (find-file-noselect file) (insert "unsaved"))
    (ai-chat-hook-test-with-request claude
        (ai-chat-hook-test-claude "Write" `((file_path . ,file) (content . "y\n")))
      (should (string-match-p "\"deny\".*unsaved changes" (response))))
    (with-current-buffer (find-buffer-visiting file) (set-buffer-modified-p nil))))

(ert-deftest ai-chat-hook-test-request-answers-at-once ()
  "The entry point returns at once and reviews from a timer."
  (ai-chat-hook-test-with-request claude (ai-chat-hook-test-claude "Bash" '((command . "ls")))
    (delete-file (expand-file-name "response.json" directory))
    (should (eq (ai-chat-hook-request "claude" directory) t))
    (should-not (response))
    (sit-for 0.1)
    (should (equal (response) ""))))

;;;; G. Claude Code: more boundaries

(ert-deftest ai-chat-hook-test-claude-edit-boundaries ()
  (ai-chat-test-with-file "a\nb\n"
    (cl-flet ((proposed (args)
                (plist-get (ai-chat-hook--claude-read
                            (ai-chat-hook-test-claude "Edit" (cons `(file_path . ,file) args)))
                           :proposed)))
      (should (equal (proposed '((old_string . "a\n") (new_string . ""))) "b\n"))
      (should (equal (proposed '((old_string . "b\n") (new_string . "b\nc\n"))) "a\nb\nc\n"))
      (should-not (proposed '((old_string . "") (new_string . "x"))))
      (should-not (proposed '((old_string . "zzz") (new_string . "x")))))))

(ert-deftest ai-chat-hook-test-claude-write-new-file-is-not-reviewed ()
  "A new file has no buffer to show the change in: the agent asks as usual."
  (let ((file (expand-file-name "ai-chat-new-file.txt" temporary-file-directory)))
    (ignore-errors (delete-file file))
    (ai-chat-hook-test-with-request claude
        (ai-chat-hook-test-claude "Write" `((file_path . ,file) (content . "x\n")))
      (should (equal (response) "")))
    (should-not (file-exists-p file))))

(ert-deftest ai-chat-hook-test-claude-multi-edit-that-does-not-fit ()
  (ai-chat-test-with-file "a\n"
    (should-not (ai-chat-hook--claude-read
                 (ai-chat-hook-test-claude
                  "MultiEdit" `((file_path . ,file)
                                (edits . [((old_string . "a") (new_string . "b"))
                                          ((old_string . "a") (new_string . "c"))])))))))

(ert-deftest ai-chat-hook-test-claude-settings-hooks ()
  (let* ((settings (json-parse-string (ai-chat-hook-claude-settings) :object-type 'alist))
         (before (aref (map-nested-elt settings '(hooks PreToolUse)) 0))
         (after (aref (map-nested-elt settings '(hooks PostToolUse)) 0)))
    (should (equal (map-elt before 'matcher) "Edit|Write|MultiEdit|Bash"))
    (should (equal (map-elt after 'matcher) "*"))
    (should (string-suffix-p " claude post" (map-elt (aref (map-elt after 'hooks) 0) 'command)))
    (should (string-suffix-p " claude failed"
                             (map-elt (aref (map-elt (aref (map-nested-elt
                                                            settings '(hooks PostToolUseFailure)) 0)
                                                     'hooks) 0)
                                      'command)))
    (should (= (map-elt (aref (map-elt before 'hooks) 0) 'timeout) ai-chat-hook-timeout))))

;;;; H. Copilot CLI: more boundaries

(ert-deftest ai-chat-hook-test-patch-end-of-file-marker ()
  (let ((parsed (ai-chat-hook--parse-patch
                 "*** Begin Patch\n*** Update File: f\n@@\n-last\n+LAST\n*** End of File\n*** End Patch\n")))
    (should (equal (ai-chat-hook--apply-hunks "first\nlast\n" (nth 2 parsed)) "first\nLAST\n"))))

(ert-deftest ai-chat-hook-test-patch-anchor-chooses-the-right-place ()
  "With the same lines twice, the @@ anchor picks the second."
  (let ((parsed (ai-chat-hook--parse-patch
                 "*** Begin Patch\n*** Update File: f\n@@ def b():\n-    return 1\n+    return 2\n*** End Patch")))
    (should (equal (ai-chat-hook--apply-hunks "def a():\n    return 1\ndef b():\n    return 1\n"
                                              (nth 2 parsed))
                   "def a():\n    return 1\ndef b():\n    return 2\n"))))

(ert-deftest ai-chat-hook-test-copilot-json-string-and-absolute-path ()
  (ai-chat-test-with-file "x\n"
    (let ((change (ai-chat-hook--copilot-read
                   (ai-chat-hook-test-copilot
                    "apply_patch"
                    (json-serialize `((patch . ,(format "*** Begin Patch\n*** Update File: %s\n@@\n-x\n+y\n*** End Patch" file))))
                    "/somewhere/else/"))))
      (should (equal (plist-get change :file) file))
      (should (equal (plist-get change :proposed) "y\n"))
      ;; Taking part writes a whole-file patch back as an object, as it came.
      (let ((modified (map-elt (ai-chat-hook--copilot-allow change "z\n") 'modifiedArgs)))
        (should (listp modified))
        (should (string-match-p "^\\+z$" (map-elt modified 'patch)))))))

(ert-deftest ai-chat-hook-test-copilot-deny-reasons ()
  (should (equal (map-elt (ai-chat-hook--copilot-deny nil) 'permissionDecisionReason)
                 ai-chat-hook-rejection-reason))
  (should (equal (map-elt (ai-chat-hook--copilot-deny nil "why") 'permissionDecisionReason) "why"))
  (should (equal (map-nested-elt (ai-chat-hook--claude-deny nil "why")
                                 '(hookSpecificOutput permissionDecisionReason))
                 "why")))

;;;; I. Shell commands that write files

(ert-deftest ai-chat-hook-test-shell-writes-policies ()
  "Refuse (the default), ask, or let through, for both agents."
  (should (eq (default-value 'ai-chat-hook-shell-writes) 'refuse))
  (dolist (case `((claude ,(ai-chat-hook-test-claude "Bash" '((command . "echo x > f"))))
                  (copilot ,(ai-chat-hook-test-copilot "bash" "echo x > f"))))
    (dolist (policy '(refuse ask nil))
      (let ((ai-chat-hook-shell-writes policy))
        (ai-chat-hook-test-with-request--agent (car case) (cadr case)
          (let* ((text (response))
                 (answer (and (not (string-empty-p text)) (json-parse-string text :object-type 'alist)))
                 (decision (or (map-elt answer 'permissionDecision)
                               (map-nested-elt answer '(hookSpecificOutput permissionDecision)))))
            (pcase policy
              ('refuse (should (equal decision "deny")))
              ('ask (should (equal decision "ask"))
                    (should (string-match-p "will not be reviewed" text)))
              (_ (should (equal text ""))))))))))

(defun ai-chat-hook-test-decision (agent input)
  "The decision the hook of AGENT answers INPUT with, or nil for none."
  (ai-chat-hook-test-with-request--agent agent input
    (let ((text (response)))
      (and (not (string-empty-p text))
           (let ((answer (json-parse-string text :object-type 'alist)))
             (or (map-elt answer 'permissionDecision)
                 (map-nested-elt answer '(hookSpecificOutput permissionDecision))))))))

(ert-deftest ai-chat-hook-test-shell-policy-matrix ()
  "Every policy, agent and kind of tool call, with the answer each must get."
  (let ((writing "sed -i 's/a/b/' f")
        (reading "grep -n a f"))
    (dolist (policy '(refuse ask nil))
      (let ((ai-chat-hook-shell-writes policy)
            (on-writing (pcase policy ('refuse "deny") ('ask "ask") (_ nil))))
        (ert-info ((format "policy %S" policy))
          ;; Claude: Bash writing, Bash reading, another tool with a command.
          (should (equal (ai-chat-hook-test-decision
                          'claude (ai-chat-hook-test-claude "Bash" `((command . ,writing))))
                         on-writing))
          (should-not (ai-chat-hook-test-decision
                       'claude (ai-chat-hook-test-claude "Bash" `((command . ,reading)))))
          (should-not (ai-chat-hook-test-decision
                       'claude (ai-chat-hook-test-claude "Grep" `((command . ,writing)))))
          ;; Copilot: each shell tool name, each way of passing arguments.
          (dolist (tool '("bash" "shell" "powershell" "run_in_terminal"))
            (dolist (args (list writing (json-serialize `((command . ,writing))) `((command . ,writing))))
              (ert-info ((format "copilot %s %S" tool args))
                (should (equal (ai-chat-hook-test-decision
                                'copilot (ai-chat-hook-test-copilot tool args))
                               on-writing)))))
          (should-not (ai-chat-hook-test-decision
                       'copilot (ai-chat-hook-test-copilot "bash" reading)))
          ;; Not a shell tool, whatever its arguments say.
          (dolist (tool '("view" "bashful" "my_bash" "grep"))
            (should-not (ai-chat-hook-test-decision
                         'copilot (ai-chat-hook-test-copilot tool `((command . ,writing)))))))))))

(ert-deftest ai-chat-hook-test-shell-policy-unknown-value-refuses ()
  "A value that is none of the documented ones is as safe as refusing."
  (let ((ai-chat-hook-shell-writes 'something-else))
    (should (equal (ai-chat-hook-test-decision
                    'claude (ai-chat-hook-test-claude "Bash" '((command . "echo x > f"))))
                   "deny"))))

(ert-deftest ai-chat-hook-test-shell-command-shapes ()
  "Odd command values never break the hook."
  (dolist (command '("" "   " "\n" "日本語 > ファイル.txt" "echo '>' x" "echo \">\"" ">" ">>" "&>"
                     "cmd 2>&1 > out" "a | b | c > d" "(cd x && echo > y)" "echo x >/dev/null 2>&1"))
    (ert-info ((format "%S" command))
      (should (equal (ai-chat-hook-test-decision
                      'claude (ai-chat-hook-test-claude "Bash" `((command . ,command))))
                     (and (ai-chat-hook-file-writing-command-p command) "deny")))))
  ;; A command that is not a string, or missing.
  (dolist (args '(((command . 42)) ((command . :null)) ((other . "x")) ()))
    (should-not (ai-chat-hook-test-decision 'claude (ai-chat-hook-test-claude "Bash" args)))))

(ert-deftest ai-chat-hook-test-quoted-redirect-targets ()
  "Quoted targets come out without quotes, and the search always moves on.
Trimming quotes once reset the search and looped for ever."
  (dolist (case '(("echo x >\"out file\"" "out")
                  ("echo x >'o'" "o")
                  ("echo x > \"a\" ; echo y >> 'b'" "a" "b")
                  ("echo x >\"\"" "")
                  ("echo x > '" "")
                  ("echo '>' x" "")              ; a quoted > still counts
                  ("a >\"1\" >\"2\" >\"3\"" "1" "2" "3")))
    (ert-info ((car case))
      (should (equal (ai-chat-hook--redirect-targets (car case)) (cdr case))))))

(ert-deftest ai-chat-hook-test-shell-quoted-redirections ()
  "Quotes are not told apart: a > in a string counts, which is the safe side."
  (should (ai-chat-hook-file-writing-command-p "echo 'a > b'"))
  (should (ai-chat-hook-file-writing-command-p "echo x >\"out file\""))
  (should-not (ai-chat-hook-file-writing-command-p "echo x 2>&1")))

(defmacro ai-chat-hook-test-with-server (decide &rest body)
  "Run BODY with this Emacs serving bin/ai-chat-hook; DECIDE every review shown."
  (declare (indent 1) (debug t))
  `(let ((server-name (format "ai-chat-test-%d" (emacs-pid)))
         (timer (run-with-timer
                 0.1 0.1
                 (lambda ()
                   (dolist (buffer (buffer-list))
                     (when (buffer-local-value 'ai-chat-diff-mode buffer)
                       (with-current-buffer buffer (funcall ,decide))))))))
     (unwind-protect
         (progn (server-start) ,@body)
       (cancel-timer timer)
       (server-force-delete))))

(ert-deftest ai-chat-hook-test-shell-ask-through-the-script ()
  (let ((ai-chat-hook-shell-writes 'ask))
    (ai-chat-hook-test-with-server #'ignore
      (let ((output (ai-chat-hook-test-run-script
                     (json-serialize (ai-chat-hook-test-claude "Bash" '((command . "sed -i s/a/b/ f"))))
                     (ai-chat-hook-environment))))
        (should (equal (map-nested-elt (json-parse-string output :object-type 'alist)
                                       '(hookSpecificOutput permissionDecision))
                       "ask"))))))

(ert-deftest ai-chat-hook-test-file-writing-commands ()
  (dolist (command '("sed -i 's/a/b/' f.md" "sed -ni.bak 's/a/b/' f" "perl -pi -e 's/a/b/' f"
                     "echo hi > out.txt" "echo hi >> out.txt" "cmd &> out.log" "cmd 1> out"
                     "cmd 2> errors.log" "echo a>b" "cat <<EOF > f.py" "grep x f | tee log"
                     "python3 -c \"open('f', 'w').write('x')\"" "truncate -s 0 f"
                     "echo hi > ./src/f.py"))
    (should (ai-chat-hook-file-writing-command-p command))))

(ert-deftest ai-chat-hook-test-commands-that-write-no-files ()
  (dolist (command (list "sed 's/a/b/' f.md" "ls > /dev/null" "make 2>&1 | tail" "cmd 2>/dev/null"
                         "git diff" "ls -la" "test 1 -gt 0" "grep -n '=' f" "echo done"
                         "cmd > /tmp/out.log" "python3 -c \"open('f').read()\""
                         (concat "cmd > " (expand-file-name "x" temporary-file-directory))))
    (should-not (ai-chat-hook-file-writing-command-p command))))

(ert-deftest ai-chat-hook-test-shell-writes-are-refused ()
  (dolist (case `((claude ,(ai-chat-hook-test-claude "Bash" '((command . "sed -i s/a/b/ f"))))
                  (copilot ,(ai-chat-hook-test-copilot "bash" (json-serialize '((command . "echo x > f")))))
                  (copilot ,(ai-chat-hook-test-copilot "bash" "echo x > f"))))
    (ai-chat-hook-test-with-request--agent (car case) (cadr case)
      (should (string-match-p "Do not change files with shell commands" (response))))))

(ert-deftest ai-chat-hook-test-shell-reads-and-switch-pass ()
  (ai-chat-hook-test-with-request claude (ai-chat-hook-test-claude "Bash" '((command . "ls -la")))
    (should (equal (response) "")))
  (let ((ai-chat-hook-shell-writes nil))
    (ai-chat-hook-test-with-request claude (ai-chat-hook-test-claude "Bash" '((command . "echo x > f")))
      (should (equal (response) ""))))
  ;; Only shell tools are checked.
  (should-not (ai-chat-hook--copilot-shell-command
               (ai-chat-hook-test-copilot "view" (json-serialize '((command . "echo x > f")))))))

;;;; J. After the call and refreshing

(ert-deftest ai-chat-hook-test-a-failed-call-drops-its-note ()
  "The note of a call that failed is neither given nor kept."
  (ai-chat-hook-test-with-request copilot '((toolCallId . "call-1"))
    (delete-file (expand-file-name "response.json" directory))
    (puthash "call-1" "partly accepted" ai-chat-hook--notes)
    (ai-chat-hook--after 'copilot directory t)
    (should (equal (response) ""))
    (should-not (gethash "call-1" ai-chat-hook--notes))))

(ert-deftest ai-chat-hook-test-no-note-for-unknown-calls ()
  (ai-chat-hook-test-with-request copilot '((toolCallId . "never-seen"))
    (delete-file (expand-file-name "response.json" directory))
    (ai-chat-hook--after 'copilot directory)
    (should (equal (response) "")))
  (ai-chat-hook-test-with-request copilot '((toolName . "bash"))
    (delete-file (expand-file-name "response.json" directory))
    (ai-chat-hook--after 'copilot directory)
    (should (equal (response) ""))))

(ert-deftest ai-chat-hook-test-refresh-leaves-reviews-and-unsaved-buffers ()
  (ai-chat-test-with-file "x\n"
    (with-current-buffer (find-file-noselect file) (insert "unsaved "))
    (sleep-for 1.1)
    (with-temp-file file (insert "changed\n"))
    (ai-chat-hook--refresh-buffers)
    (should (equal (with-current-buffer (find-buffer-visiting file) (buffer-string)) "unsaved x\n"))
    (with-current-buffer (find-buffer-visiting file) (set-buffer-modified-p nil)))
  (ai-chat-test-review "x\n" "y\n"
    (sleep-for 1.1)
    (with-temp-file file (insert "changed\n"))
    (ai-chat-hook--refresh-buffers)
    (should ai-chat-diff-mode)
    (should (equal (buffer-string) "y\n"))
    (ai-chat-test-check)))

;;;; J. bin/ai-chat-hook

(defun ai-chat-hook-test-run-script (input environment)
  "Run bin/ai-chat-hook for claude with INPUT on stdin and ENVIRONMENT added.
Return its output once it exits, serving the Emacs server meanwhile."
  (let* ((process-environment (append environment process-environment))
         (output (generate-new-buffer " *ai-chat-hook-test*"))
         (process (make-process :name "ai-chat-hook-test" :buffer output
                                :command (list ai-chat-hook-script "claude")
                                :connection-type 'pipe
                                :sentinel #'ignore)))
    (process-send-string process input)
    (process-send-eof process)
    (let ((deadline (+ (float-time) 20)))
      (while (and (process-live-p process) (< (float-time) deadline))
        (accept-process-output nil 0.05)))
    (prog1 (with-current-buffer output (buffer-string))
      (kill-buffer output))))

(ert-deftest ai-chat-hook-test-script-does-nothing-outside-ai-chat ()
  (let ((process-environment (cons "AI_CHAT_SOCKET" process-environment)))
    (should (equal (ai-chat-hook-test-run-script "{}" nil) ""))))

(ert-deftest ai-chat-hook-test-script-without-emacs ()
  (should (equal (ai-chat-hook-test-run-script
                  "{}" '("AI_CHAT_SOCKET=/nonexistent/ai-chat-socket"))
                 "")))

(ert-deftest ai-chat-hook-test-script-answers ()
  "Through bin/ai-chat-hook: a rejection, a refused shell write, no decision."
  (ai-chat-test-with-file "a\nb\n"
    (ai-chat-hook-test-with-server #'ai-chat-diff-quit
      (let ((environment (ai-chat-hook-environment))
            (ai-chat-hook-review-style 'each))
        (should (equal (map-nested-elt
                        (json-parse-string
                         (ai-chat-hook-test-run-script
                          (json-serialize (ai-chat-hook-test-claude
                                           "Edit" `((file_path . ,file) (old_string . "b")
                                                    (new_string . "B"))))
                          environment)
                         :object-type 'alist)
                        '(hookSpecificOutput permissionDecision))
                       "deny"))
        (should (string-match-p "shell commands"
                                (ai-chat-hook-test-run-script
                                 (json-serialize (ai-chat-hook-test-claude
                                                  "Bash" '((command . "echo x > f"))))
                                 environment)))
        (should (equal (ai-chat-hook-test-run-script
                        (json-serialize (ai-chat-hook-test-claude "Read" `((file_path . ,file))))
                        environment)
                       ""))))
    (should (equal (ai-chat-hook-file-text file) "a\nb\n"))))

(ert-deftest ai-chat-hook-test-script-round-trip ()
  "bin/ai-chat-hook hands a tool call to this Emacs and prints the answer."
  (let ((server-name (format "ai-chat-test-%d" (emacs-pid)))
        (accept (run-with-timer
                 0.1 0.1
                 (lambda ()
                   (dolist (buffer (buffer-list))
                     (when (buffer-local-value 'ai-chat-diff-mode buffer)
                       (with-current-buffer buffer
                         (ai-chat-diff-accept)
                         (ai-chat-diff-finish))))))))
    (unwind-protect
        (ai-chat-test-with-file "a\nb\n"
          (server-start)
          (let ((output (ai-chat-hook-test-run-script
                         (json-serialize (ai-chat-hook-test-claude
                                          "Edit" `((file_path . ,file) (old_string . "b")
                                                   (new_string . "B"))))
                         (ai-chat-hook-environment))))
            (should (equal (map-nested-elt (json-parse-string output :object-type 'alist)
                                           '(hookSpecificOutput permissionDecision))
                           "allow"))))
      (cancel-timer accept)
      (server-force-delete))))

;; The answer from a server over TCP; the hook finds it by its server file.
(ert-deftest ai-chat-hook-test-script-round-trip-over-tcp ()
  "bin/ai-chat-hook reaches a TCP server of this Emacs as well."
  (let* ((server-name (format "ai-chat-tcp-test-%d" (emacs-pid)))
         (server-use-tcp t)
         (server-host "127.0.0.1")
         (server-auth-dir (file-name-as-directory (make-temp-file "ai-chat-auth" t)))
         (accept (run-with-timer
                  0.1 0.1
                  (lambda ()
                    (dolist (buffer (buffer-list))
                      (when (buffer-local-value 'ai-chat-diff-mode buffer)
                        (with-current-buffer buffer
                          (ai-chat-diff-accept)
                          (ai-chat-diff-finish))))))))
    (unwind-protect
        (ai-chat-test-with-file "a\nb\n"
          (let ((environment (ai-chat-hook-environment)))
            (should (member (concat "AI_CHAT_SERVER_FILE=" (expand-file-name server-name server-auth-dir))
                            environment))
            (let ((output (ai-chat-hook-test-run-script
                           (json-serialize (ai-chat-hook-test-claude
                                            "Edit" `((file_path . ,file) (old_string . "b")
                                                     (new_string . "B"))))
                           environment)))
              (should (equal (map-nested-elt (json-parse-string output :object-type 'alist)
                                             '(hookSpecificOutput permissionDecision))
                             "allow")))))
      (cancel-timer accept)
      (server-force-delete)
      (delete-directory server-auth-dir t))))

(ert-deftest ai-chat-hook-test-server-change-is-told ()
  "When the server an agent was given stops, sending to the chat warns."
  (let ((server-name (format "ai-chat-change-test-%d" (emacs-pid)))
        (ai-chat-hook--given-address nil))
    (unwind-protect
        (progn
          (should-not (ai-chat-hook-server-problem))
          (ai-chat-hook-environment)
          (should-not (ai-chat-hook-server-problem))
          (server-force-delete)
          (should (ai-chat-hook-server-problem))
          ;; A server again at the same place: the agent reaches it.
          (ai-chat-hook-environment)
          (should-not (ai-chat-hook-server-problem))
          ;; Under another name, it is told again.
          (let ((server-name (concat server-name "-other")))
            (server-start)
            (should (ai-chat-hook-server-problem))
            (server-force-delete)))
      (when (ai-chat-hook--own-server-p) (server-force-delete)))))

;;;; The waiting message

(defun ai-chat-test--waiting-message (file)
  "The message `ai-chat-hook--tell-waiting' gives for FILE."
  (let (shown)
    (cl-letf (((symbol-function 'message)
               (lambda (format-string &rest args)
                 (when format-string (setq shown (apply #'format-message format-string args))))))
      (ai-chat-hook--tell-waiting file))
    shown))

(ert-deftest ai-chat-test-waiting-message-names-the-bound-key ()
  "W2: the waiting message goes through `substitute-command-keys': with
`ai-chat-review-changes' bound the message names that key."
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c z v") #'ai-chat-review-changes)
    (let* ((overriding-local-map map)
           (message (ai-chat-test--waiting-message "/tmp/dir/some-file.el")))
      (should (string-match-p "some-file\\.el" message))
      (should (string-match-p "C-c z v" message))
      (should-not (string-match-p "M-x" message))
      (should-not (string-match-p "\\\\\\[" message)))))

(ert-deftest ai-chat-test-waiting-message-without-a-key-names-the-command ()
  "W2: with `ai-chat-review-changes' unbound the message says M-x and its name."
  (let ((global (current-global-map)))
    (unwind-protect
        (progn
          (use-global-map (make-sparse-keymap))
          (let* ((overriding-local-map nil)
                 (message (ai-chat-test--waiting-message "/tmp/dir/some-file.el")))
            (should (string-match-p "some-file\\.el" message))
            (should (string-match-p "M-x ai-chat-review-changes" message))
            (should-not (string-match-p "\\\\\\[" message))))
      (use-global-map global))))

(provide 'ai-chat-hook-test)
;;; ai-chat-hook-test.el ends here
