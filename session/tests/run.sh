#!/bin/sh
# session/tests/run.sh: qxd-session, run with programs that only write down
# how they were started (the window managers, xinit, the bar, the lockers,
# the polkit agents...). Checked: the environment of a session, Qxd's
# settings of the window managers with the keyboard of system.toml, starting
# from a console, the session bus, the programs of --autostart and of XDG
# autostart, the lock, --export, --list, --wallpaper. The settings come from
# theme/files (package qxd-theme), the profiles from profiles/.
#
# Where sway, waybar, mako, swaybg and swayidle are on this machine, a real
# sway then runs headless with all of it, on a system bus of its own like
# the one of Qxd's dbus service (programs that are missing are reported as
# skipped, not passed).
# shellcheck disable=SC2088 # "~/" in the names of the checks is for people
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(cd "$HERE/../.." && pwd)
QS=$TOP/session/qxd-session
SHARE=$TOP/theme/files/usr/share/qxd/session
T=$(mktemp -d "${TMPDIR:-/tmp}/qxd-session-test.XXXXXX")
LIVE_PID=
SYSBUS_PID=
cleanup() {
    [ -z "$LIVE_PID" ] || kill "$LIVE_PID" 2>/dev/null
    [ -z "$SYSBUS_PID" ] || kill "$SYSBUS_PID" 2>/dev/null
    rm -rf "$T"
}
trap cleanup EXIT
pass=0 fail=0 skip=0
ok() { pass=$((pass + 1)); printf '  ok    %s\n' "$1"; }
bad() {
    fail=$((fail + 1)); printf '  FAIL  %s\n' "$1"
    [ ! -s "$T/out" ] || sed 's/^/        /' "$T/out" | head -n 15
    [ ! -s "$T/qs.out" ] || { echo "        qxd-session said:"; sed 's/^/        /' "$T/qs.out" | head -n 10; }
}
skipped() { skip=$((skip + 1)); printf '  skip  %s (%s)\n' "$1" "$2"; }
check() { _d=$1; shift; if "$@" >"$T/out" 2>&1; then ok "$_d"; else bad "$_d"; fi; }
section() { printf '\n== %s\n' "$*"; }
UID_=$(id -u)

# --- the programs of the tests -----------------------------------------------
# A stub writes "NAME [arg] [arg]..." to $STUB_DIR/calls/NAME.PID and its
# environment to $STUB_DIR/env/NAME.PID, says "NAME: started" on stderr (the
# log of the session gets it) and exits; pgrep exits with $STUB_PGREP.
mkdir -p "$T/bin" "$T/sys" "$T/lib/hyprpolkitagent" "$T/etc" "$T/run" "$T/wall" "$T/xdg/autostart"
chmod 700 "$T/run"
cat >"$T/stub.sh" <<'EOF'
#!/bin/sh
n=${0##*/}
env >"$STUB_DIR/env/$n.$$"
{ printf '%s' "$n"; for a; do printf ' [%s]' "$a"; done; printf '\n'; } >"$STUB_DIR/calls/$n.$$.tmp"
mv "$STUB_DIR/calls/$n.$$.tmp" "$STUB_DIR/calls/$n.$$"
echo "$n: started" >&2
case $n in pgrep) exit "${STUB_PGREP:-1}" ;; esac
exit 0
EOF
chmod 755 "$T/stub.sh"
install_stub() { for _p; do cp "$T/stub.sh" "$T/bin/$_p"; done; }
remove_stub() { for _p; do rm -f "$T/bin/$_p"; done; }
install_stub sway Hyprland niri i3 startplasma-wayland xinit dbus-run-session \
    dbus-update-activation-environment waybar mako swaybg swayidle hypridle feh picom dunst \
    xset xss-lock swaylock hyprlock i3lock loginctl pgrep pkill gnome-keyring-daemon \
    auto-a auto-b auto-c auto-d auto-e auto-f auto-g auto-h auto-i auto-j auto-j-sys auto-k \
    auto-l auto-m auto-q
cp "$T/stub.sh" "$T/lib/polkit-gnome-authentication-agent-1"
cp "$T/stub.sh" "$T/lib/hyprpolkitagent/hyprpolkitagent"
# Only these programs of the system: what is "installed" is up to the tests.
for _p in sh awk sed grep mkdir dirname mv date id env; do
    ln -s "$(command -v "$_p")" "$T/sys/$_p"
done
printf 'pretend jpeg\n' >"$T/wall/default.jpg"
printf 'pretend jpeg\n' >"$T/wall/mine.jpg"

reset() { rm -rf "$T/rec"; mkdir -p "$T/rec/calls" "$T/rec/env"; : >"$T/qs.out"; }
# The calls of program $1, one per line.
call() { cat "$T/rec/calls/$1".* 2>/dev/null; }
ncalls() {
    _c=0
    for _f in "$T/rec/calls"/*; do
        case $_f in *.tmp | */\*) ;; *) _c=$((_c + 1)) ;; esac
    done
    echo "$_c"
}
# Environment of (the only call of) program $1: has VAR=VALUE / has no VAR.
has_env() { grep -qxF -- "$2" "$T/rec/env/$1".*; }
no_env() { ! grep -q "^$2=" "$T/rec/env/$1".*; }
# What --autostart starts runs in the background: wait until $1 calls are
# written down (10 s at most), then a moment more for any that should not be.
settle() {
    _i=0
    while [ "$(ncalls)" -lt "$1" ] && [ "$_i" -lt 200 ]; do sleep 0.05; _i=$((_i + 1)); done
    sleep 0.3
}
calls_are() { test "$(ncalls)" -eq "$1"; }

# qs [VAR=VALUE]... [--] [ARGUMENT]...: qxd-session in the environment of the
# tests, with VAR=VALUE added; its output in $T/qs.out, its status in $rc.
qs() {
    _seen=0
    for _a; do
        shift
        if [ "$_seen" = 0 ]; then
            case $_a in
                --) _seen=1; set -- "$@" "$QS"; continue ;;
                [A-Za-z_]*=*) set -- "$@" "$_a"; continue ;;
                *) _seen=1; set -- "$@" "$QS" ;;
            esac
        fi
        set -- "$@" "$_a"
    done
    [ "$_seen" = 1 ] || set -- "$@" "$QS"
    env -i HOME="$T/home" PATH="$T/bin:$T/sys" XDG_RUNTIME_DIR="$T/run" \
        QXD_PROFILES="$TOP/profiles" QXD_SESSION_SHARE="$SHARE" QXD_ETC="$T/etc" \
        QXD_WALLPAPER_DEFAULT="$T/wall/default.jpg" QXD_LIBDIR="$T/lib" \
        STUB_DIR="$T/rec" DBUS_SESSION_BUS_ADDRESS="unix:path=$T/run/test-bus" \
        "$@" >"$T/qs.out" 2>&1
    rc=$?
}
said() { grep -qF -- "$1" "$T/qs.out"; }
# Qxd's settings of $1 ($2 = file) with layouts $3 and options $4, the way
# qxd-session writes them: the line of the options goes when there are none.
expect_render() {
    if [ -n "$4" ]; then
        sed -e "s/@XKB_LAYOUT@/$3/g" -e "s/@XKB_OPTIONS@/$4/g" "$SHARE/$1/$2"
    else
        grep -v '@XKB_OPTIONS@' "$SHARE/$1/$2" | sed "s/@XKB_LAYOUT@/$3/g"
    fi
}
same_render() { expect_render "$1" "$2" "$3" "$4" | cmp - "$5"; }

KB='XKB_DEFAULT_MODEL=pc105
XKB_DEFAULT_LAYOUT=us,ru
XKB_DEFAULT_OPTIONS=grp:alt_shift_toggle'
printf '%s\n' "$KB" >"$T/etc/keyboard"
R=$T/run/qxd-session

section "starting sway: environment, Qxd's settings, keyboard of system.toml"
reset
qs sway
check "qxd-session sway runs sway" test "$rc" -eq 0
check "with Qxd's settings, written for this session" \
    test "$(call sway)" = "sway [--config] [$R/sway/config]"
check "the settings carry the layouts and options of system.toml" \
    same_render sway config us,ru grp:alt_shift_toggle "$R/sway/config"
check "no placeholder left in them" sh -c "! grep -q '@XKB' '$R/sway/config'"
for _kv in XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=sway XDG_SESSION_DESKTOP=sway \
    DESKTOP_SESSION=sway XDG_CONFIG_DIRS=/etc/xdg XDG_DATA_DIRS=/usr/local/share:/usr/share \
    XKB_DEFAULT_LAYOUT=us,ru XKB_DEFAULT_OPTIONS=grp:alt_shift_toggle 'QT_QPA_PLATFORM=wayland;xcb' \
    ELECTRON_OZONE_PLATFORM_HINT=auto MOZ_ENABLE_WAYLAND=1 QT_QPA_PLATFORMTHEME=gtk3 \
    _JAVA_AWT_WM_NONREPARENTING=1 XCURSOR_THEME=Adwaita XCURSOR_SIZE=24 \
    "DBUS_SESSION_BUS_ADDRESS=unix:path=$T/run/test-bus" \
    "QXD_SESSION_LOG=$T/home/.local/state/qxd/session.log"; do
    check "sway gets $_kv" has_env sway "$_kv"
done
check "it says what it starts" said "qxd-session: starting sway: sway --config $R/sway/config"
check "the session logs to ~/.local/state/qxd/session.log" \
    grep -qE "^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} qxd-session: sway --config $R/sway/config\$" \
    "$T/home/.local/state/qxd/session.log"
check "what sway says goes to the log too" grep -qx 'sway: started' "$T/home/.local/state/qxd/session.log"
cp "$T/home/.local/state/qxd/session.log" "$T/log1"
reset
qs XKB_DEFAULT_OPTIONS=caps:none sway
check "the log of the session before is kept as session.log.old" \
    cmp "$T/log1" "$T/home/.local/state/qxd/session.log.old"
check "the options are those of system.toml, not of the caller" \
    has_env sway XKB_DEFAULT_OPTIONS=grp:alt_shift_toggle
if command -v sway >/dev/null 2>&1; then
    check "sway itself reads the settings qxd-session wrote (sway -C)" \
        env WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
        XDG_RUNTIME_DIR="$T/run" sway -C -c "$R/sway/config"
else
    skipped "sway reads the settings qxd-session wrote" "no sway here"
fi

reset
qs QT_QPA_PLATFORM=xcb XCURSOR_THEME=Bibata XCURSOR_SIZE=32 QT_QPA_PLATFORMTHEME=qt6ct \
    XDG_CONFIG_DIRS=/a:/b XDG_DATA_DIRS=/c:/d sway
for _kv in QT_QPA_PLATFORM=xcb XCURSOR_THEME=Bibata XCURSOR_SIZE=32 QT_QPA_PLATFORMTHEME=qt6ct \
    XDG_CONFIG_DIRS=/a:/b XDG_DATA_DIRS=/c:/d; do
    check "a value the caller set stays: $_kv" has_env sway "$_kv"
done
mkdir -p "$T/lib/qt6/plugins/platformthemes"
: >"$T/lib/qt6/plugins/platformthemes/KDEPlasmaPlatformTheme6.so"
reset
qs sway
check "Qt follows KDE's settings when KDE's platform theme is installed" \
    has_env sway QT_QPA_PLATFORMTHEME=kde
rm -r "$T/lib/qt6"

section "keyboard"
printf 'XKB_DEFAULT_LAYOUT=de\n' >"$T/etc/keyboard"
reset
qs XKB_DEFAULT_OPTIONS=caps:none sway
check "one layout without options: the line of the options goes" \
    same_render sway config de '' "$R/sway/config"
check "and XKB_DEFAULT_OPTIONS of the caller is unset" no_env sway XKB_DEFAULT_OPTIONS
check "XKB_DEFAULT_LAYOUT=de" has_env sway XKB_DEFAULT_LAYOUT=de
printf 'XKB_DEFAULT_LAYOUT=us;reboot\nXKB_DEFAULT_OPTIONS=grp:alt_shift_toggle rm\n' >"$T/etc/keyboard"
reset
qs sway
check "a layout that is not a name of layouts is not used (us instead)" \
    same_render sway config us '' "$R/sway/config"
check "nor are such options" no_env sway XKB_DEFAULT_OPTIONS
rm "$T/etc/keyboard"
reset
qs sway
check "no /etc/qxd/keyboard: us" has_env sway XKB_DEFAULT_LAYOUT=us
printf '%s\n' "$KB" >"$T/etc/keyboard"

section "other window managers and desktops"
reset
qs hyprland
check "Hyprland with Qxd's settings" \
    test "$(call Hyprland)" = "Hyprland [--config] [$R/hyprland/hyprland.conf]"
check "  keyboard in them" same_render hyprland hyprland.conf us,ru grp:alt_shift_toggle "$R/hyprland/hyprland.conf"
check "  XDG_CURRENT_DESKTOP=Hyprland" has_env Hyprland XDG_CURRENT_DESKTOP=Hyprland
reset
qs niri
check "niri --session with Qxd's settings" \
    test "$(call niri)" = "niri [--session] [--config] [$R/niri/config.kdl]"
check "  keyboard in them" same_render niri config.kdl us,ru grp:alt_shift_toggle "$R/niri/config.kdl"
reset
qs DISPLAY=:1 i3
check "i3 in a running X server: -c and Qxd's settings" \
    test "$(call i3)" = "i3 [-c] [$R/i3/config]"
check "  the settings as they are (X keeps the keyboard)" cmp "$SHARE/i3/config" "$R/i3/config"
check "  XDG_SESSION_TYPE=x11" has_env i3 XDG_SESSION_TYPE=x11
check "  nothing of Wayland" sh -c "! grep -Eq '^(QT_QPA_PLATFORM|MOZ_ENABLE_WAYLAND|ELECTRON_OZONE_PLATFORM_HINT)=' $T/rec/env/i3.*"
if command -v i3 >/dev/null 2>&1; then
    check "i3 itself reads the settings qxd-session wrote (i3 -C)" i3 -C -c "$R/i3/config"
else
    skipped "i3 reads the settings qxd-session wrote" "no i3 here"
fi
reset
qs DISPLAY= XDG_VTNR=3 i3
_n=0
while [ -e "/tmp/.X$_n-lock" ]; do _n=$((_n + 1)); done
check "i3 from a console: an X server of its own on this terminal (xinit)" \
    test "$(call xinit)" = "xinit [$T/bin/i3] [-c] [$R/i3/config] [--] [/usr/bin/X] [:$_n] [vt3] [-keeptty] [-nolisten] [tcp]"
remove_stub xinit
reset
qs DISPLAY= i3
check "  without xinit: refused, and it says why" sh -c "[ $rc -eq 1 ] && grep -q 'xinit is needed to start i3' '$T/qs.out'"
install_stub xinit
reset
qs plasma
check "Plasma: startplasma-wayland, its own settings" test "$(call startplasma-wayland)" = "startplasma-wayland"
check "  XDG_CURRENT_DESKTOP=KDE" has_env startplasma-wayland XDG_CURRENT_DESKTOP=KDE
check "  the desktop themes itself (no QT_QPA_PLATFORMTHEME, cursor or Java fix)" \
    sh -c "! grep -Eq '^(QT_QPA_PLATFORMTHEME|XCURSOR_THEME|_JAVA_AWT_WM_NONREPARENTING)=' $T/rec/env/startplasma-wayland.*"

section "the user's own settings win"
mkdir -p "$T/home/.config/sway"
: >"$T/home/.config/sway/config"
reset
qs sway
check "~/.config/sway/config: sway reads its own" test "$(call sway)" = "sway"
rm -r "$T/home/.config/sway"
mkdir -p "$T/xch/sway"
: >"$T/xch/sway/config"
reset
qs XDG_CONFIG_HOME="$T/xch" sway
check "\$XDG_CONFIG_HOME/sway/config as well" test "$(call sway)" = "sway"
mkdir -p "$T/home/.sway"
: >"$T/home/.sway/config"
reset
qs sway
check "~/.sway/config as well" test "$(call sway)" = "sway"
rm -r "$T/home/.sway"
mkdir -p "$T/home/.config/hypr"
: >"$T/home/.config/hypr/hyprland.conf"
reset
qs hyprland
check "~/.config/hypr/hyprland.conf: Hyprland reads its own" test "$(call Hyprland)" = "Hyprland"
rm -r "$T/home/.config/hypr"

section "refusals and the default session"
reset
qs nosuch
check "an unknown session: refused" sh -c "[ $rc -eq 1 ] && grep -q 'no session \"nosuch\" (qxd-session --list shows them)' '$T/qs.out'"
reset
qs LANG=ru_RU.UTF-8 nosuch
check "  in Russian when LANG is Russian" grep -q 'нет сеанса "nosuch"' "$T/qs.out"
remove_stub niri
reset
qs niri
check "a session whose program is not installed: refused" \
    sh -c "[ $rc -eq 1 ] && grep -q 'niri is not installed (the packages of profile niri)' '$T/qs.out'"
install_stub niri
reset
qs XDG_RUNTIME_DIR= sway
check "no XDG_RUNTIME_DIR: refused" sh -c "[ $rc -eq 1 ] && grep -q 'XDG_RUNTIME_DIR is not set' '$T/qs.out'"
reset
qs XDG_RUNTIME_DIR="$T/nowhere" sway
check "an XDG_RUNTIME_DIR that is not there: refused" sh -c "[ $rc -eq 1 ] && [ -z \"\$(ls '$T/rec/calls')\" ]"
printf 'sway\n' >"$T/etc/session"
reset
qs
check "no name: the session of /etc/qxd/session" test "$(call sway)" = "sway [--config] [$R/sway/config]"
rm "$T/etc/session"
reset
qs
check "  none there: refused" sh -c "[ $rc -eq 1 ] && grep -q 'no default session' '$T/qs.out'"
reset
qs --frobnicate
check "an unknown option: refused" sh -c "[ $rc -eq 1 ] && grep -q 'unknown option --frobnicate' '$T/qs.out'"
qs --help
check "--help is the comment at the top" sh -c "[ $rc -eq 0 ] && head -n 1 '$T/qs.out' | grep -qx 'qxd-session: starts a graphical session of Qxd Linux and serves it.' &&
    grep -q -- '--autostart' '$T/qs.out' && ! grep -Eq '^#|set -u' '$T/qs.out'"

section "session bus"
mkdir -p "$T/run2"
chmod 700 "$T/run2"
python3 -I -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$T/run2/bus"
reset
qs XDG_RUNTIME_DIR="$T/run2" DBUS_SESSION_BUS_ADDRESS= sway
check "the bus of turnstile at \$XDG_RUNTIME_DIR/bus is the session's" \
    has_env sway "DBUS_SESSION_BUS_ADDRESS=unix:path=$T/run2/bus"
rm "$T/run2/bus"
reset
qs XDG_RUNTIME_DIR="$T/run2" DBUS_SESSION_BUS_ADDRESS= sway
check "no bus there: the session runs in dbus-run-session" \
    test "$(call dbus-run-session)" = "dbus-run-session [--] [$QS] [sway]"
check "  once (QXD_SESSION_BUS=1 for the second start)" has_env dbus-run-session QXD_SESSION_BUS=1
check "  and it says so" said "no session bus of turnstile"
reset
qs XDG_RUNTIME_DIR="$T/run2" DBUS_SESSION_BUS_ADDRESS= QXD_SESSION_BUS=1 sway
check "  the second start runs the session (no loop)" test "$(call sway)" = "sway [--config] [$T/run2/qxd-session/sway/config]"

section "Flatpak"
install_stub flatpak
reset
qs sway
check "with flatpak, its programs are in XDG_DATA_DIRS" \
    has_env sway "XDG_DATA_DIRS=$T/home/.local/share/flatpak/exports/share:/var/lib/flatpak/exports/share:/usr/local/share:/usr/share"
reset
qs XDG_DATA_DIRS="/x:$T/home/.local/share/flatpak/exports/share:/usr/share" sway
check "  once" has_env sway "XDG_DATA_DIRS=/x:$T/home/.local/share/flatpak/exports/share:/usr/share"
remove_stub flatpak

section "--list"
printf 'sway\n' >"$T/etc/session"
qs --list
check "the sessions whose programs are installed, the default marked" \
    test "$(cut -c1-12 "$T/qs.out" | sed 's/ *$//')" = "$(printf '  hyprland\n  i3\n  niri\n  plasma\n* sway')"
check "  with X11 or Wayland and the title" \
    sh -c "grep -Eq '^  i3 +x11 +i3\$' '$T/qs.out' && grep -Eq '^\\* sway +wayland +Sway\$' '$T/qs.out'"

section "--export"
reset
qs HOME="$T/hx" --export sway
check "--export sway: Qxd's settings become ~/.config/sway/config" \
    sh -c "[ $rc -eq 0 ] && grep -q 'are now yours: $T/hx/.config/sway/config' '$T/qs.out'"
check "  with the keyboard of system.toml" same_render sway config us,ru grp:alt_shift_toggle "$T/hx/.config/sway/config"
printf '# mine\n' >>"$T/hx/.config/sway/config"
cp "$T/hx/.config/sway/config" "$T/mine"
qs HOME="$T/hx" --export sway
check "  a second time: refused, the file is kept" \
    sh -c "[ $rc -eq 1 ] && grep -q 'config exists: nothing was changed' '$T/qs.out' && cmp '$T/mine' '$T/hx/.config/sway/config'"
reset
qs HOME="$T/hx" sway
check "  and sway now reads that one" test "$(call sway)" = "sway"
qs HOME="$T/hx" --export hyprland
check "--export hyprland: ~/.config/hypr/hyprland.conf" \
    same_render hyprland hyprland.conf us,ru grp:alt_shift_toggle "$T/hx/.config/hypr/hyprland.conf"
qs HOME="$T/hx" --export niri
check "--export niri: ~/.config/niri/config.kdl" \
    same_render niri config.kdl us,ru grp:alt_shift_toggle "$T/hx/.config/niri/config.kdl"
qs HOME="$T/hx" --export i3
check "--export i3: ~/.config/i3/config" cmp "$SHARE/i3/config" "$T/hx/.config/i3/config"
qs HOME="$T/hx" --export plasma
check "--export plasma: refused (Plasma has settings of its own)" \
    sh -c "[ $rc -eq 1 ] && grep -q 'own settings for hyprland, niri, sway and i3 only' '$T/qs.out'"
qs HOME="$T/hy" QXD_SESSION_SHARE="$T/nothing" --export sway
check "without qxd-theme: refused, nothing written" \
    sh -c "[ $rc -eq 1 ] && grep -q 'no settings of sway in' '$T/qs.out' && [ ! -e '$T/hy/.config/sway/config' ]"
qs --export
check "--export without a name: usage" sh -c "[ $rc -eq 1 ] && grep -q 'usage: qxd-session --export NAME' '$T/qs.out'"

section "--autostart in sway, XDG autostart"
A=$T/xdg/autostart U=$T/home/.config/autostart
mkdir -p "$U"
desk() { printf '[Desktop Entry]\nType=Application\nName=%s\n' "${1##*/}" >"$1"; }
entry() { _f=$1; shift; desk "$_f"; printf '%s\n' "$@" >>"$_f"; }
entry "$A/a.desktop" 'Exec=auto-a --flag %U'
entry "$A/b.desktop" 'OnlyShowIn=GNOME;KDE;' 'Exec=auto-b'
entry "$A/c.desktop" 'OnlyShowIn=sway' 'Exec=auto-c'
entry "$A/d.desktop" 'NotShowIn=sway;' 'Exec=auto-d'
entry "$A/e.desktop" 'Hidden=true' 'Exec=auto-e'
entry "$A/f.desktop" 'X-GNOME-Autostart-enabled=false' 'Exec=auto-f'
entry "$A/g.desktop" 'TryExec=not-installed' 'Exec=auto-g'
entry "$A/h.desktop" 'TryExec=auto-h' 'Exec=auto-h "100%%" %f'
entry "$A/i.desktop" 'Exec=auto-i'
entry "$U/i.desktop" 'Hidden=true' 'Exec=auto-i'
entry "$A/j.desktop" 'Exec=auto-j-sys'
entry "$U/j.desktop" 'Exec=auto-j'
printf '[Desktop Entry]\nType=Link\nName=k\nURL=https://example.org\nExec=auto-k\n' >"$A/k.desktop"
entry "$A/l.desktop" 'Exec=auto-l --main' 'Actions=new;'
printf '\n[Desktop Action new]\nName=New\nExec=auto-l --new\n' >>"$A/l.desktop"
entry "$U/m.desktop" 'Exec=auto-m'
entry "$A/n.txt" 'Exec=auto-b'
entry "$A/o.desktop" 'Comment=no Exec'
entry "$A/q.desktop" 'Exec=auto-q "two words"'
SWAY_ENV="XDG_SESSION_DESKTOP=sway XDG_SESSION_TYPE=wayland XDG_CURRENT_DESKTOP=sway WAYLAND_DISPLAY=wayland-1 SWAYSOCK=$T/run/sway.sock XCURSOR_THEME=Adwaita XCURSOR_SIZE=24 QT_QPA_PLATFORMTHEME=gtk3 XKB_DEFAULT_LAYOUT=us,ru XDG_CONFIG_DIRS=$T/xdg QXD_SESSION_LOG=$T/auto.log"
reset
# shellcheck disable=SC2086 # words of VAR=VALUE
qs $SWAY_ENV --autostart
settle 14
check "--autostart returns at once" test "$rc" -eq 0
check "programs started by D-Bus get the session's variables" \
    test "$(call dbus-update-activation-environment)" = "dbus-update-activation-environment [WAYLAND_DISPLAY] [XDG_CURRENT_DESKTOP] [XDG_SESSION_TYPE] [XDG_SESSION_DESKTOP] [SWAYSOCK] [XCURSOR_THEME] [XCURSOR_SIZE] [QT_QPA_PLATFORMTHEME] [XKB_DEFAULT_LAYOUT]"
check "wallpaper: swaybg with Qxd's" test "$(call swaybg)" = "swaybg [-m] [fill] [-i] [$T/wall/default.jpg]"
check "bar: waybar with Qxd's settings for sway" \
    test "$(call waybar)" = "waybar [-c] [$SHARE/waybar/sway.jsonc] [-s] [$SHARE/waybar/style.css]"
check "notifications: mako with Qxd's settings" test "$(call mako)" = "mako [--config] [$SHARE/mako/config]"
check "idle: lock after 5 minutes, screens off after 5.5, lock before sleep" \
    test "$(call swayidle)" = "swayidle [-w] [timeout] [300] [$QS --lock] [timeout] [330] [swaymsg \"output * power off\"] [resume] [swaymsg \"output * power on\"] [before-sleep] [$QS --lock] [lock] [$QS --lock]"
check "polkit agent of the profile (polkit-gnome)" \
    test "$(call polkit-gnome-authentication-agent-1)" = "polkit-gnome-authentication-agent-1"
check "keyring: gnome-keyring-daemon for secrets" \
    test "$(call gnome-keyring-daemon)" = "gnome-keyring-daemon [--start] [--components=secrets]"
check "XDG autostart: an entry, field codes removed" test "$(call auto-a)" = "auto-a [--flag]"
check "  OnlyShowIn=sway (written without the last ;)" test "$(call auto-c)" = "auto-c"
check "  TryExec of an installed program; %% is %" test "$(call auto-h)" = "auto-h [100%]"
check "  the user's entry instead of the system's of the same name" test "$(call auto-j)" = "auto-j"
check "  Exec of [Desktop Entry], not of an action" test "$(call auto-l)" = "auto-l [--main]"
check "  an entry of the user only" test "$(call auto-m)" = "auto-m"
check "  quoted words stay one" test "$(call auto-q)" = "auto-q [two words]"
for _p in auto-b auto-d auto-e auto-f auto-g auto-i auto-j-sys auto-k hypridle feh picom dunst xss-lock xset; do
    check "  not started: $_p" test -z "$(call "$_p")"
done
check "nothing else started" calls_are 14
check "their output goes to the log of the session" grep -qx 'waybar: started' "$T/auto.log"

reset
mkdir -p "$T/h2/.config/waybar" "$T/h2/.config/mako" "$T/h2/.config/hypr" "$T/h2/.config/qxd"
: >"$T/h2/.config/waybar/config.jsonc"
: >"$T/h2/.config/mako/config"
: >"$T/h2/.config/hypr/hypridle.conf"
printf '%s\n' "$T/wall/mine.jpg" >"$T/h2/.config/qxd/wallpaper"
qs HOME="$T/h2" XDG_CONFIG_DIRS="$T/none" XDG_SESSION_DESKTOP=hyprland XDG_SESSION_TYPE=wayland \
    XDG_CURRENT_DESKTOP=Hyprland HYPRLAND_INSTANCE_SIGNATURE=abc --autostart
settle 7
check "Hyprland, the user's own bar, notifications and idle settings: no -c, no --config" \
    test "$(call waybar)$(call mako)$(call hypridle)" = "waybarmakohypridle"
check "  the user's wallpaper" test "$(call swaybg)" = "swaybg [-m] [fill] [-i] [$T/wall/mine.jpg]"
check "  polkit agent of the profile (hyprpolkitagent)" test "$(call hyprpolkitagent)" = "hyprpolkitagent"
check "  no swayidle under Hyprland" test -z "$(call swayidle)"
check "  HYPRLAND_INSTANCE_SIGNATURE goes to D-Bus" \
    sh -c "cat $T/rec/calls/dbus-update-activation-environment.* | grep -qF '[HYPRLAND_INSTANCE_SIGNATURE]'"
reset
rm "$T/h2/.config/hypr/hypridle.conf" "$T/h2/.config/waybar/config.jsonc"
printf '%s\n' "$T/wall/gone.jpg" >"$T/h2/.config/qxd/wallpaper"
qs HOME="$T/h2" XDG_CONFIG_DIRS="$T/none" XDG_SESSION_DESKTOP=hyprland XDG_SESSION_TYPE=wayland \
    XDG_CURRENT_DESKTOP=Hyprland --autostart
settle 7
check "Hyprland with Qxd's idle settings" test "$(call hypridle)" = "hypridle [-c] [$SHARE/hyprland/hypridle.conf]"
check "  and Qxd's bar for Hyprland" \
    test "$(call waybar)" = "waybar [-c] [$SHARE/waybar/hyprland.jsonc] [-s] [$SHARE/waybar/style.css]"
check "  a wallpaper that is gone: Qxd's" test "$(call swaybg)" = "swaybg [-m] [fill] [-i] [$T/wall/default.jpg]"
reset
qs HOME="$T/h3" XDG_CONFIG_DIRS="$T/none" XDG_SESSION_DESKTOP=niri XDG_SESSION_TYPE=wayland \
    XDG_CURRENT_DESKTOP=niri --autostart
settle 7
check "niri: idle switches the monitors off through niri" \
    test "$(call swayidle)" = "swayidle [-w] [timeout] [300] [$QS --lock] [timeout] [330] [niri msg action power-off-monitors] [before-sleep] [$QS --lock] [lock] [$QS --lock]"
check "  Qxd's bar for niri" \
    test "$(call waybar)" = "waybar [-c] [$SHARE/waybar/niri.jsonc] [-s] [$SHARE/waybar/style.css]"
reset
qs HOME="$T/h3" XDG_CONFIG_DIRS="$T/none" XDG_SESSION_DESKTOP=i3 XDG_SESSION_TYPE=x11 \
    XDG_CURRENT_DESKTOP=i3 DISPLAY=:5 XAUTHORITY="$T/xauth" --autostart
settle 8
check "i3: wallpaper by feh" test "$(call feh)" = "feh [--no-fehbg] [--bg-fill] [$T/wall/default.jpg]"
check "  compositor picom, notifications dunst" test "$(call picom)/$(call dunst)" = "picom/dunst"
check "  the screen saver of X after 5 minutes locks (xss-lock)" \
    test "$(call xset)/$(call xss-lock)" = "xset [s] [300] [30]/xss-lock [--transfer-sleep-lock] [--] [$QS] [--lock]"
check "  DISPLAY and XAUTHORITY go to D-Bus" \
    test "$(call dbus-update-activation-environment)" = "dbus-update-activation-environment [DISPLAY] [XAUTHORITY] [XDG_CURRENT_DESKTOP] [XDG_SESSION_TYPE] [XDG_SESSION_DESKTOP]"
check "  nothing of Wayland" sh -c "! ls $T/rec/calls | grep -Eq '^(swaybg|waybar|mako|swayidle)\\.'"
remove_stub waybar
reset
# shellcheck disable=SC2086 # words of VAR=VALUE
qs $SWAY_ENV XDG_CONFIG_DIRS="$T/none" --autostart
settle 8
check "a program that is not installed is named, the others start" \
    sh -c "grep -q 'not installed: waybar' '$T/qs.out' && [ -n \"\$(ls $T/rec/calls | grep '^mako\\.')\" ]"
install_stub waybar
reset
qs --autostart
check "--autostart outside a session: refused" sh -c "[ $rc -eq 1 ] && grep -q 'runs inside a session that qxd-session started' '$T/qs.out'"

section "--lock"
reset
qs XDG_SESSION_DESKTOP=sway XDG_SESSION_TYPE=wayland STUB_PGREP=1 --lock
check "sway: swaylock -f (the settings are in /etc/swaylock/config)" test "$(call swaylock)" = "swaylock [-f]"
check "  after looking for a swaylock of this user" test "$(call pgrep)" = "pgrep [-u] [$UID_] [-x] [swaylock]"
reset
qs XDG_SESSION_DESKTOP=sway XDG_SESSION_TYPE=wayland STUB_PGREP=0 --lock
check "  already locked: nothing more" sh -c "[ $rc -eq 0 ] && [ -z \"\$(ls $T/rec/calls | grep '^swaylock\\.')\" ]"
reset
qs XDG_SESSION_DESKTOP=hyprland XDG_SESSION_TYPE=wayland --lock
check "Hyprland: hyprlock with Qxd's settings" test "$(call hyprlock)" = "hyprlock [--config] [$SHARE/hyprland/hyprlock.conf]"
mkdir -p "$T/h4/.config/hypr"
: >"$T/h4/.config/hypr/hyprlock.conf"
reset
qs HOME="$T/h4" XDG_SESSION_DESKTOP=hyprland XDG_SESSION_TYPE=wayland --lock
check "  with the user's own settings" test "$(call hyprlock)" = "hyprlock"
reset
qs XDG_SESSION_DESKTOP=i3 XDG_SESSION_TYPE=x11 --lock
check "X11: i3lock in the colour of the theme" test "$(call i3lock)" = "i3lock [-n] [-e] [-c] [0a0f1c]"
reset
qs --lock
check "otherwise: the session manager locks (loginctl lock-session)" test "$(call loginctl)" = "loginctl [lock-session]"

section "--wallpaper"
reset
(cd "$T/wall" && qs HOME="$T/h5" --wallpaper mine.jpg)
check "a file named from here is kept with its full path" test "$(cat "$T/h5/.config/qxd/wallpaper")" = "$T/wall/mine.jpg"
check "  outside a session nothing else happens" calls_are 0
reset
qs HOME="$T/h5" --wallpaper "$T/wall/none.jpg"
check "a file that is not there: refused" sh -c "[ $rc -eq 1 ] && grep -q 'no file' '$T/qs.out' && grep -qx '$T/wall/mine.jpg' '$T/h5/.config/qxd/wallpaper'"
reset
qs HOME="$T/h5" XDG_SESSION_DESKTOP=sway XDG_SESSION_TYPE=wayland --wallpaper "$T/wall/default.jpg"
settle 2
check "in a Wayland session: the old swaybg goes, a new one comes" \
    test "$(call pkill)/$(call swaybg)" = "pkill [-u] [$UID_] [-x] [swaybg]/swaybg [-m] [fill] [-i] [$T/wall/default.jpg]"
reset
qs HOME="$T/h5" XDG_SESSION_DESKTOP=i3 XDG_SESSION_TYPE=x11 --wallpaper "$T/wall/mine.jpg"
settle 1
check "in X11: feh sets it" test "$(call feh)" = "feh [--no-fehbg] [--bg-fill] [$T/wall/mine.jpg]"
check "  (no pkill: feh does not stay)" test -z "$(call pkill)"
: >"$T/qs.out"

# --- a real sway -------------------------------------------------------------
section "a real sway, headless, with all of it"
missing=
for _p in sway swaymsg waybar mako swaybg swayidle dbus-run-session dbus-daemon dbus-send; do
    command -v "$_p" >/dev/null 2>&1 || missing="$missing $_p"
done
if [ -n "$missing" ]; then
    skipped "a real sway session" "not here:$missing"
else
    L=$T/live
    mkdir -p "$L/bin" "$L/run" "$L/home"
    chmod 700 "$L/run"
    ln -s "$QS" "$L/bin/qxd-session"
    # The system bus: Qxd always has one (service dbus); this machine may not.
    cat >"$L/system.conf" <<EOF
<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN"
 "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
<busconfig>
  <type>system</type>
  <listen>unix:path=$L/system_bus_socket</listen>
  <auth>EXTERNAL</auth>
  <policy context="default">
    <allow send_destination="*" eavesdrop="true"/>
    <allow eavesdrop="true"/>
    <allow own="*"/>
  </policy>
</busconfig>
EOF
    SYSBUS_PID=$(dbus-daemon --config-file="$L/system.conf" --fork --print-pid)
    env -i HOME="$L/home" PATH="$L/bin:/usr/local/bin:/usr/bin:/bin" XDG_RUNTIME_DIR="$L/run" \
        DBUS_SYSTEM_BUS_ADDRESS="unix:path=$L/system_bus_socket" \
        QXD_PROFILES="$TOP/profiles" QXD_SESSION_SHARE="$SHARE" QXD_ETC="$T/etc" \
        QXD_WALLPAPER_DEFAULT="$TOP/theme/files/usr/share/wallpapers/QxdSpace/contents/images/1920x1080.jpg" \
        QXD_LIBDIR="$L/lib" XDG_CONFIG_DIRS="$TOP/theme/files/usr/share/qxd/etc-defaults/xdg" WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 \
        LIBGL_ALWAYS_SOFTWARE=1 LANG=C.UTF-8 \
        "$QS" sway >"$L/qs.out" 2>&1 &
    LIVE_PID=$!
    sock=
    _i=0
    while [ -z "$sock" ] && [ "$_i" -lt 300 ]; do
        sleep 0.1; _i=$((_i + 1))
        for _s in "$L"/run/sway-ipc.*.sock; do [ -S "$_s" ] && sock=$_s; done
    done
    sm() { SWAYSOCK=$sock swaymsg "$@"; }
    check "sway runs in a bus of its own (no bus of turnstile here)" \
        sh -c "[ -n '$sock' ] && grep -q 'no session bus of turnstile' '$L/qs.out'"
    # The programs of --autostart, started by sway's "exec qxd-session --autostart".
    # (pgrep -f from this shell: an "sh -c" around it would find itself.)
    running() { pgrep -f "$1" >/dev/null; }
    not_running() { ! pgrep -f "$1" >/dev/null; }
    notification_server() {
        _b=
        for _p in $(pgrep -f "mako --config $SHARE/mako/config"); do
            _b=$(tr '\0' '\n' <"/proc/$_p/environ" | sed -n 's/^DBUS_SESSION_BUS_ADDRESS=//p')
            [ -z "$_b" ] || break
        done
        [ -n "$_b" ] && DBUS_SESSION_BUS_ADDRESS=$_b dbus-send --session --print-reply \
            --dest=org.freedesktop.Notifications /org/freedesktop/Notifications \
            org.freedesktop.Notifications.GetServerInformation | grep -q '"mako"'
    }
    _i=0
    while [ "$_i" -lt 100 ] && ! { running "waybar -c $SHARE/waybar/sway.jsonc" && running "mako --config $SHARE/mako/config" &&
        running "swaybg -m fill -i $TOP/theme" && running "swayidle -w timeout 300 $L/bin/qxd-session --lock"; }; do
        sleep 0.1; _i=$((_i + 1))
    done
    sleep 2
    check "sway read Qxd's settings with the keyboard of system.toml" \
        sh -c "SWAYSOCK=$sock swaymsg -t get_config | grep -q 'xkb_layout us,ru'"
    check "an output (HEADLESS-1)" sh -c "SWAYSOCK=$sock swaymsg -t get_outputs | grep -q HEADLESS-1"
    for _p in "waybar -c $SHARE/waybar/sway.jsonc" "mako --config $SHARE/mako/config" \
        "swaybg -m fill -i $TOP/theme" "swayidle -w timeout 300 $L/bin/qxd-session --lock"; do
        check "running after 2 s: ${_p%% *}" running "$_p"
    done
    check "the log of the session: $L/home/.local/state/qxd/session.log" \
        grep -q "qxd-session: sway --config $L/run/qxd-session/sway/config" "$L/home/.local/state/qxd/session.log"
    check "mako is the notification server on the session's bus" notification_server
    if [ -n "${QXD_SESSION_SHOT:-}" ] && command -v grim >/dev/null 2>&1; then
        # A picture for people: twice the pixels, a terminal if asked for.
        sm output HEADLESS-1 resolution 3840x2160 scale 2 >/dev/null
        [ -z "${QXD_SESSION_TERM:-}" ] || { sm exec "$QXD_SESSION_TERM" >/dev/null; sleep "${QXD_SESSION_WAIT:-6}"; }
        sleep 2
        _wd=
        for _s in "$L"/run/wayland-[0-9]*; do
            case $_s in *.lock) ;; *) [ ! -S "$_s" ] || _wd=${_s##*/} ;; esac
        done
        check "a picture of the session: $QXD_SESSION_SHOT" \
            env XDG_RUNTIME_DIR="$L/run" WAYLAND_DISPLAY="$_wd" grim "$QXD_SESSION_SHOT"
    fi
    sm exit >/dev/null 2>&1
    _i=0
    while kill -0 "$LIVE_PID" 2>/dev/null && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done
    check "swaymsg exit ends the session" sh -c "! kill -0 $LIVE_PID 2>/dev/null"
    wait "$LIVE_PID" 2>/dev/null
    LIVE_PID=
    for _p in "waybar -c $SHARE/waybar/sway.jsonc" "mako --config $SHARE/mako/config" "swayidle -w timeout 300 $L/bin/qxd-session --lock" "swaybg -m fill -i $TOP/theme"; do
        _i=0
        while running "$_p" && [ "$_i" -lt 50 ]; do sleep 0.1; _i=$((_i + 1)); done
        check "  and ${_p%% *} with it" not_running "$_p"
    done
    kill "$SYSBUS_PID" 2>/dev/null
    SYSBUS_PID=
fi

printf '\nqxd-session: %d passed, %d failed, %d skipped\n' "$pass" "$fail" "$skip"
[ "$fail" -eq 0 ]
