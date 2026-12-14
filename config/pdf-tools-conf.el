;; 今のファイルを OS の既定のアプリで開く（mac は open、Linux は xdg-open）
(defun my/open-current-file-with-os ()
  (interactive)
  (my/open-with-os (buffer-file-name)))

;; pdf-tools は最初に PDF を開いたときに読み込む（起動のたびに準備すると 0.08 秒かかる）
(use-package pdf-tools
  :ensure t
  :defer t
  :init
  (pdf-loader-install)
  :config
  ;; (add-hook 'pdf-view-mode-hook (lambda() (nlinum-mode -1)))
  (setq pdf-annot-activate-created-annotations t)
  (setq pdf-view-resize-factor 1.1)
  (setq-default  pdf-view-display-size 'fit-page)
  ;; (bind-key "f" pdf-links-minor-mode-map 'nil)
  (bind-keys :map pdf-view-mode-map
             ("C-r". isearch-backward)
             ("C-s". isearch-forward)
             ("j". pdf-view-next-line-or-next-page)
             ("k". pdf-view-previous-line-or-previous-page)
             ("w". pdf-view-fit-width-to-window)
             ("h". pdf-view-fit-height-to-window)
             ("C-0". pdf-view-fit-page-to-window)
             ("z" . my/open-current-file-with-os)
             )
  )

(add-hook 'pdf-view-mode-hook
          (lambda()
            (pdf-misc-size-indication-minor-mode)
            (pdf-links-minor-mode)
            (pdf-isearch-minor-mode)
            (setq auto-revert-interval 0.2) ;PDFが更新されたら自動更新
            (auto-revert-mode t)            ;更新間隔
            (bind-key "f" 'pdf-view-fit-page-to-window pdf-links-minor-mode-map)
            )
          )


;; (setq TeX-view-program-selection '((output-pdf "PDF Tools"))
;;       TeX-view-program-list '(("PDF Tools" TeX-pdf-tools-sync-view))
;;       TeX-source-correlate-start-server t)
;; (add-hook 'TeX-after-compilation-finished-functions
;;           #'TeX-revert-document-buffer)
