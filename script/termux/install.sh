#!/usr/bin/env bash
# Installs the built OpenCode binary and the Termux launcher into $PREFIX/bin.
set -euo pipefail

: "${PREFIX:?PREFIX is not set}"

script_dir=$(cd "$(dirname "$0")" && pwd)
binary="$script_dir/../../packages/cli/dist/cli-linux-arm64-android/bin/opencode"

mkdir -p "$PREFIX/bin"

# Replace files by rename, never by writing over a running executable
# (cp/truncate on a busy binary fails with "Text file busy"; rename does not).
stage() { # <source> <destination> <mode>
  tmp="$2.new.$$"
  trap 'rm -f "$tmp"' EXIT
  cp "$1" "$tmp"
  chmod "$3" "$tmp"
  mv -f "$tmp" "$2"
  trap - EXIT
}

stage "$binary" "$PREFIX/bin/opencode.bin" 755
stage "$script_dir/launcher.sh" "$PREFIX/bin/opencode-launcher" 755

wrapper="$PREFIX/bin/opencode.new.$$"
trap 'rm -f "$wrapper"' EXIT
cat > "$wrapper" <<EOF
#!$PREFIX/bin/bash
if [ -f "$PREFIX/lib/opencode/opencode-pty" ]; then
  export OPENCODE_PTY_BIN="\${OPENCODE_PTY_BIN:-$PREFIX/lib/opencode/opencode-pty}"
fi
exec "$PREFIX/bin/opencode-launcher" "$PREFIX/bin/opencode.bin" "\$@"
EOF
chmod 755 "$wrapper"
mv -f "$wrapper" "$PREFIX/bin/opencode"
trap - EXIT
