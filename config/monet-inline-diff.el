;;; -*- lexical-binding: t -*-
;; Claude の変更案を、元のファイルのバッファの中に出す ################
;; Git の差分のように、消える行（赤・フリンジに -）と増える行（緑・フリンジに +）を元のバッファに並べ、
;; 1 行ずつ、または塊ごとに反映するかを選んでから Claude に返す
;;
;; キー（変更案を表示している間だけ。バッファは読み取り専用）
;;   y / Y       : カーソルの行 / 塊を反映する
;;   n / N       : カーソルの行 / 塊を元のままにする
;;   TAB / S-TAB : 次 / 前の塊へ
;;   C-c C-c     : 確定して Claude に返す（まだ選んでいない行は元のまま）
;;   q           : 全部取り消す
;;   e           : 手で直す（読み取り専用を外す。直し終えたら C-c C-c）
;;
;; 新しいファイル・保存していない変更があるファイルは、別バッファの +/- 表示（monet-simple-diff-tool）にする

(require 'smerge-mode)                  ; 行の中で変わる文字を探すのに使う

;; 見た目 ################
(defface my/inline-diff-removed '((t :background "#6b2e33" :extend t))
  "消える行の色。")
(defface my/inline-diff-added '((t :background "#2e5a34" :extend t))
  "増える行の色。")
;; 行の中で実際に変わる文字は、さらに濃くする（文字の色はそのまま）
(defface my/inline-diff-refined-removed '((t :background "#a8424a"))
  "消える行の中で、実際に消える文字の色。")
(defface my/inline-diff-refined-added '((t :background "#3f8a47"))
  "増える行の中で、実際に増える文字の色。")
(defface my/inline-diff-fringe-removed '((t :foreground "#ff6b6b"))
  "フリンジの - の色。")
(defface my/inline-diff-fringe-added '((t :foreground "#7ee787"))
  "フリンジの + の色。")

(define-fringe-bitmap 'my/inline-diff-minus
  [#b00000000
   #b00000000
   #b00000000
   #b01111110
   #b01111110
   #b00000000
   #b00000000
   #b00000000]
  nil nil 'center)
(define-fringe-bitmap 'my/inline-diff-plus
  [#b00011000
   #b00011000
   #b00011000
   #b11111111
   #b11111111
   #b00011000
   #b00011000
   #b00011000]
  nil nil 'center)

;; 状態 ################
(defvar-local my/inline-diff--context nil
  "変更案を表示しているバッファの状態（alist）。")

(defvar my/inline-diff-mode-map
  (let ((m (make-sparse-keymap)))
    (define-key m "y" #'my/inline-diff-apply-line)
    (define-key m "Y" #'my/inline-diff-apply-hunk)
    (define-key m "n" #'my/inline-diff-reject-line)
    (define-key m "N" #'my/inline-diff-reject-hunk)
    (define-key m (kbd "TAB") #'my/inline-diff-next-hunk)
    (define-key m (kbd "<backtab>") #'my/inline-diff-prev-hunk)
    (define-key m (kbd "C-c C-c") #'my/inline-diff-finish)
    (define-key m "q" #'my/inline-diff-quit)
    (define-key m "e" #'my/inline-diff-edit)
    m))

(define-minor-mode my/inline-diff-mode
  "Claude の変更案を元のバッファの中で選ぶモード。"
  :lighter " Claude差分"
  :keymap my/inline-diff-mode-map)

;; 差分を作って並べる ################
(defun my/inline-diff--lines (old new)
  "OLD と NEW の差分を、(種類 . 行) の並びで返す。種類は same / removed / added。"
  (let ((old-file (my/make-temp-file "claude-old"))
        (new-file (my/make-temp-file "claude-new"))
        (nl (lambda (s) (if (string-suffix-p "\n" s) s (concat s "\n")))))
    (unwind-protect
        (progn
          (with-temp-file old-file (insert (funcall nl old)))
          (with-temp-file new-file (insert (funcall nl new)))
          (with-temp-buffer
            (call-process "diff" nil t nil
                          "--unchanged-line-format= %L"
                          "--old-line-format=-%L"
                          "--new-line-format=+%L"
                          old-file new-file)
            (goto-char (point-min))
            (let (lines)
              (while (not (eobp))
                (let ((kind (pcase (char-after) (?- 'removed) (?+ 'added) (_ 'same))))
                  (push (cons kind (buffer-substring-no-properties
                                    (1+ (point)) (line-beginning-position 2)))
                        lines))
                (forward-line 1))
              (nreverse lines))))
      (delete-file old-file)
      (delete-file new-file))))

(defun my/inline-diff--insert (lines)
  "LINES を今のバッファに入れ、変わる行に印（オーバーレイ）を付ける。"
  (let ((hunk 0) (prev 'same) removed added)
    (dolist (l lines)
      (let ((kind (car l)) (beg (point)))
        (insert (cdr l))
        (when (and (not (eq kind 'same)) (eq prev 'same))
          (setq hunk (1+ hunk)))
        (unless (eq kind 'same)
          (let ((ov (make-overlay beg (point))))
            (overlay-put ov 'my/inline-diff kind)
            (overlay-put ov 'my/inline-diff-hunk hunk)
            (overlay-put ov 'evaporate t)
            (overlay-put ov 'face (if (eq kind 'removed) 'my/inline-diff-removed 'my/inline-diff-added))
            (overlay-put ov 'before-string
                         (propertize " " 'display
                                     (if (eq kind 'removed)
                                         '(left-fringe my/inline-diff-minus my/inline-diff-fringe-removed)
                                       '(left-fringe my/inline-diff-plus my/inline-diff-fringe-added))))
            (if (eq kind 'removed) (push ov removed) (push ov added))))
        ;; 塊が終わったら、消える行と増える行を比べて、実際に変わる文字に色を付ける
        (when (and (eq kind 'same) (not (eq prev 'same)))
          (my/inline-diff--refine removed added)
          (setq removed nil added nil))
        (setq prev kind)))
    (my/inline-diff--refine removed added)))

(defun my/inline-diff--refine (removed added)
  (when (and removed added)
    (let ((r (sort removed (lambda (a b) (< (overlay-start a) (overlay-start b)))))
          (a (sort added (lambda (a b) (< (overlay-start a) (overlay-start b))))))
      (ignore-errors
        (smerge-refine-regions (overlay-start (car r)) (overlay-end (car (last r)))
                               (overlay-start (car a)) (overlay-end (car (last a)))
                               nil nil
                               '((face . my/inline-diff-refined-removed) (my/inline-diff-refine . t))
                               '((face . my/inline-diff-refined-added) (my/inline-diff-refine . t)))))))

;; Monet から呼ばれる ################
(defun my/inline-diff-tool (old-file-path new-file-path new-file-contents on-accept on-quit &optional session)
  "Monet の差分表示。元のバッファの中に変更案を出す。"
  (let ((buf (and (file-exists-p old-file-path)
                  (find-file-noselect old-file-path))))
    (if (or (null buf)
            (buffer-modified-p buf)
            (buffer-local-value 'my/inline-diff--context buf))
        ;; 元のバッファに出せないときは別バッファの +/- 表示
        (let ((ctx (monet-simple-diff-tool old-file-path new-file-path new-file-contents
                                           on-accept on-quit session)))
          (cons '(my/inline-diff-fallback . t) ctx))
      (let* ((original (with-current-buffer buf
                         (buffer-substring-no-properties (point-min) (point-max))))
             (ctx (list (cons 'buffer buf)
                        (cons 'original original)
                        (cons 'new-contents new-file-contents)
                        (cons 'on-accept on-accept)
                        (cons 'on-quit on-quit)
                        (cons 'point (with-current-buffer buf (point)))
                        (cons 'read-only (buffer-local-value 'buffer-read-only buf)))))
        (with-current-buffer buf
          (let ((inhibit-read-only t)
                (buffer-undo-list t))
            (erase-buffer)
            (my/inline-diff--insert (my/inline-diff--lines original new-file-contents)))
          (setq my/inline-diff--context ctx)
          (my/inline-diff-mode 1)
          (setq buffer-read-only t)
          (goto-char (point-min))
          (my/inline-diff--goto-change 1))
        ;; Claude のバッファとは別のウィンドウに出して選ぶ
        (let ((win (display-buffer buf '((display-buffer-reuse-window
                                          display-buffer-use-some-window)
                                         (inhibit-same-window . t)))))
          (when win
            (select-window win)
            (recenter)))
        (message "Claude の変更案: y/Y 行/塊を反映  n/N 行/塊は元のまま  TAB 次の塊  C-c C-c 確定  q 取り消し")
        ctx))))

(defun my/inline-diff--restore (ctx)
  "変更案を出す前の中身に戻す。"
  (let ((buf (alist-get 'buffer ctx)))
    (when (buffer-live-p buf)
      (with-current-buffer buf
        (when my/inline-diff--context
          (remove-overlays (point-min) (point-max) 'my/inline-diff-refine t)
          (dolist (ov (my/inline-diff--overlays (point-min) (point-max)))
            (delete-overlay ov))
          (let ((inhibit-read-only t)
                (buffer-undo-list t))
            (erase-buffer)
            (insert (alist-get 'original ctx)))
          (my/inline-diff-mode -1)
          (setq buffer-read-only (alist-get 'read-only ctx))
          (set-buffer-modified-p nil)
          (goto-char (min (alist-get 'point ctx) (point-max)))
          (setq my/inline-diff--context nil))))))

(defun my/inline-diff-cleanup-tool (ctx)
  "Monet が差分を閉じるときに呼ぶ。"
  (if (alist-get 'my/inline-diff-fallback ctx)
      (monet-simple-diff-cleanup-tool (cdr ctx))
    (my/inline-diff--restore ctx)))

;; 行・塊を探す ################
(defun my/inline-diff--ctx ()
  (or my/inline-diff--context (user-error "Claude の変更案を表示していません")))

(defun my/inline-diff--overlays (beg end)
  "BEG〜END にある、まだ選んでいない行の印を、前から順に返す。"
  (sort (seq-filter (lambda (ov) (overlay-get ov 'my/inline-diff))
                    (overlays-in beg end))
        (lambda (a b) (< (overlay-start a) (overlay-start b)))))

(defun my/inline-diff--line-overlay ()
  (or (car (my/inline-diff--overlays (line-beginning-position)
                                     (min (point-max) (1+ (line-beginning-position)))))
      (user-error "この行は変わりません")))

(defun my/inline-diff--hunk-overlays ()
  (let ((hunk (overlay-get (my/inline-diff--line-overlay) 'my/inline-diff-hunk)))
    (seq-filter (lambda (ov) (eql (overlay-get ov 'my/inline-diff-hunk) hunk))
                (my/inline-diff--overlays (point-min) (point-max)))))

(defun my/inline-diff--goto-change (dir)
  "DIR が 1 なら次、-1 なら前の、まだ選んでいない行へ移る。見つからなければ nil。"
  (let* ((ovs (my/inline-diff--overlays (point-min) (point-max)))
         (here (line-beginning-position))
         (target (if (> dir 0)
                     (seq-find (lambda (ov) (>= (overlay-start ov) here)) ovs)
                   (car (last (seq-filter (lambda (ov) (< (overlay-start ov) here)) ovs))))))
    (when target
      (goto-char (overlay-start target))
      t)))

(defun my/inline-diff--goto-hunk (dir)
  "DIR が 1 なら次、-1 なら前の塊の先頭へ移る。見つからなければ nil。"
  (let* ((cur (car (my/inline-diff--overlays (line-beginning-position)
                                             (min (point-max) (1+ (line-beginning-position))))))
         (hunk (and cur (overlay-get cur 'my/inline-diff-hunk)))
         (ovs (seq-remove (lambda (ov) (eql (overlay-get ov 'my/inline-diff-hunk) hunk))
                          (my/inline-diff--overlays (point-min) (point-max))))
         (here (point))
         (target (if (> dir 0)
                     (seq-find (lambda (ov) (> (overlay-start ov) here)) ovs)
                   (let ((prev (car (last (seq-filter (lambda (ov) (< (overlay-start ov) here)) ovs)))))
                     (and prev
                          (seq-find (lambda (ov) (eql (overlay-get ov 'my/inline-diff-hunk)
                                                      (overlay-get prev 'my/inline-diff-hunk)))
                                    ovs))))))
    (when target
      (goto-char (overlay-start target))
      t)))

;; 選ぶ ################
(defun my/inline-diff--decide (ov apply)
  "OV の行を決める。APPLY が non-nil なら反映、nil なら元のまま。"
  (let ((inhibit-read-only t)
        (kind (overlay-get ov 'my/inline-diff))
        (beg (overlay-start ov))
        (end (overlay-end ov)))
    (if (eq (eq kind 'removed) (and apply t))
        ;; 反映する消える行・元のままにする増える行は、行ごと消す
        (delete-region beg end)
      ;; 反映する増える行・元のままにする消える行は、ふつうの行にする
      (remove-overlays beg end 'my/inline-diff-refine t)
      (delete-overlay ov))))

(defun my/inline-diff--after-decide ()
  (if (my/inline-diff--overlays (point-min) (point-max))
      (my/inline-diff--goto-change 1)
    (message "全部選びました。C-c C-c で確定、q で取り消し")))

(defun my/inline-diff-apply-line ()
  "カーソルの行を反映する。"
  (interactive)
  (my/inline-diff--ctx)
  (my/inline-diff--decide (my/inline-diff--line-overlay) t)
  (my/inline-diff--after-decide))

(defun my/inline-diff-reject-line ()
  "カーソルの行を元のままにする。"
  (interactive)
  (my/inline-diff--ctx)
  (my/inline-diff--decide (my/inline-diff--line-overlay) nil)
  (my/inline-diff--after-decide))

(defun my/inline-diff-apply-hunk ()
  "カーソルのある塊を反映する。"
  (interactive)
  (my/inline-diff--ctx)
  (dolist (ov (my/inline-diff--hunk-overlays))
    (my/inline-diff--decide ov t))
  (my/inline-diff--after-decide))

(defun my/inline-diff-reject-hunk ()
  "カーソルのある塊を元のままにする。"
  (interactive)
  (my/inline-diff--ctx)
  (dolist (ov (my/inline-diff--hunk-overlays))
    (my/inline-diff--decide ov nil))
  (my/inline-diff--after-decide))

(defun my/inline-diff-next-hunk ()
  "次の塊へ。"
  (interactive)
  (unless (my/inline-diff--goto-hunk 1)
    (message "最後の塊です")))

(defun my/inline-diff-prev-hunk ()
  "前の塊へ。"
  (interactive)
  (unless (my/inline-diff--goto-hunk -1)
    (message "最初の塊です")))

(defun my/inline-diff-edit ()
  "読み取り専用を外して手で直せるようにする。"
  (interactive)
  (my/inline-diff--ctx)
  (setq buffer-read-only nil)
  (message "手で直せます。直し終えたら C-c C-c で確定（y/n などのキーは C-x C-q で読み取り専用に戻すと使えます）"))

;; 終える ################
(defun my/inline-diff--final-text ()
  "今の内容から、まだ選んでいない増える行を除いた文字列（＝選ばなかった行は元のまま）。"
  (let ((pos (point-min)) (parts nil))
    (dolist (ov (my/inline-diff--overlays (point-min) (point-max)))
      (when (eq (overlay-get ov 'my/inline-diff) 'added)
        (push (buffer-substring-no-properties pos (overlay-start ov)) parts)
        (setq pos (overlay-end ov))))
    (push (buffer-substring-no-properties pos (point-max)) parts)
    (apply #'concat (nreverse parts))))

(defun my/inline-diff-finish ()
  "選んだ内容で確定して Claude に返す。まだ選んでいない行は元のままにする。"
  (interactive)
  (let* ((ctx (my/inline-diff--ctx))
         (final (my/inline-diff--final-text)))
    ;; 比べるために足した最後の改行を、元に合わせて戻す
    (when (and (string-suffix-p "\n" final)
               (not (string-suffix-p "\n" (alist-get 'original ctx)))
               (not (string-suffix-p "\n" (alist-get 'new-contents ctx))))
      (setq final (string-remove-suffix "\n" final)))
    (if (string= final (alist-get 'original ctx))
        ;; 何も反映しなかったら、取り消しと同じにする
        (my/inline-diff-quit)
      ;; バッファは元に戻しておき、Claude がファイルを書き換えたら自動で読み直す（global-auto-revert-mode）
      (my/inline-diff--restore ctx)
      (funcall (alist-get 'on-accept ctx) final))))

(defun my/inline-diff-quit ()
  "全部取り消す。"
  (interactive)
  (let ((ctx (my/inline-diff--ctx)))
    (my/inline-diff--restore ctx)
    (funcall (alist-get 'on-quit ctx))))
