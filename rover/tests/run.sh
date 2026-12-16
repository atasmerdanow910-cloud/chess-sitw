#!/bin/sh
# End-to-end test of rover: build fixture packages, publish a signed
# repository, install a system into a throw-away root, upgrade, roll back and
# break things on purpose. Needs root (file ownership), a C compiler
# (clang by default), zstd and openssl. No network.
#
#   sh rover/tests/run.sh            TEST_KEEP=1 keeps the work directory
set -u

HERE=$(cd "$(dirname "$0")" && pwd)
ROVER=$HERE/../bin/rover
FX=$HERE/fixtures/recipes
T=$(mktemp -d "${TMPDIR:-/tmp}/rover-test.XXXXXX")
R=$T/root
REPO=$T/repo
export ROVER_CC="${ROVER_CC:-clang}" ROVER_CXX="${ROVER_CXX:-clang++}" ROVER_NOCHECK=1 ROVER_ZSTD_LEVEL=3
export ROVER_NO_CHROOT=1 SOURCE_DATE_EPOCH=1765700000 ROVER_SRCCACHE=$T/srccache NO_COLOR=1 LANG=C
[ -z "${TEST_KEEP:-}" ] && trap 'rm -rf "$T"' EXIT
if [ -n "${TEST_SHELL:-}" ]; then      # run rover under another shell: TEST_SHELL=bash
    printf '#!/bin/sh\nexec %s %s "$@"\n' "$TEST_SHELL" "$ROVER" >"$T/rover"; chmod +x "$T/rover"
    ROVER=$T/rover
fi

PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf '  ok    %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n' "$1"; [ ! -s "$T/out" ] || sed 's/^/        | /' "$T/out" | tail -n 15; }
# check DESCRIPTION COMMAND...   (output of COMMAND goes to $T/out)
check() { _d=$1; shift; if "$@" >"$T/out" 2>&1; then ok "$_d"; else bad "$_d"; fi; }
# refuse DESCRIPTION PATTERN COMMAND...: must fail and print PATTERN
refuse() {
    _d=$1 _p=$2; shift 2
    if "$@" >"$T/out" 2>&1; then cp "$T/out" "$T/refused"; bad "$_d (it succeeded)"
    elif cp "$T/out" "$T/refused"; grep -q -- "$_p" "$T/out"; then ok "$_d"
    else bad "$_d (no \"$_p\" in the output)"; fi
}
section() { printf '\n%s\n' "== $*"; }
rv() { "$ROVER" --root "$R" "$@"; }
hello() { LD_LIBRARY_PATH=$R/usr/lib "$R/usr/bin/hello" "$@"; }
gen_of() { basename "$(readlink "$R/run/qxd/booted")"; }
cur_gen() { readlink "$R/qxd/gens/current"; }
set_version() { # recipe version: copy a fixture recipe with another version
    rm -rf "$T/recipes/$1"; mkdir -p "$T/recipes"; cp -a "$FX/$1" "$T/recipes/$1"
    sed -i "s/^version=.*/version=$2/" "$T/recipes/$1/QBUILD"
}
publish() { "$ROVER" index "$REPO" --key "$T/keys/test.key" >"$T/out" 2>&1; }
contains() { grep -q -- "$2" "$1"; }

section "build and publish"
check "key pair" "$ROVER" keygen "$T/keys" test
mkdir -p "$REPO/pkgs"
check "build fixtures" "$ROVER" build -o "$REPO/pkgs" "$FX/hostlibc" "$FX/libgreet" "$FX/qxd-base" \
    "$FX/linux" "$FX/limine" "$FX/qxd-profiles" "$FX/cachegen" "$FX/extra-parts" "$FX/evil" \
    "$FX/sddm" "$FX/tinywm"
check "auto split: libgreet1, libgreet-dev, libgreet-doc" \
    test -f "$REPO/pkgs/libgreet1-1.0-1.x86-64.qpkg" -a -f "$REPO/pkgs/libgreet-dev-1.0-1.x86-64.qpkg" \
    -a -f "$REPO/pkgs/libgreet-doc-1.0-1.x86-64.qpkg" -a ! -f "$REPO/pkgs/libgreet-1.0-1.x86-64.qpkg"
check "first index" publish
check "build against binary packages (makedepends)" "$ROVER" build -o "$REPO/pkgs" --repo "$REPO" "$FX/hello"
check "second index" publish
check "auto dependencies so:/cmd:" grep -qx 'depends=cmd:sh so:libc.so.6 so:libgreet.so.1' "$REPO/index"
check "auto provides so:" grep -qx 'provides=so:libgreet.so.1' "$REPO/index"
check "/etc moved to etc-defaults" sh -c "zstd -dcq '$REPO/pkgs/qxd-base-1-1.x86-64.qpkg' | tar -tf - | grep -qx usr/share/qxd/etc-defaults/motd"
cp "$REPO/pkgs/hello-1.0-1.x86-64.qpkg" "$T/hello.a"
"$ROVER" build -o "$T/rebuild" --repo "$REPO" "$FX/hello" >/dev/null 2>&1
check "reproducible build (same bytes twice)" cmp "$T/hello.a" "$T/rebuild/hello-1.0-1.x86-64.qpkg"
mkdir -p "$T/strip"
zstd -dcq "$T/hello.a" | tar -C "$T/strip" -xf - usr/bin/hello
RE=$(command -v llvm-readelf || command -v readelf)
check "programs are stripped (no symbol table)" sh -c "! '$RE' -S '$T/strip/usr/bin/hello' | grep -q '\.symtab'"
check "... but keep .comment: which compiler made them" sh -c "'$RE' -p .comment '$T/strip/usr/bin/hello' | grep -Eiq 'clang|gcc'"
mkdir -p "$T/recipes/unsure"
cat >"$T/recipes/unsure/QBUILD" <<'EOF'
name=unsure
version=1.0
rev=1
summary="upstream tarball without a checksum"
license=MIT
source="https://example.invalid/unsure-1.0.tar.gz"
EOF
refuse "a download without sha256 is refused" "no sha256 for https://example.invalid/unsure-1.0.tar.gz" \
    "$ROVER" build -o "$T/unsure" "$T/recipes/unsure"
check "... before anything is downloaded" sh -c "! grep -q 'fetching' '$T/refused'"
# URL>NAME: a GitHub archive (named after its tag only) kept under a real name.
mkdir -p "$T/up/thing-1.0" "$T/recipes/thing"
printf 'thing\n' >"$T/up/thing-1.0/README"
tar -C "$T/up" -czf "$T/up/v1.0.tar.gz" thing-1.0
cat >"$T/recipes/thing/QBUILD" <<EOF
name=thing
version=1.0
rev=1
summary="a source renamed on download"
license=MIT
source="file://$T/up/v1.0.tar.gz>thing-1.0.tar.gz"
sha256="$(sha256sum "$T/up/v1.0.tar.gz" | cut -d' ' -f1)"
build_style=custom
do_install() { install -Dm644 README "\$destdir/usr/share/thing/README"; }
EOF
check "a source given as URL>NAME builds" env ROVER_SRCCACHE="$T/cache" "$ROVER" build -o "$T/thing" "$T/recipes/thing"
check "... is in the cache under NAME" test -f "$T/cache/thing-1.0.tar.gz"
check "... and not under the URL's name" test ! -e "$T/cache/v1.0.tar.gz"
check "... and unpacked into the build" sh -c "zstd -dcq '$T/thing/thing-1.0-1.x86-64.qpkg' | tar -xOf - usr/share/thing/README | grep -qx thing"
sed -i 's|>thing-1.0.tar.gz|>../thing.tar.gz|' "$T/recipes/thing/QBUILD"
refuse "a NAME with a directory is refused" "bad file name after '>': ../thing.tar.gz" \
    env ROVER_SRCCACHE="$T/cache" "$ROVER" build -o "$T/thing2" "$T/recipes/thing"
# A recipe that installs nothing makes no package: that is a failed build.
mkdir -p "$T/recipes/nothing"
cat >"$T/recipes/nothing/QBUILD" <<'EOF'
name=nothing
version=1.0
rev=1
summary="installs nothing"
license=MIT
build_style=custom
do_install() { :; }
EOF
refuse "a recipe that installs nothing fails (no package, no success)" "no package was made" \
    "$ROVER" build -o "$T/nothing" "$T/recipes/nothing"
# A .zip source is unpacked like a tarball.
mkdir -p "$T/recipes/zthing"
python3 -I - "$T/up/zthing-1.0.zip" <<'PYEOF2'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("zthing-1.0/README", "zipped\n")
    z.writestr("zthing-1.0/sub/data.txt", "deep\n")
PYEOF2
cat >"$T/recipes/zthing/QBUILD" <<EOF
name=zthing
version=1.0
rev=1
summary="a source in a zip file"
license=MIT
source="file://$T/up/zthing-1.0.zip"
sha256="$(sha256sum "$T/up/zthing-1.0.zip" | cut -d' ' -f1)"
build_style=custom
do_install() {
    install -Dm644 README "\$destdir/usr/share/zthing/README"
    install -Dm644 sub/data.txt "\$destdir/usr/share/zthing/data.txt"
}
EOF
check "a .zip source is unpacked into the build" env ROVER_SRCCACHE="$T/cache" "$ROVER" build -o "$T/zthing" "$T/recipes/zthing"
check "... with its directories" sh -c "zstd -dcq '$T/zthing/zthing-1.0-1.x86-64.qpkg' | tar -xOf - usr/share/zthing/data.txt | grep -qx deep"
mkdir -p "$T/py-only"
# The programs of the system itself, not whatever PATH finds first.
for _p in sh env cat sed awk grep tr cut sort uniq head tail wc mkdir rm cp mv ln chmod touch find xargs date \
    basename dirname readlink realpath stat id tar zstd sha256sum curl python3 install od mktemp diff cmp nproc; do
    for _d in /usr/local/bin /usr/bin /bin; do
        [ ! -x "$_d/$_p" ] || { ln -sf "$_d/$_p" "$T/py-only/$_p"; break; }
    done
done
check "... also where only Python can unpack it" env PATH="$T/py-only" ROVER_SRCCACHE="$T/cache" \
    "$ROVER" build -o "$T/zthing-py" "$T/recipes/zthing"
# (Not the same bytes: the input hash names the compiler, and there is none
# here. The same files with the same modes and contents.)
check "... to the same files" sh -c "[ \"\$(zstd -dcq '$T/zthing/zthing-1.0-1.x86-64.qpkg' | tar -xOf - .qxd/files)\" = \"\$(zstd -dcq '$T/zthing-py/zthing-1.0-1.x86-64.qpkg' | tar -xOf - .qxd/files)\" ]"
# git+URL#TAG: checked by the commit the tag must point at, kept as a tar.
G=$T/gitup
git init -q "$G" && printf 'one\n' >"$G/README" && git -C "$G" add README &&
    git -C "$G" -c user.name=t -c user.email=t@t commit -q -m one && _c1=$(git -C "$G" rev-parse HEAD)
printf 'two\n' >"$G/README" && git -C "$G" -c user.name=t -c user.email=t@t commit -q -am two &&
    git -C "$G" -c user.name=t -c user.email=t@t tag -a -m v2 v2.0 && _c2=$(git -C "$G" rev-parse HEAD)
mkdir -p "$T/recipes/gthing" "$T/nogit"
gthing() {
    cat >"$T/recipes/gthing/QBUILD" <<EOF
name=gthing
version=2.0
rev=1
summary="a source from a git tag"
license=MIT
source="git+file://$G#$1"
sha256="$2"
build_style=custom
do_install() { install -Dm644 README "\$destdir/usr/share/gthing/README"; }
EOF
}
gthing v2.0 "$_c2"
check "rover fetch: a git tag, checked by its commit" env ROVER_SRCCACHE="$T/gcache" "$ROVER" fetch "$T/recipes/gthing"
check "... kept as a tar of that commit" test -f "$T/gcache/gthing-2.0-git-$_c2.tar"
check "... and no clone left behind" test ! -e "$T/gcache/gthing-2.0-git-$_c2.tar.git"
printf '#!/bin/sh\nexit 99\n' >"$T/nogit/git" && chmod +x "$T/nogit/git"
check "... a build then needs no git" env PATH="$T/nogit:$PATH" ROVER_SRCCACHE="$T/gcache" "$ROVER" build -o "$T/gthing" "$T/recipes/gthing"
check "... and has the tagged tree" sh -c "zstd -dcq '$T/gthing/gthing-2.0-1.x86-64.qpkg' | tar -xOf - usr/share/gthing/README | grep -qx two"
gthing v2.0 "$_c1"
refuse "a tag pointing at another commit is refused" "checksum mismatch: git+file://$G#v2.0 is commit $_c2" \
    env ROVER_SRCCACHE="$T/gcache2" "$ROVER" fetch "$T/recipes/gthing"
check "... and nothing is kept" sh -c "! ls '$T/gcache2' | grep -q ."
gthing v2.0 SKIP
refuse "a git source without its commit is refused" "sha256 must give the commit of v2.0" \
    env ROVER_SRCCACHE="$T/gcache2" "$ROVER" fetch "$T/recipes/gthing"
# --bootstrap: the first pass of stage 2, makedepends taken from the build root.
mkdir -p "$T/recipes/boot"
cat >"$T/recipes/boot/QBUILD" <<'EOF'
name=boot
version=1.0
rev=1
summary="built before its build dependencies are packages"
license=MIT
build_style=custom
makedepends="cmake ninja"
do_install() { mkdir -p "$destdir/usr/share/boot"; echo boot >"$destdir/usr/share/boot/note"; }
EOF
refuse "makedepends without a repository are refused" "makedepends need --repo" "$ROVER" build -o "$T/boot" "$T/recipes/boot"
check "rover build --bootstrap: makedepends from the build root" "$ROVER" build --bootstrap -o "$T/boot/pkgs" "$T/recipes/boot"
check "... the package says so (bootstrap=yes)" sh -c "zstd -dcq '$T/boot/pkgs/boot-1.0-1.x86-64.qpkg' | tar -xOf - .qxd/meta | grep -qx bootstrap=yes"
refuse "... lint refuses it" "built with --bootstrap" "$ROVER" lint "$T/boot/pkgs/boot-1.0-1.x86-64.qpkg"
refuse "... and no repository takes it" "boot-1.0-1.x86-64.qpkg was built with --bootstrap" "$ROVER" index "$T/boot" --key "$T/keys/test.key"

section "lint (packaging policy)"
check "every package rover built passes lint" "$ROVER" lint "$REPO"/pkgs/*.qpkg
cp "$T/out" "$T/lint.out"
check "... with an ok line for each" test "$(grep -c '^    ok ' "$T/lint.out")" -eq "$(ls "$REPO"/pkgs/*.qpkg | wc -l)"
# Hand-made packages: unpack a built one, break one rule, pack it again the way
# rover build does (manifest regenerated unless KEEP_MANIFEST is set).
mkdir -p "$T/lint"
unpack() { rm -rf "$T/lp"; mkdir -p "$T/lp"; zstd -dcq "$REPO/pkgs/$1" | tar -C "$T/lp" -xpf -; P=$1; }
repack() {
    [ -n "${KEEP_MANIFEST:-}" ] || (ROVER_TMP=$T; . "$HERE/../lib/store.sh"; manifest_gen "$T/lp" >"$T/lp/.qxd/files")
    # shellcheck disable=SC2086
    tar -C "$T/lp" --sort=name --owner="${OWNER:-0}" --group="${OWNER:-0}" --numeric-owner --format=gnu \
        -cf - ${ORDER:-.qxd/meta .qxd/files usr} | zstd -q -f -o "$T/lint/$P"
}
lint_refuses() { refuse "$1" "^$P: $2" "$ROVER" lint "$T/lint/$P"; }
unpack hello-1.0-1.x86-64.qpkg; repack
check "a package repacked by the test passes (control)" "$ROVER" lint "$T/lint/$P"
chmod 4755 "$T/lp/usr/bin/hello"; repack
lint_refuses "setuid" "setuid/setgid (use caps= in meta): usr/bin/hello"
unpack "$P"; chmod 666 "$T/lp/usr/bin/hello-sh"; repack
lint_refuses "world-writable file" "writable by everyone: usr/bin/hello-sh"
unpack "$P"; mkfifo "$T/lp/usr/bin/pipe"; repack
lint_refuses "FIFO (the manifest has no line for it)" "device nodes or FIFOs: usr/bin/pipe"
unpack "$P"; mkdir -p "$T/lp/usr/lib"; : >"$T/lp/usr/lib/libhello.la"; repack
lint_refuses "libtool archive" "libtool archives: usr/lib/libhello.la"
unpack "$P"; mkdir "$T/lp/usr/sbin"; mv "$T/lp/usr/bin/hello-sh" "$T/lp/usr/sbin/"; repack
lint_refuses "/usr/sbin (merged /usr)" "/usr/sbin in the package"
unpack "$P"; mkdir "$T/lp/usr/include"; : >"$T/lp/usr/include/hello.h"; repack
lint_refuses "headers outside -dev" "development files outside a -dev package: usr/include"
printf 'int main(void) { return 0; }\n' >"$T/rp.c"
unpack "$P"; "$ROVER_CC" "$T/rp.c" -o "$T/lp/usr/bin/rp" '-Wl,-rpath,$ORIGIN/../lib:/opt/evil/lib'; repack
lint_refuses "RPATH outside \$ORIGIN" "usr/bin/rp: RPATH outside .ORIGIN: /opt/evil/lib$"
unpack libgreet1-1.0-1.x86-64.qpkg; cp "$T/lp/usr/lib/libgreet.so.1.0.0" "$T/lib.so"
unpack hello-1.0-1.x86-64.qpkg; mkdir -p "$T/lp/usr/lib"; cp "$T/lib.so" "$T/lp/usr/lib/libgreet.so.1.0.0"; repack
lint_refuses "a library outside its SONAME package" "usr/lib/libgreet.so.1.0.0: library libgreet.so.1 belongs in package libgreet1"
unpack "$P"; echo changed >"$T/lp/usr/bin/hello-sh"; KEEP_MANIFEST=1 repack
lint_refuses "payload changed after the manifest" "payload does not match .qxd/files"
unpack "$P"; sed -i '/^license=/d' "$T/lp/.qxd/meta"; repack
lint_refuses "meta without license" "meta: no license="
unpack "$P"; ORDER="usr .qxd/meta .qxd/files" repack
lint_refuses "meta not first in the archive" "the first entry is 'usr/', not .qxd/meta"
unpack "$P"; OWNER=1000 repack
lint_refuses "files owned by a build user" "entries not owned by 0/0"
unpack "$P"; mkdir "$T/lp/etc"; : >"$T/lp/etc/hello.conf"; ORDER=".qxd/meta .qxd/files usr etc" repack
lint_refuses "files outside /usr" "files outside /usr: etc"
cp "$REPO/pkgs/hello-1.0-1.x86-64.qpkg" "$T/lint/hello-latest.qpkg"; P=hello-latest.qpkg
lint_refuses "file name that does not match meta" "file name does not match meta (expected hello-1.0-1.x86-64.qpkg)"
unpack qxd-base-1-1.x86-64.qpkg; chmod 644 "$T/lp/usr/share/qxd/sv/getty-demo/run"
: >"$T/lp/usr/share/qxd/sv/getty-demo/down"; repack
lint_refuses "service without an executable run" "sv/getty-demo: no executable run"
check "... and a file activation would ignore" grep -q "sv/getty-demo/down: not part of the service template" "$T/refused"
unpack cachegen-1-1.x86-64.qpkg; echo stale >"$T/lp/usr/share/demo/parts.cache"; repack
lint_refuses "shipped output of its own trigger" "usr/share/demo/parts.cache: output of a generation trigger"
unpack linux-7.3.2-1.x86-64.qpkg; : >"$T/lp/usr/lib/modules/7.3.2-qxd/modules.dep"; repack
lint_refuses "shipped modules.dep (depmod runs per generation)" "usr/lib/modules/7.3.2-qxd/modules.dep: a cache that a generation trigger rebuilds"
echo 'not a package' >"$T/lint/junk.qpkg"; P=junk.qpkg
lint_refuses "not an archive" "not a zstd-compressed tar archive"
refuse "a missing file" "nope.qpkg: no such file" "$ROVER" lint "$T/lint/nope.qpkg"
refuse "one bad package fails the run" "junk.qpkg: not a zstd" "$ROVER" lint "$REPO/pkgs/hello-1.0-1.x86-64.qpkg" "$T/lint/junk.qpkg"
check "... and the good one is still reported ok" grep -q '^    ok      hello-1.0-1.x86-64.qpkg$' "$T/refused"
refuse "messages in Russian" "junk.qpkg: не tar-архив, сжатый zstd" env LANG=ru_RU.UTF-8 "$ROVER" lint "$T/lint/junk.qpkg"

section "install a system"
check "init root" rv init --repo "$REPO" --key "$T/keys/test.pub"
cat >"$R/etc/qxd/system.toml" <<EOF
# test system
[system]
hostname = "mars"
timezone = "Europe/Moscow"
locale = "ru_RU.UTF-8"
kernel = "linux"
kernel_cmdline = ["quiet"]
generations_keep = 3

[boot]
loader = "limine"
timeout = 2

[storage]
filesystem = "ext4"

[hardware]
gpu = ["virtio"]

[desktop]
profile = "tiny"
autologin = "alex"

[packages]
install = []
remove = []

[users.alex]
full_name = "Alex"
groups = ["wheel", "audio"]

[repo]
url = ["$REPO"]
keys = ["/etc/qxd/keys/test.pub"]
EOF
printf 'UUID=1234-root / btrfs rw,noatime,subvol=@ 0 1\n' >"$R/etc/fstab"
check "rover check" rv check
check "switch: generation 1" rv switch
check "booted = current = 1" test "$(gen_of)" = 1 -a "$(cur_gen)" = 1
check "/usr -> run/qxd/booted/usr" test "$(readlink "$R/usr")" = run/qxd/booted/usr
check "program runs from the generation" sh -c "LD_LIBRARY_PATH='$R/usr/lib' '$R/usr/bin/hello' | grep -qx 'Hello, Mars, from libgreet 1.0'"
check "farm is hard links into the store" test "$(stat -c %h "$R/qxd/gens/1/usr/bin/hello")" -ge 2
check "/etc/hostname is a managed link" test "$(cat "$R/etc/hostname")" = mars -a -L "$R/etc/hostname"
check "package /etc default (motd)" grep -qx 'Welcome to Qxd' "$R/etc/motd"
check "localtime" test "$(readlink "$R/qxd/gens/1/etc/localtime")" = /usr/share/zoneinfo/Europe/Moscow
check "console font with Cyrillic for a Russian locale" grep -qx 'FONT=cyr-sun16' "$R/etc/vconsole.conf"
check "keymap us: one layout and no switching in graphical sessions" sh -c "grep -qx 'XKB_DEFAULT_LAYOUT=us' '$R/etc/qxd/keyboard' && grep -qx 'XKB_DEFAULT_OPTIONS=' '$R/etc/qxd/keyboard' && ! grep -q XkbOptions '$R/etc/X11/xorg.conf.d/00-keyboard.conf'"
check "sysctl: zram swap, small dirty limits, map count for games" sh -c "grep -qx 'vm.swappiness = 180' '$R/etc/sysctl.d/10-qxd-memory.conf' && grep -qx 'vm.dirty_bytes = 268435456' '$R/etc/sysctl.d/10-qxd-memory.conf' && grep -qx 'vm.max_map_count = 1048576' '$R/etc/sysctl.d/10-qxd-memory.conf'"
check "sysctl: TCP Fast Open, MTU probing, buffers for BBR" sh -c "grep -qx 'net.ipv4.tcp_fastopen = 3' '$R/etc/sysctl.d/20-qxd-net.conf' && grep -qx 'net.ipv4.tcp_mtu_probing = 1' '$R/etc/sysctl.d/20-qxd-net.conf' && grep -qx 'net.ipv4.tcp_rmem = 4096 131072 16777216' '$R/etc/sysctl.d/20-qxd-net.conf'"
check "autologin without a display manager: on tty1" test "$(cat "$R/etc/qxd/autologin")" = alex
check "system user from metadata" grep -q '^demo-daemon:x:999:' "$R/etc/passwd"
check "user from system.toml" grep -q '^alex:x:1000:1000:Alex:/home/alex:' "$R/etc/passwd"
check "user groups" grep -qx 'wheel:x:10:alex' "$R/etc/group"
check "home with skeleton" test -f "$R/home/alex/.profile" -a "$(stat -c %u "$R/home/alex")" = 1000
check "tmpfiles: /var/lib/demo" test "$(stat -c %a:%u "$R/var/lib/demo")" = 750:999
check "service enabled" test "$(readlink "$R/var/service/getty-demo")" = ../lib/qxd/sv/getty-demo
check "stable service dir" test "$(readlink "$R/var/lib/qxd/sv/getty-demo/run")" = /usr/share/qxd/sv/getty-demo/run
check "trigger output" grep -qx part-a "$R/usr/share/demo/parts.cache"
check "boot entry" grep -q 'cmdline: root=UUID=1234-root rw rootflags=subvol=@ init=/qxd/gens/1/usr/lib/qxd/qxd-boot qxd.gen=1 quiet' "$R/boot/limine.conf"
check "kernel copied to the ESP" grep -q 'fake kernel 7.3.2' "$R/boot/qxd/7.3.2-qxd/vmlinuz"
check "nothing to do the second time" sh -c "'$ROVER' --root '$R' switch 2>&1 | grep -q 'nothing to do'"

section "seed store (offline installation from a live medium)"
# A second machine installed from the store of the first one, as qxd-install
# does from the live medium: the packages directory of the mirror is gone.
R2=$T/root2 R3=$T/root3
for _r in "$R2" "$R3"; do
    "$ROVER" --root "$_r" init --repo "$REPO" --key "$T/keys/test.pub" >/dev/null 2>&1
    cp "$R/etc/qxd/system.toml" "$_r/etc/qxd/system.toml"
done
mv "$REPO/pkgs" "$REPO/pkgs.away"
refuse "without a seed nothing can be fetched" "download failed" "$ROVER" --root "$R2" switch
check "offline dry run: everything is in the seed" "$ROVER" --root "$R2" --seed "$R/qxd/store" switch --dry-run --offline
cp "$T/out" "$T/seed.out"
check "... and it says so" grep -q 'to download: 0 packages, 0 KiB; from the seed store: [1-9]' "$T/seed.out"
check "install from the seed, no package downloaded" "$ROVER" --root "$R2" --seed "$R/qxd/store" switch
check "... the program runs" sh -c "LD_LIBRARY_PATH='$R2/usr/lib' '$R2/usr/bin/hello' | grep -qx 'Hello, Mars, from libgreet 1.0'"
check "... the same store ids as the seed" cmp "$R/qxd/gens/1/packages" "$R2/qxd/gens/1/packages"
check "... every entry verifies" "$ROVER" --root "$R2" verify
rm -rf "$T/seed"; cp -a "$R/qxd/store" "$T/seed"
echo tampered >>"$(ls -d "$T"/seed/*-hello-1.0-1)/usr/bin/hello-sh"
refuse "a damaged seed entry is not used" "download failed: pkgs/hello-1.0-1" "$ROVER" --root "$R3" --seed "$T/seed" switch
check "... the warning names it" grep -q 'hello-1.0-1 in the seed store does not match the signed index' "$T/refused"
rm -rf "$T/seed2"; cp -a "$R/qxd/store" "$T/seed2"; rm -rf "$T"/seed2/*-hello-1.0-1
refuse "--offline: what the seed lacks fails before anything changes" "offline: 1 package(s) above are not in the seed store" \
    "$ROVER" --root "$R3" --seed "$T/seed2" switch --offline
check "... it is named" grep -qx '    hello 1.0-1' "$T/refused"
mv "$REPO/pkgs.away" "$REPO/pkgs"
check "with the mirror back, the damaged entry is downloaded instead" "$ROVER" --root "$R3" --seed "$T/seed" switch
check "... the installed copy is the good one" sh -c "! grep -q tampered '$R3/usr/bin/hello-sh'"
check "rover owns" sh -c "'$ROVER' --root '$R' owns /bin/hello | grep -q 'hello 1.0'"
check "rover why" sh -c "'$ROVER' --root '$R' why libgreet1 | grep -q 'hello -> libgreet1'"
check "rover search" sh -c "'$ROVER' --root '$R' search greet | grep -q '\[i\] libgreet1'"
check "rover verify" rv verify

section "upgrade and roll back"
set_version libgreet 2.0
check "build libgreet 2.0" "$ROVER" build -o "$REPO/pkgs" "$T/recipes/libgreet"
check "publish" publish
check "switch: generation 2" rv switch
check "live: booted = 2" test "$(gen_of)" = 2
check "new library in use" sh -c "LD_LIBRARY_PATH='$R/usr/lib' '$R/usr/bin/hello' | grep -q 'libgreet 2.0'"
check "unchanged package keeps its store inode" test "$(stat -c %i "$R/qxd/gens/1/usr/bin/hello")" = "$(stat -c %i "$R/qxd/gens/2/usr/bin/hello")"
check "diff 1 2" sh -c "'$ROVER' --root '$R' diff 1 2 | grep -qx '~ libgreet1 1.0-1 -> 2.0-1'"
check "rollback" rv rollback
check "back on generation 1" test "$(gen_of)" = 1 -a "$(cur_gen)" = 1
check "old library again" sh -c "LD_LIBRARY_PATH='$R/usr/lib' '$R/usr/bin/hello' | grep -q 'libgreet 1.0'"
check "switch --gen 2" rv switch --gen 2
check "on generation 2" test "$(gen_of)" = 2

section "config changes"
sed -i 's/^hostname = .*/hostname = "phobos"/' "$R/etc/qxd/system.toml"
check "hostname change makes generation 3" rv switch
check "/etc/hostname follows" test "$(cat "$R/etc/hostname")" = phobos -a "$(gen_of)" = 3
echo "my own motd" >"$T/motd"; rm "$R/etc/motd"; cp "$T/motd" "$R/etc/motd"
check "install extra-parts" rv install extra-parts
check "install edits system.toml" grep -q '^install = \["extra-parts"\]' "$R/etc/qxd/system.toml"
check "trigger re-ran with the new input" sh -c "tr '\n' ' ' <'$R/usr/share/demo/parts.cache' | grep -qx 'part-a part-b '"
check "store copy of the trigger output untouched" sh -c "! find '$R/qxd/store' -name parts.cache | grep -q ."
check "admin override of /etc/motd kept" grep -qx 'my own motd' "$R/etc/motd"
check "remove extra-parts" rv remove extra-parts
check "trigger output without it" grep -qx part-a "$R/usr/share/demo/parts.cache"
check "remove a profile package" rv remove cachegen
check "... it goes into [packages].remove" grep -q '^remove = \["cachegen"\]' "$R/etc/qxd/system.toml"
check "... and out of the system" test ! -e "$R/usr/share/demo/parts/a"

section "refusals"
cp "$R/etc/qxd/system.toml" "$T/system.toml.before"
G=$(cur_gen)
refuse "file conflict is refused" "conflict over files" rv install evil
check "... system.toml restored" cmp "$R/etc/qxd/system.toml" "$T/system.toml.before"
check "... no generation was made" test "$(cur_gen)" = "$G" -a -z "$(ls -d "$R"/qxd/gens/.build-* 2>/dev/null)"
refuse "unknown package" "nothing provides no-such-pkg" rv install no-such-pkg
# A signed package with an entry named "usr<newline>.qxd" next to usr/: a
# line-based check (ls | grep) would see only "usr" and ".qxd".
mkdir -p "$T/sneaky" && zstd -dcq "$(ls "$REPO"/pkgs/hello-*.qpkg | head -n 1)" | tar -C "$T/sneaky" -xf -
sed -i 's/^name=hello$/name=sneaky/' "$T/sneaky/.qxd/meta"
NL='
'
mkdir "$T/sneaky/usr$NL.qxd" && echo boo >"$T/sneaky/usr$NL.qxd/x"
(cd "$T/sneaky" && tar -cf - .qxd/meta .qxd/files usr "usr$NL.qxd") | zstd -q >"$REPO/pkgs/sneaky-1.0-1.x86-64.qpkg"
publish
refuse "files outside /usr are refused, whatever their names" "files outside /usr" rv install sneaky
check "... no generation was made" test "$(cur_gen)" = "$G"
rm "$REPO/pkgs/sneaky-1.0-1.x86-64.qpkg"; publish
# Signed, with a setuid program: the store refuses it from the listing,
# before anything is unpacked.
rm -rf "$T/suid"; mkdir -p "$T/suid" && zstd -dcq "$REPO/pkgs/hello-1.0-1.x86-64.qpkg" | tar -C "$T/suid" -xpf -
sed -i 's/^name=hello$/name=suid/' "$T/suid/.qxd/meta"
rm "$T/suid/usr/bin/hello-sh"; mv "$T/suid/usr/bin/hello" "$T/suid/usr/bin/suid-demo"; chmod 4755 "$T/suid/usr/bin/suid-demo"
(ROVER_TMP=$T; . "$HERE/../lib/store.sh"; manifest_gen "$T/suid" >"$T/suid/.qxd/files")
(cd "$T/suid" && tar -cf - .qxd/meta .qxd/files usr) | zstd -q >"$REPO/pkgs/suid-1.0-1.x86-64.qpkg"
publish
refuse "setuid files are refused by the store, even when signed" "device nodes, FIFOs or setuid/setgid files: usr/bin/suid-demo" rv install suid
check "... no generation was made" test "$(cur_gen)" = "$G"
check "... and nothing was unpacked" sh -c "! ls -d '$R'/qxd/store/*-suid-* '$R'/qxd/store/.tmp-* 2>/dev/null | grep -q ."
rm "$REPO/pkgs/suid-1.0-1.x86-64.qpkg"; publish
refuse "unknown profile" 'unknown profile "kde-moon"' sh -c "sed 's/^profile = .*/profile = \"kde-moon\"/' '$R/etc/qxd/system.toml' >'$T/bad.toml' && '$ROVER' --root '$R' --config '$T/bad.toml' switch"
refuse "hardware map: missing driver package" "nothing provides no-such-intel-driver" \
    sh -c "sed 's/^gpu = .*/gpu = [\"intel\"]/' '$R/etc/qxd/system.toml' >'$T/bad.toml' && '$ROVER' --root '$R' --config '$T/bad.toml' switch"
cat >"$T/bad.toml" <<'EOF'
[system]
hostname = 42
colour = "red"
channel = "nightly"
[repo]
url = ["x"]
EOF
refuse "schema: wrong type" '"system.hostname" must be str' rv --config "$T/bad.toml" check
check "schema: all errors at once" sh -c "grep -q 'unknown key \"system.colour\"' '$T/refused' && grep -q 'stable testing bleeding' '$T/refused'"
sed 's|^timezone = .*|timezone = "../../etc/shadow"|; s|^hostname = .*|hostname = "mars/../evil"|' "$R/etc/qxd/system.toml" >"$T/bad.toml"
refuse "schema: timezone must be a zone name" '"system.timezone" = "../../etc/shadow" is not a valid value' rv --config "$T/bad.toml" check
check "... and the host name" grep -q '"system.hostname" = "mars/../evil" is not a valid value' "$T/refused"
printf '[system]\nhostname = { a = 1 }\n' >"$T/bad.toml"
refuse "toml: inline tables are rejected" "inline tables are not supported" rv --config "$T/bad.toml" check

cp "$REPO/index" "$T/index.good"; cp "$REPO/index.sig" "$T/index.sig.good"
echo "name=injected" >>"$REPO/index"
refuse "tampered index" "signature is NOT valid" rv switch --force
sed 's|keys/test.pub|keys/lost.pub|' "$R/etc/qxd/system.toml" >"$T/nokey.toml"
refuse "missing key file is named" "no repository key file: $R/etc/qxd/keys/lost.pub" rv --config "$T/nokey.toml" switch --dry-run
cp "$T/index.good" "$REPO/index"
OLDSNAP=$(ls "$REPO"/index-* | grep -v '\.sig$' | sort | head -n 1)
cp "$OLDSNAP" "$REPO/index"; cp "$OLDSNAP.sig" "$REPO/index.sig"
refuse "older snapshot (freeze attack)" "older than" rv switch --force
cp "$T/index.good" "$REPO/index"; cp "$T/index.sig.good" "$REPO/index.sig"
Q=$REPO/pkgs/extra-parts-1-1.x86-64.qpkg
cp "$Q" "$T/q.good"; printf 'x' >>"$Q"
rm -rf "$R"/qxd/store/*-extra-parts-* "$R"/qxd/cache/pkgs/extra-parts-*
refuse "tampered package" "checksum mismatch" rv install extra-parts
cp "$T/q.good" "$Q"

section "crashes"
sed -i 's/^hostname = .*/hostname = "deimos"/' "$R/etc/qxd/system.toml"
G=$(cur_gen)
ROVER_CRASH_AT=BUILD rv switch >"$T/out" 2>&1
check "crash during BUILD leaves a journal" test -f "$R/qxd/state/journal"
check "recover discards it" sh -c "'$ROVER' --root '$R' recover 2>&1 | grep -q discarded"
check "... system unchanged" test "$(cur_gen)" = "$G" -a "$(cat "$R/etc/hostname")" = phobos
ROVER_CRASH_AT=ACTIVATE rv switch >"$T/out" 2>&1
check "crash during ACTIVATE: recover completes it" sh -c "'$ROVER' --root '$R' recover 2>&1 | grep -q 'completing the interrupted activation'"
check "... new generation active" test "$(cat "$R/etc/hostname")" = deimos -a "$(cur_gen)" != "$G"

section "activation policy"
B=$(gen_of)
LIB=$R/qxd/gens/$B/usr/lib/libgreet.so.1.0.0
printf '7f00-7f01 r-xp 0 08:01 1 %s\n' "$LIB" >"$T/maps"
set_version libgreet 3.0
check "build libgreet 3.0" "$ROVER" build -o "$REPO/pkgs" "$T/recipes/libgreet"
check "publish" publish
ROVER_MAPS=$T/maps rv switch >"$T/sw.out" 2>&1
cp "$T/sw.out" "$T/sw1.out"
check "library in use -> activation at next boot" grep -q "after a reboot" "$T/sw.out"
check "... running system untouched, default moved" test "$(gen_of)" = "$B" -a "$(cur_gen)" != "$B"
check "boot menu lists the new generation first" sh -c "grep '^/' '$R/boot/limine.conf' | head -n 1 | grep -q 'generation $(cur_gen) '"
set_version linux 7.3.3
sed -i 's/^kernel=.*/kernel=7.3.3-qxd/' "$T/recipes/linux/QBUILD"
check "build linux 7.3.3" "$ROVER" build -o "$REPO/pkgs" "$T/recipes/linux"
check "publish" publish
rv switch --gen "$B" --live >/dev/null 2>&1
printf '\n[users.bob]\nfull_name = "Bob"\n' >>"$R/etc/qxd/system.toml"
rv switch >"$T/sw.out" 2>&1
check "kernel change (activation=boot) -> next boot" grep -q "after a reboot" "$T/sw.out"
check "both kernels on the ESP" test -f "$R/boot/qxd/7.3.2-qxd/vmlinuz" -a -f "$R/boot/qxd/7.3.3-qxd/vmlinuz"
check "... the new user waits for the reboot" sh -c "! grep -q '^bob:' '$R/etc/passwd'"
# Reboot: qxd-boot points /run/qxd/booted at the default generation, then
# runit stage 1 runs rover activate.
ln -sfn "../../qxd/gens/$(cur_gen)" "$R/run/qxd/booted"
check "rover activate after the reboot" rv activate
check "... the new user exists now" grep -q '^bob:x:' "$R/etc/passwd"
check "... and is recorded" test "$(cat "$R/qxd/state/activated")" = "$(cur_gen)"
check "... a second run has nothing to do" sh -c "test -z \"\$('$ROVER' --root '$R' activate 2>&1)\""

section "garbage collection"
N=$(ls "$R/qxd/gens" | grep -c '^[0-9]*$')
check "gc --keep 2" rv gc --keep 2
check "old generations removed" test "$(ls "$R/qxd/gens" | grep -c '^[0-9]*$')" -lt "$N"
check "booted and current kept" test -d "$R/qxd/gens/$(gen_of)" -a -d "$R/qxd/gens/$(cur_gen)"
check "unreferenced store entries removed" sh -c "! ls '$R/qxd/store' | grep -q -- '-libgreet1-1.0-'"
check "store verifies" rv verify
F=$(find "$R/qxd/store" -path '*-hello-*/usr/bin/hello-sh' | head -n 1)
cp "$F" "$T/hello-sh"; chmod u+w "$F"; echo "# evil" >>"$F"
refuse "corrupted store file detected" "BROKEN" rv verify
cat "$T/hello-sh" >"$F"

section "machine facts in the boot menu"
cp "$R/etc/fstab" "$T/fstab.saved"
fallocate -l 4M "$R/swapfile" && sync "$R/swapfile"
OFF=$(filefrag -v "$R/swapfile" | awk '$1 == "0:" { sub(/\.\..*/, "", $4); print $4; exit }')
printf 'UUID=1234-root / ext4 rw,noatime 0 1\n/swapfile none swap defaults 0 0\n' >"$R/etc/fstab"
printf '# <name> <device> <key> <options>\nqxdroot UUID=abcd-luks none luks,discard,x-initrd.attach\ndata UUID=ef01 /etc/keys/data luks\n' >"$R/etc/crypttab"
check "rover boot" rv boot
check "LUKS root from /etc/crypttab (x-initrd.attach only)" sh -c "grep -q 'cmdline: root=UUID=1234-root rw qxd.luks=qxdroot:UUID=abcd-luks resume=' '$R/boot/limine.conf' && ! grep -q 'qxd.luks=data' '$R/boot/limine.conf'"
check "hibernation: resume= and the swap file offset from /etc/fstab" grep -q "resume=UUID=1234-root resume_offset=$OFF init=" "$R/boot/limine.conf"
rm "$R/swapfile"
rv boot >"$T/sw.out" 2>&1
check "a missing swap file is named, resume= left out" sh -c "grep -q 'cannot find where /swapfile starts' '$T/sw.out' && ! grep -q 'resume=' '$R/boot/limine.conf'"
cp "$T/fstab.saved" "$R/etc/fstab"; rm "$R/etc/crypttab"

section "several sessions on one system, SDDM"
# A desktop profile plus a window manager, picked at the login screen: the
# default session and the autologin are those of the desktop profile.
R2=$T/multi
check "init a second root" "$ROVER" --root "$R2" init --repo "$REPO" --key "$T/keys/test.pub"
cat >"$R2/etc/qxd/system.toml" <<EOF
[system]
hostname = "venus"
kernel = "none"
keymap = "ru"

[boot]
loader = "none"

[desktop]
profile = "tiny"
sessions = ["tinywm"]
display_manager = "sddm"
autologin = "alex"

[users.alex]
full_name = "Alex"

[repo]
url = ["$REPO"]
keys = ["/etc/qxd/keys/test.pub"]
EOF
check "switch with sessions = [tinywm]" "$ROVER" --root "$R2" switch
G2=$R2/qxd/gens/1
check "both sessions are installed" test -f "$G2/usr/share/wayland-sessions/tinywm.desktop" -a -x "$G2/usr/bin/hello"
check "the default session is the desktop profile's" test "$(cat "$G2/etc/qxd/session")" = tiny
check "keymap ru: Latin first, Alt+Shift switches (qxd-session)" sh -c "grep -qx 'XKB_DEFAULT_LAYOUT=us,ru' '$G2/etc/qxd/keyboard' && grep -qx 'XKB_DEFAULT_OPTIONS=grp:alt_shift_toggle' '$G2/etc/qxd/keyboard'"
check "... the same for Xorg" sh -c "grep -q 'Option \"XkbLayout\" \"us,ru\"' '$G2/etc/X11/xorg.conf.d/00-keyboard.conf' && grep -q 'Option \"XkbOptions\" \"grp:alt_shift_toggle\"' '$G2/etc/X11/xorg.conf.d/00-keyboard.conf'"
check "... and for Plasma" sh -c "grep -qx 'LayoutList=us,ru' '$G2/etc/xdg/kxkbrc' && grep -qx 'Options=grp:alt_shift_toggle' '$G2/etc/xdg/kxkbrc'"
check "SDDM theme breeze without qxd-theme" grep -qx 'Current=breeze' "$G2/etc/sddm.conf.d/10-qxd.conf"
check "user services of both profiles" sh -c "grep -qx demo-user '$G2/etc/qxd/user-services' && grep -qx demo-wm-bar '$G2/etc/qxd/user-services'"
check "display manager from the config, not from the window manager's profile" test -L "$R2/var/service/sddm"
check "... and no greetd" test ! -e "$G2/etc/greetd/config.toml"
check "SDDM logs alex into the desktop profile's session" sh -c "grep -qx 'User=alex' '$G2/etc/sddm.conf.d/10-qxd.conf' && grep -qx 'Session=tiny.desktop' '$G2/etc/sddm.conf.d/10-qxd.conf'"
check "SDDM greeter on X11 without KWin or weston" grep -qx 'DisplayServer=x11' "$G2/etc/sddm.conf.d/10-qxd.conf"
check "the sddm system user" grep -q '^sddm:x:' "$R2/etc/passwd"
sed -i 's/^profile = "tiny"$/profile = "none"/' "$R2/etc/qxd/system.toml"
refuse "sessions without a desktop profile" "desktop.sessions needs desktop.profile" "$ROVER" --root "$R2" switch

section "restore points (Btrfs snapshots before updates)"
sed -i 's/^\[storage\]$/[storage]\nsnapshots = true/' "$R/etc/qxd/system.toml"
sed -i 's/^hostname = .*/hostname = "mars2"/' "$R/etc/qxd/system.toml"
rv switch >"$T/snap.out" 2>&1; _st=$?
check "not the Btrfs layout: the switch goes on and says why there is no restore point" sh -c "test $_st = 0 && grep -q 'no restore point: snapshots need / on the subvolume @' '$T/snap.out'"
refuse "rover snapshot list outside the Btrfs layout" "restore points need the Btrfs layout of qxd-install" rv snapshot list
if [ "$(id -u)" != 0 ] || ! command -v mkfs.btrfs >/dev/null || ! command -v btrfs >/dev/null || ! command -v losetup >/dev/null; then
    echo "  skip  (needs root, mkfs.btrfs, btrfs and losetup)"
else
    # The layout of qxd-install: / on @, /home on @home, @snapshots on
    # /.snapshots. The root of the tests above moves onto it.
    BI=$T/btrfs.img BT=$T/btop RB=$T/broot
    truncate -s 512M "$BI"
    mkfs.btrfs -q "$BI"
    BLOOP=$(losetup -f --show "$BI")
    trap 'umount "$RB/.snapshots" "$RB/home" "$RB" "$BT" 2>/dev/null; losetup -d "$BLOOP" 2>/dev/null; [ -n "${TEST_KEEP:-}" ] || rm -rf "$T"' EXIT
    mkdir -p "$BT" "$RB"
    mount "$BLOOP" "$BT"
    for _sv in @ @home @snapshots; do btrfs -q subvolume create "$BT/$_sv"; done
    cp -a "$R"/. "$BT/@/"
    cp -a "$BT/@/home/." "$BT/@home/"
    rm -rf "$BT/@/home" && mkdir "$BT/@/home"
    mount_root() {
        mount -o subvol=@ "$BLOOP" "$RB" && mount -o subvol=@home "$BLOOP" "$RB/home" &&
            mkdir -p "$RB/.snapshots" && mount -o subvol=@snapshots "$BLOOP" "$RB/.snapshots"
    }
    umount_root() { umount "$RB/.snapshots" "$RB/home" "$RB"; }
    mount_root
    rr() { "$ROVER" --root "$RB" "$@"; }
    pre() { find "$RB/.snapshots" -mindepth 1 -maxdepth 1 -type d -name 'pre-update-*' | sort; }
    G0=$(readlink "$RB/qxd/gens/current")
    sed -i 's/^snapshots = true$/snapshots = true\nsnapshots_keep = 2/; s/^hostname = .*/hostname = "phobos"/' "$RB/etc/qxd/system.toml"
    rr switch >"$T/snap1.out" 2>&1; _st=$?
    check "switch takes a restore point before it changes anything" sh -c "test $_st = 0 && grep -q 'restore point pre-update-' '$T/snap1.out' || { cat '$T/snap1.out'; exit 1; }"
    SN=$(pre | tail -n 1)
    check "... one read-only snapshot in /.snapshots" sh -c "test $(pre | wc -l) = 1 && btrfs property get -ts '$SN' ro | grep -qx ro=true"
    check "... of the state before: generation $G0 is its default" sh -c "test \"\$(readlink '$SN/qxd/gens/current')\" = $G0 && test \"\$(readlink '$RB/qxd/gens/current')\" != $G0"
    check "... without the switch's journal, /.snapshots or /home in it" sh -c "test ! -e '$SN/qxd/state/journal' && test -z \"\$(ls -A '$SN/.snapshots')\" && test -d '$SN/home' && test ! -e '$SN/home/alex'"
    check "... its note: when and why" sh -c "grep -q '^date=20' '$SN.info' && grep -qx 'reason=switch' '$SN.info' && grep -qx 'from=$G0' '$SN.info'"
    N1=${SN##*/}
    K0=$(sed -n 's/^kernel=//p' "$SN/qxd/gens/$G0/meta")
    check "boot menu: a Restore points directory after the generations" sh -c "awk '/^\\/Qxd Linux/ { g = NR } /^\\/Restore points\$/ { r = NR } END { exit !(g && r > g) }' '$RB/boot/limine.conf'"
    check "... with an entry that restores $N1 through qxd-boot" grep -q "^    cmdline: root=UUID=1234-root rw rootflags=subvol=@ init=/qxd/gens/current/usr/lib/qxd/qxd-boot qxd.restore=$N1 quiet\$" "$RB/boot/limine.conf"
    check "... titled with its generation and kernel, explained in a comment" sh -c "grep -qx '//$N1: generation $G0, kernel $K0' '$RB/boot/limine.conf' && grep -q '^    comment: 20[0-9-]* [0-9:]* UTC, before an update (generation $G0 was the default)\$' '$RB/boot/limine.conf'"
    check "rover snapshot list" sh -c "'$ROVER' --root '$RB' snapshot list | grep -q '^$N1 .* $G0 *$K0 *before an update (generation $G0 was the default)\$'"

    sed -i 's/^hostname = .*/hostname = "deimos"/' "$RB/etc/qxd/system.toml"
    rr switch >"$T/snap2.out" 2>&1
    sed -i 's/^hostname = .*/hostname = "olympus"/' "$RB/etc/qxd/system.toml"
    rr switch >"$T/snap.out" 2>&1
    check "snapshots_keep = 2: the oldest automatic restore point goes" sh -c "test $(pre | wc -l) = 2 && test ! -e '$SN' && test ! -e '$SN.info' && grep -q 'old restore point $N1 removed' '$T/snap.out' ||
        { ls '$RB/.snapshots'; echo N1=$N1; cat '$T/snap2.out' '$T/snap.out'; exit 1; }"
    check "... and leaves the boot menu" sh -c "! grep -q 'qxd.restore=$N1\\( \\|\$\\)' '$RB/boot/limine.conf' && test \$(grep -c '^//pre-update-' '$RB/boot/limine.conf') = 2"
    sed -i 's/^hostname = .*/hostname = "tharsis"/' "$RB/etc/qxd/system.toml"
    rr switch --no-snapshot >"$T/snap.out" 2>&1; _st=$?
    check "switch --no-snapshot" sh -c "test $_st = 0 && test $(pre | wc -l) = 2 && ! grep -q 'restore point' '$T/snap.out'"

    check "snapshot create NAME NOTE: by hand" rr snapshot create keep-me "before trying sway"
    check "... read-only, with its note, in the menu" sh -c "btrfs property get -ts '$RB/.snapshots/keep-me' ro | grep -qx ro=true && grep -qx 'note=before trying sway' '$RB/.snapshots/keep-me.info' && grep -q '^//keep-me: generation' '$RB/boot/limine.conf'"
    sed -i 's/^hostname = .*/hostname = "elysium"/' "$RB/etc/qxd/system.toml"
    rr switch >"$T/snap.out" 2>&1
    check "... never removed by snapshots_keep" sh -c "test -d '$RB/.snapshots/keep-me' && test $(pre | wc -l) = 2"
    refuse "names of automatic snapshots are rover's" "are for rover's own snapshots" rr snapshot create pre-update-mine
    refuse "a snapshot name is not a path" "bad snapshot name" rr snapshot create ../escape
    refuse "an existing name" "snapshot keep-me already exists" rr snapshot create keep-me

    # A kernel only a snapshot still has: rover puts it back onto the ESP
    # for the restore entry, and gc keeps it there while the snapshot lives.
    btrfs -q subvolume snapshot "$RB" "$RB/.snapshots/old-kernel"
    OG=$(readlink "$RB/.snapshots/old-kernel/qxd/gens/current")
    sed -i 's/^kernel=.*/kernel=6.99.1-qxd/' "$RB/.snapshots/old-kernel/qxd/gens/$OG/meta"
    mkdir -p "$RB/.snapshots/old-kernel/qxd/gens/$OG/usr/lib/modules/6.99.1-qxd"
    echo "old kernel" >"$RB/.snapshots/old-kernel/qxd/gens/$OG/usr/lib/modules/6.99.1-qxd/vmlinuz"
    btrfs property set -ts "$RB/.snapshots/old-kernel" ro true
    check "rover boot: a restore point's kernel comes back to the ESP from the snapshot" sh -c "'$ROVER' --root '$RB' boot >/dev/null 2>&1 && grep -qx 'old kernel' '$RB/boot/qxd/6.99.1-qxd/vmlinuz' && grep -qx '//old-kernel: generation $OG, kernel 6.99.1-qxd' '$RB/boot/limine.conf'"
    check "... gc keeps it while the snapshot is there" sh -c "'$ROVER' --root '$RB' gc >/dev/null 2>&1 && test -f '$RB/boot/qxd/6.99.1-qxd/vmlinuz'"
    check "snapshot delete" rr snapshot delete old-kernel
    check "... then gc takes the kernel off the ESP" sh -c "test ! -e '$RB/.snapshots/old-kernel' && '$ROVER' --root '$RB' gc >/dev/null 2>&1 && test ! -e '$RB/boot/qxd/6.99.1-qxd'"

    N2=$(pre | head -n 1); N2=${N2##*/}
    G2=$(readlink "$RB/.snapshots/$N2/qxd/gens/current")
    check "snapshot restore NAME: asked for the next boot" rr snapshot restore "$N2"
    check "... the first menu entry restores it, so it is what boots" sh -c "awk '/^\\// { print; exit }' '$RB/boot/limine.conf' | grep -qx '/Restore snapshot $N2 (asked for with rover snapshot restore)' && awk '/^    cmdline:/ { print; exit }' '$RB/boot/limine.conf' | grep -q ' qxd.restore=$N2 quiet\$'"
    check "... the list says so" sh -c "'$ROVER' --root '$RB' snapshot list | grep -q '^$N2 .*\\[restored at the next boot\\]'"
    refuse "... it cannot be deleted meanwhile" "is to be restored at the next boot" rr snapshot delete "$N2"
    sed -i 's/^hostname = .*/hostname = "hellas"/' "$RB/etc/qxd/system.toml"
    rr switch --no-snapshot >"$T/snap.out" 2>&1; _st=$?
    check "... a switch meanwhile is warned about" sh -c "test $_st = 0 && grep -q 'snapshot $N2 is to be restored at the next boot: it sets this update aside' '$T/snap.out'"
    check "snapshot restore --cancel" sh -c "'$ROVER' --root '$RB' snapshot restore --cancel >/dev/null 2>&1 && test ! -e '$RB/qxd/state/restore-next' && awk '/^\\// { print; exit }' '$RB/boot/limine.conf' | grep -q '^/Qxd Linux - generation'"
    refuse "snapshot restore of a snapshot that is not there" "no snapshot nothing-here" rr snapshot restore nothing-here

    # qxd-boot did not restore (it said why in /run/qxd/restore): rover
    # activate reports it and takes the asked-for restore out of the menu.
    rr snapshot restore "$N2" >/dev/null 2>&1
    printf 'snapshot=%s\nresult=failed\nreason=no snapshot %s in @snapshots\n' "$N2" "$N2" >"$RB/run/qxd/restore"
    rr activate >"$T/snap.out" 2>&1
    check "a restore that failed at boot is reported by rover activate" grep -q "snapshot $N2 was not restored: no snapshot $N2 in @snapshots" "$T/snap.out"
    check "... and is no longer asked for" sh -c "test ! -e '$RB/qxd/state/restore-next' && ! grep -q '^/Restore snapshot' '$RB/boot/limine.conf'"

    # What qxd-boot does for qxd.restore=$N2 (system/tests/run.sh tests that
    # part): @ moves aside, a writable copy of the snapshot takes its place,
    # with the note. Then rover activate runs in the restored root.
    HOST_BEFORE=$(grep '^hostname' "$RB/.snapshots/$N2/etc/qxd/system.toml")
    umount_root
    mv "$BT/@" "$BT/@snapshots/before-restore-20261216-120000"
    btrfs -q subvolume snapshot "$BT/@snapshots/$N2" "$BT/@"
    printf 'snapshot=%s\naside=@snapshots/before-restore-20261216-120000\n' "$N2" >"$BT/@/qxd/state/restored"
    mount_root
    rr activate >"$T/snap.out" 2>&1
    check "restored root: rover activate says what happened" grep -q "the system was restored to snapshot $N2; the state before it is kept as snapshot before-restore-20261216-120000" "$T/snap.out"
    check "... the boot menu is the restored state's: generation $G2 first" sh -c "awk '/^\\// { print; exit }' '$RB/boot/limine.conf' | grep -q '^/Qxd Linux - generation $G2 '"
    check "... the state set aside is a restore point, with its reason" sh -c "grep -qx '//before-restore-20261216-120000: generation [0-9]*, kernel $K0' '$RB/boot/limine.conf' && grep -qx 'reason=restore' '$RB/.snapshots/before-restore-20261216-120000.info' && '$ROVER' --root '$RB' snapshot list | grep -q '^before-restore-20261216-120000 .*the system before restoring $N2\$'"
    check "... system.toml is that of generation $G2, the edited one kept" sh -c "cmp -s '$RB/qxd/gens/$G2/config.toml' '$RB/etc/qxd/system.toml' && grep -qx '$HOST_BEFORE' '$RB/qxd/state/system.toml.before-restore'"
    check "... the note is gone, the history has it" sh -c "test ! -e '$RB/qxd/state/restored' && grep -q ' restore snapshot=$N2 aside=before-restore-20261216-120000 gen=$G2\$' '$RB/qxd/state/history'"
    check "... /home was not touched" test -f "$RB/home/alex/.profile"
    check "... and nothing more happens at the next boot" sh -c "! '$ROVER' --root '$RB' activate 2>&1 | grep -q 'restored'"
fi

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
