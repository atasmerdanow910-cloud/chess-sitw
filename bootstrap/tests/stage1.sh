#!/bin/sh
# shellcheck disable=SC2016 # the single-quoted scripts expand in the root
# bootstrap/tests/stage1.sh: check the root after stage 1. Everything runs
# inside it (chroot, with the /dev, /proc and /sys of bootstrap/chroot.sh and
# none of the build machine's programs or variables): its shell, coreutils,
# make, compressors. Its libraries are checked the way stage 2 uses them:
# programs compiled against their headers and run in the root. With its own
# clang (bootstrap/stage1/02-llvm.sh) the root compiles C and C++ by itself
# and builds zlib from source with configure, make and make test; with the
# tools of bootstrap/stage1/03-chroot-tools.sh it builds a small project with
# each build system stage 2 meets (autoreconf, CMake, Meson, bison and flex,
# gperf, gettext, texinfo).
#
#   sh bootstrap/tests/stage1.sh
#
# Needs root (chroot, mount) and the tools of stage 0 ($QXD_TOOLS).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../env.sh"
. "$here/../chroot.sh"

S=$QXD_SYSROOT T=$QXD_TOOLS TGT=$QXD_TARGET
CC=$T/bin/$TGT-clang
READELF=$T/bin/llvm-readelf
SRC=$here/stage1
[ -x "$CC" ] || die "no stage-0 cross compiler $CC"
[ -x "$S/usr/bin/bash" ] || die "no stage-1 root in $S (bootstrap/stage1/01-cross-tools.sh)"
[ "$(id -u)" = 0 ] || die "needs root: the programs run in chroot $S"

D=$(mktemp -d "$S/tmp/stage1-test.XXXXXX")
IN=/tmp/${D##*/} # the same directory, as seen inside the root
trap 'chroot_umount "$S"; rm -rf "$D"' EXIT
trap 'exit 130' HUP INT TERM
chroot_mount "$S"

pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; }
# run NAME EXPECTED-OUTPUT CMD...: CMD exits 0 and prints exactly EXPECTED-OUTPUT.
run() {
    _n=$1 _want=$2
    shift 2
    if _got=$("$@" 2>&1); then
        if [ "$_got" = "$_want" ]; then ok "$_n: $_got"; else bad "$_n: printed '$_got', want '$_want'"; fi
    else
        bad "$_n: exit $? ($(echo "$_got" | tail -n 3 | tr '\n' ' '))"
    fi
}
# like NAME REGEX CMD...: CMD exits 0 and the first line it prints matches REGEX.
like() {
    _n=$1 _re=$2
    shift 2
    if _got=$("$@" 2>&1); then
        _got=$(echo "$_got" | head -n 1)
        if echo "$_got" | grep -qE -- "$_re"; then ok "$_n: $_got"; else bad "$_n: printed '$_got', want /$_re/"; fi
    else
        bad "$_n: exit $? ($(echo "$_got" | tail -n 3 | tr '\n' ' '))"
    fi
}
# inroot CMD...: run inside the root, with its programs only.
inroot() { chroot_run "$S" "$@"; }
# sh_in SCRIPT ARGS...: a shell script run by the root's own sh.
sh_in() {
    _s=$1
    shift
    inroot /usr/bin/sh -c "$_s" sh "$@"
}
# build NAME ARGS...: cross-compile into $D/NAME; a failure is a failed check.
build() {
    _n=$1
    shift
    if _log=$("$CC" "$@" -o "$D/$_n" 2>&1); then return 0; fi
    bad "compile $_n: $(echo "$_log" | grep -m 3 -E 'error|undefined' | tr '\n' ' ')"
    return 1
}
is_elf() { [ "$(head -c 4 "$1" | od -An -c | tr -d ' ')" = 177ELF ]; }
cp -R "$SRC"/. "$D/"
cp "$here"/stage0/hello.c "$here"/stage0/cxx.cpp "$D/"

echo "== programs"
for p in bash sh env ls cp mv rm ln mkdir chmod cat sort uniq tr cut head tail wc tee \
    sha256sum b2sum date stat install mktemp readlink realpath seq expr nproc hostname \
    find xargs diff cmp diff3 sdiff patch grep sed gawk awk tar gzip gunzip zcat \
    xz unxz xzcat zstd unzstd zstdcat bzip2 bunzip2 bzcat make m4 file tic infocmp tput clear; do
    if [ -x "$S/usr/bin/$p" ]; then ok "/usr/bin/$p"; else bad "/usr/bin/$p is missing"; fi
done
for l in libz.so.1 liblzma.so.5 libzstd.so.1 libbz2.so.1.0 libncursesw.so.6 libformw.so.6 \
    libmenuw.so.6 libpanelw.so.6 libncurses++w.so.6 libreadline.so.8 libhistory.so.8 libmagic.so.1; do
    if [ -e "$S/usr/lib/$l" ]; then ok "/usr/lib/$l"; else bad "/usr/lib/$l is missing"; fi
done
# The names programs ask for when they do not know about wide characters.
for l in libncurses.so:libncursesw.so libcurses.so:libncursesw.so libform.so:libformw.so \
    libmenu.so:libmenuw.so libpanel.so:libpanelw.so; do
    if [ "$(readlink "$S/usr/lib/${l%%:*}")" = "${l#*:}" ]; then ok "/usr/lib/${l%%:*} -> ${l#*:}"; else bad "/usr/lib/${l%%:*} is not a link to ${l#*:}"; fi
done
for f in zlib lzma zstd bzlib curses term readline/readline magic; do
    if [ -f "$S/usr/include/$f.h" ]; then ok "/usr/include/$f.h"; else bad "/usr/include/$f.h is missing"; fi
done
for f in zlib liblzma libzstd ncursesw ncurses readline libmagic; do
    _pc=$S/usr/lib/pkgconfig/$f.pc
    if [ -f "$_pc" ] && grep -q '^prefix=/usr$' "$_pc"; then ok "pkg-config: $f.pc (prefix=/usr)"; else bad "pkg-config: $f.pc missing or not prefix=/usr"; fi
done
if [ -f "$S/usr/share/misc/magic.mgc" ]; then ok "/usr/share/misc/magic.mgc"; else bad "/usr/share/misc/magic.mgc is missing"; fi
for t in l/linux x/xterm-256color x/xterm-kitty k/konsole-256color f/foot a/alacritty; do
    if [ -f "$S/usr/share/terminfo/$t" ]; then ok "terminfo: ${t#*/}"; else bad "terminfo: ${t#*/} is missing"; fi
done

echo "== the shell"
like "bash --version" '^GNU bash, version 5\.3\.[0-9]+\([0-9]+\)-release \(x86_64-qxd-linux-gnu\)$' inroot bash --version
# Functions, arrays, arithmetic and process substitution (/dev/fd).
run "bash: functions, arrays, <(...)" "sum=24 words=3 4 5" inroot bash -c '
    twice() { local x=$1; echo $((x * 2)); }
    a=(3 4 5) s=0
    for v in "${a[@]}"; do s=$((s + $(twice "$v"))); done
    read -r w < <(printf "%s\n" "${a[*]}")
    echo "sum=$s words=$w"'
run "sh is bash in POSIX mode" "y 42" sh_in 'set -o | grep -q "^posix[[:space:]]*on" && printf "y %s\n" $((6 * 7))'
out=$(inroot ldd /usr/bin/bash 2>&1) || true
case $out in
*"not found"*) bad "ldd /usr/bin/bash: a library is not found: $(echo "$out" | grep 'not found' | tr '\n' ' ')" ;;
*"libc.so.6 => /usr/lib/libc.so.6"*) ok "ldd runs in the root: bash needs $(echo "$out" | grep -c '=>') libraries, all found" ;;
*) bad "ldd /usr/bin/bash: $(echo "$out" | head -n 3 | tr '\n' ' ')" ;;
esac

echo "== coreutils, findutils, diffutils, patch"
like "coreutils version" '^ls \(GNU coreutils\) 9\.10$' inroot ls --version
run "sort, head, tr" "100 99 98" sh_in 'seq 1 100 | sort -rn | head -n 3 | tr "\n" " " | sed "s/ \$//"'
run "sha256sum" "$(printf 'qxd\n' | sha256sum | cut -d' ' -f1)" sh_in 'printf "qxd\n" | sha256sum | cut -d" " -f1'
run "b2sum" "$(printf 'qxd\n' | b2sum | cut -d' ' -f1)" sh_in 'printf "qxd\n" | b2sum | cut -d" " -f1'
run "date" "1970-01-01T00:00:00+0000" inroot date -u -d @0 +%Y-%m-%dT%H:%M:%S%z
run "stat on /tmp" "1777" inroot stat -c %a /tmp
run "nproc" "$(nproc)" inroot nproc
run "wc counts characters, not bytes" "6 12" sh_in 'printf "привет" | wc -m | tr -d "\n"; printf " "; printf "привет" | wc -c'
run "find and xargs" "libz.so.1.3.2" sh_in 'find /usr/lib -maxdepth 1 -name "libz.so.*" -type f -print0 | xargs -0 -n 1 basename'
run "diff -u, patch, cmp" "patched" sh_in '
    cd "$1" && mkdir dp && cd dp || exit 1
    seq 1 50 >a && seq 1 50 | sed "s/^25\$/twenty-five/" >b
    diff -u a b >ab.patch; [ $? = 1 ] || exit 1
    cp a c && patch -s c ab.patch && cmp c b && echo patched' sh "$IN"

echo "== text tools in UTF-8"
run "grep -E" "2" sh_in 'printf "one\ntwo\nthree\n" | grep -cE "t(wo|hree)"'
run "grep -i on Cyrillic" "1" sh_in 'printf "ПРИВЕТ, мир\nhello\n" | grep -ic привет'
run "sed -E" "qxd hello" sh_in 'echo "hello qxd" | sed -E "s/(hello) (qxd)/\2 \1/"'
run "sed \\U on Cyrillic" "ЁЖИК QXD" sh_in 'echo "ёжик qxd" | sed "s/.*/\U&/"'
like "gawk version" '^GNU Awk 5\.3\.2' inroot gawk --version
run "gawk" "1048576 ПРИВЕТ QXD" inroot gawk 'BEGIN { printf "%d %s\n", 2^20, toupper("привет qxd") }'
run "awk is gawk" "gawk" inroot readlink /usr/bin/awk
printf '%s\n' "define(\`NAME', \`Qxd')dnl" 'hello NAME, eval(6*7)' >"$D/t.m4"
run "m4" "hello Qxd, 42" inroot m4 "$IN/t.m4"
mkdir "$D/mk" && cp "$D/Makefile.test" "$D/mk/Makefile"
run "make -j4" "abcd via make 4.4.1" inroot make -s -j4 --no-print-directory -C "$IN/mk"

echo "== compressors and tar"
run "gzip, bzip2, xz, zstd: pack, test, unpack" "gzip bzip2 xz zstd" sh_in '
    cd "$1" && mkdir pk && cd pk && seq 1 100000 >n || exit 1
    gzip -9 -k n && bzip2 -9 -k n && xz -9 -k n && zstd -19 -q -k n || exit 1
    gzip -t n.gz && bzip2 -t n.bz2 && xz -t n.xz && zstd -t -q n.zst || exit 1
    zcat n.gz | cmp - n && bzcat n.bz2 | cmp - n && xzcat n.xz | cmp - n && zstdcat n.zst | cmp - n &&
        echo gzip bzip2 xz zstd' sh "$IN"
# zstd was built with zlib and liblzma: it unpacks their formats too.
run "zstd unpacks .gz and .xz" "yes" sh_in 'cd "$1/pk" && zstd -dcq n.gz | cmp - n && zstd -dcq n.xz | cmp - n && echo yes' sh "$IN"
run "tar with each compressor (and back, found by its magic)" "gzip bzip2 xz zstd" sh_in '
    cd "$1" && mkdir -p tar/tree/sub && cd tar && seq 1 20000 >tree/sub/numbers && echo qxd >tree/name || exit 1
    done=""
    for z in gzip bzip2 xz zstd; do
        tar -c --$z -f t.$z tree && mkdir x.$z && tar -x -f t.$z -C x.$z && diff -r tree x.$z/tree || exit 1
        done="$done${done:+ }$z"
    done
    echo "$done"' sh "$IN"
like "file: an ELF program" '^ELF 64-bit LSB pie executable, x86-64, .*interpreter /lib64/ld-linux-x86-64\.so\.2' inroot file -b /usr/bin/bash
like "file: zstd data" '^Zstandard compressed data' inroot file -b "$IN/tar/t.zstd"
run "file: MIME type" "application/x-xz" inroot file -b --mime-type "$IN/tar/t.xz"

echo "== terminals"
run "tput reads terminfo" "8 256 256" sh_in 'printf "%s %s %s\n" "$(tput -T linux colors)" "$(tput -T xterm-256color colors)" "$(tput -T xterm-kitty colors)"'
like "infocmp" '^xterm-kitty[|]KovIdTTY,' sh_in 'infocmp -x xterm-kitty | grep -v "^#"'

echo "== the libraries, used by programs (cross-compiled, run in the root)"
build packers -O2 "$D/packers.c" -lz -llzma -lzstd -lbz2 &&
    run "zlib, liblzma, libzstd, libbz2" "zlib=OK xz=OK zstd=OK bzip2=OK" inroot "$IN/packers"
build terminfo -O2 "$D/terminfo.c" -lncursesw &&
    run "ncursesw reads terminfo" "linux=8 xterm-256color=256 xterm-kitty=256 konsole-256color=256 foot=256 alacritty=256" \
        inroot "$IN/terminfo" linux xterm-256color xterm-kitty konsole-256color foot alacritty
build readline -O2 "$D/readline.c" -lreadline &&
    run "readline and its history" "history=3 last=third" sh_in 'printf "first\nsecond\n\nthird\n" | "$1/readline"' sh "$IN"
build magic -O2 "$D/magic.c" -lmagic &&
    like "libmagic with the root's database" '^/usr/bin/bash: ELF 64-bit LSB pie executable, x86-64' inroot "$IN/magic" /usr/bin/bash

echo "== every program finds its libraries; hardening"
nprog=0 missing='' nopie='' nonow='' norelro='' xstack=''
for f in "$S"/usr/bin/* "$S"/usr/lib/*.so.*; do
    if [ ! -f "$f" ] || [ -L "$f" ] || ! is_elf "$f"; then continue; fi
    _d=$("$READELF" -d "$f" 2>/dev/null) _l=$("$READELF" -l "$f" 2>/dev/null)
    for _n in $(echo "$_d" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'); do
        [ -e "$S/usr/lib/$_n" ] || missing="$missing ${f#"$S"}:$_n"
    done
    case $f in */usr/bin/*) ;; *) continue ;; esac
    nprog=$((nprog + 1))
    "$READELF" -h "$f" | grep -q 'Type: *DYN' || nopie="$nopie ${f#"$S"}"
    echo "$_d" | grep -qE '\(FLAGS\).*BIND_NOW|\(FLAGS_1\).*NOW' || nonow="$nonow ${f#"$S"}"
    echo "$_l" | grep -q GNU_RELRO || norelro="$norelro ${f#"$S"}"
    echo "$_l" | grep GNU_STACK | grep -q 'RWE' && xstack="$xstack ${f#"$S"}"
done
if [ -z "$missing" ]; then ok "every library a program or library needs is in /usr/lib"; else bad "missing libraries:$missing"; fi
if [ -z "$nopie" ]; then ok "$nprog programs: all position-independent (PIE)"; else bad "not PIE:$nopie"; fi
if [ -z "$nonow" ]; then ok "$nprog programs: all bound now (-z now)"; else bad "not -z now:$nonow"; fi
if [ -z "$norelro" ]; then ok "$nprog programs: all with RELRO"; else bad "no RELRO:$norelro"; fi
if [ -z "$xstack" ]; then ok "$nprog programs: none with an executable stack"; else bad "executable stack:$xstack"; fi

echo "== no GCC, no build paths"
nelf=0 gcc='' rpath='' paths=''
find "$S/usr/bin" "$S/usr/lib" -type f >"$D/files"
while read -r f; do
    is_elf "$f" || case $f in *.a) ;; *) continue ;; esac
    nelf=$((nelf + 1))
    if "$READELF" -p .comment "$f" 2>/dev/null | grep -q 'GCC:'; then gcc="$gcc ${f#"$S"}"; fi
    case $f in *.a | *.o) ;; *)
        # shellcheck disable=SC2016 # a literal $ORIGIN
        if "$READELF" -d "$f" 2>/dev/null | grep -E '\((RPATH|RUNPATH)\)' | grep -vqF '[$ORIGIN]'; then
            rpath="$rpath ${f#"$S"}"
        fi ;;
    esac
    if grep -qF -e "$QXD_WORK" -e "$S" -e "$T" "$f"; then paths="$paths ${f#"$S"}"; fi
done <"$D/files"
if [ -z "$gcc" ]; then ok "$nelf ELF files and archives: none compiled by GCC"; else bad "compiled by GCC:$gcc"; fi
if [ -z "$rpath" ]; then ok "no RPATH/RUNPATH but \$ORIGIN"; else bad "RPATH/RUNPATH in:$rpath"; fi
if [ -z "$paths" ]; then ok "no build path ($QXD_WORK, $S, $T) inside any binary"; else bad "build paths in $(echo "$paths" | wc -w) files:$(echo "$paths" | cut -c1-300)"; fi
la=$(find "$S/usr/lib" -name '*.la' | sed "s|^$S||" | tr '\n' ' ')
if [ -z "$la" ]; then ok "no libtool archives (.la)"; else bad "libtool archives: $la"; fi

echo "== the root's own compiler"
if [ ! -x "$S/usr/bin/clang" ]; then
    bad "no /usr/bin/clang in the root yet (bootstrap/stage1/02-llvm.sh)"
else
    like "clang --version" "^clang version $LLVM_VER" inroot clang --version
    run "clang's default target" "$TGT" inroot clang -dumpmachine
    run "cc is clang" "clang" inroot readlink /usr/bin/cc
    like "ld is LLD" "^LLD $LLVM_VER \\(compatible with GNU linkers\\)" inroot ld --version
    rtlib=$(inroot cc -print-libgcc-file-name 2>&1 || true)
    if [ "$rtlib" = "/usr/lib/clang/${LLVM_VER%%.*}/lib/$TGT/libclang_rt.builtins.a" ] && [ -f "$S$rtlib" ]; then
        ok "runtime library: $rtlib"
    else
        bad "runtime library: '$rtlib' (missing, or not compiler-rt in the root)"
    fi
    for t in ar nm ranlib strip objcopy objdump readelf size strings addr2line; do
        if inroot "$t" --version 2>&1 | grep -qi llvm; then ok "$t is LLVM's"; else bad "$t: not LLVM's ($(inroot "$t" --version 2>&1 | head -n 1))"; fi
    done
    if run "cc: hello, compiled and run in the root" "hello from Qxd" sh_in 'cd "$1" && cc -O2 -o hello-native hello.c && ./hello-native' sh "$IN"; then
        _c=$("$READELF" -p .comment "$D/hello-native" | sed -n 's/^ *\[ *[0-9a-f]*\] *//p' | sort -u | tr '\n' ';')
        case $_c in *GCC*) bad "hello-native: GCC in .comment: $_c" ;; *"clang version $LLVM_VER"*) ok "hello-native .comment: $_c" ;; *) bad "hello-native .comment: $_c" ;; esac
    fi
    run "c++: exceptions, threads, thread_local (libc++, libunwind)" \
        "caught: thrown 10 frames down; threads: 10; thread_local destructors: 4" \
        sh_in 'cd "$1" && c++ -O2 -std=c++23 -pthread -o cxx-native cxx.cpp && ./cxx-native' sh "$IN"
    run "cc: the compression libraries" "zlib=OK xz=OK zstd=OK bzip2=OK" \
        sh_in 'cd "$1" && cc -O2 -o packers-native packers.c -lz -llzma -lzstd -lbz2 && ./packers-native' sh "$IN"
    # A package built from source inside the root: zlib's configure (a long
    # shell script), make, and its own tests. lld needs --undefined-version
    # for zlib.map, as in bootstrap/stage1/01-cross-tools.sh.
    cp "$QXD_SOURCES/zlib-1.3.2.tar.xz" "$D/"
    out=$(sh_in 'cd "$1" && tar -xf zlib-1.3.2.tar.xz && cd zlib-1.3.2 &&
        LDFLAGS=-Wl,--undefined-version ./configure --prefix=/usr >configure.out && make -j"$2" >make.out && make test' sh "$IN" "$QXD_JOBS" 2>&1) || true
    case $out in
    *"*** zlib test OK ***"*"*** zlib shared test OK ***"*) ok "zlib built in the root: configure, make, make test (static and shared tests OK)" ;;
    *) bad "zlib in the root: $(echo "$out" | tail -n 5 | tr '\n' ' ')" ;;
    esac
fi

echo "== the build tools of stage 2 (stage 1.3), each building something in the root"
if [ ! -x "$S/usr/bin/meson" ]; then
    bad "no stage 1.3 tools in the root yet (bootstrap/stage1/03-chroot-tools.sh)"
else
    run "perl" "5.44.0 42 ПРИВЕТ" inroot perl -CSA -Mutf8 -e 'printf "%vd %d %s\n", $^V, 6 * 7, uc "привет"'
    run "python3" "3.15.3 zlib bz2 lzma readline curses json sha256" inroot python3 -c '
import sys, zlib, bz2, lzma, readline, curses, json, hashlib
data = b"qxd" * 1000
assert zlib.decompress(zlib.compress(data)) == data
assert bz2.decompress(bz2.compress(data)) == data
assert lzma.decompress(lzma.compress(data)) == data
assert json.loads(json.dumps({"a": [1, 2]})) == {"a": [1, 2]}
assert hashlib.sha256(b"qxd\n").hexdigest() == "'"$(printf 'qxd\n' | sha256sum | cut -d' ' -f1)"'"
print("%d.%d.%d" % sys.version_info[:3], "zlib bz2 lzma readline curses json sha256")'
    run "pkg-config" "1.3.2 -lz" sh_in 'printf "%s %s\n" "$(pkg-config --modversion zlib)" "$(pkg-config --libs zlib)"'
    run "autoreconf, configure, make (autoconf + automake)" "hello from qxd-hello 1.0, zlib 1.3.2" sh_in '
        cd "$1/autotools" && autoreconf -fi >autoreconf.out 2>&1 && ./configure >configure.out &&
            make >make.out && ./qxd-hello' sh "$IN"
    run "cmake + ninja (C++23)" "hello from cmake and ninja: 30" sh_in '
        cd "$1/cmake" && cmake -G Ninja -B build -DCMAKE_BUILD_TYPE=Release >cmake.out &&
            ninja -C build >ninja.out && ./build/hello-cmake' sh "$IN"
    run "meson + ninja (zlib through pkg-config)" "hello from meson, zlib 1.3.2" sh_in '
        cd "$1/meson" && meson setup build >meson.out && ninja -C build >ninja.out && ./build/hello-meson' sh "$IN"
    run "bison + flex" "14 -9" sh_in '
        cd "$1" && bison -d calc.y && flex calc.l && cc -O2 -o calc calc.tab.c lex.yy.c &&
            printf "2+3*4\n(1+2)*-3\n" | ./calc | tr "\n" " " | sed "s/ \$//"' sh "$IN"
    run "gperf" "rover=yes systemd=no clang=yes gcc=no" sh_in '
        cd "$1" && gperf keywords.gperf >keywords.c && cc -O2 -o keywords keywords.c && ./keywords rover systemd clang gcc' sh "$IN"
    run "msgfmt + gettext in Russian" "Привет от Qxd" sh_in '
        cd "$1" && mkdir -p locale/ru/LC_MESSAGES && msgfmt -o locale/ru/LC_MESSAGES/qxd-test.mo ru.po &&
            cc -O2 -o greet greet.c && LC_ALL=ru_RU.UTF-8 ./greet "$1/locale"' sh "$IN"
    run "makeinfo" "Qxd Linux: clang, glibc, runit." sh_in 'cd "$1" && makeinfo --plaintext hello.texi | grep "^Qxd Linux"' sh "$IN"
    run "bc -l" "3.14159265358979323844" sh_in 'echo "scale=20; 4*a(1)" | bc -l'
    like "m4, autoconf, automake versions" '^autoconf \(GNU Autoconf\) 2\.73 automake \(GNU automake\) 1\.19' \
        sh_in 'printf "%s %s\n" "$(autoconf --version | head -n 1)" "$(automake --version | head -n 1)"'
fi

echo "== sizes"
printf '     %-26s %s\n' "programs in /usr/bin" "$(find "$S/usr/bin" \( -type f -o -type l \) | wc -l)"
for f in usr/bin/bash usr/bin/clang usr/lib/libLLVM.so usr/lib/libclang-cpp.so; do
    if [ -e "$S/$f" ]; then printf '     %-26s %s\n' "/$f" "$(du -hL "$S/$f" | cut -f1)"; fi
done
printf '     %-26s %s\n' "the root" "$(du -sh "$S" | cut -f1)"

echo "stage 1: $pass passed, $fail failed"
[ "$fail" = 0 ]
