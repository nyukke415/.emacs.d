;;; ai-chat-diff-test.el --- Tests for the review engine -*- lexical-binding: t; -*-

;;; Commentary:

;; SPEC 2 and 3: how a change is compared, shown, decided, edited,
;; undone and finished.  The buffer holds the proposal; removed lines
;; are only shown.  `ai-chat-test-check' runs after every step.

;;; Code:

(require 'ai-chat-test-helpers)

(defmacro ai-chat-diff-test-steps (&rest forms)
  "Run FORMS in the review buffer, checking the invariants after each."
  (declare (indent 0) (debug t))
  `(progn ,@(mapcan (lambda (form) (list form '(ai-chat-test-check))) forms)))

(defun ai-chat-diff-test-round-trip (old new)
  "Take everything of the change OLD -> NEW; return what the review ends with.
`rejected' when it ended as a rejection."
  (let (result)
    (ai-chat-test-with-file old
      (ai-chat-test-start-review file new)
      (with-current-buffer (find-buffer-visiting file)
        (ai-chat-test-check)
        (ai-chat-test-decide-all #'ai-chat-diff-accept)
        (ai-chat-test-check)
        (ai-chat-diff-finish)
        (ai-chat-test-check)
        (setq result ai-chat-test-outcome)))
    (if (consp result) (cdr result) result)))

;;;; A. Comparing

(ert-deftest ai-chat-diff-test-lines ()
  "SPEC 2.2: a last line without a newline differs from the same with one."
  (should (equal (ai-chat-diff-lines "a\nb\nc\n" "a\nB\nc\n")
                 '((same . "a\n") (removed . "b\n") (added . "B\n") (same . "c\n"))))
  (should (equal (ai-chat-diff-lines "a\n" "a\n") '((same . "a\n"))))
  (should (equal (ai-chat-diff-lines "" "x\n") '((added . "x\n"))))
  (should (equal (ai-chat-diff-lines "x\n" "") '((removed . "x\n"))))
  (should (equal (ai-chat-diff-lines "a\nb" "a\nc") '((same . "a\n") (removed . "b") (added . "c"))))
  (should (equal (ai-chat-diff-lines "a\nb" "a\nb\n") '((same . "a\n") (removed . "b") (added . "b\n"))))
  (should (equal (ai-chat-diff-lines "a\nb\n" "a\nb") '((same . "a\n") (removed . "b\n") (added . "b"))))
  (should (equal (ai-chat-diff-lines "b" "b") '((same . "b"))))
  (should (equal (ai-chat-diff-lines "あいう\n" "あいえ\n") '((removed . "あいう\n") (added . "あいえ\n")))))

(ert-deftest ai-chat-diff-test-lines-that-look-like-diff-syntax ()
  "SPEC 2.2: lines that start like diff output are plain text."
  (dolist (line '("--- a" "+++ b" "@@ -1 +1 @@" "-x" "+y" " z" "\\ No newline" "---" "+++"))
    (let ((old (concat "keep\n" line "\nend\n"))
          (new (concat "keep\n" line "!\nend\n")))
      (should (equal (ai-chat-diff-lines old new)
                     `((same . "keep\n") (removed . ,(concat line "\n"))
                       (added . ,(concat line "!\n")) (same . "end\n"))))
      (should (equal (ai-chat-diff-test-round-trip old new) new)))))

(ert-deftest ai-chat-diff-test-characters ()
  "T shapes: CJK, emoji, tabs, CR, wide spaces, a very long line."
  (dolist (pair `(("絵文字 😀\n" . "絵文字 😃\n")
                  ("\tindented\n" . "\t\tindented\n")
                  ("crlf\r\nline\r\n" . "crlf\r\nLINE\r\n")
                  ("全角　空白\n" . "全角 空白\n")
                  (,(concat (make-string 20000 ?x) "\n") . ,(concat (make-string 20000 ?y) "\n"))))
    (should (equal (ai-chat-diff-test-round-trip (car pair) (cdr pair)) (cdr pair)))))

(ert-deftest ai-chat-diff-test-amounts-of-change ()
  "SPEC 2.2, U9: every amount of change; identical texts end as a rejection."
  (dolist (pair '(("a\nb\nc\n" . "x\ny\nz\n") ("a\n" . "a\nb\nc\n") ("a\nb\nc\n" . "b\n")
                  ("a\n" . "") ("" . "") ("only\n" . "only\n")))
    (let ((result (ai-chat-diff-test-round-trip (car pair) (cdr pair))))
      (if (equal (car pair) (cdr pair))
          (should (eq result 'rejected))
        (should (equal result (cdr pair)))))))

(ert-deftest ai-chat-diff-test-large-file ()
  "T shapes: 5,000 lines with changes at the start, middle and end."
  (let* ((lines (mapcar (lambda (i) (format "line %d" i)) (number-sequence 1 5000)))
         (old (concat (string-join lines "\n") "\n"))
         (new (replace-regexp-in-string "^line \\(1\\|2500\\|5000\\)$" "LINE \\1" old))
         (start (float-time)))
    (should (equal (ai-chat-diff-test-round-trip old new) new))
    (should (< (- (float-time) start) 20))))

;;;; B. Units and what is shown (SPEC 2.1, 2.2, V1, V2, V5)

(ert-deftest ai-chat-diff-test-buffer-holds-the-proposal ()
  "SPEC 2.1, V1: the buffer is the proposal, removed lines are not text, mode on."
  (ai-chat-test-review "a\nb\nc\n" "a\nB\nc\n"
    (should (equal (ai-chat-test-text) "a\nB\nc\n"))
    (should (equal (ai-chat-test-unit-texts) '((undecided "b\n" "B\n"))))
    (should ai-chat-diff-mode)
    (should-not buffer-read-only)
    (should (buffer-modified-p))
    (should (equal (ai-chat-diff--final-text) "a\nb\nc\n"))))

(ert-deftest ai-chat-diff-test-pairing-ratios ()
  "SPEC 2.2: the k-th removed line goes with the k-th added one."
  (dolist (case '(("a\n" "A\n" (("a\n" "A\n")))
                  ("a\nb\n" "A\nB\n" (("a\n" "A\n") ("b\n" "B\n")))
                  ("a\nb\n" "A\n" (("a\n" "A\n") ("b\n" "")))          ; 2:1
                  ("a\n" "A\nB\n" (("a\n" "A\n") ("" "B\n")))          ; 1:2
                  ("" "A\nB\nC\n" (("" "A\n") ("" "B\n") ("" "C\n")))   ; 0:3
                  ("a\nb\nc\n" "" (("a\nb\nc\n" "")))                 ; 3:0
                  ("a\nb\nc\n" "a\nc\n" (("b\n" "")))))
    (pcase-let ((`(,old ,new ,units) case))
      (ert-info ((format "%S -> %S" old new))
        (ai-chat-test-review old new
          (should (equal (mapcar #'cdr (ai-chat-test-unit-texts))
                         (mapcar #'identity units)))
          (should (equal (ai-chat-test-text) new)))))))

(ert-deftest ai-chat-diff-test-hunk-numbers ()
  "SPEC 1: units of one hunk share a hunk number; hunks differ."
  (ai-chat-test-review "a\nb\nc\nd\ne\n" "A\nB\nc\nd\nE\n"
    (should (equal (mapcar (lambda (u) (overlay-get u 'ai-chat-diff-hunk)) (ai-chat-test-units))
                   '(1 1 2)))))

(ert-deftest ai-chat-diff-test-no-newline-tail-is-one-unit ()
  "SPEC 2.2, V5: at the end, units from the first of the two last lines on are one."
  (dolist (case '(("a\nb" "a\nB" (("b" "B")))
                  ("a\nb" "a\nb\n" (("b" "b\n")))
                  ("a\nb\n" "a\nb" (("b\n" "b")))
                  ("a" "a\nb" (("a" "a\nb")))
                  ("x\ny" "X\nY\n" (("x\n" "X\n") ("y" "Y\n")))
                  ("a\nb\nc" "A\nB" (("a\n" "A\n") ("b\nc" "B")))))
    (pcase-let ((`(,old ,new ,units) case))
      (ert-info ((format "%S -> %S" old new))
        (ai-chat-test-review old new
          (should (equal (mapcar #'cdr (ai-chat-test-unit-texts)) units)))))))

(ert-deftest ai-chat-diff-test-final-newline-added-alone ()
  "SPEC 2.2: the final newline alone is a change of the last line."
  (ai-chat-test-review "a\nb" "a\nb\n"
    (should (= (length (ai-chat-test-units)) 1))
    (ai-chat-diff-test-steps
      (ai-chat-test-decide-all #'ai-chat-diff-keep))
    (should (equal (ai-chat-test-text) "a\nb"))))

(ert-deftest ai-chat-diff-test-empty-file ()
  "T shapes: an empty file becomes a proposal and goes back."
  (ai-chat-test-review "" "x\n"
    (should (equal (ai-chat-test-unit-texts) '((undecided "" "x\n"))))
    (ai-chat-diff-test-steps (ai-chat-diff-quit))
    (should (equal (ai-chat-test-text) ""))
    (should-not (buffer-modified-p))))

(ert-deftest ai-chat-diff-test-starts-at-first-change ()
  "SPEC 5.2 U2: point starts on the first change, wherever it was."
  (ai-chat-test-with-file "a\nb\nc\nd\n"
    (with-current-buffer (find-file-noselect file) (goto-char (point-max)))
    (ai-chat-test-start-review file "a\nb\nC\nd\n")
    (with-current-buffer (find-buffer-visiting file)
      (should (looking-at "C$")))))

(ert-deftest ai-chat-diff-test-refuses-when-not-reviewable ()
  "SPEC 3.1: no review of a file with unsaved changes, one under review, or a missing one."
  (ai-chat-test-with-file "x\n"
    (with-current-buffer (find-file-noselect file) (insert "y"))
    (should-not (ai-chat-diff-review file "z\n")))
  (ai-chat-test-review "x\n" "y\n"
    (should-not (ai-chat-diff-review file "z\n")))
  (should-not (ai-chat-diff-review "/nonexistent/ai-chat/file" "x\n")))

(ert-deftest ai-chat-diff-test-read-only-buffers ()
  "A read-only buffer is reviewed and restored read-only.
Narrowing is not tested: SPEC does not say (see the report)."
  (ai-chat-test-with-file "a\nb\nc\n"
    (with-current-buffer (find-file-noselect file)
      (setq buffer-read-only t))
    (ai-chat-test-start-review file "a\nB\nc\n")
    (with-current-buffer (find-buffer-visiting file)
      (ai-chat-test-check)
      (should (equal (ai-chat-test-text) "a\nB\nc\n"))
      (ai-chat-diff-quit)
      (should buffer-read-only)
      (should (equal (ai-chat-test-text) "a\nb\nc\n")))))

(ert-deftest ai-chat-diff-test-no-diff-marks-after-fontify ()
  "V2: the removed lines are colored by the major mode of the buffer."
  (ai-chat-test-with-file "(defun f () 1)\n"
    (with-current-buffer (find-file-noselect file) (emacs-lisp-mode))
    (ai-chat-test-start-review file "(defun f () 2)\n")
    (with-current-buffer (find-buffer-visiting file)
      (ai-chat-test-check)
      (let ((shown (overlay-get (ai-chat-test-unit 0) 'ai-chat-diff-shown)))
        (should (equal (substring-no-properties shown) "(defun f () 1)\n"))
        (should (text-property-not-all 0 (length shown) 'face nil shown))))))

;;;; C. Deciding (SPEC 3.2, U1)

(ert-deftest ai-chat-diff-test-take-everything ()
  "SPEC 3.2: take leaves the text; the colors and removed lines go."
  (ai-chat-test-review "a\nb\n" "a\nB\n"
    (ai-chat-diff-test-steps (ai-chat-diff-accept))
    (should (equal (ai-chat-test-states) '(take)))
    (should (equal (ai-chat-test-text) "a\nB\n"))
    (ai-chat-diff-finish)
    (should (equal ai-chat-test-outcome '(accepted . "a\nB\n")))
    (ai-chat-test-check)
    (should (equal (ai-chat-test-text) "a\nb\n"))
    (should-not (buffer-modified-p))))

(ert-deftest ai-chat-diff-test-keep-puts-the-original-back ()
  "SPEC 3.2: keep makes the text of the unit its original."
  (ai-chat-test-review "a\nb\nc\n" "A\nb\nC\n"
    (ai-chat-diff-test-steps (ai-chat-diff-keep))
    (should (equal (ai-chat-test-text) "a\nb\nC\n"))
    (should (equal (ai-chat-test-states) '(keep undecided)))))

(ert-deftest ai-chat-diff-test-keep-removed-only-and-added-only-units ()
  "SPEC 3.2: keeping a unit without text brings its lines back; without old lines it empties."
  (ai-chat-test-review "a\nb\nc\n" "a\nc\nd\n"
    (ai-chat-diff-test-steps
      (ai-chat-test-decide-all #'ai-chat-diff-keep))
    (should (equal (ai-chat-test-text) "a\nb\nc\n"))))

(ert-deftest ai-chat-diff-test-all-transitions ()
  "SPEC 3.2: every arrow of the table of decisions."
  (ai-chat-test-review "a\nb\n" "a\nB\n"
    (dolist (path '((take keep undecided take undecided keep take keep keep undecided)))
      (dolist (state path)
        (ai-chat-test-goto-unit 0)
        (ai-chat-diff-test-steps
          (pcase state
            ('take (ai-chat-diff-accept '(4)))
            ('keep (ai-chat-diff-keep '(4)))
            ('undecided (ai-chat-diff-undecide '(4)))))
        (should (eq (car (ai-chat-test-states)) state))
        (should (equal (ai-chat-test-text)
                       (if (eq state 'keep) "a\nb\n" "a\nB\n")))))))

(ert-deftest ai-chat-diff-test-hunks-decided-differently ()
  "U1: hunks are decided one by one; the result mixes."
  (ai-chat-test-review "a\nb\nc\nd\ne\n" "A\nb\nc\nd\nE\n"
    (ai-chat-test-goto-unit 0)
    (ai-chat-diff-test-steps (ai-chat-diff-accept) (ai-chat-diff-keep))
    (should (equal (ai-chat-test-states) '(take keep)))
    (should (equal (ai-chat-test-finish) '(accepted . "A\nb\nc\nd\ne\n")))))

(ert-deftest ai-chat-diff-test-unit-and-hunk-scope ()
  "U1: with C-u only the unit at point; otherwise its whole hunk."
  (ai-chat-test-review "a\nb\nc\n" "A\nB\nc\n"
    (ai-chat-test-goto-unit 0)
    (ai-chat-diff-test-steps (ai-chat-diff-accept '(4)))
    (should (equal (ai-chat-test-states) '(take undecided)))
    (ai-chat-test-goto-unit 1)
    (ai-chat-diff-test-steps (ai-chat-diff-keep))
    (should (equal (ai-chat-test-states) '(take keep)))
    (ai-chat-test-goto-unit 0)
    (ai-chat-diff-test-steps (ai-chat-diff-undecide))
    (should (equal (ai-chat-test-states) '(undecided undecided)))))

(ert-deftest ai-chat-diff-test-region ()
  "U1: a region decides the units it touches, not others."
  (ai-chat-test-review "a\nb\nc\nd\n" "A\nB\nC\nd\n"
    (goto-char (point-min))
    (set-mark (point))
    (forward-line 2)
    (activate-mark)
    (ai-chat-diff-test-steps (ai-chat-diff-accept))
    (should (equal (ai-chat-test-states) '(take take undecided)))))

(ert-deftest ai-chat-diff-test-region-without-changes ()
  "U1: a region with no change is an error."
  (ai-chat-test-review "a\nb\nc\n" "a\nB\nc\n"
    (goto-char (point-min))
    (set-mark (point)) (end-of-line) (activate-mark)
    (should-error (ai-chat-diff-accept) :type 'user-error)
    (ai-chat-test-check)))

(ert-deftest ai-chat-diff-test-decide-on-unchanged-line ()
  "U1: no change at point is an error."
  (ai-chat-test-review "a\nb\n" "a\nB\n"
    (goto-char (point-min))
    (should-error (ai-chat-diff-accept) :type 'user-error)
    (should-error (ai-chat-diff-keep) :type 'user-error)))

(ert-deftest ai-chat-diff-test-decide-at-end-of-buffer ()
  "U1: a change on the last line, with and without a final newline."
  (dolist (case '(("a\nb\n" "a\nB\n") ("a\nb" "a\nB")))
    (ai-chat-test-review (car case) (cadr case)
      (goto-char (1- (point-max)))
      (ai-chat-diff-test-steps (ai-chat-diff-accept))
      (should (equal (ai-chat-test-states) '(take))))))

(ert-deftest ai-chat-diff-test-point-and-message-after-deciding ()
  "U1: point goes to the next undecided unit; a message when none is left."
  (ai-chat-test-review "a\nb\nc\nd\n" "A\nb\nC\nd\n"
    (ai-chat-test-goto-unit 0)
    (ai-chat-diff-accept)
    (should (looking-at "C$"))
    (let ((message-log-max nil) shown)
      (cl-letf (((symbol-function 'message) (lambda (fmt &rest args) (setq shown (apply #'format fmt args)))))
        (ai-chat-diff-keep))
      (should (string-match-p "Every change is decided" shown)))))

(ert-deftest ai-chat-diff-test-moving-between-hunks ()
  "U2: next and previous hunk skip decided units."
  (let ((ai-chat-diff-window-function nil))
    (ai-chat-test-review "a\nb\nc\nd\ne\n" "A\nb\nC\nd\nE\n"
      (goto-char (point-min))
      (ai-chat-diff-test-steps (ai-chat-diff-next-hunk))
      (should (looking-at "C$"))
      (ai-chat-diff-accept)                ; moves to E
      (should (looking-at "E$"))
      (ai-chat-diff-previous-hunk)
      (should (looking-at "A$"))
      (ai-chat-diff-next-hunk)
      (should (looking-at "E$"))
      (let (shown)
        (cl-letf (((symbol-function 'message) (lambda (fmt &rest args) (setq shown (apply #'format fmt args)))))
          (ai-chat-diff-next-hunk))
        (should (string-match-p "No more undecided" shown))))))

;;;; D. Editing (SPEC 3.2, U3-U7)

(ert-deftest ai-chat-diff-test-type-outside-units ()
  "U3: typing outside the units decides nothing."
  (ai-chat-test-review "a\nb\nc\n" "a\nB\nc\n"
    (ai-chat-test-goto "a") (end-of-line)
    (ai-chat-diff-test-steps (ai-chat-test-type "!"))
    (should (equal (ai-chat-test-states) '(undecided)))
    (should (equal (ai-chat-diff--final-text) "a!\nb\nc\n"))))

(ert-deftest ai-chat-diff-test-type-in-an-undecided-unit-takes-it ()
  "U4, 3.2: typing in an undecided unit takes it as typed, anywhere in it."
  (dolist (where '(start middle end))
    (ai-chat-test-review "a\nbbb\nc\n" "a\nBBB\nc\n"
      (ai-chat-test-goto "BBB")
      (pcase where ('middle (forward-char 1)) ('end (end-of-line)))
      (ai-chat-diff-test-steps (ai-chat-test-type "x"))
      (should (equal (ai-chat-test-states) '(take)))
      (should (string-search "x" (ai-chat-test-text)))
      (should (string-search "x" (ai-chat-diff--final-text))))))

(ert-deftest ai-chat-diff-test-delete-in-an-undecided-unit-takes-it ()
  "U4: deleting characters of an undecided unit takes it as it is left."
  (ai-chat-test-review "a\nbbb\nc\n" "a\nBBB\nc\n"
    (ai-chat-test-goto "BBB") (forward-char 1)
    (ai-chat-diff-test-steps (delete-char 1))
    (should (equal (ai-chat-test-states) '(take)))
    (should (equal (ai-chat-test-text) "a\nBB\nc\n"))))

(ert-deftest ai-chat-diff-test-type-in-a-decided-unit-stays-decided ()
  "U5: typing in a decided unit leaves it decided, kept or taken."
  (ai-chat-test-review "a\nb\nc\nd\n" "A\nb\nC\nd\n"
    (ai-chat-test-goto-unit 0) (ai-chat-diff-test-steps (ai-chat-diff-accept '(4)))
    (ai-chat-test-goto-unit 1) (ai-chat-diff-test-steps (ai-chat-diff-keep '(4)))
    (ai-chat-test-goto-unit 0) (end-of-line)
    (ai-chat-diff-test-steps (ai-chat-test-type "1"))
    (ai-chat-test-goto-unit 1) (end-of-line)
    (ai-chat-diff-test-steps (ai-chat-test-type "2"))
    (should (equal (ai-chat-test-states) '(take keep)))
    (should (equal (ai-chat-test-text) "A1\nb\nc2\nd\n"))))

(ert-deftest ai-chat-diff-test-whole-lines-at-the-start-of-a-unit ()
  "U6: whole lines inserted at the start of a unit are new lines above it."
  (ai-chat-test-review "a\nb\nc\n" "a\nB\nc\n"
    (ai-chat-test-goto "B")
    (ai-chat-diff-test-steps (ai-chat-test-type "new\n"))
    (should (equal (ai-chat-test-states) '(undecided)))
    (should (equal (ai-chat-test-text) "a\nnew\nB\nc\n"))
    (should (equal (ai-chat-diff--final-text) "a\nnew\nb\nc\n"))))

(ert-deftest ai-chat-diff-test-lines-before-and-after-a-unit ()
  "U3, U6: lines before the first and after the last unit are plain text."
  (ai-chat-test-review "a\nb\n" "a\nB\n"
    (goto-char (point-min))
    (ai-chat-diff-test-steps (ai-chat-test-type "top\n"))
    (goto-char (point-max))
    (ai-chat-diff-test-steps (ai-chat-test-type "end\n"))
    (should (equal (ai-chat-test-states) '(undecided)))
    (should (equal (ai-chat-diff--final-text) "top\na\nb\nend\n"))))

(ert-deftest ai-chat-diff-test-typing-next-to-a-unit-without-text ()
  "SPEC 3.2: typing next to a removed-only unit does not decide it."
  (ai-chat-test-review "a\nb\nc\n" "a\nc\n"
    (ai-chat-test-goto "c")
    (ai-chat-diff-test-steps (ai-chat-test-type "x") (progn (goto-char (point-min)) (ai-chat-test-type "y")))
    (should (equal (ai-chat-test-states) '(undecided)))
    (should (equal (ai-chat-diff--final-text) "ya\nb\nxc\n"))))

(ert-deftest ai-chat-diff-test-delete-spanning-units ()
  "U7: deleting text across units takes the units touched, with what is left."
  (ai-chat-test-review "a\nb\nc\nd\ne\nf\n" "a\nB\nc\nD\ne\nF\n"
    (ai-chat-test-goto "B")
    (let ((beg (point)))
      (ai-chat-test-goto "D") (end-of-line)
      (ai-chat-diff-test-steps (delete-region (+ beg 1) (point))))
    (should (equal (ai-chat-test-states) '(take take undecided)))
    (should (equal (ai-chat-test-text) "a\nB\ne\nF\n"))))

(ert-deftest ai-chat-diff-test-delete-a-whole-unit ()
  "U4: deleting the whole text of an undecided unit leaves a taken, empty one."
  (ai-chat-test-review "a\nb\nc\n" "a\nB\nc\n"
    (ai-chat-test-goto "B")
    (ai-chat-diff-test-steps (delete-region (line-beginning-position) (1+ (line-end-position))))
    (should (equal (ai-chat-test-text) "a\nc\n"))
    (should (equal (ai-chat-diff--final-text) "a\nc\n"))))

(ert-deftest ai-chat-diff-test-join-and-yank ()
  "U4, U7: joining a unit with the next line, yanking lines into it."
  (ai-chat-test-review "a\nb\nc\n" "a\nB\nc\n"
    (ai-chat-test-goto "B") (end-of-line)
    (ai-chat-diff-test-steps (delete-char 1))
    (should (equal (ai-chat-test-text) "a\nBc\n"))
    (should (equal (ai-chat-test-states) '(take))))
  (ai-chat-test-review "a\nb\nc\n" "a\nB\nc\n"
    (ai-chat-test-goto "B") (end-of-line)
    (ai-chat-diff-test-steps (ai-chat-test-type "1\n2\n3"))
    (should (equal (ai-chat-test-states) '(take)))))

;;;; E. Undo (SPEC 3.2, U8)

(ert-deftest ai-chat-diff-test-undo-redo-of-decisions ()
  "U8, 3.2: undo and redo bring back the state and the text of a decision."
  (ai-chat-test-review "a\nb\nc\n" "A\nb\nC\n"
    (buffer-enable-undo)
    (ai-chat-test-goto-unit 0)
    (ai-chat-diff-test-steps (ai-chat-diff-keep '(4)) (undo-boundary))
    (should (equal (ai-chat-test-text) "a\nb\nC\n"))
    (ai-chat-diff-test-steps (ai-chat-test-undo))
    (should (equal (ai-chat-test-states) '(undecided undecided)))
    (should (equal (ai-chat-test-text) "A\nb\nC\n"))
    (ai-chat-diff-test-steps (ai-chat-test-redo))
    (should (equal (ai-chat-test-states) '(keep undecided)))
    (should (equal (ai-chat-test-text) "a\nb\nC\n"))))

(ert-deftest ai-chat-diff-test-undo-typing-in-order ()
  "U8: undo undoes typing and decisions in the order they were made."
  (ai-chat-test-review "a\nb\nc\nd\n" "A\nb\nC\nd\n"
    (buffer-enable-undo)
    (ai-chat-test-goto-unit 0)
    (ai-chat-diff-test-steps (ai-chat-diff-accept '(4)) (undo-boundary))
    (ai-chat-test-goto "b") (end-of-line)
    (ai-chat-diff-test-steps (ai-chat-test-type "?") (undo-boundary))
    (ai-chat-test-goto "C") (end-of-line)
    (ai-chat-diff-test-steps (ai-chat-test-type "!") (undo-boundary))
    (should (equal (ai-chat-test-states) '(take take)))
    (ai-chat-diff-test-steps (ai-chat-test-undo))
    (should (equal (ai-chat-test-states) '(take undecided)))
    (should (equal (ai-chat-test-text) "A\nb?\nC\nd\n"))
    (ai-chat-diff-test-steps (ai-chat-test-undo t))
    (should (equal (ai-chat-test-text) "A\nb\nC\nd\n"))
    (ai-chat-diff-test-steps (ai-chat-test-undo t))
    (should (equal (ai-chat-test-states) '(undecided undecided)))))

(ert-deftest ai-chat-diff-test-undo-stops-at-the-review ()
  "U8: undo never reaches before the review."
  (ai-chat-test-with-file "a\nb\n"
    (with-current-buffer (find-file-noselect file)
      (insert "pre") (set-buffer-modified-p nil) (undo-boundary) (erase-buffer) (insert "a\nb\n")
      (set-buffer-modified-p nil) (undo-boundary))
    (ai-chat-test-start-review file "a\nB\n")
    (with-current-buffer (find-buffer-visiting file)
      (ai-chat-test-check)
      (ai-chat-test-goto "a") (end-of-line) (insert "!") (undo-boundary)
      (ai-chat-diff-test-steps (ai-chat-test-undo))
      (should (equal (ai-chat-test-text) "a\nB\n"))
      (should-error (progn (ai-chat-test-undo t) (ai-chat-test-undo t)) :type 'user-error)
      (ai-chat-test-check)
      (should (equal (ai-chat-test-text) "a\nB\n")))))

(ert-deftest ai-chat-diff-test-undo-every-step ()
  "U8, V1-V3: after each of many undo steps the display is consistent."
  (ai-chat-test-review "a\nb\nc\nd\n" "A\nB\nc\nD\n"
    (buffer-enable-undo)
    (ai-chat-test-goto-unit 0) (ai-chat-diff-accept '(4)) (undo-boundary)
    (ai-chat-test-goto-unit 1) (ai-chat-diff-keep '(4)) (undo-boundary)
    (ai-chat-test-goto-unit 2) (end-of-line) (insert "x") (undo-boundary)
    (ai-chat-test-goto "A") (ai-chat-diff-undecide) (undo-boundary)
    (dotimes (_ 6)
      (ignore-errors (ai-chat-test-undo))
      (ai-chat-test-check))
    (dotimes (_ 6)
      (ignore-errors (ai-chat-test-redo))
      (ai-chat-test-check))))

;;;; F. Finishing (SPEC 3.3, U9, U10, 5.3, T2)

(ert-deftest ai-chat-diff-test-finish-without-deciding-is-a-rejection ()
  "U9: finishing with nothing decided leaves R = O: a rejection."
  (ai-chat-test-review "a\nb\n" "a\nB\n"
    (ai-chat-diff-test-steps (ai-chat-diff-finish))
    (should (eq ai-chat-test-outcome 'rejected))
    (should (equal (ai-chat-test-text) "a\nb\n"))
    (should-not (buffer-modified-p))))

(ert-deftest ai-chat-diff-test-keep-everything-is-a-rejection ()
  "U9: keeping every unit and finishing is a rejection."
  (ai-chat-test-review "a\nb\n" "a\nB\n"
    (ai-chat-test-decide-all #'ai-chat-diff-keep)
    (ai-chat-diff-finish)
    (should (eq ai-chat-test-outcome 'rejected))))

(ert-deftest ai-chat-diff-test-quit ()
  "U10: reject all ends with the original, rejected, nothing left."
  (ai-chat-test-review "a\nb\n" "a\nB\nc\n"
    (ai-chat-test-decide-all #'ai-chat-diff-accept)
    (ai-chat-diff-test-steps (ai-chat-diff-quit))
    (should (eq ai-chat-test-outcome 'rejected))
    (should (equal (ai-chat-test-text) "a\nb\n"))))

(ert-deftest ai-chat-diff-test-typed-text-counts-in-the-result ()
  "SPEC 3.3: taken and typed text counts as it stands."
  (ai-chat-test-review "a\nb\nc\n" "a\nB\nC\n"
    (ai-chat-test-goto "B") (end-of-line) (ai-chat-test-type "!")
    (ai-chat-diff-test-steps (ai-chat-test-finish))
    (should (equal ai-chat-test-outcome '(accepted . "a\nB!\nc\n")))))

(ert-deftest ai-chat-diff-test-final-newline-combinations ()
  "SPEC 2.2, T shapes: every final-newline class, the last line taken or kept."
  (dolist (old '("a\nb\n" "a\nb"))
    (dolist (new '("a\nB\n" "a\nB" "a\nb\n" "a\nb"))
      (dolist (decision '(take keep))
        (unless (equal old new)
          (ert-info ((format "%S -> %S, %s" old new decision))
            (ai-chat-test-review old new
              (ai-chat-diff-test-steps
                (ai-chat-test-decide-all (if (eq decision 'take) #'ai-chat-diff-accept #'ai-chat-diff-keep)))
              (should (equal (ai-chat-test-text) (if (eq decision 'take) new old)))
              (ai-chat-diff-test-steps (ai-chat-diff-finish))
              (should (equal (ai-chat-test-text) old)))))))))

(ert-deftest ai-chat-diff-test-after-the-review ()
  "SPEC 5.3: after a review the buffer is the original (each), no marks, saving works."
  (ai-chat-test-review "a\nb\n" "a\nB\n"
    (ai-chat-diff-accept)
    (ai-chat-diff-finish)
    (ai-chat-test-check)
    (should-not ai-chat-diff-mode)
    (should-not (buffer-modified-p))
    (insert "x")
    (save-buffer)
    (should (equal (ai-chat-test-disk file) (ai-chat-test-text)))
    (should-not (buffer-modified-p))))

(ert-deftest ai-chat-diff-test-result-style-keeps-the-result ()
  "SPEC 5.3: with the `result' style the buffer shows R, unmodified when it equals disk."
  (ai-chat-test-review-result "a\nb\n" "a\nB\n"
    (ai-chat-diff-accept)
    (ai-chat-diff-finish)
    (ai-chat-test-check)
    (should (equal (ai-chat-test-text) "a\nB\n"))
    (should (buffer-modified-p))))

(ert-deftest ai-chat-diff-test-save-each-writes-nothing ()
  "T2, K2: in the `each' style saving writes nothing and says so; many-buffer commands go on."
  (ai-chat-test-review "a\nb\n" "a\nB\n"
    (let (shown)
      (cl-letf (((symbol-function 'message) (lambda (fmt &rest args) (setq shown (apply #'format fmt args)))))
        (save-buffer)
        (should (string-match-p "not saved" shown))
        (save-some-buffers t)
        (basic-save-buffer))
      (should (equal (ai-chat-test-disk file) "a\nb\n"))
      (ai-chat-test-check))))

(ert-deftest ai-chat-diff-test-save-batch-writes-the-buffer ()
  "T2, T3: in the `result' style saving writes the text of the buffer and the review goes on."
  (ai-chat-test-review-result "a\nb\nc\n" "A\nb\nC\n"
    (ai-chat-test-goto-unit 0) (ai-chat-diff-test-steps (ai-chat-diff-keep '(4)))
    (ai-chat-diff-test-steps (save-buffer))
    (should (equal (ai-chat-test-disk file) "a\nb\nC\n"))
    (should-not (buffer-modified-p))
    (should ai-chat-diff--state)
    (should (equal (ai-chat-test-states) '(keep undecided)))
    (ai-chat-test-goto-unit 1) (ai-chat-diff-test-steps (ai-chat-diff-keep '(4)))
    (should (buffer-modified-p)) ; text now differs from disk
    (should (equal (ai-chat-test-text) "a\nb\nc\n"))))

(ert-deftest ai-chat-diff-test-kill-rejects ()
  "U11: killing a buffer under review in the `each' style rejects."
  (ai-chat-test-review "a\nb\n" "a\nB\n"
    (let ((buffer (current-buffer)))
      (set-buffer-modified-p nil)
      (kill-buffer buffer)
      (should (eq ai-chat-test-outcome 'rejected))
      (should (equal (ai-chat-test-disk file) "a\nb\n")))))

(ert-deftest ai-chat-diff-test-commands-outside-a-review ()
  "Commands outside a review say so."
  (ai-chat-test-with-file "a\n"
    (with-current-buffer (find-file-noselect file)
      (should-error (ai-chat-diff-accept) :type 'user-error)
      (should-error (ai-chat-diff-finish) :type 'user-error))))

;;;; Lines that look like diff headers, many units, narrowing

(ert-deftest ai-chat-diff-test-lines-starting-with-double-signs ()
  "SPEC 2.2: lines starting with \"-- \", \"++ \", \"--- \" or \"+++ \" are
removed or added lines, not the headers of the diff."
  (should (equal (ai-chat-diff-lines "-- a\nb\n" "b\n") '((removed . "-- a\n") (same . "b\n"))))
  (should (equal (ai-chat-diff-lines "b\n" "-- a\nb\n") '((added . "-- a\n") (same . "b\n"))))
  (should (equal (ai-chat-diff-lines "++ a\nb\n" "b\n") '((removed . "++ a\n") (same . "b\n"))))
  (should (equal (ai-chat-diff-lines "b\n" "++ a\nb\n") '((added . "++ a\n") (same . "b\n"))))
  (should (equal (ai-chat-diff-lines "--- a\nb\n" "b\n") '((removed . "--- a\n") (same . "b\n"))))
  (should (equal (ai-chat-diff-lines "+++ a\nb\n" "b\n") '((removed . "+++ a\n") (same . "b\n"))))
  (should (equal (ai-chat-diff-lines "b\n" "+++ a\nb\n") '((added . "+++ a\n") (same . "b\n"))))
  (should (equal (ai-chat-diff-lines "-- a\n++ b\n" "-- A\n++ B\n")
                 '((removed . "-- a\n") (removed . "++ b\n") (added . "-- A\n") (added . "++ B\n"))))
  (dolist (line '("-- a" "++ a" "--- a" "+++ a"))
    (let ((old (concat line "\nb\n")))
      (should (equal (ai-chat-diff-test-round-trip old "b\n") "b\n"))
      (should (equal (ai-chat-diff-test-round-trip "b\n" old) old)))))

(ert-deftest ai-chat-diff-test-parse-unified-first-lines-are-text ()
  "SPEC 2.2: `ai-chat-diff--parse-unified' skips only the file names above the
first hunk; a removed \"-- x\" and an added \"++ x\" right after `@@' are lines."
  (with-temp-buffer
    (insert "--- old\n+++ new\n@@ -1,2 +1,2 @@\n--- x\n+++ y\n z\n")
    (should (equal (ai-chat-diff--parse-unified)
                   '((removed . "-- x\n") (added . "++ y\n") (same . "z\n"))))))

(ert-deftest ai-chat-diff-test-review-of-sql-comments ()
  "SPEC 2.2, 3.2, U9: a review of a file with \"-- comment\" lines: take some, keep
some, finish; the result has the taken changes and the kept originals."
  (let ((old "-- header\nselect 1;\n-- note\nselect 2;\n-- tail\n")
        (new "select 1;\n-- note!\nselect 3;\n-- tail\n-- more\n"))
    (ai-chat-test-review old new
      (should (equal (ai-chat-test-text) new))
      (ai-chat-diff-test-steps
        (ai-chat-test-goto-unit 0)
        (ai-chat-diff-accept))            ; the header goes
      (should (equal (ai-chat-test-state (ai-chat-test-unit 0)) 'take))
      (ai-chat-diff-test-steps
        (ai-chat-test-goto "-- note!")
        (ai-chat-diff-keep))              ; the second hunk stays as it was
      (ai-chat-diff-test-steps
        (ai-chat-test-goto "-- more")
        (ai-chat-diff-accept))
      (should (equal (ai-chat-test-text)
                     "select 1;\n-- note\nselect 2;\n-- tail\n-- more\n"))
      (should (equal (ai-chat-test-finish)
                     '(accepted . "select 1;\n-- note\nselect 2;\n-- tail\n-- more\n"))))
    (should (equal (ai-chat-diff-test-round-trip old new) new))
    (should (equal (ai-chat-diff-test-round-trip old old) 'rejected))))

(defun ai-chat-diff-test--numbered (prefix count)
  "COUNT lines PREFIX1 ... PREFIXCOUNT, each with a newline."
  (mapconcat (lambda (n) (format "%s%d\n" prefix n)) (number-sequence 1 count) ""))

(ert-deftest ai-chat-diff-test-deciding-a-big-hunk-keeps-t3 ()
  "T3, U1, U8: deciding a hunk of 50 changed lines in one command leaves
`buffer-modified-p' exactly (text differs from disk), and undo restores the
states in one step."
  (let ((old (concat "top\n" (ai-chat-diff-test--numbered "old" 50) "bottom\n"))
        (new (concat "top\n" (ai-chat-diff-test--numbered "new" 50) "bottom\n")))
    (ai-chat-test-review old new
      (buffer-enable-undo)
      (should (>= (length (ai-chat-test-units)) 50))
      (should (buffer-modified-p))
      ;; Keep: the text is the file again, so the buffer is not modified.
      (ai-chat-test-goto-unit 0)
      (ai-chat-diff-test-steps (ai-chat-diff-keep) (undo-boundary))
      (should (equal (ai-chat-test-text) old))
      (should-not (buffer-modified-p))
      (should (seq-every-p (lambda (s) (eq s 'keep)) (ai-chat-test-states)))
      ;; Undo: one step brings back the 50 undecided units and the proposal.
      (ai-chat-diff-test-steps (ai-chat-test-undo))
      (should (seq-every-p (lambda (s) (eq s 'undecided)) (ai-chat-test-states)))
      (should (equal (ai-chat-test-text) new))
      (should (buffer-modified-p))
      ;; Accept: the text is the proposal, still different from the disk.
      (ai-chat-test-goto-unit 0)
      (ai-chat-diff-test-steps (ai-chat-diff-accept) (undo-boundary))
      (should (seq-every-p (lambda (s) (eq s 'take)) (ai-chat-test-states)))
      (should (equal (ai-chat-test-text) new))
      (should (buffer-modified-p))
      (ai-chat-diff-test-steps (ai-chat-test-undo))
      (should (seq-every-p (lambda (s) (eq s 'undecided)) (ai-chat-test-states)))
      (should (buffer-modified-p))
      ;; Redo of the keep brings the original back, unmodified.
      (ai-chat-test-goto-unit 0)
      (ai-chat-diff-test-steps (ai-chat-diff-keep) (undo-boundary))
      (should-not (buffer-modified-p)))))

(defun ai-chat-diff-test--narrowed-typing (from to)
  "In a review of a..e narrowed to the text from the line FROM to the line TO,
type at its start and undo, as the command loop does; then check everything."
  (ai-chat-test-review "a\nb\nc\nd\ne\n" "A\nb\nc\nd\nE\n"
    (buffer-enable-undo)
    (let* ((beg (progn (goto-char (point-min)) (search-forward from) (match-beginning 0)))
          (end (progn (goto-char beg) (search-forward to) (point))))
      (narrow-to-region beg end))
    (goto-char (point-min))
    (undo-boundary)
    (ai-chat-test-type "x")
    (ai-chat-diff--normalize)
    (undo-boundary)
    (ai-chat-test-undo)
    (ai-chat-diff--normalize)
    (widen)
    (ai-chat-test-check)
    (should (equal (ai-chat-test-text) "A\nb\nc\nd\nE\n"))
    (should (equal (ai-chat-test-states) '(undecided undecided)))
    (ai-chat-test-finish)))

(ert-deftest ai-chat-diff-test-narrowed-typing-and-undo-between-units ()
  "SPEC \"Settled details\": a review in a narrowed buffer: typing and undo in the
narrowing between the units, in the middle, give no error from the
post-command normalize; the units stay consistent."
  (ai-chat-diff-test--narrowed-typing "c\n" "c\n"))

(ert-deftest ai-chat-diff-test-narrowed-typing-and-undo-right-after-a-unit ()
  "SPEC \"Settled details\": the narrowing starts where a unit ends, and the user
types at its start."
  (ai-chat-diff-test--narrowed-typing "b\n" "d\n"))

(ert-deftest ai-chat-diff-test-narrowed-typing-and-undo-around-the-first-unit ()
  "SPEC \"Settled details\": the first unit is inside the narrowing."
  (ai-chat-diff-test--narrowed-typing "A\n" "b\n"))

(ert-deftest ai-chat-diff-test-narrowed-typing-and-undo-around-the-last-unit ()
  "SPEC \"Settled details\": the last unit is inside the narrowing."
  (ai-chat-diff-test--narrowed-typing "d\n" "E\n"))

(ert-deftest ai-chat-diff-test-goto-next-change-shows-a-review-to-finish ()
  "With every unit decided, going to the next change shows the review that
waits to be finished and says how to finish it (SPEC U15)."
  (ai-chat-test-with-file "a\nb\n"
    (should (ai-chat-test-start-review file "A\nb\n"))
    (let ((review (find-buffer-visiting file)) shown)
      (with-current-buffer review
        (ai-chat-test-decide-all #'ai-chat-diff-accept))
      (with-temp-buffer
        (set-window-buffer (selected-window) (current-buffer))
        (cl-letf (((symbol-function 'message)
                   (lambda (fmt &rest args) (setq shown (apply #'format fmt args)))))
          (ai-chat-diff-goto-next-change)))
      (should (eq (window-buffer (selected-window)) review))
      (should (string-match-p "Every change here is decided" shown))
      (with-current-buffer review
        (ai-chat-test-finish)))))

(ert-deftest ai-chat-diff-test-goto-next-change-with-nothing-to-review ()
  "With no review at all, going to the next change says so and moves nothing."
  (with-temp-buffer
    (insert "x\ny\n")
    (goto-char 3)
    (set-window-buffer (selected-window) (current-buffer))
    (let (shown)
      (cl-letf (((symbol-function 'message)
                 (lambda (fmt &rest args) (setq shown (apply #'format fmt args)))))
        (ai-chat-diff-goto-next-change))
      (should (equal shown "No changes wait for review"))
      (should (eq (window-buffer (selected-window)) (current-buffer)))
      (should (= (point) 3)))))

(provide 'ai-chat-diff-test)
;;; ai-chat-diff-test.el ends here
