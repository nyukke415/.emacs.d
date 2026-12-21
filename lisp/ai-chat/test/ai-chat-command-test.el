;;; ai-chat-command-test.el --- Conversations and context commands (SPEC 5.5) -*- lexical-binding: t; -*-

;;; Commentary:

;; `ai-chat-new-conversation', `ai-chat-resume', `ai-chat-add-files',
;; `ai-chat-send-compilation', and the keys of `ai-chat-command-map'.
;; No agent is started: `ai-chat--start' and `agent-shell-insert' are
;; stubbed, and so are the questions and the chat window.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)
(require 'compile)
(require 'grep)
(require 'dired)

;;;; Setting up

(defvar ai-chat-command-test--made nil
  "Buffers a test made; `ai-chat-command-test-with-stubs' kills them afterwards.")

(defun ai-chat-command-test--make-buffer (name)
  "A new buffer called NAME, killed when the test ends."
  (let ((buffer (generate-new-buffer name)))
    (push buffer ai-chat-command-test--made)
    buffer))

(defmacro ai-chat-command-test-with-stubs (&rest body)
  "Run BODY in a temporary project with the chat commands' outside stubbed.
Binds `root' (the project directory, also `default-directory'),
`answer' (what `yes-or-no-p' returns; `setq' it), and lists, newest
first: `started' of (BACKEND STRATEGY) that `ai-chat--start' got,
`asked' of the questions, `shown' of the buffers `ai-chat--display'
got, and `sent' of (TEXT SUBMIT QUOTED) that `ai-chat--send' got.
`ai-chat--send' only records; see
`ai-chat-command-test-with-work-context' for the real one."
  (declare (indent 0) (debug t))
  `(let* ((root (file-name-as-directory (make-temp-file "ai-chat-command" t)))
          (default-directory root)
          (ai-chat-command-test--made nil)
          (answer t) started asked shown sent)
     (unwind-protect
         (cl-letf (((symbol-function 'ai-chat--start)
                    (lambda (backend &optional strategy)
                      (push (list backend strategy) started)
                      (ai-chat-command-test--make-buffer "started-chat")))
                   ((symbol-function 'yes-or-no-p)
                    (lambda (prompt) (push prompt asked) answer))
                   ((symbol-function 'ai-chat--display)
                    (lambda (buffer) (push buffer shown) nil))
                   ((symbol-function 'ai-chat--send)
                    (lambda (text &optional submit quoted)
                      (push (list text submit quoted) sent))))
           ,@body)
       (mapc (lambda (buffer) (when (buffer-live-p buffer) (kill-buffer buffer)))
             ai-chat-command-test--made)
       (delete-directory root t))))

(defun ai-chat-command-test--chat (root backend)
  "A chat buffer of BACKEND whose directory is ROOT."
  (let ((buffer (ai-chat-command-test--make-buffer (format "chat-%s" backend))))
    (with-current-buffer buffer
      (setq ai-chat-backend backend
            default-directory root))
    buffer))

(defmacro ai-chat-command-test-with-work-context (&rest body)
  "Run BODY with a chat selected beside a window showing a file's buffer.
Binds `chat'.  `ai-chat--send' is the real one again, with only
agent-shell stubbed (`ai-chat--display' stays stubbed by the caller)."
  (declare (indent 0) (debug t))
  `(let ((chat (ai-chat-command-test--chat default-directory 'claude))
         (work (ai-chat-command-test--make-buffer "work.py"))
         (transient-mark-mode t))
     (save-window-excursion
       (with-current-buffer work
         (insert "x = 1\n")
         (setq buffer-file-name (expand-file-name "work.py" default-directory)))
       (delete-other-windows)
       (switch-to-buffer work)
       (select-window (split-window-right))
       (set-window-buffer (selected-window) chat)
       (unwind-protect
           (cl-letf (((symbol-function 'ai-chat--send) (symbol-function 'ai-chat--send-real))
                     ((symbol-function 'agent-shell-insert) (lambda (&rest _) nil)))
             (with-current-buffer chat ,@body))
         (with-current-buffer work (set-buffer-modified-p nil) (setq buffer-file-name nil))))))

(defconst ai-chat-command-test--real-send (symbol-function 'ai-chat--send)
  "The real `ai-chat--send', kept before any test stubs it.")
(defalias 'ai-chat--send-real ai-chat-command-test--real-send)

(defun ai-chat-command-test--prompt (text)
  "A session/prompt request carrying TEXT."
  `((:method . "session/prompt")
    (:params . ((sessionId . "s") (prompt . [((type . "text") (text . ,text))])))))

(defun ai-chat-command-test--prompt-texts ()
  "The texts the next prompt from the chat in this buffer would carry, `hi' last."
  (mapcar (lambda (block) (map-elt block 'text))
          (map-elt (map-elt (ai-chat--attach-context
                             `((:acp-request . ,(ai-chat-command-test--prompt "hi"))))
                            :params)
                   'prompt)))

;;;; ai-chat-new-conversation, ai-chat-resume (5.5)

(defconst ai-chat-command-test--restarts
  '((ai-chat-new-conversation . new) (ai-chat-resume . prompt))
  "The commands that end a chat and start another, with the strategy each gives.")

(ert-deftest ai-chat-command-test-restart-ends-the-chat-after-asking ()
  "5.5 (C-z C-n, C-z C-p): with a chat of the project, ask to end it; yes ends it
and starts the same agent with strategy `new' / `prompt', and shows it."
  (pcase-dolist (`(,command . ,strategy) ai-chat-command-test--restarts)
    (ert-info ((symbol-name command))
      (ai-chat-command-test-with-stubs
        (let ((old (ai-chat-command-test--chat root 'claude)))
          (funcall command 'claude)
          (should (= (length asked) 1))
          (should (string-match-p "Claude" (car asked)))
          (should-not (buffer-live-p old))
          (should (equal started `((claude ,strategy))))
          (should (= (length shown) 1))
          (should (buffer-live-p (car shown))))))))

(ert-deftest ai-chat-command-test-restart-no-keeps-the-chat ()
  "5.5: answering no is a `user-error', the chat stays alive, nothing is started."
  (pcase-dolist (`(,command . ,_) ai-chat-command-test--restarts)
    (ert-info ((symbol-name command))
      (ai-chat-command-test-with-stubs
        (let ((old (ai-chat-command-test--chat root 'claude)))
          (setq answer nil)
          (should-error (funcall command 'claude) :type 'user-error)
          (should (= (length asked) 1))
          (should (buffer-live-p old))
          (should-not started)
          (should-not shown))))))

(ert-deftest ai-chat-command-test-restart-without-a-chat-asks-nothing ()
  "5.5: with no chat in the project, nothing is asked and the agent starts."
  (pcase-dolist (`(,command . ,strategy) ai-chat-command-test--restarts)
    (ert-info ((symbol-name command))
      (ai-chat-command-test-with-stubs
        (funcall command 'copilot)
        (should-not asked)
        (should (equal started `((copilot ,strategy))))
        (should (= (length shown) 1))))))

(ert-deftest ai-chat-command-test-restart-leaves-other-chats-alone ()
  "5.5: only the project's chat with the chosen agent ends and is asked about;
another agent's chat, and a chat of another directory, are not touched."
  (ai-chat-command-test-with-stubs
    (let* ((copilot (ai-chat-command-test--chat root 'copilot))
           (elsewhere-root (file-name-as-directory (make-temp-file "ai-chat-command-else" t)))
           (elsewhere (ai-chat-command-test--chat elsewhere-root 'claude)))
      (unwind-protect
          (progn
            (ai-chat-new-conversation 'claude)
            (should-not asked)
            (should (buffer-live-p copilot))
            (should (buffer-live-p elsewhere))
            (should (equal started '((claude new)))))
        (delete-directory elsewhere-root t)))))

;;;; ai-chat-add-files (5.5)

(ert-deftest ai-chat-command-test-add-files-mentions-relative-to-the-project ()
  "5.5 (C-z C-f): an @ mention of each file, relative to the project root,
names with spaces or quotes in quotes; put in the input, not submitted, quoted."
  (ai-chat-command-test-with-stubs
    (ai-chat-add-files (list (expand-file-name "a.txt" root)
                             (expand-file-name "sub/b.el" root)
                             (expand-file-name "my file.txt" root)))
    (should (equal sent '(("@a.txt @sub/b.el @\"my file.txt\" " nil t))))))

(ert-deftest ai-chat-command-test-add-files-none-is-an-error ()
  "5.5: no files is a `user-error' and nothing is put in the chat."
  (ai-chat-command-test-with-stubs
    (should-error (ai-chat-add-files nil) :type 'user-error)
    (should-not sent)))

(ert-deftest ai-chat-command-test-add-files-nothing-else-goes-with-the-message ()
  "5.5: after the mentions the message carries nothing else (not the file in the
work window); the message after that carries it again."
  (ai-chat-command-test-with-stubs
    (ai-chat-command-test-with-work-context
      (ai-chat-add-files (list (expand-file-name "a.txt" root)))
      (should (equal (ai-chat-command-test--prompt-texts) '("hi")))
      (should (string-match-p "work\\.py" (car (ai-chat-command-test--prompt-texts)))))))

(defun ai-chat-command-test--dired (root &rest names)
  "A Dired buffer on ROOT holding empty files NAMES."
  (dolist (name names) (write-region "" nil (expand-file-name name root) nil 'silent))
  (let ((buffer (dired-noselect root)))
    (push buffer ai-chat-command-test--made)
    buffer))

(defun ai-chat-command-test--relative (root files)
  "FILES (absolute) relative to ROOT, in order."
  (mapcar (lambda (file) (file-relative-name file root)) files))

(ert-deftest ai-chat-command-test-add-files-takes-the-marked-files-of-dired ()
  "5.5: in Dired the marked files, without asking for any."
  (ai-chat-command-test-with-stubs
    (with-current-buffer (ai-chat-command-test--dired root "a.txt" "b b.txt" "c.txt")
      (dolist (name '("a.txt" "c.txt"))
        (dired-goto-file (expand-file-name name root))
        (dired-mark 1))
      (cl-letf (((symbol-function 'completing-read-multiple)
                 (lambda (&rest _) (ert-fail "asked for files in Dired"))))
        (should (equal (ai-chat-command-test--relative root (ai-chat--files-to-attach))
                       '("a.txt" "c.txt")))))))

(ert-deftest ai-chat-command-test-add-files-takes-the-files-in-the-region-of-dired ()
  "5.5: in Dired with a region, the files on its lines: a region that ends at the
start of a line leaves that line's file out."
  (ai-chat-command-test-with-stubs
    (with-current-buffer (ai-chat-command-test--dired root "a.txt" "b.txt" "c.txt" "d.txt")
      (let ((transient-mark-mode t))
        (dired-goto-file (expand-file-name "a.txt" root))
        (set-mark (line-beginning-position))
        (dired-goto-file (expand-file-name "c.txt" root))
        (beginning-of-line)
        (activate-mark)
        (should (use-region-p))
        (cl-letf (((symbol-function 'completing-read-multiple)
                   (lambda (&rest _) (ert-fail "asked for files in Dired"))))
          (should (equal (ai-chat-command-test--relative root (ai-chat--files-to-attach))
                         '("a.txt" "b.txt"))))))))

(ert-deftest ai-chat-command-test-add-files-reads-files-and-offers-the-current-one ()
  "5.5: outside Dired the files come from `completing-read-multiple', which offers
the current file (relative to the project) as the default."
  (ai-chat-command-test-with-stubs
    (let (call)
      (with-temp-buffer
        (setq buffer-file-name (expand-file-name "sub/cur.txt" root))
        (cl-letf (((symbol-function 'completing-read-multiple)
                   (lambda (&rest args) (setq call args) '("sub/cur.txt" "other.txt"))))
          (should (equal (ai-chat-command-test--relative root (ai-chat--files-to-attach))
                         '("sub/cur.txt" "other.txt"))))
        (set-buffer-modified-p nil)
        (setq buffer-file-name nil))
      (should call)
      (should (string-match-p "sub/cur\\.txt" (car call)))
      ;; completing-read-multiple (PROMPT TABLE PREDICATE REQUIRE-MATCH INITIAL HIST DEF)
      (should (equal (nth 6 call) "sub/cur.txt")))))

(ert-deftest ai-chat-command-test-add-files-no-current-file-no-default ()
  "5.5: with no current file nothing is offered first."
  (ai-chat-command-test-with-stubs
    (let (call)
      (with-temp-buffer
        (cl-letf (((symbol-function 'completing-read-multiple)
                   (lambda (&rest args) (setq call args) nil)))
          (ai-chat--files-to-attach)))
      (should call)
      (should-not (nth 6 call)))))

(ert-deftest ai-chat-command-test-add-files-interactively ()
  "5.5: the command reads the files and puts their mentions in the chat; an empty
answer is a `user-error'."
  (ai-chat-command-test-with-stubs
    (with-temp-buffer
      (cl-letf (((symbol-function 'completing-read-multiple)
                 (lambda (&rest _) '("x/y.txt"))))
        (call-interactively #'ai-chat-add-files))
      (should (equal sent '(("@x/y.txt " nil t))))
      (cl-letf (((symbol-function 'completing-read-multiple) (lambda (&rest _) nil)))
        (should-error (call-interactively #'ai-chat-add-files) :type 'user-error)))))

;;;; ai-chat-send-compilation (5.5)

(defun ai-chat-command-test--compilation (text &optional command mode name)
  "A compilation buffer NAME holding TEXT, which ran COMMAND, in MODE."
  (let ((buffer (ai-chat-command-test--make-buffer (or name "*compilation*"))))
    (with-current-buffer buffer
      (funcall (or mode #'compilation-mode))
      (let ((inhibit-read-only t)) (insert text))
      (setq-local compilation-arguments (list (or command "make test") nil nil nil)))
    buffer))

(defconst ai-chat-command-test--words
  '("alpha" "bravo" "charlie" "delta" "echo" "foxtrot" "golf" "hotel" "india" "juliet")
  "Ten lines of output with no digit in them.")

(defun ai-chat-command-test--output (&optional count)
  "The first COUNT (default all ten) of `ai-chat-command-test--words' as lines."
  (concat (mapconcat #'identity (seq-take ai-chat-command-test--words (or count 10)) "\n") "\n"))

(defun ai-chat-command-test--quoted-text (sent)
  "The one text in SENT (what `ai-chat--send' got), which must be a quote, not
  submitted."
  (should (= (length sent) 1))
  (pcase-let ((`(,text ,submit ,quoted) (car sent)))
    (should-not submit)
    (should quoted)
    text))

(ert-deftest ai-chat-command-test-compilation-quotes-command-and-name ()
  "5.5 (C-z C-c): the output goes in the chat input with its command and the
buffer's name, not submitted, quoted; short output is quoted whole, with no count."
  (ai-chat-command-test-with-stubs
    (let ((ai-chat-compilation-max-lines 10)
          (buffer (ai-chat-command-test--compilation (ai-chat-command-test--output)
                                                     "make check" nil "*build*")))
      (ai-chat-send-compilation buffer)
      (let ((text (ai-chat-command-test--quoted-text sent)))
        (should (string-match-p "make check" text))
        (should (string-match-p (regexp-quote "*build*") text))
        (dolist (word ai-chat-command-test--words)
          (should (string-match-p (concat "^" word "$") text)))
        (should-not (string-match-p "[0-9]" (replace-regexp-in-string
                                             (regexp-quote "make check") ""
                                             (replace-regexp-in-string (regexp-quote "*build*") "" text))))))))

(ert-deftest ai-chat-command-test-compilation-keeps-the-last-lines-and-counts-the-rest ()
  "5.5: more than `ai-chat-compilation-max-lines' lines: only the last ones, and the
count of the lines left out."
  (ai-chat-command-test-with-stubs
    (let ((ai-chat-compilation-max-lines 3)
          (buffer (ai-chat-command-test--compilation (ai-chat-command-test--output))))
      (ai-chat-send-compilation buffer)
      (let ((text (ai-chat-command-test--quoted-text sent)))
        (dolist (word (last ai-chat-command-test--words 3))
          (should (string-match-p (concat "^" word "$") text)))
        (dolist (word (butlast ai-chat-command-test--words 3))
          (should-not (string-match-p word text)))
        (should (string-match-p "\\b7\\b" text))))))

(ert-deftest ai-chat-command-test-compilation-boundary-of-the-line-limit ()
  "5.5: exactly the limit is quoted whole with no count; one more line leaves one out."
  (ai-chat-command-test-with-stubs
    (let ((ai-chat-compilation-max-lines 4))
      (ai-chat-send-compilation (ai-chat-command-test--compilation (ai-chat-command-test--output 4)
                                                                   "make"))
      (let ((text (ai-chat-command-test--quoted-text sent)))
        (dolist (word (seq-take ai-chat-command-test--words 4))
          (should (string-match-p (concat "^" word "$") text)))
        (should-not (string-match-p "[0-9]" text)))
      (setq sent nil)
      (ai-chat-send-compilation (ai-chat-command-test--compilation (ai-chat-command-test--output 5)
                                                                   "make"))
      (let ((text (ai-chat-command-test--quoted-text sent)))
        (should-not (string-match-p "^alpha$" text))
        (dolist (word (cdr (seq-take ai-chat-command-test--words 5)))
          (should (string-match-p (concat "^" word "$") text)))
        (should (string-match-p "\\b1\\b" text))))))

(ert-deftest ai-chat-command-test-compilation-nothing-else-goes-with-the-message ()
  "5.5: after the quote the message carries nothing else (not the file in the
work window)."
  (ai-chat-command-test-with-stubs
    (ai-chat-command-test-with-work-context
      (ai-chat-send-compilation (ai-chat-command-test--compilation (ai-chat-command-test--output 2)))
      (should (equal (ai-chat-command-test--prompt-texts) '("hi"))))))

(ert-deftest ai-chat-command-test-compilation-this-buffer-else-the-last-used ()
  "5.5: interactively, this buffer when it is a compilation buffer (grep too),
else the last compilation buffer used."
  (ai-chat-command-test-with-stubs
    (let ((first (ai-chat-command-test--compilation "first\n" "cmd1" nil "*first*"))
          (second (ai-chat-command-test--compilation "second\n" "cmd2" #'grep-mode "*second*"))
          (plain (ai-chat-command-test--make-buffer "plain")))
      (save-window-excursion
        (switch-to-buffer first)
        (switch-to-buffer second)
        (switch-to-buffer plain)
        ;; In a compilation buffer: that one, though another was used later.
        (with-current-buffer first (call-interactively #'ai-chat-send-compilation))
        (should (string-match-p "cmd1" (ai-chat-command-test--quoted-text sent)))
        (setq sent nil)
        (with-current-buffer second (call-interactively #'ai-chat-send-compilation))
        (should (string-match-p "cmd2" (ai-chat-command-test--quoted-text sent)))
        (setq sent nil)
        ;; Elsewhere: the last used.
        (with-current-buffer plain (call-interactively #'ai-chat-send-compilation))
        (should (string-match-p "cmd2" (ai-chat-command-test--quoted-text sent)))
        (setq sent nil)
        (switch-to-buffer first)
        (switch-to-buffer plain)
        (with-current-buffer plain (call-interactively #'ai-chat-send-compilation))
        (should (string-match-p "cmd1" (ai-chat-command-test--quoted-text sent)))))))

(ert-deftest ai-chat-command-test-compilation-none-is-an-error ()
  "5.5: with no compilation buffer, a `user-error' and nothing in the chat."
  (ai-chat-command-test-with-stubs
    (with-temp-buffer
      (should-error (call-interactively #'ai-chat-send-compilation) :type 'user-error)
      (should-not sent))))

;;;; Keys (5.5)

(defun ai-chat-command-test--key (keys)
  "The command `ai-chat-command-map' binds to KEYS (a `kbd' string)."
  (lookup-key ai-chat-command-map (kbd keys)))

(ert-deftest ai-chat-command-test-keys-of-conversations-and-files ()
  "5.5: C-z C-n, C-z C-p, C-z C-f and C-z C-v, and the same without control."
  (pcase-dolist (`(,keys . ,command)
                 '(("C-n" . ai-chat-new-conversation) ("n" . ai-chat-new-conversation)
                   ("C-p" . ai-chat-resume) ("p" . ai-chat-resume)
                   ("C-f" . ai-chat-add-files) ("f" . ai-chat-add-files)
                   ("C-v" . ai-chat-review-changes) ("v" . ai-chat-review-changes)))
    (ert-info (keys)
      (should (eq (ai-chat-command-test--key keys) command)))))

(ert-deftest ai-chat-command-test-key-of-the-compilation ()
  "5.5: `o' of the command map is `ai-chat-send-compilation'."
  (should (eq (ai-chat-command-test--key "o") 'ai-chat-send-compilation)))

;;;; ai-chat--restart when starting fails

(ert-deftest ai-chat-command-test-restart-start-quit-keeps-the-chat ()
  "5.5: when starting the new chat is quit (C-g), the old chat is still live and
nothing is shown."
  (ai-chat-command-test-with-stubs
    (let ((old (ai-chat-command-test--chat root 'claude)))
      (cl-letf (((symbol-function 'ai-chat--start) (lambda (&rest _) (signal 'quit nil))))
        (should (eq (condition-case nil (ai-chat--restart 'claude 'new) (quit 'quit)) 'quit)))
      (should (buffer-live-p old))
      (should-not shown))))

(ert-deftest ai-chat-command-test-restart-start-error-keeps-the-chat ()
  "5.5: when starting the new chat fails with an error, the old chat is still
live and nothing is shown."
  (ai-chat-command-test-with-stubs
    (let ((old (ai-chat-command-test--chat root 'claude)))
      (cl-letf (((symbol-function 'ai-chat--start) (lambda (&rest _) (error "No agent-shell"))))
        (should-error (ai-chat--restart 'claude 'new)))
      (should (buffer-live-p old))
      (should-not shown))))

(ert-deftest ai-chat-command-test-restart-success-kills-the-old-and-shows-the-new ()
  "5.5: when starting succeeds, the old chat ends and the new one is shown."
  (ai-chat-command-test-with-stubs
    (let* ((old (ai-chat-command-test--chat root 'claude))
           (new (ai-chat-command-test--make-buffer "new-chat")))
      (cl-letf (((symbol-function 'ai-chat--start) (lambda (&rest _) new)))
        (ai-chat--restart 'claude 'new))
      (should-not (buffer-live-p old))
      (should (buffer-live-p new))
      (should (equal shown (list new))))))

;;;; ai-chat--mention

(ert-deftest ai-chat-command-test-mention-quotes-names-with-spaces ()
  "5.5: a name with spaces is @\"name\"; a plain one is @name."
  (ai-chat-command-test-with-stubs
    (should (equal (ai-chat--mention (expand-file-name "my file.txt" root)) "@\"my file.txt\""))
    (should (equal (ai-chat--mention (expand-file-name "dir x/a b.el" root)) "@\"dir x/a b.el\""))
    (should (equal (ai-chat--mention (expand-file-name "a.txt" root)) "@a.txt"))))

(ert-deftest ai-chat-command-test-mention-double-quote-is-an-error ()
  "5.5: a name with a double quote cannot be a mention: user-error, and
`ai-chat-add-files' then puts nothing in the chat, not even the other files."
  (ai-chat-command-test-with-stubs
    (should-error (ai-chat--mention (expand-file-name "a\"b.txt" root)) :type 'user-error)
    (should-error (ai-chat-add-files (list (expand-file-name "ok.txt" root)
                                           (expand-file-name "a\"b.txt" root)))
                  :type 'user-error)
    (should-not sent)))

;;;; ai-chat--fenced and the compilation quote

(ert-deftest ai-chat-command-test-fenced-uses-a-fence-no-line-can-end ()
  "5.5: ``` normally; a longer fence when a line of the text starts with ```."
  (should (equal (ai-chat--fenced "a\nb") "```\na\nb\n```"))
  (should (equal (ai-chat--fenced "use ```x``` inline") "```\nuse ```x``` inline\n```"))
  (should (equal (ai-chat--fenced "a\n```\nb") "````\na\n```\nb\n````"))
  (should (equal (ai-chat--fenced "```elisp\nx\n```") "````\n```elisp\nx\n```\n````"))
  (should (equal (ai-chat--fenced "````\nx") "`````\n````\nx\n`````"))
  (should (equal (ai-chat--fenced "``\nx") "```\n``\nx\n```")))

(ert-deftest ai-chat-command-test-compilation-with-a-fence-line-is-one-block ()
  "5.5 (C-z C-o): output with a ``` line stays one code block: the fence is longer
than any line's, and appears exactly twice."
  (ai-chat-command-test-with-stubs
    (let ((ai-chat-compilation-max-lines 10))
      (ai-chat-send-compilation (ai-chat-command-test--compilation "one\n```\ntwo\n" "make"))
      (let ((text (ai-chat-command-test--quoted-text sent)))
        (should (string-match-p (regexp-quote "````\none\n```\ntwo\n````") text))
        (should (= (length (seq-filter (lambda (line) (string-prefix-p "````" line))
                                       (split-string text "\n")))
                   2))))))

(ert-deftest ai-chat-command-test-compilation-omitted-format-is-used ()
  "5.5: `ai-chat-compilation-omitted-format' makes the note of the lines left out,
before the quoted lines and inside the code block."
  (ai-chat-command-test-with-stubs
    (let ((ai-chat-compilation-max-lines 3)
          (ai-chat-compilation-omitted-format "<<%d earlier>>\n"))
      (ai-chat-send-compilation (ai-chat-command-test--compilation (ai-chat-command-test--output)))
      (let ((text (ai-chat-command-test--quoted-text sent)))
        (should (string-match-p (regexp-quote "```\n<<7 earlier>>\nhotel\nindia\njuliet\n") text))
        (should-not (string-match-p (regexp-quote "lines before") text))))))

(provide 'ai-chat-command-test)
;;; ai-chat-command-test.el ends here
