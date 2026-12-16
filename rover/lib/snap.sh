# shellcheck shell=sh
# Restore points: Btrfs snapshots of the whole system, taken before every
# update and offered in the boot menu (docs/ARCHITECTURE.md, section 3.11).
#
# On the Btrfs layout of qxd-install / is the subvolume @ and the subvolume
# @snapshots is mounted on /.snapshots. A read-only snapshot of @ holds /qxd
# (store and generations), /etc, /root and /var without logs and caches;
# /home is a subvolume of its own and no restore touches it. qxd-boot does
# the restoring when the kernel command line says qxd.restore=NAME
# (system/qxd-boot/qxd-boot.c); rover takes the snapshots, writes the menu
# entries and keeps the books:
#
#   /.snapshots/NAME          a snapshot (a read-only subvolume)
#   /.snapshots/NAME.info     date=, reason= (switch, restore, manual) and
#                             from=, of= or note= for the reason
#   /qxd/state/restore-next   the snapshot `rover snapshot restore` asked for
#   /qxd/state/restored       qxd-boot's note in a freshly restored root
#   /run/qxd/restore          qxd-boot's report of a restore it did not do

# Names as qxd-boot accepts them: letters, digits, '.', '_', '-', at most 64
# characters, no leading dot.
snap_name_ok() {
    case $1 in '' | .* | *[!A-Za-z0-9._-]*) return 1 ;; esac
    [ "${#1}" -le 64 ]
}

# The subvolume (field 4 of mountinfo) of the Btrfs mounted on $1, if any.
_snap_mount_root() {
    awk -v m="$1" '$5 == m { r = ""; for (i = 7; i <= NF; i++) if ($i == "-") { if ($(i + 1) == "btrfs") r = $4; break } }
        END { if (r != "") print r }' /proc/self/mountinfo 2>/dev/null || true
}

# Restore points work here: / is a subvolume of the top level and
# @snapshots is mounted on /.snapshots, which is what qxd-boot expects.
snap_supported() {
    local _r
    have btrfs || return 1
    [ "$(_snap_mount_root "$RR/.snapshots")" = /@snapshots ] || return 1
    _r=$(_snap_mount_root "${RR:-/}")
    case $_r in /*/* | / | '') return 1 ;; esac
    return 0
}

_snap_is() { [ "$(stat -c %i "$SNAPS/$1" 2>/dev/null)" = 256 ]; }

# When it was taken (ISO 8601, UTC): rover's note, else the subvolume's
# creation time.
snap_date() {
    local _d _t
    _d=$(meta_get "$SNAPS/$1.info" date 2>/dev/null || true)
    if [ -z "$_d" ]; then
        _t=$(stat -c %W "$SNAPS/$1" 2>/dev/null || echo 0)
        case $_t in '' | 0 | *[!0-9]*) _t=$(stat -c %Y "$SNAPS/$1" 2>/dev/null || echo 0) ;; esac
        _d=$(date -u -d "@$_t" +%Y-%m-%dT%H:%M:%SZ)
    fi
    printf '%s\n' "$_d"
}

# All snapshots, newest first.
snap_names() {
    local _d _n
    for _d in "$SNAPS"/*; do
        _n=${_d##*/}
        if snap_name_ok "$_n" && [ -d "$_d" ] && _snap_is "$_n"; then
            printf '%s\t%s\n' "$(snap_date "$_n")" "$_n"
        fi
    done | LC_ALL=C sort -r | cut -f2
}

# The generation a snapshot starts (its default one) and that one's kernel.
snap_gen() {
    local _g
    _g=$(readlink "$SNAPS/$1/qxd/gens/current" 2>/dev/null || true)
    case $_g in '' | *[!0-9]*) return 1 ;; esac
    [ -d "$SNAPS/$1/qxd/gens/$_g" ] || return 1
    printf '%s\n' "$_g"
}
snap_kernel() { meta_get "$SNAPS/$1/qxd/gens/$2/meta" kernel 2>/dev/null || true; }

# Why it was taken, in the user's language (rover snapshot list) or, under
# ROVER_RU=, in English (the boot menu's font has no Cyrillic).
snap_reason() {
    local _i
    _i=$SNAPS/$1.info
    case $(meta_get "$_i" reason 2>/dev/null || true) in
    switch) t "before an update (generation $(meta_get "$_i" from) was the default)" \
              "перед обновлением (по умолчанию было поколение $(meta_get "$_i" from))" ;;
    restore) t "the system before restoring $(meta_get "$_i" of)" "система до восстановления $(meta_get "$_i" of)" ;;
    manual) meta_get "$_i" note | grep . || t "taken by hand" "создан вручную" ;;
    *) if [ "$1" = install ]; then t "the system as installed" "система сразу после установки"; fi ;;
    esac
}

# snap_take NAME REASON [KEY=VALUE]: a read-only snapshot of / as
# /.snapshots/NAME, with its note.
snap_take() {
    local _j _ok _kv
    # The journal of the switch taking it stays out: nothing has changed
    # yet, and a restored system has no transaction to finish.
    _j=
    if [ -f "$STATE/journal" ]; then _j=$STATE/.journal.snap; mv -f "$STATE/journal" "$_j"; fi
    if btrfs -q subvolume snapshot -r "$RR/" "$SNAPS/$1" >/dev/null; then _ok=1; else _ok=; fi
    [ -z "$_j" ] || mv -f "$_j" "$STATE/journal"
    [ -n "$_ok" ] || return 1
    _kv=${3:-}
    { printf 'date=%s\nreason=%s\n' "$(now)" "$2"; [ -z "$_kv" ] || printf '%s\n' "$_kv"; } | atomic_write "$SNAPS/$1.info"
}

# Before a switch changes anything (cmd_switch): when storage.snapshots is
# on, the state the update starts from becomes a restore point; the oldest
# automatic ones beyond storage.snapshots_keep go.
snap_before_update() {
    local _b _n _i
    [ "$(cfg_get storage.snapshots false)" = true ] || return 0
    # The first switch (the installer's) has no system before it to go back to.
    [ -n "$1" ] || return 0
    if ! snap_supported; then
        info "$(t "no restore point: snapshots need / on the subvolume @ and @snapshots on /.snapshots" \
                  "точки восстановления нет: для снимков нужны / на подтоме @ и @snapshots в /.snapshots")"
        return 0
    fi
    _b=pre-update-$(date -u +%Y%m%d-%H%M%S) _i=1
    _n=$_b
    while [ -e "$SNAPS/$_n" ]; do _i=$((_i + 1)); _n=$_b-$_i; done
    snap_take "$_n" switch "from=$1" ||
        die "$(t "cannot take a snapshot of / before the update; nothing was changed (rover switch --no-snapshot updates without one)" \
                 "не удалось сделать снимок / перед обновлением; ничего не изменено (rover switch --no-snapshot обновит без снимка)")"
    info "$(t "restore point $_n (in the boot menu under Restore points)" "точка восстановления $_n (в меню загрузки, раздел Restore points)")"
    snap_prune "$(cfg_get storage.snapshots_keep 5)"
}

# Keep the newest $1 automatic snapshots (pre-update-*, before-restore-*);
# 0 keeps them all. Snapshots taken by hand, the install snapshot and one
# waiting to be restored are never removed here.
snap_prune() {
    local _i _n _next
    [ "$1" -gt 0 ] || return 0
    _i=0 _next=$(cat "$STATE/restore-next" 2>/dev/null || true)
    for _n in $(snap_names); do
        case $_n in pre-update-* | before-restore-*) ;; *) continue ;; esac
        _i=$((_i + 1))
        if [ "$_i" -le "$1" ] || [ "$_n" = "$_next" ]; then continue; fi
        if btrfs -q subvolume delete "$SNAPS/$_n" >/dev/null 2>&1; then
            rm -f "$SNAPS/$_n.info"
            info "$(t "old restore point $_n removed" "удалена старая точка восстановления $_n")"
        else
            warn "$(t "cannot delete snapshot $_n" "не удалось удалить снимок $_n")"
        fi
    done
}

# Kernels the restore points boot (the ESP keeps them, see gen_gc).
snap_kernels() {
    local _n _g
    snap_supported || return 0
    for _n in $(snap_names); do
        if _g=$(snap_gen "$_n"); then snap_kernel "$_n" "$_g"; fi
    done
}

# The init of restore entries: the qxd-boot of the root as it is, reached
# through gens/current so that the path exists whatever state the root is in
# when the entry is booted. It must know qxd.restore.
snap_init() {
    local _c
    snap_supported || return 1
    _c=$(gen_current)
    [ -n "$_c" ] && [ -f "$GENS/$_c/usr/lib/qxd/qxd-boot" ] || return 1
    grep -q 'qxd\.restore' "$GENS/$_c/usr/lib/qxd/qxd-boot" || return 1
    echo /qxd/gens/current/usr/lib/qxd/qxd-boot
}

# snap_entry NAME PREFIX ESP CMDLINE EXTRA INIT TITLE: a boot menu entry
# that restores NAME; its kernel goes onto the ESP from the snapshot when
# the ESP no longer has it.
snap_entry() {
    local _g _k _src _r
    _g=$(snap_gen "$1") || { warn "$(t "snapshot $1 holds no Qxd generation: not in the boot menu" "в снимке $1 нет поколения Qxd: в меню его нет")"; return 1; }
    _k=$(snap_kernel "$1" "$_g")
    [ -n "$_k" ] || { warn "$(t "snapshot $1: generation $_g has no kernel: not in the boot menu" "снимок $1: у поколения $_g нет ядра: в меню его нет")"; return 1; }
    if [ ! -f "$3/qxd/$_k/vmlinuz" ]; then
        _src=$SNAPS/$1/qxd/gens/$_g/usr/lib/modules/$_k/vmlinuz
        if [ ! -f "$_src" ]; then
            warn "$(t "snapshot $1: kernel $_k is neither on the ESP nor in the snapshot" "снимок $1: ядра $_k нет ни на ESP, ни в снимке")"
            return 1
        fi
        mkdir -p "$3/qxd/$_k"
        cp "$_src" "$3/qxd/$_k/vmlinuz.new" && mv -f "$3/qxd/$_k/vmlinuz.new" "$3/qxd/$_k/vmlinuz"
    fi
    case " $4 " in *" qxd.luks="*)
        if [ ! -f "$3/qxd/$_k/initramfs.img" ]; then
            warn "$(t "snapshot $1: kernel $_k has no initramfs for the encrypted root" "снимок $1: у ядра $_k нет initramfs для зашифрованного корня")"
            return 1
        fi ;;
    esac
    # shellcheck disable=SC2034 # read by t()
    _r=$(ROVER_RU=; snap_reason "$1")
    echo "$2$7"
    echo "    comment: $(snap_date "$1" | sed 's/T/ /; s/:[0-9]*Z$/ UTC/')${_r:+, $_r}"
    echo "    protocol: linux"
    echo "    path: boot():/qxd/$_k/vmlinuz"
    [ ! -f "$3/qxd/$_k/initramfs.img" ] || echo "    module_path: boot():/qxd/$_k/initramfs.img"
    echo "    cmdline: $4 init=$6 qxd.restore=$1 $5" | sed 's/ *$//'
}

# The "Restore points" directory of the boot menu, newest first.
snap_menu() { # esp cmdline extra init
    local _n _g _t
    _t=$ROVER_TMP/restore-points
    : >"$_t"
    for _n in $(snap_names); do
        _g=$(snap_gen "$_n" || echo '?')
        if snap_entry "$_n" // "$1" "$2" "$3" "$4" "$_n: generation $_g, kernel $(snap_kernel "$_n" "$_g")" >>"$_t"; then
            echo >>"$_t"
        fi
    done
    [ -s "$_t" ] || return 0
    echo "/Restore points"
    echo "    comment: Btrfs snapshots of the system: the one picked replaces it, the present state is kept"
    cat "$_t"
}

# At boot (rover activate, runit stage 1): what qxd-boot did with qxd.restore.
snap_after_boot() {
    local _s _a _r _g
    if [ -f "$STATE/restored" ]; then
        # A restored root: the boot menu still lists the generations of the
        # state set aside.
        _s=$(meta_get "$STATE/restored" snapshot) _a=$(meta_get "$STATE/restored" aside)
        _a=${_a#@snapshots/}
        if snap_name_ok "$_a" && _snap_is "$_a" && [ ! -e "$SNAPS/$_a.info" ]; then
            printf 'date=%s\nreason=restore\nof=%s\n' "$(now)" "$_s" | atomic_write "$SNAPS/$_a.info"
        fi
        rm -f "$STATE/restore-next"
        # The snapshot was taken with the system.toml edited for the update
        # it preceded: like rover rollback, go back to the configuration of
        # the restored generation, or the next switch makes the update again.
        _g=$(gen_current)
        if [ -n "$_g" ] && [ -f "$GENS/$_g/config.toml" ] && [ -f "$CONFIG" ] && ! cmp -s "$GENS/$_g/config.toml" "$CONFIG"; then
            cp "$CONFIG" "$STATE/system.toml.before-restore"
            cp "$GENS/$_g/config.toml" "$CONFIG"
            info "$(t "system.toml of generation $_g is back (the one edited for the update: $STATE/system.toml.before-restore)" \
                      "возвращён system.toml поколения $_g (изменённый для обновления: $STATE/system.toml.before-restore)")"
        fi
        _snap_config
        boot_update
        rm -f "$STATE/restored"
        printf '%s restore snapshot=%s aside=%s gen=%s\n' "$(now)" "$_s" "$_a" "$(gen_current)" >>"$STATE/history"
        say "$(t "the system was restored to snapshot $_s; the state before it is kept as snapshot $_a" \
                 "система возвращена к снимку $_s; прежнее состояние сохранено как снимок $_a")"
        return 0
    fi
    [ -f "$RUNQXD/restore" ] || return 0
    _s=$(meta_get "$RUNQXD/restore" snapshot) _r=$(meta_get "$RUNQXD/restore" result)
    mv -f "$RUNQXD/restore" "$RUNQXD/restore.seen"
    case $_r in
    failed)
        warn "$(t "snapshot $_s was not restored: $(meta_get "$RUNQXD/restore.seen" reason)" \
                  "снимок $_s не восстановлен: $(meta_get "$RUNQXD/restore.seen" reason)")"
        if [ "$(cat "$STATE/restore-next" 2>/dev/null || true)" = "$_s" ]; then
            rm -f "$STATE/restore-next"
            _snap_config
            boot_update
            info "$(t "the restore is no longer scheduled; the system is as it was" "восстановление больше не запланировано; система осталась прежней")"
        fi ;;
    next-boot)
        warn "$(t "snapshot $_s is restored but could not be started now: reboot to use it" \
                  "снимок $_s восстановлен, но запустить его сейчас не удалось: перезагрузитесь")" ;;
    esac
}

# The boot settings to write the menu with, as rover boot uses them.
_snap_config() {
    local _g
    _g=$(gen_current)
    [ -n "$_g" ] || _g=$(gen_booted)
    if [ -n "$_g" ] && [ -f "$GENS/$_g/config.toml" ]; then config_load "$GENS/$_g/config.toml"
    elif [ -f "$CONFIG" ]; then config_load "$CONFIG"
    else die "$(t "no configuration to write the boot menu with" "нет конфигурации для меню загрузки")"; fi
}

_snap_need() {
    snap_supported ||
        die "$(t "restore points need the Btrfs layout of qxd-install: / on the subvolume @ and @snapshots on /.snapshots" \
                 "точкам восстановления нужна разметка Btrfs от qxd-install: / на подтоме @ и @snapshots в /.snapshots")"
}

_snap_exists() {
    if ! snap_name_ok "$1" || ! _snap_is "$1"; then
        die "$(t "no snapshot $1 (rover snapshot list)" "нет снимка $1 (rover snapshot list)")"
    fi
}

# --- rover snapshot ---------------------------------------------------------------------
snap_cmd_list() {
    local _n _g _k _r _next
    _snap_need
    _next=$(cat "$STATE/restore-next" 2>/dev/null || true)
    printf '%-34s %-17s %-4s %-14s %s\n' "$(t NAME ИМЯ)" "$(t 'TAKEN (UTC)' 'СНЯТ (UTC)')" "$(t GEN ПОК)" "$(t KERNEL ЯДРО)" ""
    for _n in $(snap_names); do
        _g=$(snap_gen "$_n" || echo -) _k=-
        [ "$_g" = - ] || _k=$(snap_kernel "$_n" "$_g")
        _r=$(snap_reason "$_n")
        [ "$_n" != "$_next" ] || _r="$(t '[restored at the next boot]' '[будет восстановлен при следующей загрузке]') $_r"
        printf '%-34s %-17s %-4s %-14s %s\n' "$_n" "$(snap_date "$_n" | sed 's/T/ /; s/:[0-9]*Z$//')" "$_g" "${_k:--}" "$_r"
    done
}

snap_cmd_create() {
    local _n
    need_qxd_root; rover_tmp; rover_lock
    _snap_need
    _n=${1:-manual-$(date -u +%Y%m%d-%H%M%S)}
    snap_name_ok "$_n" ||
        die "$(t "bad snapshot name $_n: letters, digits, '.', '_' and '-', at most 64" \
                 "недопустимое имя снимка $_n: буквы, цифры, '.', '_' и '-', не длиннее 64")"
    case $_n in pre-update-* | before-restore-*)
        die "$(t "names pre-update-* and before-restore-* are for rover's own snapshots" \
                 "имена pre-update-* и before-restore-* занимают снимки самого rover")" ;;
    esac
    [ ! -e "$SNAPS/$_n" ] || die "$(t "snapshot $_n already exists" "снимок $_n уже есть")"
    _snap_config
    snap_take "$_n" manual "${2:+note=$2}" || die "$(t "cannot take snapshot $_n" "не удалось сделать снимок $_n")"
    boot_update
    say "$(t "snapshot $_n taken; the boot menu offers it under Restore points" "снимок $_n сделан; меню загрузки предлагает его в разделе Restore points")"
}

snap_cmd_delete() {
    local _n _next
    need_qxd_root; rover_tmp; rover_lock
    _snap_need
    [ $# -gt 0 ] || die "$(t "usage: rover snapshot delete NAME..." "использование: rover snapshot delete ИМЯ...")"
    _next=$(cat "$STATE/restore-next" 2>/dev/null || true)
    for _n; do
        _snap_exists "$_n"
        [ "$_n" != "$_next" ] ||
            die "$(t "snapshot $_n is to be restored at the next boot (rover snapshot restore --cancel first)" \
                     "снимок $_n будет восстановлен при следующей загрузке (сначала rover snapshot restore --cancel)")"
    done
    _snap_config
    for _n; do
        btrfs -q subvolume delete "$SNAPS/$_n" >/dev/null || die "$(t "cannot delete snapshot $_n" "не удалось удалить снимок $_n")"
        rm -f "$SNAPS/$_n.info"
        info "$(t "deleted $_n" "удалён $_n")"
    done
    boot_update
}

snap_cmd_restore() {
    local _n _g _esp
    need_qxd_root; rover_tmp; rover_lock
    _snap_need
    _snap_config
    _esp=$RR$(cfg_get boot.esp /boot)
    case ${1:-} in
    '') die "$(t "usage: rover snapshot restore NAME | --cancel" "использование: rover snapshot restore ИМЯ | --cancel")" ;;
    --cancel)
        if [ ! -f "$STATE/restore-next" ]; then say "$(t "no restore is scheduled" "восстановление не запланировано")"; return 0; fi
        _n=$(cat "$STATE/restore-next")
        rm -f "$STATE/restore-next"
        boot_update
        say "$(t "the restore of $_n is cancelled: the next boot starts the system as it is" \
                 "восстановление $_n отменено: следующая загрузка запустит систему как есть")" ;;
    *)
        _n=$1
        _snap_exists "$_n"
        [ "$(cfg_get boot.loader limine)" = limine ] ||
            die "$(t "a restore is done at boot and needs rover's boot menu ([boot] loader = \"limine\")" \
                     "восстановление выполняется при загрузке, ему нужно меню rover ([boot] loader = \"limine\")")"
        _g=$(snap_gen "$_n") || die "$(t "snapshot $_n holds no Qxd generation" "в снимке $_n нет поколения Qxd")"
        snap_init >/dev/null ||
            die "$(t "the qxd-boot of generation $(gen_current) cannot restore snapshots (update qxd-base)" \
                     "qxd-boot поколения $(gen_current) не умеет восстанавливать снимки (обновите qxd-base)")"
        echo "$_n" | atomic_write "$STATE/restore-next"
        boot_update
        if ! awk -v w="qxd.restore=$_n" '/^    cmdline:/ { n = split($0, a, " "); for (i = 1; i <= n; i++) if (a[i] == w) f = 1; exit }
                END { exit !f }' "$_esp/limine.conf"; then
            rm -f "$STATE/restore-next"
            boot_update
            die "$(t "cannot put snapshot $_n first in the boot menu (see above); nothing was changed" \
                     "не удалось поставить снимок $_n первым в меню загрузки (см. выше); ничего не изменено")"
        fi
        say "$(t "at the next boot the system returns to snapshot $_n (generation $_g)" \
                 "при следующей загрузке система вернётся к снимку $_n (поколение $_g)")"
        info "$(t "the present state is kept as a snapshot before-restore-...; /home is not touched; 'rover snapshot restore --cancel' cancels" \
                  "нынешнее состояние сохранится как снимок before-restore-...; /home не затрагивается; отмена: rover snapshot restore --cancel")" ;;
    esac
}
