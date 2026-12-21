(require 'tabbar)
(tabbar-mode 1)
(tabbar-mwheel-mode -1) ;; タブ上でマウスホイール操作無効
;; 左に表示されるボタンを無効化
(dolist (btn '(tabbar-buffer-home-button
               tabbar-scroll-left-button
               tabbar-scroll-right-button))
  (set btn (cons (cons "" nil)
                 (cons "" nil))))
(setq tabbar-separator '(0.2)) ;; タブの隙間

;; Add a buffer modification state indicator in the tab label, and place a
;; space around the label to make it looks less crowd.
(defun my-tabbar-buffer-tab-label (orig tab)
  (let ((label (funcall orig tab)))
    (if (and (buffer-modified-p (tabbar-tab-value tab))
             (buffer-file-name (tabbar-tab-value tab)))
        (concat " + " label " ")
      (concat " " label " "))))
(advice-add 'tabbar-buffer-tab-label :around #'my-tabbar-buffer-tab-label)

;; 外観変更
(set-face-attribute
 'tabbar-default nil
 :family (face-attribute 'default :family) ; メインのフォントと同じ
 :background "#313135"
 ;; :foreground "gray72"
 :height 1.1)
;; アクティブなタブ
(set-face-attribute
 'tabbar-selected nil
 :background "#7C6C99"
 :foreground "#212125"
 :weight 'bold
 ;; :box ' (:line-width 1 :color "#212125")
 )
(set-face-attribute
 'tabbar-selected-modified nil
 :background "#7C6C99"
 :foreground "#212125"
 :weight 'bold
 :box nil
 )
;; ノンアクティブなタブ
(set-face-attribute
 'tabbar-unselected nil
 :background "#7a7a7a"
 :foreground "#212125"
 ;; :box ' (:line-width 1 :color "#212125")
 )
(set-face-attribute
 'tabbar-modified nil
 :background "#7a7a7a"
 :foreground "#212125"
 ;; :box ' (:line-width 1 :color "#212125")
 :box nil
 )

(set-face-attribute
 'tabbar-button nil
 :box nil)
(set-face-attribute
 'tabbar-separator nil
 :height 1.0)

;; タブに表示させるバッファの設定
(defvar my-tabbar-displayed-buffers
  '("*scratch*" "*Backtrace*" "*Colors*" "*Faces*" "*vc-" "*eshell*" "*terminal*")
  "*Regexps matches buffer names always included tabs.")

;; AI のチャット（右に出す）とその裏方のログは、左のファイル用のタブには出さない
(defvar my-tabbar-hidden-buffers '("\\`acp-client-")
  "タブに出さないバッファの名前（正規表現）。")
(defvar my-tabbar-hidden-modes '(agent-shell-mode)
  "タブに出さないバッファのメジャーモード。")

(defun my-tabbar-hidden-buffer-p (buffer)
  "BUFFER をタブに出さないなら non-nil。"
  (or (seq-some (lambda (re) (string-match-p re (buffer-name buffer)))
                my-tabbar-hidden-buffers)
      (apply #'provided-mode-derived-p
             (buffer-local-value 'major-mode buffer) my-tabbar-hidden-modes)))

(defun my-tabbar-buffer-list ()
  "Return the list of buffers to show in tabs.
Exclude buffers whose name starts with a space or an asterisk, and
those `my-tabbar-hidden-buffer-p' hides.  The current buffer and
buffers matches `my-tabbar-displayed-buffers' are always included,
unless hidden."
  (let* ((hides (list ?\  ?\*))
         (re (regexp-opt my-tabbar-displayed-buffers))
         (cur-buf (current-buffer))
         (tabs (delq nil
                     (mapcar (lambda (buf)
                               (let ((name (buffer-name buf)))
                                 (when (and (or (string-match re name)
                                                (not (memq (aref name 0) hides)))
                                            (not (my-tabbar-hidden-buffer-p buf)))
                                   buf)))
                             (buffer-list)))))
    ;; Always include the current buffer.
    (if (or (memq cur-buf tabs) (my-tabbar-hidden-buffer-p cur-buf))
        tabs
      (cons cur-buf tabs))))
(setq tabbar-buffer-list-function 'my-tabbar-buffer-list)

;; タブ上をマウス中クリックで kill-buffer
(defun my-tabbar-buffer-help-on-tab (tab)
  "Return the help string shown when mouse is onto TAB."
  (if tabbar--buffer-show-groups
      (let* ((tabset (tabbar-tab-tabset tab))
             (tab (tabbar-selected-tab tabset)))
        (format "mouse-1: switch to buffer %S in group [%s]"
                (buffer-name (tabbar-tab-value tab)) tabset))
    (format "\
mouse-1: switch to buffer %S\n\
mouse-2: kill this buffer\n\
mouse-3: delete other windows"
            (buffer-name (tabbar-tab-value tab)))))

(defun my-tabbar-buffer-select-tab (event tab)
  "On mouse EVENT, select TAB."
  (let ((mouse-button (event-basic-type event))
        (buffer (tabbar-tab-value tab)))
    (cond
     ((eq mouse-button 'mouse-2)
      (with-current-buffer buffer
        (kill-buffer)))
     ((eq mouse-button 'mouse-3)
      (delete-other-windows))
     (t
      (switch-to-buffer buffer)))
    ;; Don't show groups.
    (tabbar-buffer-show-groups nil)
    ))

(setq tabbar-help-on-tab-function 'my-tabbar-buffer-help-on-tab)
(setq tabbar-select-tab-function 'my-tabbar-buffer-select-tab)

;; ターミナルからemacsのカレントディレクトリを取得
;; AI のチャット（ai-chat）を選んでいれば、AI が作業しているフォルダを返す。
;; そうでなければ、今のフレームで最後に使った、ファイルか dired のバッファのディレクトリを返す
;; （チャット・eshell・*scratch* などは飛ばす）
(defun tabbar-current-directory()
  (interactive)
  (let* ((selected (window-buffer (frame-selected-window (selected-frame))))
         (buf (if (and (boundp 'ai-chat-backend) (buffer-local-value 'ai-chat-backend selected))
                  selected
                (seq-find (lambda (b)
                            (with-current-buffer b
                              (or buffer-file-name (derived-mode-p 'dired-mode))))
                          (frame-parameter (selected-frame) 'buffer-list)))))
    (expand-file-name
     (if buf
         (with-current-buffer buf
           (if buffer-file-name (file-name-directory buffer-file-name) default-directory))
       "~/"))))

;; tabbar-buffer-group-function ################
;; http://82rensa.blogspot.com/2012/03/tabbarel_18.html
(setq tabbar-cycle-scope 'tabs)


;; Switching Between Two Recently Used Buffers
;; http://www.emacswiki.org/emacs/SwitchingBuffers
(defun recently-used-buffer ()
  ;; (if (eq major-mode 'dired-mode)
  ;;     my-dired-before-group
  (other-buffer (current-buffer) 1)
  ;; )
  )

(defconst tabbar-default-group-name "Main")

;; key : #<buffer>
;; value : group-name
(defvar tabbar-groups-hash (make-hash-table :test 'equal))

(defun tabbar-init-groups-name ()
  (interactive)
  (setq tabbar-groups-hash (make-hash-table :test 'equal)))

(defun tabbar-set-group-name (buff group)
  (if (not (equal (buffer-name buff) "*tmp*"))
      (puthash buff group tabbar-groups-hash)))

(defun tabbar-get-group-name (buff)
  (gethash buff tabbar-groups-hash))

(defun my-tabbar-buffer-groups-function ()
  (let ((g (tabbar-get-group-name (current-buffer))))
    (if (not g)
        (progn
          (setq g (or (tabbar-get-group-name (recently-used-buffer))
                      tabbar-default-group-name))
          (tabbar-set-group-name (current-buffer) g)))
    (list g)))


;; この関数の戻り値を並び替えることで
;; モードラインに表示されるグループの順序を変更できる
(defun tabbar-get-all-group-name ()
  (let ((glist (sort (mapcar (lambda (elm) (format "%s" (cdr elm)))
                             (symbol-value (tabbar-get-tabsets-tabset)))
                     'string<)))
    ;; move Main to the furthest on the left
    (if (member tabbar-default-group-name glist)
        (cons tabbar-default-group-name
              (remove tabbar-default-group-name glist))
      glist)))
(defun tabbar-get-all-tabs()
  (mapcar (lambda(g)
            (symbol-value (tabbar-get-tabset g))
            )
          (tabbar-get-all-group-name))
  )

(defun tabbar-change-group (name)
  (interactive
   (list (completing-read "group name : "
                          (tabbar-get-all-group-name))))
  (tabbar-set-group-name (current-buffer) name) ;
  (sit-for 0.01)      ; 同期待ち（ツールバーに反映されない問題を回避）
  (tabbar-display-update)
  )

(defun tabbar-switch-to-group (name)
  (interactive
   (list (completing-read "group name : "
                          (tabbar-get-all-group-name))))
  (save-window-configuration)
  (switch-to-buffer (cl-find-if (lambda (buff)
                               (equal name (tabbar-get-group-name buff)))
                             (buffer-list)))
  (apply-window-configuration (current-buffer))
  )

(defun tabbar-switch-to-main()
    (interactive)
  (tabbar-switch-to-group tabbar-default-group-name))

(defun tabbar-next-group()
  (interactive)
  (let* ((groups (tabbar-get-all-group-name))
         (idx (1+ (cl-position (tabbar-get-group-name (current-buffer))
                               groups :test 'equal))))
    (if (not (< idx (length groups)))
        (setq idx 0))
    (tabbar-switch-to-group (nth idx groups))))

(defun tabbar-previous-group()
  (interactive)
  (let* ((groups (tabbar-get-all-group-name))
         (idx (1- (cl-position (tabbar-get-group-name (current-buffer))
                               groups :test 'equal))))
    (if (< idx 0)
        (setq idx (1- (length groups))))
    (tabbar-switch-to-group (nth idx groups))))

(defun tabbar-kill-group (name)
  (interactive
   (list (completing-read "group name : "
                          (tabbar-get-all-group-name))))
  (mapcar (lambda (buff)
            (if (equal name (tabbar-get-group-name buff))
                (kill-buffer buff)))
          (buffer-list)))

;; ゴミ掃除
(defun tabbar-remove-killed-buffers ()
  (let ((entry (cl-loop for k being the hash-keys
                     in      tabbar-groups-hash
                     using   (hash-values v)
                     collect (cons k v))))
    (tabbar-init-groups-name)
    (mapcar (lambda (e)
              (if (buffer-live-p (car e))
                  (tabbar-set-group-name (car e) (cdr e))))
            entry)))

(setq tabbar-buffer-groups-function 'my-tabbar-buffer-groups-function)

;; こんなに頻繁にやる必要があるのかどうか
(add-hook 'kill-buffer-hook 'tabbar-remove-killed-buffers)

;; window config 自動適応に対応 ################
(defun my-kill-this-buffer()
  (interactive)
  (let ((same-group (eq (tabbar-get-group-name (current-buffer))
                        (tabbar-get-group-name (other-buffer (current-buffer))))))
    (kill-this-buffer)
    (sit-for 0.01)      ; 同期待ち（ツールバーに反映されない問題を回避）
    (tabbar-display-update)
    (if (not same-group)                 ;グループが変わっていれば分割設定を復元
        (apply-window-configuration (current-buffer)))))

;; タブの復元機能 ################
(defvar my-killed-file-name-list nil)
(defun my-push-killed-file-name-list ()
  (when (and (buffer-file-name) (not (file-symlink-p (buffer-file-name))))
    (push (cons (expand-file-name (buffer-file-name)) (tabbar-current-tabset t)) my-killed-file-name-list)))
(defun my-pop-killed-file-name-list ()
  (interactive)
  (let (tmp fname tabset)
       (if (null my-killed-file-name-list)
           (message "killed-buffer-list is empty")
         (setq tmp (pop my-killed-file-name-list))
         (setq fname (car tmp))
         (setq tabset (cdr tmp))
         (find-file fname)
         (apply-window-configuration (current-buffer))
         (tabbar-set-group-name (current-buffer) (format "%s" tabset))
         )))
(add-hook 'kill-buffer-hook 'my-push-killed-file-name-list)

;; current buffer ごとに window-configuration を保持・適用 ################
(defvar window-configuration-list (make-hash-table :test 'equal))
(defun save-window-configuration() ;save window config
  (puthash (tabbar-get-group-name (current-buffer))
           (current-window-configuration)
           window-configuration-list))
(add-hook 'kill-buffer-hook 'save-window-configuration)
(defun apply-window-configuration(buff) ;apply window config
  (let (w)
    (setq w (gethash
             (tabbar-get-group-name buff)
             window-configuration-list))
    (if w (set-window-configuration w))
    ))

;; key-binding ################
(bind-key* [C-S-right] 'tabbar-forward-tab)
(bind-key* [C-S-left] 'tabbar-backward-tab)
(bind-key* "<C-tab>" 'tabbar-forward-tab)
(bind-key* "<C-iso-lefttab>" 'tabbar-backward-tab)
(bind-key* "C-S-<tab>" 'tabbar-backward-tab)         ; Mac などでの Ctrl+Shift+Tab
(bind-key* "C-z c" 'tabbar-change-group)
(bind-key* "C-z n" 'tabbar-next-group)
(bind-key* "C-z p" 'tabbar-previous-group)
(bind-key* "C-z g" 'tabbar-switch-to-group)
(bind-key* "C-z m" 'tabbar-switch-to-main)
(bind-key* "C-z C-o" 'window-swap-states)
