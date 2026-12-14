#!/usr/bin/env bash
# Builds the Termux .deb for OpenCode from prebuilt artifacts.
#
# Inputs (env, all optional except on a host without the artifacts):
#   OPENCODE_BIN       CLI binary   (default packages/cli/dist/cli-linux-arm64-android/bin/opencode)
#   LIBOPENTUI_SO      renderer     (default $PREFIX/lib/opentui/libopentui.so)
#   LIBRUST_PTY_SO     bun-pty lib  (default: the bun-pty release slot under node_modules)
#   OPENCODE_PTY_BIN   PTY daemon   (default $PREFIX/lib/opencode/opencode-pty)
#   OPENCODE_DEB_VERSION   default: the root package.json version
#   OPENCODE_DEB_REVISION  default: 1
#   OPENCODE_DEB_OUTPUT    default: <repo>/dist
#   OPENCODE_DEB_MAINTAINER
#
# Requires dpkg-deb (Termux: pkg install dpkg; Debian/Ubuntu: dpkg).
set -euo pipefail

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$script_dir/../.." && pwd)

termux_prefix=/data/data/com.termux/files/usr
version=${OPENCODE_DEB_VERSION:-$(sed -n 's/^[[:space:]]*"version": "\([^"]*\)".*/\1/p' "$repo_root/package.json" | head -1)}
revision=${OPENCODE_DEB_REVISION:-1}
output=${OPENCODE_DEB_OUTPUT:-$repo_root/dist}
maintainer=${OPENCODE_DEB_MAINTAINER:-danssr <danssr@users.noreply.github.com>}
binary=${OPENCODE_BIN:-$repo_root/packages/cli/dist/cli-linux-arm64-android/bin/opencode}
opentui=${LIBOPENTUI_SO:-${PREFIX:-}/lib/opentui/libopentui.so}
rust_pty=${LIBRUST_PTY_SO:-$(find "$repo_root/node_modules/.bun" -maxdepth 6 -type f -path '*/bun-pty/rust-pty/target/release/librust_pty_arm64.so' 2>/dev/null | head -1)}
pty_bin=${PTY_BIN:-${PREFIX:-}/lib/opencode/opencode-pty}

command -v dpkg-deb >/dev/null || { echo "error: dpkg-deb is required (pkg install dpkg)" >&2; exit 1; }
[ -f "$binary" ] || { echo "error: CLI binary not found: $binary (set OPENCODE_BIN)" >&2; exit 1; }
[ -f "$opentui" ] || { echo "error: libopentui.so not found: $opentui (set LIBOPENTUI_SO)" >&2; exit 1; }

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
root="$stage$termux_prefix"
mkdir -p "$root/bin" "$root/lib/opentui" "$root/lib/opencode" "$stage/DEBIAN"

cp "$binary" "$root/bin/opencode.bin"
cp "$script_dir/launcher.sh" "$root/bin/opencode-launcher"
cp "$opentui" "$root/lib/opentui/libopentui.so"
if [ -n "$rust_pty" ] && [ -f "$rust_pty" ]; then
  cp "$rust_pty" "$root/lib/opencode/librust_pty_arm64.so"
else
  echo ">>> warning: no librust_pty_arm64.so found; the terminal will fail unless BUN_PTY_LIB is set" >&2
fi
if [ -n "$pty_bin" ] && [ -f "$pty_bin" ]; then
  cp "$pty_bin" "$root/lib/opencode/opencode-pty"
else
  echo ">>> warning: no opencode-pty found; persistent PTYs will fall back unless OPENCODE_PTY_BIN is set" >&2
fi

cat >"$root/bin/opencode" <<EOF
#!$termux_prefix/bin/bash
# Installed by the opencode Termux package.
if [ -f "$termux_prefix/lib/opencode/librust_pty_arm64.so" ]; then
  export BUN_PTY_LIB="\${BUN_PTY_LIB:-$termux_prefix/lib/opencode/librust_pty_arm64.so}"
fi
if [ -f "$termux_prefix/lib/opencode/opencode-pty" ]; then
  export OPENCODE_PTY_BIN="\${OPENCODE_PTY_BIN:-$termux_prefix/lib/opencode/opencode-pty}"
fi
exec "$termux_prefix/bin/opencode-launcher" "$termux_prefix/bin/opencode.bin" "\$@"
EOF
chmod 755 "$root/bin/opencode" "$root/bin/opencode.bin" "$root/bin/opencode-launcher"

installed_size=$(du -sk "$root" | cut -f1)
cat >"$stage/DEBIAN/control" <<EOF
Package: opencode
Version: $version-$revision
Architecture: aarch64
Maintainer: $maintainer
Installed-Size: $installed_size
Depends: bash
Section: utils
Priority: optional
Homepage: https://github.com/danssr/opencode
Description: OpenCode AI coding agent, natively built for Termux (bionic aarch64)
 A self-contained build of the OpenCode CLI for Termux on Android: the Bun
 runtime compiled against bionic, the OpenTUI renderer, and the bun-pty native
 terminal library.
EOF

mkdir -p "$output"
deb="$output/opencode_${version}-${revision}_aarch64.deb"
dpkg-deb --root-owner-group -Zxz --build "$stage" "$deb" >/dev/null
echo ">>> Built $deb"
dpkg-deb -f "$deb" Package Version Architecture Installed-Size
