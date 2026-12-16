# qxd-install: executor - logging, dry-run, rollback stack.
# shellcheck shell=sh
#
# Every step runs its commands through `run`. With --dry-run nothing is
# executed, the commands are only printed: the same code path produces the
# preview and the real installation. A step that changes something registers
# the inverse action with `on_rollback`; when a step fails the stack is
# unwound (unmount, close LUKS, detach loops) and the disk is left unmounted.

QI_LOG=${QI_LOG:-/tmp/qxd-install.log}
QI_DRY=${QI_DRY:-}

log() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" >>"$QI_LOG"; }

# The visible progress line of a step.
step() {
    QI_STEP=$1
    say "$2"
    log "=== $1: $2"
    # Test hook: fail at the start of the named step.
    [ "${QI_FAIL_AT:-}" != "$1" ] || fail "QI_FAIL_AT=$1"
}

run() {
    log "+ $*"
    if [ -n "$QI_DRY" ]; then
        printf '    $ %s\n' "$*" >&2
        return 0
    fi
    "$@" >>"$QI_LOG" 2>&1 || fail "$(t "command failed" "команда завершилась с ошибкой"): $*"
}

# run_sh 'shell text': for commands with redirections or pipes.
run_sh() {
    log "+ sh -c $1"
    if [ -n "$QI_DRY" ]; then
        printf '    $ %s\n' "$1" >&2
        return 0
    fi
    sh -c "$1" >>"$QI_LOG" 2>&1 || fail "$(t "command failed" "команда завершилась с ошибкой"): $1"
}

on_rollback() {
    [ -n "$QI_DRY" ] && return 0
    { printf '%s\n' "$*"; cat "$QI_WORK/rollback" 2>/dev/null || true; } >"$QI_WORK/rollback.new"
    mv "$QI_WORK/rollback.new" "$QI_WORK/rollback"
}

# Undo in reverse order; every inverse action is best-effort.
rollback_all() {
    [ -s "$QI_WORK/rollback" ] || return 0
    warn "$(t "undoing the steps done so far" "отменяю выполненные шаги")"
    while IFS= read -r _cmd; do
        log "rollback: $_cmd"
        sh -c "$_cmd" >>"$QI_LOG" 2>&1 || log "rollback failed: $_cmd"
    done <"$QI_WORK/rollback"
    : >"$QI_WORK/rollback"
}

fail() {
    printf '%s%s:%s %s\n' "$C_ERR" "$(t error ошибка)" "$C_OFF" "$*" >&2
    log "FAILED in ${QI_STEP:-?}: $*"
    rollback_all
    if [ -s "${QI_WORK:-/nonexistent}/erased" ]; then
        _e=$(cat "$QI_WORK/erased")
        warn "$(t "$_e was already erased: its previous data cannot be restored" \
                  "$_e уже стёрт: прежние данные восстановить нельзя")"
    fi
    printf '%s\n' "$(t "log" "журнал"): $QI_LOG" >&2
    exit 1
}
