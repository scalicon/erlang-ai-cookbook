#!/bin/sh
set -eu

test "$MODE" = replay
test "$RUN_KIND" = test
export ADAPTED_NAVIGATION_TEST_LISTENER=loopback
sh start.sh
sha256sum -c "$RUN/tmp/lock"
rebar3 xref
node test/documentation.js

RUN_KIND=interactive sh start.sh &
server=$!
trap 'kill "$server" 2>/dev/null || true; wait "$server" || true' EXIT
curl -fsS --retry 10 --retry-delay 1 --retry-connrefused http://127.0.0.1:18080/ >/dev/null
node test/browser.js
