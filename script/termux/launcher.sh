#!/data/data/com.termux/files/usr/bin/bash
# Runs the OpenCode binary with the environment Termux needs.
set -euo pipefail
export TMPDIR="${TMPDIR:-$PREFIX/tmp}"
unset LD_PRELOAD
export LD_LIBRARY_PATH="$PREFIX/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export OPENTUI_LIB_PATH="${OPENTUI_LIB_PATH:-$PREFIX/lib/opentui/libopentui.so}"
if [ -f "$PREFIX/etc/tls/cert.pem" ]; then export SSL_CERT_FILE="$PREFIX/etc/tls/cert.pem"; fi
exec "$@"
