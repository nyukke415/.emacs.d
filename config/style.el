;; miscellaneous
(setq initial-scratch-message "")
(setq inhibit-startup-message t)
(tool-bar-mode 0)
(menu-bar-mode 0)

;; テーマ
(load-theme 'spacemacs-dark t)


;; font（my/font-family は env-conf.el。入っていなければ既定のフォントのまま）
(when (member my/font-family (font-family-list))
  (set-face-attribute 'default nil :family my/font-family :height 105))

;; title-bar
(setq my-title-format (format "%%f - Emacs@%s" (system-name)))
(setq frame-title-format my-title-format)

;; スクロールバーを消す
(toggle-scroll-bar nil)

;; カーソルの点滅具合
(blink-cursor-mode 1)
(setq blink-cursor-interval 0.6)
(setq blink-cursor-delay 1.0)

;; 日本語の変換中はカーソルの点滅を止める
;; pgtk 版は点滅のたびにカーソルの幅（7 と 0）を入力メソッドに伝え直すので、Mozc の候補ウィンドウが左右に揺れる
(defun my-blink-cursor-preedit (&rest _)
  (if (and pgtk-preedit-overlay
           (not (string-empty-p
                 (or (overlay-get pgtk-preedit-overlay 'before-string) ""))))
      (blink-cursor-suspend)
    (blink-cursor-check)))
(with-eval-after-load 'pgtk-win
  (advice-add 'pgtk-preedit-text :after #'my-blink-cursor-preedit))


;; 対応するカッコを光らせる
(show-paren-mode t)
(setq show-paren-style 'mixed)

;; 現在行をハイライト
(global-hl-line-mode t)


;; fringe ################
(setq-default indicate-empty-lines t)

;; frame ################
(setq my-frame-settings
      `((right-fringe . 8) (left-fringe . 8)
        (locate)
        (alpha . (100 100 nil nil));;通常, 非アクティブ, 移動中, サイズ変更中
        ))

(setq my-frame-settings
      (append '((width . 80))
              my-frame-settings))

(setq default-frame-alist my-frame-settings)

;; color ################
(set-face-attribute 'font-lock-comment-face nil
                    :background nil
                    :foreground "#56bc2f")
(set-face-attribute 'cursor nil
                    ;; :background "#7C6Cb9"
                    :background "SkyBlue"
                    )
(set-face-attribute 'font-lock-string-face nil
                    :foreground "#d97319")
(set-face-attribute 'region nil
                    ;; :background "#396dbe"
                    ;; :background "#111111"
                    :background "#5c4c79"
                    )
(set-face-attribute 'hl-line nil
                    :background "#3a3a3a")
(set-face-attribute 'fringe nil
                    :background "#313135"
                    :foreground "#7C6C99")
