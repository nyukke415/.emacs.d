;; 新しいファイルを開いたときに雛形を入れる ################
;; 確認なしで入れる
(setq auto-insert-query nil)
(setq auto-insert-directory (locate-user-emacs-file "config/insert-template/"))

;; 雛形ファイルに記述するマクロの定義
(defvar template-replacements-alists
  '(("%file%". (lambda () (file-name-nondirectory (buffer-file-name))))
    ("%file-without-ext%". (lambda () (file-name-sans-extension (file-name-nondirectory (buffer-file-name)))))
    ("%date%". (lambda () (format-time-string "%Y-%m-%d %H:%M:%S")))
    ("%lastUpdate%". (lambda() "last updated:<>"))
    ;; 名前とメールアドレスは env-conf.el の my/full-name / my/mail-address
    ("%name%". (lambda () user-full-name))
    ("%mail%". (lambda () user-mail-address))
))

;; 雛形ファイル中のマクロを展開する定義
(defun my-template ()
  (dolist (c template-replacements-alists)
    (goto-char (point-min))
    (while (search-forward (car c) nil t)
      (replace-match (funcall (cdr c)) t t)))
  ;; 最後にカーソルを移動する
  (let ((cursor-position "cursor-position"))
    (when (search-forward cursor-position nil t)
      (backward-delete-char-untabify (length cursor-position))
      (message "done."))))

(add-hook 'find-file-hook 'auto-insert)
(add-hook 'find-file-not-found-functions 'auto-insert)

(define-auto-insert "\\.c$"    ["template.c" my-template])
(define-auto-insert "\\.cpp$"    ["template.cpp" my-template])
(define-auto-insert "\\.py$"    ["template.py" my-template])
(define-auto-insert "\\.rb$"    [select-ruby-template my-template])
(define-auto-insert "\\.java$"    ["template.java" my-template])
(define-auto-insert "\\.html$"    ["template.html" my-template])
(define-auto-insert "\\.css$"    ["template.css" my-template])
(define-auto-insert "\\.js$"    ["template.js" my-template])
(define-auto-insert "\\.tex$"    [select-tex-template my-template])
(define-auto-insert "\\.gp$"    ["template.gp" my-template])

(defun select-tex-template()
  (interactive)
  (insert-file-contents
   (concat auto-insert-directory
           (if (yes-or-no-p "Document?: ")
               "template.tex"
             "slide.tex"
             )))
  )
(defun select-ruby-template()
  (interactive)
  (insert-file-contents
   (concat auto-insert-directory
           (if (yes-or-no-p "Graph?: ")
               "graph.rb"
             "template.rb"
             )))
  )


(defun insert-template()
  (interactive)
  (insert-file-contents (read-file-name "template: " auto-insert-directory))
  ;; scratch 等のファイル以外のバッファなら変数を展開する
  (if (buffer-file-name)
      (funcall 'my-template)
    )
  )
