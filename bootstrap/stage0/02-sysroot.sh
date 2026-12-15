#!/bin/sh
# Stage 0.2: the target sysroot, built by the stage-0 clang. No GCC anywhere:
#
#   layout          merged /usr: bin, sbin, lib, lib64 are links into /usr
#   linux-headers   the UAPI headers of our kernel
#   glibc-headers   glibc headers, crt1.o/crti.o/crtn.o and a stub libc.so,
#                   enough for the next step to compile
#   compiler-rt     builtins and crtbegin/crtend for the stage-0 clang
#   glibc           the GNU C library, built by clang (upstream since glibc
#                   2.44, "experimental"), linked with compiler-rt in place of
#                   libgcc
#   locales         C.UTF-8, en_US.UTF-8 and ru_RU.UTF-8 (localedef of this
#                   glibc, run inside the sysroot)
#   libgcc          llvm-libgcc: LLVM's libunwind with the symbols and versions
#                   of libgcc_s.so.1, builtins as libgcc.a, libunwind.a as
#                   libgcc_eh.a. glibc dlopens libgcc_s.so.1 for pthread_cancel
#                   and backtrace(), binaries from other distributions link it
#   libcxx          libc++abi and libc++ (the system C++ library)
#
# The LLVM runtimes are built from the verified LLVM tarball with the patches
# of bootstrap/patches/llvm (one file per change, each says why).
#
#   sh bootstrap/stage0/02-sysroot.sh [STEP...]
#
# Each finished step leaves a mark in $QXD_WORK/stage0/done and is skipped on
# the next run; name steps to run only those (again). Then check the result
# with bootstrap/tests/stage0.sh.
set -eu
. "$(dirname "$0")/../env.sh"

S=$QXD_SYSROOT T=$QXD_TOOLS TGT=$QXD_TARGET
W=$QXD_WORK/stage0
LINUX_SRC=${QXD_LINUX_SRC:-$QXD_SOURCES/linux-$LINUX_VER}
CC=$T/bin/$TGT-clang CXX=$T/bin/$TGT-clang++
HOST_CC=${QXD_HOST_CC:-/usr/bin/clang}
LLVM_TREE=$W/llvm-project-$LLVM_VER.src
LLVM_PATCHES=$(cd "$(dirname "$0")/../patches/llvm" && pwd)
# No build directory in the binaries: __FILE__ of assertions names the source
# as /usr/src/llvm-project-VERSION.
CFLAGS_RT="-O2 -pipe -march=x86-64 -mtune=generic -ffile-prefix-map=$LLVM_TREE=/usr/src/llvm-project-$LLVM_VER"
# For what is built before libunwind exists. On the command line (not in the
# .cfg) clang reports the flag as unused when it only compiles, and configure
# checks run with -Werror.
NOUNWIND="-unwindlib=none -Wno-unused-command-line-argument"
mkdir -p "$W/done" "$S"

# The cross driver: x86_64-qxd-linux-gnu-clang loads x86_64-qxd-linux-gnu.cfg
# from its own directory, so every build sees the same sysroot and runtime.
cross_driver() {
    for d in clang clang++ clang-cpp; do ln -sfn "$d" "$T/bin/$TGT-$d"; done
    cat >"$T/bin/$TGT.cfg" <<EOF
--sysroot=$S
-rtlib=compiler-rt
-unwindlib=libunwind
-stdlib=libc++
-fuse-ld=lld
EOF
    for t in ar nm ranlib objcopy objdump readelf strip size strings; do
        ln -sfn "llvm-$t" "$T/bin/$TGT-$t"
    done
}

# The sources of the runtimes: the parts of the LLVM tarball a runtimes build
# reads (no clang, lld, tests), patched. Extracted again when the set of
# patches changes.
llvm_src() {
    _sum=$(cat "$LLVM_PATCHES"/*.patch 2>/dev/null | sha256sum | cut -c1-16)
    if [ "$(cat "$LLVM_TREE/.qxd-patches" 2>/dev/null)" != "$_sum" ]; then
        rm -rf "$LLVM_TREE"
        _top=llvm-project-$LLVM_VER.src
        step "extracting the LLVM runtimes sources" >&2
        tar -C "$W" -xf "$QXD_SOURCES/$_top.tar.xz" \
            --exclude='*/test' --exclude='*/unittests' --exclude='*/docs' \
            --exclude="$_top/clang" --exclude="$_top/clang-tools-extra" --exclude="$_top/lld" \
            --exclude="$_top/lldb" --exclude="$_top/mlir" --exclude="$_top/flang" \
            --exclude="$_top/flang-rt" --exclude="$_top/bolt" --exclude="$_top/polly" \
            --exclude="$_top/openmp" --exclude="$_top/offload" --exclude="$_top/llvm/lib" \
            --exclude="$_top/cross-project-tests" "$_top"
        for _p in "$LLVM_PATCHES"/*.patch; do
            [ -f "$_p" ] || continue
            step "patch ${_p##*/}" >&2
            patch -d "$LLVM_TREE" -p1 --forward --quiet <"$_p" >&2 || die "${_p##*/} does not apply"
        done
        echo "$_sum" >"$LLVM_TREE/.qxd-patches"
    fi
}

# cmake for a runtimes build that targets the sysroot; "$@" adds to it.
cmake_cross() {
    _b=$1 _rt=$2; shift 2
    rm -rf "$_b"
    llvm_src
    cmake -G Ninja -S "$LLVM_TREE/runtimes" -B "$_b" -Wno-dev \
        -DLLVM_ENABLE_RUNTIMES="$_rt" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=Linux \
        -DCMAKE_SYSROOT="$S" \
        -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" -DCMAKE_ASM_COMPILER="$CC" \
        -DCMAKE_C_COMPILER_TARGET="$TGT" -DCMAKE_CXX_COMPILER_TARGET="$TGT" \
        -DCMAKE_ASM_COMPILER_TARGET="$TGT" \
        -DCMAKE_AR="$T/bin/llvm-ar" -DCMAKE_NM="$T/bin/llvm-nm" -DCMAKE_RANLIB="$T/bin/llvm-ranlib" \
        -DCMAKE_C_COMPILER_WORKS=ON -DCMAKE_CXX_COMPILER_WORKS=ON -DCMAKE_ASM_COMPILER_WORKS=ON \
        -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_DOCS=OFF \
        -DCOMPILER_RT_INCLUDE_TESTS=OFF -DCOMPILER_RT_DEFAULT_TARGET_ONLY=ON \
        -DCOMPILER_RT_BUILD_SANITIZERS=OFF -DCOMPILER_RT_BUILD_XRAY=OFF \
        -DCOMPILER_RT_BUILD_LIBFUZZER=OFF -DCOMPILER_RT_BUILD_PROFILE=OFF \
        -DCOMPILER_RT_BUILD_MEMPROF=OFF -DCOMPILER_RT_BUILD_ORC=OFF \
        -DCOMPILER_RT_BUILD_CTX_PROFILE=OFF -DCOMPILER_RT_BUILD_GWP_ASAN=OFF \
        "$@"
}

step_layout() {
    mkdir -p "$S/usr/bin" "$S/usr/lib" "$S/usr/include" "$S/usr/share" \
        "$S/etc" "$S/var" "$S/dev" "$S/proc" "$S/sys" "$S/run" "$S/home"
    mkdir -p "$S/root" "$S/tmp"; chmod 0700 "$S/root"; chmod 1777 "$S/tmp"
    for l in bin:usr/bin sbin:usr/bin lib:usr/lib lib64:usr/lib usr/sbin:bin usr/lib64:lib; do
        [ -L "$S/${l%%:*}" ] || [ ! -e "$S/${l%%:*}" ] || die "$S/${l%%:*} is not a link"
        ln -sfn "${l#*:}" "$S/${l%%:*}"
    done
}

step_linux_headers() {
    [ -f "$LINUX_SRC/Makefile" ] || die "missing $LINUX_SRC (bootstrap/fetch.sh linux-$LINUX_VER)"
    rm -rf "$W/linux-headers"
    make -s -C "$LINUX_SRC" O="$W/linux-headers" ARCH=x86_64 HOSTCC="$HOST_CC" headers
    (cd "$W/linux-headers/usr/include" && find . -name '*.h' -print | tar -cf - -T -) |
        tar -C "$S/usr/include" -xf -
}

glibc_configure() { # BUILD-DIR
    [ -d "$W/glibc-$GLIBC_VER" ] || tar -C "$W" -xf "$QXD_SOURCES/glibc-$GLIBC_VER.tar.xz"
    _b=$1
    # -unwindlib=none: libunwind comes later (step libgcc), and glibc does not
    # link it.
    set -- \
        --prefix=/usr --libdir=/usr/lib --libexecdir=/usr/lib \
        --build="$("$W/glibc-$GLIBC_VER/scripts/config.guess")" --host="$TGT" \
        --with-headers="$S/usr/include" \
        --enable-kernel=6.1 \
        --enable-bind-now --enable-stack-protector=strong --enable-fortify-source \
        --disable-werror --disable-profile --disable-nscd \
        CC="$CC $NOUNWIND" CXX="$CXX $NOUNWIND" BUILD_CC="$HOST_CC" \
        AR="$T/bin/llvm-ar" RANLIB="$T/bin/llvm-ranlib" NM="$T/bin/llvm-nm" \
        OBJCOPY="$T/bin/llvm-objcopy" OBJDUMP="$T/bin/llvm-objdump" READELF="$T/bin/llvm-readelf" \
        CFLAGS="-O2 -pipe -march=x86-64 -mtune=generic" CXXFLAGS="-O2 -pipe"
    # A build that stopped on an error goes on where it stopped when configure
    # would get the same arguments (QXD_FRESH=1 starts it over).
    if [ "${QXD_FRESH:-0}" = 0 ] && [ -f "$_b/config.make" ] &&
        [ "$(cat "$_b/.qxd-configure" 2>/dev/null)" = "$*" ]; then
        cd "$_b"
        return
    fi
    rm -rf "$_b"; mkdir -p "$_b"; cd "$_b"
    # Merged /usr: the loader lives in /usr/lib (/lib64 is a link to it), the
    # programs of sbin in /usr/bin.
    printf '%s\n' slibdir=/usr/lib rtlddir=/usr/lib sbindir=/usr/bin rootsbindir=/usr/bin >configparms
    "$W/glibc-$GLIBC_VER/configure" "$@"
    printf '%s\n' "$*" >.qxd-configure
}

step_glibc_headers() {
    glibc_configure "$W/build-glibc-headers"
    make install-bootstrap-headers=yes install-headers DESTDIR="$S"
    make csu/subdir_lib
    install -m 644 csu/crt1.o csu/crti.o csu/crtn.o "$S/usr/lib/"
    # A stub libc.so so that link checks pass until glibc is built.
    "$CC" -nostdlib -nostartfiles -shared -x c /dev/null -o "$S/usr/lib/libc.so"
    touch "$S/usr/include/gnu/stubs.h"
}

step_compiler_rt() {
    _res=$("$T/bin/clang" -print-resource-dir)
    cmake_cross "$W/build-compiler-rt" compiler-rt \
        -DCMAKE_INSTALL_PREFIX="$_res" \
        -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY \
        -DCMAKE_C_FLAGS="$CFLAGS_RT" -DCMAKE_CXX_FLAGS="$CFLAGS_RT" -DCMAKE_ASM_FLAGS="$CFLAGS_RT" \
        -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=ON \
        -DCOMPILER_RT_BUILD_BUILTINS=ON -DCOMPILER_RT_BUILD_CRT=ON
    ninja -C "$W/build-compiler-rt" -j "$QXD_JOBS"
    ninja -C "$W/build-compiler-rt" install
    # glibc links its own programs with the start files of GCC, asked for by
    # name: crtbegin.o, crtbeginS.o (PIE), crtbeginT.o (static), crtend.o and
    # crtendS.o. compiler-rt builds one position-independent pair, which serves
    # all three cases; the driver finds the names in its runtime directory.
    _rt=$("$CC" -print-runtime-dir)
    for _v in crtbegin.o crtbeginS.o crtbeginT.o; do ln -sf clang_rt.crtbegin.o "$_rt/$_v"; done
    for _v in crtend.o crtendS.o; do ln -sf clang_rt.crtend.o "$_rt/$_v"; done
    [ "$("$CC" -print-file-name=crtbeginS.o)" = "$_rt/crtbeginS.o" ] ||
        die "$CC does not find crtbeginS.o in $_rt"
}

step_glibc() {
    glibc_configure "$W/build-glibc"
    make -j "$QXD_JOBS"
    make install DESTDIR="$S"
}

step_locales() {
    # localedef reads gzip-compressed charmaps through gzip(1), which the
    # sysroot does not have yet: it gets the UTF-8 charmap unpacked.
    _cm=$S/tmp/qxd-charmap-UTF-8
    mkdir -p "$S/usr/lib/locale"
    gzip -dc "$S/usr/share/i18n/charmaps/UTF-8.gz" >"$_cm"
    for _l in C en_US ru_RU; do
        chroot "$S" /usr/bin/localedef --no-archive -c -i "$_l" -f "/tmp/${_cm##*/}" "$_l.UTF-8" ||
            die "localedef $_l.UTF-8"
    done
    rm -f "$_cm"
}

step_libgcc() {
    # -unwindlib=none: libunwind is what this step builds.
    cmake_cross "$W/build-libgcc" llvm-libgcc \
        -DLLVM_LIBGCC_EXPLICIT_OPT_IN=Yes \
        -DCMAKE_INSTALL_PREFIX=/usr \
        -DCMAKE_C_FLAGS="$CFLAGS_RT $NOUNWIND" -DCMAKE_CXX_FLAGS="$CFLAGS_RT $NOUNWIND" \
        -DCMAKE_ASM_FLAGS="$CFLAGS_RT" \
        -DCMAKE_SHARED_LINKER_FLAGS="$NOUNWIND" -DCMAKE_EXE_LINKER_FLAGS="$NOUNWIND" \
        -DLLVM_ENABLE_PER_TARGET_RUNTIME_DIR=OFF \
        -DCOMPILER_RT_BUILD_BUILTINS=ON -DCOMPILER_RT_BUILD_CRT=OFF \
        -DLIBUNWIND_USE_COMPILER_RT=ON
    ninja -C "$W/build-libgcc" -j "$QXD_JOBS"
    DESTDIR="$S" ninja -C "$W/build-libgcc" install
}

step_libcxx() {
    # The unwinder is already there, as libgcc_s.so.1 (step libgcc): libc++abi
    # links it the way it links GCC's (LIBCXXABI_USE_LLVM_UNWINDER=OFF, -lgcc_s),
    # so C++ programs and glibc's pthread_cancel share one unwinder.
    cmake_cross "$W/build-libcxx" "libcxxabi;libcxx" \
        -DCMAKE_INSTALL_PREFIX=/usr \
        -DCMAKE_C_FLAGS="$CFLAGS_RT" -DCMAKE_CXX_FLAGS="$CFLAGS_RT" \
        -DLIBCXXABI_USE_COMPILER_RT=ON -DLIBCXXABI_USE_LLVM_UNWINDER=OFF \
        -DLIBCXXABI_INCLUDE_TESTS=OFF \
        -DLIBCXX_USE_COMPILER_RT=ON -DLIBCXX_CXX_ABI=libcxxabi \
        -DLIBCXX_STATICALLY_LINK_ABI_IN_STATIC_LIBRARY=ON \
        -DLIBCXX_INCLUDE_BENCHMARKS=OFF -DLIBCXX_INCLUDE_TESTS=OFF
    ninja -C "$W/build-libcxx" -j "$QXD_JOBS"
    DESTDIR="$S" ninja -C "$W/build-libcxx" install
}

all="layout linux-headers glibc-headers compiler-rt glibc locales libgcc libcxx"
named=$#
# shellcheck disable=SC2086 # the list of steps is split on purpose
[ $# -gt 0 ] || set -- $all
cross_driver
for s; do
    case " $all " in *" $s "*) ;; *) die "unknown step $s (steps: $all)" ;; esac
done
for s in $all; do
    case " $* " in *" $s "*) ;; *) continue ;; esac
    if [ -f "$W/done/$s" ] && [ "$named" -eq 0 ]; then echo "$s: done before"; continue; fi
    step "stage 0: $s"
    (cd "$W" && "step_$(echo "$s" | tr - _)")
    : >"$W/done/$s"
done
step "stage 0 sysroot ready in $S"
