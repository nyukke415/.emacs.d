;;; -*- lexical-binding: t -*-
(require 'smart-compile)
(setq compilation-window-height 20) ;; デフォルトは画面の下半分


;; ファイルの先頭に以下の書式で記述するとコマンドを指定出来る
;; -*- compile-command: "コンパイルのコマンド" -*-


;; %F	ファイル名（絶対パス）
;; %f	ファイル名
;; %n	拡張子なしのファイル名
;; %e	拡張子


;; コンパイルに成功したら*compilation*バッファを閉じる(Warning なら閉じない)
;;; 指定したバッファに警告の文字列があるか
(defun my-compilation-warning-bufferp (buf)
  (save-current-buffer
	(set-buffer buf)
	(save-excursion
	  (goto-char (point-min))
	  (if (or (search-forward "warning:" nil t)
            (search-forward "警告:" nil t)) t nil))))

;;; バッファに"abnormally"や警告メッセージがなければウィンドウを閉じる
(defun my-close-compilation-buffer-if-succeeded (buf str)
  (cond ((string-match "abnormally" str)
		 (message "Error!"))
		((if (my-compilation-warning-bufferp buf)
			 (message "Warning!")))
		(t
     (sleep-for 0.05)
		 (delete-window (get-buffer-window buf))
		 (message "Succeeded"))))

;;; compile終了時の実行関数に追加する
(add-hook 'compilation-finish-functions 'my-close-compilation-buffer-if-succeeded)

;; function =============================================
(defun insert-shebang()
  (interactive)
  (beginning-of-buffer)
  (open-line 1)
  (if (string= (substring comment-start 0 1) "#")
      (insert "#!")
    (insert (concat comment-start "#!" comment-end))
    (backward-char (length comment-end)))
  )

;; update compile-command
(defun my-update-compile-command()
  (interactive)
  (save-excursion
    (goto-char 0)
    (let ((text (buffer-substring-no-properties (pos-bol) (pos-eol))))
      (if (string= (substring comment-start 0 1) "#")
          (if (string-match (concat "#!.*" comment-end) text)
              (setq compile-command
                    (substring text (length "#!")
                               (- (length text) (length comment-end)))))
        ;; comment-start の1文字目が # でない場合
        (if (string-match (concat comment-start "#!.*" comment-end) text)
            (setq compile-command
                  (substring text (length (concat comment-start "#!"))
                             (- (length text) (length comment-end)))))))))

(defun my-smart-compile()
  (interactive)
  (if (not (eq (my-update-compile-command) nil))
      (smart-compile 0)
    (smart-compile 4))
  )


;; key-binding =============================================
(dolist (pair '((c++-mode-hook . c++-mode-map)
                (c-mode-hook . c-mode-map)
                (java-mode-hook . java-mode-map)
                (metapost-mode-hook . metapost-mode-map)
                (emacs-lisp-mode-hook . emacs-lisp-mode-map)))
  (let ((map (cdr pair)))
    (add-hook (car pair)
              (lambda () (define-key (symbol-value map) (kbd "C-c C-c") 'my-smart-compile)))))
