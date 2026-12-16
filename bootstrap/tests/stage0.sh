#!/bin/sh
# bootstrap/tests/stage0.sh: check the sysroot that bootstrap/stage0/02-sysroot.sh
# built. Programs are compiled by the stage-0 cross clang against it and run
# inside it (chroot, where no file of the build host is visible); static
# programs also run on the host directly.
#
#   sh bootstrap/tests/stage0.sh
#
# Needs root (chroot) and the tools of stage 0 ($QXD_TOOLS).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
. "$here/../env.sh"

S=$QXD_SYSROOT T=$QXD_TOOLS TGT=$QXD_TARGET
CC=$T/bin/$TGT-clang CXX=$T/bin/$TGT-clang++
READELF=$T/bin/llvm-readelf
SRC=$here/stage0
if [ ! -x "$CC" ] || [ ! -f "$S/usr/lib/libc.so.6" ]; then
    die "no stage-0 sysroot in $S (bootstrap/stage0/02-sysroot.sh)"
fi
[ "$(id -u)" = 0 ] || die "needs root: the programs run in chroot $S"

# Test programs live in the sysroot's /tmp while the test runs.
D=$(mktemp -d "$S/tmp/stage0-test.XXXXXX")
trap 'rm -rf "$D"' EXIT
IN=/tmp/${D##*/} # the same directory, as seen inside the chroot
pass=0 fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; }
# run NAME EXPECTED-OUTPUT CMD...: CMD exits 0 and prints exactly EXPECTED-OUTPUT.
run() {
    _n=$1 _want=$2; shift 2
    if _got=$("$@" 2>&1); then
        if [ "$_got" = "$_want" ]; then ok "$_n: $_got"; else bad "$_n: printed '$_got', want '$_want'"; fi
    else
        bad "$_n: exit $? ($(echo "$_got" | tail -n 2 | tr '\n' ' '))"
    fi
}
# like NAME REGEX CMD...: CMD exits 0 and its output matches REGEX.
like() {
    _n=$1 _re=$2; shift 2
    if _got=$("$@" 2>&1); then
        if echo "$_got" | grep -qE -- "$_re"; then ok "$_n: $_got"; else bad "$_n: printed '$_got', want /$_re/"; fi
    else
        bad "$_n: exit $? ($(echo "$_got" | tail -n 2 | tr '\n' ' '))"
    fi
}
# runs NAME CMD...: CMD exits 0.
runs() {
    _n=$1; shift
    if "$@" >/dev/null 2>&1; then ok "$_n"; else bad "$_n: exit $?"; fi
}
# inroot CMD...: run inside the sysroot.
inroot() { chroot "$S" "$@"; }
# build NAME COMPILER ARGS...: compile into $D/NAME; a failure is a failed check.
build() {
    _n=$1 _c=$2; shift 2
    if _log=$("$_c" "$@" -o "$D/$_n" 2>&1); then return 0; fi
    bad "compile $_n: $(echo "$_log" | grep -m 3 -E 'error|undefined' | tr '\n' ' ')"
    return 1
}
interp() { "$READELF" -l "$1" | sed -n 's/.*Requesting program interpreter: \(.*\)]/\1/p'; }
needed() { "$READELF" -d "$1" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p' | tr '\n' ' ' | sed 's/ $//'; }

echo "== layout"
for l in bin:usr/bin sbin:usr/bin lib:usr/lib lib64:usr/lib usr/sbin:bin usr/lib64:lib; do
    if [ "$(readlink "$S/${l%%:*}")" = "${l#*:}" ]; then ok "/${l%%:*} -> ${l#*:}"; else bad "/${l%%:*} is not a link to ${l#*:}"; fi
done
for f in usr/lib/ld-linux-x86-64.so.2 usr/lib/libc.so.6 usr/lib/libm.so.6 usr/lib/libc.so \
    usr/lib/crt1.o usr/lib/Scrt1.o usr/lib/crti.o usr/lib/crtn.o usr/lib/libc.a \
    usr/lib/libgcc_s.so.1 usr/lib/libgcc.a usr/lib/libgcc_eh.a usr/lib/libunwind.so usr/lib/libunwind.a \
    usr/lib/libc++.so.1 usr/lib/libc++abi.so.1 usr/lib/libc++.a usr/lib/libc++abi.a \
    usr/include/stdio.h usr/include/linux/version.h usr/include/c++/v1/vector usr/lib/gconv/IBM866.so \
    usr/lib/locale/C.utf8/LC_CTYPE usr/lib/locale/ru_RU.utf8/LC_MESSAGES/SYS_LC_MESSAGES; do
    if [ -e "$S/$f" ]; then ok "/$f"; else bad "/$f is missing"; fi
done
rt=$("$CC" -print-runtime-dir)
for f in libclang_rt.builtins.a clang_rt.crtbegin.o clang_rt.crtend.o crtbeginS.o crtendS.o; do
    if [ -e "$rt/$f" ]; then ok "compiler-rt: $f"; else bad "compiler-rt: $f is missing from $rt"; fi
done
# The loader at the path every x86-64 glibc program asks for.
if [ "$(cd "$S" && readlink -f lib64/ld-linux-x86-64.so.2)" = "$(cd "$S" && readlink -f usr/lib/ld-linux-x86-64.so.2)" ]; then
    ok "/lib64/ld-linux-x86-64.so.2 is the loader"
else
    bad "/lib64/ld-linux-x86-64.so.2 does not reach the loader"
fi

echo "== glibc"
# libc.so.6 is a program too: it prints the version and the compiler.
banner=$(inroot /usr/lib/libc.so.6 2>&1 || true)
echo "$banner" | sed -n '1p;/[Cc]ompiled by/p' | sed 's/^/     /'
case $banner in *"release version $GLIBC_VER"*) ok "libc.so.6 says glibc $GLIBC_VER" ;; *) bad "libc.so.6 does not say glibc $GLIBC_VER" ;; esac
# glibc prints "Compiled by GNU CC version" and then the compiler's __VERSION__.
case $banner in *"version Clang $LLVM_VER"*) ok "libc.so.6 was compiled by clang $LLVM_VER" ;; *) bad "libc.so.6 does not say Clang $LLVM_VER" ;; esac
run "getconf GNU_LIBC_VERSION" "glibc $GLIBC_VER" inroot /usr/bin/getconf GNU_LIBC_VERSION
case $(inroot /usr/bin/iconv --version 2>&1 | head -n 1) in *"$GLIBC_VER"*) ok "iconv program runs" ;; *) bad "iconv program" ;; esac
runs "localedef runs" inroot /usr/bin/localedef --help
# llvm-libgcc: libgcc_s.so.1 is LLVM's libunwind with the symbol versions of GCC.
syms=$("$T/bin/llvm-nm" -D --defined-only "$S/usr/lib/libgcc_s.so.1" 2>/dev/null || true)
for v in _Unwind_ForcedUnwind@@GCC_3.0 _Unwind_Backtrace@@GCC_3.3 _Unwind_GetCFA@@GCC_3.3 _Unwind_Resume@@GCC_3.0 __gcc_personality_v0@@GCC_3.3.1; do
    if echo "$syms" | grep -q " $v\$"; then ok "libgcc_s.so.1 exports $v"; else bad "libgcc_s.so.1 lacks $v"; fi
done

echo "== no GCC, no build paths"
nelf=0 gcc='' rpath='' paths=''
find "$S/usr/lib" "$S/usr/bin" "$rt" -type f \( -name '*.so*' -o -name '*.o' -o -name '*.a' -o -perm -u+x \) \
    -print 2>/dev/null >"$D/files"
while read -r f; do
    case $(head -c 4 "$f" | od -An -c | tr -d ' ') in
    177ELF) ;;
    *) case $f in *.a) ;; *) continue ;; esac ;;
    esac
    nelf=$((nelf + 1))
    if "$READELF" -p .comment "$f" 2>/dev/null | grep -q 'GCC:'; then gcc="$gcc ${f#"$S"}"; fi
    case $f in *.a | *.o) ;; *)
        # Only $ORIGIN (glibc's gconv modules find their helper libraries next to them).
        # shellcheck disable=SC2016 # a literal $ORIGIN
        if "$READELF" -d "$f" 2>/dev/null | grep -E '\((RPATH|RUNPATH)\)' | grep -vqF '[$ORIGIN]'; then
            rpath="$rpath ${f#"$S"}"
        fi ;;
    esac
    if grep -qF -e "$QXD_WORK" -e "$S" -e "$T" "$f"; then paths="$paths ${f#"$S"}"; fi
done <"$D/files"
if [ -z "$gcc" ]; then ok "$nelf ELF files and archives: none compiled by GCC"; else bad "compiled by GCC:$gcc"; fi
if [ -z "$rpath" ]; then ok "no RPATH/RUNPATH but \$ORIGIN"; else bad "RPATH/RUNPATH in:$rpath"; fi
if [ -z "$paths" ]; then ok "no build path ($QXD_WORK, $S, $T) inside any binary"; else bad "build paths in:$(echo "$paths" | wc -w) files:$(echo "$paths" | cut -c1-300)"; fi

echo "== C programs"
if build hello "$CC" -O2 "$SRC/hello.c"; then
    if [ "$(interp "$D/hello")" = /lib64/ld-linux-x86-64.so.2 ]; then ok "hello: interpreter /lib64/ld-linux-x86-64.so.2"; else bad "hello: interpreter $(interp "$D/hello")"; fi
    if [ "$(needed "$D/hello")" = libc.so.6 ]; then ok "hello: needs only libc.so.6"; else bad "hello: needs $(needed "$D/hello")"; fi
    run "hello (dynamic, chroot)" "hello from Qxd" inroot "$IN/hello"
fi
build hello-static "$CC" -O2 -static "$SRC/hello.c" && run "hello (static, host)" "hello from Qxd" "$D/hello-static"
build hello-spie "$CC" -O2 -static-pie "$SRC/hello.c" && run "hello (static PIE, host)" "hello from Qxd" "$D/hello-spie"
build cancel "$CC" -O2 -pthread "$SRC/cancel.c" &&
    run "pthread_cancel + cleanup handler (libgcc_s.so.1 via dlopen)" "cancelled=1 cleanup=1" inroot "$IN/cancel"
# -O0: no tail calls, every level keeps its frame.
build backtrace "$CC" -O0 -rdynamic "$SRC/backtrace.c" &&
    like "backtrace() through libgcc_s.so.1" '^frames=([4-9]|[1-3][0-9]) level1=1$' inroot "$IN/backtrace"
build math "$CC" -O2 "$SRC/math.c" -lm && run "libm" "sqrt2=1.414213562373095 e=2.718281828459045 sin=1.000000000000000" inroot "$IN/math"
build i18n "$CC" -O2 "$SRC/i18n.c" && run "C.UTF-8 + iconv to CP866" "letters=6 cp866=8FE0A8A2A5E2" inroot "$IN/i18n"
if build fortify "$CC" -O2 -D_FORTIFY_SOURCE=3 "$SRC/fortify.c"; then
    run "fortify: a copy that fits" "copied 8 bytes: 01234567" inroot "$IN/fortify" 8
    _o=$(inroot "$IN/fortify" 16 2>&1) && _rc=0 || _rc=$?
    case $_rc:$_o in
    134:*"buffer overflow detected"*) ok "fortify: an overflow is stopped (SIGABRT: buffer overflow detected)" ;;
    *) bad "fortify: overflow not stopped (exit $_rc: $_o)" ;;
    esac
fi

echo "== C++ programs"
CXXF="-O2 -std=c++23 -pthread"
# shellcheck disable=SC2086 # CXXF is a word list
if build cxx "$CXX" $CXXF "$SRC/cxx.cpp"; then
    n=$(needed "$D/cxx")
    case " $n " in *" libc++.so.1 "*) ok "cxx: needs $n" ;; *) bad "cxx: needs $n (no libc++.so.1)" ;; esac
    run "C++ (dynamic, chroot)" "caught: thrown 10 frames down; threads: 10; thread_local destructors: 4" inroot "$IN/cxx"
fi
# shellcheck disable=SC2086
build cxx-static "$CXX" $CXXF -static "$SRC/cxx.cpp" &&
    run "C++ (static, host)" "caught: thrown 10 frames down; threads: 10; thread_local destructors: 4" "$D/cxx-static"
# shellcheck disable=SC2086
build cxx-cancel "$CXX" $CXXF "$SRC/cxx-cancel.cpp" &&
    run "pthread_cancel through C++ destructors" "cancelled=1 destructors=2 rethrown=1" inroot "$IN/cxx-cancel"
# shellcheck disable=SC2086
if build libdso.so "$CXX" $CXXF -shared -fPIC "$SRC/dso.cpp" && build dlopen "$CXX" $CXXF "$SRC/dlopen.cpp"; then
    run "dlopen: TLS per thread, exception out of the library" "tls main=3 other=1; caught: from the library" \
        inroot "$IN/dlopen" "$IN/libdso.so"
fi

echo "== sizes"
for f in usr/lib/libc.so.6 usr/lib/libm.so.6 usr/lib/ld-linux-x86-64.so.2 usr/lib/libgcc_s.so.1 usr/lib/libc++.so.1 usr/lib/libc++abi.so.1; do
    [ -e "$S/$f" ] && printf '     %-32s %s\n' "/$f" "$(du -hL "$S/$f" | cut -f1)"
done
printf '     %-32s %s\n' "sysroot" "$(du -sh "$S" | cut -f1)"

echo "stage 0: $pass passed, $fail failed"
[ "$fail" = 0 ]
