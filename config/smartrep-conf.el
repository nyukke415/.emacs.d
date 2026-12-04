(require 'smartrep)
(declare-function smartrep-define-key "smartrep")

;; smartrepによるコマンド実行中はキー入力をエコーしない
(advice-add 'smartrep-map-internal
            :around (lambda (orig-fun &rest args)
                      (let ((echo-keystrokes 0))
                        (apply orig-fun args))))
