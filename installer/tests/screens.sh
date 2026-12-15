#!/bin/sh
# Screenshots of qxd-install, in Russian, with the real dialog(1):
#
#   sh installer/tests/screens.sh OUTDIR
#
# Types the scenarios of screens.py (python3 with pyte) into qxd-install
# --dry-run on a fake machine with two disks, a fake live session (Xfce,
# Firefox, LibreOffice) and a fake live medium, then renders OUTDIR/*.html to
# PNG with screens.js when node and playwright are there. Nothing is written
# outside OUTDIR and a temporary directory.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
[ $# -eq 1 ] || { echo "usage: $0 OUTDIR" >&2; exit 2; }
mkdir -p "$1"
OUT=$(cd "$1" && pwd)
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT INT TERM

mkdir -p "$W/medium/repo"
: >"$W/medium/repo/index"
cat >"$W/config.toml" <<'EOF'
# system.toml of the booted live generation (gen 2, Desktop)
[desktop]
profile = "xfce"

[packages]
install = ["qxd-live", "firefox", "libreoffice"]

[repo]
url = ["https://repo.example/qxd"]
EOF

export QI_SYS="$HERE/machine/sys" QI_PROC="$HERE/machine/proc" QI_TEST=1 QI_SEED= QI_LOG="$W/install.log"
export QI_LIVE_CONFIG="$W/config.toml" QI_MEDIUM_REPO="file://$W/medium/repo"
export QI_DISKS="/dev/nvme0n1 512110190592 Samsung SSD 980 PRO 512GB
/dev/sda 1000204886016 WDC WD10EZEX-08WN4A0"
unset DIALOG LC_ALL LC_MESSAGES NO_COLOR

st=0
for s in desktop-ru base-ru; do
    LANG=C.UTF-8 python3 "$HERE/screens.py" "$OUT" "$s" "$HERE/../qxd-install" --dry-run || st=1
done
# The guide is plain text: a Russian LANG is enough, the locale need not exist.
LANG=ru_RU.UTF-8 QI_MEDIUM_REPO=file:///run/qxd/live/medium/repo \
    python3 "$HERE/screens.py" "$OUT" guide-ru "$HERE/../qxd-install" --guide || st=1

if command -v node >/dev/null && node -e "require('playwright')" 2>/dev/null; then
    node "$HERE/screens.js" "$OUT" || st=1
else
    echo "screens.sh: no node with playwright: the screens stay HTML in $OUT" >&2
fi
exit $st
