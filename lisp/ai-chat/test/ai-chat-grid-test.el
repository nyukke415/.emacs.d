;;; ai-chat-grid-test.el --- File states x agent actions x user endings -*- lexical-binding: t; -*-

;;; Commentary:

;; A table of every combination of
;;
;;   STATE   what F is before the agent's call:
;;           not-visited, visited (buffer, unmodified), shown (the buffer in
;;           a window), pending (a review killed earlier), reviewing (a
;;           review with a unit taken and a unit kept),
;;   ACTION  what the agent does in one call:
;;           Claude Edit, Claude Write (whole file), Claude Write of a new
;;           file, Copilot apply_patch Update / Add / Delete / Move, a patch
;;           of two files, an empty file made or deleted, a call that
;;           leaves F as it is,
;;   ENDING  how the user ends:
;;           take all + finish, keep all + finish, mixed + finish, reject
;;           (C-c C-k), kill the buffer and the next edit shows the change
;;           again, revert the buffer,
;;
;; one ert test each, named `ai-chat-grid-test-ACTION-STATE-ENDING'.  A
;; failure names the combination.
;;
;; The expected results come from SPEC 3.1-3.5, 5.1 and 5.4 by the model
;; below, written apart from the code: for each file the call touches, the
;; original O and the proposal P the review must show (as segments: text
;; kept and units (OLD . NEW)); what the user's ending makes of them; and
;; when the file is gone and the buffer killed (an empty result of a file
;; the agent made or deleted).  After each ending the checks are: the disk,
;; the buffer (killed, or alive, unmodified, showing the result), no review,
;; no call in flight, nothing pending (unless the user killed the buffer),
;; and the number of notes (one when the result is not what the agent wrote).
;;
;; Combinations SPEC makes impossible are left out where the actions and
;; states are tabled (`ai-chat-grid--states-of'):
;; - a file the agent makes needs F missing; a buffer visiting the missing
;;   file stands for "visited" and "shown"; pending and reviewing need an
;;   earlier edit of F, which makes F exist: "Write over it" is the whole
;;   write action;
;; - deleting an empty file needs an empty F, which a review of an earlier
;;   edit cannot leave: no pending or reviewing state;
;; - a call that changes nothing has no review to end, except in the
;;   reviewing state, where the review goes on as it was.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)
(require 'ai-chat-agent-test)

;;;; The files

(defconst ai-chat-grid-text "a\nb\nc\nd\n" "What F holds to begin with.")
(defconst ai-chat-grid-pending-text "a\nB\nc\nd\n"
  "What F holds after the edit that was left for later (state pending).")
(defconst ai-chat-grid-reviewing-disk "a\nB\nc\nD\n"
  "What F holds, the agent's text, in the state reviewing.")
(defconst ai-chat-grid-reviewing-result "a\nB\nc\nd\n"
  "R in the state reviewing: B taken, D kept.")
(defconst ai-chat-grid-new-text "x\ny\n" "What a new file holds.")

(defvar ai-chat-grid--files nil "Alist of the symbols f, g, m and their file names.")

(defvar ai-chat-grid--dir nil "The temporary directory of the files; the cwd of the agent's calls.")

(defun ai-chat-grid--path (name)
  "The file the symbol NAME stands for."
  (alist-get name ai-chat-grid--files))

(defmacro ai-chat-grid-with-files (&rest body)
  "Run BODY in a temporary directory, ready for the batch style."
  (declare (indent 0) (debug t))
  `(let* ((ai-chat-hook-review-style 'batch)
          (ai-chat-hook-call-timeout 60)
          (ai-chat-grid--dir (file-name-as-directory (make-temp-file "ai-chat-grid" t)))
          (ai-chat-grid--files (mapcar (lambda (name)
                                         (cons name (expand-file-name (format "%s.txt" name) ai-chat-grid--dir)))
                                       '(f g m)))
          (before (current-window-configuration)))
     (ai-chat-test-reset)
     (delete-other-windows)
     (unwind-protect (progn ,@body)
       (dolist (entry ai-chat-grid--files) (ai-chat-test-forget-file (cdr entry)))
       (delete-directory ai-chat-grid--dir t)
       (set-window-configuration before)
       (ai-chat-test-reset))))

;;;; The model

(defun ai-chat-grid--lines (text)
  "The lines of TEXT, each with its newline."
  (split-string text "^" t))

(defun ai-chat-grid--segments (old new)
  "How OLD became NEW, as a list of strings (kept text) and (OLD . NEW) units.
A text made empty is one unit; a text made from nothing a unit per line;
otherwise both have the same number of lines and differ line for line."
  (cond ((string= old new) (list old))
        ((string-empty-p new) (list (cons old "")))
        ((string-empty-p old) (mapcar (lambda (line) (cons "" line)) (ai-chat-grid--lines new)))
        (t (let ((olds (ai-chat-grid--lines old)) (news (ai-chat-grid--lines new)) segments)
             (should (= (length olds) (length news)))
             (cl-mapc (lambda (o n)
                        (if (and (string= o n) (stringp (car segments)))
                            (setcar segments (concat (car segments) o))
                          (push (if (string= o n) o (cons o n)) segments)))
                      olds news)
             (nreverse segments)))))

(defun ai-chat-grid--units (segments)
  "The units (OLD . NEW) of SEGMENTS."
  (seq-filter #'consp segments))

(defun ai-chat-grid--original (segments)
  "O of SEGMENTS."
  (mapconcat (lambda (s) (if (consp s) (car s) s)) segments ""))

(defun ai-chat-grid--final (segments ending)
  "What the user's ENDING (take-all, keep-all, mixed, reject) makes of SEGMENTS.
Mixed takes the first unit and keeps the others."
  (let ((index -1))
    (mapconcat (lambda (s)
                 (cond ((stringp s) s)
                       (t (cl-incf index)
                          (if (or (eq ending 'take-all) (and (eq ending 'mixed) (= index 0)))
                              (cdr s)
                            (car s)))))
               segments "")))

(defun ai-chat-grid--transform (text)
  "TEXT as the agent changes it in an edit: its first line `a' made `A'."
  (string-replace "a\n" "A\n" text))

(defun ai-chat-grid--states-of (action)
  "The states ACTION is tried in (see Commentary for the ones left out)."
  (pcase action
    ((or 'create 'add 'create-empty) '(not-visited visited shown))
    ('delete-empty '(not-visited visited shown))
    ('unchanged '(not-visited visited shown pending reviewing))
    (_ '(not-visited visited shown pending reviewing))))

(defun ai-chat-grid--initial (action)
  "What F holds before ACTION: a text, or nil for no file."
  (pcase action
    ((or 'create 'add 'create-empty) nil)
    ('delete-empty "")
    (_ ai-chat-grid-text)))

(defun ai-chat-grid--disk-before (action state)
  "What F holds on disk just before ACTION in STATE (nil: no file)."
  (pcase state
    ('pending ai-chat-grid-pending-text)
    ('reviewing ai-chat-grid-reviewing-disk)
    (_ (ai-chat-grid--initial action))))

(defun ai-chat-grid--disk-after (action disk)
  "What F holds on disk after ACTION, which found DISK (nil: no file)."
  (pcase action
    ((or 'edit 'write 'update 'two-files) (ai-chat-grid--transform disk))
    ((or 'create 'add) ai-chat-grid-new-text)
    ('create-empty "")
    ((or 'delete 'move 'delete-empty) nil)
    ('unchanged disk)))

(defun ai-chat-grid--model (action state)
  "The episodes ACTION makes in STATE: a list of plists, one per file (f, g, m).
Each has :file, :segments (nil when no review is to be seen), :agent (what the
agent left on disk, nil for no file), :created, :baseline (the original of the
whole change when the user kills the buffer or reverts) and :prior (the
states of the units in segments, when the call leaves them as they are)."
  (let* ((disk (ai-chat-grid--disk-before action state))
         (after (ai-chat-grid--disk-after action disk))
         (baseline (pcase state
                     ((or 'pending 'reviewing) ai-chat-grid-text)
                     (_ (or disk ""))))
         (created (memq action '(create add create-empty)))
         (episodes nil))
    (cl-flet ((add (file segments agent created baseline &rest keys)
                (push (append (list :file file :segments segments :agent agent :created created
                                    :baseline baseline)
                              keys)
                      episodes)))
      ;; F
      (cond
       ;; Pending: nothing shown when the call changed nothing.
       ((and (eq action 'unchanged) (eq state 'pending))
        (add 'f nil after nil baseline :waits t))
       ;; Reviewing: the call leaves it as it was.
       ((and (eq action 'unchanged) (eq state 'reviewing))
        (add 'f (list "a\n" (cons "b\n" "B\n") "c\n" (cons "d\n" "D\n")) after nil baseline
             :prior '(take keep)))
       ;; Reviewing: O' = R, P' = the merge (SPEC 3.4).
       ((eq state 'reviewing)
        (add 'f (ai-chat-grid--segments ai-chat-grid-reviewing-result (or (and after (ai-chat-grid--transform
                                                                                    ai-chat-grid-reviewing-result))
                                                                          ""))
             after nil baseline))
       (t
        (add 'f (let ((o (if (eq state 'pending) ai-chat-grid-text (or disk "")))
                      (p (or after "")))
                  (and (not (string= o p)) (ai-chat-grid--segments o p)))
             after (and created t) baseline)))
      ;; The other files of the call.
      (pcase action
        ('two-files
         (add 'g (ai-chat-grid--segments ai-chat-grid-text (ai-chat-grid--transform ai-chat-grid-text))
              (ai-chat-grid--transform ai-chat-grid-text) nil ai-chat-grid-text))
        ('move
         (add 'm (ai-chat-grid--segments "" disk) disk t ""))))
    (nreverse episodes)))

;;;; Playing the call

(defun ai-chat-grid--prepare (action state)
  "Bring F into STATE before ACTION; the other files of ACTION exist as it needs."
  (let ((file (ai-chat-grid--path 'f))
        (initial (ai-chat-grid--initial action)))
    (when initial (ai-chat-test-write-outside file initial))
    (when (eq action 'two-files)
      (ai-chat-test-write-outside (ai-chat-grid--path 'g) ai-chat-grid-text))
    (pcase state
      ('not-visited nil)
      ('visited (find-file-noselect file))
      ('shown (switch-to-buffer (find-file-noselect file)))
      ('pending
       (ai-chat-agent-test--play 'claude-edit file "b\n" "B\n" ai-chat-grid--dir)
       (with-current-buffer (find-buffer-visiting file)
         (let ((kill-buffer-query-functions nil)) (kill-buffer))))
      ('reviewing
       (ai-chat-agent-test--play 'claude-write file "b\nc\nd\n" "B\nc\nD\n" ai-chat-grid--dir)
       (ai-chat-test-in-review file
         (ai-chat-test-decide-unit 0 #'ai-chat-diff-accept)
         (ai-chat-test-decide-unit 1 #'ai-chat-diff-keep))))))

(defun ai-chat-grid--call (action state)
  "Play the agent's ACTION on F (and the others it touches)."
  (let* ((file (ai-chat-grid--path 'f))
         (disk (ai-chat-grid--disk-before action state))
         (after (ai-chat-grid--disk-after action disk)))
    (pcase action
      ('edit (ai-chat-agent-test--play 'claude-edit file "a\n" "A\n" ai-chat-grid--dir))
      ('write (ai-chat-agent-test--play 'claude-write file "a\n" "A\n" ai-chat-grid--dir))
      ('update (ai-chat-agent-test--play 'copilot-patch file "a\n" "A\n" ai-chat-grid--dir))
      ('create (ai-chat-agent-test--play-new 'claude-write file ai-chat-grid-new-text))
      ('add (ai-chat-agent-test--play-new 'copilot-patch file ai-chat-grid-new-text))
      ('create-empty (ai-chat-agent-test--play-new 'claude-write file ""))
      ((or 'delete 'delete-empty) (ai-chat-agent-test--play-delete file))
      ('move
       (let ((to (ai-chat-grid--path 'm)))
         (ai-chat-agent-test--play-patch
          (concat "*** Begin Patch\n*** Update File: " file "\n*** Move to: " to "\n*** End Patch")
          ai-chat-grid--dir (lambda () (ai-chat-test-write-outside to disk) (delete-file file)))))
      ('two-files
       (let ((other (ai-chat-grid--path 'g)))
         (ai-chat-agent-test--play-patch
          (concat "*** Begin Patch\n"
                  "*** Update File: " file "\n@@\n-a\n+A\n"
                  "*** Update File: " other "\n@@\n-a\n+A\n"
                  "*** End Patch")
          ai-chat-grid--dir
          (lambda ()
            (ai-chat-test-write-outside file after)
            (ai-chat-test-write-outside other (ai-chat-grid--transform ai-chat-grid-text))))))
      ('unchanged
       (ai-chat-agent-test--run
        'claude
        (ai-chat-test-claude-input "Write" `((file_path . ,file) (content . ,disk))
                                   (ai-chat-test--next-id) ai-chat-grid--dir)
        (lambda () (ai-chat-test-write-outside file disk)))))))

;;;; Looking at the results

(defun ai-chat-grid--should-show (episode)
  "After the call, the review of EPISODE is on the screen as the model says, or
there is none."
  (let* ((file (ai-chat-grid--path (plist-get episode :file)))
         (segments (plist-get episode :segments))
         (agent (plist-get episode :agent)))
    ;; The disk holds what the agent left.
    (should (equal (ai-chat-test-disk file) agent))
    (should-not (gethash file ai-chat-hook--in-flight))
    (cond
     ((or (null segments) (plist-get episode :waits))
      (should-not (let ((buffer (find-buffer-visiting file)))
                    (and buffer (buffer-local-value 'ai-chat-diff--state buffer))))
      (should (eq (and (member file (ai-chat-hook-pending-files)) t) (and (plist-get episode :waits) t))))
     (t
      (ai-chat-test-in-review file
        (let ((units (ai-chat-grid--units segments))
              (prior (plist-get episode :prior)))
          (should (equal (plist-get ai-chat-diff--state :original)
                         (ai-chat-grid--original segments)))
          (should (equal (ai-chat-test-unit-texts)
                         (cl-loop for unit in units for i from 0
                                  collect (list (or (nth i prior) 'undecided) (car unit) (cdr unit)))))
          ;; A unit kept shows its original, any other its proposal.
          (should (equal (ai-chat-test-text)
                         (let ((index -1))
                           (mapconcat (lambda (s)
                                        (cond ((stringp s) s)
                                              ((eq (nth (cl-incf index) prior) 'keep) (car s))
                                              (t (cdr s))))
                                      segments "")))))
        (should (member file (ai-chat-hook-pending-files)))))))
  (should-not (ai-chat-test-note-texts)))

(defun ai-chat-grid--reviewed (episode)
  "Non-nil when the review of EPISODE is on the screen after the call."
  (and (plist-get episode :segments) (not (plist-get episode :waits))))

;;;; The user's endings

(defun ai-chat-grid--decide (episode ending)
  "In the review of EPISODE decide as ENDING says and finish or reject it."
  (let* ((file (ai-chat-grid--path (plist-get episode :file)))
         (count (length (ai-chat-grid--units (plist-get episode :segments)))))
    (ai-chat-test-in-review file
      (pcase ending
        ('reject (ai-chat-diff-quit))
        (_ (dotimes (i count)
             (ai-chat-test-decide-unit
              i (if (or (eq ending 'take-all) (and (eq ending 'mixed) (= i 0)))
                    #'ai-chat-diff-accept #'ai-chat-diff-keep)))
           (ai-chat-diff-finish))))))

(defun ai-chat-grid--should-have-ended (episode final)
  "Check what is left of EPISODE's file once the user ended with the result FINAL.
An episode with no review (nothing to show, or a change left pending) is as
the call left it."
  (let* ((file (ai-chat-grid--path (plist-get episode :file)))
         ;; An empty result of a file the agent made, or that is gone, is no file.
         (gone (and (ai-chat-grid--reviewed episode) (string-empty-p final)
                    (or (plist-get episode :created) (null (plist-get episode :agent))))))
    (should-not (gethash file ai-chat-hook--in-flight))
    (should (eq (and (member file (ai-chat-hook-pending-files)) t) (and (plist-get episode :waits) t)))
    (cond
     (gone (should (ai-chat-agent-test--killed-p file))
           (should-not (file-exists-p file)))
     ((not (ai-chat-grid--reviewed episode))
      (should (equal (ai-chat-test-disk file) (plist-get episode :agent)))
      (should-not (let ((buffer (find-buffer-visiting file)))
                    (and buffer (buffer-local-value 'ai-chat-diff--state buffer)))))
     (t
      (should (equal (ai-chat-test-disk file) final))
      (when-let* ((buffer (find-buffer-visiting file)))
        (with-current-buffer buffer
          (ai-chat-test-check)
          (should-not ai-chat-diff--state)
          (should-not (buffer-modified-p))
          (should (equal (ai-chat-test-text) final))))))))

(defun ai-chat-grid--notes-due (episode final)
  "How many notes the end of EPISODE with the result FINAL leaves: one when the
result is not what the agent wrote."
  (if (equal final (or (plist-get episode :agent) "")) 0 1))

(defun ai-chat-grid--end-by-deciding (episodes ending)
  "End the reviews of EPISODES (take-all, keep-all, mixed, reject) and check them."
  (let ((notes 0))
    (dolist (episode episodes)
      (when (ai-chat-grid--reviewed episode)
        (ai-chat-grid--decide episode ending))
      (let ((final (if (ai-chat-grid--reviewed episode)
                       (ai-chat-grid--final (plist-get episode :segments) ending)
                     (or (plist-get episode :agent) ""))))
        (ai-chat-grid--should-have-ended episode final)
        (when (ai-chat-grid--reviewed episode)
          (cl-incf notes (ai-chat-grid--notes-due episode final)))))
    (should-not (ai-chat-diff-review-buffers))
    (should (= (length (ai-chat-test-note-texts)) notes))))

(defun ai-chat-grid--next-edit (file)
  "The agent writes FILE again: what it held (nothing when gone) and a line more.
Return the text."
  (let ((text (concat (or (ai-chat-test-disk file) "") "z\n")))
    (should (equal (ai-chat-test-write file text :cwd ai-chat-grid--dir) "allow"))
    text))

(defun ai-chat-grid--end-by-killing (episodes)
  "Kill the buffers of the reviews of EPISODES; the changes are pending, nothing is
lost, the next edit of each shows its change again from the first original."
  (let ((reviewed (seq-filter #'ai-chat-grid--reviewed episodes)))
    (dolist (episode reviewed)
      (let ((file (ai-chat-grid--path (plist-get episode :file))))
        (with-current-buffer (find-buffer-visiting file)
          (let ((kill-buffer-query-functions nil)) (kill-buffer)))))
    (dolist (episode reviewed)
      (let ((file (ai-chat-grid--path (plist-get episode :file))))
        (should-not (find-buffer-visiting file))
        (should (member file (ai-chat-hook-pending-files)))
        (should (equal (ai-chat-test-disk file) (plist-get episode :agent)))))
    (should-not (ai-chat-diff-review-buffers))
    (should-not (ai-chat-test-note-texts))
    ;; The next edit of each shows the change from the baseline to the disk.
    (dolist (episode reviewed)
      (let* ((file (ai-chat-grid--path (plist-get episode :file)))
             (text (ai-chat-grid--next-edit file)))
        (ai-chat-test-in-review file
          (should (equal (plist-get ai-chat-diff--state :original) (plist-get episode :baseline)))
          (should (equal (ai-chat-test-text) text))
          (should (seq-every-p (lambda (state) (eq state 'undecided)) (ai-chat-test-states)))
          (ai-chat-test-decide-all #'ai-chat-diff-accept)
          (ai-chat-diff-finish))
        ;; Taken whole: the agent wrote it, so there is nothing to tell.
        (should (equal (ai-chat-test-disk file) text))
        (should-not (gethash file ai-chat-hook--in-flight))))
    (should-not (ai-chat-diff-review-buffers))
    (should-not (ai-chat-hook-pending-files))
    (should-not (ai-chat-test-note-texts))))

(defun ai-chat-grid--end-by-reverting (episodes)
  "Revert the buffers of the reviews of EPISODES: each restarts from the disk,
from the first original, every unit undecided; taking it all ends it."
  (dolist (episode (seq-filter #'ai-chat-grid--reviewed episodes))
    (let ((file (ai-chat-grid--path (plist-get episode :file))))
      (with-current-buffer (find-buffer-visiting file) (revert-buffer t t))
      (ai-chat-test-in-review file
        (should (equal (plist-get ai-chat-diff--state :original) (plist-get episode :baseline)))
        (should (equal (ai-chat-test-text) (or (plist-get episode :agent) "")))
        (should (seq-every-p (lambda (state) (eq state 'undecided)) (ai-chat-test-states)))
        (ai-chat-test-decide-all #'ai-chat-diff-accept)
        (ai-chat-diff-finish))
      (ai-chat-grid--should-have-ended episode (or (plist-get episode :agent) ""))))
  (should-not (ai-chat-diff-review-buffers))
  (should-not (ai-chat-hook-pending-files))
  (should-not (ai-chat-test-note-texts)))

;;;; One combination

(defun ai-chat-grid--run (action state ending)
  "Play ACTION on a file in STATE, end it as ENDING says, and check SPEC's results."
  (ai-chat-grid-with-files
    (let ((episodes (ai-chat-grid--model action state)))
      (ai-chat-grid--prepare action state)
      (ai-chat-grid--call action state)
      (mapc #'ai-chat-grid--should-show episodes)
      (pcase ending
        ((or 'take-all 'keep-all 'mixed 'reject) (ai-chat-grid--end-by-deciding episodes ending))
        ('kill (ai-chat-grid--end-by-killing episodes))
        ('revert (ai-chat-grid--end-by-reverting episodes))))))

(defconst ai-chat-grid-actions
  '(edit write create update add delete move two-files create-empty delete-empty unchanged)
  "What the agent does in one call.")

(defconst ai-chat-grid-endings '(take-all keep-all mixed reject kill revert)
  "How the user ends.")

(defun ai-chat-grid--any-review-p (action state)
  "Non-nil when ACTION in STATE shows a review the user can end."
  (seq-some #'ai-chat-grid--reviewed (ai-chat-grid--model action state)))

(defun ai-chat-grid--define-tests ()
  "Define one test per combination of the table."
  (dolist (action ai-chat-grid-actions)
    (dolist (state (ai-chat-grid--states-of action))
      (dolist (ending ai-chat-grid-endings)
        ;; No review to end: the first ending only checks the call.
        (when (or (eq ending 'take-all) (ai-chat-grid--any-review-p action state))
          (let ((name (intern (format "ai-chat-grid-test-%s-%s-%s" action state ending))))
            (ert-set-test
             name
             (make-ert-test
              :name name
              :documentation (format "SPEC 3.1-3.5, 5.1, 5.4: %s, F %s, the user ends by %s."
                                     action state ending)
              :body (lambda () (ai-chat-grid--run action state ending))))))))))

(ai-chat-grid--define-tests)

(provide 'ai-chat-grid-test)
;;; ai-chat-grid-test.el ends here
