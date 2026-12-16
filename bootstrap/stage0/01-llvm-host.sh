#!/bin/sh
# Stage 0.1: build the cross compiler (clang + lld + LLVM tools) with the host
# compiler. It runs on the host and targets x86_64-qxd-linux-gnu by default;
# nothing it produces ends up in the final system. 02-sysroot.sh then builds
# the target's C library and runtimes with it.
set -eu
. "$(dirname "$0")/../env.sh"

src=$QXD_SOURCES/llvm-project-$LLVM_VER.src.tar.xz
[ -f "$src" ] || die "missing $src (run bootstrap/fetch.sh)"
work=$QXD_WORK/llvm-stage1
mkdir -p "$work" "$QXD_TOOLS"
cd "$work"

step "unpacking LLVM $LLVM_VER"
[ -d "llvm-project-$LLVM_VER.src" ] || tar -xf "$src"

step "configuring the cross LLVM (clang, lld; X86 only)"
# Use the host's gold linker when present: faster and lighter than ld.bfd.
linker=
command -v ld.gold >/dev/null 2>&1 && linker=-DLLVM_USE_LINKER=gold
cmake -G Ninja -S "llvm-project-$LLVM_VER.src/llvm" -B build $linker \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$QXD_TOOLS" \
    -DLLVM_ENABLE_PROJECTS="clang;lld" \
    -DLLVM_TARGETS_TO_BUILD=X86 \
    -DLLVM_DEFAULT_TARGET_TRIPLE="$QXD_TARGET" \
    -DLLVM_ENABLE_ASSERTIONS=OFF \
    -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF \
    -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_DOCS=OFF \
    -DLLVM_ENABLE_BINDINGS=OFF -DLLVM_ENABLE_LIBXML2=OFF \
    -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF \
    -DLLVM_ENABLE_LIBEDIT=OFF -DLLVM_ENABLE_LIBPFM=OFF \
    -DLLVM_INSTALL_UTILS=ON \
    -DLLVM_PARALLEL_LINK_JOBS=2 \
    -DCLANG_DEFAULT_CXX_STDLIB=libc++ \
    -DCLANG_DEFAULT_RTLIB=compiler-rt \
    -DCLANG_DEFAULT_UNWINDLIB=libunwind \
    -DCLANG_DEFAULT_LINKER=lld \
    -DCLANG_ENABLE_ARCMT=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF

step "building (this is the long part)"
ninja -C build -j "$QXD_JOBS"

step "installing into $QXD_TOOLS"
ninja -C build install

# Target-prefixed drivers: invoking x86_64-qxd-linux-gnu-clang makes clang
# load x86_64-qxd-linux-gnu.cfg from its own directory (02-sysroot.sh writes
# the same file again once the sysroot exists).
cd "$QXD_TOOLS/bin"
for d in clang clang++ clang-cpp; do
    ln -sf "$d" "$QXD_TARGET-$d"
done
cat > "$QXD_TARGET.cfg" <<CFG
--sysroot=$QXD_SYSROOT
-rtlib=compiler-rt
-unwindlib=libunwind
-stdlib=libc++
-fuse-ld=lld
CFG
for t in ar nm ranlib objcopy objdump readelf strip size strings; do
    ln -sf "llvm-$t" "$QXD_TARGET-$t"
done

step "cross toolchain ready: $("$QXD_TOOLS/bin/clang" --version | head -1)"
