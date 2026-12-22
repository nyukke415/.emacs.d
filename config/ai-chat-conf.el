;;; -*- lexical-binding: t -*-
;; AI とのチャット（ai-chat） ################
;; Claude と Copilot に、同じ画面・同じキーで頼む（中身は lisp/ai-chat/。公開を考えて英語で書いている）
;; チャットは agent-shell のふつうのバッファなので、検索・コピー・日本語の入力はいつもどおりできる
;;
;; 要るもの:
;;   Claude:  claude（Claude Code）と claude-agent-acp（npm install -g @agentclientprotocol/claude-agent-acp）
;;   Copilot: Copilot CLI（npm install -g @github/copilot。最初に copilot login）
;;
;; 使い方: F6 で今のプロジェクトのチャットを開く／隠す（まだなければ `ai-chat-default-backend' で始める）
;;         C-z の後に（キーの一覧は下の `my/ai-chat-keys'）
;;           C-a: AI を選んで開く   C-r: 選択範囲を引用する   C-e: 今の行のエラーを直させる
;;           C-s: 質問を書いて送る  C-b: チャットへ移る       C-q: チャットを終える
;;           C-t: F6 と同じく開く／隠す
;;           C-w: ファイルを書き換えるコマンドの扱いを選ぶ（止める／聞く／任せる）
;; AI の変更は VS Code と同じく、書き込まれたまま元のファイルのバッファに出る。
;; 入った行は緑、消えた行はその上に赤で「見せるだけ」（本文には入らないので、行番号・
;; コピー・検索・色付け・エラー表示は実際の中身どおり）。好きなときに塊ごとに決める
;;   C-c C-a: 塊を反映（範囲を選んでいればその行だけ、C-u を付けるとカーソルの行だけ）
;;   C-c C-o: 塊を元に戻す（同じく）   C-c C-u: 決めたことをやり直す（同じく）
;;   C-c C-n / C-c C-p: 次 / 前の決めていない塊（最後まで行くと次のファイル）
;;   C-/ で決めたことも打ったことも順に戻せる。緑の行を書き換えると、書いたとおりに反映
;;   C-c C-c: 確定（決めていない塊は元のまま）   C-c C-k: 全部取り消し
;; 確認中に AI がさらに書き換えると、決めたことを残したまま表示が更新される。
;; 確認中も保存はできる（決めていない変更も入ったまま保存される）。
;; 作業中に AI が別のファイルを変えても画面は切り替えず、モードラインに「[review: 2]」と
;; 件数が出る。C-z C-v で確認待ちの変更へ移る（カーソルより後 → 次のファイル → この先頭の順）。
;; C-u C-z C-v で確認待ちのファイルの一覧を出す（RET で開く、c/a/k で確定・全部反映・全部元に戻す、
;; C/A/K で全ファイルまとめて）
;; revert-buffer すると確認をやり直し、バッファを閉じても変更は確認待ちに残る
;; AI にはファイルを編集の道具で変えるよう頼んである。それでも sed -i やリダイレクトなどの
;; コマンドでファイルを書き換えようとしたら、いつもは止めて編集の道具を使うよう返す。
;; C-z C-w で「聞く」にすると、チャットに実行してよいかの確認が出る（/tmp への書き出しは止めない）
;; 反映しなかった分は、AI が次にツールを使ったときか次に送ったときに、差分で伝わる
;;
;; 1 回の頼みで複数のファイルが変わっても、ファイルごとに確認に出る（C-c C-n で次のファイルへ）。
;; 新しく作られたファイルは全行が緑、消されたファイルは全行が赤で出て、元に戻すと書き戻す。
;; 空のファイルを作る・消すだけの変更は、見せる行がないので確認に出ない（エコー領域に一言出る）
;; C-z C-n で今の会話を終えて新しく始め、C-z C-p で前の会話を一覧から選んで続ける（再起動後も）。
;; C-z C-f でファイルを（Dired で印を付けたもの、または複数選んで）添え、C-z C-c で
;; compilation や grep の出力を、C-z C-d でコミットしていない変更（git diff）を引用する。
;; どれも送る前に入力欄に入るので、続けて質問を書く
;;
;; 左にファイル、右にチャットを並べて使う。チャットから送ると、左（チャット以外で直近に使った
;; ウィンドウ）のファイルが AI にだけ添えられる。左で範囲を選んでいればその範囲（送ったら選択は
;; 解除）、選んでいなければファイル名だけ。C-z C-r / C-e で自分で引用したときは何も添えない
;; 何を添えるかはチャットのモードラインに「[calc.py:5-6]」と出て、添える範囲は右に移っても
;; 左で色が付いたままになる

(use-package agent-shell
  :ensure t
  :defer t)

(add-to-list 'load-path (locate-user-emacs-file "lisp/ai-chat"))

;; 起動を遅くしないように、使ったときに読み込む（手が空いたときにも先に読んでおく）
(autoload 'ai-chat "ai-chat" nil t)
(autoload 'ai-chat-toggle "ai-chat" nil t)
(autoload 'ai-chat-command-map "ai-chat" nil nil 'keymap)
(my/preload-when-idle 'ai-chat)

;; F6 を押したときに始める AI（マシンごとに変えるなら local.el で setq する）
(defvar my/ai-chat-default-backend 'claude
  "F6 で、チャットがまだないときに始める AI（claude か copilot）。")
(defvar ai-chat-default-backend)
(defvar ai-chat-region-format)
(defvar ai-chat-fix-error-format)
(defvar ai-chat-current-file-format)
(defvar ai-chat-context-lighter-format)
(with-eval-after-load 'ai-chat
  (setq ai-chat-default-backend my/ai-chat-default-backend)
  ;; AI に自動で送る文も日本語にする（AI も日本語で返してくる）
  (setq ai-chat-region-format "%s の %d〜%d 行目:\n%s"
        ai-chat-fix-error-format "%s の %d 行目のエラーを直して:\n%s\n%s"
        ai-chat-current-file-format "今開いているファイル: %s"
        ai-chat-context-lighter-format " [%s]"))

;; C-z の後ろにまとめる（C-z はウィンドウ操作の入口。bindkey-conf.el）。
;; どのモードでも効き、日本語入力中でも押せるように Control を付ける
(defvar my/ai-chat-keys
  '(("C-z C-e" . ai-chat-fix-error)       ; 今の行のエラーを直させる
    ("C-z C-r" . ai-chat-send-region)     ; 選択範囲を引用する
    ("C-z C-s" . ai-chat-ask)             ; 質問を書いて送る
    ("C-z C-a" . ai-chat)                 ; AI を選んで開く
    ("C-z C-t" . ai-chat-toggle)          ; 開く／隠す
    ("C-z C-b" . ai-chat-switch-to-chat)  ; チャットへ移る
    ("C-z C-q" . ai-chat-quit)            ; チャットを終える
    ("C-z C-v" . ai-chat-review-changes)  ; 確認待ちの変更へ移る
    ("C-z C-n" . ai-chat-new-conversation) ; 新しい会話を始め直す
    ("C-z C-p" . ai-chat-resume)          ; 前の会話を選んで続ける
    ("C-z C-f" . ai-chat-add-files)       ; ファイルを（複数でも）添える
    ("C-z C-c" . ai-chat-send-compilation) ; compilation の出力を引用する
    ("C-z C-d" . ai-chat-send-changes)    ; コミットしていない変更（git diff）を引用する
    ("C-z C-w" . ai-chat-shell-writes))   ; ファイルを書き換えるコマンドの扱い
  "ai-chat のキー: (キー . コマンド)。")
(bind-key* "<f6>" #'ai-chat-toggle)
(pcase-dolist (`(,key . ,command) my/ai-chat-keys)
  ;; 起動直後（ai-chat をまだ読み込んでいない間）に押しても効くように
  (autoload command "ai-chat" nil t)
  (bind-key key command override-global-map))
