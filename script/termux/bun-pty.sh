#!/usr/bin/env bash
# Rebuilds bun-pty's rust-pty shared library for bionic (Android aarch64) and
# installs it as librust_pty_arm64.so in the bun-pty package under
# node_modules, where bun-pty's src/terminal.ts dlopens it.
#
# Run this on the device after `bun install`: it needs Termux's rust (cargo),
# git, readelf and either clang or ndk-multilib. The npm tarball only ships
# prebuilt glibc/musl libraries (no Rust source), so the source is taken from
# the matching bun-pty git tag.
#
# Cross builds (x86_64 host) also work with either the Android NDK (set NDK)
# or Termux's rust-lld plus the bionic sysroot from ndk-multilib. On a non-bionic
# host the build is not installed unless --install is given (the previous library
# is backed up first), because node_modules' librust_pty_arm64.so is also what the
# linux-arm64 (glibc) CLI build embeds.
set -euo pipefail

: "${PREFIX:?PREFIX is not set}"

# Cross builds write into the same node_modules slot that the linux-arm64
# (glibc) target embeds, so installing there needs an explicit --install.
do_install=false
for arg in "$@"; do
  case "$arg" in
    --install) do_install=true ;;
    *) echo "error: unknown argument: $arg (usage: $0 [--install])" >&2; exit 2 ;;
  esac
done

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$script_dir/../.." && pwd)

command -v cargo >/dev/null || { echo "error: cargo is required (pkg install rust)" >&2; exit 1; }
command -v git >/dev/null || { echo "error: git is required" >&2; exit 1; }
command -v readelf >/dev/null || { echo "error: readelf is required (pkg install binutils)" >&2; exit 1; }

# bun-pty as installed by `bun install`; packages/core depends on it.
install_dir=$(readlink -f "$repo_root/packages/core/node_modules/bun-pty" 2>/dev/null || true)
if [ -z "$install_dir" ] || [ ! -d "$install_dir" ]; then
  install_dir=$(find "$repo_root/node_modules/.bun" -maxdepth 3 -type d -path "*/bun-pty@*/node_modules/bun-pty" 2>/dev/null | head -1)
fi
if [ -z "$install_dir" ] || [ ! -d "$install_dir" ]; then
  echo "error: bun-pty is not installed; run bun install first" >&2
  exit 1
fi

version=$(sed -n 's/^[[:space:]]*"version": "\([^"]*\)".*/\1/p' "$install_dir/package.json" | head -1)
[ -n "$version" ] || { echo "error: cannot read bun-pty's version from $install_dir/package.json" >&2; exit 1; }

src_dir=${BUN_PTY_SRC:-$repo_root/.cache/bun-pty-src}
src_url=https://github.com/sursaone/bun-pty.git
src_tag="v$version"

if [ -d "$src_dir/.git" ] && [ "$(git -C "$src_dir" describe --tags --exact-match 2>/dev/null || true)" != "$src_tag" ]; then
  rm -rf "$src_dir"
fi
if [ ! -d "$src_dir/.git" ]; then
  echo ">>> Cloning bun-pty $src_tag into $src_dir"
  mkdir -p "$(dirname "$src_dir")"
  git clone --depth 1 --branch "$src_tag" "$src_url" "$src_dir"
fi

manifest="$src_dir/rust-pty/Cargo.toml"
[ -f "$manifest" ] || { echo "error: $manifest not found; bun-pty $src_tag has no rust-pty source" >&2; exit 1; }

# portable-pty 0.8.1 pulls termios 0.2.2, which has no android os module, so
# the crate does not compile for aarch64-linux-android. portable-pty 0.9 uses
# serial2 and builds for android.
if grep -q 'portable-pty = { version = "0.8.1"' "$manifest"; then
  echo ">>> Bumping portable-pty 0.8.1 -> 0.9 for android"
  sed -i 's/portable-pty = { version = "0.8.1"/portable-pty = { version = "0.9"/' "$manifest"
fi
grep -q 'portable-pty = { version = "0.9"' "$manifest" ||
  { echo "error: bun-pty $src_tag pins an unknown portable-pty; update this script" >&2; exit 1; }

target=
if [ "$(uname -m)" = "aarch64" ]; then
  echo ">>> Native bionic build (no cross target)"
else
  target=aarch64-linux-android
  if [ -n "${NDK:-}" ]; then
    toolchain="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"
    linker="$toolchain/aarch64-linux-android${ANDROID_API:-28}-clang"
    [ -x "$linker" ] || { echo "error: missing NDK linker $linker" >&2; exit 1; }
    export "CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=$linker"
    export "CC_aarch64_linux_android=$linker"
    export "AR_aarch64_linux_android=$toolchain/llvm-ar"
  else
    # Termux ships rust-lld but no android clang; ndk-multilib provides the
    # bionic sysroot libraries.
    rust_lld="$(rustc --print sysroot)/lib/rustlib/$(rustc -vV | sed -n 's/^host: //p')/bin/rust-lld"
    [ -x "$rust_lld" ] || { echo "error: rust-lld not found at $rust_lld; set NDK" >&2; exit 1; }
    sysroot_libs="$PREFIX/opt/ndk-multilib/aarch64-linux-android/lib"
    [ -d "$sysroot_libs" ] || { echo "error: $sysroot_libs not found (pkg install ndk-multilib); or set NDK" >&2; exit 1; }
    lld_dir=$(mktemp -d)
    trap 'rm -rf "$lld_dir"' EXIT
    cat >"$lld_dir/ld.lld" <<EOF
#!/usr/bin/env bash
exec "$rust_lld" -flavor gnu "\$@"
EOF
    chmod +x "$lld_dir/ld.lld"
    export PATH="$lld_dir:$PATH"
    export CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER="$lld_dir/ld.lld"
    export CARGO_TARGET_AARCH64_LINUX_ANDROID_RUSTFLAGS="-L $sysroot_libs -L $PREFIX/aarch64-linux-android/lib"
  fi
  if command -v rustup >/dev/null; then
    rustup target list --installed | grep -qx "$target" || rustup target add "$target"
  fi
  echo ">>> Cross building for $target"
fi

(cd "$src_dir/rust-pty" && cargo build --release ${target:+--target "$target"})

if [ -n "$target" ]; then
  built="$src_dir/rust-pty/target/$target/release/librust_pty.so"
else
  built="$src_dir/rust-pty/target/release/librust_pty.so"
fi
[ -f "$built" ] || { echo "error: build produced no $built" >&2; exit 1; }

# Gates: bionic only, with the full FFI surface bun-pty's terminal.ts expects.
readelf -h "$built" | grep -q "AArch64" || { echo "error: not an aarch64 object: $built" >&2; exit 1; }
needed=$(readelf -d "$built" | sed -n 's/.*NEEDED.*\[\(.*\)\].*/\1/p')
if printf '%s\n' "$needed" | grep -Eq '^lib(c|m|dl|pthread|rt)\.so\.[0-9]'; then
  echo "error: glibc-linked NEEDED found: $needed" >&2
  exit 1
fi
exports=$(readelf --dyn-syms "$built" | grep -c ' bun_pty_' || true)
[ "$exports" -ge 8 ] || { echo "error: expected 8 bun_pty_* exports, found $exports" >&2; exit 1; }

dest_dir="$install_dir/rust-pty/target/release"
dest="$dest_dir/librust_pty_arm64.so"
if [ ! -f /system/bin/linker64 ] && [ "$do_install" != true ]; then
  echo ">>> Built $built (bionic aarch64)"
  echo ">>> Not installed: this is not a bionic host and --install was not given."
  echo ">>> Re-run with --install to replace $dest (the glibc arm64 library is backed up)."
  exit 0
fi
mkdir -p "$dest_dir"
if [ -f "$dest" ]; then
  backup="$dest.glibc-$(date +%Y%m%d%H%M%S)"
  cp -p "$dest" "$backup"
  echo ">>> Backed up the previous library to $backup (restore: cp '$backup' '$dest')"
fi
install -m 0755 "$built" "$dest"
echo ">>> Installed $dest"
echo ">>> NEEDED: $(printf '%s ' "$needed")"
echo ">>> Rebuild the CLI to embed it (the .so is bundled at compile time); dev mode picks it up directly."
