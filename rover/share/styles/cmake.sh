# Build style: CMake + Ninja.
# shellcheck shell=sh disable=SC2086,SC2154
style_prepare() { :; }
style_configure() {
    cmake -S "${cmake_dir:-.}" -B build -G Ninja -DCMAKE_BUILD_TYPE=None \
        -DCMAKE_INSTALL_PREFIX=/usr -DCMAKE_INSTALL_LIBDIR=lib -DCMAKE_INSTALL_SBINDIR=bin \
        -DCMAKE_INSTALL_LIBEXECDIR=lib -DCMAKE_INSTALL_SYSCONFDIR=/etc -DBUILD_SHARED_LIBS=ON \
        -DCMAKE_C_COMPILER="$CC" -DCMAKE_CXX_COMPILER="$CXX" $configure_args
}
style_build() { cmake --build build -j "$JOBS"; }
style_check() { ctest --test-dir build --output-on-failure -j "$JOBS"; }
style_install() { DESTDIR="$destdir" cmake --install build; }
