;;; ai-chat-review-list-plan-test.el --- Cases part 11 of TEST-PLAN.md adds -*- lexical-binding: t; -*-

;;; Commentary:

;; What the plan of part 11 (review list and related features) found missing
;; in `ai-chat-review-list-test'.  Every test names its plan ID (RLn) and the
;; SPEC items it checks; the helpers are those of `ai-chat-review-list-test'.

;;; Code:

(require 'ai-chat-review-list-test)

;;;; 11.1 ai-chat-diff

(ert-deftest ai-chat-rlp-test-end-equal-to-original-is-rejected ()
  "RL2, SPEC U9/U10: a result equal to the original is the reject outcome."
  ;; finish with nothing decided
  (ai-chat-test-review "a\nb\n" "A\nB\n"
    (ai-chat-diff-end 'finish)
    (should (eq ai-chat-test-outcome 'rejected))
    (should-not ai-chat-diff--state))
  ;; take after everything was kept
  (ai-chat-test-review "a\nb\n" "A\nB\n"
    (ai-chat-test-decide-all #'ai-chat-diff-keep)
    (ai-chat-diff-end 'take)
    (should (eq ai-chat-test-outcome 'rejected))
    (should (equal (ai-chat-test-text) "a\nb\n"))))

(ert-deftest ai-chat-rlp-test-hidden-review-is-not-shown-or-said ()
  "RL7, SPEC W2: `:hidden' starts the review, shows it in no window, says nothing."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-agent-test-with-siblings ((other "p\nq\n"))
      (let (review)
        (ai-chat-rl-with-messages
          (setq review (ai-chat-test-start-review other "P\nq\n" :hidden t)))
        (should (buffer-live-p review))
        (should (eq review (find-buffer-visiting other)))
        (should (ai-chat-diff-review-p review))
        (should-not (get-buffer-window review t))
        (should-not ai-chat-rl-messages)
        (should (equal (ai-chat-diff-hunk-counts review) '(1 . 1)))))))

(ert-deftest ai-chat-rlp-test-review-not-hidden-is-shown-and-said ()
  "RL8, SPEC W2: without `:hidden' (contrast to RL7) a window shows it and the hint is said."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-agent-test-with-siblings ((other "p\nq\n"))
      (let (review)
        (ai-chat-rl-with-messages
          (setq review (ai-chat-test-start-review other "P\nq\n")))
        (should (ai-chat-diff-review-p review))
        (should (get-buffer-window review t))
        (should (ai-chat-rl--message-matching "reject all" ai-chat-rl-messages))))))

(ert-deftest ai-chat-rlp-test-hunk-counts-of-fifty-hunks ()
  "RL12, SPEC 5.5: fifty hunks, twenty decided."
  (let* ((old (mapconcat (lambda (n) (format "l%d\nkeep%d\n" n n)) (number-sequence 1 50) ""))
         (new (mapconcat (lambda (n) (format "L%d\nkeep%d\n" n n)) (number-sequence 1 50) "")))
    (ai-chat-test-review old new
      (should (equal (ai-chat-diff-hunk-counts) '(50 . 50)))
      (dotimes (n 20) (ai-chat-test-decide-unit n #'ai-chat-diff-accept))
      (should (equal (ai-chat-diff-hunk-counts) '(30 . 50))))))

;;;; 11.2 ai-chat-hook

(ert-deftest ai-chat-rlp-test-open-review-says-nothing ()
  "RL17, SPEC W2: opening a waiting review gives no hint and no waiting message."
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (ai-chat-test-write file "A\nb\nc\nD\n")
    (ai-chat-rl--leave-for-later file)
    (ai-chat-rl-with-messages
      (should (ai-chat-hook-open-review file)))
    (should-not ai-chat-rl-messages)))

(ert-deftest ai-chat-rlp-test-open-review-cannot-show-while-the-buffer-is-unsaved ()
  "RL19, SPEC 5.5: a waiting change whose file has unsaved text in a buffer is not
opened (nil), and still waits."
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (ai-chat-test-write file "A\nb\nc\nd\n")
    (ai-chat-rl--leave-for-later file)
    (with-current-buffer (find-file-noselect file)
      (insert "typed\n"))
    (ai-chat-rl-with-messages
      (should-not (ai-chat-hook-open-review file)))
    (should (member file (ai-chat-hook-pending-files)))
    (should-not (ai-chat-diff-review-p (find-buffer-visiting file)))))

(ert-deftest ai-chat-rlp-test-truncating-a-file-to-empty-is-reviewed ()
  "RL25, SPEC 5.4: a file that had text and is made empty is a change to review,
not an empty file made."
  (ai-chat-test-with-layout "a\nb\n"
    (ai-chat-rl-with-messages
      (ai-chat-test-write file ""))
    (should-not (ai-chat-rl--message-matching "empty file" ai-chat-rl-messages))
    (should (ai-chat-hook--review-buffer file))
    (should (equal (ai-chat-diff-hunk-counts (find-buffer-visiting file)) '(1 . 1)))))

(ert-deftest ai-chat-rlp-test-file-made-and-removed-again-says-nothing ()
  "RL26, SPEC 5.4: a file that is as it began (made, then gone) leaves no batch and
no notice."
  (ai-chat-test-with-layout "x\n"
    (ai-chat-agent-test-with-siblings ((new nil))
      (ai-chat-rl-with-messages
        (ai-chat-agent-test--run 'claude
                                 (ai-chat-agent-test--new-input 'claude-write new "one\n"
                                                                (ai-chat-test--next-id))
                                 #'ignore))
      (should-not (file-exists-p new))
      (should-not (ai-chat-hook-pending-files))
      (should-not (ai-chat-rl--message-matching "empty file" ai-chat-rl-messages)))))

(ert-deftest ai-chat-rlp-test-second-agent-after-copilot ()
  "RL28, SPEC 5.4: Claude edits a file Copilot's review began (waiting, and shown):
the review stays Copilot's, and the note goes to Copilot only."
  (dolist (state '(waiting shown))
    (ert-info ((symbol-name state))
      (ai-chat-test-with-layout "a\nb\nc\nd\n"
        (ai-chat-agent-test--play 'copilot-patch file "a\n" "A\n")
        (when (eq state 'waiting) (ai-chat-rl--leave-for-later file))
        (ai-chat-agent-test--play 'claude-edit file "d\n" "D\n")
        (let ((entry (gethash file ai-chat-hook--batches)))
          (should (eq (plist-get entry :agent) 'copilot))
          (should (equal (plist-get entry :title) "Copilot's change")))
        (let ((review (ai-chat-hook-open-review file)))
          (should (equal (ai-chat-diff-title review) "Copilot's change"))
          (should (equal (ai-chat-diff-hunk-counts review) '(2 . 2)))
          (ai-chat-rl--decide file 0 #'ai-chat-diff-accept)
          (ai-chat-rl--decide file 1 #'ai-chat-diff-keep)
          (ai-chat-diff-end 'finish review))
        (should (equal (ai-chat-test-disk file) "A\nb\nc\nd\n"))
        (let ((dir (file-name-directory file)))
          (should-not (ai-chat-hook-take-notes 'claude dir))
          (should (= (length (ai-chat-hook-take-notes 'copilot dir)) 1)))))))

(ert-deftest ai-chat-rlp-test-each-style-second-agent-is-refused ()
  "RL29, SPEC 5.4, E1: in `each', Copilot's edit of a file under Claude's open review
is denied with the reviewing reason, and the review is untouched."
  (ai-chat-test-with-layout "a\nb\nc\nd\n"
    (let* ((ai-chat-hook-review-style 'each)
           (claude (ai-chat-agent-test--input 'claude-edit file "a\nb\nc\nd\n" "a\n" "A\n"
                                              (ai-chat-test--next-id)))
           (copilot (ai-chat-agent-test--input 'copilot-patch file "a\nb\nc\nd\n" "d\n" "D\n"
                                               (ai-chat-test--next-id)))
           (directory (ai-chat-test-open-call 'claude claude)))
      (unwind-protect
          (progn
            (should-not (ai-chat-test-response directory))
            (let ((answer (ai-chat-test-hook 'copilot copilot)))
              (should (equal (ai-chat-test-decision answer) "deny"))
              (should (equal (ai-chat-test-answer-text answer)
                             (format ai-chat-hook-reviewing-reason file))))
            (ai-chat-test-in-review file
              (should (equal (ai-chat-test-unit-texts) '((undecided "a\n" "A\n"))))
              (ai-chat-diff-quit)))
        (delete-directory directory t)))))

;;;; 11.3 the review list

(ert-deftest ai-chat-rlp-test-list-rows-of-new-and-deleted-files ()
  "RL34, SPEC 5.5, 5.4: a file made and a file deleted are rows with their agent and
1/1 hunks, under review and waiting."
  (dolist (state '(reviewing waiting))
    (ert-info ((symbol-name state))
      (ai-chat-test-with-layout "x\n"
        (ai-chat-agent-test-with-siblings ((new nil) (gone "l1\nl2\n"))
          (ai-chat-agent-test--play-new 'claude-write new "one\ntwo\n")
          (ai-chat-agent-test--play-delete gone)
          (when (eq state 'waiting)
            (ai-chat-rl--leave-for-later new)
            (ai-chat-rl--leave-for-later gone))
          (ai-chat-rl-with-list
            (ai-chat-review-list)
            (should (equal (cdr (assoc new (ai-chat-rl--rows)))
                           (list "Claude's change" "1/1" (abbreviate-file-name new))))
            (should (equal (cdr (assoc gone (ai-chat-rl--rows)))
                           (list "Copilot's change" "1/1" (abbreviate-file-name gone))))))))))

(ert-deftest ai-chat-rlp-test-g-brings-the-list-up-to-date ()
  "RL38, SPEC 5.5: `g' drops a file whose review ended outside the list and adds
a change that began waiting since."
  (ai-chat-rl-with-two-files
    (ai-chat-agent-test-with-siblings ((third "p\nq\n"))
      (ai-chat-rl-with-list
        (ai-chat-review-list)
        (should (= (length (ai-chat-rl--rows)) 2))
        (ai-chat-diff-end 'keep (find-buffer-visiting other))
        ;; Stale: still two rows.
        (should (= (length (ai-chat-rl--rows)) 2))
        (with-current-buffer ai-chat-review-list-buffer-name
          (revert-buffer nil t))
        (should (equal (mapcar #'car (ai-chat-rl--rows)) (list file)))
        (ai-chat-agent-test--play 'copilot-patch third "p\n" "P\n")
        (with-current-buffer ai-chat-review-list-buffer-name
          (revert-buffer nil t))
        (should (equal (sort (mapcar #'car (ai-chat-rl--rows)) #'string<)
                       (sort (list file third) #'string<)))))))

(ert-deftest ai-chat-rlp-test-visit-goes-to-the-first-undecided-unit ()
  "RL41, SPEC 5.5, U15: RET puts point at the first undecided unit, not the first
unit; with everything decided it still shows the review without an error."
  (ai-chat-rl-with-two-files
    (ai-chat-rl--decide file 0 #'ai-chat-diff-accept)
    (ai-chat-rl-with-list
      (ai-chat-review-list)
      (with-current-buffer ai-chat-review-list-buffer-name
        (ai-chat-rl--goto-row file)
        (ai-chat-review-list-visit))
      (with-current-buffer (find-buffer-visiting file)
        (should (= (line-number-at-pos)
                   (line-number-at-pos (overlay-start (ai-chat-test-unit 1))))))
      (ai-chat-rl--decide file 1 #'ai-chat-diff-keep)
      (with-current-buffer ai-chat-review-list-buffer-name
        (ai-chat-rl--goto-row file)
        (ai-chat-review-list-visit)
        (should (eq (current-buffer) (find-buffer-visiting file)))))))

(ert-deftest ai-chat-rlp-test-visit-a-file-that-cannot-be-shown ()
  "RL42, SPEC 5.5: RET on a waiting file whose buffer has unsaved text is a user
error naming the file; the change still waits."
  (ai-chat-rl-with-two-files
    (ai-chat-rl--leave-for-later file)
    (with-current-buffer (find-file-noselect file) (insert "typed\n"))
    (ai-chat-rl-with-list
      (ai-chat-review-list)
      (with-current-buffer ai-chat-review-list-buffer-name
        (ai-chat-rl--goto-row file)
        (let ((err (should-error (ai-chat-review-list-visit) :type 'user-error)))
          (should (equal (cadr err)
                         (format ai-chat-review-list-cannot-show-message
                                 (file-name-nondirectory file)))))))
    (should (gethash file ai-chat-hook--batches))))

(ert-deftest ai-chat-rlp-test-line-command-on-a-file-being-written ()
  "RL50, SPEC 5.5, U19: with the agent's call in flight the line command is a user
error with the busy reason; nothing changes; once the call is over it ends."
  (dolist (state '(reviewing waiting))
    (ert-info ((symbol-name state))
      (ai-chat-rl-with-two-files
        (when (eq state 'waiting) (ai-chat-rl--leave-for-later file))
        (puthash file (list :before "A\nb\nc\nD\n" :existed t :calls 1 :time (float-time))
                 ai-chat-hook--in-flight)
        (ai-chat-rl-with-list
          (ai-chat-review-list)
          (with-current-buffer ai-chat-review-list-buffer-name
            (ai-chat-rl--goto-row file)
            (let ((err (should-error (ai-chat-review-list-take) :type 'user-error)))
              (should (equal (cadr err) (format ai-chat-hook-busy-reason "Claude's change"
                                                (file-name-nondirectory file)))))
            (should (= (length (ai-chat-rl--rows)) 2)))
          (should (equal (ai-chat-test-disk file) "A\nb\nc\nD\n"))
          (should (gethash file ai-chat-hook--batches))
          (remhash file ai-chat-hook--in-flight)
          (with-current-buffer ai-chat-review-list-buffer-name
            (ai-chat-rl--goto-row file)
            (ai-chat-review-list-take)
            (should (equal (mapcar #'car (ai-chat-rl--rows)) (list other))))
          (should (equal (ai-chat-test-disk file) "A\nb\nc\nD\n")))))))

(ert-deftest ai-chat-rlp-test-line-command-on-a-file-changed-on-disk ()
  "RL51, SPEC 5.5, E7: a file changed on disk since the review began: the line command
is a user error with the changed reason, the change is shown in the review, and the
next try ends it."
  (ai-chat-rl-with-two-files
    (ai-chat-rl-with-list
      (ai-chat-review-list)
      (ai-chat-test-write-outside file "A\nb\nC\nD\n")
      (with-current-buffer ai-chat-review-list-buffer-name
        (ai-chat-rl--goto-row file)
        (let ((err (should-error (ai-chat-review-list-take) :type 'user-error)))
          (should (equal (cadr err) (format ai-chat-hook-changed-reason
                                            (file-name-nondirectory file)))))
        (should (= (length (ai-chat-rl--rows)) 2)))
      (should (string-search "C" (with-current-buffer (find-buffer-visiting file) (buffer-string))))
      (with-current-buffer ai-chat-review-list-buffer-name
        (ai-chat-rl--goto-row file)
        (ai-chat-review-list-take))
      (should (equal (ai-chat-test-disk file) "A\nb\nC\nD\n"))
      (should-not (member file (ai-chat-review-list-files))))))

(ert-deftest ai-chat-rlp-test-end-all-leaves-a-file-changed-on-disk ()
  "RL57, SPEC 5.5, E7: C/A/K leave a file changed on disk, with the changed reason in
the message, and end the rest; asked again they end it."
  (ai-chat-rl-with-two-files
    (ai-chat-test-write-outside file "A\nb\nC\nD\n")
    (ai-chat-rl-with-messages (ai-chat-review-list-take-all))
    (should (equal (ai-chat-test-disk other) "a\nB\nc\nd\n"))
    (should (equal (ai-chat-review-list-files) (list file)))
    (let ((done (ai-chat-rl--message-matching "1 of 2" ai-chat-rl-messages)))
      (should done)
      (should (string-match-p (regexp-quote (format ai-chat-hook-changed-reason
                                                    (file-name-nondirectory file)))
                              done)))
    (ai-chat-review-list-take-all)
    (should (equal (ai-chat-test-disk file) "A\nb\nC\nD\n"))
    (should-not (ai-chat-review-list-files))))

(ert-deftest ai-chat-rlp-test-end-all-of-every-kind-of-file ()
  "RL60, SPEC 5.4, 5.5: an edited file under review, a new file waiting and a deleted
file under review end together, by take and by keep."
  (dolist (how '(take keep))
    (ert-info ((symbol-name how))
      (ai-chat-test-with-layout "a\nb\nc\nd\n"
        (ai-chat-agent-test-with-siblings ((new nil) (gone "l1\nl2\n"))
          (ai-chat-test-write file "A\nb\nc\nd\n")
          (ai-chat-agent-test--play-new 'claude-write new "one\n")
          (ai-chat-agent-test--play-delete gone)
          (ai-chat-rl--leave-for-later new)
          (should (= (length (ai-chat-review-list-files)) 3))
          (cl-letf (((symbol-function 'yes-or-no-p) (lambda (&rest _) t)))
            (ai-chat-rl-with-messages
              (if (eq how 'take) (ai-chat-review-list-take-all) (ai-chat-review-list-keep-all))))
          (should-not (ai-chat-review-list-files))
          (should (ai-chat-rl--message-matching "3 of 3" ai-chat-rl-messages))
          (if (eq how 'take)
              (progn (should (equal (ai-chat-test-disk file) "A\nb\nc\nd\n"))
                     (should (equal (ai-chat-test-disk new) "one\n"))
                     (should-not (file-exists-p gone)))
            (should (equal (ai-chat-test-disk file) "a\nb\nc\nd\n"))
            (should-not (file-exists-p new))
            (should (equal (ai-chat-test-disk gone) "l1\nl2\n"))))))))

(ert-deftest ai-chat-rlp-test-end-all-of-one-file ()
  "RL60, SPEC 5.5: boundary of one file: the question counts it and it ends."
  (ai-chat-test-with-layout "a\nb\n"
    (let (asked)
      (ai-chat-test-write file "A\nb\n")
      (cl-letf (((symbol-function 'yes-or-no-p) (lambda (prompt) (push prompt asked) t)))
        (ai-chat-rl-with-messages (ai-chat-review-list-take-all)))
      (should (equal asked '("Take every change in every file under review (1)? ")))
      (should (ai-chat-rl--message-matching "Reviews taken whole: 1 of 1" ai-chat-rl-messages))
      (should (equal (ai-chat-test-disk file) "A\nb\n")))))

;;;; 11.4 ai-chat.el

(ert-deftest ai-chat-rlp-test-send-changes-failing-without-output ()
  "RL66, SPEC 5.5: a failing command with no output is a user error naming the command."
  (ai-chat-rl-with-changes "" 2
    (let ((err (should-error (ai-chat-send-changes) :type 'user-error)))
      (should (equal (cadr err) "git --no-pager diff HEAD failed: ")))
    (should-not sent)))

(ert-deftest ai-chat-rlp-test-send-changes-one-over-the-limit ()
  "RL68, SPEC 5.5: max + 1 lines: the first max, then \"[1 lines after]\"."
  (ai-chat-rl-with-changes "+1\n+2\n+3\n+4\n" 0
    (let ((ai-chat-changes-max-lines 3))
      (ai-chat-send-changes))
    (let ((text (ai-chat-command-test--quoted-text sent)))
      (should (string-match-p "\n\\+1\n\\+2\n\\+3\n\\[1 lines after\\]\n```\n\\'" text))
      (should-not (string-match-p "\\+4" text)))))

(ert-deftest ai-chat-rlp-test-send-changes-diff-with-fences ()
  "RL70, SPEC 5.5: a context line of ``` (a space, then the fence) would end the block,
so the fence is longer; a changed line \"+```\" cannot end it, so it is not."
  (ai-chat-rl-with-changes " ```\n-old\n+new\n" 0
    (ai-chat-send-changes)
    (let ((text (ai-chat-command-test--quoted-text sent)))
      (should (string-match-p "^````diff\n ```\n-old\n\\+new\n````\n\\'" text))))
  (ai-chat-rl-with-changes "+```\n+x\n" 0
    (ai-chat-send-changes)
    (let ((text (ai-chat-command-test--quoted-text sent)))
      (should (string-match-p "^```diff\n\\+```\n\\+x\n```\n\\'" text)))))

(ert-deftest ai-chat-rlp-test-send-changes-outside-git-and-before-the-first-commit ()
  "RL72, SPEC 5.5: a project that is no git repository, and one with no commit yet,
make a user error saying the command failed; nothing is sent."
  (skip-unless (executable-find "git"))
  (ai-chat-command-test-with-stubs
    (let ((process-environment
           (append (list "GIT_CONFIG_GLOBAL=/dev/null" "GIT_CONFIG_SYSTEM=/dev/null"
                         (concat "GIT_CEILING_DIRECTORIES="
                                 (directory-file-name (file-name-directory (directory-file-name root)))))
                   process-environment)))
      (let ((err (should-error (ai-chat-send-changes) :type 'user-error)))
        (should (string-match-p "\\`git --no-pager diff HEAD failed: " (cadr err))))
      (should-not sent)
      (should (zerop (process-file "git" nil nil nil "init" "-q")))
      (write-region "one\n" nil (expand-file-name "f.txt" root) nil 'silent)
      (let ((err (should-error (ai-chat-send-changes) :type 'user-error)))
        (should (string-match-p "failed" (cadr err))))
      (should-not sent))))

(ert-deftest ai-chat-rlp-test-project-name-of-a-chat ()
  "RL77, SPEC 5.5: the project named in the notice is the last directory, with or
without a trailing slash."
  (ai-chat-command-test-with-stubs
    (let ((chat (ai-chat-command-test--chat root 'claude)))
      (dolist (directory '("/tmp/projx/" "/tmp/projx"))
        (with-current-buffer chat (setq default-directory directory))
        (should (equal (ai-chat--project-name chat) "projx"))))))

(provide 'ai-chat-review-list-plan-test)
;;; ai-chat-review-list-plan-test.el ends here
