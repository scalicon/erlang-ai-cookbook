#!/bin/sh
set -eu

case "$RUN_KIND/$MODE" in
    interactive/replay|interactive/offline)
        test -z "${ANTHROPIC_API_KEY+x}"
        exec setpriv --no-new-privs --seccomp-filter "$RUN/build/replay.bpf" \
            erl -noshell -pa "$RUN"/build/default/lib/*/ebin /app/release/lib/*/ebin \
            -eval '{ok, _} = application:ensure_all_started(adapted_navigation).'
        ;;
    interactive/live)
        test -n "${ANTHROPIC_API_KEY:-}"
        test -n "$ANTHROPIC_MODEL"
        ;;
    test/replay|test/offline)
        test -z "${ANTHROPIC_API_KEY+x}"
        export ADAPTED_NAVIGATION_TEST_LISTENER=loopback
        mkdir -p "$RUN/tests/ct"
        rebar3 eunit || exit 1
        exec rebar3 ct --logdir "$RUN/tests/ct"
        ;;
    *)
        exit 64
        ;;
esac

exec /app/release/bin/adapted_navigation foreground
