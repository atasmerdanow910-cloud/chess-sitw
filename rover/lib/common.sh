# rover: shared helpers. POSIX sh; sourced by bin/rover.
# shellcheck shell=sh

ROVER_VERSION=0.1.0

# --- target root and well-known paths --------------------------------------
# Every path rover touches is inside ROVER_ROOT, so the same code installs a
# fresh system into /mnt (qxd-install) and updates the running one (/).
rover_paths() {
    ROVER_ROOT=${ROVER_ROOT:-/}
    case $ROVER_ROOT in /) RR= ;; *) RR=${ROVER_ROOT%/} ;; esac
    QXD=$RR/qxd
    STORE=$QXD/store
    GENS=$QXD/gens
    STATE=$QXD/state
    CACHE=$QXD/cache
    RUNQXD=$RR/run/qxd
    SNAPS=$RR/.snapshots
    CONFIG=${ROVER_CONFIG:-$RR/etc/qxd/system.toml}
    SVDIR=$RR/var/lib/qxd/sv
    SERVICEDIR=$RR/var/service
}

# --- messages: English or Russian, picked from the locale -------------------
case ${LC_ALL:-${LC_MESSAGES:-${LANG:-}}} in ru*) ROVER_RU=1 ;; *) ROVER_RU= ;; esac
t() { if [ -n "$ROVER_RU" ] && [ $# -ge 2 ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }

if [ -t 2 ] && [ -z "${NO_COLOR:-}" ]; then
    C_HEAD=$(printf '\033[1;38;5;166m') C_ERR=$(printf '\033[1;31m')
    C_WARN=$(printf '\033[1;33m') C_OFF=$(printf '\033[0m')
else
    C_HEAD= C_ERR= C_WARN= C_OFF=
fi
say()  { printf '%s==>%s %s\n' "$C_HEAD" "$C_OFF" "$*" >&2; }
info() { printf '    %s\n' "$*" >&2; }
warn() { printf '%s%s:%s %s\n' "$C_WARN" "$(t warning предупреждение)" "$C_OFF" "$*" >&2; }
die()  { printf '%s%s:%s %s\n' "$C_ERR" "$(t error ошибка)" "$C_OFF" "$*" >&2; exit 1; }

# --- small utilities --------------------------------------------------------
have() { command -v "$1" >/dev/null 2>&1; }
sha256() { sha256sum "$1" | cut -d' ' -f1; }
now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# Atomically point symlink $2 at target $1 (rename(2) replaces it in one step).
atomic_symlink() {
    local _tmp
    _tmp="$(dirname "$2")/.$(basename "$2").tmp.$$"
    rm -f "$_tmp"
    ln -s "$1" "$_tmp"
    mv -fT "$_tmp" "$2"
}

# Atomically replace file $2 with the content of stdin.
atomic_write() {
    local _tmp
    _tmp="$(dirname "$1")/.$(basename "$1").tmp.$$"
    cat >"$_tmp"
    mv -f "$_tmp" "$1"
}

# Exit handler: on failure undo what an open transaction started (see
# tx_abort in gen.sh) and restore a config edited by install/remove; always
# drop the scratch directory and a fallback lock.
rover_exit() {
    _st=$?
    trap - EXIT
    if [ "$_st" -ne 0 ]; then
        if [ -n "${TX_OPEN:-}" ]; then tx_abort || true; fi
        if [ -n "${CONFIG_RESTORE:-}" ] && [ -f "$CONFIG_RESTORE" ]; then
            cp "$CONFIG_RESTORE" "$CONFIG"
            warn "$(t "$CONFIG restored to its previous content" "$CONFIG возвращён к прежнему содержимому")"
        fi
    fi
    [ -z "${ROVER_LOCKDIR:-}" ] || rmdir "$ROVER_LOCKDIR" 2>/dev/null || true
    [ -z "${ROVER_TMP:-}" ] || rm -rf "$ROVER_TMP"
    exit "$_st"
}

# Per-run scratch directory, removed on exit.
rover_tmp() {
    if [ -z "${ROVER_TMP:-}" ]; then
        ROVER_TMP=$(mktemp -d "${TMPDIR:-/tmp}/rover.XXXXXX")
        trap rover_exit EXIT
        trap 'exit 130' INT TERM
    fi
}

# One rover at a time per target root.
rover_lock() {
    mkdir -p "$STATE"
    if have flock; then
        exec 9>"$STATE/lock"
        flock -n 9 || die "$(t 'another rover is running on this system' 'уже запущен другой rover для этой системы')"
    else
        mkdir "$STATE/lock.d" 2>/dev/null ||
            die "$(t "locked: $STATE/lock.d" "заблокировано: $STATE/lock.d")"
        ROVER_LOCKDIR=$STATE/lock.d
        rover_tmp
    fi
}

# Version comparison: prints -1, 0 or 1. Compares dot/dash separated parts;
# numeric parts numerically, others as strings ("1.10" > "1.9").
vercmp() {
    awk -v a="$1" -v b="$2" 'BEGIN {
        na = split(a, x, /[._+~-]/); nb = split(b, y, /[._+~-]/)
        m = na > nb ? na : nb
        for (i = 1; i <= m; i++) {
            p = (i <= na ? x[i] : ""); q = (i <= nb ? y[i] : "")
            if (p == q) continue
            if (p ~ /^[0-9]+$/ && q ~ /^[0-9]+$/) { print (p + 0 < q + 0 ? -1 : 1); exit }
            if (p == "") { print -1; exit }
            if (q == "") { print 1; exit }
            print (p < q ? -1 : 1); exit
        }
        print 0
    }'
}

# key=value metadata files (.qxd/meta, generation meta).
meta_get() { sed -n "s/^$2=//p" "$1" | head -n 1; }
