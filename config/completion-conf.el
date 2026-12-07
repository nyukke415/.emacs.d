;;; -*- lexical-binding: t -*-
;; ミニバッファの補完 ################
;; M-x・C-x b・C-x C-f などの候補を縦に並べ（vertico）、スペース区切りの単語を順不同で絞り込み（orderless）、
;; 候補の横に説明を出す（marginalia）
(use-package vertico
  :ensure t
  :bind (:map vertico-map
              ("C-i" . minibuffer-complete))    ; 候補に共通する部分まで補完する（vertico の既定は選んでいる候補を入れる）
  :custom
  (vertico-cycle t)                     ; 一番下でさらに下へ行くと一番上に戻る
  :init
  (vertico-mode 1))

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
