(require 'web-mode)

;; 1 行がとても長いファイル（圧縮された css など）は、web-mode を通さずに so-long-mode で開く
;; （web-mode は開くときに全体を色付けするので、20,000 文字の 1 行の css で 6 秒止まる）
(defun my/web-mode-maybe ()
  "web-mode で開く。1 行がとても長いファイルなら so-long-mode で開く。"
  (my/so-long-or #'web-mode))

(defconst my/web-mode-file-patterns
  '("\\.phtml$" "\\.tpl\\.php$" "\\.jsp$" "\\.as[cp]x$" "\\.erb$" "\\.html?$" "\\.css?$" "\\.php?$" "\\.xml?$")
  "web-mode で開くファイル名。")
(dolist (pattern my/web-mode-file-patterns)
  (add-to-list 'auto-mode-alist (cons pattern #'my/web-mode-maybe)))

;; JSON は web-mode だと開くときにファイル全体に色を付けて遅い（46MB で 17 秒、改行のない JSON は固まる）。
;; Emacs 標準の js-json-mode にする（インデント幅は js-mode.el の js-indent-level）
(add-to-list 'auto-mode-alist '("\\.json\\'" . js-json-mode))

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
