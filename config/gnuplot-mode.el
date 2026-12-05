(setq auto-mode-alist (cons '("\\.gp$" . gnuplot-mode) auto-mode-alist))
(autoload 'gnuplot-mode "gnuplot" "gnuplot major mode" t)
(autoload 'gnuplot-make-buffer "gnuplot" "open a buffer in gnuplot-mode" t)


(defun gp()
  (interactive)
  (eshell-command (concat "gnuplot " (buffer-name)))
  )

(with-eval-after-load 'gnuplot
  (define-key gnuplot-mode-map (kbd "C-c C-c") 'gp))
