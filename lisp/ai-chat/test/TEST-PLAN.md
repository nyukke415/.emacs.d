# ai-chat test plan

What the tests cover, by viewpoint, with the boundary values each one
tries, then the situations and the random combinations.

| File | What it tests |
| --- | --- |
| `ai-chat-test-helpers.el` | files, layouts, the user and the agent played from outside, and `ai-chat-test-check`, the one checker of V1-V5, T1, T3 run after every step |
| `ai-chat-diff-test.el` | A-F: comparing, units (2.2), showing, deciding (3.2), editing U3-U7, undo U8, finishing U9/U10, saving T2 |
| `ai-chat-event-test.el` | part 1: every reachable cell of SPEC 5.1 (E1-E8) and 5.2 (U9-U19), `batch` and `each` |
| `ai-chat-update-test.el` | part 2: P x S (U, M, D, with and without typing) for E2 in Reviewing (3.4), and the consequences listed there |
| `ai-chat-shape-test.el` | part 3: T shapes x (E2, U1, U9, U10), the final-newline classes, units at the end of the file |
| `ai-chat-layout-test.el` | part 4: layouts L x events, W1-W3 |
| `ai-chat-agent-test.el` | part 5: agents G x (`batch`, `each`), notes through the post hook (3.5), E9, files made or deleted (5.4) |
| `ai-chat-command-test.el` | SPEC 5.5: new conversation, resume, add files, send compilation |
| `ai-chat-random-test.el` | part 6: model-based random walks (`engine`, `batch`; the engine walk narrows the buffer), properties of `ai-chat-diff-lines`, `-merge`, `-unified` and the patch round trips over lines that look like diff syntax, narrowed decisions, the quoting helpers (`--fenced`, `--code-block`, `--mention`) |
| `ai-chat-grid-test.el` | part 7: file state x agent action x user ending, one test each (`ai-chat-grid-test-ACTION-STATE-ENDING`) |
| `ai-chat-interactive-test.el` | part 8: every command that reads input, through `call-interactively` with RET, a choice and C-g |
| `ai-chat-multi-agent-test.el` | part 9: a Claude chat and a Copilot chat in one project, notes go to their own agent |
| `ai-chat-review-list-test.el` | part 10 (below): ending reviews, the review list, quoting changes, the notice of a finished turn; written first, by feature |
| `ai-chat-review-list-plan-test.el` | part 10: the cases the plan below adds to that file (`ai-chat-rlp-test-...`) |
| `ai-chat-hook-test.el` | G-J: the agents' hooks, shell writes, bin/ai-chat-hook |
| `ai-chat-test.el` | K: the chat; `ai-chat--review-window` and the window function alone; the context mode leaves no global hook behind |
| `ai-chat-situation-test.el` | M: what else happens during a review (revert, mode change, write-file, auto-revert, ...) |

Run them all with
`emacs -Q --batch -f package-initialize -L . -L test -l test/run-tests.el`;
set `AI_CHAT_RANDOM_RUNS` (300 by default) for more random runs.

## Design (from `../SPEC.md`)

Tests are derived from the specification, not invented case by case.
Every test names the SPEC items it checks (E2, U5, V3, ...), so an item
without a test is visible.

### Axes

Each axis is split into classes that do not overlap and together cover
every case.

| Axis | Classes |
| --- | --- |
| S. State of F (SPEC 2) | Idle with B none / clean / unsaved; Reviewing U, M, D, each ±H; Pending with B none / clean / unsaved; Waiting (each); F missing (new file); F deleted |
| E. Event (SPEC 5) | agent: E1–E8; user: U1–U19 |
| P. Where a further agent change falls (3.4), against the review | ≥ 3 lines from any changed line; right above a hunk; right below; on an undecided line; on a taken line; on a kept line; on a hand-edited line; insertion at the same place as an added line; the whole file; back to the baseline; back to part of it |
| T. Shape of the text | empty; one line with / without newline; final newline added / removed / kept / missing on both; CJK and emoji; tabs; lines that look like diff (`-`, `+`, `@@`, `---`, `\`); repeated equal lines (ambiguous diff); blank lines; CRLF; a 20,000-character line; 5,000 lines; multi-line syntax (`"""` in Python) |
| L. Window layout | only the chat; chat + work window showing F; chat + work window showing another buffer; F in the selected window; F in two windows; F in no window; F on another frame |
| G. Agent and tool (SPEC 6) | Claude Edit / Edit replace_all / Write / Write new / MultiEdit; Copilot apply_patch Update / Add / edit / create |
| X. State of F before one agent call (grid) | not visited; visited, unmodified; visited and shown in a window; pending (the review was killed); under review with a unit taken and a unit kept (for a file the agent makes: missing, with or without a buffer visiting it) |
| Y. The agent's call (grid) | Claude Edit; Claude Write of the whole file; Claude Write of a new file; Copilot apply_patch Update, Add, Delete, Move; a patch of two files; an empty file made; an empty file deleted; a call that leaves F as it is |
| Z. How the user ends (grid) | take all + finish; keep all + finish; mixed + finish; reject (C-c C-k); kill the buffer, then the next edit shows the change again; revert the buffer |
| I. Answer at a prompt | RET (an empty answer), a valid choice, C-g (`quit`); for `yes-or-no-p`: yes, no, C-g |
| A. Agents with a chat in the project | Claude only; Copilot only; both, each with a change partly kept; a chat of another project; the same file one after the other |
| N. Narrowing | widened; narrowed to a random range of lines (a unit wholly, partly or not at all in it), with point at the start and at the end of it |
| Q. Lines of a random text (T, extended) | plain; CJK, emoji; empty, blank, tab, CR inside, 300 characters; lines that look like diff syntax *after a one-character prefix* (`-- x`, `++ x`, `--- x`, `+++ x`, `@@ -1 +1 @@`, `\ No newline at end of file`, ` leading space`); lines of a patch (`*** End Patch`); backtick runs, alone and indented, for the quoting helpers |

Outcomes checked after **every** step, whatever the test: V1–V7,
T1–T4, K1–K3, W1–W4, A1–A3 (SPEC 4), and the notes (3.5).  A test
states only the step it is about; the invariants come from one checker.

### How the axes are combined

| Part | Combination | Why this size |
| --- | --- | --- |
| 1. State × event | every cell of SPEC 5.1 and 5.2 that is reachable, once each, with a plain text | each cell is a defined behavior |
| 2. Updates | P × S (U, M, D, ±H) for E2 in Reviewing, every pair | 3.4 is where decisions meet new edits |
| 3. Text shapes | T × (E2, U1, U9, U10), every pair; the newline classes × take / keep for the last line | boundaries of 3.1–3.3 |
| 4. Layout | L × (E2 first edit, E2 update, U2 across files, U11, U12, U15), every pair | W1–W4 |
| 5. Agents | G × (allow, partial, deny) for `each`; G × (E2 first, E2 update, U9 with R ≠ A) for `batch` | SPEC 6 |
| 6. Random | per part 1–5: a random walk over its events, checked against a model (below) | combinations the tables do not reach |
| 7. Grid | X x Y x Z, every combination SPEC allows, one test each; the expectations come from a small model (O, P, the units, the result of each ending, when the file is gone and the buffer killed, the notes due), and each test checks the disk, the buffer, no review left, no call in flight, nothing pending (unless killed), the notes |
| 8. Interactive forms | every command of the three files that reads input x I; checked: the value, the chat started or not, what was sent |
| 9. Several agents | A x (post hook, next prompt) in both orders; each note once, to its own agent |
| 10. Real agents | GUI Emacs with Claude and Copilot, scenarios of part 1, screenshots of each step | the agents' real hook input and the real display |
| 11. Review list | per feature, its axes below, every class at least once, boundaries alone | features added with the list: ending reviews, hidden reviews, counts, empty files, two agents, the list, quoting changes, turn notices |

### The model for random tests

The model is written apart from the code and kept small: for each
changed line its kind, state and text; for F its state (SPEC 2),
baseline, A and D; the hook answers due; the notes due.  After each
random step the test compares R, D, the answers and the notes with the
model, and runs the invariant checker.  A failure prints the seed and
the steps so far.  Steps are drawn from the events of the part, with
the classes of its axes as arguments.

Why parts 7-9, and the extended Q, N: reviewers kept finding bugs the tests
did not reach, each showing a gap, and each gap is now an axis.

| Bug that got through | Gap | Closed by |
| --- | --- | --- |
| a removed line `-- a` was dropped (`--- a` looked like a header) | no random line looked like diff syntax after a prefix | Q; `ai-chat-random-test-diff-lines-rebuild-both-texts`, `-merge-identities`, `-patch-and-unified-round-trips` |
| a file deleted with its buffer open could never be finished | no table of file states x agent actions | part 7 |
| RET at the prompt of `ai-chat-review-style` set nil | interactive forms never run with minibuffer semantics | part 8 |
| notes of a partial review went to the wrong agent | one agent at a time | part 9 |
| typing broke in a review in a narrowed buffer | the random walk never narrowed | N (engine walk, `-narrowed-decisions-reach-units-outside`) |
| a fence in quoted text could end the block early | quoting tested with fixed texts | Q; `-fenced-is-one-block-holding-the-text`, `-code-block-of-a-region`, `-mention-is-read-back-by-agent-shell` |

### Status

Parts 1-9 are written (part 10, real agents, is by hand).  Every test
names its SPEC items in its docstring.  The random tests use their own
generator, so a seed replays the same walk; a failure prints the seed,
the texts and the steps.  `AI_CHAT_RANDOM_RUNS` (300 by default) sets
how many walks each random test makes.

SPEC items with no test: V6 (the left fringe holds only the marks:
that part is in the Emacs configuration, not in the package), anything
about real fringes or redisplay (there are none in `--batch`), W1-W3 on
a second frame (`make-frame` does not work in `--batch`; those tests
skip).

Where the checker needs the display: it reads overlays and strings (the
unit overlay, its `before-string`, the anchor part over the newline
above it, the "+" part overlays, the refine parts), so it has to follow
changes of how the engine draws.

Added after the last fixes: lines starting with "-- ", "++ ", "--- ",
"+++ " are text, not diff headers, and a SQL-like review (diff-test); a
file deleted while its buffer is open, and an empty file made or deleted
not reviewed (agent-test, 5.4); the waiting message and its key (hook-test);
the order of U15 (event-test); `ai-chat--fenced`, the omitted-lines
format, `--mention` and a failing `--restart` (command-test); deciding a
hunk of 50 units keeps T3 and undoes in one step, and a narrowed buffer
(diff-test).

Added for the gaps above:

- The line pool of the random tests holds lines that look like diff syntax
  after a prefix, whitespace, a CR inside a line, a 300-character line,
  CJK and emoji.  A text with CR and no LF is decoded by Emacs as Mac line
  endings (SPEC 7), so the engine walk turns its CRs into newlines.
- The engine walk narrows the buffer (to a range of lines of the text) or
  widens it, between the decisions, typing, undo and redo; undo and redo
  widen first, as Emacs refuses to undo outside the narrowing.  Decisions
  and typing only go to items whose start is in the narrowing.
- The grid (part 7) leaves out combinations SPEC makes impossible; each is
  named in its Commentary.
- The interactive tests answer at the level of `read-from-minibuffer`,
  `read-string`, `yes-or-no-p` and `y-or-n-p`; `should-error` does not catch
  `quit`, so C-g is caught by a `condition-case`.

Known failures at the time of writing, each a bug of the code (SPEC says the
code is wrong), the test left as it is: `ai-chat-random-test-engine` and
`-narrowed-decisions-reach-units-outside` (a decision reads text outside the
narrowing), `-fenced-is-one-block-holding-the-text` and `-code-block-of-a-region`
(a line of up to three spaces and backticks ends the block), the `revert`
tests of the grid for Delete and Move (reverting the buffer of a deleted file),
the `unchanged-reviewing` tests of the grid (a rewrite with the same text makes
the first finish say "changed on disk"), `ai-chat-interactive-test-ask` (RET
sends an empty question).

### Bugs the old tests found and fixed

- Undo after a decision restored deleted lines as plain text.
- A file without a final newline: rejecting everything still added one.
- Revert and a major mode change during a review left the agent waiting.
- A redirection into a quoted file made the command check loop for ever.

## Part 11: review list and related features

(Part 10, "Real agents", is by hand; this part is the unit tests of the
features that came with the review list.)  Tests are
in `ai-chat-review-list-test.el` (`ai-chat-rl-test-...`, written first)
and `ai-chat-review-list-plan-test.el` (`ai-chat-rlp-test-...`, what
this plan found missing).  Every test names its plan ID (RLn) and SPEC
item in its docstring or a comment; "existing" below means the test of
the first file.  Agents are played from outside with the helpers of
`ai-chat-agent-test`; no agent is started.

### 11.1 `ai-chat-diff.el`: ending, hidden, counts (SPEC 3.2, 5.5, U9, U10, W2)

| Axis | Classes (MECE) |
| --- | --- |
| HOW | `finish`; `take`; `keep`; anything else |
| BUF | omitted (current buffer); another review buffer, called from elsewhere |
| DEC | nothing decided; some decided, some not; all decided kept (result = original); all decided taken |
| END | can end; `:can-end` gives a reason |
| HID | `:hidden` nil (shown, hint said); `:hidden` t (no window, nothing said) |
| CNT | hunks: one unit; several units in one hunk; 1 hunk; many hunks (50); none undecided |

Boundaries: a result equal to the original counts as reject (U10) for
`finish` with nothing decided and for `take` after everything was kept;
a hunk of two units is undecided while one unit is; 50 hunks.
Combinations: HOW x DEC (the four DEC classes only where HOW can tell
them apart: finish and take), BUF and END once each with `take`, HID x
{window, message}, CNT alone (the counts do not depend on the rest).

| ID | Checks | SPEC | Test |
| --- | --- | --- | --- |
| RL1 | finish / take / keep with one hunk taken, one undecided: result, state gone, buffer shows the result | U9, U10 | existing `diff-end-ways` |
| RL2 | result equal to the original (finish with nothing decided; take after all kept) is the reject outcome | U9, U10 | `rlp-test-end-equal-to-original-is-rejected` |
| RL3 | BUFFER ends that buffer's review, not the current one | 5.5 | existing `diff-end-of-another-buffer` |
| RL4 | `:can-end` reason is the user error for all three ways, review goes on, then ends | U19 | existing `diff-end-refused-with-a-reason` |
| RL5 | unknown way is an error and leaves the review | 5.5 | existing `diff-end-rejects-an-unknown-way` |
| RL6 | `ai-chat-diff-finish` / `-quit` are `finish` / `keep` | U9, U10 | existing `finish-and-quit-delegate-to-end` |
| RL7 | `:hidden t`: returns the buffer, is a review, no window shows it, no message | W2 | `rlp-test-hidden-review-is-not-shown-or-said` |
| RL8 | `:hidden nil` (contrast): a window shows it and the hint is said | W2 | `rlp-test-review-not-hidden-is-shown-and-said` |
| RL9 | counts follow the decisions: (2 . 2), (1 . 2), (0 . 2) | 5.5 | existing `hunk-counts` |
| RL10 | hunk of several units: undecided while one unit is | 5.5 | existing `hunk-counts-of-a-hunk-with-several-units` |
| RL11 | counts of another buffer; error outside a review | 5.5 | existing `hunk-counts-of-another-buffer` |
| RL12 | boundary: 50 hunks, decide 20 | 5.5 | `rlp-test-hunk-counts-of-fifty-hunks` |
| RL13 | title: given, default, none outside a review | 5.5 | existing `title` |
| RL14 | goto-first-change: undecided exists / none, moves from the end, other buffer | U15, 5.5 | existing `goto-first-change`, `-in-another-buffer` |

### 11.2 `ai-chat-hook.el`: open, titles, empty files, two agents (SPEC 5.4, 5.5)

| Axis | Classes |
| --- | --- |
| OPEN | file shown (review exists); file waiting (batch, no buffer); file unknown (no batch); waiting but its buffer has unsaved text |
| EMP | made empty (new, now there); deleted empty (was there, now gone); made then removed in one call; non-empty file truncated to empty; ordinary change |
| MSG | default text; own text; nil |
| STATE | change waiting with no buffer; review shown |
| ORDER | Claude first then Copilot; Copilot first then Claude |
| STYLE | `batch`; `each` |

Boundaries: unknown file (0 hunks, no title), an empty file that is not
empty before (reviewed, not a notice), a file that is as it began (no
notice).  Combinations: STATE x ORDER in full (4 cells, the two cells
with Claude first existed); EMP x MSG as pairs (each EMP class once with
the default text; the two empty-file classes with both other texts);
STYLE `each` once (the second agent is refused while the first's review
is open).

| ID | Checks | SPEC | Test |
| --- | --- | --- | --- |
| RL15 | open-review of a shown review returns its buffer | 5.5 | existing `open-review-returns-the-shown-review` |
| RL16 | open-review of a waiting file starts the review, no window, no `present`, same buffer when asked again, counts and title | 5.5 | existing `open-review-starts-a-waiting-review-quietly` |
| RL17 | the same says nothing (no hint, no waiting message) | W2 | `rlp-test-open-review-says-nothing` |
| RL18 | unknown file: nil, no buffer made | 5.5 | existing `open-review-of-an-unknown-file` |
| RL19 | waiting but unsaved text in its buffer: nil, the change still waits | 5.5, 4.2 | `rlp-test-open-review-cannot-show-while-the-buffer-is-unsaved` |
| RL20 | waiting-title of two agents' files, nil for unknown | 5.5 | existing `waiting-title-and-hunks` |
| RL21 | waiting-hunks counts hunks, not units; 0 for an unknown file | 5.5 | existing `waiting-hunks-count-hunks-not-units`, `waiting-hunks-of-an-unknown-file` |
| RL22 | empty file made / deleted: notice with default text, no batch | 5.4 | existing `empty-file-notices` |
| RL23 | own text, nil (per kind and both) | 5.4 | existing `empty-file-notices-can-be-changed-or-left-out` |
| RL24 | ordinary change: no notice, a review | 5.4 | existing `no-empty-file-notice-for-an-ordinary-change` |
| RL25 | non-empty file truncated to empty is reviewed, no notice | 5.4 | `rlp-test-truncating-a-file-to-empty-is-reviewed` |
| RL26 | file made and removed within one call: no notice, no batch | 5.4 | `rlp-test-file-made-and-removed-again-says-nothing` |
| RL27 | two agents, Claude first: waiting and shown; title, note | 5.4 | existing `second-agent-does-not-take-over-a-review`, `second-agent-during-a-shown-review` |
| RL28 | two agents, Copilot first: waiting and shown; title, note only to Copilot | 5.4 | `rlp-test-second-agent-after-copilot` |
| RL29 | `each`: the second agent's edit of a file under the first's review is refused with the reviewing reason, review untouched | 5.4, E1 | `rlp-test-each-style-second-agent-is-refused` |

### 11.3 `ai-chat-review-list.el` (SPEC 5.5)

| Axis | Classes |
| --- | --- |
| KIND | edited; new (agent made it); deleted (agent removed it) |
| REV | under review, some decided; under review, nothing decided; only waiting (no buffer); waiting that cannot be shown |
| CMD | RET; c; a; k; C; A; K; g; no file on the line |
| ASK | none (line commands); declined; accepted |
| END | can end; agent's call in flight; file changed on disk |
| LIST | no buffer; buffer, up to date; buffer, stale; no file waits |

Boundaries: one file only ("all 1 files"), zero files, a file under
review with every hunk decided, first undecided unit not the first unit.
Combinations: KIND x REV for the ways to end (keep/take; finish for
new), as pairs; END x (line, all) in full; ASK x CMD (C, A, K x declined,
accepted); LIST states by `g` and by ending; RET x REV.

| ID | Checks | SPEC | Test |
| --- | --- | --- | --- |
| RL30 | files: sorted union of reviews and waiting, once each | 5.5 | existing `list-files-are-the-sorted-union` |
| RL31 | a review of another source is listed | 5.5 | existing `list-files-include-a-review-without-a-batch` |
| RL32 | no files: nil | 5.5 | existing `list-files-are-the-sorted-union` (second part) |
| RL33 | buffer: mode, columns, rows for an edited file under review (partial) and one waiting | 5.5 | existing `list-buffer` |
| RL34 | rows for a new and a deleted file, under review and waiting: agent, 1/1, file | 5.5, 5.4 | `rlp-test-list-rows-of-new-and-deleted-files` |
| RL35 | opening twice does not duplicate rows | 5.5 | existing `list-twice-does-not-duplicate` |
| RL36 | no file waits: no rows, message | 5.5 | existing `list-with-nothing-waiting` |
| RL37 | keys RET c a k C A K g | 5.5 | existing `list-keys` |
| RL38 | `g` brings a stale list up to date (a file ended outside it, another began waiting) | 5.5 | `rlp-test-g-brings-the-list-up-to-date` |
| RL39 | a line command refreshes the list | 5.5 | existing `list-refreshes-after-ending-one` |
| RL40 | RET on a waiting file: review starts, shown, at the first change | 5.5 | existing `visit-opens-the-review-at-the-first-change` |
| RL41 | RET on a review with the first hunk decided: point at the first undecided unit; with all decided: no error | 5.5, U15 | `rlp-test-visit-goes-to-the-first-undecided-unit` |
| RL42 | RET on a file that cannot be shown: user error with the file name, change still waits | 5.5 | `rlp-test-visit-a-file-that-cannot-be-shown` |
| RL43 | line commands on a line with no file: user error | 5.5 | existing `list-commands-need-a-file-on-the-line` |
| RL44 | end a file under review with decisions: finish / take / keep | 5.5 | existing `end-a-file-under-review` |
| RL45 | end a file that only waits: every hunk undecided again | 5.5 | existing `end-a-file-that-only-waits` |
| RL46 | end a new file, under review and waiting | 5.4 | existing `end-a-new-file` |
| RL47 | end a deleted file, under review and waiting | 5.4 | existing `end-a-deleted-file` |
| RL48 | end a file with nothing to show: user error | 5.5 | existing `end-with-nothing-to-show-is-a-user-error` |
| RL49 | c / a / k call `ai-chat-review-list-end` with finish / take / keep | 5.5 | existing `line-commands-use-the-right-way` |
| RL50 | line command, agent's call in flight: user error with the busy reason, review and list unchanged, ends when the call is over | 5.5, U19 | `rlp-test-line-command-on-a-file-being-written` |
| RL51 | line command, file changed on disk: user error with the changed reason, the change shown, ends at the next try | 5.5, E7 | `rlp-test-line-command-on-a-file-changed-on-disk` |
| RL52 | C / A / K accepted: every file ends as the way says; message "N of N" | 5.5 | existing `end-all-ways` |
| RL53 | decided hunks count for finish | 5.5 | existing `end-all-decided-hunks-count-for-finish` |
| RL54 | declined: nothing changes, no done message | 5.5 | existing `end-all-declined-changes-nothing` |
| RL55 | the question names the way and the count | 5.5 | existing `end-all-names-the-way-and-count-in-the-question` |
| RL56 | in flight (reviewing, waiting): stays, reason in the message, the others end | 5.5 | existing `end-all-leaves-the-file-the-agent-is-writing` |
| RL57 | changed on disk: stays with the reason, the others end | 5.5, E7 | `rlp-test-end-all-leaves-a-file-changed-on-disk` |
| RL58 | no file: user error, no question | 5.5 | existing `end-all-with-nothing-waiting` |
| RL59 | C / A / K use finish / take / keep | 5.5 | existing `all-commands-use-the-right-way` |
| RL60 | edited, new and deleted together: take-all and keep-all, and one file only ("all 1 files") | 5.4, 5.5 | `rlp-test-end-all-of-every-kind-of-file`, `rlp-test-end-all-of-one-file` |

### 11.4 `ai-chat.el` (SPEC 5.5)

| Axis | Classes |
| --- | --- |
| PRE | no prefix; prefix (C-u) |
| OUT | output empty; blank; failing command with output; failing without output; fewer lines than max; exactly max; max + 1; many more; a line of ``` in the diff |
| PRJ | git repository with changes; with no changes; git repository with no commit; not a git repository |
| WIN | chat in the selected window; visible, not selected; hidden (other buffer selected) |
| TURN | message set; nil; chat killed |
| DIR | local; remote |

Boundaries: max-1 is covered by "fewer", exactly max and max + 1 are the
limit; the line count is of non-trailing-blank lines.  Combinations:
OUT with a stubbed command (fast), PRJ with the real git (skipped
without git); WIN x TURN as pairs (WIN three classes with the message
set; the other TURN classes once, hidden); DIR both, by stub and by real
syntax, at `ai-chat--warn-if-remote` and at `ai-chat--start`.

| ID | Checks | SPEC | Test |
| --- | --- | --- | --- |
| RL61 | `ai-chat-review-changes` without prefix: waiting, next change; with prefix: the list; `interactive "P"` | 5.5 | existing `review-changes-with-a-prefix-shows-the-list` |
| RL62 | command map: `d` / `C-d`, `l` / `C-l` | 5.5 | existing `command-map-has-changes-and-list` |
| RL63 | send-changes quotes the diff in a `diff` block, runs in the root, nothing sent | 5.5 | existing `send-changes-quotes-the-diff`, `-uses-the-configured-command` |
| RL64 | empty and blank output: user error, nothing sent | 5.5 | existing `send-changes-with-nothing-to-quote` |
| RL65 | failing command: user error with the output; exit 1 with diff text is a failure | 5.5 | existing `send-changes-when-the-command-fails`, `-failing-with-no-output-is-a-failure` |
| RL66 | failing without any output: user error, command named | 5.5 | `rlp-test-send-changes-failing-without-output` |
| RL67 | exactly max lines: nothing omitted | 5.5 | existing `send-changes-at-the-limit-omits-nothing` |
| RL68 | max + 1 lines: the first max, "[1 lines after]" | 5.5 | `rlp-test-send-changes-one-over-the-limit` |
| RL69 | many more than max; the omitted format is used | 5.5 | existing `send-changes-keeps-the-first-lines`, `-omitted-format-is-used` |
| RL70 | a diff with lines of ``` : one block, the fence longer than any run inside | 5.5 | `rlp-test-send-changes-diff-with-fences` |
| RL71 | real git: changes quoted; nothing after a commit | 5.5 | existing `send-changes-in-a-git-repository` |
| RL72 | not a git repository, and a repository with no commit: user error, nothing sent | 5.5 | `rlp-test-send-changes-outside-git-and-before-the-first-commit` |
| RL73 | turn done, chat hidden: told with agent and project | 5.5 | existing `turn-done-is-told-when-out-of-sight` |
| RL74 | chat in the selected window: nothing | 5.5 | existing `turn-done-is-not-told-when-in-sight` |
| RL75 | chat visible, not selected: told | 5.5 | existing `turn-done-in-a-window-that-is-not-selected-is-told` |
| RL76 | message nil: nothing; chat killed: nothing, no error | 5.5 | existing `turn-done-can-be-turned-off-and-ignores-dead-chats` |
| RL77 | project name when the directory has a trailing slash or none | 5.5 | `rlp-test-project-name-of-a-chat` |
| RL78 | remote directory warns (stub and real syntax), local does not | 5.5 | existing `remote-directory-is-warned-about`, `remote-warning-by-real-syntax` |
| RL79 | `ai-chat--start` subscribes to `turn-complete` for the chat and the handler tells | 5.5 | existing `start-subscribes-to-the-end-of-turns` |
| RL80 | `ai-chat--start` warns before starting a remote chat, not a local one | 5.5 | existing `start-warns-before-starting-in-a-remote-directory`; `start-subscribes-to-the-end-of-turns` checks that a local start does not warn |

Status of part 10: 80 plan items (RL1-RL80), 24 of them by new tests of
`ai-chat-review-list-plan-test.el`, the rest by the 63 tests of
`ai-chat-review-list-test.el`.  Every class of every axis above has at
least one item.  No item is left untested; the real-git items (RL71,
RL72) skip without `git`.  Not covered by design: the display of the
list in a real window (`pop-to-buffer` is only selecting in `--batch`),
and a second frame.  No package bug was found by these tests.

## Part 12: files deleted by shell commands, and instructions

Tests are in `ai-chat-shell-delete-test.el` (`ai-chat-sd-test-...`).
The shell commands are real ones (`rm`, `mv`) run in a temporary
directory between the pre and the post hook; a command that fails gets
the failure hook.  Every case that uses the project layout also checks that
the chat stays selected and that *Messages* holds no error.

Covered before and not repeated: `ai-chat-event-test-e6-...` (one file,
either agent, take and keep with the note; a failed command, whose hook
leaves the notes waiting; gone before the command; unsaved changes; reviewing and pending-clean; calls
forgotten), `ai-chat-test-instructions-follow-the-shell-write-policy`
(wording per policy, nil prompt, empty alist) and
`ai-chat-test-no-system-prompt`.

### 12.1 Deletions (SPEC E6', 5.4)

| Axis | Classes |
| --- | --- |
| CMD | one `rm`; several files; `mv` to a new name; `mv` over an open file; `rm -r`; delete and recreate; fails after deleting |
| TEXT | plain; non-ASCII; CRLF; other coding; BOM; no final newline; empty |
| BUF | plain; narrowed; read-only; unibyte; archive (`tar-mode`); symlink; indirect; killed or renamed during the call |
| CALLS | one; two overlapping, either done first; no id; refused; two agents |
| AFTER | take; keep; finish; partial; revert; kill; list; agent writes the file again |

| ID | Checks | SPEC |
| --- | --- | --- |
| SD1 | one `rm` of three files: three reviews; take, keep, finish undecided; disk, buffers, notes | E6', 5.4 |
| SD2 | `mv` then a new file: only the old name comes up | 5.4 |
| SD3 | the command deletes and recreates: no deletion, the buffer shows the new text | E7 |
| SD4 | `mv` over an open file: the source comes up, the target's buffer is reverted | E6', E7 |
| SD5 | `rm -r`: nested files come up; keeping recreates the directories | 5.4 |
| SD6 | a command that fails after deleting, either agent: the deletion comes up; what the user deletes after a call that ended, failed or was interrupted is not the agent's | E3, E6' |
| SD7 | two overlapping calls, each order: one review, one note | E5, E6' |
| SD8 | calls without an id: the deletion comes up | E4 |
| SD9 | empty file: no review, told once, also with overlapping calls | 5.4 |
| SD10 | keep restores byte for byte (non-ASCII, CRLF, EUC-JP, Shift_JIS, BOM, UTF-16, no final newline) | 5.4, 5.6 |
| SD11 | the same after the buffer under review was killed and the change waits | U11 |
| SD12 | keep restores the file mode (an executable script) | 5.4 |
| SD13 | narrowed buffer: the whole text comes up and back | 5.4 |
| SD14 | read-only buffer: keep restores, the buffer stays read-only | U16 |
| SD15 | unibyte buffer: not reviewed, no error | E6' (text files) |
| SD16 | `tar-mode` buffer: not reviewed, or keep restores the archive byte for byte | E6' (text files) |
| SD17 | symlink removed; target of a visited symlink removed: keep gives the text back | E6' |
| SD18 | indirect buffer: one review, keep restores | E6' |
| SD19 | buffer killed during the call: nothing; renamed: comes up; visiting another, unsaved name: nothing | E6' |
| SD20 | `revert-buffer` during the deletion review: the deletion is shown again | U12 |
| SD21 | buffer killed during the review: listed, can be opened again and kept | U11, 5.5 |
| SD22 | `each` style: comes up too; an edit of the file meanwhile is denied | E6', E1 |
| SD23 | review list: rows; take and keep on a line; keep all | 5.5 |
| SD24 | partly restored (kept, then lines removed): the note is the diff, not "restored" | 5.4, U9 |
| SD25 | under review partly decided, then deleted: joins from the baseline | E6' |
| SD26 | the agent's edit tool writes the file again during the deletion review: review from the original; same text ends it | E2 |
| SD27 | policy `ask` / nil: a command that writes and deletes is noted and reviewed | E6, E6' |
| SD28 | policy `refuse`: a refused command did not run, so a later deletion by the user is not the agent's | E6, E6' |
| SD29 | two agents one after the other: titles and notes go to the right one | 3.5 |
| SD30 | an interrupted command of one agent, then a deletion by the other: that of the other | 3.5 |
| SD31 | a new file under review, then deleted by the agent: over, no message about an empty file | 5.4 |
| SD32 | calls never said to be done are forgotten in the end | E3' |

### 12.2 Instructions (scope: instructions at chat start)

| ID | Checks |
| --- | --- |
| INS1 | each backend's configuration carries prompt and policy text |
| INS2 | appended after the agent's own system prompt, separated by a blank line |
| INS3 | fixed when the chat starts: changing the policy later changes nothing |
| INS4 | a policy with no entry in the alist: the base prompt alone |

Found by these tests and fixed since: SD5 and SD21 (`diff` ran in the
removed directory), SD9 with overlapping calls (told twice), SD11
(coding lost when the waiting change is opened again), SD12 (file mode
lost), SD16 (the listing of an archive written over it), SD28 (a refused
command was noted).

Real agent (part 10, by hand): Copilot CLI, `rm` and `mv` of two open
files, one kept and one taken; the next prompt carried the restored
note.  Claude Code and Copilot CLI: `rm FILE && false` comes up too.
