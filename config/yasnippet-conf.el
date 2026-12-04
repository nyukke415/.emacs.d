(setq yas-snippet-dirs
      (list (locate-user-emacs-file "config/snippet/")))
(yas-global-mode)

;; key-binding ################
(define-key yas-minor-mode-map (kbd "C-c i n") 'yas-new-snippet)
