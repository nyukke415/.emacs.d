;; package ################
(require 'package)

;; リポジトリを追加
(add-to-list 'package-archives '("melpa" . "https://melpa.org/packages/") t)


;; インストールするパッケージ
(defvar my/favorite-packages
  '(
    yasnippet
    phi-search
    shell-pop
    smartrep
    expand-region
    multiple-cursors
    powerline
    smart-compile
    yatex
    company
    tabbar
    flycheck
    magit

    ;; style ####
    highlight-parentheses           ; カーソル位置の外側のカッコを強調
    rainbow-delimiters
    diminish                            ; モードラインのマイナーモード名の表示をカスタマイズ

    ;; mode ####
    processing-mode
    web-mode
    markdown-mode
    gnuplot-mode
    image+

    ;; golang ####
    go-mode

    ;; theme ####
    spacemacs-theme

    ;; misc ####
    pdf-tools
    ))

;; which-key は Emacs 30 から標準で入っている。29 以前では MELPA から入れる
(when (< emacs-major-version 30)
  (add-to-list 'my/favorite-packages 'which-key t))


(package-initialize)
;; my/favorite-packages のうち入っていないものを入れる（全部入っていれば何もしない）
(let ((missing (seq-remove #'package-installed-p my/favorite-packages)))
  (when missing
    (package-refresh-contents)
    (mapc #'package-install missing)))


;; 外部の設定ファイルを順に読み込む ################
(add-to-list 'load-path (locate-user-emacs-file "config"))
;; マシンごとの設定（あれば）。env-conf より先に読むと、そちらの既定値を上書きできる
(load (locate-user-emacs-file "local") t)
(load "env-conf")                       ; OS・マシンで変わるパスやコマンド
(load "anything")
(load "style")
(load "bindkey-conf")     ; 全てのモードで強制的割り当てるキーバインド

;; mode
(load "whitespace-mode")
(load "js-mode")
(load "gnuplot-mode")
(load "my-processing-mode")
(load "dired-mode")
(load "org-mode")
(load "my-ruby-mode")
(load "yatex-mode")
(load "company-mode")
(load "my-web-mode")
(load "shell-script-mode")
(load "my-go-mode")
(load "python-conf")
(load "copilot-conf")
(load "markdown-conf")
(load "my-imagex-mode")

;; elisp
(load "time-stamp-conf")
(load "flycheck-conf")
(load "tabbar-conf")
(load "powerline-conf")
(load "autoinsert-conf")
(load "yasnippet-conf")
(load "phi-search-conf")
(load "shell-pop-conf")
(load "smart-compile-conf")
(load "smartrep-conf")
(with-eval-after-load 'smartrep
  (load "expand-region-conf")
  (load "multiple-cursors-conf"))
(load "highlight-parentheses-conf")
(load "rainbow-delimiters-conf")
(load "diminish-conf")                  ; できるだけ後で読み込む

;; my-setting
(load "my-function")
(load "key")
(load "completion-conf")

(load "pdf-tools-conf")
;; Claude Code 連携（claude-code・monet と use-package の :vc は Emacs 30 以上が必要）
(when (>= emacs-major-version 30)
  (load "monet-conf"))

;; M-x customize で変えた設定とパッケージの一覧は custom.el に書かれる（環境ごとに違うので git には入れない）
(setq custom-file (locate-user-emacs-file "custom.el"))
(load custom-file t)
