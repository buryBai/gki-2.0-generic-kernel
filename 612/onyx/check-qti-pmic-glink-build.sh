#!/usr/bin/env bash
# Compile the QTI transport against the current ACK build, as a diagnostic module.
set -euo pipefail
export LC_ALL=C

src=${1:?ACK source required}
out=${2:?ACK output required}
stage=${3:?new stage directory required}
evidence=${4:?evidence directory required}
release=${5:?kernel release required}
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
reference=https://raw.githubusercontent.com/Loukious/onyx-android17-6.18/5363a1d21bb4688b571ce46ccdda651118eb05a2/modules
mkdir -- "$stage"
while read -r expected file; do
    mkdir -p -- "$stage/$(dirname -- "$file")"
    curl -fLsS --retry 3 --connect-timeout 10 --max-time 60 "$reference/$file" -o "$stage/$file"
    printf '%s  %s\n' "$expected" "$file" | (cd "$stage" && sha256sum -c -)
done < "$script_dir/qti-pmic-glink-reference.sha256"
git -C "$stage" apply --check --whitespace=error-all "$script_dir/qti-pmic-glink-ack-6.12.patch"
git -C "$stage" apply --whitespace=error-all "$script_dir/qti-pmic-glink-ack-6.12.patch"
cp "$stage/drivers/soc/qcom/qti_pmic_glink.c" "$stage/qti_pmic_glink.c"
printf '%s\n' 'obj-m += qti_pmic_glink.o' \
    'ccflags-y += -I$(src)/include -DCONFIG_QTI_PMIC_GLINK_MODULE=1' > "$stage/Makefile"
make -C "$src" O="$out" ARCH=arm64 LLVM=-19 LOCALVERSION= M="$stage" modules 2>&1 \
    | tee "$evidence/qti-pmic-glink-kbuild.log"
module=$stage/qti_pmic_glink.ko
llvm-readelf-19 -h "$module" > "$evidence/qti-pmic-glink-elf.txt"
grep -Eq 'Machine:[[:space:]]+AArch64' "$evidence/qti-pmic-glink-elf.txt"
vermagic=$(modinfo -F vermagic "$module")
test "${vermagic%% *}" = "$release"
modinfo -F alias "$module" > "$evidence/qti-pmic-glink-aliases.txt"
for alias in 'of:N*T*Cqcom,qti-pmic-glinkC*' rpmsg:PMIC_RTR_ADSP_APPS rpmsg:PMIC_LOGS_ADSP_APPS; do
    grep -Fx -- "$alias" "$evidence/qti-pmic-glink-aliases.txt"
done
for symbol in pmic_glink_register_client pmic_glink_unregister_client pmic_glink_write; do
    awk -v symbol="$symbol" '$2 == symbol && $3 ~ /(^|\/)qti_pmic_glink$/ { print; found = 1 }
        END { exit !found }' "$stage/Module.symvers"
done > "$evidence/qti-pmic-glink-exports.txt"
mkdir -- "$evidence/pmic-glink-compile-test"
cp "$module" "$evidence/pmic-glink-compile-test/"
