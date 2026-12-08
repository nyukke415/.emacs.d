;;; -*- lexical-binding: t -*-
;; 環境ごとに違うもの ################
;; OS やマシンで変わるパス・コマンド・フォントはここにまとめる。
;; マシンごとに変えたいときは ~/.emacs.d/local.el に setq で書く（git には入れない。local.el.example を参照）。
;; local.el はこのファイルより先に読み込むので、defvar の値より local.el の値が優先される。

(defconst my/mac-p (eq system-type 'darwin) "macOS なら t。")
(defconst my/linux-p (eq system-type 'gnu/linux) "Linux なら t。")

;; 名前とメールアドレス ################
;; 雛形の %name% / %mail%、org の #+AUTHOR / #+EMAIL などに入る（Emacs の user-full-name / user-mail-address に入れる）
(defvar my/full-name "Yusuke Nagata" "自分の名前。")
(defvar my/mail-address "nyukke415@gmail.com" "自分のメールアドレス。")
(setq user-full-name my/full-name
      user-mail-address my/mail-address)

;; ファイル・フォルダ
(defvar my/note-file "~/note.org"
  "F8 で開くメモのファイル。")

;; 外部コマンド
(defvar my/open-command
  (cond (my/mac-p "open")
        (t "xdg-open"))
  "ファイルを OS の既定のアプリで開くコマンド（dired の z、PDF の z）。")

(defvar my/file-manager-command
  (cond (my/mac-p "open")              ; フォルダを渡すと Finder で開く
        ((executable-find "nautilus") "nautilus")
        (t "xdg-open"))
  "フォルダをファイルマネージャーで開くコマンド（dired の E）。")

(defvar my/processing-dir "/opt/processing-3.5.3/"
  "Processing を入れたフォルダ（processing-java があるところ）。")

;; フォント（入っていれば使い、なければ既定のまま）
(defvar my/font-family "M+1VM+IPAG circle"
  "メインのフォント。")

(defvar my/font-height
  (cond (my/mac-p 150)                  ; Mac は同じ数字でも小さく見える
        (t 105))
  "文字の大きさ（1/10 ポイント。105 なら 10.5 ポイント）。")

(defun my/open-with-os (file)
  "FILE を OS の既定のアプリで開く。"
  (call-process my/open-command nil 0 nil (expand-file-name file))
  (message "opened %s" file))

;; macOS ################
(when my/mac-p
  ;; Mac のファイル名（濁点が分かれた形式）を普通の文字として扱う
  ;; utf-8-hfs は ucs-normalize で定義される（Emacs によっては最初から読み込まれていない）
  (require 'ucs-normalize)
  (set-file-name-coding-system 'utf-8-hfs)
  ;; Finder などから開いたファイルを新しいフレームでなく今のフレームで開く
  (setq ns-pop-up-frames nil)
  ;; Dock や Finder から起動した Emacs はシェルの PATH を引き継がないので、ログインシェルから取り込む
  ;; （npm で ~/.local に入れた pyright・textlint・copilot-language-server を見つけるため）
  (when (memq window-system '(mac ns))
    (use-package exec-path-from-shell
      :ensure t
      :config
      (exec-path-from-shell-initialize)))
  ;; dired の削除はゴミ箱（~/.Trash）へ
  (setq trash-directory "~/.Trash")
  ;; macOS の ls は GNU の長いオプションを使えない（dired は ls-lisp を使うので念のため）
  (setq dired-use-ls-dired nil))

;; 大きいファイル ################
(defvar my/large-file-size (* 10 1024 1024)
  "これより大きいファイル（バイト）では、ファイル全体を外に送る重い機能（textlint・Copilot・eglot）を止める。")

(defun my/large-buffer-p (&optional feature)
  "今のバッファが `my/large-file-size' より大きければ t。FEATURE を渡すと、止めたことを表示する。"
  (when (> (1- (position-bytes (point-max))) my/large-file-size) ; position-bytes は 1 から数える
    (when feature
      (message "大きいファイルなので %s を止めました（M-x %s で使えます）" feature
               (cond ((member feature '("textlint" "flycheck")) "flycheck-mode")
                     ((equal feature "Copilot") "copilot-mode")
                     (t "eglot"))))
    t))
