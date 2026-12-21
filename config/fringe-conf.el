;;; -*- lexical-binding: t -*-
;; フリンジの使い分け ################
;;   左: git の変更（diff-hl。見た目は diff-hl-conf.el）と、AI の変更案の +/-（lisp/ai-chat/ai-chat-diff.el）
;;   右: エラー・警告の印（flymake と flycheck）
;; フリンジには 1 行に 1 つしか印を出せないので、左右に分けて重ならないようにする。
;; エラーの印は、折り返した行では最後の段（右端に折り返しの印がない段）に出す。

(defvar my/fringe-error-side 'right-fringe
  "エラー・警告の印を出すフリンジ。")

;; エラーの印 ################
;; flymake・flycheck が自分で出す印は止め、行の終わりに印を置き直す。
;; 行の終わりに置くと、折り返した行では最後の段に出る。1 行に複数あれば、いちばん重いものを出す。

(defvar my/fringe-error-sources
  '((flymake-mode . my/fringe--flymake-errors)
    (flycheck-mode . my/fringe--flycheck-errors))
  "エラーの出どころ: (動いているかの変数 . エラーの一覧を返す関数)。
関数は (位置 重さ 印の文字列) のリストを返す。重さは大きいほど重い。")

(defun my/fringe--fringe-string (bitmap face)
  "エラーの側のフリンジに BITMAP を FACE で描く文字列。"
  (propertize "!" 'display (list my/fringe-error-side bitmap face)))

(defvar flymake-fringe-indicator-position)
(declare-function flymake-diagnostics "flymake")
(declare-function flymake-diagnostic-beg "flymake")
(declare-function flymake-diagnostic-type "flymake")
(declare-function flymake--lookup-type-property "flymake")
(declare-function flymake--severity "flymake")
(defun my/fringe--flymake-errors ()
  "flymake のエラーを (位置 重さ 印) のリストにする。"
  (mapcar (lambda (diagnostic)
            (let* ((type (flymake-diagnostic-type diagnostic))
                   (indicator (flymake--lookup-type-property type 'flymake-bitmap))
                   (value (if (symbolp indicator) (symbol-value indicator) indicator)))
              (list (flymake-diagnostic-beg diagnostic)
                    (flymake--severity type)
                    (my/fringe--fringe-string (if (consp value) (car value) value)
                                              (and (consp value) (cadr value))))))
          (flymake-diagnostics)))

(defvar flycheck-current-errors)
(defvar flycheck-indication-mode)
(declare-function flycheck-error-pos "flycheck")
(declare-function flycheck-error-level "flycheck")
(declare-function flycheck-error-buffer "flycheck")
(declare-function flycheck-error-level-severity "flycheck")
(declare-function flycheck-error-level-make-indicator "flycheck")
(defun my/fringe--flycheck-errors ()
  "flycheck のエラーを (位置 重さ 印) のリストにする。"
  (delq nil
        (mapcar (lambda (err)
                  (when (eq (flycheck-error-buffer err) (current-buffer))
                    (let ((level (flycheck-error-level err)))
                      (list (flycheck-error-pos err)
                            (flycheck-error-level-severity level)
                            (flycheck-error-level-make-indicator level my/fringe-error-side)))))
                flycheck-current-errors)))

(defun my/fringe--collect-errors ()
  "今のバッファで動いている出どころすべてのエラー。"
  (mapcan (lambda (source)
            (let ((mode (car source)))
              (and (boundp mode) (symbol-value mode)
                   (funcall (cdr source)))))
          my/fringe-error-sources))

(defun my/fringe--heaviest-per-line (errors)
  "ERRORS を行ごとにまとめ、(行の終わり . いちばん重いエラー) のリストにする。"
  (let ((lines (make-hash-table)) result)
    (save-excursion
      (dolist (err errors)
        (goto-char (car err))
        (let* ((eol (line-end-position))
               (current (gethash eol lines)))
          (when (or (null current) (> (nth 1 err) (nth 1 current)))
            (puthash eol err lines)))))
    (maphash (lambda (eol err) (push (cons eol err) result)) lines)
    result))

(defun my/fringe-refresh-errors (&rest _)
  "今のバッファのエラーの印を描き直す。"
  (save-restriction
    (widen)
    (remove-overlays (point-min) (point-max) 'my/fringe-error t)
    (pcase-dolist (`(,eol ,_pos ,_severity ,indicator) (my/fringe--heaviest-per-line
                                                       (my/fringe--collect-errors)))
      (let ((overlay (make-overlay eol eol)))
        (overlay-put overlay 'my/fringe-error t)
        (overlay-put overlay 'before-string indicator)))))

(defvar flymake-indicator-type)
(with-eval-after-load 'flymake
  ;; flymake 自身は印を出さない。Emacs 30 は余白（マージン）に描くこともあるので、
  ;; フリンジを使わせたうえで止める（Emacs 29 にはこの変数がない）
  (when (boundp 'flymake-indicator-type)
    (setq flymake-indicator-type 'fringes))
  (setq flymake-fringe-indicator-position nil)
  ;; flymake には印を描いた後のフックがないので、描く関数の後に動かす
  (if (fboundp 'flymake--publish-diagnostics)
      (advice-add 'flymake--publish-diagnostics :after #'my/fringe-refresh-errors)
    (message "fringe-conf: flymake のエラーの印を右に出せません（描く関数が見つからない）")))
(add-hook 'flymake-mode-hook #'my/fringe-refresh-errors)

(with-eval-after-load 'flycheck
  (setq flycheck-indication-mode nil))  ; flycheck 自身は印を出さない
(add-hook 'flycheck-after-syntax-check-hook #'my/fringe-refresh-errors)
(add-hook 'flycheck-mode-hook #'my/fringe-refresh-errors)

;; AI の変更案を出している間は、git の帯を隠す ################
;; 変更案はバッファの中身を書き換えて出すので、diff-hl がそれを編集と見なして帯を出し、
;; 変更案の +/- を上書きしてしまう。

(defvar ai-chat-diff-mode)
(defvar-local my/fringe--diff-hl-hidden nil
  "AI の変更案のために diff-hl を止めていれば t。")

(defun my/fringe-yield-to-ai-diff ()
  "変更案を出し始めたら diff-hl を止め、終わったら戻す。"
  (cond ((and ai-chat-diff-mode (bound-and-true-p diff-hl-mode))
         (setq my/fringe--diff-hl-hidden t)
         (diff-hl-mode -1))
        ((and (not ai-chat-diff-mode) my/fringe--diff-hl-hidden)
         (setq my/fringe--diff-hl-hidden nil)
         (diff-hl-mode 1))))
(add-hook 'ai-chat-diff-mode-hook #'my/fringe-yield-to-ai-diff)
