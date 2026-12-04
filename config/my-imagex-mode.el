(require 'image+)
(imagex-global-sticky-mode)
(imagex-auto-adjust-mode 1)

(eval-after-load 'image-mode
  '(progn
     (bind-keys :map imagex-sticky-mode-map
                ("+". imagex-sticky-zoom-in)
                ("-". imagex-sticky-zoom-out)
                ("f". imagex-sticky-maximize)
                ("o". imagex-sticky-restore-original)
                ("r". imagex-sticky-rotate-right)
                ("l". imagex-sticky-rotate-left)
                )
     (bind-keys :map image-mode-map
                ("w". image-transform-fit-to-width)
                ("h". image-transform-fit-to-height)
                )
     ))


;; image+.el 書き換え済み (wrong-type-argument)
;; 239 - 240
;; (wr (/ width (ftruncate w)))
;; (hr (/ height (ftruncate h)))
;;      ↓↓↓
;; (wr (/ width (ftruncate (float w))))
;; (hr (/ height (ftruncate (float h))))
