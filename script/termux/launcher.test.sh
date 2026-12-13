#!/usr/bin/env bash
set -euo pipefail
PREFIX=$(mktemp -d)
export PREFIX LD_PRELOAD=libtermux-exec.so TMPDIR=
mkdir -p "$PREFIX/tmp" "$PREFIX/etc/tls" "$PREFIX/bin"
touch "$PREFIX/etc/tls/cert.pem"
cat > "$PREFIX/bin/opencode.bin" <<'EOF'
#!/usr/bin/env bash
echo "LD_PRELOAD=${LD_PRELOAD:-unset}"
echo "TMPDIR=$TMPDIR"
echo "SSL_CERT_FILE=${SSL_CERT_FILE:-unset}"
echo "LD_LIBRARY_PATH=${LD_LIBRARY_PATH:-unset}"
echo "OPENTUI_LIB_PATH=${OPENTUI_LIB_PATH:-unset}"
EOF
chmod +x "$PREFIX/bin/opencode.bin"
bash "$(dirname "$0")/launcher.sh" "$PREFIX/bin/opencode.bin" > out.txt
OPENTUI_LIB_PATH="$PREFIX/override/libopentui.so" bash "$(dirname "$0")/launcher.sh" "$PREFIX/bin/opencode.bin" > out.override.txt
grep -q 'LD_PRELOAD=unset' out.txt
grep -q "TMPDIR=$PREFIX/tmp" out.txt
grep -q "SSL_CERT_FILE=$PREFIX/etc/tls/cert.pem" out.txt
grep -q "LD_LIBRARY_PATH=$PREFIX/lib" out.txt
grep -q "OPENTUI_LIB_PATH=$PREFIX/lib/opentui/libopentui.so" out.txt
grep -q "OPENTUI_LIB_PATH=$PREFIX/override/libopentui.so" out.override.txt
rm -rf "$PREFIX" out.txt out.override.txt
echo PASS
