(require 'highlight-parentheses)
(global-highlight-parentheses-mode t)


(set-face-attribute 'highlight-parentheses-highlight nil
                    ;; :inverse-video t
                    :underline t
                    )

;; list の長さによってハイライトされる括弧の深さが決まる
(setq highlight-parentheses-colors '(nil))       ; '("#86dc2f")
;; (setq hl-paren-background-colors '())
