#!/usr/bin/env bash
# Builds the opencode-pty daemon for bionic (Android aarch64) and installs it to
# $PREFIX/lib/opencode/opencode-pty, where the Termux launcher points
# OPENCODE_PTY_BIN. The CLI embeds the glibc linux-arm64 helper, which cannot
# run on bionic, so persistent PTYs need this binary instead.
#
# Run on the device after `bun install`: it needs Termux's rust (cargo, rust-lld),
# git, zig 0.16.x and the bionic sysroot from ndk-multilib. On a cross host set
# TERMUX_SYSROOT (or PREFIX) to the Termux usr tree and ANDROID_NDK_HOME to an
# NDK-shaped sysroot for Ghostty's Zig build.
set -euo pipefail

: "${PREFIX:?PREFIX is not set}"

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$script_dir/../.." && pwd)
src_dir="$repo_root/packages/process-daemon"

command -v cargo >/dev/null || { echo "error: cargo is required (pkg install rust)" >&2; exit 1; }
command -v zig >/dev/null || { echo "error: zig 0.16.x is required" >&2; exit 1; }

target=
if [ "$(uname -m)" = "aarch64" ]; then
  echo ">>> Native bionic build (no cross target)"
else
  target=aarch64-linux-android
  rust_lld="$(rustc --print sysroot)/lib/rustlib/$(rustc -vV | sed -n 's/^host: //p')/bin/rust-lld"
  [ -x "$rust_lld" ] || { echo "error: rust-lld not found at $rust_lld" >&2; exit 1; }
  sysroot_libs="${TERMUX_SYSROOT:-$PREFIX}/opt/ndk-multilib/aarch64-linux-android/lib"
  [ -d "$sysroot_libs" ] || { echo "error: $sysroot_libs not found (pkg install ndk-multilib)" >&2; exit 1; }
  lld_dir=$(mktemp -d)
  trap 'rm -rf "$lld_dir"' EXIT
  # bionic's crt objects provide _start; rust-lld does not add them itself.
  crt_dir="${TERMUX_SYSROOT:-$PREFIX}/aarch64-linux-android/lib"
  cat >"$lld_dir/ld.lld" <<EOF
#!/usr/bin/env bash
exec "$rust_lld" -flavor gnu "$crt_dir/crtbegin_dynamic.o" "\$@" "$crt_dir/crtend_android.o"
EOF
  chmod +x "$lld_dir/ld.lld"
  export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$lld_dir/ld.lld"
  export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-L $sysroot_libs -L $crt_dir -C link-arg=--dynamic-linker -C link-arg=/system/bin/linker64"
  if command -v rustup >/dev/null; then
    rustup target list --installed | grep -qx "$target" || rustup target add "$target"
  fi
  echo ">>> Cross building for $target"
fi

(cd "$src_dir" && cargo build --release ${target:+--target "$target"})

built="$src_dir/target${target:+/$target}/release/opencode-pty"
[ -f "$built" ] || { echo "error: build produced no $built" >&2; exit 1; }

readelf -h "$built" | grep -q "AArch64" || { echo "error: not an aarch64 object: $built" >&2; exit 1; }
needed=$(readelf -d "$built" | sed -n 's/.*NEEDED.*\[\(.*\)\].*/\1/p')
if printf '%s\n' "$needed" | grep -Eq '^lib(c|m|dl|pthread|rt)\.so\.[0-9]'; then
  echo "error: glibc-linked NEEDED found: $needed" >&2
  exit 1
fi

mkdir -p "$PREFIX/lib/opencode"
install -m 0755 "$built" "$PREFIX/lib/opencode/opencode-pty"
echo ">>> Installed $PREFIX/lib/opencode/opencode-pty"
echo ">>> NEEDED: $(printf '%s ' $needed)"
