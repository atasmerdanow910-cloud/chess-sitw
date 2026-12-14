# Build style: plain Makefile with PREFIX/DESTDIR conventions.
# shellcheck shell=sh disable=SC2086,SC2154
style_prepare() { :; }
style_configure() { :; }
style_build() { make -j"$JOBS" CC="$CC" CFLAGS="$CFLAGS $CPPFLAGS" LDFLAGS="$LDFLAGS" PREFIX=/usr $make_args; }
style_check() { if make -n check >/dev/null 2>&1; then make check; fi; }
style_install() { make DESTDIR="$destdir" PREFIX=/usr $make_install_args install; }
