;;; -*- lexical-binding: t -*-
;; フリンジの印をまとめる ################
;; フリンジには 1 行に 1 つしか印を出せないので、flymake の「!!」（エラー）と diff-hl の色の帯（git の変更）が
;; 同じ行にあると片方しか見えない。そこで両方ある行は「!!」1 つにまとめ、背景を diff-hl の色にする。
;;   文字 = flymake の色（エラーなら赤）、背景 = diff-hl の帯の色（足した行なら緑）
;; flymake か diff-hl が印を描き直すたびに、まとめ直す。

(defvar my/fringe-merge-color-attribute :foreground
  "diff-hl の帯の色として使う、diff-hl の face の属性（帯は文字色で塗られている）。")

(defvar my/fringe-merge--faces (make-hash-table :test 'equal)
  "(flymake の face . diff-hl の face) → まとめた印の face。テーマを変えたら作り直す。")

(defun my/fringe-merge--spec (overlay)
  "OVERLAY がフリンジに出す印 (left-fringe 絵 face) を返す。フリンジに何も出さなければ nil。"
  (when-let* ((string (overlay-get overlay 'before-string))
              ((stringp string))
              ((> (length string) 0))
              (display (get-text-property 0 'display string))
              (spec (if (consp (car-safe display)) (car display) display)))
    (and (memq (car-safe spec) '(left-fringe right-fringe)) spec)))

(defun my/fringe-merge--fringe-string (side bitmap face)
  "フリンジの SIDE に、BITMAP を FACE で描く before-string。"
  (propertize "!" 'display (list side bitmap face)))

(defun my/fringe-merge--face (flymake-face diff-hl-face)
  "文字が FLYMAKE-FACE、背景が DIFF-HL-FACE の帯の色の face。帯の色が分からなければ nil。"
  (let ((key (cons flymake-face diff-hl-face)))
    (or (gethash key my/fringe-merge--faces)
        (let ((color (face-attribute diff-hl-face my/fringe-merge-color-attribute nil t)))
          (when (stringp color)
            (let ((face (intern (format "my/fringe-merge--%s+%s" flymake-face diff-hl-face))))
              (make-face face)
              (set-face-attribute face nil :inherit (and flymake-face (list flymake-face))
                                  :background color)
              (puthash key face my/fringe-merge--faces)))))))

(defun my/fringe-merge--overlays (property)
  "今のバッファで PROPERTY を持つ overlay。"
  (seq-filter (lambda (overlay) (overlay-get overlay property))
              (overlays-in (point-min) (point-max))))

(defun my/fringe-merge--diff-hl-line-overlay (position side)
  "POSITION の行の頭にある、フリンジの SIDE に描く diff-hl の行の overlay。"
  (let ((bol (save-excursion (goto-char position) (line-beginning-position))))
    (seq-find (lambda (overlay)
                (and (overlay-get overlay 'diff-hl)
                     (not (overlay-get overlay 'diff-hl-hunk))
                     (eq (car-safe (or (overlay-get overlay 'my/fringe-merge-original-spec)
                                       (my/fringe-merge--spec overlay)))
                         side)))
              (overlays-in bol (1+ bol)))))

(defun my/fringe-merge--remember (overlay)
  "OVERLAY の元の before-string を覚えておく（まだなら）。"
  (unless (overlay-get overlay 'my/fringe-merge-original)
    (overlay-put overlay 'my/fringe-merge-original-spec (my/fringe-merge--spec overlay))
    (overlay-put overlay 'my/fringe-merge-original (overlay-get overlay 'before-string))))

(defun my/fringe-merge--restore (overlay)
  "OVERLAY の before-string を、まとめる前に戻す。"
  (when-let* ((original (overlay-get overlay 'my/fringe-merge-original)))
    (overlay-put overlay 'before-string original)
    (overlay-put overlay 'my/fringe-merge-original nil)
    (overlay-put overlay 'my/fringe-merge-original-spec nil)))

(defun my/fringe-merge--merge (flymake-overlay)
  "FLYMAKE-OVERLAY の行に diff-hl の印もあれば、2 つを「!!」1 つにまとめる。"
  (when-let* ((spec (my/fringe-merge--spec flymake-overlay))
              (side (car spec))
              (diff-hl-overlay (my/fringe-merge--diff-hl-line-overlay
                                (overlay-start flymake-overlay) side))
              (diff-hl-spec (or (overlay-get diff-hl-overlay 'my/fringe-merge-original-spec)
                                (my/fringe-merge--spec diff-hl-overlay)))
              (face (my/fringe-merge--face (nth 2 spec) (nth 2 diff-hl-spec))))
    (my/fringe-merge--remember flymake-overlay)
    (my/fringe-merge--remember diff-hl-overlay)
    (overlay-put flymake-overlay 'before-string
                 (my/fringe-merge--fringe-string side (nth 1 spec) face))
    (overlay-put diff-hl-overlay 'before-string nil)))

(defun my/fringe-merge-refresh (&rest _)
  "今のバッファのフリンジの印をまとめ直す。"
  (save-restriction
    (widen)
    (mapc #'my/fringe-merge--restore (my/fringe-merge--overlays 'my/fringe-merge-original))
    (mapc #'my/fringe-merge--merge (my/fringe-merge--overlays 'flymake-overlay))))

(defun my/fringe-merge-forget-faces (&rest _)
  "まとめた印の face を捨てる（テーマの色が変わったときのため）。"
  (clrhash my/fringe-merge--faces))

(with-eval-after-load 'diff-hl
  (advice-add 'diff-hl-update :after #'my/fringe-merge-refresh))
(with-eval-after-load 'flymake
  ;; flymake には印を描いた後のフックがないので、描く関数の後に動かす
  (if (fboundp 'flymake--publish-diagnostics)
      (advice-add 'flymake--publish-diagnostics :after #'my/fringe-merge-refresh)
    (message "fringe-conf: flymake の印を描く関数が見つからないので、diff-hl とまとめません")))
(add-hook 'enable-theme-functions #'my/fringe-merge-forget-faces)
