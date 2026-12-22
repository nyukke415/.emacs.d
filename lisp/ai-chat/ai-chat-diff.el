;;; ai-chat-diff.el --- Review AI edits inside the original buffer -*- lexical-binding: t; -*-

;; Copyright (C) 2026 nyukke415

;; Author: nyukke415
;; Version: 0.1.0
;; Keywords: tools, convenience
;; URL: https://github.com/nyukke415/.emacs.d

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; Shows a proposed change in the buffer of the file it changes, the way
;; VS Code does: the buffer holds the proposed text, its new lines green
;; with a "+" in the fringe, and the lines the change removes are shown
;; above them, red with a "-", without being text of the buffer.  So the
;; cursor, copying, searching, line numbers, the major mode and linters
;; only ever see real text.
;;
;; The user takes or keeps the change unit by unit (a removed line with
;; the line that replaces it), hunk by hunk or for the region, and may
;; edit freely; typing in a change takes it as typed.  Decisions are
;; undone and redone with the usual undo.
;;
;;   C-c C-a      take the change of the hunk at point (or of the region;
;;                with C-u, of the unit at point)
;;   C-c C-o      keep the original of the hunk (region, unit) instead
;;   C-c C-u      take back the decisions of the hunk (region, unit)
;;   C-c C-n / C-c C-p   next / previous hunk
;;   C-c C-c      finish
;;   C-c C-k      reject the whole change
;;
;; Every key has a control modifier, so they work while an input method
;; is on.
;;
;; Entry points: `ai-chat-diff-review', `ai-chat-diff-update'.  The
;; comparing and merging of texts, which touches no buffer, is in
;; ai-chat-diff-text.el.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'seq)
(require 'smerge-mode)                  ; `smerge-refine-regions'
(require 'ai-chat-diff-text)

(defgroup ai-chat-diff nil
  "Review AI edits inside the original buffer."
  :group 'ai-chat
  :prefix "ai-chat-diff-")

;;;; Options

(defcustom ai-chat-diff-fontify-limit 500000
  "Largest original, in characters, whose removed lines are colored as code."
  :type 'natnum
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-no-newline-note " (no newline at end)"
  "Shown after an undecided line that lacks a final newline."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-window-function nil
  "Function that says where to show a review whose buffer is not shown.
It is called with one argument, FORCE, non-nil when the user asked to
see the review, and returns a window, or nil to leave the review
unshown for now (only when FORCE is nil).  When this is nil, another
window is used.  Loading ai-chat sets it, unless it is set already, to
use the window you last worked in, never the chat, and only while you
are in the chat."
  :type '(choice (const :tag "Another window" nil) function)
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-default-title "Proposed change"
  "How a review names its change in messages when its caller gives no title."
  :type 'string
  :group 'ai-chat-diff)

;;;; Messages

;; In these, \\[COMMAND] stands for the key of COMMAND in
;; `ai-chat-diff-mode-map', as in `substitute-command-keys'.

(defcustom ai-chat-diff-review-hint
  "%s: \\[ai-chat-diff-accept] take  \\[ai-chat-diff-keep] keep original  \
\\[ai-chat-diff-undecide] undecide  \\[ai-chat-diff-next-hunk] next  \
\\[ai-chat-diff-finish] finish  \\[ai-chat-diff-quit] reject all"
  "What the user is told when a change comes up for review.
%s stands for the title of the change; \\=\\[COMMAND] for the key of COMMAND."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-updated-message
  "%s: updated with a further edit (undo starts here)"
  "What the user is told when a review shows a further edit.
%s stands for the title of the change."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-all-decided-message
  "Every change is decided: \\[ai-chat-diff-finish] to finish, \
\\[ai-chat-diff-quit] to reject all"
  "What the user is told once every change of a review is decided.
\\=\\[COMMAND] stands for the key of COMMAND."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-all-decided-here-message
  "Every change here is decided: \\[ai-chat-diff-finish] to finish"
  "What the user is told when the review in this buffer has nothing to decide.
\\=\\[COMMAND] stands for the key of COMMAND."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-nothing-waits-message "No changes wait for review"
  "What the user is told when no buffer has a change to decide."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-no-review-message "No proposed change is shown here"
  "What the user is told when a review command runs in a buffer with no review."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-no-change-message "No change here"
  "What the user is told when a command finds no change at point."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-nothing-in-region-message "Nothing to decide in the region"
  "What the user is told when a command finds no change in the region."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-no-more-message "No more undecided changes"
  "What the user is told when there is no undecided change after this one."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-none-before-message "No undecided changes before this one"
  "What the user is told when there is no undecided change before this one."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-save-refused-message
  "%s not saved: finish the review first (\\[ai-chat-diff-finish], or \
\\[ai-chat-diff-quit] to reject)"
  "What the user is told when saving is refused during a review.
%s stands for the buffer name; \\=\\[COMMAND] for the key of COMMAND."
  :type 'string
  :group 'ai-chat-diff)

(defcustom ai-chat-diff-revert-question "Revert buffer from file %s? "
  "Question asked before the buffer of a deleted file is reverted.
%s stands for the file."
  :type 'string
  :group 'ai-chat-diff)

;;;; Appearance

(defface ai-chat-diff-removed
  '((((background dark)) :background "#6b2e33" :extend t)
    (((background light)) :background "#ffd7d5" :extend t))
  "Face of lines the change removes."
  :group 'ai-chat-diff)

(defface ai-chat-diff-added
  '((((background dark)) :background "#2e5a34" :extend t)
    (((background light)) :background "#ccffd8" :extend t))
  "Face of lines the change adds."
  :group 'ai-chat-diff)

(defface ai-chat-diff-refined-removed
  '((((background dark)) :background "#a8424a")
    (((background light)) :background "#ff9aa0"))
  "Face of the characters that actually go away inside a removed line."
  :group 'ai-chat-diff)

(defface ai-chat-diff-refined-added
  '((((background dark)) :background "#3f8a47")
    (((background light)) :background "#8be59c"))
  "Face of the characters that actually come in inside an added line."
  :group 'ai-chat-diff)

(defface ai-chat-diff-fringe-removed
  '((((background dark)) :foreground "#ff6b6b")
    (((background light)) :foreground "#c62828"))
  "Face of the \"-\" in the fringe."
  :group 'ai-chat-diff)

(defface ai-chat-diff-fringe-added
  '((((background dark)) :foreground "#7ee787")
    (((background light)) :foreground "#1a7f37"))
  "Face of the \"+\" in the fringe."
  :group 'ai-chat-diff)

(defface ai-chat-diff-no-newline '((t :inherit shadow :height 0.8))
  "Face of the note on a line that lacks a final newline."
  :group 'ai-chat-diff)

(when (fboundp 'define-fringe-bitmap)
  (define-fringe-bitmap 'ai-chat-diff-minus
    [#b00000000 #b00000000 #b00000000 #b01111110
     #b01111110 #b00000000 #b00000000 #b00000000]
    nil nil 'center)
  (define-fringe-bitmap 'ai-chat-diff-plus
    [#b00011000 #b00011000 #b00011000 #b11111111
     #b11111111 #b00011000 #b00011000 #b00011000]
    nil nil 'center))

(defconst ai-chat-diff--fringe-marks
  '((removed ai-chat-diff-minus ai-chat-diff-fringe-removed)
    (added ai-chat-diff-plus ai-chat-diff-fringe-added))
  "Fringe bitmap and face of each kind of changed line.")

(defun ai-chat-diff--fringe (kind)
  "Return a string with the fringe mark of KIND (`removed' or `added')."
  (pcase-let ((`(,bitmap ,face) (alist-get kind ai-chat-diff--fringe-marks)))
    (propertize " " 'display (list 'left-fringe bitmap face))))

(defun ai-chat-diff--format (template &rest args)
  "TEMPLATE formatted with ARGS, its \\=\\[COMMAND] keys looked up in `ai-chat-diff-mode-map'."
  (apply #'format (substitute-command-keys (concat "\\<ai-chat-diff-mode-map>" template))
         args))

(defun ai-chat-diff--message (template &rest args)
  "Tell the user TEMPLATE, formatted with ARGS as `ai-chat-diff--format' does."
  (message "%s" (apply #'ai-chat-diff--format template args)))

(defun ai-chat-diff--note ()
  "The note shown after a line without a final newline."
  (propertize ai-chat-diff-no-newline-note 'face 'ai-chat-diff-no-newline))

;;;; State

(defvar-local ai-chat-diff--state nil
  "Plist describing the review shown in this buffer, or nil.
Keys: :file :title :original :proposed :restore :on-accept :on-reject
:on-abandon :on-revert :can-end :point :read-only :undo-list
:stale-function.")
;; Changing the major mode during a review must not lose it: someone
;; waits for its answer.
(put 'ai-chat-diff--state 'permanent-local t)

(defvar-local ai-chat-diff--reverted nil
  "The review of this buffer while `revert-buffer' reads the file again.")
(put 'ai-chat-diff--reverted 'permanent-local t)

(defvar ai-chat-diff--deciding nil
  "Non-nil while ai-chat-diff itself changes the text of a review.")

(defvar ai-chat-diff--deciding-many nil
  "Non-nil while several units are decided at once.
The modified flag is brought up to date once at the end, not after
each.")

(defvar-local ai-chat-diff--normalized-tick 0
  "`buffer-chars-modified-tick' when `ai-chat-diff--normalize' last looked.")

(defvar ai-chat-diff-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-a") #'ai-chat-diff-accept)
    (define-key map (kbd "C-c C-o") #'ai-chat-diff-keep)
    (define-key map (kbd "C-c C-u") #'ai-chat-diff-undecide)
    (define-key map (kbd "C-c C-n") #'ai-chat-diff-next-hunk)
    (define-key map (kbd "C-c C-p") #'ai-chat-diff-previous-hunk)
    (define-key map (kbd "C-c C-c") #'ai-chat-diff-finish)
    (define-key map (kbd "C-c C-k") #'ai-chat-diff-quit)
    map)
  "Keymap of `ai-chat-diff-mode'.")

(define-minor-mode ai-chat-diff-mode
  "Minor mode active while a proposed change is under review.
\\{ai-chat-diff-mode-map}"
  :lighter " AI-Diff"
  :keymap ai-chat-diff-mode-map)

(put 'ai-chat-diff-mode 'permanent-local t)
(dolist (function '(ai-chat-diff--refuse-save ai-chat-diff--abandon
                    ai-chat-diff--before-revert ai-chat-diff--after-revert
                    ai-chat-diff--normalize))
  (put function 'permanent-local-hook t))

(defun ai-chat-diff--require-state ()
  "The review in this buffer, or a user error when there is none."
  (or ai-chat-diff--state (user-error "%s" ai-chat-diff-no-review-message)))

(defun ai-chat-diff-buffer-text ()
  "The whole text of this buffer, without properties."
  (save-restriction
    (widen)
    (buffer-substring-no-properties (point-min) (point-max))))

;;;; Units

;; A unit is what is decided together.  It is an overlay over its text
;; in the buffer, with these properties:
;;   ai-chat-diff        t
;;   ai-chat-diff-hunk   the number of its hunk
;;   ai-chat-diff-old    its original text (removed lines)
;;   ai-chat-diff-new    its proposed text (added lines)
;;   ai-chat-diff-shown  its original text as shown: colored as code
;;   ai-chat-diff-refine (OFFSET . END) ranges of its proposed text that
;;                       differ from the original
;;   ai-chat-diff-state  nil (undecided), `take' or `keep'
;;   ai-chat-diff-parts  overlays that show it, other than itself
;; Undecided, its text is the proposed one; kept, the original one;
;; taken, the proposed one or whatever the user typed.


(defun ai-chat-diff--fontify (text)
  "TEXT colored as the major mode of this buffer colors it."
  (let ((mode major-mode))
    (if (or (eq mode 'fundamental-mode) (> (length text) ai-chat-diff-fontify-limit))
        text
      (with-temp-buffer
        (insert text)
        (ignore-errors
          (delay-mode-hooks (funcall mode))
          (font-lock-ensure))
        (buffer-string)))))

(defun ai-chat-diff--refine (old new)
  "Where OLD and NEW differ inside their lines.
Return (OLD-RANGES . NEW-RANGES), each a list of (OFFSET . END) into
its text."
  (with-temp-buffer
    (insert old new)
    (let ((middle (1+ (length old))))
      (ignore-errors
        (smerge-refine-regions 1 middle middle (point-max) nil nil
                               '((ai-chat-diff-refine . removed))
                               '((ai-chat-diff-refine . added))))
      (let (old-ranges new-ranges)
        (dolist (overlay (overlays-in (point-min) (point-max)))
          (pcase (overlay-get overlay 'ai-chat-diff-refine)
            ('removed (push (cons (1- (overlay-start overlay)) (1- (overlay-end overlay)))
                            old-ranges))
            ('added (push (cons (- (overlay-start overlay) middle) (- (overlay-end overlay) middle))
                          new-ranges))))
        (cons old-ranges new-ranges)))))

(defun ai-chat-diff--make-unit (unit index shown-original)
  "Show UNIT, a plist from `ai-chat-diff-units-of', in this buffer.
INDEX is its place among the units, which orders those at one position.
SHOWN-ORIGINAL is the whole original as `ai-chat-diff--fontify' gives it."
  (pcase-let* ((hunk (plist-get unit :hunk))
               (old (plist-get unit :old))
               (new (plist-get unit :new))
               (old-start (plist-get unit :old-start))
               (start (+ (point-min) (plist-get unit :new-start)))
               ;; A last line without newline takes what is typed after it.
               (overlay (make-overlay start (+ start (length new)) nil nil
                                      (and (not (string-empty-p new))
                                           (not (string-suffix-p "\n" new)))))
               (shown (substring shown-original old-start (+ old-start (length old))))
               (`(,old-ranges . ,new-ranges)
                (and (not (string-empty-p old)) (not (string-empty-p new))
                     (ai-chat-diff--refine old new))))
    (pcase-dolist (`(,beg . ,end) old-ranges)
      (add-face-text-property beg end 'ai-chat-diff-refined-removed nil shown))
    (dolist (property `((ai-chat-diff . t) (ai-chat-diff-index . ,index) (ai-chat-diff-hunk . ,hunk)
                        (ai-chat-diff-old . ,old) (ai-chat-diff-new . ,new)
                        (ai-chat-diff-shown . ,shown) (ai-chat-diff-refine . ,new-ranges)
                        (modification-hooks . (ai-chat-diff--edited))
                        (insert-in-front-hooks . (ai-chat-diff--edited))
                        (insert-behind-hooks . (ai-chat-diff--edited))))
      (overlay-put overlay (car property) (cdr property)))
    (ai-chat-diff--draw overlay)
    overlay))

(defun ai-chat-diff--removed-lines (overlay)
  "The removed lines of the unit OVERLAY as they are shown above its text."
  (mapconcat (lambda (line)
               (let ((text (if (string-suffix-p "\n" line)
                               line
                             (concat line (ai-chat-diff--note) "\n"))))
                 (setq text (copy-sequence text))
                 (add-face-text-property 0 (length text) 'ai-chat-diff-removed t text)
                 (concat (ai-chat-diff--fringe 'removed) text)))
             (ai-chat-diff-split-lines (overlay-get overlay 'ai-chat-diff-shown))
             ""))

(defun ai-chat-diff--add-part (overlay beg end &rest properties)
  "Add an overlay from BEG to END with PROPERTIES, a part of the unit OVERLAY."
  (let ((part (make-overlay beg end nil t nil)))
    (overlay-put part 'ai-chat-diff-part overlay)
    (while properties
      (overlay-put part (pop properties) (pop properties)))
    (overlay-put overlay 'ai-chat-diff-parts (cons part (overlay-get overlay 'ai-chat-diff-parts)))))

(defun ai-chat-diff--anchor (overlay)
  "Where the removed lines of the unit OVERLAY are shown from, or nil.
That is the newline that ends the line above it, when there is one."
  (let ((start (overlay-start overlay)))
    (and (> start (point-min)) (eq (char-before start) ?\n)
         (not (string-empty-p (overlay-get overlay 'ai-chat-diff-old)))
         (1- start))))

(defun ai-chat-diff--line-end-face (position)
  "Return the face for the line that ends with the newline at POSITION."
  (and (seq-some (lambda (unit)
                   (and (overlay-get unit 'ai-chat-diff)
                        (null (overlay-get unit 'ai-chat-diff-state))
                        (< (overlay-start unit) (overlay-end unit))))
                 (overlays-at position))
       'ai-chat-diff-added))

(defun ai-chat-diff--show-removed-lines (overlay)
  "Show the removed lines of the unit OVERLAY.
Return what its own `before-string' must show of them."
  (let ((removed (ai-chat-diff--removed-lines overlay))
        (anchor (ai-chat-diff--anchor overlay)))
    (if (not anchor)
        removed
      ;; Shown after the newline of the line above, as part of that line:
      ;; they get no line numbers, and the cursor at the end of that line
      ;; stays there.  That newline then ends the last removed line.
      (ai-chat-diff--add-part
       overlay anchor (1+ anchor)
       'ai-chat-diff-anchor t
       'before-string (concat
                       ;; A newline cannot carry the cursor: a space before it does.
                       (propertize " " 'cursor t)
                       (propertize "\n" 'face (ai-chat-diff--line-end-face anchor))
                       (string-remove-suffix "\n" removed))
       'face 'ai-chat-diff-removed
       'priority 20)
      "")))

(defun ai-chat-diff--anchored-p (overlay)
  "Non-nil when the removed lines of the unit OVERLAY show where they should."
  (let ((parts (seq-filter (lambda (part) (overlay-get part 'ai-chat-diff-anchor))
                           (overlay-get overlay 'ai-chat-diff-parts)))
        (anchor (ai-chat-diff--anchor overlay)))
    (if anchor
        (and parts (= (overlay-start (car parts)) anchor)
             (= (overlay-end (car parts)) (1+ anchor)))
      (null parts))))

(defun ai-chat-diff--draw (overlay)
  "Show the unit OVERLAY according to its state."
  (save-restriction
    (widen)
    (ai-chat-diff--draw-1 overlay)))

(defun ai-chat-diff--draw-1 (overlay)
  "Do the work of `ai-chat-diff--draw' on OVERLAY in the whole buffer."
  (mapc #'delete-overlay (overlay-get overlay 'ai-chat-diff-parts))
  (overlay-put overlay 'ai-chat-diff-parts nil)
  (let ((start (overlay-start overlay))
        (end (overlay-end overlay))
        (new (overlay-get overlay 'ai-chat-diff-new)))
    (if (overlay-get overlay 'ai-chat-diff-state)
        (dolist (property '(face before-string after-string))
          (overlay-put overlay property nil))
      (let ((has-text (< start end)))
        (overlay-put overlay 'face (and has-text 'ai-chat-diff-added))
        ;; The "+" of the first line comes last, so that it is on the
        ;; line of the text.
        (overlay-put overlay 'before-string
                     (concat (ai-chat-diff--show-removed-lines overlay)
                             (if has-text (ai-chat-diff--fringe 'added) "")))
        (overlay-put overlay 'after-string
                     (and has-text (not (string-suffix-p "\n" new)) (ai-chat-diff--note)))
        (save-excursion
          (goto-char start)
          (while (and (zerop (forward-line 1)) (< (point) end))
            (ai-chat-diff--add-part overlay (point) (point)
                                    'before-string (ai-chat-diff--fringe 'added))))
        (pcase-dolist (`(,beg . ,stop) (overlay-get overlay 'ai-chat-diff-refine))
          (ai-chat-diff--add-part overlay (+ start beg) (min end (+ start stop))
                                  'face 'ai-chat-diff-refined-added 'priority 10))))))

(defun ai-chat-diff--units (&optional undecided-only)
  "Return the units of the review in this buffer, in order.
Only the undecided ones when UNDECIDED-ONLY."
  (save-restriction
    (widen)
    (sort (seq-filter (lambda (overlay)
                        (and (overlay-get overlay 'ai-chat-diff)
                             (not (and undecided-only (overlay-get overlay 'ai-chat-diff-state)))))
                      (overlays-in (point-min) (point-max)))
          #'ai-chat-diff--before-p)))

(defun ai-chat-diff--before-p (a b)
  "Non-nil when the unit A comes before the unit B.
Units without text may share a position: their order is that of the change."
  (or (< (overlay-start a) (overlay-start b))
      (and (= (overlay-start a) (overlay-start b))
           (< (overlay-get a 'ai-chat-diff-index) (overlay-get b 'ai-chat-diff-index)))))

(defun ai-chat-diff--remove-overlays ()
  "Delete the overlays of the review in this buffer."
  (save-restriction
    (widen)
    (dolist (overlay (overlays-in (point-min) (point-max)))
      (when (or (overlay-get overlay 'ai-chat-diff) (overlay-get overlay 'ai-chat-diff-part))
        (delete-overlay overlay)))))

;;;; Changing the text of units

(defun ai-chat-diff--units-touching (overlay)
  "Return the units other than OVERLAY that touch its start or its end.
Only they may be pushed the wrong way when its text changes; the
markers of the others move as they should."
  (let ((beg (overlay-start overlay))
        (end (overlay-end overlay)))
    (seq-filter (lambda (unit)
                  (and (not (eq unit overlay)) (overlay-get unit 'ai-chat-diff)
                       (or (<= beg (overlay-start unit) end) (<= beg (overlay-end unit) end))))
                (overlays-in (max (point-min) (1- beg)) (min (point-max) (1+ end))))))

(defun ai-chat-diff--replace (overlay text)
  "Make TEXT the text of the unit OVERLAY, not recorded for undo.
The other units keep to their own text: the one that starts where
OVERLAY ends does not take in TEXT."
  (let* ((inhibit-read-only t)
         (buffer-undo-list t)
         (ai-chat-diff--deciding t)
         (beg (overlay-start overlay))
         (end (overlay-end overlay))
         (shift (- (length text) (- end beg)))
         ;; Units after it move with the text; one that ends at END and
         ;; starts before stays before it.
         (others (mapcar (lambda (unit)
                           (let ((after (and (>= (overlay-start unit) end)
                                             (ai-chat-diff--before-p overlay unit))))
                             (list unit
                                   (+ (overlay-start unit) (if after shift 0))
                                   (+ (overlay-end unit)
                                      (if (or after (> (overlay-end unit) end)) shift 0)))))
                         (ai-chat-diff--units-touching overlay))))
    (save-excursion
      (goto-char beg)
      (delete-region beg end)
      (insert text))
    (move-overlay overlay beg (+ beg (length text)))
    (pcase-dolist (`(,unit ,start ,stop) others)
      (move-overlay unit start stop))))

(defun ai-chat-diff--put (overlay state &optional text)
  "Give the unit OVERLAY the STATE, its text becoming TEXT unless nil.
One undo step brings back the state and the text it had."
  (save-restriction
    (widen)
    (ai-chat-diff--put-1 overlay state text)))

(defun ai-chat-diff--put-1 (overlay state text)
  "Do the work of `ai-chat-diff--put' (OVERLAY, STATE, TEXT) in the whole buffer."
  (let* ((start (overlay-start overlay))
         (old-text (buffer-substring-no-properties start (overlay-end overlay)))
         (text (or text old-text)))
    (unless (eq buffer-undo-list t)
      (push `(apply ,(- (length old-text) (length text)) ,start ,(+ start (length text))
                    ai-chat-diff--put ,overlay ,(overlay-get overlay 'ai-chat-diff-state) ,old-text)
            buffer-undo-list))
    (unless (string= text old-text)
      (ai-chat-diff--replace overlay text)
      (unless ai-chat-diff--deciding-many
        (ai-chat-diff--sync-modified)))
    (overlay-put overlay 'ai-chat-diff-state state)
    (ai-chat-diff--draw overlay)
    (ai-chat-diff--draw-next overlay)))

(defun ai-chat-diff--draw-next (overlay)
  "Show again the unit right after the unit OVERLAY, if any.
Its removed lines show from the end of OVERLAY's last line."
  (dolist (next (ai-chat-diff--units-touching overlay))
    (when (and (null (overlay-get next 'ai-chat-diff-state))
               (= (overlay-start next) (overlay-end overlay)))
      (ai-chat-diff--draw next))))

(defun ai-chat-diff--decide (overlay state)
  "Decide the unit OVERLAY as STATE (nil, `take' or `keep'), see 3.2 of SPEC."
  (unless (eq state (overlay-get overlay 'ai-chat-diff-state))
    (ai-chat-diff--put overlay state
                       (pcase state
                         ('keep (overlay-get overlay 'ai-chat-diff-old))
                         ('take (and (eq (overlay-get overlay 'ai-chat-diff-state) 'keep)
                                     (overlay-get overlay 'ai-chat-diff-new)))
                         (_ (overlay-get overlay 'ai-chat-diff-new))))))

(defun ai-chat-diff--take-in-behind (overlay beg end)
  "Take the text from BEG to END, inserted right after the unit OVERLAY, in.
That is done when its text ends in a line without newline: what is
typed at the end of that line is in the unit, whatever text it has now."
  (let ((start (overlay-start overlay)))
    (when (and (= beg (overlay-end overlay)) (< start beg) (< beg end)
               ;; The unit may end before a narrowing that starts at BEG.
               (save-restriction (widen) (/= (char-before beg) ?\n)))
      (move-overlay overlay start end))))

(defun ai-chat-diff--edited (overlay after beg end &optional _length)
  "Take the unit OVERLAY as typed once the user has typed in it.
AFTER, BEG and END are as for its `modification-hooks' and the like.
Whole lines inserted at its start are new lines above it, not an edit
of it.  A unit without text
of its own is never edited, nor is a decided one changed."
  (when (and after (overlay-buffer overlay) (not ai-chat-diff--deciding))
    (ai-chat-diff--take-in-behind overlay beg end))
  (when (and after (overlay-buffer overlay)
             (not ai-chat-diff--deciding) (not undo-in-progress)
             ;; Text inserted right after it, or before it, is not in it.
             (<= (overlay-start overlay) beg) (<= end (overlay-end overlay))
             (null (overlay-get overlay 'ai-chat-diff-state))
             (not (string-empty-p (overlay-get overlay 'ai-chat-diff-new))))
    (let ((new (overlay-get overlay 'ai-chat-diff-new)))
      (if (and (= beg (overlay-start overlay)) (< beg end) (eq (char-before end) ?\n)
               (string= new (buffer-substring-no-properties
                             end (min (point-max) (+ end (length new))))))
          (move-overlay overlay end (overlay-end overlay))
        (ai-chat-diff--put overlay 'take)))))

(defun ai-chat-diff--normalize ()
  "Put every undecided unit back over its text after an undo moved it.
Undo may put the text of a unit back next to it rather than inside;
a unit whose text cannot be found any more is taken as it is."
  (when (and ai-chat-diff--state
             ;; Only text changed by the last command needs a look.
             (/= (buffer-chars-modified-tick) ai-chat-diff--normalized-tick))
    (save-restriction
      (widen)
      (ai-chat-diff--normalize-1))
    (setq ai-chat-diff--normalized-tick (buffer-chars-modified-tick))))

(defun ai-chat-diff--normalize-1 ()
  "Do the work of `ai-chat-diff--normalize' in the whole buffer."
  (dolist (overlay (ai-chat-diff--units t))
    (let* ((new (overlay-get overlay 'ai-chat-diff-new))
           (start (overlay-start overlay))
           (end (+ start (length new))))
      (unless (string= new (buffer-substring-no-properties start (overlay-end overlay)))
        (if (and (<= end (point-max)) (string= new (buffer-substring-no-properties start end)))
            (progn (move-overlay overlay start end) (ai-chat-diff--draw overlay))
          (let ((buffer-undo-list t))
            (ai-chat-diff--put overlay 'take)))))
    ;; Lines joined or split above a unit move where its removed lines show.
    (when (and (overlay-buffer overlay) (null (overlay-get overlay 'ai-chat-diff-state))
               (not (ai-chat-diff--anchored-p overlay)))
      (ai-chat-diff--draw overlay))))

;;;; Showing a review

(defun ai-chat-diff--set-text (text)
  "Make the text of this buffer TEXT, changing only what differs.
Point, markers and windows stay on their lines.  Not recorded for undo."
  (save-restriction
    (widen)
    (unless (string= text (ai-chat-diff-buffer-text))
      (let ((source (generate-new-buffer " *ai-chat-diff*" t))
            (inhibit-read-only t)
            (buffer-undo-list t)
            (ai-chat-diff--deciding t))
        (unwind-protect
            (progn
              (with-current-buffer source (insert text))
              (replace-buffer-contents source 2))
          (kill-buffer source))))))

(defun ai-chat-diff--render (original proposed)
  "Show ORIGINAL against PROPOSED in this buffer, every unit undecided.
The buffer then holds PROPOSED."
  (save-restriction
    (widen)
    (ai-chat-diff--remove-overlays)
    (ai-chat-diff--set-text proposed)
    (let ((shown (ai-chat-diff--fontify original)))
      (seq-do-indexed (lambda (unit index) (ai-chat-diff--make-unit unit index shown))
                      (ai-chat-diff-units-of (ai-chat-diff-lines original proposed)))))
  (setq ai-chat-diff--state
        (plist-put (plist-put ai-chat-diff--state :original original) :proposed proposed)))

(defun ai-chat-diff--disk-text ()
  "The text of this buffer's file on disk, or nil when there is none."
  (when (and buffer-file-name (file-exists-p buffer-file-name))
    (let ((coding buffer-file-coding-system)
          (file buffer-file-name))
      (with-temp-buffer
        (let ((coding-system-for-read coding))
          (insert-file-contents file))
        (buffer-string)))))

(defun ai-chat-diff--sync-modified ()
  "Mark this buffer modified exactly when its text differs from its file.
A file that does not exist counts as empty."
  (set-buffer-modified-p (not (equal (ai-chat-diff-buffer-text) (or (ai-chat-diff--disk-text) "")))))

(defun ai-chat-diff-reviewable-p (file &optional missing-ok)
  "Non-nil when a change to FILE can be reviewed in its buffer now.
That is, FILE exists (or MISSING-OK) and its buffer, if any, has no
unsaved changes and no review in progress."
  (and (or missing-ok (file-exists-p file))
       (let ((buffer (find-buffer-visiting file)))
         (not (and buffer
                   (or (buffer-modified-p buffer)
                       (ai-chat-diff-review-p buffer)))))))

(cl-defun ai-chat-diff-review (file proposed &key title original (restore 'original)
                                    on-accept on-reject on-abandon on-revert can-end select hidden)
  "Show the change of FILE to PROPOSED in FILE's buffer for review.
TITLE names the change in messages, such as \"Claude's change\".
The change is from ORIGINAL when given, else from the text of the
buffer; either way the buffer holds PROPOSED, with the original lines
shown above the lines that replace them.  With ORIGINAL, FILE need not
exist: the change then deletes it.
RESTORE says what the buffer holds once the review ends: `original'
\(the original, whatever the result; someone else writes the result)
or `result'.
When the user finishes, ON-ACCEPT is called with the resulting text
\(the original with only the accepted changes); when the user rejects
everything, ON-REJECT is called with no arguments.  When the buffer is
killed, ON-ABANDON is called, or ON-REJECT when there is none.  When it
is reverted, ON-REVERT is called afterwards, or the review starts again
from the text read.  CAN-END, when given, is called before the review
ends and returns nil, or a message saying why it cannot end now.
The buffer is shown as `ai-chat-diff-display' says; its window is
selected when SELECT.  When HIDDEN, it is not shown and nothing is
said.  Return the buffer, or nil when FILE cannot be
reviewed now (see `ai-chat-diff-reviewable-p')."
  (when (ai-chat-diff-reviewable-p file original)
    ;; A buffer visiting FILE already is used as it is: visiting the
    ;; file again would ask whether to read it again when it changed.
    (let ((buffer (or (find-buffer-visiting file) (find-file-noselect file))))
      (with-current-buffer buffer
        (setq ai-chat-diff--state
              (ai-chat-diff--new-state
               (list :file file :title (or title ai-chat-diff-default-title) :restore restore
                     :on-accept on-accept :on-reject on-reject :on-abandon on-abandon
                     :on-revert on-revert :can-end can-end)))
        (ai-chat-diff--render (or original (ai-chat-diff-buffer-text)) proposed)
        (ai-chat-diff--set-up restore)
        ;; Point moves to the change only where nobody looks at it.
        (unless (get-buffer-window buffer t)
          (goto-char (point-min))
          (ai-chat-diff--goto-change 1)))
      (unless hidden
        (ai-chat-diff-display buffer select)
        (ai-chat-diff--message ai-chat-diff-review-hint
                               (plist-get (buffer-local-value 'ai-chat-diff--state buffer) :title)))
      buffer)))

(defun ai-chat-diff--new-state (review)
  "Return the state of a review: REVIEW (a plist) and the buffer's settings.
The settings a review alters are kept, so that its end can give them back."
  (append review
          (list :point (point) :read-only buffer-read-only
                :stale-function buffer-stale-function
                :revert-function revert-buffer-function
                ;; Undo during the review must not reach the history of
                ;; the text before it, whose positions no longer hold.
                :undo-list (and (eq (plist-get review :restore) 'original) buffer-undo-list))))

(defun ai-chat-diff--set-up (restore)
  "Make this buffer, just rendered, a review; RESTORE is as for the review.
`ai-chat-diff--tear-down' undoes this."
  (unless (eq buffer-undo-list t)
    (setq buffer-undo-list nil))
  (ai-chat-diff--sync-modified)
  ;; Only ai-chat-diff reads the file again during a review.
  (setq-local buffer-stale-function #'ignore)
  (setq-local revert-buffer-function #'ai-chat-diff--revert)
  (ai-chat-diff-mode 1)
  (when (eq restore 'original)
    (add-hook 'write-contents-functions #'ai-chat-diff--refuse-save nil t))
  (add-hook 'kill-buffer-hook #'ai-chat-diff--abandon nil t)
  (add-hook 'before-revert-hook #'ai-chat-diff--before-revert nil t)
  (add-hook 'after-revert-hook #'ai-chat-diff--after-revert nil t)
  (add-hook 'post-command-hook #'ai-chat-diff--normalize nil t))

(defun ai-chat-diff-update (buffer base new)
  "Update the review in BUFFER: its change moved from BASE to NEW.
The decisions and edits made so far become the new original; the text
of the buffer, merged with the move from BASE to NEW (see
`ai-chat-diff-merge'), becomes the new proposal.  When nothing is left
to decide, the review finishes.  Undo starts afresh."
  (with-current-buffer buffer
    (ai-chat-diff--require-state)
    (let ((decided (ai-chat-diff--final-text))
          (merged (ai-chat-diff-merge base (ai-chat-diff-buffer-text) new)))
      (if (string= decided merged)
          (ai-chat-diff--end-with decided)
        (ai-chat-diff--render decided merged)
        (unless (eq buffer-undo-list t)
          (setq buffer-undo-list nil))
        (ai-chat-diff--sync-modified)
        (ai-chat-diff--message ai-chat-diff-updated-message
                               (plist-get ai-chat-diff--state :title))))))

;;;; Windows

(defun ai-chat-diff--window (buffer force)
  "The window to show the review in BUFFER, or nil.
FORCE is as for `ai-chat-diff-display'."
  (or (and (eq (window-buffer) buffer) (selected-window))
      (get-buffer-window buffer)
      (if ai-chat-diff-window-function
          (let ((window (funcall ai-chat-diff-window-function force)))
            (cond ((window-live-p window) window)
                  (force (display-buffer buffer '(nil (inhibit-same-window . t))))))
        (display-buffer buffer '((display-buffer-use-some-window display-buffer-pop-up-window)
                                 (inhibit-same-window . t))))))

(defun ai-chat-diff-display (buffer &optional select force)
  "Show BUFFER, a buffer under review; select its window when SELECT.
A window showing it already is used; else the window
`ai-chat-diff-window-function' gives, which may leave it unshown unless
FORCE.  Return the window, or nil."
  (let ((window (ai-chat-diff--window buffer force)))
    (when window
      (unless (eq (window-buffer window) buffer)
        (set-window-buffer window buffer))
      (when select
        (select-window window)
        (recenter)))
    window))

;;;; Ending a review

(defun ai-chat-diff--tear-down ()
  "Take the review out of this buffer, leaving its text as it is.
Return the review."
  (let ((review (ai-chat-diff--require-state)))
    (ai-chat-diff--remove-overlays)
    (ai-chat-diff-mode -1)
    (remove-hook 'write-contents-functions #'ai-chat-diff--refuse-save t)
    (remove-hook 'kill-buffer-hook #'ai-chat-diff--abandon t)
    (remove-hook 'before-revert-hook #'ai-chat-diff--before-revert t)
    (remove-hook 'post-command-hook #'ai-chat-diff--normalize t)
    (setq buffer-read-only (plist-get review :read-only))
    (setq-local buffer-stale-function (plist-get review :stale-function))
    (setq-local revert-buffer-function (plist-get review :revert-function))
    (setq ai-chat-diff--state nil)
    review))

(defun ai-chat-diff--end (text)
  "End the review in this buffer, which is then TEXT.  Return the review."
  (let ((review (ai-chat-diff--tear-down)))
    (remove-hook 'after-revert-hook #'ai-chat-diff--after-revert t)
    (ai-chat-diff--set-text text)
    (setq buffer-undo-list (cond ((eq buffer-undo-list t) t)
                                 ((eq (plist-get review :restore) 'original)
                                  (plist-get review :undo-list))))
    (ai-chat-diff--sync-modified)
    (when (eq (plist-get review :restore) 'original)
      (goto-char (min (plist-get review :point) (point-max))))
    review))

(defun ai-chat-diff--check-end ()
  "Signal a user error when the review here cannot end now."
  (when-let* ((can-end (plist-get (ai-chat-diff--require-state) :can-end))
              (reason (funcall can-end)))
    (user-error "%s" reason)))

(defun ai-chat-diff--end-with (final)
  "End the review here with the result FINAL and tell whoever waits."
  (let* ((review (ai-chat-diff--require-state))
         (original (plist-get review :original)))
    (if (string= final original)
        (progn (ai-chat-diff--end original)
               (when-let* ((on-reject (plist-get review :on-reject)))
                 (funcall on-reject)))
      (ai-chat-diff--end (if (eq (plist-get review :restore) 'original) original final))
      (when-let* ((on-accept (plist-get review :on-accept)))
        (funcall on-accept final)))))

(defun ai-chat-diff-end (how &optional buffer)
  "End the review in BUFFER (default: this one) in the way HOW.
HOW is `finish' (the decisions made so far; undecided changes are left
out), `take' (undecided changes are taken too) or `keep' (the whole
change is rejected).  A result equal to the original is the same as
rejecting everything.  Signal a user error when the review cannot end
now."
  (with-current-buffer (or buffer (current-buffer))
    (ai-chat-diff--check-end)
    (ai-chat-diff--end-with
     (pcase-exhaustive how
       ('finish (ai-chat-diff--final-text))
       ('take (ai-chat-diff--final-text 'take))
       ('keep (plist-get (ai-chat-diff--require-state) :original))))))

(defun ai-chat-diff-finish ()
  "Finish the review with the decisions made so far.
Undecided changes are left out.  A result equal to the original is the
same as rejecting everything."
  (interactive)
  (ai-chat-diff-end 'finish))

(defun ai-chat-diff-quit ()
  "Reject the whole change."
  (interactive)
  (ai-chat-diff-end 'keep))

(defun ai-chat-diff--refuse-save ()
  "Save nothing while the review is not finished, and say so.
For `write-contents-functions' of a review whose result someone else
writes; commands that save many buffers go on."
  (ai-chat-diff--message ai-chat-diff-save-refused-message (buffer-name))
  t)

(defun ai-chat-diff--abandon ()
  "End the review when its buffer is killed.
Whoever waits for the review then gets an answer."
  (when-let* ((review ai-chat-diff--state))
    (setq ai-chat-diff--state nil)
    (if-let* ((on-abandon (plist-get review :on-abandon)))
        (funcall on-abandon)
      (when-let* ((on-reject (plist-get review :on-reject)))
        (funcall on-reject)))))

(defun ai-chat-diff--revert (ignore-auto noconfirm)
  "Revert this buffer, under review, as `revert-buffer' does.
A file that is gone (the change deletes it) reads as empty, so the
review starts again rather than failing.  IGNORE-AUTO and NOCONFIRM
are as for `revert-buffer-function'."
  (let ((revert (plist-get (ai-chat-diff--require-state) :revert-function)))
    (cond ((file-exists-p buffer-file-name) (funcall revert ignore-auto noconfirm))
          ((or noconfirm (yes-or-no-p (format ai-chat-diff-revert-question buffer-file-name)))
           (run-hooks 'before-revert-hook)
           (ai-chat-diff--set-text "")
           (set-buffer-modified-p nil)
           (run-hooks 'after-revert-hook)))))

(defun ai-chat-diff--before-revert ()
  "Take the review out before `revert-buffer' rereads the file."
  (when ai-chat-diff--state
    (setq ai-chat-diff--reverted (ai-chat-diff--tear-down))))

(defun ai-chat-diff--after-revert ()
  "Start the review again after `revert-buffer', from the text read."
  (when-let* ((review ai-chat-diff--reverted))
    (setq ai-chat-diff--reverted nil)
    (remove-hook 'after-revert-hook #'ai-chat-diff--after-revert t)
    (if-let* ((on-revert (plist-get review :on-revert)))
        (funcall on-revert)
      (ai-chat-diff-review (plist-get review :file) (plist-get review :proposed)
                           :title (plist-get review :title)
                           :restore (plist-get review :restore)
                           :on-accept (plist-get review :on-accept)
                           :on-reject (plist-get review :on-reject)
                           :on-abandon (plist-get review :on-abandon)
                           :can-end (plist-get review :can-end)))))

;;;; Finding units

(defun ai-chat-diff--units-between (beg end &optional undecided-only)
  "Units that touch the text from BEG to END, or sit at BEG with no text.
Only undecided ones when UNDECIDED-ONLY."
  (seq-filter (lambda (overlay)
                (let ((start (overlay-start overlay))
                      (stop (overlay-end overlay)))
                  (if (= start stop)
                      (and (<= beg start) (or (< start end) (= start beg)))
                    (and (< start (max end (1+ beg))) (> stop beg)))))
              (ai-chat-diff--units undecided-only)))

(defun ai-chat-diff--line-bounds ()
  "Start and end of the current line, as a cons, with its newline."
  (cons (line-beginning-position) (min (point-max) (1+ (line-end-position)))))

(defun ai-chat-diff--hunk-of-point ()
  "The hunk of the unit at point, decided or not, or nil."
  (pcase-let ((`(,beg . ,end) (ai-chat-diff--line-bounds)))
    (when-let* ((overlay (car (ai-chat-diff--units-between beg end))))
      (overlay-get overlay 'ai-chat-diff-hunk))))

(defun ai-chat-diff--target-units (line-only &optional all)
  "Return the units a command is applied to, undecided ones only unless ALL.
Those of the region when it is active, the unit at point when
LINE-ONLY, else the hunk at point.  When every one of them is decided
already, all of them: deciding again changes the decision."
  (or (and (not all) (ai-chat-diff--target-units-1 line-only t))
      (ai-chat-diff--target-units-1 line-only nil)
      (user-error "%s" (if (use-region-p)
                           ai-chat-diff-nothing-in-region-message
                         ai-chat-diff-no-change-message))))

(defun ai-chat-diff--target-units-1 (line-only undecided-only)
  "Return the units of `ai-chat-diff--target-units' for LINE-ONLY.
UNDECIDED-ONLY says whether decided units are left out."
  (cond ((use-region-p)
         (ai-chat-diff--units-between
          (save-excursion (goto-char (region-beginning)) (line-beginning-position))
          (region-end) undecided-only))
        (line-only
         (pcase-let ((`(,beg . ,end) (ai-chat-diff--line-bounds)))
           (ai-chat-diff--units-between beg end undecided-only)))
        (t
         (when-let* ((hunk (ai-chat-diff--hunk-of-point)))
           (seq-filter (lambda (overlay) (eql (overlay-get overlay 'ai-chat-diff-hunk) hunk))
                       (ai-chat-diff--units undecided-only))))))

;;;; Moving

(defun ai-chat-diff--goto-change (direction)
  "Move to the next (DIRECTION 1) or previous (-1) undecided unit.
Return non-nil when there is one."
  (let* ((units (ai-chat-diff--units t))
         (here (line-beginning-position))
         (target (if (> direction 0)
                     (seq-find (lambda (o) (>= (overlay-start o) here)) units)
                   (car (last (seq-filter (lambda (o) (< (overlay-start o) here)) units))))))
    (when target
      (goto-char (overlay-start target)))))

(defun ai-chat-diff--goto-hunk (direction)
  "Move to the next (DIRECTION 1) or previous (-1) undecided hunk.
Point goes to its first undecided unit.  Return non-nil when there is one."
  (let* ((hunk (ai-chat-diff--hunk-of-point))
         (others (seq-remove (lambda (o) (eql (overlay-get o 'ai-chat-diff-hunk) hunk))
                             (ai-chat-diff--units t)))
         (here (point))
         (target (if (> direction 0)
                     (seq-find (lambda (o) (> (overlay-start o) here)) others)
                   (when-let* ((previous (car (last (seq-filter
                                                     (lambda (o) (< (overlay-start o) here))
                                                     others)))))
                     (seq-find (lambda (o) (eql (overlay-get o 'ai-chat-diff-hunk)
                                                (overlay-get previous 'ai-chat-diff-hunk)))
                               others)))))
    (when target
      (goto-char (overlay-start target)))))

(defun ai-chat-diff-next-hunk ()
  "Move to the next undecided hunk, in the next file under review after the last."
  (interactive)
  (unless (ai-chat-diff--goto-hunk 1)
    (unless (ai-chat-diff-show-next-review)
      (message "%s" ai-chat-diff-no-more-message))))

(defun ai-chat-diff-previous-hunk ()
  "Move to the previous undecided hunk."
  (interactive)
  (unless (ai-chat-diff--goto-hunk -1)
    (message "%s" ai-chat-diff-none-before-message)))

(defun ai-chat-diff-review-p (&optional buffer)
  "Non-nil when a review is going on in BUFFER (default: the current buffer)."
  (and (buffer-local-value 'ai-chat-diff--state (or buffer (current-buffer))) t))

(defun ai-chat-diff-undecided-p (&optional buffer)
  "Non-nil when the review in BUFFER (default: this one) has undecided units."
  (with-current-buffer (or buffer (current-buffer))
    (and ai-chat-diff--state (ai-chat-diff--units t) t)))

(defun ai-chat-diff-title (&optional buffer)
  "Title of the review in BUFFER (default: this one), or nil."
  (plist-get (buffer-local-value 'ai-chat-diff--state (or buffer (current-buffer))) :title))

(defun ai-chat-diff--count-hunks (units)
  "How many hunks UNITS belong to."
  (length (seq-uniq (mapcar (lambda (overlay) (overlay-get overlay 'ai-chat-diff-hunk)) units))))

(defun ai-chat-diff-hunk-counts (&optional buffer)
  "Return (UNDECIDED . ALL), how many hunks the review in BUFFER has.
BUFFER is the current buffer by default.  A hunk is undecided while
one of its units is."
  (with-current-buffer (or buffer (current-buffer))
    (ai-chat-diff--require-state)
    (cons (ai-chat-diff--count-hunks (ai-chat-diff--units t))
          (ai-chat-diff--count-hunks (ai-chat-diff--units)))))

(defun ai-chat-diff-goto-first-change (&optional buffer)
  "Move point in BUFFER (default: this one) to its first undecided unit.
Return non-nil when there is one."
  (with-current-buffer (or buffer (current-buffer))
    (goto-char (point-min))
    (ai-chat-diff--goto-change 1)))

(defun ai-chat-diff-review-buffers ()
  "Buffers with a review going on, those with undecided units first."
  (let ((buffers (seq-filter #'ai-chat-diff-review-p (buffer-list))))
    (append (seq-filter #'ai-chat-diff-undecided-p buffers)
            (seq-remove #'ai-chat-diff-undecided-p buffers))))

(defun ai-chat-diff-show-next-review ()
  "Show another buffer under review at its first undecided unit; select it.
Buffers with undecided units come first; one without is shown to be
finished.  Return the buffer, or nil when there is none."
  (when-let* ((buffer (car (remq (current-buffer) (ai-chat-diff-review-buffers)))))
    (ai-chat-diff-goto-first-change buffer)
    (when-let* ((window (ai-chat-diff-display buffer t t)))
      (set-window-point window (with-current-buffer buffer (point))))
    ;; A review with nothing left to decide waits only to be finished.
    (if (ai-chat-diff-undecided-p buffer)
        (message "%s: %s" (plist-get (buffer-local-value 'ai-chat-diff--state buffer) :title)
                 (buffer-name buffer))
      (with-current-buffer buffer
        (ai-chat-diff--message ai-chat-diff-all-decided-here-message)))
    buffer))

(defun ai-chat-diff-goto-next-change ()
  "Move to the next change that waits for a decision, or say there is none.
That is the next undecided hunk after point, else the first undecided
unit of the next file under review, else the first undecided unit here.
When nothing is left to decide, a review that waits to be finished is
shown, this one first."
  (cond ((and (ai-chat-diff-review-p) (ai-chat-diff--goto-hunk 1)))
        ((seq-some #'ai-chat-diff-undecided-p (remq (current-buffer) (ai-chat-diff-review-buffers)))
         (ai-chat-diff-show-next-review))
        ;; No other file waits: back to the first undecided change here.
        ((ai-chat-diff-undecided-p)
         (ai-chat-diff-goto-first-change))
        ((ai-chat-diff-review-p)
         (ai-chat-diff--message ai-chat-diff-all-decided-here-message))
        ((ai-chat-diff-show-next-review))
        (t (message "%s" ai-chat-diff-nothing-waits-message))))

;;;; Deciding

(defun ai-chat-diff--decide-all (units state)
  "Give every one of UNITS the STATE, then move to the next undecided unit."
  (ai-chat-diff--require-state)
  (let ((ai-chat-diff--deciding-many t))
    (dolist (overlay units)
      (ai-chat-diff--decide overlay state)))
  (ai-chat-diff--sync-modified)
  (if (ai-chat-diff--units t)
      (when state (ai-chat-diff--goto-change 1))
    (ai-chat-diff--message ai-chat-diff-all-decided-message)))

(defun ai-chat-diff-accept (&optional line-only)
  "Take the change of the hunk at point.
With an active region, of the lines in it; with LINE-ONLY
\(\\[universal-argument]), of the unit at point."
  (interactive "P")
  (let ((units (ai-chat-diff--target-units line-only)))
    (deactivate-mark)
    (ai-chat-diff--decide-all units 'take)))

(defun ai-chat-diff-keep (&optional line-only)
  "Keep the original of the hunk at point instead of the change.
With an active region, of the lines in it; with LINE-ONLY
\(\\[universal-argument]), of the unit at point."
  (interactive "P")
  (let ((units (ai-chat-diff--target-units line-only)))
    (deactivate-mark)
    (ai-chat-diff--decide-all units 'keep)))

(defun ai-chat-diff-undecide (&optional line-only)
  "Take back the decisions of the hunk at point, showing its change again.
With an active region, of the lines in it; with LINE-ONLY
\(\\[universal-argument]), of the unit at point."
  (interactive "P")
  (let ((units (ai-chat-diff--target-units line-only t)))
    (deactivate-mark)
    (ai-chat-diff--decide-all units nil)))

;;;; The result

(defun ai-chat-diff--final-text (&optional undecided)
  "Return the text as decided so far.
Undecided units hold their original text, or their proposed one when
UNDECIDED is `take'."
  (save-restriction
    (widen)
    (let ((position (point-min)) parts)
      (dolist (overlay (ai-chat-diff--units))
        (let ((start (overlay-start overlay)))
          (when (< position start)
            (push (buffer-substring-no-properties position start) parts))
          (push (if (and (null (overlay-get overlay 'ai-chat-diff-state)) (not (eq undecided 'take)))
                    (overlay-get overlay 'ai-chat-diff-old)
                  (buffer-substring-no-properties start (overlay-end overlay)))
                parts)
          (setq position (max position (overlay-end overlay)))))
      (push (buffer-substring-no-properties position (point-max)) parts)
      (apply #'concat (nreverse parts)))))

(provide 'ai-chat-diff)
;;; ai-chat-diff.el ends here
