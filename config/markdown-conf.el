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
  ;; 見出しの目次は左に隠してあり、画面の左端か左上の「目次」ボタンにマウスを乗せると出る（クリックでその見出しへ飛ぶ）。
  ;; 「目次」ボタンをクリックすると出しっぱなしにする / 戻す（最後の状態をブラウザが覚える）。
  ;; Mermaid は暗い色で、自分では描かせず更新のたびに描く
  (markdown-preview-script-oninit
   "document.head.insertAdjacentHTML('beforeend', '<style>html,body{margin:0;background:#0d1117}.markdown-body{box-sizing:border-box;max-width:980px;margin:0 auto;padding:45px}body.my-wide .markdown-body{max-width:none}.markdown-body ul.task-list{list-style:none;padding-left:2em}.markdown-body ul.task-list input{width:1em;height:1em;vertical-align:-.15em;margin:0 .5em 0 -1.5em}.markdown-body pre.mermaid{background:transparent;text-align:center}#my-width-toggle,#my-toc-toggle{position:fixed;top:8px;z-index:10;padding:4px 10px;font-size:12px;color:#c9d1d9;background:#21262d;border:1px solid #30363d;border-radius:6px;cursor:pointer;opacity:.6}#my-width-toggle{right:8px}#my-toc-toggle{left:8px}#my-width-toggle:hover,#my-toc-toggle:hover{opacity:1}#my-toc{position:fixed;top:0;left:0;bottom:0;z-index:9;width:260px;overflow-y:auto;box-sizing:border-box;padding:44px 8px 24px;background:#010409;border-right:1px solid #30363d;font-size:13px;line-height:1.5;transform:translateX(-100%);transition:transform .15s}#my-toc-edge{position:fixed;top:0;left:0;bottom:0;width:10px;z-index:8}body.my-toc-open #my-toc,#my-toc:hover,#my-toc-toggle:hover ~ #my-toc,#my-toc-edge:hover ~ #my-toc{transform:none}body.my-toc-open{padding-left:260px}body.my-toc-open #my-toc-toggle{opacity:1;border-color:#8b949e}#my-toc a{display:block;padding:2px 8px;border-radius:4px;color:#9198a1;text-decoration:none;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}#my-toc a:hover{color:#f0f6fc;background:#21262d}#my-toc a.my-toc-h1{color:#f0f6fc;font-weight:600}#my-toc a.my-toc-h2{padding-left:18px}#my-toc a.my-toc-h3{padding-left:30px}#my-toc a.my-toc-h4,#my-toc a.my-toc-h5,#my-toc a.my-toc-h6{padding-left:42px}#my-toc .my-toc-empty{color:#6e7681;padding:2px 8px}</style>');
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

  var edge = document.createElement('div');
  edge.id = 'my-toc-edge';
  document.body.appendChild(edge);
  var t = document.createElement('button');
  t.id = 'my-toc-toggle';
  t.textContent = '目次';
  t.title = 'クリックで出しっぱなしにする / 戻す';
  document.body.appendChild(t);
  var toc = document.createElement('nav');
  toc.id = 'my-toc';
  document.body.appendChild(toc);
  var setToc = function (open) {
    document.body.classList.toggle('my-toc-open', open);
    try { localStorage.setItem('myPreviewTocPinned', open ? '1' : ''); } catch (e) {}
  };
  var pinned = false;
  try { pinned = localStorage.getItem('myPreviewTocPinned') === '1'; } catch (e) {}
  t.onclick = function () { setToc(!document.body.classList.contains('my-toc-open')); };
  setToc(pinned);
  window.myBuildToc();
});
window.myBuildToc = function () {
  var toc = document.getElementById('my-toc');
  if (!toc) { return; }
  toc.innerHTML = '';
  var hs = document.querySelectorAll('#markdown-body h1, #markdown-body h2, #markdown-body h3, #markdown-body h4, #markdown-body h5, #markdown-body h6');
  [].forEach.call(hs, function (h) {
    var a = document.createElement('a');
    a.href = '#';
    a.textContent = h.textContent;
    a.title = h.textContent;
    a.className = 'my-toc-' + h.tagName.toLowerCase();
    a.onclick = function (e) { e.preventDefault(); h.scrollIntoView({behavior: 'smooth', block: 'start'}); };
    toc.appendChild(a);
  });
  if (hs.length === 0) { toc.innerHTML = '<div class=my-toc-empty>見出しがありません</div>'; }
};
if (window.mermaid) { mermaid.initialize({startOnLoad: false, theme: 'dark'}); }")
  ;; 更新のたびに目次を作り直し、コードに色を付け、Mermaid の図を描く
  ;; （pandoc は <pre class=\"mermaid\"><code>…</code></pre> を出す。図は 1 つずつ順に、更新ごとに違う id で描く。
  ;;   書けない図は元の文とエラーを出す。markdown-preview-mode は replace-match で埋め込むので、ここに \\ は書けない）
  (markdown-preview-script-onupdate
   "if (window.myBuildToc) { window.myBuildToc(); }
document.querySelectorAll('#markdown-body pre:not(.mermaid) code').forEach(function (el) { hljs.highlightElement(el); });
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

;; C-c C-j で見出しの一覧から選んで飛ぶ（imenu。元は箇条書きの項目を足すコマンドで、それは M-RET でもできる）
;; 見出しは入れ子にせず 1 つの一覧に並べ、打った文字で絞り込めるようにする
(setq markdown-nested-imenu-heading-index nil)
;; markdown-mode の eldoc（リンクの上で URL などを下に出す）は 1 回 100ms ほどかかり、
;; 手を止めるたびに引っかかるので使わない
(defun my/markdown-no-eldoc ()
  (remove-hook 'eldoc-documentation-functions #'markdown-eldoc-function t))
(add-hook 'markdown-mode-hook #'my/markdown-no-eldoc)
(add-hook 'markdown-mode-hook (lambda () (setq-local imenu-auto-rescan t))) ; 足した見出しもすぐ一覧に出す
(with-eval-after-load 'markdown-mode
  (define-key markdown-mode-map (kbd "C-c C-j") #'imenu))

;; 大きい Markdown は軽いモードで開く ################
;; markdown-mode は、開くときにファイル全体を下調べし（30MB で約 3 秒）、
;; 空行のない部分（大きな表など）は 1 文字打つたびにその部分全体を色付けし直す（46MB で 1 文字 11 秒）。
;; `my/large-file-size' より大きいファイルは、色付けを 1 行の中で済むものに絞った my/markdown-lite-mode で開く。
;; 見出しの移動（C-c C-j / M-n / M-p）は同じキーで使える。C-c C-m で markdown-mode に切り替える。
;; C-c C-c のプレビューは markdown-mode でしか動かないので、markdown-mode に切り替えてから始まる
(defconst my/markdown-lite-font-lock-keywords
  '(("^\\(#+\\)[ \t]+\\(.*\\)$" (1 'markdown-header-delimiter-face) (2 'markdown-header-face))
    ("^[ \t]*\\(```\\|~~~\\).*$" 0 'markdown-markup-face)
    ("`[^`\n]+`" 0 'markdown-inline-code-face)
    ("\\*\\*[^*\n]+\\*\\*" 0 'markdown-bold-face)
    ("\\[[^]\n]*\\]([^)\n]*)" 0 'markdown-link-face)
    ("^[ \t]*\\([-*+]\\|[0-9]+\\.\\)[ \t]" 1 'markdown-list-face)
    ("^>.*$" 0 'markdown-blockquote-face))
  "my/markdown-lite-mode の色付け（見出し・コードの区切り・`コード`・**太字**・リンク・リスト・引用）。")

(define-derived-mode my/markdown-lite-mode text-mode "MD軽量"
  "大きい Markdown 用の軽いモード。色付けは 1 行の中で済むものだけにする。"
  (require 'markdown-mode)              ; 色（face）を markdown-mode から借りる
  (setq-local font-lock-defaults '(my/markdown-lite-font-lock-keywords t))
  (setq-local outline-regexp "#+[ \t]")
  (setq-local outline-level (lambda () (- (match-end 0) (match-beginning 0) 1)))
  ;; imenu 標準の作り方は見出しが多いと遅く、5 秒で打ち切られて一覧が欠けるので、自分で集める
  (setq-local imenu-create-index-function #'my/markdown-lite-imenu-index))

(defun my/markdown-lite-imenu-index ()
  "見出しの一覧（C-c C-j）を上から順に作る。"
  (let (index)
    (save-excursion
      (goto-char (point-min))
      (while (re-search-forward "^#+[ \t]+\\(.*\\)$" nil t)
        (push (cons (match-string-no-properties 1) (match-beginning 0)) index)))
    (nreverse index)))

(define-key my/markdown-lite-mode-map (kbd "C-c C-j") #'imenu)
(define-key my/markdown-lite-mode-map (kbd "M-n") #'outline-next-heading)
(define-key my/markdown-lite-mode-map (kbd "M-p") #'outline-previous-heading)
(define-key my/markdown-lite-mode-map (kbd "C-c C-c") #'markdown-preview-mode)
(define-key my/markdown-lite-mode-map (kbd "C-c C-m") #'markdown-mode)

(defun my/markdown-mode-maybe ()
  "大きいファイルなら my/markdown-lite-mode、そうでなければ markdown-mode にする。"
  (if (my/large-buffer-p)
      (progn (my/markdown-lite-mode)
             (message "大きいファイルなので軽いモードで開きました（C-c C-m で markdown-mode）"))
    (markdown-mode)))
(add-to-list 'auto-mode-alist
             '("\\.\\(?:md\\|markdown\\|mkd\\|mdown\\|mkdn\\|mdwn\\)\\'" . my/markdown-mode-maybe))
