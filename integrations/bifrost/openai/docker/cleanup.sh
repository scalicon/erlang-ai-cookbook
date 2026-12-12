#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
cleanup_project() (
    audit=${1:?Usage: bash docker/cleanup.sh <run-audit-directory>}
    audit=$(cd -- "$audit" && pwd -P)
    if [[ $audit != "$root"/_checkout/audit/openai.* || ! -f $audit/run.log ||
          ! -f $audit/images.before || ! -f $audit/image-refs || ! -f $audit/images.attempted ]]; then
        printf 'An initialized audit directory for this integration is required.\n' >&2
        exit 2
    fi

    project=$(sed -n 's/^project=//p' "$audit/run.log")
    provider=$(sed -n 's/^provider=//p' "$audit/run.log")
    BIFROST_MODEL=$(sed -n 's/^model=//p' "$audit/run.log")
    BIFROST_RUN_DIR="$root/_checkout/docker/${audit##*/}"
    if [[ ! $project =~ ^scalicon-bifrost-openai-[a-z0-9]+$ ||
          ( $provider != anthropic && $provider != openai ) ]]; then
        printf 'Invalid project or provider in the audit directory.\n' >&2
        exit 2
    fi
    BIFROST_CONFIG="$root/docker/$provider.json"
    export BIFROST_MODEL BIFROST_RUN_DIR BIFROST_CONFIG
    unset BIFROST_PROVIDER_KEY OPENAI_API_KEY ANTHROPIC_API_KEY
    compose=(docker compose --env-file /dev/null -f "$root/docker/compose.yaml" -p "$project" --profile request --profile setup)
    project_label="label=com.docker.compose.project=$project"

    exec >> "$audit/cleanup.log" 2>&1
    if [[ -f $audit/cleanup.complete ]]; then
        printf 'Cleanup was already verified for %s.\n' "$project"
        exit 0
    fi
    touch "$audit/images.released-refs" "$audit/images.released-ids"
    failed=0
    printf '\nCleanup for %s\n' "$project"
    echo 'BuildKit cache is outside this cleanup.'
    "${compose[@]}" ps --all > "$audit/containers.log" || failed=1

    # Observe only this run's known references and uniquely labeled build outputs.
    # Keep observations for manual recovery if an earlier removal was interrupted.
    while IFS= read -r ref; do
        if grep -Fxq "$ref" "$audit/images.released-refs"; then
            continue
        fi
        if image_id=$(docker image inspect --format '{{.Id}}' "$ref" 2>/dev/null); then
            if grep -Fxq "$ref" "$audit/images.attempted"; then
                printf '%s %s\n' "$image_id" "$ref" >> "$audit/images.observed"
            elif grep -Fxq "$image_id" "$audit/images.before"; then
                printf 'Preserved pre-existing image: %s %s\n' "$image_id" "$ref"
            else
                printf 'Preserved reference not acquired by this run: %s %s\n' "$image_id" "$ref"
            fi
        else
            printf 'Reference absent before cleanup: %s\n' "$ref"
        fi
    done < "$audit/image-refs"

    if built=$(docker image ls --all --no-trunc --quiet --filter "label=org.scalicon.bifrost-poc.project=$project"); then
        while IFS= read -r image_id; do
            if [[ -n $image_id ]]; then
                printf '%s -\n' "$image_id" >> "$audit/images.observed"
            fi
        done <<< "$built"
    else
        failed=1
    fi
    touch "$audit/images.observed"

    "${compose[@]}" down --volumes --remove-orphans || failed=1
    while IFS=' ' read -r image_id ref; do
        if grep -Fxq "$image_id" "$audit/images.before"; then
            printf 'Preserved pre-existing image: %s %s\n' "$image_id" "$ref"
            continue
        fi
        if [[ $ref == - ]] || grep -Fxq "$ref" "$audit/images.released-refs"; then
            continue
        fi
        if current=$(docker image inspect --format '{{.Id}}' "$ref" 2>/dev/null); then
            if [[ $current != "$image_id" ]]; then
                printf 'Preserved reference now assigned to another image: %s %s\n' "$current" "$ref"
                continue
            fi
            if ! using=$(docker ps --all --quiet --filter "ancestor=$image_id"); then
                failed=1
            elif [[ -n $using ]]; then
                printf 'Preserved in-use image: %s %s (containers: %s)\n' "$image_id" "$ref" "${using//$'\n'/,}"
            elif docker image rm --no-prune "$ref"; then
                printf 'Removed reference: %s %s\n' "$image_id" "$ref"
            elif using=$(docker ps --all --quiet --filter "ancestor=$image_id") && [[ -n $using ]]; then
                printf 'Preserved image taken into use during cleanup: %s %s\n' "$image_id" "$ref"
            else
                printf 'Failed to remove reference: %s %s\n' "$image_id" "$ref"
                failed=1
            fi
        else
            printf 'Reference already absent: %s %s\n' "$image_id" "$ref"
        fi
    done < <(sort -u "$audit/images.observed")

    while IFS= read -r image_id; do
        if grep -Fxq "$image_id" "$audit/images.before" ||
           grep -Fxq "$image_id" "$audit/images.released-ids"; then
            continue
        fi
        if ! refs=$(docker image inspect --format '{{range .RepoTags}}{{println .}}{{end}}{{range .RepoDigests}}{{println .}}{{end}}' "$image_id" 2>/dev/null); then
            printf 'Image ID absent: %s\n' "$image_id"
            continue
        fi
        if ! using=$(docker ps --all --quiet --filter "ancestor=$image_id"); then
            failed=1
        elif [[ -n $using ]]; then
            printf 'Preserved in-use image ID: %s (containers: %s)\n' "$image_id" "${using//$'\n'/,}"
        elif [[ -n $refs ]]; then
            printf 'Preserved image ID with remaining references: %s (%s)\n' "$image_id" "${refs//$'\n'/,}"
        elif docker image rm --no-prune "$image_id" &&
             ! docker image inspect "$image_id" >/dev/null 2>&1; then
            printf 'Removed image ID: %s\n' "$image_id"
        else
            printf 'Failed to remove image ID: %s\n' "$image_id"
            failed=1
        fi
    done < <(cut -d ' ' -f 1 "$audit/images.observed" | sort -u)

    for resource in container network volume; do
        list=(docker "$resource" ls --quiet --filter "$project_label")
        if [[ $resource == container ]]; then
            list+=(--all)
        fi
        if remaining=$("${list[@]}"); then
            if [[ -n $remaining ]]; then
                printf 'Remaining project %ss: %s\n' "$resource" "${remaining//$'\n'/,}"
                failed=1
            else
                printf 'No project %ss remain.\n' "$resource"
            fi
        else
            printf 'Could not verify project %ss.\n' "$resource"
            failed=1
        fi
    done

    # Verify image references and IDs even after a successful removal command.
    if ! docker image ls --all --no-trunc --quiet > "$audit/images.after"; then
        printf 'Could not verify the final image inventory.\n' >&2
        exit 1
    fi
    while IFS= read -r ref; do
        if grep -Fxq "$ref" "$audit/images.released-refs"; then
            continue
        fi
        if current=$(docker image inspect --format '{{.Id}}' "$ref" 2>/dev/null); then
            printf 'Reference remains: %s %s\n' "$current" "$ref"
            if grep -Fxq "$ref" "$audit/images.attempted" &&
               ! grep -Fxq "$current" "$audit/images.before" &&
               { grep -Fxq "$current $ref" "$audit/images.observed" ||
                 ! grep -Fq " $ref" "$audit/images.observed"; }; then
                if ! using=$(docker ps --all --quiet --filter "ancestor=$current") || [[ -z $using ]]; then
                    printf 'Unexpected remaining reference: %s\n' "$ref"
                    failed=1
                    continue
                fi
            fi
        else
            printf 'Verified reference absent: %s\n' "$ref"
        fi
        printf '%s\n' "$ref" >> "$audit/images.released-refs"
    done < "$audit/image-refs"

    while IFS= read -r image_id; do
        if grep -Fxq "$image_id" "$audit/images.released-ids"; then
            continue
        fi
        if ! grep -Fxq "$image_id" "$audit/images.after"; then
            printf 'Verified image ID absent: %s\n' "$image_id"
        elif grep -Fxq "$image_id" "$audit/images.before"; then
            printf 'Verified pre-existing image ID remains: %s\n' "$image_id"
        elif refs=$(docker image inspect --format '{{range .RepoTags}}{{println .}}{{end}}{{range .RepoDigests}}{{println .}}{{end}}' "$image_id" 2>/dev/null) &&
             using=$(docker ps --all --quiet --filter "ancestor=$image_id") &&
             [[ -n $refs || -n $using ]]; then
            printf 'Verified image ID remains with references or consumers: %s\n' "$image_id"
        else
            printf 'Unexplained remaining image ID: %s\n' "$image_id"
            failed=1
            continue
        fi
        # Keep IDs with an unresolved, run-owned reference eligible for recovery.
        if ! grep -Fxq "$image_id" "$audit/images.after" ||
           grep -Fxq "$image_id" "$audit/images.before" ||
           [[ -n ${using:-} ]]; then
            printf '%s\n' "$image_id" >> "$audit/images.released-ids"
        fi
    done < <(cut -d ' ' -f 1 "$audit/images.observed" | sort -u)

    if [[ $failed == 0 ]]; then
        if [[ -d $BIFROST_RUN_DIR ]]; then
            rm -f "$BIFROST_RUN_DIR"/{ca.key,ca.pem,server.csr,server.key,server.pem}
            rmdir "$BIFROST_RUN_DIR"
        fi
        touch "$audit/cleanup.complete"
        printf 'Cleanup verified.\n'
    else
        printf 'Cleanup incomplete. See %s/cleanup.log.\n' "$audit" >&2
    fi
    exit "$failed"
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    source "$root/docker/operation-lock.sh"
    trap release_operation_lock EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    acquire_operation_lock || exit 1
    cleanup_project "$@"
fi
