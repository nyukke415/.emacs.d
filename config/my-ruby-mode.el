;; ruby-mode.el ################
;; magic comment 抑制
(setq ruby-insert-encoding-magic-comment nil)

(defun rb()
  (interactive)
  (if (eq (my-update-compile-command) nil)
      (setq bname (concat "ruby " (buffer-name)))
    (setq bname compile-command))
  (shell-pop 0)
  (insert bname)
  (eshell-send-input)
  )

;; Prefix a region with sharp thereafter enclose a region with curl
;; (defun my-enclose-a-region-with-sharp-and-curl()
;;   (interactive)
;;   (if (region-active-p)
;;       (progn (kill-region (region-beginning) (region-end))
;;         (insert "#{") (yank) (insert "}"))
;;     (insert "#"))
;;   )

(eval-after-load 'ruby-mode
  '(progn
  (define-key ruby-mode-map (kbd "C-c C-c") 'rb)
  ;; (define-key ruby-mode-map (kbd "#") ' my-enclose-a-region-with-sharp-and-curl)
))
