;; Python: eglot + pyright ################
;; pyright は npm で入れる（npm config set prefix ~/.local; npm install -g pyright）
;; eglot は最初に Python のファイルを開いたときに読み込む（eglot-ensure で読み込まれる。起動時に読むと 0.05 秒）
(with-eval-after-load 'eglot
  (add-to-list 'eglot-server-programs
               '((python-mode python-ts-mode) . ("pyright-langserver" "--stdio"))))

(defun my/eglot-ensure-maybe ()
  "大きいファイルでなければ eglot を使う（ファイル全体を pyright に送って解析させるため）。"
  (unless (my/large-buffer-p "eglot")
    (eglot-ensure)))
(add-hook 'python-base-mode-hook #'my/eglot-ensure-maybe)

;; eglot は、同じプロジェクトで動いているサーバーがあると、開いたバッファを自動でつなぐ
;; （大きいファイルを先に開いても、あとで小さいファイルでサーバーが起動するとつながる）。
;; 大きいファイルはつながないようにする。自分で M-x eglot や eglot-ensure を呼んだバッファはつなぐ
(defvar-local my/eglot-allow-large nil "大きいファイルでも eglot をつなぐなら t。")
(defun my/eglot-allow-large (&rest _) (setq my/eglot-allow-large t))
(advice-add 'eglot :before #'my/eglot-allow-large)        ; 読み込む前でも付けられる（autoload）
(advice-add 'eglot-ensure :before #'my/eglot-allow-large)
(defun my/eglot-skip-large-p (&rest _)
  (and (my/large-buffer-p) (not my/eglot-allow-large)))
(with-eval-after-load 'eglot              ; 中の関数なので、読み込んでから付ける
  (advice-add 'eglot--maybe-activate-editing-mode :before-until #'my/eglot-skip-large-p))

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
