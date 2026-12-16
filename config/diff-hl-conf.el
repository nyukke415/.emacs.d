;;; -*- lexical-binding: t -*-
;; git の変更 ################
;; 変更した行の横に色を付ける（保存しなくても打つたびに更新）
(use-package diff-hl
  :ensure t
  :hook (magit-post-refresh . diff-hl-magit-post-refresh)
  :init
  (global-diff-hl-mode 1)
  (diff-hl-flydiff-mode 1))

;; 見た目を GitHub 風にする ################
;; 帯は細くし、色は GitHub のダークテーマの色にする。削除は帯ではなく、行の上の小さな三角で出す。
;; （フリンジの使い分けは fringe-conf.el。左が git と Claude の変更案、右がエラー）

(defvar my/diff-hl-github-colors
  '((insert . "#3fb950")                ; 追加（緑）
    (change . "#d29922")                ; 変更（黄）
    (delete . "#f85149"))               ; 削除（赤）
  "diff-hl の種類 → 色。")

(defvar my/diff-hl-bar-row #b11100000
  "帯の 1 段分の絵（8 ドットのうち左の 3 ドットを塗る）。行の高さまで繰り返して描く。")

(defvar my/diff-hl-delete-rows [#b11111000 #b11110000 #b11100000 #b11000000 #b10000000]
  "削除の印（行の上端の三角）の絵。")

(defun my/diff-hl-define-github-bitmaps ()
  "GitHub 風の帯と削除の印の絵を作る。"
  (define-fringe-bitmap 'my/diff-hl-bar (vector my/diff-hl-bar-row) nil nil '(center t))
  (define-fringe-bitmap 'my/diff-hl-delete my/diff-hl-delete-rows nil nil 'top))

(defun my/diff-hl-github-bitmap (type _position)
  "diff-hl の種類 TYPE に使う絵（`diff-hl-fringe-bmp-function' にする）。"
  (if (eq type 'delete) 'my/diff-hl-delete 'my/diff-hl-bar))

(defun my/diff-hl-apply-github-colors ()
  "diff-hl の色を `my/diff-hl-github-colors' にする（帯の後ろは塗らない）。"
  (pcase-dolist (`(,type . ,color) my/diff-hl-github-colors)
    (set-face-attribute (intern (format "diff-hl-%s" type)) nil
                        :inherit nil :foreground color :background 'unspecified)))

(with-eval-after-load 'diff-hl
  (when (fboundp 'define-fringe-bitmap)
    (my/diff-hl-define-github-bitmaps)
    (setq diff-hl-fringe-bmp-function #'my/diff-hl-github-bitmap))
  (my/diff-hl-apply-github-colors))

;; Emacs の外の git（ターミナルや Claude の commit・add など）に合わせて色を描き直す ################
;; diff-hl は保存・読み直し・magit のときしか描き直さないので、外で commit しても色が残る。
;; そこで、開いているファイルのリポジトリの git のフォルダ（.git）を見張り、変わったら描き直す。
;; 見張るのはリポジトリごとに 1 つ（中のフォルダは見ない）で、そのリポジトリのファイルを
;; すべて閉じたらやめる。

(defvar my/diff-hl-git-refresh-delay 0.5
  "git のフォルダが変わってから描き直すまでの秒数（commit 中の細かい変化をまとめるため）。")

(defvar my/diff-hl-git-environment '("GIT_OPTIONAL_LOCKS=0")
  "描き直すときに git に渡す環境変数。
git status などが index を書き直すと、それを見張りが拾って描き直しが止まらなくなるので、書かせない。")

(defvar my/diff-hl--git-watches (make-hash-table :test 'equal)
  "見張っている git のフォルダ → (見張り . 描き直しのタイマー)。")

(defvar-local my/diff-hl--git-dir nil
  "このバッファのファイルが入っているリポジトリの git のフォルダ（見張っていなければ nil）。")

(defun my/diff-hl--git-dir-of (file)
  "FILE が入っている git のリポジトリの git のフォルダ。git の中でなければ nil。
worktree やサブモジュールのように .git がファイルのときは、そこに書かれた場所を返す。"
  (when-let* ((root (locate-dominating-file file ".git")))
    (let ((dot-git (expand-file-name ".git" root)))
      (if (file-directory-p dot-git)
          (file-name-as-directory dot-git)
        (with-temp-buffer
          (insert-file-contents dot-git)
          (when (re-search-forward "^gitdir: *\\(.+\\)$" nil t)
            (file-name-as-directory (expand-file-name (match-string 1) root))))))))

(defun my/diff-hl--git-buffers (git-dir)
  "GIT-DIR のリポジトリのファイルを開いていて、diff-hl が動いているバッファ。"
  (seq-filter (lambda (buffer)
                (and (equal (buffer-local-value 'my/diff-hl--git-dir buffer) git-dir)
                     (buffer-local-value 'diff-hl-mode buffer)))
              (buffer-list)))

(declare-function diff-hl-update "diff-hl")
(defun my/diff-hl--git-refresh-buffer ()
  "今のバッファの git の状態（モードラインのブランチなど）と diff-hl の色を描き直す。"
  (let ((process-environment (append my/diff-hl-git-environment process-environment)))
    (vc-refresh-state)
    (diff-hl-update)))

(defun my/diff-hl--git-refresh (git-dir)
  "GIT-DIR のリポジトリのバッファをすべて描き直す。1 つもなければ見張りをやめる。"
  (when-let* ((watch (gethash git-dir my/diff-hl--git-watches)))
    (setcdr watch nil))
  (let ((buffers (my/diff-hl--git-buffers git-dir)))
    (if (null buffers)
        (my/diff-hl--git-unwatch git-dir)
      (dolist (buffer buffers)
        (with-current-buffer buffer
          (my/diff-hl--git-refresh-buffer))))))

(defun my/diff-hl--git-schedule-refresh (git-dir)
  "GIT-DIR の描き直しを `my/diff-hl-git-refresh-delay' 秒後に 1 回だけ行う。"
  (when-let* ((watch (gethash git-dir my/diff-hl--git-watches)))
    (unless (cdr watch)
      (setcdr watch (run-with-timer my/diff-hl-git-refresh-delay nil
                                    #'my/diff-hl--git-refresh git-dir)))))

(defun my/diff-hl--git-watch (git-dir)
  "GIT-DIR を見張る（もう見張っていれば何もしない）。見張れたら t。"
  (or (and (gethash git-dir my/diff-hl--git-watches) t)
      (condition-case err
          (let ((descriptor (file-notify-add-watch
                             git-dir '(change)
                             (lambda (_event) (my/diff-hl--git-schedule-refresh git-dir)))))
            (puthash git-dir (cons descriptor nil) my/diff-hl--git-watches)
            t)
        (file-notify-error
         (message "diff-hl: %s を見張れません（%s）。外での commit は色に出ません"
                  (abbreviate-file-name git-dir) (error-message-string err))
         nil))))

(defun my/diff-hl--git-unwatch (git-dir)
  "GIT-DIR の見張りと、待っている描き直しをやめる。"
  (when-let* ((watch (gethash git-dir my/diff-hl--git-watches)))
    (file-notify-rm-watch (car watch))
    (when (cdr watch) (cancel-timer (cdr watch)))
    (remhash git-dir my/diff-hl--git-watches)))

(defun my/diff-hl--git-forget-buffer ()
  "今のバッファをリポジトリの見張りから外し、ほかに開いているファイルがなければ見張りをやめる。"
  (when-let* ((git-dir my/diff-hl--git-dir))
    (setq my/diff-hl--git-dir nil)
    (remove-hook 'kill-buffer-hook #'my/diff-hl--git-forget-buffer t)
    (unless (my/diff-hl--git-buffers git-dir)
      (my/diff-hl--git-unwatch git-dir))))

(defun my/diff-hl--git-track-buffer ()
  "diff-hl が動き始めたバッファのリポジトリを見張る。止まったら外す。"
  (if (not diff-hl-mode)
      (my/diff-hl--git-forget-buffer)
    (when-let* ((file buffer-file-name)
                ((not (file-remote-p file)))
                (git-dir (my/diff-hl--git-dir-of file))
                ((my/diff-hl--git-watch git-dir)))
      (setq my/diff-hl--git-dir git-dir)
      (add-hook 'kill-buffer-hook #'my/diff-hl--git-forget-buffer nil t))))

(add-hook 'diff-hl-mode-hook #'my/diff-hl--git-track-buffer)
