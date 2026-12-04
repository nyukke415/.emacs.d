;; eshell
(setopt shell-pop-shell-type '("eshell" "*eshell*" (lambda () (eshell shell-pop-term-shell))))
(setopt shell-pop-window-height 35)
(setopt shell-pop-window-position "bottom")

;; key-binding ################
(global-set-key (kbd "<f2>") 'shell-pop)
