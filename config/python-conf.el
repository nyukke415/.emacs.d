;; Python: eglot + pyright ################
;; pyright は npm で入れる（npm config set prefix ~/.local; npm install -g pyright）
;; eglot は最初に Python のファイルを開いたときに読み込む（eglot-ensure で読み込まれる。起動時に読むと 0.05 秒）
(with-eval-after-load 'eglot
  (add-to-list 'eglot-server-programs
               '((python-mode python-ts-mode) . ("pyright-langserver" "--stdio"))))

;; 自動で起動する。広いフォルダでも固まらないようにする仕組みは eglot-conf.el
;; python-mode と python-ts-mode のどちらも python-base-mode から作られているので、このフック一つで両方に効く
(add-to-list 'my/eglot-source-patterns '(python-base-mode . "*.py"))
(add-hook 'python-base-mode-hook #'my/eglot-ensure-maybe)

(defun my/pyright-single-file-configuration (dirs)
  "広いフォルダで開いたファイルのフォルダ DIRS を、pyright が import を探す場所に足す。"
  `(:python (:analysis (:extraPaths ,(vconcat (mapcar #'expand-file-name dirs))))))
(add-to-list 'my/eglot-single-file-configurations
             '(python-base-mode . my/pyright-single-file-configuration))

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
