(require 'phi-search)
(require 'phi-replace)

(eval-after-load 'phi-search
  '(progn
     ;; 大文字小文字を区別する
     ;; (setq phi-search-case-sensitive t)

     (set-face-attribute 'phi-search-match-face nil
                         :foreground "#292b2e"
                         :background "#308600")
      ;409610
     (set-face-attribute 'phi-search-selection-face nil
                         :foreground "#292b2e"
                         :background "#2edd2e")

     (defun toggle-phi-search-sensitive()
       (interactive)
       (if (equal phi-search-case-sensitive t)
           (setq phi-search-case-sensitive nil)
         (setq phi-search-case-sensitive t))
       (message "phi-search-case-sensitive is set %s" phi-search-case-sensitive)
       )

     ;; key-binding ################
     (bind-key* "C-c C-r" 'phi-replace-query)
     (bind-key "C-s" 'phi-search)
     (bind-key "C-r" 'phi-search-backward)
     (bind-key* "<f12>" 'toggle-phi-search-sensitive)
     ))
