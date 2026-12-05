(require 'powerline)

;; function ################
;; リージョンの情報表示
(defun count-lines-and-chars ()
  (if (region-active-p)
      (format "[%3d:%4d]"
              (count-lines (region-beginning) (region-end))
              (- (region-end) (region-beginning)))
    ""))

(defun make/set-face (face-name fg-color bg-color weight)
  (make-face face-name)
  (set-face-attribute face-name nil
                      :foreground fg-color
                      :background bg-color
                      ;; :box bg1
                      :box 'nil
                      :weight weight)
  )

(defun tabbar-mode-line-groups ()
  (let ((ctab (tabbar-current-tabset t)))
    (mapconcat (lambda (elm)
                 (if (string= ctab elm)
                     (concat "[" elm "]")
                   elm))
               (tabbar-get-all-group-name) " ")))

;; powerline setting ################
;; buffer name
(set-face-attribute 'mode-line-buffer-id nil
                    :foreground "#acabad")

(defun powerline-my-theme ()
  "Setup the my mode-line."
  (interactive)
  (setq powerline-current-separator 'utf-8)
  (setq-default mode-line-format
                '("%e"
                  (:eval
                   (let* ((active (powerline-selected-window-active))
                          (mode-line (if active 'mode-line 'mode-line-inactive))
                          ;; face1, face2
                          (face1 (if active 'active-bar1 'inactive-bar1))
                          (face2 (if active 'active-arrow1 'inactive-arrow1))
                          ;; face3, face4
                          (face3 (if active 'active-bar2 'inactive-bar2))
                          (face4 (if active 'active-arrow2 'inactive-arrow2))
                          ;; face5, face6
                          (face5 (if active 'active-bar3 'inactive-bar3))
                          (face6 (if active 'active-arrow3 'inactive-arrow3))
                          (separator-left (intern (format "powerline-%s-%s" (powerline-current-separator) (car powerline-default-separator-dir))))
                          (separator-right (intern (format "powerline-%s-%s" powerline-default-separator (cdr powerline-default-separator-dir))))

                          (lhs (list (powerline-raw " " face1)
                                     (powerline-raw mode-line-mule-info face1)
                                     (powerline-raw mode-line-modified face1)
                                     ;; (powerline-raw mode-line-frame-identification face1)
                                     ;; (powerline-raw mode-line-buffer-identification face1)

                                     ;; buffer name
                                     ;; (powerline-raw (buffer-name) face1)
                                     (powerline-raw " " face1)
                                     (funcall separator-left face1 face2)

                                     ;; 行数 or ページ数
                                     (if (eq major-mode 'pdf-view-mode)
                                         (powerline-raw (format " (%s/%s) " (pdf-view-current-page) (pdf-cache-number-of-pages)) face3)
                                       (powerline-raw (concat (format " %d " (count-lines (point-max) (point-min))) "(%l,%c) ") face3)
                                       )
                                     ;; for pdf-tools isearch
                                     ;; (if pdf-isearch-current-matches
                                     ;; (powerline-raw (format "%s matches in this page" (length pdf-isearch-current-matches)) face3)
                                     ;; )
                                     (funcall separator-left face3 face4)

                                     ;; tabbar groups
                                     (powerline-raw  (tabbar-mode-line-groups) face5)
                                     (powerline-raw " " face5)
                                     (powerline-raw (count-lines-and-chars) face5)
                                     ))
                          (rhs (list(powerline-raw " " face4)
                                    (powerline-raw mode-line-process face5)
                                    (powerline-raw minor-mode-alist face5)
                                    (powerline-raw " " face4)
                                    (funcall separator-right face4 face3)
                                    (powerline-raw " " face3)
                                    (powerline-raw mode-name face3)
                                    (powerline-raw "    " face3)
                                    ))
                          )
                     (concat (powerline-render lhs)
                             (powerline-fill face5 (powerline-width rhs))
                             (powerline-render rhs)))))))

;; my-color ################
(let ((bg1 "#5c4c79")                   ; purple
      (fg1 "#acabad")
      (bg2 "#212125")                   ; black
      (fg2 "#b1b1b1"))
  ;; face1, face2
  (make/set-face 'active-bar1 fg1 bg1 'bold)
  (make/set-face 'inactive-bar1 fg2 bg2 'bold)
  (make/set-face 'active-arrow1 bg1 bg2 'bold)
  (make/set-face 'inactive-arrow1 bg2 bg2 'bold)

  ;; face3, face4
  (make/set-face 'active-bar2 fg2 bg2 'normal)
  (make/set-face 'inactive-bar2 fg2 bg2 'normal)
  (make/set-face 'active-arrow2 bg2 bg1 'normal)
  (make/set-face 'inactive-arrow2 bg1 bg2 'normal)

  ;; face5, face6
  (make/set-face 'active-bar3 fg1 bg1 'normal)
  (make/set-face 'inactive-bar3 fg2 bg2 'normal)
  (make/set-face 'active-arrow3 bg1 bg2 'normal)
  (make/set-face 'inactive-arrow3 bg2 bg2 'normal))

;; set powerline
(powerline-my-theme)
