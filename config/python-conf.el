;; Python: eglot + pyright ################
;; pyright は npm で入れる（npm config set prefix ~/.local; npm install -g pyright）
(require 'eglot)

(add-to-list 'eglot-server-programs
             '((python-mode python-ts-mode) . ("pyright-langserver" "--stdio")))

(add-hook 'python-base-mode-hook #'eglot-ensure)

;; flymake のエラー間を移動（C-c C-p の run-python は M-x で呼ぶ）
(with-eval-after-load 'python
  (dolist (map (list python-base-mode-map python-mode-map python-ts-mode-map))
    (define-key map (kbd "C-c C-n") #'flymake-goto-next-error)
    (define-key map (kbd "C-c C-p") #'flymake-goto-prev-error)))

;; インデント幅を推測できないファイル（空や短いもの）で出るメッセージを出さない（幅は 4 のまま）
(setq python-indent-guess-indent-offset-verbose nil)

;; TRAMP 先でもリモートのログインシェルの PATH（~/.local/bin など）から pyright を探す
(with-eval-after-load 'tramp
  (add-to-list 'tramp-remote-path 'tramp-own-remote-path))
