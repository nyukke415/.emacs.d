;;; ai-chat-random-test.el --- Model-based random tests (TEST-PLAN part 6) -*- lexical-binding: t; -*-

;;; Commentary:

;; Random walks over the events of SPEC 3.2 and 3.4, checked after every
;; step against a model written here apart from the engine, and by
;; `ai-chat-test-check'.  The model is a list of items, each either plain
;; text or a unit (old text, proposed text, state, current text).
;;
;; Two walks:
;; - `engine': any texts (insertions, removals, missing final
;;   newlines); steps are the decisions, typing, undo and redo; the end
;;   is finish or reject, as in the `each' style.
;; - `batch': the agent edits through the hooks, lines replaced one for
;;   one, so that the merge of 3.4 is "the agent's line wins where it
;;   changed the line"; steps also include the agent's further edits;
;;   the end is finish or reject, as in the `batch' style.
;;
;; The seeds are fixed ("ai-chat-random-N"); a failure names the seed and
;; the steps so far.  `AI_CHAT_RANDOM_RUNS' sets the number of walks.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)

(defconst ai-chat-random-test-runs
  (string-to-number (or (getenv "AI_CHAT_RANDOM_RUNS") "300"))
  "How many random walks each test makes.")

(defconst ai-chat-random-test-steps 12 "Steps of a walk before it ends.")

(defconst ai-chat-random-test-lines
  `("a" "b" "c" "def f():" "    return 1" "" "日本語の行" "-dash" "+plus" "@@ x @@"
    "--- header" "+++ header" "\\ backslash" "emoji 😀" "\ttab" " space" "x" "x"
    ;; Lines that look like diff syntax once a one-char prefix is added
    ;; (" ", "-", "+" in front): "-- x" is "--- x" as a removed line.
    "-- x" "++ x" "--- x" "+++ x" "@@ -1 +1 @@" "\\ No newline at end of file"
    " leading space" "   " "\t" "a\rb" "\\" "-" "+" "@@" "*** End Patch" "*** Begin Patch"
    "*** Update File: z" "😀 日本語 ✓" ,(make-string 300 ?l))
  "Lines the random texts are made of, including ones that look like diff syntax
\(also after a one-character prefix), whitespace, CR, CJK, emoji, a long line,
and an equal line twice (an ambiguous diff).")

;; Own generator, so that nothing else (temporary file names, say) uses up
;; the numbers of a seed: a seed replays the same walk.
(defvar ai-chat-random-test--state 1 "State of the generator.")

(defun ai-chat-random-test--seed (seed)
  "Start the generator from SEED, a string."
  (setq ai-chat-random-test--state (1+ (mod (sxhash-equal seed) 2147483646))))

(defun ai-chat-random-test--rand (limit)
  "A pseudo-random integer from 0 below LIMIT."
  (setq ai-chat-random-test--state (mod (+ (* ai-chat-random-test--state 48271) 11) 2147483647))
  (mod (/ ai-chat-random-test--state 16) limit))

(defun ai-chat-random-test--pick (list)
  "A random element of LIST."
  (nth (ai-chat-random-test--rand (length list)) list))

;;;; Random texts

(defun ai-chat-random-test--text (lines final-newline)
  "LINES joined into a text, ending with a newline when FINAL-NEWLINE."
  (if (null lines) ""
    (concat (string-join lines "\n") (if final-newline "\n" ""))))

(defun ai-chat-random-test--engine-pair ()
  "A random original and a random change of it, with insertions and removals."
  (let* ((pool ai-chat-random-test-lines)
         (old (cl-loop repeat (ai-chat-random-test--rand 9) collect (ai-chat-random-test--pick pool)))
         (new (cl-loop for line in old
                       for roll = (ai-chat-random-test--rand 10)
                       append (cond ((< roll 2) nil)
                                    ((< roll 4) (list (ai-chat-random-test--pick pool)))
                                    ((< roll 5) (list line (ai-chat-random-test--pick pool)))
                                    (t (list line)))))
         (new (if (zerop (ai-chat-random-test--rand 4)) (append new (list (ai-chat-random-test--pick pool))) new)))
    (cons (ai-chat-random-test--decodable
           (ai-chat-random-test--text old (/= 0 (ai-chat-random-test--rand 5))))
          (ai-chat-random-test--text new (/= 0 (ai-chat-random-test--rand 5))))))

(defun ai-chat-random-test--decodable (text)
  "TEXT as a file holding it is read back (SPEC 7: text is as Emacs decodes it).
A file with CR and no LF is a file with Mac line endings: its CRs would
come back as newlines, so they are made newlines here."
  (if (and (string-search "\r" text) (not (string-search "\n" text)))
      (string-replace "\r" "\n" text)
    text))

(defun ai-chat-random-test--replacement (line)
  "A line that is not LINE."
  (let ((new (format "v%d" (ai-chat-random-test--rand 6))))
    (if (equal new line) (concat new "'") new)))

(defun ai-chat-random-test--changed-lines (lines)
  "LINES with a random subset (never empty) replaced one for one."
  (let ((chosen (ai-chat-random-test--rand (length lines))))
    (cl-loop for line in lines for i from 0
             collect (if (or (= i chosen) (zerop (ai-chat-random-test--rand 3)))
                         (ai-chat-random-test--replacement line)
                       line))))

;;;; The model

(defun ai-chat-random-test--pair-hunk (removed added at-end)
  "The units of one hunk (SPEC 2.2) as a list of (OLD . NEW) strings.
REMOVED and ADDED are lists of lines; AT-END says the hunk ends both texts."
  (let* ((m (length removed)) (k (length added))
         (lacks (lambda (lines) (and lines (not (string-suffix-p "\n" (car (last lines)))))))
         (tail (and at-end (> m 0) (> k 0)
                    (or (funcall lacks removed) (funcall lacks added))
                    (1- (min m k))))
         (pairs (cl-loop for i below (or tail (min m k))
                         collect (cons (nth i removed) (nth i added)))))
    (cond (tail (append pairs (list (cons (apply #'concat (nthcdr tail removed))
                                          (apply #'concat (nthcdr tail added))))))
          (t (append pairs
                     (mapcar (lambda (l) (cons "" l)) (nthcdr m added))
                     (and (> m k) (list (cons (apply #'concat (nthcdr k removed)) ""))))))))

(defun ai-chat-random-test--items (old new)
  "The model of the review of OLD to NEW: a list of plists, plain text or units."
  (let ((diff (ai-chat-diff-lines old new)) (hunk 0) items removed added plain)
    (cl-flet ((flush-plain ()
                (when plain
                  (let ((text (apply #'concat (nreverse plain))))
                    (push (list :kind 'plain :text text :orig text) items))
                  (setq plain nil)))
              (flush-hunk (at-end)
                (when (or removed added)
                  (cl-incf hunk)
                  (dolist (pair (ai-chat-random-test--pair-hunk (nreverse removed) (nreverse added) at-end))
                    (push (list :kind 'unit :hunk hunk :old (car pair) :new (cdr pair)
                                :state nil :text (cdr pair))
                          items))
                  (setq removed nil added nil))))
      (dolist (entry diff)
        (pcase (car entry)
          ('same (flush-hunk nil) (push (cdr entry) plain))
          (kind (flush-plain) (push (cdr entry) (if (eq kind 'removed) removed added)))))
      (flush-hunk t)
      (flush-plain))
    (nreverse items)))

(defun ai-chat-random-test--units (items)
  "The unit items of ITEMS."
  (seq-filter (lambda (item) (eq (plist-get item :kind) 'unit)) items))

(defun ai-chat-random-test--text-of (items)
  "The text of the buffer as ITEMS say."
  (mapconcat (lambda (item) (plist-get item :text)) items ""))

(defun ai-chat-random-test--result (items)
  "R as ITEMS say: undecided units hold their old text."
  (mapconcat (lambda (item)
               (if (and (eq (plist-get item :kind) 'unit) (null (plist-get item :state)))
                   (plist-get item :old)
                 (plist-get item :text)))
             items ""))

(defun ai-chat-random-test--original (items)
  "O as ITEMS say: old texts of units, the plain text as it was rendered."
  (mapconcat (lambda (item)
               (if (eq (plist-get item :kind) 'unit) (plist-get item :old)
                 (or (plist-get item :orig) (plist-get item :text))))
             items ""))

(defun ai-chat-random-test--set-state (item state)
  "Give the unit ITEM the STATE by the table of SPEC 3.2; return it changed.
A unit that has the STATE already stays as it is, typing and all."
  (let ((item (copy-sequence item))
        (from (plist-get item :state)))
    (unless (eq state from)
      (pcase state
        ('keep (setq item (plist-put item :text (plist-get item :old))))
        ('take (when (eq from 'keep)
                 (setq item (plist-put item :text (plist-get item :new)))))
        (_ (setq item (plist-put item :text (plist-get item :new))))))
    (plist-put item :state state)))

(defun ai-chat-random-test--decide (items index scope state)
  "ITEMS after deciding the unit at INDEX as STATE, SCOPE being `unit' or `hunk'.
A command applies to the undecided units of its scope, or to all of them
when none is undecided (SPEC 3.2 and `ai-chat-diff--target-units')."
  (let* ((item (nth index items))
         (scope-items (if (eq scope 'unit)
                          (ai-chat-random-test--units-on-line items index)
                        (seq-filter (lambda (i) (and (eq (plist-get i :kind) 'unit)
                                                     (eql (plist-get i :hunk) (plist-get item :hunk))))
                                    items)))
         (targets (or (and (not (eq state nil))
                           (seq-filter (lambda (i) (null (plist-get i :state))) scope-items))
                      scope-items)))
    (mapcar (lambda (i) (if (memq i targets) (ai-chat-random-test--set-state i state) i)) items)))

(defun ai-chat-random-test--units-on-line (items index)
  "The units of ITEMS a C-u decision at the start of the item INDEX applies to.
As `ai-chat-diff--units-between' on the line there: the units that
touch it, or sit at its start with no text."
  (let* ((text (ai-chat-random-test--text-of items))
         (at (length (ai-chat-random-test--text-of (seq-take items index))))
         (beg (let ((newline (and (> at 0) (string-search "\n" (reverse (substring text 0 at))))))
                (if newline (- at newline) 0)))
         (end (let ((newline (string-search "\n" text at)))
                (if newline (1+ newline) (length text))))
         (start 0) units)
    (dolist (item items)
      (let ((stop (+ start (length (plist-get item :text)))))
        (when (and (eq (plist-get item :kind) 'unit)
                   (if (= start stop)
                       (and (<= beg start) (or (< start end) (= start beg)))
                     (and (< start (max end (1+ beg))) (> stop beg))))
          (push item units))
        (setq start stop)))
    (nreverse units)))

(defun ai-chat-random-test--typed (items index)
  "ITEMS after typing \"!\" at the end of the first line of the item at INDEX."
  (let* ((item (nth index items))
         (text (plist-get item :text))
         (at (or (string-search "\n" text) (length text)))
         (item (plist-put (copy-sequence item) :text (concat (substring text 0 at) "!" (substring text at)))))
    (when (and (eq (plist-get item :kind) 'unit) (null (plist-get item :state)))
      (setq item (plist-put item :state 'take)))
    (cl-loop for i in items for n from 0 collect (if (= n index) item i))))

;;;; Playing the steps on the buffer

(defvar ai-chat-random-test--may-narrow nil
  "Non-nil: the walk may narrow the buffer (the engine walk does).")

(defun ai-chat-random-test--item-start (items index)
  "Where the item at INDEX of ITEMS starts in the (widened) buffer."
  (1+ (length (ai-chat-random-test--text-of (seq-take items index)))))

(defun ai-chat-random-test--visible-p (items index &optional whole)
  "Non-nil when the item at INDEX of ITEMS is where the user can go now.
Always when the buffer is widened; else its start must be in the narrowing
\(as the buffer has it now: the ends follow the text), and with WHOLE its text too."
  (or (not (buffer-narrowed-p))
      (let* ((start (ai-chat-random-test--item-start items index))
             (stop (+ start (length (plist-get (nth index items) :text)))))
        (and (<= (point-min) start (point-max))
             (or (not whole) (<= stop (point-max)))))))

(defun ai-chat-random-test--narrow-step (items)
  "A step that narrows to a random range of lines of ITEMS, or widens."
  (let* ((text (ai-chat-random-test--text-of items))
         (starts (cons 1 (cl-loop for i from 0 below (length text)
                                  when (eq (aref text i) ?\n) collect (+ i 2))))
         (a (ai-chat-random-test--rand (length starts)))
         (b (+ a (ai-chat-random-test--rand (- (length starts) a)))))
    (if (or (buffer-narrowed-p) (zerop (ai-chat-random-test--rand 4)))
        'widen
      ;; Lines A to B, ending after a line (or at the end of the text).
      (list 'narrow (nth a starts) (min (1+ (length text)) (if (< b (1- (length starts))) (nth (1+ b) starts) (1+ (length text))))))))

(defun ai-chat-random-test--play (step items)
  "Play STEP on the buffer; ITEMS (before the step) says where things are."
  (pcase step
    (`(,(and scope (or 'unit 'hunk)) ,index ,state)
     (goto-char (ai-chat-random-test--item-start items index))
     (let ((command (pcase state ('take #'ai-chat-diff-accept) ('keep #'ai-chat-diff-keep)
                             (_ #'ai-chat-diff-undecide))))
       (if (eq scope 'unit) (funcall command '(4)) (funcall command)))
     (undo-boundary))
    (`(type ,index)
     (goto-char (ai-chat-random-test--item-start items index))
     (end-of-line)
     (ai-chat-test-type "!")
     (undo-boundary))
    (`(narrow ,beg ,end) (narrow-to-region beg end))
    ('widen (widen))
    ;; Emacs refuses to undo changes outside the narrowing: the user widens first.
    ('undo (ai-chat-random-test--play 'widen items) (ai-chat-test-undo))
    ('undo-more (ai-chat-random-test--play 'widen items) (ai-chat-test-undo t))
    ('redo (ai-chat-random-test--play 'widen items) (ai-chat-test-redo))))

;;;; The walk

(defun ai-chat-random-test--choose-step (items past future last)
  "A random step that makes sense for ITEMS, PAST and FUTURE history, after LAST."
  (let* ((units (cl-loop for item in items for i from 0
                         when (and (eq (plist-get item :kind) 'unit)
                                   (ai-chat-random-test--visible-p items i))
                         collect i))
         (typeable (cl-loop for item in items for i from 0
                            unless (or (string-empty-p (plist-get item :text))
                                       (not (ai-chat-random-test--visible-p items i t)))
                            collect i))
         (roll (ai-chat-random-test--rand 10)))
    (cond ((and ai-chat-random-test--may-narrow (zerop (ai-chat-random-test--rand 6)))
           (ai-chat-random-test--narrow-step items))
          ((and units (< roll 5))
           (list (ai-chat-random-test--pick '(unit hunk))
                 (ai-chat-random-test--pick units)
                 (ai-chat-random-test--pick '(take keep nil take keep))))
          ((and typeable (< roll 7))
           (list 'type (ai-chat-random-test--pick typeable)))
          ((and (< roll 9) past)
           ;; After undo or redo the user's next undo goes on with the chain:
           ;; `undo-redo' leaves `last-command' as `undo'.
           (if (memq last '(undo undo-more redo)) 'undo-more 'undo))
          ((and future (memq last '(undo undo-more redo))) 'redo))))

(defun ai-chat-random-test--apply (step items)
  "ITEMS after STEP, by the model."
  (pcase step
    (`(,(and scope (or 'unit 'hunk)) ,index ,state)
     (ai-chat-random-test--decide items index scope state))
    (`(type ,index) (ai-chat-random-test--typed items index))
    (_ items)))

(defun ai-chat-random-test--compare (items)
  "Compare the buffer and the engine with ITEMS: text, states, R, and the
  invariants."
  (ai-chat-test-check)
  (should (equal (ai-chat-test-text) (ai-chat-random-test--text-of items)))
  (should (equal (ai-chat-test-states)
                 (mapcar (lambda (u) (or (plist-get u :state) 'undecided))
                         (ai-chat-random-test--units items))))
  (should (equal (ai-chat-diff--final-text) (ai-chat-random-test--result items))))

(defun ai-chat-random-test--step (step items past future)
  "Play STEP on the buffer and on the model.
Return (ITEMS PAST FUTURE) afterwards."
  (pcase step
    ((or 'undo 'undo-more)
     (ai-chat-random-test--play step items)
     (list (car past) (cdr past) (cons items future)))
    ('redo
     (ai-chat-random-test--play step items)
     (list (car future) (cons items past) (cdr future)))
    (_
     (let ((next (ai-chat-random-test--apply step items)))
       (ai-chat-random-test--play step items)
       (if (equal next items)
           (list next past future)
         (list next (cons items (append (ai-chat-random-test--undone items future) past))
               nil))))))

(defun ai-chat-random-test--undone (items future)
  "The states undo goes back through, after ITEMS, before the past.
As in Emacs, the undos that led to ITEMS are themselves undone first:
from ITEMS back through the states of FUTURE and forward again to ITEMS."
  (and future (append future (cdr (reverse future)) (list items))))

(defvar ai-chat-random-test--trail nil
  "The steps of the walk in progress, newest first; a failure prints them.")

(defun ai-chat-random-test--last (step last changed)
  "What the step before the next one was, as the undo chain sees it.
A command that changes nothing does not break a chain of undos here (the
walk stands for the user doing only what changes the buffer)."
  (cond ((memq step '(undo undo-more redo)) step)
        (changed 'edit)
        (t last)))

(defun ai-chat-random-test--walk (items)
  "Walk randomly from ITEMS in the current review buffer.
Return (ITEMS . STEPS); the buffer is compared with the model after every step."
  (let (past future last steps)
    (dotimes (_ ai-chat-random-test-steps)
      (when-let* ((step (ai-chat-random-test--choose-step items past future last)))
        (push step steps)
        (push step ai-chat-random-test--trail)
        (let ((before items))
          (pcase-setq `(,items ,past ,future) (ai-chat-random-test--step step items past future))
          (setq last (ai-chat-random-test--last step last (not (equal before items)))))
        (ai-chat-random-test--compare items)))
    (cons items (nreverse steps))))

;;;; Engine walk

(defun ai-chat-random-test--run-engine (seed)
  "One walk of the engine for SEED, the buffer narrowed now and then."
  (let ((ai-chat-random-test--may-narrow t))
    (ai-chat-random-test--run-engine-1 seed)))

(defun ai-chat-random-test--run-engine-1 (seed)
  "One walk of the engine for SEED."
  (ai-chat-random-test--seed seed)
  (setq ai-chat-random-test--trail nil)
  (pcase-let* ((`(,old . ,new) (ai-chat-random-test--engine-pair))
               (items (ai-chat-random-test--items old new)))
    (condition-case err
        (ai-chat-test-with-file old
          (setq ai-chat-test-outcome nil)
          (when (ai-chat-test-start-review file new)
            (with-current-buffer (find-buffer-visiting file)
              (ai-chat-random-test--compare items)
              (pcase-let ((`(,final . ,done) (let ((ai-chat-test-check-modified nil))
                                               (ai-chat-random-test--walk items))))
                (setq items final)
                (ignore done)
                (let ((result (ai-chat-random-test--result items)))
                  (if (zerop (ai-chat-random-test--rand 2))
                      (progn (ai-chat-diff-finish)
                             (if (equal result old)
                                 (should (eq ai-chat-test-outcome 'rejected))
                               (should (equal ai-chat-test-outcome (cons 'accepted result)))))
                    (ai-chat-diff-quit)
                    (should (eq ai-chat-test-outcome 'rejected)))
                  (ai-chat-test-check)
                  (should (equal (ai-chat-test-text) old))
                  (should-not (buffer-modified-p)))))))
      (error (error "SEED %S OLD %S NEW %S STEPS %S: %S" seed old new (reverse ai-chat-random-test--trail) err)))))

(ert-deftest ai-chat-random-test-engine ()
  "SPEC 3.2, 3.3, U1, U4, U5, U8-U10, T1, V1-V5: random walks of the engine against the model."
  (dotimes (run ai-chat-random-test-runs)
    (ai-chat-random-test--run-engine (format "ai-chat-random-%d" run))))

;;;; Batch walk with the agent's further edits

(defvar ai-chat-random-test--fresh 0 "Counter of the lines the agent writes, all different.")

(defun ai-chat-random-test--fresh-line ()
  "A line no text has had."
  (format "w%d" (cl-incf ai-chat-random-test--fresh)))

(defun ai-chat-random-test--agent-edit (lines)
  "LINES with some (at least one) replaced by fresh lines: the agent edits again."
  (let ((chosen (ai-chat-random-test--rand (length lines))))
    (cl-loop for line in lines for i from 0
             collect (if (or (= i chosen) (zerop (ai-chat-random-test--rand 3))) (ai-chat-random-test--fresh-line) line))))

(defun ai-chat-random-test--lines (text)
  "The lines of TEXT, without newlines."
  (split-string text "\n" t))

(defun ai-chat-random-test--line-texts (items)
  "The lines of ITEMS (every unit is one line), each with its newline, as plists."
  (cl-loop for item in items
           append (if (eq (plist-get item :kind) 'unit)
                      (list item)
                    (mapcar (lambda (line) (list :kind 'plain :text (concat line "\n")))
                            (ai-chat-random-test--lines (plist-get item :text))))))

(defun ai-chat-random-test--runs (lines base)
  "The maximal runs of lines of LINES that differ from BASE, as (START . END)."
  (let (runs start)
    (cl-loop for mine in lines for old in base for i from 0
             do (cond ((and (not (equal mine old)) (null start)) (setq start i))
                      ((and (equal mine old) start) (push (cons start i) runs) (setq start nil))))
    (when start (push (cons start (length lines)) runs))
    (nreverse runs)))

(defun ai-chat-random-test--theirs-lines (ours base theirs)
  "The lines that stay the agent's: those in a group of overlapping changes
\(SPEC 3.4.2) that has a change of the agent, as a list of indexes.
OURS, BASE and THEIRS are lists of lines of the same length."
  (let* ((mine (mapcar (lambda (r) (list (car r) (cdr r) nil)) (ai-chat-random-test--runs ours base)))
         (yours (mapcar (lambda (r) (list (car r) (cdr r) t)) (ai-chat-random-test--runs theirs base)))
         (runs (sort (append mine yours) (lambda (a b) (< (car a) (car b)))))
         groups)
    (dolist (run runs)
      (if (and groups (< (car run) (nth 1 (car groups))))
          (setf (nth 1 (car groups)) (max (nth 1 (car groups)) (nth 1 run))
                (nth 2 (car groups)) (or (nth 2 (car groups)) (nth 2 run)))
        (push (copy-sequence run) groups)))
    (cl-loop for (start end agents) in groups
             when agents append (number-sequence start (1- end)))))

(defun ai-chat-random-test--update (items agent theirs)
  "The model after the agent changes its text AGENT to THEIRS (SPEC 3.4).
Return (NEW-ITEMS R ENDED): O' = R, P' = the merge, ENDED when they are equal."
  (let* ((lines (ai-chat-random-test--line-texts items))
         (r (mapcar (lambda (l) (if (and (eq (plist-get l :kind) 'unit) (null (plist-get l :state)))
                                    (plist-get l :old) (plist-get l :text)))
                    lines))
         (ours (mapcar (lambda (l) (string-remove-suffix "\n" (plist-get l :text))) lines))
         (agents (ai-chat-random-test--theirs-lines ours agent theirs))
         (p (cl-loop for mine in ours for new in theirs for i from 0
                     collect (concat (if (memq i agents) new mine) "\n")))
         (r-text (apply #'concat r)) (p-text (apply #'concat p)))
    (list (ai-chat-random-test--items r-text p-text) r-text (equal r-text p-text))))

(defun ai-chat-random-test--run-batch (seed)
  "One walk in the `batch' style for SEED, T3 left out while walking."
  (let ((ai-chat-test-check-modified nil))
    (ai-chat-random-test--run-batch-1 seed)))

(defun ai-chat-random-test--run-batch-1 (seed)
  "One walk in the `batch' style for SEED.
The agent writes, the user decides, the agent edits again, and at the
end the user finishes or rejects."
  (ai-chat-random-test--seed seed)
  (let* ((pool (delete-dups (seq-remove (lambda (l) (or (string-empty-p l) (string-search "\\" l)))
                                        (copy-sequence ai-chat-random-test-lines))))
         (original (cl-loop repeat (+ 3 (ai-chat-random-test--rand 5)) for line = (ai-chat-random-test--pick pool)
                            collect line into lines finally return (delete-dups lines)))
         (agent (ai-chat-random-test--agent-edit original))
         (items nil) (notes 0) (steps nil))
    (cl-flet ((text (lines) (ai-chat-random-test--text lines t)))
      (condition-case err
          (ai-chat-test-with-layout (text original)
            (cl-flet ((agent-writes (theirs)
                        (push (list 'agent theirs) steps)
                        (ai-chat-test-write file (text theirs))))
              (agent-writes agent)
              (setq items (ai-chat-random-test--items (text original) (text agent)))
              (with-current-buffer buffer (ai-chat-random-test--compare items))
              (let (past future last)
                (dotimes (_ ai-chat-random-test-steps)
                  (if (null items)
                      ;; Idle: a new edit starts a new review from what F holds.
                      (let ((theirs (ai-chat-random-test--agent-edit agent)))
                        (agent-writes theirs)
                        (setq items (ai-chat-random-test--items (text original) (text theirs))
                              agent theirs past nil future nil last nil)
                        (with-current-buffer buffer (ai-chat-random-test--compare items)))
                    (if (< (ai-chat-random-test--rand 10) 3)
                        (let* ((theirs (ai-chat-random-test--agent-edit agent))
                               (model (ai-chat-random-test--update items agent theirs)))
                          (agent-writes theirs)
                          (pcase-let ((`(,new-items ,r ,ended) model))
                            (if ended
                                (progn
                                  (with-current-buffer buffer
                                    (ai-chat-test-check)
                                    (should-not ai-chat-diff--state))
                                  (should (equal (ai-chat-test-disk file) r))
                                  (when (not (equal r (text theirs))) (cl-incf notes))
                                  (setq original (ai-chat-random-test--lines r) items nil))
                              (setq items new-items))
                            (setq agent theirs past nil future nil last nil))
                          (when items (with-current-buffer buffer (ai-chat-random-test--compare items))))
                      (when-let* ((step (ai-chat-random-test--choose-step items past future last)))
                        (push step steps)
                        (with-current-buffer buffer
                          (let ((before items))
                            (pcase-setq `(,items ,past ,future)
                                        (ai-chat-random-test--step step items past future))
                            (setq last (ai-chat-random-test--last step last (not (equal before items)))))
                          (ai-chat-random-test--compare items)))))))
              (when items
                (let* ((reject (zerop (ai-chat-random-test--rand 2)))
                       (expected (if reject (ai-chat-random-test--original items)
                                   (ai-chat-random-test--result items))))
                  (push (if reject 'reject 'finish) steps)
                  (with-current-buffer buffer
                    (if reject (ai-chat-diff-quit) (ai-chat-diff-finish)))
                  (should (equal (ai-chat-test-disk file) expected))
                  (with-current-buffer buffer
                    (ai-chat-test-check)
                    (should (equal (ai-chat-test-text) expected))
                    (should-not (buffer-modified-p)))
                  (when (not (equal expected (text agent))) (cl-incf notes))))
              (should (= (length ai-chat-hook--review-notes) notes))))
        (error (error "SEED %S STEPS %S: %S" seed (reverse steps) err))))))

(ert-deftest ai-chat-random-test-batch ()
  "SPEC 3.2, 3.4, 3.5, K1, T1, T3, V1-V5: random walks with the agent's further edits."
  (dotimes (run (max 1 (/ ai-chat-random-test-runs 3)))
    (ai-chat-random-test--run-batch (format "ai-chat-random-batch-%d" run))))

;;;; Properties of the pure functions, over lines that look like diff syntax

(defun ai-chat-random-test--any-pair ()
  "Two unrelated random texts from the pool, each with or without a final newline."
  (let ((pool ai-chat-random-test-lines))
    (cl-flet ((text () (ai-chat-random-test--text
                        (cl-loop repeat (ai-chat-random-test--rand 8) collect (ai-chat-random-test--pick pool))
                        (/= 0 (ai-chat-random-test--rand 4)))))
      (cons (text) (text)))))

(defun ai-chat-random-test--pairs (seed)
  "Random pairs of texts for SEED: related ones (changed lines) and unrelated ones."
  (ai-chat-random-test--seed seed)
  (cl-loop repeat ai-chat-random-test-runs
           collect (ai-chat-random-test--engine-pair)
           collect (ai-chat-random-test--any-pair)))

(defun ai-chat-random-test--apply-unified (old unified)
  "OLD with the UNIFIED diff applied by patch(1), or the symbol `failed'."
  (let ((old-file (make-temp-file "ai-chat-old")) (patch-file (make-temp-file "ai-chat-patch"))
        (out-file (make-temp-file "ai-chat-out")) (coding-system-for-write 'utf-8-unix))
    (unwind-protect
        (progn
          (with-temp-file old-file (insert old))
          (with-temp-file patch-file (insert unified))
          (if (zerop (call-process "patch" nil nil nil "-s" "-o" out-file old-file patch-file))
              (let ((coding-system-for-read 'utf-8-unix))
                (with-temp-buffer (insert-file-contents out-file) (buffer-string)))
            'failed))
      (mapc #'delete-file (list old-file patch-file out-file)))))

(ert-deftest ai-chat-random-test-diff-lines-rebuild-both-texts ()
  "SPEC 2.2: whatever the lines look like, `ai-chat-diff-lines' keeps every line:
same + removed is OLD and same + added is NEW, exactly."
  (pcase-dolist (`(,old . ,new) (ai-chat-random-test--pairs "ai-chat-random-lines"))
    (ert-info ((format "%S -> %S" old new))
      (let ((diff (ai-chat-diff-lines old new)))
        (should (equal (mapconcat #'cdr (seq-filter (lambda (e) (memq (car e) '(same removed))) diff) "") old))
        (should (equal (mapconcat #'cdr (seq-filter (lambda (e) (memq (car e) '(same added))) diff) "") new))
        (when (equal old new)
          (should (cl-every (lambda (e) (eq (car e) 'same)) diff)))))))

(ert-deftest ai-chat-random-test-merge-identities ()
  "SPEC 3.4.2: merge(base, base, new) = new; merge(base, mine, base) = mine;
a change both sides make alike is that change; nothing changed is the base."
  (pcase-dolist (`(,base . ,other) (ai-chat-random-test--pairs "ai-chat-random-merge"))
    (ert-info ((format "%S -> %S" base other))
      (should (equal (ai-chat-diff-merge base base other) other))
      (should (equal (ai-chat-diff-merge base other base) other))
      (should (equal (ai-chat-diff-merge base other other) other))
      (should (equal (ai-chat-diff-merge base base base) base)))))

(ert-deftest ai-chat-random-test-merge-keeps-both-sides ()
  "SPEC 3.4.2: with the two sides changing different texts, merging in either
order of the arguments leaves no line out of the base that neither changed."
  (pcase-dolist (`(,base . ,mine) (ai-chat-random-test--pairs "ai-chat-random-merge2"))
    (let ((theirs (concat base "tail\n")))
      (ert-info ((format "%S, %S, %S" base mine theirs))
        (let ((merged (ai-chat-diff-merge base mine theirs)))
          ;; Theirs only adds a line at the very end: ours stays, plus that line
          ;; (unless the base has no final newline, where the last lines join).
          (when (or (string-empty-p base) (string-suffix-p "\n" base))
            (should (string-suffix-p "tail\n" merged))))))))

(ert-deftest ai-chat-random-test-patch-and-unified-round-trips ()
  "SPEC 6: the patch ai-chat answers with turns OLD into NEW (Update, and Add for a
new file), and `ai-chat-diff-unified' is a diff patch(1) applies to give NEW."
  (pcase-dolist (`(,old . ,new) (ai-chat-random-test--pairs "ai-chat-random-roundtrips"))
    (ert-info ((format "%S -> %S" old new))
      (let ((parsed (ai-chat-hook--parse-patch (ai-chat-hook--make-patch 'update "f.txt" old new))))
        (should parsed)
        (when (and (string-suffix-p "\n" old) (or (string-empty-p new) (string-suffix-p "\n" new)))
          (should (equal (ai-chat-hook--apply-hunks old (nth 2 parsed)) new))))
      (when (string-suffix-p "\n" new)
        (let ((parsed (ai-chat-hook--parse-patch (ai-chat-hook--make-patch 'add "f.txt" "" new))))
          (should (eq (car parsed) 'add))
          (should (equal (concat (mapconcat (lambda (line) (concat line "\n"))
                                            (apply #'append (mapcar #'caddr (nth 2 parsed))) ""))
                         new))))
      (unless (equal old new)
        (should (equal (ai-chat-random-test--apply-unified old (ai-chat-diff-unified old new "f.txt")) new))))))

;;;; Narrowed buffers

(ert-deftest ai-chat-random-test-narrowed-decisions-reach-units-outside ()
  "SPEC 7: a review works the same in a narrowed buffer, it always looks at the
whole buffer.  Every decision command, by unit and by hunk, with point at each end
of every narrowing at line boundaries, signals nothing but a user error and keeps the invariants,
whether the unit it applies to is in the narrowing, partly or not at all."
  (let ((old "a\nb\nc\nd\ne\n") (new "a\nB\nC\nd\nE\nf\n"))
    (dolist (command '(ai-chat-diff-accept ai-chat-diff-keep ai-chat-diff-undecide))
      (dolist (prefix '(nil (4)))
        (dotimes (from 7)
          (cl-loop for to from from to 7 do
                   (dolist (end '(start end))
                     (ert-info ((format "%s %S narrowed to lines %d-%d, point at the %s"
                                        command prefix from to end))
                       (ai-chat-test-with-file old
                         (ai-chat-test-start-review file new)
                         (with-current-buffer (find-buffer-visiting file)
                           (apply #'narrow-to-region
                                  (save-excursion
                                    (goto-char (point-min))
                                    (forward-line from)
                                    (let ((beg (point)))
                                      (forward-line (- to from))
                                      (list beg (point)))))
                           (goto-char (if (eq end 'start) (point-min) (point-max)))
                           ;; "No change here" (nothing to decide at point) is an answer, not a crash.
                           (condition-case nil (funcall command prefix) (user-error nil))
                           (ai-chat-test-check)))))))))))

;;;; Quoting

(defconst ai-chat-random-test-quoted-lines
  '("a" "" "```" "````" "`" "``" "  ```" "   ````" "    ```" "```python" "a ``` b" "~~~" "x`y`" "    code"
    " ```  " "``` " "日本語 `x`" "-- x" "\t```")
  "Lines of quoted text: backtick runs, alone, indented, with an info string.")

(defun ai-chat-random-test--quoted-text ()
  "A random text of `ai-chat-random-test-quoted-lines'."
  (ai-chat-random-test--text
   (cl-loop repeat (ai-chat-random-test--rand 7) collect (ai-chat-random-test--pick ai-chat-random-test-quoted-lines))
   (/= 0 (ai-chat-random-test--rand 3))))

(defun ai-chat-random-test--block-lines (block)
  "The lines of BLOCK, a Markdown fenced code block: (INFO CONTENT), or signal an
error when it is not one, as CommonMark reads it: the first line opens it with
at least three backticks, the first later line of at most three spaces,
at least as many backticks and nothing else closes it, and that is the last."
  (let* ((lines (split-string block "\n"))
         (open (pop lines)))
    (should (string-match "\\`\\(```+\\)\\([^`]*\\)\\'" open))
    (let* ((fence (length (match-string 1 open)))
           (info (match-string 2 open))
           (closing (format "\\` \\{0,3\\}`\\{%d,\\}[ \t]*\\'" fence))
           (content nil))
      (while (and lines (not (string-match-p closing (car lines))))
        (push (pop lines) content))
      ;; The closing fence is there, and is the last line.
      (should (= (length lines) 1))
      (list info (string-join (nreverse content) "\n")))))

(ert-deftest ai-chat-random-test-fenced-is-one-block-holding-the-text ()
  "SPEC 5.5: `ai-chat--fenced' makes a code block whose fence no line of the text,
indented by up to three spaces or not, can end; the text is in it unchanged."
  (ai-chat-random-test--seed "ai-chat-random-fenced")
  (dotimes (_ (* 3 ai-chat-random-test-runs))
    (let ((text (ai-chat-random-test--quoted-text)))
      (dolist (language '(nil "python" "emacs-lisp" "c++"))
        (ert-info ((format "%S in %S" text language))
          (let ((parsed (ai-chat-random-test--block-lines (ai-chat--fenced text language))))
            (should (equal (car parsed) (or language "")))
            (should (equal (cadr parsed) text))))))))

(ert-deftest ai-chat-random-test-code-block-of-a-region ()
  "SPEC 5.5: `ai-chat--code-block' is the region without its trailing white space,
in a block of the language of the major mode, and ends with a newline."
  (ai-chat-random-test--seed "ai-chat-random-code-block")
  (pcase-dolist (`(,mode . ,language) '((python-ts-mode . "python") (emacs-lisp-mode . "emacs-lisp")
                                        (c++-mode . "c++") (text-mode . "text") (js-ts-mode . "js")
                                        (fundamental-mode . "fundamental")))
    (dotimes (_ ai-chat-random-test-runs)
      (let ((text (ai-chat-random-test--quoted-text)))
        (ert-info ((format "%S as %s" text mode))
          (with-temp-buffer
            (insert "before\n" text "after\n")
            (setq major-mode mode)
            (let* ((beg (1+ (length "before\n"))) (end (+ beg (length text)))
                   (block (ai-chat--code-block beg end)))
              (should (string-suffix-p "\n" block))
              (let ((parsed (ai-chat-random-test--block-lines (string-remove-suffix "\n" block))))
                (should (equal (car parsed) language))
                (should (equal (cadr parsed) (string-trim-right text)))))))))))

(defconst ai-chat-random-test-file-names
  '("a.txt" "a b.txt" "tab\there" "日本語 ファイル.md" "😀.el" "it's" "a,b" "(x)" "[x]" "@at" "-dash"
    "100%" "a`b" "a\\b" "#hash#" "trail " "  lead" "dir/sub dir/x y" "dir/日本" "a\nb" "ü" "x\u00a0y"
    "a\"b" "\"" "\"quoted\"")
  "File names, some a mention cannot hold (a double quote).")

(ert-deftest ai-chat-random-test-mention-is-read-back-by-agent-shell ()
  "SPEC 5.5: the @ mentions of files, joined by spaces, are read by agent-shell as
exactly those files, whatever their names; a name with a double quote is a user error."
  (require 'agent-shell)
  (ai-chat-random-test--seed "ai-chat-random-mention")
  (let* ((root (file-name-as-directory (make-temp-file "ai-chat-mention" t)))
         (default-directory root))
    (unwind-protect
        (dotimes (_ (* 2 ai-chat-random-test-runs))
          (let ((names (cl-loop repeat (1+ (ai-chat-random-test--rand 3))
                                collect (ai-chat-random-test--pick ai-chat-random-test-file-names))))
            (ert-info ((format "%S" names))
              (if (seq-some (lambda (name) (string-search "\"" name)) names)
                  (should-error (mapconcat (lambda (name) (ai-chat--mention (concat root name))) names " ")
                                :type 'user-error)
                (let* ((text (concat "look at "
                                     (mapconcat (lambda (name) (ai-chat--mention (concat root name))) names " ")
                                     " please"))
                       (paths (mapcar (lambda (mention) (map-elt mention :path))
                                      (agent-shell--parse-file-mentions text))))
                  ;; "please" is no mention; every name is one, whole.
                  (should (equal paths names)))))))
      (delete-directory root t))))

;;;; Patches, Claude edits and shell commands

(ert-deftest ai-chat-random-test-patches-round-trip ()
  "SPEC 6: the patch ai-chat answers with turns the original into the text taken."
  (dotimes (run ai-chat-random-test-runs)
    (ai-chat-random-test--seed (format "ai-chat-random-patch-%d" run))
    (pcase-let ((`(,old . ,new) (ai-chat-random-test--engine-pair)))
      (ert-info ((format "run %d: %S -> %S" run old new))
        (let* ((patch (ai-chat-hook--make-patch 'update "f.txt" old new))
               (parsed (ai-chat-hook--parse-patch patch)))
          (should parsed)
          (when (and (string-suffix-p "\n" old) (or (string-empty-p new) (string-suffix-p "\n" new)))
            (should (equal (ai-chat-hook--apply-hunks old (nth 2 parsed)) new))))))))

(ert-deftest ai-chat-random-test-claude-replace ()
  "SPEC 6: Claude's Edit replaces the first occurrence of a unique part."
  (dotimes (run ai-chat-random-test-runs)
    (ai-chat-random-test--seed (format "ai-chat-random-edit-%d" run))
    (let* ((text (ai-chat-random-test--text
                  (cl-loop repeat (+ 2 (ai-chat-random-test--rand 6)) collect (ai-chat-random-test--pick ai-chat-random-test-lines)) t))
           (start (ai-chat-random-test--rand (length text)))
           (end (min (length text) (+ start 1 (ai-chat-random-test--rand 6))))
           (part (substring text start end)))
      (ert-info ((format "run %d: %S in %S" run part text))
        (let ((count (let ((n 0) (at 0)) (while (setq at (string-search part text at)) (cl-incf n) (cl-incf at (length part))) n)))
          (if (= count 1)
              (let ((at (string-search part text)))
              (should (equal (ai-chat-hook-replace-text text part "NEW")
                             (concat (substring text 0 at) "NEW" (substring text (+ at (length part)))))))
            (should-not (ai-chat-hook-replace-text text part "NEW"))))))))

(ert-deftest ai-chat-random-test-shell-commands ()
  "SPEC 5.1 E6: the hook always answers a shell command, as each policy says."
  (let ((pieces '("sed" "-i" "-n" "s/a/b/" "f" ">" ">>" "2>&1" "/tmp/out" "\"q q\"" "'x'" "|" "cat" "tee" "ls" ";")))
    (dotimes (run ai-chat-random-test-runs)
      (ai-chat-random-test--seed (format "ai-chat-random-shell-%d" run))
      (let ((command (string-join (cl-loop repeat (1+ (ai-chat-random-test--rand 6)) collect (ai-chat-random-test--pick pieces)) " ")))
        (ert-info ((format "run %d: %s" run command))
          (dolist (policy '(refuse ask nil))
            (let* ((ai-chat-hook-shell-writes policy)
                   (writes (ai-chat-hook-file-writing-command-p command))
                   (decision (ai-chat-test-decision
                              (ai-chat-test-hook 'claude (ai-chat-test-claude-input
                                                          "Bash" `((command . ,command)) "id")))))
              (should (equal decision (and writes (pcase policy ('refuse "deny") ('ask "ask") (_ nil))))))))))))

(provide 'ai-chat-random-test)
;;; ai-chat-random-test.el ends here
