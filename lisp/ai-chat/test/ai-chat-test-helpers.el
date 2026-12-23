;;; ai-chat-test-helpers.el --- Shared helpers for the ai-chat tests -*- lexical-binding: t; -*-

;;; Commentary:

;; Temporary files, reviews, the user and the agent played from outside,
;; window layouts, and `ai-chat-test-check', the one checker of the
;; invariants of SPEC 4 (V1-V5, T1, T3) that every test runs after each
;; step.  The checker reads the overlays and properties SPEC 2 names and
;; computes R again from them, so it does not share code with the
;; engine.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'subr-x)
(require 'map)
(require 'ai-chat-diff)
(require 'ai-chat-hook)

(defvar ai-chat-backend)

;;;; Files and reviews

(defmacro ai-chat-test-with-file (contents &rest body)
  "Run BODY with `file' bound to a temporary file holding CONTENTS.
The file and its buffer go away afterwards."
  (declare (indent 1) (debug t))
  `(let ((file (make-temp-file "ai-chat-test" nil ".txt" ,contents)))
     (unwind-protect (progn ,@body)
       (ai-chat-test-forget-file file))))

(defun ai-chat-test-forget-file (file)
  "Kill the buffer visiting FILE without any callback, and delete FILE."
  (when-let* ((buffer (find-buffer-visiting file)))
    (with-current-buffer buffer
      (setq ai-chat-diff--state nil)
      (set-buffer-modified-p nil))
    (kill-buffer buffer))
  (when (file-exists-p file) (delete-file file)))

(defvar ai-chat-test-outcome nil
  "How the last review in a test ended: (accepted . TEXT), `rejected' or nil.")

(defun ai-chat-test-start-review (file proposed &rest args)
  "Review the change of FILE to PROPOSED with ARGS; record the outcome."
  (setq ai-chat-test-outcome nil)
  (apply #'ai-chat-diff-review file proposed
         :on-accept (lambda (final) (setq ai-chat-test-outcome (cons 'accepted final)))
         :on-reject (lambda () (setq ai-chat-test-outcome 'rejected))
         args))

(defmacro ai-chat-test-review (original proposed &rest body)
  "Review ORIGINAL to PROPOSED the way the `each' style does, then run BODY.
BODY runs in the review buffer; `file' names the file."
  (declare (indent 2) (debug t))
  `(ai-chat-test-with-file ,original
     (should (ai-chat-test-start-review file ,proposed))
     (with-current-buffer (find-buffer-visiting file)
       (ai-chat-test-check)
       ,@body)))

(defmacro ai-chat-test-review-result (original proposed &rest body)
  "Like `ai-chat-test-review' but the way `batch' does: the buffer keeps
the result when the review ends, and may be saved during it."
  (declare (indent 2) (debug t))
  `(ai-chat-test-with-file ,original
     (should (ai-chat-test-start-review file ,proposed :restore 'result))
     (with-current-buffer (find-buffer-visiting file)
       (ai-chat-test-check)
       ,@body)))

;;;; Looking at a review

(defun ai-chat-test-units ()
  "The units of the review in this buffer, in order."
  (ai-chat-diff--units))

(defun ai-chat-test-state (unit)
  "State of UNIT: `undecided', `take' or `keep'."
  (or (overlay-get unit 'ai-chat-diff-state) 'undecided))

(defun ai-chat-test-states ()
  "The states of the units, in order."
  (mapcar #'ai-chat-test-state (ai-chat-test-units)))

(defun ai-chat-test-unit-texts ()
  "The units as (STATE OLD NEW), in order."
  (mapcar (lambda (u) (list (ai-chat-test-state u) (overlay-get u 'ai-chat-diff-old)
                            (overlay-get u 'ai-chat-diff-new)))
          (ai-chat-test-units)))

(defun ai-chat-test-text ()
  "The whole text of the current buffer."
  (save-restriction (widen) (buffer-substring-no-properties (point-min) (point-max))))

(defun ai-chat-test-unit (n)
  "The N-th unit (from 0)."
  (or (nth n (ai-chat-test-units)) (error "No unit %d" n)))

(defun ai-chat-test-goto-unit (n)
  "Move to the start of the N-th unit (from 0)."
  (goto-char (overlay-start (ai-chat-test-unit n))))

(defun ai-chat-test-goto (text)
  "Move to the start of the first line of the buffer that holds TEXT."
  (goto-char (point-min))
  (let ((case-fold-search nil))
    (unless (search-forward text nil t) (error "No line with %S" text)))
  (goto-char (line-beginning-position)))

(defun ai-chat-test-decide-unit (n command)
  "Run COMMAND (`ai-chat-diff-accept' and the like) on the unit N alone."
  (ai-chat-test-goto-unit n)
  (funcall command '(4)))

(defun ai-chat-test-decide-all (command)
  "Run COMMAND on every undecided hunk, one after the other."
  (goto-char (point-min))
  (let ((guard 0))
    (while (and (ai-chat-diff--goto-change 1) (< (cl-incf guard) 500))
      (funcall command))))

(defun ai-chat-test-type (text)
  "Type TEXT at point as the user does."
  (insert text))

(defun ai-chat-test-undo (&optional continue)
  "Undo one step as the user's undo command does.
With CONTINUE, as a second undo right after another one."
  (undo-boundary)
  (let ((last-command (and continue 'undo))) (undo))
  (undo-boundary))

(defun ai-chat-test-redo ()
  "Redo the step the last `ai-chat-test-undo' took back."
  (undo-boundary)
  (let ((last-command 'undo)) (undo-redo))
  (undo-boundary))

(defun ai-chat-test-finish ()
  "Finish the review in this buffer and return `ai-chat-test-outcome'."
  (ai-chat-diff-finish)
  ai-chat-test-outcome)

(defun ai-chat-test-disk (file)
  "What FILE holds on disk, or nil when it does not exist."
  (and (file-exists-p file) (ai-chat-hook-file-text file)))

;;;; The checker

(defconst ai-chat-test--minus 'ai-chat-diff-minus "Fringe bitmap of a removed line.")
(defconst ai-chat-test--plus 'ai-chat-diff-plus "Fringe bitmap of an added line.")

(defun ai-chat-test--mark-p (string index bitmap)
  "Non-nil when the character INDEX of STRING is a left-fringe mark of BITMAP."
  (let ((display (get-text-property index 'display string)))
    (and (consp display) (eq (car display) 'left-fringe) (eq (cadr display) bitmap))))

(defun ai-chat-test--marked-lines (string)
  "The lines of STRING, each starting with a minus mark, without the marks."
  (let ((index 0) lines)
    (while (< index (length string))
      (ert-info ((format "removed line at %d of %S" index string))
        (should (ai-chat-test--mark-p string index ai-chat-test--minus)))
      (let ((newline (string-search "\n" string index)))
        (should newline)
        (push (substring-no-properties string (1+ index) (1+ newline)) lines)
        (setq index (1+ newline))))
    (nreverse lines)))

(defun ai-chat-test--expected-removed (old)
  "The lines OLD is shown as: each ends in a newline, a missing one noted."
  (mapcar (lambda (line)
            (if (string-suffix-p "\n" line) line
              (concat line ai-chat-diff-no-newline-note "\n")))
          (split-string old "^" t)))

(defun ai-chat-test--parts (unit)
  "The part overlays of UNIT found in the buffer, in no order."
  (seq-filter (lambda (o) (eq (overlay-get o 'ai-chat-diff-part) unit))
              (overlays-in (point-min) (point-max))))

(defun ai-chat-test--check-undecided (unit)
  "Check V2, V4 and V5 for the undecided UNIT."
  (let* ((start (overlay-start unit))
         (end (overlay-end unit))
         (old (overlay-get unit 'ai-chat-diff-old))
         (new (overlay-get unit 'ai-chat-diff-new))
         (has-text (< start end))
         (before (or (overlay-get unit 'before-string) ""))
         (parts (ai-chat-test--parts unit))
         (anchors (seq-filter (lambda (o) (overlay-get o 'ai-chat-diff-anchor)) parts))
         (anchored (and (not (string-empty-p old)) (> start (point-min))
                        (eq (char-before start) ?\n)))
         (shown-removed nil))
    ;; V1: the unit covers its proposed text.
    (should (equal (buffer-substring-no-properties start end) new))
    ;; V2: colors.
    (should (eq (overlay-get unit 'face) (and has-text 'ai-chat-diff-added)))
    ;; The "+" ends the unit's before-string when it has text.
    (when has-text
      (let ((plus-at (1- (length before))))
        (should (>= plus-at 0))
        (should (ai-chat-test--mark-p before plus-at ai-chat-test--plus))
        (setq before (substring before 0 plus-at))))
    ;; The removed lines appear exactly once: in the anchor or in the unit.
    (if anchored
        (progn
          (should (= (length anchors) 1))
          (let* ((anchor (car anchors))
                 (string (overlay-get anchor 'before-string)))
            (should (= (overlay-start anchor) (1- start)))
            (should (= (overlay-end anchor) start))
            (should (eq (overlay-get anchor 'face) 'ai-chat-diff-removed))
            (should (string-empty-p before))
            (should (equal (substring-no-properties string 0 2) " \n"))
            (should (get-text-property 0 'cursor string))
            (setq shown-removed (ai-chat-test--marked-lines (concat (substring string 2) "\n")))))
      (should-not anchors)
      (setq shown-removed (ai-chat-test--marked-lines before)))
    (should (equal shown-removed (ai-chat-test--expected-removed old)))
    ;; V5: the note after the text of a last line without newline.
    (let ((after (overlay-get unit 'after-string)))
      (if (and has-text (not (string-suffix-p "\n" new)))
          (should (equal (and after (substring-no-properties after)) ai-chat-diff-no-newline-note))
        (should (or (null after) (string-empty-p after)))))
    ;; V2: "+" on every other line of the text.
    (let (expected)
      (dotimes (i (length new))
        (when (and (eq (aref new i) ?\n) (< (1+ i) (length new)))
          (push (+ start i 1) expected)))
      (let ((actual (sort (mapcar #'overlay-start
                                  (seq-filter (lambda (o)
                                                (let ((s (overlay-get o 'before-string)))
                                                  (and s (not (overlay-get o 'ai-chat-diff-anchor))
                                                       (ai-chat-test--mark-p s 0 ai-chat-test--plus))))
                                              parts))
                          #'<)))
        (should (equal actual (sort expected #'<)))))
    ;; V4: stronger highlights only where both sides have text.
    (dolist (part parts)
      (when (eq (overlay-get part 'face) 'ai-chat-diff-refined-added)
        (should (and (not (string-empty-p old)) has-text))
        (should (<= start (overlay-start part)))
        (should (<= (overlay-end part) end))))))

(defun ai-chat-test--check-decided (unit)
  "Check V3 for the decided UNIT: nothing shown."
  (dolist (property '(face before-string after-string))
    (should-not (overlay-get unit property)))
  (should-not (ai-chat-test--parts unit)))

(defun ai-chat-test--oracle-result (units)
  "R computed again: the text with each undecided unit's region holding its old
  text."
  (let ((position (point-min)) parts)
    (dolist (unit units)
      (push (buffer-substring-no-properties position (overlay-start unit)) parts)
      (push (if (overlay-get unit 'ai-chat-diff-state)
                (buffer-substring-no-properties (overlay-start unit) (overlay-end unit))
              (overlay-get unit 'ai-chat-diff-old))
            parts)
      (setq position (overlay-end unit)))
    (push (buffer-substring-no-properties position (point-max)) parts)
    (apply #'concat (nreverse parts))))

(defun ai-chat-test--disk-text ()
  "The text of this buffer's file on disk, decoded as the buffer is, or nil."
  (when (and buffer-file-name (file-exists-p buffer-file-name))
    (let ((coding buffer-file-coding-system) (name buffer-file-name))
      (with-temp-buffer
        (let ((coding-system-for-read coding)) (insert-file-contents name))
        (buffer-string)))))

(defvar ai-chat-test-check-modified t
  "Non-nil: `ai-chat-test-check' checks T3.  The random walks bind it to nil
while they walk (T3 has its own tests) and check it when they end.")

(defun ai-chat-test-check-buffer ()
  "Check T3 and V3 for any buffer: modified exactly when it differs from disk,
and nothing hidden."
  (save-restriction
    (widen)
    (dolist (overlay (overlays-in (point-min) (point-max)))
      (should-not (overlay-get overlay 'invisible)))
    (when-let* ((disk (and ai-chat-test-check-modified (ai-chat-test--disk-text))))
      (ert-info ("T3: modified exactly when different from disk")
        (should (eq (and (buffer-modified-p) t)
                    (not (string= disk (buffer-substring-no-properties (point-min) (point-max))))))))))

(defun ai-chat-test-check ()
  "Check the invariants of SPEC 4 in the current buffer.
In a buffer under review: V1-V5, T1, T3.  In any other: no mark of a
review left, T3."
  ;; What the command loop does after every command.
  (when ai-chat-diff--state (run-hooks 'post-command-hook))
  (ai-chat-test-check-buffer)
  (save-restriction
    (widen)
    (if (null ai-chat-diff--state)
        (progn
          (should-not ai-chat-diff-mode)
          (should-not (seq-some (lambda (o) (or (overlay-get o 'ai-chat-diff)
                                                (overlay-get o 'ai-chat-diff-part)))
                                (overlays-in (point-min) (point-max)))))
      (should ai-chat-diff-mode)
      (let ((units (ai-chat-test-units)) (previous (point-min)))
        (dolist (unit units)
          (should (overlay-buffer unit))
          (should (<= previous (overlay-start unit)))
          (should (<= (overlay-start unit) (overlay-end unit)))
          (setq previous (overlay-end unit))
          (if (overlay-get unit 'ai-chat-diff-state)
              (ai-chat-test--check-decided unit)
            (ai-chat-test--check-undecided unit)))
        ;; Every part belongs to a live unit.
        (dolist (overlay (overlays-in (point-min) (point-max)))
          (when-let* ((owner (overlay-get overlay 'ai-chat-diff-part)))
            (should (memq owner units))
            (should-not (overlay-get owner 'ai-chat-diff-state))))
        ;; T1: R is right.
        (should (equal (ai-chat-test--oracle-result units) (ai-chat-diff--final-text)))))))

;;;; Playing the agent

(defvar ai-chat-test--calls 0 "Counter for tool call ids.")

(defun ai-chat-test--next-id ()
  "A new tool call id."
  (format "call-%d" (cl-incf ai-chat-test--calls)))

(defun ai-chat-test-hook (agent input &optional event)
  "Run the hook of AGENT on INPUT (EVENT \"post\" or \"failed\" after the call).
Return the answer as an alist, `none' for an empty one, nil for no answer."
  (let ((directory (make-temp-file "ai-chat-test-hook" t)))
    (unwind-protect
        (progn
          (let ((coding-system-for-write 'utf-8-unix))
            (with-temp-file (expand-file-name "request.json" directory)
              (insert (json-serialize input))))
          (if event
              (ai-chat-hook--after agent directory (equal event "failed"))
            (ai-chat-hook--review agent directory))
          (let ((response (expand-file-name "response.json" directory)))
            (and (file-exists-p response)
                 (let ((text (ai-chat-hook-file-text response)))
                   (if (string-empty-p text) 'none
                     (json-parse-string text :object-type 'alist))))))
      (delete-directory directory t))))

(defun ai-chat-test-decision (answer)
  "The permission decision in the hook ANSWER of either agent, or nil."
  (and (consp answer)
       (or (map-elt answer 'permissionDecision)
           (map-nested-elt answer '(hookSpecificOutput permissionDecision)))))

(defun ai-chat-test-answer-text (answer)
  "The note or reason in the hook ANSWER of either agent, or nil."
  (and (consp answer)
       (or (map-elt answer 'additionalContext)
           (map-elt answer 'permissionDecisionReason)
           (map-nested-elt answer '(hookSpecificOutput additionalContext))
           (map-nested-elt answer '(hookSpecificOutput permissionDecisionReason)))))

(defun ai-chat-test-write-outside (file text)
  "Write TEXT to FILE as an agent does, from outside Emacs.
Written beside it and renamed over it: Emacs's own writing would lock
the file, which an agent does not."
  (let ((temporary (make-temp-file (expand-file-name ".ai-chat-agent" (file-name-directory file))))
        (coding-system-for-write 'utf-8-unix))
    (with-temp-buffer (write-region text nil temporary nil 'silent))
    (rename-file temporary file t)))

(defun ai-chat-test-claude-input (tool args &optional id cwd)
  "Hook input of Claude's TOOL with ARGS; ID nil means a call with no id."
  `(,@(and id `((tool_use_id . ,id))) (tool_name . ,tool) (tool_input . ,args)
    ,@(and cwd `((cwd . ,cwd)))))

(defun ai-chat-test-copilot-input (tool args &optional id cwd)
  "Hook input of Copilot's TOOL with ARGS (a string or an alist)."
  `(,@(and id `((toolCallId . ,id))) (toolName . ,tool)
    (toolArgs . ,(if (stringp args) args (json-serialize args)))
    ,@(and cwd `((cwd . ,cwd)))))

(defun ai-chat-test-call (agent input new-text file &optional post)
  "Play one tool call of AGENT: the pre hook, and when it allows, write
NEW-TEXT to FILE and run the post hook (unless POST is `skip').
Return the decision."
  (let ((decision (ai-chat-test-decision (ai-chat-test-hook agent input))))
    (when (equal decision "allow")
      (ai-chat-test-write-outside file new-text)
      (unless (eq post 'skip)
        (ai-chat-test-hook agent input "post")))
    decision))

(defun ai-chat-test-write (file text &rest keys)
  "Have Claude write TEXT to FILE (its Write tool).  Return the decision.
KEYS: :id (default a new one, `none' for no id), :cwd, :post."
  (let ((id (let ((id (or (plist-get keys :id) (ai-chat-test--next-id)))) (unless (eq id 'none) id))))
    (ai-chat-test-call 'claude
                       (ai-chat-test-claude-input "Write" `((file_path . ,file) (content . ,text))
                                                  id (plist-get keys :cwd))
                       text file (plist-get keys :post))))

(defun ai-chat-test-edit (file old new &rest keys)
  "Have Claude replace OLD by NEW in FILE (its Edit tool).  Return the decision.
KEYS: :all (replace_all), :id, :cwd, :post.  It fails as the agent does when
OLD is not in the file."
  (let* ((id (let ((id (or (plist-get keys :id) (ai-chat-test--next-id)))) (unless (eq id 'none) id)))
         (all (plist-get keys :all))
         (text (ai-chat-hook-file-text file))
         (decision (ai-chat-test-decision
                    (ai-chat-test-hook
                     'claude (ai-chat-test-claude-input
                              "Edit" `((file_path . ,file) (old_string . ,old) (new_string . ,new)
                                       ,@(and all '((replace_all . t))))
                              id (plist-get keys :cwd))))))
    (when (equal decision "allow")
      (should (string-search old text))
      (ai-chat-test-write-outside file (if all (string-replace old new text)
                                         (concat (substring text 0 (string-search old text)) new
                                                 (substring text (+ (string-search old text) (length old))))))
      (unless (eq (plist-get keys :post) 'skip)
        (ai-chat-test-hook 'claude (ai-chat-test-claude-input
                                    "Edit" `((file_path . ,file) (old_string . ,old) (new_string . ,new)
                                             ,@(and all '((replace_all . t))))
                                    id (plist-get keys :cwd))
                           "post")))
    decision))

(defun ai-chat-test-multi-edit (file edits)
  "Have Claude apply EDITS, a list of (OLD . NEW), to FILE (its MultiEdit tool)."
  (let ((text (ai-chat-hook-file-text file)))
    (dolist (edit edits) (setq text (string-replace (car edit) (cdr edit) text)))
    (ai-chat-test-call 'claude
                       (ai-chat-test-claude-input
                        "MultiEdit"
                        `((file_path . ,file)
                          (edits . ,(vconcat (mapcar (lambda (e) `((old_string . ,(car e)) (new_string . ,(cdr e))))
                                                     edits))))
                        (ai-chat-test--next-id))
                       text file)))

(defun ai-chat-test-patch (file patch &rest keys)
  "Have Copilot apply PATCH, which names FILE by its absolute path. Return the
  decision. KEYS: :id, :cwd (default the directory of FILE)."
  (pcase-let* ((`(,_ ,_ ,hunks) (ai-chat-hook--parse-patch patch))
               (text (if (file-exists-p file)
                         (ai-chat-hook--apply-hunks (ai-chat-hook-file-text file) hunks)
                       (concat (string-join (apply #'append (mapcar #'caddr hunks)) "\n") "\n"))))
    (ai-chat-test-call 'copilot
                       (ai-chat-test-copilot-input "apply_patch" patch
                                                   (or (plist-get keys :id) (ai-chat-test--next-id))
                                                   (or (plist-get keys :cwd) (file-name-directory file)))
                       text file)))

(defun ai-chat-test-update-patch (file &rest hunks)
  "An apply_patch text that updates FILE with HUNKS, each a string of patch lines."
  (concat "*** Begin Patch\n*** Update File: " file "\n"
          (mapconcat (lambda (h) (concat "@@\n" h)) hunks "")
          "*** End Patch"))

(defun ai-chat-test-reset ()
  "Forget every batch, note and pending call."
  (clrhash ai-chat-hook--batches)
  (clrhash ai-chat-hook--in-flight)
  (clrhash ai-chat-hook--notes)
  (setq ai-chat-hook--review-notes nil
        ai-chat-hook--shell-calls nil))

;;;; Calls that wait (the `each' style)

(defun ai-chat-test-open-call (agent input)
  "Run the pre hook of AGENT on INPUT and keep its directory open.
Return the directory; `ai-chat-test-response' reads the answer once it is there."
  (let ((directory (make-temp-file "ai-chat-test-call" t)))
    (let ((coding-system-for-write 'utf-8-unix))
      (with-temp-file (expand-file-name "request.json" directory)
        (insert (json-serialize input))))
    (ai-chat-hook--review agent directory)
    directory))

(defun ai-chat-test-response (directory)
  "The answer written in DIRECTORY: an alist, `none' when empty, nil when not
  there yet."
  (let ((response (expand-file-name "response.json" directory)))
    (and (file-exists-p response)
         (let ((text (ai-chat-hook-file-text response)))
           (if (string-empty-p text) 'none
             (json-parse-string text :object-type 'alist))))))

(defun ai-chat-test-post-call (agent input)
  "Run the post hook of AGENT on INPUT; return its answer."
  (ai-chat-test-hook agent input "post"))

;;;; Layouts

(defmacro ai-chat-test-with-layout (contents &rest body)
  "Run BODY with `file' holding CONTENTS in the `batch' style.
`left' shows `buffer' (the file's), `right' shows `chat', and the chat
is selected: the layout ai-chat is used in."
  (declare (indent 1) (debug t))
  `(let ((ai-chat-hook-review-style 'batch)
         (ai-chat-hook-call-timeout 60)
         (chat (generate-new-buffer "chat")))
     (ai-chat-test-reset)
     (unwind-protect
         (ai-chat-test-with-file ,contents
           (let ((buffer (find-file-noselect file)))
             (with-current-buffer chat (setq ai-chat-backend 'claude))
             (delete-other-windows)
             (let* ((left (selected-window))
                    (right (split-window-right)))
               (set-window-buffer left buffer)
               (set-window-buffer right chat)
               (select-window left)
               (select-window right)
               ,@body)))
       (kill-buffer chat)
       (ai-chat-test-reset))))

(defmacro ai-chat-test-in-review (file &rest body)
  "Run BODY in the buffer of FILE, which must be under review; check it before
  and after."
  (declare (indent 1) (debug t))
  `(let ((buffer (find-buffer-visiting ,file)))
     (should buffer)
     (with-current-buffer buffer
       (should ai-chat-diff--state)
       (ai-chat-test-check)
       (prog1 (progn ,@body)
         (when (buffer-live-p buffer) (with-current-buffer buffer (ai-chat-test-check)))))))

(defun ai-chat-test-note-texts ()
  "The texts of the notes waiting for the agents."
  (mapcar (lambda (note) (plist-get note :text)) ai-chat-hook--review-notes))

(defun ai-chat-test-check-windows (chat-window chat-buffer)
  "W1: the chat window still shows CHAT-BUFFER and is live."
  (should (window-live-p chat-window))
  (should (eq (window-buffer chat-window) chat-buffer)))

(provide 'ai-chat-test-helpers)
;;; ai-chat-test-helpers.el ends here
