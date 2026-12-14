;;; -*- lexical-binding: t -*-
;; 環境ごとに違うもの ################
;; OS やマシンで変わるパス・コマンド・フォントはここにまとめる。
;; マシンごとに変えたいときは ~/.emacs.d/local.el に setq で書く（git には入れない。local.el.example を参照）。
;; local.el はこのファイルより先に読み込むので、defvar の値より local.el の値が優先される。

(defconst my/mac-p (eq system-type 'darwin) "macOS なら t。")
(defconst my/linux-p (eq system-type 'gnu/linux) "Linux なら t。")

;; 名前とメールアドレス ################
;; 雛形の %name% / %mail%、org の #+AUTHOR / #+EMAIL などに入る（Emacs の user-full-name / user-mail-address に入れる）
(defvar my/full-name "Yusuke Nagata" "自分の名前。")
(defvar my/mail-address "nyukke415@gmail.com" "自分のメールアドレス。")
(setq user-full-name my/full-name
      user-mail-address my/mail-address)

;; ファイル・フォルダ
(defvar my/note-file "~/note.org"
  "F8 で開くメモのファイル。")

(defvar my/temp-directory temporary-file-directory
  "この設定で作る一時ファイルを置くフォルダ。
プレビューのページや、貼り付けた画像の途中のファイルなどを置く。
既定は OS の一時フォルダ（`temporary-file-directory'）。
Linux は /tmp、Mac はユーザーごとの /var/folders/…。")

(defun my/temp-directory ()
  "`my/temp-directory' の絶対パス（末尾に /）。なければ作る。"
  (let ((dir (file-name-as-directory (expand-file-name my/temp-directory))))
    (make-directory dir t)
    dir))

(defun my/make-temp-file (prefix &optional dir-flag suffix)
  "`my/temp-directory' に一時ファイルを作る（引数は `make-temp-file' と同じ）。"
  (let ((temporary-file-directory (my/temp-directory)))
    (make-temp-file prefix dir-flag suffix)))

;; 外部コマンド
(defvar my/open-command
  (cond (my/mac-p "open")
        (t "xdg-open"))
  "ファイルを OS の既定のアプリで開くコマンド（dired の z、PDF の z）。")

(defvar my/file-manager-command
  (cond (my/mac-p "open")              ; フォルダを渡すと Finder で開く
        ((executable-find "nautilus") "nautilus")
        (t "xdg-open"))
  "フォルダをファイルマネージャーで開くコマンド（dired の E）。")

(defvar my/processing-dir "/opt/processing-3.5.3/"
  "Processing を入れたフォルダ（processing-java があるところ）。")

;; フォント（入っていれば使い、なければ既定のまま）
(defvar my/font-family "M+1VM+IPAG circle"
  "メインのフォント。")

(defvar my/font-height
  (cond (my/mac-p 150)                  ; Mac は同じ数字でも小さく見える
        (t 105))
  "文字の大きさ（1/10 ポイント。105 なら 10.5 ポイント）。")

;; ウィンドウ（フレーム）
(defvar my/frame-parameters '((width . 80))
  "ウィンドウの大きさと位置（`default-frame-alist' の形）。
width・height は文字数、top・left は画面の端からのピクセル。
例: \='((width . 120) (height . 50) (top . 0) (left . 0))")

(defun my/open-with-os (file)
  "FILE を OS の既定のアプリで開く。"
  (call-process my/open-command nil 0 nil (expand-file-name file))
  (message "opened %s" file))

;; macOS ################
(when my/mac-p
  ;; Mac のファイル名（濁点が分かれた形式）を普通の文字として扱う
  ;; utf-8-hfs は ucs-normalize で定義される（Emacs によっては最初から読み込まれていない）
  (require 'ucs-normalize)
  (set-file-name-coding-system 'utf-8-hfs)
  ;; Finder などから開いたファイルを新しいフレームでなく今のフレームで開く
  (setq ns-pop-up-frames nil)
  ;; Dock や Finder から起動した Emacs はシェルの PATH を引き継がないので、ログインシェルから取り込む
  ;; （npm で ~/.local に入れた pyright・textlint・copilot-language-server を見つけるため）
  (when (memq window-system '(mac ns))
    (use-package exec-path-from-shell
      :ensure t
      :config
      (exec-path-from-shell-initialize)))
  ;; dired の削除はゴミ箱（~/.Trash）へ
  (setq trash-directory "~/.Trash")
  ;; macOS の ls は GNU の長いオプションを使えない（dired は ls-lisp を使うので念のため）
  (setq dired-use-ls-dired nil))

;; クリップボードの画像 ################
(defvar my/clipboard-image-commands
  '((:program "pngpaste" :args ("-") :install "Mac: brew install pngpaste")
    (:program "wl-paste" :args ("--no-newline" "--type" "image/png") :env "WAYLAND_DISPLAY"
     :types-args ("--list-types") :install "Wayland: wl-clipboard")
    (:program "xclip" :args ("-selection" "clipboard" "-t" "image/png" "-o") :env "DISPLAY"
     :types-args ("-selection" "clipboard" "-t" "TARGETS" "-o") :install "X11: xclip"))
  "クリップボードの PNG 画像を標準出力に出すコマンド。上から順に、使えるものを使う。
:env があれば、その環境変数があるとき（そのウィンドウシステムで動いているとき）だけ使う。
:types-args は、クリップボードに入っている種類を 1 行ずつ出す引数（端末の Emacs で使う）。
:install は、見つからないときに出す入れ方。")

(defvar my/clipboard-image-type-regexp
  (rx bos (or "image/" "public.png" "public.tiff" "public.jpeg" "PNG" "TIFF" "NSTIFFPboardType"))
  "クリップボードの種類のうち、画像を表すもの（Linux は image/png など、Mac は public.png など）。")

(defvar my/clipboard-text-type-regexp
  (rx bos (or "UTF8_STRING" "STRING" "TEXT" "COMPOUND_TEXT" "text/plain"
              "public.utf8-plain-text" "public.plain-text" "NSStringPboardType"))
  "クリップボードの種類のうち、文字を表すもの。")

(defun my/clipboard-image--usable-p (command)
  "COMMAND（`my/clipboard-image-commands' の 1 つ）が今使えるなら t。"
  (and (executable-find (plist-get command :program))
       (let ((env (plist-get command :env))) (or (null env) (getenv env)))))

(defun my/clipboard-image-command-available ()
  "今使える、クリップボードの画像を取り出すコマンド。なければ nil。"
  (seq-find #'my/clipboard-image--usable-p my/clipboard-image-commands))

(defun my/clipboard-image-command ()
  "今使える、クリップボードの画像を取り出すコマンド。なければエラー。"
  (or (my/clipboard-image-command-available)
      (user-error "クリップボードの画像を取り出すコマンドがありません（%s）"
                  (mapconcat (lambda (c) (plist-get c :install)) my/clipboard-image-commands "、"))))

(defun my/clipboard-image-save (file)
  "クリップボードの PNG 画像を FILE に保存する。保存できたら t、画像がなければ nil（FILE は残さない）。"
  (let* ((command (my/clipboard-image-command))
         (status (apply #'call-process (plist-get command :program) nil
                        (list (list :file file) nil) ; エラーの文はファイルに混ぜない
                        nil (plist-get command :args))))
    (if (and (eq status 0) (file-exists-p file)
             (> (file-attribute-size (file-attributes file)) 0))
        t
      (when (file-exists-p file) (delete-file file))
      nil)))

;; クリップボードに入っている種類を調べる。GUI の Emacs は自分で、端末の Emacs はコマンドで調べる
(defun my/clipboard--types-from-gui ()
  "GUI の Emacs で、クリップボードの種類の名前のリストを返す。分からなければ nil。"
  (when (display-graphic-p)
    (let ((targets (ignore-errors (gui-get-selection 'CLIPBOARD 'TARGETS))))
      (when (and (vectorp targets) (> (length targets) 0))
        (mapcar (lambda (target) (format "%s" target)) targets)))))

(defun my/clipboard--types-from-command ()
  "`my/clipboard-image-commands' のコマンドで、クリップボードの種類の名前のリストを返す。分からなければ nil。"
  (let ((command (seq-find (lambda (c) (and (plist-get c :types-args) (my/clipboard-image--usable-p c)))
                           my/clipboard-image-commands)))
    (when command
      (ignore-errors
        (apply #'process-lines-ignore-status (plist-get command :program) (plist-get command :types-args))))))

(defun my/clipboard-types ()
  "クリップボードに入っている種類の名前のリスト。調べられなければ nil。"
  (or (my/clipboard--types-from-gui) (my/clipboard--types-from-command)))

(defun my/clipboard-image-only-p ()
  "クリップボードに画像だけ（文字はなし）が入っていれば t、そうでなければ nil、調べられなければ `unknown'。
Excel や Word からコピーすると文字と画像の両方が入るので、そのときは文字として扱う。"
  (let ((types (my/clipboard-types)))
    (if (null types)
        'unknown
      (and (seq-some (lambda (type) (string-match-p my/clipboard-image-type-regexp type)) types)
           (not (seq-some (lambda (type) (string-match-p my/clipboard-text-type-regexp type)) types))))))

;; 1 行がとても長いファイル ################
(defun my/so-long-or (mode)
  "1 行がとても長いバッファなら `so-long-mode'、そうでなければ MODE にする。
`global-so-long-mode' は MODE にしたあとで調べるので、開くときに全体を見る重いモード（web-mode など）は
その前に固まる。そういうモードは auto-mode-alist からこれを通す。M-x so-long-revert で MODE に戻せる。"
  (if (and (fboundp 'so-long-statistics-excessive-p) (so-long-statistics-excessive-p))
      (progn (setq major-mode mode)     ; so-long-revert で戻す先として覚えさせる
             (so-long-mode))
    (funcall mode)))

;; 大きいファイル ################
(defvar my/large-file-size (* 10 1024 1024)
  "これより大きいファイル（バイト）では、ファイル全体を外に送る重い機能（textlint・Copilot・eglot）を止める。")

(defun my/large-buffer-p (&optional feature)
  "今のバッファが `my/large-file-size' より大きければ t。FEATURE を渡すと、止めたことを表示する。"
  (when (> (1- (position-bytes (point-max))) my/large-file-size) ; position-bytes は 1 から数える
    (when feature
      (message "大きいファイルなので %s を止めました（M-x %s で使えます）" feature
               (cond ((member feature '("textlint" "flycheck")) "flycheck-mode")
                     ((equal feature "Copilot") "copilot-mode")
                     (t "eglot"))))
    t))
