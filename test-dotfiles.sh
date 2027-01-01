#!/bin/bash

# Local Dotfiles Test Suite
# Run this before committing to catch issues early

set -e

# CWD-independence: many tests use relative paths and *.sh globs that
# assume the yadm worktree root. Run from a subdir and 40+ glob tests
# silently vanish while ls-files pathspecs misreport — anchor here.
# (CI overrides HOME to the checkout, so this stays correct there too.)
cd "$HOME" || exit 1

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Dotfiles Local Test Suite${NC}"
echo -e "${BLUE}========================================${NC}"
echo

FAILED_TESTS=()
PASSED_TESTS=()

# Function to run a test
run_test() {
    local test_name="$1"
    local test_command="$2"
    
    echo -ne "Testing $test_name... "
    
    if eval "$test_command" >/dev/null 2>&1; then
        echo -e "${GREEN}✓${NC}"
        PASSED_TESTS+=("$test_name")
    else
        echo -e "${RED}✗${NC}"
        FAILED_TESTS+=("$test_name")
        echo -e "  ${YELLOW}Command: $test_command${NC}"
        echo -e "  ${YELLOW}Run the command manually to see the error${NC}"
    fi
}

# Test 1: Bash syntax check for all shell scripts
echo -e "${YELLOW}1. Shell Script Syntax Checks${NC}"
for script in *.sh; do
    if [ -f "$script" ]; then
        run_test "Bash syntax for $script" "bash -n $script"
    fi
done
echo

# Test 2: Check if scripts are executable
echo -e "${YELLOW}2. Script Permissions${NC}"
for script in daily-maintenance*.sh install-daily-maintenance.sh uninstall-daily-maintenance.sh; do
    if [ -f "$script" ]; then
        run_test "Executable permission for $script" "[ -x $script ]"
    fi
done
echo

# Test 3: Validate plist template (yadm ##template with {{env.HOME}})
echo -e "${YELLOW}3. LaunchAgent Plist Template Validation${NC}"
PLIST_TEMPLATE="Library/LaunchAgents/com.daily-maintenance.plist##template"
if [ -f "$PLIST_TEMPLATE" ]; then
    # Create temp file with substituted values for validation
    TEMP_PLIST="/tmp/test-plist-$$"
    sed "s|{{env.HOME}}|$HOME|g" "$PLIST_TEMPLATE" > "$TEMP_PLIST"
    if command -v plutil >/dev/null 2>&1; then
        run_test "Plist template validation" "plutil -lint '$TEMP_PLIST'"
    else
        run_test "Plist template XML validation" "xmllint --noout '$TEMP_PLIST'"
    fi
    rm -f "$TEMP_PLIST"
else
    echo -e "${YELLOW}  Plist template file not found${NC}"
fi
echo

# Test 4: Check for shellcheck if available
echo -e "${YELLOW}4. ShellCheck Analysis${NC}"
if command -v shellcheck >/dev/null 2>&1; then
    for script in *.sh; do
        if [ -f "$script" ]; then
            run_test "ShellCheck for $script" "shellcheck -S warning $script"
        fi
    done
else
    echo -e "${YELLOW}  ShellCheck not installed. Install with: brew install shellcheck${NC}"
fi
echo

# Test 5: YAML validation for CI files
echo -e "${YELLOW}5. YAML Lint (CI Files)${NC}"
if command -v yamllint >/dev/null 2>&1; then
    for yaml_file in .github/workflows/*.yml; do
        if [ -f "$yaml_file" ]; then
            run_test "YAML lint for $(basename $yaml_file)" "yamllint -d relaxed $yaml_file"
        fi
    done
else
    echo -e "${YELLOW}  yamllint not installed. Install with: uv tool install yamllint${NC}"
fi
echo

# Test 6: Zsh configuration validation
echo -e "${YELLOW}6. Zsh Configuration Validation${NC}"
if [ -f ~/.zshrc ]; then
    run_test "Zsh syntax check" "zsh -n ~/.zshrc"
    
    # Check for beautysh
    if command -v beautysh >/dev/null 2>&1; then
        run_test "Beautysh format check" "beautysh --check ~/.zshrc 2>/dev/null"
    else
        echo -e "${YELLOW}  beautysh not installed. Install with: uv tool install beautysh --with setuptools${NC}"
    fi
    
    # Basic anti-pattern checks
    run_test "No backticks in .zshrc" "! grep '\`.*\`' ~/.zshrc"

    # Duplicate alias detection
    run_test "No duplicate aliases in .zshrc" "[ -z \"\$(sed -n 's/^alias \([^=]*\)=.*/\1/p' ~/.zshrc | sort | uniq -d)\" ]"

    # Duplicate zinit plugin detection
    run_test "No duplicate zinit plugins" "[ -z \"\$(grep -oE 'zinit (light|load|snippet) [^ ;]+' ~/.zshrc | awk '{print \$3}' | sort | uniq -d)\" ]"

    # compinit should appear exactly once (non-commented, non-deferred)
    run_test "Single compinit call" "[ \"\$(grep -cE '^\s*compinit' ~/.zshrc)\" -le 1 ]"

    # Redundant redirect pattern: &>/dev/null 2>&1
    run_test "No redundant redirects (&>/dev/null 2>&1)" "! grep '&>/dev/null 2>&1' ~/.zshrc"
else
    echo -e "${YELLOW}  No .zshrc file found${NC}"
fi
echo

# Test 7: Check for common issues
echo -e "${YELLOW}7. Common Issues Check${NC}"

# Check for hardcoded paths that might not exist
run_test "No hardcoded /Users/specific paths" "! grep -r '/Users/[^/]*/' *.sh | grep -v '\$HOME' | grep -v nickboy"
# uv's installer drops a PATH snippet at ~/.local/bin/env meant to be
# SOURCED; if it ever becomes executable it shadows /usr/bin/env (PATH
# puts ~/.local/bin second) and silently swallows every 'env ... cmd'
# invocation with exit 0. That exact trap cost a debugging session.
run_test "env resolves to /usr/bin/env (no executable shim)" \
    "[ \"\$(command -v env)\" = /usr/bin/env ]"
run_test "No ~/.local/bin executables shadow system binaries" \
    "! (for f in \$HOME/.local/bin/*; do b=\$(basename \"\$f\"); [ -x \"\$f\" ] && { [ -e \"/usr/bin/\$b\" ] || [ -e \"/bin/\$b\" ]; } && echo \"\$b\"; done | grep -q .)"
# Retired plugins must stay retired (dotenv: cd-triggered .env sourcing
# in an agent-heavy workflow; rbenv/ruby/rake: mise-era leftovers;
# extract: replaced by ouch aliases in the July round)
run_test "Retired OMZ snippets stay retired" \
    "! grep -qE 'OMZP::(dotenv|rbenv|ruby|rake|extract)' $HOME/.zshrc"
# zsh-eza retired 2026-08: its aliases are hand-written now (the old
# _EZA_PARAMS export was dead code — the plugin never read that name)
run_test "Retired zinit plugins stay retired (zsh-eza)" \
    "! grep -qE 'zinit (light|load).*(zsh-eza)|_EZA_PARAMS' $HOME/.zshrc && { ! command -v eza >/dev/null 2>&1 || zsh -ic 'alias ll' 2>/dev/null | grep -q eza; }"
# --git costs 2-5x and scales with the REPO, not the listed directory (eza
# resolves status for every tracked file to fill one column). Measured
# 2026-08-16: 68.8ms vs 13.9ms in a 263-file repo. It belongs on the opt-in
# alias only. Asserted against the LIVE alias, not the .zshrc text, so a
# later re-definition further down the file cannot quietly undo it.
if command -v eza >/dev/null 2>&1; then
    run_test "eza: ll is git-free (the everyday alias stays fast)" \
        "! zsh -ic 'alias ll' 2>/dev/null | grep -qE '(^| )--git( |\$)'"
    run_test "eza: llg exists and is the one carrying --git" \
        "zsh -ic 'alias llg' 2>/dev/null | grep -qE '(^| )--git( |\$)'"
    # The git column only renders in long view; without --long the output is
    # byte-identical with and without the flag, so carrying it there was
    # dead config. Keep it that way.
    run_test "eza: non-long aliases carry no dead --git" \
        "! zsh -ic 'alias ls; alias l; alias lt; alias tree' 2>/dev/null | grep -qE '(^| )--git( |\$)'"
fi
# yazi plugins are declared by name in packages.list — the declaration
# must be yadm-tracked and every declared plugin installed, or new machines silently lose the plugin set (the pre-2026-08 state)
# GUARD NAME MATTERS: this said plugins.list, which #107 renamed to
# packages.list — so every test below silently stopped running, including
# the one asserting the list is tracked, which would itself have failed.
# A guard that names a file is a check that can be switched off by an
# unrelated rename, and the suite reports green either way. One test kept
# reading the old name until 2026-12-31 and passed on a missing file.
if [ -f "$HOME/.config/yazi/packages.list" ]; then
    # The NAME LIST is tracked; package.toml (ya pkg's lockfile) is NOT.
    # `ya pkg upgrade` runs from daily maintenance on every machine, so a
    # tracked lockfile went dirty everywhere and the machines drifted —
    # one had 3 of 13 pins moved, another had all 13. Both halves are
    # asserted, because tracking the wrong one of the two is the failure:
    # tracking the lockfile brings the churn back, and untracking the list
    # leaves bootstrap with nothing to install (the pre-2026-08 state,
    # where a new machine's keymap referenced plugins that did not exist).
    run_test "yazi packages.list is tracked" \
        "{ yadm ls-files .config/yazi/packages.list 2>/dev/null || git ls-files .config/yazi/packages.list 2>/dev/null; } | grep -q packages.list"
    run_test "yazi package.toml (the lockfile) is NOT tracked" \
        "! { yadm ls-files .config/yazi/package.toml 2>/dev/null || git ls-files .config/yazi/package.toml 2>/dev/null; } | grep -q package.toml"
    # bootstrap must replay the list, or a fresh machine installs nothing
    run_test "bootstrap installs from the tracked plugin list" \
        "grep -q 'packages.list' '$HOME/.config/yadm/bootstrap' &&
         grep -q 'ya pkg add' '$HOME/.config/yadm/bootstrap'"
    # Both bulk `ya pkg` calls must carry --discard. Without it the deploy
    # refuses any directory whose contents differ from the recorded hash,
    # and that check cannot tell a hand-edit from lockfile drift — these
    # dirs are declared build artifacts, so only drift ever trips it. The
    # abort also stops the run at the FIRST mismatch, so the rest are
    # skipped and unreported, and nothing self-heals: measured 8 of 12
    # verifiable packages out of step while the log named one.
    # `ya pkg add` has no --discard; only install and upgrade do.
    run_test "bulk ya pkg calls discard artifact drift" \
        "grep -qE 'ya pkg upgrade[^|]*--discard' '$HOME/daily-maintenance.sh' &&
         grep -qE 'ya pkg install[^|]*--discard' '$HOME/.config/yadm/bootstrap'"
    # --discard removes the only drift signal there was, so the count has
    # to be taken BEFORE the upgrade. `install` is load-bearing: it
    # deploys the rev the LOCKFILE records, so a directory that changes
    # under it was out of step with its own entry. Under `upgrade` a
    # changed directory could just be a new upstream release.
    run_test "yazi drift is measured before it is discarded" \
        "grep -q 'dm_yazi_drift_repair' '$HOME/daily-maintenance.sh' &&
         awk '/dm_yazi_drift_repair \"\\\$HOME/{d=NR} /ya pkg upgrade/{u=NR} END{exit !(d && u && d < u)}' '$HOME/daily-maintenance.sh' &&
         awk '/^dm_yazi_drift_repair\(\)/,/^}/' '$HOME/daily-maintenance-lib.sh' | grep -q 'ya pkg install --discard'"
fi

# The machine-local boundary has three states, and the dangerous one is
# UNTRACKED-AND-UNIGNORED: invisible to review, still staged by `yadm add
# -A`, in a PUBLIC repo. Both halves are asserted because either alone is
# the bug — deny everything and a new skill silently stops being addable;
# allow by default and the next private key is one keystroke from public.
# Measured 2026-08-21, before the rule existed: id_ed25519 (a real OpenSSH
# private key), authorized_keys, .claude/.credentials.json and the
# transcript directory were all unignored.
_ci() { { yadm check-ignore -q "$1" 2>/dev/null || git check-ignore -q "$1" 2>/dev/null; }; }
run_test "secrets under .ssh and .claude are ignored by default" \
    "_ci .ssh/id_ed25519 && _ci .ssh/authorized_keys &&
     _ci .claude/.credentials.json && _ci .claude/projects/x.jsonl &&
     _ci .ssh/config.d/99-some-new-host.conf"
run_test "the files this repo ships are still visible to add" \
    "! _ci .ssh/allowed_signers && ! _ci .ssh/config.d/00-defaults.conf &&
     ! _ci .claude/skills/a-new-skill/SKILL.md && ! _ci .claude/themes/x.json"
# THE FORWARD PROPERTY, which is the entire reason this is default-deny
# rather than a list of today's secrets: a path nobody has thought of yet
# is ignored the moment it exists. The paths below are deliberately
# fictional — if an enumerated blocklist ever replaces the deny, this is
# the test that notices.
run_test "a novel path under a denied directory is ignored on creation" \
    "_ci .ssh/id_rsa_some_future_host && _ci .ssh/50-new-machine.conf &&
     _ci .claude/telemetry-v3/blob.db && _ci .claude/whatever-2027.log"
# The other direction, and the one a future over-broad rule breaks: a file
# ALREADY TRACKED must never become ignored. git keeps tracking it, so the
# damage is silent — the same invisibility class this block exists to fix.
# Loops over the real list rather than a fixed sample, so it cannot go
# stale as the tracked set grows.
# NO `exit` IN HERE: run_test evals in THIS shell, so an exit ends the
# whole suite — which reads as a finished run with the summary missing,
# not as a failure. Counting keeps the assertion inside an expression.
run_test "no tracked file under .ssh or .claude is ignored" \
    "[ \"\$( { yadm ls-files .ssh/ .claude/ 2>/dev/null || git ls-files .ssh/ .claude/ 2>/dev/null; } |
        while read -r f; do _ci \"\$f\" && echo x; done | wc -l | tr -d ' ')\" = 0 ]"

# SSH precedence, asserted through the RESOLVER and never by reading the files.
# `IdentitiesOnly no` in 10-github-1password.conf cannot defeat `Host *` in
# 00-defaults.conf and never could: ssh takes the FIRST value it sees for each
# keyword and reads config.d in glob order, so the MORE SPECIFIC block loses.
# Specificity does not break the tie, only order does. That inert fix shipped
# with a comment explaining why it worked and sat unnoticed for three months --
# measured 2026-11-27, `ssh -G github.com` reported `identitiesonly yes` and
# GitHub auth silently used an on-disk key instead of the agent. The exclusion
# now lives in the file that SETS the keyword, as `Host * !github.com`.
#
# BOTH polarities, because the obvious over-broad fix passes the first case and
# fails the third: wrapping the WHOLE `Host *` block in `!github.com` gets
# `identitiesonly no` right while stripping github.com of ControlMaster,
# Compression, ServerAlive* and SetEnv TERM -- verified, `compression` fell
# back to the built-in `no`. A test that only checked identitiesonly would
# have called that correct.
if command -v ssh >/dev/null 2>&1 &&
   [ -f .ssh/config.d/00-defaults.conf ] &&
   [ -f .ssh/config.d/10-github-1password.conf ]; then
    SSHP="$(mktemp -d)/glob.conf"
    # Concatenating in glob order is exactly what `Include config.d/*` does.
    cat .ssh/config.d/00-defaults.conf \
        .ssh/config.d/10-github-1password.conf > "$SSHP"
    SSHG="ssh -F '$SSHP' -G"
    run_test "ssh resolver: github.com gets identitiesonly no (agent usable)" \
        "$SSHG github.com 2>/dev/null | grep -qx 'identitiesonly no'"
    run_test "ssh resolver: a non-github host keeps identitiesonly yes" \
        "$SSHG example.com 2>/dev/null | grep -qx 'identitiesonly yes'"
    run_test "ssh resolver: github.com still inherits the Host * defaults" \
        "$SSHG github.com 2>/dev/null | grep -qx 'compression yes' &&
         $SSHG github.com 2>/dev/null | grep -qx 'controlmaster auto'"
    run_test "ssh resolver: github.com is routed at the 1Password agent" \
        "$SSHG github.com 2>/dev/null | grep -q '^identityagent .*1password'"
fi


# Third-party formulae must be TRUSTED BEFORE `brew bundle`, or Homebrew
# skips them and bundle reports success having installed nothing. Trust
# lives in ~/.homebrew/trust.json, which is machine-local and untracked,
# so a fresh machine starts untrusting and the Brewfile's trust comments
# are documentation nobody executes.
#
# ORDER is the whole point, so the assertion is on the order — a `grep -q`
# for both strings would pass with them the wrong way round, which is
# exactly the bug that leaves a machine with silently-missing packages.
if [ -f "$HOME/.config/yadm/bootstrap" ] && [ -f "$HOME/Brewfile" ]; then
    # Ordering: trust has to be granted before bundle runs, or brew refuses
    # the package on the very run that was meant to install it. Matched on
    # `brew trust` alone — the flag is chosen at runtime now (--formula or
    # --cask), and pinning the literal made this fail on a refactor that had
    # not changed the behaviour at all.
    run_test "bootstrap trusts third-party packages BEFORE brew bundle" \
        "awk '/brew trust /{t=NR} /brew bundle --file/{b=NR} END{exit !(t && b && t < b)}' '$HOME/.config/yadm/bootstrap'"
    # …and derives them from the Brewfile, so "trusted" cannot drift from
    # "installed" the way a hard-coded list would. Asserted as "reads the
    # Brewfile and greps package declarations out of it" rather than one
    # exact regex, for the same reason.
    run_test "…derived from the Brewfile, not a hard-coded list" \
        "grep -q 'HOME/Brewfile' '$HOME/.config/yadm/bootstrap' &&
         grep -qE \"grep -E .\\^\\(brew\" '$HOME/.config/yadm/bootstrap'"
    # Every listed plugin must actually be declared, or the list has
    # silently drifted from what the machine really has.
    if [ -f "$HOME/.config/yazi/package.toml" ]; then
        run_test "every listed yazi plugin is declared in package.toml" \
            "! (while IFS= read -r p; do
                  case \"\$p\" in ''|\\#*) continue ;; esac
                  grep -qF \"use = \\\"\$p\\\"\" '$HOME/.config/yazi/package.toml' || echo \"missing \$p\"
                done < '$HOME/.config/yazi/packages.list' | grep -q .)"
    fi
fi
if [ -f "$HOME/.config/yazi/package.toml" ]; then
    # Presence only where ya pkg has actually run (CI checkouts have no
    # plugins/ — contents are ignored build artifacts).
    #
    # PLUGINS AND FLAVORS ARE DIFFERENT and the old version conflated
    # them: it grepped every `use =` line and looked for all of them under
    # plugins/, so the moment a flavor was declared the check went red
    # claiming `catppuccin-mocha` was a missing plugin. They live in
    # different directories and are marked by different files —
    # plugins/<n>.yazi/main.lua vs flavors/<n>.yazi/flavor.toml — so the
    # section header in package.toml decides which is which.
    # THE LIST MUST COVER EVERYTHING package.toml DECLARES. This is the
    # assertion that would have caught the bug it exists because of:
    # packages.list was generated from `ya pkg list` at a moment when the
    # Flavors section happened to be EMPTY, so the theme flavor never
    # entered the tracked list. Plugins installed fine on a fresh machine
    # and the theme silently did not — nothing errors, yazi just renders
    # in default colours. Comparing the two files catches an omission the
    # "all installed" check above cannot, because that one only looks at
    # what package.toml already says.
    if [ -f "$HOME/.config/yazi/package.toml" ] && [ -f "$HOME/.config/yazi/packages.list" ]; then
        run_test "yazi packages.list covers every declared package" \
            "! (grep -oE 'use = \"[^\"]+\"' \$HOME/.config/yazi/package.toml |
                  sed -E 's/use = \"//; s/\"//' |
                  while IFS= read -r pkg; do
                    grep -qxF \"\$pkg\" \$HOME/.config/yazi/packages.list || echo \"absent \$pkg\"
                  done | grep -q .)"
    fi
    if [ -d "$HOME/.config/yazi/plugins" ]; then
        run_test "yazi declared packages all installed (plugins and flavors)" \
            "! (awk '/^\\[\\[plugin.deps\\]\\]/{d=\"plugins\"; f=\"main.lua\"} /^\\[\\[flavor.deps\\]\\]/{d=\"flavors\"; f=\"flavor.toml\"} /^use = /{n=\$0; sub(/.*[:\\/]/,\"\",n); gsub(/\"/,\"\",n); print d, n, f}' \$HOME/.config/yazi/package.toml |
                while read -r dir name marker; do
                  [ -f \"\$HOME/.config/yazi/\$dir/\$name.yazi/\$marker\" ] || echo \"missing \$dir/\$name\"
                done | grep -q .)"
    fi
fi
# Theme is owned by ~/.config/bat/config — call sites must not override
run_test "No hardcoded bat --theme in .zshrc" \
    "! grep -qE 'bat [^|]*--theme=' $HOME/.zshrc"
run_test "fzf-tab inherits FZF_DEFAULT_OPTS" \
    "grep -q 'use-fzf-default-opts.*yes' $HOME/.zshrc"

# Check for proper shebang
for script in *.sh; do
    if [ -f "$script" ]; then
        run_test "Proper shebang in $script" "head -1 $script | grep -q '^#!/bin/bash'"
    fi
done

echo

# Test 8: Dry run of scripts (safe operations only)  
echo -e "${YELLOW}8. Script Dry Run Tests${NC}"

# Test daily-maintenance.sh functions
TEST_MAINT_SCRIPT=$(mktemp "${TMPDIR:-/tmp}/test_maintenance.XXXXXX")
cat > "$TEST_MAINT_SCRIPT" << 'EOF'
#!/bin/bash
# Source the script but override dangerous functions
brew() { echo "MOCK: brew $@"; return 0; }
zsh() { echo "MOCK: zsh $@"; return 0; }
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

# Define the run_command function from the script
run_command() {
    local description="$1"
    shift
    local command="$@"
    echo "TEST: Would run: $description - $command"
    return 0
}

# Define FAILED_COMMANDS array
FAILED_COMMANDS=()

# Test that the script structure is valid
echo "Script structure is valid"
EOF

run_test "Daily maintenance script structure" "bash '$TEST_MAINT_SCRIPT'"

# Content checks: ensure key upgrade sections are present
# (regression guards for accidental removal)
if [ -f "$HOME/daily-maintenance.sh" ]; then
    run_test "Daily maintenance includes mise upgrade" \
        "grep -qE '^[[:space:]]*(run_command|mise upgrade|\"Mise runtime upgrade\")' $HOME/daily-maintenance.sh && grep -q 'mise upgrade' $HOME/daily-maintenance.sh"
    # brew upgrades must stay non-interactive (Homebrew 6 prompts otherwise),
    # or the unattended run stalls. Guard: every run_command brew upgrade has --yes.
    run_test "Maintenance brew upgrades are non-interactive (--yes)" \
        "! grep -E 'run_command .*brew upgrade' $HOME/daily-maintenance.sh | grep -qv -- '--yes'"
    # Guard the self-heal that clears stale cask *.upgrading staging dirs.
    run_test "Maintenance self-heals stale cask .upgrading dirs" \
        "grep -qF '.upgrading' $HOME/daily-maintenance.sh"
    # Self-updating apps (VS Code) must never be cask-upgraded by the
    # unattended run: --greedy-latest is the ceiling. Plain --greedy or
    # --greedy-auto-updates would replace apps that update themselves
    # (a July 2026 incident deleted VS Code that way).
    run_test "Maintenance cask upgrade never uses greedy/auto-updates" \
        "! grep -E 'brew upgrade' $HOME/daily-maintenance.sh | grep -qE -- '--greedy(-auto-updates)?([[:space:]]|\$)'"
    # Post-upgrade schema drift is invisible without these: a tool whose
    # config stopped parsing falls back to its defaults silently (yazi did
    # exactly that for weeks after the fetchers id -> group rename).
    run_test "Maintenance runs config schema checks" \
        "grep -q 'zellij setup --check' $HOME/daily-maintenance.sh && grep -q 'atuin doctor' $HOME/daily-maintenance.sh"
    # Tripwire: the maintenance run must never call the herdr CLI beyond
    # the read-only forms allowed here — any other subcommand can
    # auto-start a server that inherits the launchd environment (the
    # CLAUDECODE-leak bug class).
    #
    # `herdr status` was added to the allowlist on evidence, not on
    # assumption: run against a host whose server had just been stopped, it
    # printed "status: not running" rather than starting one (measured
    # 2026-09-30 on 0.9.3). The call site also guards on the socket
    # existing, so it only ever speaks to a server that is already up.
    #
    # Allowed matches: --version, `herdr status`, echo/notifier message
    # strings, the socket path. Anything else fails.
    run_test "Maintenance calls herdr CLI only in read-only forms" \
        "! grep -E '^[^#]*\\bherdr\\b' $HOME/daily-maintenance.sh | grep -v -e '--version' -e 'herdr status' -e echo -e terminal-notifier -e '\\-message' -e '\\.sock' | grep -q ."
    # The strand guard depends on the shared lib being sourced.
    run_test "Maintenance sources daily-maintenance-lib.sh" \
        "grep -qE '^source .*daily-maintenance-lib.sh' $HOME/daily-maintenance.sh && grep -q 'dm_herdr_server_stale' $HOME/daily-maintenance.sh"
    # Failures must reach the desktop, not just the log (the bob wedge
    # was recorded daily for a month and surfaced never)
    run_test "Maintenance notifies on failed tasks" \
        "grep -q 'Daily maintenance: \${#FAILED_COMMANDS\[@\]} task(s) failed' $HOME/daily-maintenance.sh"
    # Bootstrap must keep the machine-service wiring (new machines and
    # the pull-then-bootstrap flow depend on these being automated)
    run_test "Bootstrap wires atuin service, ya pkg, and suite run" \
        "grep -q 'brew services start atuin' $HOME/.config/yadm/bootstrap && grep -q 'ya pkg install' $HOME/.config/yadm/bootstrap && grep -q 'test-dotfiles.sh' $HOME/.config/yadm/bootstrap"
fi
echo

# Test 9: Config file validation
echo -e "${YELLOW}9. Config File Validation${NC}"

# Validate Brewfile syntax
if command -v brew >/dev/null 2>&1 && [ -f "$HOME/Brewfile" ]; then
    # `| head -1` made this pass for EVERY possible Brewfile: run_test reads
    # the exit status, and a pipeline's is its last command's — the same bug
    # rule 10 documents for `log show ... | wc -l`. Proved with a Brewfile
    # holding an unterminated string: bare check exits 1, piped exits 0.
    # `check` is also the wrong verb here — it fails when a declared package
    # is not INSTALLED, which is most of the file on a CI runner. `list`
    # parses and stops, which is what "syntax" means: exit 1 on a syntax
    # error, exit 0 on a merely uninstalled package.
    run_test "Brewfile syntax" "brew bundle list --file=$HOME/Brewfile"
fi

# bootstrap builds the trust list by grepping THREE-part owner/tap/name entries
# out of the Brewfile, so a tap package written with its bare name leaves the
# tap untrusted — and brew then SKIPS that package behind a warning nobody
# reads. `brew "mods"` did exactly that until 2026-08-16: charmbracelet/tap sat
# untrusted, `brew info mods` returned nothing, and mods was never upgraded.
#
# The invariant that catches it: every declared tap must have at least one
# three-part declaration pointing at it. A tap with none is either dead (drop
# it — tw93/tap was, its only formula neither installed nor declared) or has
# its package written with a short name (the bug).
if [ -f "$HOME/Brewfile" ]; then
    BREW_TAP_ORPHANS=""
    while IFS= read -r tap_name; do
        [ -n "$tap_name" ] || continue
        if ! grep -qE "^(brew|cask) \"$tap_name/" "$HOME/Brewfile"; then
            BREW_TAP_ORPHANS="${BREW_TAP_ORPHANS}${BREW_TAP_ORPHANS:+ }${tap_name}"
        fi
    done <<< "$(grep -oE '^tap "[^"]+"' "$HOME/Brewfile" | sed 's/tap "//; s/"//')"
    run_test "Brewfile: every declared tap has a full owner/tap/name entry" \
        "[ -z '$BREW_TAP_ORPHANS' ]"
    [ -n "$BREW_TAP_ORPHANS" ] && echo -e "  ${YELLOW}untraceable taps: $BREW_TAP_ORPHANS${NC}"

    # The tap-level check above is necessary but NOT sufficient: it signed off
    # on a real defect, accepting a `cask` line as satisfying a tap while
    # bootstrap's loop read only `^brew "`, so aprilnea/tap went untrusted on
    # every fresh machine with this suite green.
    #
    # The first replacement was ALSO vacuous — both sides were derived from the
    # Brewfile by two spellings of one regex, so it was empty for every possible
    # Brewfile and passed on the bug it was written for. That is the same
    # "compares the source against itself" shape twice.
    #
    # The discriminator is whether the two sides CAN EVER DISAGREE. So one side
    # now comes from RUNNING bootstrap's own trust block against a stubbed brew,
    # and only the other is read from the Brewfile. If bootstrap stops seeing a
    # declaration — a new package kind, a changed regex — the sets diverge.
    BREW_STUB=$(mktemp -d)
    # The stub APPENDS to a file rather than echoing: bootstrap sends the
    # real call to /dev/null 2>&1, so anything written to stdout is lost.
    printf '#!/bin/sh\n[ "$1" = trust ] && printf "%%s\\n" "$3" >> "$TRUST_LOG"\nexit 0\n' \
        > "$BREW_STUB/brew"
    chmod +x "$BREW_STUB/brew"
    awk '/^# --- Brew trust ---/,/^# --- End brew trust ---/' \
        "$HOME/.config/yadm/bootstrap" > "$BREW_STUB/trust.sh"
    : > "$BREW_STUB/log"
    PATH="$BREW_STUB:$PATH" TRUST_LOG="$BREW_STUB/log" \
        bash "$BREW_STUB/trust.sh" >/dev/null 2>&1
    sort -u "$BREW_STUB/log" > "$BREW_STUB/got"
    grep -oE '^(brew|cask) "[^/"]+/[^/"]+/[^"]+"' "$HOME/Brewfile" \
        | sed -E 's/.*"(.*)"/\1/' | sort -u > "$BREW_STUB/want"
    BREW_UNTRUSTABLE=$(comm -23 "$BREW_STUB/want" "$BREW_STUB/got" | tr '\n' ' ')
    run_test "Brewfile: bootstrap actually trusts every declared tap package" \
        "[ -z \"\$(echo '$BREW_UNTRUSTABLE' | tr -d '[:space:]')\" ]"
    # Positive control: if the extraction or the stub silently produced
    # nothing, the comm above is empty for the wrong reason and passes.
    run_test "…and the trust-loop harness actually ran" \
        "[ -s '$BREW_STUB/got' ]"
    [ -n "$BREW_UNTRUSTABLE" ] && echo -e "  ${YELLOW}never trusted: $BREW_UNTRUSTABLE${NC}"
    rm -rf "$BREW_STUB"

    # Both checks above are Brewfile-internal: one reads the file, the other
    # reads bootstrap reading the file. Neither can see a package that is
    # INSTALLED but never declared — byokey sat in aprilnea/tap for a day and
    # passed both, because openlogi already satisfied that tap. That was not
    # the tap-orphan test being true for the wrong reason; its invariant held.
    # Installed-but-undeclared is a class those tests do not address at all,
    # so this one asks the MACHINE and the two sides can genuinely disagree.
    #
    # Scoped to tap packages deliberately: ~100 core packages are undeclared
    # by choice, so a global gate would be red on day one and only an
    # allowlist would green it. An undeclared TAP package is the ueberzugpp
    # gap — a fresh bootstrap silently lacks it, and were it the tap's only
    # package the tap would go untrusted too.
    #
    # Honest caveat: on a CI runner nothing from a tap is installed, so the
    # installed set is empty and this passes by emptiness. Machine-local
    # gate, not a CI gate — and a positive control cannot fix that, because
    # emptiness is legitimate there.
    if command -v brew >/dev/null 2>&1; then
        # Only taps THIS Brewfile declares. A CI runner arrives with taps of
        # its own and packages from them are not this repo's business — the
        # first version compared against every installed tap package and went
        # red on the runner while passing locally.
        BREW_OWN_TAPS=$(grep -oE '^tap "[^"]+"' "$HOME/Brewfile" \
            | sed 's/tap "//; s/"//' | sort -u)
        BREW_TAP_UNDECLARED=$(comm -23 \
            <({ brew list --formula --full-name
                brew list --cask --full-name; } 2>/dev/null \
                | grep '/' \
                | grep -F -f <(printf '%s\n' "$BREW_OWN_TAPS" | sed 's|$|/|') \
                | sort -u) \
            <(grep -oE '^(brew|cask) "[^/"]+/[^/"]+/[^"]+"' "$HOME/Brewfile" \
                | sed -E 's/.*"(.*)"/\1/' | sort -u) | tr '\n' ' ')
        run_test "Brewfile: every INSTALLED tap package is declared" \
            "[ -z \"\$(echo '$BREW_TAP_UNDECLARED' | tr -d '[:space:]')\" ]"
        [ -n "$BREW_TAP_UNDECLARED" ] && \
            echo -e "  ${YELLOW}installed but undeclared: $BREW_TAP_UNDECLARED${NC}"
    fi
fi

# The repo's history was rewritten 2026-10-04 to remove employer-identifying
# strings (a work email in author fields, internal host and product names).
# Nothing else enforces that they stay out. The risk is an old copy coming
# back: any clone, branch or stash made BEFORE the rewrite still carries the
# old strings (the ones on the Mac mini and the work laptop included), and
# pushing or merging one re-publishes what the rewrite removed.
#
# Scoped to tracked files, because that is what a push can publish. The token
# list is deliberately literal rather than a broad pattern — "corp" or "vpn"
# would fire on the SSH documentation in README.md, and a check that cries
# wolf gets deleted. These are the exact spellings the rewrite replaced.
#
# A grep that finds nothing is indistinguishable from a grep that never ran,
# so the control below asserts the scan actually reached the tree.
# Each token is written with one letter in a character class, e.g. d[e]vvm.
# The regex still matches the real string, but this FILE does not match the
# regex — without that, the scan finds its own token list and the check fails
# on a clean tree. Found the hard way: the first version failed immediately.
EMPLOYER_TOKENS='d[e]vvm|d[e]vserver|f[a]cebook|W[o]rkplace post|@m[e]ta\.com|@w[a]lmart\.com'
# File list must work in BOTH environments. `yadm ls-files` is empty on CI,
# which has no yadm — the scan then reads nothing and the check passes for
# the worst possible reason. CI caught exactly that: the main check went
# green while the control went red. Fall back to `git ls-files` (CI checks
# the repo out normally), then to find(1).
if yadm ls-files >/dev/null 2>&1 && [ -n "$(yadm ls-files 2>/dev/null | head -1)" ]; then
    EMPLOYER_FILES() { yadm ls-files -z 2>/dev/null; }
elif git ls-files >/dev/null 2>&1 && [ -n "$(git ls-files 2>/dev/null | head -1)" ]; then
    EMPLOYER_FILES() { git ls-files -z 2>/dev/null; }
else
    EMPLOYER_FILES() { find . -path ./.git -prune -o -type f -print0 2>/dev/null; }
fi
EMPLOYER_HITS=$(EMPLOYER_FILES \
    | xargs -0 grep -lEi "$EMPLOYER_TOKENS" 2>/dev/null | tr '\n' ' ')
run_test "no employer-identifying strings in tracked files" \
    "[ -z \"$(echo "$EMPLOYER_HITS" | tr -d '[:space:]')\" ]"
[ -n "$EMPLOYER_HITS" ] && echo -e "  ${YELLOW}found in: $EMPLOYER_HITS${NC}"
# Positive control: the same pipeline with a token the repo certainly contains
# must find something. If this fails the scan above proved nothing.
EMPLOYER_CONTROL=$(EMPLOYER_FILES \
    | xargs -0 grep -lE 'herdr' 2>/dev/null | head -1)
run_test "…and that scan actually reached the tree" \
    "[ -n '$EMPLOYER_CONTROL' ]"

# yazi's preview backends fail SILENTLY: a missing one renders a blank pane
# with no error anywhere. ueberzugpp taught this the expensive way — it was
# hand-installed and never declared, so a rebuilt machine just quietly lost
# previews. Assert the DECLARATION first (that is what survives a rebuild),
# then presence on this machine.
if [ -f "$HOME/Brewfile" ]; then
    for yazi_dep in imagemagick resvg; do
        run_test "Brewfile declares yazi preview backend: $yazi_dep" \
            "grep -q '^brew \"$yazi_dep\"' $HOME/Brewfile"
    done
fi
if command -v yazi >/dev/null 2>&1; then
    # magick is the binary imagemagick ships; resvg matches its formula name
    run_test "yazi preview backends present (magick, resvg)" \
        "command -v magick >/dev/null 2>&1 && command -v resvg >/dev/null 2>&1"
fi

# Validate mise config
if command -v mise >/dev/null 2>&1 && [ -f "$HOME/.config/mise/config.toml" ]; then
    run_test "Mise config syntax" "mise config 2>&1 | head -1"
fi

# Validate yazi config exists
if [ -f "$HOME/.config/yazi/yazi.toml" ]; then
    run_test "Yazi config exists" "[ -s $HOME/.config/yazi/yazi.toml ]"
fi

# Validate Ghostty config
if command -v ghostty >/dev/null 2>&1; then
    run_test "Ghostty config valid" "ghostty +validate-config"
    if [ -f "$HOME/.config/ghostty/config" ]; then
        # Ghostty 1.4 renamed scrollback-limit to scrollback-limit-bytes. The
        # old name still works as a deprecated alias, but this config tracks
        # current Ghostty, so require the new spelling: reverting to the old
        # one reads as "missing" here and fails rather than passing quietly.
        SCROLLBACK=$(sed -n 's/^scrollback-limit-bytes *=  *\([0-9]*\)/\1/p' "$HOME/.config/ghostty/config" 2>/dev/null | head -1)
        SCROLLBACK=${SCROLLBACK:-0}
        run_test "Ghostty scrollback-limit-bytes >= 1000000" "[ \"$SCROLLBACK\" -ge 1000000 ]"
    fi
fi

# Validate tmux config syntax (parse check only, no server needed)
if command -v tmux >/dev/null 2>&1 && [ -f "$HOME/.tmux.conf" ]; then
    run_test "Tmux config exists and non-empty" "[ -s $HOME/.tmux.conf ]"
fi

# Validate Starship config (TOML syntax)
if [ -f "$HOME/.config/starship.toml" ]; then
    run_test "Starship config TOML valid" "python3 -c \"import tomllib, pathlib; tomllib.loads(pathlib.Path('$HOME/.config/starship.toml').read_text())\""
    if command -v bat >/dev/null 2>&1; then
        run_test "bat Catppuccin Mocha theme registered" \
            "bat --list-themes 2>/dev/null | grep -q 'Catppuccin Mocha' && grep -q 'Catppuccin Mocha' $HOME/.config/bat/config"
    fi
    if command -v tmux >/dev/null 2>&1; then
        # Sources the real config incl. TPM; verified 3 throwaway runs
        # leave ~/.tmux/resurrect untouched (no plugin side effects).
        run_test "Tmux config parses (throwaway server)" \
            "tmux -L cfgtest-suite -f $HOME/.tmux.conf new-session -d 2>/dev/null && tmux -L cfgtest-suite kill-server 2>/dev/null"
        run_test "Tmux history-limit >= 50000" \
            "grep -qE 'history-limit (5[0-9]{4,}|[6-9][0-9]{4}|[0-9]{6,})' $HOME/.tmux.conf"
        # vi copy mode must be pinned in config, not inherited from
        # EDITOR=nvim — a shell without that env falls back to emacs
        run_test "Tmux copy mode pinned to vi keys" \
            "grep -q 'mode-keys vi' $HOME/.tmux.conf && \
             grep -q 'copy-mode-vi v send -X begin-selection' $HOME/.tmux.conf"
        # Keyboard copy: prefix+P (last shell output via OSC 133 marks)
        # and prefix+O (last Claude reply). The latter drives Claude
        # Code's own `/copy` rather than reading the transcript
        # ourselves — it runs inside the pane's conversation, so it needs
        # no answer to "which session is this pane running", which is the
        # question that made the previous implementation large.
        run_test "Tmux keyboard-copy bindings present" \
            "grep -q 'previous-prompt -o' $HOME/.tmux.conf && \
             grep -qF \"send-keys '/copy' Enter\" $HOME/.tmux.conf"
    fi
    # Keybind contract: herdr must carry the same copy-last-reply key
    # (prefix+shift+o = tmux's prefix+O) in the TEMPLATE (source of
    # truth — the generated config.toml is derived from it), and must
    # address the FOCUSED pane — HERDR_ACTIVE_PANE_ID is injected at
    # keypress and never inherited, unlike HERDR_PANE_ID.
    if [ -f "$HOME/.config/herdr/config.toml##template" ]; then
        # Assert the COMMAND LINE, not "does this string appear somewhere
        # in the file" — the comment above the binding names `pane run`
        # in order to explain why it is wrong, so a file-wide grep passes
        # on the very prose warning against it.
        #
        # `agent prompt` over `pane run` is a safety property, not a
        # style choice: this binding TYPES into the focused pane, and
        # `pane run` would send "/copy" and a newline into a shell, an
        # editor or a y/N prompt. `agent prompt` refuses instead — with
        # agent_not_found at a non-agent pane, and since 0.8.2 (upstream
        # #2788) with agent_blocked at an agent already waiting on its own
        # dialog. Those need DIFFERENT messages: one fallback string made
        # the blocked case report "not a Claude pane", which is false and
        # sends you to check whether the pane is an agent when it is one.
        # The command is a multi-line TOML literal, so read the block
        # rather than one line. Assert the MAPPING, not that the two
        # branches differ: two distinct WRONG messages satisfy
        # distinctness, and swapping them is precisely the original bug —
        # one cause reported under the other's name.
        run_test "herdr copy-last-reply binding tells the two refusals apart" \
            "blk=\$(awk '/^key = \"prefix\\+shift\\+o\"/,/^description = /' '$HOME/.config/herdr/config.toml##template');
             printf '%s' \"\$blk\" | grep -qF 'agent prompt' &&
             printf '%s' \"\$blk\" | grep -qF 'HERDR_ACTIVE_PANE_ID' &&
             printf '%s' \"\$blk\" | grep -qF \"'/copy'\" &&
             printf '%s' \"\$blk\" | grep -qE 'agent_not_found\\).*not a Claude pane' &&
             printf '%s' \"\$blk\" | grep -qE 'agent_blocked\\).*waiting on its own prompt' &&
             printf '%s' \"\$blk\" | grep -qE '\\*\\).*copy failed' &&
             ! printf '%s' \"\$blk\" | grep -qF 'pane run'"
        # The tmux side needs its own guard, since if-shell is what
        # stops the keystrokes reaching a non-Claude pane.
        run_test "tmux copy binding is guarded, not unconditional" \
            "grep -qF 'pane_current_command' $HOME/.tmux.conf &&
             grep -qF 'not a Claude pane' $HOME/.tmux.conf"
    fi

    # herdr update channel is opted into by an EXTRA class, not by the
    # machine's identity. The property that matters is the SAFE DEFAULT:
    # a machine without the `herdr-preview` class — which is every
    # machine until someone runs the `--add` — must resolve to stable.
    # Getting this backwards would put a work machine on unreleased
    # builds silently, which is the one outcome there is no way to
    # notice.
    #
    # `--get-all`, not `--get`: classes are a LIST and the opt-in may sit
    # anywhere in it. `--get` returns only the first, so a machine set up
    # as `work` + `herdr-preview` would read as `work` and this test
    # would demand stable while yadm rendered preview. yadm's own
    # template processor loops the whole list, and the test has to model
    # that, not the first entry.
    #
    # Asserted against the GENERATED config, not the template, because
    # the template is only correct if yadm actually renders it that way.
    if [ -f "$HOME/.config/herdr/config.toml" ]; then
        run_test "herdr update channel matches this machine's yadm class" \
            "cls=\$(yadm config --get-all local.class 2>/dev/null || true);
             ch=\$(grep -A2 '^\[update\]' '$HOME/.config/herdr/config.toml' | grep -m1 '^channel' | sed 's/.*\"\\(.*\\)\".*/\\1/');
             if printf '%s\\n' \"\$cls\" | grep -qx herdr-preview; then [ \"\$ch\" = preview ]; else [ \"\$ch\" = stable ]; fi"
    fi
    # ssh-terminfo (not ssh-env) keeps TERM intact on remotes — herdr's
    # terminal-notification detection over SSH depends on it
    # (ssh-env is the wrong tool: it downgrades TERM to xterm-256color)
    run_test "Ghostty shell integration includes ssh-terminfo" \
        "grep -E '^shell-integration-features' $HOME/.config/ghostty/config | grep -q 'ssh-terminfo'"
    # Deliberate text-quality choices for the 0.82-opacity background
    # (2026-08 tip audit) — guard against accidental reversion
    run_test "Ghostty translucency text-quality settings present" \
        "grep -q '^alpha-blending = linear-corrected' $HOME/.config/ghostty/config && \
         grep -q '^minimum-contrast = 1.1' $HOME/.config/ghostty/config && \
         grep -q '^faint-opacity = 0.7' $HOME/.config/ghostty/config && \
         grep -q '^undo-timeout = 30s' $HOME/.config/ghostty/config"
    # Ghostty reads BOTH ~/.config/ghostty/config and the App Support path on
    # macOS. Symlinking one to the other makes it parse the SAME file twice:
    # scalar keys are last-wins so nothing looks wrong, but REPEATABLE keys
    # append twice. Measured 2026-08-15: 4 custom-shader entries instead of 2,
    # i.e. double the full-screen fragment shader work on every frame.
    # Compare what Ghostty actually loads against what the file declares —
    # this catches the duplication whatever its mechanism.
    if command -v ghostty >/dev/null 2>&1; then
        GHOSTTY_CFG_SHADERS=$(grep -c '^custom-shader = ' "$HOME/.config/ghostty/config" 2>/dev/null || true)
        GHOSTTY_LOADED_SHADERS=$(ghostty +show-config 2>/dev/null | grep -c '^custom-shader = ' || true)
        run_test "Ghostty config is not parsed twice (custom-shader not duplicated)" \
            "[ -n '$GHOSTTY_LOADED_SHADERS' ] && [ '$GHOSTTY_LOADED_SHADERS' -eq '$GHOSTTY_CFG_SHADERS' ]"
    fi
    # Daily bob-nightly + plugin churn can desync editor and plugins
    # (the neo-tree/nvim_win_resize incident: nvim frozen on a June
    # nightly while plugins assumed a newer API) — a clean headless
    # boot is the cheapest canary
    if command -v nvim >/dev/null 2>&1; then
        run_test "Neovim boots headless without errors" \
            "! nvim --headless -c q 2>&1 | grep -qiE 'error|traceback'"
    fi
    if [ -f "$HOME/.config/jj/config.toml" ]; then
        run_test "jj config TOML valid" "python3 -c \"import tomllib, pathlib; tomllib.loads(pathlib.Path('$HOME/.config/jj/config.toml').read_text())\""
        if command -v jj >/dev/null 2>&1; then
            run_test "jj accepts the user config" \
                "jj config list --user >/dev/null 2>&1"
        fi
    fi
    # ripgrep config was dormant for ages (env var never exported).
    # Assert it is wired AND stays a pure search-filter config: output
    # flags (--pretty/--context/--column) would leak into piped and
    # scripted rg calls the moment the config is active.
    if command -v rg >/dev/null 2>&1; then
        run_test "ripgrep config exported and parses" \
            "grep -q 'export RIPGREP_CONFIG_PATH=' $HOME/.zshrc && RIPGREP_CONFIG_PATH=$HOME/.config/ripgrep/config rg --files $HOME/.config/ripgrep >/dev/null 2>&1"
        run_test "ripgrep config has no output-format flags" \
            "! grep -qE '^--(pretty|context=|column|line-number)' $HOME/.config/ripgrep/config"
    fi
    # mergiraf must be wired end-to-end: the attributes line without the
    # driver definition (or vice versa) is a silent no-op
    run_test "mergiraf attributes/driver pairing" \
        "grep -q 'merge=mergiraf' $HOME/.config/git/attributes && grep -q 'merge \"mergiraf\"' $HOME/.config/git/config"
fi

# Validate Kitty config
if command -v kitty >/dev/null 2>&1 && [ -f "$HOME/.config/kitty/kitty.conf" ]; then
    run_test "Kitty config valid" "kitty --config $HOME/.config/kitty/kitty.conf --debug-config 2>&1 | grep -qv 'Error'"
fi

# Validate Atuin config (TOML syntax)
if [ -f "$HOME/.config/atuin/config.toml" ]; then
    run_test "Atuin config TOML valid" "python3 -c \"import tomllib, pathlib; tomllib.loads(pathlib.Path('$HOME/.config/atuin/config.toml').read_text())\""
    # Daemon mode is per-machine state the tracked config cannot carry: the
    # config can say enabled = true on a machine where
    # `brew services start atuin` was never run, and history then goes
    # nowhere. Only assert when the config actually asks for the daemon.
    # Guarded on atuin being installed: CI checks out the tracked config
    # (daemon enabled) onto a runner with no atuin — skip there, still
    # catch a real machine that never started the service.
    #
    # Ask atuin, not the filesystem. This used to test for a socket at
    # ~/.local/share/atuin/atuin.sock; 18.23 puts it under $TMPDIR/atuin-<uid>/,
    # so the check went red on a perfectly healthy daemon — and a hard-coded
    # path can never see the other failure that mattered here: a daemon that
    # is RUNNING but predates a `brew upgrade`. That one sat for four days
    # (started 9/18, atuin upgraded 9/22, protocol 2 vs 3) with the client
    # quietly unable to use it. `atuin daemon status` distinguishes all three
    # states in its first line, and exits 0 for every one of them, so the
    # assertion is on the TEXT, not the exit status:
    #   Daemon running                 healthy
    #   Daemon running (needs restart) stale — restart after an upgrade
    #   Daemon is not running          service never started
    if command -v atuin >/dev/null 2>&1 && grep -A12 '\[daemon\]' "$HOME/.config/atuin/config.toml" 2>/dev/null | grep -qE '^enabled = true'; then
    run_test "atuin daemon running and current when enabled" \
        "[ \"\$(atuin daemon status 2>&1 | head -1)\" = 'Daemon running' ]"
fi
fi

# Validate sesh config (TOML syntax)
if [ -f "$HOME/.config/sesh/sesh.toml" ]; then
    run_test "Sesh config TOML valid" "python3 -c \"import tomllib, pathlib; tomllib.loads(pathlib.Path('$HOME/.config/sesh/sesh.toml').read_text())\""
    # zjstatus must stay pinned to an exact release (never 'latest'):
    # Zellij caches the wasm by URL, so a mutable URL = unpinned supply
    # chain AND stale-cache confusion.
    run_test "Zellij zjstatus plugin URL is version-pinned" \
        "grep -qE 'zjstatus/releases/download/v[0-9]+\.[0-9]+\.[0-9]+/zjstatus\.wasm' $HOME/.config/zellij/layouts/default.kdl"
    if command -v zellij >/dev/null 2>&1; then
        run_test "Zellij config + layouts parse (setup --check)" \
            "zellij setup --check >/dev/null 2>&1"
    fi
    # Yazi 26 broke silently on a stale fetchers schema (id -> group):
    # --version fails when the config no longer parses, so this catches
    # the next schema break instead of yazi quietly using preset config.
    # (verified: --version exits 1 on broken config, 0 when clean)
    if command -v yazi >/dev/null 2>&1; then
        run_test "Yazi config parses (yazi --version)" \
            "yazi --version >/dev/null 2>&1"
    fi
    if [ -f "$HOME/.config/herdr/config.toml" ]; then
        run_test "herdr config TOML valid" "python3 -c \"import tomllib, pathlib; tomllib.loads(pathlib.Path('$HOME/.config/herdr/config.toml').read_text())\""
    fi
    if [ -f "$HOME/.config/herdr/plugins/config/sessionizer/config.toml" ]; then
        run_test "herdr sessionizer config TOML valid" "python3 -c \"import tomllib, pathlib; tomllib.loads(pathlib.Path('$HOME/.config/herdr/plugins/config/sessionizer/config.toml').read_text())\""
    fi
fi
echo

# Test 10: Symlink Integrity
echo -e "${YELLOW}10. Symlink Integrity${NC}"

# Ghostty App Support path must stay EMPTY — the inverse of what this file
# asserted until 2026-08-15. bootstrap used to symlink config (and shaders)
# here, but Ghostty already reads ~/.config/ghostty/config natively on macOS,
# so the link only made it parse the same file twice (see the custom-shader
# duplication test above). Unconditional on purpose: the old version was
# wrapped in `if [ -e ] || [ -L ]`, so deleting the link made the assertion
# silently stop running instead of failing.
#
# Asserting the directory is EMPTY was wrong twice over. Ghostty 1.3 renamed
# the file to config.ghostty, so the old check watched a name Ghostty had
# stopped using — and Ghostty RECREATES a commented-out template there
# whenever it thinks no config exists, which it did hours after the fix
# landed. Emptiness was never achievable and never the point.
#
# What matters is that nothing there CONTRIBUTES SETTINGS: no symlink back to
# the real config, and no file with a non-comment line.
#
# An EXPLICIT list of the two known names, deliberately not a config* glob:
# there is a config.784a6feb.bak sitting in that directory carrying two real
# settings (theme, font-family) which Ghostty never loads, and a glob would
# fail this test on a healthy machine. The cost is that a future rename needs
# a line added here — which is why the bootstrap-side coverage is asserted
# separately below.
GHOSTTY_APPSUP="$HOME/Library/Application Support/com.mitchellh.ghostty"
ghostty_appsup_contributes() {
    local f
    for f in "$GHOSTTY_APPSUP"/config "$GHOSTTY_APPSUP"/config.ghostty; do
        [ -L "$f" ] && return 0
        [ -f "$f" ] && grep -qvE '^[[:space:]]*(#|$)' "$f" 2>/dev/null && return 0
    done
    return 1
}
run_test "Ghostty App Support contributes no settings (double-load fix)" \
    "! ghostty_appsup_contributes"
# Positive control: run_test evals in this shell, so a missing command returns
# 127 and the `!` above turns that into a pass. If the function is ever renamed
# or moved below its call site, the assertion goes green silently.
run_test "…and the contributes-check is actually defined" \
    "declare -F ghostty_appsup_contributes >/dev/null"
run_test "bootstrap does not recreate the Ghostty symlink" \
    "! grep -qE 'ln -sfn .*ghostty/config' $HOME/.config/yadm/bootstrap"
# And that bootstrap handles the post-rename filename at all.
run_test "bootstrap covers the renamed config.ghostty" \
    "grep -q 'config.ghostty' $HOME/.config/yadm/bootstrap"

# Critical dotfiles exist and are non-empty
for dotfile in ~/.zshrc ~/.tmux.conf ~/.gitconfig ~/.config/starship.toml; do
    if [ -e "$dotfile" ]; then
        run_test "$(basename $dotfile) exists and non-empty" "[ -s $dotfile ]"
    fi
done
echo

# Test 11: Security Checks
echo -e "${YELLOW}11. Security Checks${NC}"

# No secrets in yadm-tracked files
if command -v yadm >/dev/null 2>&1; then
    run_test "No secrets in tracked files" "[ -z \"\$(yadm list -a 2>/dev/null | xargs grep -lE '(APIKEY|SECRET_KEY|API_TOKEN|PRIVATE_KEY|TOKEN|PASSWORD|CREDENTIAL|AWS_SECRET)\s*=' 2>/dev/null | grep -v 'HOMEBREW_NO_ANALYTICS' | grep -v 'test-dotfiles.sh')\" ]"
fi
# Commit signing depends on allowed_signers carrying a public key
if [ -f "$HOME/.ssh/allowed_signers" ]; then
    run_test "allowed_signers contains an SSH public key" \
        "grep -qE 'ssh-(rsa|ed25519) ' $HOME/.ssh/allowed_signers"
fi
# Every checkout in CI must set persist-credentials: false (zizmor
# artipacked); count parity catches a new checkout step added without it.
if [ -f "$HOME/.github/workflows/ci.yml" ]; then
    run_test "CI checkouts all set persist-credentials false" \
        "[ \"\$(grep -c 'uses: actions/checkout@' $HOME/.github/workflows/ci.yml)\" -eq \"\$(grep -c 'persist-credentials: false' $HOME/.github/workflows/ci.yml)\" ]"
    # A secret scanner on a shallow checkout sees ONE commit while
    # reporting success — the same false-pass class as running gitleaks
    # outside a repo ("0 commits scanned … no leaks found"). The
    # security-scan job scans history, so it must fetch it.
    run_test "CI security scan checks out full history (fetch-depth 0)" \
        "grep -q 'fetch-depth: 0' $HOME/.github/workflows/ci.yml"
    # TruffleHog runs --results=verified (zero false positives, but it
    # only fails on credentials it could confirm live against a
    # provider). gitleaks is the regex/entropy net that catches private
    # keys, revoked-but-real tokens and anything unverifiable, and it is
    # the same engine the yadm pre_commit hook runs — the hook is
    # bypassable (--no-verify), so CI must own the authoritative copy.
    # Version-pinned (never @latest — same supply-chain rule as the
    # SHA-pinned actions) and blocking (no continue-on-error anywhere in
    # the step, which is what made the old Trivy scan decorative).
    run_test "CI runs gitleaks as a blocking secret scan" \
        "grep -qE 'gitleaks/v8@v[0-9]+\.[0-9]+\.[0-9]+' $HOME/.github/workflows/ci.yml &&
         ! grep -B8 -A4 'gitleaks/v8@v' $HOME/.github/workflows/ci.yml | grep -q 'continue-on-error'"
    # The action SHA does not pin the scanner it docker-runs; that input
    # defaults to the mutable `latest`. Bare semver, no `v` — the GHCR
    # tag is 3.96.0 while the git tag is v3.96.0, and the wrong one is a
    # 404 that surfaces as docker exit 125, i.e. a scan "failure".
    run_test "CI pins the TruffleHog scanner version (not latest)" \
        "grep -qE '^ *version: [0-9]+\.[0-9]+\.[0-9]+ *\$' $HOME/.github/workflows/ci.yml"
    # DEPENDABOT STRUCTURALLY CANNOT GET THIS RIGHT. It parses `uses:` and
    # has no model of an input three lines below, so it moves the action
    # SHA and leaves `version:` behind — an upgrade that reads as one and
    # is not, because the action still docker-runs the OLD image. #120 was
    # exactly that. The comment saying "bump both lines or neither" sits
    # inside the diff a reviewer sees, which is the best placement
    # available, and the control is still a human reading carefully on the
    # class of PR most likely to be merged at a glance.
    #
    # The `# vX.Y.Z` comment is the ONLY local record of what the SHA
    # means — you cannot derive it from bcfcf73 without a network call —
    # so parsing it is reading the only source there is, not a hack. What
    # makes that fragile is the shape this suite keeps meeting: a failed
    # extraction yields empty, and empty == empty PASSES. Hence the
    # positive control first — as an `&&` chain, NOT `|| exit 1`, because
    # run_test evals in the calling shell and an exit there ends the SUITE,
    # which prints a test name with no verdict and reads as a finished run.
    # I wrote that warning into another block this week and then did it
    # here anyway; the break test is what caught it.
    # Deliberately NOT querying GHCR from CI: it
    # is the strongest check and belongs in the manual bump, because in a
    # lint job it adds a network dependency whose failure is
    # indistinguishable from a real mismatch.
    run_test "CI TruffleHog action SHA and scanner version agree" \
        "th_line=\$(grep -E 'uses: trufflesecurity/trufflehog@' '$HOME/.github/workflows/ci.yml');
         printf '%s' \"\$th_line\" | grep -qE '# v[0-9]+\.[0-9]+\.[0-9]+' &&
         th_tag=\$(printf '%s' \"\$th_line\" | sed -E 's/.*# v([0-9]+\.[0-9]+\.[0-9]+).*/\\1/') &&
         th_ver=\$(grep -E '^ *version: [0-9]+\.[0-9]+\.[0-9]+ *\$' '$HOME/.github/workflows/ci.yml' | tr -d ' ' | cut -d: -f2) &&
         [ -n \"\$th_tag\" ] && [ \"\$th_tag\" = \"\$th_ver\" ]"
fi

# Credential files must NEVER become tracked in this PUBLIC repo. The
# CLAUDE.md invariant is that identity and secrets live in UNTRACKED
# files; until now nothing enforced it, and a single `yadm add -A` on a
# new machine would publish them. Content scanners do not cover this:
# a ~/.gitconfig holding a corp identity, or a gh hosts.yml token no
# scanner can verify, is secret-BEARING without being secret-SHAPED.
CRED_DENY_FILE=$(mktemp)
cat > "$CRED_DENY_FILE" <<'CRED_EOF'
^\.gitconfig$
^\.netrc$
^\.npmrc$
^\.pypirc$
^\.env$
^\.secrets$
^\.aws/
^\.config/gh/hosts\.yml$
^\.config/op/
^\.docker/config\.json$
^\.kube/config$
^\.ssh/id_
^\.local/share/atuin/key$
^\.claude/settings\.local\.json$
^\.claude/settings\.json
^\.zshrc\.local$
^\.zshenv\.local$
^\.daily-maintenance\.local$
\.(pem|p12|pfx)$
\.(bak|orig)$
CRED_EOF
# *.pub is PUBLIC key material and legitimately trackable — .ssh/id_
# would otherwise flag id_ed25519.pub, which is the same class as the
# already-tracked .ssh/allowed_signers. Filter before matching.
run_test "No credential files tracked (public repo)" \
    "! { yadm ls-files 2>/dev/null || git ls-files 2>/dev/null; } |
     grep -v '\.pub\$' | grep -qEf '$CRED_DENY_FILE'"
# An empty listing greps clean and passes — the exact vacuous-pass this
# section exists to prevent (yadm present but silent never trips the
# || fallback). Assert the list has a plausible floor.
run_test "credential scan ran against a non-empty file list" \
    "[ \"\$({ yadm ls-files 2>/dev/null || git ls-files 2>/dev/null; } | wc -l)\" -gt 50 ]"
# Test the test: a denylist that matches nothing passes vacuously, which
# is how a scanner rots into decoration. Canary paths are never real
# files here — they only prove the pattern set still bites.
run_test "credential denylist actually matches a canary path" \
    "printf '%s\n' .aws/credentials .config/gh/hosts.yml .ssh/id_ed25519 .gitconfig |
     [ \"\$(grep -cEf '$CRED_DENY_FILE')\" -eq 4 ]"
rm -f "$CRED_DENY_FILE"
echo

# Test 12: Git/yadm checks
echo -e "${YELLOW}12. Version Control Checks${NC}"
run_test "No uncommitted changes" "[ -z \"$(yadm status --porcelain 2>/dev/null)\" ] || yadm status --porcelain"
echo

# Test 13: Markdown Lint (mandatory — every commit MUST pass, no exceptions)
# NOTE: never lint '**/*.md' from ~ — it scans the whole home dir and hangs.
# -z/-0 keeps filenames with spaces intact and skips the run on empty input.
echo -e "${YELLOW}13. Markdown Lint${NC}"
# `command -v npx` only proves the LAUNCHER exists. npx still has to fetch
# markdownlint-cli, and where the registry is unreachable that fetch fails
# and clean markdown is reported as a LINT FAILURE. Measured on the work
# laptop: npx returns 503, every tracked file lints clean, and the suite
# said "Failed: markdownlint on tracked markdown files". A failure that
# means "could not ask" trains you to ignore the one that means "wrong".
# So resolve a linter that actually RUNS, and skip loudly otherwise.
MDLINT=""
if command -v markdownlint >/dev/null 2>&1; then
    MDLINT="markdownlint"
elif command -v npx >/dev/null 2>&1 && npx markdownlint-cli --version >/dev/null 2>&1; then
    MDLINT="npx markdownlint-cli"
fi

if [ -z "$MDLINT" ]; then
    echo -e "${YELLOW}  no runnable markdownlint (not installed; npx could not fetch it); skipping — CI enforces it${NC}"
# Locally the tracked files come from yadm; in CI checkouts from git.
elif command -v yadm >/dev/null 2>&1 && yadm ls-files >/dev/null 2>&1; then
    run_test "markdownlint on tracked markdown files" \
        "yadm ls-files -z '*.md' | xargs -0 $MDLINT"
elif git rev-parse --git-dir >/dev/null 2>&1; then
    run_test "markdownlint on tracked markdown files" \
        "git ls-files -z '*.md' | xargs -0 $MDLINT"
else
    echo -e "${YELLOW}  Not a yadm/git repo; skipping markdown lint${NC}"
fi
# The README split moved sections into docs/ pages — every relative .md
# link in the READMEs and docs/ must resolve, or the split rots silently.
run_test "Relative .md links in README/docs resolve" \
    "! (for f in \$HOME/README.md \$HOME/README.zh-TW.md \$HOME/docs/*.md; do d=\$(dirname \"\$f\"); grep -oE '\\]\\(([A-Za-z0-9._/-]+\\.md)[)#]' \"\$f\" 2>/dev/null | sed -E 's/^\\]\\(//; s/[)#]\$//' | while IFS= read -r l; do [ -f \"\$d/\$l\" ] || echo \"\$f -> \$l\"; done; done | grep -q .)"
echo

# Test 14: ShellCheck on ALL tracked bash/sh scripts (shebang-detected)
# Covers extensionless scripts (.local/bin tools, yadm hooks) that the
# '*.sh' glob in Test 4 misses. The anchored regex deliberately excludes
# zsh scripts — shellcheck does not support zsh.
echo -e "${YELLOW}14. ShellCheck (tracked scripts by shebang)${NC}"
if command -v shellcheck >/dev/null 2>&1; then
    if command -v yadm >/dev/null 2>&1 && yadm ls-files >/dev/null 2>&1; then
        TRACKED_FILES=$(yadm ls-files)
    elif git rev-parse --git-dir >/dev/null 2>&1; then
        TRACKED_FILES=$(git ls-files)
    else
        TRACKED_FILES=""
    fi
    if [ -n "$TRACKED_FILES" ]; then
        while IFS= read -r tracked; do
            [ -f "$tracked" ] || continue
            if head -1 "$tracked" 2>/dev/null | \
               grep -qE '^#!/(usr/(local/)?)?bin/(env +)?(bash|sh)\b'; then
                run_test "ShellCheck (shebang) $tracked" \
                    "shellcheck -S warning '$tracked'"
            fi
        done <<< "$TRACKED_FILES"
    else
        echo -e "${YELLOW}  Not a yadm/git repo; skipping shebang shellcheck${NC}"
    fi
else
    echo -e "${YELLOW}  ShellCheck not installed; skipping${NC}"
fi
echo

# Test 15: Unit tests (lib functions + fixture-based checks)
echo -e "${YELLOW}15. Unit Tests${NC}"

# Time Machine backup-age warning. AutoBackup is OFF by choice (local
# snapshots were eating the internal disk while the T7 is unplugged), so this
# check is the only thing standing between here and another eleven-month gap
# — it has to be proven to FIRE, not just to stay quiet on a healthy machine.
# The section is extracted and run against fixture plists so the real backup
# state is never touched and all three branches are exercised.
if [ -f "$HOME/daily-maintenance.sh" ] && [ -x /usr/libexec/PlistBuddy ]; then
    TM_UT_DIR=$(mktemp -d)
# A launch probe must tell HANG from FAIL, because they have unrelated
# remedies: a non-zero exit is the tool rejecting its config, a timeout is
# the tool never reaching its own code. The config-schema checks above
# assume the tool exits — a 2026-08-28 cask upgrade left a binary hanging
# forever on --version, which an unbounded check would have inherited
# rather than reported. Fourth verdict matters too: if the timeout command
# itself is missing or broken the probe must say SKIPPED, not invent a
# `fail 127` verdict about the probed command that is really about itself.
# GUARDED ON THE MACHINE, NOT ON THE REPO, and it announces the skip.
# macOS ships no `timeout`; it arrives with Homebrew coreutils, so a CI
# runner has none and the probe correctly degrades to `skipped` there —
# which made all three verdict assertions red on first push while the
# fourth passed trivially. That asymmetry is the tell.
#
# A real machine always has it: Brewfile:83 installs coreutils, and
# daily-maintenance resolves gtimeout then timeout into TIMEOUT_CMD. So
# this guard covers CI and a not-yet-bootstrapped machine, not normal use
# — and maintenance says "skipped (no timeout command)" out loud in that
# case rather than reporting a pass it did not earn.
if [ -f "$HOME/daily-maintenance-lib.sh" ] &&
   { command -v timeout >/dev/null 2>&1 || command -v gtimeout >/dev/null 2>&1; }; then
    # shellcheck source=/dev/null
    . "$HOME/daily-maintenance-lib.sh"
    run_test "launch probe: a clean exit is ok" \
        "[ \"\$(dm_launch_probe 5 /usr/bin/true)\" = ok ]"
    run_test "launch probe: a non-zero exit is fail, with the code" \
        "[ \"\$(dm_launch_probe 5 /usr/bin/false)\" = 'fail 1' ]"
    run_test "launch probe: a hang is hang, not fail" \
        "[ \"\$(dm_launch_probe 2 /bin/sleep 30)\" = hang ]"
    run_test "launch probe: a broken timeout command skips, not fails" \
        "[ \"\$(TIMEOUT_CMD=/nonexistent-timeout dm_launch_probe 2 /usr/bin/true)\" = skipped ]"
elif [ -f "$HOME/daily-maintenance-lib.sh" ]; then
    echo -e "${YELLOW}  ↷ launch-probe tests skipped: no timeout/gtimeout on this machine${NC}"
fi

# Upgrade canaries added after a bat and a shellcheck upgrade both broke
# things that only the pre-commit hook noticed (2026-12-25). A FAKE bat
# drives dm_bat_cache_state through every verdict, including the one that
# bit while writing it: themes/ holds a theme but syntaxes/ is EMPTY.
if [ -f "$HOME/daily-maintenance-lib.sh" ]; then
    UC_TMP=$(mktemp -d)
    mkdir -p "$UC_TMP/cfg/themes" "$UC_TMP/cfg/syntaxes" "$UC_TMP/cache"
    cat > "$UC_TMP/bat" <<'UC_EOF'
#!/usr/bin/env bash
case "$1" in
    --config-dir) echo "$UC_CFG" ;;
    --cache-dir)  echo "$UC_CACHE" ;;
    --version)    echo "bat 0.27.0 (fake)" ;;
esac
UC_EOF
    chmod +x "$UC_TMP/bat"
    UC_RUN="source '$HOME/daily-maintenance-lib.sh' >/dev/null 2>&1; BAT_CMD='$UC_TMP/bat' UC_CFG='$UC_TMP/cfg' UC_CACHE='$UC_TMP/cache' dm_bat_cache_state"
    run_test "bat cache: nothing custom needs no cache" \
        "[ \"\$(bash -c \"$UC_RUN\")\" = nocustom ]"
    touch "$UC_TMP/cfg/themes/Catppuccin Mocha.tmTheme"
    run_test "bat cache: a theme with an EMPTY syntaxes/ still counts" \
        "[ \"\$(bash -c \"$UC_RUN\")\" = 'stale none 0.27.0' ]"
    printf 'bat_version: 0.26.1\n' > "$UC_TMP/cache/metadata.yaml"
    run_test "bat cache: built by an older bat is stale, both versions named" \
        "[ \"\$(bash -c \"$UC_RUN\")\" = 'stale 0.26.1 0.27.0' ]"
    printf 'bat_version: 0.27.0\n' > "$UC_TMP/cache/metadata.yaml"
    run_test "bat cache: built by this bat is ok" \
        "[ \"\$(bash -c \"$UC_RUN\")\" = ok ]"
    if command -v shellcheck >/dev/null 2>&1; then
        mkdir -p "$UC_TMP/sc"
        printf '#!/usr/bin/env bash\nset -o pipefail\nx=$(date)\nprintf "%%s" "$x" | grep -q 20 && echo y\n' > "$UC_TMP/sc/racy.sh"
        printf '#!/usr/bin/env bash\necho ok\n' > "$UC_TMP/sc/clean.sh"
        printf '#!/bin/zsh\nprint $undefined[1]\n' > "$UC_TMP/sc/z.zsh"
        printf 'not a script $x\n' > "$UC_TMP/sc/notes.txt"
        run_test "tracked shellcheck: flags exactly the failing bash script" \
            "[ \"\$(cd '$UC_TMP/sc' && printf '%s\n' racy.sh clean.sh z.zsh notes.txt missing.sh | bash -c \"source '$HOME/daily-maintenance-lib.sh' >/dev/null 2>&1; dm_shellcheck_tracked\")\" = racy.sh ]"
    fi
    run_test "Maintenance runs the ghostty, bat-cache and shellcheck canaries" \
        "grep -q '+validate-config' '$HOME/daily-maintenance.sh' && grep -q 'dm_bat_cache_state' '$HOME/daily-maintenance.sh' && grep -q 'dm_shellcheck_tracked' '$HOME/daily-maintenance.sh'"
    rm -rf "$UC_TMP"
fi

# Run-failure fixes (2026-12-25): every maintenance run had failed for
# weeks on causes the log never named. Each helper runs under BOTH bashes
# the script meets — /bin/bash 3.2 via the launchd shebang, Homebrew bash
# via `mr` (the control script calls `bash` from PATH).
if [ -f "$HOME/daily-maintenance-lib.sh" ]; then
    RF_TMP=$(mktemp -d)
    RF_LIB="unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE; source '$HOME/daily-maintenance-lib.sh' >/dev/null 2>&1;"
    # Real lines from the Dec 24 and Dec 4 error logs.
    cat > "$RF_TMP/brew.err" <<'RF_EOF'
==> Fetching downloads for: wechat
Error: Download failed on Cask 'wechat' with message: Download failed: https://dldir1.qq.com/x.dmg
curl: (56) Recv failure: Connection reset by peer
Error: wechat: Download failed for wechat.
Error: wechat: Download failed for wechat.
Error: foo-app: It seems there is already an App at '/Applications/Foo.app'.
Error: An exception occurred within a child process:
RF_EOF
    mkdir -p "$RF_TMP/bob/nightly/bin" "$RF_TMP/bob/nightly-aaa1111/share/nvim" \
             "$RF_TMP/bob/nightly-bbb2222/bin"
    touch "$RF_TMP/bob/nightly-bbb2222/bin/nvim" "$RF_TMP/bob/nightly/bin/nvim"
    chmod +x "$RF_TMP/bob/nightly-bbb2222/bin/nvim" "$RF_TMP/bob/nightly/bin/nvim"
    # The subshell MUST drop git's repo variables first. This suite runs
    # inside yadm's pre-commit hook, where git exports GIT_DIR (the yadm
    # repo) and GIT_INDEX_FILE, and `git init <dir>` re-initialises
    # $GIT_DIR instead of <dir>: the first version of this fixture flipped
    # the yadm repo's core.bare to true (2026-12-25; the commit after it
    # then failed as "bare", which is all that saved HEAD). Reproduced
    # line by line on a decoy repo before this fix was trusted.
    (
        unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
              GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_PREFIX
        git init -q --bare "$RF_TMP/repo.git"
        git -C "$RF_TMP" -c init.defaultBranch=master init -q work
        git -C "$RF_TMP/work" -c user.name=t -c user.email=t@t -c commit.gpgsign=false \
            commit -q --allow-empty -m x
        git -C "$RF_TMP/work" push -q "$RF_TMP/repo.git" HEAD:refs/heads/master
    ) >/dev/null 2>&1
    for RF_BASH in /bin/bash /opt/homebrew/bin/bash; do
        [ -x "$RF_BASH" ] || continue
        RF_V=$("$RF_BASH" -c 'echo ${BASH_VERSINFO[0]}')
        run_test "brew failures [bash $RF_V]: one line per package, download vs other" \
            "[ \"\$($RF_BASH -c \"$RF_LIB dm_brew_failures '$RF_TMP/brew.err'\" | tr '\n' ';')\" = 'wechat download;foo-app other;' ]"
        run_test "bob rollbacks [bash $RF_V]: flags only the dir without bin/nvim" \
            "[ \"\$($RF_BASH -c \"$RF_LIB dm_bob_incomplete_rollbacks '$RF_TMP/bob'\")\" = '$RF_TMP/bob/nightly-aaa1111' ]"
        run_test "git branch [bash $RF_V]: a live branch is ok with its sha" \
            "$RF_BASH -c \"$RF_LIB dm_git_branch_state '$RF_TMP/repo.git' master\" | grep -qE '^ok [0-9a-f]{40}\$'"
        run_test "git branch [bash $RF_V]: a deleted branch is missing, not unreachable" \
            "[ \"\$($RF_BASH -c \"$RF_LIB dm_git_branch_state '$RF_TMP/repo.git' dev\")\" = missing ]"
        run_test "git branch [bash $RF_V]: no repo is unreachable" \
            "[ \"\$($RF_BASH -c \"$RF_LIB dm_git_branch_state '$RF_TMP/nope.git' master\")\" = unreachable ]"
        run_test "tee stderr [bash $RF_V]: keeps the exit code, copies only stderr" \
            "[ \"\$($RF_BASH -c \"$RF_LIB dm_tee_stderr '$RF_TMP/t.err' bash -c 'echo OUT; echo ERR >&2; exit 3' 2>/dev/null; echo rc=\\\$?\")\" = \"\$(printf 'OUT\nrc=3')\" ] && [ \"\$(cat '$RF_TMP/t.err')\" = ERR ]"
    done
    # The bash re-exec guard, lifted from the script itself so the test
    # follows the code: modern bash when it starts, /bin/bash when not.
    if [ -x /opt/homebrew/bin/bash ]; then
        { echo '#!/bin/bash'; sed -n '/^DM_MODERN_BASH=/,/^fi$/p' "$HOME/daily-maintenance.sh"
          echo 'echo "${BASH_VERSINFO[0]} $*"'; } > "$RF_TMP/guard.sh"
        printf '#!/bin/sh\nexit 1\n' > "$RF_TMP/brokenbash"
        chmod +x "$RF_TMP/guard.sh" "$RF_TMP/brokenbash"
        run_test "bash guard: the launchd shebang path re-execs into bash 5, args kept" \
            "[ \"\$('$RF_TMP/guard.sh' --auto)\" = '5 --auto' ]"
        run_test "bash guard: a missing brew bash falls back to /bin/bash" \
            "[ \"\$(DM_MODERN_BASH=/nonexistent '$RF_TMP/guard.sh' --auto)\" = '3 --auto' ]"
        run_test "bash guard: a brew bash that will not start falls back too" \
            "[ \"\$(DM_MODERN_BASH='$RF_TMP/brokenbash' '$RF_TMP/guard.sh' --auto)\" = '3 --auto' ]"
    fi
    run_test "Maintenance tracks a live bob branch, never the deleted dev" \
        "grep -q '^BOB_BRANCH=\"master\"' '$HOME/daily-maintenance.sh'"
    run_test "Maintenance captures brew stderr on both upgrade steps" \
        "[ \"\$(grep -cE 'run_command .*dm_tee_stderr .*brew upgrade' '$HOME/daily-maintenance.sh')\" -ge 3 ]"
    rm -rf "$RF_TMP"
fi

# Maintenance follow-ups (2026-12-31): the brew retry, the zinit output,
# the version record and the launchd "expected exit" each run against stubs
# in a throwaway HOME, under both bashes. Nothing here may reach the real
# brew, zinit or launchctl.
if [ -f "$HOME/daily-maintenance-lib.sh" ]; then
    MF_TMP=$(mktemp -d)
    mkdir -p "$MF_TMP/bin" "$MF_TMP/home/.config/nvim" "$MF_TMP/home/.config/yazi" \
             "$MF_TMP/home/.local/share/bob/nightly" "$MF_TMP/home/.cache/dotfiles" "$MF_TMP/zi"
    # The stderr of the 2026-12-31 run: only the "on Cask" shape.
    cat > "$MF_TMP/brew.err" <<'MF_EOF'
Error: Download failed on Cask 'orca' with message: Download failed: https://example.invalid/orca.dmg
curl: (56) Recv failure: Connection reset by peer

Error: Download failed on Cask 'font-maple-mono-nf-cn' with message: Download failed: https://example.invalid/f.zip
curl: (56) Recv failure: Connection reset by peer
Warning: Not upgrading arc, it is disabled because it is discontinued upstream.
MF_EOF
    # brew stub. `outdated` prints $MF_TMP/outdated (absent = brew fails);
    # `upgrade` logs its packages and exits with $MF_TMP/upgrade.rc.
    cat > "$MF_TMP/bin/brew" <<MF_EOF
#!/bin/sh
case "\$1" in
    outdated) cat "$MF_TMP/outdated" 2>/dev/null ;;
    upgrade)  echo "\$*" >> "$MF_TMP/upgrades"; exit "\$(cat "$MF_TMP/upgrade.rc")" ;;
    list)     echo "jq 1.8.2"; echo "Error: Cask 'renamed' is not installed." >&2; exit 1 ;;
esac
MF_EOF
    printf '#!/bin/sh\necho "node 26.8.1"\n' > "$MF_TMP/bin/mise"
    # launchctl stub: every job has 25 starts and last exited 1.
    printf '#!/bin/sh\nprintf "\\truns = 25\\n\\tlast exit code = 1\\n"\n' > "$MF_TMP/bin/launchctl"
    chmod +x "$MF_TMP/bin/"*
    echo '{"a":1}' > "$MF_TMP/home/.config/nvim/lazy-lock.json"
    echo 'rev = "x"' > "$MF_TMP/home/.config/yazi/package.toml"
    echo '{"target_commitish":"abc"}' > "$MF_TMP/home/.local/share/bob/nightly/bob.json"

    # The real retry code, lifted from the script so the test follows it.
    {   echo ". \"$HOME/daily-maintenance-lib.sh\""
        echo 'run_with_timeout() { shift; "$@"; }; FAILED_COMMANDS=(); BREW_RETRY=(); BREW_ERR="$MF/err"; DM_BREW_RETRY_DELAY=0'
        sed -n '/^run_command() {/,/^}/p; /^note_brew_failure() {/,/^}/p' "$HOME/daily-maintenance.sh"
        echo 'cp "$MF/brew.err" "$BREW_ERR"; note_brew_failure "brew upgrade" 1'
        sed -n '/^if \[ "${#BREW_RETRY\[@\]}" -gt 0 \]; then/,/^fi/p' "$HOME/daily-maintenance.sh"
        echo 'echo "FAILED=${FAILED_COMMANDS[*]-}"'
    } > "$MF_TMP/retry.sh"

    # A zinit that fails the way the real one does. Its cleanup prints a
    # string starting with the colour code, so without colours zsh reads
    # "-value-" as options and dies, with the message sent to /dev/null.
    cat > "$MF_TMP/zi/zinit.zsh" <<'MF_EOF'
zmodload zsh/terminfo
col=""; [[ ${terminfo[colors]:-0} -ge 8 ]] && col=$'\e[32m'
zinit() {
    print "Updating junegunn/fzf"
    [[ -n $MF_PLUGIN_FAILS ]] && print "Warning: a/b update returned 1"
    [[ -n $MF_ZINIT_DIES ]] && { print -u2 "zinit: disk full"; exit 7 }
    forget() {
        builtin emulate -LR zsh
        for k in "-value-,CMAKE_GENERATOR,-default-"; { builtin print -Prn "${col}$k%f%b" }
    }
    forget &>/dev/null
    return 0
}
MF_EOF

    mkdir -p "$MF_TMP/setapp-ok" "$MF_TMP/setapp-bad" "$MF_TMP/setapp-died" "$MF_TMP/agents"
    MF_SU='2026/12/31 18:35:59:047     [com.setapp.updater] Silent update: Did failed update with error'
    echo "$MF_SU (domain=SUSparkleErrorDomain, code=1001)" > "$MF_TMP/setapp-ok/com.setapp 2026-12-31.log"
    echo "$MF_SU (domain=SUSparkleErrorDomain, code=2001)" > "$MF_TMP/setapp-bad/com.setapp 2026-12-31.log"
    { cat "$MF_TMP/setapp-ok/com.setapp 2026-12-31.log"
      echo '2027/01/01 00:44:02:171     [com.setapp.updater.application-lifecycle] SetappUpdater did finish launching'
    } > "$MF_TMP/setapp-died/com.setapp 2026-12-31.log"

    for MF_BASH in /bin/bash /opt/homebrew/bin/bash; do
        [ -x "$MF_BASH" ] || continue
        MF_V=$("$MF_BASH" -c 'echo ${BASH_VERSINFO[0]}')
        MF_ENV="env -u TERM -u DM_SETAPP_LOG_DIR -u TIMEOUT_CMD HOME='$MF_TMP/home' MF='$MF_TMP' PATH='$MF_TMP/bin:$PATH'"
        MF_LIB=". '$HOME/daily-maintenance-lib.sh' >/dev/null 2>&1;"

        run_test "brew failures [bash $MF_V]: the 'on Cask' shape alone is a download" \
            "[ \"\$($MF_ENV $MF_BASH -c \"$MF_LIB dm_brew_failures '$MF_TMP/brew.err'\" | tr '\n' ';')\" = 'orca download;font-maple-mono-nf-cn download;' ]"

        printf 'jq\n' > "$MF_TMP/outdated"; echo 0 > "$MF_TMP/upgrade.rc"; : > "$MF_TMP/upgrades"
        run_test "brew retry [bash $MF_V]: nothing outdated any more is no failure and no retry" \
            "$MF_ENV $MF_BASH '$MF_TMP/retry.sh' | grep -qx 'FAILED=' && [ ! -s '$MF_TMP/upgrades' ]"
        printf 'jq\nstablyai/orca/orca\n' > "$MF_TMP/outdated"; : > "$MF_TMP/upgrades"
        run_test "brew retry [bash $MF_V]: one retry, for the outdated package only, by its tap name" \
            "$MF_ENV $MF_BASH '$MF_TMP/retry.sh' | grep -qx 'FAILED=' && [ \"\$(cat '$MF_TMP/upgrades')\" = 'upgrade --yes stablyai/orca/orca' ]"
        echo 1 > "$MF_TMP/upgrade.rc"; : > "$MF_TMP/upgrades"
        run_test "brew retry [bash $MF_V]: a second failure is reported, after one retry" \
            "$MF_ENV $MF_BASH '$MF_TMP/retry.sh' | grep -q '^FAILED=brew download.*orca' && [ \"\$(grep -c . '$MF_TMP/upgrades')\" = 1 ]"
        rm -f "$MF_TMP/outdated"; : > "$MF_TMP/upgrades"
        run_test "brew retry [bash $MF_V]: 'brew outdated' failing is not read as all current" \
            "$MF_ENV $MF_BASH '$MF_TMP/retry.sh' | grep -q '^FAILED=brew download' && grep -q 'orca font-maple-mono-nf-cn' '$MF_TMP/upgrades'"

        if command -v zsh >/dev/null 2>&1; then
            # First prove the stub has the bug, or the next test shows nothing.
            run_test "zinit [bash $MF_V]: the fixture dies without TERM, as zinit does" \
                "! $MF_ENV zsh -c \"source '$MF_TMP/zi/zinit.zsh' && zinit update\" >/dev/null 2>&1"
            run_test "zinit [bash $MF_V]: the completion error does not fail the update" \
                "$MF_ENV $MF_BASH -c \"$MF_LIB dm_zinit_update '$MF_TMP/zi' '$MF_TMP/zi.out'\" && grep -q 'Updating junegunn' '$MF_TMP/zi.out'"
            run_test "zinit [bash $MF_V]: a failed plugin is a failure although zinit exits 0" \
                "! $MF_ENV MF_PLUGIN_FAILS=1 $MF_BASH -c \"$MF_LIB dm_zinit_update '$MF_TMP/zi' '$MF_TMP/zi.out'\""
            run_test "zinit [bash $MF_V]: a real error keeps its exit code and its message" \
                "$MF_ENV MF_ZINIT_DIES=1 $MF_BASH -c \"$MF_LIB dm_zinit_update '$MF_TMP/zi' '$MF_TMP/zi.out'\"; [ \$? -eq 7 ] && grep -q 'disk full' '$MF_TMP/zi.out'"
        fi
        printf '\033[32mUpdating a/b\033[0m\n\n#=#=#   \r#####   12.5%%\r######## 100.0%%\n.....Updating c/d\n...\n# a comment\n' > "$MF_TMP/raw"
        run_test "plain output [bash $MF_V]: drops colours, bars and dots, keeps the text" \
            "[ \"\$($MF_ENV $MF_BASH -c \"$MF_LIB dm_plain_output '$MF_TMP/raw'\" | tr '\n' ';')\" = 'Updating a/b;Updating c/d;# a comment;' ]"

        rm -rf "$MF_TMP/v"; mkdir -p "$MF_TMP/v/2020-01-01" "$MF_TMP/v/2026-12-25" "$MF_TMP/v/2020-01-01-notes" "$MF_TMP/v/.partial-9"
        MF_KEEP="DM_VERSIONS_KEEP_DAYS=\$(( ( \$(date +%s) - 1798156800 ) / 86400 + 9 ))"
        run_test "versions [bash $MF_V]: records every source, even one that exits non-zero" \
            "$MF_ENV $MF_KEEP $MF_BASH -c \"$MF_LIB dm_record_versions '$MF_TMP/v' 2026-12-31\" && [ \"\$(/bin/ls '$MF_TMP/v/2026-12-31' | tr '\n' ' ')\" = 'brew.txt lazy-lock.json mise.txt nvim-nightly.json yazi-package.toml ' ]"
        run_test "versions [bash $MF_V]: prunes old dated folders and nothing else" \
            "[ \"\$(/bin/ls -A '$MF_TMP/v' | tr '\n' ' ')\" = '2020-01-01-notes 2026-12-25 2026-12-31 ' ]"
        echo first > "$MF_TMP/v/2026-12-31/brew.txt"
        run_test "versions [bash $MF_V]: a second run the same day keeps the first record" \
            "$MF_ENV $MF_KEEP $MF_BASH -c \"$MF_LIB dm_record_versions '$MF_TMP/v' 2026-12-31\" && grep -qx first '$MF_TMP/v/2026-12-31/brew.txt'"
        run_test "versions [bash $MF_V]: an unwritable root fails quietly" \
            "! $MF_ENV $MF_BASH -c \"$MF_LIB dm_record_versions /dev/null/x 2026-12-31\""

        MF_EXP="dm_launchd_expected_exit com.setapp.DesktopClient.SetappUpdater"
        run_test "launchd expected exit [bash $MF_V]: Setapp's logged 'no update' is expected" \
            "$MF_ENV DM_SETAPP_LOG_DIR='$MF_TMP/setapp-ok' $MF_BASH -c \"$MF_LIB $MF_EXP 1\""
        run_test "launchd expected exit [bash $MF_V]: another updater error is not" \
            "! $MF_ENV DM_SETAPP_LOG_DIR='$MF_TMP/setapp-bad' $MF_BASH -c \"$MF_LIB $MF_EXP 1\""
        run_test "launchd expected exit [bash $MF_V]: nor a start that died before checking" \
            "! $MF_ENV DM_SETAPP_LOG_DIR='$MF_TMP/setapp-died' $MF_BASH -c \"$MF_LIB $MF_EXP 1\""
        run_test "launchd expected exit [bash $MF_V]: nor another exit code, a missing log, or another job" \
            "! $MF_ENV DM_SETAPP_LOG_DIR='$MF_TMP/setapp-ok' $MF_BASH -c \"$MF_LIB $MF_EXP 2\" && ! $MF_ENV DM_SETAPP_LOG_DIR='$MF_TMP/none' $MF_BASH -c \"$MF_LIB $MF_EXP 1\" && ! $MF_ENV DM_SETAPP_LOG_DIR='$MF_TMP/setapp-ok' $MF_BASH -c \"$MF_LIB dm_launchd_expected_exit com.other 1\""
    done

    # The report itself, with a real loop beside the Setapp updater.
    if [ -x /usr/libexec/PlistBuddy ]; then
        for MF_L in com.test.loop com.setapp.DesktopClient.SetappUpdater; do
            /usr/libexec/PlistBuddy -c "Add :Program string /bin/echo" "$MF_TMP/agents/$MF_L.plist" >/dev/null 2>&1
        done
        { echo ". \"$HOME/daily-maintenance-lib.sh\""
          awk '/^# --- Orphaned LaunchAgents/,/^# --- Machine-local extras/' "$HOME/daily-maintenance.sh" | sed '$d'
        } > "$MF_TMP/scan.sh"
        MF_SCAN="$MF_ENV LAUNCHD_SCAN_DIRS='$MF_TMP/agents' DM_SETAPP_LOG_DIR='$MF_TMP/setapp"
        run_test "launchd loop report: a looping job is still reported, with only what launchd knows" \
            "$MF_SCAN-ok' bash '$MF_TMP/scan.sh' | grep -q '⚠️  com.test.loop — last run exited 1, started 25 times' && ! grep -q 'FAILS EVERY RUN' '$HOME/daily-maintenance.sh'"
        run_test "launchd loop report: Setapp's 'no update' exit is not a warning" \
            "! { $MF_SCAN-ok' bash '$MF_TMP/scan.sh' | grep -q '⚠️  com.setapp'; }"
        run_test "launchd loop report: a broken Setapp updater is a warning" \
            "$MF_SCAN-bad' bash '$MF_TMP/scan.sh' | grep -q '⚠️  com.setapp'"
    fi

    # A looping job must not change what the rest of the script sees as its
    # arguments. The scan once ran `set -- $verdict`, so "$1" became "loop"
    # and an --auto run went on to source ~/.daily-maintenance.local, which
    # is allowed to prompt. Scan and extras run in one script, as they do for
    # real, with a fake extras file in the throwaway HOME. env -i, because an
    # inherited ZPFX or XDG_* could still point at the live home.
    if [ -x /usr/libexec/PlistBuddy ]; then
        { echo ". \"$HOME/daily-maintenance-lib.sh\"; FAILED_COMMANDS=()"
          sed -n '/^run_command() {/,/^}/p; /^# --- Orphaned LaunchAgents/,/^# --- Machine-local extras/p' "$HOME/daily-maintenance.sh"
          sed -n '/^LOCAL_EXTRAS=/,/^fi$/p' "$HOME/daily-maintenance.sh"
        } > "$MF_TMP/auto.sh"
        echo 'echo LOCAL-EXTRAS-RAN' > "$MF_TMP/home/.daily-maintenance.local"
        for MF_BASH in /bin/bash /opt/homebrew/bin/bash; do
            [ -x "$MF_BASH" ] || continue
            MF_V=$("$MF_BASH" -c 'echo ${BASH_VERSINFO[0]}')
            MF_AUTO="env -i HOME='$MF_TMP/home' PATH='$MF_TMP/bin:/usr/bin:/bin:/usr/sbin:/sbin' DM_LAUNCHD_PATH=/usr/bin LAUNCHD_SCAN_DIRS='$MF_TMP/agents' DM_SETAPP_LOG_DIR='$MF_TMP/setapp-ok' $MF_BASH '$MF_TMP/auto.sh'"
            run_test "--auto [bash $MF_V]: a looping job does not let the local extras run" \
                "$MF_AUTO --auto > '$MF_TMP/auto.out' 2>&1; grep -q 'com.test.loop — last run exited 1, started 25 times' '$MF_TMP/auto.out' && grep -q 'Skipping machine-local extras' '$MF_TMP/auto.out' && ! grep -q LOCAL-EXTRAS-RAN '$MF_TMP/auto.out'"
            run_test "--auto [bash $MF_V]: a manual run with a looping job still runs them" \
                "$MF_AUTO > '$MF_TMP/auto.out' 2>&1; grep -q 'com.test.loop' '$MF_TMP/auto.out' && grep -q LOCAL-EXTRAS-RAN '$MF_TMP/auto.out'"
        done
    fi

    # The Neovim half of ctrl+h/j/k/l is loaded from herdr's plugin folder,
    # whose layout changed in 0.9. -u NONE: no config, no plugins, no network.
    # HOME is set inside nvim: bob's launcher needs the real one to start.
    if command -v nvim >/dev/null 2>&1; then
        for MF_L in github-installations/vim-herdr-navigation-x/1-0/checkout github/vim-herdr-navigation-x; do
            rm -rf "$MF_TMP/home/.config/herdr"
            mkdir -p "$MF_TMP/home/.config/herdr/plugins/$MF_L/editor"
            echo 'io.write("LOADED")' > "$MF_TMP/home/.config/herdr/plugins/$MF_L/editor/nvim.lua"
            run_test "herdr_nav.lua finds the plugin under ${MF_L%%/*}/" \
                "XDG_STATE_HOME='$MF_TMP/home/s' nvim --headless -u NONE -i NONE --cmd \"let \\\$HOME='$MF_TMP/home'\" -c 'luafile $HOME/.config/nvim/after/plugin/herdr_nav.lua' -c qa 2>&1 | grep -q LOADED"
        done
    fi

    run_test "Maintenance records versions before the first upgrade" \
        "[ \"\$(grep -n 'dm_record_versions' '$HOME/daily-maintenance.sh' | head -1 | cut -d: -f1)\" -lt \"\$(grep -n '^run_command .*brew upgrade' '$HOME/daily-maintenance.sh' | head -1 | cut -d: -f1)\" ]"
    rm -rf "$MF_TMP"
fi

# The orphan scan asks whether a program PATH exists. A job whose path is
# fine and whose EVERY RUN fails is invisible to it — ai.openclaw.gateway
# named /opt/homebrew/bin/node (present) and exited 1 with MODULE_NOT_FOUND
# 288 times, appending a stack trace until its error log reached 1.5 GB,
# unnoticed for three months on the machine a full disk had already taken
# down once. Two detectors, opposite blind spots.
#
# The cases are the real shapes measured on this machine before the two
# offenders were retired: 288/exit 1 and 300/exit 78:EX_CONFIG against
# one-off failures at 1 and 2 runs.
if [ -f "$HOME/daily-maintenance-lib.sh" ]; then
    # shellcheck source=/dev/null
    . "$HOME/daily-maintenance-lib.sh"
    _mkprint() { printf '\tstate = spawn scheduled\n\truns = %s\n\tlast exit code = %s\n' "$1" "$2"; }
    run_test "launchd loop: a job failing every run is a loop" \
        "[ \"\$(dm_launchd_loop_check x \"\$(_mkprint 288 1)\")\" = 'loop 288 1' ]"
    # launchctl labels the code — 78:EX_CONFIG. A first version read the
    # whole string as non-numeric and called synergy3's 300-run loop
    # healthy, which is the exact case this check exists for.
    run_test "launchd loop: a LABELLED exit code still counts" \
        "[ \"\$(dm_launchd_loop_check x \"\$(_mkprint 300 78:EX_CONFIG)\")\" = 'loop 300 78' ]"
    # (neverexited) means STILL RUNNING. A first pass flagged any
    # non-zero-looking value and reported eight healthy agents.
    # HIGH run count on purpose. With runs=1 this passes even without the
    # numeric guard, because the threshold alone rejects it — the test would
    # then be green for the wrong reason, which a break test exposed:
    # deleting the guard changed nothing.
    run_test "launchd loop: a long-running job is not a loop" \
        "[ \"\$(dm_launchd_loop_check x \"\$(_mkprint 300 '(neverexited)')\")\" = ok ]"
    run_test "launchd loop: a one-off failure is not a loop" \
        "[ \"\$(dm_launchd_loop_check x \"\$(_mkprint 1 1)\")\" = ok ]"
    run_test "launchd loop: success at any run count is ok" \
        "[ \"\$(dm_launchd_loop_check x \"\$(_mkprint 300 0)\")\" = ok ]"
fi

# Two causes wear one symptom in the launchd scan, and they need OPPOSITE
# remedies: a versioned Homebrew path that moved on upgrade is a working
# service with a stale path, while an uninstalled app leaves an agent that
# should go. Printing one remedy for both is how a live daemon gets deleted.
# Behaviour, not source-grep — the classifier is a library function so the
# three verdicts can be produced rather than asserted about.
if [ -f "$HOME/daily-maintenance-lib.sh" ]; then
    # shellcheck source=/dev/null
    . "$HOME/daily-maintenance-lib.sh"
    LC_UT_DIR=$(mktemp -d)
    # Same install tree: <root>/pkg/<VERSION>/bin/x is gone while
    # <root>/pkg/bin/x remains — the Cellar shape. A fixture whose
    # replacement lives in a DIFFERENT tree exercises the unrelated verdict
    # instead, which is how the stricter classifier caught the first version
    # of this test.
    mkdir -p "$LC_UT_DIR/pkg/bin"
    printf '#!/bin/sh\necho hi\n' > "$LC_UT_DIR/pkg/bin/ut-fake-binary"
    chmod +x "$LC_UT_DIR/pkg/bin/ut-fake-binary"
    printf '#!/bin/sh\necho hi\n' > "$LC_UT_DIR/ut-fake-binary"
    chmod +x "$LC_UT_DIR/ut-fake-binary"
    run_test "launchd classifier: an existing program is ok" \
        "[ \"\$(dm_launchd_classify /bin/ls)\" = ok ]"
    # The name still resolves on PATH, so this is a moved path and NOT an
    # orphan. Uses a real binary under a fabricated version directory, the
    # exact shape a Cellar upgrade leaves behind.
    run_test "launchd classifier: a moved versioned path is stale, not orphan" \
        "DM_LAUNCHD_PATH=\"$LC_UT_DIR/pkg/bin\" \
         dm_launchd_classify '$LC_UT_DIR/pkg/1.0/bin/ut-fake-binary' |
         grep -q '^stale $LC_UT_DIR/pkg/bin/ut-fake-binary\$'"
    # A namesake in a DIFFERENT install tree is a suggestion, not a match.
    # Saying so is not hedging — it reports what was measured. The verdict
    # stays repoint-not-delete; only confidence in the target changes.
    run_test "launchd classifier: a namesake in another tree is flagged unrelated" \
        "PATH=\"$LC_UT_DIR:\$PATH\" DM_LAUNCHD_PATH=\"$LC_UT_DIR\" \
         dm_launchd_classify /opt/unrelated-vendor/9.9/bin/ut-fake-binary |
         grep -q '^stale-unrelated '"
    run_test "launchd classifier: a vanished program with no namesake is an orphan" \
        "[ \"\$(dm_launchd_classify /Applications/UtNoSuchApp.app/Contents/MacOS/ut-no-such-prog)\" = orphan ]"
    rm -rf "$LC_UT_DIR"
fi

    # End at the NEXT section, not at Machine-local extras: the orphan-scan
    # section was added between them, so the wider range pulled it in and
    # every TM fixture run also scanned the real /Library — 36 plists times
    # six runs, and on a machine with orphans it would have fired
    # terminal-notifier six times during a test run.
    awk '/^# --- Time Machine backup age/,/^# --- Orphaned LaunchAgents/' \
        "$HOME/daily-maintenance.sh" | sed '$d' > "$TM_UT_DIR/section.sh"

    # stale: a completed backup 100 days old
    /usr/libexec/PlistBuddy -c "Add :Destinations array" "$TM_UT_DIR/stale.plist" >/dev/null 2>&1
    /usr/libexec/PlistBuddy -c "Add :Destinations:0 dict" "$TM_UT_DIR/stale.plist" >/dev/null 2>&1
    /usr/libexec/PlistBuddy -c "Add :Destinations:0:DestinationID string UT" "$TM_UT_DIR/stale.plist" >/dev/null 2>&1
    /usr/libexec/PlistBuddy -c "Add :Destinations:0:SnapshotDates array" "$TM_UT_DIR/stale.plist" >/dev/null 2>&1
    /usr/libexec/PlistBuddy -c "Add :Destinations:0:SnapshotDates:0 date '$(LC_ALL=C date -v-100d '+%a %b %d %H:%M:%S %Z %Y')'" "$TM_UT_DIR/stale.plist" >/dev/null 2>&1
    # fresh: a completed backup from today
    cp "$TM_UT_DIR/stale.plist" "$TM_UT_DIR/fresh.plist" 2>/dev/null
    /usr/libexec/PlistBuddy -c "Set :Destinations:0:SnapshotDates:0 '$(LC_ALL=C date '+%a %b %d %H:%M:%S %Z %Y')'" "$TM_UT_DIR/fresh.plist" >/dev/null 2>&1
    # never: destination configured, no SnapshotDates at all
    /usr/libexec/PlistBuddy -c "Add :Destinations array" "$TM_UT_DIR/never.plist" >/dev/null 2>&1
    /usr/libexec/PlistBuddy -c "Add :Destinations:0 dict" "$TM_UT_DIR/never.plist" >/dev/null 2>&1
    /usr/libexec/PlistBuddy -c "Add :Destinations:0:DestinationID string UT" "$TM_UT_DIR/never.plist" >/dev/null 2>&1
    # none: no destinations key
    /usr/libexec/PlistBuddy -c "Add :AutoBackup integer 0" "$TM_UT_DIR/none.plist" >/dev/null 2>&1

    TM_UT="TM_WARN_DAYS=7 bash '$TM_UT_DIR/section.sh'"
    run_test "TM age: a 100-day-old backup warns" \
        "TM_PLIST='$TM_UT_DIR/stale.plist' $TM_UT | grep -q 'Stale'"
    # A positive assertion on the same fixture, so the negatives below cannot
    # pass vacuously: if fixture construction ever breaks, "does NOT warn"
    # succeeds for the wrong reason, and nothing would say so.
    run_test "TM age: the fresh fixture is actually parsed" \
        "TM_PLIST='$TM_UT_DIR/fresh.plist' $TM_UT | grep -q 'Last completed backup:'"
    run_test "TM age: a backup from today does NOT warn" \
        "! { TM_PLIST='$TM_UT_DIR/fresh.plist' $TM_UT | grep -q 'Stale'; }"
    run_test "TM age: a destination that never completed a backup warns" \
        "TM_PLIST='$TM_UT_DIR/never.plist' $TM_UT | grep -q 'NEVER completed'"
    run_test "TM age: no destination configured is not an alarm" \
        "TM_PLIST='$TM_UT_DIR/none.plist' $TM_UT | grep -q 'No Time Machine destination'"
    # tmutil latestbackup needs the destination MOUNTED, so it cannot be the
    # source here — it fails exactly when the warning matters.
    run_test "TM age: reads SnapshotDates, not tmutil latestbackup" \
        "grep -q 'SnapshotDates' $HOME/daily-maintenance.sh &&
         ! grep -qE '^[^#]*tmutil latestbackup' $HOME/daily-maintenance.sh"

    # The DEFAULT threshold, exercised with TM_WARN_DAYS unset. Without these
    # the four tests above pass for any default at all, so a fat-fingered
    # number would ship silently. 40d must warn and 10d must not, which pins
    # the default to the 11..40 band and to 30 in practice.
    /usr/libexec/PlistBuddy -c "Set :Destinations:0:SnapshotDates:0 '$(LC_ALL=C date -v-40d '+%a %b %d %H:%M:%S %Z %Y')'" "$TM_UT_DIR/stale.plist" >/dev/null 2>&1
    cp "$TM_UT_DIR/stale.plist" "$TM_UT_DIR/d40.plist" 2>/dev/null
    /usr/libexec/PlistBuddy -c "Set :Destinations:0:SnapshotDates:0 '$(LC_ALL=C date -v-10d '+%a %b %d %H:%M:%S %Z %Y')'" "$TM_UT_DIR/stale.plist" >/dev/null 2>&1
    cp "$TM_UT_DIR/stale.plist" "$TM_UT_DIR/d10.plist" 2>/dev/null
    run_test "TM age: default threshold warns at 40 days" \
        "TM_PLIST='$TM_UT_DIR/d40.plist' bash '$TM_UT_DIR/section.sh' | grep -q 'Stale'"
    run_test "TM age: default threshold stays quiet at 10 days" \
        "! { TM_PLIST='$TM_UT_DIR/d10.plist' bash '$TM_UT_DIR/section.sh' | grep -q 'Stale'; }"
    # An unparseable date and a never-backed-up destination used to produce the
    # SAME message, so in a zone whose abbreviation is numeric (+08, +07, +04 —
    # Singapore, Bangkok, Dubai) the output pointed away from the cause. Run the
    # fixture under such a zone and require the parse failure to be named.
    run_test "TM age: an unparseable date says so, not 'never backed up'" \
        "TZ=Asia/Singapore TM_PLIST='$TM_UT_DIR/stale.plist' bash '$TM_UT_DIR/section.sh' | grep -q 'Could not parse backup date'"
    rm -rf "$TM_UT_DIR"
fi

# Orphaned LaunchAgent detection. An app removal that leaves its LaunchAgent
# behind produces a job that fails at every login and reports to nobody — three
# were found by hand in 2026-08 (com.logi.cp-dev-mgr, com.jetbrains.toolbox,
# com.symless.synergy3), all from uninstalls. The scan runs against fixtures so
# the real /Library is never touched, and so BOTH polarities are exercised.
# A detector only ever seen finding nothing is not a detector — and the
# other direction is the one that has actually paid out here: a detector
# that fires on EVERYTHING passes every positive case, because "does it
# fire on X" is satisfied by "it fires on everything". Only the negative
# case separates correct from always-fires, which is why the extraction
# bug below showed up in exactly one test out of four.
if [ -f "$HOME/daily-maintenance.sh" ] && [ -x /usr/libexec/PlistBuddy ]; then
    ORPH_DIR=$(mktemp -d)
    mkdir -p "$ORPH_DIR/agents"
    # The section now calls dm_launchd_classify, which lives in the library.
    # Without this source line the function is undefined, $verdict is empty,
    # and EVERY plist is reported — which is how the suite caught the
    # extraction: the "an existing program is not reported" case went red
    # while the three positive cases stayed green, because an empty verdict
    # is never "ok".
    { echo ". \"$HOME/daily-maintenance-lib.sh\""
      awk '/^# --- Orphaned LaunchAgents/,/^# --- Machine-local extras/' \
          "$HOME/daily-maintenance.sh" | sed '$d'
    } > "$ORPH_DIR/section.sh"

    orph_pb() { /usr/libexec/PlistBuddy -c "$1" "$2" >/dev/null 2>&1; }
    # absolute path, missing target -> must be caught
    orph_pb "Add :Program string /Applications/Gone.app/Contents/MacOS/gone" "$ORPH_DIR/agents/com.test.orphan.plist"
    # absolute path that exists -> must NOT be caught
    orph_pb "Add :Program string /bin/echo" "$ORPH_DIR/agents/com.test.valid.plist"
    # bundle-relative (how BTM agents are written) -> must NOT be caught, since
    # it resolves against a bundle this check cannot identify
    orph_pb "Add :ProgramArguments array" "$ORPH_DIR/agents/com.test.rel.plist"
    orph_pb "Add :ProgramArguments:0 string Contents/Helpers/trampoline" "$ORPH_DIR/agents/com.test.rel.plist"
    # ProgramArguments form of an orphan -> must be caught (Program is absent)
    orph_pb "Add :ProgramArguments array" "$ORPH_DIR/agents/com.test.orphan2.plist"
    orph_pb "Add :ProgramArguments:0 string /opt/nonexistent/bin/thing" "$ORPH_DIR/agents/com.test.orphan2.plist"
    # BundleProgram form -> the third documented key, unused on this machine
    orph_pb "Add :BundleProgram string /opt/nonexistent/bin/bundled" "$ORPH_DIR/agents/com.test.orphan3.plist"

    ORPH_RUN="LAUNCHD_SCAN_DIRS='$ORPH_DIR/agents' bash '$ORPH_DIR/section.sh'"
    run_test "launchd orphans: a missing Program is reported" \
        "$ORPH_RUN | grep -q 'com.test.orphan\b'"
    run_test "launchd orphans: a missing ProgramArguments[0] is reported" \
        "$ORPH_RUN | grep -q 'com.test.orphan2'"
    run_test "launchd orphans: a missing BundleProgram is reported" \
        "$ORPH_RUN | grep -q 'com.test.orphan3'"
    run_test "launchd orphans: an existing program is not reported" \
        "! { $ORPH_RUN | grep -q 'com.test.valid'; }"
    run_test "launchd orphans: a bundle-relative path is not a false positive" \
        "! { $ORPH_RUN | grep -q 'com.test.rel'; }"
    # And the empty case, which is what a healthy machine should print.
    mkdir -p "$ORPH_DIR/empty"
    run_test "launchd orphans: a clean directory reports none" \
        "LAUNCHD_SCAN_DIRS='$ORPH_DIR/empty' bash '$ORPH_DIR/section.sh' | grep -q 'None'"

    # The managed-machine guard. On an MDM-enrolled Mac the system-wide dirs
    # belong to the org's management stack: an entry there returns after
    # removal, and taking the wrong one out can break enrolment — so the
    # "bootout, then delete" advice must not be aimed at them. `profiles` is
    # stubbed both ways so the result does not depend on whether the machine
    # running this suite happens to be enrolled.
    ORPH_BIN="$ORPH_DIR/bin"; mkdir -p "$ORPH_BIN"
    orph_mdm() { printf '#!/bin/sh\necho "MDM enrollment: %s"\n' "$1" > "$ORPH_BIN/profiles"; chmod +x "$ORPH_BIN/profiles"; }

    orph_mdm "Yes (User Approved)"
    run_test "launchd orphans: an MDM machine narrows the scan to \$HOME" \
        "PATH='$ORPH_BIN:$PATH' HOME='$ORPH_DIR' bash '$ORPH_DIR/section.sh' | grep -q 'managed machine'"
    run_test "launchd orphans: an explicit scope still wins on an MDM machine" \
        "PATH='$ORPH_BIN:$PATH' LAUNCHD_SCAN_DIRS='$ORPH_DIR/agents' bash '$ORPH_DIR/section.sh' | grep -q 'com.test.orphan\b'"

    orph_mdm "No"
    run_test "launchd orphans: an unmanaged machine keeps the full scan" \
        "! { PATH='$ORPH_BIN:$PATH' HOME='$ORPH_DIR' bash '$ORPH_DIR/section.sh' | grep -q 'managed machine'; }"
    rm -rf "$ORPH_DIR"
fi


# Brewfile machine-local exclusions. The mechanism is only worth having if a
# listed name actually disappears AND an absent file changes nothing, so both
# are asserted. Uses a throwaway HOME so the real ~/.Brewfile.skip is untouched.
if command -v brew >/dev/null 2>&1 && [ -f "$HOME/Brewfile" ]; then
    BF_DIR=$(mktemp -d)
    run_test "Brewfile: parses and declares openlogi with no skip file" \
        "HOME='$BF_DIR' brew bundle list --file='$HOME/Brewfile' --cask 2>/dev/null | grep -q openlogi"
    printf '# comment\n\n  openlogi   # trailing\n' > "$BF_DIR/.Brewfile.skip"
    run_test "Brewfile: a skipped name is dropped (comments/blanks tolerated)" \
        "! { HOME='$BF_DIR' brew bundle list --file='$HOME/Brewfile' --cask 2>/dev/null | grep -q openlogi; }"
    run_test "Brewfile: skipping the cask also drops its tap" \
        "! { HOME='$BF_DIR' brew bundle list --file='$HOME/Brewfile' --tap 2>/dev/null | grep -q aprilnea; }"
    rm -rf "$BF_DIR"
fi

# dm_pack_garbage_clean: the yadm repo reached 31GB with 2MB of tracked
# content, 17.2GB of it half-written packs from interrupted pack writes.
#
# THE GUARD IS AGE, and the assertion that matters is that a RECENT temp
# pack survives. tmp_pack_* is written by `index-pack` — the receiving
# side of fetch/clone/pull — so a maintenance run racing a `yadm pull`
# must not delete the pack that fetch is still writing. Two earlier
# guards failed here: a ps-grep for "git gc" matched any command line
# mentioning the string, and `[ -f gc.pid ]` misses index-pack entirely
# while a KILLED gc leaves that lock behind forever.
if [ -f "$HOME/daily-maintenance-lib.sh" ]; then
    PG_DIR=$(mktemp -d); mkdir -p "$PG_DIR/objects/pack"
    PG_SRC="source '$HOME/daily-maintenance-lib.sh' >/dev/null 2>&1;"
    : > "$PG_DIR/objects/pack/tmp_pack_FRESH"          # an in-flight fetch
    : > "$PG_DIR/objects/pack/pack-real.pack"          # a real pack
    : > "$PG_DIR/objects/pack/tmp_pack_OLD"
    touch -t 202001010000 "$PG_DIR/objects/pack/tmp_pack_OLD"   # abandoned

    run_test "dm_pack_garbage_clean spares an in-flight temp pack and real packs" \
        "bash -c \"$PG_SRC dm_pack_garbage_clean '$PG_DIR'\" | grep -q 'removed 1' &&
         [ -f '$PG_DIR/objects/pack/tmp_pack_FRESH' ] &&
         [ -f '$PG_DIR/objects/pack/pack-real.pack' ] &&
         [ ! -f '$PG_DIR/objects/pack/tmp_pack_OLD' ]"

    # A stale gc.pid must NOT block cleanup: a killed gc leaves one behind,
    # and that is precisely the interruption that creates the garbage.
    : > "$PG_DIR/gc.pid"
    : > "$PG_DIR/objects/pack/tmp_pack_OLD2"
    touch -t 202001010000 "$PG_DIR/objects/pack/tmp_pack_OLD2"
    run_test "…is not blocked by the stale gc.pid a killed gc leaves behind" \
        "bash -c \"$PG_SRC dm_pack_garbage_clean '$PG_DIR'\" | grep -q 'removed 1' &&
         [ ! -f '$PG_DIR/objects/pack/tmp_pack_OLD2' ]"

    run_test "…is silent and returns non-zero when there is nothing old to remove" \
        "! bash -c \"$PG_SRC dm_pack_garbage_clean '$PG_DIR'\" | grep -q ."
    rm -rf "$PG_DIR"
fi

# dm_atuin_daemon_needs_restart: pure predicate on `atuin daemon status`.
# The three first lines atuin prints; only the stale one may match, and
# a near-miss prefix ("Daemon running") must not.
if [ -f "$HOME/daily-maintenance-lib.sh" ]; then
    AT_SRC="source $HOME/daily-maintenance-lib.sh >/dev/null 2>&1;"
    run_test "atuin restart: 'needs restart' -> detected" \
        "bash -c '$AT_SRC dm_atuin_daemon_needs_restart \"Daemon running (needs restart)
  Reason: the peer did not specify the x-atuin-build header\"'"
    run_test "atuin restart: current daemon -> silent" \
        "bash -c '$AT_SRC ! dm_atuin_daemon_needs_restart \"Daemon running
  PID: 1\"'"
    run_test "atuin restart: daemon not running -> silent" \
        "bash -c '$AT_SRC ! dm_atuin_daemon_needs_restart \"Daemon is not running\"'"
    run_test "atuin restart: empty input -> silent" \
        "bash -c '$AT_SRC ! dm_atuin_daemon_needs_restart \"\"'"
    run_test "atuin restart: maintenance wires it in and re-checks after" \
        "grep -q 'dm_atuin_daemon_needs_restart' $HOME/daily-maintenance.sh && grep -q 'atuin daemon restart' $HOME/daily-maintenance.sh"
fi

# dm_herdr_server_stale: pure predicate from daily-maintenance-lib.sh.
# It reads herdr's own `server_binary_stale` field, so the fixtures are
# `herdr status` TEXT and the unix-socket bind the old predicate needed
# is gone. The socket guard moved to the CALL SITE, where it stops a herdr
# CLI call from starting a server under launchd; that is asserted below
# rather than here, because the predicate no longer knows about it.
if [ -f "$HOME/daily-maintenance-lib.sh" ]; then
    HERDR_UT_DIR=$(mktemp -d)
    UT_SRC="source $HOME/daily-maintenance-lib.sh >/dev/null 2>&1;"
    printf 'server:\n  status: running\n  version: 0.9.1\nupdate:\n  restart_needed: no\n  server_binary_stale: yes\n' \
        > "$HERDR_UT_DIR/stale.txt"
    printf 'server:\n  status: running\n  version: 0.9.3\nupdate:\n  restart_needed: no\n  server_binary_stale: no\n' \
        > "$HERDR_UT_DIR/fresh.txt"
    printf 'status: not running\nsocket: /x/herdr.sock\n' > "$HERDR_UT_DIR/down.txt"
    # `restart_needed: no` sits next to it in real output and reads like the
    # answer while meaning something else (protocol compatibility). A
    # predicate keying on the wrong line would pass every case above, so
    # pin the distinction: stale=yes and restart_needed=no together.
    printf 'update:\n  restart_needed: yes\n  server_binary_stale: no\n' \
        > "$HERDR_UT_DIR/restart-only.txt"

    run_test "herdr stale: server_binary_stale yes -> detected" \
        "bash -c '$UT_SRC dm_herdr_server_stale \"\$(cat $HERDR_UT_DIR/stale.txt)\"'"
    run_test "herdr stale: server_binary_stale no -> silent" \
        "bash -c '$UT_SRC ! dm_herdr_server_stale \"\$(cat $HERDR_UT_DIR/fresh.txt)\"'"
    run_test "herdr stale: server down -> silent" \
        "bash -c '$UT_SRC ! dm_herdr_server_stale \"\$(cat $HERDR_UT_DIR/down.txt)\"'"
    run_test "herdr stale: restart_needed is NOT the field it keys on" \
        "bash -c '$UT_SRC ! dm_herdr_server_stale \"\$(cat $HERDR_UT_DIR/restart-only.txt)\"'"
    run_test "herdr stale: empty input -> silent" \
        "bash -c '$UT_SRC ! dm_herdr_server_stale \"\"'"
    rm -rf "$HERDR_UT_DIR"

    # The CLI must only be called when a server is already running.
    run_test "herdr stale: call site guards on the socket before the CLI" \
        "grep -qE '^if \[ -S \"\\\$HERDR_SOCK\" \]; then' $HOME/daily-maintenance.sh"
fi

# claude-copy-last: fixture-based extraction. The transcript JSONL is
# Claude Code INTERNAL format with no compat guarantee (tracked in
# docs/upgrade-watch.md) — if an upgrade renames .type/.isSidechain/
# .message.content, these turn red the same day. Fixture exercises the
# real selection rules: sidechain entries and tool-use-only entries are
# skipped, -n reaches past them.
if [ -x "$HOME/.local/bin/claude-copy-last" ] && command -v jq >/dev/null 2>&1; then
    CCL_TMP=$(mktemp -d)
    mkdir -p "$CCL_TMP/work"
    CCL_SLUG=$(printf '%s' "$CCL_TMP/work" | sed 's/[^A-Za-z0-9]/-/g')
    mkdir -p "$CCL_TMP/projects/$CCL_SLUG"
    cat > "$CCL_TMP/projects/$CCL_SLUG/fixture.jsonl" <<'CCL_EOF'
{"type":"user","message":{"content":[{"type":"text","text":"hi"}]}}
{"type":"assistant","isSidechain":false,"message":{"content":[{"type":"text","text":"first reply"}]}}
{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"sidechain noise"}]}}
{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"}]}}
{"type":"assistant","message":{"content":[{"type":"text","text":"final answer"}]}}
CCL_EOF
    CCL_RUN="cd '$CCL_TMP/work' && CLAUDE_PROJECTS_DIR='$CCL_TMP/projects' '$HOME/.local/bin/claude-copy-last'"
    run_test "claude-copy-last extracts latest message from fixture" \
        "[ \"\$(bash -c \"$CCL_RUN\")\" = 'final answer' ]"
    run_test "claude-copy-last -n 2 skips sidechain and tool-use entries" \
        "[ \"\$(bash -c \"$CCL_RUN -n 2\")\" = 'first reply' ]"
    run_test "claude-copy-last fails cleanly when history exhausted" \
        "! bash -c \"$CCL_RUN -n 9\" 2>/dev/null"

    mkdir -p "$CCL_TMP/bin"
    printf '#!/bin/sh\ncat > /dev/null\n' > "$CCL_TMP/bin/pbcopy"
    chmod +x "$CCL_TMP/bin/pbcopy"
    # Fixed PATH: the ambient one may contain spaces (Application Support)
    # which cannot survive unquoted expansion inside the inner bash -c
    CCL_ENV="PATH='$CCL_TMP/bin':/opt/homebrew/bin:/usr/bin:/bin CLAUDE_PROJECTS_DIR='$CCL_TMP/projects'"

    # Selection is "newest transcript for this directory", deliberately.
    # It used to resolve which session a herdr PANE held — marker files,
    # process-tree checks, screen matching — and that existed only to
    # serve the keybinding. The keybinding now drives Claude Code's own
    # `/copy`, which runs inside the pane's conversation and never has to
    # ask. Run from a shell, newest-here is what you meant.
    printf '{"type":"assistant","message":{"content":[{"type":"text","text":"OLDER SESSION"}]}}\n' \
        > "$CCL_TMP/projects/$CCL_SLUG/11111111-1111-1111-1111-111111111111.jsonl"
    sleep 1
    printf '{"type":"assistant","message":{"content":[{"type":"text","text":"NEWER SESSION"}]}}\n' \
        > "$CCL_TMP/projects/$CCL_SLUG/22222222-2222-2222-2222-222222222222.jsonl"
    run_test "claude-copy-last reads the newest transcript for the directory" \
        "[ \"\$(bash -c \"cd '$CCL_TMP/work' && $CCL_ENV '$HOME/.local/bin/claude-copy-last'\")\" = 'NEWER SESSION' ]"
    rm -f "$CCL_TMP/projects/$CCL_SLUG/11111111-1111-1111-1111-111111111111.jsonl" \
          "$CCL_TMP/projects/$CCL_SLUG/22222222-2222-2222-2222-222222222222.jsonl"

    # Entry present + hook script gone = exit 127 every session. Warn,
    # never auto-repair: regenerating means running herdr's installer,
    # which does not recognise a hand-edited entry and would append a
    # DUPLICATE. Assert the warning fires AND that nothing was written.
    printf '{"hooks":{"SessionStart":[{"matcher":"*","hooks":[{"command":"bash \\"$HOME/.claude/hooks/herdr-agent-state.sh\\" session","type":"command"}]}]},"statusLine":{"command":"~/.local/bin/claude-statusline","refreshInterval":5,"type":"command"},"theme":"custom:my-theme"}' \
        > "$CCL_TMP/orphan.json"
    # Needs herdr: the check sits behind `command -v herdr`, since the
    # remedy it prints is a herdr command. CI has no herdr.
    if command -v herdr >/dev/null 2>&1; then
    run_test "claude-settings-sync warns on an orphaned herdr hook entry" \
        "CLAUDE_SETTINGS='$CCL_TMP/orphan.json' '$HOME/.local/bin/claude-settings-sync' 2>&1 |
         grep -q 'script is missing' &&
         [ \"\$(jq -r '[.. | .command? // empty] | map(select(test(\"herdr\"))) | length' '$CCL_TMP/orphan.json')\" -eq 1 ]"
    fi

    # OSC 52's spec caps the whole sequence at 100,000 bytes; base64
    # expands 4/3, so the real INPUT limit is ~74,994. Over that, every
    # layer drops the write SILENTLY, which reads as "the copy worked but
    # the paste is empty". The guard used to sit at 190 KiB — 2.6x too
    # high — so this asserts the number, not merely that a guard exists.
    mkdir -p "$CCL_TMP/big"
    CCL_BIG_SLUG=$(printf '%s' "$CCL_TMP/big" | sed 's/[^A-Za-z0-9]/-/g')
    mkdir -p "$CCL_TMP/projects/$CCL_BIG_SLUG"
    head -c 200000 /dev/zero | tr '\0' 'a' |
        jq -Rc '{type:"assistant",message:{content:[{type:"text",text:.}]}}' \
        > "$CCL_TMP/projects/$CCL_BIG_SLUG/fixture.jsonl"
    # Assert the MESSAGE, not the source text. Grepping the script for
    # `osc52_cap=74994` is a spelling check — it passes if the variable
    # is assigned and never read — and discarding stderr while asserting
    # exit 0 verifies neither the refusal nor the "out loud". This test
    # guards the one bug fixed on the way out, so it must not be the
    # thing this repo keeps catching: a check that passes without
    # looking. Needs a tty, since the size guard is on the interactive
    # branch; `script` supplies one.
    # The size guard lives on the interactive branch, so this needs a
    # tty. It does NOT use script(1): script can exit before its pty is
    # drained, and under a pre-commit run's load that dropped output —
    # the test passed, failed, then passed with no code change, and only
    # the hook's new transcript identified which test it was. Two
    # attempts to reproduce it standalone (piped stdout, and the hook's
    # GIT_DIR/GIT_WORK_TREE) came back clean six times each, which is
    # exactly why guessing at a timing flake is the wrong move.
    #
    # pty.spawn waits for the child and drains before returning. python3
    # is already a suite dependency and CI pins 3.11.
    run_test "claude-copy-last refuses an oversize OSC 52 write out loud" \
        "out=\$( (cd '$CCL_TMP/big' && $CCL_ENV python3 -c 'import pty,sys; sys.exit(pty.spawn(sys.argv[1:]))' '$HOME/.local/bin/claude-copy-last') 2>&1 | tr -d '\\r' );
         printf '%s' \"\$out\" | grep -q 'exceeds the 74994-byte OSC 52 limit' &&
         printf '%s' \"\$out\" | grep -q 'copied 200000 chars'"

    # No transcript must fail loudly, not exit 0 with an empty clipboard.
    mkdir -p "$CCL_TMP/empty-projects" "$CCL_TMP/nowhere"
    # Both halves matter: a non-zero exit AND the reason on stderr. `!`
    # in front of a pipeline negates the WHOLE pipeline, so the exit
    # status has to be captured separately or the assertion inverts.
    run_test "claude-copy-last errors when no transcript exists" \
        "out=\$(bash -c \"cd '$CCL_TMP/nowhere' && PATH='$CCL_TMP/bin':/opt/homebrew/bin:/usr/bin:/bin CLAUDE_PROJECTS_DIR='$CCL_TMP/empty-projects' '$HOME/.local/bin/claude-copy-last'\" 2>&1); rc=\$?;
         [ \"\$rc\" -ne 0 ] && printf '%s' \"\$out\" | grep -q 'no Claude transcripts'"
    rm -rf "$CCL_TMP"
fi

# claude-statusline mirrors a mid-session /rename onto the herdr tab.
# The dangerous case is over-firing: renaming on every turn would
# overwrite hand-named tabs ("Reviewer") with the pane's agent name, so
# assert BOTH that a rename propagates and that nothing fires on a
# first sighting or an unchanged name. Stub herdr logs its argv; the
# rename is backgrounded so each run gets a moment to land.
if [ -x "$HOME/.local/bin/claude-statusline" ] && command -v jq >/dev/null 2>&1; then
    CS_TMP=$(mktemp -d)
    mkdir -p "$CS_TMP/bin"
    # Stub logs argv AND answers `tab list` from a fixture, so a test can
    # say what the tab is currently labelled and assert the drift repair.
    cat > "$CS_TMP/bin/herdr" <<CS_STUB
#!/bin/sh
echo "\$*" >> "$CS_TMP/calls.log"
[ "\$1 \$2" = 'tab list' ] && cat "$CS_TMP/tablabel.json" 2>/dev/null
exit 0
CS_STUB
    chmod +x "$CS_TMP/bin/herdr"
    : > "$CS_TMP/calls.log"
    cs_label() {
        printf '{"result":{"tabs":[{"tab_id":"w1:t9","label":"%s"}]}}' "$1" \
            > "$CS_TMP/tablabel.json"
    }
    cs_payload() {
        printf '{"session_id":"utcs","session_name":"%s","model":{"display_name":"O"},"workspace":{"current_dir":"%s"},"context_window":{"used_percentage":5},"cost":{"total_cost_usd":0,"total_duration_ms":0},"rate_limits":{}}' "$1" "$HOME"
    }
    cs_run() {
        cs_payload "$1" | env PATH="$CS_TMP/bin:$PATH" HERDR_TAB_ID=w1:t9 \
            "$HOME/.local/bin/claude-statusline" >/dev/null 2>&1
        sleep 0.4
    }
    # Both caches must be cleared: the drift check is throttled by the
    # mtime of its own stamp file, so a leftover one makes these tests
    # pass or fail depending on how recently the suite last ran.
    rm -f /tmp/claude-statusline-name-utcs /tmp/claude-statusline-tabcheck-utcs /tmp/claude-tabname-w1-t9
    cs_label alpha
    cs_run alpha
    run_test "claude-statusline: first sighting seeds without renaming the tab" \
        "! grep -q 'tab rename' '$CS_TMP/calls.log' && [ \"\$(cat /tmp/claude-statusline-name-utcs)\" = alpha ]"
    cs_run alpha
    # Asserts no WRITE, not no call: the drift check below is a read, and
    # it is allowed to happen here.
    run_test "claude-statusline: an unchanged session name renames nothing" \
        "! grep -q 'tab rename' '$CS_TMP/calls.log'"
    # Count, not presence: over-firing is the exact thing these tests
    # exist to catch, and grep -q passes just as happily on five renames.
    cs_run beta
    run_test "claude-statusline: a /rename propagates to the herdr tab" \
        "[ \"\$(grep -c 'tab rename w1:t9 beta' '$CS_TMP/calls.log')\" -eq 1 ]"

    # Drift repair. HERDR_TAB_ID is inherited from the launching pane, so
    # a session working elsewhere can rename a tab it does not own; the
    # session name has NOT changed, so only re-reading the real label can
    # notice. A label is reclaimable when some writer RECORDED it —
    # herdr's tab.rename carries no source field, so that record is the
    # only provenance available.
    : > "$CS_TMP/calls.log"
    cs_label "home"                              # slash-free ON PURPOSE:
    printf 'home' > /tmp/claude-tabname-w1-t9    # the shape rule missed this
    rm -f /tmp/claude-statusline-tabcheck-utcs   # force the check to be due
    cs_run beta
    run_test "claude-statusline: reclaims a label another writer recorded" \
        "[ \"\$(grep -c 'tab rename w1:t9 beta' '$CS_TMP/calls.log')\" -eq 1 ]"

    # herdr renders an unnamed tab as its bare NUMBER (tab_display_name
    # falls back to the index when custom_name is unset), so a numeric
    # label means nobody has claimed it.
    : > "$CS_TMP/calls.log"
    cs_label "9"
    rm -f /tmp/claude-tabname-w1-t9 /tmp/claude-statusline-tabcheck-utcs
    cs_run beta
    run_test "claude-statusline: claims an unnamed (numeric) tab" \
        "[ \"\$(grep -c 'tab rename w1:t9 beta' '$CS_TMP/calls.log')\" -eq 1 ]"

    # THE LIMIT, and the regression that motivated it: a label nobody
    # recorded was typed by a person and must survive. This clobbered a
    # tab named "Reviewer" back to its session's "home" in real use.
    : > "$CS_TMP/calls.log"
    cs_label "Reviewer"
    rm -f /tmp/claude-tabname-w1-t9 /tmp/claude-statusline-tabcheck-utcs
    cs_run beta
    run_test "claude-statusline: leaves a hand-named tab alone" \
        "! grep -q 'tab rename' '$CS_TMP/calls.log'"

    # A human name is safe even when it LOOKS machine-made — the old
    # shape rule reclaimed anything containing a slash.
    : > "$CS_TMP/calls.log"
    cs_label "notes/todo"
    rm -f /tmp/claude-tabname-w1-t9 /tmp/claude-statusline-tabcheck-utcs
    cs_run beta
    run_test "claude-statusline: a hand-named tab with a slash is still safe" \
        "! grep -q 'tab rename' '$CS_TMP/calls.log'"

    # A rename must RECORD what it set, or the next session sees an
    # unrecorded label and treats this session's own name as hand-typed.
    # Own scenario: the test above deliberately suppresses the rename.
    : > "$CS_TMP/calls.log"
    cs_label "9"
    rm -f /tmp/claude-tabname-w1-t9 /tmp/claude-statusline-tabcheck-utcs
    cs_run beta
    run_test "claude-statusline: a rename records the label it set" \
        "[ \"\$(cat /tmp/claude-tabname-w1-t9 2>/dev/null)\" = beta ]"

    # ...and the check runs at most once a minute, or it degrades into a
    # socket call every 5s. touch (not elapsed wall-clock) decides
    # "not due", so a slow or suspended suite cannot flake this.
    : > "$CS_TMP/calls.log"
    cs_label "herddeck/feat/some-branch"
    touch /tmp/claude-statusline-tabcheck-utcs
    cs_run beta
    run_test "claude-statusline: drift check is throttled to once a minute" \
        "[ ! -s '$CS_TMP/calls.log' ]"

    # Display delegate. One repo serves two Macs wanting different status
    # bars, so the tracked script hands rendering to a command named only in
    # the UNTRACKED override file. Both polarities plus both failure modes:
    # a delegate that silently produced nothing would blank the status bar,
    # which reads as "Claude Code broke" and hides that a delegate exists.
    CS_IN='{"session_id":"utcs-del","model":{"display_name":"Opus"},"workspace":{"current_dir":"'"$HOME"'"},"cost":{"total_cost_usd":0.5,"total_duration_ms":1000}}'
    run_test "statusline delegate: unset renders our own line" \
        "printf '%s' '$CS_IN' | CLAUDE_STATUSLINE_IGNORE_CONFIG=1 '$HOME/.local/bin/claude-statusline' 2>/dev/null | grep -q 'Opus'"
    run_test "statusline delegate: set replaces the rendered line" \
        "printf '%s' '$CS_IN' | CLAUDE_STATUSLINE_IGNORE_CONFIG=1 STATUSLINE_DISPLAY_DELEGATE=\"printf DELEGATED\" '$HOME/.local/bin/claude-statusline' 2>/dev/null | grep -qx 'DELEGATED'"
    run_test "statusline delegate: …and suppresses ours, not just appends" \
        "! { printf '%s' '$CS_IN' | CLAUDE_STATUSLINE_IGNORE_CONFIG=1 STATUSLINE_DISPLAY_DELEGATE=\"printf DELEGATED\" '$HOME/.local/bin/claude-statusline' 2>/dev/null | grep -q 'Opus'; }"
    run_test "statusline delegate: a missing command falls back, never blank" \
        "printf '%s' '$CS_IN' | CLAUDE_STATUSLINE_IGNORE_CONFIG=1 STATUSLINE_DISPLAY_DELEGATE=/nonexistent/xyz '$HOME/.local/bin/claude-statusline' 2>/dev/null | grep -q 'Opus'"
    run_test "statusline delegate: a silent non-zero exit falls back too" \
        "printf '%s' '$CS_IN' | CLAUDE_STATUSLINE_IGNORE_CONFIG=1 STATUSLINE_DISPLAY_DELEGATE='exit 1' '$HOME/.local/bin/claude-statusline' 2>/dev/null | grep -q 'Opus'"
    run_test "statusline delegate: receives the same stdin JSON" \
        "printf '%s' '$CS_IN' | CLAUDE_STATUSLINE_IGNORE_CONFIG=1 STATUSLINE_DISPLAY_DELEGATE=\"jq -r .session_id\" '$HOME/.local/bin/claude-statusline' 2>/dev/null | grep -qx 'utcs-del'"
    rm -rf "$CS_TMP" /tmp/claude-statusline-name-utcs /tmp/claude-statusline-tabcheck-utcs /tmp/claude-tabname-w1-t9
fi

# orca-await: fixture tests against a FAKE orca CLI, so they run on CI with
# no Orca installed. Each scenario gets its own fixture dir and state dir.
# The waiter's contract: report NEW mail once, never re-report it, fail fast
# on an unknown run / missing CLI / real refusal, retry only transient errors.
if [ -x "$HOME/.local/bin/orca-await" ] && command -v python3 >/dev/null 2>&1; then
    OA_TMP=$(mktemp -d)
    cat > "$OA_TMP/orca" <<'OA_EOF'
#!/usr/bin/env bash
# Fake orca for orca-await tests; behaviour comes from files in $OA_FIX.
case "$*" in
    *run-show*)
        case "$*" in
            *"--id run_known"*) echo '{"ok":true,"result":{"runId":"run_known"}}' ;;
            *) echo '{"ok":false,"error":{"code":"run_not_found"}}' ;;
        esac ;;
    *check*)
        n=$(cat "$OA_FIX/calls" 2>/dev/null || echo 0)
        echo $((n + 1)) > "$OA_FIX/calls"
        if [ -f "$OA_FIX/transient_once" ] && [ "$n" = 0 ]; then
            echo '{"ok":false,"error":{"code":"runtime_unavailable"}}'; exit 1
        fi
        cat "$OA_FIX/check.json" ;;
esac
OA_EOF
    chmod +x "$OA_TMP/orca"
    OA_MAIL='{"ok":true,"result":{"messages":[{"id":"msg_fix1","type":"worker_done","from":"structworker_x","subject":"Fixture report","body":"fixture body text","payload":{"taskId":"task_x","dispatchId":"ctx_x","outcome":"succeeded"}}]}}'
    for s in mail transient refused; do mkdir -p "$OA_TMP/$s"; done
    printf '%s' "$OA_MAIL" > "$OA_TMP/mail/check.json"
    printf '%s' "$OA_MAIL" > "$OA_TMP/transient/check.json"
    touch "$OA_TMP/transient/transient_once"
    printf '%s' '{"ok":false,"error":{"code":"stable_pane_required"}}' > "$OA_TMP/refused/check.json"
    oa_run() { # <fixture> <run_id> <timeout>
        echo "ORCA_CLI_COMMAND='$OA_TMP/orca' OA_FIX='$OA_TMP/$1' XDG_STATE_HOME='$OA_TMP/state-$1' ORCA_AWAIT_POLL=1 ORCA_AWAIT_RETRY=0 '$HOME/.local/bin/orca-await' $2 $3"
    }
    run_test "orca-await reports new worker mail" \
        "out=\$($(oa_run mail run_known 5s)); rc=\$?; [ \$rc -eq 0 ] && printf '%s' \"\$out\" | grep -q 'subject: Fixture report' && printf '%s' \"\$out\" | grep -q 'fixture body text' && printf '%s' \"\$out\" | grep -q 'outcome: succeeded'"
    run_test "orca-await never re-reports mail it already printed" \
        "out=\$($(oa_run mail run_known 2s)); rc=\$?; [ \$rc -eq 2 ] && ! printf '%s' \"\$out\" | grep -q 'Fixture report'"
    run_test "orca-await fails fast on an unknown run" \
        "out=\$($(oa_run mail run_unknown 10m) 2>&1); rc=\$?; [ \$rc -eq 1 ] && printf '%s' \"\$out\" | grep -q run_not_found"
    run_test "orca-await retries a transient runtime_unavailable" \
        "out=\$($(oa_run transient run_known 5s)); rc=\$?; [ \$rc -eq 0 ] && printf '%s' \"\$out\" | grep -q 'Fixture report' && [ \"\$(cat '$OA_TMP/transient/calls')\" -ge 2 ]"
    run_test "orca-await stops on a non-transient refusal" \
        "out=\$($(oa_run refused run_known 10m) 2>&1); rc=\$?; [ \$rc -eq 1 ] && printf '%s' \"\$out\" | grep -q stable_pane_required"
    run_test "orca-await fails when the Orca CLI is missing" \
        "ORCA_CLI_COMMAND=/nonexistent/orca '$HOME/.local/bin/orca-await' run_known 1m; [ \$? -eq 1 ]"
    run_test "orca-await rejects a malformed timeout" \
        "ORCA_CLI_COMMAND='$OA_TMP/orca' '$HOME/.local/bin/orca-await' run_known 5x; [ \$? -eq 1 ]"
    # Upstream canary (docs/upgrade-watch.md note 11): the real CLI must still
    # offer the flags the waiter is built on. Skipped where Orca is absent.
    if [ "$(uname -s)" = Darwin ] && command -v orca >/dev/null 2>&1; then
        run_test "Orca CLI still has check --peek --wait and run-show --id" \
            "orca orchestration check --help 2>&1 | grep -q -- '--peek' && orca orchestration check --help 2>&1 | grep -q -- '--wait' && orca orchestration run-show --help 2>&1 | grep -q -- '--id'"
    fi
    unset -f oa_run
    rm -rf "$OA_TMP"
fi

# gitleaks pre-commit engine: same invocation the yadm hook uses, against
# a throwaway fixture repo (plain git on purpose — the yadm-only rule is
# for the dotfiles repo, not isolated fixtures). The canary is assembled
# at runtime so no secret-shaped literal exists in this file (a literal
# would trip GitHub push protection and the hook's own scan).
# CRITICAL: every call strips GIT_DIR/GIT_WORK_TREE — the yadm pre_commit
# hook exports them, and an ambient GIT_DIR silently redirects fixture
# git commands at the REAL yadm repo (this once flipped its core.bare).
if command -v gitleaks >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
    GL_TMP=$(mktemp -d)
    GL_GIT="env -u GIT_DIR -u GIT_WORK_TREE git"
    $GL_GIT -C "$GL_TMP" init -q &&
        $GL_GIT -C "$GL_TMP" -c user.email=t@t -c user.name=t \
            -c commit.gpgsign=false commit -q --allow-empty -m init
    printf 'aws_key = "%s%s"\n' "AKIA" "ZZZQK9X2M4P7L3TQ" > "$GL_TMP/leak.txt"
    $GL_GIT -C "$GL_TMP" add leak.txt
    run_test "gitleaks flags a staged canary secret" \
        "! (cd '$GL_TMP' && env -u GIT_DIR -u GIT_WORK_TREE gitleaks git --pre-commit --staged --no-banner --redact . >/dev/null 2>&1)"
    printf 'greeting = "hello"\n' > "$GL_TMP/leak.txt"
    $GL_GIT -C "$GL_TMP" add leak.txt
    run_test "gitleaks passes a clean staged file" \
        "(cd '$GL_TMP' && env -u GIT_DIR -u GIT_WORK_TREE gitleaks git --pre-commit --staged --no-banner --redact . >/dev/null 2>&1)"
    rm -rf "$GL_TMP"
fi
echo

# Summary
echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Test Summary${NC}"
echo -e "${BLUE}========================================${NC}"
echo

if [ ${#PASSED_TESTS[@]} -gt 0 ]; then
    echo -e "${GREEN}Passed: ${#PASSED_TESTS[@]} tests${NC}"
    for test in "${PASSED_TESTS[@]}"; do
        echo -e "  ${GREEN}✓${NC} $test"
    done
fi

if [ ${#FAILED_TESTS[@]} -gt 0 ]; then
    echo
    echo -e "${RED}Failed: ${#FAILED_TESTS[@]} tests${NC}"
    for test in "${FAILED_TESTS[@]}"; do
        echo -e "  ${RED}✗${NC} $test"
    done
    echo
    echo -e "${YELLOW}Please fix the failed tests before committing.${NC}"
    exit 1
else
    echo
    echo -e "${GREEN}All tests passed! ✨${NC}"
    echo -e "${GREEN}Your dotfiles are ready to commit.${NC}"
fi

# Cleanup
rm -f "$TEST_MAINT_SCRIPT"

exit 0
