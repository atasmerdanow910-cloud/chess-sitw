# Build style: GNU autotools (./configure && make && make install).
# shellcheck shell=sh disable=SC2086,SC2154
style_prepare() {
    [ -x ./configure ] || [ ! -f configure.ac ] || autoreconf -fi
}
style_configure() {
    ./configure --prefix=/usr --sysconfdir=/etc --localstatedir=/var --sbindir=/usr/bin \
        --libdir=/usr/lib --libexecdir=/usr/lib --mandir=/usr/share/man --infodir=/usr/share/info \
        --disable-static $configure_args
}
style_build() { make -j"$JOBS" $make_args; }
style_check() { if make -n check >/dev/null 2>&1; then make -j"$JOBS" check; fi; }
style_install() { make DESTDIR="$destdir" $make_install_args install; }
