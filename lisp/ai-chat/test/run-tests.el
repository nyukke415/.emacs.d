;;; run-tests.el --- Run every ai-chat test -*- lexical-binding: t; -*-

;;; Commentary:

;; From the package directory:
;;   emacs -Q --batch -f package-initialize -L . -L test -l test/run-tests.el
;; Set AI_CHAT_RANDOM_RUNS (300 by default) to run more random reviews.

;;; Code:

(require 'ai-chat-diff-test)
(require 'ai-chat-event-test)
(require 'ai-chat-shell-delete-test)
(require 'ai-chat-update-test)
(require 'ai-chat-shape-test)
(require 'ai-chat-layout-test)
(require 'ai-chat-agent-test)
(require 'ai-chat-command-test)
(require 'ai-chat-interactive-test)
(require 'ai-chat-multi-agent-test)
(require 'ai-chat-grid-test)
(require 'ai-chat-hook-test)
(require 'ai-chat-review-list-test)
(require 'ai-chat-review-list-plan-test)
(require 'ai-chat-test)
(require 'ai-chat-situation-test)
(require 'ai-chat-random-test)
(ert-run-tests-batch-and-exit)

;;; run-tests.el ends here
