;; 折り返し
(setq org-startup-truncated nil)

;; key
(eval-after-load 'org
  '(progn
     ;; (define-key org-mode-map (kbd "S-<up>") 'windmove-up)
     ;; (define-key org-mode-map (kbd "S-<down>") 'windmove-down)
     ;; (define-key org-mode-map (kbd "S-<right>") 'windmove-right)
     ;; (define-key org-mode-map (kbd "S-<left>") 'windmove-left)
     ;; (define-key org-mode-map (kbd "C-S-<right>") 'tabbar-forward-tab)
     ;; (define-key org-mode-map (kbd "C-S-<left>") 'tabbar-backward-tab)
     (define-key org-mode-map (kbd "C-k") 'my-kill-line)
     (define-key org-mode-map (kbd "C-a") 'my-goto-line-beginning-or-indent)
     (define-key org-mode-map (kbd "C-,") 'beginning-of-buffer)
     (define-key org-mode-map (kbd "M-d") 'my-delete-line)
     (define-key org-mode-map (kbd "M-h") 'my-backward-delete-line)

     (set-face-attribute 'org-level-1 nil
                         :height 1.0
                         )
     (set-face-attribute 'org-level-2 nil
                         :height 1.0
                         )
     (set-face-attribute 'org-level-3 nil
                         :height 1.0
                         )
     ))
