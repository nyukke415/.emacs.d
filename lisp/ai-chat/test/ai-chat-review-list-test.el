;;; ai-chat-review-list-test.el --- Ending reviews, the review list, quoting changes -*- lexical-binding: t; -*-

;;; Commentary:

;; `ai-chat-diff-end' and the counts of a review, `ai-chat-hook-open-review'
;; and the notices of the hook, the list of the files under review and
;; its ways to end reviews, and the commands of ai-chat.el that came with
;; them (`ai-chat-send-changes', the notice of a finished turn, the
;; warning about a remote directory).  The agent is played from outside
;; with the helpers of `ai-chat-agent-test'; no agent is started.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)
(require 'ai-chat-review-list)
(require 'ai-chat-agent-test)
(require 'ai-chat-command-test)

(defconst ai-chat-rl--real-start (symbol-function 'ai-chat--start)
  "The real `ai-chat--start', kept before any test stubs it.")

;;;; Helpers

(defvar ai-chat-rl-messages nil "What `ai-chat-rl-with-messages' recorded, newest first.")

(defmacro ai-chat-rl-with-messages (&rest body)
  "Run BODY with `message' recorded in `ai-chat-rl-messages' (newest first, formatted)."
  (declare (indent 0) (debug t))
  `(progn
     (setq ai-chat-rl-messages nil)
     (cl-letf (((symbol-function 'message)
                (lambda (format-string &rest args)
                  (when format-string
                    (push (apply #'format-message format-string args) ai-chat-rl-messages)))))
       ,@body)))

(defun ai-chat-rl--message-matching (regexp messages)
  "The first of MESSAGES that matches REGEXP, or nil."
  (seq-find (lambda (m) (string-match-p regexp m)) messages))

(defun ai-chat-rl--leave-for-later (file)
  "Kill the buffer of FILE, which leaves its batch change waiting."
  (when-let* ((buffer (find-buffer-visiting file)))
    (with-current-buffer buffer
      (let ((kill-buffer-query-functions nil)) (kill-buffer)))))

(defun ai-chat-rl--decide (file n command)
  "Run COMMAND on unit N alone of the review of FILE."
  (with-current-buffer (find-buffer-visiting file)
    (ai-chat-test-decide-unit n command)))

(defmacro ai-chat-rl-with-list (&rest body)
  "Run BODY with `pop-to-buffer' only selecting, and the list buffer killed after."
  (declare (indent 0) (debug t))
  `(unwind-protect
       (cl-letf (((symbol-function 'pop-to-buffer)
                  (lambda (buffer &rest _) (set-buffer buffer) buffer)))
         ,@body)
     (when-let* ((buffer (get-buffer ai-chat-review-list-buffer-name)))
       (kill-buffer buffer))))

(defun ai-chat-rl--rows ()
  "The rows of the list buffer as (FILE AGENT HUNKS ABBREVIATED-FILE)."
  (with-current-buffer ai-chat-review-list-buffer-name
    (mapcar (lambda (entry) (cons (car entry) (append (cadr entry) nil)))
            tabulated-list-entries)))

(defun ai-chat-rl--goto-row (file)
  "Move to the line of FILE in the list buffer."
  (goto-char (point-min))
  (while (and (not (eobp)) (not (equal (tabulated-list-get-id) file)))
    (forward-line 1))
  (should (equal (tabulated-list-get-id) file)))

(defmacro ai-chat-rl-with-two-files (&rest body)
  "Run BODY with `file' and `other', both holding \"a\\nb\\nc\\nd\\n\", in batch style.
Claude has changed `file' (a to A, d to D: two hunks) and Copilot `other'
\(b to B).  `yes-or-no-p' answers with `answer'; `asked' lists the questions."
  (declare (indent 0) (debug t))
  `(ai-chat-test-with-layout "a\nb\nc\nd\n"
     (ai-chat-agent-test-with-siblings ((other "a\nb\nc\nd\n"))
       (let ((answer t) asked)
         (ai-chat-test-write file "A\nb\nc\nD\n")
         (ai-chat-agent-test--play 'copilot-patch other "b\n" "B\n")
         (cl-letf (((symbol-function 'yes-or-no-p)
                    (lambda (prompt) (push prompt asked) answer)))
           ,@body)))))

;;;; ai-chat-diff-end

(ert-deftest ai-chat-rl-test-diff-end-ways ()
  "finish leaves undecided out, take takes them, keep rejects the whole change."
  (dolist (case '((finish "A\nb\nc\nd\n" accepted)
                  (take "A\nb\nc\nD\n" accepted)
                  (keep "a\nb\nc\nd\n" rejected)))
    (pcase-let ((`(,how ,result ,kind) case))
      (ert-info ((symbol-name how))
        (ai-chat-test-review "a\nb\nc\nd\n" "A\nb\nc\nD\n"
          (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
          (ai-chat-diff-end how)
          (should (equal ai-chat-test-outcome (if (eq kind 'rejected) 'rejected (cons 'accepted result))))
          (should-not ai-chat-diff--state)
          (should (equal (ai-chat-test-text) "a\nb\nc\nd\n")))))))

(ert-deftest ai-chat-rl-test-diff-end-of-another-buffer ()
  "The buffer argument ends that buffer's review, not the current one."
  (ai-chat-test-review "a\nb\n" "A\nB\n"
    (let ((review (current-buffer)))
      (with-temp-buffer
        (ai-chat-diff-end 'take review))
      (should-not (buffer-local-value 'ai-chat-diff--state review))
      (should (equal ai-chat-test-outcome '(accepted . "A\nB\n"))))))

(ert-deftest ai-chat-rl-test-diff-end-refused-with-a-reason ()
  "When :can-end gives a reason, it is the user error and the review goes on."
  (ai-chat-test-with-file "a\nb\n"
    (let ((reason "busy writing"))
      (should (ai-chat-test-start-review file "A\nB\n" :can-end (lambda () reason)))
      (with-current-buffer (find-buffer-visiting file)
        (dolist (how '(finish take keep))
          (let ((err (should-error (ai-chat-diff-end how) :type 'user-error)))
            (should (equal (cadr err) reason))
            (should ai-chat-diff--state)
            (should-not ai-chat-test-outcome)))
        (setq reason nil)
        (ai-chat-diff-end 'take)
        (should (equal ai-chat-test-outcome '(accepted . "A\nB\n")))))))

(ert-deftest ai-chat-rl-test-finish-and-quit-delegate-to-end ()
  (ai-chat-test-review "a\nb\n" "A\nB\n"
    (let (calls)
      (cl-letf (((symbol-function 'ai-chat-diff-end) (lambda (how &optional buffer) (push (list how buffer) calls))))
        (ai-chat-diff-finish)
        (ai-chat-diff-quit))
      (should (equal (nreverse calls) '((finish nil) (keep nil)))))))

(ert-deftest ai-chat-rl-test-diff-end-rejects-an-unknown-way ()
  (ai-chat-test-review "a\nb\n" "A\nB\n"
    (should-error (ai-chat-diff-end 'discard))
    (should ai-chat-diff--state)))

;;;; Counts, title, first change

(ert-deftest ai-chat-rl-test-hunk-counts ()
  "Undecided hunks over all hunks; a hunk is undecided while one of its units is."
  (ai-chat-test-review "a\nb\nc\nd\ne\nf\n" "A\nb\nc\nd\nE\nf\n"
    (should (equal (ai-chat-diff-hunk-counts) '(2 . 2)))
    (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
    (should (equal (ai-chat-diff-hunk-counts) '(1 . 2)))
    (ai-chat-test-decide-unit 1 #'ai-chat-diff-keep)
    (should (equal (ai-chat-diff-hunk-counts) '(0 . 2)))))

(ert-deftest ai-chat-rl-test-hunk-counts-of-a-hunk-with-several-units ()
  (ai-chat-test-review "a\nb\nc\nd\n" "a\nB\nC\nd\n"
    (should (= (length (ai-chat-test-units)) 2))
    (should (equal (ai-chat-diff-hunk-counts) '(1 . 1)))
    (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
    ;; One unit is still undecided: the hunk is too.
    (should (equal (ai-chat-diff-hunk-counts) '(1 . 1)))
    (ai-chat-test-decide-unit 1 #'ai-chat-diff-keep)
    (should (equal (ai-chat-diff-hunk-counts) '(0 . 1)))))

(ert-deftest ai-chat-rl-test-hunk-counts-of-another-buffer ()
  (ai-chat-test-review "a\nb\n" "A\nB\n"
    (let ((review (current-buffer)))
      (with-temp-buffer
        (should (equal (ai-chat-diff-hunk-counts review) '(1 . 1)))
        (should-error (ai-chat-diff-hunk-counts))))))

(ert-deftest ai-chat-rl-test-title ()
  (ai-chat-test-with-file "a\nb\n"
    (should (ai-chat-test-start-review file "A\nB\n" :title "Robot's change"))
    (let ((review (find-buffer-visiting file)))
      (should (equal (ai-chat-diff-title review) "Robot's change"))
      (with-current-buffer review (should (equal (ai-chat-diff-title) "Robot's change")))
      (with-temp-buffer (should-not (ai-chat-diff-title)))))
  (ai-chat-test-review "a\nb\n" "A\nB\n"
    (should (equal (ai-chat-diff-title) ai-chat-diff-default-title))))

(ert-deftest ai-chat-rl-test-goto-first-change ()
  (ai-chat-test-review "a\nb\nc\nd\n" "A\nb\nc\nD\n"
    (let ((second (overlay-start (ai-chat-test-unit 1))))
      (goto-char (point-max))
      (should (ai-chat-diff-goto-first-change))
      (should (= (line-number-at-pos) (line-number-at-pos (overlay-start (ai-chat-test-unit 0)))))
      ;; Deciding the first leaves the second to be the first undecided one.
      (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
      (should (ai-chat-diff-goto-first-change))
      (should (= (line-number-at-pos) (line-number-at-pos second)))
      (ai-chat-test-decide-unit 1 #'ai-chat-diff-keep)
      (should-not (ai-chat-diff-goto-first-change)))))

(ert-deftest ai-chat-rl-test-goto-first-change-in-another-buffer ()
  (ai-chat-test-review "a\nb\nc\nd\n" "a\nb\nC\nd\n"
    (let ((review (current-buffer)))
      (goto-char (point-max))
      (with-temp-buffer
        (insert "unrelated")
        (should (ai-chat-diff-goto-first-change review))
        (should (= (point) (point-max))))
      (with-current-buffer review
        (should (= (line-number-at-pos) (line-number-at-pos (overlay-start (ai-chat-test-unit 0)))))))))

;;;; The hook: opening reviews and notices

(ert-deftest ai-chat-rl-test-open-review-returns-the-shown-review ()
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (ai-chat-test-write file "A\nb\nc\nd\n")
    (should (eq (ai-chat-hook-open-review file) (find-buffer-visiting file)))
    (should (ai-chat-diff-review-p (ai-chat-hook-open-review file)))))

(ert-deftest ai-chat-rl-test-open-review-starts-a-waiting-review-quietly ()
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (ai-chat-test-write file "A\nb\nc\nD\n")
    (ai-chat-rl--leave-for-later file)
    (should-not (find-buffer-visiting file))
    (should (equal (ai-chat-hook-pending-files) (list file)))
    (let (presented)
      (cl-letf (((symbol-function 'ai-chat-hook--present) (lambda (&rest args) (push args presented))))
        (let ((buffer (ai-chat-hook-open-review file)))
          (should (buffer-live-p buffer))
          (should (ai-chat-diff-review-p buffer))
          (should (eq buffer (find-buffer-visiting file)))
          ;; Not shown in any window.
          (should-not (get-buffer-window buffer t))
          (should (equal (ai-chat-diff-hunk-counts buffer) '(2 . 2)))
          (should (equal (ai-chat-diff-title buffer) "Claude's change"))
          ;; Asked again, the same buffer.
          (should (eq (ai-chat-hook-open-review file) buffer))))
      (should-not presented))))

(ert-deftest ai-chat-rl-test-open-review-of-an-unknown-file ()
  (ai-chat-test-with-layout "a\nb\n"
    (should-not (ai-chat-hook-open-review file))
    (should-not (ai-chat-hook-open-review "/nonexistent/ai-chat/nothing.txt"))
    (should-not (find-buffer-visiting "/nonexistent/ai-chat/nothing.txt"))))

(ert-deftest ai-chat-rl-test-waiting-title-and-hunks ()
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (ai-chat-agent-test-with-siblings ((other "a\nb\nc\nd\n"))
      (ai-chat-test-write file "A\nb\nc\nD\n")
      (ai-chat-agent-test--play 'copilot-patch other "b\n" "B\n")
      (ai-chat-rl--leave-for-later file)
      (ai-chat-rl--leave-for-later other)
      (should (equal (ai-chat-hook-waiting-title file) "Claude's change"))
      (should (equal (ai-chat-hook-waiting-title other) "Copilot's change"))
      (should (= (ai-chat-hook-waiting-hunks file) 2))
      (should (= (ai-chat-hook-waiting-hunks other) 1))
      (should-not (ai-chat-hook-waiting-title "/nonexistent/ai-chat/nothing.txt")))))

(ert-deftest ai-chat-rl-test-waiting-hunks-count-hunks-not-units ()
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (ai-chat-test-write file "a\nB\nC\nd\n")
    (ai-chat-rl--leave-for-later file)
    (should (= (ai-chat-hook-waiting-hunks file) 1))))

(ert-deftest ai-chat-rl-test-empty-file-notices ()
  "An empty file made or deleted is told as `ai-chat-hook-empty-file-messages' says
and leaves no batch."
  (ai-chat-test-with-layout "x\n"
    (ai-chat-agent-test-with-siblings ((new nil) (gone ""))
      (ai-chat-rl-with-messages
        (ai-chat-agent-test--play-new 'claude-write new "")
        (ai-chat-agent-test--play-delete gone))
      (should-not (ai-chat-hook-pending-files))
      (should (equal (ai-chat-test-disk new) ""))
      (should-not (file-exists-p gone))
      (let ((made (ai-chat-rl--message-matching "made the empty file" ai-chat-rl-messages))
            (deleted (ai-chat-rl--message-matching "deleted the empty file" ai-chat-rl-messages)))
        (should (equal made (format "ai-chat: Claude's change made the empty file %s (nothing to review)"
                                    (file-name-nondirectory new))))
        (should (equal deleted (format "ai-chat: Copilot's change deleted the empty file %s (nothing to review)"
                                       (file-name-nondirectory gone))))))))

(ert-deftest ai-chat-rl-test-empty-file-notices-can-be-changed-or-left-out ()
  (ai-chat-test-with-layout "x\n"
    (ai-chat-agent-test-with-siblings ((new nil) (gone ""))
      (let ((ai-chat-hook-empty-file-messages '((created . "made %2$s by %1$s") (deleted . nil))))
        (ai-chat-rl-with-messages
          (ai-chat-agent-test--play-new 'claude-write new "")
          (ai-chat-agent-test--play-delete gone))
        (should (equal (ai-chat-rl--message-matching "made " ai-chat-rl-messages)
                       (format "made %s by Claude's change" (file-name-nondirectory new))))
        (should-not (ai-chat-rl--message-matching "empty file\\|gone\\|Copilot" ai-chat-rl-messages))
        (should-not (ai-chat-hook-pending-files)))
      (let ((ai-chat-hook-empty-file-messages nil))
        (ai-chat-agent-test-with-siblings ((new2 nil))
          (ai-chat-rl-with-messages
            (ai-chat-agent-test--play-new 'claude-write new2 ""))
          (should-not (ai-chat-rl--message-matching "empty file" ai-chat-rl-messages))
          (should-not (ai-chat-hook-pending-files)))))))

(ert-deftest ai-chat-rl-test-no-empty-file-notice-for-an-ordinary-change ()
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-rl-with-messages
      (ai-chat-test-write file "A\nb\n"))
    (should-not (ai-chat-rl--message-matching "empty file" ai-chat-rl-messages))
    (should (ai-chat-hook--review-buffer file))))

(ert-deftest ai-chat-rl-test-second-agent-does-not-take-over-a-review ()
  "Copilot edits a file whose review Claude began and left waiting: the review
stays Claude's, and the note after it goes to Claude only."
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (ai-chat-test-write file "A\nb\nc\nd\n")
    (ai-chat-rl--leave-for-later file)
    (ai-chat-agent-test--play 'copilot-patch file "d\n" "D\n")
    (let ((entry (gethash file ai-chat-hook--batches)))
      (should (eq (plist-get entry :agent) 'claude))
      (should (equal (plist-get entry :title) "Claude's change")))
    (let ((review (find-buffer-visiting file)))
      (should (ai-chat-diff-review-p review))
      (should (equal (ai-chat-diff-title review) "Claude's change"))
      (should (equal (ai-chat-diff-hunk-counts review) '(2 . 2)))
      (ai-chat-rl--decide file 0 #'ai-chat-diff-accept)
      (ai-chat-rl--decide file 1 #'ai-chat-diff-keep)
      (ai-chat-diff-end 'finish review))
    (should (equal (ai-chat-test-disk file) "A\nb\nc\nd\n"))
    (let ((dir (file-name-directory file)))
      (should-not (ai-chat-hook-take-notes 'copilot dir))
      (should (= (length (ai-chat-hook-take-notes 'claude dir)) 1)))))

(ert-deftest ai-chat-rl-test-second-agent-during-a-shown-review ()
  "Copilot's edit of a file under Claude's review is taken into it, still Claude's."
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (ai-chat-test-write file "A\nb\nc\nd\n")
    (ai-chat-agent-test--play 'copilot-patch file "d\n" "D\n")
    (should (eq (plist-get (gethash file ai-chat-hook--batches) :agent) 'claude))
    (should (equal (ai-chat-diff-title (find-buffer-visiting file)) "Claude's change"))
    (ai-chat-diff-end 'keep (find-buffer-visiting file))
    (should (equal (ai-chat-test-disk file) "a\nb\nc\nd\n"))
    (should-not (ai-chat-hook-take-notes 'copilot (file-name-directory file)))))

;;;; The list of files

(ert-deftest ai-chat-rl-test-list-files-are-the-sorted-union ()
  (ai-chat-rl-with-two-files
    ;; `file' is under review, `other' waits only; both once.
    (ai-chat-rl--leave-for-later other)
    (should (equal (ai-chat-review-list-files) (sort (list file other) #'string<)))
    (should (equal (ai-chat-review-list-files) (sort (copy-sequence (ai-chat-review-list-files)) #'string<))))
  (ai-chat-test-with-layout "a\nb\n"
    (should-not (ai-chat-review-list-files))))

(ert-deftest ai-chat-rl-test-list-files-include-a-review-without-a-batch ()
  "A review of another source (started directly) is listed too."
  (ai-chat-test-with-file "a\nb\n"
    (ai-chat-test-reset)
    (should (ai-chat-test-start-review file "A\nB\n"))
    (should (equal (ai-chat-review-list-files) (list file)))))

(ert-deftest ai-chat-rl-test-list-buffer ()
  (ai-chat-rl-with-two-files
    (ai-chat-rl--leave-for-later other)
    (ai-chat-rl--decide file 0 #'ai-chat-diff-accept)
    (ai-chat-rl-with-list
      (ai-chat-review-list)
      (let ((buffer (get-buffer ai-chat-review-list-buffer-name)))
        (should (equal ai-chat-review-list-buffer-name "*ai-chat reviews*"))
        (should (buffer-live-p buffer))
        (with-current-buffer buffer
          (should (derived-mode-p 'ai-chat-review-list-mode))
          (should (equal (mapcar #'car tabulated-list-format) '("Agent" "Hunks" "File")))
          (should (= (length (split-string (buffer-substring-no-properties (point-min) (point-max)) "\n" t)) 2)))
        (should (equal (sort (mapcar #'car (ai-chat-rl--rows)) #'string<)
                       (sort (list file other) #'string<)))
        (let ((row-file (assoc file (ai-chat-rl--rows)))
              (row-other (assoc other (ai-chat-rl--rows))))
          ;; The one under review has one hunk of two decided; the waiting one
          ;; counts as undecided.
          (should (equal (cdr row-file) (list "Claude's change" "1/2" (abbreviate-file-name file))))
          (should (equal (cdr row-other) (list "Copilot's change" "1/1" (abbreviate-file-name other)))))
        (with-current-buffer buffer
          (let ((text (buffer-substring-no-properties (point-min) (point-max))))
            (should (string-match-p "Claude's change +1/2 +" text))
            (should (string-match-p "Copilot's change +1/1 +" text))
            (should (string-match-p (regexp-quote (file-name-nondirectory file)) text))))))))

(ert-deftest ai-chat-rl-test-list-twice-does-not-duplicate ()
  (ai-chat-rl-with-two-files
    (ai-chat-rl-with-list
      (ai-chat-review-list)
      (ai-chat-review-list)
      (should (= (length (ai-chat-rl--rows)) 2)))))

(ert-deftest ai-chat-rl-test-list-with-nothing-waiting ()
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-rl-with-list
      (ai-chat-rl-with-messages (ai-chat-review-list))
      (should (equal (ai-chat-rl--rows) nil))
      (should (member ai-chat-review-list-nothing-message ai-chat-rl-messages)))))

(ert-deftest ai-chat-rl-test-list-keys ()
  (dolist (binding '(("RET" . ai-chat-review-list-visit) ("c" . ai-chat-review-list-finish)
                     ("a" . ai-chat-review-list-take) ("k" . ai-chat-review-list-keep)
                     ("C" . ai-chat-review-list-finish-all) ("A" . ai-chat-review-list-take-all)
                     ("K" . ai-chat-review-list-keep-all) ("g" . revert-buffer)))
    (should (eq (lookup-key ai-chat-review-list-mode-map (kbd (car binding))) (cdr binding)))))

(ert-deftest ai-chat-rl-test-list-refreshes-after-ending-one ()
  (ai-chat-rl-with-two-files
    (ai-chat-rl-with-list
      (ai-chat-review-list)
      (with-current-buffer ai-chat-review-list-buffer-name
        (ai-chat-rl--goto-row other)
        (ai-chat-review-list-take)
        (should (equal (mapcar #'car (ai-chat-rl--rows)) (list file))))
      (should (equal (ai-chat-test-disk other) "a\nB\nc\nd\n")))))

(ert-deftest ai-chat-rl-test-visit-opens-the-review-at-the-first-change ()
  (ai-chat-rl-with-two-files
    (ai-chat-rl--leave-for-later file)
    (should-not (find-buffer-visiting file))
    (ai-chat-rl-with-list
      (ai-chat-review-list)
      (let (popped)
        (cl-letf (((symbol-function 'pop-to-buffer)
                   (lambda (buffer &rest _) (push buffer popped) (set-buffer buffer) buffer)))
          (with-current-buffer ai-chat-review-list-buffer-name
            (ai-chat-rl--goto-row file)
            (ai-chat-review-list-visit)))
        (let ((review (find-buffer-visiting file)))
          (should (equal popped (list review)))
          (should (ai-chat-diff-review-p review))
          (with-current-buffer review
            (should (= (line-number-at-pos)
                       (line-number-at-pos (overlay-start (ai-chat-test-unit 0)))))))))))

(ert-deftest ai-chat-rl-test-list-commands-need-a-file-on-the-line ()
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-rl-with-list
      (ai-chat-review-list)
      (with-current-buffer ai-chat-review-list-buffer-name
        (dolist (command '(ai-chat-review-list-visit ai-chat-review-list-finish
                           ai-chat-review-list-take ai-chat-review-list-keep))
          (let ((err (should-error (funcall command) :type 'user-error)))
            (should (equal (cadr err) ai-chat-review-list-no-file-message))))))))


;;;; Ending reviews from the list: what is left on disk

(defconst ai-chat-rl--two-hunks-results
  '((finish . "A\nb\nc\nd\n") (take . "A\nb\nc\nD\n") (keep . "a\nb\nc\nd\n"))
  "What a file holds after each way, when its first hunk was taken and the second
is undecided.")

(ert-deftest ai-chat-rl-test-end-a-file-under-review ()
  "The decisions made in the buffer count: finish leaves out only the undecided."
  (dolist (entry ai-chat-rl--two-hunks-results)
    (ert-info ((symbol-name (car entry)))
      (ai-chat-rl-with-two-files
        (ai-chat-rl--decide file 0 #'ai-chat-diff-accept)
        (ai-chat-review-list-end (car entry) file)
        (should (equal (ai-chat-test-disk file) (cdr entry)))
        (should-not (ai-chat-hook--review-buffer file))
        (should-not (member file (ai-chat-review-list-files)))
        (should (member other (ai-chat-review-list-files)))))))

(ert-deftest ai-chat-rl-test-end-a-file-that-only-waits ()
  "A waiting change starts again with every hunk undecided; the buffer is not left under review."
  (dolist (entry '((finish . "a\nb\nc\nd\n") (take . "A\nb\nc\nD\n") (keep . "a\nb\nc\nd\n")))
    (ert-info ((symbol-name (car entry)))
      (ai-chat-rl-with-two-files
        (ai-chat-rl--decide file 0 #'ai-chat-diff-accept)
        (ai-chat-rl--leave-for-later file)
        (ai-chat-review-list-end (car entry) file)
        (should (equal (ai-chat-test-disk file) (cdr entry)))
        (should-not (gethash file ai-chat-hook--batches))
        (should-not (member file (ai-chat-review-list-files)))
        (when-let* ((buffer (find-buffer-visiting file)))
          (should-not (ai-chat-diff-review-p buffer))
          (should (equal (with-current-buffer buffer (ai-chat-test-text)) (cdr entry))))))))

(ert-deftest ai-chat-rl-test-end-with-nothing-to-show-is-a-user-error ()
  (ai-chat-test-with-layout "a\nb\n"
    (let ((err (should-error (ai-chat-review-list-end 'take "/nonexistent/ai-chat/nothing.txt")
                             :type 'user-error)))
      (should (string-match-p "nothing\\.txt" (cadr err))))))

(ert-deftest ai-chat-rl-test-end-a-new-file ()
  "Keeping a file the agent made deletes it; taking it keeps it, in either state."
  (dolist (state '(reviewing waiting))
    (dolist (how '(keep take finish))
      (ert-info ((format "%s %s" state how))
        (ai-chat-test-with-layout "x\n"
          (ai-chat-agent-test-with-siblings ((new nil))
            (ai-chat-agent-test--play-new 'claude-write new "one\ntwo\n")
            (when (eq state 'waiting) (ai-chat-rl--leave-for-later new))
            (ai-chat-review-list-end how new)
            (if (eq how 'keep)
                (should-not (file-exists-p new))
              (should (equal (ai-chat-test-disk new) (if (eq how 'take) "one\ntwo\n" nil))))
            (should-not (member new (ai-chat-review-list-files)))))))))

(ert-deftest ai-chat-rl-test-end-a-deleted-file ()
  "Keeping a file the agent deleted writes it back; taking it leaves it deleted."
  (dolist (state '(reviewing waiting))
    (dolist (how '(keep take))
      (ert-info ((format "%s %s" state how))
        (ai-chat-test-with-layout "x\n"
          (ai-chat-agent-test-with-siblings ((gone "l1\nl2\n"))
            (ai-chat-agent-test--play-delete gone)
            (should-not (file-exists-p gone))
            (when (eq state 'waiting) (ai-chat-rl--leave-for-later gone))
            (ai-chat-review-list-end how gone)
            (if (eq how 'keep)
                (should (equal (ai-chat-test-disk gone) "l1\nl2\n"))
              (should-not (file-exists-p gone)))
            (should-not (member gone (ai-chat-review-list-files)))))))))

;;;; Ending all

(ert-deftest ai-chat-rl-test-end-all-ways ()
  (dolist (entry '((take ai-chat-review-list-take-all "A\nb\nc\nD\n" "a\nB\nc\nd\n")
                   (keep ai-chat-review-list-keep-all "a\nb\nc\nd\n" "a\nb\nc\nd\n")
                   (finish ai-chat-review-list-finish-all "a\nb\nc\nd\n" "a\nb\nc\nd\n")))
    (pcase-let ((`(,_how ,command ,file-text ,other-text) entry))
      (ert-info ((symbol-name command))
        (ai-chat-rl-with-two-files
          ;; `other' only waits: its decisions would be lost anyway.
          (ai-chat-rl--leave-for-later other)
          (ai-chat-rl-with-messages (funcall command))
          (should (= (length asked) 1))
          (should (string-match-p "2" (car asked)))
          (should (equal (ai-chat-test-disk file) file-text))
          (should (equal (ai-chat-test-disk other) other-text))
          (should-not (ai-chat-review-list-files))
          (should-not (ai-chat-hook-pending-files))
          (should (ai-chat-rl--message-matching "Reviews [a-z ]+: 2 of 2" ai-chat-rl-messages))
          (should-not (ai-chat-rl--message-matching "still under review" ai-chat-rl-messages)))))))

(ert-deftest ai-chat-rl-test-end-all-decided-hunks-count-for-finish ()
  "Finishing all keeps what was decided in the buffers under review."
  (ai-chat-rl-with-two-files
    (ai-chat-rl--decide file 0 #'ai-chat-diff-accept)
    (ai-chat-rl--decide file 1 #'ai-chat-diff-keep)
    (ai-chat-rl--decide other 0 #'ai-chat-diff-accept)
    (ai-chat-review-list-finish-all)
    (should (equal (ai-chat-test-disk file) "A\nb\nc\nd\n"))
    (should (equal (ai-chat-test-disk other) "a\nB\nc\nd\n"))))

(ert-deftest ai-chat-rl-test-end-all-declined-changes-nothing ()
  (ai-chat-rl-with-two-files
    (setq answer nil)
    (let ((before-file (ai-chat-test-disk file))
          (before-other (ai-chat-test-disk other)))
      (ai-chat-rl-with-messages
        (dolist (command '(ai-chat-review-list-finish-all ai-chat-review-list-take-all
                           ai-chat-review-list-keep-all))
          (funcall command)))
      (should (= (length asked) 3))
      (should (equal (ai-chat-test-disk file) before-file))
      (should (equal (ai-chat-test-disk other) before-other))
      (should (equal (ai-chat-review-list-files) (sort (list file other) #'string<)))
      (should (ai-chat-hook--review-buffer file))
      (should (ai-chat-hook--review-buffer other))
      (should-not (ai-chat-rl--message-matching "Reviews [a-z ]+: [0-9] of 2" ai-chat-rl-messages)))))

(ert-deftest ai-chat-rl-test-end-all-names-the-way-and-count-in-the-question ()
  (ai-chat-rl-with-two-files
    (setq answer nil)
    (ai-chat-review-list-keep-all)
    (should (equal (car asked) "Reject every change in every file under review (2)? "))))

(ert-deftest ai-chat-rl-test-end-all-leaves-the-file-the-agent-is-writing ()
  "A file with a call in flight stays, with the reason in the message; the rest end."
  (dolist (state '(reviewing waiting))
    (ert-info ((symbol-name state))
      (ai-chat-rl-with-two-files
        (when (eq state 'waiting) (ai-chat-rl--leave-for-later file))
        (puthash file (list :before "A\nb\nc\nD\n" :existed t :calls 1 :time (float-time))
                 ai-chat-hook--in-flight)
        (ai-chat-rl-with-list
          (ai-chat-review-list)
          (ai-chat-rl-with-messages (ai-chat-review-list-take-all))
          (should (equal (ai-chat-test-disk other) "a\nB\nc\nd\n"))
          (should (equal (ai-chat-test-disk file) "A\nb\nc\nD\n"))
          (should (equal (ai-chat-review-list-files) (list file)))
          (should (gethash file ai-chat-hook--batches))
          (should-not (gethash other ai-chat-hook--batches))
          (let ((done (ai-chat-rl--message-matching "1 of 2" ai-chat-rl-messages)))
            (should done)
            (should (string-match-p "Reviews taken whole: 1 of 2" done))
            (should (string-match-p (regexp-quote (file-name-nondirectory file)) done))
            (should (string-match-p (regexp-quote (format ai-chat-hook-busy-reason
                                                          "Claude's change"
                                                          (file-name-nondirectory file)))
                                    done)))
          ;; The list shows only the one left.
          (should (equal (mapcar #'car (ai-chat-rl--rows)) (list file)))
          ;; Once the call is over, it ends.
          (remhash file ai-chat-hook--in-flight)
          (ai-chat-review-list-take-all)
          (should (equal (ai-chat-test-disk file) "A\nb\nc\nD\n"))
          (should-not (ai-chat-review-list-files)))))))

(ert-deftest ai-chat-rl-test-end-all-with-nothing-waiting ()
  (ai-chat-test-with-layout "a\nb\n"
    (let (asked)
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (prompt) (push prompt asked) t)))
        (dolist (command '(ai-chat-review-list-finish-all ai-chat-review-list-take-all
                           ai-chat-review-list-keep-all))
          (let ((err (should-error (funcall command) :type 'user-error)))
            (should (equal (cadr err) ai-chat-review-list-nothing-message)))))
      (should-not asked))))

(ert-deftest ai-chat-rl-test-all-commands-use-the-right-way ()
  (let (ways)
    (cl-letf (((symbol-function 'ai-chat-review-list-end-all) (lambda (how) (push how ways))))
      (ai-chat-review-list-finish-all)
      (ai-chat-review-list-take-all)
      (ai-chat-review-list-keep-all))
    (should (equal (nreverse ways) '(finish take keep)))))

(ert-deftest ai-chat-rl-test-line-commands-use-the-right-way ()
  (ai-chat-rl-with-two-files
    (ai-chat-rl-with-list
      (ai-chat-review-list)
      (let (calls)
        (cl-letf (((symbol-function 'ai-chat-review-list-end)
                   (lambda (how file) (push (cons how file) calls))))
          (with-current-buffer ai-chat-review-list-buffer-name
            (ai-chat-rl--goto-row file)
            (ai-chat-review-list-finish)
            (ai-chat-review-list-take)
            (ai-chat-review-list-keep)))
        (should (equal (nreverse calls) `((finish . ,file) (take . ,file) (keep . ,file))))))))

;;;; ai-chat.el

(ert-deftest ai-chat-rl-test-review-changes-with-a-prefix-shows-the-list ()
  (let (calls)
    (cl-letf (((symbol-function 'ai-chat-review-list) (lambda () (push 'list calls)))
              ((symbol-function 'ai-chat-hook-show-waiting) (lambda () (push 'waiting calls)))
              ((symbol-function 'ai-chat-diff-goto-next-change) (lambda (&rest _) (push 'next calls))))
      (ai-chat-review-changes '(4))
      (should (equal calls '(list)))
      (setq calls nil)
      (ai-chat-review-changes)
      (should (equal (reverse calls) '(waiting next))))
    (should (equal (cadr (interactive-form 'ai-chat-review-changes)) "P"))))

(ert-deftest ai-chat-rl-test-command-map-has-changes-and-list ()
  (dolist (key '("d" "l"))
    (should (eq (lookup-key ai-chat-command-map (kbd key))
                (if (equal key "d") #'ai-chat-send-changes #'ai-chat-review-list)))
    (should (eq (lookup-key ai-chat-command-map (kbd (concat "C-" key)))
                (if (equal key "d") #'ai-chat-send-changes #'ai-chat-review-list)))))

(defvar process-calls nil "Calls of the stubbed process-file, newest first.")

(defun ai-chat-rl--stub-changes (output status)
  "A `process-file' that prints OUTPUT and returns STATUS; its calls are in `process-calls'."
  (lambda (program &optional _infile _destination _display &rest args)
    (push (list default-directory program args) process-calls)
    (insert output)
    status))

(defmacro ai-chat-rl-with-changes (output status &rest body)
  "Run BODY with the command of `ai-chat-changes-command' printing OUTPUT."
  (declare (indent 2) (debug t))
  `(ai-chat-command-test-with-stubs
     (let (process-calls)
       (cl-letf (((symbol-function 'process-file) (ai-chat-rl--stub-changes ,output ,status)))
         ,@body))))

(ert-deftest ai-chat-rl-test-send-changes-quotes-the-diff ()
  (ai-chat-rl-with-changes "diff --git a/f b/f\n-old\n+new\n" 0
    (ai-chat-send-changes)
    (should (equal process-calls
                   `((,(expand-file-name root) "git" ("--no-pager" "diff" "HEAD")))))
    (let ((text (ai-chat-command-test--quoted-text sent)))
      (should (equal text (format "Changes not committed in %s:\n```diff\ndiff --git a/f b/f\n-old\n+new\n```\n"
                                  (file-name-nondirectory (directory-file-name root))))))))

(ert-deftest ai-chat-rl-test-send-changes-uses-the-configured-command ()
  (ai-chat-rl-with-changes "+x\n" 0
    (let ((ai-chat-changes-command '("hg" "diff" "-g")))
      (ai-chat-send-changes))
    (should (equal (cdr (car process-calls)) '("hg" ("diff" "-g"))))))

(ert-deftest ai-chat-rl-test-send-changes-with-nothing-to-quote ()
  (dolist (output '("" "\n  \n"))
    (ai-chat-rl-with-changes output 0
      (let ((err (should-error (ai-chat-send-changes) :type 'user-error)))
        (should (equal (cadr err) ai-chat-no-changes-message)))
      (should-not sent))))

(ert-deftest ai-chat-rl-test-send-changes-when-the-command-fails ()
  (ai-chat-rl-with-changes "fatal: not a git repository\n" 128
    (let ((err (should-error (ai-chat-send-changes) :type 'user-error)))
      (should (equal (cadr err) "git --no-pager diff HEAD failed: fatal: not a git repository")))
    (should-not sent)))

(ert-deftest ai-chat-rl-test-send-changes-failing-with-no-output-is-a-failure ()
  "A non-zero exit is a failure even if the output has diff text."
  (ai-chat-rl-with-changes "+x\n" 1
    (should-error (ai-chat-send-changes) :type 'user-error)
    (should-not sent)))

(ert-deftest ai-chat-rl-test-send-changes-keeps-the-first-lines ()
  (let ((lines (mapcar (lambda (n) (format "+line%d" n)) (number-sequence 1 10))))
    (ai-chat-rl-with-changes (concat (string-join lines "\n") "\n") 0
      (let ((ai-chat-changes-max-lines 3))
        (ai-chat-send-changes))
      (let ((text (ai-chat-command-test--quoted-text sent)))
        (should (string-match-p "^\\+line1\n\\+line2\n\\+line3\n\\[7 lines after\\]\n```\n\\'" text))
        (should-not (string-match-p "line4" text))))))

(ert-deftest ai-chat-rl-test-send-changes-at-the-limit-omits-nothing ()
  (ai-chat-rl-with-changes "+a\n+b\n+c\n" 0
    (let ((ai-chat-changes-max-lines 3))
      (ai-chat-send-changes))
    (let ((text (ai-chat-command-test--quoted-text sent)))
      (should (string-match-p "\\+c\n```" text))
      (should-not (string-match-p "lines after" text)))))

(ert-deftest ai-chat-rl-test-send-changes-omitted-format-is-used ()
  (ai-chat-rl-with-changes "+a\n+b\n+c\n+d\n" 0
    (let ((ai-chat-changes-max-lines 1)
          (ai-chat-changes-omitted-format " <%d more>"))
      (ai-chat-send-changes))
    (should (string-match-p "\\+a <3 more>\n```" (ai-chat-command-test--quoted-text sent)))))

(ert-deftest ai-chat-rl-test-send-changes-in-a-git-repository ()
  "With the real git: what is not committed, new lines and deleted ones."
  (skip-unless (executable-find "git"))
  (ai-chat-command-test-with-stubs
    (let ((process-environment (append '("GIT_CONFIG_GLOBAL=/dev/null" "GIT_CONFIG_SYSTEM=/dev/null"
                                         "GIT_AUTHOR_NAME=t" "GIT_AUTHOR_EMAIL=t@example.com"
                                         "GIT_COMMITTER_NAME=t" "GIT_COMMITTER_EMAIL=t@example.com")
                                       process-environment)))
      (cl-flet ((git (&rest args) (should (zerop (apply #'process-file "git" nil nil nil args)))))
        (git "init" "-q")
        (write-region "one\ntwo\n" nil (expand-file-name "f.txt" root) nil 'silent)
        (git "add" "f.txt")
        (git "commit" "-q" "-m" "first")
        (write-region "one\nTWO\n" nil (expand-file-name "f.txt" root) nil 'silent)
        (ai-chat-send-changes)
        (let ((text (ai-chat-command-test--quoted-text sent)))
          (should (string-match-p "```diff\ndiff --git a/f.txt b/f.txt" text))
          (should (string-match-p "^-two$" text))
          (should (string-match-p "^\\+TWO$" text))))
      ;; Committed: nothing to quote.
      (setq sent nil)
      (process-file "git" nil nil nil "commit" "-q" "-a" "-m" "second")
      (should-error (ai-chat-send-changes) :type 'user-error)
      (should-not sent))))

;;;; The turn done, remote warning, start

(defun ai-chat-rl--chat (directory)
  "A claude chat buffer in DIRECTORY, killed with the others by the test."
  (ai-chat-command-test--chat directory 'claude))

(ert-deftest ai-chat-rl-test-turn-done-is-told-when-out-of-sight ()
  (ai-chat-command-test-with-stubs
    (let* ((project (expand-file-name "myproj/" root))
           (chat (progn (make-directory project) (ai-chat-rl--chat project))))
      (save-window-excursion
        (delete-other-windows)
        (switch-to-buffer (ai-chat-command-test--make-buffer "elsewhere"))
        (ai-chat-rl-with-messages (ai-chat--tell-turn-done chat))
        (should (equal ai-chat-rl-messages (list (format "ai-chat: %s has answered in myproj"
                                              (ai-chat--label 'claude)))))))))

(ert-deftest ai-chat-rl-test-turn-done-is-not-told-when-in-sight ()
  (ai-chat-command-test-with-stubs
    (let ((chat (ai-chat-rl--chat root)))
      (save-window-excursion
        (delete-other-windows)
        (switch-to-buffer chat)
        (ai-chat-rl-with-messages (ai-chat--tell-turn-done chat))
        (should-not ai-chat-rl-messages)))))

(ert-deftest ai-chat-rl-test-turn-done-in-a-window-that-is-not-selected-is-told ()
  (ai-chat-command-test-with-stubs
    (let ((chat (ai-chat-rl--chat root)))
      (save-window-excursion
        (delete-other-windows)
        (switch-to-buffer (ai-chat-command-test--make-buffer "work"))
        (set-window-buffer (split-window-right) chat)
        (ai-chat-rl-with-messages (ai-chat--tell-turn-done chat))
        (should (= (length ai-chat-rl-messages) 1))))))

(ert-deftest ai-chat-rl-test-turn-done-can-be-turned-off-and-ignores-dead-chats ()
  (ai-chat-command-test-with-stubs
    (let ((chat (ai-chat-rl--chat root)))
      (save-window-excursion
        (delete-other-windows)
        (switch-to-buffer (ai-chat-command-test--make-buffer "elsewhere"))
        (let ((ai-chat-turn-done-message nil))
          (ai-chat-rl-with-messages (ai-chat--tell-turn-done chat))
          (should-not ai-chat-rl-messages))
        (kill-buffer chat)
        (ai-chat-rl-with-messages (ai-chat--tell-turn-done chat))
        (should-not ai-chat-rl-messages)))))

(ert-deftest ai-chat-rl-test-remote-directory-is-warned-about ()
  (let (warnings)
    (cl-letf (((symbol-function 'display-warning)
               (lambda (type message &rest _) (push (cons type message) warnings))))
      (ai-chat--warn-if-remote "/tmp/")
      (should-not warnings)
      (cl-letf (((symbol-function 'file-remote-p) (lambda (&rest _) "/ssh:host:")))
        (ai-chat--warn-if-remote "/ssh:host:/home/x/"))
      (should (equal warnings (list (cons 'ai-chat (format ai-chat-remote-warning "/ssh:host:/home/x/")))))
      (should (string-search "/ssh:host:/home/x/" (cdar warnings))))))

(ert-deftest ai-chat-rl-test-remote-warning-by-real-syntax ()
  (let (warnings)
    (cl-letf (((symbol-function 'display-warning) (lambda (&rest args) (push args warnings))))
      (ai-chat--warn-if-remote "/ssh:nobody@nowhere.invalid:/tmp/")
      (should (= (length warnings) 1)))))

(ert-deftest ai-chat-rl-test-start-subscribes-to-the-end-of-turns ()
  (ai-chat-command-test-with-stubs
    (let* ((chat (with-current-buffer (ai-chat-command-test--make-buffer "started")
                   (setq ai-chat-backend 'claude)
                   (current-buffer)))
           (project (expand-file-name "p/" root))
           (default-directory root)
           subscriptions warnings setups order)
      (make-directory project)
      (cl-letf (((symbol-function 'ai-chat--start) ai-chat-rl--real-start)
                ((symbol-function 'ai-chat--project-root) (lambda () project))
                ((symbol-function 'ai-chat--config) (lambda (_backend) 'config))
                ((symbol-function 'agent-shell-start)
                 (lambda (&rest args) (push (list 'start args default-directory) order) chat))
                ((symbol-function 'ai-chat--setup)
                 (lambda (buffer backend) (push (list buffer backend) setups)))
                ((symbol-function 'agent-shell-subscribe-to)
                 (lambda (&rest args) (push args subscriptions) 'token))
                ((symbol-function 'display-warning) (lambda (&rest args) (push args warnings))))
        (should (eq (ai-chat--start 'claude) chat)))
      (should (equal setups (list (list chat 'claude))))
      (should-not warnings)
      (should (equal (cdr (assq 'start (mapcar (lambda (o) (cons (car o) (cdr o))) order)))
                     (list '(:config config) project)))
      (should (= (length subscriptions) 1))
      (let ((args (car subscriptions)))
        (should (eq (plist-get args :shell-buffer) chat))
        (should (eq (plist-get args :event) 'turn-complete))
        ;; The handler tells that the turn is done.
        (save-window-excursion
          (delete-other-windows)
          (switch-to-buffer (ai-chat-command-test--make-buffer "elsewhere"))
          (ai-chat-rl-with-messages (funcall (plist-get args :on-event) '((event . turn-complete))))
          (should (= (length ai-chat-rl-messages) 1))
          (should (string-match-p "has answered" (car ai-chat-rl-messages))))))))

(ert-deftest ai-chat-rl-test-start-warns-before-starting-in-a-remote-directory ()
  (ai-chat-command-test-with-stubs
    (let ((chat (ai-chat-command-test--make-buffer "started")) log)
      (cl-letf (((symbol-function 'ai-chat--start) ai-chat-rl--real-start)
                ((symbol-function 'ai-chat--project-root) (lambda () "/ssh:host:/home/x/"))
                ((symbol-function 'ai-chat--config) (lambda (_backend) 'config))
                ((symbol-function 'file-remote-p) (lambda (&rest _) "/ssh:host:"))
                ((symbol-function 'display-warning) (lambda (&rest _) (push 'warning log)))
                ((symbol-function 'agent-shell-start) (lambda (&rest _) (push 'start log) chat))
                ((symbol-function 'ai-chat--setup) #'ignore)
                ((symbol-function 'agent-shell-subscribe-to) #'ignore))
        (ai-chat--start 'claude))
      (should (equal (reverse log) '(warning start))))))

;; A chat keeps its own local `agent-shell-session-strategy'.  Starting a
;; chat from within one must still give the new chat the strategy asked
;; for, as seen from a buffer made while starting.
(ert-deftest ai-chat-rl-test-start-from-a-chat-uses-the-strategy-asked-for ()
  (ai-chat-command-test-with-stubs
    (let ((chat (ai-chat-command-test--make-buffer "started"))
          (from (ai-chat-command-test--make-buffer "old chat"))
          (project (file-name-as-directory root))
          seen)
      (with-current-buffer from
        (setq-local agent-shell-session-strategy 'prompt)
        (setq-local agent-shell-display-action '(local-action))
        (cl-letf (((symbol-function 'ai-chat--start) ai-chat-rl--real-start)
                  ((symbol-function 'ai-chat--project-root) (lambda () project))
                  ((symbol-function 'ai-chat--config) (lambda (_backend) 'config))
                  ((symbol-function 'agent-shell-start)
                   (lambda (&rest _)
                     (with-temp-buffer
                       (setq seen (list agent-shell-session-strategy
                                        agent-shell-display-action
                                        default-directory)))
                     chat))
                  ((symbol-function 'ai-chat--setup) #'ignore)
                  ((symbol-function 'agent-shell-subscribe-to) #'ignore))
          (should (eq (ai-chat--start 'claude 'new) chat)))
        ;; The old chat keeps its own values.
        (should (eq agent-shell-session-strategy 'prompt)))
      (should (equal seen (list 'new ai-chat-display-action project))))))

;; A file with no change waiting has no hunks.
(ert-deftest ai-chat-rl-test-waiting-hunks-of-an-unknown-file ()
  (should (= (ai-chat-hook-waiting-hunks "/nonexistent/ai-chat-unknown") 0)))

(provide 'ai-chat-review-list-test)
;;; ai-chat-review-list-test.el ends here
