# Shared by the runner and manual cleanup. Callers install the EXIT trap first.
acquire_operation_lock() {
    operation_lock="$root/_checkout/docker/operation.lock"
    mkdir -p "$root/_checkout/docker" || return 1
    operation_owner="pid-$$-$RANDOM-$RANDOM"
    if [[ ! -d $operation_lock ]] && ln -sn "$operation_owner" "$operation_lock" 2>/dev/null; then
        return 0
    fi
    if owner=$(readlink "$operation_lock"); then
        printf 'Another PoC run or cleanup holds the Docker lock (%s). See README for recovery.\n' \
            "$owner" >&2
    else
        printf 'Could not acquire the Docker lock: %s\n' "$operation_lock" >&2
    fi
    return 1
}

release_operation_lock() {
    if [[ -n ${operation_owner:-} ]] &&
        [[ $(readlink "$operation_lock" 2>/dev/null) == "$operation_owner" ]]; then
        rm -- "$operation_lock"
    fi
}
