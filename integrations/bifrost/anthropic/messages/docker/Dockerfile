FROM erlang:29.2.0.0@sha256:e5e4ee4c610cd1fa96eeaa1f907b92d2a1afb539bbcf269d9364f65efd6971eb
ARG APP
WORKDIR /app
COPY ${APP}/rebar.config ${APP}/rebar.lock ./
COPY ${APP}/src ./src
RUN expected_lock="$(sha256sum rebar.lock)" \
    && rebar3 compile \
    && test "$(sha256sum rebar.lock)" = "$expected_lock"
