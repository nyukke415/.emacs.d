(load "elisp/my-dired-mode")

;; diredで削除したときにゴミ箱へ移動させる
(setq delete-by-moving-to-trash t)

;;サブディレクトリも削除、コピー出来るようにする
(setq dired-recursive-copies 'always)
(setq dired-recursive-deletes 'always)

(defun my/dired-open-file-manager ()
  "今のフォルダをファイルマネージャーで開く（コマンドは env-conf.el の my/file-manager-command）。"
  (interactive)
  (call-process my/file-manager-command nil 0 nil (dired-current-directory)))

;;  diredでファイルやディレクトリの並順を調節
(require 'dired)
(require 'ls-lisp)

;; ls-lisp を使う
(setq ls-lisp-use-insert-directory-program nil)

;; ウィンドウ分割時にコピー・移動先をもう一つのウィンドウに表示
(setq dired-dwim-target t)

;; dired の並び順を explorer と同じにする
(setq ls-lisp-ignore-case t)         ; ファイル名の大文字小文字無視でソート
(setq ls-lisp-dirs-first t)          ; ディレクトリとファイルを分けて表示
(setq dired-listing-switches "-hAlGFL") ; グループ表示なし

;; OSで直接開くための設定（mac は open、Linux は xdg-open）
(defun my/dired-open-with-os ()
  (interactive)
  (when (eq major-mode 'dired-mode)
    (my/open-with-os (dired-get-filename))))


;; ディレクトリを移動しても新規バッファを作らない
;; ファイルなら別バッファで、ディレクトリなら同じバッファで開く
(defun dired-open-in-accordance-with-situation ()
  (interactive)
  (let ((file (dired-get-filename)))
    (if (file-directory-p file)
        (dired-find-alternate-file)
      (dired-find-file))))

;; 新規バッファを作らない
(defun dired-find-alternate-file ()
  "In dired, visit this file or directory instead of the dired buffer."
  (interactive)
  (set-buffer-modified-p nil)
  (setq my-dired-before-group (tabbar-get-group-name (current-buffer)))
  (find-alternate-file (dired-get-filename))
  (tabbar-change-group my-dired-before-group)
  )

;;; フォルダを開く時, 新しいバッファを作成しない
;; バッファを作成したい時にはoやC-u ^を利用する
(defvar my-dired-before-buffer nil)
(defvar my-dired-before-group nil)      ; for tabbar
(defun my-dired-remember-buffer (&rest _)
  (setq my-dired-before-buffer (current-buffer)))
(defun my-dired-kill-before-buffer (&rest _)
  (if (eq major-mode 'dired-mode)
      (kill-buffer my-dired-before-buffer)))
(advice-add 'dired-advertised-find-file :before #'my-dired-remember-buffer)
(advice-add 'dired-advertised-find-file :after #'my-dired-kill-before-buffer)

(defun my-dired-remember-buffer-and-group (&rest _)
  (setq my-dired-before-buffer (current-buffer))
  (setq my-dired-before-group (tabbar-get-group-name my-dired-before-buffer)))
(defun my-dired-kill-before-buffer-keep-group (&rest _)
  (if (eq major-mode 'dired-mode)
      (progn
        (kill-buffer my-dired-before-buffer)
        (tabbar-change-group my-dired-before-group))))
(advice-add 'dired-up-directory :before #'my-dired-remember-buffer-and-group)
(advice-add 'dired-up-directory :after #'my-dired-kill-before-buffer-keep-group)

;; dired-details
(load "elisp/dired-details")
(dired-details-install)
(setq dired-details-hidden-string "")
(setq dired-details-hide-link-targets nil)

(defun my-find-dired-details (proc _state)
  "find-diredでもdired-detailsを使えるようにする"
  (ignore-errors
    (with-current-buffer (process-buffer proc)
      (dired-details-activate))))
(advice-add 'find-dired-sentinel :after #'my-find-dired-details)

;; diredバッファでC-sした時にファイル名だけにマッチするように
(setq dired-isearch-filenames t)

(put 'dired-find-alternate-file 'disabled nil)

;; diredでファイルを一括で開く
;; diredでマークをつけたファイルを開く
(with-eval-after-load 'dired
  (define-key dired-mode-map (kbd "F") 'my-dired-find-marked-files)
  (defun my-dired-find-marked-files (&optional arg)
    "Open each of the marked files, or the file under the point, or when prefix arg, the next N files "
    (interactive "P")
    (let* ((fn-list (dired-get-marked-files nil arg)))
      (mapc 'find-file fn-list))))

;; diredでマークをつけたファイルをviewモードで開く
(with-eval-after-load 'dired
  (define-key dired-mode-map (kbd "V") 'my-dired-view-marked-files)
  (defun my-dired-view-marked-files (&optional arg)
    "Open each of the marked files, or the file under the point, or when prefix arg, the next N files "
    (interactive "P")
    (let* ((fn-list (dired-get-marked-files nil arg)))
      (mapc 'view-file fn-list))))

;;; dired を使って、一気にファイルの coding system (漢字) を変換する
;; m でマークして T で一括変換
(require 'dired-aux)

(defvar dired-default-file-coding-system nil
  "*Default coding system for converting file (s).")

(defvar dired-file-coding-system 'no-conversion)

(defun dired-convert-coding-system ()
  (let ((file (dired-get-filename))
        (coding-system-for-write dired-file-coding-system)
        failure)
    (condition-case err
        (with-temp-buffer
          (insert-file-contents file)
          (write-region (point-min) (point-max) file))
      (error (setq failure err)))
    (if (not failure)
        nil
      (dired-log "convert coding system error for %s:\n%s\n" file failure)
      (dired-make-relative file))))

(defun dired-do-convert-coding-system (coding-system &optional arg)
  "Convert file (s) in specified coding system."
  (interactive
   (list (let ((default (or dired-default-file-coding-system
                            buffer-file-coding-system)))
           (read-coding-system
            (format "Coding system for converting file (s) (default, %s): "
                    default)
            default))
         current-prefix-arg))
  (check-coding-system coding-system)
  (setq dired-file-coding-system coding-system)
  (dired-map-over-marks-check
   (function dired-convert-coding-system) arg 'convert-coding-system t))


;; ソートタイプの切り替え
(defvar dired-various-sort-type
  '(("S" . "size")
    ("X" . "extension")
    ("v" . "version")
    ("t" . "date")
    (""  . "name")))

(defun dired-various-sort-change (sort-type-alist &optional prior-pair)
  (when (eq major-mode 'dired-mode)
    (let* (case-fold-search
           get-next
           (options
            (mapconcat 'car sort-type-alist ""))
           (opt-desc-pair
            (or prior-pair
                (catch 'found
                  (dolist (pair sort-type-alist)
                    (when get-next
                      (throw 'found pair))
                    (setq get-next (string-match (car pair) dired-actual-switches)))
                  (car sort-type-alist)))))
      (setq dired-actual-switches
            (concat "-l" (replace-regexp-in-string (concat "[l" options "-]")
                                                   ""
                                                   dired-actual-switches)
                    (car opt-desc-pair)))
      (setq mode-name
            (concat "Dired by " (cdr opt-desc-pair)))
      (force-mode-line-update)
      (revert-buffer))))

(defun dired-various-sort-change-or-edit (&optional arg)
  "Hehe"
  (interactive "P")
  (when dired-sort-inhibit
    (error "Cannot sort this dired buffer"))
  (if arg
      (dired-sort-other
       (read-string "ls switches (must contain -l): " dired-actual-switches))
    (dired-various-sort-change dired-various-sort-type)))

;; key-binding ################
(with-eval-after-load 'dired
  (define-key dired-mode-map (kbd "a") 'dired-find-file)
  (define-key dired-mode-map (kbd "e") 'dired-open-in-accordance-with-situation)
  (define-key dired-mode-map (kbd "o") 'dired-up-directory)
  (define-key dired-mode-map (kbd "r") 'wdired-change-to-wdired-mode)
  (define-key dired-mode-map (kbd "z") 'my/dired-open-with-os)
  (define-key dired-mode-map (kbd "E") 'my/dired-open-file-manager)
  (define-key dired-mode-map (kbd "T") 'dired-do-convert-coding-system)
  (define-key dired-mode-map "s" 'dired-various-sort-change-or-edit)
  (define-key dired-mode-map (kbd "RET") 'dired-open-in-accordance-with-situation))
