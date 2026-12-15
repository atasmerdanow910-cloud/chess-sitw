#!/bin/sh
# kernel/tests/run.sh: tests for merge-config.sh, verify-config.sh and the
# fragments in kernel/config. Fast: no kernel source or build is needed.
# The boot test of a built kernel is kernel/tests/smoke.sh.
set -u
here=$(cd "$(dirname "$0")" && pwd)
K=$(cd "$here/.." && pwd)
SH=${TEST_SHELL:-sh}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
pass=0 fail=0

ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; [ ! -s "$T/out" ] || sed 's/^/     /' "$T/out"; }
# check NAME CMD...: CMD succeeds; its output is kept in $T/out.
check() { _n=$1; shift; if "$@" >"$T/out" 2>&1; then ok "$_n"; else bad "$_n"; fi; }
# refuse NAME CMD...: CMD fails; its output is kept in $T/out.
refuse() { _n=$1; shift; if "$@" >"$T/out" 2>&1; then bad "$_n (it succeeded)"; else ok "$_n"; fi; }
# has NAME TEXT: the last output holds TEXT.
has() { if grep -qF -- "$2" "$T/out"; then ok "$1"; else bad "$1 (no: $2)"; fi; }

merge() { $SH "$K/merge-config.sh" "$@"; }
verify() { $SH "$K/verify-config.sh" "$@"; }

echo "== merge-config.sh"
cat >"$T/a.config" <<'EOF'
# a comment, skipped

CONFIG_A=y
# CONFIG_B is not set
CONFIG_S="-qxd"
EOF
cat >"$T/b.config" <<'EOF'
CONFIG_C=m
CONFIG_N=512
EOF
check "two fragments merge" merge "$T/a.config" "$T/b.config"
printf 'CONFIG_A=y\n# CONFIG_B is not set\nCONFIG_S="-qxd"\nCONFIG_C=m\nCONFIG_N=512\n' >"$T/want"
if cmp -s "$T/out" "$T/want"; then ok "in order, comments dropped"; else bad "in order, comments dropped"; fi

echo "# CONFIG_A is not set" >"$T/dup.config"
refuse "a symbol set in two fragments is an error" merge "$T/a.config" "$T/dup.config"
has "the error names both places" "CONFIG_A is already set in $T/a.config:3"

check "a local fragment may override" merge "$T/a.config" "$T/b.config" -- "$T/dup.config"
has "the override is reported" "local override: # CONFIG_A is not set (was: CONFIG_A=y, $T/a.config:3)"
merge "$T/a.config" -- "$T/dup.config" 2>/dev/null >"$T/out"
if grep -qx "# CONFIG_A is not set" "$T/out" && ! grep -q "CONFIG_A=y" "$T/out"; then
    ok "and its value wins"
else
    bad "and its value wins"
fi

printf 'CONFIG_A=y\nCONFIG_OOPS\n' >"$T/junk.config"
refuse "a line that is not Kconfig is an error" merge "$T/junk.config"
has "the bad line is named" "junk.config:2: not a Kconfig line: CONFIG_OOPS"
refuse "a missing fragment is an error" merge "$T/nope.config"

echo "== verify-config.sh"
cat >"$T/frag" <<'EOF'
CONFIG_A=y
CONFIG_M=m
CONFIG_S="-qxd"
# CONFIG_OFF is not set
# CONFIG_GONE is not set
# CONFIG_MITIGATION_OLD is not set
EOF
cat >"$T/good.config" <<'EOF'
CONFIG_A=y
CONFIG_M=m
CONFIG_S="-qxd"
# CONFIG_OFF is not set
CONFIG_MITIGATION_NEW=y
# CONFIG_MITIGATION_OLD is not set
EOF
check "a .config with every value passes" verify "$T/frag" "$T/good.config"

sed 's/^CONFIG_M=m$/CONFIG_M=y/; s/^CONFIG_S=.*/CONFIG_S="-qxd2"/' "$T/good.config" >"$T/c1"
refuse "a different value is an error" verify "$T/frag" "$T/c1"
has "m asked, y got" "CONFIG_M: asked m, got y"
has "strings are compared exactly" 'CONFIG_S: asked "-qxd", got "-qxd2"'
has "the count is given" "2 symbol(s) differ from the fragments"

grep -v '^CONFIG_A=' "$T/good.config" >"$T/c2"
refuse "a symbol Kconfig did not offer is an error" verify "$T/frag" "$T/c2"
has "and is called so" "CONFIG_A: asked y, but Kconfig did not offer it"

sed 's/^CONFIG_MITIGATION_NEW=y$/# CONFIG_MITIGATION_NEW is not set/' "$T/good.config" >"$T/c3"
refuse "a mitigation turned off without a word is an error" verify "$T/frag" "$T/c3"
has "the mitigation is named" "CONFIG_MITIGATION_NEW: CPU vulnerability mitigation is off"
if grep -q "MITIGATION_OLD" "$T/out"; then bad "one turned off by name is accepted"; else ok "one turned off by name is accepted"; fi

# With -s, a symbol that did not take is looked up in the source tree.
mkdir -p "$T/src/drivers/x"
cat >"$T/src/drivers/x/Kconfig" <<'EOF'
menuconfig X_MENU
	bool "X devices"

if X_MENU

config A
	tristate "A driver"
	depends on PCI
	depends on FOO || FOO = n
	help
	  depends on nothing: this help text is not a dependency.

config B
	bool "B"
	depends on BAR

endif
EOF
grep -v '^CONFIG_A=' "$T/good.config" >"$T/c4"
printf 'CONFIG_GHOST=y\n' >"$T/frag2"
cat "$T/frag" >>"$T/frag2"
refuse "with the source tree" verify -s "$T/src" "$T/frag2" "$T/c4"
has "the definition is found" "defined in drivers/x/Kconfig:6"
has "the enclosing if is shown" "inside: if X_MENU"
has "its dependencies are shown" "depends on FOO || FOO = n"
if grep -q "nothing: this help" "$T/out" || grep -q "depends on BAR" "$T/out"; then
    bad "only the symbol's own dependencies"
else
    ok "only the symbol's own dependencies"
fi
has "an unknown symbol is called renamed or removed" "not in this kernel's Kconfig: renamed or removed upstream"
refuse "verify needs both files" verify "$T/frag"

echo "== kernel/config"
check "the fragments merge without conflicts" merge "$K"/config/*.config
cp "$T/out" "$T/merged"
for f in "$K"/config/*.config; do
    if head -n 1 "$f" | grep -q "^# $(basename "$f" .config): "; then
        ok "${f##*/} starts by saying what it is for"
    else
        bad "${f##*/} starts by saying what it is for"
    fi
done
for s in CONFIG_SCHED_CLASS_EXT=y CONFIG_DEBUG_INFO_BTF=y CONFIG_PREEMPT_DYNAMIC=y CONFIG_HZ_1000=y \
    CONFIG_LTO_CLANG_THIN=y CONFIG_CFI=y CONFIG_CPU_MITIGATIONS=y CONFIG_LRU_GEN_ENABLED=y \
    CONFIG_ZRAM=m CONFIG_MODULE_COMPRESS_ZSTD=y CONFIG_MODULE_COMPRESS_ALL=y CONFIG_MODULE_DECOMPRESS=y CONFIG_KERNEL_ZSTD=y CONFIG_ACPI_EC=y \
    CONFIG_BLK_DEV_NVME=y CONFIG_SATA_AHCI=y CONFIG_EXT4_FS=y CONFIG_BTRFS_FS=y CONFIG_XFS_FS=y \
    CONFIG_VFAT_FS=y CONFIG_DM_CRYPT=y CONFIG_USB_XHCI_HCD=y CONFIG_USB_HID=y CONFIG_DRM_SIMPLEDRM=y; do
    if grep -qxF "$s" "$T/merged"; then ok "asks for $s"; else bad "asks for $s"; fi
done
# Every mitigation in the x86 menu of the kernel the fragments were written
# against is named, so none of them depends on the default.
n=$(grep -c '^CONFIG_MITIGATION_.*=y$' "$T/merged")
if [ "$n" -ge 24 ]; then ok "all 24 x86 mitigations of Linux 7.3 are named"; else bad "all 24 x86 mitigations of Linux 7.3 are named (only $n)"; fi

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
