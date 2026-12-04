(require 'expand-region)

;; key-binding ################
(global-unset-key (kbd "C-t"))
(smartrep-define-key  global-map "C-t"
  '(("C-p" . 'er/expand-region)
    ("C-n" . 'er/contract-region)))
