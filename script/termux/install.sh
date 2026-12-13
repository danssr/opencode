#!/usr/bin/env bash
# Installs the built OpenCode binary and the Termux launcher into $PREFIX/bin.
set -euo pipefail

: "${PREFIX:?PREFIX is not set}"

script_dir=$(cd "$(dirname "$0")" && pwd)
binary="$script_dir/../../packages/cli/dist/opencode-linux-arm64-android/bin/opencode"

mkdir -p "$PREFIX/bin"
cp "$binary" "$PREFIX/bin/opencode.bin"
cp "$script_dir/launcher.sh" "$PREFIX/bin/opencode-launcher"
cat > "$PREFIX/bin/opencode" <<EOF
#!/usr/bin/env bash
exec "$PREFIX/bin/opencode-launcher" "$PREFIX/bin/opencode.bin" "\$@"
EOF
chmod +x "$PREFIX/bin/opencode.bin" "$PREFIX/bin/opencode-launcher" "$PREFIX/bin/opencode"
