(require 'powerline)

;; function ################
;; 行数を速く求める ################
;; モードラインは、カーソルを動かすたびに描き直される。そのたびにバッファ全体を count-lines で
;; 数えると、大きなファイルで重くなる（46MB で 1 回 5ms ほど）。
;; そこで、編集のたびに「増えた改行」と「消えた改行」の数だけを足し引きして覚えておく。
;; 覚えた値は、Emacs が文字を変えるたびに増やす番号（buffer-chars-modified-tick）と組にしておき、
;; 番号が合わないとき（足し引きを取りこぼしたかもしれないとき）は今までどおり全体を数え直す。
;; ナローイング中と selective-display が t のときは、count-lines の数え方が変わるので常に count-lines を使う。
;; どの場合も (count-lines (point-max) (point-min)) と同じ値を返す。
(defvar-local my/line-count--newlines nil "バッファ全体の改行の数（覚えている値）。")
(defvar-local my/line-count--tick nil "my/line-count--newlines を覚えたときの buffer-chars-modified-tick。")
(defvar-local my/line-count--removed 0 "これから消される範囲にある改行の数（before-change で数える）。")
(defvar-local my/line-count--in-sync nil "before-change の時点で、覚えた値がバッファと合っていたら t。")
(defvar-local my/line-count--change nil "before-change で知らされた（開始 終了 そのときのバッファの大きさ）。")

(defun my/line-count--newlines-in (beg end)
  "BEG から END までにある改行の数。
narrow-to-region は使わない（使うと Emacs が画面の描き直しの手抜きをやめ、大きなファイルで入力が重くなる）。"
  (let ((n 0))
    (when (< beg end)
      (save-excursion
        (goto-char beg)
        (while (search-forward "\n" end t)
          (setq n (1+ n)))))
    n))

(defvar my/line-count--suspend nil
  "t の間は変わった部分を数えず、あとで数え直す（`transpose-regions' の不具合よけ）。")

;; Emacs 30.2 の transpose-regions は、LEAVE-MARKERS を付けると変更の途中でカーソルの位置が文字の途中を指し、
;; その間に数えると行数を間違えたり止まらなくなったりする。このときは数えずに、あとで全体を数え直す
(defun my/line-count--around-transpose-regions (f &rest args)
  (let ((my/line-count--suspend (or my/line-count--suspend (nth 4 args))))
    (apply f args)))
(advice-add 'transpose-regions :around #'my/line-count--around-transpose-regions)

(defun my/line-count--before-change (beg end)
  ;; 覚えた値を取ったあとに、見ていない文字の変更がなかったか（番号が同じか）を確かめておく
  (setq my/line-count--in-sync (and my/line-count--tick
                                    (not my/line-count--suspend)
                                    (= my/line-count--tick (buffer-chars-modified-tick))))
  (when my/line-count--in-sync
    (setq my/line-count--removed (my/line-count--newlines-in beg end)
          my/line-count--change (list beg end (buffer-size)))))

(defun my/line-count--after-change (_beg _end _len)
  ;; after-change で知らされる範囲は before-change の範囲と違うことがある（subst-char-in-region など）。
  ;; 変わるのは before-change の範囲の中だけと決まっているので、その範囲が今どこまで伸び縮みしたかを
  ;; バッファの大きさの差から求め、そこにある改行を数える
  (if my/line-count--in-sync
      (pcase-let ((`(,b ,e ,size) my/line-count--change))
        ;; 消えた改行を引き、入った改行を足す
        (setq my/line-count--newlines (+ my/line-count--newlines
                                         (my/line-count--newlines-in b (+ e (- (buffer-size) size)))
                                         (- my/line-count--removed))
              my/line-count--tick (buffer-chars-modified-tick)))
    ;; 取りこぼしたかもしれない → 覚えた値を捨て、次に表示するときに数え直す
    (setq my/line-count--tick nil))
  (setq my/line-count--in-sync nil))

(defun my/buffer-line-count ()
  "(count-lines (point-max) (point-min)) と同じ値を、できるだけ数え直さずに返す。"
  (if (or (buffer-narrowed-p) (eq selective-display t))
      (count-lines (point-max) (point-min))
    (unless (eql my/line-count--tick (buffer-chars-modified-tick))
      ;; ナローイングしていないので、point-max までの行番号から全体の改行の数がわかる
      (setq my/line-count--newlines (1- (line-number-at-pos (point-max)))
            my/line-count--tick (buffer-chars-modified-tick))
      (add-hook 'before-change-functions #'my/line-count--before-change nil t)
      (add-hook 'after-change-functions #'my/line-count--after-change nil t))
    ;; 最後の行が改行で終わっていなければ、その行も 1 行に数える（count-lines と同じ）
    (+ my/line-count--newlines
       (if (and (> (point-max) (point-min)) (/= (char-before (point-max)) ?\n)) 1 0))))

;; リージョンの行数も、範囲とバッファが前と同じなら覚えた値を使う
(defvar-local my/region-line-count--cache nil "(開始 終了 tick 行数)。")

(defun my/region-line-count (beg end)
  "(count-lines BEG END) と同じ値。"
  ;; set-buffer-multibyte は tick を変えずに中身の区切りを変えるので、それも覚えておく
  (let ((key (list beg end (buffer-chars-modified-tick) (buffer-narrowed-p) selective-display
                   enable-multibyte-characters)))
    (if (equal key (butlast my/region-line-count--cache))
        (car (last my/region-line-count--cache))
      (let ((n (count-lines beg end)))
        (setq my/region-line-count--cache (append key (list n)))
        n))))

;; リージョンの情報表示
(defun count-lines-and-chars ()
  (if (region-active-p)
      (format "[%3d:%4d]"
              (my/region-line-count (region-beginning) (region-end))
              (- (region-end) (region-beginning)))
    ""))

(defun make/set-face (face-name fg-color bg-color weight)
  (make-face face-name)
  (set-face-attribute face-name nil
                      :foreground fg-color
                      :background bg-color
                      ;; :box bg1
                      :box 'nil
                      :weight weight)
  )

(defun tabbar-mode-line-groups ()
  (let ((ctab (tabbar-current-tabset t)))
    (mapconcat (lambda (elm)
                 (if (string= ctab elm)
                     (concat "[" elm "]")
                   elm))
               (tabbar-get-all-group-name) " ")))

;; powerline setting ################
;; buffer name
(set-face-attribute 'mode-line-buffer-id nil
                    :foreground "#acabad")

(defun powerline-my-theme ()
  "Setup the my mode-line."
  (interactive)
  (setq powerline-current-separator 'utf-8)
  (setq-default mode-line-format
                '("%e"
                  (:eval
                   (let* ((active (powerline-selected-window-active))
                          (mode-line (if active 'mode-line 'mode-line-inactive))
                          ;; face1, face2
                          (face1 (if active 'active-bar1 'inactive-bar1))
                          (face2 (if active 'active-arrow1 'inactive-arrow1))
                          ;; face3, face4
                          (face3 (if active 'active-bar2 'inactive-bar2))
                          (face4 (if active 'active-arrow2 'inactive-arrow2))
                          ;; face5, face6
                          (face5 (if active 'active-bar3 'inactive-bar3))
                          (face6 (if active 'active-arrow3 'inactive-arrow3))
                          (separator-left (intern (format "powerline-%s-%s" (powerline-current-separator) (car powerline-default-separator-dir))))
                          (separator-right (intern (format "powerline-%s-%s" powerline-default-separator (cdr powerline-default-separator-dir))))

                          (lhs (list (powerline-raw " " face1)
                                     (powerline-raw mode-line-mule-info face1)
                                     (powerline-raw mode-line-modified face1)
                                     ;; (powerline-raw mode-line-frame-identification face1)
                                     ;; (powerline-raw mode-line-buffer-identification face1)

                                     ;; buffer name
                                     ;; (powerline-raw (buffer-name) face1)
                                     (powerline-raw " " face1)
                                     (funcall separator-left face1 face2)

                                     ;; 行数 or ページ数
                                     (if (eq major-mode 'pdf-view-mode)
                                         (powerline-raw (format " (%s/%s) " (pdf-view-current-page) (pdf-cache-number-of-pages)) face3)
                                       (powerline-raw (concat (format " %d " (my/buffer-line-count)) "(%l,%c) ") face3)
                                       )
                                     ;; for pdf-tools isearch
                                     ;; (if pdf-isearch-current-matches
                                     ;; (powerline-raw (format "%s matches in this page" (length pdf-isearch-current-matches)) face3)
                                     ;; )
                                     (funcall separator-left face3 face4)

                                     ;; tabbar groups
                                     (powerline-raw  (tabbar-mode-line-groups) face5)
                                     (powerline-raw " " face5)
                                     (powerline-raw (count-lines-and-chars) face5)
                                     ))
                          (rhs (list(powerline-raw " " face4)
                                    (powerline-raw mode-line-process face5)
                                    (powerline-raw minor-mode-alist face5)
                                    (powerline-raw " " face4)
                                    (funcall separator-right face4 face3)
                                    (powerline-raw " " face3)
                                    (powerline-raw mode-name face3)
                                    (powerline-raw "    " face3)
                                    ))
                          )
                     (concat (powerline-render lhs)
                             (powerline-fill face5 (powerline-width rhs))
                             (powerline-render rhs)))))))

;; my-color ################
(let ((bg1 "#5c4c79")                   ; purple
      (fg1 "#acabad")
      (bg2 "#212125")                   ; black
      (fg2 "#b1b1b1"))
  ;; face1, face2
  (make/set-face 'active-bar1 fg1 bg1 'bold)
  (make/set-face 'inactive-bar1 fg2 bg2 'bold)
  (make/set-face 'active-arrow1 bg1 bg2 'bold)
  (make/set-face 'inactive-arrow1 bg2 bg2 'bold)

  ;; face3, face4
  (make/set-face 'active-bar2 fg2 bg2 'normal)
  (make/set-face 'inactive-bar2 fg2 bg2 'normal)
  (make/set-face 'active-arrow2 bg2 bg1 'normal)
  (make/set-face 'inactive-arrow2 bg1 bg2 'normal)

  ;; face5, face6
  (make/set-face 'active-bar3 fg1 bg1 'normal)
  (make/set-face 'inactive-bar3 fg2 bg2 'normal)
  (make/set-face 'active-arrow3 bg1 bg2 'normal)
  (make/set-face 'inactive-arrow3 bg2 bg2 'normal))

;; set powerline
(powerline-my-theme)
