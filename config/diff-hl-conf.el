;;; -*- lexical-binding: t -*-
;; git の変更 ################
;; 変更した行の横に色を付ける（保存しなくても打つたびに更新）
(use-package diff-hl
  :ensure t
  :hook (magit-post-refresh . diff-hl-magit-post-refresh)
  :init
  (global-diff-hl-mode 1)
  (diff-hl-flydiff-mode 1))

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
