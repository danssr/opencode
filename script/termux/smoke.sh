#!/usr/bin/env bash
# Smoke test for an OpenCode install on Termux/Android.
#
# Android's seccomp policy traps syscalls Bun uses (close_range, openat2,
# fchmodat2, ...). A trapped syscall kills the process with SIGSYS, which the
# shell reports as exit 159 and the kernel logs as "Bad system call". This script
# runs the installed binary's cheap commands, then starts the TUI once and fails
# if it died from SIGSYS, so a missing ENOSYS fallback shows up here instead of
# as a mysterious crash later.
#
# The same run also checks the parcel watcher through the opencode log: without
# its android binding the TUI still runs, but file watching is dead and the log
# says "watcher backend not supported".
#
# Run on the device after `script/termux/install.sh`, from a git repository so
# the location watcher has something to subscribe to.
set -euo pipefail

opencode=${OPENCODE_BIN:-opencode}
timeout_seconds=${SMOKE_TIMEOUT:-5}
log_dir=${SMOKE_LOG_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/opencode/log}
# Bun prints this for a trapped syscall; the shell only sees the exit code.
# "Bad system call" is the kernel's SIGSYS message, but any aborted startup that
# names a syscall counts too (a seccomp kill can also surface as EPERM).
seccomp_pattern='SIGSYS|Bad system call|syscall'

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

# The most recently written opencode log, or nothing when none exists yet.
latest_log() {
  find "$log_dir" -maxdepth 1 -name 'opencode*.log' -type f -printf '%T@ %p\n' 2>/dev/null |
    sort -n | tail -1 | cut -d' ' -f2- || true
}

command -v "$opencode" >/dev/null || fail "$opencode is not on PATH (run script/termux/install.sh first)"
command -v timeout >/dev/null || fail "timeout is required (pkg install coreutils)"

echo ">>> $opencode --version"
"$opencode" --version || fail "--version exited with $? (a SIGSYS crash is 159)"

echo ">>> $opencode run --help"
"$opencode" run --help >/dev/null || fail "run --help exited with $?"

# Start the TUI with no terminal input and let the timeout stop it. A clean
# timeout (124) or an interrupt (130) means it survived startup; any other
# status came from the process itself.
log=$(mktemp)
trap 'rm -f "$log"' EXIT
echo ">>> starting $opencode for ${timeout_seconds}s"
set +e
timeout -k 2 "$timeout_seconds" "$opencode" </dev/null >"$log" 2>&1
status=$?
set -e

if [ "$status" -eq 159 ]; then
  cat "$log" >&2
  fail "the binary was killed by SIGSYS (exit 159): seccomp trapped a syscall"
fi
if grep -Eq "$seccomp_pattern" "$log"; then
  cat "$log" >&2
  fail "the startup log mentions a seccomp trap"
fi
if [ "$status" -ne 0 ] && [ "$status" -ne 124 ] && [ "$status" -ne 130 ]; then
  cat "$log" >&2
  fail "opencode exited with $status during startup"
fi

# Watcher stage: the newest opencode log records what the startup run did. A
# missing binding is only logged, so the TUI passing above does not prove the
# watcher works. The log is shared and appended, so the message names it.
newest_log=$(latest_log)
if [ -z "$newest_log" ]; then
  fail "no opencode log in $log_dir (set SMOKE_LOG_DIR) to check the watcher"
fi
echo ">>> checking the watcher in $newest_log"
if grep -q 'watcher backend not supported' "$newest_log"; then
  grep 'watcher backend not supported' "$newest_log" >&2
  fail "the watcher backend is not supported: the parcel-watcher binding did not load"
fi
if ! grep -q 'watcher started' "$newest_log"; then
  fail "no 'watcher started' in $newest_log; run this from a git repository and check the watcher"
fi

echo "PASS: no seccomp trap and the watcher started (version, run --help and startup)"
