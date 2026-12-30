#!/bin/sh
set -eu

ROOTDIR=/app/release
for BINDIR in "$ROOTDIR"/erts-*/bin; do
    export ROOTDIR BINDIR EMU=beam PROGNAME=erl
    exec "$BINDIR/erlexec" -boot "$ROOTDIR/releases/0.1.0/start_clean" "$@"
done
