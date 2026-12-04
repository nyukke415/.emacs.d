(require 'highlight-parentheses)
(global-highlight-parentheses-mode t)


(set-face-attribute 'hl-paren-face nil
                    ;; :inverse-video t
                    :underline t
                    )

;; list の長さによってハイライトされる括弧の深さが決まる
(setq hl-paren-colors '(nil))       ; '("#86dc2f")
;; (setq hl-paren-background-colors '())
