#!/bin/sh
# bootstrap/ubuntu-src.sh: find an upstream release tarball in the Ubuntu
# archive and check it, so that its sha256 can go into bootstrap/sources.
#
#   bootstrap/ubuntu-src.sh [-s SUITE] [-n NAME] SRCPKG [VERSION]
#
#   SRCPKG   Ubuntu source package (coreutils, xfonts-terminus, ...)
#   VERSION  its version in the archive (default: the one in SUITE)
#   -s       suite (default: devel, the release in development)
#   -n       upstream name for the file in $QXD_SOURCES (default: SRCPKG)
#
# The chain, every link checked before the next is trusted:
#   1. dists/SUITE/InRelease: OpenPGP signature by the Ubuntu archive key
#      (gpgv, /usr/share/keyrings/ubuntu-archive-keyring.gpg); only the
#      signed text is read further.
#   2. main/source/Sources.xz and universe/source/Sources.xz: SHA512 from 1.
#   3. NAME_VERSION.orig.tar.*: SHA512 from the package's stanza in 2.
#   4. When the packaging ships the upstream signature (.orig.tar.*.asc) and
#      the upstream key (debian/upstream/signing-key.asc in the
#      .debian.tar.*, itself checked by 3), the tarball is checked against
#      that too and the signer's fingerprint is printed.
# Debian/Ubuntu keep the upstream tarball byte for byte as .orig.tar.*, unless
# the version says it was repacked (+dfsg, +ds, +repack): that is reported,
# and such a tarball is not the upstream release.
#
# Prints the line for bootstrap/sources; with QXD_SOURCES set, the checked
# tarball is also copied there under the upstream name. Nothing is written
# to bootstrap/sources: a person reads the report and copies the line.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/env.sh"

MIRROR=${UBUNTU_MIRROR:-https://archive.ubuntu.com/ubuntu}
KEYRING=${UBUNTU_KEYRING:-/usr/share/keyrings/ubuntu-archive-keyring.gpg}
suite=devel name=''
while getopts s:n: o; do
    case $o in
    s) suite=$OPTARG ;;
    n) name=$OPTARG ;;
    *) echo "usage: $0 [-s SUITE] [-n NAME] SRCPKG [VERSION]" >&2; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
if [ $# -lt 1 ] || [ $# -gt 2 ]; then echo "usage: $0 [-s SUITE] [-n NAME] SRCPKG [VERSION]" >&2; exit 2; fi
pkg=$1 want=${2:-}
name=${name:-$pkg}
[ -r "$KEYRING" ] || die "no Ubuntu archive keyring at $KEYRING (package ubuntu-keyring)"
for t in curl gpgv gpg xz sha512sum sha256sum awk tar; do
    command -v "$t" >/dev/null || die "$t is missing"
done

# Downloads are untrusted until checked: each lives in its own directory.
W=$QXD_WORK/ubuntu/$suite
mkdir -p "$W"
get() { curl -fsSL --retry 3 -o "$2.part" "$1" && mv -f "$2.part" "$2"; }
# sha512_of FILE: its SHA512.
sha512_of() { sha512sum "$1" | cut -d' ' -f1; }

# 1. The release file, signed by the archive key.
step "dists/$suite/InRelease"
get "$MIRROR/dists/$suite/InRelease" "$W/InRelease" || die "cannot download dists/$suite/InRelease"
gpgv --keyring "$KEYRING" --status-fd 3 --output "$W/Release" "$W/InRelease" 3>"$W/InRelease.status" 2>/dev/null ||
    die "dists/$suite/InRelease: the Ubuntu archive signature does not verify"
fpr=$(awk '$2 == "VALIDSIG" { print $3; exit }' "$W/InRelease.status")
echo "    signed by the Ubuntu archive key $fpr"

# release_sha512 PATH: the SHA512 the signed release file gives for PATH.
release_sha512() {
    awk -v P="$1" '
        /^[^ ]/ { s = ($0 == "SHA512:") }
        s && $3 == P { print $1; exit }' "$W/Release"
}

# 2. The source indexes of main and universe.
for c in main universe; do
    f=$W/$c-Sources.xz
    want512=$(release_sha512 "$c/source/Sources.xz")
    [ -n "$want512" ] || die "the release file has no SHA512 for $c/source/Sources.xz"
    if [ ! -f "$f" ] || [ "$(sha512_of "$f")" != "$want512" ]; then
        step "$c/source/Sources.xz"
        get "$MIRROR/dists/$suite/$c/source/Sources.xz" "$f" || die "cannot download $c/source/Sources.xz"
    fi
    [ "$(sha512_of "$f")" = "$want512" ] || die "$c/source/Sources.xz: SHA512 differs from the signed release file"
    xz -dc "$f" >"$W/$c-Sources"
done

# The stanza of the source package (the given version, else the only one or
# the last one listed).
stanza=$W/$pkg.stanza
awk -v P="$pkg" -v V="$want" '
    BEGIN { RS = ""; FS = "\n" }
    {
        pk = ""; ver = ""
        for (i = 1; i <= NF; i++) {
            if ($i ~ /^Package: /) pk = substr($i, 10)
            if ($i ~ /^Version: /) ver = substr($i, 10)
        }
        if (pk == P && (V == "" || ver == V)) last = $0
    }
    END { if (last != "") print last }' "$W/main-Sources" "$W/universe-Sources" >"$stanza"
[ -s "$stanza" ] || die "$pkg${want:+ $want} is not in $suite (main, universe)"
version=$(sed -n 's/^Version: //p' "$stanza")
dir=$(sed -n 's/^Directory: //p' "$stanza")
upver=${version#*:}
upver=${upver%-*}
echo "    $pkg $version in $dir"

# file_sha512 FILE: the SHA512 the stanza gives for FILE.
file_sha512() {
    awk -v F="$1" '
        /^[^ ]/ { s = ($0 == "Checksums-Sha512:") }
        s && $3 == F { print $1; exit }' "$stanza"
}
files=$(awk '/^[^ ]/ { s = ($0 == "Checksums-Sha512:") } s && NF == 3 { print $3 }' "$stanza")
orig=$(printf '%s\n' "$files" | grep -E "^${pkg}_[^_]*\\.orig\\.tar\\.(gz|xz|bz2|zst|lz)\$" | head -n 1) ||
    die "$pkg $version has no .orig.tar (a native package has no upstream tarball)"
asc=$(printf '%s\n' "$files" | grep -xF "$orig.asc" || true)
deb=$(printf '%s\n' "$files" | grep -E '\.debian\.tar\.(gz|xz|bz2|zst)$' | head -n 1 || true)

# 3. The files, against the stanza.
# No epoch colon in the path: gpgv reads "1:..." in a keyring path as a
# resource type and cannot open the keyring.
D=$W/$pkg-$(printf '%s' "$version" | tr : _)
mkdir -p "$D"
for f in $orig $asc $deb; do
    w=$(file_sha512 "$f")
    if [ ! -f "$D/$f" ] || [ "$(sha512_of "$D/$f")" != "$w" ]; then
        step "$dir/$f"
        get "$MIRROR/$dir/$f" "$D/$f" || die "cannot download $dir/$f"
    fi
    [ "$(sha512_of "$D/$f")" = "$w" ] || die "$f: SHA512 differs from Sources"
    echo "    $f: SHA512 as in Sources"
done

# 4. The upstream signature, with the key the packaging ships. Every key a
# packaging ships (it came through the chain above) is also kept in one
# keyring: GNU projects share release managers, so a key missing from one
# package is often in another one's debian/upstream/signing-key.asc.
sig="no upstream signature in the archive"
KEYS=$QXD_WORK/ubuntu/upstream-keys.gpg
if [ -n "$asc" ] && [ -n "$deb" ]; then
    K=$D/upstream-key
    rm -rf "$K"
    mkdir -m 700 "$K"
    : >"$K/key.gpg"
    if tar -xOf "$D/$deb" debian/upstream/signing-key.asc >"$K/key.asc" 2>/dev/null && [ -s "$K/key.asc" ]; then
        gpg --batch --quiet --homedir "$K" --dearmor <"$K/key.asc" >"$K/key.gpg"
        cat "$K/key.gpg" >>"$KEYS"
    fi
    [ -f "$KEYS" ] || : >"$KEYS"
    _rc=0
    gpgv --keyring "$K/key.gpg" --keyring "$KEYS" --status-fd 3 "$D/$asc" "$D/$orig" \
        3>"$K/status" 2>/dev/null || _rc=$?
    # A signature that does not match the file means the file is not what
    # upstream signed: stop. A key nobody ships only leaves the signature
    # unchecked; the Ubuntu chain still holds.
    grep -q '^\[GNUPG:\] BADSIG ' "$K/status" && die "$orig: BAD upstream signature"
    grep -q '^\[GNUPG:\] REVKEYSIG ' "$K/status" && die "$orig: signed by a revoked key"
    if [ "$_rc" -eq 0 ] || { grep -q '^\[GNUPG:\] VALIDSIG ' "$K/status" && ! grep -q '^\[GNUPG:\] ERRSIG ' "$K/status"; }; then
        # VALIDSIG: the signing (sub)key, last field the primary key.
        sub=$(awk '$2 == "VALIDSIG" { print $3; exit }' "$K/status")
        primary=$(awk '$2 == "VALIDSIG" { print $NF; exit }' "$K/status")
        who=$(sed -n 's/^\[GNUPG:\] \(GOOD\|EXPKEY\|EXP\)SIG [0-9A-F]* //p' "$K/status" | head -n 1)
        sig="good upstream signature by $who, signing key $sub, primary key $primary"
        if grep -q '^\[GNUPG:\] EXPKEYSIG ' "$K/status"; then
            sig="$sig; NOTE: the copy of the key in debian/upstream/ had expired when this was signed (upstream extends its keys; refresh the key to confirm)"
        fi
    elif _id=$(awk '$2 == "NO_PUBKEY" { print $3; exit }' "$K/status") && [ -n "$_id" ]; then
        sig="upstream signature NOT checked: made by key $_id, which neither this packaging nor any package checked so far ships"
    else
        die "$orig: the upstream signature does not verify (gpgv: $(grep -v KEYEXPIRED "$K/status" | tr '\n' ' '))"
    fi
fi
echo "    $sig"
case $upver in
*dfsg* | *+ds* | *repack*) echo "    NOTE: $upver was repacked by Debian: this is not the upstream tarball" ;;
esac

ext=${orig##*.orig.}
out=$name-$upver.$ext
sum=$(sha256sum "$D/$orig" | cut -d' ' -f1)
if [ -n "${QXD_SOURCES:-}" ]; then
    mkdir -p "$QXD_SOURCES"
    cp -f "$D/$orig" "$QXD_SOURCES/$out"
fi
echo "$out tar $sum $MIRROR/$dir/$orig"
