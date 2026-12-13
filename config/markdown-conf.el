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

(defconst my/markdown-preview-onmessage
  "var msg = $(event.data), content = msg.find('#content'), pos = msg.find('#position-percentage');
             if (content.length) {
               $('#markdown-body').html(content.html()).trigger('mdContentChange');
               ${MD_JS_ONUPDATE}
             }
             if (pos.length) { window.scrollTo(0, $(document).height() * (pos.html() / 100)); }"
  "ブラウザが Emacs から受け取ったときの処理。中身が来たら書き換え、位置が来たらすぐそこへスクロールする。")

(defun my/markdown-preview-make-template (base)
  "雛形 BASE の受け取りの処理を `my/markdown-preview-onmessage' に差し替えた雛形を作り、そのファイル名を返す。
元の雛形は、受け取るたびにページ全体を書き換えて 0.6 秒かけてスクロールする。"
  (let ((file (expand-file-name "preview-template.html" my/markdown-preview-assets-dir)))
    (make-directory my/markdown-preview-assets-dir t)
    (with-temp-file file
      (insert-file-contents base)
      (if (re-search-forward "\\$(\"#markdown-body\").html(.*\n.*\n.*animate.*\n *\\${MD_JS_ONUPDATE}" nil t)
          (replace-match my/markdown-preview-onmessage t t)
        (message "プレビューの雛形が想定と違うので、受け取りの処理は元のままにしました")))
    file))

(defun my/markdown-preview-setup (&rest _)
  "手元にあるかどうかに合わせて、プレビューで読み込むものと開き方を決める。"
  (setq markdown-preview-stylesheets
        (mapcar #'my/markdown-preview-asset '("github-markdown-dark.min.css" "github-dark.min.css")))
  (setq markdown-preview-javascript
        (mapcar #'my/markdown-preview-asset '("highlight.min.js" "mermaid.min.js")))
  (if (my/markdown-preview-local-p)
      ;; 手元のファイル（file://）を読めるように、プレビューもファイルとして開く
      (setq markdown-preview--preview-template
            (my/markdown-preview-make-template (expand-file-name "preview.html" my/markdown-preview-assets-dir))
            markdown-preview-auto-open 'file)
    (setq markdown-preview--preview-template
          (my/markdown-preview-make-template (expand-file-name "preview.html" markdown-preview--home-dir))
          markdown-preview-auto-open 'http)))

(use-package markdown-preview-mode
  :ensure t
  :custom
  (markdown-preview-delay-time 0.5)
  ;; ページ全体を GitHub のダークテーマの背景色にし、本文は GitHub と同じ 980px にする。
  ;; 右上のボタンで「980px」と「横幅いっぱい」を切り替える（最後に選んだ方をブラウザが覚える）。
  ;; 見出しの目次は左に隠してあり、画面の左端か左上の「目次」ボタンにマウスを乗せると出る（クリックでその見出しへ飛ぶ）。
  ;; 「目次」ボタンをクリックすると出しっぱなしにする / 戻す（最後の状態をブラウザが覚える）。
  ;; 目次では、今読んでいる見出し（画面の上のほうにある最後の見出し）に色が付く。
  ;; Mermaid は暗い色で、自分では描かせず更新のたびに描く
  (markdown-preview-script-oninit
   "document.head.insertAdjacentHTML('beforeend', '<style>html,body{margin:0;background:#0d1117}.markdown-body{box-sizing:border-box;max-width:980px;margin:0 auto;padding:45px}body.my-wide .markdown-body{max-width:none}.markdown-body ul.task-list{list-style:none;padding-left:2em}.markdown-body ul.task-list input{width:1em;height:1em;vertical-align:-.15em;margin:0 .5em 0 -1.5em}.markdown-body pre.mermaid{background:transparent;text-align:center}#my-width-toggle,#my-toc-toggle{position:fixed;top:8px;z-index:10;padding:4px 10px;font-size:12px;color:#c9d1d9;background:#21262d;border:1px solid #30363d;border-radius:6px;cursor:pointer;opacity:.6}#my-width-toggle{right:8px}#my-toc-toggle{left:8px}#my-width-toggle:hover,#my-toc-toggle:hover{opacity:1}#my-toc{position:fixed;top:0;left:0;bottom:0;z-index:9;width:260px;overflow-y:auto;box-sizing:border-box;padding:44px 8px 24px;background:#010409;border-right:1px solid #30363d;font-size:13px;line-height:1.5;transform:translateX(-100%);transition:transform .15s}#my-toc-edge{position:fixed;top:0;left:0;bottom:0;width:10px;z-index:8}body.my-toc-open #my-toc,#my-toc:hover,#my-toc-toggle:hover ~ #my-toc,#my-toc-edge:hover ~ #my-toc{transform:none}body.my-toc-open{padding-left:260px}body.my-toc-open #my-toc-toggle{opacity:1;border-color:#8b949e}#my-toc a{display:block;padding:2px 8px;border-radius:4px;color:#9198a1;text-decoration:none;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}#my-toc a:hover{color:#f0f6fc;background:#21262d}#my-toc a.my-toc-h1{color:#f0f6fc;font-weight:600}#my-toc a.my-toc-h2{padding-left:18px}#my-toc a.my-toc-h3{padding-left:30px}#my-toc a.my-toc-h4,#my-toc a.my-toc-h5,#my-toc a.my-toc-h6{padding-left:42px}#my-toc .my-toc-empty{color:#6e7681;padding:2px 8px}#my-toc a.my-toc-active{color:#f0f6fc;background:#1f6feb33;box-shadow:inset 2px 0 0 #2f81f7}</style>');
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
// <base> で相対パスの基準を md のフォルダにしているので、ページ内のリンク（#見出し）はここで飛ばす
document.addEventListener('click', function (e) {
  var a = e.target.closest ? e.target.closest('a') : null;
  var href = a ? a.getAttribute('href') : null;
  if (!href || href.charAt(0) !== '#') { return; }
  e.preventDefault();
  var el = href.length > 1 ? document.getElementById(decodeURIComponent(href.slice(1))) : null;
  if (el) { el.scrollIntoView({behavior: 'smooth', block: 'start'}); }
});
window.myBuildToc = function () {
  var toc = document.getElementById('my-toc');
  if (!toc) { return; }
  toc.innerHTML = '';
  var hs = document.querySelectorAll('#markdown-body h1, #markdown-body h2, #markdown-body h3, #markdown-body h4, #markdown-body h5, #markdown-body h6');
  window.myTocItems = [];
  [].forEach.call(hs, function (h) {
    var a = document.createElement('a');
    a.href = '#';
    a.textContent = h.textContent;
    a.title = h.textContent;
    a.className = 'my-toc-' + h.tagName.toLowerCase();
    a.onclick = function (e) { e.preventDefault(); h.scrollIntoView({behavior: 'smooth', block: 'start'}); };
    toc.appendChild(a);
    window.myTocItems.push([h, a]);
  });
  if (hs.length === 0) { toc.innerHTML = '<div class=my-toc-empty>見出しがありません</div>'; }
  window.myTocActive = null;
  window.myUpdateTocActive();
};
// 目次で、今読んでいるところ（画面の上のほうにある最後の見出し）に色を付け、目次の中で見える位置に出す
window.myUpdateTocActive = function () {
  var items = window.myTocItems || [];
  if (items.length === 0) { return; }
  var cur = items[0];
  var atBottom = window.innerHeight + window.scrollY >= document.documentElement.scrollHeight - 2;
  for (var i = 0; i < items.length; i++) {
    if (items[i][0].getBoundingClientRect().top <= 80) { cur = items[i]; } else { break; }
  }
  if (atBottom) { cur = items[items.length - 1]; } // 最後まで読んだら最後の見出し
  if (window.myTocActive === cur[1]) { return; }
  if (window.myTocActive) { window.myTocActive.classList.remove('my-toc-active'); }
  window.myTocActive = cur[1];
  cur[1].classList.add('my-toc-active');
  var toc = document.getElementById('my-toc'), a = cur[1];
  if (a.offsetTop < toc.scrollTop + 40 || a.offsetTop > toc.scrollTop + toc.clientHeight - 40) {
    toc.scrollTop = a.offsetTop - toc.clientHeight / 3;
  }
};
window.myTocTick = false;
window.addEventListener('scroll', function () {
  if (window.myTocTick) { return; }
  window.myTocTick = true;
  requestAnimationFrame(function () { window.myTocTick = false; window.myUpdateTocActive(); });
});
window.addEventListener('resize', function () { window.myUpdateTocActive(); });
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
  }, Promise.resolve()).then(function () { if (window.myUpdateTocActive) { window.myUpdateTocActive(); } });
}")
  :config
  (my/markdown-preview-setup)
  ;; プレビューを始めるたびに決め直す（あとからダウンロードしても再起動はいらない）
  (advice-add 'markdown-preview--start :before #'my/markdown-preview-setup))

;; プレビューの送り方 ################
;; 元の送り方は、Emacs で手を止めるたびに（中身が変わっていなくても）次のことをしていた。
;;   - pandoc の変換が終わるまで Emacs を止める（20KB の md でも 0.25 秒。打ち始めと重なると入力が遅れる）
;;   - ブラウザのページを全部書き換え、Emacs のカーソル位置まで 0.6 秒かけてスクロールする
;;     （ブラウザで読んでいても引き戻され、途中で Mermaid の図が描き直されて高さが変わると画面が揺れる）
;; そこで、中身が変わったときだけ pandoc を裏で動かして送り、カーソルの行が変わったときだけすぐスクロールさせる。
;; スクロール位置はそのとき表示中のバッファではなく Markdown のバッファで計算する（元は空のバッファで 0 で割って止まった）
(defvar-local my/markdown-preview-sent-tick nil "最後にブラウザへ送ったときの中身の版。")
(defvar-local my/markdown-preview-sent-line nil "最後にブラウザへ送ったときのカーソルの行。")
(defvar-local my/markdown-preview-process nil "変換中の pandoc。")
(defvar-local my/markdown-preview-tmp nil "pandoc に渡す一時ファイル。")

(defun my/markdown-preview-cleanup (&rest _)
  "プレビューを止めたときやバッファを閉じたときに、変換中の pandoc を止め、一時ファイルとページを消す。"
  (when (process-live-p my/markdown-preview-process)
    (delete-process my/markdown-preview-process))
  (when (and my/markdown-preview-tmp (file-exists-p my/markdown-preview-tmp))
    (delete-file my/markdown-preview-tmp))
  ;; 一時フォルダに置いたページ（元の関数は md のフォルダのものしか消さない）
  (when (and (local-variable-p 'markdown-preview-file-name)
             (file-name-absolute-p markdown-preview-file-name)
             (file-exists-p markdown-preview-file-name))
    (delete-file markdown-preview-file-name))
  (setq my/markdown-preview-tmp nil
        my/markdown-preview-sent-tick nil
        my/markdown-preview-sent-line nil))
(add-hook 'kill-buffer-hook #'my/markdown-preview-cleanup)

(defun my/markdown-preview-percent (line)
  "LINE がバッファのどのあたりか（0〜100）を文字列で返す。"
  (let ((lines (count-lines (point-min) (point-max))))
    (if (zerop lines) "0" (number-to-string (truncate (* 100 (/ (float (1- line)) lines)))))))

(defun my/markdown-preview-send-text (websocket html percent)
  "HTML（nil なら送らない）とスクロール位置 PERCENT（nil ならスクロールしない）をブラウザに送る。"
  (when (websocket-openp websocket)
    (websocket-send-text
     websocket
     (concat "<div>"
             (if percent (concat "<span id='position-percentage'>" percent "</span>") "")
             (if html (concat "<div id='content'>" html "</div>") "")
             "</div>"))))

(defun my/markdown-preview-convert-sentinel (proc _event)
  "変換が終わったら、結果をブラウザへ送る。"
  (unless (process-live-p proc)
    (let ((out (process-buffer proc)))
      (when (and (eq (process-status proc) 'exit) (zerop (process-exit-status proc)))
        (my/markdown-preview-send-text (process-get proc 'websocket)
                                       (with-current-buffer out (buffer-string))
                                       (process-get proc 'percent)))
      (kill-buffer out))))

(defun my/markdown-preview-convert (websocket percent)
  "今のバッファを裏で pandoc（`markdown-command'）にかけ、終わったら PERCENT と一緒にブラウザへ送る。"
  (if (not (executable-find (car (split-string markdown-command))))
      (progn (setq my/markdown-preview-sent-tick nil) ; 入れたあとに手を止めたら送り直す
             (message "プレビューの変換コマンド %s が見つかりません" (car (split-string markdown-command))))
    (my/markdown-preview-convert-1 websocket percent)))

(defun my/markdown-preview-convert-1 (websocket percent)
  (when (process-live-p my/markdown-preview-process)
    ;; 前の変換は古いので捨てる。まだ送っていないスクロール位置は引き継ぐ
    (setq percent (or percent (process-get my/markdown-preview-process 'percent)))
    (delete-process my/markdown-preview-process))
  ;; 中身は一時ファイルで渡す（パイプで渡すと、pandoc が読み終わるまで Emacs が待たされる）
  (let* ((tmp (or my/markdown-preview-tmp
                  (setq my/markdown-preview-tmp (make-temp-file "markdown-preview-" nil ".md"))))
         (_ (let ((coding-system-for-write 'utf-8))
              (write-region nil nil tmp nil 'silent)))
         (out (generate-new-buffer " *markdown-preview-output*"))
         (proc (make-process
                :name "markdown-preview" :buffer out
                :command (append (split-string markdown-command) (list tmp))
                :coding 'utf-8 :connection-type 'pipe :noquery t
                :stderr (with-current-buffer (get-buffer-create " *markdown-preview-errors*")
                          (erase-buffer) (current-buffer)) ; 最後の変換のエラーだけ残す
                :sentinel #'my/markdown-preview-convert-sentinel)))
    ;; このファイルは lexical-binding ではないので、送り先とスクロール位置はプロセスに持たせる
    (process-put proc 'websocket websocket)
    (process-put proc 'percent percent)
    (setq my/markdown-preview-process proc)))

(defun my/markdown-preview-send-preview-to (websocket preview-uuid &optional only-changes)
  "PREVIEW-UUID の Markdown をブラウザに送る。ONLY-CHANGES なら、変わったものだけ送る。"
  (let ((buf (get-buffer (or (gethash preview-uuid markdown-preview--preview-buffers) ""))))
    (when buf
      (with-current-buffer buf
        (let* ((tick (buffer-chars-modified-tick))
               (line (line-number-at-pos))
               (changed (or (not only-changes) (not (eql tick my/markdown-preview-sent-tick))))
               (percent (and (or (not only-changes) (not (eql line my/markdown-preview-sent-line)))
                             (my/markdown-preview-percent line))))
          (setq my/markdown-preview-sent-tick tick
                my/markdown-preview-sent-line line)
          (cond (changed (my/markdown-preview-convert websocket percent))
                (percent (my/markdown-preview-send-text websocket nil percent))))))))

;; 元は Emacs の中の WebSocket クライアントを経由し、中継先をそのとき表示中のバッファで決めるので、
;; 別のバッファにいると届かない。ブラウザの接続へ直接送る
;; （ブラウザがつながったときは元の関数から全部送り、手を止めたときと保存したときはここから変わったものだけ送る）
(defun my/markdown-preview-send-preview (preview-uuid)
  (let ((ws (gethash preview-uuid markdown-preview--remote-clients)))
    (when (and ws (websocket-openp ws))
      (my/markdown-preview-send-preview-to ws preview-uuid t))))

(with-eval-after-load 'markdown-preview-mode
  (advice-add 'markdown-preview--send-preview-to :override #'my/markdown-preview-send-preview-to)
  (advice-add 'markdown-preview--send-preview :override #'my/markdown-preview-send-preview)
  (advice-add 'markdown-preview--stop :after #'my/markdown-preview-cleanup))

;; 複数のファイルを同時にプレビューする ################
;; 元は、プレビューのページを md と同じフォルダの .markdown-preview.html 1 つに書くので、
;; 同じフォルダの md を 2 つプレビューすると両方のタブに後のほうが出る（片方を止めるとページも消える）。
;; また、手を止めたら送るタイマーを全部のバッファで 1 つの変数に入れるので、
;; 1 つ止めると最後に始めたファイルの更新が止まり、止めたファイルのタイマーは残る。
;; ページは md ごとに別のファイルにして OS の一時フォルダ（`temporary-file-directory'。Linux は /tmp、
;; Mac はユーザーごとの一時フォルダ）にまとめ、タイマーはバッファごとに持つ。
;; 一時フォルダが使えないときは md と同じフォルダに置く。
;; ページが別のフォルダにあっても md の相対パスの画像やリンクが出るように、ページに <base> で md のフォルダを書く
(defun my/markdown-preview-page-dir ()
  "プレビューのページを置く一時フォルダ。作れなければ nil。"
  (let ((dir (expand-file-name (format "emacs-markdown-preview-%d/" (user-uid)) temporary-file-directory)))
    (condition-case nil
        (progn (unless (file-directory-p dir)
                 (make-directory dir t)
                 (set-file-modes dir #o700))   ; 自分だけが読めるようにする
               (and (file-writable-p dir) dir))
      (error nil))))

(defun my/markdown-preview-per-buffer (&rest _)
  (let* ((key (or buffer-file-name (buffer-name)))
         (name (format "markdown-preview-%s-%s.html"
                       (replace-regexp-in-string "[^[:alnum:]_.-]" "_" (file-name-base key))
                       (substring (md5 key) 0 8)))
         (dir (my/markdown-preview-page-dir)))
    (setq-local markdown-preview-file-name
                (if dir (expand-file-name name dir) (concat "." name))))
  (setq-local markdown-preview--idle-timer nil))

(defun my/markdown-preview-add-base (preview-uuid preview-file)
  "書き出したページ PREVIEW-FILE に、相対パスの基準（md のフォルダ）を書き足す。"
  (require 'url-util)
  (let ((base (if (eq markdown-preview-auto-open 'http)
                  (format "/mdp/%s/" preview-uuid) ; http のときはサーバーが md のフォルダから返す
                (url-encode-url (concat "file://" (expand-file-name default-directory))))))
    (with-temp-file preview-file
      (insert-file-contents preview-file)
      (when (re-search-forward "<head[^>]*>" nil t)
        (insert "\n<base href=\"" base "\">")))))

;; http で開くとき（手元に CSS などがないとき）のサーバー。
;; 元は、ページのファイル名をそのとき表示中のバッファで決め、画像などは最初にプレビューを始めた md のフォルダから探す。
;; ページはブラウザが指定したプレビュー（uuid）のものを返し、/mdp/<uuid>/ の下はその md のフォルダから返す
(defun my/markdown-preview-buffer-of (uuid)
  (let ((name (and uuid (gethash uuid markdown-preview--preview-buffers))))
    (and name (get-buffer name))))

(defun my/markdown-preview-http-handler (request)
  (require 'url-util)
  (let* ((process (slot-value request 'process))
         (headers (slot-value request 'headers))
         (path (substring (cdr (assoc :GET headers)) 1)))
      (cond
       ((string= path "")
        (let ((buf (my/markdown-preview-buffer-of (markdown-preview--parse-uuid headers))))
          (if buf
              (ws-send-file process (with-current-buffer buf
                                      (expand-file-name markdown-preview-file-name default-directory)))
            (ws-send-404 process))))
       ((string= path "favicon.ico")
        (ws-send-file process (expand-file-name path markdown-preview--home-dir)))
       ((string-match "\\`mdp/\\([-0-9a-f]+\\)/\\(.*\\)\\'" path)
        (let* ((buf (my/markdown-preview-buffer-of (match-string 1 path)))
               (file (and buf (expand-file-name
                               (decode-coding-string (url-unhex-string (match-string 2 path)) 'utf-8)
                               (buffer-local-value 'default-directory buf)))))
          (if (and file (file-regular-p file))
              (ws-send-file process file)
            (ws-send-404 process))))
       (t (ws-send-404 process)))))

(defun my/markdown-preview-start-http-server (port)
  (unless markdown-preview--http-server
    (advice-add 'make-network-process :filter-args #'markdown-preview--fix-network-process-wait)
    (unwind-protect
        (setq markdown-preview--http-server
              (ws-start #'my/markdown-preview-http-handler port nil :host markdown-preview-http-host))
      (advice-remove 'make-network-process #'markdown-preview--fix-network-process-wait))))

(with-eval-after-load 'markdown-preview-mode
  (advice-add 'markdown-preview--start :before #'my/markdown-preview-per-buffer)
  (advice-add 'markdown-preview--read-preview-template :after #'my/markdown-preview-add-base)
  (advice-add 'markdown-preview--start-http-server :override #'my/markdown-preview-start-http-server))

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
;; C-c C-c のプレビューは markdown-mode でしか動かないので、markdown-mode に切り替えてから始める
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
  (setq-local imenu-create-index-function #'my/markdown-lite-imenu-index)
  (setq-local imenu-auto-rescan t))     ; 足した見出しもすぐ一覧に出す（6 万個で 0.1 秒）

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
(defun my/markdown-lite-preview ()
  "markdown-mode に切り替えてからプレビューを始める。
（markdown-preview-mode は自分で markdown-mode に切り替えると、その途中でオンにしたことが消えて始まらない）"
  (interactive)
  (markdown-mode)
  (markdown-preview-mode 1))
(define-key my/markdown-lite-mode-map (kbd "C-c C-c") #'my/markdown-lite-preview)
(define-key my/markdown-lite-mode-map (kbd "C-c C-m") #'markdown-mode)

(defun my/markdown-mode-maybe ()
  "大きいファイルなら my/markdown-lite-mode、そうでなければ markdown-mode にする。"
  (if (my/large-buffer-p)
      (progn (my/markdown-lite-mode)
             (message "大きいファイルなので軽いモードで開きました（C-c C-m で markdown-mode）"))
    (markdown-mode)))
(add-to-list 'auto-mode-alist
             '("\\.\\(?:md\\|markdown\\|mkd\\|mdown\\|mkdn\\|mdwn\\)\\'" . my/markdown-mode-maybe))
