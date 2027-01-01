# Upgrade Watch

Running latest versions everywhere means a handful of tracked config
files are bound to an upstream schema that has already changed under
them, so each one below has a canary — a command that fails loudly when
the config stops parsing — run by both the test suite and daily
maintenance.

| Config file | Upstream | Breakage history | Canary |
| --- | --- | --- | --- |
| `~/.config/yazi/yazi.toml` | Yazi | (1) | `yazi --version` |
| `~/.config/atuin/config.toml` | Atuin | (2) | `atuin doctor` |
| `~/.tmux.conf` | tmux | (3) | throwaway-server parse |
| `~/.config/herdr/config.toml##template` | herdr | (4) | suite TOML lint |
| `~/.config/zellij/*` | Zellij | (5) | `zellij setup --check` |
| `lazygit config.yml` | lazygit | (6) | none needed |
| `~/.local/bin/env` (uv artifact) | uv | (7) | suite `env` check |
| bob data dir (PATH + maintenance) | bob (git master) | (8) | suite nvim boot |
| `~/.claude/projects/*.jsonl` | Claude Code | (9) | suite fixture test |
| claude-code cask BINARY | Homebrew cask | (10) | maintenance launch probe |
| `~/.local/bin/orca-await` | Orca CLI | (11) | suite flag canary |
| `~/.config/ghostty/config` | Ghostty | (12) | `+validate-config` |
| bat custom-theme cache | bat | (13) | maintenance check + rebuild |
| tracked shell scripts | shellcheck | (14) | maintenance shellcheck pass |

## Notes

0. **yadm's own repo** — it reached **31GB on a machine whose tracked
   content is 2MB**, and nearly filled a 228GB disk. Two causes, and
   NEITHER is visible to a general-purpose cleaner: mole's "Large files"
   scan reported *"Nothing to clean"* with 26GB sitting there, because to
   any such tool a `.git/objects` directory is legitimate repo data.

   ```text
   size-garbage: 17.2GB   objects/pack/tmp_pack_*  — half-written packs
                          left by a `git gc`/repack that was KILLED
                          partway. git labels them "garbage" and never
                          removes them; they only accumulate.
   size:          8.6GB   unreachable loose objects — aborted adds,
                          dropped stashes.
   ```

   A full disk then stops *every* tool on the machine, which is how this
   was found. Daily maintenance now removes pack garbage OLDER THAN AN HOUR — age,
   not a lock. `tmp_pack_*` is written by `index-pack` (the receiving
   side of fetch/clone/pull) as well as by gc, and index-pack takes no
   lock, so a lock-based guard would delete the pack an in-flight fetch
   is still writing. For loose objects it runs plain `git gc`, whose
   default expiry is `2.weeks.ago`: that keeps the
   `git fsck --unreachable` net which recovered real work here once,
   while still bounding the pile.

   Check any machine by hand with:

   ```bash
   GIT_DIR=$(yadm introspect repo) git count-objects -vH
   ```

1. **Yazi** — plugins are declared by NAME in the tracked
   `.config/yazi/packages.list`; `package.toml` is `ya pkg`'s lockfile and
   is deliberately **untracked**. `ya pkg upgrade` runs from daily
   maintenance on every machine, so tracking the lockfile made the same
   file go dirty everywhere and the machines drifted — one had 3 of 13
   pins moved, another all 13, with neither able to see why. The
   trade-off is accepted, not overlooked: **there is no pinning**, so a
   bad upstream release reaches every machine and cannot be rolled back
   to a known-good rev from this repo.

   Two upstream behaviours this now depends on. `ya pkg upgrade`
   **aborts partway** when an installed plugin's contents differ from its
   recorded hash, keeping the pins it already moved — which is how the
   mixed state above arose. And `ya pkg add` stores those hashes IN
   `package.toml`, so with the lockfile absent every existing plugin dir
   looks modified and every `add` aborts: measured, 0 of 13 added with
   the dirs present, 13 of 13 after clearing them. `add` has no
   `--discard`, so `yadm bootstrap` clears `.config/yazi/plugins/`
   whenever the lockfile is missing. If upstream ever makes `add`
   reconcile existing dirs, that clearing step becomes unnecessary.

   Separately, 26.x renamed the fetcher key `id` to `group`. A parse
   failure is silent: yazi falls back to its preset config, which cost
   weeks before anyone noticed. The next release changes `theme.toml`
   `[help]` keys (`on` → `chord`, `run`/`desc` → `action`, `footer`
   removed); our `theme.toml` has no `[help]` section today.
2. **Atuin** — 18.19 removed the skim search engine, so
   `search_mode = "skim"` is now dead config (we use the default fuzzy
   engine). Daemon mode is enabled here and needs
   `brew services start atuin` per machine; the suite asserts the socket
   is live whenever the config enables it.
3. **tmux** — 3.8 (not in Homebrew yet) adds a native light/dark theme
   system that may fight the catppuccin plugin: on upgrade set
   `set -g theme terminal` first to keep current behaviour. It also adds
   floating panes (a candidate to replace `display-popup`) and OSC 133
   command hooks.
4. **herdr** — **The 2026-08-18 freeze is diagnosed and lives in the
   `macos-triage` skill, not here.** A Mac mini froze hard enough to need
   a 15-second power-button hold; the cause was a full boot volume, with
   `deleted_helper` unable to purge at urgency 3 and the machine unable
   to grow swap. No kernel panic — the log simply stops mid-sentence at
   20:44:25 with a boot 42 seconds later. The mechanism that filled the
   volume is note (0) above, which IS watchable because it depends on
   git's behaviour. The incident itself is history with no upstream to
   watch, so the worked example is the single home for it:
   `~/.claude/skills/macos-triage/SKILL.md`.

   **The check this note used to prescribe produced a FALSE negative**,
   and no command for it appears here on purpose. A `*.panic` glob under
   zsh aborts the whole command before `ls` runs, and prints `no matches
   found` — which a tired eye takes for a clean negative. Not a check that
   fails to produce a signal: one that produces the wrong signal, in the
   document about canaries. It is described rather than shown because a
   marker is metadata and a fenced command is payload, and a skimming
   reader takes the payload. The correct form — assert the directory is
   readable and non-empty, then search — lives in the skill with the rest
   of the playbook.

   **Debugging herdr later? The log on disk may be a dead inode.** A
   short-lived second server can replace it, leaving the live server
   writing to an unlinked file. Find the real one with
   `lsof -p <server-pid> | grep -i log` before trusting what you read.

   **THE CHANNEL IS AN OPT-IN CLASS, NOT AN IDENTITY.** Preview is
   selected by an ADDITIONAL `herdr-preview` class, never by `personal`:
   `local.class` says what a machine IS (rule 9 keys credential handling
   off it) while the channel says what RISK you accept, and conflating
   them would make a work machine claim to be personal just to test a
   build. `yadm.class == "X"` is a membership test across every class, so
   the two coexist — verified by rendering: `work` alone → stable,
   `work,herdr-preview` → preview. No opt-in resolves to **stable**, so a
   machine nobody opted in cannot drift onto unreleased builds.

   The channel lives in `config.toml##template`, NOT in the generated
   config. `herdr channel set` writes to `~/.config/herdr/config.toml`,
   and `yadm alt` — which runs on every `yadm pull` — regenerates that
   file and wipes it. Verified by adding a marker line by hand and
   running `yadm alt`: gone. `herdr channel set` also refuses to stick
   from INSIDE a herdr session: it immediately attempts an update, that
   update fails ("run `herdr update` outside herdr after detaching"),
   and the channel is rolled back a few seconds later. Detach first.

   **On preview, the 0.8.0 behaviours pinned in note (9) may change** —
   the keymap strip, `MAX_CLIPBOARD_BYTES`, and the session-replacement
   policy are all read out of a released binary. Re-check them after a
   preview jump rather than assuming.

   The wire protocol refuses to attach across ANY version gap.

   ~~`herdr integration install claude` rewrites `settings.json` with an
   absolute `/Users` path; re-fix it to `$HOME` afterwards.~~ **Dead since
   #85 untracked `settings.json`** — a machine-local file naming its own
   home is simply correct, and there is nothing to commit. PR #111
   removed this from `herdr-setup.md` and missed the copy here, which is
   the failure mode that PR was about: one claim, two homes, one fixed.
   A third turned up in `claude-settings-sync`. That is rule 11 in
   CLAUDE.md now — this line is the instance, not the rule.

   **0.8.2 changes the window title on pull.** `ui.window_title` is now
   set, so after `yadm pull` the outer terminal title starts naming the
   host and workspace where it did not before. That is deliberate — it
   renders on the SERVER, so it disambiguates which machine a remote
   attach is driving — but a title bar that silently starts naming the
   host is exactly the kind of change someone notices without knowing
   what caused it. On `work` class it renders `{workspace}` only, since
   a corporate `hostname` can carry the employer's domain or the user's
   name, and titles surface in screenshots and screen shares. Set
   `window_title = ""` to opt out entirely.
   Self-updater managed since 2026-08-05 (left the Brewfile — brew
   installs can't live-handoff): upgrade via `herdr update --handoff`;
   never from non-interactive automation.
5. **Zellij** — 0.44 swapped wasmtime for wasmi, breaking every wasm
   plugin built before 2026-03. zjstatus needs ≥ 0.23; the layout pins
   v0.24.0 by URL.
6. **lazygit** — 0.64 moved the commit confirm from `alt+enter` to
   `cmd+enter` on Mac. Muscle memory only: we define no custom
   keybinds, so there is nothing to change.
7. **uv** — `~/.local/bin/env` is a PATH snippet meant to be sourced. If
   it ever becomes executable it shadows `/usr/bin/env` and swallows
   commands; the suite asserts `env` still resolves to `/usr/bin/env`.
8. **bob** — the git-dev build moved its data dir to
   `~/Library/Application Support/bob` (July 2026), abandoning
   `~/.local/share/bob`. A half-finished install there wedged nightly
   updates for a month ("Couldn't find bob.json") while plugins kept
   advancing — until neo-tree called an API the frozen nvim lacked.
   PATH and the maintenance proxy-chmod now target the new dir (old
   kept as fallback). The suite's headless nvim boot is the canary.
   **It wedged again, 2026-12-01 → 12-25**, the same shape by another
   route: a run killed mid `rm -rf` left a rollback `nightly-<hash>`
   holding only `share/`, and bob failed every command on it, `bob ls`
   included. The cleanup only ran after a SUCCESSFUL install, so it could
   never clear itself; maintenance now removes rollback dirs without
   `bin/nvim` BEFORE installing, and logs bob's own error line. In the
   same window upstream deleted `dev` (v4.3.0 shipped the proxy fix), so
   the self-update read "could not reach" while GitHub answered fine:
   bootstrap, maintenance and both READMEs now track `master`, and a
   missing branch fails loudly.
9. **Claude Code transcripts** — `claude-copy-last` (alias `ccl`,
   tmux `prefix+O`) reads the session transcript JSONL under
   `~/.claude/projects/<slug>/`, filtering on `.type == "assistant"`
   and `.isSidechain`, then pulling `.message.content[].type` and
   `.text`. That is Claude Code's internal on-disk format with no
   compatibility guarantee: a renamed field anywhere in it turns a
   copy into silent nothing. The suite's fixture test
   ("claude-copy-last extracts latest message from fixture") is the
   canary — it fails the day the schema drifts.
   **MANUAL PROBE — the one thing here CI cannot check.** The copy
   keybinding's behaviour lives inside Claude Code's TUI, which CI does
   not have, and every automated assertion anyone proposed for it
   reduced to grepping our own documentation. So this is a probe with a
   trigger and an expected result rather than a fact to re-read:

   > Press `prefix+shift+O` on a reply that **contains a code block**.
   > Expected: one keypress, content on the clipboard. If a picker
   > appears instead, either `copyFullResponse` is unset on this machine
   > (see work-machine-checklist.md) or upstream changed the default —
   > check `/config` before assuming the binding broke.

   The `prefix+shift+o` keybinding now drives Claude Code's own
   `/copy` rather than reading the transcript itself, which removed
   most of what used to be pinned here. Two herdr behaviours still
   matter: custom commands are stripped from client keymaps
   (`parse_client_keybindings` — `--remote-keybindings=server` stays
   load-bearing, since the binding is still a custom command), and
   clipboard writes over 192 KiB decoded are dropped silently
   (`MAX_CLIPBOARD_BYTES`) — which now applies to `/copy`'s OSC 52
   too, not just ours. The tighter constraint is OSC 52's own: the
   sequence caps at 100,000 bytes and base64 expands 4/3, so the real
   limit on a reply is ~74,994 bytes; `ccl` guards at that number and
   refuses out loud rather than letting the write vanish.
   **Open follow-ups on the herdr tab/identity work** (2026-08-08, all
   deliberately deferred, none urgent):
   - *Verify the tab, don't trust it.* `HERDR_TAB_ID` is injected at
     pane spawn and is never updated, so it is wrong after `pane move`
     and is inherited by anything launched from that pane. Two sessions
     that both think they own a tab still alternate once a minute.
     Buildable on 0.8.0: intersect this process's parent chain with each
     pane's `shell_pid` + foreground pids from `pane process-info` —
     exactly one pane matches. Cache per session, not per tick.
   - *Upstream FR:* `tab.rename` takes `{tab_id, label}` with no source
     field, so programmatic renames are indistinguishable from typed
     ones and cannot be arbitrated. Every tab-rename plugin in the
     ecosystem reinvents the same state file, and so do we. Ask for a
     `source` on `tab.rename`, matching `pane.report_metadata`.
     Second FR: for an unnamed tab, `label` (positional, `tab_idx + 1`)
     and `number` (monotonic) in the SAME response disagree after any
     tab close.
   - *herdr installer idempotency* (owned by the HerdDeck session): it
     matches its existing install on the full command string, so the
     `$HOME` rewrite this repo prescribes reads as absent and it appends
     a duplicate.

10. **The claude-code cask binary — a launch failure, not a config one.**
    Every other row here watches a CONFIG for schema drift. This one
    watches whether the program can START, because on 2026-08-28 a cask
    upgrade left `/opt/homebrew/Caskroom/claude-code/2.1.236/claude`
    hanging forever on `--version` while already-running sessions kept
    working — they hold the previous, now-deleted inode open, so the
    breakage is invisible until you open a NEW session.

    **It was the inode, not the file.** Signature valid
    (`codesign --verify --strict` passes in 0.15s, Developer ID: Anthropic
    PBC), content intact, and a byte-identical copy IN THE SAME DIRECTORY
    ran instantly. Path, directory, content and environment were all
    excluded that way — `env -i` with a fresh `HOME` hung too. Clearing
    `com.apple.quarantine` changed nothing and `com.apple.provenance`
    cannot be removed. The remedy is a NEW inode:

    ```bash
    d=$(dirname "$(readlink -f "$(command -v claude)")")
    cp "$d/claude" "$d/.claude.new" && "$d/.claude.new" --version \
      && mv -f "$d/.claude.new" "$d/claude"
    codesign --verify --strict "$d/claude"   # confirm it survived the copy
    ```

    **The canary has to be BOUNDED, which is why it is not in the schema
    block above.** Those checks assume the tool exits; this one hangs, so
    an unbounded check would have inherited the hang instead of reporting
    it. `dm_launch_probe` returns `ok` / `hang` / `fail <rc>` / `skipped`, and
    maintenance prints different remedies for hang and fail because they
    have unrelated causes — a non-zero exit is the tool rejecting
    something it can see, a timeout is the tool never reaching its own
    code.

    Two traps met while diagnosing this, both recorded in the
    `macos-triage` skill rather than here: `sample` showing only
    `_dyld_start` for a Bun single-file binary is a symbolication limit
    and not evidence of where it stopped, and `timeout 25 command claude`
    never runs anything because `command` is a shell builtin.

11. **Orca CLI** — `orca-await` lets a Claude Code session in herdr
    coordinate Orca workers, because Orca's wake only reaches its own
    panes. It is built on three behaviours measured on Orca 1.4.322:
    `orchestration check --peek --wait` works outside Orca, a CONSUMING
    `check` is refused there with `stable_pane_required`, and
    `run-show --id` reports `run_not_found` for an unknown run (which
    `check` itself silently accepts). The suite asserts the flags still
    exist where Orca is installed; the fixture tests pin the waiter's own
    contract against a fake CLI. If Orca adds a real external-coordinator
    wake, retire the script rather than patch it — the skill
    `~/.claude/skills/orca-await/SKILL.md` says when it applies.

12. **Ghostty** — updates itself through Sparkle, outside brew, and 1.4
    renamed config keys (#132). Daily maintenance runs
    `ghostty +validate-config` (exit 1 on an unknown key) through the CLI
    inside the app bundle, since launchd's PATH may not include it.

13. **bat** — custom themes (Catppuccin Mocha) are read only from a binary
    cache, and a cache built by another bat version is rejected, not
    migrated: `cat` (aliased to bat) prints `[bat error] … not compatible`
    and the theme falls back. Found after 0.26.1 → 0.27.0, by the
    pre-commit suite, not by maintenance. Maintenance now compares
    `metadata.yaml`'s `bat_version` with `bat --version` and runs
    `bat cache --build` itself when they differ — the rebuild is the whole
    fix. Checking for custom files uses `find`, because `ls themes/*
    syntaxes/*` exits 1 when `syntaxes/` is empty and read as "nothing
    custom" on the machine this was written for.

14. **shellcheck** — upgrades add rules, so an unchanged script can go red:
    0.12.0's SC2337 (`printf | grep -q` under `pipefail`) failed
    `herdr-sync` and surfaced only inside an unrelated commit. Maintenance
    now runs the suite's tracked-script pass (same shebang rule, same
    `-S warning`) after the upgrades, so a new rule is reported the day it
    lands.
