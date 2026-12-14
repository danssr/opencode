#!/usr/bin/env bash
# Installs OpenCode for Termux from the prebuilt artifacts in the single
# GitHub release, so nothing is compiled on the device:
#   https://github.com/danssr/opencode/releases/tag/termux
#
# Requires: git clone of this fork with `bun install` done once (for node_modules),
# curl, sha256sum, xz and PREFIX (set by Termux).
#
# Usage: bash script/termux/install-prebuilt.sh [--refresh]
#   --refresh  re-download even when the cached file already matches its hash
set -euo pipefail

: "${PREFIX:?PREFIX is not set}"

repo=danssr/opencode
tag=termux
base=https://github.com/$repo/releases/download/$tag

# Pinned hashes of the release assets; update them together with the assets.
sha_opentui=bd9ff71d94235594babe28376da6cced66cc5b0610ebd9d90820463cd5013322
sha_bun_pty=6463dd69eb459f433c9d3bc0a96276613a3182f801ec05f5dd4df84acae3a0ef
sha_cli=868850a44ce462ac0fe431a07e49ed675384bffd780ad49b818c6870f1b142e0
sha_pty=d7f5a2bdcc2ea308f52eebf59bad3b7a526dee28df1b88bca08efb039971f754

refresh=false
for arg in "$@"; do
  case "$arg" in
    --refresh) refresh=true ;;
    *) echo "error: unknown argument: $arg (usage: $0 [--refresh])" >&2; exit 2 ;;
  esac
done

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$script_dir/../.." && pwd)
work=${TMPDIR:-$PREFIX/tmp}/opencode-prebuilt
mkdir -p "$work"

fetch() { # <asset name> <sha256>
  file="$work/$1"
  if [ "$refresh" = true ] || [ ! -f "$file" ] || [ "$(sha256sum "$file" | cut -d' ' -f1)" != "$2" ]; then
    echo ">>> Downloading $1"
    curl -fL --retry 3 -o "$file" "$base/$1"
  fi
  actual=$(sha256sum "$file" | cut -d' ' -f1)
  [ "$actual" = "$2" ] || { echo "error: sha256 mismatch for $1: got $actual, want $2" >&2; exit 1; }
}

command -v xz >/dev/null || { echo "error: xz is required (pkg install xz-utils)" >&2; exit 1; }

fetch libopentui.so "$sha_opentui"
fetch librust_pty_arm64.so "$sha_bun_pty"
fetch opencode-pty-android-arm64 "$sha_pty"
fetch opencode-linux-arm64-android.xz "$sha_cli"

echo ">>> Installing the OpenTUI renderer"
mkdir -p "$PREFIX/lib/opentui"
cp "$work/libopentui.so" "$PREFIX/lib/opentui/libopentui.so"
chmod 755 "$PREFIX/lib/opentui/libopentui.so"

echo ">>> Installing bun-pty's rust-pty library"
pty_dir=$(find "$repo_root" -type d -path '*/bun-pty/rust-pty/target/release' 2>/dev/null | head -1)
[ -n "$pty_dir" ] || { echo "error: bun-pty not found under $repo_root; run 'bun install' there first" >&2; exit 1; }
cp "$work/librust_pty_arm64.so" "$pty_dir/librust_pty_arm64.so"
chmod 755 "$pty_dir/librust_pty_arm64.so"

echo ">>> Installing the persistent PTY daemon"
mkdir -p "$PREFIX/lib/opencode"
cp "$work/opencode-pty-android-arm64" "$PREFIX/lib/opencode/opencode-pty"
chmod 755 "$PREFIX/lib/opencode/opencode-pty"

echo ">>> Installing the CLI"
mkdir -p "$repo_root/packages/cli/dist/cli-linux-arm64-android/bin"
binary="$repo_root/packages/cli/dist/cli-linux-arm64-android/bin/opencode"
xz -dc "$work/opencode-linux-arm64-android.xz" >"$binary.new"
chmod 755 "$binary.new"
mv -f "$binary.new" "$binary"
"$repo_root/script/termux/install.sh"

echo ">>> Installed. Run: opencode"
