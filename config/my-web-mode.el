(require 'web-mode)

(add-to-list 'auto-mode-alist '("\\.phtml$"     . web-mode))
(add-to-list 'auto-mode-alist '("\\.tpl\\.php$" . web-mode))
(add-to-list 'auto-mode-alist '("\\.jsp$"       . web-mode))
(add-to-list 'auto-mode-alist '("\\.as[cp]x$"   . web-mode))
(add-to-list 'auto-mode-alist '("\\.erb$"       . web-mode))
(add-to-list 'auto-mode-alist '("\\.html?$"     . web-mode))
(add-to-list 'auto-mode-alist '("\\.css?$"      . web-mode))
(add-to-list 'auto-mode-alist '("\\.php?$"      . web-mode))
;; JSON は web-mode だと開くときにファイル全体に色を付けて遅い（46MB で 17 秒、改行のない JSON は固まる）。
;; Emacs 標準の js-json-mode にする（インデント幅は js-mode.el の js-indent-level）
(add-to-list 'auto-mode-alist '("\\.json\\'" . js-json-mode))
(add-to-list 'auto-mode-alist '("\\.xml?$"      . web-mode))

;; indent
(setq web-mode-markup-indent-offset 2)
(setq web-mode-css-indent-offset 2)
(setq web-mode-code-indent-offset 2)

(setq web-mode-attr-indent-offset nil)
(setq web-mode-sql-indent-offset 2)
(setq indent-tabs-mode nil)
(setq tab-width 2)


;; auto-complete
(setq web-mode-enable-auto-quoting nil)
;; (setq web-mode-enable-auto-closing nil)

;; highlight
(setq web-mode-enable-current-element-highlight t)
;; (setq web-mode-enable-current-column-highlight t)

;; keybinding
(define-key web-mode-map (kbd "C-m") 'newline-and-indent)
(define-key web-mode-map (kbd "C-c C-r") 'phi-replace-query)
(define-key web-mode-map (kbd "C-;") 'web-mode-comment-or-uncomment)


;; style ################
(set-face-attribute 'web-mode-html-attr-value-face nil
                    :foreground nil
                    :inherit 'font-lock-string-face)
(set-face-attribute 'web-mode-current-element-highlight-face nil
                    ;; :background "#4f97d7"
                    ;; :foreground "#292b2e"
                    ;; :inherit 'default
                    :inherit nil
                    :underline t
                    :background nil
                    :foreground "#4f97d7"
                    )
(set-face-attribute 'web-mode-doctype-face nil
                    :foreground "#00ffff"
                    )
