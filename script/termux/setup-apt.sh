#!/usr/bin/env bash
# Adds the OpenCode Termux APT source, so `pkg install opencode` and
# `pkg upgrade` work like any other Termux package.
#
# The repository is a flat APT repo published as release assets:
#   https://github.com/danssr/opencode/releases/download/termux/
#
# Usage: setup-apt.sh [--remove]
set -euo pipefail

: "${PREFIX:?run this inside Termux (PREFIX is not set)}"

repo=danssr/opencode
tag=termux
key_url=https://raw.githubusercontent.com/$repo/termux-native/apt/opencode-termux.gpg
key_sha256=6edf27c5de7b81b1c368289b342a3a0f83b699b0cf604c1b4c77c5d42e049865
key_file=$PREFIX/etc/apt/keyrings/opencode-termux.gpg
source_file=$PREFIX/etc/apt/sources.list.d/opencode-termux.list
source_line="deb [signed-by=$key_file arch=aarch64] https://github.com/$repo/releases/download/$tag/ ./"

if [ "${1:-}" = "--remove" ]; then
  rm -f "$source_file" "$key_file"
  echo ">>> Removed the OpenCode APT source. Run: apt update"
  exit 0
fi

for tool in curl sha256sum apt-get install mktemp; do
  command -v "$tool" >/dev/null || { echo "error: missing $tool" >&2; exit 1; }
done
[ "$(dpkg --print-architecture)" = aarch64 ] || {
  echo "error: the OpenCode Termux packages are aarch64 only" >&2
  exit 1
}

mkdir -p "$(dirname "$key_file")" "$(dirname "$source_file")"
tmp=$(mktemp "$PREFIX/tmp/opencode-key.XXXXXX")
trap 'rm -f "$tmp"' EXIT
curl -fsSL "$key_url" -o "$tmp"
actual=$(sha256sum "$tmp" | cut -d' ' -f1)
[ "$actual" = "$key_sha256" ] || { echo "error: key checksum mismatch: $actual" >&2; exit 1; }
install -m 644 "$tmp" "$key_file"
printf '%s\n' "$source_line" >"$source_file"

echo ">>> Added $source_file"
apt-get update
echo ">>> Install with: pkg install opencode"
