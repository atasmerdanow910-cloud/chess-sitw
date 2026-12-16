#!/bin/sh
# Stage 1.2: clang, lld and the LLVM tools for the target, cross-built by the
# stage-0 clang into the target root. From here on the root compiles with
# its own clang: stage 1.3 builds inside it, and stage 2 builds every package
# there. Same LLVM release as stage 0; X86 only (stage 2 builds LLVM again
# with AMDGPU and SPIR-V for Mesa).
#
#   sh bootstrap/stage1/02-llvm.sh [configure|build|install|runtime|links]...
#
# Without arguments: every part not yet done ($QXD_WORK/stage1/done/llvm-*).
#
#   configure  cmake for the target, with the stage-0 tablegens
#   build      ninja (the long part: about 3000 files)
#   install    into the root, /usr
#   runtime    compiler-rt (builtins, crtbegin/crtend) into the resource
#              directory of the new clang: stage 0 built it for this target
#   links      cc, c++, cpp, ld, ar, nm, ... point at clang, lld, llvm-*
set -eu
. "$(dirname "$0")/../env.sh"

S=$QXD_SYSROOT T=$QXD_TOOLS TGT=$QXD_TARGET
W=$QXD_WORK/stage1
HOST_CC=${QXD_HOST_CC:-/usr/bin/clang} HOST_CXX=${QXD_HOST_CXX:-/usr/bin/clang++}
SRC=$W/src/llvm-project-$LLVM_VER.src
B=$W/llvm-build
CC=$T/bin/$TGT-clang CXX=$T/bin/$TGT-clang++
# Neither the source nor the build directory in the binaries: __FILE__ of
# the sources and of the generated .inc files names /usr/src.
CFLAGS="$QXD_CFLAGS -ffile-prefix-map=$SRC=/usr/src/llvm-project-$LLVM_VER -ffile-prefix-map=$B=/usr/src/llvm-build"
mkdir -p "$W/done" "$W/src" "$W/logs"
[ -x "$S/usr/bin/bash" ] || die "the root has no shell yet (bootstrap/stage1/01-cross-tools.sh)"
if [ ! -f "$S/usr/lib/libz.so" ] || [ ! -f "$S/usr/lib/libzstd.so" ]; then die "zlib and zstd first (01-cross-tools.sh)"; fi

part_configure() {
    _top=llvm-project-$LLVM_VER.src
    # clang, lld, llvm and what they include: lld's Mach-O port reads
    # libunwind's headers, and LLVM itself the shared part of LLVM libc
    # (libc/shared and libc/src/__support: correctly rounded math for
    # constant folding); configure stops without it. lld's CMakeLists adds
    # its docs directory whatever LLVM_INCLUDE_DOCS says, so only the large
    # docs trees stay out.
    set -- --exclude='*/test' --exclude='*/unittests' \
        --exclude="$_top/llvm/docs" --exclude="$_top/clang/docs" --exclude="$_top/libc/docs" \
        --exclude="$_top/lldb" --exclude="$_top/mlir" --exclude="$_top/flang" \
        --exclude="$_top/flang-rt" --exclude="$_top/bolt" --exclude="$_top/polly" \
        --exclude="$_top/openmp" --exclude="$_top/offload" \
        --exclude="$_top/libclc" --exclude="$_top/clang-tools-extra" \
        --exclude="$_top/cross-project-tests" --exclude="$_top/compiler-rt" \
        --exclude="$_top/libcxx" --exclude="$_top/libcxxabi" --exclude="$_top/pstl"
    # Unpacked again whenever the list above changes.
    if [ "$(cat "$SRC/.qxd-unpacked" 2>/dev/null || true)" != "$*" ]; then
        rm -rf "$SRC"
        tar -C "$W/src" -xf "$QXD_SOURCES/$_top.tar.xz" "$@" "$_top"
        printf '%s\n' "$*" >"$SRC/.qxd-unpacked"
    fi
    # llvm-config would carry the source and build directories (to tell a
    # build tree from an installation): nothing of the build machine goes
    # into the root.
    sed -i -e 's|"@LLVM_SRC_ROOT@"|""|' -e 's|"@LLVM_OBJ_ROOT@"|""|' \
        "$SRC/llvm/tools/llvm-config/BuildVariables.inc.in"
    rm -rf "$B"
    cmake -G Ninja -S "$SRC/llvm" -B "$B" -Wno-dev \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/usr \
        -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=x86_64 \
        -DCMAKE_SYSROOT="$S" \
        -DCMAKE_FIND_ROOT_PATH_MODE_PROGRAM=NEVER \
        -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=ONLY \
        -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=ONLY \
        -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY \
        -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" -DCMAKE_ASM_COMPILER="$CC" \
        -DCMAKE_AR="$T/bin/llvm-ar" -DCMAKE_NM="$T/bin/llvm-nm" -DCMAKE_RANLIB="$T/bin/llvm-ranlib" \
        -DCMAKE_C_FLAGS="$CFLAGS" -DCMAKE_CXX_FLAGS="$CFLAGS" \
        -DCMAKE_EXE_LINKER_FLAGS="$QXD_LDFLAGS" -DCMAKE_SHARED_LINKER_FLAGS="$QXD_LDFLAGS" \
        -DCMAKE_SKIP_INSTALL_RPATH=ON \
        -DLLVM_HOST_TRIPLE="$TGT" -DLLVM_DEFAULT_TARGET_TRIPLE="$TGT" \
        -DLLVM_TARGETS_TO_BUILD=X86 \
        -DLLVM_ENABLE_PROJECTS="clang;lld" \
        -DLLVM_NATIVE_TOOL_DIR="$T/bin" \
        -DLLVM_TABLEGEN="$T/bin/llvm-tblgen" -DCLANG_TABLEGEN="$T/bin/clang-tblgen" \
        -DCROSS_TOOLCHAIN_FLAGS_NATIVE="-DCMAKE_C_COMPILER=$HOST_CC;-DCMAKE_CXX_COMPILER=$HOST_CXX" \
        -DLLVM_BUILD_LLVM_DYLIB=ON -DLLVM_LINK_LLVM_DYLIB=ON -DCLANG_LINK_CLANG_DYLIB=ON \
        -DLLVM_ENABLE_LIBCXX=ON \
        -DLLVM_ENABLE_ZLIB=FORCE_ON -DLLVM_ENABLE_ZSTD=FORCE_ON \
        -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_LIBPFM=OFF \
        -DLLVM_ENABLE_CURL=OFF -DLLVM_ENABLE_HTTPLIB=OFF -DLLVM_ENABLE_FFI=OFF \
        -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF \
        -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_DOCS=OFF \
        -DLLVM_ENABLE_BINDINGS=OFF \
        -DLLVM_PARALLEL_LINK_JOBS=2 \
        -DCLANG_DEFAULT_CXX_STDLIB=libc++ \
        -DCLANG_DEFAULT_RTLIB=compiler-rt \
        -DCLANG_DEFAULT_UNWINDLIB=libunwind \
        -DCLANG_DEFAULT_LINKER=lld \
        -DCLANG_ENABLE_ARCMT=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF
}

part_build() { ninja -C "$B" -j "$QXD_JOBS"; }

part_install() { DESTDIR="$S" ninja -C "$B" install; }

# The new clang looks for compiler-rt in its own resource directory in the
# root (/usr/lib/clang/N/lib/TRIPLE); stage 0 built it for this very target.
part_runtime() {
    _from=$("$CC" -print-runtime-dir)
    _v=${LLVM_VER%%.*}
    _to=$S/usr/lib/clang/$_v/lib/$TGT
    [ -f "$_from/libclang_rt.builtins.a" ] || die "no compiler-rt in $_from (stage 0)"
    mkdir -p "$_to"
    cp -a "$_from"/. "$_to/"
}

part_links() {
    cd "$S/usr/bin"
    if [ ! -x clang ] || [ ! -x ld.lld ]; then die "no clang or ld.lld in $S/usr/bin (install first)"; fi
    ln -sf clang cc
    ln -sf clang++ c++
    ln -sf clang-cpp cpp
    ln -sf ld.lld ld
    for t in ar nm ranlib objcopy objdump readelf strip size strings addr2line; do
        if [ -e "llvm-$t" ]; then ln -sf "llvm-$t" "$t"; fi
    done
}

ALL="configure build install runtime links"
named=1
if [ $# -eq 0 ]; then
    named=''
    # shellcheck disable=SC2086 # one word per part
    set -- $ALL
fi
for p; do
    case " $ALL " in *" $p "*) ;; *) die "unknown part $p (parts: $ALL)" ;; esac
done
for p; do
    if [ -z "$named" ] && [ -f "$W/done/llvm-$p" ]; then
        echo "llvm $p: done"
        continue
    fi
    step "stage 1.2: llvm $p"
    log=$W/logs/llvm-$p.log
    rm -f "$W/done/llvm-$p"
    # Not "if (part)": set -e is off for every command run from a condition.
    set +e
    (set -ex; "part_$p") >"$log" 2>&1
    rc=$?
    set -e
    if [ "$rc" -ne 0 ]; then
        tail -n 40 "$log" >&2
        die "llvm $p failed (exit $rc, log: $log)"
    fi
    touch "$W/done/llvm-$p"
    echo "llvm $p: ok"
done
# The new clang runs on the new glibc: ask it inside the root (as root).
v=$(chroot "$S" /usr/bin/clang --version 2>/dev/null | head -n 1) || v=
step "stage 1.2 done: ${v:-clang for $TGT}"
