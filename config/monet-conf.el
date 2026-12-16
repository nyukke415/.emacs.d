;;; -*- lexical-binding: t -*-
;; Claude Code ################
;; Claude Code を Emacs の中のターミナル（eat）で動かし、Monet で Emacs とつなぐ（Claude Code の IDE 連携）
;; 開いているファイル・選択範囲・エラー（flycheck と flymake）が Claude に伝わり、
;; Claude の変更案は元のファイルのバッファの中に、消える行（赤）と増える行（緑）で表示される
;; （y/Y 行・塊を反映、n/N 行・塊を元のまま、TAB/S-TAB 塊の移動、C-c C-c 確定、q 取り消し、
;;   e 手で直す。詳しくは monet-inline-diff.el）
;; 使い方: F6 で、今のプロジェクトの Claude を開く／隠す（なければ起動する）
;;         ほかの操作は C-c c（r: 選択範囲を送る、e: 今の行のエラーを直させる、
;;         s: 指示を書いて送る、b: Claude に切り替え、k: 終了）
;;         Monet の操作は C-c m（l: 一覧、q: 止める）
;; Terminator で開いていたころの起動は C-F6 に残してある（Terminator が入っているときだけ）

;; eat・monet・claude-code は起動には要らないので、起動後に手が空いたときに読み込む（init.el の
;; `my/preload-when-idle'。合わせて 0.06 秒）。それより先に F6 や C-c c を押したら、そのときに読み込む

;; MELPA にないので GitHub から入れる（なければ起動時に自動で入る）
(use-package monet
  :vc (:url "https://github.com/stevemolitor/monet" :rev :newest)
  :defer t
  :custom
  ;; 変更案を元のバッファの中に出す（別バッファの +/- 表示にするなら monet-simple-diff-tool / monet-simple-diff-cleanup-tool、
  ;; 左右に並べるなら monet-ediff-tool / monet-ediff-cleanup-tool）
  (monet-diff-tool #'my/inline-diff-tool)
  (monet-diff-cleanup-tool #'my/inline-diff-cleanup-tool)
  :config
  (load "monet-inline-diff")
  (monet-mode 1))

;; Emacs Lisp だけで動くターミナル（ビルド不要）
(use-package eat
  :ensure t
  :defer t)

(use-package claude-code
  :vc (:url "https://github.com/stevemolitor/claude-code.el" :rev :newest)
  :defer t
  :bind-keymap ("C-c c" . claude-code-command-map)
  :custom
  (claude-code-terminal-backend 'eat)
  ;; auto mode だと編集の許可を求めず、変更案が Emacs に出ないので通常のモードで始める
  (claude-code-program-switches '("--permission-mode" "manual"))
  :config
  ;; Claude を起動すると Monet をつなぎ、eat の中で動かすので、先に読み込んでおく
  (require 'monet)
  (require 'eat)
  ;; 画面崩れ対策（Claude のバッファだけ）
  (add-hook 'claude-code-start-hook #'my/claude-fix-ambiguous-width)
  ;; カーソル行の色付け（style.el の global-hl-line-mode）を止める。
  ;; Claude は本物のカーソルを入力欄などに置いたまま、選択肢は ❯ で示すので、色の付いた行とずれて紛らわしい
  (add-hook 'claude-code-start-hook #'my/claude-no-hl-line)
  ;; 日本語の変換中は Claude の画面の書き直しを止める
  (add-hook 'claude-code-start-hook #'my/claude-hold-output-while-preedit)
  ;; Claude を起動するたびに Monet をつなぐ
  (add-hook 'claude-code-process-environment-functions #'monet-start-server-function)
  (claude-code-mode 1))

;; 日本語環境の Emacs は ─ │ ● … などの「幅があいまいな文字」を 2 文字分として扱い、
;; M+ フォントも 2 文字分の幅で描く。Claude Code は 1 文字分のつもりで画面を作るので、枠や行がずれる。
;; Claude のバッファだけ、これらを 1 文字分として扱い、幅の狭い DejaVu Sans Mono で描く
(defface my/claude-narrow-face
  '((t :family "DejaVu Sans Mono" :height 0.85)) ; M+ の英数字と同じ 7 ドット幅になる大きさ
  "Claude のバッファで、幅があいまいな文字を描くフェイス。")

(defvar my/claude-char-width-table
  (let ((tbl (copy-sequence char-width-table)))
    (map-char-table (lambda (k v) (when v (set-char-table-range tbl k 1)))
                    ambiguous-width-chars)
    tbl)
  "幅があいまいな文字を 1 文字分にした char-width-table。")

;; M+ にない記号（起動時のロゴの ▐▛▜▝ や ❯ ⏺ ✻ など）もほかのフォントで太く描かれるので、
;; 記号のあたり（U+00A1〜U+2FFF）で 1 文字分の文字はすべて細いフォントで描く
(defvar my/claude-display-table
  (let ((dt (make-display-table))
        (char-width-table my/claude-char-width-table))
    (dotimes (i (- #x3000 #xA1))
      (let ((c (+ #xA1 i)))
        (when (= (char-width c) 1)
          (aset dt c (vector (make-glyph-code c 'my/claude-narrow-face))))))
    dt)
  "記号を my/claude-narrow-face で描く表示テーブル。")

(defun my/claude-fix-ambiguous-width ()
  (setq-local char-width-table my/claude-char-width-table)
  (setq-local buffer-display-table my/claude-display-table))

;; 日本語の変換中に Claude が画面を書き直す（考え中のアニメーションなど）と、
;; そのたびにカーソルが消えたり動いたりして、Emacs が Mozc に位置を伝え直すので候補ウィンドウがチカチカする。
;; 変換中に届いた Claude の出力はためておき、確定（または取り消し）したらまとめて描く
(defun my/claude-preedit-active-p ()
  (and (boundp 'pgtk-preedit-overlay)
       pgtk-preedit-overlay
       (not (string-empty-p
             (or (overlay-get pgtk-preedit-overlay 'before-string) "")))))

(defun my/claude-hold-output-filter (orig proc output)
  (if (my/claude-preedit-active-p)
      (process-put proc 'my/claude-held
                   (concat (process-get proc 'my/claude-held) output))
    (let ((held (process-get proc 'my/claude-held)))
      (process-put proc 'my/claude-held nil)
      (funcall orig proc (concat held output)))))

(defun my/claude-flush-held-output (&rest _)
  (unless (my/claude-preedit-active-p)
    (run-at-time 0 nil
                 (lambda ()
                   (dolist (proc (process-list))
                     (when (and (process-get proc 'my/claude-held)
                                (process-live-p proc))
                       (funcall (process-filter proc) proc "")))))))

(with-eval-after-load 'pgtk-win
  (advice-add 'pgtk-preedit-text :after #'my/claude-flush-held-output))

(defun my/claude-hold-output-while-preedit ()
  (when-let* ((proc (get-buffer-process (current-buffer))))
    (add-function :around (process-filter proc) #'my/claude-hold-output-filter)))

;; 表示する場所 ################
;; F6 で開く Claude は、画面の右端に幅 4 割で出す（すでに出ていればそのウィンドウを使う）
(defun my/claude-display-right (buffer)
  (display-buffer buffer '((display-buffer-reuse-window display-buffer-in-direction)
                           (direction . rightmost)
                           (window-width . 0.4))))
(setq claude-code-display-window-fn #'my/claude-display-right)
;; F6 で出したら、そのまま Claude に入力できるようにする
(setq claude-code-toggle-auto-select t)

;; Tabbar ################
;; 「*」で始まるバッファはタブに出ないので、Claude のバッファは出すようにし、
;; タブ名は「Claude:<フォルダ名>」と短くする（2 つ目以降は「Claude:<フォルダ名>:<名前>」）
(when (boundp 'my-tabbar-displayed-buffers)
  (add-to-list 'my-tabbar-displayed-buffers "*claude:"))

(defun my/claude-tab-label (orig tab)
  (let ((name (buffer-name (tabbar-tab-value tab))))
    (if (string-match "\\`\\*claude:\\(.*?\\)/?\\(?::\\([^:*]+\\)\\)?\\*\\'" name)
        (let ((dir (file-name-nondirectory (match-string 1 name)))
              (instance (match-string 2 name)))
          (concat " Claude:" (if (string-empty-p dir) "~" dir)
                  (if (and instance (not (equal instance "default")))
                      (concat ":" instance) "")
                  " "))
      (funcall orig tab))))
(with-eval-after-load 'tabbar
  (advice-add 'tabbar-buffer-tab-label :around #'my/claude-tab-label))

;; tmux のようなコピーモード ################
;; C-z C-c でコピーモードに入る（eat の Emacs モード: 普通の読み取り専用バッファとして動ける）
;; 移動は Emacs のキーのほか、tmux と同じ n/p/f/b（カーソル）、j/k（スクロール）
;; C-SPC で範囲選択を始め、C-w でコピーして抜ける（折り返しの改行と字下げは取る。M-w なら画面のまま）
;; q か C-g で何もせずに抜ける
;; C-z C-y で貼り付け（C-y と同じ）
(defvar my/claude-copy-mode-map
  (let ((m (make-sparse-keymap)))
    (define-key m "n" #'next-line)
    (define-key m "p" #'previous-line)
    (define-key m "f" #'forward-char)
    (define-key m "b" #'backward-char)
    (define-key m "j" #'scroll-up-line)
    (define-key m "k" #'scroll-down-line)
    (define-key m (kbd "C-w") #'my/claude-copy-and-exit)
    (define-key m (kbd "M-w") #'my/claude-copy-raw-and-exit)
    (define-key m "q" #'my/claude-copy-mode-exit)
    (define-key m (kbd "C-g") #'my/claude-copy-mode-exit)
    m))

(define-minor-mode my/claude-copy-mode
  "Claude のバッファで、tmux のようにさかのぼって範囲をコピーするモード。"
  :lighter " Copy"
  :keymap my/claude-copy-mode-map)

;; コピーモードに入っていることがわかるように、tmux のように
;; ウィンドウの右上に黄色で [COPY 今の行/全行] を重ねて出し、モードラインも黄色にする
(defface my/claude-copy-indicator '((t :background "#d7af00" :foreground "#1c1c1c" :weight bold))
  "コピーモードの表示の色（tmux の mode-style に合わせた黄色）。")

(defvar my/claude-copy-posframe " *claude-copy-indicator*")
(defvar-local my/claude-copy-modeline-cookie nil)

(defun my/claude-copy-indicator-update ()
  (when (and my/claude-copy-mode (require 'posframe nil t) (posframe-workable-p))
    (posframe-show my/claude-copy-posframe
                   :string (format " [COPY %d/%d] "
                                   (line-number-at-pos)
                                   (line-number-at-pos (point-max)))
                   :face 'my/claude-copy-indicator
                   :poshandler #'posframe-poshandler-window-top-right-corner)))

(defun my/claude-copy-indicator-show ()
  ;; モードラインは powerline（独自の色と矢印の画像）なので、色だけ変えてもきれいに変わらない。
  ;; コピーモードの間は、このバッファのモードラインを黄色 1 色のものに差し替える
  ;; Emacs 30 で選択中のウィンドウのモードラインを描くのは mode-line-active なので、それも差し替える。
  ;; 文字の後ろには右端までの空白を足して、黄色が端まで届くようにする
  (setq my/claude-copy-modeline-cookie
        (mapcar (lambda (f) (face-remap-add-relative f 'my/claude-copy-indicator))
                '(mode-line mode-line-active mode-line-inactive)))
  (setq-local mode-line-format
              '(:propertize (" COPY MODE   %b   %l/"
                             (:eval (number-to-string (line-number-at-pos (point-max))))
                             "   C-SPC 選択  C-w コピー  M-w 画面のまま  q 戻る"
                             (:eval (propertize " " 'display '(space :align-to right))))
                            face my/claude-copy-indicator))
  (add-hook 'post-command-hook #'my/claude-copy-indicator-update nil t)
  (my/claude-copy-indicator-update))

(defun my/claude-copy-indicator-hide ()
  (remove-hook 'post-command-hook #'my/claude-copy-indicator-update t)
  (mapc #'face-remap-remove-relative my/claude-copy-modeline-cookie)
  (setq my/claude-copy-modeline-cookie nil)
  (kill-local-variable 'mode-line-format)
  (when (fboundp 'posframe-hide)
    (posframe-hide my/claude-copy-posframe)))

;; Claude は端末のカーソルを隠して自分でカーソルを描くので、コピーモードではカーソルが見えなくなる。
;; コピーモードの間は Emacs のカーソル（箱形）を出し、Claude の出力でまた隠されないようにする
(defvar-local my/claude-copy-saved-cursor nil)

(defun my/claude-keep-copy-cursor (orig &rest args)
  (apply orig args)
  (when my/claude-copy-mode
    (setq-local cursor-type 'box)))

(with-eval-after-load 'eat
  (advice-add 'eat--set-cursor :around #'my/claude-keep-copy-cursor))

(defun my/claude-copy-mode-enter ()
  "コピーモードに入る。"
  (interactive)
  (setq my/claude-copy-saved-cursor cursor-type)
  (eat-emacs-mode)
  (my/claude-copy-mode 1)
  (setq-local cursor-type 'box)
  (my/claude-copy-indicator-show)
  (message "コピーモード: C-SPC で選択開始、C-w/M-w でコピーして戻る、q で戻る"))

(defun my/claude-copy-mode-exit ()
  "コピーモードを抜けて、Claude への入力に戻る。"
  (interactive)
  (deactivate-mark)
  (my/claude-copy-indicator-hide)
  (my/claude-copy-mode -1)
  (setq-local cursor-type my/claude-copy-saved-cursor)
  (eat-semi-char-mode))

(defun my/claude-copy-raw-and-exit ()
  "選択した範囲を画面のまま（折り返しの改行や字下げも含めて）コピーし、コピーモードを抜ける。"
  (interactive)
  (my/claude-copy-and-exit t))

;; eat は全角文字の前に、マス目をそろえるための見えない空白を入れている。コピーにはそれを含めない
(defun my/claude-visible-text (beg end)
  (let ((parts nil) (pos beg))
    (while (< pos end)
      (let ((next (next-single-property-change pos 'eat--t-invisible-space nil end)))
        (unless (get-text-property pos 'eat--t-invisible-space)
          (push (buffer-substring-no-properties pos next) parts))
        (setq pos next)))
    (apply #'concat (nreverse parts))))

;; Claude Code は画面の幅で自分で改行し、続きの行を字下げして表示する。
;; コピーするときは、幅のせいで入った改行をつなぎ、行頭の共通の字下げを取る。
;; 折り返しかどうかは「その行に次の単語（日本語なら次の 1 文字）を足すと画面の幅を超えるか」で決める
(defun my/claude-unwrap (text width)
  (let* ((lines (mapcar (lambda (l)
                          ;; Claude の返事の印（● / ⏺）は字下げとして扱う
                          (if (string-match "\\`\\([ ]*\\)[●⏺] " l)
                              (concat (match-string 1 l) "  " (substring l (match-end 0)))
                            l))
                        (split-string text "\n")))
         (out (list (car lines)))
         (prev (car lines)))                ; 画面上の直前の 1 行（つないだ後の長さでは比べない）
    (dolist (next (cdr lines))
      (let* ((cur (car out))
             (body (string-trim-left next))
             (first (cond ((string-empty-p body) nil)
                          ((> (char-width (aref body 0)) 1) (substring body 0 1))
                          (t (car (split-string body "[ \t]"))))))
        (if (and first
                 (not (string-empty-p (string-trim prev)))
                 (> (+ (string-width prev) 1 (string-width first)) width))
            ;; 折り返し: 前の行につなぐ（両側が全角なら空白なし。それ以外は折り返しで消えた空白を戻す）
            (setcar out (concat cur
                                (if (and (> (char-width (aref body 0)) 1)
                                         (> (char-width (aref cur (1- (length cur)))) 1))
                                    "" " ")
                                body))
          (push next out))
        (setq prev next)))
    (let* ((res (nreverse out))
           (indent (seq-min (or (delq nil (mapcar (lambda (l)
                                                    (unless (string-empty-p (string-trim l))
                                                      (- (length l) (length (string-trim-left l)))))
                                                  res))
                                '(0)))))
      (mapconcat (lambda (l) (if (>= (length l) indent) (substring l indent) (string-trim-left l)))
                 res "\n"))))

(defun my/claude-copy-and-exit (&optional raw)
  "選択した範囲をコピーし（クリップボードにも入る）、コピーモードを抜ける。
折り返しの改行と字下げは取る。RAW が non-nil（M-w）なら画面のままコピーする。"
  (interactive)
  (if (use-region-p)
      (let ((text (replace-regexp-in-string
                   ;; 色などは付けず文字だけ、行末の空白（ターミナルの余白）は削る
                   "[ \t]+$" ""
                   (my/claude-visible-text (region-beginning) (region-end)))))
        (kill-new (if raw text (my/claude-unwrap text (car (eat-term-size eat-terminal)))))
        (message (if raw "画面のままコピーしました" "コピーしました")))
    (message "範囲を選んでいないので、コピーせずに戻りました"))
  (my/claude-copy-mode-exit))

;; C-z はもともと Claude に送られる（Claude Code が一時停止する）ので、tmux と同じ prefix にする
(with-eval-after-load 'eat
  (define-key eat-semi-char-mode-map (kbd "C-z") (make-sparse-keymap))
  (define-key eat-semi-char-mode-map (kbd "C-z C-c") #'my/claude-copy-mode-enter)
  (define-key eat-semi-char-mode-map (kbd "C-z C-y") #'eat-yank))

(defun my/claude-no-hl-line ()
  (setq-local global-hl-line-mode nil)
  (when (fboundp 'global-hl-line-unhighlight)
    (global-hl-line-unhighlight)))

(defun my/claude-toggle ()
  "今のプロジェクトの Claude を開く／隠す。まだ起動していなければ起動する。"
  (interactive)
  ;; claude-code.el のバッファ名は「*claude:<ディレクトリ>/:<名前>*」か「*claude:<ディレクトリ>/*」
  (let* ((dir (abbreviate-file-name
               (file-truename
                (file-name-as-directory
                 (expand-file-name (or (when-let* ((pr (project-current)))
                                         (project-root pr))
                                       default-directory))))))
         (prefix (concat "*claude:" dir)))
    (if (seq-some (lambda (b)
                    (let ((name (buffer-name b)))
                      (and (string-prefix-p prefix name)
                           (memq (aref name (length prefix)) '(?: ?*)))))
                  (buffer-list))
        (claude-code-toggle)
      (claude-code))))

(defun my/claude-start-terminator ()
  "今のプロジェクト（なければ今のディレクトリ）で Monet をつなぐ準備をし、Claude Code を Terminator で開く。"
  (interactive)
  (require 'monet)
  (let* ((context (monet--get-session-context))
         (key (monet--make-unique-key (car context)))
         (dir (cdr context))
         (port (monet--session-port (monet-start-server-in-directory key dir))))
    ;; zsh を通すと zshrc が tmux を先に起動してしまうので、claude を直接起動する
    ;; （Claude Code を終えるとウィンドウも閉じる）
    ;; Terminator は X11 で fcitx5 と直接つないで起動する（Wayland だと日本語の候補ウィンドウが点滅する）
    (start-process "claude-terminal" nil
                   "env" "GDK_BACKEND=x11" "GTK_IM_MODULE=fcitx" "terminator"
                   (concat "--working-directory=" (expand-file-name dir))
                   "-x" "env" "ENABLE_IDE_INTEGRATION=t"
                   (format "CLAUDE_CODE_SSE_PORT=%d" port)
                   (or (executable-find "claude") "claude")
                   "--permission-mode" "manual")
    (message "Claude Code を %s で開きました（port %d）" dir port)))

(bind-key* "<f6>" #'my/claude-toggle)
(my/preload-when-idle 'eat 'monet 'claude-code)
;; Terminator があるとき（Linux）だけ使う
(when (executable-find "terminator")
  (bind-key* "C-<f6>" #'my/claude-start-terminator))
