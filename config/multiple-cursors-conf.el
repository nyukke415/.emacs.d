(require 'multiple-cursors)

(defun mc/last-command-check ()
  (memq last-command '(mc/next-logical-line
                       mc/previous-logical-line
                       mc/mark-next-like-this
                       mc/unmark-next-like-this
                       mc/skip-to-next-like-this)))

(defun mc/next-logical-line (&optional arg try-vscroll)
  (interactive "^p\np")
  (if (mc/last-command-check)
      (let ((last-command 'next-line))
        (next-logical-line arg try-vscroll))
    (next-logical-line arg try-vscroll)))

(defun mc/previous-logical-line (&optional arg try-vscroll)

  (if (mc/last-command-check)
      (let ((last-command 'previous-line))
        (previous-logical-line arg try-vscroll))
    (previous-logical-line arg try-vscroll)))

(defadvice mc/mark-next-like-this (around ad-first-mc/mark-next-like-this first activate)
  (if (mc/last-command-check)
      (let ((last-command 'next-line))
        ad-do-it)
    ad-do-it))

(defadvice mc/mark-next-like-this (around ad-last-mc/mark-next-like-this last activate)
  (if (region-active-p)
      ad-do-it
    (if (< arg 0)
        (let ((cursor (car (mc/all-fake-cursors))))
          (if cursor
              (progn
                (goto-char (overlay-get cursor 'point))
                (mc/remove-fake-cursor cursor))
            (error "No cursors to be unmarked"))
          (mc/maybe-multiple-cursors-mode))
      ad-do-it)))

(defadvice mc/skip-to-next-like-this (around ad-mc/skip-to-next-like-this activate)
  (if (region-active-p)
      ad-do-it
    (mc/next-logical-line)))

;; insert specific serial number
(defvar my/mc/insert-numbers-hist nil)
(defvar my/mc/insert-numbers-inc 1)
(defvar my/mc/insert-numbers-pad "%01d")

(defun my/mc/insert-numbers (start inc pad)
  "Insert increasing numbers for each cursor specifically."
  (interactive
   (list (read-number "Start from: " 0)
         (read-number "Increment by: " 1)
         (read-string "Padding (%01d): " nil my/mc/insert-numbers-hist "%01d")))
  (setq mc--insert-numbers-number start)
  (setq my/mc/insert-numbers-inc inc)
  (setq my/mc/insert-numbers-pad pad)
  (mc/for-each-cursor-ordered
   (mc/execute-command-for-fake-cursor
    'my/mc--insert-number-and-increase
    cursor)))

(defun my/mc--insert-number-and-increase ()
  (interactive)
  (insert (format my/mc/insert-numbers-pad mc--insert-numbers-number))
  (setq mc--insert-numbers-number (+ mc--insert-numbers-number my/mc/insert-numbers-inc))
  )

;; key-binding ################
(global-unset-key (kbd "M-t"))
(smartrep-define-key global-map "M-t"
  '(("M-t" . 'mc/mark-next-like-this)
    ("M-n" . 'mc/mark-next-like-this)
    ("M-p" . 'mc/mark-previous-like-this)
    ("M-u" . 'mc/unmark-next-like-this)
    ("M-s" . 'mc/skip-to-next-like-this)
    ("M-*" . 'mc/mark-all-like-this)
    ("M-d" . 'mc/mark-all-like-this-dwim)
    ("M-i" . 'my/mc/insert-numbers)
    ("M-l" . 'recenter-top-bottom)
    ("n" . 'mc/next-logical-line)
    ("p" . 'mc/previous-logical-line)
    ("C-f" . 'forward-char)
    ("C-b" . 'backward-char)
    ("C-v" . 'scroll-up-command)
    ("M-v" . 'scroll-down-command)
    ;; 入力した文字列にマッチするリージョン内の部分をマークする
    ("M-r" . 'mc/mark-all-in-region)
    ;; 入力した正規表現にマッチするリージョン内の部分をマークする
    ("M-c" . 'mc/mark-all-in-region-regexp)))
