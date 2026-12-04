;; 最終更新日の自動挿入
(require 'time-stamp)

;; 日本語で日付を入れたくないのでlocaleをCにする
(defun time-stamp-with-locale-c ()
  (let ((system-time-locale "C"))
    (time-stamp)
    nil))
(add-hook 'before-save-hook 'time-stamp-with-locale-c)

;; 最終更新日の自動挿入
(setq time-stamp-active t)
(setq time-stamp-start "[lL]ast[ -][uU]pdated[ \t]*:[ \t]*<")
(setq time-stamp-format "%:y/%02m/%02d/%3a %02H:%02M:%02S from:%s")
(setq time-stamp-end ">")
(setq time-stamp-line-limit 10)

(bind-key* "C-q C-x C-s" 'save-buffer-without-timestamp)
