# .emacs.d

Emacs 29.1 以降で使う（Mac は emacs-mac 29、Linux は 30）。`init.el` が `config/` の設定を順に読み込み、足りないパッケージは起動時に自動で入る。M-x customize で変えた設定とインストール済みパッケージの一覧は `custom.el` に書かれる（git には入れない）。

## 環境ごとの設定
Linux と macOS で使う。OS やマシンで変わるもの（メモのファイル、フォント、ファイルを開くコマンド、Processing の場所など）は `config/env-conf.el` に変数としてまとめてある。
マシンごとに変えたいときは `local.el.example` を `local.el` にコピーして書き換える（`local.el` は git に入れない）。

- macOS では、GUI の Emacs にシェルの PATH を取り込む（exec-path-from-shell）。dired の削除は `~/.Trash` へ。
- フォントが入っていなければ既定のフォントのまま起動する。

## 外部ツール
node・npm・pandoc は OS のパッケージで入れ、ほかのツールは sudo なしで `~/.local` に入れる。

```sh
npm config set prefix ~/.local
npm install -g pyright @github/copilot-language-server \
  @github/copilot @agentclientprotocol/claude-agent-acp \
  textlint textlint-rule-preset-japanese textlint-plugin-latex2e \
  textlint-rule-no-hankaku-kana textlint-rule-no-mixed-zenkaku-and-hankaku-alphabet
```

## 最初の起動
- pdf-tools が epdfinfo をビルドするか聞くので y と答える。
- `M-x copilot-login` で GitHub にログインする（Copilot Free）。
- AI とのチャット（ai-chat）で Copilot を使うなら、ターミナルで `copilot login` を一度実行する。Claude は Claude Code（`claude`）にログインしてあれば使える。

## 主な設定
ファイルはすべて config/ の下。

### 基本
| 機能 | ファイル |
| --- | --- |
| OS・マシンで変わるパスやコマンド・フォント | env-conf.el（上書きは .emacs.d/local.el） |
| 基本の動作（バックアップ・文字コード・タブ幅・サーバー・eshell の履歴など） | anything.el |
| キー割り当て | key.el（全体）、bindkey-conf.el（どのモードでも優先するもの） |
| 自作のコマンド（行の削除・括弧で囲む・透明度など） | my-function.el |

### 見た目
| 機能 | ファイル |
| --- | --- |
| テーマ・フォント・色・フレーム | style.el |
| モードライン | powerline-conf.el、diminish-conf.el |
| タブ（tabbar。シェルの pe が使うディレクトリもここ） | tabbar-conf.el |
| 括弧・空白の色付け | highlight-parentheses-conf.el、rainbow-delimiters-conf.el、whitespace-mode.el |

### AI
| 機能 | ファイル |
| --- | --- |
| AI とのチャット（Claude・Copilot を同じ操作で。F6 と C-z の後のキー） | ai-chat-conf.el（中身は lisp/ai-chat/） |
| AI の補完（copilot.el） | copilot-conf.el |

### 補完・編集
| 機能 | ファイル |
| --- | --- |
| ミニバッファの補完（vertico・orderless・marginalia）、which-key、savehist、diff-hl | completion-conf.el |
| 候補のポップアップ補完（company） | company-mode.el |
| スニペットと新規ファイルの雛形 | yasnippet-conf.el と snippet/、autoinsert-conf.el と insert-template/ |
| 複数カーソル・選択範囲の拡大・検索・連打用のキー | multiple-cursors-conf.el、expand-region-conf.el、phi-search-conf.el、smartrep-conf.el |

### 言語・文書
| 機能 | ファイル |
| --- | --- |
| Python（eglot + pyright） | python-conf.el |
| 日本語の文章チェック（textlint） | flycheck-conf.el、textlintrc.json（.emacs.d 直下） |
| Markdown のプレビュー（markdown-preview-mode + pandoc） | markdown-conf.el |
| LaTeX（YaTeX）・org | yatex-mode.el、org-mode.el |
| そのほかの言語 | my-go-mode.el、my-ruby-mode.el、my-web-mode.el、js-mode.el、shell-script-mode.el、my-processing-mode.el、gnuplot-mode.el |

### ファイル・ツール
| 機能 | ファイル |
| --- | --- |
| dired | dired-mode.el、elisp/my-dired-mode.el |
| PDF と画像の表示 | pdf-tools-conf.el、my-imagex-mode.el |
| eshell を下に出す（shell-pop）、コンパイル（smart-compile）、最終更新日の挿入 | shell-pop-conf.el、smart-compile-conf.el、time-stamp-conf.el |

## 注意
- C-h は Backspace に置き換えている（config/key.el）。ヘルプは F1。
