# rover: generations - build, activate, roll back, collect garbage, recover.
# shellcheck shell=sh
#
# A generation /qxd/gens/N is built completely next to the running system and
# then switched to with one rename(2):
#   usr/          hard-link farm of every package of the closure
#   etc/          defaults from packages + files generated from system.toml
#   packages      store ids          services   runit services to enable
#   world         requested tokens   why        why each package is there
#   config.toml   copy of the config meta       parent, kernel, date, inputs

TAB=$(printf '\t')

gen_list() { for _x in "$GENS"/*; do case ${_x##*/} in *[!0-9]* | '') ;; *) echo "${_x##*/}" ;; esac; done | sort -n; }
gen_current() { readlink "$GENS/current" 2>/dev/null || true; }
gen_booted() { _b=$(readlink "$RUNQXD/booted" 2>/dev/null) && printf '%s\n' "${_b##*/}" || true; }
gen_good() { cat "$STATE/boot/good" 2>/dev/null || true; }

# --- journal (crash safety) ---------------------------------------------------
journal_begin() {
    mkdir -p "$STATE"
    printf 'tx=%s-%s\nphase=%s\nstarted=%s\n' "$(date +%s)" "$$" "$1" "$(now)" | atomic_write "$STATE/journal"
}
journal_set() {
    [ -f "$STATE/journal" ] || return 0
    { grep -v "^$1=" "$STATE/journal" || true; printf '%s=%s\n' "$1" "$2"; } >"$STATE/journal.new"
    mv -f "$STATE/journal.new" "$STATE/journal"
    # Test hook: die hard at a given phase, as a power cut would.
    if [ "$1" = phase ] && [ "${ROVER_CRASH_AT:-}" = "$2" ]; then kill -9 $$; fi
}
journal_end() {
    printf '%s %s gen=%s %s\n' "$(now)" "$1" "$(gen_current)" "${2:-}" >>"$STATE/history"
    rm -f "$STATE/journal"
}

# Bring the root back to a consistent state after an interrupted transaction.
rover_recover() {
    local _phase _gen _mode
    rm -rf "$GENS"/.build-* "$STORE"/.tmp-* 2>/dev/null || true
    [ -f "$STATE/journal" ] || return 0
    _phase=$(meta_get "$STATE/journal" phase)
    _gen=$(meta_get "$STATE/journal" gen)
    _mode=$(meta_get "$STATE/journal" mode)
    if [ "$_phase" = ACTIVATE ] && [ -n "$_gen" ] && [ -d "$GENS/$_gen" ]; then
        say "$(t "completing the interrupted activation of generation $_gen" \
                 "завершаю прерванную активацию поколения $_gen")"
        # Boot settings as they were when the generation was made.
        [ -n "${CFG_FLAT:-}" ] || config_load "$GENS/$_gen/config.toml"
        gen_activate "$_gen" "${_mode:-boot}"
        journal_end recover "completed activation of $_gen"
    else
        warn "$(t "an interrupted transaction (phase $_phase) was discarded; the system is unchanged" \
                  "прерванная транзакция (фаза $_phase) отменена; система не изменилась")"
        journal_end recover "discarded at $_phase"
    fi
}

# --- building ---------------------------------------------------------------------
# File conflicts across the closure: a path may be shared only by directories
# (and by identical symlinks).
gen_conflicts() {
    local _id
    while read -r _id; do
        awk -F'\t' -v id="$_id" '{ print $5 "\t" $1 "\t" $6 "\t" id }' "$STORE/$_id/.qxd/files"
    done <"$1" | LC_ALL=C sort -s -t "$TAB" -k1,1 | awk -F'\t' '
        $1 == p {
            if (!($2 == "d" && pt == "d") && !($2 == "l" && pt == "l" && $3 == ptg)) {
                sub(/^[0-9a-f]+-/, "", pid); id = $4; sub(/^[0-9a-f]+-/, "", id)
                printf "  /%s: %s <-> %s\n", $1, pid, id; bad = 1
            }
            next
        }
        { p = $1; pt = $2; ptg = $3; pid = $4 }
        END { exit bad }' >"$ROVER_TMP/conflicts" ||
        { cat "$ROVER_TMP/conflicts" >&2
          die "$(t 'packages of the new generation conflict over files (nothing was changed)' \
                   'пакеты нового поколения конфликтуют по файлам (ничего не изменено)')"; }
}

# Run a trigger command against generation directory $1. On a Qxd system it runs
# chrooted into a private mount namespace where /usr is the new generation;
# otherwise (tests, foreign hosts) with $QXD_GEN_ROOT pointing at it.
trigger_run() {
    if [ -z "${ROVER_NO_CHROOT:-}" ] && [ "$(id -u)" = 0 ] && have unshare && [ -x "$1/usr/bin/sh" ]; then
        unshare -m sh -c 'mount -t tmpfs -o mode=0755 tmpfs "$1/run" && mkdir -p "$1/run/qxd" &&
            ln -s "../../qxd/gens/$2" "$1/run/qxd/booted" && QXD_GEN_ROOT= exec chroot "$1" /usr/bin/sh -c "$3"' \
            sh "${RR:-/}" "${1##*/}" "$2"
    else
        QXD_GEN_ROOT=$1 PATH="$1/usr/bin:$PATH" sh -c "$2"
    fi
}

# Generation triggers: caches depending on the package set (icon caches,
# mime.cache, gschemas.compiled, modules.dep...). Outputs are unlinked first:
# the farm shares inodes with the store, so a trigger must write a new file.
gen_triggers() {
    local _tf _w _o
    for _tf in "$1"/usr/share/qxd/triggers/*; do
        [ -f "$_tf" ] || continue
        _w=$(meta_get "$_tf" watch)
        [ -z "$_w" ] || [ -e "$1/$_w" ] || continue
        for _o in $(sed -n 's/^output=//p' "$_tf"); do rm -f "$1/$_o"; done
        trigger_run "$1" "$(meta_get "$_tf" exec)" ||
            die "$(t "trigger ${_tf##*/} failed" "триггер ${_tf##*/} завершился с ошибкой")"
    done
}

gen_file() { rm -f "$1"; mkdir -p "$(dirname "$1")"; cat >"$1"; }

# The keyboard of [system] keymap for the graphical sessions, in /etc dir $1.
# Layouts without Latin letters (ru, ua, by...) come after "us", and with
# two layouts or more Alt+Shift switches them (what the installer promises).
gen_keyboard() {
    local _km _lay _l _lat _opt
    _km=$(cfg_get system.keymap us)
    _lay='' _lat=''
    for _l in $(printf '%s' "$_km" | tr ',' ' '); do
        case $_l in
            ru | ua | by | kz | kg | bg | mk | rs | gr | il | ge | am | mn | tj | ara | ir | th) ;;
            *) _lat=1 ;;
        esac
        case ,$_lay, in *,"$_l",*) ;; *) _lay=${_lay:+$_lay,}$_l ;; esac
    done
    [ -n "$_lat" ] || _lay=us,$_lay
    _opt=
    case $_lay in *,*) _opt=grp:alt_shift_toggle ;; esac
    printf '# Generated by rover from [system] keymap = "%s".\nXKB_DEFAULT_LAYOUT=%s\nXKB_DEFAULT_OPTIONS=%s\n' \
        "$_km" "$_lay" "$_opt" | gen_file "$1/qxd/keyboard"
    {
        echo "# Generated by rover from [system] keymap of /etc/qxd/system.toml."
        printf 'Section "InputClass"\n    Identifier "system-keyboard"\n    MatchIsKeyboard "on"\n'
        printf '    Option "XkbLayout" "%s"\n' "$_lay"
        [ -z "$_opt" ] || printf '    Option "XkbOptions" "%s"\n' "$_opt"
        printf 'EndSection\n'
    } | gen_file "$1/X11/xorg.conf.d/00-keyboard.conf"
    # Plasma's default for new users (it keeps a user's own choice).
    printf '[Layout]\nLayoutList=%s\nOptions=%s\nResetOldOptions=true\nUse=true\n' "$_lay" "$_opt" |
        gen_file "$1/xdg/kxkbrc"
}

# /etc layer of the generation: package defaults, then files from system.toml.
gen_etc() {
    local _e _hn _loc _tz _font _al _dm
    _e=$1/etc
    mkdir -p "$_e/qxd"
    [ ! -d "$1/usr/share/qxd/etc-defaults" ] || cp -a "$1/usr/share/qxd/etc-defaults/." "$_e/"
    _hn=$(cfg_get system.hostname qxd)
    printf '%s\n' "$_hn" | gen_file "$_e/hostname"
    printf '127.0.0.1\tlocalhost\n::1\t\tlocalhost\n127.0.1.1\t%s\n' "$_hn" | gen_file "$_e/hosts"
    _loc=$(cfg_get system.locale C.UTF-8)
    printf 'LANG=%s\n' "$_loc" | gen_file "$_e/locale.conf"
    printf 'export LANG=%s\n' "$_loc" | gen_file "$_e/profile.d/00-locale.sh"
    # The kernel's own console font has no Cyrillic: Cyrillic locales get one
    # that has (kbd's cyr-sun16) unless system.toml names another.
    _font=$(cfg_get system.console_font "")
    if [ -z "$_font" ]; then
        case $_loc in ru_* | uk_* | be_* | bg_* | kk_* | ky_* | mk_* | mn_* | sr_* | tg_*) _font=cyr-sun16 ;; esac
    fi
    { printf 'KEYMAP=%s\n' "$(cfg_get system.keymap us)"; [ -z "$_font" ] || printf 'FONT=%s\n' "$_font"; } |
        gen_file "$_e/vconsole.conf"
    _tz=$(cfg_get system.timezone UTC)
    [ -e "$1/usr/share/zoneinfo/$_tz" ] || [ ! -d "$1/usr/share/zoneinfo" ] ||
        warn "$(t "unknown timezone $_tz" "неизвестный часовой пояс $_tz")"
    rm -f "$_e/localtime"; ln -s "/usr/share/zoneinfo/$_tz" "$_e/localtime"
    printf 'size=%s\nalgorithm=%s\n' "$(cfg_get storage.zram_size 50%)" \
        "$(cfg_get storage.zram_algorithm zstd)" | gen_file "$_e/qxd/zram.conf"
    # Memory and network defaults (rover/share/sysctl.d): zram swap, writeback,
    # TCP for BBRv3. Runit's stage 1 applies them; files in /etc/sysctl.d with
    # later names override single keys.
    for _f in "$ROVER_SHARE"/sysctl.d/*.conf; do
        gen_file "$_e/sysctl.d/${_f##*/}" <"$_f"
    done
    gen_file "$_e/os-release" <<EOF
NAME="Qxd Linux"
ID=qxd
PRETTY_NAME="Qxd Linux"
VERSION_ID="${REPO_SNAPSHOT:-local}"
BUILD_ID="generation-$2"
ANSI_COLOR="38;2;60;200;255"
LOGO=qxd-logo
HOME_URL="https://github.com/atasmerdanow910-cloud/chess-sitw"
EOF
    [ -e "$_e/doas.conf" ] || printf 'permit persist :wheel\n' | gen_file "$_e/doas.conf"
    cp "$ROVER_TMP/user-services" "$_e/qxd/user-services"
    # The default session for qxd-session: the profile that sets it.
    printf '%s\n' "${EVAL_SESSION_NAME:-}" | gen_file "$_e/qxd/session"
    gen_keyboard "$_e"
    # [desktop] autologin: this user is logged in at boot without a password,
    # by greetd (initial_session: once per boot, the greeter after logout),
    # by SDDM (into the session of the desktop profile) or, without a display
    # manager, on the first console.
    _al=$(cfg_get desktop.autologin "")
    _dm=$(cfg_get desktop.display_manager "${EVAL_DM:-none}")
    [ -z "$_al" ] || cfg_tables users | grep -qx "$_al" ||
        warn "$(t "desktop.autologin: no [users.$_al] in system.toml" "desktop.autologin: в system.toml нет [users.$_al]")"
    if [ "$_dm" = greetd ]; then
        {
            echo "# Generated by rover from [desktop] of /etc/qxd/system.toml."
            printf '[terminal]\nvt = 7\n\n[default_session]\ncommand = "cage -s -- regreet"\nuser = "greeter"\n'
            [ -z "$_al" ] || printf '\n# desktop.autologin\n[initial_session]\ncommand = "qxd-session"\nuser = "%s"\n' "$_al"
        } | gen_file "$_e/greetd/config.toml"
    elif [ "$_dm" = sddm ]; then
        # SDDM lists every installed session (wayland-sessions/, xsessions/):
        # Plasma and the window managers of [desktop] sessions are one
        # click apart at the login screen. Its greeter runs on Wayland in
        # KWin when there is KWin, else in weston, else on X11.
        {
            echo "# Generated by rover from [desktop] of /etc/qxd/system.toml."
            if [ -e "$1/usr/bin/kwin_wayland" ]; then
                printf '[General]\nDisplayServer=wayland\nGreeterEnvironment=QT_WAYLAND_SHELL_INTEGRATION=layer-shell\n\n'
                printf '[Wayland]\nCompositorCommand=kwin_wayland --drm --no-lockscreen --no-global-shortcuts --locale1\n'
            elif [ -e "$1/usr/bin/weston" ]; then
                printf '[General]\nDisplayServer=wayland\n\n[Wayland]\nCompositorCommand=weston --shell=kiosk\n'
            else
                printf '[General]\nDisplayServer=x11\n'
            fi
            # The theme of qxd-theme (space and glass) when it is there.
            _th=breeze
            [ ! -f "$1/usr/share/sddm/themes/qxd/Main.qml" ] || _th=qxd
            printf '\n[Theme]\nCurrent=%s\nCursorTheme=breeze_cursors\n' "$_th"
            [ -z "$_al" ] || printf '\n# desktop.autologin\n[Autologin]\nUser=%s\nSession=%s\nRelogin=false\n' \
                "$_al" "${EVAL_SESSION_FILE:-}"
        } | gen_file "$_e/sddm.conf.d/10-qxd.conf"
    elif [ -n "$_al" ]; then
        printf '%s\n' "$_al" | gen_file "$_e/qxd/autologin"
    fi
}

# Build generation from PLAN (solver output). Prints nothing; sets GEN_NEW.
gen_build() {
    local _plan _n _g _id _bad _s _kern _kname _name _rest _k
    _plan=$1
    mkdir -p "$GENS"
    _n=$(($(cat "$STATE/gen-counter" 2>/dev/null || echo 0) + 1))
    while [ -e "$GENS/$_n" ]; do _n=$((_n + 1)); done
    _g=$GENS/.build-$_n
    rm -rf "$_g"; mkdir -p "$_g/usr"
    journal_set gen "$_n"

    cut -f1 "$_plan" | LC_ALL=C sort >"$_g/packages"
    gen_conflicts "$_g/packages"
    while read -r _id; do
        cp -al "$STORE/$_id/usr/." "$_g/usr/"
    done <"$_g/packages"
    [ -e "$_g/usr/local" ] || ln -s /var/usrlocal "$_g/usr/local"

    gen_triggers "$_g"
    gen_etc "$_g" "$_n"

    _bad=
    while read -r _s; do
        [ -f "$_g/usr/share/qxd/sv/$_s/run" ] || _bad="$_bad $_s"
    done <"$ROVER_TMP/services"
    [ -z "$_bad" ] || die "$(t "no run script for services:$_bad" "нет run-скрипта у сервисов:$_bad")"
    LC_ALL=C sort -u "$ROVER_TMP/services" >"$_g/services"
    cp "$CFG_FILE" "$_g/config.toml"
    cp "$ROVER_TMP/world" "$_g/world"
    [ ! -f "$ROVER_TMP/why" ] || LC_ALL=C sort "$ROVER_TMP/why" >"$_g/why"

    _kern= _kname=$(cfg_get system.kernel linux)
    while read -r _id _name _rest; do
        _k=$(meta_get "$STORE/$_id/.qxd/meta" kernel)
        [ -n "$_k" ] || continue
        if [ -z "$_kern" ] || [ "$_name" = "$_kname" ]; then _kern=$_k; fi
    done <"$_plan"
    {
        echo "gen=$_n"
        echo "parent=$(gen_current)"
        echo "date=$(now)"
        echo "snapshot=${REPO_SNAPSHOT:-}"
        echo "kernel=$_kern"
        echo "profile=$(cfg_get desktop.profile none)"
        echo "inputs=$GEN_INPUTS"
        echo "rover=$ROVER_VERSION"
    } >"$_g/meta"
    sync
    mv "$_g" "$GENS/$_n"
    echo "$_n" >"$STATE/gen-counter"
    GEN_NEW=$_n
}

# --- activation ---------------------------------------------------------------------
# live: no package with activation=boot leaves the system, and no file mapped
# by a running process (shared libraries) changes its inode. Otherwise boot.
activation_policy() {
    local _id _pfx _f _a _b
    POLICY_WHY=
    [ -n "$1" ] && [ -d "$GENS/$1" ] || { echo live; return 0; }
    LC_ALL=C sort "$GENS/$2/packages" >"$ROVER_TMP/p.new"
    for _id in $(LC_ALL=C sort "$GENS/$1/packages" | comm -23 - "$ROVER_TMP/p.new"); do
        if [ "$(meta_get "$STORE/$_id/.qxd/meta" activation)" = boot ]; then
            POLICY_WHY="$POLICY_WHY $(meta_get "$STORE/$_id/.qxd/meta" name)"
        fi
    done
    _pfx=$RR/qxd/gens/$1/usr/
    # shellcheck disable=SC2086
    cat ${ROVER_MAPS:-/proc/[0-9]*/maps} 2>/dev/null | awk -v p="$_pfx" '
        { f = $6; for (i = 7; i <= NF; i++) f = f " " $i }
        index(f, p) == 1 && f !~ / \(deleted\)$/ { print substr(f, length(p) + 1) }' |
        LC_ALL=C sort -u >"$ROVER_TMP/mapped"
    while read -r _f; do
        _a=$(stat -c %i "$GENS/$1/usr/$_f" 2>/dev/null || echo gone)
        _b=$(stat -c %i "$GENS/$2/usr/$_f" 2>/dev/null || echo none)
        [ "$_a" = "$_b" ] || POLICY_WHY="$POLICY_WHY /usr/$_f"
    done <"$ROVER_TMP/mapped"
    if [ -n "$POLICY_WHY" ]; then echo boot; else echo live; fi
}

_ensure_link() {
    if [ -L "$2" ]; then
        [ "$(readlink "$2")" = "$1" ] || atomic_symlink "$1" "$2"
    elif [ -d "$2" ] && [ -z "$(ls -A "$2")" ]; then
        rmdir "$2" && ln -s "$1" "$2"
    elif [ -e "$2" ]; then
        die "$(t "$2 exists and is not a symlink: this is not a Qxd root" \
                 "$2 существует и не является симлинком: это не корень Qxd")"
    else
        ln -s "$1" "$2"
    fi
}

# Directory skeleton of a Qxd root (idempotent).
root_layout() {
    for _d in qxd/store qxd/gens qxd/state qxd/cache etc/qxd var/lib/qxd/sv var/service \
        var/usrlocal var/opt var/log var/cache var/tmp run home root tmp boot proc sys dev mnt srv; do
        mkdir -p "$RR/$_d"
    done
    chmod 0700 "$RR/root"; chmod 1777 "$RR/tmp" "$RR/var/tmp"
    _ensure_link run/qxd/booted/usr "$RR/usr"
    _ensure_link usr/bin "$RR/bin"
    _ensure_link usr/bin "$RR/sbin"
    _ensure_link usr/lib "$RR/lib"
    _ensure_link usr/lib "$RR/lib64"
    _ensure_link var/opt "$RR/opt"
}

# Relative symlink target for /etc/<path> -> run/qxd/booted/etc/<path>.
etc_target() {
    local _up _rest
    _up=../ _rest=$1
    while case $_rest in */*) true ;; *) false ;; esac; do _up="../$_up"; _rest=${_rest#*/}; done
    printf '%srun/qxd/booted/etc/%s\n' "$_up" "$1"
}

# Managed /etc entries are symlinks into the booted generation, so switching
# generations switches them; here only additions and removals are applied.
# A real file in place of a managed link is an administrator override.
etc_sync() {
    local _mf _p _want _dst
    _mf=$STATE/etc-managed
    touch "$_mf"
    (cd "$GENS/$1/etc" && find . \( -type f -o -type l \) | sed 's|^\./||' | LC_ALL=C sort) >"$ROVER_TMP/etc.new"
    : >"$ROVER_TMP/etc.over"
    while read -r _p; do
        _want=$(etc_target "$_p")
        _dst=$RR/etc/$_p
        if [ -L "$_dst" ] && [ "$(readlink "$_dst")" = "$_want" ]; then continue; fi
        if [ -e "$_dst" ] || [ -L "$_dst" ]; then echo "/etc/$_p" >>"$ROVER_TMP/etc.over"; continue; fi
        mkdir -p "$(dirname "$_dst")"
        ln -s "$_want" "$_dst"
    done <"$ROVER_TMP/etc.new"
    LC_ALL=C sort "$_mf" | comm -23 - "$ROVER_TMP/etc.new" | while read -r _p; do
        _dst=$RR/etc/$_p
        if [ -L "$_dst" ] && [ "$(readlink "$_dst")" = "$(etc_target "$_p")" ]; then rm -f "$_dst"; fi
    done
    cp "$ROVER_TMP/etc.new" "$_mf"
    if [ -s "$ROVER_TMP/etc.over" ]; then
        info "$(t "files kept as local overrides" "локальные переопределения сохранены"): $(tr '\n' ' ' <"$ROVER_TMP/etc.over")"
    fi
}

# --- users -------------------------------------------------------------------------------
_free_id() { # file lo hi direction(down|up)
    awk -F: -v lo="$2" -v hi="$3" -v dir="$4" '{ used[$3] = 1 }
        END { if (dir == "down") { for (i = hi; i >= lo; i--) if (!(i in used)) { print i; exit } }
              else { for (i = lo; i <= hi; i++) if (!(i in used)) { print i; exit } } }' "$1"
}
_id_taken() { awk -F: -v id="$2" '$3 == id { f = 1 } END { exit !f }' "$1"; }
ensure_group() { # name gid|-
    local _gid
    grep -q "^$1:" "$RR/etc/group" && return 0
    _gid=$2
    if [ "$_gid" = - ] || _id_taken "$RR/etc/group" "$_gid"; then _gid=$(_free_id "$RR/etc/group" 100 999 down); fi
    printf '%s:x:%s:\n' "$1" "$_gid" >>"$RR/etc/group"
}
group_add_member() { # group user
    awk -F: -v OFS=: -v g="$1" -v u="$2" '$1 == g {
        n = split($4, m, ","); for (i = 1; i <= n; i++) if (m[i] == u) { print; next }
        $4 = ($4 == "" ? u : $4 "," u) } { print }' "$RR/etc/group" | atomic_write "$RR/etc/group"
}
ensure_user() { # name uid|- gid gecos home shell
    local _uid
    grep -q "^$1:" "$RR/etc/passwd" && return 0
    _uid=$2
    if [ "$_uid" = - ] || _id_taken "$RR/etc/passwd" "$_uid"; then _uid=$(_free_id "$RR/etc/passwd" 100 999 down); fi
    printf '%s:x:%s:%s:%s:%s:%s\n' "$1" "$_uid" "$3" "$4" "$5" "$6" >>"$RR/etc/passwd"
    grep -q "^$1:" "$RR/etc/shadow" ||
        printf '%s:!:%s:0:99999:7:::\n' "$1" "$(($(date +%s) / 86400))" >>"$RR/etc/shadow"
}
_gid_of() { awk -F: -v n="$1" '$1 == n { print $3; exit }' "$RR/etc/group"; }
_uid_of() { awk -F: -v n="$1" '$1 == n { print $3; exit }' "$RR/etc/passwd"; }

# System users from package metadata (sysusers=u:name:uid:home g:name:gid),
# then the users of system.toml. Users are state: never deleted automatically.
users_sync() {
    local _g _id _tok _k _a _b _c _u _uid _gid _sh _grp
    _g=$GENS/$1
    [ -f "$RR/etc/passwd" ] || printf 'root:x:0:0:root:/root:/bin/sh\n' >"$RR/etc/passwd"
    [ -f "$RR/etc/group" ] || printf 'root:x:0:\n' >"$RR/etc/group"
    [ -f "$RR/etc/shadow" ] || { printf 'root:!:%s::::::\n' "$(($(date +%s) / 86400))" >"$RR/etc/shadow"; chmod 0600 "$RR/etc/shadow"; }
    while read -r _id; do
        for _tok in $(meta_get "$STORE/$_id/.qxd/meta" sysusers); do
            IFS=: read -r _k _a _b _c <<EOF
$_tok
EOF
            case $_k in
            g) ensure_group "$_a" "${_b:--}" ;;
            u) ensure_group "$_a" "${_b:--}"
               ensure_user "$_a" "${_b:--}" "$(_gid_of "$_a")" "$_a" "${_c:-/var/empty}" /bin/false ;;
            esac
        done
    done <"$_g/packages"
    for _u in $(cfg_tables users); do
        if ! grep -q "^$_u:" "$RR/etc/passwd"; then
            _uid=$(cfg_get "users.$_u.uid" -)
            if [ "$_uid" = - ] || _id_taken "$RR/etc/passwd" "$_uid"; then _uid=$(_free_id "$RR/etc/passwd" 1000 59999 up); fi
            _gid=$_uid
            if _id_taken "$RR/etc/group" "$_gid"; then _gid=$(_free_id "$RR/etc/group" 1000 59999 up); fi
            ensure_group "$_u" "$_gid"
            _sh=$(cfg_get "users.$_u.shell" "")
            [ -n "$_sh" ] || { if [ -e "$_g/usr/bin/bash" ]; then _sh=/bin/bash; else _sh=/bin/sh; fi; }
            ensure_user "$_u" "$_uid" "$(_gid_of "$_u")" "$(cfg_get "users.$_u.full_name" "$_u")" "/home/$_u" "$_sh"
            info "$(t "created user $_u" "создан пользователь $_u")"
        fi
        for _grp in $(cfg_list "users.$_u.groups"); do
            ensure_group "$_grp" -
            group_add_member "$_grp" "$_u"
        done
        if [ ! -d "$RR/home/$_u" ]; then
            mkdir -p "$RR/home/$_u"
            [ ! -d "$_g/usr/share/qxd/skel" ] || cp -a "$_g/usr/share/qxd/skel/." "$RR/home/$_u/"
            chown -R "$(_uid_of "$_u"):$(_gid_of "$_u")" "$RR/home/$_u"
            chmod 0700 "$RR/home/$_u"
        fi
    done
}

# tmpfiles=d:/var/lib/foo:0750:user:group from package metadata.
tmpfiles_sync() {
    local _id _tok _k _p _m _u _gr
    while read -r _id; do
        for _tok in $(meta_get "$STORE/$_id/.qxd/meta" tmpfiles); do
            IFS=: read -r _k _p _m _u _gr <<EOF
$_tok
EOF
            [ "$_k" = d ] || continue
            [ ! -d "$RR$_p" ] || continue
            mkdir -p "$RR$_p"
            chmod "${_m:-0755}" "$RR$_p"
            chown "$(_uid_of "${_u:-root}"):$(_gid_of "${_gr:-root}")" "$RR$_p"
        done
    done <"$GENS/$1/packages"
}

# --- runit services -------------------------------------------------------------------
# Stable service directories /var/lib/qxd/sv/<name> whose files are symlinks
# into /usr/share/qxd/sv/<name>: runsvdir tells services apart by directory
# inode, so switching generations must not replace the directories.
services_sync() {
    local _g _old _mf _s _d _src _f
    _g=$GENS/$1 _old=${2:-}
    _mf=$STATE/services-managed
    touch "$_mf"
    LC_ALL=C sort -u "$_g/services" >"$ROVER_TMP/svc.new"
    mkdir -p "$SVDIR" "$SERVICEDIR"
    while read -r _s; do
        _d=$SVDIR/$_s _src=/usr/share/qxd/sv/$_s
        mkdir -p "$_d"
        for _f in run finish check conf; do
            if [ -e "$_g$_src/$_f" ]; then _ensure_link "$_src/$_f" "$_d/$_f"; else rm -f "$_d/$_f"; fi
        done
        if [ -e "$_g$_src/log/run" ]; then
            mkdir -p "$_d/log"
            _ensure_link "$_src/log/run" "$_d/log/run"
            _ensure_link "/run/runit/supervise.$_s-log" "$_d/log/supervise"
        fi
        _ensure_link "/run/runit/supervise.$_s" "$_d/supervise"
        [ -L "$SERVICEDIR/$_s" ] || [ -e "$SERVICEDIR/$_s" ] || ln -s "../lib/qxd/sv/$_s" "$SERVICEDIR/$_s"
        # Changed run script of a running service: restart only if declared safe.
        if [ -z "$RR" ] && [ -n "$_old" ] && have sv && ! cmp -s "$GENS/$_old$_src/run" "$_g$_src/run"; then
            if grep -qx safe "$_g$_src/restart" 2>/dev/null; then sv restart "$_s" >/dev/null 2>&1 || true
            else info "$(t "service $_s changed; restarts on next boot" "сервис $_s изменился; перезапустится при следующей загрузке")"; fi
        fi
    done <"$ROVER_TMP/svc.new"
    LC_ALL=C sort "$_mf" | comm -23 - "$ROVER_TMP/svc.new" | while read -r _s; do
        if [ -L "$SERVICEDIR/$_s" ] && [ "$(readlink "$SERVICEDIR/$_s")" = "../lib/qxd/sv/$_s" ]; then
            rm -f "$SERVICEDIR/$_s"
        fi
        rm -rf "${SVDIR:?}/$_s"
    done
    cp "$ROVER_TMP/svc.new" "$_mf"
}

# Make generation N the running one (/run/qxd/booted) and apply /etc, users,
# state directories and services. Used live and by qxd-install on /mnt.
runtime_switch() {
    local _prev
    _prev=$(gen_booted)
    root_layout
    mkdir -p "$RUNQXD"
    atomic_symlink "../../qxd/gens/$1" "$RUNQXD/booted"
    etc_sync "$1"
    users_sync "$1"
    tmpfiles_sync "$1"
    services_sync "$1" "$_prev"
    echo "$1" | atomic_write "$STATE/activated"
}

# At every boot (runit stage 1): the generation qxd-boot picked may not be the
# one whose /etc links, users, tmpfiles and services were synced last (after
# switch --boot, a fallback to the last good generation, or a pick in the boot
# menu). /usr already follows /run/qxd/booted; this brings the rest along.
gen_activate_booted() {
    local _b
    _b=$(gen_booted)
    [ -n "$_b" ] && [ -d "$GENS/$_b" ] || die "$(t 'no booted generation' 'нет загруженного поколения')"
    # A restore point restored at this boot, or one that was not (snap.sh).
    snap_after_boot
    if [ "$(cat "$STATE/activated" 2>/dev/null || true)" = "$_b" ]; then return 0; fi
    config_load "$GENS/$_b/config.toml"
    etc_sync "$_b"
    users_sync "$_b"
    tmpfiles_sync "$_b"
    services_sync "$_b" ""
    echo "$_b" | atomic_write "$STATE/activated"
    say "$(t "generation $_b activated" "поколение $_b активировано")"
}

# --- boot menu (Limine) ----------------------------------------------------------------
kernel_install() { # gen kver esp
    local _src
    _src=$GENS/$1/usr/lib/modules/$2/vmlinuz
    [ -f "$_src" ] || { warn "$(t "generation $1: no kernel image $_src" "поколение $1: нет образа ядра $_src")"; return 1; }
    mkdir -p "$3/qxd/$2"
    if ! cmp -s "$_src" "$3/qxd/$2/vmlinuz"; then
        cp "$_src" "$3/qxd/$2/vmlinuz.new" && mv -f "$3/qxd/$2/vmlinuz.new" "$3/qxd/$2/vmlinuz"
    fi
}

# Machine facts for the kernel command line come from the standard files, as
# root= comes from /etc/fstab, so system.toml stays the same on every machine:
#   /etc/crypttab entries with x-initrd.attach -> qxd.luks=NAME:DEVICE
#   the first swap file in /etc/fstab          -> resume=ROOT resume_offset=N
boot_machine_args() {
    local _root _sw _fs _off
    _root=$1
    [ ! -f "$RR/etc/crypttab" ] ||
        awk '$1 !~ /^#/ && NF >= 4 && $4 ~ /(^|,)x-initrd\.attach(,|$)/ { printf " qxd.luks=%s:%s", $1, $2 }' "$RR/etc/crypttab"
    _sw=$(awk '$1 !~ /^#/ && $3 == "swap" && $1 ~ /^\// { print $1; exit }' "$RR/etc/fstab" 2>/dev/null || true)
    [ -n "$_sw" ] && [ -n "$_root" ] || return 0
    _fs=$(awk '$1 !~ /^#/ && $2 == "/" { print $3; exit }' "$RR/etc/fstab")
    # The offset of the file's first block, in pages (4 KiB blocks = pages).
    case $_fs in
    btrfs) _off=$(btrfs inspect-internal map-swapfile -r "$RR$_sw" 2>/dev/null || true) ;;
    *) _off=$(filefrag -v "$RR$_sw" 2>/dev/null | awk '$1 == "0:" { sub(/\.\..*/, "", $4); print $4; exit }' || true) ;;
    esac
    case $_off in
    '' | 0 | *[!0-9]*) # 0: not allocated yet (delayed allocation)
        warn "$(t "hibernation: cannot find where $_sw starts on the disk; resume= left out" \
                  "гибернация: не удалось найти начало $_sw на диске; resume= не добавлен")"
        return 0 ;;
    esac
    printf ' resume=%s resume_offset=%s' "$_root" "$_off"
}

boot_update() {
    local _esp _root _ropt _cmd _sv _extra _cur _n _k _init _next
    [ "$(cfg_get boot.loader limine)" = limine ] || return 0
    _esp=$RR$(cfg_get boot.esp /boot)
    mkdir -p "$_esp"
    _root=$(awk '$1 !~ /^#/ && $2 == "/" { print $1; exit }' "$RR/etc/fstab" 2>/dev/null || true)
    _ropt=$(awk '$1 !~ /^#/ && $2 == "/" { print $4; exit }' "$RR/etc/fstab" 2>/dev/null || true)
    [ -n "$_root" ] || warn "$(t "no / entry in /etc/fstab: boot entries lack root=" "в /etc/fstab нет записи для /: в меню не будет root=")"
    _cmd="${_root:+root=$_root }rw"
    _sv=$(printf '%s' "$_ropt" | tr , '\n' | sed -n 's/^subvol=//p' | head -n 1)
    [ -z "$_sv" ] || _cmd="$_cmd rootflags=subvol=$_sv"
    _cmd=$_cmd$(boot_machine_args "$_root")
    _extra=$(cfg_list system.kernel_cmdline | tr '\n' ' ')
    [ "$(cfg_get boot.auto_rollback true)" = true ] || _extra="$_extra qxd.autorollback=0"
    _cur=$(gen_current)
    # Restore points (snap.sh): a restore asked for with rover snapshot
    # restore comes first, so it is what boots; all of them are offered in
    # the Restore points directory at the end.
    _init=$(snap_init || true) _next=
    [ -z "$_init" ] || _next=$(cat "$STATE/restore-next" 2>/dev/null || true)
    {
        echo "# Generated by rover. Edit /etc/qxd/system.toml, not this file."
        echo "timeout: $(cfg_get boot.timeout 3)"
        echo "interface_branding: Qxd Linux"
        echo
        if [ -n "$_next" ] && snap_entry "$_next" / "$_esp" "$_cmd" "$_extra" "$_init" \
            "Restore snapshot $_next (asked for with rover snapshot restore)"; then
            echo
        fi
        for _n in $_cur $(gen_list | sort -rn); do
            [ "$_n" != "$_cur" ] || [ -z "${_did_cur:-}" ] || continue
            _did_cur=1
            _k=$(meta_get "$GENS/$_n/meta" kernel)
            [ -n "$_k" ] || continue
            kernel_install "$_n" "$_k" "$_esp" || continue
            echo "/Qxd Linux - generation $_n ($(meta_get "$GENS/$_n/meta" date | cut -c1-10), kernel $_k)"
            echo "    protocol: linux"
            echo "    path: boot():/qxd/$_k/vmlinuz"
            [ ! -f "$_esp/qxd/$_k/initramfs.img" ] || echo "    module_path: boot():/qxd/$_k/initramfs.img"
            echo "    cmdline: $_cmd init=/qxd/gens/$_n/usr/lib/qxd/qxd-boot qxd.gen=$_n $_extra" | sed 's/ *$//'
            echo
        done
        [ -z "$_init" ] || snap_menu "$_esp" "$_cmd" "$_extra" "$_init"
    } | atomic_write "$_esp/limine.conf"
    unset _did_cur
}

# Point the system at generation N: on disk (default for next boot), in the
# boot menu, and when live also in the running system.
gen_activate() {
    atomic_symlink "$1" "$GENS/current"
    boot_update
    if [ "$2" = live ]; then runtime_switch "$1"; fi
}

boot_ok() {
    local _b
    _b=$(gen_booted)
    [ -n "$_b" ] || die "$(t 'no booted generation' 'нет загруженного поколения')"
    mkdir -p "$STATE/boot"
    echo "$_b" | atomic_write "$STATE/boot/good"
    rm -f "$STATE/boot/$_b.tries"
}

# --- inspection -------------------------------------------------------------------------
# id = <hash>-<name>-<version>-<rev>; names may contain dashes, versions not.
_ids_to_nv() { awk '{ s = $0; sub(/^[0-9a-f]+-/, "", s); n = split(s, a, "-")
    nm = a[1]; for (i = 2; i <= n - 2; i++) nm = nm "-" a[i]; print nm "\t" a[n - 1] "-" a[n] }' "$1"; }

gen_diff() {
    [ -d "$GENS/$1" ] && [ -d "$GENS/$2" ] || die "$(t "no such generation" "нет такого поколения"): $1 / $2"
    _ids_to_nv "$GENS/$1/packages" >"$ROVER_TMP/a"
    _ids_to_nv "$GENS/$2/packages" >"$ROVER_TMP/b"
    awk -F'\t' 'FILENAME == ARGV[1] { a[$1] = $2; next } { b[$1] = $2 }
        END {
            for (n in b) if (!(n in a)) printf "+ %s %s\n", n, b[n]
            for (n in a) if (!(n in b)) printf "- %s %s\n", n, a[n]
            for (n in b) if ((n in a) && a[n] != b[n]) printf "~ %s %s -> %s\n", n, a[n], b[n]
        }' "$ROVER_TMP/a" "$ROVER_TMP/b" | LC_ALL=C sort -k2
}

gen_show_list() {
    local _c _b _ok _n _f
    _c=$(gen_current) _b=$(gen_booted) _ok=$(gen_good)
    printf '%-5s %-20s %-14s %-6s %s\n' "$(t GEN ПОК)" "$(t DATE ДАТА)" "$(t KERNEL ЯДРО)" "$(t PKGS ПАК)" ""
    for _n in $(gen_list); do
        _f=
        [ "$_n" != "$_c" ] || _f="$_f current"
        [ "$_n" != "$_b" ] || _f="$_f booted"
        [ "$_n" != "$_ok" ] || _f="$_f good"
        printf '%-5s %-20s %-14s %-6s%s\n' "$_n" "$(meta_get "$GENS/$_n/meta" date)" \
            "$(meta_get "$GENS/$_n/meta" kernel)" "$(wc -l <"$GENS/$_n/packages" | tr -d ' ')" "$_f"
    done
}

# Keep the newest $1 generations plus current, booted and last good.
gen_gc() {
    local _c _b _ok _keep _rm _n _esp _kerns _kd _k
    _c=$(gen_current) _b=$(gen_booted) _ok=$(gen_good)
    _keep=$(gen_list | tail -n "$1" | tr '\n' ' ')
    _rm=0
    for _n in $(gen_list); do
        case " $_keep $_c $_b $_ok " in *" $_n "*) continue ;; esac
        rm -rf "${GENS:?}/$_n"; _rm=$((_rm + 1))
    done
    info "$(t "generations: removed $_rm" "поколения: удалено $_rm")"
    store_gc
    rm -f "$CACHE"/pkgs/*.qpkg "$CACHE"/pkgs/*.part 2>/dev/null || true
    if snap_supported; then snap_prune "$(cfg_get storage.snapshots_keep 5)"; fi
    if [ "$(cfg_get boot.loader limine)" = limine ]; then
        _esp=$RR$(cfg_get boot.esp /boot)
        # Kernels of the generations and of the restore points.
        _kerns=$({ for _n in $(gen_list); do meta_get "$GENS/$_n/meta" kernel; done; snap_kernels; } | sort -u)
        for _kd in "$_esp"/qxd/*/; do
            [ -d "$_kd" ] || continue
            _k=$(basename "$_kd")
            printf '%s\n' "$_kerns" | grep -qxF "$_k" || { rm -rf "$_kd"; info "$(t "ESP: removed kernel $_k" "ESP: удалено ядро $_k")"; }
        done
        boot_update
    fi
}
