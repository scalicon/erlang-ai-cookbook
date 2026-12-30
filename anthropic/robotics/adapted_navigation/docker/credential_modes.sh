#!/bin/sh
set -eu

# Run from the project root. Every credential assertion runs inside Compose.
export COMPOSE_PROJECT_NAME="scalicon-erlang-ai-cookbook-navigation-credentials-$$"
export ADAPTED_NAVIGATION_PORT=18082
export ANTHROPIC_API_KEY=synthetic-isolation-test
service=anthropic-adapted-navigation
cleanup() {
    docker compose -f docker/compose.yaml down
    docker compose -f docker/compose.yaml -p "$COMPOSE_PROJECT_NAME-navigation-tests" down
}
trap cleanup EXIT

make replay
docker compose -f docker/compose.yaml exec -T "$service" sh -ec 'test -z "${ANTHROPIC_API_KEY+x}"'
make down
make test
make check
make down
make live
docker compose -f docker/compose.yaml exec -T "$service" sh -ec 'test "$ANTHROPIC_API_KEY" = synthetic-isolation-test'
