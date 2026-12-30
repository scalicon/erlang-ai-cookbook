FROM erlang:29.2.1@sha256:21ba1edeafb3266afd5e0f95c30bcb41823e9767e8cf78053a7d1efb778baa90 AS base
WORKDIR /app
ENV RUN=/app/_checkouts/runs/default
ENV HOME=$RUN/tmp/home TMPDIR=$RUN/tmp/erlang TMP=$RUN/tmp/erlang TEMP=$RUN/tmp/erlang XDG_CACHE_HOME=$RUN/cache/xdg REBAR_CACHE_DIR=$RUN/cache/rebar3 ERL_CRASH_DUMP=$RUN/logs/crash.dump
RUN mkdir -p "$HOME" "$TMPDIR" "$RUN/logs" "$RUN/runtime" "$RUN/tests" "$RUN/cache/dialyzer/base"
COPY rebar.config rebar.lock ./
RUN sha256sum rebar.lock > "$RUN/tmp/lock" && rebar3 get-deps && rebar3 compile
COPY docker/replay_filter.c docker/
RUN cc docker/replay_filter.c -o "$RUN/tmp/filter" && "$RUN/tmp/filter" > "$RUN/build/replay.bpf"
COPY test/support/adapted_navigation_replay.erl test/support/
RUN mkdir -p "$RUN/build/support" && erlc -o "$RUN/build/support" test/support/adapted_navigation_replay.erl
FROM base AS builder
COPY src src
COPY priv priv
COPY docker/start.sh .
RUN rebar3 compile && rebar3 release && sha256sum -c "$RUN/tmp/lock"
COPY test test
RUN mkdir -p test/fixtures/replay

FROM base AS tests
ENV PLAYWRIGHT_BROWSERS_PATH=$RUN/cache/browser NODE_PATH=$RUN/build/browser/node_modules
RUN apt-get update && apt-get install -y --no-install-recommends nodejs npm && \
    npm install --prefix "$RUN/build/browser" playwright@1.56.1 prettier@3.6.2 mermaid@11.12.0 && \
    "$RUN/build/browser/node_modules/.bin/playwright" install --with-deps --only-shell chromium && \
    npm cache clean --force && rm -rf /var/lib/apt/lists/*
COPY src src
COPY priv priv
COPY test test
COPY docker/start.sh .
RUN rebar3 compile
COPY README.md docker/check.sh ./
COPY docs docs

FROM debian:trixie-slim AS runtime
WORKDIR /app
ENV RUN=/app/_checkouts/runs/default
ENV ERL_CRASH_DUMP=/dev/null
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libsctp1 libssl3t64 libncurses6 libstdc++6 curl util-linux && \
    rm -rf /var/lib/apt/lists/* && mkdir -p "$RUN/tmp/erlang" "$RUN/runtime" "$RUN/logs"
COPY --from=builder /app/_checkouts/runs/default/build/default/rel/adapted_navigation /app/release
COPY --from=builder /app/_checkouts/runs/default/build/support $RUN/build/support
COPY --from=builder /app/_checkouts/runs/default/build/replay.bpf $RUN/build/
COPY --from=builder /app/test/fixtures/replay test/fixtures/replay
COPY src/adapted_navigation_motion.erl src/
COPY docker/start.sh .
COPY --chmod=755 docker/erl.sh /usr/local/bin/erl
CMD ["sh", "start.sh"]
