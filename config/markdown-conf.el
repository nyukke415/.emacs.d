;; Markdown のプレビュー ################
;; C-c C-c で、ブラウザに GitHub 風（ダークテーマ）のプレビューを出し、打つたびに更新する
;; 変換は pandoc（OS のパッケージで入れる）
(setq markdown-command "pandoc -f gfm -t html --no-highlight")

;; プレビューで使う CSS と JavaScript ################
;; M-x my/markdown-preview-download-assets で手元（~/.emacs.d/markdown-preview-assets/）に落としておくと、
;; インターネットなしで表示できる（git には入れない）。落としていなければインターネットから読み込む
(defvar my/markdown-preview-assets-dir (locate-user-emacs-file "markdown-preview-assets/")
  "プレビューの CSS・JavaScript を置くフォルダ。")

(defvar my/markdown-preview-assets
  '(("github-markdown-dark.min.css"
     . "https://cdnjs.cloudflare.com/ajax/libs/github-markdown-css/5.8.1/github-markdown-dark.min.css")
    ("github-dark.min.css"
     . "https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.11.1/styles/github-dark.min.css")
    ("highlight.min.js"
     . "https://cdnjs.cloudflare.com/ajax/libs/highlight.js/11.11.1/highlight.min.js")
    ("mermaid.min.js"
     . "https://cdn.jsdelivr.net/npm/mermaid@11.4.1/dist/mermaid.min.js")
    ("jquery-1.12.4.min.js"                       ; プレビューの雛形が使う
     . "https://code.jquery.com/jquery-1.12.4.min.js"))
  "（ファイル名 . ダウンロード元）の一覧。")

(defun my/markdown-preview-asset (name)
  "NAME が手元にあれば file:// の URL、なければダウンロード元の URL を返す。"
  (let ((file (expand-file-name name my/markdown-preview-assets-dir)))
    (if (file-exists-p file)
        (concat "file://" file)
      (cdr (assoc name my/markdown-preview-assets)))))

(defun my/markdown-preview-local-p ()
  "プレビューに使うものが全部手元にあれば t。"
  (seq-every-p (lambda (a) (file-exists-p (expand-file-name (car a) my/markdown-preview-assets-dir)))
               my/markdown-preview-assets))

(defun my/markdown-preview-download-assets ()
  "プレビューの CSS・JavaScript を手元にダウンロードし、jQuery を手元から読む雛形を作る。"
  (interactive)
  (require 'markdown-preview-mode)
  (make-directory my/markdown-preview-assets-dir t)
  (dolist (a my/markdown-preview-assets)
    (url-copy-file (cdr a) (expand-file-name (car a) my/markdown-preview-assets-dir) t))
  ;; 元の雛形は jQuery をインターネット（http://code.jquery.com）から読むので、手元のものに書き換えた雛形を作る
  (with-temp-file (expand-file-name "preview.html" my/markdown-preview-assets-dir)
    (insert-file-contents (expand-file-name "preview.html" markdown-preview--home-dir))
    (when (search-forward "http://code.jquery.com/jquery-1.12.4.min.js" nil t)
      (replace-match (my/markdown-preview-asset "jquery-1.12.4.min.js") t t)))
  (message "プレビュー用のファイルを %s に入れました" my/markdown-preview-assets-dir))

(defun my/markdown-preview-setup (&rest _)
  "手元にあるかどうかに合わせて、プレビューで読み込むものと開き方を決める。"
  (setq markdown-preview-stylesheets
        (mapcar #'my/markdown-preview-asset '("github-markdown-dark.min.css" "github-dark.min.css")))
  (setq markdown-preview-javascript
        (mapcar #'my/markdown-preview-asset '("highlight.min.js" "mermaid.min.js")))
  (if (my/markdown-preview-local-p)
      ;; 手元のファイル（file://）を読めるように、プレビューもファイルとして開く
      (setq markdown-preview--preview-template (expand-file-name "preview.html" my/markdown-preview-assets-dir)
            markdown-preview-auto-open 'file)
    (setq markdown-preview--preview-template (expand-file-name "preview.html" markdown-preview--home-dir)
          markdown-preview-auto-open 'http)))

(use-package markdown-preview-mode
  :ensure t
  :custom
  (markdown-preview-delay-time 0.5)
  ;; ページ全体を GitHub のダークテーマの背景色にし、本文は GitHub と同じ 980px にする。
  ;; 右上のボタンで「980px」と「横幅いっぱい」を切り替える（最後に選んだ方をブラウザが覚える）。
  ;; Mermaid は暗い色で、自分では描かせず更新のたびに描く
  (markdown-preview-script-oninit
   "document.head.insertAdjacentHTML('beforeend', '<style>html,body{margin:0;background:#0d1117}.markdown-body{box-sizing:border-box;max-width:980px;margin:0 auto;padding:45px}body.my-wide .markdown-body{max-width:none}.markdown-body ul.task-list{list-style:none;padding-left:2em}.markdown-body ul.task-list input{width:1em;height:1em;vertical-align:-.15em;margin:0 .5em 0 -1.5em}.markdown-body pre.mermaid{background:transparent;text-align:center}#my-width-toggle{position:fixed;top:8px;right:8px;z-index:10;padding:4px 10px;font-size:12px;color:#c9d1d9;background:#21262d;border:1px solid #30363d;border-radius:6px;cursor:pointer;opacity:.6}#my-width-toggle:hover{opacity:1}</style>');
document.addEventListener('DOMContentLoaded', function () {
  var b = document.createElement('button');
  b.id = 'my-width-toggle';
  var set = function (wide) {
    document.body.classList.toggle('my-wide', wide);
    b.textContent = wide ? '幅: いっぱい' : '幅: 980px';
    try { localStorage.setItem('myPreviewWide', wide ? '1' : ''); } catch (e) {}
  };
  var saved = false;
  try { saved = localStorage.getItem('myPreviewWide') === '1'; } catch (e) {}
  b.onclick = function () { set(!document.body.classList.contains('my-wide')); };
  document.body.appendChild(b);
  set(saved);
});
if (window.mermaid) { mermaid.initialize({startOnLoad: false, theme: 'dark'}); }")
  ;; 更新のたびにコードに色を付け、Mermaid の図を描く
  ;; （pandoc は <pre class=\"mermaid\"><code>…</code></pre> を出す。図は 1 つずつ順に、更新ごとに違う id で描く。
  ;;   書けない図は元の文とエラーを出す。markdown-preview-mode は replace-match で埋め込むので、ここに \\ は書けない）
  (markdown-preview-script-onupdate
   "document.querySelectorAll('#markdown-body pre:not(.mermaid) code').forEach(function (el) { hljs.highlightElement(el); });
if (window.mermaid) {
  var n = (window.myMermaidCount = (window.myMermaidCount || 0) + 1);
  [].slice.call(document.querySelectorAll('#markdown-body pre.mermaid')).reduce(function (p, el, i) {
    var src = el.textContent;
    return p.then(function () { return mermaid.render('my-mermaid-' + n + '-' + i, src); })
            .then(function (r) { el.innerHTML = r.svg; })
            .catch(function (e) { el.textContent = src + String.fromCharCode(10, 10) + e; });
  }, Promise.resolve());
}")
  :config
  (my/markdown-preview-setup)
  ;; プレビューを始めるたびに決め直す（あとからダウンロードしても再起動はいらない）
  (advice-add 'markdown-preview--start :before #'my/markdown-preview-setup))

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
