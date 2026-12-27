#!/usr/bin/env bash
set +x
set -euo pipefail

usage() {
    printf 'Usage: %s [shell]\n' "${0##*/}"
    printf '  ANTHROPIC_API_KEY, optional ANTHROPIC_MODEL\n'
    printf '  Asks for tasks and runs multiagents behind the Bifrost gateway.\n'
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

provider=anthropic
app=scalicon-cookbook-bifrost-anthropic-multiagents
BIFROST_MODEL=${ANTHROPIC_MODEL:-claude-haiku-5-5}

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
unset ANTHROPIC_API_KEY BIFROST_PROVIDER_KEY
if [[ ! $BIFROST_MODEL =~ ^[a-zA-Z0-9][a-zA-Z0-9._:-]*$ ]]; then
    printf 'Set the model to a model ID without a provider prefix.\n' >&2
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
BIFROST_RUN_DIR=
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
        if [[ -n $BIFROST_RUN_DIR && -d $BIFROST_RUN_DIR ]]; then
            rmdir "$BIFROST_RUN_DIR" || status=1
        fi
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
BIFROST_RUN_DIR="$root/_checkout/docker/anthropic.$run_id"
mkdir "$BIFROST_RUN_DIR"
# Created here so the bind mount belongs to the caller, not to the Docker daemon.
(umask 022; mkdir -p "$root/_checkout/anthropic/multiagents")
project="scalicon-bifrost-anthropic-$(printf '%s' "$run_id" | tr '[:upper:]' '[:lower:]')"
BIFROST_CONFIG="$root/docker/$provider.json"
BIFROST_UID=$(id -u)
BIFROST_GID=$(id -g)
export BIFROST_MODEL BIFROST_RUN_DIR BIFROST_CONFIG BIFROST_UID BIFROST_GID
compose=(docker compose --env-file /dev/null -f "$root/docker/compose.yaml" -p "$project")
printf 'project=%s\nprovider=%s\nmodel=%s\nfallback=none\nruntime_dir=%s\n' \
    "$project" "$provider" "$BIFROST_MODEL" "$BIFROST_RUN_DIR" > "$audit/run.log"

# Capture image ownership before Docker can pull or build anything for this run.
initialization='Docker image inventory'
docker image ls --all --no-trunc --quiet > "$audit/images.before" 2>> "$audit/cleanup.log"
initialization='Docker Compose image configuration'
"${compose[@]}" --profile setup config --images bifrost scalicon-bifrost-ai-gateway tls \
    2>> "$audit/cleanup.log" | sort -u > "$audit/image-refs"
app_ref="$project-$app:latest"
printf '%s\n' "$app_ref" >> "$audit/image-refs"
: > "$audit/images.attempted"
ledger_ready=1

printf '[1/4] Build %s\n' "$app"
while IFS= read -r ref; do
    if [[ $ref == *@sha256:* ]] && ! docker image inspect "$ref" >/dev/null 2>&1; then
        printf '%s\n' "$ref" >> "$audit/images.attempted"
        docker pull "$ref"
    fi
done < "$audit/image-refs"
printf '%s\n' "$app_ref" >> "$audit/images.attempted"
"${compose[@]}" build "$app"

printf '[2/4] Start gateway (%s/%s, no fallback)\n' "$provider" "$BIFROST_MODEL"
"${compose[@]}" run --rm --no-deps -T tls
BIFROST_PROVIDER_KEY=$key "${compose[@]}" up -d --wait --wait-timeout 50 scalicon-bifrost-ai-gateway
unset key

printf '[3/4] Check HTTPS readiness\n'
"${compose[@]}" run --rm --no-deps -T --entrypoint curl "$app" \
    --silent --show-error --fail --noproxy '*' \
    --cacert /run/bifrost/ca.pem --connect-timeout 2 --max-time 3 --retry 4 \
    --retry-connrefused --retry-delay 1 --retry-max-time 12 \
    --output /dev/null https://scalicon-bifrost-ai-gateway:8080/health
printf 'readiness=passed\n' >> "$audit/run.log"

if [[ $# == 1 ]]; then
    printf '[4/4] Erlang shell. Try: multiagents:run("..."). Exit: q().\n'
    "${compose[@]}" run --rm --no-deps "$app" \
        -eval '{ok, _} = application:ensure_all_started(multiagents)'
else
    printf '[4/4] Agent pipeline. Files are read from _checkout/anthropic/multiagents/. New line: Shift+Enter or Ctrl-J. Ctrl-C stops a run. An empty task opens an Erlang shell.\n'
    "${compose[@]}" run --rm --no-deps "$app"
fi
