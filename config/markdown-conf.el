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

(defconst my/markdown-preview-percent-id "position-percentage"
  "ファイルの何 % あたりかを入れる要素の id（元の雛形と同じ名前）。")
(defconst my/markdown-preview-heading-id "position-heading"
  "見出しで決めた位置を入れる要素の id。中身は「見出しの番号,見出しの間の割合,見出しの数,画面の高さの割合」。")

(defconst my/markdown-preview-onmessage
  (format "var msg = $(event.data), content = msg.find('#content'), pos = msg.find('#%s'), hpos = msg.find('#%s');
             if (content.length) {
               $('#markdown-body').html(content.html()).trigger('mdContentChange');
               ${MD_JS_ONUPDATE}
             }
             if (!(hpos.length && window.myScrollToHeading && window.myScrollToHeading(hpos.html().split(',').map(Number))) && pos.length) {
               window.scrollTo(0, $(document).height() * (pos.html() / 100));
             }"
          my/markdown-preview-percent-id my/markdown-preview-heading-id)
  "ブラウザが Emacs から受け取ったときの処理。中身が来たら書き換え、位置が来たらすぐそこへスクロールする。
位置は、見出しで合わせられればそれを使い、合わせられなければファイルの何 % あたりかで決める。")

(defconst my/markdown-preview-template-rewrites
  `(;; 元は、受け取るたびにページ全体を書き換えて 0.6 秒かけてスクロールする
    ("受け取りの処理"
     "\\$(\"#markdown-body\").html(.*\n.*\n.*animate.*\n *\\${MD_JS_ONUPDATE}"
     ,my/markdown-preview-onmessage)
    ;; プレビューから Emacs へ送れるように（見出しをクリックしたとき）、接続をページの JS から使えるようにする
    ("ブラウザから Emacs への送信"
     ,(regexp-quote "var socket = new WebSocket(")
     "var socket = window.myPreviewSocket = new WebSocket("))
  "プレビューの雛形の書き換え。(説明 正規表現 置き換える文字列) のリスト。")

(defun my/markdown-preview--rewrite-template ()
  "今のバッファ（雛形）に `my/markdown-preview-template-rewrites' を当てる。見つからないものは元のままにする。"
  (dolist (rewrite my/markdown-preview-template-rewrites)
    (goto-char (point-min))
    (if (re-search-forward (nth 1 rewrite) nil t)
        (replace-match (nth 2 rewrite) t t)
      (message "プレビューの雛形が想定と違うので、%s は元のままにしました" (nth 0 rewrite)))))

(defun my/markdown-preview-make-template (base)
  "雛形 BASE を書き換えた雛形を作り、そのファイル名を返す。"
  (let ((file (expand-file-name "preview-template.html" my/markdown-preview-assets-dir)))
    (make-directory my/markdown-preview-assets-dir t)
    (with-temp-file file
      (insert-file-contents base)
      (my/markdown-preview--rewrite-template))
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
  if (el) { el.scrollIntoView({behavior: 'smooth', block: 'start'}); window.mySendJump(el); }
});
window.myHeadingSelector = '#markdown-body h1, #markdown-body h2, #markdown-body h3, #markdown-body h4, #markdown-body h5, #markdown-body h6';
window.myHeadings = function () { return document.querySelectorAll(window.myHeadingSelector); };
// 見出し H へ Emacs のカーソルも移すように頼む（合図と uuid は Emacs が window.myPreviewConfig に書いたもの）
window.mySendJump = function (h) {
  var hs = window.myHeadings(), k = Array.prototype.indexOf.call(hs, h), ws = window.myPreviewSocket;
  var config = window.myPreviewConfig || {};
  if (k < 0 || !ws || ws.readyState !== 1 || !config.jumpPrefix || !config.uuid) { return; }
  ws.send(config.jumpPrefix + ' ' + config.uuid + ' ' + k + ' ' + hs.length);
};
// 見出しをクリックしたら（文字を選んだときやリンクを押したときは除く）
document.addEventListener('click', function (e) {
  var h = e.target.closest ? e.target.closest(window.myHeadingSelector) : null;
  if (!h || e.target.closest('a') || !window.getSelection().isCollapsed) { return; }
  window.mySendJump(h);
});
window.myBuildToc = function () {
  var toc = document.getElementById('my-toc');
  if (!toc) { return; }
  toc.innerHTML = '';
  var hs = window.myHeadings();
  window.myTocItems = [];
  [].forEach.call(hs, function (h) {
    var a = document.createElement('a');
    a.href = '#';
    a.textContent = h.textContent;
    a.title = h.textContent;
    a.className = 'my-toc-' + h.tagName.toLowerCase();
    a.onclick = function (e) { e.preventDefault(); h.scrollIntoView({behavior: 'smooth', block: 'start'}); window.mySendJump(h); };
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
window.myRealignWithinMs = 3000;
window.myScrollToHeading = function (a) {
  var k = a[0], frac = a[1], total = a[2], wf = a[3];
  var hs = window.myHeadings();
  if (hs.length !== total || k >= total) { return false; }
  var top = function (el) { return el.getBoundingClientRect().top + window.scrollY; };
  var y0 = k < 0 ? 0 : top(hs[k]);
  var y1 = k + 1 < hs.length ? top(hs[k + 1]) : document.documentElement.scrollHeight;
  window.myLastHeadingPos = {a: a, t: Date.now()};
  window.scrollTo(0, y0 + (y1 - y0) * frac - window.innerHeight * wf);
  return true;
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
  }, Promise.resolve()).then(function () {
    var last = window.myLastHeadingPos;
    if (last && Date.now() - last.t < window.myRealignWithinMs) { window.myScrollToHeading(last.a); }
    if (window.myUpdateTocActive) { window.myUpdateTocActive(); }
  });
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

(defun my/markdown-preview-cleanup-all ()
  "Emacs を終えるときに、全部のバッファのプレビューの一時ファイルとページを消す
（Emacs を終えるときは、バッファを閉じたときの処理が走らない）。"
  (dolist (buffer (buffer-list))
    (with-current-buffer buffer
      (when (or my/markdown-preview-tmp (bound-and-true-p markdown-preview-mode))
        (my/markdown-preview-cleanup)))))
(add-hook 'kill-emacs-hook #'my/markdown-preview-cleanup-all)

;; 見出しを探す ################
;; プレビューのスクロール位置と、大きいファイル用の軽いモードの見出し一覧（C-c C-j）で使う。
;; pandoc（gfm）と同じ数え方にする: コードブロックの中は除き、引用の中の見出しと、
;; 次の行を === か --- にして作る見出しも数える
(defconst my/markdown-block-marker-regexp
  (rx bol (** 0 3 " ") (* ">" (* (any " \t")))
      (group (or (seq (** 1 6 "#") (or (any " \t") eol))
                 (>= 3 "`")
                 (>= 3 "~")
                 (seq (+ "=") (* (any " \t")) eol)
                 (seq (+ "-") (* (any " \t")) eol))))
  "見出し・コードブロックの区切り・見出しの下線になりうる行。1 番目のグループが印の部分。")

(defconst my/markdown-list-item-regexp
  (rx (** 0 3 " ") (or (any "-*+") (seq (+ digit) (any ".)"))) (or (any " \t") eol))
  "箇条書きの行。")

(defconst my/markdown-paragraph-line-regexp
  (rx (** 0 3 " ") (not (any " \t\n#>")))
  "普通の文の行になりうる行（空行・見出し・引用でない）。")

(defun my/markdown--fence-p (marker)
  "印 MARKER がコードブロックの区切りなら t。"
  (memq (aref marker 0) '(?` ?~)))

(defun my/markdown--fence-closes-p (marker fence)
  "印 MARKER（直後に point）が、FENCE で始まったコードブロックを閉じるなら t。
同じ記号で同じ長さ以上、後ろに何もない行で閉じる。"
  (and (eq (aref marker 0) (aref fence 0))
       (>= (length marker) (length fence))
       (looking-at-p "[ \t]*$")))

(defun my/markdown--paragraph-line-p ()
  "今の行が普通の文の行（次の行を === か --- にすると見出しになる行）なら t。"
  (and (looking-at-p my/markdown-paragraph-line-regexp)
       (not (looking-at-p my/markdown-list-item-regexp))
       (not (looking-at-p my/markdown-block-marker-regexp))))

(defun my/markdown--line-text ()
  "今の行の文字（前後の空白を除く）。"
  (string-trim (buffer-substring-no-properties (line-beginning-position) (line-end-position))))

(defun my/markdown--atx-title (start)
  "# で始まる見出しの、START（# の直後）から行末までの見出しの文字（後ろの # は除く）。"
  (string-trim (replace-regexp-in-string
                "[ \t]+#+[ \t]*\\'" ""
                (buffer-substring-no-properties start (line-end-position)))))

(defun my/markdown--setext-heading (line previous)
  "今の行（=== か ---）が前の行を見出しにするなら、その見出しを (行番号 位置 文字) で返す。
PREVIOUS は直前に見つけた見出し（同じ行を二度数えないため）。"
  (when (and (> line 1) (not (eql (car previous) (1- line))))
    (save-excursion
      (forward-line -1)
      (when (my/markdown--paragraph-line-p)
        (list (1- line) (point) (my/markdown--line-text))))))

(defun my/markdown-headings ()
  "バッファの見出しを、上から順に (行番号 位置 見出しの文字) のリストで返す。"
  (let ((headings nil) (fence nil) (line 1) (case-fold-search nil))
    (save-excursion
      (save-restriction
        (widen)
        (goto-char (point-min))
        (let ((last-bol (point)))
          (while (re-search-forward my/markdown-block-marker-regexp nil t)
            (let ((marker (match-string-no-properties 1))
                  (bol (line-beginning-position)))
              (setq line (+ line (count-lines last-bol bol))
                    last-bol bol)
              (cond
               (fence (when (my/markdown--fence-closes-p marker fence) (setq fence nil)))
               ((my/markdown--fence-p marker) (setq fence marker))
               ((eq (aref marker 0) ?#)
                (push (list line bol (my/markdown--atx-title (match-end 1))) headings))
               (t (let ((setext (my/markdown--setext-heading line (car headings))))
                    (when setext (push setext headings))))))
            (forward-line 1)))))
    (nreverse headings)))

;; スクロール位置 ################
;; カーソルがどの見出しの下の、どのあたりにいるかを送り、ブラウザでも同じ見出しの間の同じ割合のところへ合わせる。
;; ファイルの何 % あたりかだけで合わせると、大きな画像や図がある md ではずれるため
;; （pandoc に行番号を付けさせる方法は、HTML が 15 倍、変換が 5 倍遅くなるので使わない）。
;; ブラウザは、見出しの数が Emacs で数えたのと違えば、今までどおり % で合わせる。
;; カーソルが Emacs の画面の上から何割にあるかも送り、プレビューでも同じ高さに出す
(defvar my/markdown-preview-default-window-fraction 0.3
  "md が画面に出ていないときに、カーソルの行をプレビューの上から何割の高さに出すか。")

(defvar-local my/markdown-preview--heading-cache nil
  "(`buffer-chars-modified-tick' . 見出しの行番号のベクタ)。中身が変わったときだけ数え直すため。")

(defun my/markdown-preview-heading-lines ()
  "見出しの行番号のベクタ（昇順）を返す。"
  (let ((tick (buffer-chars-modified-tick)))
    (unless (eql (car my/markdown-preview--heading-cache) tick)
      (setq my/markdown-preview--heading-cache
            (cons tick (vconcat (mapcar #'car (my/markdown-headings))))))
    (cdr my/markdown-preview--heading-cache)))

(defun my/sorted-vector-count-<= (vec value)
  "昇順のベクタ VEC で、VALUE 以下の要素がいくつあるかを返す（二分探索）。"
  (let ((lo 0) (hi (length vec)))
    (while (< lo hi)
      (let ((mid (/ (+ lo hi) 2)))
        (if (<= (aref vec mid) value) (setq lo (1+ mid)) (setq hi mid))))
    lo))

(defun my/markdown-preview--percent (line total-lines)
  "LINE がファイルの何 % あたりか（0〜100 の整数）。"
  (if (zerop total-lines) 0 (truncate (* 100 (/ (float (1- line)) total-lines)))))

(defun my/markdown-preview--section (line heading-lines total-lines)
  "LINE がどの見出しの下の、どのあたりかを (見出しの番号 . 割合) で返す。
見出しの番号は 0 から数え、最初の見出しより前なら -1。割合は、その見出しから次の見出しまでの 0〜1。"
  (let* ((k (1- (my/sorted-vector-count-<= heading-lines line)))
         (from (if (< k 0) 1 (aref heading-lines k)))
         (to (if (< (1+ k) (length heading-lines)) (aref heading-lines (1+ k)) (1+ total-lines))))
    (cons k (if (> to from) (/ (float (- line from)) (- to from)) 0.0))))

(defun my/markdown-preview--window-fraction ()
  "カーソルの行が、md を出しているウィンドウの上から何割の高さにあるか（0〜1）。"
  (let ((win (get-buffer-window (current-buffer) t)))
    (if (not win)
        my/markdown-preview-default-window-fraction
      (min 1.0 (max 0.0 (/ (float (count-lines (window-start win) (window-point win)))
                           (max 1 (window-body-height win))))))))

(defun my/markdown-preview--position-element (id value)
  "ブラウザに送る位置の要素を作る。"
  (format "<span id='%s'>%s</span>" id value))

(defun my/markdown-preview-position (line)
  "LINE の位置を、ブラウザに送る形で返す。"
  (let* ((total-lines (count-lines (point-min) (point-max)))
         (percent (my/markdown-preview--position-element
                   my/markdown-preview-percent-id
                   (my/markdown-preview--percent line total-lines))))
    (if (my/large-buffer-p)               ; 大きいファイルでは見出しを数えない
        percent
      (let* ((heading-lines (my/markdown-preview-heading-lines))
             (section (my/markdown-preview--section line heading-lines total-lines)))
        (concat percent
                (my/markdown-preview--position-element
                 my/markdown-preview-heading-id
                 (format "%d,%.4f,%d,%.3f" (car section) (cdr section) (length heading-lines)
                         (my/markdown-preview--window-fraction))))))))

(defun my/markdown-preview-send-text (websocket html position)
  "HTML（nil なら送らない）とスクロール位置 POSITION（nil ならスクロールしない）をブラウザに送る。"
  (when (websocket-openp websocket)
    (websocket-send-text
     websocket
     (concat "<div>"
             (or position "")
             (if html (concat "<div id='content'>" html "</div>") "")
             "</div>"))))

(defun my/markdown-preview-convert-sentinel (proc _event)
  "変換が終わったら、結果をブラウザへ送る。"
  (unless (process-live-p proc)
    (let ((out (process-buffer proc)))
      (when (and (eq (process-status proc) 'exit) (zerop (process-exit-status proc)))
        (my/markdown-preview-send-text (process-get proc 'websocket)
                                       (with-current-buffer out (buffer-string))
                                       (process-get proc 'position)))
      (kill-buffer out))))

(defun my/markdown-preview-convert (websocket position)
  "今のバッファを裏で pandoc（`markdown-command'）にかけ、終わったら POSITION と一緒にブラウザへ送る。"
  (if (not (executable-find (car (split-string markdown-command))))
      (progn (setq my/markdown-preview-sent-tick nil) ; 入れたあとに手を止めたら送り直す
             (message "プレビューの変換コマンド %s が見つかりません" (car (split-string markdown-command))))
    (my/markdown-preview-convert-1 websocket position)))

(defun my/markdown-preview-convert-1 (websocket position)
  (when (process-live-p my/markdown-preview-process)
    ;; 前の変換は古いので捨てる。まだ送っていないスクロール位置は引き継ぐ
    (setq position (or position (process-get my/markdown-preview-process 'position)))
    (delete-process my/markdown-preview-process))
  ;; 中身は一時ファイルで渡す（パイプで渡すと、pandoc が読み終わるまで Emacs が待たされる）
  (let* ((tmp (or my/markdown-preview-tmp
                  (setq my/markdown-preview-tmp (my/make-temp-file "markdown-preview-" nil ".md"))))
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
    (process-put proc 'position position)
    (setq my/markdown-preview-process proc)))

;; どのプレビュー（uuid）がどのバッファかを、名前ではなくバッファそのもので覚える。
;; 元は名前で覚えるので、同じ名前のファイルを開いて名前が README.md<x> のように変わると、見つからなくなる
;; （名前が同じ別のバッファがあると、その中身が出る）
(defun my/markdown-preview-remember-buffer (&rest _)
  "今のバッファのプレビューの uuid を、このバッファに結び付ける（`markdown-preview--start' の後で呼ぶ）。"
  (when markdown-preview--uuid
    (puthash markdown-preview--uuid (current-buffer) markdown-preview--preview-buffers)))

(defun my/markdown-preview-buffer-of (uuid)
  "UUID のプレビューの Markdown のバッファ。閉じていたり、知らない uuid なら nil。"
  (let ((buffer (and uuid (gethash uuid markdown-preview--preview-buffers))))
    (and (bufferp buffer) (buffer-live-p buffer) buffer)))

(defun my/markdown-preview-send-preview-to (websocket preview-uuid &optional only-changes)
  "PREVIEW-UUID の Markdown をブラウザに送る。ONLY-CHANGES なら、変わったものだけ送る。"
  (let ((buf (my/markdown-preview-buffer-of preview-uuid)))
    (when buf
      (with-current-buffer buf
        (let* ((tick (buffer-chars-modified-tick))
               (line (line-number-at-pos))
               (changed (or (not only-changes) (not (eql tick my/markdown-preview-sent-tick))))
               (position (and (or (not only-changes) (not (eql line my/markdown-preview-sent-line)))
                              (my/markdown-preview-position line))))
          (setq my/markdown-preview-sent-tick tick
                my/markdown-preview-sent-line line)
          (cond (changed (my/markdown-preview-convert websocket position))
                (position (my/markdown-preview-send-text websocket nil position))))))))

;; 元は Emacs の中の WebSocket クライアントを経由し、中継先をそのとき表示中のバッファで決めるので、
;; 別のバッファにいると届かない。ブラウザの接続へ直接送る
;; （ブラウザがつながったときは元の関数から全部送り、手を止めたときと保存したときはここから変わったものだけ送る）
(defun my/markdown-preview-send-preview (preview-uuid)
  (let ((ws (gethash preview-uuid markdown-preview--remote-clients)))
    (when (and ws (websocket-openp ws))
      (my/markdown-preview-send-preview-to ws preview-uuid t))))

;; 元は、今いるバッファで手を止めたときと、保存したときにしか送らない。
;; Claude などが外でファイルを書き換えて読み直したとき（global-auto-revert-mode）は、今いるバッファでなくても送る
(defun my/markdown-preview-send-after-revert ()
  "読み直したバッファのプレビューに、変わった中身を送る。"
  (when markdown-preview--uuid
    (markdown-preview--send-preview markdown-preview--uuid)))

(defun my/markdown-preview-after-start (&rest _)
  "プレビューを始めたら、バッファを結び付け、読み直したときにも送るようにする。"
  (my/markdown-preview-remember-buffer)
  (add-hook 'after-revert-hook #'my/markdown-preview-send-after-revert nil t))

(defun my/markdown-preview-after-stop (&rest _)
  "プレビューを止めたら、読み直したときに送るのをやめ、変換中の pandoc や一時ファイルを片付ける。"
  (remove-hook 'after-revert-hook #'my/markdown-preview-send-after-revert t)
  (my/markdown-preview-cleanup))

(with-eval-after-load 'markdown-preview-mode
  (advice-add 'markdown-preview--send-preview-to :override #'my/markdown-preview-send-preview-to)
  (advice-add 'markdown-preview--send-preview :override #'my/markdown-preview-send-preview)
  (advice-add 'markdown-preview--start :after #'my/markdown-preview-after-start)
  (advice-add 'markdown-preview--stop :after #'my/markdown-preview-after-stop))

;; 複数のファイルを同時にプレビューする ################
;; 元は、プレビューのページを md と同じフォルダの .markdown-preview.html 1 つに書くので、
;; 同じフォルダの md を 2 つプレビューすると両方のタブに後のほうが出る（片方を止めるとページも消える）。
;; また、手を止めたら送るタイマーを全部のバッファで 1 つの変数に入れるので、
;; 1 つ止めると最後に始めたファイルの更新が止まり、止めたファイルのタイマーは残る。
;; ページは md ごとに別のファイルにして一時フォルダ（`my/temp-directory'。既定は OS の一時フォルダで、
;; Linux は /tmp、Mac はユーザーごとの一時フォルダ。local.el で変えられる）にまとめ、タイマーはバッファごとに持つ。
;; 一時フォルダが使えないときは md と同じフォルダに置く。
;; ページが別のフォルダにあっても md の相対パスの画像やリンクが出るように、ページに <base> で md のフォルダを書く
(defun my/markdown-preview-page-dir ()
  "プレビューのページを置く一時フォルダ。作れなければ nil。"
  (condition-case nil
      (let ((dir (expand-file-name (format "emacs-markdown-preview-%d/" (user-uid)) (my/temp-directory))))
        (unless (file-directory-p dir)
          (make-directory dir t)
          (set-file-modes dir #o700))     ; 自分だけが読めるようにする
        (and (file-writable-p dir) dir))
    (error nil)))

(defun my/markdown-preview-per-buffer (&rest _)
  (let* ((key (or buffer-file-name (buffer-name)))
         (name (format "markdown-preview-%s-%s.html"
                       (replace-regexp-in-string "[^[:alnum:]_.-]" "_" (file-name-base key))
                       (substring (md5 key) 0 8)))
         (dir (my/markdown-preview-page-dir)))
    (setq-local markdown-preview-file-name
                (if dir (expand-file-name name dir) (concat "." name))))
  (setq-local markdown-preview--idle-timer nil))

(defun my/markdown-preview--base-href (preview-uuid)
  "相対パスの基準（md のフォルダ）の URL。"
  (require 'url-util)
  (if (eq markdown-preview-auto-open 'http)
      (format "/mdp/%s/" preview-uuid)  ; http のときはサーバーが md のフォルダから返す
    (url-encode-url (concat "file://" (expand-file-name default-directory)))))

(defun my/markdown-preview--page-config (preview-uuid)
  "ページの JS に渡す値（window.myPreviewConfig）。"
  `((uuid . ,preview-uuid)
    (jumpPrefix . ,my/markdown-preview-jump-prefix)))

(defun my/markdown-preview--head-elements (preview-uuid)
  "ページの <head> に書き足す要素。相対パスの基準と、ページの JS に渡す値。"
  (require 'json)
  (concat "\n<base href=\"" (my/markdown-preview--base-href preview-uuid) "\">"
          "\n<script>window.myPreviewConfig = "
          (json-encode (my/markdown-preview--page-config preview-uuid))
          ";</script>"))

(defvar my/markdown-preview-title-format "%s"
  "プレビューのページのタイトル（ブラウザのタブに出る）。%s は md のファイル名。
プレビューかどうかはファビコンで分かるので、既定ではファイル名だけにする。")
(defconst my/markdown-preview-title-regexp "<title>[^<]*</title>"
  "雛形の中のタイトルの要素。")

(defun my/markdown-preview--title ()
  "今のバッファ（md）のプレビューのタイトル。保存していないバッファはバッファ名を使う。"
  (format my/markdown-preview-title-format
          (if buffer-file-name (file-name-nondirectory buffer-file-name) (buffer-name))))

(defun my/markdown-preview--set-title (title)
  "今のバッファ（ページ）のタイトルを TITLE にする。タイトルの要素がなければ何もしない。"
  (goto-char (point-min))
  (when (re-search-forward my/markdown-preview-title-regexp nil t)
    (replace-match (concat "<title>" (url-insert-entities-in-string title) "</title>") t t)))

(defun my/markdown-preview-add-head (preview-uuid preview-file)
  "書き出したページ PREVIEW-FILE の <head> に `my/markdown-preview--head-elements' を書き足し、
タイトルを md のファイル名にする。"
  (require 'url-util)
  (let ((title (my/markdown-preview--title)))
    (with-temp-file preview-file
      (insert-file-contents preview-file)
      (when (re-search-forward "<head[^>]*>" nil t)
        (insert (my/markdown-preview--head-elements preview-uuid)))
      (my/markdown-preview--set-title title))))

;; http で開くとき（手元に CSS などがないとき）のサーバー。
;; 元は、ページのファイル名をそのとき表示中のバッファで決め、画像などは最初にプレビューを始めた md のフォルダから探す。
;; ページはブラウザが指定したプレビュー（uuid）のものを返し、/mdp/<uuid>/ の下はその md のフォルダから返す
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
  (advice-add 'markdown-preview--read-preview-template :after #'my/markdown-preview-add-head)
  (advice-add 'markdown-preview--start-http-server :override #'my/markdown-preview-start-http-server))
;; プレビューで見出しをクリックすると、Emacs のカーソルもそこへ移る ################
;; ページの JS が「合図 uuid 見出しの番号 見出しの数」を WebSocket で送る（目次やページ内リンクで見出しへ飛んだときも）。
;; 合図と uuid は、ページの window.myPreviewConfig に書いておく（`my/markdown-preview--page-config'）。
;; 見出しの数が Emacs で数えたのと違うとき（打っている途中で、プレビューがまだ古いときなど）は移動しない
(defconst my/markdown-preview-jump-prefix "MDPM-Jump:" "プレビューから見出しへの移動を頼むときの合図。")
(defvar my/markdown-preview-jump-recenter 3 "移動した見出しを、ウィンドウの上から何行目に出すか。")

(defvar my/markdown-preview--upstream-on-message nil
  "markdown-preview-mode の WebSocket サーバーの、元の受け取りの処理。")

(defun my/markdown-preview--wrap-on-message (args)
  "`websocket-server' の引数 ARGS の受け取りの処理を `my/markdown-preview-on-message' にする。
プレビューのサーバー（`markdown-preview-ws-port'）のときだけ。元の処理は覚えておき、移動の頼み以外はそちらに渡す。"
  (let ((port (car args)) (plist (cdr args)))
    (if (and (boundp 'markdown-preview-ws-port) (eql port markdown-preview-ws-port)
             (plist-get plist :on-message))
        (progn (setq my/markdown-preview--upstream-on-message (plist-get plist :on-message))
               (cons port (plist-put (copy-sequence plist) :on-message #'my/markdown-preview-on-message)))
      args)))

(defun my/markdown-preview-on-message (websocket frame)
  "ブラウザから届いたものを処理する。見出しへの移動の頼みならここで、それ以外は元の処理で。"
  (let ((text (websocket-frame-payload frame)))
    (if (and (stringp text) (string-prefix-p my/markdown-preview-jump-prefix text))
        (my/markdown-preview-handle-jump (substring text (length my/markdown-preview-jump-prefix)))
      (funcall my/markdown-preview--upstream-on-message websocket frame))))

(defun my/markdown-preview--parse-jump (text)
  "「uuid 見出しの番号 見出しの数」の TEXT を (uuid 番号 数) にする。形が違えば nil。"
  (let ((fields (split-string text)))
    (when (and (= (length fields) 3)
               (string-match-p "\\`[0-9]+\\'" (nth 1 fields))
               (string-match-p "\\`[0-9]+\\'" (nth 2 fields)))
      (list (nth 0 fields) (string-to-number (nth 1 fields)) (string-to-number (nth 2 fields))))))

(defun my/markdown-preview-handle-jump (text)
  "ブラウザからの見出しへの移動の頼み TEXT を処理する。"
  (let* ((jump (my/markdown-preview--parse-jump text))
         (buffer (and jump (my/markdown-preview-buffer-of (nth 0 jump)))))
    (when buffer
      (with-current-buffer buffer
        (my/markdown-preview-goto-heading (nth 1 jump) (nth 2 jump))))))

(defun my/markdown--line-position (line)
  "LINE 行目の先頭の位置。"
  (save-excursion
    (save-restriction
      (widen)
      (goto-char (point-min))
      (forward-line (1- line))
      (point))))

(defun my/markdown--move-point-in-windows (pos)
  "今のバッファのカーソルを POS に移す。バッファを出しているウィンドウでも移し、
POS を上から `my/markdown-preview-jump-recenter' 行目に出す。"
  (goto-char pos)
  (dolist (window (get-buffer-window-list (current-buffer) nil t))
    (set-window-point window pos)
    (with-selected-window window
      (recenter my/markdown-preview-jump-recenter))))

(defun my/markdown-preview-goto-heading (index total)
  "INDEX 番目（0 から）の見出しへカーソルを移す。見出しの数が TOTAL でなければ移さない。"
  (let ((lines (my/markdown-preview-heading-lines)))
    (if (or (/= (length lines) total) (>= index total))
        (message "プレビューと見出しの数が合わないので移動しませんでした（プレビューの更新を待ってからもう一度）")
      (let ((line (aref lines index)))
        (my/markdown--move-point-in-windows (my/markdown--line-position line))
        ;; 動かしたのはプレビューに合わせるためなので、プレビューをスクロールし直さない
        (setq my/markdown-preview-sent-line line)))))

(with-eval-after-load 'websocket
  (advice-add 'websocket-server :filter-args #'my/markdown-preview--wrap-on-message))

;; C-c C-c でプレビューを出す / 止める（markdown-mode の C-c C-c で始まるメニューの代わり）
(with-eval-after-load 'markdown-mode
  (define-key markdown-mode-map (kbd "C-c C-c") #'markdown-preview-mode))

;; M-n / M-p は、ほかのモードの段落移動（大きな移動）にそろえて見出しの移動にする（元はリンクの移動）
(with-eval-after-load 'markdown-mode
  (define-key markdown-mode-map (kbd "M-n") #'markdown-outline-next)
  (define-key markdown-mode-map (kbd "M-p") #'markdown-outline-previous))

;; クリップボードの画像を貼り付ける ################
;; クリップボードに画像だけが入っているとき（スクリーンショットや「画像をコピー」のあと）に C-y を押すと、
;; 画像を md と同じフォルダの img/ に「日時.png」で保存し、![](img/…png) を入れる。そうでなければいつもの C-y。
;; C-c C-y は画像だけを貼る。画像を取り出すコマンドは OS で違うので env-conf.el の `my/clipboard-image-commands' で決める
(defvar my/markdown-image-dir "img" "貼り付けた画像を置くフォルダ（md のフォルダから見た相対パス）。")
(defvar my/markdown-image-name-format "%Y%m%d-%H%M%S" "貼り付けた画像のファイル名（`format-time-string' の形。拡張子は付けない）。")
(defvar my/markdown-yank-text-command #'my-yank "画像でないときに C-y で使う貼り付け（my-function.el）。")

(defun my/markdown--file-directory ()
  "今の md のフォルダ。まだ保存していなければエラー。"
  (if buffer-file-name
      (file-name-directory buffer-file-name)
    (user-error "先にファイルを保存してください（画像は md と同じフォルダに置きます）")))

(defun my/markdown-image--new-file (&optional base ext)
  "画像の保存先（まだないファイル名）を返す。フォルダもなければ作る。
BASE は拡張子を除いた名前（省略すると今の日時）、EXT は拡張子（省略すると png）。
同じ名前があれば「名前-1」「名前-2」… にする。"
  (let* ((dir (expand-file-name my/markdown-image-dir (my/markdown--file-directory)))
         (base (or base (format-time-string my/markdown-image-name-format)))
         (ext (or ext "png"))
         (file (expand-file-name (concat base "." ext) dir))
         (n 1))
    (make-directory dir t)
    (while (file-exists-p file)
      (setq file (expand-file-name (format "%s-%d.%s" base n ext) dir)
            n (1+ n)))
    file))

(defun my/markdown-image--save-clipboard ()
  "クリップボードの画像を保存し、そのファイル名を返す。画像がなければ nil（フォルダも作らない）。"
  (let ((tmp (my/make-temp-file "clipboard-image-" nil ".png")))
    (unwind-protect
        (when (my/clipboard-image-save tmp)
          (let ((file (my/markdown-image--new-file)))
            (rename-file tmp file)
            file))
      ;; 画像がなかったときやエラーのとき（移したあとは残っていない）
      (when (file-exists-p tmp) (delete-file tmp)))))

(defun my/markdown--link-target (file)
  "FILE を、md のリンクに書く形（md から見た相対パス。空白があれば <> で囲む）にする。"
  (let ((rel (file-relative-name file (my/markdown--file-directory))))
    (if (string-match-p "[ \t]" rel) (concat "<" rel ">") rel)))

(defun my/markdown-image--insert (target &optional point-after)
  "TARGET の画像を入れ、説明を打てるように [] の中にカーソルを置く。
POINT-AFTER なら、カーソルは入れた画像のあとに置く（続けて入れるとき）。"
  (insert "![](" target ")")
  (unless point-after
    (search-backward "](")))

(defun my/markdown-insert-clipboard-image ()
  "クリップボードの画像を保存して Markdown の画像を入れる。入れたら t、画像がなければ nil。"
  (let ((file (my/markdown-image--save-clipboard)))
    (when file
      (my/markdown-image--insert (my/markdown--link-target file))
      (message "%s に保存しました" (file-relative-name file (my/markdown--file-directory)))
      t)))

(defun my/markdown-paste-image ()
  "クリップボードの画像を `my/markdown-image-dir' に保存して、Markdown の画像を入れる。"
  (interactive "*")
  (my/markdown--file-directory)         ; 保存していなければここで止める
  (unless (my/markdown-insert-clipboard-image)
    (message "クリップボードに画像がありません")))

;; 表を貼る ################
;; Excel やスプレッドシートの範囲をコピーすると、クリップボードにはタブ区切りの文字が入る。
;; md で C-y を押したとき、それが表の形なら md の表にして入れ、列をそろえる（そのまま貼るなら M-x yank）
(defvar my/markdown-yank-table t "C-y で、タブ区切りの表を md の表にして貼るなら t。")
(defvar my/markdown-table-min-rows 2 "表とみなす最小の行数（1 行目は見出しの行になる）。")
(defvar my/markdown-table-min-columns 2 "表とみなす最小の列数。")
(defconst my/markdown-table-cell-newline "<br>" "セルの中の改行を、md の表で書く形。")

(defun my/tsv--normalize-newlines (text)
  "TEXT の改行を \\n にそろえる（Windows の \\r\\n、古い Mac の \\r）。"
  (replace-regexp-in-string "\r\n?" "\n" text))

(defun my/tsv-parse (text)
  "タブ区切りの TEXT を、行ごとのセルのリストにする。
\"…\" で囲んだセル（Excel が、改行・タブ・\" を含むセルをこう書く）は、その中の改行やタブもセルの一部とし、
\"\" は \" にする。最後の改行のあとの空の行は数えない。"
  (let ((text (my/tsv--normalize-newlines text))
        (rows nil) (row nil) (cell nil)
        (i 0) (quoted nil) (at-cell-start t))
    (while (< i (length text))
      (let ((c (aref text i)))
        (cond
         (quoted
          (cond ((and (eq c ?\") (< (1+ i) (length text)) (eq (aref text (1+ i)) ?\"))
                 (push c cell) (setq i (1+ i)))
                ((eq c ?\") (setq quoted nil))
                (t (push c cell))))
         ((and at-cell-start (eq c ?\")) (setq quoted t))
         ((eq c ?\t)
          (push (concat (nreverse cell)) row)
          (setq cell nil))
         ((eq c ?\n)
          (push (concat (nreverse cell)) row)
          (push (nreverse row) rows)
          (setq cell nil row nil))
         (t (push c cell)))
        (setq at-cell-start (memq c '(?\t ?\n))
              i (1+ i))))
    (when (or cell row)
      (push (concat (nreverse cell)) row)
      (push (nreverse row) rows))
    (nreverse rows)))

(defun my/markdown--table-rows-p (rows)
  "ROWS（`my/tsv-parse' の結果）が表の形なら t。
`my/markdown-table-min-rows' 行以上あり、
どの行も同じ数（`my/markdown-table-min-columns' 以上）の列があるとき。"
  (let ((columns (length (car rows)))
        (same t))
    ;; このファイルは lexical-binding ではないので、外の変数を使うラムダは使わない
    (dolist (row rows)
      (unless (= (length row) columns) (setq same nil)))
    (and (>= (length rows) my/markdown-table-min-rows)
         (>= columns my/markdown-table-min-columns)
         same)))

(defun my/markdown-table--cell (text)
  "セルの TEXT を md の表に書ける形にする（| を \\| に、改行を `my/markdown-table-cell-newline' に）。"
  (replace-regexp-in-string
   "\n" my/markdown-table-cell-newline
   (replace-regexp-in-string "|" "\\|" (string-trim text) t t)
   t t))

(defun my/markdown-table--row (cells)
  "セルのリスト CELLS を md の表の 1 行にする。"
  (concat "| " (mapconcat #'my/markdown-table--cell cells " | ") " |"))

(defun my/markdown-table-from-rows (rows)
  "ROWS を md の表の文字にする。1 行目を見出しの行にする（列はまだそろえない）。"
  (mapconcat #'identity
             (append (list (my/markdown-table--row (car rows))
                           (my/markdown-table--separator (length (car rows))))
                     (mapcar #'my/markdown-table--row (cdr rows)))
             "\n"))

(defun my/markdown-table--separator (columns)
  "COLUMNS 列の表の、見出しの下の区切りの行。"
  (concat "|" (mapconcat #'identity (make-list columns " --- ") "|") "|"))

(defun my/markdown-insert-table (table)
  "md の表の文字 TABLE を独立した行として入れ、列をそろえる。カーソルは表のあと。"
  (unless (bolp) (insert "\n"))
  (let ((start (point)))
    (insert table "\n")
    (save-excursion
      (goto-char start)
      (ignore-errors (markdown-table-align)))))

(defun my/markdown--clipboard-text ()
  "C-y で貼られる文字（クリップボードが新しければそれ）。"
  (ignore-errors (current-kill 0)))

(defun my/markdown-insert-clipboard-table ()
  "C-y で貼られる文字がタブ区切りの表なら、md の表にして入れる。入れたら t。"
  (let* ((text (and my/markdown-yank-table (my/markdown--clipboard-text)))
         (rows (and (stringp text) (string-match-p "\t" text) (my/tsv-parse text))))
    (when (and rows (my/markdown--table-rows-p rows))
      (my/markdown-insert-table (my/markdown-table-from-rows rows))
      (message "表にして貼りました（そのまま貼るなら C-/ のあと M-x yank）")
      t)))

(defun my/markdown--yank-image-p ()
  "C-y で画像を貼ってみるなら t。保存済みの md で、クリップボードが画像だけのとき。
種類を調べられないときは、画像を取り出すコマンドがあれば試す（なければ文字を貼る）。"
  (and buffer-file-name
       (pcase (my/clipboard-image-only-p)
         ('unknown (and (my/clipboard-image-command-available) t))
         (result result))))

(defun my/markdown-yank (n)
  "C-y。クリップボードの中身に合わせて貼る。
画像だけなら画像を、タブ区切りの表なら md の表を入れ、それ以外は `my/markdown-yank-text-command' で貼る。
N（数を付けた C-y）が 1 でなければ、いつもどおり N 回貼る。"
  (interactive "*p")
  (cond ((and (my/markdown--yank-image-p) (my/markdown-insert-clipboard-image)))
        ((and (= n 1) (my/markdown-insert-clipboard-table)))
        (t (funcall my/markdown-yank-text-command n))))

(defun my/markdown-bind-yank (map)
  "MAP の C-y と C-c C-y を、画像も貼れるものにする。
C-y（`my-yank' と `yank'）は `my/markdown-yank'、C-c C-y は `my/markdown-paste-image'。"
  (define-key map [remap my-yank] #'my/markdown-yank)
  (define-key map [remap yank] #'my/markdown-yank)
  (define-key map (kbd "C-c C-y") #'my/markdown-paste-image))

;; ファイルをドラッグして入れる ################
;; 画像を md にドラッグすると、img/ にコピーして ![](img/…) を入れる（md のフォルダの中の画像はコピーせずにリンクだけ）。
;; 画像以外のファイルは、コピーせずに [ファイル名](相対パス) を入れる
;; （markdown-mode の元の処理は、既定の `markdown-yank-dnd-method' では何も入れない）。
;; まだ保存していない md では、markdown-mode の元の処理にまかせる。
;; ドラッグしている間はカーソルがマウスの位置に付いてきて、そこに入る
(defvar my/markdown-image-extensions '("png" "jpg" "jpeg" "gif" "svg" "webp")
  "ドラッグしたときに img/ にコピーする画像の拡張子（小文字）。")

(defun my/markdown-image-file-p (file)
  "FILE が `my/markdown-image-extensions' の画像なら t。"
  (and (member (downcase (or (file-name-extension file) "")) my/markdown-image-extensions) t))

(defun my/markdown-image--copy-in (file)
  "画像 FILE を md から使える場所にして、そのファイル名を返す。
md のフォルダの中にあればそのまま、外にあれば `my/markdown-image-dir' にコピーする。"
  (if (file-in-directory-p file (my/markdown--file-directory))
      file
    (let ((copied (my/markdown-image--new-file (file-name-base file) (file-name-extension file))))
      (copy-file file copied)
      copied)))

(defun my/markdown-insert-image-file (file)
  "画像 FILE を md から使える場所にして、画像を入れる（カーソルは画像のあと）。"
  (my/markdown-image--insert (my/markdown--link-target (my/markdown-image--copy-in file)) t))

(defun my/markdown-insert-file-link (file)
  "FILE へのリンクを入れる（コピーはしない。カーソルはリンクのあと）。"
  (insert "[" (file-name-nondirectory file) "](" (my/markdown--link-target file) ")"))

(defun my/markdown-dnd-file (url action)
  "ドラッグされたファイル URL を入れる。画像は img/ に入れ、それ以外はリンクにする。"
  (let ((file (dnd-get-local-file-name url t)))
    (cond ((not (and buffer-file-name file))
           (markdown--dnd-local-file-handler url action))
          ((my/markdown-image-file-p file)
           (my/markdown-insert-image-file file)
           'copy)
          (t
           (my/markdown-insert-file-link file)
           'link))))

(defun my/markdown-dnd-files (urls action)
  "ドラッグされた複数のファイル URLS を、1 行に 1 つずつ入れる（Emacs 30 以降）。"
  (let ((first t) result)
    (dolist (url urls)
      (unless first (insert "\n"))
      (setq first nil
            result (my/markdown-dnd-file url action)))
    result))
(put 'my/markdown-dnd-files 'dnd-multiple-handler t)

(defconst my/markdown-original-dnd-handlers
  '(markdown--dnd-local-file-handler markdown--dnd-multi-local-file-handler)
  "markdown-mode がドラッグされたファイルに使う処理。")

(defun my/markdown-use-own-dnd ()
  "このバッファで、ドラッグされたファイルを `my/markdown-dnd-file' で受け取るようにする。"
  (require 'dnd)
  ;; このファイルは lexical-binding ではないので、外の変数を使うラムダは使わない
  (let ((handler (if (>= emacs-major-version 30) #'my/markdown-dnd-files #'my/markdown-dnd-file))
        (entries nil))
    (dolist (entry dnd-protocol-alist)
      (push (if (memq (cdr entry) my/markdown-original-dnd-handlers) (cons (car entry) handler) entry)
            entries))
    (setq-local dnd-protocol-alist (nreverse entries)))
  (setq-local dnd-indicate-insertion-point t))
(add-hook 'markdown-mode-hook #'my/markdown-use-own-dnd)

(with-eval-after-load 'markdown-mode
  (my/markdown-bind-yank markdown-mode-map))

;; コードブロック（```python など）の中を、その言語のモードと同じ色で表示する
(setq markdown-fontify-code-blocks-natively t)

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
  "見出しの一覧（C-c C-j）を上から順に作る（コードブロックの中の # は除く）。"
  (mapcar (lambda (heading) (cons (nth 2 heading) (nth 1 heading)))
          (my/markdown-headings)))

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
(my/markdown-bind-yank my/markdown-lite-mode-map)

(defun my/markdown-mode-maybe ()
  "大きいファイルなら my/markdown-lite-mode、そうでなければ markdown-mode にする。"
  (if (my/large-buffer-p)
      (progn (my/markdown-lite-mode)
             (message "大きいファイルなので軽いモードで開きました（C-c C-m で markdown-mode）"))
    (markdown-mode)))
(add-to-list 'auto-mode-alist
             '("\\.\\(?:md\\|markdown\\|mkd\\|mdown\\|mkdn\\|mdwn\\)\\'" . my/markdown-mode-maybe))
