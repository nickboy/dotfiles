#!/bin/bash

# Shared library for the daily-maintenance scripts
# (install-daily-maintenance.sh, uninstall-daily-maintenance.sh,
#  daily-maintenance-control.sh). Source it, don't execute it:
#   source "$(dirname "${BASH_SOURCE[0]}")/daily-maintenance-lib.sh"

# Colors for output
# shellcheck disable=SC2034  # consumers use different subsets of the palette
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Shared paths
LAUNCHAGENT_DIR="$HOME/Library/LaunchAgents"
# yadm-native template ('yadm alt' regenerates the real plist from it on
# every clone/pull; {{env.HOME}} expands to the actual home directory)
PLIST_TEMPLATE="$LAUNCHAGENT_DIR/com.daily-maintenance.plist##template"
PLIST_FILE="$LAUNCHAGENT_DIR/com.daily-maintenance.plist"
MAINTENANCE_SCRIPT="$HOME/daily-maintenance.sh"
CONTROL_SCRIPT="$HOME/daily-maintenance-control.sh"
LOG_DIR="$HOME/Library/Logs"
LOG_PATH="$LOG_DIR/daily-maintenance.log"
ERROR_LOG_PATH="$LOG_DIR/daily-maintenance-error.log"

# Print ✓/✗ for an exit code. Under 'set -e' call it only with a literal
# status you already own the control flow for — 'cmd; print_status $?'
# aborts the script before the ✗ branch can ever print.
print_status() {
    if [ "$1" -eq 0 ]; then
        echo -e "${GREEN}✓${NC} $2"
    else
        echo -e "${RED}✗${NC} $2"
        return 1
    fi
}

command_exists() {
    command -v "$1" >/dev/null 2>&1
}

# Ask a y/n question. When stdin is not a TTY (piped yadm bootstrap, CI),
# silently take the default instead of aborting on read EOF — a bare
# 'read -p' under 'set -e' kills the whole installer in that case.
# Usage: if prompt_yes_no "Continue?" n; then ... fi
prompt_yes_no() {
    local prompt="$1"
    local default="${2:-n}"
    local reply
    if [ ! -t 0 ]; then
        echo "$prompt (y/n) -> non-interactive, defaulting to '$default'"
        [ "$default" = "y" ]
        return
    fi
    read -p "$prompt (y/n) " -n 1 -r reply
    echo
    [[ $reply =~ ^[Yy]$ ]]
}

# Modern launchctl (bootstrap/bootout/enable) instead of load/unload.
# Evidence, 2026-07-10: the agent sat "disabled" in launchd's override DB;
# plain 'launchctl load' failed with "Load failed: 5" yet still EXITED 0,
# so the old '|| launchctl load -w' fallback never fired and the schedule
# was silently dead since 2026-07-03. bootstrap/bootout return real exit
# codes, and dm_load clears the disabled override first.
DM_LABEL="com.daily-maintenance"
DM_DOMAIN="gui/$(id -u)"

dm_loaded() {
    launchctl print "$DM_DOMAIN/$DM_LABEL" >/dev/null 2>&1
}

dm_load() {
    # Clear a persisted disable flag (e.g. from an old 'unload -w'),
    # then bootstrap the job into the GUI domain.
    launchctl enable "$DM_DOMAIN/$DM_LABEL" 2>/dev/null || true
    launchctl bootstrap "$DM_DOMAIN" "$PLIST_FILE"
}

dm_unload() {
    launchctl bootout "$DM_DOMAIN/$DM_LABEL"
}

# Pure predicate: is the RUNNING herdr server older than the installed
# binary? $1 = the text of `herdr status`. No side effects — the caller
# decides how to notify. Unit-tested in test-dotfiles.sh.
#
# REPLACES dm_herdr_strand_detected, which compared `herdr --version`
# before and after `brew upgrade`. That could only ever fire when BREW
# moved the version, and herdr left Homebrew on 2026-08-05 — its own
# comment admitted the check was "normally a no-op". Meanwhile the case
# it existed to catch happens constantly by another route: `herdr update`,
# run by herdr-sync from this very script, replaces the binary under a
# live server. Measured 2026-09-30: the local server had been running
# 0.9.1 against a 0.9.3 binary for two days and nothing said so.
#
# herdr answers the question itself, for any cause, so ask it instead of
# inferring. Callers MUST check the socket exists first: a herdr CLI call
# with no server running can start one, inheriting the launchd
# environment, which is why the old check avoided the CLI entirely.
dm_herdr_server_stale() {
    printf '%s\n' "$1" \
        | grep -qE '^[[:space:]]*server_binary_stale:[[:space:]]*yes[[:space:]]*$'
}

# Does the running atuin daemon need a restart? Ask atuin: since 18.24
# `atuin daemon status` prints "Daemon running (needs restart)" on its first
# line when the daemon predates the installed binary (a protocol mismatch:
# the old daemon rejects the new client's x-atuin-build header). That is
# what `brew upgrade` leaves behind every time atuin moves, and until the
# daemon restarts, history search and recording go through a broken daemon.
# Measured twice: 2026-10-04, and 2026-10-27 when the morning run moved
# atuin to 18.24.2 under a daemon started nine days earlier.
#
# First line only, exact match: "Daemon running" (current) and "Daemon is
# not running" (never started) must both read as no.
dm_atuin_daemon_needs_restart() {
    [ "$(printf '%s\n' "$1" | head -1)" = "Daemon running (needs restart)" ]
}

# Remove half-written packs left behind by an INTERRUPTED pack write.
# git labels them "garbage" in count-objects and never removes them, so
# they accumulate — 17.2GB on this machine, invisible to every
# general-purpose cleaner because a .git/objects directory looks like
# legitimate repo data.
#
# THE GUARD IS AGE, and two earlier guards were both wrong:
#
#   ps -grep for "git gc" matched any process whose COMMAND LINE merely
#   mentioned the string, including the shell running the check — 4 false
#   matches measured with no gc running, so it was stuck ON forever.
#
#   `[ -f gc.pid ]` is wrong in BOTH directions. tmp_pack_* is written by
#   `index-pack` (the receiving side of fetch/clone/pull) and by
#   `pack-objects`, and NEITHER takes that lock — so a maintenance run
#   racing a `yadm pull` would delete the pack an in-flight fetch is
#   still writing. And a KILLED gc leaves gc.pid behind, which is exactly
#   the interruption that produces this garbage, so the cleanup would be
#   blocked permanently by the very event it exists to clean up after.
#   git itself never trusts that file's existence: it parses "<pid>
#   <host>" and checks the process is alive.
#
# Age settles all of it. An in-flight temp pack is seconds old; garbage
# from a killed operation is hours or days old. Age is robust against
# every producer rather than the one that happens to take a lock, and no
# stale lock can jam it.
#
# `find -delete` also fixes a false success: `rm -f <glob>` overflows
# ARG_MAX at the volumes that motivated this, and the old code reported
# "removed N" unconditionally afterwards.
DM_PACK_GARBAGE_MIN_AGE_MIN=${DM_PACK_GARBAGE_MIN_AGE_MIN:-60}

dm_pack_garbage_clean() {   # $1 = GIT_DIR
    local d="$1" before after removed
    [ -n "$d" ] && [ -d "$d/objects/pack" ] || return 1
    before=$(find "$d/objects/pack" -name 'tmp_pack_*' -mmin "+$DM_PACK_GARBAGE_MIN_AGE_MIN" 2>/dev/null | wc -l | tr -d ' ')
    [ "${before:-0}" -gt 0 ] || return 1
    find "$d/objects/pack" -name 'tmp_pack_*' -mmin "+$DM_PACK_GARBAGE_MIN_AGE_MIN" -delete 2>/dev/null
    after=$(find "$d/objects/pack" -name 'tmp_pack_*' -mmin "+$DM_PACK_GARBAGE_MIN_AGE_MIN" 2>/dev/null | wc -l | tr -d ' ')
    removed=$((before - ${after:-0}))
    # Report what was ACTUALLY removed, measured, not what was attempted.
    [ "$removed" -gt 0 ] || { echo "pack garbage found but nothing could be removed"; return 1; }
    echo "removed $removed interrupted-write pack file(s) older than ${DM_PACK_GARBAGE_MIN_AGE_MIN}m"
    return 0
}

# Count and repair yazi packages whose deployed contents have drifted from
# the lockfile, BEFORE the upgrade runs. Prints the count; silent at zero.
#
# This exists because --discard removes the only signal we had. What that
# signal was, though, was a tripwire and a bad one: `ya pkg` aborts at the
# FIRST mismatch, so it named one package while seven others were equally
# out of step and stayed invisible. Converting it to a measurement keeps
# the information and drops the stop-the-world behaviour — a count above
# zero every day means something is corrupting these dirs; zero after one
# repair means it was a single desync.
#
# `install` and not `upgrade`: install deploys the rev the LOCKFILE
# records, so a directory whose contents change under it was out of step
# with its own entry. Under `upgrade` a changed directory could just be a
# new upstream release, which is not drift.
dm_yazi_fingerprint() {   # $1 = yazi config dir
    local d
    for d in "$1"/plugins/*/ "$1"/flavors/*/; do
        [ -d "$d" ] || continue
        printf '%s %s\n' \
            "$(find "$d" -type f | sort | xargs shasum 2>/dev/null | shasum | cut -d' ' -f1)" \
            "$(basename "$d")"
    done
}

dm_yazi_drift_repair() {   # $1 = yazi config dir
    local base="$1" before after n
    command -v ya >/dev/null 2>&1 || return 1
    [ -d "$base/plugins" ] || return 1
    before=$(dm_yazi_fingerprint "$base")
    ya pkg install --discard >/dev/null 2>&1 || return 1
    after=$(dm_yazi_fingerprint "$base")
    n=$(diff <(printf '%s\n' "$before") <(printf '%s\n' "$after") 2>/dev/null | grep -c '^>')
    [ "${n:-0}" -gt 0 ] || return 1
    echo "repaired $n yazi package(s) whose contents had drifted from the lockfile"
    return 0
}

# Classify a launchd plist's program path. Prints one of:
#   ok            — the program exists
#   stale <path>  — gone, but a binary of the same NAME is still installed
#   orphan        — gone, and nothing by that name remains
#
# The distinction exists because the two need OPPOSITE remedies and wear
# the same symptom. A versioned Homebrew Cellar path dies on the next
# upgrade while the binary stays put at the stable symlink; deleting that
# agent throws away a working service. An uninstalled app leaves an agent
# that should go. Extracted from the scan so it can be tested by behaviour
# rather than by grepping the script that contains it.
#
# ~/.local/bin and ~/.cargo/bin are probed directly: launchd trims PATH,
# and a check that works interactively and fails under the timer is worse
# than no check.
dm_launchd_classify() {   # $1 = absolute program path
    local prog="$1" name repl d search old_root new_root
    [ -n "$prog" ] || { echo orphan; return 0; }
    [ -e "$prog" ] && { echo ok; return 0; }
    name=$(basename "$prog")

    # Search the user's REAL PATH, not this process's. Enumerating a couple
    # of known bin directories looked principled and omitted the highest-risk
    # class on this machine: mise puts node, python, go and ruby under
    # ~/.local/share/mise/installs/<tool>/<VERSION>/bin, which is the SAME
    # version-pinned shape as the Cellar path that caused the original bug —
    # so a mise upgrade would have produced "orphan" and an advice to DELETE
    # a working service. Reading the configured PATH picks those up, plus
    # cargo, local, Homebrew and whatever is added next year, with no list
    # to maintain. Callers set DM_LAUNCHD_PATH once to avoid paying for the
    # login shell per plist.
    search="${DM_LAUNCHD_PATH:-$(zsh -lc 'print -r -- $PATH' 2>/dev/null)}"
    [ -n "$search" ] || search="$PATH"

    repl=""
    local IFS=:
    for d in $search; do
        [ -n "$d" ] || continue
        if [ -x "$d/$name" ]; then repl="$d/$name"; break; fi
    done
    unset IFS
    [ -n "$repl" ] || { echo orphan; return 0; }

    # Same install tree or not. Sharing a prefix like /opt/homebrew means the
    # replacement is almost certainly the same program at its stable path;
    # sharing only / or /usr means a DIFFERENT program happens to have the
    # same basename, and the caller should say so rather than implying the
    # target is verified. The verdict stays "repoint, not delete" either way
    # — only the confidence in the target changes, on evidence already held.
    # Longest common DIRECTORY prefix, not a fixed depth: three components
    # is /Users/<user> under $HOME, which would call any two unrelated trees
    # in the home directory the same one.
    old_root=""
    local a b oldIFS="$IFS"
    IFS=/
    # shellcheck disable=SC2086  # splitting on IFS=/ is the point
    set -- $prog
    local -a old_parts=("$@")
    # shellcheck disable=SC2086
    set -- $repl
    local -a new_parts=("$@")
    IFS="$oldIFS"
    local i=0 common=""
    while [ "$i" -lt "${#old_parts[@]}" ] && [ "$i" -lt "${#new_parts[@]}" ]; do
        [ "${old_parts[$i]}" = "${new_parts[$i]}" ] || break
        common="$common/${old_parts[$i]}"
        i=$((i + 1))
    done
    common=$(printf '%s' "$common" | sed 's|^//*|/|;s|/$||')
    # A prefix that is only a generic root proves nothing about relatedness.
    case "$common" in
        ""|/|/usr|/usr/local|/opt|/var|"$HOME") old_root=x; new_root=y ;;
        *) old_root=x; new_root=x ;;
    esac
    if [ "$old_root" = "$new_root" ]; then
        echo "stale $repl"
    else
        echo "stale-unrelated $repl"
    fi
}

# Probe that a command can actually START, bounded. Prints one of:
#   ok | hang | fail <rc> | skipped
#
# HANG AND FAIL ARE DIFFERENT DIAGNOSES and this repo has already paid for
# collapsing two causes into one message once. A non-zero exit is the tool
# rejecting something — usually its config. A TIMEOUT is the tool never
# reaching its own code, which on macOS means the binary itself, and the
# remedy is unrelated to anything the tool can see.
#
# The existing config-schema checks assume the tool EXITS. This one exists
# because a claude-code cask upgrade on 2026-08-28 left a binary that hung
# forever on `--version`, so an unbounded check in that style would have
# hung the maintenance run rather than reported it.
#
# Skips rather than risking the run when no timeout command exists: a check
# that can hang the thing it is checking is worse than no check.
dm_launch_probe() {   # $1 = seconds, rest = command and args
    local secs="$1" rc tmo
    shift
    tmo="${TIMEOUT_CMD:-}"
    [ -n "$tmo" ] || tmo=$(command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null)
    # Resolve AND validate. A TIMEOUT_CMD pointing at something missing
    # otherwise reports `fail 127` — a verdict about the probed command
    # that is really about the probe, which is the misattribution this
    # function exists to avoid.
    command -v "$tmo" >/dev/null 2>&1 || { echo skipped; return 0; }
    "$tmo" "$secs" "$@" >/dev/null 2>&1
    rc=$?
    case "$rc" in
        0)   echo ok ;;
        124) echo hang ;;
        *)   echo "fail $rc" ;;
    esac
}

# bat theme/syntax cache vs the installed bat. Prints one of:
#   nocustom | ok | stale <cache-version> <bat-version>
#
# bat only reads custom themes (Catppuccin Mocha) from a binary cache, and a
# cache built by another bat version is REJECTED, not migrated: every `cat`
# (aliased to bat) then prints "[bat error] … not compatible with this
# version" and the theme silently falls back. Found 2026-12-25 after brew
# moved bat 0.26.1 -> 0.27.0; only the pre-commit suite noticed, weeks of
# upgrades later. Nothing custom means no cache to keep, so nothing to do.
# BAT_CMD is overridable so the suite can drive it with a fake bat.
dm_bat_cache_state() {
    local bat="${BAT_CMD:-bat}" cfg cache want have
    cfg=$("$bat" --config-dir 2>/dev/null) || { echo nocustom; return 0; }
    # find, not `ls themes/* syntaxes/*`: one EMPTY folder makes ls exit 1
    # even when the other holds a theme — which read as "nothing custom" on
    # the very machine this check was written for (empty syntaxes/).
    if [ -z "$(find "$cfg/themes" "$cfg/syntaxes" -type f -print -quit 2>/dev/null)" ]; then
        echo nocustom; return 0
    fi
    cache=$("$bat" --cache-dir 2>/dev/null)
    want=$("$bat" --version 2>/dev/null | awk '{print $2; exit}')
    have=$(awk '/^bat_version:/{print $2; exit}' "$cache/metadata.yaml" 2>/dev/null)
    if [ -n "$want" ] && [ "$have" = "$want" ]; then
        echo ok
    else
        echo "stale ${have:-none} ${want:-unknown}"
    fi
}

# Shellcheck every shell script named on stdin (one path per line, relative
# to the current directory — feed it `yadm ls-files` from $HOME). Prints the
# paths that fail, nothing when all pass. Same shebang rule and severity as
# the suite's tracked-script pass, so maintenance and the pre-commit hook
# agree on what "clean" means.
#
# Why daily: brew upgrades shellcheck itself. 0.12.0 added SC2337 and
# herdr-sync went red with no change to the script — surfacing only at the
# next commit, inside an unrelated change. Run after the upgrades, this
# reports a new linter rule the day it lands.
dm_shellcheck_tracked() {
    local f
    while IFS= read -r f; do
        [ -f "$f" ] || continue
        # Here-string, not `head | grep -q`: callers may run under pipefail,
        # where that pipe can report a false failure (SC2337).
        grep -qE '^#!/(usr/(local/)?)?bin/(env +)?(bash|sh)\b' \
            <<<"$(head -1 "$f" 2>/dev/null)" || continue
        shellcheck -S warning "$f" >/dev/null 2>&1 || echo "$f"
    done
}

# Does <branch> exist on <repo>? Prints one of:
#   ok <sha> | missing | unreachable
#
# One `ls-remote --heads` answers both questions, and they need different
# reactions. The old check asked only for the branch, so "branch deleted"
# came back empty exactly like "no network" and was logged as "could not
# reach" — bob's `dev` branch was deleted upstream and the self-update
# skipped quietly for weeks under that message. Bounded like
# dm_launch_probe when a timeout command exists.
dm_git_branch_state() {   # $1 = repo URL or path, $2 = branch
    local tmo out sha
    tmo="${TIMEOUT_CMD:-}"
    [ -n "$tmo" ] || tmo=$(command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null)
    if [ -n "$tmo" ] && command -v "$tmo" >/dev/null 2>&1; then
        out=$("$tmo" 15 git ls-remote --heads "$1" 2>/dev/null) || { echo unreachable; return 0; }
    else
        out=$(git ls-remote --heads "$1" 2>/dev/null) || { echo unreachable; return 0; }
    fi
    sha=$(awk -v ref="refs/heads/$2" '$2 == ref { print $1; exit }' <<<"$out")
    if [ -n "$sha" ]; then echo "ok $sha"; else echo missing; fi
}

# bob rollback dirs (`nightly-<hash>`) that lost their binary. Prints one
# path per line.
#
# Maintenance deletes rollback dirs with `rm -rf`, which removes bin/,
# bob.json and lib/ before share/. A run killed mid-delete (2026-12-01)
# left a nightly-<hash> holding only share/, and bob then failed every
# command on it — `bob ls` included — with "No such file or directory".
# The delete only ran AFTER a successful install, so the wedge could never
# clear itself: 24 days of "bob install nightly failed". A dir with no
# bin/nvim can never be rolled back to, so it is safe to remove BEFORE the
# install as well.
dm_bob_incomplete_rollbacks() {   # $1 = bob data dir
    local d
    for d in "$1"/nightly-*; do
        [ -d "$d" ] || continue
        [ -x "$d/bin/nvim" ] || echo "$d"
    done
}

# Run a command with its stderr ALSO copied to a file; return the
# command's own status. The pipe is a pipeline member, so it has finished
# writing before this returns — no race with the caller reading the file.
dm_tee_stderr() {   # $1 = file, rest = command
    local f="$1"
    shift
    { "$@" 2>&1 1>&3 3>&- | tee "$f" >&2; return "${PIPESTATUS[0]}"; } 3>&1
}

# Packages a brew run failed on, from its stderr. Prints "<name> <kind>"
# per package, once each; kind is `download` (the network: curl resets,
# timeouts) or `other` (anything Homebrew itself refused).
#
# Why: the main log only ever said "✗ FAILED (exit code: 1)". The reason
# went to the separate error log, so a run that upgraded 10 packages and
# lost ONE download read the same as a broken Homebrew.
#
# Two shapes name a failed download and a run may print only ONE of them:
#   Error: x: Download failed for x.
#   Error: Download failed on Cask 'x' with message: …
# Reading only the first made the 2026-12-31 run report "brew upgrade
# failed" for two casks that installed minutes later: its stderr held only
# the second. Names are deduplicated, so a run with both counts once.
dm_brew_failures() {   # $1 = captured brew stderr
    sed -nE -e "s/^Error: Download failed on [A-Za-z ]+ '([^' ]+)[^']*' with message:.*/\\1 Download failed/p" \
        -e 's/^Error: ([[:alnum:]@._+-]+): (.*)$/\1 \2/p' "$1" 2>/dev/null \
        | awk '!seen[$1]++ { print $1, ($2 == "Download" && $3 == "failed") ? "download" : "other" }'
}

# Which of these packages does Homebrew still list as outdated? Prints them
# as Homebrew names them, one per line. Returns 1 when Homebrew could not
# answer, so the caller never reads a failed query as "all current".
#
# Compared by last path component: errors say `orca`, while `brew outdated`
# lists a tap package as `stablyai/orca/orca`.
dm_brew_still_outdated() {   # $@ = package names
    local listed name line
    listed=$(brew outdated --greedy-latest --quiet 2>/dev/null) || return 1
    for name in "$@"; do
        while IFS= read -r line; do
            [ "${line##*/}" = "${name##*/}" ] && { printf '%s\n' "$line"; break; }
        done <<<"$listed"
    done
    return 0
}

# Update every zinit plugin, keeping the output in a file. Returns 0 only
# when zinit finished AND no plugin reported a failure.
#
# TERM is set on purpose. launchd provides none, so zinit's colour codes
# are empty, and its completion cleanup then runs `print -Prn` on a string
# that starts with "-value-,…". zsh reads that as options and the whole
# shell dies with exit 1, AFTER the updates, whenever a plugin carrying
# completions (fzf) was replaced. zinit sends the message to /dev/null, so
# it cannot be recognised in the output; with colours the string starts
# with an escape code and the error does not happen. Reproduced 2026-12-31
# in a copy: TERM unset or dumb exits 1, xterm-256color exits 0.
#
# The second check is the opposite case: zinit exits 0 when a plugin fails
# and only prints "Warning: <plugin> update returned <n>".
dm_zinit_update() {   # $1 = zinit.git dir, $2 = output file
    local rc=0
    TERM=xterm-256color zsh -c "source '$1/zinit.zsh' && zinit update --all --quiet" >"$2" 2>&1 || rc=$?
    if [ "$rc" -eq 0 ] && dm_plain_output "$2" | grep -E 'update returned [1-9]' >/dev/null; then
        rc=1
    fi
    return "$rc"
}

# A captured terminal log as plain text: no colour codes, no progress
# bars, no blank or dots-only lines.
dm_plain_output() {   # $1 = file
    LC_ALL=C tr '\r' '\n' <"$1" 2>/dev/null \
        | LC_ALL=C sed -E $'s/\x1b\\[[0-9;?]*[A-Za-z]//g; s/^\\.+//' \
        | LC_ALL=C grep -vE '^[[:space:]]*$|^[[:space:]]*[#=O-]*#[#=O -]*([0-9.]+%)?[[:space:]]*$' || true
}

# Record what is installed BEFORE the upgrades, so "it worked yesterday"
# has an answer. Nothing else keeps it: the mise, LazyVim, yazi and bob
# steps move versions without logging the old ones, and both lockfiles are
# untracked by design.
#
# One folder per day, kept DM_VERSIONS_KEEP_DAYS days. The first run of a
# day wins: a second `mr` would otherwise replace the "before" state with
# the "after" one. Built under a temporary name and moved into place, so a
# killed run leaves no half-written record under a date.
#
# Every source is optional and bounded, and a source that exits non-zero
# still keeps its output: `brew list --versions` lists everything and then
# fails over one renamed cask. Only folders named as a date are pruned;
# anything else in the directory is not ours.
DM_VERSIONS_KEEP_DAYS=${DM_VERSIONS_KEEP_DAYS:-30}

dm_record_versions() {   # $1 = root dir, $2 = today (YYYY-MM-DD)
    local root="$1" today="$2" tmp cutoff d name bob
    local -a bound=()
    [ -n "$root" ] && [ -n "$today" ] || return 1
    mkdir -p "$root" 2>/dev/null || return 1
    if [ ! -d "$root/$today" ]; then
        [ -n "${TIMEOUT_CMD:-}" ] && bound=("$TIMEOUT_CMD" 60)
        rm -rf "$root"/.partial-*
        tmp="$root/.partial-$$"
        mkdir "$tmp" 2>/dev/null || return 1
        command -v brew >/dev/null 2>&1 \
            && ${bound[@]+"${bound[@]}"} brew list --versions >"$tmp/brew.txt" 2>/dev/null </dev/null
        command -v mise >/dev/null 2>&1 \
            && ${bound[@]+"${bound[@]}"} mise ls >"$tmp/mise.txt" 2>/dev/null </dev/null
        cp "$HOME/.config/nvim/lazy-lock.json" "$tmp/" 2>/dev/null
        cp "$HOME/.config/yazi/package.toml" "$tmp/yazi-package.toml" 2>/dev/null
        for bob in "$HOME/Library/Application Support/bob" "$HOME/.local/share/bob"; do
            [ -f "$bob/nightly/bob.json" ] || continue
            cp "$bob/nightly/bob.json" "$tmp/nvim-nightly.json" 2>/dev/null
            break
        done
        find "$tmp" -type f -empty -delete 2>/dev/null
        # rmdir succeeds only when nothing was recorded: say so, and leave
        # no empty folder that would look like a record.
        rmdir "$tmp" 2>/dev/null && return 1
        mv "$tmp" "$root/$today" 2>/dev/null || { rm -rf "$tmp"; return 1; }
    fi
    # BSD date, then GNU. No cutoff means no pruning, never prune-all.
    cutoff=$(date -v-"${DM_VERSIONS_KEEP_DAYS}"d +%Y%m%d 2>/dev/null \
        || date -d "$DM_VERSIONS_KEEP_DAYS days ago" +%Y%m%d 2>/dev/null)
    case "$cutoff" in ''|*[!0-9]*) return 0 ;; esac
    for d in "$root"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]; do
        [ -d "$d" ] && [ ! -L "$d" ] || continue
        name=${d##*/}
        [ "${name//-/}" -lt "$cutoff" ] && rm -rf "$d"
    done
    return 0
}

# Detect a launchd job that keeps being started and keeps failing, which the
# orphan scan cannot see. That scan asks whether the program PATH exists;
# this asks how the job last ended. The two miss opposite things, and the gap was paid for:
# ai.openclaw.gateway named /opt/homebrew/bin/node — which exists — while
# node exited 1 with MODULE_NOT_FOUND on every launch, 288 times, appending
# a stack trace each time until the error log reached 1.5 GB. Three months,
# invisible, on a machine that had already been taken down once by a full
# disk.
#
# Prints "loop <runs> <exit>" when the job looks like a loop, else "ok".
#
# launchd keeps a run COUNT and the LAST exit code, no history. So "loop"
# means "started many times and the last run failed", which is not proof
# that every run failed: the report must not say more than that.
#
# `(neverexited)` means STILL RUNNING and is the healthy case — a first
# pass that flagged any non-zero-looking value reported eight healthy
# agents, so the numeric test is load-bearing rather than tidiness.
#
# A single failure is not a loop: measured on this machine, the two real
# loops sat at 288 and 300 runs while one-off failures sat at 1 and 2, so
# the threshold has wide air on both sides (n=2 loops, n=2 one-offs).
DM_LAUNCHD_LOOP_MIN_RUNS=${DM_LAUNCHD_LOOP_MIN_RUNS:-5}

dm_launchd_loop_check() {   # $1 = label; optional $2 = `launchctl print` text
    local label="$1" info="${2-}" ec rn
    if [ -z "$info" ]; then
        info=$(launchctl print "gui/$(id -u)/$label" 2>/dev/null) || return 1
    fi
    [ -n "$info" ] || return 1
    ec=$(printf '%s\n' "$info" | awk -F'= ' '/last exit code/{print $2; exit}' | tr -d ' ')
    rn=$(printf '%s\n' "$info" | awk -F'= ' '/^[[:space:]]*runs/{print $2; exit}' | tr -d ' ')
    # Only a NUMERIC non-zero exit counts. "(neverexited)" is a running job.
    # The code may carry a LABEL — launchctl prints 78:EX_CONFIG — so take
    # the leading number before testing. A first version rejected the whole
    # string as non-numeric and called synergy3's 300-run EX_CONFIG loop
    # healthy, which is the case this function exists to catch.
    ec=${ec%%:*}
    case "$ec" in
        ''|0|*[!0-9]*) echo ok; return 0 ;;
    esac
    case "$rn" in ''|*[!0-9]*) echo ok; return 0 ;; esac
    if [ "$rn" -ge "$DM_LAUNCHD_LOOP_MIN_RUNS" ]; then
        echo "loop $rn $ec"
    else
        echo ok
    fi
}

# Is this non-zero exit the job's normal way to say "nothing to do"? Prints
# the reason and returns 0 only on evidence from the job's own log.
#
# Setapp's updater exits 1 whenever there is no update: 13 to 25 starts, a
# warning every day, nothing wrong. Exempting the label would also hide a
# broken updater, so read its log: the LAST updater line must be Sparkle's
# "no update" (SUSparkleErrorDomain 1001). The lifecycle line counts as an
# updater line, so a start that died before checking is still reported, and
# so is a log too old to describe the last run.
dm_launchd_expected_exit() {   # $1 = label, $2 = exit code
    local dir f last=""
    [ "$1:$2" = "com.setapp.DesktopClient.SetappUpdater:1" ] || return 1
    dir="${DM_SETAPP_LOG_DIR:-$HOME/Library/Logs/Setapp}"
    [ -d "$dir" ] || return 1
    # Dated names, so glob order is time order and the last match is newest.
    while IFS= read -r f; do
        f=$(grep -F '[com.setapp.updater' "$f" 2>/dev/null | tail -1)
        [ -n "$f" ] && last="$f"
    done <<<"$(find "$dir" -name 'com.setapp *.log' -mtime -2 2>/dev/null | sort)"
    case "$last" in
        *'(domain=SUSparkleErrorDomain, code=1001)'*) echo "its log says no update was available"; return 0 ;;
    esac
    return 1
}
