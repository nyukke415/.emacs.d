;;; ai-chat-review-list.el --- List the changes that wait for review -*- lexical-binding: t; -*-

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

;; `ai-chat-review-list' shows every file whose change waits for review,
;; with the agent that made it and how many of its hunks are still
;; undecided.  From the list a file's review is visited, or ended as a
;; whole: finished as decided, with every change taken, or with every
;; change rejected.  The same three ways end all the reviews at once,
;; also from outside the list (`ai-chat-review-list-finish-all' and the
;; like).
;;
;;   RET        visit the review of the file
;;   c / a / k  finish it / take all of it / reject all of it
;;   C / A / K  the same for every file in the list
;;   g          bring the list up to date

;;; Code:

(require 'seq)
(require 'tabulated-list)
(require 'ai-chat-diff)
(require 'ai-chat-hook)

(defgroup ai-chat-review-list nil
  "List the changes that wait for review."
  :group 'ai-chat
  :prefix "ai-chat-review-list-")

;;;; Options

(defcustom ai-chat-review-list-buffer-name "*ai-chat reviews*"
  "Name of the buffer listing the changes that wait for review."
  :type 'string
  :group 'ai-chat-review-list)

(defcustom ai-chat-review-list-columns
  '(("Agent" 16) ("Hunks" 7) ("File" 0))
  "Headings and widths of the columns: the agent, the hunks and the file.
A width of 0 lets the column take what is left."
  :type '(list (list string natnum) (list string natnum) (list string natnum))
  :group 'ai-chat-review-list)

(defcustom ai-chat-review-list-hunks-format "%d/%d"
  "How the hunks of a change are counted: the undecided ones, then all."
  :type 'string
  :group 'ai-chat-review-list)

(defcustom ai-chat-review-list-ways
  '((finish "Finish" "finished")
    (take "Take every change in" "taken whole")
    (keep "Reject every change in" "rejected whole"))
  "Names of the ways to end a review, as `ai-chat-diff-end' takes them.
Each is (WAY ASKED DONE): ASKED goes into the question before the
reviews end, DONE into the message after.  `finish' ends a review as
decided, leaving undecided changes out; `take' takes undecided changes
too; `keep' rejects the whole change."
  :type '(alist :key-type symbol :value-type (list string string))
  :group 'ai-chat-review-list)

;;;; Messages

(defcustom ai-chat-review-list-all-question "%s every file under review (%d)? "
  "Question before every review ends; %s is the way, %d how many files."
  :type 'string
  :group 'ai-chat-review-list)

(defcustom ai-chat-review-list-done-message "Reviews %s: %d of %d"
  "Message once every review was ended.
%s is the way, the first %d how many reviews ended, the second how many
there were."
  :type 'string
  :group 'ai-chat-review-list)

(defcustom ai-chat-review-list-left-message "; still under review: %s"
  "Added to `ai-chat-review-list-done-message' for files that did not end.
%s is the files with why, as `ai-chat-review-list-left-format' gives each."
  :type 'string
  :group 'ai-chat-review-list)

(defcustom ai-chat-review-list-left-format "%s (%s)"
  "How a file that did not end is told: the file, then why."
  :type 'string
  :group 'ai-chat-review-list)

(defcustom ai-chat-review-list-nothing-message "No changes wait for review"
  "Message when no change waits for review."
  :type 'string
  :group 'ai-chat-review-list)

(defcustom ai-chat-review-list-no-file-message "No file on this line"
  "Message when a command of the list finds no file at point."
  :type 'string
  :group 'ai-chat-review-list)

(defcustom ai-chat-review-list-cannot-show-message
  "The change to %s cannot be shown for review now"
  "Message when the review of a file cannot be shown; %s is the file."
  :type 'string
  :group 'ai-chat-review-list)

;;;; The files

(defun ai-chat-review-list-files ()
  "Files whose change is under review or waits for one, in order."
  (sort (seq-uniq (append (delq nil (mapcar (lambda (buffer) (buffer-local-value 'buffer-file-name buffer))
                                            (ai-chat-diff-review-buffers)))
                          (ai-chat-hook-pending-files)))
        #'string<))

(defun ai-chat-review-list--shown-buffer (file)
  "The buffer showing a review of FILE, or nil."
  (when-let* ((buffer (find-buffer-visiting file)))
    (and (ai-chat-diff-review-p buffer) buffer)))

(defun ai-chat-review-list--review-buffer (file)
  "The buffer of the review of FILE, started if it only waits.
Signal a user error when it cannot be shown now."
  (or (ai-chat-review-list--shown-buffer file)
      (ai-chat-hook-open-review file)
      (user-error ai-chat-review-list-cannot-show-message (file-name-nondirectory file))))

(defun ai-chat-review-list--entry (file)
  "The line of the list for FILE, as `tabulated-list-entries' takes it."
  (let* ((buffer (ai-chat-review-list--shown-buffer file))
         (counts (if buffer
                     (ai-chat-diff-hunk-counts buffer)
                   (let ((hunks (ai-chat-hook-waiting-hunks file))) (cons hunks hunks))))
         (title (if buffer (ai-chat-diff-title buffer) (ai-chat-hook-waiting-title file))))
    (list file (vector (or title "")
                       (format ai-chat-review-list-hunks-format (car counts) (cdr counts))
                       (abbreviate-file-name file)))))

;;;; Ending reviews

(defun ai-chat-review-list--way (how &optional done)
  "The name of HOW, a way to end a review, as asked or, when DONE, as done."
  (funcall (if done #'cadr #'car) (alist-get how ai-chat-review-list-ways)))

(defun ai-chat-review-list-end (how file)
  "End the review of FILE in the way HOW, as `ai-chat-diff-end' takes it.
Signal a user error when it cannot end now."
  (ai-chat-diff-end how (ai-chat-review-list--review-buffer file)))

(defun ai-chat-review-list--try-end (how file)
  "End the review of FILE in the way HOW; return why it did not, or nil."
  (condition-case err
      (progn (ai-chat-review-list-end how file) nil)
    (user-error (error-message-string err))))

(defun ai-chat-review-list--report (how count left)
  "Tell that COUNT reviews were ended in the way HOW, and why LEFT were not.
LEFT is a list of (FILE . WHY)."
  (message "%s%s"
           (format ai-chat-review-list-done-message (ai-chat-review-list--way how t)
                   (- count (length left)) count)
           (if left
               (format ai-chat-review-list-left-message
                       (mapconcat (pcase-lambda (`(,file . ,why))
                                    (format ai-chat-review-list-left-format
                                            (file-name-nondirectory file) why))
                                  left ", "))
             "")))

(defun ai-chat-review-list-end-all (how)
  "End every review in the way HOW, as `ai-chat-diff-end' takes it, once asked.
A review that cannot end now stays, and the message says why."
  (let ((files (ai-chat-review-list-files)))
    (unless files
      (user-error "%s" ai-chat-review-list-nothing-message))
    (when (yes-or-no-p (format ai-chat-review-list-all-question
                               (ai-chat-review-list--way how) (length files)))
      (let ((left (delq nil (mapcar (lambda (file)
                                      (when-let* ((why (ai-chat-review-list--try-end how file)))
                                        (cons file why)))
                                    files))))
        (ai-chat-review-list--refresh-buffer)
        (ai-chat-review-list--report how (length files) left)))))

;;;###autoload
(defun ai-chat-review-list-finish-all ()
  "Finish every review as decided, leaving undecided hunks out."
  (interactive)
  (ai-chat-review-list-end-all 'finish))

;;;###autoload
(defun ai-chat-review-list-take-all ()
  "Take every change under review, undecided ones too, and finish."
  (interactive)
  (ai-chat-review-list-end-all 'take))

;;;###autoload
(defun ai-chat-review-list-keep-all ()
  "Reject every change under review."
  (interactive)
  (ai-chat-review-list-end-all 'keep))

;;;; The list

(defvar-keymap ai-chat-review-list-mode-map
  :doc "Keymap of `ai-chat-review-list-mode'."
  :parent tabulated-list-mode-map
  "RET" #'ai-chat-review-list-visit
  "c" #'ai-chat-review-list-finish
  "a" #'ai-chat-review-list-take
  "k" #'ai-chat-review-list-keep
  "C" #'ai-chat-review-list-finish-all
  "A" #'ai-chat-review-list-take-all
  "K" #'ai-chat-review-list-keep-all)

(define-derived-mode ai-chat-review-list-mode tabulated-list-mode "AI Reviews"
  "Major mode listing the changes of AI agents that wait for review.
\\{ai-chat-review-list-mode-map}"
  (setq tabulated-list-format
        (apply #'vector (mapcar (pcase-lambda (`(,name ,width)) (list name width t))
                                ai-chat-review-list-columns)))
  (setq tabulated-list-padding 2)
  (setq tabulated-list-sort-key (cons (car (car (last ai-chat-review-list-columns))) nil))
  (add-hook 'tabulated-list-revert-hook #'ai-chat-review-list--fill nil t)
  (tabulated-list-init-header))

(defun ai-chat-review-list--fill ()
  "Put the files that wait for review in the list."
  (setq tabulated-list-entries (mapcar #'ai-chat-review-list--entry (ai-chat-review-list-files))))

(defun ai-chat-review-list--refresh-buffer ()
  "Bring the list up to date, if it is there."
  (when-let* ((buffer (get-buffer ai-chat-review-list-buffer-name)))
    (with-current-buffer buffer
      (ai-chat-review-list--fill)
      (tabulated-list-print t))))

;;;###autoload
(defun ai-chat-review-list ()
  "List the files with a change that waits for review."
  (interactive)
  (let ((buffer (get-buffer-create ai-chat-review-list-buffer-name)))
    (with-current-buffer buffer
      (unless (derived-mode-p 'ai-chat-review-list-mode)
        (ai-chat-review-list-mode))
      (ai-chat-review-list--fill)
      (tabulated-list-print t))
    (pop-to-buffer buffer)
    (unless (ai-chat-review-list-files)
      (message "%s" ai-chat-review-list-nothing-message))))

(defun ai-chat-review-list--file ()
  "The file on the current line of the list."
  (or (tabulated-list-get-id) (user-error "%s" ai-chat-review-list-no-file-message)))

(defun ai-chat-review-list-visit ()
  "Show the review of the file on this line, at its first undecided change."
  (interactive)
  (let ((buffer (ai-chat-review-list--review-buffer (ai-chat-review-list--file))))
    (pop-to-buffer buffer)
    (ai-chat-diff-goto-first-change)))

(defun ai-chat-review-list--end-here (how)
  "End the review of the file on this line in the way HOW."
  (ai-chat-review-list-end how (ai-chat-review-list--file))
  (ai-chat-review-list--refresh-buffer))

(defun ai-chat-review-list-finish ()
  "Finish the review of the file on this line as decided.
Undecided changes are left out."
  (interactive)
  (ai-chat-review-list--end-here 'finish))

(defun ai-chat-review-list-take ()
  "Take every change of the file on this line, undecided ones too, and finish."
  (interactive)
  (ai-chat-review-list--end-here 'take))

(defun ai-chat-review-list-keep ()
  "Reject every change of the file on this line."
  (interactive)
  (ai-chat-review-list--end-here 'keep))

(provide 'ai-chat-review-list)
;;; ai-chat-review-list.el ends here
