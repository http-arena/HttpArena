#!/bin/sh
# Build the server for this machine.
# REPLY-AT is spliced into the host so a framed request does not CALL it.
# core/htcpcp.cob stays the emitter output; the spliced sources are build/.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
mkdir -p "$ROOT/build"
python3 "$ROOT/scripts/splice.py" \
    "$ROOT/host/server.cob" \
    "$ROOT/core/htcpcp.cob" \
    "$ROOT/build/server.cob" \
    "$ROOT/build/core.cob"
OS=$(uname -s)
ARCH=$(uname -m)
if [ "$OS" = "Linux" ]; then
    ARCH_FLAG=""
    case "$ARCH" in aarch64|arm64) ARCH_FLAG="-D ARM64" ;; esac
    cobc -x -free -O2 -fstatic-call -D LINUX $ARCH_FLAG \
        -o "$ROOT/build/server" "$ROOT/build/server.cob" "$ROOT/build/core.cob"
else
    cobc -x -free -O2 -fstatic-call \
        -o "$ROOT/build/server" "$ROOT/build/server.cob" "$ROOT/host/sys.c" "$ROOT/build/core.cob"
fi
echo "wrote $ROOT/build/server"
