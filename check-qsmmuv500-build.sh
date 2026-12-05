#!/usr/bin/env bash
# Diagnose the downstream ARM SMMU translation units against ACK 6.12.
set -euo pipefail
src=${1:?ACK source is required}
out=${2:?ACK output is required}
evidence=${3:?evidence directory is required}
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
reference=5363a1d21bb4688b571ce46ccdda651118eb05a2
source_url=https://raw.githubusercontent.com/Loukious/onyx-android17-6.18/$reference/modules
stage=$out/qsmmu-diagnostic
mkdir -- "$stage"
manifest=$script_dir/qsmmuv500-reference.sha256
while read -r digest file; do
    mkdir -p -- "$stage/$(dirname -- "$file")"
    curl --fail --silent --show-error --location --retry 3 --max-time 40 \
        "$source_url/$file" -o "$stage/$file"
done < "$manifest"
(
    cd -- "$stage"
    sha256sum --check --strict "$manifest" | tee "$evidence/qsmmu-source-check.txt"
    # Use the private DMA interface paired with the ACK IOMMU core being built.
    cp -- "$src/drivers/iommu/dma-iommu.h" drivers/iommu/dma-iommu.h
    sha256sum drivers/iommu/dma-iommu.h > "$evidence/qsmmu-ack-dma-header.txt"
    for patch_file in qsmmuv500-platform-remove-6.12.patch qsmmuv500-adreno-priv-6.12.patch \
        qcom-pgtable-alloc-scm-6.12.patch qcom-pgtable-arm-6.12.patch; do
        git apply --check --whitespace=error-all "$script_dir/$patch_file"
        git apply --whitespace=error-all "$script_dir/$patch_file"
    done
    # Resolve the trace header from this external module, not ACK's in-tree driver.
    trace_header=drivers/iommu/arm/arm-smmu/arm-smmu-trace.h
    sed -i 's|^#define TRACE_INCLUDE_PATH ../../drivers/iommu/arm/arm-smmu$|#define TRACE_INCLUDE_PATH .|' "$trace_header"
    grep -Fx '#define TRACE_INCLUDE_PATH .' "$trace_header"
)
cat > "$stage/Kbuild" <<'KBUILD'
smmu := drivers/iommu/arm/arm-smmu
ccflags-y += -I$(src)/include -I$(src)/$(smmu)
# Exercise module init with the ACK generic DMA allocator (FAST disabled).
ccflags-y += -DCONFIG_QCOM_IOMMU_UTIL_MODULE=1
obj-m := qcom-iommu-util-test.o onyx-qsmmu-diagnostic.o
qcom-iommu-util-test-y := $(addprefix drivers/iommu/,qcom-iommu-util.o qcom-io-pgtable-alloc.o qcom-io-pgtable-arm.o)
onyx-qsmmu-diagnostic-y := $(addprefix $(smmu)/,arm-smmu.o arm-smmu-impl.o arm-smmu-qcom.o arm-smmu-qcom-pm.o arm-smmu-nvidia.o arm-smmu-debug.o)
KBUILD
# Keep compiling independent objects when an API mismatch breaks one file.
make -C "$src" O="$out" ARCH=arm64 LLVM=-19 LOCALVERSION= M="$stage" \
    -j"${JOBS:-4}" -k modules 2>&1 | tee "$evidence/qsmmu-kbuild.log"
utility=$stage/qcom-iommu-util-test.ko
llvm-readelf-19 -h "$utility" > "$evidence/qsmmu-util-elf.txt"
grep -Eq 'Machine:[[:space:]]+AArch64$' "$evidence/qsmmu-util-elf.txt"
llvm-readelf-19 -sW "$utility" > "$evidence/qsmmu-util-symbols.txt"
awk '$8 == "init_module" && $7 != "UND" { found = 1 } END { exit !found }' "$evidence/qsmmu-util-symbols.txt"
modinfo "$utility" > "$evidence/qsmmu-util-modinfo.txt"
module=$stage/onyx-qsmmu-diagnostic.ko
llvm-readelf-19 -h "$module" > "$evidence/qsmmu-elf.txt"
grep -Eq 'Machine:[[:space:]]+AArch64$' "$evidence/qsmmu-elf.txt"
modinfo "$module" > "$evidence/qsmmu-modinfo.txt"
modinfo -F alias "$module" > "$evidence/qsmmu-aliases.txt"
grep -F 'Cqcom,qsmmu-v500' "$evidence/qsmmu-aliases.txt"
vermagic=$(modinfo -F vermagic "$module")
test "${vermagic%% *}" = "$(<"$out/include/config/kernel.release")"
