;;; -*- lexical-binding: t -*-
;; eglot（LSP）を自動で起動するときに、Emacs が固まらないようにする ################
;; 固まる原因は Emacs 側にある。eglot はサーバーにつながると、
;;   - つながるまで最大 3 秒待つ（eglot-sync-connect）
;;   - プロジェクトの全ファイルを数え、そのフォルダを全部見張る（workspace/didChangeWatchedFiles）
;; を、終わるまで止まって行う。ホームのような広いフォルダでは数十万件になる。
;;
;; そこで
;;   B. つながるのを待たない
;;   C. 起動する前に、ルートの下のソースを裏で数える（上限を超えるか、時間内に数え終わらなければ「広い」）
;;   E. 広いときは、空のフォルダをルートにして起動する（開いたファイルだけを見るので軽い）
;;   A. フォルダの見張りは、ファイルの一覧がすぐ取れて、フォルダが多すぎないときだけにする
;;      （git のプロジェクト・C で小さいと分かったフォルダ・E の開いたファイルのフォルダ）
;; 言語ごとの設定（どのフックで起動するか、何を数えるか）は、python-conf.el などに書く。

(require 'seq)

(defvar my/eglot-source-patterns nil
  "数えるソースのファイル名のパターン。(メジャーモード . \"*.py\") のリスト。
このモード（から作られたモード）のバッファで、ルートの下のこのファイルを数える。")

(defvar my/eglot-max-files 2000
  "ルートの下のソースがこれより多ければ、広いとみなす。")

(defvar my/eglot-count-timeout 0.5
  "ソースを数えるのに使う秒数。数え終わらなければ、広いとみなす。")

(defvar my/eglot-count-pruned-dirs '("node_modules" "__pycache__" ".*")
  "数えないフォルダの名前（pyright も既定で見ない）。")

(defvar my/eglot-max-watched-dirs 1000
  "見張るフォルダがこれより多ければ、見張らない（Emacs の外での変更に、サーバーが気づかなくなるだけ）。")

(defvar my/eglot-single-file-dir-name "eglot-single-file/"
  "広いときにルートにする空のフォルダの名前（`my/temp-directory' の下に作る）。")

;; B. サーバーにつながるのを待たない ################
(with-eval-after-load 'eglot
  (setq eglot-sync-connect nil))

;; 大きいファイルはつながない ################
;; eglot は、同じプロジェクトで動いているサーバーがあると、開いたバッファを自動でつなぐ
;; （大きいファイルを先に開いても、あとで小さいファイルでサーバーが起動するとつながる）。
;; 大きいファイルはつながないようにする。自分で M-x eglot や eglot-ensure を呼んだバッファはつなぐ
(defvar-local my/eglot-allow-large nil "大きいファイルでも eglot をつなぐなら t。")
(defun my/eglot-allow-large (&rest _) (setq my/eglot-allow-large t))
(advice-add 'eglot :before #'my/eglot-allow-large)        ; 読み込む前でも付けられる（autoload）
(advice-add 'eglot-ensure :before #'my/eglot-allow-large)
(defun my/eglot-skip-large-p (&rest _)
  (and (my/large-buffer-p) (not my/eglot-allow-large)))
(with-eval-after-load 'eglot              ; 中の関数なので、読み込んでから付ける
  (advice-add 'eglot--maybe-activate-editing-mode :before-until #'my/eglot-skip-large-p))

;; E. 広いときのルート ################
(defvar eglot-lsp-context)
(defvar-local my/eglot-root-override nil
  "eglot がこのバッファで使うルート。nil ならふつうに探す。")

(defun my/eglot-project-override (_dir)
  "eglot がプロジェクトを探すときだけ、`my/eglot-root-override' をルートにする（C-x p などは今までどおり）。"
  (and (bound-and-true-p eglot-lsp-context)
       my/eglot-root-override
       (cons 'my/eglot-single my/eglot-root-override)))
;; project.el を読み込んでから足す（先に足すと、元の git などを探す処理が入らなくなる）
(with-eval-after-load 'project
  (add-hook 'project-find-functions #'my/eglot-project-override)
  ;; 広いときの形のプロジェクト。ルートは空のフォルダ、ファイルは開いたファイルのフォルダの中（下のフォルダは含めない）。
  ;; eglot はこのファイルのフォルダを見張るので、開いたファイルのフォルダだけを見張ることになる
  (cl-defmethod project-root ((project (head my/eglot-single)))
    (cdr project))
  (cl-defmethod project-files ((_project (head my/eglot-single)) &optional _dirs)
    (seq-filter #'file-regular-p
                (mapcan (lambda (dir) (directory-files dir t directory-files-no-dot-files-regexp t))
                        (my/eglot--single-file-source-dirs)))))

(defvar my/eglot-single-file-configurations nil
  "広いときに起動したサーバーへ渡す設定。(メジャーモード . 関数) のリスト。
関数は、開いているファイルのフォルダのリストを受け取り、`eglot-workspace-configuration' の形の値を返す。
ルートの外にある、同じフォルダの別のファイルを import できるようにするのに使う。")

(defun my/eglot-single-file-dir ()
  "広いときにルートにする空のフォルダ。なければ作る。"
  (let ((dir (expand-file-name my/eglot-single-file-dir-name (my/temp-directory))))
    (unless (file-directory-p dir)
      (make-directory dir t)
      (set-file-modes dir #o700))
    dir))

(defun my/eglot--single-file-project-p (project)
  "PROJECT が、広いときの形のプロジェクトなら t。"
  (eq (car-safe project) 'my/eglot-single))

(defun my/eglot--single-file-server-p (server)
  "SERVER が、広いときの形で起動したサーバーなら t。"
  (my/eglot--single-file-project-p (eglot--project server)))

(defun my/eglot--single-file-source-dirs ()
  "広いときの形で開いているファイルのフォルダ。"
  (let (dirs)
    (dolist (buffer (buffer-list))
      (when (buffer-local-value 'my/eglot-root-override buffer)
        (push (buffer-local-value 'default-directory buffer) dirs)))
    (delete-dups (nreverse dirs))))

(defun my/eglot-workspace-configuration (server)
  "広いときの形のサーバーには、`my/eglot-single-file-configurations' で作った設定を渡す。"
  (let ((entry (and (my/eglot--single-file-server-p server)
                    (seq-find (lambda (entry)
                                (provided-mode-derived-p (car (eglot--major-modes server)) (car entry)))
                              my/eglot-single-file-configurations))))
    (and entry (funcall (cdr entry) (my/eglot--single-file-source-dirs)))))

(with-eval-after-load 'eglot   ; フォルダごとの設定（.dir-locals.el）があれば、そちらが使われる
  (setq-default eglot-workspace-configuration #'my/eglot-workspace-configuration))

(defun my/eglot--notify-single-file-dir ()
  "広いときの形のバッファがサーバーにつながったら、フォルダの一覧が変わったことを知らせ、見張りもやり直す。
つながる前に知らせると、pyright がそのファイルを解析しなくなるので、つながってから知らせる。"
  (when (and my/eglot-root-override (eglot-managed-p))
    (let ((server (eglot-current-server)))
      (eglot-signal-didChangeConfiguration server)
      (my/eglot--rewatch server))))
(add-hook 'eglot-managed-mode-hook #'my/eglot--notify-single-file-dir)

;; C. ルートの下のソースを裏で数える ################
(defvar my/eglot--decisions (make-hash-table :test #'equal)
  "数えた結果。キーは (ルート . パターン)、値は normal・single か、数えている間は (pending バッファ…)。")

(defun my/eglot--source-pattern ()
  "今のバッファで数えるソースのパターン。対象のモードでなければ nil。"
  (cdr (seq-find (lambda (entry) (derived-mode-p (car entry))) my/eglot-source-patterns)))

(defun my/eglot--candidate-root ()
  "eglot がルートにするフォルダ（プロジェクトがなければ今のフォルダ）。"
  (let ((project (project-current nil)))
    (file-name-as-directory (expand-file-name (if project (project-root project) default-directory)))))

(defun my/eglot--count-shell-command (root pattern)
  "ROOT の下の PATTERN のファイルを 1 行ずつ出すシェルのコマンド（読めないフォルダのエラーは捨てる）。"
  (let ((prune (cdr (mapcan (lambda (name) (list "-o" "-name" name)) my/eglot-count-pruned-dirs))))
    (concat (mapconcat #'shell-quote-argument
                       (append (list "find" (file-local-name root) "-mindepth" "1"
                                     "(" "-type" "d" "(")
                               prune
                               (list ")" "-prune" ")" "-o" "(" "-name" pattern "-print" ")"))
                       " ")
            " 2>/dev/null")))

(defun my/eglot--count-filter (proc output)
  "数えた行を足し、上限を超えたら広いと決める。"
  (process-put proc 'count (+ (process-get proc 'count) (seq-count (lambda (c) (eq c ?\n)) output)))
  (when (> (process-get proc 'count) my/eglot-max-files)
    (my/eglot--count-finish proc 'single)))

(defun my/eglot--count-sentinel (proc _event)
  "数え終わったら（読めないフォルダがあって失敗扱いでも）、上限以内ならふつうに起動する。"
  (when (memq (process-status proc) '(exit signal))
    (my/eglot--count-finish proc 'normal)))

(defun my/eglot--count-timeout (proc)
  "時間内に数え終わらなければ、広いと決める。"
  (my/eglot--count-finish proc 'single))

(defun my/eglot--count-finish (proc decision)
  "数えるのを終え、待っていたバッファで DECISION のとおりに起動する。二度目からは何もしない。"
  (unless (process-get proc 'done)
    (process-put proc 'done t)
    (cancel-timer (process-get proc 'timer))
    (when (process-live-p proc) (delete-process proc))
    (let* ((key (process-get proc 'key))
           (buffers (cdr (gethash key my/eglot--decisions))))
      (puthash key decision my/eglot--decisions)
      (dolist (buffer (reverse buffers))
        (my/eglot--start buffer decision)))))

(defun my/eglot--count (key)
  "KEY（ルート . パターン）のソースを裏で数え始める。"
  (let* ((default-directory (car key))  ; TRAMP 先ならそこで数える
         (proc (make-process :name "my/eglot-count"
                             :command (list "sh" "-c" (my/eglot--count-shell-command (car key) (cdr key)))
                             :connection-type 'pipe
                             :noquery t
                             :file-handler t
                             :filter #'my/eglot--count-filter
                             :sentinel #'my/eglot--count-sentinel)))
    (process-put proc 'key key)
    (process-put proc 'count 0)
    (process-put proc 'timer (run-at-time my/eglot-count-timeout nil #'my/eglot--count-timeout proc))))

;; 起動 ################
(defun my/eglot--start (buffer decision)
  "BUFFER で eglot を起動する。DECISION が single なら、空のフォルダをルートにする。"
  (when (buffer-live-p buffer)
    (with-current-buffer buffer
      (cond ((not (eq decision 'single)) (eglot-ensure))
            ((file-remote-p default-directory) ; 空のフォルダは手元にしか作れない
             (message "フォルダが広いので eglot を起動しません（M-x eglot で使えます）"))
            (t
             (setq my/eglot-root-override (my/eglot-single-file-dir))
             (message "フォルダが広いので、開いたファイルだけを見る形で eglot を起動します")
             (eglot-ensure))))))

(defun my/eglot-ensure-maybe ()
  "フックから呼ぶ。大きいファイルでなければ、ルートの広さを調べてから eglot を起動する。"
  (when (and buffer-file-name (not (my/large-buffer-p "eglot")))
    (let ((pattern (my/eglot--source-pattern)))
      (if (null pattern)
          (eglot-ensure)                ; 数え方を決めていないモードはそのまま
        (let* ((key (cons (my/eglot--candidate-root) pattern))
               (decision (gethash key my/eglot--decisions)))
          (cond ((memq decision '(normal single)) (my/eglot--start (current-buffer) decision))
                (decision (push (current-buffer) (cdr decision))) ; 数えている最中
                (t (puthash key (list 'pending (current-buffer)) my/eglot--decisions)
                   (my/eglot--count key))))))))

;; A. フォルダの見張りを、一覧がすぐ取れてフォルダが多すぎないときだけにする ################
(defun my/eglot--counted-small-p (root)
  "ROOT が、C で数えて小さい（上限以内で、時間内に数え終わった）と分かっているフォルダなら t。"
  (let (small)
    (maphash (lambda (key decision)
               (when (and (equal (car key) root) (eq decision 'normal))
                 (setq small t)))
             my/eglot--decisions)
    small))

(defun my/eglot--cheap-to-list-p (project)
  "PROJECT のファイルの一覧が、Emacs を止めずにすぐ取れるなら t。
git などは `git ls-files' で取る。.git のないフォルダは下を全部たどるので、C で小さいと分かったときだけ。
自分で M-x eglot をホームなどで起動したときは、ここで止める（一覧を作るだけで固まるため）。"
  (pcase (car-safe project)
    ('vc t)
    ('my/eglot-single t)
    ('transient (my/eglot--counted-small-p (file-name-as-directory (expand-file-name (project-root project)))))))

(defun my/eglot--watchable-p (project)
  "PROJECT のフォルダを見張ってよければ t（一覧がすぐ取れて、フォルダが `my/eglot-max-watched-dirs' 以下）。"
  (and (my/eglot--cheap-to-list-p project)
       (let ((dirs (make-hash-table :test #'equal)))
         (seq-every-p (lambda (file)
                        (puthash (file-name-directory file) t dirs)
                        (<= (hash-table-count dirs) my/eglot-max-watched-dirs))
                      (project-files project)))))

(defvar my/eglot--watch-registrations (make-hash-table :test #'eq :weakness 'key)
  "広いときの形のサーバーごとの、見張りの頼み（id と中身）。フォルダが増えたらやり直すのに使う。")

(defun my/eglot--rewatch (server)
  "広いときの形の SERVER の見張りを、今の開いたファイルのフォルダでやり直す。まだ頼まれていなければ何もしない。"
  (let ((registration (gethash server my/eglot--watch-registrations)))
    (when registration
      (apply #'eglot-register-capability server 'workspace/didChangeWatchedFiles registration))))

(defvar my/eglot--unwatched-roots nil "見張らないと知らせたルート（同じことを何度も出さない）。")

(defun my/eglot--notify-unwatched (server)
  "SERVER のフォルダを見張らないことを、ルートごとに一度だけ知らせる（広いときの形のサーバーは知らせない）。"
  (let ((root (project-root (eglot--project server))))
    (unless (or (my/eglot--single-file-server-p server) (member root my/eglot--unwatched-roots))
      (push root my/eglot--unwatched-roots)
      (message "%s のフォルダは見張りません（Emacs の外での変更に、サーバーが気づかないことがあります）" root))))

(with-eval-after-load 'eglot
  (cl-defmethod eglot-register-capability :around
    (server (_method (eql workspace/didChangeWatchedFiles)) id &rest options)
    (when (my/eglot--single-file-server-p server)
      (puthash server (cons id options) my/eglot--watch-registrations))
    (if (my/eglot--watchable-p (eglot--project server))
        (cl-call-next-method)
      (my/eglot--notify-unwatched server)
      nil)))
