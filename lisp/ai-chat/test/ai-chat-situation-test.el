;;; ai-chat-situation-test.el --- Reviews in unusual situations -*- lexical-binding: t; -*-

;;; Commentary:

;; What else may happen to a buffer while its change is under review:
;; other reviews, reverts, mode changes, saving under another name,
;; auto-revert, a vanished file or a vanished requester.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat-hook)
(require 'autorevert)

(ert-deftest ai-chat-situation-test-two-files-at-once ()
  "Two reviews in two files do not affect each other."
  (ai-chat-test-with-file "a\n"
    (let ((first file) first-outcome second-outcome)
      (ai-chat-test-with-file "b\n"
        (should (ai-chat-diff-review first "A\n"
                                     :on-accept (lambda (final) (setq first-outcome final))))
        (should (ai-chat-diff-review file "B\n"
                                     :on-reject (lambda () (setq second-outcome 'rejected))))
        (with-current-buffer (find-buffer-visiting file)
          (ai-chat-diff-quit))
        (with-current-buffer (find-buffer-visiting first)
          (should ai-chat-diff-mode)
          (ai-chat-diff-accept)
          (ai-chat-diff-finish))
        (should (equal first-outcome "A\n"))
        (should (eq second-outcome 'rejected))))))

(ert-deftest ai-chat-situation-test-second-change-for-the-same-file ()
  "While a file is under review, another change for it is not shown;
once the review is over, it can be."
  (ai-chat-test-review "x\n" "y\n"
    (should-not (ai-chat-diff-review file "z\n"))
    (ai-chat-diff-quit)
    (should (ai-chat-diff-review file "z\n"))
    (ai-chat-diff-quit)))

(ert-deftest ai-chat-situation-test-revert-during-review ()
  "U12: reverting the buffer restarts the review from the file, every unit undecided."
  (ai-chat-test-review "x\n" "y\n"
    (ai-chat-test-decide-all #'ai-chat-diff-accept)
    (revert-buffer t t)
    (should-not ai-chat-test-outcome)
    (ai-chat-test-check)
    (should ai-chat-diff--state)
    (should (equal (ai-chat-test-text) "y\n"))
    (should (equal (ai-chat-test-states) '(undecided)))))

(ert-deftest ai-chat-situation-test-major-mode-change-keeps-the-review ()
  (ai-chat-test-review "x\n" "y\n"
    (text-mode)
    (should ai-chat-diff-mode)
    (should ai-chat-diff--state)
    (ai-chat-test-check)
    (save-buffer)                       ; writes nothing, says so
    (should (equal (ai-chat-test-disk file) "x\n"))
    (should (eq (key-binding (kbd "C-c C-c")) 'ai-chat-diff-finish))
    (ai-chat-test-decide-all #'ai-chat-diff-accept)
    (should (equal (ai-chat-test-finish) '(accepted . "y\n")))))

(ert-deftest ai-chat-situation-test-write-under-another-name ()
  "T2, K2: in the `each' style nothing is written, under another name either."
  (ai-chat-test-review "x\n" "y\n"
    (let ((other (make-temp-name (expand-file-name "ai-chat-other" temporary-file-directory))))
      (write-file other)
      (should-not (file-exists-p other))
      (should ai-chat-diff-mode)
      (setq buffer-file-name file))))

(ert-deftest ai-chat-situation-test-auto-revert-leaves-the-review ()
  (ai-chat-test-review "x\n" "y\n"
    (auto-revert-mode 1)
    (sleep-for 1.1)
    (with-temp-file file (insert "changed on disk\n"))
    (auto-revert-handler)
    (should ai-chat-diff-mode)
    (should (equal (buffer-string) "y\n"))
    (ai-chat-test-check)
    (auto-revert-mode -1)))

(ert-deftest ai-chat-situation-test-buffer-not-shown-anywhere ()
  "A file whose buffer is in no window is shown for the review."
  (ai-chat-test-with-file "x\n"
    (let ((buffer (find-file-noselect file)))
      (delete-other-windows)
      (switch-to-buffer "*scratch*")
      (let ((ai-chat-diff-window-function nil))
        (ai-chat-diff-review file "y\n" :select t))
      (should (eq (window-buffer (selected-window)) buffer))
      (with-current-buffer buffer (ai-chat-diff-quit)))))

(ert-deftest ai-chat-situation-test-requester-gone ()
  "Finishing after the hook stopped waiting is harmless."
  (ai-chat-test-with-file "a\nb\n"
    (let ((directory (make-temp-file "ai-chat-gone" t)))
      (let ((coding-system-for-write 'utf-8-unix))
        (with-temp-file (expand-file-name "request.json" directory)
          (insert (json-serialize `((tool_name . "Edit")
                                    (tool_input . ((file_path . ,file) (old_string . "b")
                                                   (new_string . "B"))))))))
      (let ((ai-chat-hook-review-style 'each)) (ai-chat-hook--review 'claude directory))
      (delete-directory directory t)
      (with-current-buffer (find-buffer-visiting file)
        (ai-chat-diff-accept)
        (ai-chat-diff-finish)
        (should-not ai-chat-diff-mode))
      (should-not (file-exists-p directory)))))

(ert-deftest ai-chat-situation-test-file-deleted-during-review ()
  (ai-chat-test-review "x\n" "y\n"
    (delete-file file)
    (ai-chat-diff-accept)
    (should (equal (ai-chat-test-finish) '(accepted . "y\n")))
    ;; Recreate it so the cleanup finds it.
    (with-temp-file file (insert "x\n"))))

(ert-deftest ai-chat-situation-test-revert-after-the-review ()
  (ai-chat-test-review "x\n" "y\n"
    (ai-chat-diff-accept)
    (ai-chat-diff-finish)
    ;; The agent writes the file; the buffer reads it back.
    (sleep-for 1.1)
    (with-temp-file file (insert "y\n"))
    (revert-buffer t t)
    (should (equal (buffer-string) "y\n"))
    (should-not ai-chat-diff-mode)))

(ert-deftest ai-chat-situation-test-review-again-after-finishing ()
  "A file can be reviewed again and again."
  (ai-chat-test-with-file "1\n"
    (dolist (next '("2\n" "3\n" "4\n"))
      (let (result)
        (ai-chat-diff-review file next :on-accept (lambda (final) (setq result final)))
        (with-current-buffer (find-buffer-visiting file)
          (ai-chat-diff-accept)
          (ai-chat-diff-finish))
        (should (equal result next))
        (with-temp-file file (insert next))
        (with-current-buffer (find-buffer-visiting file) (revert-buffer t t))))))

(ert-deftest ai-chat-situation-test-long-line-and-no-final-newline ()
  (let ((long (make-string 20000 ?x)))
    (ai-chat-test-review (concat "short\n" long) (concat "short\n" long "y")
      (ai-chat-diff-accept)
      (should (equal (ai-chat-test-finish) (cons 'accepted (concat "short\n" long "y")))))))

(defun ai-chat-situation-test-request (directory input)
  "Leave INPUT in DIRECTORY and hand it to the Claude adapter."
  (let ((coding-system-for-write 'utf-8-unix))
             (with-temp-file (expand-file-name "request.json" directory)
    (insert (json-serialize input))))
  (let ((ai-chat-hook-review-style 'each)) (ai-chat-hook--review 'claude directory)))

(defun ai-chat-situation-test-response (directory)
  "The answer left in DIRECTORY, or nil."
  (let ((file (expand-file-name "response.json" directory)))
    (and (file-exists-p file) (ai-chat-hook-file-text file))))

(ert-deftest ai-chat-situation-test-hook-requests-at-once ()
  "Two files under review at once through the hook; a second change for a
file under review is refused with the reason."
  (ai-chat-test-with-file "a\n"
    (let ((first file))
      (ai-chat-test-with-file "b\n"
        (let ((one (make-temp-file "ai-chat-one" t))
              (two (make-temp-file "ai-chat-two" t))
              (three (make-temp-file "ai-chat-three" t)))
          (unwind-protect
              (progn
                (ai-chat-situation-test-request
                 one `((tool_name . "Write") (tool_input . ((file_path . ,first) (content . "A\n")))))
                (ai-chat-situation-test-request
                 two `((tool_name . "Write") (tool_input . ((file_path . ,file) (content . "B\n")))))
                (ai-chat-situation-test-request
                 three `((tool_name . "Write") (tool_input . ((file_path . ,first) (content . "C\n")))))
                (should (string-match-p "\"deny\".*still reviewing"
                                        (ai-chat-situation-test-response three)))
                (should-not (ai-chat-situation-test-response one))
                (with-current-buffer (find-buffer-visiting file)
                  (ai-chat-diff-accept)
                  (ai-chat-diff-finish))
                (should (ai-chat-situation-test-response two))
                (should-not (ai-chat-situation-test-response one))
                (with-current-buffer (find-buffer-visiting first)
                  (ai-chat-diff-quit))
                (should (string-match-p "deny" (ai-chat-situation-test-response one))))
            (mapc (lambda (d) (delete-directory d t)) (list one two three))))))))

(provide 'ai-chat-situation-test)
;;; ai-chat-situation-test.el ends here
