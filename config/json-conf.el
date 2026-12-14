;;; -*- lexical-binding: t -*-
;; JSON ################
;; JSON は web-mode だと開くときにファイル全体に色を付けて遅い（46MB で 17 秒、改行のない JSON は固まる）。
;; Emacs 標準の js-json-mode にする（インデント幅は js-mode.el の js-indent-level）
(defconst my/json-modes '(js-json-mode json-mode json-ts-mode)
  "JSON のメジャーモード（Copilot を止める判定などで使う）。")

(add-to-list 'auto-mode-alist '("\\.json\\'" . js-json-mode))

;; 整形 ################
;; C-c C-f で、JSON を改行とインデントを付けて読みやすくする（改行のない大きい JSON 向け）。
;; jq を使う（16MB で 0.4 秒。Emacs 標準の整形はとても遅い）。jq がないか古いときは Emacs 標準で整形する。
;; so-long-mode で開いた JSON（Emacs 29 では 1 行がとても長いとそうなる）は、整形したら js-json-mode に戻す。
;; C-/ で元に戻せる。ただし大きいと元に戻す記録を取れないので、保存する前に M-x revert-buffer で戻す
(defvar my/json-format-program "jq" "JSON を整形するコマンド。")
(defvar my/json-format-min-version '(1 7)
  "使う jq の最低の版。1.6 以前は大きい数や細かい小数を丸めてしまう（例: 12345678901234567890）。")
(defvar my/json-format-max-indent 7 "jq の --indent に渡せる最大の幅。")

(defvar my/json--jq-version 'unknown "調べた jq の版（数のリスト）。調べていなければ `unknown'、なければ nil。")

(defun my/json--parse-version (text)
  "「jq-1.7.1」のような TEXT から版を (1 7 1) の形で返す。読めなければ nil。"
  (when (and text (string-match "\\([0-9]+\\(?:\\.[0-9]+\\)*\\)" text))
    (mapcar #'string-to-number (split-string (match-string 1 text) "\\."))))

(defun my/json--jq-version ()
  "jq の版（数のリスト）。ないか読めなければ nil。一度だけ調べる。"
  (when (eq my/json--jq-version 'unknown)
    (setq my/json--jq-version
          (and (executable-find my/json-format-program)
               (my/json--parse-version
                (car (ignore-errors (process-lines my/json-format-program "--version")))))))
  my/json--jq-version)

(defun my/json--version>= (a b)
  "版 A が版 B 以上なら t（足りない桁は 0 とみなす）。"
  (let ((result 'equal))
    (while (and (eq result 'equal) (or a b))
      (let ((x (or (pop a) 0)) (y (or (pop b) 0)))
        (cond ((< x y) (setq result nil))
              ((> x y) (setq result t)))))
    (and result t)))

(defun my/json--jq-usable-p ()
  "数を変えずに整形できる jq があれば t。"
  (let ((version (my/json--jq-version)))
    (and version (my/json--version>= version my/json-format-min-version))))

(defun my/json--indent-width ()
  "整形に使うインデント幅（js-json-mode と同じ `js-indent-level'）。"
  (max 0 (min my/json-format-max-indent (if (boundp 'js-indent-level) js-indent-level 2))))

(defun my/json-buffer-p ()
  "今のバッファが JSON なら t（so-long-mode で開いた JSON も含む）。"
  (and (or (apply #'derived-mode-p my/json-modes)
           (and (derived-mode-p 'so-long-mode)
                (memq (so-long-original 'major-mode) my/json-modes))
           (and buffer-file-name (string-match-p "\\.json\\'" buffer-file-name)))
       t))

(defun my/json--format-with-jq ()
  "バッファ全体を jq で整形する。失敗したら、バッファは変えずに jq のエラーを出す。"
  (let ((out (generate-new-buffer " *json-format*"))
        (err (my/make-temp-file "json-format-err-")))
    (unwind-protect
        (let* ((coding-system-for-read 'utf-8)
               (coding-system-for-write 'utf-8)
               (status (call-process-region (point-min) (point-max) my/json-format-program nil
                                            (list out err) nil
                                            "--indent" (number-to-string (my/json--indent-width)) ".")))
          (if (eq status 0)
              (my/json--replace-buffer out)
            (user-error "JSON を整形できませんでした: %s"
                        (string-trim (with-temp-buffer (insert-file-contents err) (buffer-string))))))
      (kill-buffer out)
      (delete-file err))))

(defun my/json--format-with-emacs ()
  "バッファ全体を Emacs 標準の機能で整形する（遅い）。"
  (message "%s が見つからないか古いので、Emacs で整形します（大きいと時間がかかります）" my/json-format-program)
  (let ((json-encoding-default-indentation (make-string (my/json--indent-width) ?\s)))
    (json-pretty-print-buffer)))

(defun my/json--replace-buffer (source)
  "バッファの中身を SOURCE の中身にする。カーソルはファイルの同じ割合のあたりに置く。"
  (let ((ratio (/ (float (- (point) (point-min))) (max 1 (- (point-max) (point-min))))))
    (erase-buffer)
    (insert-buffer-substring source)
    (goto-char (+ (point-min) (truncate (* ratio (- (point-max) (point-min))))))
    (beginning-of-line)))

(defun my/json--undoable-p ()
  "整形を C-/ で戻せる大きさなら t。
Emacs は 1 回の操作の元に戻す記録が `undo-outer-limit' を超えると、警告を出して記録を捨てる
（整形は、元の中身を消して、それより大きい中身を入れるので、記録はバッファの 3 倍ほどになる）。"
  (or (null undo-outer-limit)
      (< (* 3 (buffer-size)) undo-outer-limit)))

(defun my/json--format ()
  "jq か Emacs 標準の機能でバッファ全体を整形する。"
  (if (my/json--jq-usable-p) (my/json--format-with-jq) (my/json--format-with-emacs)))

(defun my/json--writable-p ()
  "書き換えてよいバッファなら t。
so-long-mode は読み取り専用にするので、そのときは so-long-mode にする前が読み取り専用だったかで決める。"
  (not (if (derived-mode-p 'so-long-mode)
           (so-long-original 'buffer-read-only)
         buffer-read-only)))

(defun my/json-format-buffer ()
  "JSON のバッファ全体を、改行とインデントを付けて読みやすくする。"
  (interactive)
  (unless (my/json-buffer-p)
    (user-error "JSON のバッファではありません"))
  (unless (my/json--writable-p)
    (barf-if-buffer-read-only))
  (let ((from-so-long (derived-mode-p 'so-long-mode))
        (inhibit-read-only t))
    (if (my/json--undoable-p)
        (my/json--format)
      ;; 大きいときは元に戻す記録を取らない（取っても捨てられ、大きな警告が出る）
      (let ((buffer-undo-list t))
        (my/json--format))
      (message "大きいので C-/ では戻せません。保存する前なら M-x revert-buffer で元に戻せます"))
    (when from-so-long
      (so-long-revert))))

(defvar js-json-mode-map)               ; js.el で定義される
(with-eval-after-load 'js
  (define-key js-json-mode-map (kbd "C-c C-f") #'my/json-format-buffer))
(with-eval-after-load 'so-long
  (define-key so-long-mode-map (kbd "C-c C-f") #'my/json-format-buffer))
