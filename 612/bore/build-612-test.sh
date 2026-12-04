#!/usr/bin/env bash
# Standalone Android 16 ACK ARM64 compile test. Run on Linux.
set -euo pipefail
export LC_ALL=C

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ack=105b5745f1d771060aa9fb7f75821f69bb2298fd
variant=${1:?Usage: build-612-test.sh baseline|schedulers BUILD_DIR}
work_dir=${2:?BUILD_DIR must be a new directory}
case "$variant" in baseline|schedulers) ;; *) exit 2 ;; esac
mkdir -- "$work_dir"
work_dir=$(cd -- "$work_dir" && pwd)
src=$work_dir/common
out=$work_dir/out
evidence=$work_dir/evidence
mkdir -- "$src" "$out" "$evidence"

# The mirror contains this exact ACK commit. Refuse a different checkout.
git -C "$src" init -q
git -C "$src" remote add origin https://github.com/aosp-mirror/kernel_common.git
git -C "$src" -c protocol.version=2 fetch --depth=1 --no-tags origin "$ack"
git -C "$src" -c core.autocrlf=false checkout --detach FETCH_HEAD
test "$(git -C "$src" rev-parse HEAD)" = "$ack"
{
    printf 'ACK_COMMIT=%s\nVARIANT=%s\n' "$ack" "$variant"
    clang-19 --version
    ld.lld-19 --version
} > "$evidence/source.txt"
cp "$src/build.config.constants" "$evidence/ack-build.config.constants"

if [[ $variant == schedulers ]]; then
    for patch in "$script_dir/bore-7.0.0-6.12-ack.patch" \
                 "$script_dir/adios-3.3.0-6.12-ack.patch"; do
        git -C "$src" apply --check --whitespace=error-all "$patch"
        git -C "$src" apply --whitespace=error-all "$patch"
        sha256sum "$patch" >> "$evidence/source.txt"
    done
fi

gki_make=(make -C "$src" O="$out" ARCH=arm64 LLVM=-19 LOCALVERSION=)
config=("$src/scripts/config" --file "$out/.config")
"${gki_make[@]}" gki_defconfig
# Use C Binder and skip BTF generation for this compile test.
# Keep DWARF and module versioning settings from gki_defconfig.
"${config[@]}" --disable DEBUG_INFO_BTF --disable DEBUG_INFO_BTF_MODULES \
    --disable RUST --disable ANDROID_BINDER_IPC_RUST \
    --enable ANDROID_BINDER_IPC --enable ANDROID_BINDERFS \
    --disable AUTOFDO_CLANG --disable PROPELLER_CLANG \
    --disable LOCALVERSION_AUTO --set-str LOCALVERSION "-android16-6-ci-$variant" \
    --enable IKCONFIG --enable IKCONFIG_PROC
if [[ $variant == schedulers ]]; then
    "${config[@]}" --enable SCHED_BORE --enable MQ_IOSCHED_ADIOS \
        --disable MQ_IOSCHED_DEFAULT_ADIOS
fi
"${gki_make[@]}" olddefconfig
cp "$out/.config" "$evidence/kernel.config"
if grep -Eq '^CONFIG_DEBUG_INFO_BTF(_MODULES)?=y$' "$out/.config"; then
    printf '%s\n' 'BTF must be disabled for this compile test' >&2
    exit 1
fi
for option in ARM64_4K_PAGES ANDROID_BINDER_IPC IKCONFIG_PROC; do
    grep -Fx "CONFIG_$option=y" "$out/.config"
done
if [[ $variant == schedulers ]]; then
    grep -Fx 'CONFIG_SCHED_BORE=y' "$out/.config"
    grep -Fx 'CONFIG_MQ_IOSCHED_ADIOS=y' "$out/.config"
    grep -Fx '# CONFIG_MQ_IOSCHED_DEFAULT_ADIOS is not set' "$out/.config"
fi

"${gki_make[@]}" -j"${JOBS:-4}" Image
release=$(<"$out/include/config/kernel.release")
test "$release" = "6.12.52-android16-6-ci-$variant"
image=$out/arch/arm64/boot/Image
python3 - "$image" <<'PY'
from pathlib import Path
import sys

with Path(sys.argv[1]).open('rb') as image:
    header = image.read(64)
if len(header) != 64 or header[56:60] != b'ARM\x64':
    raise SystemExit('Invalid ARM64 Image magic')
PY
if [[ $variant == schedulers ]]; then
    awk '$3 == "sched_bore" { found = 1 } END { exit !found }' "$out/System.map"
    awk '$3 == "adios_init" || $3 ~ /^adios_init\./ { found = 1 } END { exit !found }' "$out/System.map"
fi
"$src/scripts/extract-ikconfig" "$image" > "$evidence/image.config"
cmp "$evidence/kernel.config" "$evidence/image.config"
printf '%s\n' "$release" > "$evidence/kernel.release"
cp "$image" "$evidence/Image"
(cd "$evidence" && sha256sum Image kernel.config > SHA256SUMS)
