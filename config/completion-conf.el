;;; -*- lexical-binding: t -*-
;; ミニバッファの補完 ################
;; M-x・C-x b・C-x C-f などの候補を縦に並べ（vertico）、スペース区切りの単語を順不同で絞り込み（orderless）、
;; 候補の横に説明を出す（marginalia）
;; C-n / C-p などで自分で候補を選んだか（入力が変わったら忘れる）
(defvar-local my/vertico-selected nil)

(defun my/vertico-mark-selected (&rest _)
  (setq my/vertico-selected t))

(dolist (f '(vertico-next vertico-previous vertico-first vertico-last
             vertico-scroll-up vertico-scroll-down))
  (advice-add f :after #'my/vertico-mark-selected))

(add-hook 'minibuffer-setup-hook
          (lambda ()
            (add-hook 'after-change-functions
                      (lambda (&rest _) (setq my/vertico-selected nil))
                      nil t)))

(defun my/vertico-complete-or-insert ()
  "候補に共通する部分まで補完する。それ以上補完できず、C-n / C-p で候補を選んでいれば、その候補を入れる。
漢字のフォルダなど打ちにくい名前は、C-n / C-p で選んで C-i で中に入れる。"
  (interactive)
  (let* ((input (minibuffer-contents-no-properties))
         (pt (- (point) (minibuffer-prompt-end)))
         (result (completion-try-completion
                  input minibuffer-completion-table minibuffer-completion-predicate pt
                  (completion-metadata (substring input 0 pt)
                                       minibuffer-completion-table
                                       minibuffer-completion-predicate))))
    (if (and (consp result) (not (equal (car result) input)))
        (progn
          (delete-minibuffer-contents)
          (insert (car result))
          (goto-char (+ (minibuffer-prompt-end) (cdr result))))
      (when my/vertico-selected
        (vertico-insert)))))

;; 新しい名前を打つことが多いコマンドでは、打った文字を選んだ状態で始める（RET で打った名前に決まる）。
;; 候補を使うときは C-n で選ぶ。元は一番上の候補が選ばれていて、拡張子だけ変えた名前を打っても
;; RET で元のファイル名に決まってしまっていた
(defvar my/vertico-input-first-commands
  '(dired-do-copy dired-do-rename dired-do-symlink dired-do-hardlink
    dired-create-directory dired-create-empty-file write-file)
  "ミニバッファで、候補より打った文字を先に選んでおくコマンド。")

(use-package vertico
  :ensure t
  :bind (:map vertico-map
              ("C-i" . my/vertico-complete-or-insert)) ; 共通部分まで補完、できなければ選んでいる候補を入れる
  :custom
  (vertico-count 20)                    ; ミニバッファに出す候補の行数
  (vertico-cycle nil)                   ; 一番下・一番上で止める（反対の端に戻らない）
  (vertico-multiform-commands
   (mapcar (lambda (command) (cons command '((vertico-preselect . prompt))))
           my/vertico-input-first-commands))
  :init
  (vertico-mode 1)
  (vertico-multiform-mode 1))

(use-package orderless
  :ensure t
  :config
  ;; ミニバッファの中だけで使う（company の補完や C-i の共通部分の補完は今までどおり）
  (add-hook 'minibuffer-setup-hook
            (lambda () (setq-local completion-styles '(orderless basic))))
  ;; ファイル名は ~/.e/c で ~/.emacs.d/config のように先頭の文字でも探せるようにする
  (setq completion-category-overrides '((file (styles basic partial-completion)))))

(use-package marginalia
  :ensure t
  :init
  (marginalia-mode 1))

;; Emacs に入っているもの ################
;; キーを途中まで押して止まると、続けて押せるキーの一覧を出す
(setq which-key-idle-delay 0.5)          ; 一覧が出るまでの秒数
(which-key-mode 1)
;; M-x などの履歴を再起動しても残す
(savehist-mode 1)

;; git の変更 ################
;; 変更した行の横に色を付ける（保存しなくても打つたびに更新）
(use-package diff-hl
  :ensure t
  :hook (magit-post-refresh . diff-hl-magit-post-refresh)
  :init
  (global-diff-hl-mode 1)
  (diff-hl-flydiff-mode 1))
