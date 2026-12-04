#!/usr/bin/env bash
# Build the pinned Qualcomm allocator and LPAE backend as one test module.
set -euo pipefail

src=${1:?ACK source is required}
out=${2:?ACK output is required}
evidence=${3:?evidence directory is required}
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
reference=5363a1d21bb4688b571ce46ccdda651118eb05a2
stage=$out/qcom-pgtable-test
mkdir -- "$stage"
mkdir -p -- "$stage/include/linux"
source_url=https://raw.githubusercontent.com/Loukious/onyx-android17-6.18/$reference/modules
sources=(qcom-io-pgtable-alloc.c qcom-io-pgtable-alloc.h qcom-io-pgtable-arm.c)
headers=(include/linux/qcom-io-pgtable.h include/linux/io-pgtable-arm.h)
fetch() {
    curl --fail --silent --show-error --location --retry 3 --max-time 40 \
        "$source_url/$1" -o "$stage/$2"
}
for file in "${sources[@]}"; do
    fetch "drivers/iommu/$file" "$file"
done
for file in "${headers[@]}"; do
    fetch "$file" "$file"
done
(
    cd "$stage"
    sha256sum --check <<'HASHES'
779162ab6c8555bd2bd63fef822d93585b55be8e238e376e2e633d1f5d73b4d2  qcom-io-pgtable-alloc.c
ad3042af55af97719410668091bfeac84a618378f89b591b445c2e1a062baf0c  qcom-io-pgtable-alloc.h
10357b84bc90321424bbccd193e235100661ed90b3b900692d71e7ac1a26077b  qcom-io-pgtable-arm.c
6b357110a4c15f93169bb8ce805abe46ef9079ce5d96b9786ab71b17a7fbd044  include/linux/qcom-io-pgtable.h
f95a8b1b0b6f5717d43ea2a13082693051ef54fea1d696de3aa5a0dfa71f2104  include/linux/io-pgtable-arm.h
HASHES
    for patch_file in qcom-pgtable-alloc-scm-6.12.patch qcom-pgtable-arm-6.12.patch; do
        git apply --check --whitespace=error-all -p3 "$script_dir/$patch_file"
        git apply --whitespace=error-all -p3 "$script_dir/$patch_file"
    done
    sha256sum "${sources[@]}" "${headers[@]}" > "$evidence/qcom-pgtable-sources.sha256"
)
cat > "$stage/Kbuild" <<'KBUILD'
ccflags-y += -I$(src)/include
obj-m := qcom-pgtable-test.o
qcom-pgtable-test-y := qcom-io-pgtable-alloc.o qcom-io-pgtable-arm.o compile-test-metadata.o
KBUILD
cat > "$stage/compile-test-metadata.c" <<'C'
#include <linux/module.h>
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Build-only Qualcomm IOMMU page-table allocator and LPAE check");
C
make -C "$src" O="$out" ARCH=arm64 LLVM=-19 LOCALVERSION= M="$stage" modules
module=$stage/qcom-pgtable-test.ko
llvm-readelf-19 -h "$module" > "$evidence/qcom-pgtable-elf.txt"
grep -Eq 'Machine:[[:space:]]+AArch64$' "$evidence/qcom-pgtable-elf.txt"
llvm-readelf-19 -sW "$module" > "$evidence/qcom-pgtable-symbols.txt"
awk '$7 == "UND" && $8 == "qcom_scm_assign_mem" { found = 1 } END { exit !found }' \
    "$evidence/qcom-pgtable-symbols.txt"
for symbol in qcom_io_pgtable_alloc_page qcom_io_pgtable_free_page qcom_io_pgtable_arm_64_lpae_s1_init_fns; do
    awk -v symbol="$symbol" '$8 == symbol && $7 != "UND" { found = 1 } END { exit !found }' \
        "$evidence/qcom-pgtable-symbols.txt"
done
for symbol in qcom_io_pgtable_free_page qcom_arm_lpae_map_pages qcom_arm_lpae_map_sg qcom_arm_lpae_unmap_pages; do
    awk -v symbol="$symbol" '$2 == symbol { print; found = 1 } END { exit !found }' \
        "$stage/Module.symvers"
done > "$evidence/qcom-pgtable-exports.txt"
modinfo "$module" > "$evidence/qcom-pgtable-modinfo.txt"
vermagic=$(modinfo -F vermagic "$module")
test "${vermagic%% *}" = "$(<"$out/include/config/kernel.release")"
