;; 起動を速くする ################
;; 起動中は設定やパッケージの読み込みで使い捨てのメモリを大量に使うので、
;; ふだんの間隔だとガベージコレクションが何度も走る（起動 0.6 秒のうち 0.24 秒）。
;; 起動の間だけ間隔をとても広げ、起動が終わったらふだんの間隔にする
(defvar my/gc-cons-threshold-normal (* 10 gc-cons-threshold)
  "ふだん（起動後）のガベージコレクションの間隔。Emacs の既定（約 800KB）の 10 倍にして GC を減らす。")
(defvar my/gc-cons-threshold-startup (* 1024 1024 1024)
  "起動中のガベージコレクションの間隔（1GB。起動中に使うメモリより十分大きい、有限の値）。")
(setq gc-cons-threshold my/gc-cons-threshold-startup)
(defun my/restore-gc-cons-threshold ()
  (setq gc-cons-threshold my/gc-cons-threshold-normal))
(add-hook 'emacs-startup-hook #'my/restore-gc-cons-threshold)

;; 起動してすぐには使わないパッケージは、起動後に手が空いたときに 1 つずつ読み込む
;; （設定ファイルで (my/preload-when-idle 'パッケージ) と書く。使ったときにまだなら、そのときに読み込まれる）
(defvar my/idle-preload-delay 1.0 "起動後、何秒手が空いたら読み込み始めるか。")
(defvar my/idle-preload-step 0.2 "1 つ読み込んだあと、次を読み込むまでに空ける秒数。")
(defvar my/idle-preload-queue nil "起動後に読み込むパッケージ（読み込む順）。")

(defun my/preload-when-idle (&rest features)
  "FEATURES を、起動後に手が空いたときに読み込む。"
  (setq my/idle-preload-queue (append my/idle-preload-queue features)))

(defun my/idle-preload--schedule (seconds)
  "SECONDS 秒手が空いたら、次のパッケージを読み込む（今すでに手が空いていれば、そこから数える）。"
  (run-with-idle-timer (time-add (or (current-idle-time) 0) seconds) nil #'my/idle-preload-next))

(defun my/idle-preload-next ()
  "待っているパッケージを 1 つ読み込み、残りがあれば次の空き時間を待つ。"
  (when my/idle-preload-queue
    (let ((feature (pop my/idle-preload-queue)))
      (with-demoted-errors "起動後の読み込みに失敗しました: %S"
        (require feature)))
    (when my/idle-preload-queue
      (my/idle-preload--schedule my/idle-preload-step))))

(defun my/idle-preload-start ()
  (my/idle-preload--schedule my/idle-preload-delay))
(add-hook 'emacs-startup-hook #'my/idle-preload-start)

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
;; config/ の設定ファイルは `my/load-config' で読み込む。
;; マシンで使わないもの（例: Copilot が使えない Mac）は、local.el に
;;   (setq my/disabled-configs '("copilot-conf"))
;; と書けば読み込まない（このファイルや config/ を書き換えなくてよい）
(defvar my/disabled-configs nil
  "読み込まない config/ の設定ファイルの名前のリスト（local.el で書く）。")

(defun my/load-config (name)
  "config/ の設定ファイル NAME を読み込む。`my/disabled-configs' にあれば読み込まない。"
  (unless (member name my/disabled-configs)
    (load name)))

;; マシンごとの設定（あれば）。env-conf より先に読むと、そちらの既定値を上書きできる
(load (locate-user-emacs-file "local") t)
(my/load-config "env-conf")                       ; OS・マシンで変わるパスやコマンド
(my/load-config "anything")
(my/load-config "style")
(my/load-config "bindkey-conf")     ; 全てのモードで強制的割り当てるキーバインド

;; mode
(my/load-config "whitespace-mode")
(my/load-config "js-mode")
(my/load-config "gnuplot-mode")
(my/load-config "my-processing-mode")
(my/load-config "dired-mode")
(my/load-config "org-mode")
(my/load-config "my-ruby-mode")
(my/load-config "yatex-mode")
(my/load-config "company-mode")
(my/load-config "my-web-mode")
(my/load-config "json-conf")
(my/load-config "shell-script-mode")
(my/load-config "my-go-mode")
(my/load-config "eglot-conf")                      ; LSP を広いフォルダで固まらずに使う
(my/load-config "python-conf")
(my/load-config "copilot-conf")
(my/load-config "markdown-conf")
(my/load-config "my-imagex-mode")

;; elisp
(my/load-config "time-stamp-conf")
(my/load-config "flycheck-conf")
(my/load-config "tabbar-conf")
(my/load-config "powerline-conf")
(my/load-config "autoinsert-conf")
(my/load-config "yasnippet-conf")
(my/load-config "phi-search-conf")
(my/load-config "shell-pop-conf")
(my/load-config "smart-compile-conf")
(my/load-config "smartrep-conf")
(with-eval-after-load 'smartrep
  (my/load-config "expand-region-conf")
  (my/load-config "multiple-cursors-conf"))
(my/load-config "highlight-parentheses-conf")
(my/load-config "rainbow-delimiters-conf")
(my/load-config "diminish-conf")                  ; できるだけ後で読み込む

;; my-setting
(my/load-config "my-function")
(my/load-config "key")
(my/load-config "completion-conf")
(my/load-config "diff-hl-conf")
(my/load-config "fringe-conf")

(my/load-config "pdf-tools-conf")
;; Claude Code 連携（claude-code・monet と use-package の :vc は Emacs 30 以上が必要）
(when (>= emacs-major-version 30)
  (my/load-config "monet-conf"))

;; M-x customize で変えた設定とパッケージの一覧は custom.el に書かれる（環境ごとに違うので git には入れない）
(setq custom-file (locate-user-emacs-file "custom.el"))
(load custom-file t)
