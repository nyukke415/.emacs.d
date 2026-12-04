;; Markdown のプレビュー ################
;; C-c C-c で、ブラウザに GitHub 風（ダークテーマ）のプレビューを出し、打つたびに更新する
;; 変換は pandoc（OS のパッケージで入れる）
(setq markdown-command "pandoc -f gfm -t html --no-highlight")

(use-package markdown-preview-mode
  :ensure t
  :custom
  (markdown-preview-delay-time 0.5)
  (markdown-preview-stylesheets
   '("https://cdnjs.cloudflare.com/ajax/libs/github-markdown-css/5.8.1/github-markdown-dark.min.css"
     "https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.11.1/styles/github-dark.min.css"))
  (markdown-preview-javascript
   '("https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.11.1/highlight.min.js"))
  ;; GitHub と同じ幅と余白にし、ページ全体を GitHub のダークテーマの背景色にする
  (markdown-preview-script-oninit
   "document.head.insertAdjacentHTML('beforeend', '<style>html,body{margin:0;background:#0d1117}.markdown-body{box-sizing:border-box;max-width:980px;margin:0 auto;padding:45px}.markdown-body ul.task-list{list-style:none;padding-left:2em}.markdown-body ul.task-list input{width:1em;height:1em;vertical-align:-.15em;margin:0 .5em 0 -1.5em}</style>');")
  ;; 更新のたびにコードに色を付ける
  (markdown-preview-script-onupdate
   "document.querySelectorAll('#markdown-body pre code').forEach(function (el) { hljs.highlightElement(el); });"))

;; 不具合の修正: 元の関数はスクロール位置をそのとき表示中のバッファで計算するので、
;; そこが空だと 0 で割って送信が止まる（overflow-error）。Markdown のバッファで計算し直す
(defun my/markdown-preview-send-preview-to (websocket preview-uuid)
  (let* ((md-buffer (gethash preview-uuid markdown-preview--preview-buffers))
         (percent
          (if (not md-buffer)
              "0"
            (with-current-buffer md-buffer
              (let ((lines (count-lines (point-min) (point-max))))
                (if (zerop lines)
                    "0"
                  (number-to-string
                   (truncate (* 100 (/ (float (1- (line-number-at-pos))) lines))))))))))
    (when md-buffer
      (with-current-buffer md-buffer
        (markdown markdown-output-buffer-name)))
    (with-current-buffer markdown-output-buffer-name
      (websocket-send-text
       websocket
       (concat "<div><span id='position-percentage'>" percent "</span>"
               "<div id='content'>" (buffer-substring-no-properties (point-min) (point-max)) "</div></div>")))))

;; 元は Emacs の中の WebSocket クライアントを経由し、中継先をそのとき表示中のバッファで決めるので、
;; 別のバッファにいると届かない。ブラウザの接続へ直接送る
(defun my/markdown-preview-send-preview (preview-uuid)
  (let ((ws (gethash preview-uuid markdown-preview--remote-clients)))
    (when (and ws (websocket-openp ws))
      (my/markdown-preview-send-preview-to ws preview-uuid))))

(with-eval-after-load 'markdown-preview-mode
  (advice-add 'markdown-preview--send-preview-to :override #'my/markdown-preview-send-preview-to)
  (advice-add 'markdown-preview--send-preview :override #'my/markdown-preview-send-preview))

;; C-c C-c でプレビューを出す / 止める（markdown-mode の C-c C-c で始まるメニューの代わり）
(with-eval-after-load 'markdown-mode
  (define-key markdown-mode-map (kbd "C-c C-c") #'markdown-preview-mode))

;; M-n / M-p は、ほかのモードの段落移動（大きな移動）にそろえて見出しの移動にする（元はリンクの移動）
(with-eval-after-load 'markdown-mode
  (define-key markdown-mode-map (kbd "M-n") #'markdown-outline-next)
  (define-key markdown-mode-map (kbd "M-p") #'markdown-outline-previous))
