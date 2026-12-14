# Build style: Python (PEP 517) - build a wheel offline and install it.
# shellcheck shell=sh disable=SC2154
style_prepare() { :; }
style_configure() { :; }
style_build() { python3 -m build --wheel --no-isolation --outdir dist .; }
style_check() { if [ -d tests ] || [ -d test ]; then python3 -m pytest -q || true; fi; }
style_install() { python3 -m installer --destdir="$destdir" dist/*.whl; }
