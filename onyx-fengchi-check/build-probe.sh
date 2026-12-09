#!/usr/bin/env bash
set -euo pipefail

# Run in Linux against a fresh checkout of the pinned ACK commit.
if [[ $# != 2 || $(uname -s) != Linux ]]; then
    echo 'Usage on Linux: bash build-probe.sh ACK_SOURCE OUTPUT_DIRECTORY' >&2
    exit 2
fi
project=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
source_dir=$(realpath -- "$1")
output_dir=$(realpath -m -- "$2")
if [[ "$source_dir" == "$output_dir" ]]; then
    echo 'Use a separate output directory.' >&2
    exit 2
fi
expected_commit=75935bb82f02aecb14e6ff43ac03116b7a6a4242
source_commit=$(git -C "$source_dir" rev-parse HEAD)
if [[ "$source_commit" != "$expected_commit" ]]; then
    echo "ACK source must be at $expected_commit." >&2
    exit 2
fi
if [[ -n $(git -C "$source_dir" status --porcelain) ]]; then
    echo 'ACK source must be a clean checkout.' >&2
    exit 2
fi
export PATH="${CLANG_PREFIX:-/usr/lib/llvm-18/bin}:$PATH"
clang_version=$(clang --version)
[[ "$clang_version" =~ clang\ version\ 18\. ]] || { echo 'Clang 18 is required.' >&2; exit 2; }
patch="$project/onyx-hmbird-wip.patch"
git -C "$source_dir" apply --check --whitespace=error "$patch"
mkdir -p -- "$output_dir"
common_args=(-C "$source_dir" ARCH=arm64 LLVM=1 KCFLAGS=-D__ANDROID_COMMON_KERNEL__)
jobs=(-j"${JOBS:-4}")
patch_digest=$(sha256sum < "$patch")
{
    printf 'ack_commit=%s\n' "$source_commit"
    printf 'patch_sha256=%s\n' "${patch_digest%% *}"
    printf 'arch=arm64\nbase_config=gki_defconfig\nfull_kmi=%s\n' "${FULL_KMI:-0}"
    printf '%s\n' "$clang_version"
    ld.lld --version
} | tee "$output_dir/build-inputs.txt"
if [[ ${FULL_KMI:-0} == 1 ]]; then
    baseline_dir="$output_dir/kmi-baseline"
    mkdir -p -- "$baseline_dir"
    make "${common_args[@]}" O="$baseline_dir" gki_defconfig
    if ! grep -Fx 'CONFIG_MODVERSIONS=y' "$baseline_dir/.config"; then
        echo 'The baseline must enable CONFIG_MODVERSIONS for CRC comparison.' >&2
        exit 1
    fi
    make "${common_args[@]}" O="$baseline_dir" "${jobs[@]}" vmlinux modules
fi
git -C "$source_dir" apply --whitespace=error "$patch"
make_args=("${common_args[@]}" O="$output_dir")
make "${make_args[@]}" gki_defconfig
"$source_dir/scripts/config" --file "$output_dir/.config" -e HMBIRD_SCHED
make "${make_args[@]}" olddefconfig
if ! grep -Fx 'CONFIG_HMBIRD_SCHED=y' "$output_dir/.config"; then
    echo 'Kconfig did not enable HMBIRD_SCHED. Resolved dependencies:' >&2
    grep -E '^(CONFIG_(ARM64|SMP|PROC_FS|CGROUP_SCHED|SCHED_CORE|ANDROID_KABI_RESERVE)=|# CONFIG_(ARM64|SMP|PROC_FS|CGROUP_SCHED|SCHED_CORE|ANDROID_KABI_RESERVE) is not set$)' "$output_dir/.config" >&2 || true
    exit 1
fi
make "${make_args[@]}" "${jobs[@]}" kernel/sched/core.o kernel/sched/build_policy.o kernel/sched/build_utility.o kernel/fork.o kernel/time/tick-sched.o
if [[ ${FULL_KMI:-0} == 1 ]]; then
    "$source_dir/scripts/diffconfig" "$baseline_dir/.config" "$output_dir/.config" | tee "$output_dir/kmi-config.diff"
    make "${make_args[@]}" "${jobs[@]}" vmlinux modules
    python3 "$project/compare_vendor_kmi.py" --include-modular "$project/onyx-vendor-ramdisk-kmi.json" \
        "$baseline_dir/Module.symvers" "$output_dir/Module.symvers" | tee "$output_dir/kmi-report.txt"
    make "${make_args[@]}" "${jobs[@]}" Image
    (cd -- "$output_dir" && sha256sum arch/arm64/boot/Image > Image.sha256)
fi
