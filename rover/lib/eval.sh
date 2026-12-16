# rover: evaluate the system config into a "world": what the system must contain.
# shellcheck shell=sh
#
#   world = profile "base" + the desktop profile (with its `inherits` chain)
#         + the profiles of [desktop] sessions: more sessions on the same
#           system, picked at the login screen (Plasma + Hyprland, niri...);
#           the default session and the display manager stay those of the
#           desktop profile
#         + map.toml entries selected by the config (gpu, firmware, microcode,
#           bluetooth, laptop, filesystem, kernel, boot loader, display manager)
#         + [packages].install - [packages].remove
#         + sv:<name> for every enabled service (the package shipping the
#           service directory provides it, so services pull in their packages)
#
# Profiles and map.toml come from the qxd-profiles package of the repository
# snapshot, so they are versioned together with the packages they name.
# Outputs in $ROVER_TMP: world (token TAB reason), services, user-services.

flat_list() { awk -F'\t' -v k="$2[]" '$1 == k { print $3 }' "$1"; }
flat_get() { awk -F'\t' -v k="$2" '$1 == k && $2 != "arr" { print $3; exit }' "$1"; }
flat_has_table() { awk -F'\t' -v k="$2" '$1 == k && $2 == "table" { f = 1 } END { exit !f }' "$1"; }

# Flatten a TOML file of the profiles directory into $_PF (once).
profile_flat() {
    _PF=$ROVER_TMP/profile.$1.flat
    [ ! -f "$_PF" ] || return 0
    [ -f "$PROFILES_DIR/$1.toml" ] || return 1
    awk -v FNAME="$PROFILES_DIR/$1.toml" -f "$ROVER_LIB/toml.awk" "$PROFILES_DIR/$1.toml" >"$_PF.tmp" ||
        die "$(t "cannot parse $PROFILES_DIR/$1.toml" "ошибка разбора $PROFILES_DIR/$1.toml")"
    mv "$_PF.tmp" "$_PF"
}

# Apply profile $1 and, first, everything it inherits.
profile_apply() {
    local _parent _pf _v
    case " $EVAL_SEEN " in *" $1 "*) return 0 ;; esac
    EVAL_SEEN="$EVAL_SEEN $1"
    profile_flat "$1" ||
        die "$(t "unknown profile \"$1\" (no $PROFILES_DIR/$1.toml)" \
                 "неизвестный профиль \"$1\" (нет $PROFILES_DIR/$1.toml)")"
    for _parent in $(flat_list "$_PF" profile.inherits); do
        profile_apply "$_parent"
    done
    _pf=$ROVER_TMP/profile.$1.flat
    flat_list "$_pf" profile.packages | sed "s/\$/	profile:$1/" >>"$ROVER_TMP/world"
    flat_list "$_pf" profile.services >>"$ROVER_TMP/services"
    flat_list "$_pf" profile.user_services >>"$ROVER_TMP/user-services"
    profile_vars "$1"
}

# The display manager and the session that profile $1 sets itself. The
# session file (in wayland-sessions/ or xsessions/) is what a display manager
# starts by name; by default the profile's name.
profile_vars() {
    local _pf _v
    _pf=$ROVER_TMP/profile.$1.flat
    _v=$(flat_get "$_pf" profile.display_manager)
    [ -z "$_v" ] || EVAL_DM=$_v
    _v=$(flat_get "$_pf" profile.session)
    [ -z "$_v" ] || EVAL_SESSION=$_v EVAL_SESSION_NAME=$1
    _v=$(flat_get "$_pf" profile.session_file)
    [ -n "$_v" ] || [ -z "$(flat_get "$_pf" profile.session)" ] || _v=$1.desktop
    [ -z "$_v" ] || EVAL_SESSION_FILE=$_v
}

# Apply one table of map.toml, e.g. "gpu.intel". Unknown values are errors.
map_apply() {
    local _mf _known
    profile_flat map || die "$(t "no map.toml in $PROFILES_DIR" "нет map.toml в $PROFILES_DIR")"
    _mf=$_PF
    if ! flat_has_table "$_mf" "$1"; then
        _known=$(awk -F'\t' -v p="${1%.*}." '$2 == "table" && index($1, p) == 1 {
            s = substr($1, length(p) + 1); if (s !~ /\./) printf " %s", s }' "$_mf")
        die "$(t "unknown value: $1 (known:$_known)" "неизвестное значение: $1 (известны:$_known)")"
    fi
    flat_list "$_mf" "$1.packages" | sed "s/\$/	$2/" >>"$ROVER_TMP/world"
    flat_list "$_mf" "$1.services" >>"$ROVER_TMP/services"
}

eval_world() {
    local _p _v
    : >"$ROVER_TMP/world"; : >"$ROVER_TMP/services"; : >"$ROVER_TMP/user-services"
    EVAL_SEEN= EVAL_DM=none EVAL_SESSION= EVAL_SESSION_NAME= EVAL_SESSION_FILE=
    profile_apply base
    _p=$(cfg_get desktop.profile none)
    # More sessions first: what the desktop profile sets (default session,
    # display manager) is applied last and wins.
    for _v in $(cfg_list desktop.sessions); do
        [ "$_p" != none ] ||
            die "$(t "desktop.sessions needs desktop.profile (the default session)" \
                     "для desktop.sessions нужен desktop.profile (сеанс по умолчанию)")"
        [ "$_v" != "$_p" ] || continue
        profile_apply "$_v"
    done
    [ "$_p" = none ] || { profile_apply "$_p"; profile_vars "$_p"; }

    for _v in $(cfg_list hardware.gpu); do map_apply "gpu.$_v" "hardware:gpu"; done
    for _v in $(cfg_list hardware.firmware); do map_apply "firmware.$_v" "hardware:firmware"; done
    _v=$(cfg_get hardware.microcode none); [ "$_v" = none ] || map_apply "microcode.$_v" "hardware:microcode"
    [ "$(cfg_get hardware.bluetooth false)" = false ] || map_apply bluetooth "hardware:bluetooth"
    [ "$(cfg_get hardware.laptop false)" = false ] || map_apply laptop "hardware:laptop"
    map_apply "storage.$(cfg_get storage.filesystem ext4)" "storage"
    _v=$(cfg_get system.kernel linux); [ "$_v" = none ] || map_apply "kernel.$_v" "kernel"
    _v=$(cfg_get boot.loader limine); [ "$_v" = none ] || map_apply "loader.$_v" "boot"
    _v=$(cfg_get desktop.display_manager "$EVAL_DM"); [ "$_v" = none ] || map_apply "display_manager.$_v" "desktop"

    printf 'qxd-profiles\trover\n' >>"$ROVER_TMP/world"
    cfg_list packages.install | sed 's/$/	config/' >>"$ROVER_TMP/world"
    cfg_list services.enable >>"$ROVER_TMP/services"

    # Disabled services and removed packages leave the world (dependencies
    # may still pull a removed package in; switch reports that).
    cfg_list services.disable >"$ROVER_TMP/services.off"
    cfg_list packages.remove >"$ROVER_TMP/packages.off"
    awk 'FILENAME == ARGV[1] { off[$0] = 1; next } !($0 in off) && !seen[$0]++' \
        "$ROVER_TMP/services.off" "$ROVER_TMP/services" >"$ROVER_TMP/services.new"
    mv "$ROVER_TMP/services.new" "$ROVER_TMP/services"
    awk '!seen[$0]++' "$ROVER_TMP/user-services" >"$ROVER_TMP/user-services.new"
    mv "$ROVER_TMP/user-services.new" "$ROVER_TMP/user-services"
    sed 's/^\(.*\)$/sv:\1	service:\1/' "$ROVER_TMP/services" >>"$ROVER_TMP/world"
    awk -F'\t' 'FILENAME == ARGV[1] { off[$0] = 1; next } !($1 in off) && !seen[$1]++' \
        "$ROVER_TMP/packages.off" "$ROVER_TMP/world" >"$ROVER_TMP/world.new"
    mv "$ROVER_TMP/world.new" "$ROVER_TMP/world"
    EVAL_SESSION=${EVAL_SESSION:-} EVAL_SESSION_NAME=${EVAL_SESSION_NAME:-}
}
