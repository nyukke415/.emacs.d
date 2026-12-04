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

(set-face-attribute 'rainbow-delimiters-depth-1-face nil
                    :inherit 'rainbow-delimiters-base-face)
(set-face-attribute 'rainbow-delimiters-depth-2-face nil
                    :inherit 'rainbow-delimiters-base-face)
(set-face-attribute 'rainbow-delimiters-depth-3-face nil
                    :inherit 'rainbow-delimiters-base-face)
(set-face-attribute 'rainbow-delimiters-depth-4-face nil
                    :inherit 'rainbow-delimiters-base-face)
(set-face-attribute 'rainbow-delimiters-depth-5-face nil
                    :inherit 'rainbow-delimiters-base-face)
(set-face-attribute 'rainbow-delimiters-depth-6-face nil
                    :inherit 'rainbow-delimiters-base-face)
(set-face-attribute 'rainbow-delimiters-depth-7-face nil
                    :inherit 'rainbow-delimiters-base-face)
(set-face-attribute 'rainbow-delimiters-depth-8-face nil
                    :inherit 'rainbow-delimiters-base-face)
(set-face-attribute 'rainbow-delimiters-depth-9-face nil
                    :inherit 'rainbow-delimiters-base-face)
