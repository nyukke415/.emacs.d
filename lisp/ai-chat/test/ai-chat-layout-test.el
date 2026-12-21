;;; ai-chat-layout-test.el --- Window layouts x events (TEST-PLAN part 4) -*- lexical-binding: t; -*-

;;; Commentary:

;; SPEC 4.4 (W1-W3) in every window layout L of the test plan, for the
;; events E2 first edit, E2 update, U2 across files, U11, U12 and U15.
;; The agent is played with `ai-chat-test-write' and `ai-chat-test-edit',
;; which run the real hooks.  Batch Emacs has no fringes and no
;; redisplay, so the tests look at `window-buffer', `selected-window'
;; and `window-point'.
;;
;; Each layout is one test per event (`ai-chat-layout-test-deftest').
;; Inside, `file', `buffer' (B), `chat', `chat-window' and `work' (the
;; window the user last worked in that is not the chat, or nil) are
;; bound.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)
(require 'seq)

(defconst ai-chat-layout-test-text "a\nb\nc\nd\n" "The text of F: four lines.")

(defconst ai-chat-layout-test-line-starts '((1 . 1) (2 . 3) (3 . 5) (4 . 7))
  "Position of the start of each line of `ai-chat-layout-test-text'.")

(defun ai-chat-layout-test--line (n)
  "The position of the start of line N of F."
  (alist-get n ai-chat-layout-test-line-starts))

;;;; Layouts

(eval-and-compile
  (defconst ai-chat-layout-test-layouts
    '(only-chat chat-work-file chat-work-other file-selected file-two-windows file-nowhere
      other-frame)
    "The layouts L of TEST-PLAN: the chat only; the chat and a work window
    showing F; the chat and a work window showing another buffer; F in the
    selected window; F in two windows; F in no window (the user is in a window
    showing something else); F on another frame."))

(defvar ai-chat-layout-test--other nil "The buffer of another file, shown in some layouts.")

(defun ai-chat-layout-test--other-buffer ()
  "The buffer shown in the layouts where the work window shows something else."
  (unless (buffer-live-p ai-chat-layout-test--other)
    (setq ai-chat-layout-test--other (get-buffer-create "*layout-other*")))
  ai-chat-layout-test--other)

(defun ai-chat-layout-test--arrange (layout buffer chat)
  "Arrange the windows as LAYOUT says around B (BUFFER) and CHAT. Return (:chat
  WINDOW :work WINDOW-OR-NIL), or nil when the layout cannot be made."
  (delete-other-windows)
  (let* ((first (selected-window))
         (other (ai-chat-layout-test--other-buffer)))
    (pcase layout
      ('only-chat
       (set-window-buffer first chat)
       (list :chat first :work nil))
      ((or 'chat-work-file 'chat-work-other 'file-selected 'file-nowhere)
       (let ((chat-window (split-window-right)))
         (set-window-buffer first (if (memq layout '(chat-work-other file-nowhere)) other buffer))
         (set-window-buffer chat-window chat)
         (select-window (if (memq layout '(file-selected file-nowhere)) first chat-window))
         (list :chat chat-window :work first)))
      ('file-two-windows
       (let* ((middle (split-window-right))
              (chat-window (with-selected-window middle (split-window-right))))
         (set-window-buffer first buffer)
         (set-window-buffer middle buffer)
         (set-window-buffer chat-window chat)
         (select-window chat-window)
         (list :chat chat-window :work first)))
      ('other-frame
       (let ((frame (condition-case nil (make-frame '((visibility . nil))) (error nil)))
             (chat-window (split-window-right)))
         (when frame
           (set-window-buffer first other)
           (set-window-buffer chat-window chat)
           (set-window-buffer (frame-selected-window frame) buffer)
           (select-window chat-window)
           (list :chat chat-window :work first)))))))

(defun ai-chat-layout-test--cleanup ()
  "Delete the frames a layout made."
  (dolist (frame (frame-list))
    (unless (eq frame (car (frame-list)))
      (ignore-errors (delete-frame frame t))))
  (when (buffer-live-p ai-chat-layout-test--other)
    (kill-buffer ai-chat-layout-test--other)))

(defmacro ai-chat-layout-test-with (layout &rest body)
  "Run BODY with F reviewable in the window LAYOUT, in the `batch' style.
Binds `file', `buffer', `chat', `chat-window' and `work'.  Skips the test
when the layout cannot be made (a second frame in --batch)."
  (declare (indent 1) (debug t))
  `(ai-chat-test-with-layout ai-chat-layout-test-text
     (let ((arranged (ai-chat-layout-test--arrange ,layout buffer chat)))
       (unless arranged (ert-skip (format "layout %s cannot be made in this Emacs" ,layout)))
       (let ((chat-window (plist-get arranged :chat))
             (work (plist-get arranged :work))
             ;; A frame of normal size: the batch one is too small to split.
             (split-height-threshold 10)
             (split-width-threshold 40))
         (ignore work)
         (unwind-protect (progn ,@body)
           (ai-chat-layout-test--cleanup))))))

(defmacro ai-chat-layout-test-deftest (name docstring &rest body)
  "Define a test NAME-LAYOUT for each layout; BODY runs with `layout' bound.
DOCSTRING names the SPEC items; the layout is added to it."
  (declare (indent 2) (debug t))
  `(progn
     ,@(mapcar (lambda (layout)
                 `(ert-deftest ,(intern (format "%s-%s" name layout)) ()
                    ,(format "%s\nLayout: %s." docstring layout)
                    (let ((layout ',layout)) ,@body)))
               ai-chat-layout-test-layouts)))

;;;; Looking at the windows

(defun ai-chat-layout-test--windows ()
  "Every window of every frame, minibuffers left out."
  (cl-mapcan (lambda (frame) (window-list frame 'never)) (frame-list)))

(defun ai-chat-layout-test--snapshot ()
  "What the frames and windows look like now, for comparing."
  (list :frames (frame-list)
        :frame (selected-frame)
        :selected (selected-window)
        :windows (mapcar (lambda (window) (list window (window-buffer window) (window-point window)))
                         (ai-chat-layout-test--windows))))

(defun ai-chat-layout-test--shown-p (buffer)
  "Non-nil when BUFFER is shown in a window of any frame."
  (and (get-buffer-window buffer t) t))

(defun ai-chat-layout-test--chat-selected-p (chat)
  "Non-nil when the selected window shows CHAT."
  (eq (window-buffer (selected-window)) chat))

(defun ai-chat-layout-test--place-points (buffer)
  "Put the point of each window that shows BUFFER on a line of F, and return them.
The first window gets the changed line 2, the others the line 4, so that a
review that moved a window's point would show."
  (let ((first t))
    (dolist (window (get-buffer-window-list buffer nil t))
      (set-window-point window (ai-chat-layout-test--line (if first 2 4)))
      (setq first nil))))

(defun ai-chat-layout-test--hide (buffer)
  "Make no window show BUFFER: they show the other buffer."
  (dolist (window (get-buffer-window-list buffer nil t))
    (set-window-buffer window (ai-chat-layout-test--other-buffer))))

(defun ai-chat-layout-test-capturing (function)
  "Call FUNCTION; return the messages it gave, oldest first."
  (let (messages)
    (cl-letf (((symbol-function 'message)
               (lambda (format-string &rest args)
                 (when format-string
                   (push (apply #'format-message format-string args) messages))
                 nil)))
      (funcall function))
    (nreverse messages)))

(defun ai-chat-layout-test--tells-how-to-see-p (messages)
  "Non-nil when one of MESSAGES says how to see the change.
That is the key of `ai-chat-review-changes', or M-x and its name."
  (seq-some (lambda (text) (string-match-p "ai-chat-review-changes\\|C-z C-v" text))
            messages))

(defun ai-chat-layout-test--states-of (file)
  "The states of the units of the review of FILE."
  (with-current-buffer (find-buffer-visiting file) (ai-chat-test-states)))

;;;; The invariants

(defun ai-chat-layout-test--check-w1 (before chat chat-window &optional new-windows-ok)
  "W1 after an event: the chat window still shows CHAT, no window is gone, and no
frame is made (BEFORE is the snapshot from before).  Unless NEW-WINDOWS-OK, no
window is made either."
  (should (seq-set-equal-p (plist-get before :frames) (frame-list)))
  (should (window-live-p chat-window))
  (should (eq (window-buffer chat-window) chat))
  (dolist (entry (plist-get before :windows))
    (should (window-live-p (car entry))))
  (unless new-windows-ok
    (should (seq-set-equal-p (mapcar #'car (plist-get before :windows))
                             (ai-chat-layout-test--windows)))))

(defun ai-chat-layout-test--check-w2 (before buffer chat work messages)
  "W2 after an agent event on BUFFER: the selected window is as it was; windows
  that showed it keep their point; a window shows something else only when the
  chat was selected and BUFFER was not shown, and then it is WORK that shows
  BUFFER; else a message tells how to see the change; the mode line counts it."
  (let* ((promoted (and (not (seq-some (lambda (entry) (eq (nth 1 entry) buffer))
                                       (plist-get before :windows)))
                        (eq (window-buffer (plist-get before :selected)) chat)
                        work)))
    (should (eq (selected-window) (plist-get before :selected)))
    (should (eq (selected-frame) (plist-get before :frame)))
    (dolist (entry (plist-get before :windows))
      (pcase-let ((`(,window ,was ,point) entry))
        (ert-info ((format "window showing %s" (buffer-name was)))
          (should (eq (window-buffer window) (if (and promoted (eq window work)) buffer was)))
          (when (eq was buffer)
            (should (= (window-point window) point))))))
    (unless (ai-chat-layout-test--shown-p buffer)
      (should (ai-chat-layout-test--tells-how-to-see-p messages)))
    (should (equal (ai-chat--review-count-lighter)
                   (format ai-chat-review-count-format 1)))))

(defun ai-chat-layout-test--agent-event (before buffer chat chat-window work function)
  "Run FUNCTION, an agent's edit, and check W1 and W2 against BEFORE."
  (let ((messages (ai-chat-layout-test-capturing function)))
    (ai-chat-layout-test--check-w1 before chat chat-window)
    (ai-chat-layout-test--check-w2 before buffer chat work messages)
    messages))

(defun ai-chat-layout-test--edit-b (file)
  "The agent changes line 2 of FILE, keeping every length (so the points stay
  valid)."
  (should (equal (ai-chat-test-edit file "b\n" "B\n") "allow")))

(defun ai-chat-layout-test--edit-d (file)
  "The agent changes line 4 of FILE too."
  (should (equal (ai-chat-test-edit file "d\n" "D\n") "allow")))

;;;; E2: first edit, update (W1, W2)

(ai-chat-layout-test-deftest ai-chat-layout-test-e2-first-edit
    "W1, W2, E2: the agent's first edit of F starts a review; it never changes the
selected window or the points of windows showing B, shows B in the work window only
when the chat is selected and B is not shown, else says how to see it."
  (ai-chat-layout-test-with layout
    (ai-chat-layout-test--place-points buffer)
    (let ((before (ai-chat-layout-test--snapshot)))
      (ai-chat-layout-test--agent-event before buffer chat chat-window work
                                        (lambda () (ai-chat-layout-test--edit-b file)))
      (should (equal (ai-chat-layout-test--states-of file) '(undecided)))
      (ai-chat-test-in-review file))))

(ai-chat-layout-test-deftest ai-chat-layout-test-e2-update
    "W1, W2, E2: a further edit while F is under review (3.4), with B as the layout
leaves it: same rules as for the first edit; windows showing B keep their point."
  (ai-chat-layout-test-with layout
    (ai-chat-layout-test--edit-b file)
    (ai-chat-layout-test--place-points buffer)
    (let ((before (ai-chat-layout-test--snapshot)))
      (ai-chat-layout-test--agent-event before buffer chat chat-window work
                                        (lambda () (ai-chat-layout-test--edit-d file)))
      (should (equal (ai-chat-layout-test--states-of file) '(undecided undecided)))
      (ai-chat-test-in-review file))))

(ai-chat-layout-test-deftest ai-chat-layout-test-e2-update-with-b-hidden
    "W1, W2, E2: a further edit while F is under review and no window shows B: B goes
to the work window only when the chat is selected, else a message tells how to see it."
  (ai-chat-layout-test-with layout
    (ai-chat-layout-test--edit-b file)
    (ai-chat-layout-test--hide buffer)
    (let ((before (ai-chat-layout-test--snapshot)))
      (ai-chat-layout-test--agent-event before buffer chat chat-window work
                                        (lambda () (ai-chat-layout-test--edit-d file)))
      (ai-chat-test-in-review file))))

;;;; Several agent events in a row (W2 each time)

(ai-chat-layout-test-deftest ai-chat-layout-test-e2-twice-never-moves-the-user
    "W2, E2: two edits in a row (first, then update) leave the selected window as
it was after each one."
  (ai-chat-layout-test-with layout
    (let ((selected (selected-window)))
      (ai-chat-layout-test-capturing (lambda () (ai-chat-layout-test--edit-b file)))
      (should (eq (selected-window) selected))
      (ai-chat-layout-test-capturing (lambda () (ai-chat-layout-test--edit-d file)))
      (should (eq (selected-window) selected))
      (should (window-live-p chat-window))
      (should (eq (window-buffer chat-window) chat)))))

;;;; U2: next hunk, past the last one, across files (W1, W3)

(defun ai-chat-layout-test--user-in (buffer work)
  "Put the user in a window showing BUFFER: one that shows it, else WORK.
Return the window, or nil when there is none."
  (when-let* ((window (or (get-buffer-window buffer 'visible)
                          (and (window-live-p work) work))))
    (set-window-buffer window buffer)
    (select-window window)
    window))

(ai-chat-layout-test-deftest ai-chat-layout-test-u2-next-file
    "U2, W1, W3: C-c C-n past the last unit shows the next file under review and
selects its window; the chat keeps its window, no window is deleted, no frame made."
  (ai-chat-layout-test-with layout
    (let ((file1 file) (buffer1 buffer))
      (ai-chat-test-with-file ai-chat-layout-test-text
        (let ((file2 file))
          (ai-chat-layout-test--edit-b file1)
          (ai-chat-layout-test-capturing (lambda () (ai-chat-layout-test--edit-b file2)))
          (let ((buffer2 (find-buffer-visiting file2)))
            (should buffer2)
            (unless (ai-chat-layout-test--user-in buffer1 work)
              (ert-skip "the user has no window to press C-c C-n in"))
            (let ((before (ai-chat-layout-test--snapshot)))
              (with-current-buffer buffer1
                (goto-char (ai-chat-layout-test--line 2))
                (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
                (ai-chat-diff-next-hunk))
              (ai-chat-layout-test--check-w1 before chat chat-window t)
              (should (eq (window-buffer (selected-window)) buffer2))
              (should (eq (get-buffer-window buffer2 t) (selected-window)))
              ;; B1 is still under review, with its decision.
              (should (equal (ai-chat-layout-test--states-of file1) '(take)))
              (ai-chat-test-in-review file2))))))))

(ai-chat-layout-test-deftest ai-chat-layout-test-u2-no-more-changes
    "U2, W3: C-c C-n past the last unit with no other file under review only says so:
no window is selected or changed."
  (ai-chat-layout-test-with layout
    (ai-chat-layout-test--edit-b file)
    (unless (ai-chat-layout-test--user-in buffer work)
      (ert-skip "the user has no window to press C-c C-n in"))
    (let ((before (ai-chat-layout-test--snapshot))
          (messages (ai-chat-layout-test-capturing
                     (lambda ()
                       (with-current-buffer buffer
                         (goto-char (ai-chat-layout-test--line 2))
                         (ai-chat-diff-next-hunk))))))
      (should (seq-some (lambda (text) (string-match-p "No more undecided" text)) messages))
      (ai-chat-layout-test--check-w1 before chat chat-window)
      (should (eq (selected-window) (plist-get before :selected)))
      (should (equal (mapcar (lambda (entry) (window-buffer (car entry))) (plist-get before :windows))
                     (mapcar #'cadr (plist-get before :windows)))))))

;;;; U11: kill B (W1, W3)

(ai-chat-layout-test-deftest ai-chat-layout-test-u11-kill
    "U11, W1, W3: killing B leaves the change Pending, counted on the mode line, and
the chat keeps its window; no window is deleted, none selected, no frame made."
  (ai-chat-layout-test-with layout
    (ai-chat-layout-test--edit-b file)
    (let ((before (ai-chat-layout-test--snapshot))
          (kill-buffer-query-functions nil))
      (ai-chat-layout-test-capturing
       (lambda () (with-current-buffer buffer (kill-buffer))))
      (ai-chat-layout-test--check-w1 before chat chat-window)
      (should (eq (selected-window) (plist-get before :selected)))
      (should (eq (selected-frame) (plist-get before :frame)))
      (should (member file (ai-chat-hook-pending-files)))
      (should (equal (ai-chat--review-count-lighter) (format ai-chat-review-count-format 1)))
      (should-not (seq-some (lambda (window) (eq (window-buffer window) buffer))
                            (ai-chat-layout-test--windows))))))

;;;; U12: revert B (W1, W3)

(ai-chat-layout-test-deftest ai-chat-layout-test-u12-revert
    "U12, W1, W3: reverting B starts the review again from D, every unit undecided,
O = baseline; the chat keeps its window; no window deleted, none selected, no frame."
  (ai-chat-layout-test-with layout
    (should (equal (ai-chat-test-write file "a\nB\nc\nD\n") "allow"))
    (with-current-buffer buffer (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept))
    (should (equal (ai-chat-layout-test--states-of file) '(take undecided)))
    (let ((before (ai-chat-layout-test--snapshot)))
      (ai-chat-layout-test-capturing
       (lambda () (with-current-buffer buffer (revert-buffer t t))))
      (ai-chat-layout-test--check-w1 before chat chat-window t)
      (should (eq (selected-window) (plist-get before :selected)))
      (should (eq (selected-frame) (plist-get before :frame)))
      (should (eq (find-buffer-visiting file) buffer))
      (should (equal (ai-chat-layout-test--states-of file) '(undecided undecided)))
      (with-current-buffer buffer
        (should (equal (plist-get ai-chat-diff--state :original) ai-chat-layout-test-text)))
      (should (equal (ai-chat-test-disk file) "a\nB\nc\nD\n"))
      (ai-chat-test-in-review file))))

;;;; U15: C-z C-v (W1, W3)

(defun ai-chat-layout-test--press-review-changes ()
  "Do what C-z C-v does from the buffer of the selected window."
  (set-buffer (window-buffer (selected-window)))
  (let ((last-command nil)) (call-interactively #'ai-chat-review-changes)))

(ai-chat-layout-test-deftest ai-chat-layout-test-u15-shows-the-pending-change
    "U15, W1, W3: C-z C-v shows a Pending change (B killed) in a window and selects it;
the chat keeps its window; no window is deleted, no frame is made."
  (ai-chat-layout-test-with layout
    (ai-chat-layout-test--edit-b file)
    (let ((kill-buffer-query-functions nil))
      (with-current-buffer buffer (kill-buffer)))
    (should (member file (ai-chat-hook-pending-files)))
    (let ((before (ai-chat-layout-test--snapshot)))
      (ai-chat-layout-test-capturing #'ai-chat-layout-test--press-review-changes)
      (ai-chat-layout-test--check-w1 before chat chat-window t)
      (let ((new (find-buffer-visiting file)))
        (should new)
        (should (buffer-local-value 'ai-chat-diff--state new))
        (should (eq (window-buffer (selected-window)) new))
        (should (eq (selected-frame) (plist-get before :frame))))
      (ai-chat-test-in-review file))))

(ai-chat-layout-test-deftest ai-chat-layout-test-u15-shows-a-review-not-shown
    "U15, W1, W3: C-z C-v with a review under way that no window shows selects a window
showing it, at an undecided unit; the chat keeps its window; no window deleted."
  (ai-chat-layout-test-with layout
    (ai-chat-layout-test--edit-b file)
    (ai-chat-layout-test--hide buffer)
    (let ((before (ai-chat-layout-test--snapshot)))
      (ai-chat-layout-test-capturing #'ai-chat-layout-test--press-review-changes)
      (ai-chat-layout-test--check-w1 before chat chat-window t)
      (should (eq (window-buffer (selected-window)) buffer))
      (should (= (with-current-buffer buffer
                   (line-number-at-pos (window-point (selected-window))))
                 2))
      (ai-chat-test-in-review file))))

(ert-deftest ai-chat-layout-test-u15-next-unit-here ()
  "U15, W3: C-z C-v in a review with an undecided unit goes to the next one here,
without selecting another window."
  (ai-chat-layout-test-with 'file-selected
    (should (equal (ai-chat-test-write file "a\nB\nc\nD\n") "allow"))
    (let ((before (ai-chat-layout-test--snapshot)))
      (with-current-buffer buffer
        (goto-char (point-min))
        (ai-chat-layout-test-capturing #'ai-chat-layout-test--press-review-changes)
        (should (= (line-number-at-pos) 2)))
      (ai-chat-layout-test--check-w1 before chat chat-window)
      (should (eq (selected-window) (plist-get before :selected))))))

(ert-deftest ai-chat-layout-test-u15-nothing-waits ()
  "U15, W3: C-z C-v with no change waiting only says so."
  (ai-chat-layout-test-with 'chat-work-file
    (let* ((before (ai-chat-layout-test--snapshot))
           (messages (ai-chat-layout-test-capturing #'ai-chat-layout-test--press-review-changes)))
      (should (seq-some (lambda (text) (string-match-p "No changes wait" text)) messages))
      (ai-chat-layout-test--check-w1 before chat chat-window)
      (should (eq (selected-window) (plist-get before :selected))))))

(provide 'ai-chat-layout-test)
;;; ai-chat-layout-test.el ends here
