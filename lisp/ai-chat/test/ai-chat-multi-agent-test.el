;;; ai-chat-multi-agent-test.el --- Two agents in one project (SPEC 3.5, U17) -*- lexical-binding: t; -*-

;;; Commentary:

;; A Claude chat and a Copilot chat are open in the same project, each
;; agent edits a file, and the user keeps only part of each change.  The
;; note about what was left out is for the agent that made the change: it
;; goes with that agent's next tool call in the project (post hook) or
;; with the next prompt of that agent's chat, whichever comes first, and
;; once.  Never to the other agent, in either place.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)
(require 'ai-chat-agent-test)
(require 'ai-chat-command-test)

(defmacro ai-chat-multi-test-with-project (&rest body)
  "Run BODY in a project of two files `a' and `b' (\"a\\nb\\nc\\nd\\n\" each) with
a Claude chat `claude-chat' and a Copilot chat `copilot-chat' in it, and a
Claude chat `elsewhere-chat' in another project.  `dir' is the project."
  (declare (indent 0) (debug t))
  `(let* ((ai-chat-hook-review-style 'batch)
          (ai-chat-hook-call-timeout 60)
          (ai-chat-attach-context nil)
          (dir (file-name-as-directory (make-temp-file "ai-chat-multi" t)))
          (other (file-name-as-directory (make-temp-file "ai-chat-multi-else" t)))
          (a (expand-file-name "a.txt" dir))
          (b (expand-file-name "b.txt" dir))
          (claude-chat (ai-chat-multi-test--chat dir 'claude))
          (copilot-chat (ai-chat-multi-test--chat dir 'copilot))
          (elsewhere-chat (ai-chat-multi-test--chat other 'claude)))
     (ai-chat-test-reset)
     (ai-chat-test-write-outside a ai-chat-agent-test-text)
     (ai-chat-test-write-outside b ai-chat-agent-test-text)
     (unwind-protect (progn ,@body)
       (mapc #'ai-chat-test-forget-file (list a b))
       (mapc #'kill-buffer (list claude-chat copilot-chat elsewhere-chat))
       (delete-directory dir t)
       (delete-directory other t)
       (ai-chat-test-reset))))

(defun ai-chat-multi-test--chat (directory backend)
  "A chat buffer of BACKEND in DIRECTORY."
  (with-current-buffer (generate-new-buffer (format "chat-%s" backend))
    (setq ai-chat-backend backend
          default-directory directory)
    (current-buffer)))

(defun ai-chat-multi-test--partly-kept (tool file old new directory)
  "Play TOOL changing OLD to NEW (two lines) in FILE, then take the first change
and keep the original of the second, and finish."
  (ai-chat-agent-test--play tool file old new directory)
  (ai-chat-test-in-review file
    (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
    (ai-chat-test-decide-unit 1 #'ai-chat-diff-keep)
    (ai-chat-diff-finish))
  (should-not (ai-chat-hook--review-buffer file)))

(defun ai-chat-multi-test--both-partly-kept (a b dir)
  "Claude changes A and Copilot changes B in DIR; the user keeps part of each."
  (ai-chat-multi-test--partly-kept 'claude-write a "b\nc\n" "B\nC\n" dir)
  (ai-chat-multi-test--partly-kept 'copilot-patch b "c\nd\n" "C\nD\n" dir)
  ;; One note each, made for the agent whose change it is.
  (should (equal (sort (mapcar (lambda (note) (plist-get note :agent)) ai-chat-hook--review-notes)
                       (lambda (x y) (string< (symbol-name x) (symbol-name y))))
                 '(claude copilot))))

(defun ai-chat-multi-test--hook-note (agent dir file)
  "The note in the answer of the post hook of AGENT's call that reads FILE in DIR."
  (let ((answer (ai-chat-test-hook agent (ai-chat-agent-test--read-input agent file dir) "post")))
    (and (consp answer) (ai-chat-agent-test--note agent answer))))

(defun ai-chat-multi-test--prompt-notes (chat)
  "The texts the next prompt in CHAT carries before the message itself."
  (with-current-buffer chat
    (butlast (ai-chat-command-test--prompt-texts))))

(defun ai-chat-multi-test--should-be-about (notes name &optional other)
  "NOTES (a string or a list of strings) names the file NAME and not OTHER."
  (let ((text (if (listp notes) (string-join notes "\n") (or notes ""))))
    (should (string-search name text))
    (when other (should-not (string-search other text)))))

(ert-deftest ai-chat-multi-agent-test-post-hooks-each-get-their-own-note ()
  "3.5: Claude's change to a.txt and Copilot's to b.txt, each partly kept: the post
hook of Claude's next call has the note about a.txt only, Copilot's about b.txt only,
each once; then the chats' prompts have none."
  (ai-chat-multi-test-with-project
    (ai-chat-multi-test--both-partly-kept a b dir)
    ;; Copilot first: it gets b's note, and a's stays for Claude.
    (ai-chat-multi-test--should-be-about (ai-chat-multi-test--hook-note 'copilot dir a) "b.txt" "a.txt")
    (should (= (length ai-chat-hook--review-notes) 1))
    (ai-chat-multi-test--should-be-about (ai-chat-multi-test--hook-note 'claude dir b) "a.txt" "b.txt")
    (should-not ai-chat-hook--review-notes)
    ;; Exactly once.
    (should-not (ai-chat-multi-test--hook-note 'claude dir a))
    (should-not (ai-chat-multi-test--hook-note 'copilot dir b))
    (dolist (chat (list claude-chat copilot-chat elsewhere-chat))
      (should-not (ai-chat-multi-test--prompt-notes chat)))))

(ert-deftest ai-chat-multi-agent-test-prompts-each-get-their-own-note ()
  "3.5, U17: the next prompt of the Claude chat carries the note about a.txt only,
that of the Copilot chat the note about b.txt only, each once; the chat of another
project carries none; then the agents' post hooks have none."
  (ai-chat-multi-test-with-project
    (ai-chat-multi-test--both-partly-kept a b dir)
    (should-not (ai-chat-multi-test--prompt-notes elsewhere-chat))
    (let ((claude (ai-chat-multi-test--prompt-notes claude-chat)))
      (should (= (length claude) 1))
      (ai-chat-multi-test--should-be-about claude "a.txt" "b.txt"))
    (should-not (ai-chat-multi-test--prompt-notes claude-chat))
    (let ((copilot (ai-chat-multi-test--prompt-notes copilot-chat)))
      (should (= (length copilot) 1))
      (ai-chat-multi-test--should-be-about copilot "b.txt" "a.txt"))
    (should-not (ai-chat-multi-test--prompt-notes copilot-chat))
    (should-not ai-chat-hook--review-notes)
    (should-not (ai-chat-multi-test--hook-note 'claude dir a))
    (should-not (ai-chat-multi-test--hook-note 'copilot dir b))))

(ert-deftest ai-chat-multi-agent-test-prompt-of-one-hook-of-the-other ()
  "3.5: whichever comes first takes the note: Claude's chat prompt takes a.txt's
note, so Claude's next call has none, while Copilot's next call has b.txt's and its
chat's prompt then has none."
  (ai-chat-multi-test-with-project
    (ai-chat-multi-test--both-partly-kept a b dir)
    (ai-chat-multi-test--should-be-about (ai-chat-multi-test--prompt-notes claude-chat) "a.txt" "b.txt")
    (should-not (ai-chat-multi-test--hook-note 'claude dir a))
    (ai-chat-multi-test--should-be-about (ai-chat-multi-test--hook-note 'copilot dir b) "b.txt" "a.txt")
    (should-not (ai-chat-multi-test--prompt-notes copilot-chat))
    (should-not ai-chat-hook--review-notes)))

(ert-deftest ai-chat-multi-agent-test-calls-elsewhere-take-nothing ()
  "3.5: a call of either agent in another directory takes no note, and leaves both."
  (ai-chat-multi-test-with-project
    (ai-chat-multi-test--both-partly-kept a b dir)
    (dolist (agent '(claude copilot))
      (should-not (ai-chat-multi-test--hook-note agent other a)))
    (should (= (length ai-chat-hook--review-notes) 2))))

(ert-deftest ai-chat-multi-agent-test-one-agent-two-files ()
  "3.5: Claude changes both files and the user keeps part of each: Claude's next
call in the project (here the one that changes b.txt) takes the note about a.txt,
its chat's next prompt the one about b.txt; the Copilot chat and calls get neither."
  (ai-chat-multi-test-with-project
    (ai-chat-multi-test--partly-kept 'claude-write a "b\nc\n" "B\nC\n" dir)
    (should-not (ai-chat-multi-test--prompt-notes copilot-chat))
    (should-not (ai-chat-multi-test--hook-note 'copilot dir a))
    (should (= (length ai-chat-hook--review-notes) 1))
    (ai-chat-multi-test--partly-kept 'claude-write b "b\nc\n" "B\nC\n" dir)
    ;; The post hook of the call that changed b.txt told Claude about a.txt.
    (ai-chat-multi-test--should-be-about
     (ai-chat-agent-test--note 'claude ai-chat-agent-test-post-answer) "a.txt" "b.txt")
    (should (= (length ai-chat-hook--review-notes) 1))
    (should-not (ai-chat-multi-test--prompt-notes copilot-chat))
    (let ((claude (ai-chat-multi-test--prompt-notes claude-chat)))
      (should (= (length claude) 1))
      (ai-chat-multi-test--should-be-about claude "b.txt" "a.txt"))
    (should-not ai-chat-hook--review-notes)))

(ert-deftest ai-chat-multi-agent-test-same-file-one-after-the-other ()
  "3.5: Claude's change to a.txt is reviewed and partly kept, then Copilot changes
the same file and the user keeps part of that: each agent is told about its own
change only."
  (ai-chat-multi-test-with-project
    (ai-chat-multi-test--partly-kept 'claude-write a "b\nc\n" "B\nC\n" dir)
    ;; a.txt now holds "a B c d".
    (ai-chat-multi-test--partly-kept 'copilot-patch a "c\nd\n" "X\nY\n" dir)
    (should (= (length ai-chat-hook--review-notes) 2))
    (let ((copilot (ai-chat-multi-test--hook-note 'copilot dir b))
          (claude (ai-chat-multi-test--prompt-notes claude-chat)))
      ;; Copilot's note shows its lines (X, Y), Claude's its own (B, C).
      (should (string-match-p "^[-+ ]X" copilot))
      (should-not (string-match-p "[-+]B\\b" copilot))
      (should (= (length claude) 1))
      (should (string-match-p "-C" (car claude)))
      (should-not (string-match-p "^[-+ ]X" (car claude))))
    (should-not ai-chat-hook--review-notes)))

(provide 'ai-chat-multi-agent-test)
;;; ai-chat-multi-agent-test.el ends here
