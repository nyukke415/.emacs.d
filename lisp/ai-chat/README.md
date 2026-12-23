# ai-chat

One chat for Claude and GitHub Copilot in Emacs, with every file edit
reviewed in the file's own buffer.

- **Same chat, either agent.** `M-x ai-chat` asks which agent to use and
  opens its chat beside your code. Claude and Copilot look and behave the
  same. The chat is an [agent-shell](https://github.com/xenodium/agent-shell)
  buffer, so you search, copy and type in it like in any other buffer.
- **Talks about the file you are on.** Keep your code on one side and the
  chat on the other. A message sent from the chat carries the region you
  selected in the code window (then deactivated), or else that file's
  name. Only the agent sees it; the chat shows what you typed. Before you
  send, the chat's mode line names what will go along (`[calc.py:5-6]`)
  and the region stays highlighted while you are in the chat.
- **Review in place, as in VS Code.** The agent's edits go through at
  once and show up in the file's own buffer: added lines in green with
  `+` in the fringe, and the lines they replace shown above them in red
  with `-`. Removed lines are only shown, never text of the buffer, so
  line numbers, copying, searching, syntax colors and linters see the
  file as it is. Take or keep each hunk (or line, or region) whenever
  you like, edit freely, and let the agent go on editing meanwhile: a
  further edit updates the review and keeps your decisions.
- **The agent knows what you kept.** What you leave out is written back
  to the file and sent to the agent as a diff, after its next tool call
  or with your next message. No extra requests are made to do this.
  (Set `ai-chat-hook-review-style` to `each` to have every edit wait for
  your review instead; the agent then writes exactly what you accepted.)

## Requirements

- Emacs 29.1 or later, with the Emacs server available.  ai-chat
  starts it if needed, under a name of its own when another Emacs
  already owns `server-name` (`ai-chat-hook-server-name-format`); a
  local socket and a TCP server (`server-use-tcp`) both work.  Calling
  `server-start` again after a chat started can stop the server the
  agent knows; ai-chat then warns when you send, and starting the chat
  again (`ai-chat-new-conversation`) mends it.
- [agent-shell](https://github.com/xenodium/agent-shell).
- For Claude: [Claude Code](https://code.claude.com) and
  [claude-agent-acp](https://github.com/agentclientprotocol/claude-agent-acp)
  (`npm install -g @agentclientprotocol/claude-agent-acp`).
- For Copilot: [Copilot CLI](https://github.com/github/copilot-cli)
  (`npm install -g @github/copilot`, then `copilot login` once).
- A `diff` that understands `-U` and `-a` (GNU and BSD diff both do).

## Setup

```elisp
(add-to-list 'load-path "/path/to/ai-chat")
(require 'ai-chat)
(global-set-key (kbd "<f6>") #'ai-chat-toggle)
(global-set-key (kbd "C-c a") ai-chat-command-map)
(setq ai-chat-default-backend 'claude)   ; or 'copilot
```

The messages ai-chat writes for you can be changed, for example to ask
in another language: `ai-chat-region-format` (quoting code) and
`ai-chat-fix-error-format` (asking for a fix) and
`ai-chat-current-file-format` (naming the file).  Every other text you
read (prompts, questions, messages) is an option too: see the
Messages part of each customization group.  Set
`ai-chat-attach-context` to nil to attach nothing.

## Commands

| Key (with the setup above) | Command | What it does |
| --- | --- | --- |
| `F6`, `C-c a C-t` | `ai-chat-toggle` | Show or hide the chat of the current project |
| `C-c a C-c`, `C-c a C-a` | `ai-chat` | Pick an agent and open its chat |
| `C-c a C-r` | `ai-chat-send-region` | Quote the region in the chat, ready for a question |
| `C-c a C-e` | `ai-chat-fix-error` | Ask to fix the Flymake or Flycheck error on this line |
| `C-c a C-s` | `ai-chat-ask` | Send a question |
| `C-c a C-b` | `ai-chat-switch-to-chat` | Go to the chat |
| `C-c a C-q` | `ai-chat-quit` | End the chat |
| `C-c a C-v` | `ai-chat-review-changes` | Go to the next change waiting for review |
| `C-c a C-n` | `ai-chat-new-conversation` | End the project's chat and start a new conversation |
| `C-c a C-p` | `ai-chat-resume` | Continue an earlier conversation, chosen from the agent's list (also after restarting Emacs) |
| `C-c a C-f` | `ai-chat-add-files` | Attach files (marked in Dired, or several read with completion) to the message |
| `C-c a C-o` | `ai-chat-send-compilation` | Quote the output of a compilation, grep or test buffer in the chat |
| `C-c a C-d` | `ai-chat-send-changes` | Quote the changes not committed yet (`git diff HEAD`, `ai-chat-changes-command`) in the chat |
| `C-c a C-l`, `C-u C-c a C-v` | `ai-chat-review-list` | List the files whose changes wait for review |
| `C-c a C-w` | `ai-chat-shell-writes` | Choose what happens to shell commands that write files |
| (none) | `ai-chat-review-style` | Review edits all at once as the agent goes on (`batch`), or each before it is made (`each`) |

Each also works without the control key (`C-c a r` and so on).
While you are in the chat, a change to a file that is not shown comes
up in the window you last worked in, never in the chat's. While you
work elsewhere, nothing on screen changes: the mode line counts the
changes waiting (`[review: 2]`) and `ai-chat-review-changes` takes you
to them. When an agent answers while its chat is out of sight, the echo
area says so (`ai-chat-turn-done-message`).

`ai-chat-review-list` lists the files with a change waiting for review:
the agent, the hunks still undecided out of all, and the file. `RET`
visits the review; `c`, `a` and `k` end it (finish as decided, take
every change, reject every change), and `C`, `A` and `K` do the same
for every file in the list, after asking. A review that cannot end yet
(the agent is still writing the file, say) stays, and the message says
why. `ai-chat-review-list-finish-all`, `-take-all` and `-keep-all` do
the same from anywhere.

While a change is under review (`ai-chat-diff-mode`), the buffer stays
editable and every key has a control modifier, so they work while an
input method is on:

| Key | What it does |
| --- | --- |
| `C-c C-a` | Take the change of the hunk at point (of the region's lines when it is active; with `C-u`, of the line at point) |
| `C-c C-o` | Keep the original instead, the same way |
| `C-c C-u` | Take back the decisions, the same way, and show the change again |
| `C-c C-n` / `C-c C-p` | Next / previous hunk (past the last one, the next file) |
| `C-c C-c` | Finish; changes left undecided are left out |
| `C-c C-k` | Reject the whole change |

One request may change several files: each comes up for review in its
own buffer, and `C-c C-n` goes on to the next file after the last
hunk. A new file shows every line green; a deleted file shows every
line red in an empty buffer, and keeping it writes the file back. That
includes a file a shell command (`rm`, `mv`) deletes while it is open in
a buffer without unsaved changes; one that is not open is not noticed.
An empty file made or deleted has no line to show: it is not reviewed,
and the echo area says so (`ai-chat-hook-empty-file-messages`). When two
agents change one file, their changes make one review, which belongs to
the agent that began it: that agent hears what you left out.

Edits in a remote directory (Tramp) are not reviewed: the agent's hook
cannot reach this Emacs from there, so a chat started in one warns that
its edits go straight into the files.

Undo takes back decisions as well as typing. Typing in a green line
takes that change as you typed it. You can save during a review; the
file then holds what the buffer shows, undecided changes included.
Reverting the buffer starts the review again; killing it leaves the
change waiting (`ai-chat-review-changes` brings it back). Quitting Emacs
asks first when changes are not reviewed. The exact behavior is
specified in `SPEC.md`.

Agents are asked to change files with their file editing tools
(`ai-chat-system-prompt`). A shell command that would write a file
(`sed -i`, a redirection into a file, `tee`, ...) is, as
`ai-chat-hook-shell-writes` says, stopped with a request to use the
editing tool instead (`refuse`, the default), put to you as a permission
prompt in the chat (`ask`), or left to the agent's mode (`nil`).
`ai-chat-shell-writes` (`C-c a C-w`) switches it. What the agent is told
about such commands follows the policy in force when its chat starts
(`ai-chat-shell-write-prompts`); Copilot CLI takes no instructions, so
only the hook holds it to the policy. Redirections into `/tmp` and
`/dev` are allowed by default; where else a command may write without a
review is `ai-chat-hook-harmless-write-targets`.

## How it works

Claude Code and Copilot CLI run a hook before each tool call, and the
hook may change the call's arguments. ai-chat starts each agent with
`bin/ai-chat-hook` as that hook:

1. The hook hands the tool call to Emacs with `emacsclient`.
2. Emacs works out the file and the text the agent proposes. In the
   default `batch` style it allows the call at once and remembers the
   text the file had; in the `each` style it shows the change with
   `ai-chat-diff-review` and answers once you finish, with the call's
   arguments rewritten to the text you accepted, or a denial.
3. A second hook runs after the call. In the `batch` style Emacs then
   shows, or updates, the review of everything the agent changed in
   the file since its first edit. Its answer carries notes about what
   you left out, so the agent does not assume its edits went in.

`bin/ai-chat-hook` waits until Emacs has written its answer, so an edit
that waits for your review (the `each` style) holds the agent for as
long as you take, bounded only by the agent's own hook timeout
(`ai-chat-hook-timeout`, a day by default, is what ai-chat tells the
agents to use). It gives up at once if the Emacs it talked to goes away.

The hooks do nothing unless ai-chat started the agent:

- Claude Code gets them through the settings of the ai-chat session only.
- Copilot CLI reads hooks from files only, so ai-chat writes
  `~/.copilot/hooks/ai-chat.json` (under `$COPILOT_HOME` when that is
  set). The hook script exits at once when neither `AI_CHAT_SOCKET` nor
  `AI_CHAT_SERVER_FILE` is set, which is the case for Copilot sessions
  ai-chat did not start.

An edit of a file whose buffer has unsaved changes is refused, and the
agent is told why. In the `each` style, edits the review cannot show in
place (a new file, several files in one call, a file deleted or moved)
go through the agent's usual permission prompt.

## Files

| File | What it holds |
| --- | --- |
| `ai-chat.el` | The chat, the commands and the key map; the agent-shell backends |
| `ai-chat-diff.el` | The review in the file's own buffer: units, decisions, faces, keys |
| `ai-chat-review-list.el` | The list of the files waiting for review; ending reviews one by one or all at once |
| `ai-chat-diff-text.el` | The pure text layer under it: compare, merge, cut a change into units |
| `ai-chat-hook.el` | What happens to each tool call: `batch` and `each` reviews, notes for the agent |
| `ai-chat-hook-adapters.el` | How Claude Code's and Copilot CLI's hooks are read and answered; the hook settings |
| `ai-chat-hook-shell.el` | Which shell commands write files, and what to do about them |
| `bin/ai-chat-hook` | The script the agents run as their hook |

## Adding an agent

An agent needs an agent-shell configuration (`ai-chat-define-backend`)
and a hook adapter that reads its tool calls and writes its answers
(`ai-chat-hook-define-adapter`). See the Claude and Copilot definitions
in `ai-chat.el` and `ai-chat-hook-adapters.el`.

## Tests

```sh
emacs -Q --batch -f package-initialize -L . -L test -l test/run-tests.el
AI_CHAT_RANDOM_RUNS=5000 emacs -Q --batch -f package-initialize -L . -L test -l test/run-tests.el
```

See `test/TEST-PLAN.md` for what they cover.

## License

GPL-3.0-or-later; see `LICENSE`.
