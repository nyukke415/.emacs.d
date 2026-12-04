(defvar YaTeX-dvi2-command-ext-alist
  '(("acroread\\|pdf\\|Preview\\|TeXShop\\|Skim\\|evince" . ".pdf")))
(autoload 'yatex-mode "yatex" "Yet Another LaTeX mode" t)
(setq auto-mode-alist  (cons (cons "\\.tex$" 'yatex-mode) auto-mode-alist))
(setq tex-command "platex")
(setq dvi2-command "emacsclient -n")    ; /usr/bin/evince
(setq tex-pdfview-command "emacsclient -n")
(setq dviprint-command-format "dvipdfmx %s ")
(setq YaTeX-kanji-code nil)             ; 文字コード
(setq YaTeX-default-pop-window-height 10)

; 自動改行を抑制する
(add-hook 'yatex-mode-hook (lambda () (auto-fill-mode -1)))

(defun my-YaTeX-kill-typeset-process()
  (interactive)
  (windmove-down)
  (insert "x")
  (YaTeX-send-string)
  (insert "x")
  (YaTeX-send-string)
  (windmove-up)
  )

(eval-after-load 'yatex
  '(progn
     (define-key YaTeX-mode-map (kbd "$")
       (lambda() (interactive) (self-insert-command 1)))
     (define-key YaTeX-mode-map (kbd "&")
       (lambda() (interactive) (self-insert-command 1)))
     (define-key YaTeX-mode-map (kbd "C-c C-k") 'my-YaTeX-kill-typeset-process)
     (define-key YaTeX-mode-map (kbd "C-c C-c") 'YaTeX-typeset-menu)
     ))


;; インデント（YaTeX に入っているものを使う。1 段の幅は YaTeX-environment-indent、既定は 1 文字）
(defun my-yatex-indent-command()
  "範囲を選んでいればその範囲を、なければ今の行を字下げする。"
  (interactive)
  (if (region-active-p)
      (indent-region (region-beginning) (region-end))
    (YaTeX-indent-line)))

(eval-after-load 'yatex
  '(progn
     (define-key YaTeX-mode-map (kbd "C-i") 'my-yatex-indent-command)
     ))
