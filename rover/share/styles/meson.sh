# Build style: Meson + Ninja. Flags come from CFLAGS/LDFLAGS (buildtype=plain).
# shellcheck shell=sh disable=SC2086,SC2154
style_prepare() { :; }
style_configure() {
    meson setup build "${meson_dir:-.}" --prefix=/usr --libdir=lib --sbindir=bin \
        --libexecdir=lib --sysconfdir=/etc --localstatedir=/var --buildtype=plain \
        --wrap-mode=nodownload -Db_pie=true -Ddefault_library=shared $configure_args
}
style_build() { meson compile -C build -j "$JOBS"; }
style_check() { meson test -C build --print-errorlogs --num-processes "$JOBS"; }
style_install() { DESTDIR="$destdir" meson install -C build --no-rebuild; }
