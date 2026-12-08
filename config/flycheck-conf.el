;; (add-hook 'python-mode-hook 'flycheck-mode)
(defun my/flycheck-mode-maybe ()
  "大きいファイルでなければ flycheck-mode を有効にする（チェックのたびにファイル全体を外のコマンドに送るため）。"
  (unless (my/large-buffer-p (if (derived-mode-p 'text-mode 'markdown-mode 'yatex-mode) "textlint" "flycheck"))
    (flycheck-mode 1)))
(add-hook 'ruby-mode-hook #'my/flycheck-mode-maybe)
(add-hook 'c-mode-hook #'my/flycheck-mode-maybe)
(add-hook 'c++-mode-hook #'my/flycheck-mode-maybe)

;; flycheck for textlint ################
;; 日本語の文章チェック。textlint とルール集は npm で入れる
;; （npm install -g textlint textlint-rule-preset-japanese textlint-plugin-latex2e
;;   textlint-rule-no-hankaku-kana textlint-rule-no-mixed-zenkaku-and-hankaku-alphabet）。ルールは textlintrc.json
(require 'flycheck)
(defun my/textlint-parse-errors (output checker buffer)
  "textlint の JSON 出力を flycheck のエラーにする（メッセージが複数行でも切れないように）。"
  (let (errors)
    (dolist (file (json-parse-string output :object-type 'alist :array-type 'list))
      (dolist (m (alist-get 'messages file))
        (push (flycheck-error-new-at
               (alist-get 'line m) (alist-get 'column m) 'warning
               (string-trim (alist-get 'message m))
               :id (alist-get 'ruleId m) :checker checker :buffer buffer
               :filename (buffer-file-name buffer))
              errors)))
    (nreverse errors)))

(flycheck-define-checker textlint
  "A linter for prose."
  :command ("textlint" "--format" "json"
            "--config" (eval (expand-file-name "textlintrc.json" user-emacs-directory))
            "--stdin" "--stdin-filename" (eval (or buffer-file-name "a.md")))
  :standard-input t
  :error-parser my/textlint-parse-errors
  :modes (text-mode markdown-mode gfm-mode yatex-mode))
(add-to-list 'flycheck-checkers 'textlint)
(add-hook 'markdown-mode-hook #'my/flycheck-mode-maybe)
(add-hook 'yatex-mode-hook #'my/flycheck-mode-maybe)
;; エラー表示までの時間
(setq flycheck-display-errors-delay 0)

;; Markdown でもエラー移動を Python と同じ C-c C-n / C-c C-p にする
;; （見出しの移動は C-c C-f / C-c C-b / C-c C-u で）
(with-eval-after-load 'markdown-mode
  (define-key markdown-mode-map (kbd "C-c C-n") #'flycheck-next-error)
  (define-key markdown-mode-map (kbd "C-c C-p") #'flycheck-previous-error))
