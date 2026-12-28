#!/usr/bin/env bash
set +x
set -euo pipefail

usage() {
    printf 'Usage: %s [shell]\n' "${0##*/}"
    printf '  ANTHROPIC_API_KEY, optional ANTHROPIC_MODEL\n'
    printf '  Asks for tasks and runs multiagents in Docker, straight to the Anthropic API.\n'
    printf '  shell   open an Erlang shell instead of asking questions\n'
}

if [[ $# == 1 && $1 == --help ]]; then
    usage
    exit 0
fi
if [[ $# -gt 1 || ( $# == 1 && $1 != shell ) ]]; then
    usage >&2
    exit 2
fi

app=scalicon-cookbook-anthropic-multiagents
APP_MODEL=${ANTHROPIC_MODEL:-claude-haiku-5-5}

if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
    printf '\033[1;36m=== CLAUDE ===\033[0m\n'
else
    printf '=== CLAUDE ===\n'
fi

key=${ANTHROPIC_API_KEY:-}
if [[ -z ${key//[[:space:]]/} || $key == *$'\n'* || $key == *$'\r'* ]]; then
    printf 'Set ANTHROPIC_API_KEY to a nonempty provider key on one line.\n' >&2
    exit 2
fi
unset ANTHROPIC_API_KEY
if [[ ! $APP_MODEL =~ ^[a-zA-Z0-9][a-zA-Z0-9._:-]*$ ]]; then
    printf 'Set the model to a plain model ID.\n' >&2
    exit 2
fi
if [[ ! -t 0 || ! -t 1 ]]; then
    printf 'A terminal on stdin and stdout is required.\n' >&2
    exit 2
fi

if ! command -v docker >/dev/null || ! docker compose version >/dev/null ||
   ! docker info --format '{{.ServerVersion}}' >/dev/null; then
    printf 'A running Docker Engine with Docker Compose is required.\n' >&2
    exit 2
fi

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
umask 077
source "$root/docker/operation-lock.sh"
source "$root/docker/cleanup.sh"

audit=
ledger_ready=0
initialization='Audit directory creation'

cleanup() {
    local status=$?
    trap - EXIT
    trap '' INT TERM
    set +e
    if [[ $ledger_ready == 1 ]]; then
        local cleanup_status=0
        (set -e; cleanup_project "$audit") >/dev/null
        cleanup_status=$?
        if [[ $cleanup_status != 0 ]]; then
            printf 'Docker cleanup incomplete. See %s/cleanup.log.\n' "$audit" >&2
            if [[ $status == 0 ]]; then status=1; fi
        fi
    elif [[ -n $audit ]]; then
        printf '%s failed or was interrupted. No Docker resources were acquired.\n' "$initialization" |
            tee -a "$audit/cleanup.log" >&2
    fi
    if [[ -n $audit ]]; then
        printf 'exit=%s\n' "$status" >> "$audit/run.log" || status=1
        printf 'Run results: %s\n' "$audit"
    fi
    release_operation_lock || status=1
    exit "$status"
}

trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
acquire_operation_lock || exit 1

mkdir -p "$root/_checkout/audit"
audit=$(mktemp -d "$root/_checkout/audit/anthropic.XXXXXXXX")
run_id=${audit##*.}
initialization='Runtime directory creation'
# Created here so the bind mount belongs to the caller, not to the Docker daemon.
(umask 022; mkdir -p "$root/_checkout/anthropic/multiagents")
project="scalicon-anthropic-multiagents-$(printf '%s' "$run_id" | tr '[:upper:]' '[:lower:]')"
APP_UID=$(id -u)
APP_GID=$(id -g)
export APP_MODEL APP_UID APP_GID
compose=(docker compose --env-file /dev/null -f "$root/docker/compose.yaml" -p "$project")
printf 'project=%s\nmodel=%s\n' "$project" "$APP_MODEL" > "$audit/run.log"

# Capture image ownership before Docker can pull or build anything for this run.
initialization='Docker image inventory'
docker image ls --all --no-trunc --quiet > "$audit/images.before" 2>> "$audit/cleanup.log"
initialization='Docker image configuration'
base_ref=$(sed -n 's/^FROM //p' "$root/docker/Dockerfile" | head -n 1)
app_ref="$project-$app:latest"
printf '%s\n%s\n' "$base_ref" "$app_ref" | sort -u > "$audit/image-refs"
: > "$audit/images.attempted"
ledger_ready=1

printf '[1/2] Build %s\n' "$app"
if [[ $base_ref == *@sha256:* ]] && ! docker image inspect "$base_ref" >/dev/null 2>&1; then
    printf '%s\n' "$base_ref" >> "$audit/images.attempted"
    docker pull "$base_ref"
fi
printf '%s\n' "$app_ref" >> "$audit/images.attempted"
"${compose[@]}" build "$app"

# The key goes to this one command only, as an environment variable of the container.
if [[ $# == 1 ]]; then
    printf '[2/2] Erlang shell. Try: multiagents:run("..."). Exit: q().\n'
    ANTHROPIC_API_KEY=$key "${compose[@]}" run --rm --no-deps "$app" \
        -eval '{ok, _} = application:ensure_all_started(multiagents)'
else
    printf '[2/2] Agent pipeline. Files are read from _checkout/anthropic/multiagents/. New line: Shift+Enter or Ctrl-J. Ctrl-C stops a run. An empty task opens an Erlang shell.\n'
    ANTHROPIC_API_KEY=$key "${compose[@]}" run --rm --no-deps "$app"
fi
