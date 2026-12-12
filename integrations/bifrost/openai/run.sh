#!/usr/bin/env bash
set +x
set -euo pipefail

usage() {
    printf 'Usage: %s {claude|gpt}\n' "${0##*/}"
    printf '  claude  ANTHROPIC_API_KEY, optional ANTHROPIC_MODEL\n'
    printf '  gpt     OPENAI_API_KEY, optional OPENAI_MODEL\n'
}

if [[ $# == 1 && $1 == --help ]]; then
    usage
    exit 0
fi
if [[ $# != 1 ]]; then
    usage >&2
    exit 2
fi

case "$1" in
    claude)
        banner=CLAUDE
        provider=anthropic
        app=scalicon-openai-to-claude
        key_name=ANTHROPIC_API_KEY
        BIFROST_MODEL=${ANTHROPIC_MODEL:-claude-haiku-5-5}
        ;;
    gpt)
        banner=OPENAI
        provider=openai
        app=scalicon-openai-to-openai
        key_name=OPENAI_API_KEY
        BIFROST_MODEL=${OPENAI_MODEL:-gpt-5.4-mini}
        ;;
    *)
        usage >&2
        exit 2
        ;;
esac

if [[ -t 1 && -z ${NO_COLOR:-} ]]; then
    printf '\033[1;36m=== %s ===\033[0m\n' "$banner"
else
    printf '=== %s ===\n' "$banner"
fi

key=${!key_name:-}
if [[ -z ${key//[[:space:]]/} || $key == *$'\n'* || $key == *$'\r'* ]]; then
    printf 'Set %s to a nonempty provider key on one line.\n' "$key_name" >&2
    exit 2
fi
unset OPENAI_API_KEY ANTHROPIC_API_KEY BIFROST_PROVIDER_KEY
if [[ ! $BIFROST_MODEL =~ ^[a-zA-Z0-9][a-zA-Z0-9._:-]*$ ]]; then
    printf 'Set the model to a model ID without a provider prefix.\n' >&2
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
audit=$(mktemp -d "$root/_checkout/audit/openai.XXXXXXXX")
run_id=${audit##*.}
initialization='Runtime directory creation'
BIFROST_RUN_DIR="$root/_checkout/docker/openai.$run_id"
mkdir "$BIFROST_RUN_DIR"
project="scalicon-bifrost-openai-$(printf '%s' "$run_id" | tr '[:upper:]' '[:lower:]')"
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

printf '[1/5] Build %s\n' "$app"
while IFS= read -r ref; do
    if [[ $ref == *@sha256:* ]] && ! docker image inspect "$ref" >/dev/null 2>&1; then
        printf '%s\n' "$ref" >> "$audit/images.attempted"
        docker pull "$ref"
    fi
done < "$audit/image-refs"
printf '%s\n' "$app_ref" >> "$audit/images.attempted"
"${compose[@]}" build "$app"

printf '[2/5] Start gateway (%s/%s, no fallback)\n' "$provider" "$BIFROST_MODEL"
"${compose[@]}" run --rm --no-deps -T tls
BIFROST_PROVIDER_KEY=$key "${compose[@]}" up -d --wait --wait-timeout 50 scalicon-bifrost-ai-gateway

printf '[3/5] Check HTTPS readiness\n'
"${compose[@]}" run --rm --no-deps -T "$app" curl --silent --show-error --fail --noproxy '*' \
    --cacert /run/bifrost/ca.pem --connect-timeout 2 --max-time 3 --retry 4 \
    --retry-connrefused --retry-delay 1 --retry-max-time 12 \
    --output /dev/null https://scalicon-bifrost-ai-gateway:8080/health
printf 'readiness=passed\n' >> "$audit/run.log"

printf '[4/5] Request one completion\n'
status=0
output=$("${compose[@]}" run --rm --no-deps -T "$app" 2>&1) || status=$?
printf '%s\n' "${output//"$key"/[redacted]}" > "$audit/request.log"
unset key output
if [[ $status == 0 ]]; then
    printf '[5/5] Response\n'
    cat "$audit/request.log"
else
    cat "$audit/request.log" >&2
    exit "$status"
fi
