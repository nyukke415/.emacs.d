(require 'company)

(global-company-mode +1)
;; 新しい company は TAB（indent-for-tab-command）を company-indent-for-tab-command に置き換える。
;; Python の「TAB を続けて押すとインデントの深さが変わる」は indent-for-tab-command のときだけ働くので、置き換えをやめる
(define-key company-mode-map [remap indent-for-tab-command] nil)

(setopt company-global-modes '(not eshell-mode))
;; 自動補完しない場合は nil ，する場合は時間を指定（M-o で補完する）
(setopt company-idle-delay nil)

(setq company-minimum-prefix-length 2)

;; 候補の一番下でさらに下に行こうとすると一番上に戻る
(setq company-selection-wrap-around t)

;; style
(set-face-attribute 'company-tooltip nil
                    :foreground "#393939" :background "#606060")
(set-face-attribute 'company-tooltip-common nil
                    :foreground "#000000" :background "#606060")
(set-face-attribute 'company-tooltip-selection nil
                    :foreground "#393939" :background "#7c6ccc")
(set-face-attribute 'company-tooltip-common-selection nil
                    :foreground "#000000" :background "#7c6ccc")
(set-face-attribute 'company-preview-common nil
                    :foreground "#7a7a7a" :background nil :underline t)
(set-face-attribute 'company-scrollbar-fg nil
                    :background "#9A30e0")
(set-face-attribute 'company-scrollbar-bg nil
                    :background "#505050")

;; function
(defun company-complete-common2 ()
  (interactive)
  (when (company-manual-begin)
    (if (and (not (cdr company-candidates))
             (equal company-common (car company-candidates)))
        (company-complete-selection)
      (company--insert-candidate2 company-common))))

(defun company--insert-candidate2 (candidate)
  (when (> (length candidate) 0)
    (setq candidate (substring-no-properties candidate))
    (if (eq (company-call-backend 'ignore-case) 'keep-prefix)
        (insert (company-strip-prefix candidate))
      (if (equal company-prefix candidate)
          (company-select-next)
        (delete-region (- (point) (length company-prefix)) (point))
        (insert candidate))
      )))


(defun my-init-company()
  (interactive)
  ;; key-binding ################
  ;; C-n, C-pで補完候補を次/前の候補を選択
  (define-key company-active-map (kbd "C-n") 'company-select-next)
  (define-key company-active-map (kbd "C-p") 'company-select-previous)
  (define-key company-search-map (kbd "C-n") 'company-select-next)
  ;; (define-key company-search-map (kbd "C-i") 'company-select-next)
  (define-key company-search-map (kbd "C-p") 'company-select-previous)
  ;; C-sで絞り込む
  (define-key company-active-map (kbd "C-s") 'company-filter-candidates)
  ;; TABで候補を設定
  (define-key company-active-map (kbd "C-i") 'company-complete-common2)
  ;; 各種メジャーモードでも M-o で company-modeの補完を使う
  (define-key company-active-map (kbd "M-o") 'company-complete)
  (global-set-key (kbd "M-o") 'company-complete)
  )

(add-hook 'company-mode-hook 'my-init-company)
(add-hook 'lisp-interaction-mode-hook 'my-init-company)
