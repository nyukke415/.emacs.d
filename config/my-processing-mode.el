;; ;; processing2-emacs
;; (autoload 'processing-mode "processing-mode" "Processing mode" t)
(add-to-list 'auto-mode-alist '("\\.pde$" . processing-mode))

;; Processing の場所は env-conf.el の my/processing-dir
(setq processing-location (expand-file-name "processing-java" my/processing-dir))
(setq processing-application-dir my/processing-dir)



(eval-after-load 'processing-mode
'(progn
(define-key processing-mode-map (kbd "C-c C-c") 'processing-sketch-run)
))
