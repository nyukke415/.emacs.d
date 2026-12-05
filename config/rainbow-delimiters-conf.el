(require 'rainbow-delimiters)
(add-hook 'prog-mode-hook 'rainbow-delimiters-mode)

(set-face-attribute 'rainbow-delimiters-base-face nil
                    :weight 'bold)

(set-face-attribute 'rainbow-delimiters-mismatched-face nil
                    :overline nil
                    :underline t
                    :weight 'bold
                    )
(set-face-attribute 'rainbow-delimiters-unmatched-face nil
                    :overline nil
                    :underline t
                    :weight 'bold
                    )

;; 深さ 1〜9 の括弧はすべて base-face（太字）にそろえる
(dotimes (i 9)
  (set-face-attribute (intern (format "rainbow-delimiters-depth-%d-face" (1+ i))) nil
                      :inherit 'rainbow-delimiters-base-face))
