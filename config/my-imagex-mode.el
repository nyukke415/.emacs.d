(require 'image+)
(imagex-global-sticky-mode)
;; 画像をウィンドウに合わせる自動調整は ImageMagick の convert を使う。ないと画像を開くたびに
;; エラーになって 0.5 秒止まるので、あるときだけ使う（なくても Emacs 自身が画像を窓に合わせて出す）
(when (executable-find "convert")
  (imagex-auto-adjust-mode 1))

(with-eval-after-load 'image-mode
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
             ))


;; image+ の不具合の手直し ################
;; imagex--fit-to-size は画像の大きさ（整数）をそのまま ftruncate に渡すので、今の Emacs では
;; (wrong-type-argument floatp 640) になる（エラーのたびに 0.5 秒止まる）。
;; 以前は elpa の image+.el を直接書き換えていたが、入れ直すと消えるので、ここで差し替える
(defun my/imagex--fit-to-size (image width height &optional max)
  "IMAGE を WIDTH x HEIGHT に収まるように縮める（`imagex--fit-to-size' の直し）。"
  (let* ((pixels (image-size image t))
         (margin (or (plist-get (cdr image) :margin) 0))
         (relief (or (plist-get (cdr image) :relief) 0))
         (border (+ (* 2 margin) (* 2 relief)))
         (wr (/ width (float (+ (car pixels) border))))
         (hr (/ height (float (+ (cdr pixels) border)))))
    (imagex--zoom image (apply #'min (delq nil (list wr hr max))))))
(advice-add 'imagex--fit-to-size :override #'my/imagex--fit-to-size)
