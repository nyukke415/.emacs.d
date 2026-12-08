;; 初期設定
(setq make-backup-files nil)
(setq auto-save-default nil)
(setq delete-auto-save-files t)
(setq ring-bell-function 'ignore)
(auto-image-file-mode t)
(setq org-startup-with-inline-images t)
(cd "~/")
;; ほかのプログラム（Claude など）がファイルを書き換えたら、開いているバッファも読み直す（未保存の変更があるバッファはそのまま）
(global-auto-revert-mode 1)

;; 1 行がとても長いファイル（改行のない JSON や圧縮された js・css など）は、開いたときに軽い so-long-mode にする。
;; 色付けをやめて読み取り専用になる（M-x so-long-revert で元のモードに戻す）
(global-so-long-mode 1)


;; 拡張子のモード設定
(setq auto-mode-alist
      (append '(
                ("\\.c$"   . c-mode)
                ("\\.cpp$" . c++-mode)
                ("\\.h$"   . c++-mode)
                ) auto-mode-alist))

;; ファイルの保存場所を指定
(setq bookmark-default-file (locate-user-emacs-file "bookmarks"))
(setq mc/list-file (locate-user-emacs-file "mc-lists.el"))
(setq recentf-save-file (locate-user-emacs-file (concat ".recentf-" (user-login-name))))

;; 文字コード
(set-default-coding-systems 'utf-8)
(prefer-coding-system 'utf-8)

;; サーバー
(require 'server)
(unless (server-running-p)
  (server-start)
  )

;; 履歴を使えるようにする
(recentf-mode 1)
(setq recentf-max-menu-items 1000)
(setq recentf-max-saved-items 1000)

;; 暫定マークモード関連
(setq-default transient-mark-mode nil)
(setq set-mark-command-repeat-pop t)

;; 画面をはみ出す場合に 1 行だけスクロールするようする
(setq scroll-conservatively 1000)

;; 1画面スクロールした時以前の画面を何行残すか
(setq next-screen-context-lines 3)

;; マウスホイールによるスクロール加速を無効に
(setq mouse-wheel-progressive-speed nil)

;; 行の最後に来たら、新しい行を作らない
(setq next-line-add-newlines nil)

;; file名の補完で大文字小文字を区別しない
(setq completion-ignore-case t)
(setq read-file-name-completion-ignore-case t)

;; 同名ファイルのバッファ名の識別文字列を変更する
(require 'uniquify)
(setq uniquify-buffer-name-style 'post-forward-angle-brackets)

;; 問い合わせを簡略化 yes/no を y/n
(setq use-short-answers t)

;; 大文字，小文字の変換コマンドを有効化する
(put 'downcase-region 'disabled nil)

;; タブ幅（tab-stop-list が nil なら tab-width ごとに止まる）
(setq-default tab-width 2)

;; タブの無効化
(setq-default indent-tabs-mode nil)


;; GCを減らして軽くする
(setq gc-cons-threshold (* 10 gc-cons-threshold))

;; 選択領域を入力で置き換える
(delete-selection-mode 1)

;; dabbrev-expand で展開時に大文字小文字を区別する
(setq case-replace nil)


;; eshell ################
;; 補完時に大文字小文字を区別しない
(setq eshell-cmpl-ignore-case t)

;; 確認なしでヒストリ保存
(setq eshell-ask-to-save-history (quote always))

;; 補完時にサイクルする
(setq eshell-cmpl-cycle-completions nil)

;; 履歴で重複を無視する
(setq eshell-hist-ignoredups t)

;; 履歴の保存場所
(setq eshell-directory-name (locate-user-emacs-file "eshell/"))
(setq eshell-history-file-name
      (expand-file-name (concat "history-" (user-login-name)) eshell-directory-name))
(setq eshell-last-dir-ring-file-name
      (expand-file-name (concat "lastdir-" (user-login-name)) eshell-directory-name))

;; scratch ################
;; "*scratch*" を作成して buffer-list に放り込む
(defun my-make-scratch (&optional arg)
  (interactive)
  (progn
    (set-buffer (get-buffer-create "*scratch*"))
    (funcall initial-major-mode)
    (erase-buffer)
    (when (and initial-scratch-message (not inhibit-startup-message))
      (insert initial-scratch-message))
    (or arg (progn (setq arg 0)
                   (switch-to-buffer "*scratch*")))
    (cond ((= arg 0) (message "*scratch* is cleared up."))
          ((= arg 1) (message "another *scratch* is created")))))

;; *scratch* バッファで kill-buffer したら内容を消去するだけにする
(add-hook 'kill-buffer-query-functions
          (lambda ()
            (if (string= "*scratch*" (buffer-name))
                (progn (my-make-scratch 0) nil)
              t)))

;; *scratch* バッファの内容を保存したら *scratch* バッファを新しく作る
(add-hook 'after-save-hook
          (lambda ()
            (unless (member (get-buffer "*scratch*") (buffer-list))
              (my-make-scratch 1))))
