#!/usr/bin/env bash
# Generates a flat APT index for a Termux repository from .deb files.
#
# Usage: apt-index.sh <directory> [--key <gpg-key-id>]
#
# Writes Packages, Packages.gz and Release into <directory>, and with --key also
# InRelease and Release.gpg. Set APT_GPG_PASSPHRASE for a passphrase-protected
# key (used with --pinentry-mode loopback).
#
# The user side is one source line:
#   deb [signed-by=$PREFIX/etc/apt/keyrings/opencode.gpg arch=aarch64] \
#     https://github.com/danssr/opencode/releases/latest/download/ ./
set -euo pipefail

dir=${1:?usage: $0 <directory> [--key <gpg-key-id>]}
shift
key=
while [ $# -gt 0 ]; do
  case "$1" in
    --key) key=${2:?--key needs an id}; shift 2 ;;
    *) echo "error: unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -d "$dir" ] || { echo "error: not a directory: $dir" >&2; exit 1; }
command -v dpkg-deb >/dev/null || { echo "error: dpkg-deb is required" >&2; exit 1; }

debs=$(find "$dir" -maxdepth 1 -name '*.deb' | sort)
[ -n "$debs" ] || { echo "error: no .deb files in $dir" >&2; exit 1; }

: >"$dir/Packages"
for deb in $debs; do
  {
    dpkg-deb -f "$deb"
    echo "Filename: $(basename "$deb")"
    echo "Size: $(stat -c %s "$deb")"
    echo "SHA256: $(sha256sum "$deb" | cut -d' ' -f1)"
    echo
  } >>"$dir/Packages"
done
gzip -9 -n -c "$dir/Packages" >"$dir/Packages.gz"

{
  echo "Origin: opencode-termux"
  echo "Label: opencode-termux"
  echo "Suite: stable"
  echo "Codename: termux"
  echo "Architectures: aarch64"
  echo "Components: main"
  echo "Description: OpenCode for Termux (native aarch64)"
  echo "Date: $(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S UTC')"
  echo "SHA256:"
  for file in Packages Packages.gz; do
    echo " $(sha256sum "$dir/$file" | cut -d' ' -f1) $(stat -c %s "$dir/$file") $file"
  done
} >"$dir/Release"

if [ -n "$key" ]; then
  gpg_args=(--batch --yes --local-user "$key")
  if [ -n "${APT_GPG_PASSPHRASE:-}" ]; then
    gpg_args+=(--pinentry-mode loopback --passphrase "$APT_GPG_PASSPHRASE")
  fi
  gpg "${gpg_args[@]}" --detach-sign -o "$dir/Release.gpg" "$dir/Release"
  gpg "${gpg_args[@]}" --clearsign -o "$dir/InRelease" "$dir/Release"
  echo ">>> Signed $dir/InRelease and $dir/Release.gpg with $key"
else
  echo ">>> No --key: wrote unsigned $dir/Packages, Packages.gz and Release" >&2
fi
