;; replace
(diminish 'yas-minor-mode "yas")
(diminish 'global-whitespace-mode "WS")
(diminish 'flycheck-mode "FlyC")
(diminish 'company-mode "Co.")


;; hide
(diminish 'eldoc-mode)
(diminish 'highlight-parentheses-mode)
(diminish 'global-whitespace-mode)
(diminish 'company-mode)
(diminish 'yas-minor-mode)
;; diminish-conf はこれらより先に読み込むので、読み込まれてから隠す
(with-eval-after-load 'which-key (diminish 'which-key-mode))
(with-eval-after-load 'monet (diminish 'monet-mode))
