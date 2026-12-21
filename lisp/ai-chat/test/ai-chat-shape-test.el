;;; ai-chat-shape-test.el --- Text shapes through a batch review -*- lexical-binding: t; -*-

;;; Commentary:

;; TEST-PLAN part 3: every text shape T (empty files, final newlines,
;; CJK, tabs, lines that look like diff output, repeated lines, CRLF,
;; very long files and lines, ...) against E2 (the agent's write opens a
;; batch review), U1 (take / keep), U9 (finish) and U10 (reject all).
;; Each pair (OLD NEW) of `ai-chat-shape-pairs' becomes four tests.

;;; Code:

(require 'ai-chat-test-helpers)
(require 'ai-chat)

;;;; The shapes

(defconst ai-chat-shape-long-length 20000
  "Length of the long line of the long-line shape.")

(defconst ai-chat-shape-many-lines 5000
  "Number of lines of the many-lines shape.")

(defun ai-chat-shape--numbered (count &optional changes)
  "COUNT lines \"line N\"; CHANGES is an alist (N . TEXT) of lines replaced."
  (mapconcat (lambda (n) (concat (or (cdr (assq n changes)) (format "line %d" n)) "\n"))
             (number-sequence 1 count) ""))

(defconst ai-chat-shape-pairs
  `((empty-to-line "" "a\n")
    (empty-to-line-no-newline "" "a")
    (empty-to-lines "" "a\nb\nc\n")
    (line-to-empty "a\n" "")
    (line-no-newline-to-empty "a" "")
    (lines-to-empty "a\nb\nc\n" "")
    (one-line-changed "a\n" "b\n")
    (one-line-no-newline-changed "a" "b")
    (newline-added-alone "a" "a\n")
    (newline-removed-alone "a\n" "a")
    (newline-added-and-changed "a\nb" "a\nc\n")
    (newline-removed-and-changed "a\nb\n" "a\nc")
    (newline-kept-and-changed "a\nb\nc\n" "a\nB\nc\n")
    (newline-missing-on-both "a\nb\nc" "a\nB\nc")
    (newline-missing-on-both-last-changed "a\nb\nc" "a\nb\nC")
    (newline-added-with-more-lines "a\nb" "a\nb\nc\n")
    (newline-removed-with-fewer-lines "a\nb\nc\n" "a\nb")
    (lines-added-at-end-no-newline "a\nb" "a\nb\nc")
    (lines-removed-at-end-no-newline "a\nb\nc" "a\nb")
    (last-line-replaced-by-several "a\nb" "a\nx\ny\nz")
    (several-replaced-by-last-line "a\nx\ny\nz" "a\nb")
    (cjk "あいう\n漢字\n" "あいえ\n漢字！\n")
    (cjk-no-newline "あいう\n漢字" "あいえ\n漢字！")
    (emoji "a 😀\nb 👨‍👩‍👧\n" "a 😃\nb 👨‍👩‍👦\n")
    (tabs "\ta\n\t\tb\n" "\t\ta\n\tb\n")
    (tab-to-spaces "\ta\n" "    a\n")
    (diff-like-minus "-x\nkeep\n" "-x!\nkeep\n")
    (diff-like-lines "-x\n+y\n@@ z\n--- a\n+++ b\n\\ No newline\n"
                     "-x\n+y!\n@@ z!\n--- a\n+++ b!\n\\ No newline at end\n")
    (diff-like-added "a\n" "a\n-x\n+y\n@@ z\n--- a\n\\ No newline\n")
    (diff-like-removed "-x\n+y\n@@ z\n--- a\n\\ No newline\na\n" "a\n")
    (diff-like-no-newline "a\n-x" "a\n+y")
    (repeated-added "x\nx\nx\n" "x\nx\nx\nx\n")
    (repeated-removed "x\nx\nx\nx\n" "x\nx\nx\n")
    (repeated-in-middle "x\ny\nx\nx\ny\n" "x\ny\nx\nx\nx\ny\n")
    (repeated-changed "x\nx\nx\n" "x\ny\nx\n")
    (repeated-no-newline "x\nx\nx" "x\nx\nx\nx")
    (blank-lines "a\n\n\nb\n" "a\n\nb\n\n\n")
    (only-blank-lines "\n\n" "\n\n\n")
    (blank-to-text "\n" "x\n")
    (crlf "a\r\nb\r\nc\r\n" "a\r\nB\r\nc\r\n")
    (crlf-no-newline "a\r\nb" "a\r\nc")
    (long-line ,(concat (make-string ai-chat-shape-long-length ?a) "\nend\n")
               ,(concat (make-string (/ ai-chat-shape-long-length 2) ?a) "b"
                        (make-string (1- (/ ai-chat-shape-long-length 2)) ?a) "\nend\n"))
    (long-line-appended ,(concat (make-string ai-chat-shape-long-length ?a) "\n")
                        ,(concat (make-string ai-chat-shape-long-length ?a) "a\n"))
    (many-lines ,(ai-chat-shape--numbered ai-chat-shape-many-lines)
                ,(ai-chat-shape--numbered
                  ai-chat-shape-many-lines
                  `((1 . "first") (,(/ ai-chat-shape-many-lines 2) . "middle")
                    (,ai-chat-shape-many-lines . "last"))))
    (many-lines-appended ,(ai-chat-shape--numbered ai-chat-shape-many-lines)
                         ,(concat (ai-chat-shape--numbered ai-chat-shape-many-lines) "more\n"))
    (docstring "def f():\n    \"\"\"Doc.\n\n    More.\n    \"\"\"\n    return 1\n"
               "def f():\n    \"\"\"Doc!\n\n    More.\n    \"\"\"\n    return 2\n")
    (docstring-opened "x = 1\ny = 2\n" "x = \"\"\"\ny = 2\n")
    (unit-at-end "a\nb\nc\n" "a\nb\nC\n")
    (unit-at-end-added "a\nb\n" "a\nb\nc\n")
    (unit-at-end-removed "a\nb\nc\n" "a\nb\n")
    (units-first-and-last "a\nb\nc\nd\n" "A\nb\nc\nD\n")
    (adjacent-units "a\nb\nc\n" "A\nB\nC\n"))
  "Shapes as (NAME OLD NEW): the file holds OLD, the agent writes NEW.")

;;;; Playing a shape

(defun ai-chat-shape--snapshot ()
  "The units of the review in this buffer as (START END OLD NEW), in order."
  (mapcar (lambda (unit)
            (list (overlay-start unit) (overlay-end unit)
                  (overlay-get unit 'ai-chat-diff-old) (overlay-get unit 'ai-chat-diff-new)))
          (ai-chat-test-units)))

(defun ai-chat-shape--oracle (snapshot text states)
  "The result for STATES (`take' or `keep' per unit) computed from SNAPSHOT.
TEXT is the text of the buffer when SNAPSHOT was taken."
  (let ((position 0) parts)
    (cl-loop for (start end old new) in snapshot
             for state in states
             do (push (substring text position (1- start)) parts)
                (push (if (eq state 'take) new old) parts)
                (setq position (1- end)))
    (push (substring text position) parts)
    (apply #'concat (nreverse parts))))

(defun ai-chat-shape--decide (states)
  "Decide each unit of the review as STATES say, checking after each step."
  (cl-loop for state in states
           for n from 0
           do (ai-chat-test-decide-unit
               n (if (eq state 'take) #'ai-chat-diff-accept #'ai-chat-diff-keep))
              (ai-chat-test-check)
              (should (eq (ai-chat-test-state (ai-chat-test-unit n)) state))))

(defun ai-chat-shape--seen (text)
  "TEXT as Emacs shows it: a file of CRLF lines is decoded with LF (SPEC 6)."
  (string-replace "\r\n" "\n" text))

(defun ai-chat-shape--start (file old new)
  "Play the agent writing NEW over OLD in FILE; check what the review shows.
E2, SPEC 2.1: B holds NEW and the original of the review is OLD (as seen)."
  (should (equal (ai-chat-test-write file new) "allow"))
  (ai-chat-test-in-review file
    (should (equal (ai-chat-test-text) (ai-chat-shape--seen new)))
    (should (equal (ai-chat-diff--final-text) (ai-chat-shape--seen old)))
    (should (cl-every (lambda (state) (eq state 'undecided)) (ai-chat-test-states)))))

(defun ai-chat-shape--ended (file text)
  "Check that the review of FILE is over and B and the disk both hold TEXT,
  unmodified."
  (let ((buffer (find-buffer-visiting file)))
    (should buffer)
    (with-current-buffer buffer
      (ai-chat-test-check)
      (should-not ai-chat-diff--state)
      (should (equal (ai-chat-test-text) text))
      (should (equal (ai-chat-test-disk file) text))
      ;; SPEC 6: written in the coding system the file was read in.
      (should (equal (ai-chat-shape--raw file)
                     (if (eq (coding-system-eol-type buffer-file-coding-system) 1)
                         (string-replace "\n" "\r\n" text)
                       text)))
      (should-not (buffer-modified-p)))))

(defun ai-chat-shape--raw (file)
  "The bytes of FILE as a string, without any decoding."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (decode-coding-string (buffer-string) 'utf-8-unix)))

(defmacro ai-chat-shape--with-review (old new &rest body)
  "Run BODY with `file' holding OLD, the agent having written NEW (a batch review).
BODY runs in the review buffer."
  (declare (indent 2) (debug t))
  `(ai-chat-test-with-layout ,old
     (ai-chat-shape--start file ,old ,new)
     (ai-chat-test-in-review file ,@body)))

;;;; The four runs of a shape

(defun ai-chat-shape--play (old new action)
  "Play NEW over OLD, run ACTION in the review buffer, and check the end. ACTION
  (called with OLD and NEW as Emacs sees them) decides and finishes; it returns
  the text B and the disk must hold."
  (ai-chat-test-with-layout old
    (ai-chat-shape--start file old new)
    (ai-chat-shape--ended
     file (ai-chat-test-in-review file
            (funcall action (ai-chat-shape--seen old) (ai-chat-shape--seen new))))))

(defun ai-chat-shape--take-all (old new)
  "E2, U1 (take every unit), U9: the disk and B hold NEW after OLD -> NEW."
  (ai-chat-shape--play
   old new
   (lambda (_old new)
     (ai-chat-shape--decide (make-list (length (ai-chat-test-units)) 'take))
     (should (equal (ai-chat-diff--final-text) new))
     (should (equal (ai-chat-test-text) new))
     (ai-chat-diff-finish)
     new)))

(defun ai-chat-shape--keep-all (old new)
  "E2, U1 (keep every unit), U9: finishing is a rejection; the disk and B hold OLD."
  (ai-chat-shape--play
   old new
   (lambda (old _new)
     (ai-chat-shape--decide (make-list (length (ai-chat-test-units)) 'keep))
     (should (equal (ai-chat-diff--final-text) old))
     (should (equal (ai-chat-test-text) old))
     (ai-chat-diff-finish)
     old)))

(defun ai-chat-shape--reject-all (old new)
  "E2, U10: rejecting all leaves OLD on the disk and in B."
  (ai-chat-shape--play old new (lambda (old _new) (ai-chat-diff-quit) old)))

(defun ai-chat-shape--decide-and-finish (states)
  "Decide the units as STATES, finish; return the oracle computed before deciding."
  (let* ((snapshot (ai-chat-shape--snapshot))
         (expected (ai-chat-shape--oracle snapshot (ai-chat-test-text) states)))
    (should (= (length snapshot) (length states)))
    (ai-chat-shape--decide states)
    (should (equal (ai-chat-diff--final-text) expected))
    (should (equal (ai-chat-test-text) expected))
    (ai-chat-diff-finish)
    expected))

(defun ai-chat-shape--first-only (old new)
  "E2, U1, U9: take the first unit, keep the others; the disk holds the oracle."
  (ai-chat-shape--play
   old new
   (lambda (_old _new)
     (ai-chat-shape--decide-and-finish
      (cons 'take (make-list (1- (length (ai-chat-test-units))) 'keep))))))

(defconst ai-chat-shape-runs
  '((take-all ai-chat-shape--take-all "E2, 2.1, 2.2, U1 take, U9, 3.3, V1-V5, T1, T3, 5.6")
    (keep-all ai-chat-shape--keep-all "E2, 2.1, 2.2, U1 keep, U9 (R = O counts as U10), 3.3, V1-V5, T1, T3, 5.6")
    (reject-all ai-chat-shape--reject-all "E2, 2.1, 2.2, U10, 3.3, V1-V5, T1, T3, 5.6")
    (first-only ai-chat-shape--first-only "E2, 2.1, 2.2, U1 take first and keep the rest, U9, 3.3, V1-V5, T1, T3, 5.6"))
  "The runs as (KIND FUNCTION SPEC-ITEMS); each is run on every shape.")

(dolist (shape ai-chat-shape-pairs)
  (pcase-let ((`(,name ,old ,new) shape))
    (pcase-dolist (`(,kind ,function ,items) ai-chat-shape-runs)
      (let ((symbol (intern (format "ai-chat-shape-test-%s-%s" name kind))))
        (ert-set-test
         symbol
         (make-ert-test
          :name symbol
          :documentation (format "Shape `%s', %s: %s." name kind items)
          :body (let ((function function) (old old) (new new))
                  (lambda () (funcall function old new)))))))))

;;;; Final newlines: the last line taken or kept on its own

(defconst ai-chat-shape-newline-classes
  '((both "a\nb\nz\n" "A\nb\nZ\n")
    (old-only "a\nb\nz\n" "A\nb\nZ")
    (new-only "a\nb\nz" "A\nb\nZ\n")
    (neither "a\nb\nz" "A\nb\nZ"))
  "Final newline classes (NAME OLD NEW): a first and a last line change.
The classes are: both texts end in a newline, only the original does,
only the proposal does, neither does.")

(defconst ai-chat-shape-last-line-decisions
  '((take-last (keep take)) (keep-last (take keep)))
  "Decisions of (first last) unit for the last line alone: NAME STATES.")

(defun ai-chat-shape--last-line (old new states)
  "E2, U1, U9: decide the units as STATES; the disk holds the oracle."
  (ai-chat-shape--play old new (lambda (_old _new) (ai-chat-shape--decide-and-finish states))))

(dolist (class ai-chat-shape-newline-classes)
  (pcase-let ((`(,name ,old ,new) class))
    (pcase-dolist (`(,decision ,states) ai-chat-shape-last-line-decisions)
      (let ((symbol (intern (format "ai-chat-shape-test-newline-%s-%s" name decision))))
        (ert-set-test
         symbol
         (make-ert-test
          :name symbol
          :documentation (format "Final newline class `%s', %s on its own: 2.2, E2, U1, U9, V5, T1, T3." name decision)
          :body (let ((old old) (new new) (states states))
                  (lambda () (ai-chat-shape--last-line old new states)))))))))

;;;; The tail rule

(ert-deftest ai-chat-shape-test-tail-rule-last-lines-without-newline ()
  "SPEC 2.2 tail rule: with a last line without a newline, the units from
the first of the two last lines on are one unit (E2, V1, V5, T1)."
  (dolist (case '(("a\nb" "a\nb\nc" "b" "b\nc")
                  ("a\nb" "a\nc\nd" "b" "c\nd")
                  ("a\nb\nc" "a\nd" "b\nc" "d")))
    (pcase-let ((`(,old ,new ,unit-old ,unit-new) case))
      (ai-chat-shape--with-review old new
        (should (equal (ai-chat-test-unit-texts) `((undecided ,unit-old ,unit-new))))))))

(ert-deftest ai-chat-shape-test-tail-rule-no-newline-in-the-middle ()
  "SPEC 2.2 tail rule: whatever the user decides, no line without a newline
ends up in the middle of the result (U1, T1)."
  (dolist (states '((take) (keep)))
    (dolist (case '(("a\nb" "a\nb\nc") ("a\nb" "a\nc\nd") ("a\nb\nc" "a\nd")))
      (pcase-let ((`(,old ,new) case))
        (ai-chat-shape--play
         old new
         (lambda (_old _new)
           (let ((expected (ai-chat-shape--decide-and-finish states)))
             (should (string-match-p "\\`\\(?:[^\n]*\n\\)*[^\n]*\\'" expected))
             expected)))))))

(ert-deftest ai-chat-shape-test-line-ending-change-only ()
  "A write that only changes the line endings (LF <-> CRLF).
SPEC is silent (QUESTION): Emacs decodes both to the same text, so this
test only records that no review is left open and the disk holds what
the agent wrote."
  (pcase-dolist (`(,old ,new) '(("a\r\nb\r\n" "a\nb\n") ("a\nb\n" "a\r\nb\r\n")))
    (ai-chat-test-with-layout old
      (should (equal (ai-chat-test-write file new) "allow"))
      (with-current-buffer buffer
        (ai-chat-test-check)
        (should-not ai-chat-diff--state)
        (should-not (buffer-modified-p)))
      (should (equal (ai-chat-shape--raw file) new)))))

(provide 'ai-chat-shape-test)
;;; ai-chat-shape-test.el ends here
