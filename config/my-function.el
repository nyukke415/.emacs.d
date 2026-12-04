(require 'subr-x)

(defun my-eshell-backward-delete-line()
  (interactive)
  (set-mark-command nil)
  (delete-region (point) (progn (eshell-bol) (point)))
  )

(defun my-delete-line()
  (interactive)
  (let ((before-num (point-max)))
    (set-mark-command nil)
    (delete-region (point) (progn (move-end-of-line 1) (point)))
    (if (eq (point-max) before-num)
        (delete-char 1))))

(defun my-backward-delete-line (&optional $position)
  (interactive)
  (set-mark-command nil)
  (or $position (setq $position (point)))
  (delete-region (point) (progn (move-beginning-of-line 1) (point)))
  (if (eq (progn (back-to-indentation) (point)) $position)
      (backward-delete-char-untabify 1)))

(defun my-goto-line-beginning-or-indent (&optional $position)
  (interactive)
  (or $position (setq $position (point)))
  (let (($starting-position (progn (back-to-indentation) (point))))
    (if (eq $starting-position $position)
        (move-beginning-of-line 1))))

(defun my-kill-line ()
  (interactive)
  (if (region-active-p)
      (kill-region (region-beginning) (region-end))
    (kill-line)))

(defun my-move-center-of-line()
  (interactive)
  (if (region-active-p)
      (goto-char (+ (region-beginning) (/ (- (region-end) (region-beginning)) 2)))
    (goto-char (/ (+ ((lambda () (back-to-indentation) (point))) (point-at-eol)) 2))
    ))

(defun aiueo()
  (interactive)
  (insert "あいうえおかきくけこさしすせそたちつてとなにぬねの
はひふへほまみもめもやゆよらりるれろわをん"
          ))

(defun alphabet()
  (interactive)
  (insert "abcdefghijklmnopqrstuvwxyz"))

(defun Alphabet()
  (interactive)
  (insert "ABCDEFGHIJKLMNOPQRSTUVWXYZ"))

(defun cls-buffer()
  (interactive)
  (delete-region (point-min)
                 (save-excursion
                   (goto-char (point-max))
                   (forward-line 0)
                   (point))))

(defun my-backward-kill-word()
  (interactive)
  (set-mark-command nil)
  (delete-region (point) (progn (backward-word) (point)))
  )

;; eval-and-replace.
(defun eval-and-replace ()
  "Replace the preceding sexp with its value."
  (interactive)
  (backward-kill-sexp)
  (condition-case nil
      (prin1 (eval (read (current-kill 0)))
             (current-buffer))
    (error (message "Invalid expression")
           (insert (current-kill 0)))))


;; bracket selected-region using bracket-list
(defvar bracket-list '(("(". ")") ("{". "}") ("[". "]") ("<". ">")
                       ("'". "'") ("\"". "\"")))
(defun close-selected-region(arg)
  (interactive "p")
  (let ((pair (assoc (char-to-string last-command-event) bracket-list)))
    (if (and (region-active-p) pair)
        (let ((start (region-beginning))
              (end (+ (region-end) (* arg (length (car pair))))))
          (goto-char start)
          (dotimes (_ arg) (insert (car pair)))
          (goto-char end)
          (dotimes (_ arg) (insert (cdr pair))))
      (self-insert-command arg))))

;; This function set frame parameter 'alpha'
(defun set-alpha (alpha-num)
  (interactive "p")
  (if (eq alpha-num 1)
      (if (eq (car (frame-parameter nil 'alpha)) 100)
          (setq alpha-num 10)
        (setq alpha-num 100)
        )
    )
  ;; set variable
  (set-frame-parameter nil 'alpha (cons alpha-num alpha-num))
  )

;; my-yank
(defun my-yank (yank-num)
  (interactive "p")
  (while (< 0 yank-num)
    (yank)
    (setq yank-num (- yank-num 1)))
  )

;; insert-last-updated
(defun insert-timestamp()
  (interactive)
  (beginning-of-buffer)
  (open-line 1)
  (insert (concat comment-start "last updated:<>" comment-end))
  (backward-char (length comment-end))
  )

;; タイムスタンプを変更せずにセーブのみを行う
(defun save-buffer-without-timestamp()
  (interactive)
  (let ((before-save-hook (remove 'time-stamp-with-locale-c before-save-hook)))
    (save-buffer)))
