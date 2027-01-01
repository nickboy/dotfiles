---
name: orca-await
description: |
  Use when coordinating Orca workers (`orca orchestration worker-start`,
  "Orca worker", "派工給 Orca") from a Claude Code session that is NOT in
  an Orca terminal — a herdr pane or a plain Ghostty tab, i.e.
  `$ORCA_TERMINAL_HANDLE` is unset. Orca's own orchestration skill says
  "end your turn; Orca wakes you"; outside Orca that wake never arrives,
  so start `orca-await` in the background instead.
version: 1.0.0
tools: Bash
user-invocable: true
---

# Coordinating Orca workers from outside Orca

Orca wakes a coordinator by typing into the coordinator's own Orca pane.
A session in herdr or Ghostty has none, so a worker's `worker_done` mail
sits `[unhandled]` and nothing happens. `~/.local/bin/orca-await` closes
that gap: it blocks until new mail reaches the Run's coordinator
mailbox, prints it, and exits — and Claude Code re-invokes the session
when a command it started with `run_in_background` exits.

Inside an Orca terminal (`$ORCA_TERMINAL_HANDLE` is set) none of this
applies: follow Orca's own `orchestration` skill.

## Procedure

1. Load Orca's guide first, as its `orchestration` skill says:
   `orca skills get orchestration`. Its rules still hold (spec files,
   `--environment local`, never poll with a consuming `check`).
2. Start the worker(s) and note the `runId` in the receipt.
3. Immediately start the waiter with the Bash tool's
   `run_in_background: true`:

   ```bash
   orca-await <run_id> 2h
   ```

4. End the turn. When the background command exits you are re-invoked;
   read its output file:
   - exit `0`: one or more new messages (type, outcome, subject, body,
     follow-up command). Act on them — answer a `question` with
     `orca orchestration reply`, report a `worker_done` to the user.
   - exit `2`: timed out with nothing new. Mail can still arrive; start
     `orca-await` again if workers are still running.
   - exit `1`: an error (unknown run, CLI missing, a real refusal) — the
     message names it. Report it; do not loop.
5. If more workers in the Run have not reported yet, start `orca-await`
   again before ending the turn. Each message is reported once: the IDs
   already printed live in `~/.local/state/orca-await/<run_id>.seen`.

## Limits

- The waiter lives only as long as this Claude Code session. After the
  session is closed or resumed, mail is still in Orca: run
  `orca orchestration inbox --terminal run:<run_id>` (read-only) or just
  start `orca-await` again — it reports anything not yet seen.
- `--environment local` only. For a paired Orca server set
  `ORCA_AWAIT_ENVIRONMENT` to its selector.

## Traps met while building this

- **A consuming `check` is refused** outside Orca with
  `stable_pane_required` once no worker is active. Use `--peek`, which is
  what `orca-await` does; never "fix" it by dropping `--peek`.
- **Orca accepts an unknown run id silently** — an empty mailbox
  forever. `orca-await` confirms the run with `run-show --id` first.
- **zsh does not word-split** `$var`: `orca $c --help` with
  `c="orchestration check"` passes ONE argument and prints the top-level
  help. Use `${=c}` or write the words out.
- **`cat` is aliased to `bat`** in the interactive shell: a heredoc into
  `cat` can write an EMPTY file. Use `/bin/cat` or the Write tool.
- **`orca repo` has no remove**, only `hide`: a throwaway test repo stays
  listed (hidden) until removed in Orca's settings. Reuse one test repo
  path and `orca repo unhide` it rather than adding new ones.

## Verification

`bash ~/test-dotfiles.sh` runs fixture tests against a fake `orca` (new
mail reported once, no re-report, unknown run, transient retry, real
refusal, missing CLI) and, where Orca is installed, a canary that the
real CLI still has `check --peek --wait` and `run-show --id`
(`docs/upgrade-watch.md` note 11).
