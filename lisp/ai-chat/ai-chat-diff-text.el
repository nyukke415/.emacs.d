;;; ai-chat-diff-text.el --- Compare and merge texts line by line -*- lexical-binding: t; -*-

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

;; The pure text layer of ai-chat-diff.el: compares two texts line by
;; line with an external `diff', merges two sets of changes to one text,
;; and cuts a change into the units a user decides one by one.  Nothing
;; here touches a buffer.

;;; Code:

(require 'cl-lib)
(require 'subr-x)
(require 'seq)

(defcustom ai-chat-diff-program "diff"
  "Program that compares two files.  It must understand \"-U\" and \"-a\"."
  :type 'string
  :group 'ai-chat-diff)

;;;; Comparing

(defconst ai-chat-diff--no-newline "\0"
  "What marks, for `diff', a last line that lacks its newline.")

(defun ai-chat-diff--diff-input (text)
  "Return TEXT as `diff' should read it.
A last line without a newline gets `ai-chat-diff--no-newline' and one,
so that it differs from the same line with a newline."
  (if (or (string-empty-p text) (string-suffix-p "\n" text))
      text
    (concat text ai-chat-diff--no-newline "\n")))

(defun ai-chat-diff--diff-output (line)
  "LINE as read from `diff', its newline taken away again when it had none."
  (let ((marked (concat ai-chat-diff--no-newline "\n")))
    (if (string-suffix-p marked line)
        (substring line 0 (- (length marked)))
      line)))

(defun ai-chat-diff-split-lines (text)
  "The lines of TEXT, each with its newline (the last one may lack it)."
  (split-string text "^" t))

(defun ai-chat-diff--run-diff (old new &rest args)
  "The output of `ai-chat-diff-program' run on the texts OLD and NEW.
ARGS are options for it, given after \"-a\" (treat files as text).
Both texts are written to temporary files as UTF-8, and the output is
read as UTF-8."
  (let ((old-file (make-temp-file "ai-chat-old"))
        (new-file (make-temp-file "ai-chat-new")))
    (unwind-protect
        (progn
          (let ((coding-system-for-write 'utf-8-unix))
            (with-temp-file old-file (insert old))
            (with-temp-file new-file (insert new)))
          (with-temp-buffer
            (let ((coding-system-for-read 'utf-8-unix)
                  ;; The current directory may be gone.
                  (default-directory temporary-file-directory))
              (apply #'call-process ai-chat-diff-program nil t nil "-a"
                     (append args (list old-file new-file))))
            (buffer-string)))
      (delete-file old-file)
      (delete-file new-file))))

(defun ai-chat-diff-lines (old new)
  "Compare OLD and NEW line by line.
Return a list of (KIND . LINE), KIND being `same', `removed' or `added',
and LINE including its newline.  A last line without a newline differs
from the same text with one."
  ;; Context as long as the files, so the output holds every line.
  (let ((output (ai-chat-diff--run-diff
                 (ai-chat-diff--diff-input old) (ai-chat-diff--diff-input new)
                 (format "-U%d" (1+ (max (length old) (length new)))))))
    (if (string-empty-p output)
        (mapcar (lambda (line) (cons 'same line)) (ai-chat-diff-split-lines old))
      (with-temp-buffer
        (insert output)
        (ai-chat-diff--parse-unified)))))

(defun ai-chat-diff--parse-unified ()
  "Read the unified diff in the current buffer into (KIND . LINE) pairs.
The file names above the first hunk are not lines: a line of text
may look like them (a removed \"-- comment\" shows as \"--- comment\")."
  (goto-char (point-min))
  (when (re-search-forward "^@@" nil 'move)
    (forward-line 1))
  (let (lines)
    (while (not (eobp))
      (let ((kind (pcase (char-after)
                    (?\s 'same) (?- 'removed) (?+ 'added))))
        (when kind
          (push (cons kind (ai-chat-diff--diff-output
                            (buffer-substring-no-properties
                             (1+ (point)) (line-beginning-position 2))))
                lines)))
      (forward-line 1))
    (nreverse lines)))

(defun ai-chat-diff-unified (old new &optional name)
  "Return a unified diff, with two lines of context, from OLD to NEW.
NAME labels both sides."
  (let ((name (or name "file")))
    (ai-chat-diff--run-diff old new "-U2"
                            "--label" (concat "a/" name) "--label" (concat "b/" name))))

;;;; Merging

(defun ai-chat-diff--hunks (old new)
  "Return the differences from OLD to NEW as a list of (START END LINES).
Lines START to END - 1 of OLD (counted from 0) become LINES; a change
with START equal to END inserts LINES before line START."
  (let ((index 0) hunks current)
    (pcase-dolist (`(,kind . ,line) (ai-chat-diff-lines old new))
      (if (eq kind 'same)
          (progn (when current (push current hunks) (setq current nil))
                 (cl-incf index))
        (unless current (setq current (list index index nil)))
        (if (eq kind 'removed)
            (setf (nth 1 current) (cl-incf index))
          (setf (nth 2 current) (append (nth 2 current) (list line))))))
    (when current (push current hunks))
    (nreverse hunks)))

(defun ai-chat-diff--apply-hunks (lines start end hunks)
  "LINES from START to END (exclusive) with HUNKS, all inside them, applied."
  (let ((position start) result)
    (pcase-dolist (`(,beg ,stop ,new) hunks)
      (setq result (append result (seq-subseq lines position beg) new)
            position stop))
    (append result (seq-subseq lines position end))))

(defun ai-chat-diff--overlap-p (hunk start end)
  "Non-nil when HUNK, which begins at START or later, meets lines START to END.
It does when it begins at START too, or before END."
  (let ((beg (car hunk)))
    (or (= beg start) (< beg end))))

(defun ai-chat-diff-merge (base ours theirs)
  "Merge the edits from BASE to OURS and from BASE to THEIRS.
Edits of one side only are both kept.  Where the two sides change the
same lines, or insert at the same place, THEIRS wins."
  (let* ((lines (ai-chat-diff-split-lines base))
         (mine (ai-chat-diff--hunks base ours))
         (yours (ai-chat-diff--hunks base theirs))
         (position 0)
         result)
    (while (or mine yours)
      ;; A group: the first change and every change of either side that
      ;; touches it, directly or through another change of the group.
      (let* ((from-mine (and mine (or (null yours) (<= (car (car mine)) (car (car yours))))))
             (first (if from-mine (pop mine) (pop yours)))
             (start (car first))
             (end (cadr first))
             (group-mine (and from-mine (list first)))
             (group-yours (and (not from-mine) (list first))))
        (let ((more t))
          (while more
            (setq more nil)
            (when (and mine (ai-chat-diff--overlap-p (car mine) start end))
              (let ((hunk (pop mine)))
                (push hunk group-mine)
                (setq end (max end (cadr hunk)) more t)))
            (when (and yours (ai-chat-diff--overlap-p (car yours) start end))
              (let ((hunk (pop yours)))
                (push hunk group-yours)
                (setq end (max end (cadr hunk)) more t)))))
        (setq result (append result
                             (seq-subseq lines position start)
                             (ai-chat-diff--apply-hunks
                              lines start end (reverse (or group-yours group-mine))))
              position end)))
    (apply #'concat (append result (seq-subseq lines position)))))

;;;; Units

(defun ai-chat-diff--pair (removed added at-end)
  "Split a hunk from REMOVED lines to ADDED ones into units.
Return them as (OLD-LINES . NEW-LINES), in order.  The k-th removed line
goes with the k-th added one; added lines left over are a unit each,
removed ones left over one unit.  At the end of both texts (AT-END),
when a last line lacks its newline, everything from the first of the
two last lines on is one unit."
  (let* ((m (length removed))
         (k (length added))
         (tail (and at-end (> m 0) (> k 0)
                    (not (and (string-suffix-p "\n" (car (last removed)))
                              (string-suffix-p "\n" (car (last added)))))
                    (1- (min m k))))
         units)
    (dotimes (i (or tail (min m k)))
      (push (cons (list (nth i removed)) (list (nth i added))) units))
    (if tail
        (push (cons (nthcdr tail removed) (nthcdr tail added)) units)
      (dolist (line (nthcdr m added))
        (push (cons nil (list line)) units))
      (when (> m k)
        (push (cons (nthcdr k removed) nil) units)))
    (nreverse units)))

(defun ai-chat-diff-units-of (lines)
  "The units of the change LINES, as from `ai-chat-diff-lines'.
A list of plists (:hunk N :old TEXT :new TEXT :old-start I :new-start J),
I and J being where the unit starts in the original and the proposal,
counted in characters from 0."
  (let ((hunk 0) (old-position 0) (new-position 0) removed added units)
    (cl-flet ((flush (at-end)
                (when (or removed added)
                  (cl-incf hunk)
                  (pcase-dolist (`(,old-lines . ,new-lines)
                                 (ai-chat-diff--pair (nreverse removed) (nreverse added) at-end))
                    (let ((old (apply #'concat old-lines))
                          (new (apply #'concat new-lines)))
                      (push (list :hunk hunk :old old :new new
                                  :old-start old-position :new-start new-position)
                            units)
                      (cl-incf old-position (length old))
                      (cl-incf new-position (length new))))
                  (setq removed nil added nil))))
      (pcase-dolist (`(,kind . ,line) lines)
        (pcase kind
          ('removed (push line removed))
          ('added (push line added))
          (_ (flush nil)
             (cl-incf old-position (length line))
             (cl-incf new-position (length line)))))
      (flush t))
    (nreverse units)))

(provide 'ai-chat-diff-text)
;;; ai-chat-diff-text.el ends here
