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
# Run on the device after `script/termux/install.sh`.
set -euo pipefail

opencode=${OPENCODE_BIN:-opencode}
timeout_seconds=${SMOKE_TIMEOUT:-5}
# Bun prints this for a trapped syscall; the shell only sees the exit code.
# "Bad system call" is the kernel's SIGSYS message, but any aborted startup that
# names a syscall counts too (a seccomp kill can also surface as EPERM).
seccomp_pattern='SIGSYS|Bad system call|syscall'

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

command -v "$opencode" >/dev/null || fail "$opencode is not on PATH (run script/termux/install.sh first)"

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
timeout "$timeout_seconds" "$opencode" </dev/null >"$log" 2>&1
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

echo "PASS: no seccomp trap (version, run --help and startup)"
