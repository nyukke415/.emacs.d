# ai-chat review: behavior specification

This document defines what the user and the agent observe when an
agent edits files through ai-chat.  Tests are derived from it
(`test/TEST-PLAN.md`); where the code differs, the code is wrong.

## 1. Terms

| Term | Meaning |
| --- | --- |
| F | A file the agent edits. |
| D | The text of F on disk. |
| B | The buffer visiting F, if any. *Clean*: no unsaved changes; *unsaved*: changes not saved yet. |
| Baseline | The text of F before the first agent edit that has not been reviewed yet. |
| Agent text A | What the agent last wrote to F. |
| Review | B showing the change from an original O to a proposal P. |
| Unit | What is decided together: one removed line with the added line that replaces it, an added line with nothing to replace, or the removed lines of a hunk left over (2.2). |
| State of a unit | *undecided*, *take* (the change goes in) or *keep* (the original stays). |
| Result R | The text F gets if the review ends now (3.3). |
| Pending | A batch change with no review on screen (left for later). |
| Settle | End of a batch review: F gets R, and the agent is told what differs from A. |
| Chat window / work window | The window of the chat, and the window the user last worked in that is not the chat. |

## 2. Showing a change

### 2.1 The buffer

B holds real text only, as VS Code does: the proposal, with the units
the user kept holding their original text.  Lines the change removes
are **shown** above the lines that replace them, red with "-" in the
left fringe and colored as code, but they are not text of B: the
cursor, copying, searching, line numbers, the major mode, Flymake and
Eglot never see them.  Added lines are green with "+".  Inside a
unit with both, the characters that differ are highlighted more
strongly.

### 2.2 Units

O and P are compared line by line; a line includes its newline, and a
last line without one differs from the same text with one (so a change
of the final newline alone is a change of the last line, as in git).
Within a hunk the *k*-th removed line and the *k*-th added line form a
unit; added lines left over form a unit each; removed lines left over
form one unit, shown after the last added line.  At the end of both
texts, when a last line lacks its newline, the units from the first of
the two last lines on are one unit, so that no line ends up without a
newline in the middle of the result.

A line without a final newline, removed or added, is followed by the
note " (no newline at end)" while it is undecided.

## 3. States and rules

### 3.1 States of a file

Review style `batch` (default, as in VS Code):

| State | Kept by ai-chat | Review on screen | Disk |
| --- | --- | --- | --- |
| Idle | nothing | no | anything |
| Reviewing | baseline, A | yes, in B | A, or what the user saved |
| Pending | baseline, A | no | A, or what the user saved |

Review style `each`:

| State | Kept by ai-chat | Review on screen | Disk |
| --- | --- | --- | --- |
| Idle | nothing | no | anything |
| Waiting | the agent's call | yes, in B | O; the agent waits for the answer |

Reviewing has sub-states for choosing tests: **U** every unit
undecided, **M** some decided, **D** every one decided, each with or
without **H** (text typed by the user).

### 3.2 Deciding

| From \ to | take | keep | undecided |
| --- | --- | --- | --- |
| undecided | colors and removed lines go; text unchanged | the text of the unit becomes its original | |
| take | | text becomes the original | text becomes the proposal, colors back |
| keep | text becomes the proposal | | text becomes the proposal, colors back |

A decision is one undo step: undo (and redo) brings back the state and
the text of the units it changed.  Typing in an undecided unit decides
it as *take*, as typed (one undo step with the typing).  Typing in a
decided unit leaves it decided.  Whole lines inserted at the start of a
unit are new lines above it, not an edit of it.  Typing next to a unit
that has no text of its own (removed lines only) does not decide it.

### 3.3 The result

R is the text of B, with each undecided unit holding its original
text instead.  Kept units already hold it; taken and typed text counts
as it stands.

### 3.4 A further edit while reviewing (batch)

When the agent changes F from A to A' while F is Reviewing:

1. O' = R.
2. P' = merge(A, text of B, A').  `merge(base, ours, theirs)` keeps
   changes of one side only; changes that overlap, or insert at the
   same place, form a group in which `theirs` wins.  Two changes
   overlap when they start at the same line, or one starts before the
   other ends.
3. If O' = P' the review ends as by C-c C-c.  Otherwise B shows O' →
   P' with every unit undecided; only the lines that differ are
   replaced, so point and every window stay on their lines.  Undo
   history starts again (a message says so).

Consequences, each one a test: a unit kept and not touched by A' is
not proposed again; kept and changed again by A' is proposed with the
A' text; taken and changed again shows the change from the taken
text; typed text survives unless A' changes the same lines.

### 3.5 What the agent is told

| Style | When | What |
| --- | --- | --- |
| each, part taken | right after the call (post hook) | `ai-chat-hook-partial-note` |
| each, rejected | in the deny answer | `ai-chat-hook-rejection-reason` |
| batch, R ≠ A at settle | once: after the agent's next tool call in the same directory, or with the next prompt of a chat whose directory holds F, whichever comes first | `ai-chat-hook-review-note` with the diff A → R |
| batch, F deleted by the agent, R = O | as above | `ai-chat-hook-restored-note` |
| batch, R = A | nothing | |
| unsaved B, or an `each` review shown | in the deny answer | `ai-chat-hook-unsaved-reason` / `-reviewing-reason` |

## 4. Invariants (hold after every event)

### 4.1 Display

- **V1** Each unit covers exactly its text in B.
- **V2** Undecided unit: its removed lines shown above its text, red,
  "-" in the fringe, colored as the major mode colors the original;
  its text green with "+" on every line.
- **V3** Decided unit, and text outside units: no colors, no marks,
  nothing shown that is not text.
- **V4** Stronger highlights only inside undecided units with both
  removed and added lines.
- **V5** The no-newline note exactly as 2.2 says.
- **V6** In a review buffer the left fringe holds only the "-"/"+"
  marks (git marks come back after the review).

### 4.2 Text and buffer

- **T1** R (3.3) is right at all times; B holds no text that is not
  in P, O or typed by the user.
- **T2** batch: B can be saved during a review; it writes the text of
  B (undecided changes in) and the review goes on.  each: saving
  writes nothing and says so; commands that save many buffers
  (`save-some-buffers`, `compile`) never fail on a review buffer.
- **T3** B counts as modified exactly when its text differs from D.

### 4.3 Disk

- **K1** batch: F is written when it settles (R), and when the user
  saves B; deleted only when the agent created it and R is empty.
- **K2** each: F is never written by Emacs.
- **K3** Nothing asks whether to overwrite F or to read it again.

### 4.4 Windows and focus

- **W1** No review event replaces the buffer of the chat window,
  deletes a window, or creates a frame.
- **W2** Agent events never change the selected window, never move
  point in a window that already shows B, and change what a window
  shows only when the chat window is selected and B is not shown:
  B then goes to the work window.  Otherwise a message says how to see
  the change (C-z C-v), and the mode line counts the changes waiting.
- **W3** User commands select another window only when they move
  between reviews (C-c C-n past the last unit, C-z C-v).

### 4.5 Agent

- **A1** Every pre-tool hook gets exactly one answer; at once, except in
  the `each` style, where it waits for the review.
- **A2** Every post-tool hook gets exactly one answer at once.
- **A3** batch: an edit the hook lets through is answered "allow"
  without changed arguments.

## 5. Events

### 5.1 Agent events, batch

| | Idle, B none/clean | Idle, B unsaved | Reviewing | Pending, B none/clean | Pending, B unsaved | Waiting (each) |
| --- | --- | --- | --- | --- | --- | --- |
| **E1** edit call (pre hook) | allow | deny, unsaved reason | allow | allow | deny, unsaved reason | deny, reviewing reason |
| **E2** call done, D changed | Reviewing: O = D before the call, P = D (W2) | | update (3.4) | Reviewing: O = baseline, P = D | | |
| **E2'** call done, D unchanged | nothing | | nothing | nothing | | |
| **E3** call failed (failure hook) | nothing; over at once, the notes wait for the next call | | nothing | nothing | | |
| **E3'** call interrupted (no hook) | nothing; forgotten after `ai-chat-hook-call-timeout` | | nothing | nothing | | |
| **E4** call without an id | as E1/E2: calls are told apart by file | | | | | |
| **E5** two calls on F before either is done | as one edit: O = D before the first, P = D after the last | | | | | |
| **E6** shell command that writes | per `ai-chat-hook-shell-writes` | | | | | |
| **E6'** shell command that deletes F (`rm`, `mv`) | B clean: shown as a deletion (5.4), O = B's text; B none: nothing | nothing | update as E2 (P is empty) | B clean: shown as a deletion, O = baseline | | review unaffected |
| **E7** F changed by something else | B reverted at the next hook or by auto-revert | as Emacs does | update as E2 (3.4), at the next hook or when finishing | when shown, P = D | | review unaffected |
| **E8** F deleted by something else | as Emacs does | | update as E2 (P is empty) | shown as a deletion (5.4) | | the agent's call fails |
| **E9** one call edits several files (Copilot apply_patch with several files, deletes, moves) | E1: allow when every file may be edited, else deny with the first reason; E2: each file as on its own, in the order of the patch | | | | | each style: not reviewed, the agent asks as usual |

### 5.2 User events in a review

| Event | Expected |
| --- | --- |
| **U1** take / keep / undecide; by hunk, unit (C-u) or region | 3.2, applied to the undecided units in scope, or to all of them when none is undecided; a unit that has that state already stays as it is (typing kept); point moves to the next undecided unit after take/keep; "Every change is decided" once none is left |
| **U2** next / previous hunk | skips decided units; past the last one, the next file under review (W3); none left: a message |
| **U3** type outside units | stays as typed, nothing decided |
| **U4** type in an undecided unit | 3.2: take, as typed |
| **U5** type in a decided unit | stays decided, as typed |
| **U6** insert whole lines at the start of a unit | new lines above it, the unit undecided |
| **U7** delete text spanning units | units touched are decided as take with what is left |
| **U8** undo / redo | undoes typing and decisions, in order; never reaches before the review or the last update |
| **U9** C-c C-c finish | batch: settle with R; each: allow with R. B shows R (batch) or O (each), unmodified, no marks; R = O counts as U10 |
| **U10** C-c C-k reject all | batch: settle with O; each: deny |
| **U11** kill B | batch: Pending, decisions lost; each: deny |
| **U12** revert B | the review starts again from D: batch O = baseline, P = D; each the same P; every unit undecided; the chat keeps its window |
| **U13** save | T2 |
| **U14** change the major mode | review, keys and protection stay |
| **U15** C-z C-v | shows Pending changes; goes to the next undecided unit here, else in the next file; none: message |
| **U16** switch review style | affects the next edit call only |
| **U17** send a prompt | notes (3.5) go with it, once |
| **U18** quit Emacs | asked once when changes are under review or Pending: "N changes are not reviewed; quit anyway?"; yes leaves D as it is |
| **U19** finish or reject while the agent's call on F runs | refused with a message until the call is done (at most `ai-chat-hook-call-timeout`) |

### 5.4 Files made or deleted

- **New file** (Write of a missing file, apply_patch Add, create): its
  review has an empty original, so every line is a green unit with
  nothing above it.  Keeping all of it deletes the file again and kills
  its buffer.
- **Deleted file** (apply_patch Delete, the old name of a Move): B
  shows an empty file whose one unit holds every original line, red,
  above nothing.  Taking it leaves the file deleted and kills B;
  keeping it writes the file back.  A Move is a deletion of the old
  name and a new file under the new name, reviewed apart.  When R is
  the original, the agent is told that the file is back
  (`ai-chat-hook-restored-note`) rather than shown a diff.  A file put
  back has the coding and the file mode it had.
- **Deleted by a shell command** (`rm`, `mv`, `rm -r`): the command does
  not say which files it deletes, so the files open in buffers are
  noted when a command that runs, or may run (`ask`), begins.  Those
  gone when it is done or has failed come up as deleted files, in both
  styles.  Noted are local files whose buffer has their text as it is
  on disk: no unsaved changes, no bytes (an image), no listing
  (`ai-chat-hook-no-text-modes`).
  - The deletion is that of the agent whose call ended.  With two agents
    running commands at once it may be the other's.
  - Not told apart: what the user or another program deletes while the
    command runs.  Not noticed: a file open in no buffer, the new name
    of a `mv`, what a command in the background deletes after its hook,
    and what an interrupted command deleted.
  - A symbolic link put back is a file with the text.
- An empty file made or deleted has no line to show, so it is not
  reviewed: it stays as the agent left it, and the echo area says so
  (`ai-chat-hook-empty-file-messages`).
- **Two agents, one file**: a change of an agent to a file that waits
  for review already joins that review, which keeps the title and the
  agent of the one that began it; the note about what was left out goes
  to that agent only.
- In the `each` style a new file and a call with several files are not
  reviewed: the agent asks as usual.

### 5.5 Conversations and context (ai-chat.el)

Keys are those of the author's config; the package's `ai-chat-command-map`
has `n`, `p`, `f`, `o`, `d`, `v` and `l` for them (`c` is `ai-chat`).

| Command | Key | Expected |
| --- | --- | --- |
| `ai-chat-new-conversation` | C-z C-n | asks to end the project's chat with the chosen agent, if any, then starts a new conversation; no is a user error and the chat stays |
| `ai-chat-resume` | C-z C-p | the same, then the agent's own list of earlier conversations of the project to continue (agent-shell's `prompt` strategy) |
| `ai-chat-add-files` | C-z C-f | puts an @ mention of each file into the chat input, not sent: in Dired the files in the region, else the marked ones (the one at point when none is marked); elsewhere files read with completion (the current file offered first); agent-shell sends their contents with the message; nothing else is attached to that message |
| `ai-chat-send-compilation` | C-z C-c | quotes this compilation-mode buffer (also grep and the like), else the last used, in the chat input with its command, at most `ai-chat-compilation-max-lines` last lines and, when lines are left out, a first line "[N lines before]"; nothing else is attached |
| `ai-chat-send-changes` | C-z C-d | quotes the output of `ai-chat-changes-command` (`git diff HEAD`) run in the project root, in a `diff` code block in the chat input, at most `ai-chat-changes-max-lines` first lines and, when lines are left out, a last line "[N lines after]"; nothing else is attached; no output is a user error, and so is a failing command (with its output) |
| `ai-chat-review-changes` | C-z C-v | U15; with C-u, `ai-chat-review-list` |
| `ai-chat-review-list` | C-u C-z C-v | a buffer with a line per file under review or waiting: agent, undecided/all hunks, file. RET shows the review at its first undecided unit (a waiting file's review starts, not displayed elsewhere); c, a, k end the file's review (`ai-chat-diff-end` `finish`, `take`, `keep`); C, A, K end every one after yes-or-no-p, leaving those that cannot end now with the reason in the message; the list is brought up to date after each |

A turn of an agent that ends while its chat is not in the selected
window is told in the echo area (`ai-chat-turn-done-message`). A chat
started in a remote directory warns that edits there are not reviewed.

### 5.6 After a review

B shows what the review ended with, unmodified when it equals D, no
marks, diff-hl back; saving works; undo does not bring back the review.

## 6. Agents and tools

| Agent | Tool | Read as |
| --- | --- | --- |
| Claude | Edit (unique `old_string`, `replace_all`), Write (existing/new file), MultiEdit | P = text after the call; no match, ambiguous match → not reviewed, the agent's own error |
| Copilot | apply_patch (Update, Add; `@@` anchors, empty context lines, no final newline), edit/str_replace, create/write | same; patches with several files, delete or move → not reviewed |

Files are read and written in the coding system Emacs detects for them.

## 7. Scope

Out of scope, documented: shell commands that write in ways the
patterns do not catch (`rm`, `mv`, `cp`, `git checkout`, scripts) —
their changes come in as E7, and the deletion of an open file as E6';
several agents editing the same file at once.

Settled details:

- A review works the same in a narrowed buffer: it always looks at the
  whole buffer.
- Text is compared as Emacs decodes it: a change of line endings alone
  (LF to CRLF) is no change, and a file is written back with the coding
  its buffer has (mixed line endings become those of the buffer).
- U15 goes to the next undecided unit after point, else to the first
  in the next file under review, else back to the first one here.
  With nothing left to decide, it shows a review that waits to be
  finished (this one first) and says how to finish it; with no review,
  it says so and moves nothing.
- W2's message is given only when B is shown in no window.
- A call the pre hook denies leaves nothing in flight.
- "cwd contains F" (3.5) means F is in cwd or below it.
- Reverting B of a deleted file reads it as empty: the review starts
  again (U12), it does not fail.
- F written again with the same text (only its time changes) is no
  change: the review goes on and can end.
- An empty question (`ai-chat-ask`) is a user error; nothing is sent.
- The hook reaches the Emacs that started the agent, even when another
  Emacs owns `server-name`: this one then runs a server of its own name.
  A TCP server is reached by its server file.  When the server the
  agent was given has stopped, sending to the chat warns that edits are
  not reviewed until the chat starts again.
- The instructions an agent gets when its chat starts
  (`ai-chat-system-prompt`) end with those for the policy then in force
  (`ai-chat-shell-write-prompts`).  An agent that takes none (Copilot
  CLI) is held to the policy by the hook alone.
- Prompts with a default (review style, shell writes) keep the current
  value on an empty answer.
