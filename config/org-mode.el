;; 折り返し
(setq org-startup-truncated nil)

;; 最初に org ファイルを開いたときにまとめて読み込む追加機能を使わない（読み込みの約 3 割）。
;; Info・Gnus・Rmail・BibTeX・DOI などへのリンク（[[info:…]] など）を使うなら、ここに足す（例: '(ol-info)）
(setq org-modules nil)

;; key
(with-eval-after-load 'org
  ;; (define-key org-mode-map (kbd "S-<up>") 'windmove-up)
  ;; (define-key org-mode-map (kbd "S-<down>") 'windmove-down)
  ;; (define-key org-mode-map (kbd "S-<right>") 'windmove-right)
  ;; (define-key org-mode-map (kbd "S-<left>") 'windmove-left)
  ;; (define-key org-mode-map (kbd "C-S-<right>") 'tabbar-forward-tab)
  ;; (define-key org-mode-map (kbd "C-S-<left>") 'tabbar-backward-tab)
  (define-key org-mode-map (kbd "C-k") 'my-kill-line)
  (define-key org-mode-map (kbd "C-a") 'my-goto-line-beginning-or-indent)
  (define-key org-mode-map (kbd "C-,") 'beginning-of-buffer)
  (define-key org-mode-map (kbd "M-d") 'my-delete-line)
  (define-key org-mode-map (kbd "M-h") 'my-backward-delete-line)

  (set-face-attribute 'org-level-1 nil
                      :height 1.0
                      )
  (set-face-attribute 'org-level-2 nil
                      :height 1.0
                      )
  (set-face-attribute 'org-level-3 nil
                      :height 1.0
                      ))
