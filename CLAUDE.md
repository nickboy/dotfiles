# Nick's Dotfiles — AI Assistant Instructions

Personal dotfiles managed with [yadm](https://yadm.io/) at
<https://github.com/nickboy/dotfiles.git>.

## Architecture

macOS (Apple Silicon) development environment:

- **Shell**: Zsh + Oh-My-Zsh framework + Zinit plugin manager
- **Terminals**: Ghostty, Kitty (both Catppuccin Mocha themed)
- **Multiplexer**: tmux with sesh session manager
- **Editors**: Neovim (LazyVim via bob) and Zed
- **Packages**: Homebrew at `/opt/homebrew`
- **Prompt**: Starship
- **History**: Atuin
- **Completions**: Carapace
- **Git**: delta pager, zdiff3 merge style
- **Version Control**: yadm (NOT git) for all dotfile operations

### PATH Priority

Highest first, as the live shell actually resolves it (`print -l
${(s/:/)PATH}`) — this list used to be written the other way round,
which mattered: it implied Homebrew always wins, so a stale binary in
`~/.local/bin` looked inert when it was in fact the one executing.

1. mise runtime shims (`~/.local/share/mise/installs/*/bin`) — node,
   python, go, ruby, ahead of everything
2. `~/Library/Application Support/bob/nvim-bin` (Neovim; bob's git-dev
   build moved here July 2026 — `~/.local/share/bob/nvim-bin` is the
   legacy fallback)
3. `~/.cargo/bin` (Rust)
4. `~/.local/bin` (user scripts)
5. `/opt/homebrew/bin` (Homebrew) — **last of the four**, so anything
   in `~/.local/bin` shadows a brew-installed command of the same name

Check with `which -a <cmd>` before assuming which copy runs.

## Mandatory Rules

1. **Use yadm, not git** — All dotfile operations use `yadm` commands.
   Never use `git` directly.

2. **Respect existing patterns** — Check neighboring files for conventions,
   use existing libraries/frameworks, follow established code style.

3. **Path conventions** — Homebrew is at `/opt/homebrew` (Apple Silicon).
   Use `$HOME` instead of hardcoded user paths. Scripts must be `chmod +x`.

4. **Lint-free commits** — Every commit MUST pass markdown linting.
   Run `yadm ls-files '*.md' | xargs npx markdownlint-cli` before
   any commit. Fix ALL lint errors, no exceptions. Never use
   `'**/*.md'` from `~` — it scans the entire home directory and hangs.

5. **Run tests before committing** — `bash ~/test-dotfiles.sh`.
   Enforcement is two layers: the yadm hook at
   `~/.config/yadm/hooks/pre_commit` runs the suite on `yadm commit`
   (bypassable via `--no-verify` or raw `GIT_DIR=… git commit`), and
   CI blocks on the same checks — treat CI as the authoritative gate.

6. **No AI tags in commits** — Do NOT include Claude co-author or
   AI-generated tags in commit messages.

7. **Zsh plugin loading** — Zinit manages most plugins, Oh-My-Zsh
   provides the framework. Never duplicate plugin loading between them.

8. **Neovim/Treesitter** — nvim-treesitter uses `main` branch (not
   `master`). `tree-sitter-cli` must be installed via cargo, not
   Homebrew. Run `:TSUpdate` after updating nvim-treesitter.

9. **No secrets in dotfiles** — **this repo is public; treat every
   tracked file as published.** Nothing here is semi-private, and CI
   does not verify signatures, so do not assume it will catch an
   unsigned or unwanted commit. Use `.gitignore` for sensitive files.
   The invariant on EVERY machine: credentials and identity live in
   untracked files (`~/.gitconfig`, machine ssh config), never in
   tracked ones. The specifics below describe the PERSONAL machines;
   on work machines (enterprise hosting, no 1Password) follow that
   machine's own `~/.gitconfig` instead — see
   `docs/work-machine-checklist.md`.

   Personal machines. GitHub auth goes over **SSH through the
   1Password agent** — the key lives in 1Password with no private key
   on disk, routed by `~/.ssh/config.d/10-github-1password.conf`, so
   remotes must use `git@github.com:` and not `https://`. The same
   key signs commits (`op-ssh-sign`, configured in the untracked
   `~/.gitconfig`; public keys in tracked `~/.ssh/allowed_signers`).

   The 2026-08-21 note that this was "NOT in force on the Mac mini"
   is resolved and its finding is now stale in BOTH directions,
   measured 2026-11-27. The cause was ssh include order (see the
   gotcha below), fixed in `00-defaults.conf`; `ssh -G github.com`
   now reports `identitiesonly no` and the agent key is offered and
   accepted. And the on-disk `~/.ssh/id_ed25519` that note recorded
   as working no longer authenticates at all — offered as the SOLE
   key it returns `Permission denied (publickey)`. So do not treat
   it as a fallback. What remains is that the agent must be able to
   SIGN: unattended it answers `agent refused operation`, which
   needs 1Password unlocked and the key approved on that machine.

   The COMMIT-signing half is not in force either, same date:
   `commit.gpgsign` resolves to unset and `~/.gitconfig` carries no
   `gpg.*` or `user.signingkey` at all, so dotfile commits here are
   unsigned. Paired with "CI does not verify signatures" above, that
   means nothing in the pipeline would notice.

   Two gotchas. A 1Password key must be added to GitHub as an
   **authentication** key, not only a signing key; GitHub keeps those
   lists separate, and a signing-only key still fails `git push`.
   And `IdentitiesOnly yes` makes ssh ignore agent keys — but you
   cannot fix that by writing `IdentitiesOnly no` in a later file.
   ssh takes the FIRST value it sees for each keyword and reads
   `config.d` in glob order, so `00-defaults.conf` wins and the more
   specific block loses; that inert "fix" shipped and sat unnoticed
   for three months. The exclusion has to live in the file that SETS
   the keyword: `00-defaults.conf` now uses `Host * !github.com`.
   Negate on that keyword alone — wrapping the whole `Host *` block
   in `!github.com` also strips github.com of `ControlMaster`,
   `Compression`, `ServerAlive*` and `SetEnv TERM`. Verified both
   ways with `ssh -G`, never by reading the files.

   Git Credential Manager was removed 2026-08. HTTPS remotes fail with
   "Invalid username or token" (the `osxkeychain`-cached credential is
   stale) — switch the remote to SSH rather than trying to repair the
   credential.

10. **A failed query is not a negative result** — confirm a query
    reached the right place before reading "nothing found" as "nothing
    exists". Five variants have already produced wrong conclusions
    here — the fourth while reviewing this very rule, where the wrong
    conclusion was reached and caught before it was acted on; the
    fifth during a log audit, where a shadowed command reported an
    empty system log:

    - **yadm state**: use `yadm remote -v` / `yadm status`, never bare
      `git` from `$HOME`. The bare repo lives in
      `~/.local/share/yadm/repo.git`, so `git remote -v` answers
      `fatal: not a git repository` — a query that never ran, once
      reported as "no remotes configured". Rule 1 forbids bare `git`
      for write correctness; this is the same rule for reads.
    - **Branch protection**: query `/repos/{owner}/{repo}/rulesets`.
      The older `/branches/*/protection` endpoint returns 404 for a
      branch protected by a ruleset — wrong API, not an unprotected
      branch.
    - **App usage**: `mdls kMDItemLastUsedDate` is null both for an
      app never opened AND after a Spotlight metadata reset. Judge
      "still needed?" from user data — documents, lock files,
      container contents — not from an index field. This one nearly
      uninstalled an Office install holding 150 documents.
    - **Isolated-environment probes**: a redirected environment may not
      redirect every path the program reads. `HOME=/tmp/fake ghostty
      +show-config` honours `$XDG_CONFIG_HOME` but resolves
      `~/Library/Application Support` from the REAL home, so a planted
      config there is invisible and the probe reads "not loaded" for
      any input. Test with a marker key in the real path (append,
      observe, restore, verify the checksum) rather than a fake HOME.
    - **Shadowed commands**: `log show …` can run zsh's `log`
      *builtin*, which takes no arguments — it prints `too many
      arguments` and exits **1**, but a pipeline's status is its LAST
      command's, so `| wc -l` still prints `0` and exits `0`. A
      system log holding 48,299 error/fault lines in 30 minutes read
      as "0 errors". `setopt pipefail` catches this one; use
      `/usr/bin/log` anyway. It bites Claude, not the terminal:
      `/etc/zshrc` runs `disable log`, but that file is read by
      interactive shells only and Claude's shell replays an alias
      snapshot without it — "it works when I type it" proves nothing
      here. Two aliases shadow in BOTH shells: `ls` is eza (`-t` is
      `--time <FIELD>`, so `ls -t *.log` eats the first match and
      exits 2) and `ps` is procs — `-Ao` is rejected loudly, but
      `ps aux` is taken as a *keyword filter* and exits 0 with 4 rows
      where `/bin/ps aux` gives 943. That last one is the shape to
      fear: right exit code, wrong answer. Per the PATH note above,
      `which -a <cmd>` before trusting output that looks empty.

    The repo's own state is deliberately NOT recorded here. A dated
    snapshot of mutable remote state is the cached answer this rule
    exists to warn about — it looks like it means you need not run the
    query. Check it: `gh api repos/nickboy/dotfiles/rulesets` (the
    ruleset endpoint, not `/branches/*/protection`), and `yadm remote -v`.

11. **Prove the CORRECTION landed everywhere the claim did** — rule 10
    guards a query that lied; this guards one never conceived. Grep for
    the CLAIM, not the file you met it in: docs restate facts at the
    point of use, so anything worth stating once is usually stated
    twice. Search its distinctive tokens before opening the PR, and say
    in the body what you grepped — a reviewer cannot check a search you
    only asserted.

## Skills

Detailed workflows are in `~/.claude/skills/`. Claude loads these
automatically based on context:

- **dotfiles-commit** — Yadm commit/push/PR workflow, conventional
  commits, pre-commit checklist, author config
- **dotfiles-test** — Test suite, linters (shellcheck, markdownlint,
  yamllint), CI/CD pipeline, pre-commit hook
- **dotfiles-maintenance** — Daily automation (brew, zinit, bob,
  LazyVim, treesitter), control commands, Brewfile management
- **dotfiles-editors** — Neovim/LazyVim config, treesitter details,
  bob version manager, Zed settings
- **dotfiles-shell** — Zsh/Zinit/Oh-My-Zsh architecture, tmux config,
  terminal emulators (Ghostty, Kitty), Atuin, sesh, aliases
- **hackernews-summary** — Fetch and summarize top 30 HN stories
  (full front page) in Traditional Chinese
- **macos-triage** — Diagnose a Mac that is slow, hot, or was
  force-restarted; post-mortem and steady-state playbooks, plus the
  alias/`log`-builtin traps that make queries lie
- **orca-await** — Coordinate Orca workers from a herdr/Ghostty
  session: start `orca-await <run_id>` in the background after
  `worker-start`, because Orca's wake only reaches its own panes

---

*Verify current state with `yadm status`. Check actual file contents
before making modifications.*
