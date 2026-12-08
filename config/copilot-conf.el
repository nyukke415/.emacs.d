;; GitHub Copilot ################
;; 書いている途中に続きのコードを薄く表示する（C-RET で確定、M-n / M-p で別の候補）
;; サーバーは npm で入れる（npm install -g @github/copilot-language-server）。最初に M-x copilot-login

;; 中身を GitHub に送らないファイル（個人用の設定・鍵・パスワード）
(defconst my/copilot-private-file-regexp
  (rx (or "/private.zsh" "/.env" "/.authinfo" "/.netrc" "/.ssh/" "/.gnupg/" "secret")))

(defun my/copilot-mode-maybe ()
  "秘密のファイル・*scratch*（メモに使う）・JSON・大きいファイルでなければ copilot-mode を有効にする。
JSON はデータなので続きの候補は役に立たず、ファイル全体を送るぶん開くのが遅くなる（2MB で 1 秒ほど）。"
  (unless (or (equal (buffer-name) "*scratch*")
              (derived-mode-p 'js-json-mode 'json-mode 'json-ts-mode)
              (and buffer-file-name
                   (string-match-p my/copilot-private-file-regexp buffer-file-name))
              (my/large-buffer-p "Copilot"))
    (copilot-mode 1)))

(use-package copilot
  :ensure t
  :hook (prog-mode . my/copilot-mode-maybe)
  :custom
  ;; 打つのを 0.8 秒止めたときだけ候補を問い合わせる（無料枠は月 2000 回で、表示した候補も数えられるため）
  (copilot-idle-delay 0.8)
  ;; インデント幅が分からないモードで警告を出さない
  (copilot-indent-offset-warning-disable t))

;; 日本語の変換中（未確定文字があるとき）は候補を消し、新しい候補も出さない。
;; 未確定文字はカーソル位置に重ねて描かれるので、候補が出ていると候補の後ろに表示されてしまう。
;; 変換中はコマンドが走らない（post-command-hook が呼ばれない）ので、Copilot は自分では候補を消さない
(defun my/copilot-preedit-active-p ()
  (and (boundp 'pgtk-preedit-overlay)
       pgtk-preedit-overlay
       (not (string-empty-p
             (or (overlay-get pgtk-preedit-overlay 'before-string) "")))))

(defun my/copilot-clear-on-preedit (&rest _)
  (when (and (bound-and-true-p copilot-mode) (my/copilot-preedit-active-p))
    (copilot-clear-overlay)))

(with-eval-after-load 'copilot
  (add-to-list 'copilot-disable-predicates #'my/copilot-preedit-active-p)
  (add-to-list 'copilot-disable-display-predicates #'my/copilot-preedit-active-p))

(with-eval-after-load 'pgtk-win
  (advice-add 'pgtk-preedit-text :after #'my/copilot-clear-on-preedit))

;; 候補の確定は C-RET。TAB（C-i）はインデントの深さを変えるのに、C-TAB は tabbar のタブ切替に使う
;; M-n / M-p は候補が出ている間だけ別の候補に切り替える（候補がなければ段落移動）
(with-eval-after-load 'copilot
  (dolist (key '("TAB" "<tab>" "C-TAB" "C-<tab>"))
    (keymap-unset copilot-completion-map key))
  (keymap-set copilot-completion-map "C-<return>" #'copilot-accept-completion))
