#!/bin/sh
# The session files of the login screen, made from the profiles:
#
#   sh profiles/mksessions.sh PROFILES_DIR DESTDIR
#
# For every profile with a session: DESTDIR/usr/share/wayland-sessions/ or
# xsessions/ (session_type) <session_file or NAME.desktop> that runs
# "qxd-session NAME". TryExec hides it from the login screen while the
# program of the session is not installed. Packages of window managers and
# desktops do not ship session files of their own (they would start the
# program without qxd-session): these are the only ones.
set -eu
[ $# -eq 2 ] || { echo "usage: $0 PROFILES_DIR DESTDIR" >&2; exit 2; }

get() {
    awk -v k="$2" '
        /^[ \t]*\[/ { inp = ($0 ~ /^[ \t]*\[profile\][ \t]*$/); next }
        inp && $0 ~ "^[ \t]*" k "[ \t]*=" {
            v = $0; sub(/^[^=]*=[ \t]*/, "", v); sub(/^"/, "", v); sub(/"[ \t]*(#.*)?$/, "", v)
            print v; exit
        }' "$1"
}

n=0
for p in "$1"/*.toml; do
    name=${p##*/}; name=${name%.toml}
    cmd=$(get "$p" session)
    [ -n "$cmd" ] || continue
    type=$(get "$p" session_type)
    case ${type:-wayland} in
        wayland) dir=wayland-sessions ;;
        x11) dir=xsessions ;;
        *) echo "$p: session_type must be wayland or x11" >&2; exit 1 ;;
    esac
    file=$(get "$p" session_file)
    file=${file:-$name.desktop}
    desk=$(get "$p" desktop_names)
    mkdir -p "$2/usr/share/$dir"
    {
        echo '[Desktop Entry]'
        echo 'Type=Application'
        echo "Name=$(get "$p" title)"
        echo "Comment=$(get "$p" summary_en)"
        echo "Comment[ru]=$(get "$p" summary)"
        echo "Exec=qxd-session $name"
        echo "TryExec=${cmd%% *}"
        echo "DesktopNames=$(printf '%s' "${desk:-$name}" | tr ':' ';');"
    } >"$2/usr/share/$dir/$file"
    n=$((n + 1))
done
[ "$n" -gt 0 ] || { echo "no profile with a session in $1" >&2; exit 1; }
