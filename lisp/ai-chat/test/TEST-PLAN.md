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
